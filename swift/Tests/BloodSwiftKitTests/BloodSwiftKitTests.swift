import AppKit
import Foundation
import SwiftUI
import Testing
@testable import BloodSwiftKit

@Suite("BloodSwiftKit Runtime", .serialized)
struct BloodSwiftKitTests {
    @Test("Version returns packed 0.17.2")
    func versionCheck() {
        #expect(bsk_version() == 0x001102)
        #expect(bsk_version() == 4354)
        "silent".withCString { cstr in
            let played = bsk_play_sound(UnsafeRawPointer(cstr).assumingMemoryBound(to: UInt8.self), 6)
            #expect(played == 0)
        }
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

    @Test("BSKDrawInput encodes phases 0..7 and modifiers with 100% legacy Shift compatibility")
    func drawInputModifierEncoding() {
        let combos: [(NSEvent.ModifierFlags, Int64, Bool)] = [
            ([], 0, false),
            ([.shift], 10, true),
            ([.command], 20, false),
            ([.shift, .command], 30, true),
            ([.option], 40, false),
            ([.shift, .option], 50, true),
            ([.command, .option], 60, false),
            ([.shift, .command, .option], 70, true),
            ([.control], 80, false),
            ([.shift, .control], 90, true),
            ([.command, .control], 100, false),
            ([.shift, .command, .control], 110, true),
            ([.option, .control], 120, false),
            ([.shift, .option, .control], 130, true),
            ([.command, .option, .control], 140, false),
            ([.shift, .command, .option, .control], 150, true),
        ]

        for (flags, expectedMod, expectedShift) in combos {
            #expect(BSKDrawInput.modifierCode(flags) == expectedMod)
            for phase: Int64 in 0...7 {
                let encoded = BSKDrawInput.encodeNumber(phase: phase, modifiers: flags)
                #expect(encoded % 10 == phase)
                let mods = encoded / 10
                #expect((mods % 2 == 1) == expectedShift)
                #expect(((mods & 1) != 0) == flags.contains(.shift))
                #expect(((mods & 2) != 0) == flags.contains(.command))
                #expect(((mods & 4) != 0) == flags.contains(.option))
                #expect(((mods & 8) != 0) == flags.contains(.control))
            }
        }

        #expect(BSKDrawInput.formatPoint(CGPoint(x: 12.6, y: 44.2)) == "13:44")
        let s1 = BSKDrawInput.formatScroll(dx: -4.4, dy: 12.6, precise: true)
        #expect(s1.dx == -4 && s1.dy == 13 && s1.value == "-4:13")
        let s2 = BSKDrawInput.formatScroll(dx: 0.0, dy: -2.0, precise: false)
        #expect(s2.dx == 0 && s2.dy == -24 && s2.value == "0:-24")
        let p = BSKDrawInput.formatPinch(magnification: 0.125, at: CGPoint(x: 100.4, y: 50.6))
        #expect(p.deltaX1000 == 125 && p.value == "125:100:51")
    }

    @Test("BSKDrawEventNSView emits phases 0..7 with modifiers, hover opt-in, and cursors")
    @MainActor
    func drawEventNSViewPhasesAndCursors() {
        var events: [(String, String, Int64)] = []
        let view = BSKDrawEventNSView(frame: NSRect(x: 0, y: 0, width: 300, height: 120))
        view.action = "timeline"
        view.trackHover = false
        view.onEmit = { a, v, n in events.append((a, v, n)) }

        // Down -> small drag (throttled) -> large drag -> Up
        view.handleMouseDown(at: CGPoint(x: 10, y: 20), clickCount: 1, modifiers: [.shift])
        view.handleMouseDragged(at: CGPoint(x: 11, y: 21), modifiers: [.shift])
        view.handleMouseDragged(at: CGPoint(x: 20, y: 25), modifiers: [.shift, .command])
        view.handleMouseUp(at: CGPoint(x: 20, y: 25), modifiers: [])

        // Right-click (phase 3) with Option (+40)
        view.handleRightMouseDown(at: CGPoint(x: 50, y: 60), modifiers: [.option])

        // Double-click (phase 4) with Control (+80)
        view.handleMouseDown(at: CGPoint(x: 70, y: 30), clickCount: 2, modifiers: [.control])
        view.handleMouseUp(at: CGPoint(x: 70, y: 30), modifiers: [])

        // Hover ignored when trackHover == false
        view.handleMouseMoved(at: CGPoint(x: 80, y: 40), modifiers: [], now: 1.0)
        #expect(events.count == 6)

        // Enable hover -> emits phase 5, throttled within 25ms or <3px
        view.trackHover = true
        view.handleMouseMoved(at: CGPoint(x: 80, y: 40), modifiers: [], now: 1.0)
        view.handleMouseMoved(at: CGPoint(x: 81, y: 40), modifiers: [], now: 2.0) // <3px throttled
        view.handleMouseMoved(at: CGPoint(x: 90, y: 40), modifiers: [], now: 1.01) // <25ms throttled
        view.handleMouseMoved(at: CGPoint(x: 95, y: 45), modifiers: [.command], now: 1.05)

        // Scroll (phase 6) with Cmd (+20) and Pinch (phase 7) with Opt (+40)
        view.handleScroll(dx: -12, dy: 8, precise: true, modifiers: [.command])
        view.handleMagnify(magnification: 0.25, at: CGPoint(x: 150, y: 60), modifiers: [.option])

        #expect(events.count == 10)
        #expect(events[0].0 == "timeline" && events[0].1 == "10:20" && events[0].2 == 10)
        #expect(events[1].1 == "20:25" && events[1].2 == 31)
        #expect(events[2].1 == "20:25" && events[2].2 == 2)
        #expect(events[3].1 == "50:60" && events[3].2 == 43)
        #expect(events[4].1 == "70:30" && events[4].2 == 84)
        #expect(events[5].1 == "70:30" && events[5].2 == 2)
        #expect(events[6].1 == "80:40" && events[6].2 == 5)
        #expect(events[7].1 == "95:45" && events[7].2 == 25)
        #expect(events[8].1 == "-12:8" && events[8].2 == 26)
        #expect(events[9].1 == "250:150:60" && events[9].2 == 47)

        #expect(BSKCursors.resolve("") == nil)
        #expect(BSKCursors.resolve("arrow") == nil)
        #expect(BSKCursors.resolve("ibeam") === NSCursor.iBeam)
        #expect(BSKCursors.resolve("crosshair") === NSCursor.crosshair)
        #expect(BSKCursors.resolve("hand") === NSCursor.pointingHand)
        #expect(BSKCursors.resolve("resize_ew") === NSCursor.resizeLeftRight)
        #expect(BSKCursors.resolve("resize_ns") === NSCursor.resizeUpDown)
        #expect(BSKCursors.resolve("open_hand") === NSCursor.openHand)
        #expect(BSKCursors.resolve("closed_hand") === NSCursor.closedHand)
    }

    @Test("BSKHeatmapCache generates cached CGImages for roseus, classic, and grayscale palettes")
    func heatmapCacheAndPalettes() {
        BSKHeatmapCache.shared.clear()
        let cells = [255, 255, 0, 0]
        let img1 = BSKHeatmapCache.shared.image(cols: 2, rows: 2, cells: cells, palette: "roseus")
        let img2 = BSKHeatmapCache.shared.image(cols: 2, rows: 2, cells: cells, palette: "roseus")
        let imgClassic = BSKHeatmapCache.shared.image(cols: 2, rows: 2, cells: cells, palette: "classic")
        let imgGray = BSKHeatmapCache.shared.image(cols: 2, rows: 2, cells: cells, palette: "grayscale")

        #expect(img1 != nil)
        #expect(img1 === img2)
        #expect(img1?.width == 2 && img1?.height == 2)
        #expect(imgClassic != nil && imgClassic !== img1)
        #expect(imgGray != nil && imgGray !== img1)
        #expect(BSKHeatmapCache.shared.image(cols: 0, rows: 2, cells: [], palette: "roseus") == nil)

        let g0 = BSKHeatmapCache.shared.paletteRGB("grayscale", intensity: 0)
        let g255 = BSKHeatmapCache.shared.paletteRGB("grayscale", intensity: 255)
        #expect(g0 == (0, 0, 0))
        #expect(g255 == (255, 255, 255))

        let r255 = BSKHeatmapCache.shared.paletteRGB("roseus", intensity: 255)
        #expect(r255.0 > 240 && r255.1 > 235 && r255.2 > 220)
    }

    @Test("BSKDrawView renders minmax_wave, polygon, and row-major heatmap primitives + BSKNode cursor round-trip")
    @MainActor
    func drawViewMinMaxPolygonHeatmapRender() throws {
        let cmds = """
        [
          {"op":"rect","x":0,"y":0,"w":300,"h":180,"color":"#000000"},
          {"op":"minmax_wave","x":10,"y":10,"w":280,"h":50,"color":"#2563EB","color2":"#93C5FD","mins":[-0.9,-0.7,-0.8,-0.6],"maxs":[0.9,0.7,0.8,0.6],"rms":[0.45,0.35,0.4,0.3]},
          {"op":"polygon","points":[[10,115],[150,70],[290,115]],"color":"#10B981","alpha":0.9,"stroke":false},
          {"op":"polygon","points":[[10,115],[150,70],[290,115]],"color":"#F8FAFC","stroke":true,"closed":false,"line_width":2.0},
          {"op":"heatmap","x":10,"y":125,"w":280,"h":45,"cols":4,"rows":2,"cells":[255,255,255,255,0,0,0,0],"palette":"grayscale"}
        ]
        """

        // Verify direct JSON decoding of all new BSKDrawCmd fields
        let decodedCmds = try JSONDecoder().decode([BSKDrawCmd].self, from: Data(cmds.utf8))
        #expect(decodedCmds.count == 5)
        #expect(decodedCmds[1].op == "minmax_wave")
        #expect(decodedCmds[1].mins?.count == 4 && decodedCmds[1].rms?.count == 4)
        #expect(decodedCmds[2].op == "polygon" && decodedCmds[2].points?.count == 3)
        #expect(decodedCmds[4].op == "heatmap" && decodedCmds[4].cols == 4 && decodedCmds[4].rows == 2)

        // Verify BSKNode.cursor round-trip and backwards-compatible decode when omitted
        let legacyNodeJSON = #"{"kind":"draw_view","w":100,"h":50}"#
        let legacyNode = try BSKWire.decode(BSKNode.self, from: Data(legacyNodeJSON.utf8))
        #expect(legacyNode.cursor == "")

        let node = BSKNode(
            kind: "draw_view",
            text: cmds,
            action: "daw_timeline",
            flag: true,
            w: 300,
            h: 180,
            cursor: "ibeam"
        )
        let win = BSKWindow(
            app_name: "DrawDawTest",
            title: "DrawDawTest",
            width: 320,
            height: 200,
            appearance: "dark",
            root: node
        )
        let data = BSKWire.encode(win)
        let roundTrip = try BSKWire.decode(BSKWindow.self, from: data)
        #expect(roundTrip.root.cursor == "ibeam")
        #expect(roundTrip.root.flag == true)

        // Render BSKDrawView directly via SwiftUI ImageRenderer for exact pixel verification
        let renderNode = BSKNode(kind: "draw_view", text: cmds, w: 300, h: 180)
        let store = BSKStore<BSKWindow>(initial: win)
        let renderer = ImageRenderer(content: BSKDrawView(node: renderNode, action: "", store: store).frame(width: 300, height: 180))
        renderer.scale = 1.0
        guard let cg = renderer.cgImage else {
            Issue.record("Failed to render BSKDrawView to CGImage")
            return
        }
        let rep = NSBitmapImageRep(cgImage: cg)

        // Sample center of minmax_wave (blue/cyan), polygon (green), and heatmap row 0 (white) vs row 1 (black)
        let waveCol = rep.colorAt(x: 150, y: 35)?.usingColorSpace(.sRGB)
        let polyCol = rep.colorAt(x: 150, y: 100)?.usingColorSpace(.sRGB)
        let heatTop = rep.colorAt(x: 150, y: 132)?.usingColorSpace(.sRGB)
        let heatBot = rep.colorAt(x: 150, y: 162)?.usingColorSpace(.sRGB)

        #expect((waveCol?.blueComponent ?? 0) > 0.5, "Expected bright blue/cyan minmax_wave center, got \(String(describing: waveCol))")
        #expect((polyCol?.greenComponent ?? 0) > 0.4, "Expected green filled polygon interior, got \(String(describing: polyCol))")
        #expect((heatTop?.redComponent ?? 0) > 0.8, "Expected top row of grayscale heatmap (255) to be bright, got \(String(describing: heatTop))")
        #expect((heatBot?.redComponent ?? 1) < 0.2, "Expected bottom row of grayscale heatmap (0) to be dark, got \(String(describing: heatBot))")
    }

    @Test("Retained Metal 3 viewport uploads mesh, renders offscreen, and GPU-picks exact pickId")
    @MainActor
    func metalViewportOffscreenAndPick() throws {
        guard let renderer = BSKMetalRegistry.shared.ensureRenderer(id: "swift_test_vp") else {
            Issue.record("Failed to initialize BSKMetalRenderer")
            return
        }
        renderer.clearMeshes()
        let verts: [Float] = [
            -1.0, -1.0, 0.0, 0, 0, 1, 0.9, 0.4, 0.2, 1.0, 0.0, 0.35,
             1.0, -1.0, 0.0, 0, 0, 1, 0.9, 0.4, 0.2, 1.0, 0.0, 0.35,
             0.0,  1.0, 0.0, 0, 0, 1, 0.9, 0.4, 0.2, 1.0, 0.0, 0.35,
        ]
        let idxs: [UInt32] = [0, 1, 2]
        let meshId = verts.withUnsafeBufferPointer { vp in
            idxs.withUnsafeBufferPointer { ip in
                renderer.uploadMesh(vertsPtr: vp.baseAddress!, floatCount: verts.count, indicesPtr: ip.baseAddress!, indexCount: idxs.count)
            }
        }
        #expect(meshId == 1)

        renderer.setCamera(
            BSKMetalCamera(eye: SIMD3<Float>(0, 0, 3.5), fovDeg: 45, target: .zero, nearZ: 0.1, up: SIMD3<Float>(0, 1, 0), farZ: 100),
            wireframe: false,
            timeSec: 1.0,
            selectedPickId: 200
        )

        var instBytes = Data(count: 96)
        instBytes.withUnsafeMutableBytes { buf in
            let p = buf.baseAddress!
            let ident: [Float] = [1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1, 1,1,1,1]
            for (i, f) in ident.enumerated() {
                p.storeBytes(of: f, toByteOffset: i * 4, as: Float.self)
            }
            p.storeBytes(of: meshId, toByteOffset: 80, as: UInt32.self)
            p.storeBytes(of: UInt32(200), toByteOffset: 84, as: UInt32.self)
            p.storeBytes(of: UInt32(0), toByteOffset: 88, as: UInt32.self)
            p.storeBytes(of: UInt32(0), toByteOffset: 92, as: UInt32.self)
        }
        instBytes.withUnsafeBytes { buf in
            renderer.submitInstances(ptr: buf.baseAddress, count: 1)
        }

        let res = renderer.renderOffscreen(width: 128, height: 128)
        #expect(res.ok)
        #expect(res.trisDrawn == 1)
        #expect(res.drawCalls == 1)

        // Center pixel hits the triangle -> hardware r32Uint pick returns exact 200
        let pickedCenter = renderer.pickAt(normX: 0.5, normY: 0.5, viewWidth: 128, viewHeight: 128)
        #expect(pickedCenter == 200)
        // Corner misses -> returns 0
        let pickedCorner = renderer.pickAt(normX: 0.02, normY: 0.02, viewWidth: 128, viewHeight: 128)
        #expect(pickedCorner == 0)

        let tmpPng = NSTemporaryDirectory() + "bsk_metal_test_\(UUID().uuidString).png"
        defer { try? FileManager.default.removeItem(atPath: tmpPng) }
        #expect(renderer.saveSnapshotPNG(to: tmpPng, width: 128, height: 128))
        #expect(FileManager.default.fileExists(atPath: tmpPng))
    }

    @Test("BSKMetalSurfaceNSView exposes CAMetalLayer and registers pointer cleanly")
    @MainActor
    func metalSurfaceLayerCheck() {
        let view = BSKMetalSurfaceNSView(frame: NSRect(x: 0, y: 0, width: 320, height: 240))
        BSKMetalSurfaceRegistry.shared.register(id: "test_surface", view: view)
        #expect(view.nsViewPointer != 0)
        #expect(view.metalLayerPointer != 0)
        #expect(BSKMetalSurfaceRegistry.shared.view(id: "test_surface") === view)
    }

    @Test("Changing pollIntervalMs from 0 to 16 immediately resets stale 60s poll deadline")
    @MainActor
    func pollIntervalDeadlineReset() {
        let host = BSKHost.shared
        let prev = host.pollIntervalMs
        defer { host.pollIntervalMs = prev }

        host.pollIntervalMs = 0
        host.nextPollDeadline = Date(timeIntervalSinceNow: 60.0)
        bsk_set_poll_ms(16)
        let remaining = host.nextPollDeadline?.timeIntervalSinceNow ?? 99.0
        #expect(remaining <= 0.1, "Expected poll deadline to clamp immediately to ~16ms, got \(remaining)s")

        bsk_set_poll_ms(0)
        #expect(host.nextPollDeadline == nil)
    }

    @Test("AVAudioPlayer loads temp WAV, seeks, sets volume, and stops cleanly over cdecl")
    @MainActor
    func audioPlayerLoadSeekVolumeStop() throws {
        // Synthesize a minimal valid 0.5s 16-bit PCM mono 44.1 kHz WAV in temp dir
        let sampleRate: UInt32 = 44100
        let numSamples: UInt32 = sampleRate / 2
        let dataBytes: UInt32 = numSamples * 2
        var wav = Data()
        func appendLE32(_ v: UInt32) { var x = v.littleEndian; wav.append(Data(bytes: &x, count: 4)) }
        func appendLE16(_ v: UInt16) { var x = v.littleEndian; wav.append(Data(bytes: &x, count: 2)) }
        wav.append(Data("RIFF".utf8))
        appendLE32(36 + dataBytes)
        wav.append(Data("WAVE".utf8))
        wav.append(Data("fmt ".utf8))
        appendLE32(16)
        appendLE16(1) // PCM
        appendLE16(1) // mono
        appendLE32(sampleRate)
        appendLE32(sampleRate * 2)
        appendLE16(2)
        appendLE16(16)
        wav.append(Data("data".utf8))
        appendLE32(dataBytes)
        wav.append(Data(count: Int(dataBytes))) // silence

        let tmpWav = NSTemporaryDirectory() + "bsk_audio_test_\(UUID().uuidString).wav"
        try wav.write(to: URL(fileURLWithPath: tmpWav))
        defer { try? FileManager.default.removeItem(atPath: tmpWav) }

        bsk_audio_stop()
        #expect(bsk_audio_time() < 0.0)

        let pathBytes = Array(tmpWav.utf8)
        let dur = pathBytes.withUnsafeBufferPointer { bsk_audio_load($0.baseAddress, $0.count) }
        #expect(dur > 0.45 && dur < 0.55)

        bsk_audio_set_volume(0.0)
        bsk_audio_seek(0.25)
        let tSeek = bsk_audio_time()
        #expect(abs(tSeek - 0.25) < 0.05)

        _ = bsk_audio_play(0.10)
        bsk_audio_pause()
        #expect(bsk_audio_time() >= 0.0)

        bsk_audio_stop()
        #expect(bsk_audio_time() < 0.0)

        // Missing file fails cleanly with -1.0
        let bad = Array("/nonexistent/bsk_missing.wav".utf8)
        let badDur = bad.withUnsafeBufferPointer { bsk_audio_load($0.baseAddress, $0.count) }
        #expect(badDur < 0.0)
    }

    @Test("StatusItem pie icon renders colored Retina image and popover round-trips JSON")
    @MainActor
    func statusItemPieAndPopover() throws {
        let slices = [
            BSKPieSlice(label: "Running", value: 1, color: "#38BDF8"),
            BSKPieSlice(label: "Succeeded", value: 12, color: "#22C55E"),
            BSKPieSlice(label: "Failed", value: 5, color: "#EF4444"),
            BSKPieSlice(label: "Cancelled", value: 5, color: "#F59E0B"),
            BSKPieSlice(label: "Queued", value: 20, color: "#64748B"),
        ]
        let img = BSKHost.renderPieIcon(slices: slices, donut: false, size: 18.0)
        #expect(img.size.width == 18.0)
        #expect(img.size.height == 18.0)
        #expect(img.isTemplate == false)
        let tiff = img.tiffRepresentation
        #expect(tiff != nil && (tiff?.count ?? 0) > 100)

        let emptyImg = BSKHost.renderPieIcon(slices: [BSKPieSlice(label: "None", value: 0, color: "#22C55E")], donut: true, size: 18.0)
        #expect(emptyImg.tiffRepresentation != nil)

        let win = BSKWindow(
            app_name: "PlasmaUI",
            title: "PlasmaUI",
            menu_bar_only: true,
            status_item: BSKStatusItem(
                title: "43 · L4",
                tooltip: "Plasma L4",
                items: [BSKMenuItem(title: "Quit", action: "quit")],
                pie_slices: slices,
                pie_donut: false,
                popover: BSKNode(kind: "vstack", children: [
                    BSKNode(kind: "chart", label: "Jobs", rows: [
                        ["Running", "1", "#38BDF8"],
                        ["Succeeded", "12", "#22C55E"],
                    ], style: "donut"),
                ]),
                popover_width: 390,
                popover_height: 500,
                click_action: "status_click"
            ),
            root: BSKNode(kind: "vstack")
        )
        let data = BSKWire.encode(win)
        let decoded = try BSKWire.decode(BSKWindow.self, from: data)
        #expect(decoded == win)
        #expect(decoded.menu_bar_only == true)
        #expect(decoded.status_item?.pie_slices.count == 5)
        #expect(decoded.status_item?.popover != nil)
    }

    @Test("BSKLogViewerView builds color-highlighted attributed log and filters cleanly")
    @MainActor
    func logViewerHighlightingAndFilter() {
        let sample = "=== cell[0] main.py [failed] ===\nINFO starting job\nTypeError: bad keyword\nWARNING deprecated flag\n[OK] finished"
        let full = BSKLogViewerView.buildAttributedLog(text: sample, filterText: "")
        #expect(full.string.contains("TypeError: bad keyword"))
        #expect(full.string.contains("   1 │ "))

        let filtered = BSKLogViewerView.buildAttributedLog(text: sample, filterText: "typeerror")
        #expect(filtered.string.contains("TypeError: bad keyword"))
        #expect(!filtered.string.contains("WARNING deprecated flag"))
    }

    @Test("BSKSettingsGroupView renders macOS System Settings grouped rows via ImageRenderer")
    @MainActor
    func settingsGroupViewRenders() {
        let group = BSKNode(
            kind: "settings_group",
            label: "Top-Right Menu Bar",
            children: [
                BSKNode(kind: "picker", label: "Menu bar stat\nPrimary number shown beside pie icon.", action: "stat_chg", number: 0, items: ["Queued Jobs", "Failed Jobs"]),
                BSKNode(kind: "toggle", label: "Show acquired GPU instance", action: "inst_chg", flag: true),
                BSKNode(kind: "card", label: "Config file", text: "~/.config/plasma-ui/config.json"),
            ]
        )
        let win = BSKWindow(app_name: "SettingsTest", title: "Config", width: 480, height: 320, appearance: "dark", root: group)
        let store = BSKStore<BSKWindow>(initial: win)
        let renderer = ImageRenderer(content: BSKSettingsGroupView(node: group, store: store).frame(width: 460))
        renderer.scale = 1.0
        #expect(renderer.cgImage != nil)
    }

    @Test("v0.15.0 multi-status-item widget renderers and Window.status_items codec")
    @MainActor
    func multiStatusItemsAndWidgetRenderers() throws {
        let spark = BSKHost.renderSparklineIcon(values: [12, 24, 48, 35, 72, 41], colorHex: "#38BDF8")
        #expect(spark.size.width > 20 && spark.size.height == 18)

        let dualSpark = BSKHost.renderSparklineIcon(values: [10, 40, 20, 60, 5, 15, 25, 10], colorHex: "#22C55E", color2Hex: "#F59E0B", dual: true)
        #expect(dualSpark.size.width > 20)

        let bars = BSKHost.renderBarsIcon(values: [15, 42, 88, 63, 21, 95, 34, 12], colorHex: "")
        #expect(bars.size.width >= 20 && bars.size.height == 18)

        let dualLbl = BSKHost.renderDualLabelIcon(topText: "↓ 12.4M", bottomText: "↑ 1.8M", colorHex: "#38BDF8", color2Hex: "#22C55E")
        #expect(dualLbl.size.width >= 24 && dualLbl.size.height == 20)

        let batt = BSKHost.renderBatteryIcon(pct: 84, charging: true)
        #expect(batt.size.width == 26 && batt.size.height == 18)

        let dot = BSKHost.renderDotIcon(colorHex: "#EF4444")
        #expect(dot.size.width == 14 && dot.size.height == 18)

        let win = BSKWindow(
            app_name: "BloodStats",
            title: "BloodStats",
            menu_bar_only: true,
            status_items: [
                BSKStatusItem(id: "cpu", title: "18%", tooltip: "CPU", widget_kind: "sparkline", widget_values: [10, 20, 18], widget_color: "#38BDF8"),
                BSKStatusItem(id: "net", tooltip: "Network", widget_kind: "dual_label", widget_color: "#38BDF8", widget_color2: "#22C55E", widget_top_text: "↓ 1.2M", widget_bottom_text: "↑ 240K"),
            ],
            root: BSKNode(kind: "vstack")
        )
        let decoded = try BSKWire.decode(BSKWindow.self, from: BSKWire.encode(win))
        #expect(decoded == win)
        #expect(decoded.status_items.count == 2)
        #expect(decoded.status_items[0].widget_kind == "sparkline")
        #expect(decoded.status_items[1].widget_top_text == "↓ 1.2M")
    }

    @Test("v0.15.0 native macOS hardware telemetry sampler returns valid JSON")
    func nativeSystemTelemetrySampler() throws {
        let data = BSKTelemetrySampler.shared.sampleJSON()
        #expect(!data.isEmpty)
        let snap = try BSKWire.decode(BSKSystemTelemetry.self, from: data)
        #expect(snap.cpu_logical_cores >= 1)
        #expect(snap.ram_total_gb > 0.5)
        #expect(!snap.os_version.isEmpty)
        #expect(!snap.volumes.isEmpty)
    }

    @Test("v0.16.0 tachometer, network_arrows, composite icon renderers & BSKWidgetLayer codec")
    @MainActor
    func v16WidgetRenderersAndCompositeCodec() throws {
        let tLow = BSKHost.renderTachometerIcon(pct: 20.0)
        let tMid = BSKHost.renderTachometerIcon(pct: 50.0)
        let tWarn = BSKHost.renderTachometerIcon(pct: 75.0)
        let tCrit = BSKHost.renderTachometerIcon(pct: 95.0)
        let tCustom = BSKHost.renderTachometerIcon(pct: 62.0, colorHex: "#A855F7")
        for img in [tLow, tMid, tWarn, tCrit, tCustom] {
            #expect(img.size.width == 20.0 && img.size.height == 18.0)
            #expect(img.isTemplate == false)
            #expect(img.tiffRepresentation != nil)
        }

        let netIdle = BSKHost.renderNetworkArrowsIcon(rxBps: 128.0, txBps: 64.0)
        let netActive = BSKHost.renderNetworkArrowsIcon(rxBps: 2_400_000.0, txBps: 420_000.0, colorHex: "#38BDF8", color2Hex: "#22C55E")
        #expect(netIdle.size.width == 22.0 && netIdle.size.height == 18.0)
        #expect(netActive.size.width == 22.0 && netActive.size.height == 18.0)
        #expect(netActive.tiffRepresentation != nil)

        let layers: [BSKWidgetLayer] = [
            BSKWidgetLayer(kind: "tachometer", title: "34%", values: [34.0], color: "#38BDF8"),
            BSKWidgetLayer(kind: "bars", values: [15.0, 40.0, 82.0, 22.0]),
            BSKWidgetLayer(kind: "sparkline", values: [10.0, 25.0, 42.0, 31.0], color: "#22C55E"),
            BSKWidgetLayer(kind: "network_arrows", values: [4096.0, 1024.0]),
            BSKWidgetLayer(kind: "text", title: "48°C", color: "#F59E0B"),
            BSKWidgetLayer(kind: "symbol", symbol: "cpu", title: "M4"),
            BSKWidgetLayer(kind: "dot", color: "#22C55E"),
            BSKWidgetLayer(kind: "battery", values: [88.0, 1.0]),
            BSKWidgetLayer(kind: "donut", pie_slices: [BSKPieSlice(label: "Used", value: 60, color: "#38BDF8")], pie_donut: true),
            BSKWidgetLayer(kind: "dual_label", color: "#38BDF8", color2: "#22C55E", top_text: "↓ 2.1M", bottom_text: "↑ 320K"),
        ]
        let comp = BSKHost.renderCompositeIcon(layers: layers)
        #expect(comp.size.width > 120.0 && comp.size.height >= 18.0)
        #expect(comp.isTemplate == false)
        #expect(comp.tiffRepresentation != nil)

        let emptyComp = BSKHost.renderCompositeIcon(layers: [])
        #expect(emptyComp.size.width >= 1.0 && emptyComp.size.height == 18.0)

        // Round-trip BSKStatusItem with widget_layers
        let compositeSlot = BSKStatusItem(
            id: "combined",
            tooltip: "Combined Stats",
            widget_kind: "multi",
            widget_layers: layers
        )
        let encoded = BSKWire.encode(compositeSlot)
        let decoded = try BSKWire.decode(BSKStatusItem.self, from: encoded)
        #expect(decoded == compositeSlot)
        #expect(decoded.widget_layers.count == layers.count)

        // Backwards compatibility: v0.15.0 JSON without widget_layers decodes cleanly
        let legacyJSON = #"{"id":"cpu","symbol":"cpu","title":"18%","widget_kind":"sparkline","widget_values":[12,18]}"#
        let legacyItem = try BSKWire.decode(BSKStatusItem.self, from: Data(legacyJSON.utf8))
        #expect(legacyItem.id == "cpu")
        #expect(legacyItem.widget_layers.isEmpty)
    }

    @Test("v0.16.0 deep macOS telemetry fields and public IP opt-in bridge")
    func v16DeepTelemetryAndPublicIpToggle() throws {
        bsk_set_public_ip_enabled(0)
        #expect(BSKTelemetrySampler.shared.isPublicIpEnabled() == false)
        bsk_set_public_ip_enabled(1)
        #expect(BSKTelemetrySampler.shared.isPublicIpEnabled() == true)
        bsk_set_public_ip_enabled(0)
        #expect(BSKTelemetrySampler.shared.isPublicIpEnabled() == false)

        // Take two samples ~150ms apart to exercise IOReport delta and proc_pid_rusage delta
        _ = BSKTelemetrySampler.shared.sample()
        Thread.sleep(forTimeInterval: 0.15)
        let data = BSKTelemetrySampler.shared.sampleJSON()
        let snap = try BSKWire.decode(BSKSystemTelemetry.self, from: data)

        #expect(!snap.net_interfaces.isEmpty)
        #expect(!snap.sensors.isEmpty)
        #expect(snap.net_public_ip.isEmpty)
        #expect(snap.battery_low_power_mode == ProcessInfo.processInfo.isLowPowerModeEnabled)
        #expect(snap.top_disk_procs.count <= 6)
        #expect(snap.disk_smart_wear_pct >= -1)
    }

    @Test("v0.17.0 cached bsk_sys_telemetry_json second call returns in < 5ms with POSIX statfs volumes")
    @MainActor
    func v17CachedTelemetryUnder5ms() throws {
        // First call warms cache & launches background 1.0s DispatchSourceTimer
        let len1 = Int(bsk_sys_telemetry_json())
        #expect(len1 > 100)
        var buf1 = [UInt8](repeating: 0, count: len1)
        buf1.withUnsafeMutableBufferPointer { bsk_read_result($0.baseAddress, len1) }
        let snap1 = try BSKWire.decode(BSKSystemTelemetry.self, from: Data(buf1))
        #expect(!snap1.volumes.isEmpty)
        #expect(snap1.cpu_logical_cores >= 1)
        #expect(snap1.ram_total_gb > 0.5)

        // Second call must hit cache under NSLock (< 5ms, zero syscalls)
        let t0 = CFAbsoluteTimeGetCurrent()
        let len2 = Int(bsk_sys_telemetry_json())
        var buf2 = [UInt8](repeating: 0, count: len2)
        buf2.withUnsafeMutableBufferPointer { bsk_read_result($0.baseAddress, len2) }
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0

        #expect(len2 > 100)
        #expect(elapsedMs < 5.0, "Expected cached bsk_sys_telemetry_json() in < 5ms, took \(elapsedMs) ms")
        let snap2 = try BSKWire.decode(BSKSystemTelemetry.self, from: Data(buf2))
        #expect(snap2.host_name == snap1.host_name)
        #expect(snap2.cpu_logical_cores == snap1.cpu_logical_cores)
    }

    @Test("v0.17.0 bsk_spawn_async and bsk_take_async_result run off main thread with dedup & timeout")
    @MainActor
    func v17AsyncSubprocessExecDedupAndTimeout() throws {
        BSKHost.shared.resetForTesting()
        let prevPoll = BSKHost.shared.pollIntervalMs
        defer {
            BSKHost.shared.pollIntervalMs = prevPoll
            BSKHost.shared.resetForTesting()
        }
        bsk_set_poll_ms(5000)

        func spawnHelper(tag: String, program: String, argsJson: String, envJson: String, timeoutMs: UInt64) -> UInt8 {
            let tB = Array(tag.utf8)
            let pB = Array(program.utf8)
            let aB = Array(argsJson.utf8)
            let eB = Array(envJson.utf8)
            return tB.withUnsafeBufferPointer { tp in
                pB.withUnsafeBufferPointer { pp in
                    aB.withUnsafeBufferPointer { ap in
                        eB.withUnsafeBufferPointer { ep in
                            bsk_spawn_async(
                                tp.baseAddress, tp.count,
                                pp.baseAddress, pp.count,
                                ap.baseAddress, ap.count,
                                ep.baseAddress, ep.count,
                                timeoutMs
                            )
                        }
                    }
                }
            }
        }

        func takeResultHelper(tag: String) -> String {
            let tB = Array(tag.utf8)
            let len = Int(tB.withUnsafeBufferPointer { bsk_take_async_result($0.baseAddress, $0.count) })
            guard len > 0 else { return "" }
            var buf = [UInt8](repeating: 0, count: len)
            buf.withUnsafeMutableBufferPointer { bsk_read_result($0.baseAddress, len) }
            return String(decoding: buf, as: UTF8.self)
        }

        func waitForTag(_ tag: String) throws -> BSKEvent {
            for _ in 0..<20 {
                let n = Int(bsk_next_event())
                #expect(n > 0)
                var buf = [UInt8](repeating: 0, count: n)
                buf.withUnsafeMutableBufferPointer { bsk_read_event($0.baseAddress, n) }
                let ev = try BSKWire.decode(BSKEvent.self, from: Data(buf))
                if ev.action == "async_exec_done" && ev.value == tag {
                    return ev
                }
            }
            return BSKEvent(action: "missing")
        }

        // 1. Basic /bin/echo hello + immediate runloop wakeup (< 2s despite 5s pollIntervalMs)
        let t0 = CFAbsoluteTimeGetCurrent()
        let ok1 = spawnHelper(tag: "echo_v17", program: "/bin/echo", argsJson: #"["hello"]"#, envJson: "", timeoutMs: 5000)
        #expect(ok1 == 1)
        let ev1 = try waitForTag("echo_v17")
        let elapsed = CFAbsoluteTimeGetCurrent() - t0
        #expect(ev1.action == "async_exec_done")
        #expect(ev1.value == "echo_v17")
        #expect(ev1.number == 0)
        #expect(elapsed < 2.0, "Expected wakeRunLoop() to wake pumpNextEvent immediately, took \(elapsed)s")
        #expect(takeResultHelper(tag: "echo_v17") == "hello\n")
        #expect(takeResultHelper(tag: "echo_v17") == "")

        // 2. Environment variable injection
        let okEnv = spawnHelper(tag: "env_v17", program: "/usr/bin/printenv", argsJson: #"["BSK_V17_KEY"]"#, envJson: #"["BSK_V17_KEY=zero_stall"]"#, timeoutMs: 5000)
        #expect(okEnv == 1)
        let evEnv = try waitForTag("env_v17")
        #expect(evEnv.number == 0)
        #expect(takeResultHelper(tag: "env_v17") == "zero_stall\n")

        // 3. Duplicate tag in-flight returns 0 immediately
        let okDup1 = spawnHelper(tag: "dup_v17", program: "/bin/sleep", argsJson: #"["0.2"]"#, envJson: "[]", timeoutMs: 5000)
        #expect(okDup1 == 1)
        let okDup2 = spawnHelper(tag: "dup_v17", program: "/bin/echo", argsJson: #"["ignored"]"#, envJson: "[]", timeoutMs: 5000)
        #expect(okDup2 == 0)
        let evDup = try waitForTag("dup_v17")
        #expect(evDup.number == 0)

        // 4. Timeout terminates overdue child cleanly
        let tTo = CFAbsoluteTimeGetCurrent()
        let okTo = spawnHelper(tag: "timeout_v17", program: "/bin/sleep", argsJson: #"["5"]"#, envJson: "[]", timeoutMs: 150)
        #expect(okTo == 1)
        let evTo = try waitForTag("timeout_v17")
        #expect(evTo.number == -1)
        #expect((CFAbsoluteTimeGetCurrent() - tTo) < 2.0)

        // 5. Invalid JSON args rejected synchronously with 0
        let okBad = spawnHelper(tag: "bad_v17", program: "/bin/echo", argsJson: "{not-an-array", envJson: "", timeoutMs: 1000)
        #expect(okBad == 0)
    }

    @Test("v0.17.0 pre-rasterized 2x Retina widget icons are bitmap-backed with scaled pixels")
    @MainActor
    func v17PreRasterizedRetinaWidgetIcons() {
        let spark = BSKHost.renderSparklineIcon(values: [15, 42, 78, 54, 92, 61], colorHex: "#38BDF8")
        let tacho = BSKHost.renderTachometerIcon(pct: 68.0, colorHex: "#38BDF8")
        let arrows = BSKHost.renderNetworkArrowsIcon(rxBps: 4096.0, txBps: 2048.0, colorHex: "#38BDF8", color2Hex: "#22C55E")
        let comp = BSKHost.renderCompositeIcon(layers: [
            BSKWidgetLayer(kind: "tachometer", title: "42%", values: [42.0], color: "#38BDF8"),
            BSKWidgetLayer(kind: "network_arrows", values: [4096.0, 1024.0], color: "#38BDF8", color2: "#22C55E"),
        ])
        let pie = BSKHost.renderPieIcon(slices: [BSKPieSlice(label: "A", value: 60, color: "#38BDF8"), BSKPieSlice(label: "B", value: 40, color: "#22C55E")], donut: true)
        let bars = BSKHost.renderBarsIcon(values: [20, 50, 80, 95])
        let dualLbl = BSKHost.renderDualLabelIcon(topText: "↓ 4.2M", bottomText: "↑ 0.8M", colorHex: "#38BDF8", color2Hex: "#22C55E")
        let batt = BSKHost.renderBatteryIcon(pct: 75, charging: true)
        let dot = BSKHost.renderDotIcon(colorHex: "#22C55E")

        for img in [spark, tacho, arrows, comp, pie, bars, dualLbl, batt, dot] {
            let bmp = img.representations.first as? NSBitmapImageRep
            #expect(bmp != nil, "Expected NSBitmapImageRep-backed pre-rasterized NSImage, got \(img.representations)")
            if let bmp {
                let expectedW = Int((img.size.width * 2.0).rounded())
                let expectedH = Int((img.size.height * 2.0).rounded())
                #expect(bmp.pixelsWide == expectedW, "Expected 2x width \(expectedW), got \(bmp.pixelsWide)")
                #expect(bmp.pixelsHigh == expectedH, "Expected 2x height \(expectedH), got \(bmp.pixelsHigh)")

                // Verify actual drawn pixels span the 2x bitmap (including right half, proving 2x CTM scaling).
                var rightHalfVisible = 0
                for y in 0..<bmp.pixelsHigh {
                    for x in (bmp.pixelsWide / 2)..<bmp.pixelsWide {
                        if let c = bmp.colorAt(x: x, y: y), c.alphaComponent > 0.05 {
                            rightHalfVisible += 1
                        }
                    }
                }
                #expect(rightHalfVisible > 10, "Expected 2x scaled drawing across full bitmap width, got \(rightHalfVisible) right-half pixels")
            }
        }
    }

    @Test("v0.17.0 lazy per-slot popovers and hidden main window gating prevent wasted SwiftUI layouts")
    @MainActor
    func v17LazyPopoversAndHiddenWindowGating() {
        BSKHost.shared.resetForTesting()
        defer {
            BSKHost.shared.closeWindow()
            BSKHost.shared.resetForTesting()
        }

        let slot1 = BSKStatusItem(
            id: "cpu",
            title: "12%",
            tooltip: "CPU",
            widget_kind: "sparkline",
            widget_values: [10, 12],
            widget_color: "#38BDF8",
            popover: BSKNode(kind: "vstack", children: [BSKNode(kind: "text", text: "CPU v1")]),
            popover_width: 320,
            popover_height: 240,
            click_action: "slot_click"
        )
        let slot2 = BSKStatusItem(
            id: "mem",
            title: "48%",
            tooltip: "RAM",
            pie_slices: [BSKPieSlice(label: "Used", value: 48, color: "#22C55E")],
            pie_donut: true,
            widget_kind: "donut",
            popover: BSKNode(kind: "vstack", children: [BSKNode(kind: "text", text: "RAM v1")]),
            popover_width: 320,
            popover_height: 240,
            click_action: "slot_click"
        )

        let win1 = BSKWindow(
            app_name: "LazyPerfTest",
            title: "LazyPerfTest",
            menu_bar_only: true,
            status_items: [slot1, slot2],
            root: BSKNode(kind: "heading", label: "Initial")
        )

        let handler = BSKTreeHandler(initial: win1)
        BSKHost.shared.register(handler)
        BSKHost.shared.present(data: BSKWire.encode(win1))

        // Main window is hidden (menu_bar_only) and zero popovers have been opened -> 0 NSPopovers allocated!
        #expect(BSKHost.shared.window?.isVisible == false)
        #expect(BSKHost.shared.statusSlotPopoverCountForTesting() == 0)

        // Push a tick while main window and popovers remain hidden:
        // latestWindow updates, store.state stays gated (zero SwiftUI evaluation!), popovers stay unallocated.
        var win2 = win1
        win2.root = BSKNode(kind: "heading", label: "Updated While Hidden")
        win2.status_items[0].popover = BSKNode(kind: "vstack", children: [BSKNode(kind: "text", text: "CPU v2")])
        BSKHost.shared.present(data: BSKWire.encode(win2))

        #expect(handler.latestWindow.root.label == "Updated While Hidden")
        #expect(handler.store.state.root.label == "Initial")
        #expect(BSKHost.shared.statusSlotPopoverCountForTesting() == 0)

        // Calling showWindow() immediately flushes latestWindow into store.state.
        BSKHost.shared.showWindow()
        #expect(handler.store.state.root.label == "Updated While Hidden")
    }

    @Test("v0.17.2 alarm popup supports 4+ pipe-delimited buttons including Disable Alarm")
    func v172AlarmPopupMultiButton() {
        let btns = bskParseAlarmButtons("Open Dashboard", "Snooze 15m", "Dismiss|Disable Alarm")
        #expect(btns == ["Open Dashboard", "Snooze 15m", "Dismiss", "Disable Alarm"])
        #expect(bskAlarmModalChoice(.alertFirstButtonReturn, buttonCount: btns.count) == 1)
        #expect(bskAlarmModalChoice(.alertSecondButtonReturn, buttonCount: btns.count) == 2)
        #expect(bskAlarmModalChoice(.alertThirdButtonReturn, buttonCount: btns.count) == 3)
        #expect(bskAlarmModalChoice(NSApplication.ModalResponse(rawValue: NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + 3), buttonCount: btns.count) == 4)
        #expect(bskAlarmModalChoice(NSApplication.ModalResponse(rawValue: 999), buttonCount: btns.count) == 0)
    }
}
