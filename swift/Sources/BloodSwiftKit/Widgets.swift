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

/// Compact native macOS toolbar icon button with hover highlight and tooltip (Blood/Xcode style).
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

/// Compact Blood top or bottom tab strip with active accent bar and optional SF Symbols.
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
    var size: Double?
    var bold: Bool?
    var mono: Bool?
    var align: String?
    var alpha: Double?
    var samples: [Double]?
}

/// Tier-2 custom 2D vector widget rendered natively on SwiftUI Canvas from Blood JSON draw commands.
/// Supports click (`number = 0`), drag (`number = 1`), release (`number = 2`), and Shift+click (`+10`).
struct BSKDrawView: View {
    let node: BSKNode
    let action: String
    let store: BSKStore<BSKWindow>
    @State private var isDragging = false
    @State private var lastPoint: CGPoint? = nil

    private var commands: [BSKDrawCmd] {
        guard let data = node.text.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([BSKDrawCmd].self, from: data) else {
            return []
        }
        return decoded
    }

    private func sendMouse(_ phase: Int64, at pt: CGPoint) {
        guard !action.isEmpty else { return }
        let shiftFlag: Int64 = NSEvent.modifierFlags.contains(.shift) ? 10 : 0
        let x = Int(pt.x.rounded())
        let y = Int(pt.y.rounded())
        store.send(action, value: "\(x):\(y)", number: phase + shiftFlag)
    }

    var body: some View {
        Canvas { ctx, size in
            for cmd in commands {
                let baseColor = BSKColors.resolve(cmd.color ?? "accent") ?? .accentColor
                let color = cmd.alpha.map { baseColor.opacity($0) } ?? baseColor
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
                case "wave":
                    // Audacity-style symmetric peak waveform (samples in 0.0...1.0 or -1.0...1.0)
                    if let samples = cmd.samples, !samples.isEmpty {
                        let x0 = cmd.x ?? 0
                        let y0 = cmd.y ?? 0
                        let w = max(1.0, cmd.w ?? Double(size.width))
                        let h = max(2.0, cmd.h ?? Double(size.height))
                        let midY = y0 + h / 2.0
                        let halfH = h * 0.46
                        let stepX = w / Double(samples.count)
                        var fillPath = Path()
                        for (idx, raw) in samples.enumerated() {
                            let amp = min(1.0, abs(raw))
                            let bh = max(1.0, amp * halfH)
                            let bx = x0 + Double(idx) * stepX
                            let bw = max(1.0, stepX - 0.5)
                            fillPath.addRect(CGRect(x: bx, y: midY - bh, width: bw, height: bh * 2.0))
                        }
                        ctx.fill(fillPath, with: .color(color))
                    }
                case "polyline":
                    // Oscilloscope / automation curve (samples in -1.0...1.0 across x..x+w, y..y+h)
                    if let samples = cmd.samples, samples.count >= 2 {
                        let x0 = cmd.x ?? 0
                        let y0 = cmd.y ?? 0
                        let w = max(1.0, cmd.w ?? Double(size.width))
                        let h = max(2.0, cmd.h ?? Double(size.height))
                        let midY = y0 + h / 2.0
                        let halfH = h * 0.44
                        let stepX = w / Double(samples.count - 1)
                        var path = Path()
                        for (idx, raw) in samples.enumerated() {
                            let clamped = max(-1.0, min(1.0, raw))
                            let px = x0 + Double(idx) * stepX
                            let py = midY - clamped * halfH
                            if idx == 0 {
                                path.move(to: CGPoint(x: px, y: py))
                            } else {
                                path.addLine(to: CGPoint(x: px, y: py))
                            }
                        }
                        ctx.stroke(path, with: .color(color), lineWidth: lw)
                    }
                case "text":
                    if let s = cmd.text {
                        let fontSize = CGFloat(cmd.size ?? 11.0)
                        let weight: Font.Weight = (cmd.bold == true) ? .semibold : .regular
                        let design: Font.Design = (cmd.mono == true) ? .monospaced : .default
                        let styled = Text(s)
                            .font(.system(size: fontSize, weight: weight, design: design))
                            .foregroundStyle(color)
                        let px = cmd.x ?? 0
                        let py = cmd.y ?? 0
                        switch cmd.align {
                        case "center":
                            let cx = px + (cmd.w ?? 0) / 2.0
                            let cy = py + (cmd.h ?? 0) / 2.0
                            ctx.draw(styled, at: CGPoint(x: cx, y: cy), anchor: .center)
                        case "trailing":
                            let rx = px + (cmd.w ?? 0)
                            ctx.draw(styled, at: CGPoint(x: rx, y: py), anchor: .topTrailing)
                        default:
                            ctx.draw(styled, at: CGPoint(x: px, y: py), anchor: .topLeading)
                        }
                    }
                default:
                    break
                }
            }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { val in
                    let pt = val.location
                    if !isDragging {
                        isDragging = true
                        lastPoint = pt
                        sendMouse(0, at: pt)
                    } else if let prev = lastPoint {
                        let dx = pt.x - prev.x
                        let dy = pt.y - prev.y
                        if (dx * dx + dy * dy) >= 9.0 {
                            lastPoint = pt
                            sendMouse(1, at: pt)
                        }
                    }
                }
                .onEnded { val in
                    let wasDragging = isDragging
                    isDragging = false
                    lastPoint = nil
                    if wasDragging {
                        sendMouse(2, at: val.location)
                    }
                }
        )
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


/// Higher-order proportional binary split container (`dock_split`) that fills 100% of available space
/// with live draggable dividers and zero overlap (Blender / VS Code / Blood docking model).
struct BSKDockSplitView: View {
    let node: BSKNode
    let store: BSKStore<BSKWindow>
    @State private var dragRatio: Double? = nil

