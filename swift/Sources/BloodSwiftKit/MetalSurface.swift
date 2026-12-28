import AppKit
import Foundation
import QuartzCore
import SwiftUI

// MARK: - Flat C-ABI Event for Raw CAMetalLayer Surfaces (`bgpu-metal`)

/// Flat C-ABI event struct (40 bytes) matching Blood `blood_swift_kit.MetalSurfaceEvent`.
public struct BSKMetalSurfaceEvent: Sendable {
    public static let kindNone: UInt32 = 0
    public static let kindResize: UInt32 = 1
    public static let kindMouseDown: UInt32 = 2
    public static let kindMouseDrag: UInt32 = 3
    public static let kindMouseUp: UInt32 = 4
    public static let kindScroll: UInt32 = 5
    public static let kindTick: UInt32 = 6

    public var kind: UInt32 = 0
    public var flags: UInt32 = 0
    public var a: Double = 0
    public var b: Double = 0
    public var c: Double = 0
    public var d: Double = 0

    public func write(to ptr: UnsafeMutableRawPointer) {
        ptr.storeBytes(of: kind, toByteOffset: 0, as: UInt32.self)
        ptr.storeBytes(of: flags, toByteOffset: 4, as: UInt32.self)
        ptr.storeBytes(of: a, toByteOffset: 8, as: Double.self)
        ptr.storeBytes(of: b, toByteOffset: 16, as: Double.self)
        ptr.storeBytes(of: c, toByteOffset: 24, as: Double.self)
        ptr.storeBytes(of: d, toByteOffset: 32, as: Double.self)
    }
}

/// Raw `CAMetalLayer`-backed NSView allowing pure-Blood GPU renderers (e.g. `bgpu-metal`)
/// to bind directly to `view` / `view.layer` inside a `BSKWindow` pane with zero runloop conflicts.
@MainActor
public final class BSKMetalSurfaceNSView: NSView {
    public var surfaceId: String = "surface"
    public var actionPrefix: String = "surface"
    public var onEvent: ((BSKMetalSurfaceEvent) -> Void)?
    public var onEmit: ((String, String, Int64) -> Void)?

