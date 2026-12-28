import AppKit
import Foundation
import SwiftUI

private extension NSAttributedString.Key {
    static let bskDiagSeverity = NSAttributedString.Key("bskDiagSeverity")
}

/// Custom `NSLayoutManager` that draws crisp wavy red/amber Bezier squigglies under error & warning spans.
final class BSKCodeLayoutManager: NSLayoutManager {
    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage else { return }
        let charRange = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        storage.enumerateAttribute(.bskDiagSeverity, in: charRange, options: []) { value, range, _ in
            guard let sev = value as? String, !sev.isEmpty else { return }
            let gRange = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            guard gRange.length > 0 else { return }
            enumerateEnclosingRects(
                forGlyphRange: gRange,
                withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                in: textContainers[0]
            ) { rect, _ in
                let y = rect.maxY + origin.y - 1.5
                let minX = rect.minX + origin.x
                let maxX = max(minX + 6, rect.maxX + origin.x)
                let path = NSBezierPath()
                let step: CGFloat = 3.0
                let amp: CGFloat = 1.6
                var x = minX
                var up = true
                path.move(to: NSPoint(x: x, y: y))
                while x < maxX {
                    let nx = min(maxX, x + step)
                    let ny = up ? y - amp : y + amp
                    path.line(to: NSPoint(x: nx, y: ny))
                    x = nx
                    up.toggle()
                }
                let color: NSColor = (sev == "warning") ? .systemOrange : .systemRed
                color.setStroke()
                path.lineWidth = 1.25
                path.stroke()
            }
        }
    }
}

/// Native macOS `NSRulerView` gutter: pixel-locked line numbers, clickable red breakpoints, active debug line, and error/warning dots.
final class BSKLineNumberRulerView: NSRulerView {
    weak var textView: NSTextView?
    var breakpoints: Set<Int> = []
    var activeLine: Int = 0
    var diagSeverityByLine: [Int: String] = [:]
    var onToggleBreakpoint: ((Int) -> Void)?

    init(scrollView: NSScrollView, textView: NSTextView) {
        self.textView = textView
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        self.clientView = textView
        self.ruleThickness = 52
        self.clipsToBounds = true
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let tv = textView,
              let lm = tv.layoutManager,
              let tc = tv.textContainer else { return }

        let drawRect = rect.intersection(bounds)
        guard !drawRect.isEmpty else { return }

        NSColor.controlBackgroundColor.setFill()
        drawRect.fill()

        NSColor.separatorColor.setStroke()
        let border = NSBezierPath()
        border.move(to: NSPoint(x: bounds.maxX - 0.5, y: drawRect.minY))
        border.line(to: NSPoint(x: bounds.maxX - 0.5, y: drawRect.maxY))
        border.lineWidth = 1.0
        border.stroke()

        let visibleRect = scrollView?.contentView.bounds ?? tv.visibleRect
        let visibleGlyphs = lm.glyphRange(forBoundingRect: visibleRect, in: tc)
        let text = tv.string as NSString
        if text.length == 0 {
            drawLineRow(lineNum: 1, y: tv.textContainerInset.height - visibleRect.minY, h: 17)
            return
        }

        let firstChar = lm.characterIndexForGlyph(at: visibleGlyphs.location)
        var lineNum = 1
        var scan = 0
        while scan < firstChar && scan < text.length {
            let nl = text.range(of: "\n", options: [], range: NSRange(location: scan, length: firstChar - scan))
            if nl.location == NSNotFound { break }
            lineNum += 1
            scan = nl.location + 1
        }

        var idx = visibleGlyphs.location
        let endGlyph = NSMaxRange(visibleGlyphs)
        while idx < endGlyph {
            let charIdx = lm.characterIndexForGlyph(at: idx)
            let lineRange = text.lineRange(for: NSRange(location: charIdx, length: 0))
            let lineGlyphRange = lm.glyphRange(forCharacterRange: lineRange, actualCharacterRange: nil)
            let lineRect = lm.lineFragmentRect(forGlyphAt: lineGlyphRange.location, effectiveRange: nil)
            let y = lineRect.minY + tv.textContainerInset.height - visibleRect.minY
            drawLineRow(lineNum: lineNum, y: y, h: lineRect.height)
            lineNum += 1
            idx = max(idx + 1, NSMaxRange(lineGlyphRange))
        }
    }

