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
            VStack(alignment: .leading, spacing: 2) {
                ForEach(node.children.indices, id: \.self) { i in
                    BSKNodeView(node: node.children[i], store: store)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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


/// Semantic & hex color resolver so Blood widgets adapt natively to Dark, Light, and System themes.
enum BSKColors {
    static func resolve(_ token: String) -> Color? {
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if t.isEmpty { return nil }
        switch t {
        case "window", "chrome": return Color(nsColor: .windowBackgroundColor)
        case "panel", "control": return Color(nsColor: .controlBackgroundColor)
        case "underpage": return Color(nsColor: .underPageBackgroundColor)
        case "header": return Color(nsColor: .controlBackgroundColor).opacity(0.85)
        case "separator": return Color(nsColor: .separatorColor)
        case "accent": return Color(nsColor: .controlAccentColor)
        case "accent_soft", "selected": return Color(nsColor: .controlAccentColor).opacity(0.22)
        case "primary": return .primary
        case "secondary": return .secondary
        case "white": return .white
        case "blue": return .blue
        case "green": return .green
        case "orange": return .orange
        case "red": return .red
        case "purple": return .purple
        case "yellow": return .yellow
        case "clear": return .clear
        default:
            let clean = t.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
            guard clean.count == 6, let val = UInt64(clean, radix: 16) else { return nil }
            return Color(
                red: Double((val >> 16) & 0xFF) / 255.0,
                green: Double((val >> 8) & 0xFF) / 255.0,
                blue: Double(val & 0xFF) / 255.0
            )
        }
    }
}

/// Compact native macOS toolbar icon button with hover highlight and tooltip (Delphi/Xcode style).
struct BSKQuickButtonView: View {
    let node: BSKNode
    let action: String
    let store: BSKStore<BSKWindow>
    @State private var hover = false

    var body: some View {
        let tint = BSKColors.resolve(node.fg) ?? .primary
        Button {
            store.send(action, value: node.value, number: node.number)
        } label: {
            Image(systemName: node.text.isEmpty ? "star" : node.text)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(node.disabled ? Color.secondary.opacity(0.45) : tint)
                .frame(width: 24, height: 24)
                .background(
                    hover && !node.disabled ? Color.accentColor.opacity(0.18) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 4)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(node.disabled)
        .onHover { hover = $0 }
    }
}

/// Compact Delphi-style top or bottom tab strip with active accent bar and optional SF Symbols.
struct BSKTabStripView: View {
    let node: BSKNode
    let action: String
    let store: BSKStore<BSKWindow>

    var body: some View {
        let isTop = node.style == "top"
        HStack(spacing: 0) {
            ForEach(node.items.indices, id: \.self) { i in
                let title = node.items[i]
                let icon = i < node.columns.count ? node.columns[i] : ""
                let active = title == node.selected || Int64(i) == node.number && node.selected.isEmpty
                Button {
                    store.send(action, value: title, number: Int64(i))
                } label: {
                    HStack(spacing: 5) {
                        if !icon.isEmpty {
                            Image(systemName: icon)
                                .font(.system(size: 11))
                                .foregroundStyle(active ? Color.accentColor : .secondary)
                        }
                        Text(title)
                            .font(.system(size: 11, weight: active ? .semibold : .regular))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 25)
                    .background(active ? Color(nsColor: .controlBackgroundColor) : Color.clear)
                    .overlay(alignment: isTop ? .top : .bottom) {
                        if active {
                            Color.accentColor.frame(height: 2)
                        }
                    }
                }
                .buttonStyle(.plain)
                Divider().frame(height: 18)
            }
        }
        .frame(height: 25)
    }
}

/// Compact 22px IDE row with SF Symbol, color tint, indent, selection highlight, and click action.
struct BSKIconRowView: View {
    let node: BSKNode
    let action: String
    let store: BSKStore<BSKWindow>

    var body: some View {
        let tint = BSKColors.resolve(node.fg) ?? Color.accentColor
        let indent = max(6, CGFloat(node.x))
        Button {
            store.send(action, value: node.value.isEmpty ? node.label : node.value, number: node.number)
        } label: {
            HStack(spacing: 6) {
                if !node.text.isEmpty {
                    Image(systemName: node.text)
                        .font(.system(size: 12))
                        .foregroundStyle(node.flag ? Color.white : tint)
                        .frame(width: 15)
                }
                Text(node.label)
                    .font(.system(size: 12, weight: node.style == "bold" ? .semibold : .regular))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 2)
            }
            .padding(.leading, indent)
            .padding(.trailing, 6)
            .frame(height: 22)
            .contentShape(Rectangle())
            .foregroundStyle(node.flag ? Color.white : Color.primary)
            .background(node.flag ? Color.accentColor : Color.clear)
        }
        .buttonStyle(.plain)
    }
}

private struct BSKDrawCmd: Decodable {
    var op: String
    var x: Double?
    var y: Double?
    var w: Double?
    var h: Double?
    var x2: Double?
    var y2: Double?
    var r: Double?
    var color: String?
    var stroke: Bool?
    var line_width: Double?
    var text: String?
    var step: Double?
}

/// Tier-2 custom 2D vector widget rendered natively on SwiftUI Canvas from Blood JSON draw commands.
struct BSKDrawView: View {
    let node: BSKNode
    let action: String
    let store: BSKStore<BSKWindow>

    private var commands: [BSKDrawCmd] {
        guard let data = node.text.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([BSKDrawCmd].self, from: data) else {
            return []
        }
        return decoded
    }

    var body: some View {
        Canvas { ctx, size in
            for cmd in commands {
                let color = BSKColors.resolve(cmd.color ?? "accent") ?? .accentColor
                let lw = CGFloat(cmd.line_width ?? 1.0)
                switch cmd.op {
                case "rect":
                    let rect = CGRect(x: cmd.x ?? 0, y: cmd.y ?? 0, width: cmd.w ?? 0, height: cmd.h ?? 0)
                    if cmd.stroke == true {
                        ctx.stroke(Path(rect), with: .color(color), lineWidth: lw)
                    } else {
                        ctx.fill(Path(rect), with: .color(color))
                    }
                case "rrect":
                    let rect = CGRect(x: cmd.x ?? 0, y: cmd.y ?? 0, width: cmd.w ?? 0, height: cmd.h ?? 0)
                    let path = Path(roundedRect: rect, cornerRadius: CGFloat(cmd.r ?? 4))
                    if cmd.stroke == true {
                        ctx.stroke(path, with: .color(color), lineWidth: lw)
                    } else {
                        ctx.fill(path, with: .color(color))
                    }
                case "line":
                    var path = Path()
                    path.move(to: CGPoint(x: cmd.x ?? 0, y: cmd.y ?? 0))
                    path.addLine(to: CGPoint(x: cmd.x2 ?? 0, y: cmd.y2 ?? 0))
                    ctx.stroke(path, with: .color(color), lineWidth: lw)
                case "circle":
                    let rad = CGFloat(cmd.r ?? 4)
                    let rect = CGRect(x: (cmd.x ?? 0) - rad, y: (cmd.y ?? 0) - rad, width: rad * 2, height: rad * 2)
                    if cmd.stroke == true {
                        ctx.stroke(Path(ellipseIn: rect), with: .color(color), lineWidth: lw)
                    } else {
                        ctx.fill(Path(ellipseIn: rect), with: .color(color))
                    }
                case "grid":
                    let step = max(4.0, cmd.step ?? 8.0)
                    var dots = Path()
                    var gx = step
                    while gx < size.width {
                        var gy = step
                        while gy < size.height {
                            dots.addRect(CGRect(x: gx, y: gy, width: 1.2, height: 1.2))
                            gy += step
                        }
                        gx += step
                    }
                    ctx.fill(dots, with: .color(color))
                case "text":
                    if let s = cmd.text {
                        ctx.draw(Text(s).font(.system(size: 11)).foregroundStyle(color), at: CGPoint(x: cmd.x ?? 0, y: cmd.y ?? 0), anchor: .topLeading)
                    }
                default:
                    break
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { pt in
            if !action.isEmpty {
                store.send(action, value: "\(Int(pt.x.rounded())):\(Int(pt.y.rounded()))", number: 0)
            }
        }
    }
}

/// Tier-3 extensible registry allowing Swift/AppKit plugin packages to register custom native views.
@MainActor
public final class BSKWidgetRegistry {
    public static let shared = BSKWidgetRegistry()
    public typealias Builder = @MainActor (BSKNode, BSKStore<BSKWindow>) -> AnyView
    private var builders: [String: Builder] = [:]

    private init() {}

    public func register(_ customKind: String, builder: @escaping Builder) {
        builders[customKind] = builder
    }

    public func build(_ customKind: String, node: BSKNode, store: BSKStore<BSKWindow>) -> AnyView? {
        builders[customKind]?(node, store)
    }
}
