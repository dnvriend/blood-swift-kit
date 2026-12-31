import AppKit
import Foundation
import ServiceManagement
@preconcurrency import UserNotifications

/// Show or hide the Dock icon (`.regular` vs `.accessory` menu-bar-only daemon mode).
@_cdecl("bsk_set_dock_visible")
public func bsk_set_dock_visible(_ visible: UInt8) {
    autoreleasepool {
        MainActor.assumeIsolated {
            BSKHost.shared.setDockVisible(visible != 0)
        }
    }
}

@_cdecl("bsk_show_window")
public func bsk_show_window() {
    autoreleasepool {
        MainActor.assumeIsolated {
            BSKHost.shared.showWindow()
        }
    }
}

@_cdecl("bsk_hide_window")
public func bsk_hide_window() {
    autoreleasepool {
        MainActor.assumeIsolated {
            BSKHost.shared.hideWindow()
        }
    }
}

/// Set or clear the red badge label on the macOS Dock icon (`""` clears it).
@_cdecl("bsk_dock_badge")
public func bsk_dock_badge(_ ptr: UnsafePointer<UInt8>?, _ len: Int) {
    autoreleasepool {
        let label = decodeSystemUTF8(ptr, len)
        MainActor.assumeIsolated {
            NSApp.dockTile.badgeLabel = label.isEmpty ? nil : label
        }
    }
}

/// Bounce the macOS Dock icon to request user attention.
@_cdecl("bsk_request_attention")
public func bsk_request_attention(_ critical: UInt8) {
    autoreleasepool {
        MainActor.assumeIsolated {
            let kind: NSApplication.RequestUserAttentionType = critical != 0 ? .criticalRequest : .informationalRequest
            NSApp.requestUserAttention(kind)
        }
    }
}

/// Delegate ensuring macOS Notification Center banners always appear even while the app is foregrounded,
/// and forwarding notification click events back into Blood's event loop (`notification_click`).
private final class BSKNotificationDelegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = BSKNotificationDelegate()

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let title = response.notification.request.content.title
        Task { @MainActor in
            BSKHost.shared.emit("notification_click", value: title, number: 1)
        }
        completionHandler()
    }
}

/// Play the native macOS system alert beep.
@_cdecl("bsk_beep")
public func bsk_beep() {
    NSSound.beep()
}

/// Play a named macOS system alarm sound (e.g. `"Sosumi"`, `"Basso"`, `"Glass"`, `"Ping"`, `"Funk"`, `"Submarine"`).
/// Pass `"none"` or `"silent"` to suppress audio. Returns `1` if the named sound played, `0` otherwise.
@_cdecl("bsk_play_sound")
public func bsk_play_sound(_ namePtr: UnsafePointer<UInt8>?, _ nameLen: Int) -> UInt8 {
    autoreleasepool {
        let name = decodeSystemUTF8(namePtr, nameLen).trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = name.lowercased()
        if lower == "none" || lower == "silent" {
            return 0
        }
        if !name.isEmpty {
            if let s = NSSound(named: NSSound.Name(name)) {
                return s.play() ? 1 : 0
            }
            let sysPath = "/System/Library/Sounds/\(name).aiff"
            if FileManager.default.fileExists(atPath: sysPath),
               let s = NSSound(contentsOfFile: sysPath, byReference: true) {
                return s.play() ? 1 : 0
            }
        }
        NSSound.beep()
        return 0
    }
}

/// Post a native macOS Notification Center banner (when running inside an `.app` bundle).
@_cdecl("bsk_notify")
public func bsk_notify(
    _ titlePtr: UnsafePointer<UInt8>?, _ titleLen: Int,
    _ subPtr: UnsafePointer<UInt8>?, _ subLen: Int,
    _ bodyPtr: UnsafePointer<UInt8>?, _ bodyLen: Int
) {
    bsk_notify_ex(titlePtr, titleLen, subPtr, subLen, bodyPtr, bodyLen, nil, 0, 1)
}

