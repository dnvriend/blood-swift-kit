import Foundation

/// Native macOS top-level menu bar entry (installed into `NSApp.mainMenu`).
public struct BSKMenu: Codable, Sendable, Equatable {
    public var title: String
    public var items: [BSKMenuItem]

    public init(title: String, items: [BSKMenuItem] = []) {
        self.title = title
        self.items = items
    }
}

/// Native macOS menu item with keyboard shortcut, modifier mask, enabled/checked state, or separator.
public struct BSKMenuItem: Codable, Sendable, Equatable {
    public var title: String
    public var action: String
    public var value: String
    public var number: Int64
    public var shortcut: String
    public var modifiers: String
    public var enabled: Bool
    public var checked: Bool
    public var separator: Bool

    public init(
        title: String = "",
        action: String = "",
        value: String = "",
        number: Int64 = 0,
        shortcut: String = "",
        modifiers: String = "cmd",
        enabled: Bool = true,
        checked: Bool = false,
        separator: Bool = false
    ) {
        self.title = title
        self.action = action
        self.value = value
        self.number = number
        self.shortcut = shortcut
        self.modifiers = modifiers
        self.enabled = enabled
        self.checked = checked
        self.separator = separator
    }
}

/// One colored slice for a dynamic pie/donut icon rendered in the macOS menu bar (`NSStatusItem`).
public struct BSKPieSlice: Codable, Sendable, Equatable {
    public var label: String
    public var value: Double
    public var color: String

    public init(label: String = "", value: Double = 0, color: String = "") {
        self.label = label
        self.value = value
        self.color = color
    }

    private enum CodingKeys: String, CodingKey {
        case label, value, color
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        self.value = try c.decodeIfPresent(Double.self, forKey: .value) ?? 0
        self.color = try c.decodeIfPresent(String.self, forKey: .color) ?? ""
    }
}

/// One horizontal widget layer inside a multi-layer composite macOS menu bar icon (`BSKStatusItem.widget_layers`).
public struct BSKWidgetLayer: Codable, Sendable, Equatable {
    public var kind: String
    public var symbol: String
    public var title: String
    public var values: [Double]
    public var color: String
    public var color2: String
    public var top_text: String
    public var bottom_text: String
    public var pie_slices: [BSKPieSlice]
    public var pie_donut: Bool

    public init(
        kind: String = "",
        symbol: String = "",
        title: String = "",
        values: [Double] = [],
        color: String = "",
        color2: String = "",
        top_text: String = "",
        bottom_text: String = "",
        pie_slices: [BSKPieSlice] = [],
        pie_donut: Bool = false
    ) {
        self.kind = kind
        self.symbol = symbol
        self.title = title
        self.values = values
        self.color = color
        self.color2 = color2
        self.top_text = top_text
        self.bottom_text = bottom_text
        self.pie_slices = pie_slices
        self.pie_donut = pie_donut
    }

    private enum CodingKeys: String, CodingKey {
        case kind, symbol, title, values, color, color2, top_text, bottom_text, pie_slices, pie_donut
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? ""
        self.symbol = try c.decodeIfPresent(String.self, forKey: .symbol) ?? ""
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        self.values = try c.decodeIfPresent([Double].self, forKey: .values) ?? []
        self.color = try c.decodeIfPresent(String.self, forKey: .color) ?? ""
        self.color2 = try c.decodeIfPresent(String.self, forKey: .color2) ?? ""
        self.top_text = try c.decodeIfPresent(String.self, forKey: .top_text) ?? ""
        self.bottom_text = try c.decodeIfPresent(String.self, forKey: .bottom_text) ?? ""
        self.pie_slices = try c.decodeIfPresent([BSKPieSlice].self, forKey: .pie_slices) ?? []
        self.pie_donut = try c.decodeIfPresent(Bool.self, forKey: .pie_donut) ?? false
    }
}

