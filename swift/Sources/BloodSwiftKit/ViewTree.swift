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

/// Top-level window description sent from Blood to render a native SwiftUI window
/// without writing any Swift code in the consuming Blood app.
public struct BSKWindow: Codable, Sendable, Equatable {
    public var app_name: String
    public var title: String
    public var width: Double
    public var height: Double
    public var min_width: Double
    public var min_height: Double
    public var menus: [BSKMenu]
    public var root: BSKNode

    public init(
        app_name: String = "Blood App",
        title: String = "Blood App",
        width: Double = 1120,
        height: Double = 720,
        min_width: Double = 640,
        min_height: Double = 420,
        menus: [BSKMenu] = [],
        root: BSKNode = BSKNode(kind: "vstack")
    ) {
        self.app_name = app_name
        self.title = title
        self.width = width
        self.height = height
        self.min_width = min_width
        self.min_height = min_height
        self.menus = menus
        self.root = root
    }

    private enum CodingKeys: String, CodingKey {
        case app_name, title, width, height, min_width, min_height, menus, root
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.app_name = try c.decodeIfPresent(String.self, forKey: .app_name) ?? "Blood App"
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Blood App"
        self.width = try c.decodeIfPresent(Double.self, forKey: .width) ?? 1120
        self.height = try c.decodeIfPresent(Double.self, forKey: .height) ?? 720
        self.min_width = try c.decodeIfPresent(Double.self, forKey: .min_width) ?? 640
        self.min_height = try c.decodeIfPresent(Double.self, forKey: .min_height) ?? 420
        self.menus = try c.decodeIfPresent([BSKMenu].self, forKey: .menus) ?? []
        self.root = try c.decodeIfPresent(BSKNode.self, forKey: .root) ?? BSKNode(kind: "vstack")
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
    public var x: Double
    public var y: Double
    public var w: Double
    public var h: Double
    public var spacing: Double
    public var padding: Double
    public var style: String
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
        x: Double = 0,
        y: Double = 0,
        w: Double = 0,
        h: Double = 0,
        spacing: Double = 8,
        padding: Double = 0,
        style: String = "",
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
        self.x = x
        self.y = y
        self.w = w
        self.h = h
        self.spacing = spacing
        self.padding = padding
        self.style = style
        self.children = children
    }
}