/// Post an enhanced native macOS Notification Center banner with custom sound and urgency level
/// (`0 = passive/info`, `1 = active/warning`, `2 = timeSensitive/critical`).
@_cdecl("bsk_notify_ex")
public func bsk_notify_ex(
    _ titlePtr: UnsafePointer<UInt8>?, _ titleLen: Int,
    _ subPtr: UnsafePointer<UInt8>?, _ subLen: Int,
    _ bodyPtr: UnsafePointer<UInt8>?, _ bodyLen: Int,
    _ soundPtr: UnsafePointer<UInt8>?, _ soundLen: Int,
    _ urgency: UInt8
) {
    autoreleasepool {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let title = decodeSystemUTF8(titlePtr, titleLen)
        let subtitle = decodeSystemUTF8(subPtr, subLen)
        let body = decodeSystemUTF8(bodyPtr, bodyLen)
        let soundName = decodeSystemUTF8(soundPtr, soundLen).trimmingCharacters(in: .whitespacesAndNewlines)
        let center = UNUserNotificationCenter.current()
        center.delegate = BSKNotificationDelegate.shared
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            if !subtitle.isEmpty { content.subtitle = subtitle }
            content.body = body
            if urgency >= 2 {
                content.interruptionLevel = .timeSensitive
            } else if urgency == 0 {
                content.interruptionLevel = .passive
            } else {
                content.interruptionLevel = .active
            }
            let lowerSound = soundName.lowercased()
            if lowerSound == "none" || lowerSound == "silent" {
                content.sound = nil
            } else if !soundName.isEmpty && lowerSound != "default" {
                let fileName = soundName.hasSuffix(".aiff") ? soundName : "\(soundName).aiff"
                content.sound = UNNotificationSound(named: UNNotificationSoundName(fileName))
            } else {
                content.sound = .default
            }
            let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            center.add(req)
        }
    }
}

/// Show a high-visibility floating macOS alarm popup (`NSAlert` at `.floating` window level)
/// that brings itself to the foreground even in `LSUIElement` menu-bar-only apps.
/// `severity`: `0 = informational`, `1 = warning`, `2 = critical`.
/// Returns `1`, `2`, or `3` matching the clicked button (`0` if dismissed).
@_cdecl("bsk_alarm_popup")
public func bsk_alarm_popup(
    _ titlePtr: UnsafePointer<UInt8>?, _ titleLen: Int,
    _ subPtr: UnsafePointer<UInt8>?, _ subLen: Int,
    _ bodyPtr: UnsafePointer<UInt8>?, _ bodyLen: Int,
    _ severity: UInt8,
    _ btn1Ptr: UnsafePointer<UInt8>?, _ btn1Len: Int,
    _ btn2Ptr: UnsafePointer<UInt8>?, _ btn2Len: Int,
    _ btn3Ptr: UnsafePointer<UInt8>?, _ btn3Len: Int,
    _ soundPtr: UnsafePointer<UInt8>?, _ soundLen: Int
) -> UInt8 {
    autoreleasepool {
        let title = decodeSystemUTF8(titlePtr, titleLen)
        let subtitle = decodeSystemUTF8(subPtr, subLen)
        let body = decodeSystemUTF8(bodyPtr, bodyLen)
        let b1 = decodeSystemUTF8(btn1Ptr, btn1Len).trimmingCharacters(in: .whitespacesAndNewlines)
        let b2 = decodeSystemUTF8(btn2Ptr, btn2Len).trimmingCharacters(in: .whitespacesAndNewlines)
        let b3 = decodeSystemUTF8(btn3Ptr, btn3Len).trimmingCharacters(in: .whitespacesAndNewlines)
        let soundName = decodeSystemUTF8(soundPtr, soundLen).trimmingCharacters(in: .whitespacesAndNewlines)
        let lowerSound = soundName.lowercased()
        if !soundName.isEmpty && lowerSound != "none" && lowerSound != "silent" {
            soundName.withCString { cstr in
                _ = bsk_play_sound(UnsafeRawPointer(cstr).assumingMemoryBound(to: UInt8.self), soundName.utf8.count)
            }
        }
        return MainActor.assumeIsolated {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = title.isEmpty ? "Alert" : title
            alert.informativeText = subtitle.isEmpty ? body : "\(subtitle)\n\n\(body)"
            if severity >= 2 {
                alert.alertStyle = .critical
            } else if severity == 1 {
                alert.alertStyle = .warning
            } else {
                alert.alertStyle = .informational
            }
            alert.addButton(withTitle: b1.isEmpty ? "OK" : b1)
            if !b2.isEmpty { alert.addButton(withTitle: b2) }
            if !b3.isEmpty { alert.addButton(withTitle: b3) }
            alert.window.level = .floating
            let resp = alert.runModal()
            if resp == .alertFirstButtonReturn { return 1 }
            if resp == .alertSecondButtonReturn { return 2 }
            if resp == .alertThirdButtonReturn { return 3 }
            return 0
        }
    }
}

/// Programmatically open the `NSStatusItem` popover attached to the top-right menu bar icon.
@_cdecl("bsk_popover_open")
public func bsk_popover_open() {
    autoreleasepool {
        MainActor.assumeIsolated {
            BSKHost.shared.showStatusPopover()
        }
    }
}

/// Programmatically close the `NSStatusItem` popover.
@_cdecl("bsk_popover_close")
public func bsk_popover_close() {
    autoreleasepool {
        MainActor.assumeIsolated {
            BSKHost.shared.hideStatusPopover()
        }
    }
}