    private func drawLineRow(lineNum: Int, y: CGFloat, h: CGFloat) {
        if activeLine == lineNum && lineNum > 0 {
            NSColor.controlAccentColor.withAlphaComponent(0.22).setFill()
            NSRect(x: 0, y: y, width: bounds.width, height: h).fill()
        }
        if breakpoints.contains(lineNum) {
            NSColor.systemRed.setFill()
            let dot = NSBezierPath(ovalIn: NSRect(x: 6, y: y + (h - 8) / 2, width: 8, height: 8))
            dot.fill()
        } else if let sev = diagSeverityByLine[lineNum] {
            let c: NSColor = (sev == "warning") ? .systemOrange : .systemRed
            c.setFill()
            let dot = NSBezierPath(ovalIn: NSRect(x: 7, y: y + (h - 6) / 2, width: 6, height: 6))
            dot.fill()
        }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: activeLine == lineNum ? .semibold : .regular),
            .foregroundColor: activeLine == lineNum ? NSColor.controlAccentColor : NSColor.secondaryLabelColor,
        ]
        let label = "\(lineNum)" as NSString
        let sz = label.size(withAttributes: attrs)
        label.draw(at: NSPoint(x: bounds.width - sz.width - 7, y: y + (h - sz.height) / 2), withAttributes: attrs)
    }

    override func mouseDown(with event: NSEvent) {
        guard let tv = textView, let lm = tv.layoutManager, let tc = tv.textContainer else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let visibleRect = scrollView?.contentView.bounds ?? tv.visibleRect
        let textY = pt.y + visibleRect.minY - tv.textContainerInset.height
        let glyphIdx = lm.glyphIndex(for: NSPoint(x: 4, y: max(0, textY)), in: tc)
        let charIdx = lm.characterIndexForGlyph(at: glyphIdx)
        let text = tv.string as NSString
        let clamped = min(charIdx, text.length)
        var line = 1
        var scan = 0
        while scan < clamped {
            let nl = text.range(of: "\n", options: [], range: NSRange(location: scan, length: clamped - scan))
            if nl.location == NSNotFound { break }
            line += 1
            scan = nl.location + 1
        }
        onToggleBreakpoint?(line)
    }
}

