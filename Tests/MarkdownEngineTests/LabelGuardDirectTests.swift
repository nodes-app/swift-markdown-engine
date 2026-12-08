//
//  LabelGuardDirectTests.swift
//  MarkdownEngineTests
//
//  The edit guard (rule 2), called the way AppKit calls it: the
//  `shouldChangeTextIn` delegate method, on a hosted editor whose label is
//  collapsed. Expected texts are built from rule 2.
//

import AppKit
import Testing
@testable import MarkdownEngine

@MainActor
@Suite("Extension edit guard, direct", .serialized)
struct LabelGuardDirectTests {

    /// Layout (a): L = [11, 17).
    static let text = "Alpha beta [@one] gamma delta.\n\nNext."
    static let span = NSRange(location: 11, length: 6)

    private func insert(_ s: String, at index: Int) -> String {
        let ns = NSMutableString(string: Self.text)
        ns.insert(s, at: index)
        return ns as String
    }

    @Test("an attribute-only change (nil replacement) always passes")
    func nilReplacementPasses() async {
        let checks = await LabelHarness.callout { () -> LabelChecks in
            var checks = LabelChecks()
            let h = LabelHarness(text: Self.text, raw: false, config: LabelHarness.labelConfig([LabelExtension()]))
            defer { h.close() }
            h.place(caret: 0)
            checks.expect(h.specCollapsedSpans == [Self.span], "precondition: the span is collapsed")
            let verdict = h.coordinator.textView(h.textView, shouldChangeTextIn: NSRange(location: 13, length: 2),
                                                 replacementString: nil)
            checks.expect(verdict, "a nil replacement over part of a collapsed span was refused")
            checks.expect(h.textView.string == Self.text, "a nil replacement changed the text: \(h.textView.string.debugDescription)")
            return checks
        }
        checks.verify(minimum: 3)
    }

    @Test("an insertion strictly inside goes to the nearer edge, a tie to the end",
          arguments: [(12, 11), (13, 11), (14, 17), (15, 17), (16, 17)])
    func insertionInsideGoesToNearerEdge(at index: Int, edge: Int) async {
        let expected = insert("x", at: edge)
        let checks = await LabelHarness.callout { () -> LabelChecks in
            var checks = LabelChecks()
            let h = LabelHarness(text: Self.text, raw: false, config: LabelHarness.labelConfig([LabelExtension()]))
            defer { h.close() }
            h.place(caret: 0)
            checks.expect(h.specCollapsedSpans == [Self.span], "precondition: the span is collapsed")
            let verdict = h.coordinator.textView(h.textView, shouldChangeTextIn: NSRange(location: index, length: 0),
                                                 replacementString: "x")
            checks.expect(!verdict, "the insertion inside went through as proposed")
            checks.expect(h.textView.string == expected,
                          "insertion at \(index) landed as \(h.textView.string.debugDescription), expected at \(edge)")
            checks.expect(h.textView.selectedRange() == NSRange(location: edge + 1, length: 0),
                          "caret after the insertion is \(h.textView.selectedRange())")
            return checks
        }
        checks.verify(minimum: 4)
    }

    @Test("a non-empty partial replacement is refused with the text unchanged")
    func partialReplacementRefused() async {
        let checks = await LabelHarness.callout { () -> LabelChecks in
            var checks = LabelChecks()
            let h = LabelHarness(text: Self.text, raw: false, config: LabelHarness.labelConfig([LabelExtension()]))
            defer { h.close() }
            h.place(caret: 0)
            let recorder = StorageEditRecorder(h.storage)
            defer { recorder.stop() }
            for (range, replacement) in [(NSRange(location: 9, length: 4), "Z"),       // "a [@"
                                         (NSRange(location: 14, length: 5), "Z"),      // "ne] g"
                                         (NSRange(location: 12, length: 3), "two")] {  // "@on", inside
                let verdict = h.coordinator.textView(h.textView, shouldChangeTextIn: range, replacementString: replacement)
                checks.expect(!verdict, "partial replacement of \(range) was let through")
                checks.expect(h.textView.string == Self.text,
                              "partial replacement of \(range) changed the text: \(h.textView.string.debugDescription)")
            }
            checks.expect(recorder.edits.isEmpty, "a refused edit reached the storage: \(recorder.edits)")
            return checks
        }
        checks.verify(minimum: 7)
    }

