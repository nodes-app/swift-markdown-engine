//
//  ShrunkMarkGuardTests.swift
//  MarkdownEngineTests
//
//  A `.styled` extension span whose extension gives marker runs has marks that
//  shrink out of sight while the caret is away, so the label rules keep it whole
//  then: a key or a drag never edits a mark the writer cannot see, while the
//  visible content stays editable by Find. Also the selection fixes that came
//  with it, for both looks: the release of a drag, a double-click, and moves to
//  a line's edge after a ⇧ step to a soft wrap.
//
//  Expected texts are worked out here from the rules (a deletion running into a
//  closed span is clipped to the part outside it; a ⇧ step that would end inside
//  one goes to its far edge; ⌃T swaps it whole), not read from the engine.
//  Hosted in a borderless window at (-30000, -30000); no event is posted, no
//  pasteboard is touched.
//

import AppKit
import Testing
@testable import MarkdownEngine

// MARK: - The extension and its layouts

extension LabelExtension {

    /// `[@ … ]` whose `[@`, final `]` and every later `@` are marker runs.
    static func shrinking(_ look: Look = .styled) -> LabelExtension {
        LabelExtension(look: look, exclusions: [.brokenLinkTint], runs: { span in
            let text = span.text as NSString
            let ats = LabelExtension.atOffsets(span.text).dropFirst()
            return [ExtensionContentRun(range: NSRange(location: 0, length: 2), isMarker: true),
                    ExtensionContentRun(range: NSRange(location: text.length - 1, length: 1), isMarker: true)]
                + ats.map { ExtensionContentRun(range: NSRange(location: $0, length: 1), isMarker: true) }
        })
    }
}

extension LabelLayout {

    /// (e) A span with two keys in the middle of a sentence.
    static var e: LabelLayout {
        let span = "[@alphaStudy2012; @betaReport2006]"
        let s = 11, end = s + (span as NSString).length
        return LabelLayout(name: "e", text: "Alpha beta \(span) gamma delta.\n\nNext.",
                           spans: [NSRange(location: s, length: end - s)],
                           carets: [s - 1, s, s + 1, end - 1, end, end + 1],
                           selections: [(s - 1, end + 1, true), (s + 1, end + 1, true)])
    }

    /// (f) A span alone in its paragraph.
    static var f: LabelLayout {
        let span = "[@gammaNotes2016]"
        let s = 8, end = s + (span as NSString).length
        return LabelLayout(name: "f", text: "First.\n\n\(span)\n\nLast.",
                           spans: [NSRange(location: s, length: end - s)],
                           carets: [s - 1, s, s + 1, end - 1, end, end + 1],
                           selections: [(s - 1, end + 1, true)])
    }
}

@MainActor
@Suite("Shrunk marks and selection fixes", .serialized)
struct ShrunkMarkGuardTests {

    private static let looks: [LabelExtension.Look] = [.styled, .label]

    private static func editor(_ text: String, _ look: LabelExtension.Look = .styled,
                               readingWidth: CGFloat? = nil) -> LabelHarness {
        LabelHarness(text: text, raw: false,
                     config: LabelHarness.labelConfig([LabelExtension.shrinking(look)], readingWidth: readingWidth))
    }

    private static func replacing(_ text: String, _ range: NSRange, with replacement: String) -> String {
        (text as NSString).replacingCharacters(in: range, with: replacement)
    }

    // MARK: - Which spans are guarded