/// Native `NSTextView` subclass with built-in macOS completion popup (`Esc` / `Ctrl+Space` / `.`),
/// smart indentation, and crisp wavy red/amber Bezier squigglies under diagnostic spans.
final class BSKCodeTextView: NSTextView {
    var completionItems: [String] = []

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let storage = textStorage,
              let lm = layoutManager,
              let tc = textContainer else { return }
        let origin = textContainerOrigin
        let visibleGlyphs = lm.glyphRange(forBoundingRect: dirtyRect.offsetBy(dx: -origin.x, dy: -origin.y), in: tc)
        let charRange = lm.characterRange(forGlyphRange: visibleGlyphs, actualGlyphRange: nil)
        storage.enumerateAttribute(.bskDiagSeverity, in: charRange, options: []) { value, range, _ in
            guard let sev = value as? String, !sev.isEmpty else { return }
            let gRange = lm.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            guard gRange.length > 0 else { return }
            lm.enumerateEnclosingRects(
                forGlyphRange: gRange,
                withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                in: tc
            ) { rect, _ in
                let y = rect.maxY + origin.y - 1.5
                let minX = rect.minX + origin.x
                let maxX = max(minX + 6, rect.maxX + origin.x)
                let path = NSBezierPath()
                let step: CGFloat = 3.0
                let amp: CGFloat = 1.6
                var x = minX
                var up = true
                path.move(to: NSPoint(x: x, y: y))
                while x < maxX {
                    let nx = min(maxX, x + step)
                    let ny = up ? y - amp : y + amp
                    path.line(to: NSPoint(x: nx, y: ny))
                    x = nx
                    up.toggle()
                }
                let color: NSColor = (sev == "warning") ? .systemOrange : .systemRed
                color.setStroke()
                path.lineWidth = 1.25
                path.stroke()
            }
        }
    }

    override var rangeForUserCompletion: NSRange {
        let sel = selectedRange()
        guard sel.length == 0 else { return sel }
        let ns = string as NSString
        var start = min(sel.location, ns.length)
        while start > 0 {
            let ch = ns.character(at: start - 1)
            let isWord = (ch >= 65 && ch <= 90) || (ch >= 97 && ch <= 122)
                || (ch >= 48 && ch <= 57) || ch == 95 || ch == 46
            if !isWord { break }
            start -= 1
        }
        return NSRange(location: start, length: sel.location - start)
    }

    override func completions(
        forPartialWordRange charRange: NSRange,
        indexOfSelectedItem index: UnsafeMutablePointer<Int>
    ) -> [String]? {
        let ns = string as NSString
        let safeRange = NSIntersectionRange(charRange, NSRange(location: 0, length: ns.length))
        let prefix = ns.substring(with: safeRange)
        let matches: [String]
        if prefix.isEmpty {
            // Bare Ctrl+Space: show top-level symbols & form objects (hide 2-dot deep property chains).
            matches = completionItems.filter { item in
                item.split(separator: ".", omittingEmptySubsequences: false).count <= 2
            }
        } else if prefix.hasSuffix(".") {
            let low = prefix.lowercased()
            let directMembers = completionItems.filter { item in
                let ilow = item.lowercased()
                guard ilow.hasPrefix(low), ilow.count > low.count else { return false }
                let rest = ilow.dropFirst(low.count)
                return !rest.contains(".")
            }
            if !directMembers.isEmpty {
                matches = directMembers
            } else {
                let methodSuffixes = ["clone()", "len()", "is_empty()", "trim()", "contains(\"\")", "to_uppercase()", "to_lowercase()", "push()"]
                matches = methodSuffixes.map { "\(prefix)\($0)" }
            }
        } else {
            let low = prefix.lowercased()
            let targetDots = prefix.filter { $0 == "." }.count
            let directPref = completionItems.filter { item in
                item.lowercased().hasPrefix(low) && item.filter { $0 == "." }.count == targetDots
            }
            let deepPref = completionItems.filter { item in
                item.lowercased().hasPrefix(low) && item.filter { $0 == "." }.count != targetDots
            }
            let sub = completionItems.filter { item in
                !item.lowercased().hasPrefix(low) && item.lowercased().contains(low)
                    && item.filter { $0 == "." }.count <= max(1, targetDots)
            }
            matches = directPref + deepPref + sub
        }
        index.pointee = 0
        return matches.isEmpty ? nil : Array(matches.prefix(32))
    }

    override func paste(_ sender: Any?) {
        // Always paste plain text so rich formatting from external apps never corrupts syntax highlighting.
        pasteAsPlainText(sender)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, let key = event.charactersIgnoringModifiers?.lowercased() {
            switch key {
            case "c":
                copy(nil)
                return true
            case "x":
                cut(nil)
                return true
            case "v":
                paste(nil)
                return true
            case "a":
                selectAll(nil)
                return true
            default:
                break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        let isCtrlSpace = event.modifierFlags.contains(.control)
            && (event.keyCode == 49 || event.charactersIgnoringModifiers == " ")
        if isCtrlSpace || event.keyCode == 53 { // Ctrl+Space or Esc
            complete(nil)
            return
        }
        if event.keyCode == 48 { // Tab inserts 4 spaces
            insertText("    ", replacementRange: selectedRange())
            return
        }
        super.keyDown(with: event)
        if event.characters == "." && !completionItems.isEmpty {
            DispatchQueue.main.async { [weak self] in
                self?.complete(nil)
            }
        }
    }
}

/// Fast adaptive Dark/Light Blood syntax highlighter + diagnostic squiggle & hover tooltip decorator.
enum BSKBloodHighlighter {
    private static let keywords: Set<String> = [
        "namespace", "pub", "fn", "let", "mut", "move", "struct", "enum", "match",
        "if", "else", "for", "in", "while", "loop", "return", "break", "continue",
        "try", "catch", "needs", "fails", "provide", "test", "assert", "const",
        "true", "false", "is", "as", "extern", "service"
    ]
    private static let types: Set<String> = [
        "str", "i64", "i32", "u64", "u32", "u8", "f64", "f32", "bool",
        "Vec", "Option", "Result", "Bytes", "Window", "Node", "Menu", "MenuItem",
        "Panel", "Diagnostic", "Project", "Form", "Component"
    ]

    static func apply(to storage: NSTextStorage, diagnostics: [BSKDiagnostic]) {
        let str = storage.string
        let ns = str as NSString
        let full = NSRange(location: 0, length: ns.length)
        let font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        let boldFont = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .semibold)

        storage.beginEditing()
        storage.setAttributes([
            .font: font,
            .foregroundColor: NSColor.labelColor,
        ], range: full)
        storage.removeAttribute(.bskDiagSeverity, range: full)
        storage.removeAttribute(.toolTip, range: full)

        // Tokenize character-by-character for comments, strings, numbers, attributes, keywords, types
        let utf16 = Array(str.utf16)
        let n = utf16.count
        var i = 0
        while i < n {
            let c = utf16[i]
            // Line comment //
            if c == 47 && i + 1 < n && utf16[i + 1] == 47 {
                let start = i
                while i < n && utf16[i] != 10 { i += 1 }
                storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: NSRange(location: start, length: i - start))
                continue
            }
            // String literal "..."
            if c == 34 {
                let start = i
                i += 1
                while i < n {
                    if utf16[i] == 92 && i + 1 < n {
                        i += 2
                        continue
                    }
                    if utf16[i] == 34 {
                        i += 1
                        break
                    }
                    i += 1
                }
                storage.addAttribute(.foregroundColor, value: NSColor.systemOrange, range: NSRange(location: start, length: i - start))
                continue
            }
            // Attribute @derive
            if c == 64 {
                let start = i
                i += 1
                while i < n && isIdentPart(utf16[i]) { i += 1 }
                storage.addAttribute(.foregroundColor, value: NSColor.systemPurple, range: NSRange(location: start, length: i - start))
                continue
            }
            // Number
            if c >= 48 && c <= 57 {
                let start = i
                while i < n && (isIdentPart(utf16[i]) || utf16[i] == 46) { i += 1 }
                storage.addAttribute(.foregroundColor, value: NSColor.systemCyan, range: NSRange(location: start, length: i - start))
                continue
            }
            // Identifier / Keyword / Type
            if isIdentStart(c) {
                let start = i
                while i < n && isIdentPart(utf16[i]) { i += 1 }
                let r = NSRange(location: start, length: i - start)
                let word = ns.substring(with: r)
                if keywords.contains(word) {
                    storage.addAttributes([.foregroundColor: NSColor.systemPink, .font: boldFont], range: r)
                } else if types.contains(word) {
                    storage.addAttribute(.foregroundColor, value: NSColor.systemTeal, range: r)
                }
                continue
            }
            i += 1
        }

        // Apply diagnostic squigglies & native macOS hover tooltips
        if !diagnostics.isEmpty && ns.length > 0 {
            let lineStarts = computeLineStarts(ns)
            for d in diagnostics {
                let lineIdx = max(0, Int(d.line) - 1)
                guard lineIdx < lineStarts.count else { continue }
                let lineStart = lineStarts[lineIdx]
                let lineEnd = (lineIdx + 1 < lineStarts.count) ? max(lineStart, lineStarts[lineIdx + 1] - 1) : ns.length
                let lineLen = max(0, lineEnd - lineStart)
                let colOffset = max(0, min(lineLen, Int(d.col) - 1))
                let rawEnd = d.end_col > d.col ? Int(d.end_col) - 1 : max(colOffset + 1, lineLen)
                let endOffset = max(colOffset + 1, min(max(1, lineLen), rawEnd))
                let loc = min(ns.length - 1, lineStart + colOffset)
                let len = max(1, min(ns.length - loc, endOffset - colOffset))
                let r = NSRange(location: loc, length: len)
                storage.addAttribute(.bskDiagSeverity, value: d.severity.isEmpty ? "error" : d.severity, range: r)
                if !d.message.isEmpty {
                    storage.addAttribute(.toolTip, value: "[\(d.severity)] Line \(d.line): \(d.message)", range: r)
                }
            }
        }
        storage.endEditing()
    }

    static func lineStartOffset(in ns: NSString, oneBasedLine: Int) -> Int {
        let starts = computeLineStarts(ns)
        let idx = max(0, min(starts.count - 1, oneBasedLine - 1))
        return starts[idx]
    }

    private static func computeLineStarts(_ ns: NSString) -> [Int] {
        var starts = [0]
        var pos = 0
        while pos < ns.length {
            let nl = ns.range(of: "\n", options: [], range: NSRange(location: pos, length: ns.length - pos))
            if nl.location == NSNotFound { break }
            let next = nl.location + 1
            if next <= ns.length { starts.append(next) }
            pos = next
        }
        return starts
    }

    private static func isIdentStart(_ c: UInt16) -> Bool {
        (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95
    }

    private static func isIdentPart(_ c: UInt16) -> Bool {
        isIdentStart(c) || (c >= 48 && c <= 57)
    }
}