/// Native macOS top-right menu bar icon (`NSStatusBar.system.statusItem`).
/// Supports SF Symbols, dynamic Retina pie/donut icons (`pie_slices`), sparklines,
/// per-core mini bar charts, 2-line stacked labels, battery capsules, status dots,
/// tachometers, network arrows, multi-layer composite bars (`widget_layers`),
/// live text title, right-click/classic `NSMenu` items, and click-to-open native `NSPopover` views.
public struct BSKStatusItem: Codable, Sendable, Equatable {
    public var id: String
    public var symbol: String
    public var title: String
    public var tooltip: String
    public var items: [BSKMenuItem]
    public var pie_slices: [BSKPieSlice]
    public var pie_donut: Bool
    public var widget_kind: String
    public var widget_values: [Double]
    public var widget_color: String
    public var widget_color2: String
    public var widget_top_text: String
    public var widget_bottom_text: String
    public var widget_layers: [BSKWidgetLayer]
    public var popover: BSKNode?
    public var popover_width: Double
    public var popover_height: Double
    public var click_action: String

    public init(
        id: String = "",
        symbol: String = "",
        title: String = "",
        tooltip: String = "",
        items: [BSKMenuItem] = [],
        pie_slices: [BSKPieSlice] = [],
        pie_donut: Bool = false,
        widget_kind: String = "",
        widget_values: [Double] = [],
        widget_color: String = "",
        widget_color2: String = "",
        widget_top_text: String = "",
        widget_bottom_text: String = "",
        popover: BSKNode? = nil,
        popover_width: Double = 380,
        popover_height: Double = 520,
        click_action: String = "",
        widget_layers: [BSKWidgetLayer] = []
    ) {
        self.id = id
        self.symbol = symbol
        self.title = title
        self.tooltip = tooltip
        self.items = items
        self.pie_slices = pie_slices
        self.pie_donut = pie_donut
        self.widget_kind = widget_kind
        self.widget_values = widget_values
        self.widget_color = widget_color
        self.widget_color2 = widget_color2
        self.widget_top_text = widget_top_text
        self.widget_bottom_text = widget_bottom_text
        self.widget_layers = widget_layers
        self.popover = popover
        self.popover_width = popover_width
        self.popover_height = popover_height
        self.click_action = click_action
    }

    private enum CodingKeys: String, CodingKey {
        case id, symbol, title, tooltip, items, pie_slices, pie_donut
        case widget_kind, widget_values, widget_color, widget_color2, widget_top_text, widget_bottom_text
        case widget_layers
        case popover, popover_width, popover_height, click_action
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        self.symbol = try c.decodeIfPresent(String.self, forKey: .symbol) ?? ""
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        self.tooltip = try c.decodeIfPresent(String.self, forKey: .tooltip) ?? ""
        self.items = try c.decodeIfPresent([BSKMenuItem].self, forKey: .items) ?? []
        self.pie_slices = try c.decodeIfPresent([BSKPieSlice].self, forKey: .pie_slices) ?? []
        self.pie_donut = try c.decodeIfPresent(Bool.self, forKey: .pie_donut) ?? false
        self.widget_kind = try c.decodeIfPresent(String.self, forKey: .widget_kind) ?? ""
        self.widget_values = try c.decodeIfPresent([Double].self, forKey: .widget_values) ?? []
        self.widget_color = try c.decodeIfPresent(String.self, forKey: .widget_color) ?? ""
        self.widget_color2 = try c.decodeIfPresent(String.self, forKey: .widget_color2) ?? ""
        self.widget_top_text = try c.decodeIfPresent(String.self, forKey: .widget_top_text) ?? ""
        self.widget_bottom_text = try c.decodeIfPresent(String.self, forKey: .widget_bottom_text) ?? ""
        self.widget_layers = try c.decodeIfPresent([BSKWidgetLayer].self, forKey: .widget_layers) ?? []
        self.popover = try c.decodeIfPresent(BSKNode.self, forKey: .popover)
        self.popover_width = try c.decodeIfPresent(Double.self, forKey: .popover_width) ?? 380
        self.popover_height = try c.decodeIfPresent(Double.self, forKey: .popover_height) ?? 520
        self.click_action = try c.decodeIfPresent(String.self, forKey: .click_action) ?? ""
    }
}

/// Native macOS floating utility panel (`NSPanel`) driven by Blood's declarative UI tree.
public struct BSKPanel: Codable, Sendable, Equatable {
    public var id: String
    public var title: String
    public var width: Double
    public var height: Double
    public var root: BSKNode

    public init(id: String, title: String, width: Double = 320, height: Double = 420, root: BSKNode = BSKNode(kind: "vstack")) {
        self.id = id
        self.title = title
        self.width = width
        self.height = height
        self.root = root
    }
}

