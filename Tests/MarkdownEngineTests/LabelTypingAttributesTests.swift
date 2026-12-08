//
//  LabelTypingAttributesTests.swift
//  MarkdownEngineTests
//
//  Text that lands right after a collapsed label (at the span's end) comes out
//  in the body font, not the label's hidden 0.1-point font.
//
//  * `insertAtSpanEnd`: typing where a person types after a label. The span
//    starts collapsed; the caret reaches the end the way a person moves it (→
//    from before the label through it, or ← from just after it), or is set
//    there in code; the span is then open; "x" is typed at the caret. After the
//    caret leaves the end the label collapses again with "x" in the body font
//    beside it.
//  * `substituteInsideSpanGoesToEnd`: an insertion strictly inside a collapsed
//    span (an input method's or autocorrect's, never the caret's) is made at
//    the nearer edge instead; nearer the end, it lands at the end.
//  * `insertAtCollapsedSpanEnd`: insertions at the end by a path other than the
//    caret (a replacement range, an input method's marked text) while the span
//    stays collapsed.
//

import AppKit
import Testing
@testable import MarkdownEngine

@MainActor
@Suite("Extension typing attributes", .serialized)
struct LabelTypingAttributesTests {

    /// Layout (a): L = [11, 17); "x" goes in at 17.
    static let text = "Alpha beta [@one] gamma delta.\n\nNext."
    static let span = NSRange(location: 11, length: 6)
    static let at = 17
    static let expected = "Alpha beta [@one]x gamma delta.\n\nNext."

    /// Whether the character at `index` has the font of the body text at 0
    /// ("Alpha"), with a description for the failure message.
    private static func bodyFont(_ h: LabelHarness, at index: Int) -> (ok: Bool, seen: String) {
        let body = h.storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        let font = h.storage.attribute(.font, at: index, effectiveRange: nil) as? NSFont
        let ok = body != nil && font?.fontName == body?.fontName && abs((font?.pointSize ?? 0) - (body?.pointSize ?? -1)) < 0.01
        return (ok, "\(font?.fontName ?? "no font") \(font?.pointSize ?? 0) pt, body \(body?.fontName ?? "?") \(body?.pointSize ?? 0) pt")
    }

    /// The span collapsed by the edge rule and drawn collapsed, with the hidden
    /// font on the character before the end.
    private static func expectCollapsed(_ h: LabelHarness, _ checks: inout LabelChecks, _ context: String) {
        let hidden = h.coordinator.configuration.markers.hiddenMarkerFontSize
        checks.expect(h.specCollapsedSpans == [Self.span] && h.isDrawnCollapsed(TestMarkedSpan(range: Self.span, isHidden: false))
                      && h.bodyFontSize(at: Self.at - 1) <= hidden + 0.001,
                      "\(context): the span is not collapsed (selection \(h.textView.selectedRange()), size before the end \(h.bodyFontSize(at: Self.at - 1)))")
    }

    // MARK: - Typing at the caret

    enum Approach: String, CaseIterable, Sendable { case rightArrowThroughLabel, leftArrowFromAfter, setInCode }

