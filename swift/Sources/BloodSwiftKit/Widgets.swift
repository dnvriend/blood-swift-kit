import AppKit
import Charts
import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct BSKSecureFieldView: View {
    let label: String
    let text: String
    let action: String
    let store: BSKStore<BSKWindow>
    @State private var draft: String = ""

    var body: some View {
        SecureField(label, text: $draft)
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

struct BSKDatePickerView: View {
    let label: String
    let text: String
    let action: String
    let store: BSKStore<BSKWindow>

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    var body: some View {
        DatePicker(
            label,
            selection: Binding(
                get: { Self.formatter.date(from: text) ?? Date() },
                set: { newDate in
                    let formatted = Self.formatter.string(from: newDate)
                    store.send(action, value: formatted, number: 0)
                }
            ),
            displayedComponents: [.date]
        )
    }
}

struct BSKColorPickerView: View {
    let label: String
    let hex: String
    let action: String
    let store: BSKStore<BSKWindow>

    private static func parseHex(_ s: String) -> Color {
        let clean = s.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard clean.count == 6, let val = UInt64(clean, radix: 16) else { return .accentColor }
        let r = Double((val >> 16) & 0xFF) / 255.0
        let g = Double((val >> 8) & 0xFF) / 255.0
        let b = Double(val & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }

    private static func formatHex(_ color: Color) -> String {
        guard let cg = NSColor(color).usingColorSpace(.sRGB) else { return "#000000" }
        let r = Int(round(cg.redComponent * 255))
        let g = Int(round(cg.greenComponent * 255))
        let b = Int(round(cg.blueComponent * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    var body: some View {
        ColorPicker(
            label,
            selection: Binding(
                get: { Self.parseHex(hex) },
                set: { newColor in
                    store.send(action, value: Self.formatHex(newColor), number: 0)
                }
            ),
            supportsOpacity: false
        )
    }
}

struct BSKDisclosureView: View {
    let node: BSKNode
    let store: BSKStore<BSKWindow>
    @State private var expanded: Bool = true

    var body: some View {
        DisclosureGroup(node.label, isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: CGFloat(node.spacing)) {
                ForEach(node.children.indices, id: \.self) { i in
                    BSKNodeView(node: node.children[i], store: store)
                }
            }
            .padding(.top, 4)
        }
        .onAppear { expanded = node.flag }
    }
}

struct BSKChartPoint: Identifiable {
    let id: Int
    let label: String
    let value: Double
}

struct BSKChartView: View {
    let node: BSKNode

    private var points: [BSKChartPoint] {
        node.rows.enumerated().map { idx, row in
            let lbl = row.count > 0 ? row[0] : "\(idx)"
            let val = row.count > 1 ? (Double(row[1]) ?? 0.0) : 0.0
            return BSKChartPoint(id: idx, label: lbl, value: val)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !node.label.isEmpty {
                Text(node.label).font(.headline)
            }
            Chart(points) { pt in
                if node.style == "line" {
                    LineMark(x: .value("Category", pt.label), y: .value("Value", pt.value))
                        .foregroundStyle(Color.accentColor)
                    PointMark(x: .value("Category", pt.label), y: .value("Value", pt.value))
                        .foregroundStyle(Color.accentColor)
                } else if node.style == "area" {
                    AreaMark(x: .value("Category", pt.label), y: .value("Value", pt.value))
                        .foregroundStyle(Color.accentColor.opacity(0.3))
                    LineMark(x: .value("Category", pt.label), y: .value("Value", pt.value))
                        .foregroundStyle(Color.accentColor)
                } else {
                    BarMark(x: .value("Category", pt.label), y: .value("Value", pt.value))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .frame(minHeight: 160)
        }
    }
}


struct BSKTimePickerView: View {
    let label: String
    let text: String
    let action: String
    let store: BSKStore<BSKWindow>

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        return f
    }()

    var body: some View {
        DatePicker(
            label,
            selection: Binding(
                get: { Self.formatter.date(from: text) ?? Date() },
                set: { newDate in
                    store.send(action, value: Self.formatter.string(from: newDate), number: 0)
                }
            ),
            displayedComponents: [.hourAndMinute]
        )
    }
}

struct BSKPopoverView: View {
    let node: BSKNode
    let store: BSKStore<BSKWindow>
    @State private var shown = false

    var body: some View {
        Button(node.label) {
            shown.toggle()
        }
        .buttonStyle(.bordered)
        .popover(isPresented: $shown) {
            VStack(alignment: .leading, spacing: CGFloat(node.spacing)) {
                ForEach(node.children.indices, id: \.self) { i in
                    BSKNodeView(node: node.children[i], store: store)
                }
            }
            .padding(14)
            .frame(minWidth: 220)
        }
    }
}

struct BSKDropZoneView: View {
    let node: BSKNode
    let action: String
    let store: BSKStore<BSKWindow>
    @State private var targeted = false

    var body: some View {
        VStack(spacing: 8) {
            if node.children.isEmpty {
                Image(systemName: "arrow.down.doc")
                    .font(.title2)
                    .foregroundStyle(targeted ? Color.accentColor : .secondary)
                Text(node.label.isEmpty ? "Drop files here" : node.label)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(node.children.indices, id: \.self) { i in
                    BSKNodeView(node: node.children[i], store: store)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 80)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(
                    targeted ? Color.accentColor : Color.secondary.opacity(0.4),
                    style: StrokeStyle(lineWidth: targeted ? 2 : 1.5, dash: [6])
                )
        )
        .onDrop(of: [UTType.fileURL], isTargeted: $targeted) { providers in
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let path = url?.path else { return }
                    Task { @MainActor in
                        store.send(action, value: path, number: 0)
                    }
                }
            }
            return !providers.isEmpty
        }
    }
}

struct BSKOutlineRowView: View {
    let node: BSKNode
    let action: String
    let selected: String
    let store: BSKStore<BSKWindow>
    @State private var expanded = true

    var body: some View {
        let key = node.id.isEmpty ? node.label : node.id
        let isSel = !selected.isEmpty && key == selected
        if node.children.isEmpty {
            Button {
                store.send(action, value: key, number: node.number)
            } label: {
                HStack(spacing: 6) {
                    if !node.value.isEmpty {
                        Image(systemName: node.value).foregroundStyle(.secondary)
                    }
                    Text(node.label).lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(isSel ? Color.accentColor.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
        } else {
            DisclosureGroup(isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(node.children.indices, id: \.self) { i in
                        BSKOutlineRowView(node: node.children[i], action: action, selected: selected, store: store)
                    }
                }
                .padding(.leading, 8)
            } label: {
                HStack(spacing: 6) {
                    if !node.value.isEmpty {
                        Image(systemName: node.value).foregroundStyle(.secondary)
                    }
                    Text(node.label).font(.callout.weight(.medium))
                }
            }
        }
    }
}


/// Editable monospace code editor with clickable breakpoint gutter and active debug line highlight.
struct BSKCodeEditorView: View {
    let node: BSKNode
    let action: String
    let store: BSKStore<BSKWindow>
    @State private var draft: String = ""

    private var breakpoints: Set<Int> {
        Set(node.value.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) })
    }

    private var lineCount: Int {
        max(1, draft.components(separatedBy: "\n").count)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ScrollView {
                VStack(alignment: .trailing, spacing: 0) {
                    ForEach(1...lineCount, id: \.self) { line in
                        let hasBp = breakpoints.contains(line)
                        let isActive = Int(node.number) == line && line > 0
                        Button {
                            let bpAct = action.isEmpty ? "breakpoint" : "\(action)_bp"
                            store.send(bpAct, value: "\(line)", number: Int64(line))
                        } label: {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(hasBp ? Color.red : Color.clear)
                                    .frame(width: 7, height: 7)
                                Text("\(line)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(isActive ? Color.accentColor : .secondary)
                            }
                            .padding(.horizontal, 6)
                            .frame(height: 17)
                            .background(isActive ? Color.accentColor.opacity(0.18) : Color.clear)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 6)
            }
            .frame(width: 46)
            .background(Color(nsColor: .controlBackgroundColor))

            Divider()

            TextEditor(text: $draft)
                .font(.system(size: 12, design: .monospaced))
                .onAppear { draft = node.text }
                .onChange(of: node.text) { _, newValue in
                    if draft != newValue { draft = newValue }
                }
                .onChange(of: draft) { _, newValue in
                    if newValue != node.text && !action.isEmpty {
                        store.send(action, value: newValue, number: 0)
                    }
                }
        }
        .border(.separator)
    }
}
