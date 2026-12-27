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

    public init(initial: BSKWindow = BSKWindow()) {
        self.windowConfig = BSKWindowConfig(
            appName: initial.app_name,
            title: initial.title,
            width: CGFloat(initial.width),
            height: CGFloat(initial.height),
            minWidth: CGFloat(initial.min_width),
            minHeight: CGFloat(initial.min_height),
            useAquaAppearance: false
        )
        self.store = BSKStore(initial: initial)
    }

    public func makeContentView(emit: @escaping BSKEmit) -> NSView {
        store.bind(emit: emit, rawEmit: { data in
            BSKHost.shared.enqueueRaw(data)
        })
        return NSHostingView(rootView: BSKTreeRootView(store: store))
    }

    public func present(data: Data, window: NSWindow) {
        if let decoded = try? BSKWire.decode(BSKWindow.self, from: data) {
            store.state = decoded
            window.title = decoded.title
            if !decoded.menus.isEmpty {
                BSKHost.shared.syncMenus(appName: decoded.app_name, menus: decoded.menus)
            }
            BSKHost.shared.syncStatusItem(decoded.status_item)
        }
    }
}

private struct BSKTreeRootView: View {
    @ObservedObject var store: BSKStore<BSKWindow>

    var body: some View {
        BSKNodeView(node: store.state.root, store: store)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .sheet(isPresented: Binding(
                get: { store.state.sheet != nil },
                set: { open in if !open { store.send("sheet_dismiss") } }
            )) {
                if let sheetNode = store.state.sheet {
                    VStack(alignment: .leading, spacing: 12) {
                        BSKNodeView(node: sheetNode, store: store)
                    }
                    .padding(20)
                    .frame(minWidth: 360, minHeight: 180)
                }
            }
    }
}

struct BSKNodeView: View {
    let node: BSKNode
    let store: BSKStore<BSKWindow>

    private var emitAction: String { node.action.isEmpty ? node.id : node.action }

    private var sizedWidth: CGFloat? { node.w > 0 ? CGFloat(node.w) : nil }
    private var sizedHeight: CGFloat? { node.h > 0 ? CGFloat(node.h) : nil }

    var body: some View {
        let base = content
            .padding(CGFloat(node.padding))
            .frame(
                width: sizedWidth,
                height: sizedHeight,
                alignment: .topLeading
            )
            .frame(
                maxWidth: node.style == "expand" && sizedWidth == nil ? .infinity : nil,
                maxHeight: node.style == "expand" && sizedHeight == nil ? .infinity : nil,
                alignment: .topLeading
            )
        if !node.menu_items.isEmpty && node.kind != "menu_button" {
            base.contextMenu {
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
            base
        }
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
                    BSKNodeView(node: node.children[i], store: store)
                        .frame(maxHeight: .infinity, alignment: .topLeading)
                }
            }
        case "vsplit":
            VSplitView {
                ForEach(node.children.indices, id: \.self) { i in
                    BSKNodeView(node: node.children[i], store: store)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
        case "scroll":
            ScrollView([.vertical, .horizontal]) {
                VStack(alignment: .leading, spacing: CGFloat(node.spacing)) {
                    ForEach(node.children.indices, id: \.self) { i in
                        BSKNodeView(node: node.children[i], store: store)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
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
                .frame(width: 20, height: 20)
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

private struct BSKTextFieldView: View {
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
                        Button {
                            store.send(action, value: row.first ?? "", number: rowId)
                        } label: {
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
                        }
                        .buttonStyle(.plain)
                        Divider()
                    }
                }
            }
        }
        .border(.separator)
    }
}

private struct BSKCanvasView: View {
    let node: BSKNode
    let store: BSKStore<BSKWindow>

    var body: some View {
        let cw = max(600, CGFloat(node.w))
        let ch = max(420, CGFloat(node.h))
        ScrollView([.horizontal, .vertical]) {
            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(Color(nsColor: .windowBackgroundColor))
                    .overlay(
                        Canvas { ctx, size in
                            let step: CGFloat = 16
                            var x: CGFloat = step
                            while x < size.width {
                                var y: CGFloat = step
                                while y < size.height {
                                    ctx.fill(Path(CGRect(x: x, y: y, width: 1.5, height: 1.5)), with: .color(.secondary.opacity(0.25)))
                                    y += step
                                }
                                x += step
                            }
                        }
                    )
                    .border(.separator)

                ForEach(node.children.indices, id: \.self) { i in
                    let child = node.children[i]
                    let childAction = node.action.isEmpty ? "select" : node.action
                    let childVal = child.id.isEmpty ? child.value : child.id
                    let isSelected = !node.selected.isEmpty && childVal == node.selected
                    BSKNodeView(node: child, store: store)
                        .allowsHitTesting(false)
                        .padding(2)
                        .background(
                            RoundedRectangle(cornerRadius: 4)
                                .stroke(
                                    isSelected ? Color.accentColor : Color.secondary.opacity(0.35),
                                    lineWidth: isSelected ? 2 : 1
                                )
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            store.send(childAction, value: childVal, number: child.number)
                        }
                        .offset(x: CGFloat(child.x), y: CGFloat(child.y))
                }
            }
            .frame(width: cw, height: ch, alignment: .topLeading)
            .padding(16)
        }
    }
}
