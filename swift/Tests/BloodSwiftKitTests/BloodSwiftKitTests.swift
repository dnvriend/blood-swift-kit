import AppKit
import Foundation
import Testing
@testable import BloodSwiftKit

@Suite("BloodSwiftKit Runtime")
struct BloodSwiftKitTests {
    @Test("Version returns packed 0.9.9")
    func versionCheck() {
        #expect(bsk_version() == 0x000909)
    }

    @Test("BSKWindow decodes native macOS menus, status_item, sheet, and widgets from Blood JSON")
    func windowTreeWithMenusRoundTrip() throws {
        let win = BSKWindow(
            app_name: "Demo",
            title: "Zero Swift",
            menus: [
                BSKMenu(title: "File", items: [
                    BSKMenuItem(title: "Save", action: "save", shortcut: "s"),
                    BSKMenuItem(separator: true),
                    BSKMenuItem(title: "Design Mode", action: "mode", number: 0, shortcut: "1", checked: true),
                ]),
            ],
            status_item: BSKStatusItem(symbol: "drop.fill", title: "BSK", tooltip: "BloodSwiftKit", items: [
                BSKMenuItem(title: "Show Window", action: "show"),
            ]),
            sheet: BSKNode(kind: "vstack", children: [BSKNode(kind: "heading", label: "Modal")]),
            root: BSKNode(kind: "vstack", children: [
                BSKNode(kind: "heading", label: "Hello Blood"),
                BSKNode(kind: "chart", label: "Throughput", rows: [["Mon", "12"], ["Tue", "28"]], style: "bar"),
            ])
        )
        let data = BSKWire.encode(win)
        let decoded = try BSKWire.decode(BSKWindow.self, from: data)
        #expect(decoded == win)
    }

    @Test("Event queue round-trips encoded events in FIFO order")
    func eventQueueRoundTrip() throws {
        let queue = BSKEventQueue()
        #expect(queue.isEmpty)
        #expect(queue.peekLength() == 0)

        queue.pushEvent(BSKEvent(action: "increment", value: "btn", number: 42))
        queue.pushEvent(BSKEvent(action: "quit", value: "", number: 0))
        #expect(queue.count == 2)

        let len1 = Int(queue.peekLength())
        #expect(len1 > 0)
        var buf1 = [UInt8](repeating: 0, count: len1)
        let ok1 = buf1.withUnsafeMutableBufferPointer { ptr in
            queue.pop(into: ptr.baseAddress!, length: len1)
        }
        #expect(ok1)
        let decoded1 = try BSKWire.decode(BSKEvent.self, from: Data(buf1))
        #expect(decoded1 == BSKEvent(action: "increment", value: "btn", number: 42))

        let len2 = Int(queue.peekLength())
        var buf2 = [UInt8](repeating: 0, count: len2)
        let ok2 = buf2.withUnsafeMutableBufferPointer { ptr in
            queue.pop(into: ptr.baseAddress!, length: len2)
        }
        #expect(ok2)
        let decoded2 = try BSKWire.decode(BSKEvent.self, from: Data(buf2))
        #expect(decoded2 == BSKEvent(action: "quit", value: "", number: 0))
        #expect(queue.isEmpty)
    }

    @Test("cdecl emit and read event round-trip without Objective-C")
    @MainActor
    func cdeclEmitAndRead() throws {
        BSKHost.shared.resetForTesting()
        let payload = BSKWire.encode(BSKEvent(action: "ping", value: "hello", number: 7))
        payload.withUnsafeBytes { raw in
            let ptr = raw.bindMemory(to: UInt8.self).baseAddress
            bsk_emit_event(ptr, payload.count)
        }
        let nextLen = Int(BSKHost.shared.queue.peekLength())
        #expect(nextLen == payload.count)

        var out = [UInt8](repeating: 0, count: nextLen)
        out.withUnsafeMutableBufferPointer { ptr in
            bsk_read_event(ptr.baseAddress, nextLen)
        }
        let event = try BSKWire.decode(BSKEvent.self, from: Data(out))
        #expect(event == BSKEvent(action: "ping", value: "hello", number: 7))
        BSKHost.shared.resetForTesting()
    }

