//
//  LabelRulesTests.swift
//  MarkdownEngineTests
//
//  The two label rules against their own statement in the test support
//  (`specClamp`, `specIsCollapsed`) and a plain control editor: selection
//  reversals, selections set in code, mouse gestures, extending after a refused
//  edit or a cancelled composition, and the selection after undo and redo.
//  (`LabelKeySweepTests` sends every key command.) Rule 1: no end of a selection
//  rests strictly inside a collapsed span. Rule 2: no edit changes part of one.
//
//  Mouse gestures are emulated through the calls AppKit's own click makes (the
//  hit test, the word or paragraph range, the still-selecting set, then the
//  release), never with real events: posting or dequeuing NSEvents in the test
//  host stops the run loop the async test main runs on, and the test process
//  exits mid-run (see `LabelTestEvents`).
//

import AppKit
import Testing
@testable import MarkdownEngine

@MainActor
@Suite("Label rules sweep", .serialized)
struct LabelRulesTests {

    static let a = LabelLayout.a          // L = [11, 17)
    static let span = LabelLayout.a.spans[0]

    private static let extendRight = #selector(NSResponder.moveRightAndModifySelection(_:))
    private static let extendLeft = #selector(NSResponder.moveLeftAndModifySelection(_:))

    @Test("⇧→ takes a collapsed label whole, ⇧← gives it back whole; from the right ⇧← walks into it")
    func reversals() async {
        let checks = await LabelHarness.callout { () -> LabelChecks in
            var checks = LabelChecks()
            let h = LabelHarness(text: Self.a.text, raw: false, config: LabelHarness.labelConfig([LabelExtension()]))
            defer { h.close() }
            LabelTestEvents.resetEventState()
            @MainActor func press(_ selector: Selector, expect expected: NSRange, _ name: String) {
                let before = h.textView.selectedRange()
                h.command(selector)
                let now = h.textView.selectedRange()
                checks.expect(now != before, "\(name) did not change the selection (\(before))")
                checks.expect(now == expected, "\(name) from \(before) gave \(now), expected \(expected)")
                h.checkRule1(&checks, name)
            }
            func r(_ lo: Int, _ hi: Int) -> NSRange { NSRange(location: lo, length: hi - lo) }

            // Anchored left at 10: the end moves.
            h.place(caret: 10)
            press(Self.extendRight, expect: r(10, 11), "⇧→")
            press(Self.extendRight, expect: r(10, 17), "⇧→")
            press(Self.extendRight, expect: r(10, 18), "⇧→")
            press(Self.extendLeft, expect: r(10, 17), "⇧←")
            press(Self.extendLeft, expect: r(10, 11), "⇧←")
            press(Self.extendLeft, expect: r(10, 10), "⇧←")

            // Anchored right at 18: the start moves, and a start inside the span opens it.
            h.place(caret: 18)
            for start in stride(from: 17, through: 10, by: -1) {
                press(Self.extendLeft, expect: r(start, 18), "⇧←")
                h.turn()
                let shouldBeOpen = start >= Self.span.location
                checks.expect(h.specCollapsedSpans.isEmpty == shouldBeOpen,
                              "with the selection \(r(start, 18)) the span should be \(shouldBeOpen ? "open" : "collapsed")")
                h.checkDrawnMatchesRule(&checks, "⇧← to \(start)")
            }
            // The reversal: ⇧→ moves the start back into the span.
            press(Self.extendRight, expect: r(11, 18), "⇧→ (reversal)")
            return checks
        }
        checks.verify(minimum: 40)
    }