/// Top-level window description sent from Blood to render a native SwiftUI window
/// without writing any Swift code in the consuming Blood app.
public struct BSKWindow: Codable, Sendable, Equatable {
    public var app_name: String
    public var title: String
    public var width: Double
    public var height: Double
    public var min_width: Double
    public var min_height: Double
    public var appearance: String
    public var control_size: String
    public var capture_keys: Bool
    public var menu_bar_only: Bool
    public var menus: [BSKMenu]
    public var status_item: BSKStatusItem?
    public var status_items: [BSKStatusItem]
    public var sheet: BSKNode?
    public var panels: [BSKPanel]
    public var root: BSKNode

    public init(
        app_name: String = "Blood App",
        title: String = "Blood App",
        width: Double = 1120,
        height: Double = 720,
        min_width: Double = 640,
        min_height: Double = 420,
        appearance: String = "dark",
        control_size: String = "regular",
        capture_keys: Bool = false,
        menu_bar_only: Bool = false,
        menus: [BSKMenu] = [],
        status_item: BSKStatusItem? = nil,
        status_items: [BSKStatusItem] = [],
        sheet: BSKNode? = nil,
        panels: [BSKPanel] = [],
        root: BSKNode = BSKNode(kind: "vstack")
    ) {
        self.app_name = app_name
        self.title = title
        self.width = width
        self.height = height
        self.min_width = min_width
        self.min_height = min_height
        self.appearance = appearance
        self.control_size = control_size
        self.capture_keys = capture_keys
        self.menu_bar_only = menu_bar_only
        self.menus = menus
        self.status_item = status_item
        self.status_items = status_items
        self.sheet = sheet
        self.panels = panels
        self.root = root
    }

    private enum CodingKeys: String, CodingKey {
        case app_name, title, width, height, min_width, min_height, appearance, control_size, capture_keys, menu_bar_only
        case menus, status_item, status_items, sheet, panels, root
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.app_name = try c.decodeIfPresent(String.self, forKey: .app_name) ?? "Blood App"
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Blood App"
        self.width = try c.decodeIfPresent(Double.self, forKey: .width) ?? 1120
        self.height = try c.decodeIfPresent(Double.self, forKey: .height) ?? 720
        self.min_width = try c.decodeIfPresent(Double.self, forKey: .min_width) ?? 640
        self.min_height = try c.decodeIfPresent(Double.self, forKey: .min_height) ?? 420
        self.appearance = try c.decodeIfPresent(String.self, forKey: .appearance) ?? "dark"
        self.control_size = try c.decodeIfPresent(String.self, forKey: .control_size) ?? "regular"
        self.capture_keys = try c.decodeIfPresent(Bool.self, forKey: .capture_keys) ?? false
        self.menu_bar_only = try c.decodeIfPresent(Bool.self, forKey: .menu_bar_only) ?? false
        self.menus = try c.decodeIfPresent([BSKMenu].self, forKey: .menus) ?? []
        self.status_item = try c.decodeIfPresent(BSKStatusItem.self, forKey: .status_item)
        self.status_items = try c.decodeIfPresent([BSKStatusItem].self, forKey: .status_items) ?? []
        self.sheet = try c.decodeIfPresent(BSKNode.self, forKey: .sheet)
        self.panels = try c.decodeIfPresent([BSKPanel].self, forKey: .panels) ?? []
        self.root = try c.decodeIfPresent(BSKNode.self, forKey: .root) ?? BSKNode(kind: "vstack")
    }
}

/// Diagnostic span (error/warning squiggle + hover tooltip) for `code_editor`.
public struct BSKDiagnostic: Codable, Sendable, Equatable {
    public var line: Int64
    public var col: Int64
    public var end_col: Int64
    public var severity: String
    public var message: String

    public init(line: Int64 = 1, col: Int64 = 1, end_col: Int64 = 1, severity: String = "error", message: String = "") {
        self.line = line
        self.col = col
        self.end_col = end_col
        self.severity = severity
        self.message = message
    }
}

/// Declarative UI node rendered directly into native SwiftUI controls and layouts.
public struct BSKNode: Codable, Sendable, Equatable {
    public var kind: String
    public var id: String
    public var label: String
    public var text: String
    public var value: String
    public var action: String
    public var number: Int64
    public var flag: Bool
    public var selected: String
    public var items: [String]
    public var columns: [String]
    public var rows: [[String]]
    public var menu_items: [BSKMenuItem]
    public var diagnostics: [BSKDiagnostic]
    public var x: Double
    public var y: Double
    public var w: Double
    public var h: Double
    public var spacing: Double
    public var padding: Double
    public var style: String
    public var bg: String
    public var fg: String
    public var border: String
    public var radius: Double
    public var tooltip: String
    public var cursor: String
    public var disabled: Bool
    public var children: [BSKNode]

