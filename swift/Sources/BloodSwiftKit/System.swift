import AppKit
import Foundation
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

/// Play the native macOS system alert beep.
@_cdecl("bsk_beep")
public func bsk_beep() {
    NSSound.beep()
}

/// Post a native macOS Notification Center banner (when running inside an `.app` bundle).
@_cdecl("bsk_notify")
public func bsk_notify(
    _ titlePtr: UnsafePointer<UInt8>?, _ titleLen: Int,
    _ subPtr: UnsafePointer<UInt8>?, _ subLen: Int,
    _ bodyPtr: UnsafePointer<UInt8>?, _ bodyLen: Int
) {
    autoreleasepool {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let title = decodeSystemUTF8(titlePtr, titleLen)
        let subtitle = decodeSystemUTF8(subPtr, subLen)
        let body = decodeSystemUTF8(bodyPtr, bodyLen)
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            if !subtitle.isEmpty { content.subtitle = subtitle }
            content.body = body
            content.sound = .default
            let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            center.add(req)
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

private func decodeSystemUTF8(_ ptr: UnsafePointer<UInt8>?, _ len: Int) -> String {
    guard let ptr, len > 0 else { return "" }
    return String(decoding: UnsafeBufferPointer(start: ptr, count: len), as: UTF8.self)
}