/// `NSScrollView` subclass that keeps the embedded `NSTextView` sized to `contentSize` inside SwiftUI `NSViewRepresentable`.
final class BSKCodeScrollView: NSScrollView {
    override func layout() {
        super.layout()
        if let tv = documentView as? NSTextView {
            let rulerW: CGFloat = (hasVerticalRuler && rulersVisible) ? (verticalRulerView?.ruleThickness ?? 0) : 0
            let w = max(200, contentSize.width - rulerW)
            let h = max(200, contentSize.height)
            if abs(tv.frame.width - w) > 1 || tv.frame.height < h {
                tv.frame = NSRect(x: 0, y: 0, width: w, height: max(tv.frame.height, h))
                tv.textContainer?.containerSize = NSSize(width: w, height: CGFloat.greatestFiniteMagnitude)
                tv.needsDisplay = true
            }
        }
    }
}

/// Native macOS IDE Code Editor (`NSScrollView` + `NSTextView` + `NSRulerView`) wrapped for SwiftUI.
struct BSKCodeEditorView: NSViewRepresentable {
    let node: BSKNode
    let action: String
    let store: BSKStore<BSKWindow>

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: BSKCodeEditorView
        var textStorage: NSTextStorage?
        var layoutManager: BSKCodeLayoutManager?
        weak var textView: BSKCodeTextView?
        weak var rulerView: BSKLineNumberRulerView?
        var isApplyingFromModel = false
        var lastCursorLine: Int = 0
        var lastDiagnostics: [BSKDiagnostic] = []
        var lastHighlightedText: String = ""
        var lastHighlightedDiags: [BSKDiagnostic] = []

