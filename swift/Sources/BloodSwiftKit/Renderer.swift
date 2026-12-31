import AppKit
import Charts
import Foundation
import SwiftUI

/// Built-in declarative SwiftUI renderer driven purely by `BSKWindow` JSON from Blood.
/// Apps using `bsk_render_tree` need ZERO `.swift` files and ZERO `.m` files.
@MainActor
public final class BSKTreeHandler: BSKAppHandler {
    public var windowConfig: BSKWindowConfig
    public let store: BSKStore<BSKWindow>
    public private(set) var latestWindow: BSKWindow

    public init(initial: BSKWindow = BSKWindow()) {
        self.windowConfig = BSKWindowConfig(
            appName: initial.app_name,
            title: initial.title,
            width: CGFloat(initial.width),
            height: CGFloat(initial.height),
            minWidth: CGFloat(initial.min_width),
            minHeight: CGFloat(initial.min_height),
            useAquaAppearance: false,
            menuBarOnly: initial.menu_bar_only
        )
        self.store = BSKStore(initial: initial)
        self.latestWindow = initial
    }

    public func makeContentView(emit: @escaping BSKEmit) -> NSView {
        store.bind(emit: emit, rawEmit: { data in
            BSKHost.shared.enqueueRaw(data)
        })
        return NSHostingView(rootView: BSKTreeRootView(store: store))
    }

    public func present(data: Data, window: NSWindow) {
        guard let decoded = try? BSKWire.decode(BSKWindow.self, from: data) else { return }
        latestWindow = decoded
        if window.title != decoded.title {
            window.title = decoded.title
        }
        BSKHost.shared.captureKeys = decoded.capture_keys
        BSKHost.shared.syncAppearance(decoded.appearance)
        BSKHost.shared.syncControlSize(decoded.control_size)
        if !decoded.menus.isEmpty {
            BSKHost.shared.syncMenus(appName: decoded.app_name, menus: decoded.menus)
        }
        BSKHost.shared.syncStatusItems(primary: decoded.status_item, items: decoded.status_items, store: store)
        BSKHost.shared.syncPanels(decoded.panels, store: store)

        // Hidden main window gating: only publish into store.state when the main window,
        // a sheet, or a floating panel is actually visible on screen (0 SwiftUI layout work while hidden).
        let needsStoreUpdate = window.isVisible || !decoded.panels.isEmpty || decoded.sheet != nil
        if needsStoreUpdate && store.state != decoded {
            store.state = decoded
        }
    }

    public func willShowWindow() {
        if store.state != latestWindow {
            store.state = latestWindow
        }
    }
}

private func bskColorScheme(_ appearance: String) -> ColorScheme? {
    switch appearance.lowercased() {
    case "light": return .light
    case "system", "auto": return nil
    default: return .dark
    }
}

private func bskControlSize(_ size: String) -> ControlSize {
    switch size.lowercased() {
    case "mini": return .mini
    case "small": return .small
    case "large": return .large
    default: return .regular
    }
}

struct BSKPanelRootView: View {
    let panelId: String
    @ObservedObject var store: BSKStore<BSKWindow>

    var body: some View {
        if let panel = store.state.panels.first(where: { $0.id == panelId }) {
            BSKNodeView(node: panel.root, store: store)
                .font(store.state.control_size == "small" ? .system(size: 12) : nil)
                .controlSize(bskControlSize(store.state.control_size))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color(nsColor: .windowBackgroundColor))
                .preferredColorScheme(bskColorScheme(store.state.appearance))
        } else {
            EmptyView()
        }
    }
}

struct BSKStatusPopoverRootView: View {
    @ObservedObject var popoverStore: BSKSlotPopoverStore
    let mainStore: BSKStore<BSKWindow>

    var body: some View {
        if let root = popoverStore.node {
            BSKNodeView(node: root, store: mainStore)
                .font(popoverStore.controlSize == "small" ? .system(size: 12) : nil)
                .controlSize(bskControlSize(popoverStore.controlSize))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color(nsColor: .windowBackgroundColor))
                .preferredColorScheme(bskColorScheme(popoverStore.appearance))
        } else {
            EmptyView()
        }
    }
}