    private var lastDragPoint: NSPoint = .zero
    private var lastPixelSize: (UInt32, UInt32) = (0, 0)
    private var tickTimer: Timer?
    private var lastTickTime: CFTimeInterval = CACurrentMediaTime()
    private var lastDragEmitTime: CFTimeInterval = 0

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) unused") }

    public override func makeBackingLayer() -> CALayer {
        let ml = CAMetalLayer()
        ml.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
        ml.pixelFormat = .bgra8Unorm
        return ml
    }

    public override var acceptsFirstResponder: Bool { true }
    public override var isFlipped: Bool { true }

    public var metalLayerPointer: UInt64 {
        guard let ml = layer as? CAMetalLayer else { return 0 }
        return UInt64(UInt(bitPattern: Unmanaged.passUnretained(ml).toOpaque()))
    }

    public var nsViewPointer: UInt64 {
        UInt64(UInt(bitPattern: Unmanaged.passUnretained(self).toOpaque()))
    }

    public var pixelSize: (UInt32, UInt32) {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let w = max(1, UInt32((bounds.width * scale).rounded()))
        let h = max(1, UInt32((bounds.height * scale).rounded()))
        return (w, h)
    }

    public func setTickFPS(_ fps: UInt32) {
        tickTimer?.invalidate()
        tickTimer = nil
        guard fps > 0 else { return }
        let clamped = min(max(fps, 1), 120)
        let interval = 1.0 / Double(clamped)
        lastTickTime = CACurrentMediaTime()
        tickTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let now = CACurrentMediaTime()
                let dt = min(max(now - self.lastTickTime, 0.001), 0.1)
                self.lastTickTime = now
                self.onEvent?(BSKMetalSurfaceEvent(kind: BSKMetalSurfaceEvent.kindTick, flags: 0, a: dt, b: now, c: 0, d: 0))
                self.onEmit?("\(self.actionPrefix):tick", String(format: "%.4f", dt), 0)
            }
        }
    }

    public func syncLayerScaleAndNotify() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        if let ml = layer as? CAMetalLayer {
            ml.contentsScale = scale
        }
        let (w, h) = pixelSize
        if w != lastPixelSize.0 || h != lastPixelSize.1 {
            lastPixelSize = (w, h)
            onEvent?(BSKMetalSurfaceEvent(kind: BSKMetalSurfaceEvent.kindResize, flags: 0, a: Double(w), b: Double(h), c: scale, d: 0))
            onEmit?("\(actionPrefix):resize", "\(w),\(h)", 0)
        }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            syncLayerScaleAndNotify()
            let (w, h) = pixelSize
            onEmit?("\(actionPrefix):ready", "\(w),\(h)", Int64(bitPattern: nsViewPointer))
        }
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        syncLayerScaleAndNotify()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        syncLayerScaleAndNotify()
    }

    private func normalized(_ event: NSEvent) -> (Double, Double) {
        let pt = convert(event.locationInWindow, from: nil)
        let w = max(1.0, Double(bounds.width))
        let h = max(1.0, Double(bounds.height))
        return (Double(pt.x) / w, Double(pt.y) / h)
    }

    private func modFlags(_ event: NSEvent, button: UInt32) -> UInt32 {
        var f = button & 0x3
        if event.modifierFlags.contains(.shift) { f |= 0x4 }
        if event.modifierFlags.contains(.option) { f |= 0x8 }
        if event.modifierFlags.contains(.command) { f |= 0x10 }
        return f
    }

    public override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let pt = convert(event.locationInWindow, from: nil)
        lastDragPoint = pt
        let (nx, ny) = normalized(event)
        let fl = modFlags(event, button: 0)
        onEvent?(BSKMetalSurfaceEvent(kind: BSKMetalSurfaceEvent.kindMouseDown, flags: fl, a: nx, b: ny, c: Double(pt.x), d: Double(pt.y)))
        onEmit?("\(actionPrefix):mouse_down", String(format: "%.4f,%.4f", nx, ny), Int64(fl))
    }

    public override func rightMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let pt = convert(event.locationInWindow, from: nil)
        lastDragPoint = pt
        let (nx, ny) = normalized(event)
        let fl = modFlags(event, button: 1)
        onEvent?(BSKMetalSurfaceEvent(kind: BSKMetalSurfaceEvent.kindMouseDown, flags: fl, a: nx, b: ny, c: Double(pt.x), d: Double(pt.y)))
        onEmit?("\(actionPrefix):mouse_down", String(format: "%.4f,%.4f", nx, ny), Int64(fl))
    }

    public override func mouseDragged(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let dx = Double(pt.x - lastDragPoint.x)
        let dy = Double(pt.y - lastDragPoint.y)
        lastDragPoint = pt
        let (nx, ny) = normalized(event)
        let fl = modFlags(event, button: 0)
        onEvent?(BSKMetalSurfaceEvent(kind: BSKMetalSurfaceEvent.kindMouseDrag, flags: fl, a: dx, b: dy, c: nx, d: ny))
        let now = CACurrentMediaTime()
        if now - lastDragEmitTime >= 0.012 {
            lastDragEmitTime = now
            onEmit?("\(actionPrefix):mouse_drag", String(format: "%.2f,%.2f,%.4f,%.4f", dx, dy, nx, ny), Int64(fl))
        }
    }

    public override func rightMouseDragged(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let dx = Double(pt.x - lastDragPoint.x)
        let dy = Double(pt.y - lastDragPoint.y)
        lastDragPoint = pt
        let (nx, ny) = normalized(event)
        let fl = modFlags(event, button: 1)
        onEvent?(BSKMetalSurfaceEvent(kind: BSKMetalSurfaceEvent.kindMouseDrag, flags: fl, a: dx, b: dy, c: nx, d: ny))
        let now = CACurrentMediaTime()
        if now - lastDragEmitTime >= 0.012 {
            lastDragEmitTime = now
            onEmit?("\(actionPrefix):mouse_drag", String(format: "%.2f,%.2f,%.4f,%.4f", dx, dy, nx, ny), Int64(fl))
        }
    }

    public override func mouseUp(with event: NSEvent) {
        let (nx, ny) = normalized(event)
        let fl = modFlags(event, button: 0)
        onEvent?(BSKMetalSurfaceEvent(kind: BSKMetalSurfaceEvent.kindMouseUp, flags: fl, a: nx, b: ny, c: 0, d: 0))
        onEmit?("\(actionPrefix):mouse_up", String(format: "%.4f,%.4f", nx, ny), Int64(fl))
    }

    public override func scrollWheel(with event: NSEvent) {
        let dy = Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 0.15 : 1.0)
        let dx = Double(event.scrollingDeltaX) * (event.hasPreciseScrollingDeltas ? 0.15 : 1.0)
        onEvent?(BSKMetalSurfaceEvent(kind: BSKMetalSurfaceEvent.kindScroll, flags: 0, a: dx, b: dy, c: 0, d: 0))
        onEmit?("\(actionPrefix):scroll", String(format: "%.3f,%.3f", dx, dy), 0)
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            tickTimer?.invalidate()
            tickTimer = nil
        }
    }
}

// MARK: - Surface Registry & SwiftUI Representable

@MainActor
public final class BSKMetalSurfaceRegistry {
    public static let shared = BSKMetalSurfaceRegistry()
    private var views: [String: BSKMetalSurfaceNSView] = [:]
    private var queues: [String: [BSKMetalSurfaceEvent]] = [:]

    private init() {}

    public func normalizedId(_ raw: String) -> String {
        raw.isEmpty ? "surface" : raw
    }

    public func register(id: String, view: BSKMetalSurfaceNSView) {
        let key = normalizedId(id)
        views[key] = view
    }

    public func view(id: String) -> BSKMetalSurfaceNSView? {
        views[normalizedId(id)]
    }

