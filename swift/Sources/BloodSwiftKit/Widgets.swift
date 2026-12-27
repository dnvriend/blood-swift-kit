import AppKit
import Charts
import Foundation
import SwiftUI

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
