import AppKit
import Foundation
import UniformTypeIdentifiers

/// Finder launches `.app` bundles with `/` as the working directory.
/// When launched from Finder, switch cwd to `~/Library/Application Support/<appName>`
/// and ensure `<subdir>` exists so relative paths remain writable.
@_cdecl("bsk_prepare")
public func bsk_prepare(
    _ appNamePtr: UnsafePointer<UInt8>?,
    _ appNameLen: Int,
    _ subdirPtr: UnsafePointer<UInt8>?,
    _ subdirLen: Int
) {
    autoreleasepool {
        let fm = FileManager.default
        guard fm.currentDirectoryPath == "/" else { return }
        let appName = decodeUTF8(appNamePtr, appNameLen)
        guard !appName.isEmpty else { return }
        guard let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        let base = support.appendingPathComponent(appName, isDirectory: true)
        let subdir = decodeUTF8(subdirPtr, subdirLen)
        let target = subdir.isEmpty ? base : base.appendingPathComponent(subdir, isDirectory: true)
        if (try? fm.createDirectory(at: target, withIntermediateDirectories: true)) != nil {
            fm.changeCurrentDirectoryPath(base.path)
        }
    }
}

@_cdecl("bsk_set_poll_ms")
public func bsk_set_poll_ms(_ ms: UInt64) {
    MainActor.assumeIsolated {
        BSKHost.shared.pollIntervalMs = ms
    }
}

@_cdecl("bsk_present")
public func bsk_present(_ ptr: UnsafePointer<UInt8>?, _ len: Int) {
    autoreleasepool {
        let data = copyBytes(ptr, len)
        MainActor.assumeIsolated {
            BSKHost.shared.present(data: data)
        }
    }
}

/// Render a declarative `BSKWindow` JSON tree directly in native SwiftUI.
/// Consuming Blood apps need ZERO `.swift` files and ZERO `.m` files.
@_cdecl("bsk_render_tree")
public func bsk_render_tree(_ ptr: UnsafePointer<UInt8>?, _ len: Int) {
    autoreleasepool {
        let data = copyBytes(ptr, len)
        MainActor.assumeIsolated {
            if BSKHost.shared.handler == nil {
                let initial = (try? BSKWire.decode(BSKWindow.self, from: data)) ?? BSKWindow()
                BSKHost.shared.register(BSKTreeHandler(initial: initial))
            }
            BSKHost.shared.present(data: data)
        }
    }
}

@_cdecl("bsk_next_event")
public func bsk_next_event() -> UInt64 {
    autoreleasepool {
        MainActor.assumeIsolated {
            BSKHost.shared.pumpNextEvent()
        }
    }
}

@_cdecl("bsk_read_event")
public func bsk_read_event(_ buf: UnsafeMutablePointer<UInt8>?, _ len: Int) {
    autoreleasepool {
        guard let buf, len > 0 else { return }
        let data: Data? = MainActor.assumeIsolated {
            BSKHost.shared.queue.popData(expectedLength: len)
        }
        guard let data else { abort() }
        data.copyBytes(to: buf, count: len)
    }
}

@_cdecl("bsk_emit_event")
public func bsk_emit_event(_ ptr: UnsafePointer<UInt8>?, _ len: Int) {
    autoreleasepool {
        let data = copyBytes(ptr, len)
        MainActor.assumeIsolated {
            BSKHost.shared.enqueueRaw(data)
        }
    }
}

@_cdecl("bsk_close")
public func bsk_close() {
    autoreleasepool {
        MainActor.assumeIsolated {
            BSKHost.shared.closeWindow()
        }
    }
}

@_cdecl("bsk_is_open")
public func bsk_is_open() -> UInt8 {
    MainActor.assumeIsolated {
        (BSKHost.shared.window != nil && !BSKHost.shared.closed) ? 1 : 0
    }
}