    @Test("a deletion running into a collapsed span is clipped, with the caret at the clip start")
    func caretAfterClippedDeletion() async {
        let checks = await LabelHarness.callout { () -> LabelChecks in
            var checks = LabelChecks()
            let h = LabelHarness(text: Self.text, raw: false, config: LabelHarness.labelConfig([LabelExtension()]))
            defer { h.close() }
            h.place(caret: 20)
            checks.expect(h.specCollapsedSpans == [Self.span], "precondition: the span is collapsed")
            let recorder = StorageEditRecorder(h.storage)
            defer { recorder.stop() }
            // "one] g" (13..<19): the part outside the span is " g" (17..<19).
            let verdict = h.coordinator.textView(h.textView, shouldChangeTextIn: NSRange(location: 13, length: 6),
                                                 replacementString: "")
            checks.expect(!verdict, "the partial deletion went through as proposed")
            checks.expect(h.textView.string == "Alpha beta [@one]amma delta.\n\nNext.",
                          "clipped deletion left \(h.textView.string.debugDescription)")
            checks.expect(recorder.edits == [.init(preRange: NSRange(location: 17, length: 2), replacementLength: 0)],
                          "the storage saw \(recorder.edits), expected the clipped deletion of 17..<19 only")
            checks.expect(h.textView.selectedRange() == NSRange(location: 17, length: 0),
                          "caret after the clipped deletion is \(h.textView.selectedRange()), expected at the clip start 17")
            // Deletion from the left: "a [@o" (9..<14) keeps only "a " (9..<11).
            h.place(caret: 0)
            let left = h.textView.string
            _ = h.coordinator.textView(h.textView, shouldChangeTextIn: NSRange(location: 9, length: 5), replacementString: "")
            checks.expect(h.textView.string == (left as NSString).replacingCharacters(in: NSRange(location: 9, length: 2), with: ""),
                          "left clipped deletion left \(h.textView.string.debugDescription)")
            checks.expect(h.textView.selectedRange() == NSRange(location: 9, length: 0),
                          "caret after the left clipped deletion is \(h.textView.selectedRange())")
            return checks
        }
        checks.verify(minimum: 7)
    }

    @Test("type, then ⌥⌫ into a label: one ⌘Z undoes only the clipped deletion")
    func clippedDeletionIsOwnUndoStep() async {
        // A close mark that is a letter, so the word ⌥⌫ deletes runs on into the span.
        let ext = LabelExtension(close: "q")
        let original = "Alpha [@oneq gamma."       // L = [6, 12)
        let typed = "Alpha [@oneqxy gamma."
        let checks = await LabelHarness.callout { () -> LabelChecks in
            var checks = LabelChecks()
            // Precondition, on the control editor: AppKit's word reaches into the span.
            let control = LabelHarness.control(original)
            control.place(caret: 12)
            control.type("xy")
            control.command(#selector(NSResponder.deleteWordBackward(_:)))
            checks.expect(control.textView.string == "Alpha [@ gamma.",
                          "precondition: ⌥⌫ without the extension left \(control.textView.string.debugDescription)")
            control.close()

            let h = LabelHarness(text: original, raw: false, config: LabelHarness.labelConfig([ext]))
            defer { h.close() }
            h.place(caret: 12)
            h.type("xy")
            h.turn()   // the next key is its own event (and undo group)
            checks.expect(h.textView.string == typed, "typing left \(h.textView.string.debugDescription)")
            checks.expect(h.specCollapsedSpans == [NSRange(location: 6, length: 6)], "precondition: the span is collapsed")
            h.command(#selector(NSResponder.deleteWordBackward(_:)))
            h.turn()
            checks.expect(h.textView.string == original, "⌥⌫ left \(h.textView.string.debugDescription)")
            checks.expect(h.textView.selectedRange() == NSRange(location: 12, length: 0),
                          "caret after ⌥⌫ is \(h.textView.selectedRange()), expected at the span's end 12")
            h.appKitUndo()
            checks.expect(h.textView.string == typed,
                          "one ⌘Z gave \(h.textView.string.debugDescription), expected only the deletion undone")
            h.appKitUndo()
            checks.expect(h.textView.string == original, "a second ⌘Z gave \(h.textView.string.debugDescription)")
            return checks
        }
        checks.verify(minimum: 7)
    }
}
