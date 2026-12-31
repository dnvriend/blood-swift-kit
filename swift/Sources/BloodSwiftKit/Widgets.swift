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
    let colorToken: String
}

struct BSKChartView: View {
    let node: BSKNode

    private static let fallbackColors: [Color] = [
        Color(red: 0.22, green: 0.74, blue: 0.97), // sky blue
        Color(red: 0.13, green: 0.77, blue: 0.37), // emerald
        Color(red: 0.94, green: 0.27, blue: 0.27), // coral red
        Color(red: 0.96, green: 0.62, blue: 0.04), // amber
        Color(red: 0.58, green: 0.64, blue: 0.72), // slate
        Color(red: 0.66, green: 0.55, blue: 0.98), // violet
    ]

    private var points: [BSKChartPoint] {
        node.rows.enumerated().map { idx, row in
            let lbl = row.count > 0 ? row[0] : "\(idx)"
            let val = row.count > 1 ? (Double(row[1]) ?? 0.0) : 0.0
            let col = row.count > 2 ? row[2] : ""
            return BSKChartPoint(id: idx, label: lbl, value: val, colorToken: col)
        }
    }

    private func sliceColor(for pt: BSKChartPoint) -> Color {
        BSKColors.resolve(pt.colorToken) ?? Self.fallbackColors[pt.id % Self.fallbackColors.count]
    }