    private var isHorizontal: Bool { node.style != "v" }
    private var baseRatio: Double {
        let r = node.x > 0.05 && node.x < 0.95 ? node.x : 0.5
        return min(0.88, max(0.12, r))
    }

    var body: some View {
        let ratio = dragRatio ?? baseRatio
        GeometryReader { geo in
            let total = isHorizontal ? geo.size.width : geo.size.height
            let dividerThick: CGFloat = 5
            let usable = max(40, total - dividerThick)
            let firstSize = max(80, min(usable - 80, usable * CGFloat(ratio)))
            let secondSize = max(80, usable - firstSize)

            if node.children.count >= 2 {
                if isHorizontal {
                    HStack(spacing: 0) {
                        BSKNodeView(node: node.children[0], store: store)
                            .frame(width: firstSize, height: geo.size.height, alignment: .topLeading)
                            .clipped()
                        BSKDockDivider(vertical: false)
                            .gesture(
                                DragGesture(minimumDistance: 1, coordinateSpace: .local)
                                    .onChanged { val in
                                        let next = (firstSize + val.translation.width) / usable
                                        dragRatio = min(0.88, max(0.12, Double(next)))
                                    }
                                    .onEnded { _ in
                                        if let finalR = dragRatio {
                                            let pm = Int64((finalR * 1000.0).rounded())
                                            dragRatio = nil
                                            let act = node.action.isEmpty ? "dock_resize" : node.action
                                            store.send(act, value: node.id, number: pm)
                                        }
                                    }
                            )
                        BSKNodeView(node: node.children[1], store: store)
                            .frame(width: secondSize, height: geo.size.height, alignment: .topLeading)
                            .clipped()
                    }
                } else {
                    VStack(spacing: 0) {
                        BSKNodeView(node: node.children[0], store: store)
                            .frame(width: geo.size.width, height: firstSize, alignment: .topLeading)
                            .clipped()
                        BSKDockDivider(vertical: true)
                            .gesture(
                                DragGesture(minimumDistance: 1, coordinateSpace: .local)
                                    .onChanged { val in
                                        let next = (firstSize + val.translation.height) / usable
                                        dragRatio = min(0.88, max(0.12, Double(next)))
                                    }
                                    .onEnded { _ in
                                        if let finalR = dragRatio {
                                            let pm = Int64((finalR * 1000.0).rounded())
                                            dragRatio = nil
                                            let act = node.action.isEmpty ? "dock_resize" : node.action
                                            store.send(act, value: node.id, number: pm)
                                        }
                                    }
                            )
                        BSKNodeView(node: node.children[1], store: store)
                            .frame(width: geo.size.width, height: secondSize, alignment: .topLeading)
                            .clipped()
                    }
                }
            } else if let only = node.children.first {
                BSKNodeView(node: only, store: store)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                    .clipped()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct BSKDockDivider: View {
    let vertical: Bool
    @State private var hovering = false

    var body: some View {
        ZStack {
            Rectangle()
                .fill(hovering ? Color.accentColor.opacity(0.28) : Color(nsColor: .windowBackgroundColor))
            Rectangle()
                .fill(hovering ? Color.accentColor : Color(nsColor: .separatorColor))
                .frame(width: vertical ? nil : 1, height: vertical ? 1 : nil)
        }
        .frame(width: vertical ? nil : 5, height: vertical ? 5 : nil)
        .contentShape(Rectangle())
        .onHover { on in
            hovering = on
            if on {
                (vertical ? NSCursor.resizeUpDown : NSCursor.resizeLeftRight).push()
            } else {
                NSCursor.pop()
            }
        }
    }
}

/// Higher-order tabbed dock leaf (`dock_leaf`) with draggable tab headers and 5-zone snap-to-split/tab drop overlay.
struct BSKDockLeafView: View {
    let node: BSKNode
    let store: BSKStore<BSKWindow>
    @State private var dropZone: String = ""

    private var activePane: BSKNode? {
        if let found = node.children.first(where: { $0.id == node.selected }) {
            return found
        }
        return node.children.first
    }

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                // Draggable tab strip header
                HStack(spacing: 0) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 0) {
                            ForEach(node.children.indices, id: \.self) { i in
                                let pane = node.children[i]
                                let isActive = pane.id == activePane?.id
                                let tint = BSKColors.resolve(pane.fg) ?? Color.accentColor
                                HStack(spacing: 5) {
                                    Button {
                                        store.send("dock_select", value: "\(node.id):\(pane.id)", number: Int64(i))
                                    } label: {
                                        HStack(spacing: 5) {
                                            if !pane.value.isEmpty {
                                                Image(systemName: pane.value)
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(isActive ? tint : .secondary)
                                            }
                                            Text(pane.label)
                                                .font(.system(size: 11, weight: isActive ? .semibold : .regular))
                                                .lineLimit(1)
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)

                                    if pane.flag {
                                        Button {
                                            store.send("dock_close", value: pane.id, number: 0)
                                        } label: {
                                            Image(systemName: "xmark")
                                                .font(.system(size: 9, weight: .medium))
                                                .foregroundStyle(.secondary)
                                        }
                                        .buttonStyle(.plain)
                                        .help("Close \(pane.label)")
                                    }
                                }
                                .padding(.horizontal, 9)
                                .frame(height: 26)
                                .background(isActive ? Color(nsColor: .controlBackgroundColor) : Color.clear)
                                .overlay(alignment: .top) {
                                    if isActive {
                                        Color.accentColor.frame(height: 2)
                                    }
                                }
                                .draggable(pane.id)
                                Divider().frame(height: 18)
                            }
                        }
                    }
                    .frame(height: 26)

                    if node.flag {
                        Button {
                            store.send("new_form", value: node.id, number: 0)
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(.plain)
                        .help("New Form Tab")
                    }
                    Spacer(minLength: 0)
                }
                .frame(height: 26)
                .background(Color(nsColor: .windowBackgroundColor))

                Divider()

                // Active pane content
                ZStack {
                    if let pane = activePane, let bodyNode = pane.children.first {
                        BSKNodeView(node: bodyNode, store: store)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    } else {
                        Color(nsColor: .controlBackgroundColor)
                    }

                    // 5-zone snap preview overlay while dragging another pane over this leaf
                    if !dropZone.isEmpty {
                        BSKDockDropOverlay(zone: dropZone, size: geo.size)
                            .allowsHitTesting(false)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            }
            .background(Color(nsColor: .controlBackgroundColor))
            .overlay(Rectangle().strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
            .onDrop(of: [UTType.plainText, UTType.utf8PlainText], delegate: BSKDockDropDelegate(
                leafId: node.id,
                size: geo.size,
                dropZone: $dropZone,
                store: store
            ))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct BSKDockDropOverlay: View {
    let zone: String
    let size: CGSize

    var body: some View {
        let w = size.width
        let h = max(40, size.height - 26)
        ZStack(alignment: .topLeading) {
            switch zone {
            case "left":
                zoneBox("Snap Left").frame(width: w * 0.45, height: h)
            case "right":
                zoneBox("Snap Right").frame(width: w * 0.45, height: h).offset(x: w * 0.55)
            case "top":
                zoneBox("Snap Top").frame(width: w, height: h * 0.45)
            case "bottom":
                zoneBox("Snap Bottom").frame(width: w, height: h * 0.45).offset(y: h * 0.55)
            default:
                zoneBox("Dock as Tab").frame(width: w, height: h)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func zoneBox(_ label: String) -> some View {
        ZStack {
            Rectangle()
                .fill(Color.accentColor.opacity(0.22))
                .overlay(Rectangle().strokeBorder(Color.accentColor, lineWidth: 2))
            Text(label)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(.regularMaterial, in: Capsule())
        }
    }
}

private struct BSKDockDropDelegate: DropDelegate {
    let leafId: String
    let size: CGSize
    @Binding var dropZone: String
    let store: BSKStore<BSKWindow>

    private func computeZone(_ pt: CGPoint) -> String {
        let rx = size.width > 0 ? pt.x / size.width : 0.5
        let ry = size.height > 0 ? pt.y / size.height : 0.5
        if rx < 0.24 { return "left" }
        if rx > 0.76 { return "right" }
        if ry < 0.24 { return "top" }
        if ry > 0.76 { return "bottom" }
        return "center"
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        dropZone = computeZone(info.location)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        dropZone = ""
    }

    func performDrop(info: DropInfo) -> Bool {
        let zone = computeZone(info.location)
        dropZone = ""
        let providers = info.itemProviders(for: [UTType.plainText, UTType.utf8PlainText])
        guard let provider = providers.first else { return false }
        _ = provider.loadObject(ofClass: NSString.self) { obj, _ in
            guard let paneId = obj as? String, !paneId.isEmpty else { return }
            Task { @MainActor in
                store.send("dock_move", value: "\(paneId):\(leafId):\(zone)", number: 0)
            }
        }
        return true
    }
}
