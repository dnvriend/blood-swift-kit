import AppKit
import Foundation
import SwiftUI

/// Window and menu configuration for a BloodSwiftKit-hosted macOS app.
public struct BSKWindowConfig: Sendable {
    public var appName: String
    public var title: String
    public var width: CGFloat
    public var height: CGFloat
    public var minWidth: CGFloat
    public var minHeight: CGFloat
    public var useAquaAppearance: Bool
    public var menuBarOnly: Bool

    public init(
        appName: String = "Blood App",
        title: String = "Blood App",
        width: CGFloat = 1120,
        height: CGFloat = 720,
        minWidth: CGFloat = 640,
        minHeight: CGFloat = 420,
        useAquaAppearance: Bool = false,
        menuBarOnly: Bool = false
    ) {
        self.appName = appName
        self.title = title
        self.width = width
        self.height = height
        self.minWidth = minWidth
        self.minHeight = minHeight
        self.useAquaAppearance = useAquaAppearance
        self.menuBarOnly = menuBarOnly
    }
}

/// Callback used by Swift views to push events back into Blood's event loop.
public typealias BSKEmit = @MainActor (_ action: String, _ value: String, _ number: Int64) -> Void

/// Protocol implemented by apps (SwiftUI or hybrid AppKit+SwiftUI) hosted by BloodSwiftKit.
@MainActor
public protocol BSKAppHandler: AnyObject {
    var windowConfig: BSKWindowConfig { get }
    func makeContentView(emit: @escaping BSKEmit) -> NSView
    func present(data: Data, window: NSWindow)
    func canClose() -> Bool
    func willClose()
}

public extension BSKAppHandler {
    func canClose() -> Bool { true }
    func willClose() {}
}

/// Observable store for pure SwiftUI apps: Blood pushes typed `State` snapshots,
/// and SwiftUI views emit typed `BSKEvent` or custom `Encodable` events back.
@MainActor
public final class BSKStore<State: Decodable>: ObservableObject {
    @Published public var state: State
    private var emitHandler: BSKEmit?
    private var rawEmitHandler: ((Data) -> Void)?

    public init(initial: State) {
        self.state = initial
    }

    internal func bind(emit: @escaping BSKEmit, rawEmit: @escaping (Data) -> Void) {
        self.emitHandler = emit
        self.rawEmitHandler = rawEmit
    }

    public func send(_ action: String, value: String = "", number: Int64 = 0) {
        emitHandler?(action, value, number)
    }

    public func send<E: Encodable>(_ event: E) {
        rawEmitHandler?(BSKWire.encode(event))
    }

    public func apply(_ data: Data) {
        if let decoded = try? BSKWire.decode(State.self, from: data) {
            self.state = decoded
        }
    }
}

/// Convenience handler that mounts any SwiftUI root `View` backed by a `BSKStore<State>`.
@MainActor
public final class BSKSwiftUIHandler<State: Decodable, Content: View>: BSKAppHandler {
    public let windowConfig: BSKWindowConfig
    public let store: BSKStore<State>
    private let rootBuilder: (BSKStore<State>) -> Content
    private let titleBuilder: ((State) -> String)?

    public init(
        config: BSKWindowConfig,
        initial: State,
        title: ((State) -> String)? = nil,
        @ViewBuilder rootView: @escaping (BSKStore<State>) -> Content
    ) {
        self.windowConfig = config
        self.store = BSKStore(initial: initial)
        self.titleBuilder = title
        self.rootBuilder = rootView
    }

    public func makeContentView(emit: @escaping BSKEmit) -> NSView {
        store.bind(emit: emit, rawEmit: { data in
            BSKHost.shared.enqueueRaw(data)
        })
        return NSHostingView(rootView: rootBuilder(store))
    }

    public func present(data: Data, window: NSWindow) {
        store.apply(data)
        if let titleBuilder {
            window.title = titleBuilder(store.state)
        }
    }
}

/// Per-slot state for multi-item macOS top-right menu bar icons (`NSStatusItem` + `NSPopover`).
@MainActor
private final class BSKStatusSlot: NSObject {
    let slotId: String
    let isLegacySingle: Bool
    let statusItem: NSStatusItem
    var installedItem: BSKStatusItem?
    var menuBindings: [Int: BSKMenuItem] = [:]
    var popover: NSPopover?
    var popoverSize: NSSize = NSSize(width: 380, height: 520)
    var menu: NSMenu?
    var clickAction: String = ""

    init(slotId: String, isLegacySingle: Bool, statusItem: NSStatusItem) {
        self.slotId = slotId
        self.isLegacySingle = isLegacySingle
        self.statusItem = statusItem
        super.init()
    }

    @objc func handleClick(_ sender: Any?) {
        BSKHost.shared.handleStatusSlotClick(slotId: slotId, sender: sender)
    }

    @objc func handleMenuItem(_ sender: NSMenuItem) {
        BSKHost.shared.handleStatusSlotMenuItem(slotId: slotId, tag: sender.tag)
    }
}

/// Central macOS AppKit/SwiftUI host owned by the main thread and driven by Blood via `@_cdecl`.
@MainActor
public final class BSKHost: NSObject, NSApplicationDelegate, NSWindowDelegate {
    public static let shared = BSKHost()

    public private(set) var window: NSWindow?
    public private(set) var handler: BSKAppHandler?
    public let queue = BSKEventQueue()
    public var updating = false
    public var closed = false
    public var captureKeys = false
    public var pollIntervalMs: UInt64 = 300 {
        didSet {
            if pollIntervalMs != oldValue {
                nextPollDeadline = pollIntervalMs > 0
                    ? Date(timeIntervalSinceNow: Double(pollIntervalMs) / 1000.0)
                    : nil
            }
        }
    }
    internal var nextPollDeadline: Date?
    private var installedMenus: [BSKMenu] = []
    private var menuBindings: [Int: BSKMenuItem] = [:]
    private var statusSlots: [String: BSKStatusSlot] = [:]
    private var statusSlotOrder: [String] = []
    private var menuBarOnlyMode: Bool = false
    private var floatingPanels: [String: NSPanel] = [:]
    private var currentAppearance: String = "dark"
    private var registeredSlug: String = ""
    public var lastResultData: Data = Data()

    private override init() {
        super.init()
    }

    /// Register a custom `BSKAppHandler` before Blood calls `bsk_present`.
    public func register(_ handler: BSKAppHandler) {
        self.handler = handler
    }

    /// Convenience registration for pure SwiftUI apps.
    public func registerSwiftUI<State: Decodable, Content: View>(
        config: BSKWindowConfig,
        initial: State,
        title: ((State) -> String)? = nil,
        @ViewBuilder rootView: @escaping (BSKStore<State>) -> Content
    ) {
        register(BSKSwiftUIHandler(config: config, initial: initial, title: title, rootView: rootView))
    }

    public func emit(_ action: String, value: String = "", number: Int64 = 0) {
        guard !updating else { return }
        queue.pushEvent(BSKEvent(action: action, value: value, number: number))
    }

    public func enqueueRaw(_ data: Data) {
        guard !updating else { return }
        queue.push(data)
    }

    public func ensureOpen() {
        if window != nil { return }
        closed = false
        let config = handler?.windowConfig ?? BSKWindowConfig()

        let app = NSApplication.shared
        app.delegate = self
        menuBarOnlyMode = config.menuBarOnly
        app.setActivationPolicy(menuBarOnlyMode ? .accessory : .regular)
        installStandardMenus(appName: config.appName)
        app.finishLaunching()

        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let w = max(config.minWidth, min(config.width, visible.size.width - 40))
        let h = max(config.minHeight, min(config.height, visible.size.height - 60))

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: w, height: h),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.isReleasedWhenClosed = false
        win.title = config.title
        win.contentMinSize = NSSize(width: config.minWidth, height: config.minHeight)
        if config.useAquaAppearance {
            win.appearance = NSAppearance(named: .aqua)
        }
        win.delegate = self

