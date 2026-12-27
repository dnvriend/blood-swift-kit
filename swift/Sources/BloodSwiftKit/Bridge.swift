import Foundation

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

@_cdecl("bsk_version")
public func bsk_version() -> UInt32 {
    // 0.2.0 packed as (major << 16) | (minor << 8) | patch
    return (0 << 16) | (2 << 8) | 0
}

private func copyBytes(_ ptr: UnsafePointer<UInt8>?, _ len: Int) -> Data {
    guard let ptr, len > 0 else { return Data() }
    return Data(bytes: ptr, count: len)
}

private func decodeUTF8(_ ptr: UnsafePointer<UInt8>?, _ len: Int) -> String {
    guard let ptr, len > 0 else { return "" }
    return String(decoding: UnsafeBufferPointer(start: ptr, count: len), as: UTF8.self)
}