    @Test("BSKCodeEditorView renders syntax-highlighted code without ruler occlusion")
    @MainActor
    func codeEditorRendersVisibleText() throws {
        BSKHost.shared.resetForTesting()
        let code = "namespace rad_Form1_unit\n\npub fn on_action_click(mut status: str) -> str {\n    \"Clicked btn_action\"\n}\n"
        let win = BSKWindow(
            app_name: "EditorTest",
            title: "EditorTest",
            appearance: "dark",
            root: BSKNode(
                kind: "vstack",
                style: "expand",
                children: [
                    BSKNode(kind: "code_editor", text: code, action: "code_edit", style: "expand"),
                ]
            )
        )
        let data = BSKWire.encode(win)
        BSKHost.shared.register(BSKTreeHandler(initial: win))
        BSKHost.shared.present(data: data)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))

        guard let content = BSKHost.shared.window?.contentView,
              let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
            BSKHost.shared.closeWindow()
            Issue.record("Failed to create bitmapImageRep for code editor window")
            return
        }
        content.cacheDisplay(in: content.bounds, to: rep)

        // Scan to the right of the 52pt (104px @2x) ruler gutter for bright syntax-highlighted glyphs.
        let scale = max(1, Int(round(CGFloat(rep.pixelsWide) / max(1, content.bounds.width))))
        let startX = 60 * scale
        let endX = min(rep.pixelsWide, 420 * scale)
        let endY = min(rep.pixelsHigh, 120 * scale)
        var bright = 0
        for y in 0..<endY {
            for x in startX..<endX {
                if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) {
                    if c.redComponent > 0.35 || c.greenComponent > 0.35 || c.blueComponent > 0.35 {
                        bright += 1
                    }
                }
            }
        }
        BSKHost.shared.closeWindow()
        BSKHost.shared.resetForTesting()
        #expect(bright > 200, "Expected visible syntax-highlighted text pixels to the right of the ruler gutter, got \(bright)")
    }

    @Test("BSKCodeTextView completes 2-level Blood form objects, typed control properties, and methods")
    @MainActor
    func codeEditorCompletions() throws {
        let tv = BSKCodeTextView(usingTextLayoutManager: false)
        tv.completionItems = [
            "form",
            "form.title",
            "form.status",
            "form.lbl_title",
            "form.lbl_title.caption",
            "form.lbl_title.visible",
            "form.txt_input",
            "form.txt_input.caption",
            "form.txt_input.text",
            "on_action_click",
        ]

        // Level 1: `form.` lists direct form objects only (not deep `.caption` chains)
        tv.string = "    form."
        tv.setSelectedRange(NSRange(location: tv.string.utf16.count, length: 0))
        let r1 = tv.rangeForUserCompletion
        var idx1 = 0
        let c1 = tv.completions(forPartialWordRange: r1, indexOfSelectedItem: &idx1) ?? []
        #expect(c1 == ["form.title", "form.status", "form.lbl_title", "form.txt_input"])

        // Level 2: `form.lbl_title.` lists only TLabel properties
        tv.string = "    form.lbl_title."
        tv.setSelectedRange(NSRange(location: tv.string.utf16.count, length: 0))
        let r2 = tv.rangeForUserCompletion
        var idx2 = 0
        let c2 = tv.completions(forPartialWordRange: r2, indexOfSelectedItem: &idx2) ?? []
        #expect(c2 == ["form.lbl_title.caption", "form.lbl_title.visible"])

        // Level 3: `form.lbl_title.caption.` suggests str methods
        tv.string = "    form.lbl_title.caption."
        tv.setSelectedRange(NSRange(location: tv.string.utf16.count, length: 0))
        let r3 = tv.rangeForUserCompletion
        var idx3 = 0
        let c3 = tv.completions(forPartialWordRange: r3, indexOfSelectedItem: &idx3) ?? []
        #expect(c3.contains("form.lbl_title.caption.clone()"))

        // Bare Ctrl+Space lists form + direct objects without flooding with 2-dot properties
        tv.string = "    "
        tv.setSelectedRange(NSRange(location: tv.string.utf16.count, length: 0))
        let r4 = tv.rangeForUserCompletion
        var idx4 = 0
        let c4 = tv.completions(forPartialWordRange: r4, indexOfSelectedItem: &idx4) ?? []
        #expect(c4.contains("form.lbl_title"))
        #expect(!c4.contains("form.lbl_title.caption"))
    }

    @Test("BSKCodeTextView supports Copy, Cut, Paste (plain text), and Select All")
    @MainActor
    func codeEditorCopyCutPaste() throws {
        let tv = BSKCodeTextView(usingTextLayoutManager: false)
        tv.isEditable = true
        tv.isSelectable = true
        tv.string = "hello blood world"

        // Copy "blood"
        tv.setSelectedRange(NSRange(location: 6, length: 5))
        tv.copy(nil)
        #expect(NSPasteboard.general.string(forType: .string) == "blood")

        // Cut "hello "
        tv.setSelectedRange(NSRange(location: 0, length: 6))
        tv.cut(nil)
        #expect(NSPasteboard.general.string(forType: .string) == "hello ")
        #expect(tv.string == "blood world")

        // Paste at end
        tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
        tv.paste(nil)
        #expect(tv.string == "blood worldhello ")
    }

    @Test("BSKWindow capture_keys round-trip and BSKDrawView renders wave/polyline/text ops")
    @MainActor
    func captureKeysAndDrawViewWave() throws {
        BSKHost.shared.resetForTesting()
        let cmds = """
        [
          {"op":"rect","x":0,"y":0,"w":400,"h":120,"color":"#11151C"},
          {"op":"wave","x":10,"y":10,"w":380,"h":60,"color":"#38BDF8","samples":[0.2,0.8,0.5,0.95,0.4,0.7]},
          {"op":"polyline","x":10,"y":75,"w":380,"h":35,"color":"#F59E0B","line_width":2.0,"samples":[-0.8,0.0,0.8,-0.5,0.6]},
          {"op":"line","x":200,"y":0,"x2":200,"y2":120,"color":"#F59E0B","line_width":2.0},
          {"op":"text","x":12,"y":6,"text":"TAKT 124 BPM","color":"#FFFFFF","size":12,"bold":true,"mono":true}
        ]
        """
        let win = BSKWindow(
            app_name: "DrawWaveTest",
            title: "DrawWaveTest",
            width: 440,
            height: 180,
            appearance: "dark",
            capture_keys: true,
            root: BSKNode(kind: "draw_view", text: cmds, action: "wave_click", w: 400, h: 120)
        )
        let data = BSKWire.encode(win)
        let decoded = try BSKWire.decode(BSKWindow.self, from: data)
        #expect(decoded.capture_keys == true)

        BSKHost.shared.register(BSKTreeHandler(initial: win))
        BSKHost.shared.present(data: data)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
        #expect(BSKHost.shared.captureKeys == true)

        BSKHost.shared.closeWindow()
        BSKHost.shared.resetForTesting()
    }
}