    @Test("typing at the end of a label the caret reached as a person moves it comes out in the body font",
          arguments: Approach.allCases)
    func insertAtSpanEnd(_ approach: Approach) async {
        let checks = await LabelHarness.callout { () -> LabelChecks in
            var checks = LabelChecks()
            let h = LabelHarness(text: Self.text, raw: false, config: LabelHarness.labelConfig([LabelExtension()]))
            defer { h.close() }
            LabelTestEvents.resetEventState()
            let start: Int
            switch approach {
            case .rightArrowThroughLabel: start = Self.span.location - 1
            case .leftArrowFromAfter: start = Self.at + 1
            case .setInCode: start = 0
            }
            h.place(caret: start)
            Self.expectCollapsed(h, &checks, "\(approach): precondition, caret at \(start)")

            switch approach {
            case .rightArrowThroughLabel:
                // → one character at a time: into the span (which opens it), through it, to its end.
                var presses = 0
                while h.textView.selectedRange().location < Self.at, presses < 20 {
                    h.command(#selector(NSResponder.moveRight(_:)))
                    h.turn()
                    presses += 1
                }
            case .leftArrowFromAfter:
                h.command(#selector(NSResponder.moveLeft(_:)))
                h.turn()
            case .setInCode:
                h.textView.setSelectedRange(NSRange(location: Self.at, length: 0))
                h.turn()
            }
            checks.expect(h.textView.selectedRange() == NSRange(location: Self.at, length: 0),
                          "\(approach): the caret is at \(h.textView.selectedRange()), expected the label's end \(Self.at)")
            checks.expect(h.specCollapsedSpans.isEmpty && !h.isDrawnCollapsed(TestMarkedSpan(range: Self.span, isHidden: false)),
                          "\(approach): with the caret at the label's end the span is not open")

            h.textView.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
            checks.expect(h.textView.string == Self.expected, "\(approach): typing gave \(h.textView.string.debugDescription)")
            checks.expect(h.textView.selectedRange() == NSRange(location: Self.at + 1, length: 0),
                          "\(approach): the caret after typing is \(h.textView.selectedRange()), expected \(Self.at + 1)")
            let atOnce = Self.bodyFont(h, at: Self.at)
            checks.expect(atOnce.ok, "\(approach): the typed character, at once: \(atOnce.seen)")
            h.turn()
            let afterTurn = Self.bodyFont(h, at: Self.at)
            checks.expect(afterTurn.ok, "\(approach): the typed character, after a turn: \(afterTurn.seen)")
            // The caret is one past the label's end now: the label collapses again, "x" beside it.
            Self.expectCollapsed(h, &checks, "\(approach): after typing, caret at \(Self.at + 1)")
            return checks
        }
        checks.verify(minimum: 8)
    }

    // MARK: - The substitute edit

    @Test("an insertion strictly inside a collapsed label, nearer its end, is made at its end in the body font")
    func substituteInsideSpanGoesToEnd() async {
        let checks = await LabelHarness.callout { () -> LabelChecks in
            var checks = LabelChecks()
            let h = LabelHarness(text: Self.text, raw: false, config: LabelHarness.labelConfig([LabelExtension()]))
            defer { h.close() }
            LabelTestEvents.resetEventState()
            h.place(caret: 0)
            Self.expectCollapsed(h, &checks, "precondition, caret at 0")
            // 15 is 4 from the span's start and 2 from its end: the nearer edge is the end, 17.
            h.textView.insertText("x", replacementRange: NSRange(location: 15, length: 0))
            checks.expect(h.textView.string == Self.expected,
                          "the insertion at 15 gave \(h.textView.string.debugDescription), expected \"x\" at the end \(Self.at)")
            checks.expect(h.textView.selectedRange() == NSRange(location: Self.at + 1, length: 0),
                          "the caret after the substitute edit is \(h.textView.selectedRange()), expected \(Self.at + 1)")
            let atOnce = Self.bodyFont(h, at: Self.at)
            checks.expect(atOnce.ok, "the substituted character, at once: \(atOnce.seen)")
            h.turn()
            let afterTurn = Self.bodyFont(h, at: Self.at)
            checks.expect(afterTurn.ok, "the substituted character, after a turn: \(afterTurn.seen)")
            Self.expectCollapsed(h, &checks, "after the substitute edit, caret at \(Self.at + 1)")
            return checks
        }
        checks.verify(minimum: 6)
    }

    // MARK: - Other paths

    enum Path: String, CaseIterable, Sendable { case insertTextWithRange, markedText }

    @Test("text inserted at the end by a path other than the caret, while the label stays collapsed, has the body font",
          arguments: Path.allCases)
    func insertAtCollapsedSpanEnd(_ path: Path) async {
        let checks = await LabelHarness.callout { () -> LabelChecks in
            var checks = LabelChecks()
            let h = LabelHarness(text: Self.text, raw: false, config: LabelHarness.labelConfig([LabelExtension()]))
            defer { h.close() }
            h.place(caret: 0)
            Self.expectCollapsed(h, &checks, "\(path): precondition, caret at 0")
            switch path {
            case .insertTextWithRange:
                h.textView.insertText("x", replacementRange: NSRange(location: Self.at, length: 0))
            case .markedText:
                h.textView.setMarkedText("x", selectedRange: NSRange(location: 1, length: 0),
                                         replacementRange: NSRange(location: Self.at, length: 0))
            }
            checks.expect(h.textView.string == Self.expected, "\(path): text is \(h.textView.string.debugDescription)")
            let atOnce = Self.bodyFont(h, at: Self.at)
            checks.expect(atOnce.ok, "\(path): the inserted character, at once: \(atOnce.seen)")
            h.turn()
            let afterTurn = Self.bodyFont(h, at: Self.at)
            checks.expect(afterTurn.ok, "\(path): the inserted character, after a turn: \(afterTurn.seen)")
            if path == .markedText {
                h.textView.unmarkText()
                h.turn()
                let committed = Self.bodyFont(h, at: Self.at)
                checks.expect(committed.ok, "committed marked text: \(committed.seen)")
            }
            return checks
        }
        checks.verify(minimum: 4)
    }
}