/// Native macOS `NSOpenPanel`. Returns UTF-8 byte length of selected path (0 if cancelled);
/// call `bsk_read_result` to copy the path bytes.
@_cdecl("bsk_open_file")
public func bsk_open_file(
    _ titlePtr: UnsafePointer<UInt8>?,
    _ titleLen: Int,
    _ extPtr: UnsafePointer<UInt8>?,
    _ extLen: Int
) -> UInt64 {
    autoreleasepool {
        let title = decodeUTF8(titlePtr, titleLen)
        let ext = decodeUTF8(extPtr, extLen)
        return MainActor.assumeIsolated {
            let panel = NSOpenPanel()
            if !title.isEmpty { panel.title = title }
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = false
            if !ext.isEmpty {
                let parts = ext.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                let types = parts.compactMap { UTType(filenameExtension: $0) }
                if !types.isEmpty {
                    panel.allowedContentTypes = types
                }
            }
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

/// Native macOS `NSSavePanel`. Returns UTF-8 byte length of chosen path (0 if cancelled);
/// call `bsk_read_result` to copy the path bytes.
@_cdecl("bsk_save_file")
public func bsk_save_file(
    _ titlePtr: UnsafePointer<UInt8>?,
    _ titleLen: Int,
    _ namePtr: UnsafePointer<UInt8>?,
    _ nameLen: Int
) -> UInt64 {
    autoreleasepool {
        let title = decodeUTF8(titlePtr, titleLen)
        let name = decodeUTF8(namePtr, nameLen)
        return MainActor.assumeIsolated {
            let panel = NSSavePanel()
            if !title.isEmpty { panel.title = title }
            if !name.isEmpty { panel.nameFieldStringValue = name }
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

/// Native macOS `NSAlert` confirmation dialog. Returns `1` if confirmed (OK), `0` if cancelled.
@_cdecl("bsk_alert")
public func bsk_alert(
    _ titlePtr: UnsafePointer<UInt8>?,
    _ titleLen: Int,
    _ msgPtr: UnsafePointer<UInt8>?,
    _ msgLen: Int,
    _ destructive: UInt8
) -> UInt8 {
    autoreleasepool {
        let title = decodeUTF8(titlePtr, titleLen)
        let msg = decodeUTF8(msgPtr, msgLen)
        return MainActor.assumeIsolated {
            let alert = NSAlert()
            alert.messageText = title
            alert.informativeText = msg
            alert.alertStyle = destructive != 0 ? .critical : .informational
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Cancel")
            return alert.runModal() == .alertFirstButtonReturn ? 1 : 0
        }
    }
}

/// Copy UTF-8 text to the macOS general clipboard (`NSPasteboard.general`).
@_cdecl("bsk_clipboard_set")
public func bsk_clipboard_set(_ ptr: UnsafePointer<UInt8>?, _ len: Int) {
    autoreleasepool {
        let text = decodeUTF8(ptr, len)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }
}

/// Read UTF-8 text from the macOS general clipboard. Returns byte length; call `bsk_read_result`.
@_cdecl("bsk_clipboard_get")
public func bsk_clipboard_get() -> UInt64 {
    autoreleasepool {
        let text = NSPasteboard.general.string(forType: .string) ?? ""
        let data = Data(text.utf8)
        MainActor.assumeIsolated {
            BSKHost.shared.lastResultData = data
        }
        return UInt64(data.count)
    }
}

/// Copy the last dialog/clipboard result into Blood's buffer.
@_cdecl("bsk_read_result")
public func bsk_read_result(_ buf: UnsafeMutablePointer<UInt8>?, _ len: Int) {
    autoreleasepool {
        guard let buf, len > 0 else { return }
        let data: Data = MainActor.assumeIsolated {
            let d = BSKHost.shared.lastResultData
            BSKHost.shared.lastResultData = Data()
            return d
        }
        guard data.count == len else { abort() }
        data.copyBytes(to: buf, count: len)
    }
}

/// Capture the active `NSWindow` directly to a PNG file. Returns `1` on success, `0` on failure.
@_cdecl("bsk_capture_screenshot")
public func bsk_capture_screenshot(_ pathPtr: UnsafePointer<UInt8>?, _ pathLen: Int) -> UInt8 {
    autoreleasepool {
        let path = decodeUTF8(pathPtr, pathLen)
        guard !path.isEmpty else { return 0 }
        return MainActor.assumeIsolated {
            BSKHost.shared.captureWindowPNG(to: path) ? 1 : 0
        }
    }
}

@_cdecl("bsk_version")
public func bsk_version() -> UInt32 {
    // 0.10.3 packed as (major << 16) | (minor << 8) | patch
    return (0 << 16) | (10 << 8) | 3
}

private func copyBytes(_ ptr: UnsafePointer<UInt8>?, _ len: Int) -> Data {
    guard let ptr, len > 0 else { return Data() }
    return Data(bytes: ptr, count: len)
}

private func decodeUTF8(_ ptr: UnsafePointer<UInt8>?, _ len: Int) -> String {
    guard let ptr, len > 0 else { return "" }
    return String(decoding: UnsafeBufferPointer(start: ptr, count: len), as: UTF8.self)
}