    @Test("only a styled span with a marker run is marked as shrunk marks; a label keeps its label marker")
    func markerKinds() {
        let text = "Alpha [@one; @two] beta."
        let span = (text as NSString).range(of: "[@one; @two]")
        let plainRuns: @Sendable (ExtensionSpanContext) -> [ExtensionContentRun] = { _ in
            [ExtensionContentRun(range: NSRange(location: 2, length: 3), attributes: [.kern: 1])]
        }
        let cases: [(String, LabelExtension, [ExtensionSpanMarker.Kind])] = [
            ("no runs", LabelExtension(look: .styled), []),
            ("runs without a marker", LabelExtension(look: .styled, runs: plainRuns), []),
            ("styled with marker runs", .shrinking(), [.shrunkMarks]),
            ("label with marker runs", .shrinking(.label), [.label]),
        ]
        for (name, ext, kinds) in cases {
            for caret in [-1, span.location + 3] {
                let styled = ExtensionContentRunsTests.style(text, extensions: [ext], caret: caret)
                let markers = styled.compactMap { range, attributes in
                    (attributes[.extensionCollapsible] as? ExtensionSpanMarker).map { (range, $0.kind) }
                }
                #expect(markers.map(\.1) == kinds && markers.allSatisfy { $0.0 == span },
                        "\(name), caret \(caret): markers \(markers)")
            }
        }
    }

    // MARK: - Keys next to a closed span

    private static func caretCase(_ layout: LabelLayout, caret: Int, _ selector: Selector,
                                  expected: String, caretAfter: Int) async {
        let checks = await LabelHarness.callout { () -> LabelChecks in
            var checks = LabelChecks()
            LabelTestEvents.resetEventState()
            let h = Self.editor(layout.text)
            defer { h.close() }
            h.place(caret: caret)
            let span = TestMarkedSpan(range: layout.spans[0], isHidden: false, shrunkMarks: true)
            checks.expect(h.markedSpans == [span] && h.isDrawnCollapsed(span), "precondition: \(h.markedSpans)")
            h.undoManager.removeAllActions()
            h.command(selector)
            checks.expect(h.textView.string == expected,
                          "the text is \(h.textView.string.debugDescription), expected \(expected.debugDescription)")
            checks.expect(h.textView.selectedRange() == NSRange(location: caretAfter, length: 0),
                          "the selection is \(h.textView.selectedRange()), expected a caret at \(caretAfter)")
            h.appKitUndo()
            checks.expect(h.textView.string == layout.text, "undo gave \(h.textView.string.debugDescription)")
            return checks
        }
        checks.verify(minimum: 4)
    }

    @Test("⌥⌦ from just before a closed span deletes only the space")
    func deleteWordForwardBeforeSpan() async {
        let layout = LabelLayout.e
        let space = layout.spans[0].location - 1
        await Self.caretCase(layout, caret: space, #selector(NSResponder.deleteWordForward(_:)),
                             expected: Self.replacing(layout.text, NSRange(location: space, length: 1), with: ""),
                             caretAfter: space)
    }

    @Test("⌥⌫ from after the space that follows a closed span deletes only that space")
    func deleteWordBackwardAfterSpan() async {
        let layout = LabelLayout.e
        let end = NSMaxRange(layout.spans[0])
        await Self.caretCase(layout, caret: end + 1, #selector(NSResponder.deleteWordBackward(_:)),
                             expected: Self.replacing(layout.text, NSRange(location: end, length: 1), with: ""),
                             caretAfter: end)
    }

    @Test("⌃T one after a closed span that ends its line swaps the whole span with the line break")
    func transposeSwapsWholeSpan() async {
        let layout = LabelLayout.f
        let span = layout.spans[0]
        let ns = layout.text as NSString
        let whole = NSRange(location: span.location, length: span.length + 1)
        let swapped = ns.substring(with: NSRange(location: NSMaxRange(span), length: 1)) + ns.substring(with: span)
        await Self.caretCase(layout, caret: NSMaxRange(span) + 1, #selector(NSResponder.transpose(_:)),
                             expected: Self.replacing(layout.text, whole, with: swapped), caretAfter: NSMaxRange(whole))
    }

    @Test("a ⇧ step into a closed span takes it whole; typing then replaces it whole")
    func shiftSelectionTakesSpanWhole() async {
        let layout = LabelLayout.e
        let span = layout.spans[0]
        let checks = await LabelHarness.callout { () -> LabelChecks in
            var checks = LabelChecks()
            LabelTestEvents.resetEventState()
            let h = Self.editor(layout.text)
            defer { h.close() }
            h.place(caret: span.location - 2)
            h.command(#selector(NSResponder.moveRightAndModifySelection(_:)))
            h.command(#selector(NSResponder.moveRightAndModifySelection(_:)))
            h.command(#selector(NSResponder.moveRightAndModifySelection(_:)))
            // Two characters up to the span's start, then the whole span in one step.
            let start = span.location - 2
            let expected = NSRange(location: start, length: NSMaxRange(span) - start)
            checks.expect(h.textView.selectedRange() == expected,
                          "the selection is \(h.textView.selectedRange()), expected \(expected)")
            h.type("x")
            checks.expect(h.textView.string == Self.replacing(layout.text, expected, with: "x"),
                          "typing gave \(h.textView.string.debugDescription)")
            return checks
        }
        checks.verify(minimum: 2)
    }

    @Test("Replace All changes the visible content of a closed span and leaves its marks")
    func replaceAllSparesMarks() async {
        let text = "one [@oneStudy2012; @oneReport] one."
        let names = (query: Notification.Name("shrunkQuery"), all: Notification.Name("shrunkReplaceAll"),
                     results: Notification.Name("shrunkResults"))
        let result = await LabelHarness.callout { () -> (text: String, marked: Int, skipped: [Int]) in
            var config = LabelHarness.labelConfig([LabelExtension.shrinking()])
            config.services.bus.findQuery = names.query
            config.services.bus.replaceAll = names.all
            config.services.bus.findResults = names.results
            let h = LabelHarness(text: text, raw: false, config: config)
            defer { h.close() }
            h.place(caret: 0)
            var skipped: [Int] = []
            let token = NotificationCenter.default.addObserver(forName: names.results, object: nil, queue: nil) { note in
                if let n = note.userInfo?["skipped"] as? Int { skipped.append(n) }
            }
            defer { NotificationCenter.default.removeObserver(token) }
            NotificationCenter.default.post(name: names.all, object: nil, userInfo: ["query": "one", "replacement": "two"])
            h.turn()
            let first = h.textView.string
            // "[@" is the span's open mark: a match that covers part of a closed
            // span's marks is left, and reported as skipped.
            NotificationCenter.default.post(name: names.all, object: nil, userInfo: ["query": "[@", "replacement": "("])
            h.turn()
            return (first + "|" + h.textView.string, h.markedSpans.count, skipped)
        }
        let replaced = "two [@twoStudy2012; @twoReport] two."
        #expect(result.text == replaced + "|" + replaced)
        #expect(result.marked == 1)
        #expect(result.skipped == [1])
    }

    // MARK: - The mouse

    /// The selection calls AppKit's tracking loop makes inside `mouseDown`, which
    /// sets the click count and the pressed span around it: the press, the drag
    /// steps while still selecting, then the release with the range from the press.
    private static func dragAndRelease(_ h: LabelHarness, press: Int, to: Int, pressSpan: NSRange?) -> [NSRange] {
        let tv = h.textView
        tv.labelTrackingClickCount = 1
        tv.labelTrackingPressSpan = pressSpan
        defer {
            tv.labelTrackingClickCount = 0
            tv.labelTrackingPressSpan = nil
        }
        tv.setSelectedRange(NSRange(location: press, length: 0), affinity: .downstream, stillSelecting: true)
        var shown: [NSRange] = []
        for hi in (to - 3)...to {
            tv.setSelectedRange(NSRange(location: press, length: hi - press), affinity: .downstream, stillSelecting: true)
            shown.append(tv.selectedRange())
        }
        tv.setSelectedRange(NSRange(location: press, length: to - press), affinity: .downstream, stillSelecting: false)
        return shown
    }

    @Test("a drag pressed inside a closed span keeps, after the release, what it showed", arguments: [true, false])
    func dragReleaseKeepsWhatTheDragShowed(label: Bool) async {
        let layout = LabelLayout.e
        let span = layout.spans[0]
        let checks = await LabelHarness.callout { () -> LabelChecks in
            var checks = LabelChecks()
            LabelTestEvents.resetEventState()
            let h = Self.editor(layout.text, label ? .label : .styled)
            defer { h.close() }
            h.place(caret: 2)
            let press = span.location + 5, to = NSMaxRange(span) + 4
            // Where the press lands: on the label, or on the key's character.
            let point: NSPoint?
            if label {
                point = h.drawnLabels().first.map { NSPoint(x: $0.rect.midX, y: $0.rect.midY) }
            } else if let here = h.glyphPosition(at: press), let next = h.glyphPosition(at: press + 1) {
                point = NSPoint(x: (here.x + next.x) / 2, y: here.baselineY - 3)
            } else {
                point = nil
            }
            let pressSpan = point.flatMap { h.textView.labelPressSpan(at: $0, clickCount: 1) }
            checks.expect(pressSpan == span, "the press recorded \(String(describing: pressSpan)), expected \(span)")
            checks.expect(point.flatMap { h.textView.labelPressSpan(at: $0, clickCount: 2) } == nil,
                          "a double click recorded a press span")
            let shown = Self.dragAndRelease(h, press: press, to: to, pressSpan: pressSpan)
            h.turn()
            let expected = NSRange(location: NSMaxRange(span), length: to - NSMaxRange(span))
            checks.expect(shown.allSatisfy { $0.location == NSMaxRange(span) }, "the drag showed \(shown)")
            checks.expect(h.textView.selectedRange() == expected,
                          "the release set \(h.textView.selectedRange()), expected \(expected)")
            h.type("3")
            checks.expect(h.textView.string == Self.replacing(layout.text, expected, with: "3"),
                          "typing gave \(h.textView.string.debugDescription)")
            return checks
        }
        checks.verify(minimum: 5)
    }

    @Test("with no extension the same press, drag and release keep AppKit's range")
    func dragReleaseWithoutExtensionUnchanged() async {
        let layout = LabelLayout.e
        let press = layout.spans[0].location + 5, to = NSMaxRange(layout.spans[0]) + 4
        let result = await LabelHarness.callout { () -> NSRange in
            LabelTestEvents.resetEventState()
            let h = LabelHarness.control(layout.text)
            defer { h.close() }
            h.place(caret: 2)
            _ = Self.dragAndRelease(h, press: press, to: to, pressSpan: nil)
            h.turn()
            return h.textView.selectedRange()
        }
        #expect(result == NSRange(location: press, length: to - press))
    }

    @Test("a double-click on the visible content of a closed span selects the word, as with no extension")
    func doubleClickSelectsWord() async {
        let layout = LabelLayout.e
        let index = layout.spans[0].location + 6
        let result = await LabelHarness.callout { () -> (editor: NSRange, control: NSRange) in
            LabelTestEvents.resetEventState()
            let h = Self.editor(layout.text)
            let c = LabelHarness.control(layout.text)
            defer { h.close(); c.close() }
            var selections: [NSRange] = []
            for editor in [h, c] {
                editor.place(caret: 0)
                if let here = editor.glyphPosition(at: index), let next = editor.glyphPosition(at: index + 1) {
                    editor.emulateClick(at: NSPoint(x: (here.x + next.x) / 2, y: here.baselineY - 3), clickCount: 2)
                }
                selections.append(editor.textView.selectedRange())
            }
            return (selections[0], selections[1])
        }
        #expect(result.control.length > 0 && NSLocationInRange(index, result.control), "control \(result.control)")
        #expect(result.editor == result.control)
    }

    // MARK: - Line-edge moves after a ⇧ step

    /// Two lines of plain words, then the span further down the same paragraph,
    /// so the first lines wrap the same with and without the extension.
    private static var wrappingText: String {
        let words = "Alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu nu xi omicron pi rho sigma tau upsilon phi chi psi omega"
        return "\(words) \(words) \(words) [@one; @two] and words after it to close the paragraph.\n\nNext."
    }

    @Test("after ⇧← to a soft wrap, ⌘→, ⇧⌘→ and ⌘← use the line the selection is drawn on", arguments: [true, false])
    func lineEdgeAfterShiftLeftToSoftWrap(label: Bool) async {
        let text = Self.wrappingText
        let checks = await LabelHarness.callout { () -> LabelChecks in
            var checks = LabelChecks()
            LabelTestEvents.resetEventState()
            let h = Self.editor(text, label ? .label : .styled)
            defer { h.close() }
            let starts = h.lineStarts(inParagraphAt: 0)
            checks.expect(starts.count >= 4, "precondition: the paragraph has \(starts.count) lines")
            guard starts.count >= 4 else { return checks }
            let line = NSRange(location: starts[1], length: starts[2] - starts[1])
            let start = NSRange(location: line.location, length: 9)
            let cases: [(String, Selector, NSRange)] = [
                ("⌘→", #selector(NSResponder.moveToRightEndOfLine(_:)), NSRange(location: NSMaxRange(line), length: 0)),
                ("⇧⌘→", #selector(NSResponder.moveToRightEndOfLineAndModifySelection(_:)), line),
                ("⌘←", #selector(NSResponder.moveToLeftEndOfLine(_:)), NSRange(location: line.location, length: 0)),
            ]
            for (name, selector, expected) in cases {
                h.apply(.init(range: start, anchoredRight: true))
                checks.expect(h.textView.selectedRange() == start, "precondition: the start is \(h.textView.selectedRange())")
                h.command(selector)
                checks.expect(h.textView.selectedRange() == expected,
                              "\(name) from \(start) gave \(h.textView.selectedRange()), expected \(expected)")
            }
            return checks
        }
        checks.verify(minimum: 7)
    }

    @Test("⌘← to a line start, ⇧↓ onto a soft wrap, then ⌘→ or ⇧⌘→ act as with no extension", arguments: [true, false])
    func lineEndAfterShiftDown(label: Bool) async {
        let text = Self.wrappingText
        let checks = await LabelHarness.callout { () -> LabelChecks in
            var checks = LabelChecks()
            LabelTestEvents.resetEventState()
            let h = Self.editor(text, label ? .label : .styled)
            let c = LabelHarness.control(text)
            defer { h.close(); c.close() }
            for last in [#selector(NSResponder.moveToRightEndOfLine(_:)),
                         #selector(NSResponder.moveToRightEndOfLineAndModifySelection(_:))] {
                for editor in [h, c] {
                    editor.place(caret: 10)
                }
                for selector in [#selector(NSResponder.moveToLeftEndOfLine(_:)),
                                 #selector(NSResponder.moveDownAndModifySelection(_:)), last] {
                    c.command(selector)
                    h.command(selector)
                    checks.expect(h.textView.selectedRange() == c.textView.selectedRange(),
                                  "\(NSStringFromSelector(selector)): \(h.textView.selectedRange()), control \(c.textView.selectedRange())")
                }
            }
            return checks
        }
        checks.verify(minimum: 6)
    }
}