private struct BSKTreeRootView: View {
    @ObservedObject var store: BSKStore<BSKWindow>

    var body: some View {
        BSKNodeView(node: store.state.root, store: store)
            .font(store.state.control_size == "small" ? .system(size: 12) : nil)
            .controlSize(bskControlSize(store.state.control_size))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
            .preferredColorScheme(bskColorScheme(store.state.appearance))
            .sheet(isPresented: Binding(
                get: { store.state.sheet != nil },
                set: { open in if !open { store.send("sheet_dismiss") } }
            )) {
                if let sheetNode = store.state.sheet {
                    let sheetW: CGFloat? = sheetNode.w > 0 ? CGFloat(sheetNode.w) : nil
                    let sheetH: CGFloat? = sheetNode.h > 0 ? CGFloat(sheetNode.h) : nil
                    VStack(alignment: .leading, spacing: 12) {
                        BSKNodeView(node: sheetNode, store: store)
                    }
                    .padding(20)
                    .frame(
                        minWidth: sheetW ?? 380,
                        idealWidth: sheetW,
                        minHeight: sheetH ?? 200,
                        idealHeight: sheetH
                    )
                    .font(store.state.control_size == "small" ? .system(size: 12) : nil)
                    .controlSize(bskControlSize(store.state.control_size))
                    .preferredColorScheme(bskColorScheme(store.state.appearance))
                }
            }
    }
}

struct BSKNodeView: View {
    let node: BSKNode
    let store: BSKStore<BSKWindow>

    private var emitAction: String { node.action.isEmpty ? node.id : node.action }

    private var sizedWidth: CGFloat? { node.kind != "canvas" && node.w > 0 ? CGFloat(node.w) : nil }
    private var sizedHeight: CGFloat? { node.kind != "canvas" && node.h > 0 ? CGFloat(node.h) : nil }

    var body: some View {
        let framed = content
            .padding(CGFloat(node.padding))
            .frame(
                width: sizedWidth,
                height: sizedHeight,
                alignment: .topLeading
            )
            .frame(
                maxWidth: (node.style == "expand" || node.kind == "canvas") && sizedWidth == nil ? .infinity : nil,
                maxHeight: (node.style == "expand" || node.kind == "canvas") && sizedHeight == nil ? .infinity : nil,
                alignment: .topLeading
            )
        let styled = applyChrome(framed)
        if !node.menu_items.isEmpty && node.kind != "menu_button" {
            styled.contextMenu {
                ForEach(node.menu_items.indices, id: \.self) { i in
                    let item = node.menu_items[i]
                    if item.separator {
                        Divider()
                    } else {
                        Button(item.title) {
                            store.send(item.action, value: item.value, number: item.number)
                        }
                        .disabled(!item.enabled)
                    }
                }
            }
        } else {
            styled
        }
    }

    @ViewBuilder
    private func applyChrome<V: View>(_ view: V) -> some View {
        let bgCol = BSKColors.resolve(node.bg)
        let fgCol = BSKColors.resolve(node.fg)
        let borderCol = BSKColors.resolve(node.border)
        let r = CGFloat(max(0, node.radius))

        view
            .foregroundStyle(fgCol ?? .primary)
            .background {
                if let bgCol {
                    if r > 0 {
                        RoundedRectangle(cornerRadius: r).fill(bgCol)
                    } else {
                        Rectangle().fill(bgCol)
                    }
                }
            }
            .overlay {
                if let borderCol {
                    if r > 0 {
                        RoundedRectangle(cornerRadius: r).strokeBorder(borderCol, lineWidth: 1)
                    } else {
                        Rectangle().strokeBorder(borderCol, lineWidth: 1)
                    }
                }
            }
            .disabled(node.disabled)
            .help(node.tooltip)
            .modifier(BSKCursorHoverModifier(hint: node.kind == "draw_view" ? "" : node.cursor))
    }

