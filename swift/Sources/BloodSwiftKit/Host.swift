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
    private var statusItem: NSStatusItem?
    private var installedStatusItem: BSKStatusItem?
    private var statusBindings: [Int: BSKMenuItem] = [:]
    private var statusPopover: NSPopover?
    private var statusPopoverSize: NSSize = NSSize(width: 380, height: 520)
    private var statusMenu: NSMenu?
    private var statusClickAction: String = ""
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
        if let popover = statusPopover, popover.isShown, let pv = popover.contentViewController?.view {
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
        statusPopover?.performClose(nil)
        statusPopover = nil
        if let si = statusItem {
            NSStatusBar.system.removeStatusItem(si)
            statusItem = nil
        }
        installedStatusItem = nil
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
        statusPopover?.performClose(nil)
        statusPopover = nil
        statusMenu = nil
        statusClickAction = ""
        if let si = statusItem {
            NSStatusBar.system.removeStatusItem(si)
            statusItem = nil
        }
        installedStatusItem = nil
        statusBindings = [:]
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
        statusPopover?.appearance = nsAppAppearance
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

    /// Install, update, or remove the top-right macOS menu bar icon (`NSStatusItem`).
    public func syncStatusItem(_ item: BSKStatusItem?, store: BSKStore<BSKWindow>? = nil) {
        if item == installedStatusItem { return }
        installedStatusItem = item
        statusBindings.removeAll()

        guard let item, (!item.symbol.isEmpty || !item.title.isEmpty || !item.pie_slices.isEmpty) else {
            statusPopover?.performClose(nil)
            statusPopover = nil
            statusMenu = nil
            statusClickAction = ""
            if let existing = statusItem {
                NSStatusBar.system.removeStatusItem(existing)
                statusItem = nil
            }
            return
        }

        let si = statusItem ?? NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.statusItem = si

        if let btn = si.button {
            let hasImg: Bool
            if !item.pie_slices.isEmpty {
                btn.image = Self.renderPieIcon(slices: item.pie_slices, donut: item.pie_donut, size: 18.0)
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
                action: #selector(handleStatusMenuItem(_:)),
                keyEquivalent: itemDef.shortcut
            )
            nsItem.target = self
            nsItem.tag = tag
            nsItem.isEnabled = itemDef.enabled
            nsItem.state = itemDef.checked ? .on : .off
            nsItem.keyEquivalentModifierMask = parseModifierMask(itemDef.modifiers, shortcut: itemDef.shortcut)
            statusBindings[tag] = itemDef
            tag += 1
            nsMenu.addItem(nsItem)
        }
        self.statusMenu = nsMenu

        if item.popover != nil, let store {
            si.menu = nil
            statusClickAction = item.click_action
            statusPopoverSize = NSSize(width: max(220, item.popover_width), height: max(160, item.popover_height))
            if statusPopover == nil {
                let pop = NSPopover()
                pop.behavior = .transient
                pop.animates = true
                pop.contentSize = statusPopoverSize
                pop.appearance = window?.appearance
                pop.contentViewController = NSHostingController(rootView: BSKStatusPopoverRootView(store: store))
                statusPopover = pop
            } else {
                statusPopover?.contentSize = statusPopoverSize
                statusPopover?.appearance = window?.appearance
            }
            if let btn = si.button {
                btn.target = self
                btn.action = #selector(handleStatusButtonClick(_:))
                btn.sendAction(on: [.leftMouseUp, .rightMouseUp])
            }
        } else {
            statusPopover?.performClose(nil)
            statusPopover = nil
            statusClickAction = ""
            if let btn = si.button {
                btn.target = nil
                btn.action = nil
            }
            si.menu = nsMenu
        }
    }

    @objc private func handleStatusButtonClick(_ sender: Any?) {
        guard let si = statusItem, let btn = si.button else { return }
        if let ev = NSApp.currentEvent,
           (ev.type == .rightMouseUp || ev.modifierFlags.contains(.control)),
           let menu = statusMenu, !menu.items.isEmpty {
            statusPopover?.performClose(sender)
            si.menu = menu
            btn.performClick(nil)
            si.menu = nil
            return
        }
        guard let pop = statusPopover else { return }
        if pop.isShown {
            pop.performClose(sender)
            if !statusClickAction.isEmpty {
                emit(statusClickAction, value: "close", number: 0)
            }
        } else {
            pop.contentSize = statusPopoverSize
            pop.appearance = window?.appearance ?? NSAppearance(named: .darkAqua)
            pop.show(relativeTo: btn.bounds, of: btn, preferredEdge: .minY)
            pop.contentViewController?.view.window?.makeKey()
            NSApp.activate(ignoringOtherApps: true)
            if !statusClickAction.isEmpty {
                emit(statusClickAction, value: "open", number: 1)
            }
        }
    }

    public func showStatusPopover() {
        guard let btn = statusItem?.button, let pop = statusPopover else { return }
        if !pop.isShown {
            pop.contentSize = statusPopoverSize
            pop.appearance = window?.appearance ?? NSAppearance(named: .darkAqua)
            pop.show(relativeTo: btn.bounds, of: btn, preferredEdge: .minY)
            pop.contentViewController?.view.window?.makeKey()
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    public func hideStatusPopover() {
        statusPopover?.performClose(nil)
    }

    @objc private func handleStatusMenuItem(_ sender: NSMenuItem) {
        guard let item = statusBindings[sender.tag] else { return }
        emit(item.action, value: item.value, number: item.number)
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