    public init(
        kind: String,
        id: String = "",
        label: String = "",
        text: String = "",
        value: String = "",
        action: String = "",
        number: Int64 = 0,
        flag: Bool = false,
        selected: String = "",
        items: [String] = [],
        columns: [String] = [],
        rows: [[String]] = [],
        menu_items: [BSKMenuItem] = [],
        diagnostics: [BSKDiagnostic] = [],
        x: Double = 0,
        y: Double = 0,
        w: Double = 0,
        h: Double = 0,
        spacing: Double = 8,
        padding: Double = 0,
        style: String = "",
        bg: String = "",
        fg: String = "",
        border: String = "",
        radius: Double = 0,
        tooltip: String = "",
        cursor: String = "",
        disabled: Bool = false,
        children: [BSKNode] = []
    ) {
        self.kind = kind
        self.id = id
        self.label = label
        self.text = text
        self.value = value
        self.action = action
        self.number = number
        self.flag = flag
        self.selected = selected
        self.items = items
        self.columns = columns
        self.rows = rows
        self.menu_items = menu_items
        self.diagnostics = diagnostics
        self.x = x
        self.y = y
        self.w = w
        self.h = h
        self.spacing = spacing
        self.padding = padding
        self.style = style
        self.bg = bg
        self.fg = fg
        self.border = border
        self.radius = radius
        self.tooltip = tooltip
        self.cursor = cursor
        self.disabled = disabled
        self.children = children
    }

    private enum CodingKeys: String, CodingKey {
        case kind, id, label, text, value, action, number, flag, selected
        case items, columns, rows, menu_items, diagnostics, x, y, w, h, spacing, padding, style
        case bg, fg, border, radius, tooltip, cursor, disabled, children
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.kind = try c.decode(String.self, forKey: .kind)
        self.id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        self.label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        self.text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        self.value = try c.decodeIfPresent(String.self, forKey: .value) ?? ""
        self.action = try c.decodeIfPresent(String.self, forKey: .action) ?? ""
        self.number = try c.decodeIfPresent(Int64.self, forKey: .number) ?? 0
        self.flag = try c.decodeIfPresent(Bool.self, forKey: .flag) ?? false
        self.selected = try c.decodeIfPresent(String.self, forKey: .selected) ?? ""
        self.items = try c.decodeIfPresent([String].self, forKey: .items) ?? []
        self.columns = try c.decodeIfPresent([String].self, forKey: .columns) ?? []
        self.rows = try c.decodeIfPresent([[String]].self, forKey: .rows) ?? []
        self.menu_items = try c.decodeIfPresent([BSKMenuItem].self, forKey: .menu_items) ?? []
        self.diagnostics = try c.decodeIfPresent([BSKDiagnostic].self, forKey: .diagnostics) ?? []
        self.x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 0
        self.y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 0
        self.w = try c.decodeIfPresent(Double.self, forKey: .w) ?? 0
        self.h = try c.decodeIfPresent(Double.self, forKey: .h) ?? 0
        self.spacing = try c.decodeIfPresent(Double.self, forKey: .spacing) ?? 8
        self.padding = try c.decodeIfPresent(Double.self, forKey: .padding) ?? 0
        self.style = try c.decodeIfPresent(String.self, forKey: .style) ?? ""
        self.bg = try c.decodeIfPresent(String.self, forKey: .bg) ?? ""
        self.fg = try c.decodeIfPresent(String.self, forKey: .fg) ?? ""
        self.border = try c.decodeIfPresent(String.self, forKey: .border) ?? ""
        self.radius = try c.decodeIfPresent(Double.self, forKey: .radius) ?? 0
        self.tooltip = try c.decodeIfPresent(String.self, forKey: .tooltip) ?? ""
        self.cursor = try c.decodeIfPresent(String.self, forKey: .cursor) ?? ""
        self.disabled = try c.decodeIfPresent(Bool.self, forKey: .disabled) ?? false
        self.children = try c.decodeIfPresent([BSKNode].self, forKey: .children) ?? []
    }
}