    @Test("a selection set in code is clamped like any other")
    func selectionSetInCode() async {
        let checks = await LabelHarness.callout { () -> LabelChecks in
            var checks = LabelChecks()
            let h = LabelHarness(text: Self.a.text, raw: false, config: LabelHarness.labelConfig([LabelExtension()]))
            defer { h.close() }
            LabelTestEvents.resetEventState()
            let text = Self.a.text as NSString
            let lo = Self.span.location - 2, hi = NSMaxRange(Self.span) + 2
            var clamped = 0
            for start in lo...hi {
                for end in start...hi {
                    h.place(caret: 0)
                    let old = h.textView.selectedRange()
                    checks.expect(h.specCollapsedSpans == [Self.span] && h.isDrawnCollapsed(TestMarkedSpan(range: Self.span, isHidden: false)),
                                  "precondition: before setting [\(start),\(end)] the span is not collapsed (selection \(old))")
                    let proposed = NSRange(location: start, length: end - start)
                    h.textView.setSelectedRange(proposed)
                    let expected = specClamp(proposed, from: old, spans: [Self.span], text: text)
                    if expected != proposed { clamped += 1 }
                    checks.expect(h.textView.selectedRange() == expected,
                                  "set \(proposed): selection \(h.textView.selectedRange()), expected \(expected)")
                    h.turn()
                    h.checkRule1(&checks, "set \(proposed)")
                    h.checkDrawnMatchesRule(&checks, "set \(proposed)")
                }
            }
            // Rule 1 changes a start of 9 or 10 with an end of 12 to 16: ten ranges.
            checks.expect(clamped == 10, "the spec clamps \(clamped) of the proposed ranges, expected 10")
            return checks
        }
        checks.verify(minimum: 200)
    }

    @Test("after a refused edit, ⇧→ into a label still clamps")
    func refusedEditThenExtend() async {
        let checks = await LabelHarness.callout { () -> LabelChecks in
            var checks = LabelChecks()
            let h = LabelHarness(text: Self.a.text, raw: false, config: LabelHarness.labelConfig([LabelExtension()]))
            defer { h.close() }
            LabelTestEvents.resetEventState()
            let text = Self.a.text as NSString
            let drawn = TestMarkedSpan(range: Self.span, isHidden: false)
            h.place(caret: 10)
            checks.expect(h.specCollapsedSpans == [Self.span] && h.isDrawnCollapsed(drawn),
                          "precondition: with the caret at 10 the span is not collapsed")
            // "a [@" (9..<13) replaced: a partial overlap, refused.
            h.textView.insertText("Z", replacementRange: NSRange(location: 9, length: 4))
            checks.expect(h.textView.string == Self.a.text, "the refused edit changed the text: \(h.textView.string.debugDescription)")
            checks.expect(h.textView.selectedRange() == NSRange(location: 10, length: 0),
                          "the refused edit moved the caret from 10 to \(h.textView.selectedRange())")
            checks.expect(h.specCollapsedSpans == [Self.span] && h.isDrawnCollapsed(drawn),
                          "precondition: after the refused edit the span is not collapsed")
            // ⇧→ twice, each expected selection the spec's clamp of one character more:
            // [10,11], then [10,12] clamped to the span's end, [10,17].
            for n in 1...2 {
                let before = h.textView.selectedRange()
                let proposed = NSRange(location: before.location, length: before.length + 1)
                let expected = specClamp(proposed, from: before, spans: [Self.span], text: text)
                h.command(Self.extendRight)
                checks.expect(h.textView.selectedRange() == expected,
                              "⇧→ \(n) after the refused edit from \(before) gave \(h.textView.selectedRange()), expected \(expected)")
                h.checkRule1(&checks, "⇧→ \(n) after the refused edit")
            }
            checks.expect(h.textView.selectedRange() == NSRange(location: 10, length: 7),
                          "after two ⇧→ the selection is \(h.textView.selectedRange()), expected the label taken whole, [10,17]")
            return checks
        }
        checks.verify(minimum: 9)
    }