    public func enqueue(id: String, event: BSKMetalSurfaceEvent) {
        let key = normalizedId(id)
        var q = queues[key] ?? []
        if let last = q.last, last.kind == event.kind {
            if event.kind == BSKMetalSurfaceEvent.kindMouseDrag {
                var m = last
                m.a += event.a
                m.b += event.b
                m.c = event.c
                m.d = event.d
                q[q.count - 1] = m
                queues[key] = q
                return
            } else if event.kind == BSKMetalSurfaceEvent.kindResize || event.kind == BSKMetalSurfaceEvent.kindTick {
                q[q.count - 1] = event
                queues[key] = q
                return
            }
        }
        q.append(event)
        queues[key] = q
    }

    public func pop(id: String) -> BSKMetalSurfaceEvent? {
        let key = normalizedId(id)
        guard var q = queues[key], !q.isEmpty else { return nil }
        let first = q.removeFirst()
        queues[key] = q
        return first
    }
}

struct BSKMetalSurfaceSwiftUIView: NSViewRepresentable {
    let surfaceId: String
    let action: String
    let store: BSKStore<BSKWindow>

    func makeNSView(context: Context) -> BSKMetalSurfaceNSView {
        let key = BSKMetalSurfaceRegistry.shared.normalizedId(surfaceId)
        let view = BSKMetalSurfaceNSView(frame: .zero)
        view.surfaceId = key
        view.actionPrefix = action.isEmpty ? key : action
        view.onEvent = { ev in
            BSKMetalSurfaceRegistry.shared.enqueue(id: key, event: ev)
        }
        view.onEmit = { [weak store] act, val, num in
            store?.send(act, value: val, number: num)
        }
        BSKMetalSurfaceRegistry.shared.register(id: key, view: view)
        return view
    }

    func updateNSView(_ nsView: BSKMetalSurfaceNSView, context: Context) {
        let key = BSKMetalSurfaceRegistry.shared.normalizedId(surfaceId)
        let nextPrefix = action.isEmpty ? key : action
        if nsView.actionPrefix != nextPrefix {
            nsView.actionPrefix = nextPrefix
        }
    }
}

// MARK: - Flat C-ABI (@_cdecl("bsk_surface_*")) Exports

private func decodeSurfaceId(_ ptr: UnsafePointer<UInt8>?, _ len: Int) -> String {
    guard let ptr, len > 0 else { return "surface" }
    return String(decoding: UnsafeBufferPointer(start: ptr, count: len), as: UTF8.self)
}

@_cdecl("bsk_surface_ns_view")
public func bsk_surface_ns_view(_ idPtr: UnsafePointer<UInt8>?, _ idLen: Int) -> UInt64 {
    autoreleasepool {
        let id = decodeSurfaceId(idPtr, idLen)
        return MainActor.assumeIsolated {
            BSKMetalSurfaceRegistry.shared.view(id: id)?.nsViewPointer ?? 0
        }
    }
}

@_cdecl("bsk_surface_metal_layer")
public func bsk_surface_metal_layer(_ idPtr: UnsafePointer<UInt8>?, _ idLen: Int) -> UInt64 {
    autoreleasepool {
        let id = decodeSurfaceId(idPtr, idLen)
        return MainActor.assumeIsolated {
            BSKMetalSurfaceRegistry.shared.view(id: id)?.metalLayerPointer ?? 0
        }
    }
}

@_cdecl("bsk_surface_drawable_size")
public func bsk_surface_drawable_size(
    _ idPtr: UnsafePointer<UInt8>?,
    _ idLen: Int,
    _ outW: UnsafeMutablePointer<UInt32>?,
    _ outH: UnsafeMutablePointer<UInt32>?
) -> UInt8 {
    autoreleasepool {
        let id = decodeSurfaceId(idPtr, idLen)
        let sz: (UInt32, UInt32)? = MainActor.assumeIsolated {
            BSKMetalSurfaceRegistry.shared.view(id: id)?.pixelSize
        }
        guard let sz else { return 0 }
        outW?.pointee = sz.0
        outH?.pointee = sz.1
        return 1
    }
}

@_cdecl("bsk_surface_set_tick")
public func bsk_surface_set_tick(_ idPtr: UnsafePointer<UInt8>?, _ idLen: Int, _ fps: UInt32) {
    autoreleasepool {
        let id = decodeSurfaceId(idPtr, idLen)
        MainActor.assumeIsolated {
            BSKMetalSurfaceRegistry.shared.view(id: id)?.setTickFPS(fps)
        }
    }
}

@_cdecl("bsk_surface_poll_event")
public func bsk_surface_poll_event(
    _ idPtr: UnsafePointer<UInt8>?,
    _ idLen: Int,
    _ outEv: UnsafeMutableRawPointer?
) -> UInt8 {
    autoreleasepool {
        let id = decodeSurfaceId(idPtr, idLen)
        let ev: BSKMetalSurfaceEvent? = MainActor.assumeIsolated {
            BSKMetalSurfaceRegistry.shared.pop(id: id)
        }
        guard let ev else { return 0 }
        if let outEv {
            ev.write(to: outEv)
        }
        return 1
    }
}