    var body: some View {
        let isPie = node.style == "pie" || node.style == "donut"
        let isDonut = node.style == "donut"
        VStack(alignment: .leading, spacing: 6) {
            if !node.label.isEmpty {
                Text(node.label).font(.headline)
            }
            if isPie {
                let total = points.reduce(0.0) { $0 + max(0.0, $1.value) }
                let nonZero = points.filter { $0.value > 0.0 }
                HStack(alignment: .center, spacing: 14) {
                    ZStack {
                        if nonZero.isEmpty {
                            Circle()
                                .stroke(Color.secondary.opacity(0.35), lineWidth: 10)
                                .frame(width: 112, height: 112)
                            Text("0")
                                .font(.title2.monospacedDigit().bold())
                                .foregroundStyle(.secondary)
                        } else {
                            Chart(nonZero) { pt in
                                SectorMark(
                                    angle: .value("Value", pt.value),
                                    innerRadius: isDonut ? .ratio(0.56) : .ratio(0.0),
                                    angularInset: nonZero.count > 1 ? 1.5 : 0.0
                                )
                                .cornerRadius(isDonut ? 3 : 0)
                                .foregroundStyle(sliceColor(for: pt))
                            }
                            .chartLegend(.hidden)
                            .frame(width: 120, height: 120)
                            if isDonut {
                                VStack(spacing: 1) {
                                    Text(total == total.rounded() ? "\(Int(total))" : String(format: "%.1f", total))
                                        .font(.title3.monospacedDigit().bold())
                                    Text(node.value.isEmpty ? "total" : node.value)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(points) { pt in
                            let pct = total > 0 ? Int(((max(0.0, pt.value) / total) * 100.0).rounded()) : 0
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(sliceColor(for: pt))
                                    .frame(width: 8, height: 8)
                                Text(pt.label)
                                    .font(.caption)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Text(pt.value == pt.value.rounded() ? "\(Int(pt.value))" : String(format: "%.1f", pt.value))
                                    .font(.caption.monospacedDigit().bold())
                                Text("(\(pct)%)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 36, alignment: .trailing)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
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
    static func resolveNSColor(_ token: String) -> NSColor? {
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if t.isEmpty { return nil }
        switch t {
        case "blue": return .systemBlue
        case "green": return .systemGreen
        case "orange": return .systemOrange
        case "red": return .systemRed
        case "purple": return .systemPurple
        case "yellow": return .systemYellow
        case "white": return .white
        case "clear": return .clear
        case "primary": return .labelColor
        case "secondary": return .secondaryLabelColor
        default:
            let clean = t.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
            guard clean.count == 6, let val = UInt64(clean, radix: 16) else { return nil }
            return NSColor(
                srgbRed: CGFloat((val >> 16) & 0xFF) / 255.0,
                green: CGFloat((val >> 8) & 0xFF) / 255.0,
                blue: CGFloat(val & 0xFF) / 255.0,
                alpha: 1.0
            )
        }
    }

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

/// Native macOS cursor resolver for `BSKNode.cursor` hints.
enum BSKCursors {
    static func resolve(_ hint: String) -> NSCursor? {
        switch hint.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "", "arrow", "default": return nil
        case "ibeam", "text": return .iBeam
        case "crosshair", "cross": return .crosshair
        case "hand", "pointer", "pointing_hand": return .pointingHand
        case "resize_ew", "ew", "col_resize", "resize_leftright": return .resizeLeftRight
        case "resize_ns", "ns", "row_resize", "resize_updown": return .resizeUpDown
        case "open_hand", "grab": return .openHand
        case "closed_hand", "grabbing": return .closedHand
        default: return nil
        }
    }
}

/// View modifier applying `BSKNode.cursor` hover cursors on non-`draw_view` SwiftUI controls.
struct BSKCursorHoverModifier: ViewModifier {
    let hint: String
    @State private var pushed = false

    func body(content: Content) -> some View {
        if let cursor = BSKCursors.resolve(hint) {
            content
                .onHover { inside in
                    if inside && !pushed {
                        cursor.push()
                        pushed = true
                    } else if !inside && pushed {
                        NSCursor.pop()
                        pushed = false
                    }
                }
                .onDisappear {
                    if pushed {
                        NSCursor.pop()
                        pushed = false
                    }
                }
        } else {
            content
        }
    }
}

/// Input event encoding helpers for `BSKDrawView`.
/// Backwards-compatible encoding:
///   `phase = number % 10` (0=down, 1=drag, 2=up, 3=right-click, 4=double-click, 5=hover, 6=scroll, 7=pinch)
///   `mods  = number / 10` (bit0=shift +10, bit1=cmd +20, bit2=opt +40, bit3=ctrl +80)
enum BSKDrawInput {
    static func modifierCode(_ flags: NSEvent.ModifierFlags) -> Int64 {
        var code: Int64 = 0
        if flags.contains(.shift)   { code += 10 }
        if flags.contains(.command) { code += 20 }
        if flags.contains(.option)  { code += 40 }
        if flags.contains(.control) { code += 80 }
        return code
    }

    static func encodeNumber(phase: Int64, modifiers: NSEvent.ModifierFlags) -> Int64 {
        phase + modifierCode(modifiers)
    }

    static func formatPoint(_ pt: CGPoint) -> String {
        "\(Int(pt.x.rounded())):\(Int(pt.y.rounded()))"
    }

    static func formatScroll(dx: CGFloat, dy: CGFloat, precise: Bool) -> (dx: Int, dy: Int, value: String) {
        let scale: CGFloat = precise ? 1.0 : 12.0
        let ix = Int((dx * scale).rounded())
        let iy = Int((dy * scale).rounded())
        return (ix, iy, "\(ix):\(iy)")
    }

    static func formatPinch(magnification: CGFloat, at pt: CGPoint) -> (deltaX1000: Int, value: String) {
        let d = Int((magnification * 1000.0).rounded())
        let x = Int(pt.x.rounded())
        let y = Int(pt.y.rounded())
        return (d, "\(d):\(x):\(y)")
    }
}

/// Thread-safe bounded `CGImage` cache + 256-entry RGB palette LUTs for `"heatmap"` spectrogram tiles.
final class BSKHeatmapCache: @unchecked Sendable {
    static let shared = BSKHeatmapCache()

    private struct RGB: Sendable {
        let r: UInt8
        let g: UInt8
        let b: UInt8
    }

    private struct CacheKey: Hashable {
        let cols: Int
        let rows: Int
        let palette: String
        let cells: [Int]
    }

    private let lock = NSLock()
    private var entries: [CacheKey: CGImage] = [:]
    private var order: [CacheKey] = []
    private let maxEntries = 24

    private static let roseusLUT: [RGB] = buildLUT([
        (0.00, 10,  11,  24),
        (0.20, 30,  39,  122),
        (0.42, 110, 37,  148),
        (0.65, 200, 62,  125),
        (0.85, 242, 140, 106),
        (1.00, 254, 247, 230),
    ])

    private static let classicLUT: [RGB] = buildLUT([
        (0.00, 13,  17,  26),
        (0.20, 29,  78,  216),
        (0.45, 6,   182, 212),
        (0.70, 250, 204, 21),
        (0.88, 239, 68,  68),
        (1.00, 255, 255, 255),
    ])

    private static let grayscaleLUT: [RGB] = (0..<256).map { i in
        let c = UInt8(i)
        return RGB(r: c, g: c, b: c)
    }

    private static func buildLUT(_ stops: [(Double, Double, Double, Double)]) -> [RGB] {
        var lut: [RGB] = []
        lut.reserveCapacity(256)
        for i in 0..<256 {
            let t = Double(i) / 255.0
            var lo = stops[0]
            var hi = stops[stops.count - 1]
            for s in 0..<(stops.count - 1) {
                if t >= stops[s].0 && t <= stops[s + 1].0 {
                    lo = stops[s]
                    hi = stops[s + 1]
                    break
                }
            }
            let span = max(1e-9, hi.0 - lo.0)
            let f = max(0.0, min(1.0, (t - lo.0) / span))
            let r = UInt8(max(0, min(255, Int((lo.1 + (hi.1 - lo.1) * f).rounded()))))
            let g = UInt8(max(0, min(255, Int((lo.2 + (hi.2 - lo.2) * f).rounded()))))
            let b = UInt8(max(0, min(255, Int((lo.3 + (hi.3 - lo.3) * f).rounded()))))
            lut.append(RGB(r: r, g: g, b: b))
        }
        return lut
    }

    private static func normalizePalette(_ palette: String) -> String {
        switch palette.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "classic": return "classic"
        case "grayscale", "greyscale", "gray": return "grayscale"
        default: return "roseus"
        }
    }

    private static func lutFor(_ normPalette: String) -> [RGB] {
        switch normPalette {
        case "classic": return classicLUT
        case "grayscale": return grayscaleLUT
        default: return roseusLUT
        }
    }

    func paletteRGB(_ palette: String, intensity: Int) -> (UInt8, UInt8, UInt8) {
        let lut = Self.lutFor(Self.normalizePalette(palette))
        let idx = max(0, min(255, intensity))
        let rgb = lut[idx]
        return (rgb.r, rgb.g, rgb.b)
    }

    func image(cols: Int, rows: Int, cells: [Int], palette: String) -> CGImage? {
        guard cols > 0, rows > 0, cols <= 8192, rows <= 8192 else { return nil }
        let total = cols * rows
        guard total <= 4_194_304 else { return nil }
        let normPalette = Self.normalizePalette(palette)
        let key = CacheKey(cols: cols, rows: rows, palette: normPalette, cells: cells)

        lock.lock()
        if let hit = entries[key] {
            lock.unlock()
            return hit
        }
        lock.unlock()

        let lut = Self.lutFor(normPalette)
        var rgba = [UInt8](repeating: 0, count: total * 4)
        let cellCount = cells.count
        for i in 0..<total {
            let v = i < cellCount ? max(0, min(255, cells[i])) : 0
            let rgb = lut[v]
            let off = i * 4
            rgba[off] = rgb.r
            rgba[off + 1] = rgb.g
            rgba[off + 2] = rgb.b
            rgba[off + 3] = 255
        }

        let data = Data(rgba) as CFData
        guard let provider = CGDataProvider(data: data) else { return nil }
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let cgImage = CGImage(
            width: cols,
            height: rows,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: cols * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        ) else {
            return nil
        }

        lock.lock()
        if entries[key] == nil {
            if order.count >= maxEntries {
                let oldest = order.removeFirst()
                entries.removeValue(forKey: oldest)
            }
            order.append(key)
            entries[key] = cgImage
        }
        lock.unlock()
        return cgImage
    }

    func clear() {
        lock.lock()
        entries.removeAll()
        order.removeAll()
        lock.unlock()
    }
}

struct BSKDrawCmd: Decodable {
    var op: String
    var x: Double?
    var y: Double?
    var w: Double?
    var h: Double?
    var x2: Double?
    var y2: Double?
    var r: Double?
    var color: String?
    var color2: String?
    var stroke: Bool?
    var closed: Bool?
    var line_width: Double?
    var text: String?
    var step: Double?
    var size: Double?
    var bold: Bool?
    var mono: Bool?
    var align: String?
    var alpha: Double?
    var samples: [Double]?
    var mins: [Double]?
    var maxs: [Double]?
    var rms: [Double]?
    var points: [[Double]]?
    var cols: Int?
    var rows: Int?
    var cells: [Int]?
    var palette: String?
}

/// Transparent flipped `NSView` overlay providing full native macOS pointer, right-click, double-click,
/// hover, scroll wheel, trackpad pinch/magnify, modifier keys, and cursor rects scoped to `BSKDrawView`.
@MainActor
final class BSKDrawEventNSView: NSView {
    var action: String = ""
    var cursorHint: String = ""
    var trackHover: Bool = false
    var hasContextMenu: Bool = false
    var onEmit: ((String, String, Int64) -> Void)?

    private var isDragging = false
    private var lastDragPoint: CGPoint?
    private var lastHoverPoint: CGPoint?
    private var lastHoverTime: TimeInterval = 0
    private var hoverTrackingArea: NSTrackingArea?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.invalidateCursorRects(for: self)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if let cursor = BSKCursors.resolve(cursorHint) {
            addCursorRect(bounds, cursor: cursor)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = hoverTrackingArea {
            removeTrackingArea(existing)
            hoverTrackingArea = nil
        }
        guard trackHover && !action.isEmpty else { return }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    private func emitPhase(_ phase: Int64, value: String, modifiers: NSEvent.ModifierFlags) {
        guard !action.isEmpty else { return }
        onEmit?(action, value, BSKDrawInput.encodeNumber(phase: phase, modifiers: modifiers))
    }

    func handleMouseDown(at pt: CGPoint, clickCount: Int, modifiers: NSEvent.ModifierFlags) {
        isDragging = true
        lastDragPoint = pt
        let phase: Int64 = clickCount >= 2 ? 4 : 0
        emitPhase(phase, value: BSKDrawInput.formatPoint(pt), modifiers: modifiers)
    }

    func handleMouseDragged(at pt: CGPoint, modifiers: NSEvent.ModifierFlags) {
        if !isDragging {
            isDragging = true
            lastDragPoint = pt
            emitPhase(0, value: BSKDrawInput.formatPoint(pt), modifiers: modifiers)
        } else if let prev = lastDragPoint {
            let dx = pt.x - prev.x
            let dy = pt.y - prev.y
            if (dx * dx + dy * dy) >= 9.0 {
                lastDragPoint = pt
                emitPhase(1, value: BSKDrawInput.formatPoint(pt), modifiers: modifiers)
            }
        }
    }

    func handleMouseUp(at pt: CGPoint, modifiers: NSEvent.ModifierFlags) {
        let wasDragging = isDragging
        isDragging = false
        lastDragPoint = nil
        if wasDragging {
            emitPhase(2, value: BSKDrawInput.formatPoint(pt), modifiers: modifiers)
        }
    }

    func handleRightMouseDown(at pt: CGPoint, modifiers: NSEvent.ModifierFlags) {
        emitPhase(3, value: BSKDrawInput.formatPoint(pt), modifiers: modifiers)
    }

    func handleMouseMoved(at pt: CGPoint, modifiers: NSEvent.ModifierFlags, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard trackHover && !action.isEmpty else { return }
        if let prev = lastHoverPoint {
            let dx = pt.x - prev.x
            let dy = pt.y - prev.y
            if (dx * dx + dy * dy) < 9.0 || (now - lastHoverTime) < 0.025 {
                return
            }
        }
        lastHoverPoint = pt
        lastHoverTime = now
        emitPhase(5, value: BSKDrawInput.formatPoint(pt), modifiers: modifiers)
    }

    func handleScroll(dx: CGFloat, dy: CGFloat, precise: Bool, modifiers: NSEvent.ModifierFlags) {
        let formatted = BSKDrawInput.formatScroll(dx: dx, dy: dy, precise: precise)
        guard formatted.dx != 0 || formatted.dy != 0 else { return }
        emitPhase(6, value: formatted.value, modifiers: modifiers)
    }

    func handleMagnify(magnification: CGFloat, at pt: CGPoint, modifiers: NSEvent.ModifierFlags) {
        let formatted = BSKDrawInput.formatPinch(magnification: magnification, at: pt)
        guard formatted.deltaX1000 != 0 else { return }
        emitPhase(7, value: formatted.value, modifiers: modifiers)
    }

    override func mouseDown(with event: NSEvent) {
        guard !action.isEmpty else {
            super.mouseDown(with: event)
            return
        }
        let pt = convert(event.locationInWindow, from: nil)
        handleMouseDown(at: pt, clickCount: event.clickCount, modifiers: event.modifierFlags)
    }

    override func mouseDragged(with event: NSEvent) {
        guard !action.isEmpty else {
            super.mouseDragged(with: event)
            return
        }
        let pt = convert(event.locationInWindow, from: nil)
        handleMouseDragged(at: pt, modifiers: event.modifierFlags)
    }

    override func mouseUp(with event: NSEvent) {
        guard !action.isEmpty else {
            super.mouseUp(with: event)
            return
        }
        let pt = convert(event.locationInWindow, from: nil)
        handleMouseUp(at: pt, modifiers: event.modifierFlags)
    }

    override func rightMouseDown(with event: NSEvent) {
        if hasContextMenu || action.isEmpty {
            super.rightMouseDown(with: event)
            return
        }
        let pt = convert(event.locationInWindow, from: nil)
        handleRightMouseDown(at: pt, modifiers: event.modifierFlags)
    }

    override func mouseMoved(with event: NSEvent) {
        guard trackHover && !action.isEmpty else {
            super.mouseMoved(with: event)
            return
        }
        let pt = convert(event.locationInWindow, from: nil)
        guard bounds.contains(pt) else { return }
        handleMouseMoved(at: pt, modifiers: event.modifierFlags)
    }

    override func mouseExited(with event: NSEvent) {
        lastHoverPoint = nil
        super.mouseExited(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        guard !action.isEmpty else {
            super.scrollWheel(with: event)
            return
        }
        handleScroll(
            dx: event.scrollingDeltaX,
            dy: event.scrollingDeltaY,
            precise: event.hasPreciseScrollingDeltas,
            modifiers: event.modifierFlags
        )
    }

    override func magnify(with event: NSEvent) {
        guard !action.isEmpty else {
            super.magnify(with: event)
            return
        }
        let pt = convert(event.locationInWindow, from: nil)
        handleMagnify(magnification: event.magnification, at: pt, modifiers: event.modifierFlags)
    }
}

private struct BSKDrawEventOverlay: NSViewRepresentable {
    let action: String
    let cursorHint: String
    let trackHover: Bool
    let hasContextMenu: Bool
    let store: BSKStore<BSKWindow>

    func makeNSView(context: Context) -> BSKDrawEventNSView {
        let v = BSKDrawEventNSView(frame: .zero)
        v.action = action
        v.cursorHint = cursorHint
        v.trackHover = trackHover
        v.hasContextMenu = hasContextMenu
        v.onEmit = { [store] act, val, num in
            store.send(act, value: val, number: num)
        }
        return v
    }

    func updateNSView(_ nsView: BSKDrawEventNSView, context: Context) {
        let cursorChanged = nsView.cursorHint != cursorHint
        let hoverChanged = nsView.trackHover != trackHover || nsView.action != action
        nsView.action = action
        nsView.cursorHint = cursorHint
        nsView.trackHover = trackHover
        nsView.hasContextMenu = hasContextMenu
        nsView.onEmit = { [store] act, val, num in
            store.send(act, value: val, number: num)
        }
        if hoverChanged {
            nsView.updateTrackingAreas()
        }
        if cursorChanged {
            nsView.window?.invalidateCursorRects(for: nsView)
        }
    }
}

/// Tier-2 custom 2D vector/raster widget rendered natively on SwiftUI Canvas from Blood JSON draw commands.
/// Supports down (`0`), drag (`1`), up (`2`), right-click (`3`), double-click (`4`), hover (`5`),
/// scroll (`6`), pinch (`7`), and modifiers (`shift +10`, `cmd +20`, `opt +40`, `ctrl +80`).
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
                case "minmax_wave":
                    // Audacity-style asymmetric min/max peak + optional RMS inner dual-tone waveform
                    if let mins = cmd.mins, let maxs = cmd.maxs {
                        let n = min(mins.count, maxs.count)
                        if n > 0 {
                            let x0 = cmd.x ?? 0
                            let y0 = cmd.y ?? 0
                            let w = max(1.0, cmd.w ?? Double(size.width))
                            let h = max(2.0, cmd.h ?? Double(size.height))
                            let midY = y0 + h / 2.0
                            let halfH = h * 0.48
                            let stepX = w / Double(n)
                            let bw = max(1.0, stepX)
                            var peakPath = Path()
                            for i in 0..<n {
                                let lo = max(-1.0, min(1.0, mins[i]))
                                let hi = max(-1.0, min(1.0, maxs[i]))
                                let vMin = min(lo, hi)
                                let vMax = max(lo, hi)
                                let topY = midY - vMax * halfH
                                let botY = midY - vMin * halfH
                                let bh = max(1.0, botY - topY)
                                let bx = x0 + Double(i) * stepX
                                peakPath.addRect(CGRect(x: bx, y: topY, width: bw, height: bh))
                            }
                            ctx.fill(peakPath, with: .color(color))

                            if let rmsArr = cmd.rms, !rmsArr.isEmpty {
                                let rmsCount = min(n, rmsArr.count)
                                let rmsBase = cmd.color2.flatMap { BSKColors.resolve($0) } ?? baseColor.opacity(0.65)
                                let rmsColor = cmd.alpha.map { rmsBase.opacity($0) } ?? rmsBase
                                var rmsPath = Path()
                                for i in 0..<rmsCount {
                                    let lo = max(-1.0, min(1.0, mins[i]))
                                    let hi = max(-1.0, min(1.0, maxs[i]))
                                    let vMin = min(lo, hi)
                                    let vMax = max(lo, hi)
                                    let peakTop = midY - vMax * halfH
                                    let peakBot = midY - vMin * halfH
                                    let amp = max(0.0, min(1.0, abs(rmsArr[i])))
                                    let rTop = max(peakTop, midY - amp * halfH)
                                    let rBot = min(peakBot, midY + amp * halfH)
                                    if rBot > rTop {
                                        let bx = x0 + Double(i) * stepX
                                        rmsPath.addRect(CGRect(x: bx, y: rTop, width: bw, height: max(1.0, rBot - rTop)))
                                    }
                                }
                                ctx.fill(rmsPath, with: .color(rmsColor))
                            }
                        }
                    }
                case "polygon":
                    // Filled or stroked arbitrary 2D polygon/curve from [[x, y], ...]
                    if let pts = cmd.points {
                        let valid = pts.compactMap { p -> CGPoint? in
                            guard p.count >= 2 else { return nil }
                            return CGPoint(x: p[0], y: p[1])
                        }
                        if valid.count >= 2 {
                            var path = Path()
                            path.move(to: valid[0])
                            for i in 1..<valid.count {
                                path.addLine(to: valid[i])
                            }
                            if cmd.stroke == true {
                                if cmd.closed ?? true {
                                    path.closeSubpath()
                                }
                                ctx.stroke(path, with: .color(color), lineWidth: lw)
                            } else if valid.count >= 3 {
                                path.closeSubpath()
                                ctx.fill(path, with: .color(color))
                            }
                        }
                    }
                case "heatmap":
                    // Cached CGImage 2D spectrogram / heatmap tile (row-major top-to-bottom)
                    if let cols = cmd.cols, let rows = cmd.rows, let cells = cmd.cells, cols > 0, rows > 0 {
                        let x0 = cmd.x ?? 0
                        let y0 = cmd.y ?? 0
                        let w = max(1.0, cmd.w ?? Double(size.width))
                        let h = max(1.0, cmd.h ?? Double(size.height))
                        if let cgImg = BSKHeatmapCache.shared.image(
                            cols: cols,
                            rows: rows,
                            cells: cells,
                            palette: cmd.palette ?? "roseus"
                        ) {
                            let rect = CGRect(x: x0, y: y0, width: w, height: h)
                            let img = Image(decorative: cgImg, scale: 1.0).interpolation(.medium)
                            let resolved = ctx.resolve(img)
                            if let alpha = cmd.alpha {
                                var layerCtx = ctx
                                layerCtx.opacity = max(0.0, min(1.0, alpha))
                                layerCtx.draw(resolved, in: rect)
                            } else {
                                ctx.draw(resolved, in: rect)
                            }
                        }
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
        .overlay {
            if !action.isEmpty || !node.cursor.isEmpty {
                BSKDrawEventOverlay(
                    action: action,
                    cursorHint: node.cursor,
                    trackHover: node.flag,
                    hasContextMenu: !node.menu_items.isEmpty,
                    store: store
                )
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

/// Native macOS syntax/severity-highlighted scrollable log & error viewer (`NSTextView` + `NSScrollView`).
/// Supports `⌘C` copy, `⌘F` native find bar, live case-insensitive filtering, line numbers, and optional auto-tail.
struct BSKLogViewerView: NSViewRepresentable {
    let text: String
    let filterText: String
    let autoScroll: Bool

    final class Coordinator {
        var lastText: String = "\u{0000}"
        var lastFilter: String = "\u{0000}"
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        scroll.drawsBackground = true
        scroll.backgroundColor = NSColor(srgbRed: 0.043, green: 0.059, blue: 0.090, alpha: 1.0)

        let tv = NSTextView()
        tv.isEditable = false
        tv.isSelectable = true
        tv.isRichText = true
        tv.usesFindBar = true
        tv.isIncrementalSearchingEnabled = true
        tv.drawsBackground = true
        tv.backgroundColor = NSColor(srgbRed: 0.043, green: 0.059, blue: 0.090, alpha: 1.0)
        tv.textContainerInset = NSSize(width: 8, height: 8)
        tv.isHorizontallyResizable = false
        tv.isVerticallyResizable = true
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.textContainer?.containerSize = NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude)
        scroll.documentView = tv
        applyAttributedLogs(to: tv, coordinator: context.coordinator)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? NSTextView else { return }
        applyAttributedLogs(to: tv, coordinator: context.coordinator)
    }

    private func applyAttributedLogs(to tv: NSTextView, coordinator: Coordinator) {
        if coordinator.lastText == text && coordinator.lastFilter == filterText {
            return
        }
        coordinator.lastText = text
        coordinator.lastFilter = filterText

        let attributed = Self.buildAttributedLog(text: text, filterText: filterText)
        tv.textStorage?.setAttributedString(attributed)
        if autoScroll {
            tv.scrollToEndOfDocument(nil)
        }
    }

    static func buildAttributedLog(text: String, filterText: String) -> NSAttributedString {
        let baseFont = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        let boldFont = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .semibold)
        let gutterColor = NSColor(srgbRed: 0.34, green: 0.42, blue: 0.53, alpha: 1.0)
        let normalColor = NSColor(srgbRed: 0.82, green: 0.86, blue: 0.91, alpha: 1.0)
        let errorColor = NSColor(srgbRed: 0.98, green: 0.45, blue: 0.45, alpha: 1.0)
        let errorBg = NSColor(srgbRed: 0.94, green: 0.27, blue: 0.27, alpha: 0.14)
        let warnColor = NSColor(srgbRed: 0.98, green: 0.75, blue: 0.15, alpha: 1.0)
        let headerColor = NSColor(srgbRed: 0.22, green: 0.74, blue: 0.97, alpha: 1.0)
        let headerBg = NSColor(srgbRed: 0.22, green: 0.74, blue: 0.97, alpha: 0.08)
        let okColor = NSColor(srgbRed: 0.29, green: 0.87, blue: 0.50, alpha: 1.0)

        let para = NSMutableParagraphStyle()
        para.lineSpacing = 2.0

        let out = NSMutableAttributedString()
        let rawLines = text.components(separatedBy: .newlines)
        let needle = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        var shown = 0
        for (idx, line) in rawLines.enumerated() {
            if !needle.isEmpty && !line.lowercased().contains(needle) {
                continue
            }
            shown += 1
            let lineNo = String(format: "%4d │ ", idx + 1)
            let lo = line.lowercased()

            let isHeader = line.hasPrefix("===") || line.hasPrefix("---") || line.hasPrefix("[plasma-") || line.hasPrefix("[model]") || line.hasPrefix("[gcs-push]")
            let isError = !isHeader && (
                lo.contains("error") || lo.contains("fail ") || lo.contains("failed") ||
                lo.contains("traceback") || lo.contains("exception") || lo.contains("runtimeerror") ||
                lo.contains("typeerror") || lo.contains("valueerror") || lo.contains("assertionerror") ||
                lo.contains("exited with code") || lo.contains("timed out") || lo.contains("[stderr]") ||
                line.contains("❱")
            )
            let isWarn = !isHeader && !isError && (lo.contains("warn") || lo.contains("deprecated"))
            let isOk = !isHeader && !isError && !isWarn && (lo.contains("succeeded") || lo.contains("passed") || lo.contains("[ok]") || lo.contains("cleanup_ok=true"))

            var gutterAttrs: [NSAttributedString.Key: Any] = [
                .font: baseFont,
                .foregroundColor: gutterColor,
                .paragraphStyle: para,
            ]
            var lineAttrs: [NSAttributedString.Key: Any] = [
                .font: isHeader ? boldFont : baseFont,
                .foregroundColor: isHeader ? headerColor : (isError ? errorColor : (isWarn ? warnColor : (isOk ? okColor : normalColor))),
                .paragraphStyle: para,
            ]
            if isError {
                gutterAttrs[.backgroundColor] = errorBg
                lineAttrs[.backgroundColor] = errorBg
            } else if isHeader {
                gutterAttrs[.backgroundColor] = headerBg
                lineAttrs[.backgroundColor] = headerBg
            }

            out.append(NSAttributedString(string: lineNo, attributes: gutterAttrs))
            out.append(NSAttributedString(string: line + "\n", attributes: lineAttrs))
        }

        if shown == 0 {
            let emptyMsg = needle.isEmpty ? "(No log output yet)" : "(No lines match '\(filterText)')"
            out.append(NSAttributedString(string: emptyMsg, attributes: [
                .font: baseFont,
                .foregroundColor: gutterColor,
                .paragraphStyle: para,
            ]))
        }
        return out
    }
}

/// Native macOS System Settings grouped section (`kind == "settings_group"`):
/// bold section title above a rounded grouped container with inset hairline row dividers,
/// left-aligned labels (plus optional muted second-line subtitle via `\n`), and right-aligned
/// switches, pop-up pickers, checkboxes, sliders, steppers, segmented controls, and value labels.
struct BSKSettingsGroupView: View {
    let node: BSKNode
    let store: BSKStore<BSKWindow>

    private func splitTitleAndSub(_ raw: String) -> (String, String) {
        if let idx = raw.firstIndex(of: "\n") {
            let t = String(raw[..<idx]).trimmingCharacters(in: .whitespaces)
            let s = String(raw[raw.index(after: idx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            return (t, s)
        }
        return (raw, "")
    }

    @ViewBuilder
    private func rowLabel(_ rawTitle: String, extraSub: String = "") -> some View {
        let (title, splitSub) = splitTitleAndSub(rawTitle)
        let sub = !splitSub.isEmpty ? splitSub : extraSub
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(.primary)
            if !sub.isEmpty {
                Text(sub)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func settingsRow(_ child: BSKNode) -> some View {
        let emitAction = child.action.isEmpty ? child.id : child.action
        switch child.kind {
        case "toggle":
            HStack(alignment: .center, spacing: 12) {
                let extra = (child.text != "true" && child.text != "false") ? child.text : ""
                rowLabel(child.label, extraSub: extra)
                Spacer(minLength: 16)
                Toggle("", isOn: Binding(
                    get: { child.flag },
                    set: { newVal in
                        store.send(emitAction, value: newVal ? "true" : "false", number: newVal ? 1 : 0)
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }
        case "checkbox":
            HStack(alignment: .center, spacing: 12) {
                let extra = (child.text != "true" && child.text != "false") ? child.text : ""
                rowLabel(child.label, extraSub: extra)
                Spacer(minLength: 16)
                Toggle("", isOn: Binding(
                    get: { child.flag },
                    set: { newVal in
                        store.send(emitAction, value: newVal ? "true" : "false", number: newVal ? 1 : 0)
                    }
                ))
                .labelsHidden()
                .toggleStyle(.checkbox)
            }
        case "picker":
            HStack(alignment: .center, spacing: 12) {
                rowLabel(child.label, extraSub: child.text)
                Spacer(minLength: 16)
                Picker("", selection: Binding(
                    get: { Int(child.number) },
                    set: { idx in
                        let val = idx >= 0 && idx < child.items.count ? child.items[idx] : ""
                        store.send(emitAction, value: val, number: Int64(idx))
                    }
                )) {
                    ForEach(child.items.indices, id: \.self) { j in
                        Text(child.items[j]).tag(j)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
            }
        case "segmented":
            HStack(alignment: .center, spacing: 12) {
                rowLabel(child.label)
                Spacer(minLength: 16)
                Picker("", selection: Binding(
                    get: { Int(child.number) },
                    set: { idx in
                        let val = idx >= 0 && idx < child.items.count ? child.items[idx] : ""
                        store.send(emitAction, value: val, number: Int64(idx))
                    }
                )) {
                    ForEach(child.items.indices, id: \.self) { j in
                        Text(child.items[j]).tag(j)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
            }
        case "slider":
            HStack(alignment: .center, spacing: 12) {
                rowLabel(child.label)
                Spacer(minLength: 16)
                Slider(
                    value: Binding(
                        get: { Double(child.number) },
                        set: { val in store.send(emitAction, value: "\(Int(val))", number: Int64(val)) }
                    ),
                    in: 0...100
                )
                .frame(width: 170)
            }
        case "stepper":
            HStack(alignment: .center, spacing: 12) {
                rowLabel(child.label)
                Spacer(minLength: 16)
                Stepper("", value: Binding(
                    get: { Int(child.number) },
                    set: { val in store.send(emitAction, value: "\(val)", number: Int64(val)) }
                ), in: 0...100)
                .labelsHidden()
            }
        case "text_field":
            HStack(alignment: .center, spacing: 12) {
                rowLabel(child.label)
                Spacer(minLength: 16)
                BSKTextFieldView(label: "", text: child.text, action: emitAction, store: store)
                    .frame(width: 210)
            }
        case "card":
            if child.children.isEmpty && !child.label.isEmpty && !child.text.isEmpty {
                HStack(alignment: .center, spacing: 12) {
                    rowLabel(child.label)
                    Spacer(minLength: 16)
                    Text(child.text)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .multilineTextAlignment(.trailing)
                }
            } else {
                BSKNodeView(node: child, store: store)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case "heading", "label", "caption":
            if !child.label.isEmpty && !child.text.isEmpty {
                HStack(alignment: .center, spacing: 12) {
                    rowLabel(child.label)
                    Spacer(minLength: 16)
                    Text(child.text)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .multilineTextAlignment(.trailing)
                }
            } else {
                rowLabel(child.label.isEmpty ? child.text : child.label)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case "hstack":
            HStack(alignment: .center, spacing: 12) {
                if let first = child.children.first,
                   (first.kind == "heading" || first.kind == "label" || first.kind == "caption"),
                   child.children.count >= 2 {
                    rowLabel(first.label.isEmpty ? first.text : first.label)
                    Spacer(minLength: 16)
                    HStack(alignment: .center, spacing: 12) {
                        ForEach(1..<child.children.count, id: \.self) { j in
                            BSKNodeView(node: child.children[j], store: store)
                        }
                    }
                } else {
                    BSKNodeView(node: child, store: store)
                }
            }
        default:
            BSKNodeView(node: child, store: store)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !node.label.isEmpty {
                Text(node.label)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .padding(.leading, 4)
            }
            if !node.text.isEmpty && node.children.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(node.text)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.055))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.primary.opacity(0.09), lineWidth: 0.75)
                )
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(node.children.indices, id: \.self) { i in
                        settingsRow(node.children[i])
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if i < node.children.count - 1 {
                            Divider()
                                .opacity(0.55)
                                .padding(.horizontal, 14)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.055))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.primary.opacity(0.09), lineWidth: 0.75)
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