    @Test("after a cancelled composition, ⇧→ into a label still clamps")
    func cancelledCompositionThenExtend() async {
        let checks = await LabelHarness.callout { () -> LabelChecks in
            var checks = LabelChecks()
            let h = LabelHarness(text: Self.a.text, raw: false, config: LabelHarness.labelConfig([LabelExtension()]))
            defer { h.close() }
            LabelTestEvents.resetEventState()
            h.place(caret: 10)
            let notFound = NSRange(location: NSNotFound, length: 0)
            h.textView.setMarkedText("n", selectedRange: NSRange(location: 1, length: 0), replacementRange: notFound)
            h.textView.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: notFound)
            h.textView.unmarkText()
            checks.expect(h.textView.string == Self.a.text, "the cancelled composition left \(h.textView.string.debugDescription)")
            checks.expect(h.textView.selectedRange() == NSRange(location: 10, length: 0),
                          "caret after the cancelled composition is \(h.textView.selectedRange())")
            h.command(Self.extendRight)
            checks.expect(h.textView.selectedRange() == NSRange(location: 10, length: 1), "⇧→ gave \(h.textView.selectedRange())")
            h.command(Self.extendRight)
            checks.expect(h.textView.selectedRange() == NSRange(location: 10, length: 7),
                          "⇧→ into the label gave \(h.textView.selectedRange()), expected [10,17]")
            h.checkRule1(&checks, "⇧→ into the label after the cancelled composition")
            return checks
        }
        checks.verify(minimum: 5)
    }

    @Test("the selection after ⌘Z and ⌘⇧Z is the control editor's, passed through the clamp")
    func undoSelectionMatchesControl() async {
        let checks = await LabelHarness.callout { () -> LabelChecks in
            var checks = LabelChecks()
            let text = Self.a.text as NSString
            let control = LabelHarness.control(Self.a.text)
            defer { control.close() }
            let h = LabelHarness(text: Self.a.text, raw: false, config: LabelHarness.labelConfig([LabelExtension()]))
            defer { h.close() }
            LabelTestEvents.resetEventState()
            // The edit, with the span open (caret inside): delete to the line start.
            for editor in [control, h] {
                editor.place(caret: 14)
                editor.command(#selector(NSResponder.deleteToBeginningOfLine(_:)))
                editor.place(caret: (editor.textView.string as NSString).length)   // away: the span (if any) collapses
            }
            checks.expect(h.textView.string == control.textView.string,
                          "the edit differs: \(h.textView.string.debugDescription) vs \(control.textView.string.debugDescription)")
            @MainActor func compare(_ name: String) {
                let controlSelection = control.textView.selectedRange()
                let expected = specClamp(controlSelection, from: controlSelection, spans: [Self.span], text: text)
                checks.expect(h.textView.selectedRange() == expected,
                              "\(name): selection \(h.textView.selectedRange()), control \(controlSelection), expected \(expected)")
                h.checkRule1(&checks, name)
            }
            // ⌘Z: checked once the undo has finished, before and after the did-change the harness posts.
            control.textView.undo(nil)
            h.textView.undo(nil)
            checks.expect(h.textView.string == Self.a.text, "⌘Z gave \(h.textView.string.debugDescription)")
            compare("⌘Z, before did-change")
            control.coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: control.textView))
            h.coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: h.textView))
            compare("⌘Z")
            // ⌘⇧Z
            control.appKitRedo()
            h.appKitRedo()
            checks.expect(h.textView.string == control.textView.string, "⌘⇧Z gave \(h.textView.string.debugDescription)")
            compare("⌘⇧Z")
            // ⌘Z again
            control.appKitUndo()
            h.appKitUndo()
            checks.expect(h.textView.string == Self.a.text, "second ⌘Z gave \(h.textView.string.debugDescription)")
            compare("second ⌘Z")
            return checks
        }
        checks.verify(minimum: 8)
    }

    /// The undo and redo clamp. ⌘Z or ⌘⇧Z that puts a
    /// span's close mark back splits one open span in two. A selection after
    /// the edit point is kept by AppKit and shifted with the text (one touching
    /// it becomes a caret), so it now starts between the two halves and ends
    /// strictly inside the second, which is collapsed for it. The will-change
    /// clamp is suspended while undoing and the test host posts no did-change
    /// after an AppKit undo, so only the clamp run on the undo manager's
    /// did-undo and did-redo can put the end at that half's edge.
    @Test("⌘Z and ⌘⇧Z that split an open span leave no selection end inside the collapsed half")
    func undoSplittingSpanIsClamped() async {
        let checks = await LabelHarness.callout { () -> LabelChecks in
            var checks = LabelChecks()
            let split = "Alpha [@a] x [@bee] gamma delta.\n\nNext."     // [6,10) and [13,19)
            let joined = "Alpha [@a x [@bee] gamma delta.\n\nNext."     // one span, [6,18)
            let splitSpans = [NSRange(location: 6, length: 4), NSRange(location: 13, length: 6)]
            let joinedSpan = NSRange(location: 6, length: 12)
            // "x [@b", after the edit point (9) and inside the joined span: open, so it stands.
            let selection = NSRange(location: 10, length: 5)

            /// Both editors at `start`, the joined text, `selection` placed.
            @MainActor func placeSelection(_ editors: [LabelHarness], _ name: String) {
                for editor in editors {
                    editor.place(selection)
                    checks.expect(editor.textView.selectedRange() == selection,
                                  "\(name): placing \(selection) in the joined text gave \(editor.textView.selectedRange())")
                }
            }
            /// After AppKit's undo or redo, before and after the did-change the
            /// app's text view posts: the control's selection through the
            /// spec's clamp, and rule 1.
            @MainActor func compare(_ control: LabelHarness, _ h: LabelHarness, _ name: String) {
                checks.expect(h.textView.string == split, "\(name) gave \(h.textView.string.debugDescription)")
                let controlSelection = control.textView.selectedRange()
                let expected = specClamp(controlSelection, from: controlSelection, spans: splitSpans,
                                         text: split as NSString)
                // Precondition: AppKit's own selection ends inside the second half, so there is a clamp to make.
                checks.expect(expected != controlSelection,
                              "precondition (\(name)): the control's selection \(controlSelection) needs no clamp")
                checks.expect(h.textView.selectedRange() == expected,
                              "\(name), before did-change: selection \(h.textView.selectedRange()), control \(controlSelection), expected \(expected)")
                h.checkRule1(&checks, "\(name), before did-change")
                for editor in [control, h] {
                    editor.coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: editor.textView))
                    editor.turn()
                }
                checks.expect(h.markedSpans.map(\.range) == splitSpans,
                              "\(name): after the restyle the spans are \(h.markedSpans), expected \(splitSpans)")
                checks.expect(h.textView.selectedRange() == expected,
                              "\(name), after did-change: selection \(h.textView.selectedRange()), expected \(expected)")
                h.checkRule1(&checks, "\(name), after did-change")
                h.checkDrawnMatchesRule(&checks, "\(name), after did-change")
            }

            // ⌘Z: ⌫ at 10 (the first span open there) deletes its close mark; ⌘Z puts it back.
            do {
                let control = LabelHarness.control(split)
                defer { control.close() }
                let h = LabelHarness(text: split, raw: false, config: LabelHarness.labelConfig([LabelExtension()]))
                defer { h.close() }
                LabelTestEvents.resetEventState()
                checks.expect(h.markedSpans.map(\.range) == splitSpans, "precondition: the spans are \(h.markedSpans)")
                for editor in [control, h] {
                    editor.place(caret: 10)
                    editor.command(#selector(NSResponder.deleteBackward(_:)))
                    editor.turn()
                    checks.expect(editor.textView.string == joined, "⌫ at 10 gave \(editor.textView.string.debugDescription)")
                }
                checks.expect(h.markedSpans.map(\.range) == [joinedSpan],
                              "precondition: the joined text is one span, got \(h.markedSpans)")
                placeSelection([control, h], "⌘Z")
                control.textView.undo(nil)
                h.textView.undo(nil)
                compare(control, h, "⌘Z")
            }

            // ⌘⇧Z: "]" typed at 9 splits the span; ⌘Z joins it; ⌘⇧Z splits it again.
            do {
                let control = LabelHarness.control(joined)
                defer { control.close() }
                let h = LabelHarness(text: joined, raw: false, config: LabelHarness.labelConfig([LabelExtension()]))
                defer { h.close() }
                LabelTestEvents.resetEventState()
                checks.expect(h.markedSpans.map(\.range) == [joinedSpan], "precondition: the span is \(h.markedSpans)")
                for editor in [control, h] {
                    editor.place(caret: 9)
                    editor.type("]")
                    editor.turn()
                    checks.expect(editor.textView.string == split, "typing ] at 9 gave \(editor.textView.string.debugDescription)")
                    editor.appKitUndo()
                    editor.turn()
                    checks.expect(editor.textView.string == joined, "⌘Z of the ] gave \(editor.textView.string.debugDescription)")
                }
                placeSelection([control, h], "⌘⇧Z")
                control.textView.redo(nil)
                h.textView.redo(nil)
                compare(control, h, "⌘⇧Z")
            }
            return checks
        }
        checks.verify(minimum: 30)
    }

    // MARK: - Mouse

    @MainActor
    @Suite("mouse gestures", .serialized)
    struct mouseGestures {

        @Test("while dragging, a label acts as one unit; release opens it by the edge rule")
        func dragStillSelecting() async {
            let checks = await LabelHarness.callout { () -> LabelChecks in
                var checks = LabelChecks()
                let h = LabelHarness(text: LabelLayout.a.text, raw: false, config: LabelHarness.labelConfig([LabelExtension()]))
                defer { h.close() }
                LabelTestEvents.resetEventState()
                let tv = h.textView
                @MainActor func drag(_ lo: Int, _ hi: Int, expect expected: NSRange, _ name: String) {
                    tv.setSelectedRange(NSRange(location: lo, length: hi - lo), affinity: .downstream, stillSelecting: true)
                    checks.expect(tv.selectedRange() == expected, "\(name): dragging to [\(lo),\(hi)] gave \(tv.selectedRange()), expected \(expected)")
                    h.checkRule1(&checks, name)
                }
                // Rightward from 5: the end over the label goes to its far edge, then back to its near edge.
                h.place(caret: 5)
                drag(5, 14, expect: NSRange(location: 5, length: 12), "rightward over the label")
                drag(5, 13, expect: NSRange(location: 5, length: 6), "back over the label")
                tv.setSelectedRange(tv.selectedRange(), affinity: .downstream, stillSelecting: false)
                h.turn()
                // Leftward from 20: the start over the drawn label goes to its near edge.
                h.place(caret: 20)
                checks.expect(h.labelRuns.contains { NSLocationInRange($0.anchor.location, LabelLayout.a.spans[0]) },
                              "precondition: the label is drawn")
                drag(14, 20, expect: NSRange(location: 11, length: 9), "leftward over the label")
                // Release: the start at the span's edge opens it.
                LabelTestEvents.resetEventState()
                tv.setSelectedRange(tv.selectedRange(), affinity: .downstream, stillSelecting: false)
                h.turn()
                checks.expect(tv.selectedRange() == NSRange(location: 11, length: 9), "release changed the selection to \(tv.selectedRange())")
                h.checkDrawnMatchesRule(&checks, "after release")
                checks.expect(h.specCollapsedSpans.isEmpty, "the span should be open after release")
                return checks
            }
            checks.verify(minimum: 10)
        }

        @Test("a click anywhere on a drawn label puts the caret in its span and opens it")
        func clickOnLabelOpens() async {
            let checks = await LabelHarness.callout { () -> LabelChecks in
                var checks = LabelChecks()
                for layout in LabelLayout.all {
                    let h = LabelHarness(text: layout.text, raw: false, config: LabelHarness.labelConfig([LabelExtension()]))
                    defer { h.close() }
                    LabelTestEvents.resetEventState()
                    // A caret outside every span.
                    let away = (0...(layout.text as NSString).length).first { c in
                        layout.spans.allSatisfy { c < $0.location || c > NSMaxRange($0) }
                    } ?? 0
                    h.place(caret: away)
                    let labels = h.drawnLabels()
                    checks.expect(labels.count == layout.spans.count, "layout \(layout.name): \(labels.count) labels drawn")
                    for (index, label) in labels.enumerated() {
                        guard let span = layout.spans.first(where: { NSLocationInRange(label.anchor.location, $0) }) else { continue }
                        let xs = [label.rect.minX + 1, label.rect.midX, label.rect.maxX - 1]
                        for x in xs {
                            h.place(caret: away)
                            let current = h.drawnLabels()
                            let rect = index < current.count ? current[index].rect : label.rect
                            let point = NSPoint(x: x - label.rect.minX + rect.minX, y: rect.midY)
                            h.emulateClick(at: point)
                            h.turn()
                            let selection = h.textView.selectedRange()
                            checks.expect(selection.length == 0 && selection.location >= span.location
                                          && selection.location <= NSMaxRange(span),
                                          "layout \(layout.name): click at x \(point.x) on label \(label.run.text) gave \(selection), expected a caret in [\(span.location),\(NSMaxRange(span))]")
                            h.checkDrawnMatchesRule(&checks, "layout \(layout.name) click at \(point.x)")
                        }
                    }
                }
                return checks
            }
            checks.verify(minimum: 20)
        }

        /// A label inside link text: AppKit's click on it navigates the link, and
        /// `mouseDown` then puts the pre-click selection back. The click's last
        /// step must leave that selection alone, not open the label.
        @Test("a click on a label whose link navigated leaves the selection as it was before the click")
        func linkNavigatedClickKeepsSelection() async {
            let checks = await LabelHarness.callout { () -> LabelChecks in
                var checks = LabelChecks()
                let layout = LabelLayout.a
                let span = layout.spans[0]
                let h = LabelHarness(text: layout.text, raw: false, config: LabelHarness.labelConfig([LabelExtension()]))
                defer { h.close() }
                LabelTestEvents.resetEventState()
                let before = NSRange(location: 0, length: 0)
                h.place(before)
                guard let label = h.drawnLabels().first(where: { NSLocationInRange($0.anchor.location, span) }) else {
                    checks.expect(false, "precondition: the label is not drawn")
                    return checks
                }
                let target = h.textView.labelClickTarget(at: NSPoint(x: label.rect.midX, y: label.rect.midY))
                checks.expect(target?.span == span, "precondition: the click target is \(String(describing: target?.span)), expected \(span)")
                h.textView.finishLabelClick(target: target, travel: 0, modifiers: [], clickCount: 1, linkNavigated: true)
                h.turn()
                checks.expect(h.textView.selectedRange() == before,
                              "after a click whose link navigated the selection is \(h.textView.selectedRange()), expected \(before)")
                checks.expect(h.specCollapsedSpans == [span], "the label opened after a click whose link navigated")
                return checks
            }
            checks.verify(minimum: 3)
        }

        enum Kind: String, CaseIterable, Sendable { case doubleClick, tripleClick, shiftClick }

        @Test("double-, triple- and shift-clicks at every start keep both rules", arguments: Kind.allCases)
        func clicksAtEveryStart(_ kind: Kind) async {
            let checks = await LabelHarness.callout { () -> LabelChecks in
                var checks = LabelChecks()
                var cases = 0
                for layout in LabelLayout.all {
                    let h = LabelHarness(text: layout.text, raw: false, config: LabelHarness.labelConfig([LabelExtension()]))
                    defer { h.close() }
                    LabelTestEvents.resetEventState()
                    for start in layout.starts {
                        h.apply(start)
                        h.checkRule1(&checks, "layout \(layout.name): making start \(start)")
                        // Where to click: the centre of every label drawn now, else the first span's first character.
                        var points = h.drawnLabels().map { NSPoint(x: $0.rect.midX, y: $0.rect.midY) }
                        if points.isEmpty, let glyph = h.glyphPosition(at: layout.spans[0].location) {
                            points = [NSPoint(x: glyph.x + 1, y: glyph.baselineY - 4)]
                        }
                        for point in points {
                            h.apply(start)
                            let name = "layout \(layout.name) \(kind.rawValue) at \(Int(point.x)) from \(start)"
                            switch kind {
                            case .doubleClick: h.emulateClick(at: point, clickCount: 2)
                            case .tripleClick: h.emulateClick(at: point, clickCount: 3)
                            case .shiftClick: h.emulateClick(at: point, extending: true)
                            }
                            cases += 1
                            checks.expect(h.textView.string == layout.text, "\(name): the text changed")
                            h.checkRule1(&checks, name)
                            h.turn()
                            h.checkRule1(&checks, "\(name), after a turn")
                            h.checkDrawnMatchesRule(&checks, name)
                        }
                    }
                }
                checks.expect(cases >= 49, "only \(cases) gestures ran")
                return checks
            }
            checks.verify(minimum: 200)
        }
    }
}