/// Native macOS folder chooser (`NSOpenPanel` configured for directories).
@_cdecl("bsk_open_folder")
public func bsk_open_folder(_ titlePtr: UnsafePointer<UInt8>?, _ titleLen: Int) -> UInt64 {
    autoreleasepool {
        let title = decodeSystemUTF8(titlePtr, titleLen)
        return MainActor.assumeIsolated {
            let panel = NSOpenPanel()
            if !title.isEmpty { panel.title = title }
            panel.prompt = "Choose"
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = true
            panel.allowsMultipleSelection = false
            guard panel.runModal() == .OK, let path = panel.url?.path else {
                BSKHost.shared.lastResultData = Data()
                return 0
            }
            let data = Data(path.utf8)
            BSKHost.shared.lastResultData = data
            return UInt64(data.count)
        }
    }
}

/// Alias for `bsk_open_folder` (`NSOpenPanel` directory chooser).
@_cdecl("bsk_open_dir")
public func bsk_open_dir(_ titlePtr: UnsafePointer<UInt8>?, _ titleLen: Int) -> UInt64 {
    bsk_open_folder(titlePtr, titleLen)
}

/// Native macOS text input prompt dialog (`NSAlert` with embedded `NSTextField`).
@_cdecl("bsk_prompt")
public func bsk_prompt(
    _ titlePtr: UnsafePointer<UInt8>?, _ titleLen: Int,
    _ msgPtr: UnsafePointer<UInt8>?, _ msgLen: Int,
    _ placeholderPtr: UnsafePointer<UInt8>?, _ placeholderLen: Int,
    _ defaultPtr: UnsafePointer<UInt8>?, _ defaultLen: Int
) -> UInt64 {
    autoreleasepool {
        let title = decodeSystemUTF8(titlePtr, titleLen)
        let msg = decodeSystemUTF8(msgPtr, msgLen)
        let placeholder = decodeSystemUTF8(placeholderPtr, placeholderLen)
        let initial = decodeSystemUTF8(defaultPtr, defaultLen)
        return MainActor.assumeIsolated {
            let alert = NSAlert()
            alert.messageText = title
            alert.informativeText = msg
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Cancel")
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
            field.placeholderString = placeholder
            field.stringValue = initial
            alert.accessoryView = field
            alert.window.initialFirstResponder = field
            guard alert.runModal() == .alertFirstButtonReturn else {
                BSKHost.shared.lastResultData = Data()
                return 0
            }
            let data = Data(field.stringValue.utf8)
            BSKHost.shared.lastResultData = data
            return UInt64(data.count)
        }
    }
}

/// Open a URL in the user's default macOS browser or handler.
@_cdecl("bsk_open_url")
public func bsk_open_url(_ ptr: UnsafePointer<UInt8>?, _ len: Int) -> UInt8 {
    autoreleasepool {
        let str = decodeSystemUTF8(ptr, len)
        guard let url = URL(string: str) else { return 0 }
        return NSWorkspace.shared.open(url) ? 1 : 0
    }
}

/// Reveal and highlight a file or folder in macOS Finder.
@_cdecl("bsk_reveal_in_finder")
public func bsk_reveal_in_finder(_ ptr: UnsafePointer<UInt8>?, _ len: Int) {
    autoreleasepool {
        let path = decodeSystemUTF8(ptr, len)
        guard !path.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
}

/// Clear the macOS general clipboard (`NSPasteboard.general`).
@_cdecl("bsk_clipboard_clear")
public func bsk_clipboard_clear() {
    autoreleasepool {
        _ = NSPasteboard.general.clearContents()
    }
}

/// Returns `1` if this `.app` bundle is registered as a macOS Login Item (`SMAppService.mainApp`), `0` otherwise.
@_cdecl("bsk_login_item_get")
public func bsk_login_item_get() -> UInt8 {
    autoreleasepool {
        SMAppService.mainApp.status == .enabled ? 1 : 0
    }
}

/// Register (`enabled != 0`) or unregister (`enabled == 0`) this `.app` bundle as a macOS Login Item.
/// Returns `1` on success, `0` on failure.
@_cdecl("bsk_login_item_set")
public func bsk_login_item_set(_ enabled: UInt8) -> UInt8 {
    autoreleasepool {
        do {
            if enabled != 0 {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return 1
        } catch {
            return 0
        }
    }
}

private func decodeSystemUTF8(_ ptr: UnsafePointer<UInt8>?, _ len: Int) -> String {
    guard let ptr, len > 0 else { return "" }
    return String(decoding: UnsafeBufferPointer(start: ptr, count: len), as: UTF8.self)
}