        if let handler {
            win.contentView = handler.makeContentView { [weak self] action, value, number in
                self?.emit(action, value: value, number: number)
            }
        }

        self.window = win
        let slug = slugify(config.appName)
        let autosaveName = "BSKWindow.\(slug)"
        win.setFrameAutosaveName(autosaveName)
        if !win.setFrameUsingName(autosaveName) {
            win.center()
        }
        if !menuBarOnlyMode {
            win.makeKeyAndOrderFront(nil)
            app.activate(ignoringOtherApps: true)
        }
        registerLiveApp(appName: config.appName, title: win.title, size: win.frame.size)
        emitContentSize(win)
    }

    private func emitContentSize(_ win: NSWindow) {
        let size = win.contentLayoutRect.size
        let w = Int(size.width.rounded())
        let h = Int(size.height.rounded())
        let isFull: Int64 = win.styleMask.contains(.fullScreen) ? 1 : 0
        if w > 0 && h > 0 {
            queue.pushEvent(BSKEvent(action: "window_resize", value: "\(w):\(h)", number: isFull))
        }
    }

    public func windowDidResize(_ notification: Notification) {
        guard let win = window, !updating else { return }
        let size = win.contentLayoutRect.size
        let w = Int(size.width.rounded())
        let h = Int(size.height.rounded())
        let isFull: Int64 = win.styleMask.contains(.fullScreen) ? 1 : 0
        emit("window_resize", value: "\(w):\(h)", number: isFull)
    }

    public func windowDidEnterFullScreen(_ notification: Notification) {
        guard let win = window else { return }
        emitContentSize(win)
    }

    public func windowDidExitFullScreen(_ notification: Notification) {
        guard let win = window else { return }
        emitContentSize(win)
    }

    public func present(data: Data) {
        ensureOpen()
        guard let window else { return }
        updating = true
        defer { updating = false }
        handler?.present(data: data, window: window)
        let appName = handler?.windowConfig.appName ?? "blood-app"
        registerLiveApp(appName: appName, title: window.title, size: window.frame.size)
    }

    /// Capture the active `NSWindow` (or visible menu-bar `NSPopover` / floating `NSPanel`) directly to a PNG file.
    public func captureWindowPNG(to path: String) -> Bool {
        let targetView: NSView?
        if let activePop = statusSlots.values.compactMap(\.popover).first(where: { $0.isShown }),
           let pv = activePop.contentViewController?.view {
            targetView = pv
        } else if let panel = floatingPanels.values.first(where: { $0.isVisible }),
                  let pv = panel.contentView?.superview ?? panel.contentView {
            targetView = pv
        } else {
            targetView = window?.contentView?.superview ?? window?.contentView
        }
        guard let targetView else {
            return false
        }
        targetView.layoutSubtreeIfNeeded()
        let bounds = targetView.bounds
        guard bounds.width > 0, bounds.height > 0,
              let rep = targetView.bitmapImageRepForCachingDisplay(in: bounds) else {
            return false
        }
        targetView.cacheDisplay(in: bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else {
            return false
        }
        let url = URL(fileURLWithPath: path)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try png.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private func slugify(_ name: String) -> String {
        let lower = name.lowercased()
        let mapped = lower.map { ch -> Character in
            (ch.isLetter || ch.isNumber) ? ch : "-"
        }
        let s = String(mapped).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return s.isEmpty ? "blood-app" : s
    }

    private func registerLiveApp(appName: String, title: String, size: NSSize) {
        let dir = "/tmp/bsk-apps"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let slug = slugify(appName)
        registeredSlug = slug
        let pid = ProcessInfo.processInfo.processIdentifier
        let meta: [String: Any] = [
            "slug": slug,
            "app_name": appName,
            "title": title,
            "pid": pid,
            "width": Int(size.width.rounded()),
            "height": Int(size.height.rounded()),
        ]
        if let data = try? JSONSerialization.data(withJSONObject: meta, options: [.sortedKeys]) {
            try? data.write(to: URL(fileURLWithPath: "\(dir)/\(slug).json"), options: .atomic)
        }
    }

    private func unregisterLiveApp() {
        guard !registeredSlug.isEmpty else { return }
        let dir = "/tmp/bsk-apps"
        try? FileManager.default.removeItem(atPath: "\(dir)/\(registeredSlug).json")
        try? FileManager.default.removeItem(atPath: "\(dir)/\(registeredSlug).screenshot.req")
        registeredSlug = ""
    }

    private func checkScreenshotRequest() {
        guard !registeredSlug.isEmpty else { return }
        let dir = "/tmp/bsk-apps"
        let reqPath = "\(dir)/\(registeredSlug).screenshot.req"
        guard FileManager.default.fileExists(atPath: reqPath),
              let outPath = try? String(contentsOfFile: reqPath, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines),
              !outPath.isEmpty else {
            return
        }
        try? FileManager.default.removeItem(atPath: reqPath)
        let ok = captureWindowPNG(to: outPath)
        let size = window?.frame.size ?? .zero
        let resp: [String: Any] = [
            "ok": ok,
            "slug": registeredSlug,
            "path": outPath,
            "width": Int(size.width.rounded()),
            "height": Int(size.height.rounded()),
        ]
        if let data = try? JSONSerialization.data(withJSONObject: resp, options: [.sortedKeys]) {
            try? data.write(to: URL(fileURLWithPath: "\(dir)/\(registeredSlug).screenshot.done"), options: .atomic)
        }
    }

    public func pumpNextEvent() -> UInt64 {
        let interval = pollIntervalMs > 0 ? Double(pollIntervalMs) / 1000.0 : 60.0
        let maxDeadline = Date(timeIntervalSinceNow: interval)
        if nextPollDeadline == nil || (nextPollDeadline! > maxDeadline) {
            nextPollDeadline = maxDeadline
        }
        while !closed && queue.isEmpty {
            autoreleasepool {
                NSApp.updateWindows()
                if pollIntervalMs > 0, let deadline = nextPollDeadline, deadline.timeIntervalSinceNow <= 0 {
                    checkScreenshotRequest()
                    queue.pushEvent(BSKEvent(action: "poll", value: "", number: 0))
                    nextPollDeadline = Date(timeIntervalSinceNow: interval)
                    return
                }
                let until = nextPollDeadline ?? Date(timeIntervalSinceNow: interval)
                if let event = NSApp.nextEvent(
                    matching: .any,
                    until: until,
                    inMode: .default,
                    dequeue: true
                ) {
                    if captureKeys && event.type == .keyDown && handleCapturedKeyDown(event) {
                        return
                    }
                    NSApp.sendEvent(event)
                }
            }
        }
        return closed ? 0 : queue.peekLength()
    }

    private func handleCapturedKeyDown(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        // Always let Command shortcuts go through native macOS NSMenu handling.
        if flags.contains(.command) {
            return false
        }
        let responder = window?.firstResponder
        let inTextInput = (responder is NSTextView) || (responder is NSTextField)
        let keyName = mapKeyDownName(event)
        guard !keyName.isEmpty else { return false }
        // When typing inside a text field (e.g. fuzzy sample search), only intercept Escape or Ctrl combos.
        if inTextInput {
            if keyName != "Escape" && !flags.contains(.control) {
                return false
            }
        }
        var modBits: Int64 = 0
        if flags.contains(.shift) { modBits |= 1 }
        if flags.contains(.control) { modBits |= 2 }
        if flags.contains(.option) { modBits |= 4 }
        queue.pushEvent(BSKEvent(action: "key_down", value: keyName, number: modBits))
        return true
    }

    private func mapKeyDownName(_ event: NSEvent) -> String {
        switch event.keyCode {
        case 49: return "Space"
        case 36, 76: return "Return"
        case 48: return "Tab"
        case 53: return "Escape"
        case 51: return "Backspace"
        case 123: return "ArrowLeft"
        case 124: return "ArrowRight"
        case 125: return "ArrowDown"
        case 126: return "ArrowUp"
        default:
            if let chars = event.characters, !chars.isEmpty {
                return chars
            }
            return event.charactersIgnoringModifiers ?? ""
        }
    }

    public func closeWindow() {
        for (_, slot) in statusSlots {
            slot.popover?.performClose(nil)
            NSStatusBar.system.removeStatusItem(slot.statusItem)
        }
        statusSlots.removeAll()
        statusSlotOrder.removeAll()
        menuBarOnlyMode = false
        if let win = window {
            win.close()
        } else {
            closed = true
        }
    }

    public func resetForTesting() {
        window?.delegate = nil
        window?.orderOut(nil)
        window = nil
        queue.clear()
        updating = false
        closed = false
        captureKeys = false
        menuBarOnlyMode = false
        nextPollDeadline = nil
        installedMenus = []
        menuBindings = [:]
        for (_, slot) in statusSlots {
            slot.popover?.performClose(nil)
            NSStatusBar.system.removeStatusItem(slot.statusItem)
        }
        statusSlots.removeAll()
        statusSlotOrder.removeAll()
        for (_, p) in floatingPanels {
            p.orderOut(nil)
        }
        floatingPanels.removeAll()
        unregisterLiveApp()
        lastResultData = Data()
    }

    /// Apply native macOS Light / Dark / System appearance to main window and floating panels.
    public func syncAppearance(_ mode: String) {
        currentAppearance = mode
        let nsAppAppearance: NSAppearance? = {
            switch mode.lowercased() {
            case "light": return NSAppearance(named: .aqua)
            case "system", "auto": return nil
            default: return NSAppearance(named: .darkAqua)
            }
        }()
        window?.appearance = nsAppAppearance
        for (_, slot) in statusSlots {
            slot.popover?.appearance = nsAppAppearance
        }
        for (_, panel) in floatingPanels {
            panel.appearance = nsAppAppearance
        }
    }

    /// Synchronize native macOS floating utility panels (`NSPanel`) from Blood's `Window.panels`.
    public func syncPanels(_ panels: [BSKPanel], store: BSKStore<BSKWindow>) {
        let wantedIds = Set(panels.map { $0.id })
        for (id, panel) in floatingPanels where !wantedIds.contains(id) {
            panel.orderOut(nil)
            floatingPanels.removeValue(forKey: id)
        }
        for spec in panels {
            if let existing = floatingPanels[spec.id] {
                existing.title = spec.title
                if !existing.isVisible {
                    existing.makeKeyAndOrderFront(nil)
                    NSApp.activate(ignoringOtherApps: true)
                }
            } else {
                let panel = NSPanel(
                    contentRect: NSRect(x: 0, y: 0, width: max(220, spec.width), height: max(180, spec.height)),
                    styleMask: [.titled, .closable, .resizable, .utilityWindow],
                    backing: .buffered,
                    defer: false
                )
                panel.isReleasedWhenClosed = false
                panel.title = spec.title
                panel.isFloatingPanel = true
                panel.hidesOnDeactivate = false
                panel.appearance = window?.appearance ?? NSAppearance(named: .darkAqua)
                panel.delegate = self
                panel.contentView = NSHostingView(rootView: BSKPanelRootView(panelId: spec.id, store: store))
                panel.center()
                panel.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
                floatingPanels[spec.id] = panel
            }
        }
    }

    /// Render a crisp Retina full-color pie/donut `NSImage` for the macOS top-right menu bar.
    public static func renderPieIcon(slices: [BSKPieSlice], donut: Bool = false, size: CGFloat = 18.0) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let inset: CGFloat = 1.25
            let pieRect = rect.insetBy(dx: inset, dy: inset)
            let center = NSPoint(x: pieRect.midX, y: pieRect.midY)
            let radius = min(pieRect.width, pieRect.height) * 0.5

            let positive = slices.filter { $0.value > 0.0 }
            let total = positive.reduce(0.0) { $0 + $1.value }

            if total <= 0.0 {
                let ring = NSBezierPath(ovalIn: pieRect.insetBy(dx: 1.0, dy: 1.0))
                ring.lineWidth = 2.0
                NSColor.secondaryLabelColor.withAlphaComponent(0.75).setStroke()
                ring.stroke()
                return true
            }

            // Subtle dark backing for legibility on both light and dark macOS menu bars.
            NSColor.black.withAlphaComponent(0.24).setFill()
            NSBezierPath(ovalIn: pieRect).fill()

            let fallbackPalette: [NSColor] = [
                NSColor(srgbRed: 0.22, green: 0.74, blue: 0.97, alpha: 1.0), // sky blue
                NSColor(srgbRed: 0.13, green: 0.77, blue: 0.37, alpha: 1.0), // emerald
                NSColor(srgbRed: 0.94, green: 0.27, blue: 0.27, alpha: 1.0), // red
                NSColor(srgbRed: 0.96, green: 0.62, blue: 0.04, alpha: 1.0), // amber
                NSColor(srgbRed: 0.58, green: 0.64, blue: 0.72, alpha: 1.0), // slate
            ]

            if positive.count == 1 {
                let col = BSKColors.resolveNSColor(positive[0].color) ?? fallbackPalette[0]
                col.setFill()
                NSBezierPath(ovalIn: pieRect).fill()
            } else {
                var startAngle: Double = 90.0
                for (idx, slice) in positive.enumerated() {
                    let sweep = (slice.value / total) * 360.0
                    let endAngle = startAngle - sweep
                    let wedge = NSBezierPath()
                    wedge.move(to: center)
                    wedge.appendArc(
                        withCenter: center,
                        radius: radius,
                        startAngle: CGFloat(startAngle),
                        endAngle: CGFloat(endAngle),
                        clockwise: true
                    )
                    wedge.close()
                    let col = BSKColors.resolveNSColor(slice.color) ?? fallbackPalette[idx % fallbackPalette.count]
                    col.setFill()
                    wedge.fill()
                    startAngle = endAngle
                }
                // Crisp thin slice separators so adjacent segments remain distinct at 18pt.
                var sepAngle: Double = 90.0
                NSColor.black.withAlphaComponent(0.45).setStroke()
                for slice in positive {
                    let rad = sepAngle * Double.pi / 180.0
                    let sep = NSBezierPath()
                    sep.lineWidth = 0.7
                    sep.move(to: center)
                    sep.line(to: NSPoint(x: center.x + CGFloat(cos(rad)) * radius, y: center.y + CGFloat(sin(rad)) * radius))
                    sep.stroke()
                    sepAngle -= (slice.value / total) * 360.0
                }
            }

            if donut {
                let holeR = radius * 0.42
                let holeRect = NSRect(x: center.x - holeR, y: center.y - holeR, width: holeR * 2, height: holeR * 2)
                NSGraphicsContext.current?.saveGraphicsState()
                NSGraphicsContext.current?.compositingOperation = .copy
                NSColor.clear.setFill()
                NSBezierPath(ovalIn: holeRect).fill()
                NSGraphicsContext.current?.restoreGraphicsState()
            }

            let rim = NSBezierPath(ovalIn: pieRect)
            rim.lineWidth = 0.6
            NSColor.white.withAlphaComponent(0.28).setStroke()
            rim.stroke()
            return true
        }
        img.isTemplate = false
        return img
    }

    /// Render a crisp Retina sparkline / area chart `NSImage` for the macOS top-right menu bar.
    public static func renderSparklineIcon(
        values: [Double],
        colorHex: String = "#38BDF8",
        color2Hex: String = "",
        dual: Bool = false,
        width: CGFloat = 30.0,
        height: CGFloat = 18.0
    ) -> NSImage {
        let img = NSImage(size: NSSize(width: width, height: height), flipped: false) { rect in
            let padX: CGFloat = 1.5
            let padY: CGFloat = 2.0
            let box = NSRect(x: padX, y: padY, width: rect.width - padX * 2, height: rect.height - padY * 2)

            // Subtle dark pill background
            let bgPath = NSBezierPath(roundedRect: box, xRadius: 3.0, yRadius: 3.0)
            NSColor.black.withAlphaComponent(0.24).setFill()
            bgPath.fill()

            let primaryCol = BSKColors.resolveNSColor(colorHex) ?? NSColor(srgbRed: 0.22, green: 0.74, blue: 0.97, alpha: 1.0)
            let secondaryCol = BSKColors.resolveNSColor(color2Hex) ?? NSColor(srgbRed: 0.96, green: 0.62, blue: 0.04, alpha: 1.0)

            func drawSeries(_ series: [Double], color: NSColor, fillAlpha: CGFloat) {
                guard !series.isEmpty else { return }
                let count = series.count
                let maxVal = max(100.0, series.max() ?? 100.0)
                let line = NSBezierPath()
                let fill = NSBezierPath()
                for (i, raw) in series.enumerated() {
                    let clamped = min(maxVal, max(0.0, raw))
                    let x = count > 1
                        ? box.minX + 1.0 + (CGFloat(i) / CGFloat(count - 1)) * (box.width - 2.0)
                        : box.midX
                    let y = box.minY + 1.0 + CGFloat(clamped / maxVal) * (box.height - 2.0)
                    let pt = NSPoint(x: x, y: y)
                    if i == 0 {
                        line.move(to: pt)
                        fill.move(to: NSPoint(x: x, y: box.minY + 0.5))
                        fill.line(to: pt)
                    } else {
                        line.line(to: pt)
                        fill.line(to: pt)
                    }
                    if i == count - 1 {
                        fill.line(to: NSPoint(x: x, y: box.minY + 0.5))
                        fill.close()
                    }
                }
                if count > 1 {
                    color.withAlphaComponent(fillAlpha).setFill()
                    fill.fill()
                    line.lineWidth = 1.25
                    line.lineJoinStyle = .round
                    line.lineCapStyle = .round
                    color.setStroke()
                    line.stroke()
                } else {
                    let dot = NSBezierPath(ovalIn: NSRect(x: box.midX - 1.5, y: box.midY - 1.5, width: 3, height: 3))
                    color.setFill()
                    dot.fill()
                }
            }

            if dual && values.count >= 4 {
                let half = values.count / 2
                drawSeries(Array(values[0..<half]), color: primaryCol, fillAlpha: 0.28)
                drawSeries(Array(values[half..<values.count]), color: secondaryCol, fillAlpha: 0.22)
            } else {
                drawSeries(values.isEmpty ? [0.0, 0.0] : values, color: primaryCol, fillAlpha: 0.30)
            }

            NSColor.white.withAlphaComponent(0.22).setStroke()
            bgPath.lineWidth = 0.6
            bgPath.stroke()
            return true
        }
        img.isTemplate = false
        return img
    }

    /// Render crisp Retina vertical bars (e.g., per-core CPU or multi-channel meter) for the macOS menu bar.
    public static func renderBarsIcon(
        values: [Double],
        colorHex: String = "#38BDF8",
        height: CGFloat = 18.0
    ) -> NSImage {
        let count = max(1, min(20, values.count))
        let barW: CGFloat = count <= 6 ? 3.0 : (count <= 12 ? 2.2 : 1.8)
        let gap: CGFloat = count <= 10 ? 1.2 : 0.8
        let totalW = max(20.0, CGFloat(count) * barW + CGFloat(max(0, count - 1)) * gap + 5.0)
        let img = NSImage(size: NSSize(width: totalW, height: height), flipped: false) { rect in
            let box = rect.insetBy(dx: 1.0, dy: 2.0)
            let bgPath = NSBezierPath(roundedRect: box, xRadius: 2.5, yRadius: 2.5)
            NSColor.black.withAlphaComponent(0.24).setFill()
            bgPath.fill()

            let baseCol = BSKColors.resolveNSColor(colorHex)
            var x = box.minX + 1.5
            let innerH = box.height - 2.0
            for i in 0..<count {
                let raw = i < values.count ? values[i] : 0.0
                let pct = min(100.0, max(4.0, raw))
                let h = max(1.5, innerH * CGFloat(pct / 100.0))
                let col: NSColor
                if let custom = baseCol {
                    col = raw >= 85.0 ? NSColor(srgbRed: 0.94, green: 0.27, blue: 0.27, alpha: 1.0) : custom
                } else if raw >= 85.0 {
                    col = NSColor(srgbRed: 0.94, green: 0.27, blue: 0.27, alpha: 1.0)
                } else if raw >= 65.0 {
                    col = NSColor(srgbRed: 0.96, green: 0.62, blue: 0.04, alpha: 1.0)
                } else {
                    col = NSColor(srgbRed: 0.22, green: 0.74, blue: 0.97, alpha: 1.0)
                }
                let barRect = NSRect(x: x, y: box.minY + 1.0, width: barW, height: h)
                col.setFill()
                NSBezierPath(roundedRect: barRect, xRadius: 0.7, yRadius: 0.7).fill()
                x += barW + gap
            }

            NSColor.white.withAlphaComponent(0.22).setStroke()
            bgPath.lineWidth = 0.6
            bgPath.stroke()
            return true
        }
        img.isTemplate = false
        return img
    }

    /// Render crisp 2-line stacked monospaced text (e.g., Network `↓ 4.2M` / `↑ 0.8M` or `CPU 18%` / `MEM 62%`).
    public static func renderDualLabelIcon(
        topText: String,
        bottomText: String,
        colorHex: String = "",
        color2Hex: String = "",
        height: CGFloat = 20.0
    ) -> NSImage {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 9.0, weight: .semibold)
        let topCol = BSKColors.resolveNSColor(colorHex) ?? NSColor.labelColor
        let botCol = BSKColors.resolveNSColor(color2Hex) ?? NSColor.secondaryLabelColor
        let topAttr: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: topCol]
        let botAttr: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: botCol]
        let topStr = NSAttributedString(string: topText, attributes: topAttr)
        let botStr = NSAttributedString(string: bottomText, attributes: botAttr)
        let width = max(24.0, ceil(max(topStr.size().width, botStr.size().width)) + 4.0)

        let img = NSImage(size: NSSize(width: width, height: height), flipped: false) { rect in
            let topSz = topStr.size()
            let botSz = botStr.size()
            topStr.draw(at: NSPoint(x: rect.width - topSz.width - 2.0, y: rect.height - topSz.height - 0.5))
            botStr.draw(at: NSPoint(x: rect.width - botSz.width - 2.0, y: 0.5))
            return true
        }
        img.isTemplate = colorHex.isEmpty && color2Hex.isEmpty
        return img
    }

    /// Render a native Retina battery capsule with charge fill and charging indicator for the macOS menu bar.
    public static func renderBatteryIcon(pct: Double, charging: Bool, colorHex: String = "") -> NSImage {
        let width: CGFloat = 26.0
        let height: CGFloat = 18.0
        let clamped = min(100.0, max(0.0, pct))
        let img = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            let bodyRect = NSRect(x: 1.5, y: 4.0, width: 20.0, height: 10.0)
            let bodyPath = NSBezierPath(roundedRect: bodyRect, xRadius: 2.4, yRadius: 2.4)
            NSColor.labelColor.withAlphaComponent(0.85).setStroke()
            bodyPath.lineWidth = 1.1
            bodyPath.stroke()

            let nubRect = NSRect(x: bodyRect.maxX + 0.8, y: bodyRect.midY - 2.0, width: 1.8, height: 4.0)
            NSColor.labelColor.withAlphaComponent(0.75).setFill()
            NSBezierPath(roundedRect: nubRect, xRadius: 0.8, yRadius: 0.8).fill()

            let inner = bodyRect.insetBy(dx: 1.8, dy: 1.8)
            let fillW = inner.width * CGFloat(clamped / 100.0)
            if fillW > 0.5 {
                let fillCol: NSColor
                if let custom = BSKColors.resolveNSColor(colorHex) {
                    fillCol = custom
                } else if charging {
                    fillCol = NSColor(srgbRed: 0.13, green: 0.77, blue: 0.37, alpha: 1.0)
                } else if clamped <= 15.0 {
                    fillCol = NSColor(srgbRed: 0.94, green: 0.27, blue: 0.27, alpha: 1.0)
                } else if clamped <= 30.0 {
                    fillCol = NSColor(srgbRed: 0.96, green: 0.62, blue: 0.04, alpha: 1.0)
                } else {
                    fillCol = NSColor(srgbRed: 0.13, green: 0.77, blue: 0.37, alpha: 1.0)
                }
                fillCol.setFill()
                NSBezierPath(roundedRect: NSRect(x: inner.minX, y: inner.minY, width: fillW, height: inner.height), xRadius: 1.0, yRadius: 1.0).fill()
            }

            if charging {
                let bolt = NSBezierPath()
                let cx = bodyRect.midX
                let cy = bodyRect.midY
                bolt.move(to: NSPoint(x: cx + 1.0, y: cy + 3.6))
                bolt.line(to: NSPoint(x: cx - 2.0, y: cy - 0.3))
                bolt.line(to: NSPoint(x: cx + 0.2, y: cy - 0.3))
                bolt.line(to: NSPoint(x: cx - 1.0, y: cy - 3.6))
                bolt.line(to: NSPoint(x: cx + 2.0, y: cy + 0.3))
                bolt.line(to: NSPoint(x: cx - 0.2, y: cy + 0.3))
                bolt.close()
                NSColor.white.setFill()
                bolt.fill()
            }
            return true
        }
        img.isTemplate = false
        return img
    }

    /// Render a crisp Retina status dot with subtle halo ring for the macOS menu bar.
    public static func renderDotIcon(colorHex: String = "#22C55E", size: CGFloat = 14.0) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: 18.0), flipped: false) { rect in
            let col = BSKColors.resolveNSColor(colorHex) ?? NSColor(srgbRed: 0.13, green: 0.77, blue: 0.37, alpha: 1.0)
            let cx = rect.midX
            let cy = rect.midY
            let halo = NSRect(x: cx - 5.5, y: cy - 5.5, width: 11.0, height: 11.0)
            col.withAlphaComponent(0.26).setFill()
            NSBezierPath(ovalIn: halo).fill()

            let core = NSRect(x: cx - 3.6, y: cy - 3.6, width: 7.2, height: 7.2)
            col.setFill()
            NSBezierPath(ovalIn: core).fill()
            return true
        }
        img.isTemplate = false
        return img
    }

    /// Render a crisp 20x18pt Retina radial 240° tachometer arc gauge for the macOS menu bar.
    public static func renderTachometerIcon(pct: Double, colorHex: String = "") -> NSImage {
        let width: CGFloat = 20.0
        let height: CGFloat = 18.0
        let clamped = min(100.0, max(0.0, pct))
        let img = NSImage(size: NSSize(width: width, height: height), flipped: false) { rect in
            let center = NSPoint(x: rect.midX, y: rect.midY - 0.5)
            let radius: CGFloat = 6.8
            let startDeg: CGFloat = 210.0
            let fullEndDeg: CGFloat = -30.0
            let sweepDeg = CGFloat(clamped / 100.0) * 240.0
            let activeEndDeg = startDeg - sweepDeg

            // Subtle dark dial backing
            let dialRect = NSRect(x: center.x - radius - 1.2, y: center.y - radius - 1.2, width: (radius + 1.2) * 2.0, height: (radius + 1.2) * 2.0)
            NSColor.black.withAlphaComponent(0.22).setFill()
            NSBezierPath(ovalIn: dialRect).fill()

            // Background 240° track arc
            let track = NSBezierPath()
            track.appendArc(withCenter: center, radius: radius, startAngle: startDeg, endAngle: fullEndDeg, clockwise: true)
            track.lineWidth = 2.2
            track.lineCapStyle = .round
            NSColor.white.withAlphaComponent(0.24).setStroke()
            track.stroke()

            let activeCol: NSColor
            if let custom = BSKColors.resolveNSColor(colorHex) {
                activeCol = custom
            } else if clamped >= 85.0 {
                activeCol = NSColor(srgbRed: 0.94, green: 0.27, blue: 0.27, alpha: 1.0) // red
            } else if clamped >= 65.0 {
                activeCol = NSColor(srgbRed: 0.96, green: 0.62, blue: 0.04, alpha: 1.0) // amber
            } else if clamped >= 35.0 {
                activeCol = NSColor(srgbRed: 0.22, green: 0.74, blue: 0.97, alpha: 1.0) // cyan
            } else {
                activeCol = NSColor(srgbRed: 0.13, green: 0.77, blue: 0.37, alpha: 1.0) // green
            }

            // Active color-coded sweep arc
            if sweepDeg > 0.5 {
                let activeArc = NSBezierPath()
                activeArc.appendArc(withCenter: center, radius: radius, startAngle: startDeg, endAngle: activeEndDeg, clockwise: true)
                activeArc.lineWidth = 2.2
                activeArc.lineCapStyle = .round
                activeCol.setStroke()
                activeArc.stroke()
            }

            // Needle pointing to active angle
            let rad = Double(activeEndDeg) * Double.pi / 180.0
            let tip = NSPoint(
                x: center.x + CGFloat(cos(rad)) * (radius - 1.4),
                y: center.y + CGFloat(sin(rad)) * (radius - 1.4)
            )
            let needle = NSBezierPath()
            needle.move(to: center)
            needle.line(to: tip)
            needle.lineWidth = 1.35
            needle.lineCapStyle = .round
            NSColor.white.withAlphaComponent(0.92).setStroke()
            needle.stroke()

            // Center pivot dot
            let pivotRect = NSRect(x: center.x - 1.6, y: center.y - 1.6, width: 3.2, height: 3.2)
            activeCol.setFill()
            NSBezierPath(ovalIn: pivotRect).fill()
            return true
        }
        img.isTemplate = false
        return img
    }

    /// Render a crisp 22x18pt Retina dual vertical network activity arrow icon (`↓` RX / `↑` TX) for the macOS menu bar.
    public static func renderNetworkArrowsIcon(
        rxBps: Double,
        txBps: Double,
        colorHex: String = "",
        color2Hex: String = ""
    ) -> NSImage {
        let width: CGFloat = 22.0
        let height: CGFloat = 18.0
        let rxLit = rxBps > 512.0
        let txLit = txBps > 512.0
        let img = NSImage(size: NSSize(width: width, height: height), flipped: false) { rect in
            let box = rect.insetBy(dx: 1.0, dy: 2.0)
            let bgPath = NSBezierPath(roundedRect: box, xRadius: 3.0, yRadius: 3.0)
            NSColor.black.withAlphaComponent(0.22).setFill()
            bgPath.fill()

            let rxBase = BSKColors.resolveNSColor(colorHex) ?? NSColor(srgbRed: 0.22, green: 0.74, blue: 0.97, alpha: 1.0)
            let txBase = BSKColors.resolveNSColor(color2Hex) ?? NSColor(srgbRed: 0.13, green: 0.77, blue: 0.37, alpha: 1.0)
            let rxCol = rxLit ? rxBase : rxBase.withAlphaComponent(0.28)
            let txCol = txLit ? txBase : txBase.withAlphaComponent(0.28)

            // Left down-arrow (↓ RX) centered at x = 7.0
            let rxX: CGFloat = 7.0
            let downStem = NSBezierPath()
            downStem.move(to: NSPoint(x: rxX, y: 13.6))
            downStem.line(to: NSPoint(x: rxX, y: 7.4))
            downStem.lineWidth = 1.6
            downStem.lineCapStyle = .round
            rxCol.setStroke()
            downStem.stroke()

            let downHead = NSBezierPath()
            downHead.move(to: NSPoint(x: rxX, y: 4.3))
            downHead.line(to: NSPoint(x: rxX - 3.0, y: 8.1))
            downHead.line(to: NSPoint(x: rxX + 3.0, y: 8.1))
            downHead.close()
            rxCol.setFill()
            downHead.fill()

            // Right up-arrow (↑ TX) centered at x = 15.0
            let txX: CGFloat = 15.0
            let upStem = NSBezierPath()
            upStem.move(to: NSPoint(x: txX, y: 4.4))
            upStem.line(to: NSPoint(x: txX, y: 10.6))
            upStem.lineWidth = 1.6
            upStem.lineCapStyle = .round
            txCol.setStroke()
            upStem.stroke()

            let upHead = NSBezierPath()
            upHead.move(to: NSPoint(x: txX, y: 13.7))
            upHead.line(to: NSPoint(x: txX - 3.0, y: 9.9))
            upHead.line(to: NSPoint(x: txX + 3.0, y: 9.9))
            upHead.close()
            txCol.setFill()
            upHead.fill()

            NSColor.white.withAlphaComponent(0.20).setStroke()
            bgPath.lineWidth = 0.6
            bgPath.stroke()
            return true
        }
        img.isTemplate = false
        return img
    }

    private enum CompositePart {
        case image(NSImage)
        case text(String, String) // (string, optional colorHex)
    }

    /// Render multiple horizontal widget layers side-by-side with a 4pt gap into ONE crisp Retina `NSImage`.
    public static func renderCompositeIcon(layers: [BSKWidgetLayer]) -> NSImage {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        let layerGap: CGFloat = 4.0
        let inlineTitleGap: CGFloat = 2.5

        var segments: [(parts: [CompositePart], width: CGFloat, height: CGFloat)] = []
        segments.reserveCapacity(layers.count)

        func measureText(_ text: String) -> NSSize {
            let s = NSAttributedString(string: text, attributes: [.font: font])
            let sz = s.size()
            return NSSize(width: ceil(sz.width), height: ceil(sz.height))
        }

        for layer in layers {
            let kind = layer.kind.lowercased()
            var parts: [CompositePart] = []

            if kind == "text" {
                let txt = !layer.title.isEmpty ? layer.title : layer.top_text
                if !txt.isEmpty {
                    parts.append(.text(txt, layer.color))
                }
            } else {
                let renderedImg: NSImage?
                if kind == "sparkline" || kind == "dual_sparkline" {
                    renderedImg = renderSparklineIcon(
                        values: layer.values,
                        colorHex: layer.color.isEmpty ? "#38BDF8" : layer.color,
                        color2Hex: layer.color2,
                        dual: kind == "dual_sparkline"
                    )
                } else if kind == "bars" {
                    renderedImg = renderBarsIcon(values: layer.values, colorHex: layer.color)
                } else if kind == "pie" || kind == "donut" {
                    renderedImg = renderPieIcon(slices: layer.pie_slices, donut: kind == "donut" || layer.pie_donut, size: 18.0)
                } else if kind == "dual_label" {
                    renderedImg = renderDualLabelIcon(
                        topText: layer.top_text,
                        bottomText: layer.bottom_text,
                        colorHex: layer.color,
                        color2Hex: layer.color2
                    )
                } else if kind == "battery" {
                    let pct = layer.values.first ?? 100.0
                    let chg = (layer.values.count > 1 ? layer.values[1] : 0.0) > 0.5
                    renderedImg = renderBatteryIcon(pct: pct, charging: chg, colorHex: layer.color)
                } else if kind == "dot" {
                    renderedImg = renderDotIcon(colorHex: layer.color.isEmpty ? "#22C55E" : layer.color)
                } else if kind == "tachometer" {
                    renderedImg = renderTachometerIcon(pct: layer.values.first ?? 0.0, colorHex: layer.color)
                } else if kind == "network_arrows" {
                    let rx = layer.values.first ?? 0.0
                    let tx = layer.values.count > 1 ? layer.values[1] : 0.0
                    renderedImg = renderNetworkArrowsIcon(rxBps: rx, txBps: tx, colorHex: layer.color, color2Hex: layer.color2)
                } else if (kind == "symbol" || kind.isEmpty) && !layer.symbol.isEmpty {
                    let cfg = NSImage.SymbolConfiguration(pointSize: 13.0, weight: .medium)
                    if let base = NSImage(systemSymbolName: layer.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
                        if let tint = BSKColors.resolveNSColor(layer.color) {
                            let tinted = NSImage(size: base.size, flipped: false) { r in
                                base.draw(in: r)
                                tint.setFill()
                                r.fill(using: .sourceAtop)
                                return true
                            }
                            tinted.isTemplate = false
                            renderedImg = tinted
                        } else {
                            renderedImg = base
                        }
                    } else {
                        renderedImg = nil
                    }
                } else {
                    renderedImg = nil
                }

                if let renderedImg {
                    parts.append(.image(renderedImg))
                }
                if !layer.title.isEmpty {
                    parts.append(.text(layer.title, ""))
                }
            }

            guard !parts.isEmpty else { continue }
            var segW: CGFloat = 0.0
            var segH: CGFloat = 18.0
            for (idx, p) in parts.enumerated() {
                if idx > 0 { segW += inlineTitleGap }
                switch p {
                case .image(let im):
                    segW += im.size.width
                    segH = max(segH, im.size.height)
                case .text(let s, _):
                    let sz = measureText(s)
                    segW += sz.width
                    segH = max(segH, sz.height)
                }
            }
            segments.append((parts: parts, width: segW, height: segH))
        }

        if segments.isEmpty {
            let empty = NSImage(size: NSSize(width: 1.0, height: 18.0))
            empty.isTemplate = false
            return empty
        }

        let totalW = segments.reduce(0.0) { $0 + $1.width } + CGFloat(max(0, segments.count - 1)) * layerGap + 2.0
        let totalH = max(18.0, segments.map(\.height).max() ?? 18.0)

        let composite = NSImage(size: NSSize(width: ceil(totalW), height: ceil(totalH)), flipped: false) { rect in
            var x: CGFloat = 1.0
            for (sIdx, seg) in segments.enumerated() {
                if sIdx > 0 { x += layerGap }
                for (pIdx, part) in seg.parts.enumerated() {
                    if pIdx > 0 { x += inlineTitleGap }
                    switch part {
                    case .image(let im):
                        let y = floor((rect.height - im.size.height) * 0.5)
                        im.draw(in: NSRect(x: x, y: y, width: im.size.width, height: im.size.height))
                        x += im.size.width
                    case .text(let str, let colHex):
                        let col = BSKColors.resolveNSColor(colHex) ?? NSColor.labelColor
                        let attr = NSAttributedString(string: str, attributes: [.font: font, .foregroundColor: col])
                        let sz = attr.size()
                        let y = floor((rect.height - sz.height) * 0.5) + 0.5
                        attr.draw(at: NSPoint(x: x, y: y))
                        x += ceil(sz.width)
                    }
                }
            }
            return true
        }
        composite.isTemplate = false
        return composite
    }

    /// Synchronize one or many top-right macOS menu bar icons (`NSStatusItem` + independent `NSPopover`).
    /// Fully backwards-compatible with single `status_item` while supporting multi-item `status_items`.
    public func syncStatusItems(primary: BSKStatusItem?, items: [BSKStatusItem], store: BSKStore<BSKWindow>? = nil) {
        let isLegacySingle = items.isEmpty
        var desired: [(String, BSKStatusItem)] = []
        var seenIds = Set<String>()

        if !items.isEmpty {
            for (idx, it) in items.enumerated() {
                let sid = it.id.isEmpty ? "item_\(idx)" : it.id
                if seenIds.insert(sid).inserted {
                    desired.append((sid, it))
                }
            }
        } else if let primary {
            let sid = primary.id.isEmpty ? "primary" : primary.id
            desired.append((sid, primary))
            seenIds.insert(sid)
        }

        // Filter out completely empty items
        desired = desired.filter { (_, item) in
            !item.symbol.isEmpty
                || !item.title.isEmpty
                || !item.pie_slices.isEmpty
                || !item.widget_kind.isEmpty
                || !item.widget_top_text.isEmpty
                || !item.widget_values.isEmpty
                || !item.widget_layers.isEmpty
        }

        let wantedIds = Set(desired.map(\.0))
        let desiredOrder = desired.map(\.0)

        // If ordering changed among existing slots, recreate cleanly so macOS keeps deterministic left-to-right order
        let existingKeptOrder = statusSlotOrder.filter { wantedIds.contains($0) }
        let orderChanged = existingKeptOrder != desiredOrder.filter { statusSlots[$0] != nil }

        for (id, slot) in statusSlots where !wantedIds.contains(id) || orderChanged {
            slot.popover?.performClose(nil)
            NSStatusBar.system.removeStatusItem(slot.statusItem)
            statusSlots.removeValue(forKey: id)
        }
        statusSlotOrder = desiredOrder

        // macOS adds new NSStatusItems to the left of older ones, so create in reverse visual order
        // when inserting fresh slots so `desired[0]` appears leftmost and `desired.last` rightmost.
        for (slotId, item) in desired.reversed() {
            if let existing = statusSlots[slotId] {
                applyStatusSlot(existing, item: item, store: store)
            } else {
                let si = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                let slot = BSKStatusSlot(slotId: slotId, isLegacySingle: isLegacySingle, statusItem: si)
                statusSlots[slotId] = slot
                applyStatusSlot(slot, item: item, store: store)
            }
        }
    }

    /// Backwards-compatible wrapper for single `BSKStatusItem`.
    public func syncStatusItem(_ item: BSKStatusItem?, store: BSKStore<BSKWindow>? = nil) {
        syncStatusItems(primary: item, items: [], store: store)
    }

    private func applyStatusSlot(_ slot: BSKStatusSlot, item: BSKStatusItem, store: BSKStore<BSKWindow>?) {
        if slot.installedItem == item { return }
        slot.installedItem = item
        slot.menuBindings.removeAll()

        let si = slot.statusItem
        if let btn = si.button {
            let wk = item.widget_kind.lowercased()
            let hasImg: Bool
            if !item.widget_layers.isEmpty {
                btn.image = Self.renderCompositeIcon(layers: item.widget_layers)
                btn.imagePosition = item.title.isEmpty ? .imageOnly : .imageLeading
                hasImg = true
            } else if wk == "tachometer" {
                btn.image = Self.renderTachometerIcon(
                    pct: item.widget_values.first ?? 0.0,
                    colorHex: item.widget_color
                )
                btn.imagePosition = item.title.isEmpty ? .imageOnly : .imageLeading
                hasImg = true
            } else if wk == "network_arrows" {
                let rx = item.widget_values.first ?? 0.0
                let tx = item.widget_values.count > 1 ? item.widget_values[1] : 0.0
                btn.image = Self.renderNetworkArrowsIcon(
                    rxBps: rx,
                    txBps: tx,
                    colorHex: item.widget_color,
                    color2Hex: item.widget_color2
                )
                btn.imagePosition = item.title.isEmpty ? .imageOnly : .imageLeading
                hasImg = true
            } else if wk == "dual_label" {
                btn.image = Self.renderDualLabelIcon(
                    topText: item.widget_top_text,
                    bottomText: item.widget_bottom_text,
                    colorHex: item.widget_color,
                    color2Hex: item.widget_color2
                )
                btn.imagePosition = item.title.isEmpty ? .imageOnly : .imageLeading
                hasImg = true
            } else if wk == "sparkline" || wk == "dual_sparkline" {
                btn.image = Self.renderSparklineIcon(
                    values: item.widget_values,
                    colorHex: item.widget_color.isEmpty ? "#38BDF8" : item.widget_color,
                    color2Hex: item.widget_color2,
                    dual: wk == "dual_sparkline"
                )
                btn.imagePosition = item.title.isEmpty ? .imageOnly : .imageLeading
                hasImg = true
            } else if wk == "bars" {
                btn.image = Self.renderBarsIcon(
                    values: item.widget_values,
                    colorHex: item.widget_color
                )
                btn.imagePosition = item.title.isEmpty ? .imageOnly : .imageLeading
                hasImg = true
            } else if wk == "battery" {
                let pct = item.widget_values.first ?? 100.0
                let chg = (item.widget_values.count > 1 ? item.widget_values[1] : 0.0) > 0.5
                btn.image = Self.renderBatteryIcon(pct: pct, charging: chg, colorHex: item.widget_color)
                btn.imagePosition = item.title.isEmpty ? .imageOnly : .imageLeading
                hasImg = true
            } else if wk == "dot" {
                btn.image = Self.renderDotIcon(colorHex: item.widget_color.isEmpty ? "#22C55E" : item.widget_color)
                btn.imagePosition = item.title.isEmpty ? .imageOnly : .imageLeading
                hasImg = true
            } else if wk == "pie" || wk == "donut" || !item.pie_slices.isEmpty {
                let donut = wk == "donut" || item.pie_donut
                btn.image = Self.renderPieIcon(slices: item.pie_slices, donut: donut, size: 18.0)
                btn.imagePosition = item.title.isEmpty ? .imageOnly : .imageLeading
                hasImg = true
            } else if !item.symbol.isEmpty {
                btn.image = NSImage(systemSymbolName: item.symbol, accessibilityDescription: item.tooltip.isEmpty ? item.title : item.tooltip)
                btn.imagePosition = item.title.isEmpty ? .imageOnly : .imageLeading
                hasImg = true
            } else {
                btn.image = nil
                hasImg = false
            }

            if !item.title.isEmpty {
                let displayTitle = hasImg ? " \(item.title)" : item.title
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 12.0, weight: .medium),
                ]
                btn.attributedTitle = NSAttributedString(string: displayTitle, attributes: attrs)
            } else {
                btn.title = ""
            }
            btn.toolTip = item.tooltip.isEmpty ? nil : item.tooltip
        }

        let nsMenu = NSMenu()
        nsMenu.autoenablesItems = false
        var tag = 1
        for itemDef in item.items {
            if itemDef.separator {
                nsMenu.addItem(.separator())
                continue
            }
            let nsItem = NSMenuItem(
                title: itemDef.title,
                action: #selector(BSKStatusSlot.handleMenuItem(_:)),
                keyEquivalent: itemDef.shortcut
            )
            nsItem.target = slot
            nsItem.tag = tag
            nsItem.isEnabled = itemDef.enabled
            nsItem.state = itemDef.checked ? .on : .off
            nsItem.keyEquivalentModifierMask = parseModifierMask(itemDef.modifiers, shortcut: itemDef.shortcut)
            slot.menuBindings[tag] = itemDef
            tag += 1
            nsMenu.addItem(nsItem)
        }
        slot.menu = nsMenu

        if item.popover != nil, let store {
            si.menu = nil
            slot.clickAction = item.click_action
            slot.popoverSize = NSSize(width: max(220, item.popover_width), height: max(160, item.popover_height))
            if slot.popover == nil {
                let pop = NSPopover()
                pop.behavior = .transient
                pop.animates = true
                pop.contentSize = slot.popoverSize
                pop.appearance = window?.appearance
                pop.contentViewController = NSHostingController(rootView: BSKStatusPopoverRootView(slotId: slot.slotId, store: store))
                slot.popover = pop
            } else {
                slot.popover?.contentSize = slot.popoverSize
                slot.popover?.appearance = window?.appearance
            }
            if let btn = si.button {
                btn.target = slot
                btn.action = #selector(BSKStatusSlot.handleClick(_:))
                btn.sendAction(on: [.leftMouseUp, .rightMouseUp])
            }
        } else {
            slot.popover?.performClose(nil)
            slot.popover = nil
            slot.clickAction = ""
            if let btn = si.button {
                btn.target = nil
                btn.action = nil
            }
            si.menu = nsMenu
        }
    }

    internal func handleStatusSlotClick(slotId: String, sender: Any?) {
        guard let slot = statusSlots[slotId], let btn = slot.statusItem.button else { return }
        if let ev = NSApp.currentEvent,
           (ev.type == .rightMouseUp || ev.modifierFlags.contains(.control)),
           let menu = slot.menu, !menu.items.isEmpty {
            for (_, other) in statusSlots {
                other.popover?.performClose(sender)
            }
            slot.statusItem.menu = menu
            btn.performClick(nil)
            slot.statusItem.menu = nil
            return
        }
        guard let pop = slot.popover else { return }
        if pop.isShown {
            pop.performClose(sender)
            if !slot.clickAction.isEmpty {
                let val = slot.isLegacySingle ? "close" : "\(slotId):close"
                emit(slot.clickAction, value: val, number: 0)
            }
        } else {
            for (otherId, other) in statusSlots where otherId != slotId {
                other.popover?.performClose(sender)
            }
            pop.contentSize = slot.popoverSize
            pop.appearance = window?.appearance ?? NSAppearance(named: .darkAqua)
            pop.show(relativeTo: btn.bounds, of: btn, preferredEdge: .minY)
            pop.contentViewController?.view.window?.makeKey()
            NSApp.activate(ignoringOtherApps: true)
            if !slot.clickAction.isEmpty {
                let val = slot.isLegacySingle ? "open" : "\(slotId):open"
                emit(slot.clickAction, value: val, number: 1)
            }
        }
    }

    internal func handleStatusSlotMenuItem(slotId: String, tag: Int) {
        guard let slot = statusSlots[slotId], let item = slot.menuBindings[tag] else { return }
        emit(item.action, value: item.value, number: item.number)
    }

    public func showStatusPopover(slotId: String = "") {
        let target: BSKStatusSlot?
        if !slotId.isEmpty {
            target = statusSlots[slotId]
        } else if let firstId = statusSlotOrder.first {
            target = statusSlots[firstId]
        } else {
            target = statusSlots.values.first
        }
        guard let slot = target, let btn = slot.statusItem.button, let pop = slot.popover else { return }
        if !pop.isShown {
            for (otherId, other) in statusSlots where otherId != slot.slotId {
                other.popover?.performClose(nil)
            }
            pop.contentSize = slot.popoverSize
            pop.appearance = window?.appearance ?? NSAppearance(named: .darkAqua)
            pop.show(relativeTo: btn.bounds, of: btn, preferredEdge: .minY)
            pop.contentViewController?.view.window?.makeKey()
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    public func hideStatusPopover() {
        for (_, slot) in statusSlots {
            slot.popover?.performClose(nil)
        }
    }

    public func setDockVisible(_ visible: Bool) {
        NSApp.setActivationPolicy(visible ? .regular : .accessory)
    }

    public func showWindow() {
        ensureOpen()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    public func hideWindow() {
        window?.orderOut(nil)
    }

    /// Install or update native macOS top-of-screen `NSMenu` bar items driven from Blood.
    public func syncMenus(appName: String, menus: [BSKMenu]) {
        if menus == installedMenus && NSApp.mainMenu != nil { return }
        installedMenus = menus
        menuBindings.removeAll()

        let bar = NSMenu()
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: appName)
        appMenu.addItem(withTitle: "Quit \(appName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        bar.addItem(appMenuItem)

        let hasCustomEdit = menus.contains { $0.title.caseInsensitiveCompare("Edit") == .orderedSame }
        if !hasCustomEdit {
            let editMenuItem = NSMenuItem()
            let editMenu = NSMenu(title: "Edit")
            editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
            editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
            editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
            editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
            editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
            editMenuItem.submenu = editMenu
            bar.addItem(editMenuItem)
        }

        var tag = 1
        for menuDef in menus {
            let topItem = NSMenuItem()
            let nsMenu = NSMenu(title: menuDef.title)
            let isEditMenu = menuDef.title.caseInsensitiveCompare("Edit") == .orderedSame
            nsMenu.autoenablesItems = isEditMenu
            var existingKeys: Set<String> = []
            for itemDef in menuDef.items {
                if itemDef.separator {
                    nsMenu.addItem(.separator())
                    continue
                }
                if !itemDef.shortcut.isEmpty {
                    existingKeys.insert(itemDef.shortcut.lowercased())
                }
                if itemDef.action.hasPrefix("sys:") {
                    let sel: Selector?
                    switch itemDef.action {
                    case "sys:cut": sel = #selector(NSText.cut(_:))
                    case "sys:copy": sel = #selector(NSText.copy(_:))
                    case "sys:paste": sel = #selector(NSText.paste(_:))
                    case "sys:select_all": sel = #selector(NSText.selectAll(_:))
                    case "sys:undo": sel = Selector(("undo:"))
                    case "sys:redo": sel = Selector(("redo:"))
                    default: sel = nil
                    }
                    let nsItem = NSMenuItem(
                        title: itemDef.title,
                        action: sel,
                        keyEquivalent: itemDef.shortcut
                    )
                    nsItem.target = nil
                    nsItem.keyEquivalentModifierMask = parseModifierMask(itemDef.modifiers, shortcut: itemDef.shortcut)
                    nsMenu.addItem(nsItem)
                    continue
                }
                let nsItem = NSMenuItem(
                    title: itemDef.title,
                    action: #selector(handleNativeMenuItem(_:)),
                    keyEquivalent: itemDef.shortcut
                )
                nsItem.target = self
                nsItem.tag = tag
                nsItem.isEnabled = itemDef.enabled
                nsItem.state = itemDef.checked ? .on : .off
                nsItem.keyEquivalentModifierMask = parseModifierMask(itemDef.modifiers, shortcut: itemDef.shortcut)
                menuBindings[tag] = itemDef
                tag += 1
                nsMenu.addItem(nsItem)
            }
            if isEditMenu {
                let standardEdit: [(String, Selector, String)] = [
                    ("Cut", #selector(NSText.cut(_:)), "x"),
                    ("Copy", #selector(NSText.copy(_:)), "c"),
                    ("Paste", #selector(NSText.paste(_:)), "v"),
                    ("Select All", #selector(NSText.selectAll(_:)), "a"),
                ]
                let missing = standardEdit.filter { !existingKeys.contains($0.2) }
                if !missing.isEmpty {
                    if !nsMenu.items.isEmpty { nsMenu.addItem(.separator()) }
                    for (title, sel, key) in missing {
                        let mi = NSMenuItem(title: title, action: sel, keyEquivalent: key)
                        mi.target = nil
                        nsMenu.addItem(mi)
                    }
                }
            }
            topItem.submenu = nsMenu
            bar.addItem(topItem)
        }

        NSApp.mainMenu = bar
    }

    @objc private func handleNativeMenuItem(_ sender: NSMenuItem) {
        guard let item = menuBindings[sender.tag] else { return }
        emit(item.action, value: item.value, number: item.number)
    }

    private func parseModifierMask(_ spec: String, shortcut: String) -> NSEvent.ModifierFlags {
        guard !shortcut.isEmpty else { return [] }
        let lower = spec.lowercased()
        if lower.isEmpty { return [.command] }
        var mask: NSEvent.ModifierFlags = []
        if lower.contains("cmd") || lower.contains("command") { mask.insert(.command) }
        if lower.contains("shift") { mask.insert(.shift) }
        if lower.contains("opt") || lower.contains("alt") || lower.contains("option") { mask.insert(.option) }
        if lower.contains("ctrl") || lower.contains("control") { mask.insert(.control) }
        return mask.isEmpty ? [.command] : mask
    }

    // MARK: - NSWindowDelegate & NSApplicationDelegate

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        if let closedPanelId = floatingPanels.first(where: { $0.value === sender })?.key {
            sender.orderOut(nil)
            floatingPanels.removeValue(forKey: closedPanelId)
            emit("panel_close:\(closedPanelId)")
            return false
        }
        if menuBarOnlyMode {
            sender.orderOut(nil)
            return false
        }
        return handler?.canClose() ?? true
    }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard handler?.canClose() ?? true else { return .terminateCancel }
        handler?.willClose()
        return .terminateNow
    }

    public func windowWillClose(_ notification: Notification) {
        handler?.willClose()
        unregisterLiveApp()
        closed = true
    }

    private func installStandardMenus(appName: String) {
        let bar = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: appName)
        appMenu.addItem(withTitle: "Quit \(appName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        bar.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        bar.addItem(editMenuItem)

        NSApp.mainMenu = bar
    }
}