    @ViewBuilder
    private var content: some View {
        switch node.kind {
        case "vstack":
            VStack(alignment: .leading, spacing: CGFloat(node.spacing)) {
                ForEach(node.children.indices, id: \.self) { i in
                    BSKNodeView(node: node.children[i], store: store)
                }
            }
        case "hstack":
            HStack(alignment: .center, spacing: CGFloat(node.spacing)) {
                ForEach(node.children.indices, id: \.self) { i in
                    BSKNodeView(node: node.children[i], store: store)
                }
            }
        case "toolbar":
            HStack(alignment: .center, spacing: CGFloat(node.spacing)) {
                ForEach(node.children.indices, id: \.self) { i in
                    BSKNodeView(node: node.children[i], store: store)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.bar)
        case "hsplit":
            HSplitView {
                ForEach(node.children.indices, id: \.self) { i in
                    let child = node.children[i]
                    if child.w > 0 {
                        BSKNodeView(node: child, store: store)
                            .frame(minWidth: min(CGFloat(child.w), 190), idealWidth: CGFloat(child.w), maxWidth: 420, maxHeight: .infinity, alignment: .topLeading)
                    } else {
                        BSKNodeView(node: child, store: store)
                            .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .clipped()
                    }
                }
            }
        case "vsplit":
            VSplitView {
                ForEach(node.children.indices, id: \.self) { i in
                    BSKNodeView(node: node.children[i], store: store)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        case "scroll":
            if node.flag {
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: CGFloat(node.spacing)) {
                            ForEach(node.children.indices, id: \.self) { i in
                                BSKNodeView(node: node.children[i], store: store)
                            }
                            Color.clear
                                .frame(height: 1)
                                .id("__bsk_scroll_bottom__")
                        }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .onAppear {
                        proxy.scrollTo("__bsk_scroll_bottom__", anchor: .bottom)
                    }
                    .onChange(of: node.value) { _, _ in
                        proxy.scrollTo("__bsk_scroll_bottom__", anchor: .bottom)
                    }
                }
            } else {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: CGFloat(node.spacing)) {
                        ForEach(node.children.indices, id: \.self) { i in
                            BSKNodeView(node: node.children[i], store: store)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        case "hscroll":
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .center, spacing: CGFloat(node.spacing)) {
                    ForEach(node.children.indices, id: \.self) { i in
                        BSKNodeView(node: node.children[i], store: store)
                    }
                }
                .frame(alignment: .leading)
            }
            .fixedSize(horizontal: false, vertical: true)
        case "quick_button":
            BSKQuickButtonView(node: node, action: emitAction, store: store)
        case "tab_strip":
            BSKTabStripView(node: node, action: emitAction, store: store)
        case "icon_row":
            BSKIconRowView(node: node, action: emitAction, store: store)
        case "draw_view":
            BSKDrawView(node: node, action: emitAction, store: store)
        case "log_viewer":
            BSKLogViewerView(text: node.text, filterText: node.value, autoScroll: node.flag)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case "metal_viewport":
            BSKMetalViewportView(viewportId: node.value.isEmpty ? node.id : node.value, action: emitAction, store: store)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case "metal_surface":
            BSKMetalSurfaceSwiftUIView(surfaceId: node.value.isEmpty ? node.id : node.value, action: emitAction, store: store)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case "dock_split":
            BSKDockSplitView(node: node, store: store)
        case "dock_leaf":
            BSKDockLeafView(node: node, store: store)
        case "custom":
            if let built = BSKWidgetRegistry.shared.build(node.value, node: node, store: store) {
                built
            } else {
                VStack(spacing: 4) {
                    Image(systemName: "puzzlepiece.extension").foregroundStyle(.secondary)
                    Text(node.label.isEmpty ? "Custom: \(node.value)" : node.label)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .controlBackgroundColor))
                .overlay(Rectangle().strokeBorder(Color(nsColor: .separatorColor)))
            }
        case "card":
            GroupBox(label: Text(node.label).font(.headline)) {
                if node.children.isEmpty {
                    Text(node.text)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else {
                    VStack(alignment: .leading, spacing: CGFloat(node.spacing)) {
                        ForEach(node.children.indices, id: \.self) { i in
                            BSKNodeView(node: node.children[i], store: store)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
        case "settings_group":
            BSKSettingsGroupView(node: node, store: store)
        case "canvas":
            BSKCanvasView(node: node, store: store)
        case "spacer":
            Spacer()
        case "divider":
            Divider()
        case "heading":
            Text(node.label.isEmpty ? node.text : node.label)
                .font(.title3.bold())
        case "caption":
            Text(node.label.isEmpty ? node.text : node.label)
                .font(.callout)
                .foregroundStyle(.secondary)
        case "badge":
            Text(node.label.isEmpty ? node.text : node.label)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(.quaternary, in: Capsule())
        case "symbol":
            let name = node.text.isEmpty ? node.label : node.text
            Image(systemName: NSImage(systemSymbolName: name, accessibilityDescription: nil) == nil ? "questionmark.square" : name)
                .resizable()
                .scaledToFit()
                .frame(width: 14, height: 14)
        case "button":
            Button(node.label) {
                store.send(emitAction, value: node.value, number: node.number)
            }
            .buttonStyle(.bordered)
        case "primary_button":
            Button(node.label) {
                store.send(emitAction, value: node.value, number: node.number)
            }
            .buttonStyle(.borderedProminent)
        case "destructive_button":
            Button(node.label, role: .destructive) {
                store.send(emitAction, value: node.value, number: node.number)
            }
            .buttonStyle(.bordered)
        case "icon_button":
            Button {
                store.send(emitAction, value: node.value, number: node.number)
            } label: {
                if node.label.isEmpty {
                    Image(systemName: node.text.isEmpty ? "star" : node.text)
                } else {
                    Label(node.label, systemImage: node.text.isEmpty ? "star" : node.text)
                }
            }
            .buttonStyle(.bordered)
        case "code_editor":
            BSKCodeEditorView(node: node, action: emitAction, store: store)
                .clipped()
        case "secure_field":
            BSKSecureFieldView(label: node.label, text: node.text, action: emitAction, store: store)
        case "date_picker":
            BSKDatePickerView(label: node.label, text: node.text, action: emitAction, store: store)
        case "color_picker":
            BSKColorPickerView(label: node.label, hex: node.text, action: emitAction, store: store)
        case "disclosure_group":
            BSKDisclosureView(node: node, store: store)
        case "form":
            Form {
                ForEach(node.children.indices, id: \.self) { i in
                    BSKNodeView(node: node.children[i], store: store)
                }
            }
            .formStyle(.grouped)
        case "gauge":
            Gauge(value: Double(min(100, max(0, node.number))), in: 0...100) {
                Text(node.label)
            } currentValueLabel: {
                Text(node.text.isEmpty ? "\(node.number)%" : node.text)
            }
            .gaugeStyle(.accessoryCircular)
        case "image":
            if let nsImg = NSImage(contentsOfFile: node.text) {
                Image(nsImage: nsImg)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "photo")
                    .foregroundStyle(.secondary)
            }
        case "empty_state":
            ContentUnavailableView(
                node.label,
                systemImage: node.value.isEmpty ? "tray" : node.value,
                description: Text(node.text)
            )
        case "chart":
            BSKChartView(node: node)
        case "menu_button":
            Menu {
                ForEach(node.menu_items.indices, id: \.self) { i in
                    let item = node.menu_items[i]
                    if item.separator {
                        Divider()
                    } else {
                        Button(item.title) {
                            store.send(item.action, value: item.value, number: item.number)
                        }
                        .disabled(!item.enabled)
                    }
                }
            } label: {
                if !node.value.isEmpty {
                    Label(node.label, systemImage: node.value)
                } else {
                    Text(node.label)
                }
            }
        case "popover":
            BSKPopoverView(node: node, store: store)
        case "drop_zone":
            BSKDropZoneView(node: node, action: emitAction, store: store)
        case "tab_view":
            TabView {
                ForEach(node.children.indices, id: \.self) { i in
                    let child = node.children[i]
                    BSKNodeView(node: child, store: store)
                        .tabItem {
                            if !child.value.isEmpty {
                                Label(child.label, systemImage: child.value)
                            } else {
                                Text(child.label)
                            }
                        }
                }
            }
        case "outline_list":
            VStack(alignment: .leading, spacing: 2) {
                ForEach(node.children.indices, id: \.self) { i in
                    BSKOutlineRowView(node: node.children[i], action: emitAction, selected: node.selected, store: store)
                }
            }
        case "grid":
            let minCol = node.w > 40 ? CGFloat(node.w) : 180
            LazyVGrid(columns: [GridItem(.adaptive(minimum: minCol), spacing: CGFloat(node.spacing))], spacing: CGFloat(node.spacing)) {
                ForEach(node.children.indices, id: \.self) { i in
                    BSKNodeView(node: node.children[i], store: store)
                }
            }
        case "zstack":
            ZStack(alignment: .topLeading) {
                ForEach(node.children.indices, id: \.self) { i in
                    BSKNodeView(node: node.children[i], store: store)
                }
            }
        case "markdown":
            if let attr = try? AttributedString(markdown: node.text) {
                Text(attr).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(node.text).frame(maxWidth: .infinity, alignment: .leading)
            }
        case "toast":
            HStack(spacing: 8) {
                Image(systemName: node.value.isEmpty ? "checkmark.circle.fill" : node.value)
                    .foregroundStyle(node.style == "error" ? .red : (node.style == "warning" ? .orange : .green))
                Text(node.label.isEmpty ? node.text : node.label)
                    .font(.callout.weight(.medium))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.regularMaterial, in: Capsule())
            .shadow(radius: 6)
        case "time_picker":
            BSKTimePickerView(label: node.label, text: node.text, action: emitAction, store: store)
        case "text_field":
            BSKTextFieldView(label: node.label, text: node.text, action: emitAction, store: store)
        case "search_field":
            BSKSearchFieldView(label: node.label, text: node.text, action: emitAction, store: store)
        case "text_editor":
            TextEditor(text: .constant(node.text))
                .font(.system(.body, design: .monospaced))
                .border(.separator)
        case "toggle":
            Toggle(node.label, isOn: Binding(
                get: { node.flag },
                set: { newVal in
                    store.send(emitAction, value: newVal ? "true" : "false", number: newVal ? 1 : 0)
                }
            ))
            .toggleStyle(.switch)
        case "checkbox":
            Toggle(node.label, isOn: Binding(
                get: { node.flag },
                set: { newVal in
                    store.send(emitAction, value: newVal ? "true" : "false", number: newVal ? 1 : 0)
                }
            ))
            .toggleStyle(.checkbox)
        case "segmented":
            Picker(node.label, selection: Binding(
                get: { Int(node.number) },
                set: { idx in
                    let val = idx >= 0 && idx < node.items.count ? node.items[idx] : ""
                    store.send(emitAction, value: val, number: Int64(idx))
                }
            )) {
                ForEach(node.items.indices, id: \.self) { i in
                    Text(node.items[i]).tag(i)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        case "picker":
            Picker(node.label, selection: Binding(
                get: { Int(node.number) },
                set: { idx in
                    let val = idx >= 0 && idx < node.items.count ? node.items[idx] : ""
                    store.send(emitAction, value: val, number: Int64(idx))
                }
            )) {
                ForEach(node.items.indices, id: \.self) { i in
                    Text(node.items[i]).tag(i)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
        case "radio_group":
            Picker(node.label, selection: Binding(
                get: { Int(node.number) },
                set: { idx in
                    let val = idx >= 0 && idx < node.items.count ? node.items[idx] : ""
                    store.send(emitAction, value: val, number: Int64(idx))
                }
            )) {
                ForEach(node.items.indices, id: \.self) { i in
                    Text(node.items[i]).tag(i)
                }
            }
            .pickerStyle(.radioGroup)
        case "slider":
            Slider(
                value: Binding(
                    get: { Double(node.number) },
                    set: { val in store.send(emitAction, value: "\(Int(val))", number: Int64(val)) }
                ),
                in: 0...100
            )
        case "stepper":
            Stepper(node.label, value: Binding(
                get: { Int(node.number) },
                set: { val in store.send(emitAction, value: "\(val)", number: Int64(val)) }
            ), in: 0...100)
        case "progress":
            ProgressView(value: Double(min(100, max(0, node.number))), total: 100)
                .progressViewStyle(.linear)
        case "spinner":
            if node.flag {
                ProgressView().progressViewStyle(.circular)
            } else {
                Image(systemName: "circle.dotted").foregroundStyle(.secondary)
            }
        case "list":
            VStack(alignment: .leading, spacing: 2) {
                ForEach(node.items.indices, id: \.self) { i in
                    let item = node.items[i]
                    let isSel = (!node.selected.isEmpty && item == node.selected) || (!node.value.isEmpty && item == node.value)
                    Button {
                        store.send(emitAction, value: item, number: Int64(i))
                    } label: {
                        HStack {
                            Text(item).lineLimit(1)
                            Spacer()
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(isSel ? Color.accentColor.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                }
            }
        case "table":
            BSKTableView(node: node, action: emitAction, store: store)
        default:
            if node.style == "metric" {
                Text(node.label.isEmpty ? node.text : node.label)
                    .font(.system(size: 52, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            } else if node.style == "mono" {
                Text(node.label.isEmpty ? node.text : node.label)
                    .font(.system(.callout, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(node.text.isEmpty ? node.label : node.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

struct BSKTextFieldView: View {
    let label: String
    let text: String
    let action: String
    let store: BSKStore<BSKWindow>
    @State private var draft: String = ""

    var body: some View {
        TextField(label, text: $draft)
            .textFieldStyle(.roundedBorder)
            .onAppear { draft = text }
            .onChange(of: text) { _, newValue in
                if draft != newValue { draft = newValue }
            }
            .onChange(of: draft) { _, newValue in
                if newValue != text {
                    store.send(action, value: newValue, number: 0)
                }
            }
            .onSubmit {
                store.send(action, value: draft, number: 1)
            }
    }
}

private struct BSKSearchFieldView: View {
    let label: String
    let text: String
    let action: String
    let store: BSKStore<BSKWindow>
    @State private var draft: String = ""

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(label, text: $draft)
                .textFieldStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 7))
        .onAppear { draft = text }
        .onChange(of: text) { _, newValue in
            if draft != newValue { draft = newValue }
        }
        .onChange(of: draft) { _, newValue in
            if newValue != text {
                store.send(action, value: newValue, number: 0)
            }
        }
    }
}

private struct BSKTableView: View {
    let node: BSKNode
    let action: String
    let store: BSKStore<BSKWindow>

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ForEach(node.columns.indices, id: \.self) { c in
                    Text(node.columns[c])
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(.quaternary)
            Divider()
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(node.rows.indices, id: \.self) { r in
                        let row = node.rows[r]
                        let firstCell = row.first ?? ""
                        let rowId = Int64(firstCell) ?? Int64(r)
                        let isSelected = (!node.selected.isEmpty && firstCell == node.selected) || (rowId == node.number && node.number != 0)
                        HStack(spacing: 8) {
                            ForEach(row.indices, id: \.self) { c in
                                Text(row[c])
                                    .font(.system(.callout))
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            isSelected
                                ? Color.accentColor.opacity(0.22)
                                : (r % 2 == 1 ? Color.primary.opacity(0.03) : Color.clear)
                        )
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) {
                            store.send("\(action):dblclick", value: firstCell, number: rowId)
                        }
                        .onTapGesture(count: 1) {
                            store.send(action, value: firstCell, number: rowId)
                        }
                        Divider()
                    }
                }
            }
        }
        .border(.separator)
    }
}

private final class BSKFlippedClipView: NSClipView {
    override var isFlipped: Bool { true }
}

private struct BSKCanvasScrollView<Content: View>: NSViewRepresentable {
    let contentSize: CGSize
    let content: Content

    init(contentSize: CGSize, @ViewBuilder content: () -> Content) {
        self.contentSize = contentSize
        self.content = content()
    }

    final class Coordinator {
        var hostingView: NSHostingView<Content>?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let sv = NSScrollView(frame: .zero)
        let clip = BSKFlippedClipView()
        clip.drawsBackground = true
        clip.backgroundColor = .underPageBackgroundColor
        sv.contentView = clip
        sv.drawsBackground = true
        sv.backgroundColor = .underPageBackgroundColor
        sv.hasHorizontalScroller = true
        sv.hasVerticalScroller = true
        sv.scrollerStyle = .legacy
        sv.autohidesScrollers = false
        sv.horizontalScrollElasticity = .automatic
        sv.verticalScrollElasticity = .automatic

        let host = NSHostingView(rootView: content)
        host.frame = NSRect(origin: .zero, size: contentSize)
        sv.documentView = host
        context.coordinator.hostingView = host
        return sv
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        CGSize(
            width: max(260, proposal.width ?? 640),
            height: max(200, proposal.height ?? 480)
        )
    }

    func updateNSView(_ sv: NSScrollView, context: Context) {
        sv.hasHorizontalScroller = true
        sv.hasVerticalScroller = true
        sv.scrollerStyle = .legacy
        sv.autohidesScrollers = false
        if let host = context.coordinator.hostingView {
            host.rootView = content
            if host.frame.size != contentSize {
                host.frame = NSRect(origin: .zero, size: contentSize)
            }
        }
    }
}

private struct BSKCanvasView: View {
    let node: BSKNode
    let store: BSKStore<BSKWindow>

    private var gridStep: CGFloat { node.spacing > 1 ? CGFloat(node.spacing) : 8 }
    private var zoomScale: CGFloat {
        let pct = node.number > 20 ? Double(node.number) : 100.0
        return CGFloat(min(2.0, max(0.35, pct / 100.0)))
    }
    private var showGrid: Bool { node.style != "nogrid" }
    private var isFormSelected: Bool { !node.id.isEmpty && node.selected == node.id }

    var body: some View {
        let cw = max(320, CGFloat(node.w))
        let ch = max(240, CGFloat(node.h))
        let hasChrome = !node.label.isEmpty
        let chromeH: CGFloat = hasChrome ? 28 : 0
        let pad: CGFloat = 16
        let scaledW = cw * zoomScale
        let scaledH = (ch + chromeH) * zoomScale
        BSKCanvasScrollView(contentSize: CGSize(width: scaledW + pad * 2, height: scaledH + pad * 2)) {
            VStack(spacing: 0) {
                if hasChrome {
                    HStack(spacing: 6) {
                        Image(systemName: "macwindow").foregroundStyle(Color.accentColor)
                        Text(node.label).font(.system(size: 12, weight: .semibold))
                        Spacer()
                        Text("\(Int(cw)) × \(Int(ch))")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: chromeH)
                    .background(Color(nsColor: .windowBackgroundColor))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if !node.id.isEmpty {
                            store.send(node.action.isEmpty ? "select" : node.action, value: node.id, number: 0)
                        }
                    }
                    Divider()
                }
                ZStack(alignment: .topLeading) {
                    Rectangle()
                        .fill(Color(nsColor: .controlBackgroundColor))
                        .overlay(
                            Group {
                                if showGrid {
                                    Canvas { ctx, size in
                                        let step = max(6, gridStep)
                                        var dots = Path()
                                        var x: CGFloat = step
                                        while x < size.width {
                                            var y: CGFloat = step
                                            while y < size.height {
                                                dots.addRect(CGRect(x: x, y: y, width: 1.2, height: 1.2))
                                                y += step
                                            }
                                            x += step
                                        }
                                        ctx.fill(dots, with: .color(.secondary.opacity(0.45)))
                                    }
                                }
                            }
                        )
                        .onTapGesture {
                            if !node.id.isEmpty {
                                store.send(node.action.isEmpty ? "select" : node.action, value: node.id, number: 0)
                            }
                        }

                    ForEach(node.children.indices, id: \.self) { i in
                        let child = node.children[i]
                        let childId = child.id.isEmpty ? child.value : child.id
                        let isSelected = !node.selected.isEmpty && childId == node.selected
                        BSKCanvasItemView(
                            child: child,
                            childId: childId,
                            isSelected: isSelected,
                            selectAction: node.action.isEmpty ? "select" : node.action,
                            gridStep: gridStep,
                            store: store
                        )
                    }
                }
                .frame(width: cw, height: ch, alignment: .topLeading)
                .clipped()
            }
            .frame(width: cw)
            .overlay(
                Rectangle().strokeBorder(
                    isFormSelected ? Color.accentColor : Color(nsColor: .separatorColor),
                    lineWidth: isFormSelected ? 2 : 1
                )
            )
            .shadow(color: .black.opacity(0.22), radius: 5, y: 2)
            .scaleEffect(zoomScale, anchor: .topLeading)
            .frame(width: scaledW, height: scaledH, alignment: .topLeading)
            .padding(pad)
        }
        .frame(minWidth: 260, maxWidth: .infinity, minHeight: 200, maxHeight: .infinity)
        .background(Color(nsColor: .underPageBackgroundColor))
    }
}

private struct BSKCanvasItemView: View {
    let child: BSKNode
    let childId: String
    let isSelected: Bool
    let selectAction: String
    let gridStep: CGFloat
    let store: BSKStore<BSKWindow>
    @State private var dragDelta: CGSize = .zero
    @State private var resizeDelta: CGSize = .zero

    private func snap(_ v: CGFloat) -> Int {
        let s = max(1, gridStep)
        return Int((v / s).rounded() * s)
    }

    var body: some View {
        let curW = max(24, CGFloat(child.w > 0 ? child.w : 120) + resizeDelta.width)
        let curH = max(20, CGFloat(child.h > 0 ? child.h : 32) + resizeDelta.height)
        ZStack(alignment: .bottomTrailing) {
            BSKNodeView(node: child, store: store)
                .allowsHitTesting(false)
                .frame(width: curW, height: curH, alignment: .topLeading)
                .padding(2)
                .overlay(
                    Rectangle().stroke(
                        isSelected ? Color.accentColor : Color.secondary.opacity(0.28),
                        lineWidth: isSelected ? 1.5 : 0.75
                    )
                )
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    store.send("canvas_dblclick", value: childId, number: child.number)
                }
                .onTapGesture {
                    store.send(selectAction, value: childId, number: child.number)
                }
                .gesture(
                    DragGesture(minimumDistance: 3)
                        .onChanged { val in
                            dragDelta = val.translation
                        }
                        .onEnded { val in
                            let nx = max(0, snap(CGFloat(child.x) + val.translation.width))
                            let ny = max(0, snap(CGFloat(child.y) + val.translation.height))
                            dragDelta = .zero
                            store.send("canvas_move", value: "\(childId):\(nx):\(ny)", number: 0)
                        }
                )

            if isSelected {
                // 8 Blood selection handles (corners + edge midpoints)
                BSKSelectionHandles(width: curW, height: curH)
                // Interactive bottom-right resize handle
                Rectangle()
                    .fill(Color.accentColor)
                    .frame(width: 9, height: 9)
                    .offset(x: 4, y: 4)
                    .gesture(
                        DragGesture(minimumDistance: 2)
                            .onChanged { val in
                                resizeDelta = val.translation
                            }
                            .onEnded { val in
                                let nw = max(32, snap(CGFloat(child.w > 0 ? child.w : 120) + val.translation.width))
                                let nh = max(24, snap(CGFloat(child.h > 0 ? child.h : 32) + val.translation.height))
                                resizeDelta = .zero
                                store.send("canvas_resize", value: "\(childId):\(nw):\(nh)", number: 0)
                            }
                    )
            }
        }
        .offset(x: CGFloat(child.x) + dragDelta.width, y: CGFloat(child.y) + dragDelta.height)
    }
}

private struct BSKSelectionHandles: View {
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        let positions: [(CGFloat, CGFloat)] = [
            (0, 0), (width / 2, 0), (width, 0),
            (0, height / 2), (width, height / 2),
            (0, height), (width / 2, height)
        ]
        ZStack(alignment: .topLeading) {
            ForEach(0..<positions.count, id: \.self) { idx in
                let p = positions[idx]
                Rectangle()
                    .fill(Color.accentColor)
                    .frame(width: 6, height: 6)
                    .position(x: p.0, y: p.1)
            }
        }
        .frame(width: width, height: height)
        .allowsHitTesting(false)
    }
}