        init(_ parent: BSKCodeEditorView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard !isApplyingFromModel, let tv = textView else { return }
            let text = tv.string
            if let storage = tv.textStorage {
                BSKBloodHighlighter.apply(to: storage, diagnostics: lastDiagnostics)
                lastHighlightedText = text
                lastHighlightedDiags = lastDiagnostics
            }
            rulerView?.needsDisplay = true
            if !parent.action.isEmpty {
                let act = parent.action
                let st = parent.store
                Task { @MainActor in
                    st.send(act, value: text, number: 0)
                }
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = BSKCodeScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor

        let tv = BSKCodeTextView(usingTextLayoutManager: false)
        tv.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isEditable = true
        tv.isSelectable = true
        tv.isRichText = true
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.usesFindBar = true
        tv.isHorizontallyResizable = false
        tv.isVerticallyResizable = true
        tv.autoresizingMask = [.width]
        tv.textContainer?.containerSize = NSSize(width: 800, height: CGFloat.greatestFiniteMagnitude)
        tv.textContainer?.widthTracksTextView = true
        tv.textContainerInset = NSSize(width: 8, height: 8)
        tv.drawsBackground = true
        tv.backgroundColor = .textBackgroundColor
        tv.textColor = .labelColor
        tv.insertionPointColor = .controlAccentColor
        tv.delegate = context.coordinator

        scrollView.documentView = tv

        let ruler = BSKLineNumberRulerView(scrollView: scrollView, textView: tv)
        ruler.onToggleBreakpoint = { line in
            let bpAct = action.isEmpty ? "breakpoint" : "\(action)_bp"
            let st = store
            Task { @MainActor in
                st.send(bpAct, value: "\(line)", number: Int64(line))
            }
        }
        scrollView.verticalRulerView = ruler
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true

        NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: scrollView.contentView,
            queue: .main
        ) { _ in
            Task { @MainActor in
                ruler.needsDisplay = true
            }
        }
        scrollView.contentView.postsBoundsChangedNotifications = true

        context.coordinator.textView = tv
        context.coordinator.rulerView = ruler
        updateNSView(scrollView, context: context)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let tv = context.coordinator.textView,
              let ruler = context.coordinator.rulerView else { return }

        tv.completionItems = node.items
        context.coordinator.lastDiagnostics = node.diagnostics

        let bps = Set(node.value.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) })
        ruler.breakpoints = bps
        ruler.activeLine = Int(node.number)
        var sevMap: [Int: String] = [:]
        for d in node.diagnostics {
            let ln = Int(d.line)
            if sevMap[ln] != "error" {
                sevMap[ln] = d.severity.isEmpty ? "error" : d.severity
            }
        }
        ruler.diagSeverityByLine = sevMap

        let needsTextSync = tv.string != node.text
        let needsHighlight = needsTextSync
            || context.coordinator.lastHighlightedText != node.text
            || context.coordinator.lastHighlightedDiags != node.diagnostics
        if needsTextSync || needsHighlight {
            context.coordinator.isApplyingFromModel = true
            if needsTextSync {
                let sel = tv.selectedRange()
                tv.string = node.text
                let clampedLoc = min(sel.location, (node.text as NSString).length)
                tv.setSelectedRange(NSRange(location: clampedLoc, length: 0))
            }
            if let storage = tv.textStorage {
                BSKBloodHighlighter.apply(to: storage, diagnostics: node.diagnostics)
                context.coordinator.lastHighlightedText = tv.string
                context.coordinator.lastHighlightedDiags = node.diagnostics
            }
            context.coordinator.isApplyingFromModel = false
        }

        let rulerW: CGFloat = (scrollView.hasVerticalRuler && scrollView.rulersVisible) ? (scrollView.verticalRulerView?.ruleThickness ?? 0) : 0
        let w = max(200, scrollView.contentSize.width - rulerW)
        let h = max(200, scrollView.contentSize.height)
        tv.textContainer?.containerSize = NSSize(width: w, height: CGFloat.greatestFiniteMagnitude)
        if let tc = tv.textContainer {
            tv.layoutManager?.ensureLayout(for: tc)
            let used = tv.layoutManager?.usedRect(for: tc).height ?? h
            tv.frame = NSRect(x: 0, y: 0, width: w, height: max(h, used + 32))
        }
        tv.needsDisplay = true

        let targetLine = Int(node.x)
        if targetLine > 0 && targetLine != context.coordinator.lastCursorLine {
            context.coordinator.lastCursorLine = targetLine
            let offset = BSKBloodHighlighter.lineStartOffset(in: tv.string as NSString, oneBasedLine: targetLine)
            let range = NSRange(location: offset, length: 0)
            tv.setSelectedRange(range)
            tv.scrollRangeToVisible(range)
            tv.window?.makeFirstResponder(tv)
        }

        ruler.needsDisplay = true
    }
}
