//
//  LabelCompositionTests.swift
//  MarkdownEngineTests
//
//  Input-method compositions directly before and directly after
//  a label (at the span's start and end), committed and cancelled, step by step as
//  an input method sends them. Rules 1 and 2 are checked after every step;
//  the expected text is the original with "日本" at the
//  point for a commit, the original unchanged for a cancel.
//

import AppKit
import Testing
@testable import MarkdownEngine

@MainActor
@Suite("Label compositions", .serialized)
struct LabelCompositionTests {

    /// Layout (a): L = [11, 17).
    static let text = "Alpha beta [@one] gamma delta.\n\nNext."
    static let span = NSRange(location: 11, length: 6)

    private func run(at point: Int, commit: Bool) async -> LabelChecks {
        await LabelHarness.callout { () -> LabelChecks in
            var checks = LabelChecks()
            let h = LabelHarness(text: Self.text, raw: false, config: LabelHarness.labelConfig([LabelExtension()]))
            defer { h.close() }
            h.place(caret: point)
            let notFound = NSRange(location: NSNotFound, length: 0)
            @MainActor func step(_ name: String, _ action: () -> Void) {
                let before = h.textView.string
                let collapsed = h.specCollapsedSpans
                action()
                h.checkRule1(&checks, name)
                h.checkRule2(before: before, collapsed: collapsed, &checks, name)
            }
            for marked in ["n", "に", "にほん"] {
                step("mark \(marked)") {
                    h.textView.setMarkedText(marked, selectedRange: NSRange(location: (marked as NSString).length, length: 0),
                                             replacementRange: notFound)
                }
            }
            let markedText = (Self.text as NSString).replacingCharacters(in: NSRange(location: point, length: 0), with: "にほん")
            checks.expect(h.textView.string == markedText, "while composing: \(h.textView.string.debugDescription)")
            if commit {
                step("commit") { h.textView.insertText("日本", replacementRange: notFound) }
                let expected = (Self.text as NSString).replacingCharacters(in: NSRange(location: point, length: 0), with: "日本")
                checks.expect(h.textView.string == expected, "after commit: \(h.textView.string.debugDescription)")
                checks.expect(!h.textView.hasMarkedText(), "text still marked after commit")
                h.turn()
                h.checkRule1(&checks, "after commit and a turn")
                h.appKitUndo()
                checks.expect(h.textView.string == Self.text, "⌘Z after commit gave \(h.textView.string.debugDescription)")
                h.checkRule1(&checks, "after ⌘Z")
            } else {
                step("cancel: empty marked text") {
                    h.textView.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: notFound)
                }
                step("cancel: unmark") { h.textView.unmarkText() }
                checks.expect(h.textView.string == Self.text, "after cancel: \(h.textView.string.debugDescription)")
                checks.expect(!h.textView.hasMarkedText(), "text still marked after cancel")
                h.turn()
                h.checkRule1(&checks, "after cancel and a turn")
            }
            return checks
        }
    }

    @Test("composition committed directly before a label")
    func beforeCommitted() async { await run(at: Self.span.location, commit: true).verify(minimum: 8) }

    @Test("composition cancelled directly before a label")
    func beforeCancelled() async { await run(at: Self.span.location, commit: false).verify(minimum: 8) }

    @Test("composition committed directly after a label")
    func afterCommitted() async { await run(at: NSMaxRange(Self.span), commit: true).verify(minimum: 8) }

    @Test("composition cancelled directly after a label")
    func afterCancelled() async { await run(at: NSMaxRange(Self.span), commit: false).verify(minimum: 8) }
}
