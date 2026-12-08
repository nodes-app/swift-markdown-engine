//
//  EditorHandleReplaceTests.swift
//  MarkdownEngineTests
//
//  `EditorHandle.replace`: ranges 100,000 characters apart as one undo step, in
//  order with typing; the selection, styling and headings at each changed place;
//  refusals that change nothing; wiki-link ids; an open composition. Rich text
//  and raw source mode.
//

import AppKit
import Testing
@testable import MarkdownEngine

@MainActor
@Suite("EditorHandle: grouped replace", .serialized)
struct EditorHandleReplaceTests {

    private struct Step: Equatable {
        let name: String
        let matches: Bool
        let bindingMatches: Bool
    }

    private struct Run {
        var steps: [Step] = []
        var actionNameAfterFirstUndo: String?
        var redoActionName: String?
        var groupingLevels: [Int] = []
        var results: [EditorHandle.ReplaceResult] = []
    }

    /// Types "a", replaces A and B as "Move", types "b", then undoes three times
    /// and redoes three times, checking every state byte for byte.
    private static func undoRedoRun(raw: Bool) -> Run {
        let h = HandleHarness(text: HandleFixtures.document(), raw: raw)
        defer { h.close() }
        var run = Run()
        let um = h.undoManager
        @MainActor func check(_ name: String, _ expected: [UInt16]) {
            h.turn()
            run.groupingLevels.append(um.groupingLevel)
            run.steps.append(Step(name: name, matches: h.utf16 == expected,
                                  bindingMatches: Array(h.model.text.utf16) == h.utf16))
        }

        // Typing before: "a" at the end of the first paragraph line.
        let typeAt = NSMaxRange(h.range(of: "compare against."))
        h.textView.setSelectedRange(NSRange(location: typeAt, length: 0))
        let s0 = h.utf16
        h.type("a")
        let s1 = h.utf16
        check("typed a", s1)

        let a = h.range(of: HandleFixtures.lineA)
        let b = h.range(of: HandleFixtures.lineB)
        let moved = "## Moved", bold = "**x** y"
        let shift = (moved as NSString).length - a.length
        let selectionAfter = NSRange(location: b.location + shift, length: 0)    // at B
        run.results.append(h.handle.replace([
            .init(range: b, text: bold),
            .init(range: a, text: moved),
        ], actionName: "Move", selectionAfter: selectionAfter))
        let s2 = h.utf16
        check("replaced", s2)

        h.type("b")
        let s3 = h.utf16
        check("typed b", s3)

        h.appKitUndo()
        check("undo b", s2)
        run.actionNameAfterFirstUndo = um.undoActionName
        h.handleUndo()
        check("undo move", s1)
        h.appKitUndo()
        check("undo a", s0)

        h.appKitRedo()
        check("redo a", s1)
        run.redoActionName = um.redoActionName
        h.handleRedo()
        check("redo move", s2)
        h.appKitRedo()
        check("redo b", s3)
        return run
    }

    @Test("two ranges 100,000 apart are one undo step, in order with typing", arguments: [false, true])
    func twoRangesFarApartAreOneUndoStep(raw: Bool) async {
        let run = await HandleHarness.callout { Self.undoRedoRun(raw: raw) }
        #expect(run.results == [.applied])
        for step in run.steps {
            #expect(step.matches, "text after '\(step.name)' (raw: \(raw))")
            #expect(step.bindingMatches, "binding after '\(step.name)' (raw: \(raw))")
        }
        #expect(run.actionNameAfterFirstUndo == "Move")
        #expect(run.redoActionName == "Move")
        #expect(run.groupingLevels.allSatisfy { $0 == 0 }, "each turn closes the undo group")
    }

    private struct CoalescingRun {
        var results: [EditorHandle.ReplaceResult] = []
        var selectionMovedByReplace = true
        /// After each single ⌘Z: whether the text is exactly the expected state.
        var texts: [Bool] = []
        var carets: [NSRange] = []
        var expectedCarets: [NSRange] = []
    }

    /// "a" and "b" both go through the typing path with a turn after each; the
    /// replace edits only text after the caret and leaves the caret where it is.
    @Test("typing before and after a replace that leaves the caret alone are three undo steps",
          arguments: [false, true])
    func coalescingAroundTheReplace(raw: Bool) async {
        let run = await HandleHarness.callout { () -> CoalescingRun in
            let h = HandleHarness(text: HandleFixtures.document(), raw: raw)
            defer { h.close() }
            var run = CoalescingRun()
            let typeAt = NSMaxRange(h.range(of: "compare against."))
            h.textView.setSelectedRange(NSRange(location: typeAt, length: 0))
            h.turn()
            let s0 = h.utf16
            h.type("a")
            h.turn()
            let s1 = h.utf16
            let caret = h.textView.selectedRange()
            let a = h.range(of: HandleFixtures.lineA)
            let b = h.range(of: HandleFixtures.lineB)
            run.results.append(h.handle.replace([.init(range: b, text: "**x** y"), .init(range: a, text: "## Moved")],
                                                actionName: "Move", selectionAfter: caret))
            run.selectionMovedByReplace = h.textView.selectedRange() != caret
            h.turn()
            let s2 = h.utf16
            h.type("b")
            h.turn()
            @MainActor func step(_ undo: () -> Void, expected: [UInt16], caret: NSRange) {
                undo()
                h.turn()
                run.texts.append(h.utf16 == expected)
                run.carets.append(h.textView.selectedRange())
                run.expectedCarets.append(caret)
            }
            step({ h.appKitUndo() }, expected: s2, caret: caret)                                   // removes only "b"
            step({ h.handleUndo() }, expected: s1, caret: caret)                                   // the replace, byte for byte
            step({ h.appKitUndo() }, expected: s0, caret: NSRange(location: typeAt, length: 0))   // removes "a"
            return run
        }
        #expect(run.results == [.applied])
        #expect(!run.selectionMovedByReplace, "the replace must not move the caret (raw: \(raw))")
        #expect(run.texts == [true, true, true],
                "after each ⌘Z: 1 removes only b, 2 reverses the replace, 3 removes a (raw: \(raw))")
        #expect(run.carets == run.expectedCarets, "caret after each ⌘Z (raw: \(raw))")
    }

    private struct SelectionRun {
        var afterReplace: NSRange = .init()
        var afterUndo: NSRange = .init()
        var afterRedo: NSRange = .init()
        var expectedAfter: NSRange = .init()
        var expectedBefore: NSRange = .init()
        var onScreen: [Bool] = []
        var replaceReports: [NSRange] = []
        var undoReports: [NSRange] = []
        var redoReports: [NSRange] = []
    }

    /// The caret moves (a click elsewhere) between the replace and ⌘Z, and
    /// again between ⌘Z and ⇧⌘Z: the undo and the redo still restore the
    /// selections of the replace itself, not the one live when the key is pressed.
    @Test("the selection is the one asked for, and on screen, after the replace, its undo and its redo",
          arguments: [false, true])
    func selectionAskedForAndOnScreen(raw: Bool) async {
        let run = await HandleHarness.callout { () -> SelectionRun in
            let h = HandleHarness(text: HandleFixtures.document(), raw: raw)
            defer { h.close() }
            var run = SelectionRun()
            var reports: [NSRange] = []
            h.handle.onSelectionChange = { reports.append($0) }
            let before = NSRange(location: 5, length: 3)
            h.handle.selectedRange = before
            run.expectedBefore = before
            h.turn()
            let a = h.range(of: HandleFixtures.lineA)
            let b = h.range(of: HandleFixtures.lineB)
            let middle = h.range(of: HandleFixtures.middle)
            let shift = ("## Moved" as NSString).length - a.length
            let after = NSRange(location: b.location + shift + 2, length: 1)
            run.expectedAfter = after
            reports.removeAll()
            h.handle.replace([.init(range: a, text: "## Moved"), .init(range: b, text: "**x** y")],
                             actionName: "Move", selectionAfter: after)
            run.replaceReports = reports
            run.afterReplace = h.textView.selectedRange()
            run.onScreen.append(h.isOnScreen(run.afterReplace))
            h.turn()
            // A click elsewhere before ⌘Z.
            h.textView.setSelectedRange(NSRange(location: middle.location + shift + 4, length: 0))
            h.turn()
            reports.removeAll()
            h.handleUndo()
            run.undoReports = reports
            run.afterUndo = h.textView.selectedRange()
            run.onScreen.append(h.isOnScreen(run.afterUndo))
            h.turn()
            // And another before ⇧⌘Z.
            h.textView.setSelectedRange(NSRange(location: middle.location + 7, length: 2))
            h.turn()
            reports.removeAll()
            h.handleRedo()
            run.redoReports = reports
            run.afterRedo = h.textView.selectedRange()
            run.onScreen.append(h.isOnScreen(run.afterRedo))
            return run
        }
        #expect(run.afterReplace == run.expectedAfter)
        #expect(run.afterUndo == run.expectedBefore)
        #expect(run.afterRedo == run.expectedAfter)
        #expect(run.onScreen == [true, true, true])
        // Each step reports its final selection once, and no passing value.
        #expect(run.replaceReports == [run.expectedAfter], "replace reported \(run.replaceReports)")
        #expect(run.undoReports == [run.expectedBefore], "undo reported \(run.undoReports)")
        #expect(run.redoReports == [run.expectedAfter], "redo reported \(run.redoReports)")
    }

    private struct StylingRun {
        var movedTitleFont: NSFont?
        var existingTitleFont: NSFont?
        var newBoldFont: NSFont?
        var existingBoldFont: NSFont?
        var bodyFont: NSFont?
        var movedAfterUndoFont: NSFont?
        var sentinelKept = false
        var sentinelPlanted = false
    }

    static let sentinel = NSAttributedString.Key("EditorHandleTestSentinel")

    @Test("styling is redone at each changed place and nowhere between", arguments: [false, true])
    func stylingAtEachChangedPlace(raw: Bool) async {
        let run = await HandleHarness.callout { () -> StylingRun in
            let h = HandleHarness(text: HandleFixtures.document(), raw: raw)
            defer { h.close() }
            var run = StylingRun()
            let storage = h.textView.textStorage!
            // A body paragraph halfway between A and B carries a mark no restyle keeps.
            let middle = h.range(of: HandleFixtures.middle)
            storage.addAttribute(Self.sentinel, value: true, range: middle)
            run.sentinelPlanted = storage.attribute(Self.sentinel, at: middle.location, effectiveRange: nil) != nil
            h.textView.setSelectedRange(NSRange(location: 0, length: 0))
            h.turn()
            let a = h.range(of: HandleFixtures.lineA)
            let b = h.range(of: HandleFixtures.lineB)
            let shift = ("## Moved" as NSString).length - a.length
            h.handle.replace([.init(range: a, text: "## Moved"), .init(range: b, text: "**x** y")],
                             actionName: "Move", selectionAfter: NSRange(location: 0, length: 0))
            @MainActor func font(_ location: Int) -> NSFont? { storage.attribute(.font, at: location, effectiveRange: nil) as? NSFont }
            run.movedTitleFont = font(a.location + 3)
            run.existingTitleFont = font(3)
            run.newBoldFont = font(b.location + shift + 2)
            run.existingBoldFont = font(h.range(of: "**bold**").location + 2)
            run.bodyFont = font(h.range(of: "Paragraph 3 ").location + 2)
            let middleAfter = h.range(of: HandleFixtures.middle)
            run.sentinelKept = storage.attribute(Self.sentinel, at: middleAfter.location, effectiveRange: nil) != nil
            h.turn()
            h.handleUndo()
            run.movedAfterUndoFont = font(h.range(of: HandleFixtures.lineA).location + 3)
            return run
        }
        #expect(run.sentinelPlanted)
        #expect(run.sentinelKept, "the paragraph between A and B was not restyled (raw: \(raw))")
        if raw {
            // Raw source mode: base font everywhere at A and B.
            #expect(run.movedTitleFont == run.bodyFont)
            #expect(run.newBoldFont == run.bodyFont)
        } else {
            #expect(run.movedTitleFont != nil && run.movedTitleFont == run.existingTitleFont,
                    "the new heading is styled as the existing one")
            #expect(run.newBoldFont != nil && run.newBoldFont == run.existingBoldFont,
                    "the new bold is styled as the existing bold")
            #expect(run.movedTitleFont != run.bodyFont)
        }
        #expect(run.movedAfterUndoFont == run.bodyFont, "after undo, A is body text again")
    }

    private struct HeadingRun {
        var equalsReference: [Bool] = []
        var reportsPerStep: [Int] = []
        var lastReportHasMoved: [Bool] = []
    }

    @Test("the heading list is right after the replace, its undo and its redo; one report each",
          arguments: [false, true])
    func headingListAtEachChangedPlace(raw: Bool) async {
        let run = await HandleHarness.callout { () -> HeadingRun in
            let h = HandleHarness(text: HandleFixtures.document(), raw: raw)
            defer { h.close() }
            var run = HeadingRun()
            var reports: [[EditorHeading]] = []
            h.handle.onHeadingsChange = { reports.append($0) }
            h.turn()
            let a = h.range(of: HandleFixtures.lineA)
            let b = h.range(of: HandleFixtures.lineB)
            @MainActor func step(_ action: () -> Void) {
                reports.removeAll()
                action()
                // Counted before any turn: the report is in the same turn.
                run.reportsPerStep.append(reports.count)
                run.equalsReference.append(h.handle.headings == h.referenceHeadings)
                run.lastReportHasMoved.append(reports.last?.contains { $0.level == 2 && $0.title == "Moved" } ?? false)
                h.turn()
            }
            step { h.handle.replace([.init(range: a, text: "## Moved"), .init(range: b, text: "# Far")],
                                    actionName: "Move", selectionAfter: NSRange(location: 0, length: 0)) }
            step { h.handleUndo() }
            step { h.handleRedo() }
            return run
        }
        #expect(run.equalsReference == [true, true, true])
        #expect(run.reportsPerStep == [1, 1, 1])
        #expect(run.lastReportHasMoved == [true, false, true])
    }

    private struct RefusalRun {
        var results: [EditorHandle.ReplaceResult] = []
        var textUnchanged: [Bool] = []
        /// After each refusal: the top undo step is still the typing, with nothing new above it.
        var stackUnchanged: [Bool] = []
        var typingGroupIntact = false
        var nothingElseToUndo = false
        var markedResults: [EditorHandle.ReplaceResult] = []
        var markedLeftAlone: [Bool] = []
        var readOnlyResult: EditorHandle.ReplaceResult?
        var readOnlyUnchanged = false
    }

    private static func refusalCases(length: Int) -> [([EditorHandle.Replacement], NSRange)] {
        [
            ([], NSRange(location: 0, length: 0)),
            ([.init(range: NSRange(location: length, length: 1), text: "y")], NSRange(location: 0, length: 0)),
            ([.init(range: NSRange(location: 0, length: 5), text: "y"),
              .init(range: NSRange(location: 4, length: 2), text: "z")], NSRange(location: 0, length: 0)),
            ([.init(range: NSRange(location: 0, length: 5), text: "y"),
              .init(range: NSRange(location: 2, length: 0), text: "z")], NSRange(location: 0, length: 0)),
            ([.init(range: NSRange(location: 0, length: 3), text: "")], NSRange(location: length, length: 0)),
        ]
    }

    /// "x" and "y" are typed with a run-loop turn between them, so they are
    /// separate undo groups and only NSTextView's typing coalescing joins them;
    /// a refusal that closed the typing group would leave them two steps.
    @Test("invalid replacements are refused with a reason and change nothing")
    func invalidRangesRefused() async {
        let run = await HandleHarness.callout { () -> RefusalRun in
            var run = RefusalRun()
            let h = HandleHarness(text: "One two three.\n\nFour five six.\n", raw: false)
            defer { h.close() }
            let um = h.undoManager
            h.textView.setSelectedRange(NSRange(location: 3, length: 0))
            h.turn()
            let s0 = h.utf16
            h.type("x")
            h.turn()
            let s1 = h.utf16
            let actionName = um.undoActionName
            for (replacements, selection) in Self.refusalCases(length: (h.textView.string as NSString).length) {
                run.results.append(h.handle.replace(replacements, actionName: "Bad", selectionAfter: selection))
                run.textUnchanged.append(h.utf16 == s1)
                run.stackUnchanged.append(um.canUndo && !um.canRedo && um.undoActionName == actionName)
            }
            h.turn()
            h.type("y")
            h.turn()
            // Same typing group: one ⌘Z takes both letters away, and nothing is left.
            h.appKitUndo()
            h.turn()
            run.typingGroupIntact = h.utf16 == s0
            run.nothingElseToUndo = !um.canUndo

            // An open composition: every refusal leaves it as it is.
            h.textView.setSelectedRange(NSRange(location: 3, length: 0))
            h.textView.setMarkedText("ka", selectedRange: NSRange(location: 2, length: 0),
                                     replacementRange: NSRange(location: NSNotFound, length: 0))
            let marked = h.textView.markedRange()
            let withMarked = h.utf16
            for (replacements, selection) in Self.refusalCases(length: (h.textView.string as NSString).length) {
                run.markedResults.append(h.handle.replace(replacements, actionName: "Bad", selectionAfter: selection))
                run.markedLeftAlone.append(h.textView.hasMarkedText() && h.textView.markedRange() == marked
                                           && h.utf16 == withMarked)
            }
            h.textView.unmarkText()
            return run
        }
        let expected: [EditorHandle.ReplaceResult] = [.noReplacements, .rangeOutOfBounds, .overlappingRanges,
                                                      .overlappingRanges, .selectionOutOfBounds]
        #expect(run.results == expected)
        #expect(run.textUnchanged.allSatisfy { $0 })
        #expect(run.stackUnchanged.allSatisfy { $0 }, "a refusal changed the undo stack: \(run.stackUnchanged)")
        #expect(run.typingGroupIntact, "a refused replace leaves the open typing group alone")
        #expect(run.nothingElseToUndo, "the refusals added no undo step")
        #expect(run.markedResults == expected)
        #expect(run.markedLeftAlone.allSatisfy { $0 }, "a refusal touched the composition: \(run.markedLeftAlone)")

        let readOnly = await HandleHarness.callout { () -> (EditorHandle.ReplaceResult, Bool) in
            let h = HandleHarness(text: "Read only.\n", raw: false, editable: false)
            defer { h.close() }
            let before = h.utf16
            let result = h.handle.replace([.init(range: NSRange(location: 0, length: 4), text: "X")],
                                          actionName: "Bad", selectionAfter: NSRange(location: 0, length: 0))
            return (result, h.utf16 == before && !h.undoManager.canUndo)
        }
        #expect(readOnly.0 == .notEditable)
        #expect(readOnly.1)
    }

    @Test("a live inline Writing Tools session refuses the replace and changes nothing")
    func refusedDuringWritingTools() async {
        let run = await HandleHarness.callout { () -> (EditorHandle.ReplaceResult, Bool, EditorHandle.ReplaceResult) in
            let h = HandleHarness(text: "One two three.\n", raw: false)
            defer { h.close() }
            let before = h.utf16
            // A session whose edits are not final: active, with no coordinator
            // to say a panel result landed.
            if #available(macOS 15.2, *) { h.textView.writingToolsCoordinator = nil }
            h.coordinator.isWritingToolsActive = true
            let refused = h.handle.replace([.init(range: NSRange(location: 4, length: 3), text: "TWO")],
                                           actionName: "Rename", selectionAfter: NSRange(location: 0, length: 0))
            let unchanged = h.utf16 == before && !h.undoManager.canUndo
            h.coordinator.isWritingToolsActive = false
            let afterSession = h.handle.replace([.init(range: NSRange(location: 4, length: 3), text: "TWO")],
                                                actionName: "Rename", selectionAfter: NSRange(location: 0, length: 0))
            return (refused, unchanged, afterSession)
        }
        #expect(run.0 == .writingToolsActive)
        #expect(run.1, "text and undo stack untouched while the session is live")
        #expect(run.2 == .applied, "the same replace applies once the session is over")
    }

    @Test("a replace that changes nothing makes no undo step", arguments: [false, true])
    func noChangeMakesNoUndoStep(raw: Bool) async {
        let run = await HandleHarness.callout { () -> (EditorHandle.ReplaceResult, Bool, NSRange, Bool, Bool) in
            let h = HandleHarness(text: "# Title\n\nBody text.\n", raw: raw)
            defer { h.close() }
            let body = h.range(of: "Body text.")
            h.textView.setSelectedRange(NSRange(location: NSMaxRange(body), length: 0))
            h.turn()
            let s0 = h.utf16
            h.type("x")
            h.turn()
            let s1 = h.utf16
            let title = h.range(of: "# Title")
            let result = h.handle.replace([.init(range: title, text: "# Title"),
                                           .init(range: NSRange(location: NSMaxRange(title), length: 0), text: "")],
                                          actionName: "Rename", selectionAfter: NSRange(location: 2, length: 5))
            let unchanged = h.utf16 == s1
            let selection = h.textView.selectedRange()
            h.turn()
            // The first ⌘Z undoes the typing, not an empty "Rename".
            h.appKitUndo()
            h.turn()
            return (result, unchanged, selection, h.utf16 == s0, !h.undoManager.canUndo)
        }
        #expect(run.0 == .applied)
        #expect(run.1)
        #expect(run.2 == NSRange(location: 2, length: 5), "the selection still goes where asked")
        #expect(run.3, "the first ⌘Z after a no-change replace undoes the typing before it (raw: \(raw))")
        #expect(run.4)
    }

    @Test("an undo whose ranges no longer fit the text does nothing, and does not crash")
    func undoAfterOutsideShrinkIsRefused() async {
        let run = await HandleHarness.callout { () -> (String, Bool) in
            let h = HandleHarness(text: "Alpha beta gamma.\n\nDelta epsilon zeta.\n", raw: false)
            defer { h.close() }
            h.handle.replace([.init(range: h.range(of: "beta"), text: "BETA"),
                              .init(range: h.range(of: "epsilon"), text: "EPSILON")],
                             actionName: "Shout", selectionAfter: NSRange(location: 0, length: 0))
            h.turn()
            // The text is replaced behind the editor's back, and the app then
            // calls the undo manager itself, past the baseline check.
            let storage = h.textView.textStorage!
            storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: "x")
            let canUndo = h.undoManager.canUndo
            h.undoManager.undo()
            h.turn()
            return (h.textView.string, canUndo)
        }
        #expect(run.1, "the grouped step was on the stack")
        #expect(run.0 == "x", "the out-of-range undo left the text alone")
    }

    private struct DroppedHandleRun {
        var released = false
        var afterUndo = false
        var selectionAfterUndo = NSRange()
        var afterRedo = false
        var selectionAfterRedo = NSRange()
        var afterSecondUndo = false
        var freshReports: [NSRange] = []
        var freshSelection = NSRange()
        var expectedBefore = NSRange()
        var expectedAfter = NSRange()
    }

    @Test("the undo step works after the app drops the handle, and with a new one", arguments: [false, true])
    func undoOutlivesTheHandle(raw: Bool) async {
        let run = await HandleHarness.callout { () -> DroppedHandleRun in
            let h = HandleHarness(text: HandleFixtures.document(), raw: raw)
            defer { h.close() }
            var run = DroppedHandleRun()
            let before = NSRange(location: 3, length: 4)
            h.textView.setSelectedRange(before)
            h.turn()
            let s0 = h.utf16
            let a = h.range(of: HandleFixtures.lineA)
            let b = h.range(of: HandleFixtures.lineB)
            let after = NSRange(location: a.location, length: 8)
            run.expectedBefore = before
            run.expectedAfter = after
            h.handle.replace([.init(range: a, text: "## Moved"), .init(range: b, text: "**x** y")],
                             actionName: "Move", selectionAfter: after)
            let s1 = h.utf16
            h.turn()
            // The app lets the handle go: the wrapper drops it and nothing keeps it.
            final class WeakHandle { weak var value: EditorHandle? }
            let dropped = WeakHandle()
            dropped.value = h.model.handle
            h.model.handle = nil
            HandleHarness.wait("the wrapper dropped the handle") { h.coordinator.editorHandle == nil }
            h.drainMainQueue()
            run.released = dropped.value == nil
            h.handleUndo()
            run.afterUndo = h.utf16 == s0
            run.selectionAfterUndo = h.textView.selectedRange()
            h.turn()
            h.handleRedo()
            run.afterRedo = h.utf16 == s1
            run.selectionAfterRedo = h.textView.selectedRange()
            h.turn()
            // A new handle on the same editor reports the next undo.
            let fresh = EditorHandle()
            h.model.handle = fresh
            HandleHarness.wait("the new handle is attached") { fresh.isAttached }
            h.drainMainQueue()
            var reports: [NSRange] = []
            fresh.onSelectionChange = { reports.append($0) }
            h.handleUndo()
            run.afterSecondUndo = h.utf16 == s0
            run.freshReports = reports
            run.freshSelection = fresh.selectedRange
            return run
        }
        #expect(run.afterUndo, "⌘Z restored the text with the handle gone (released: \(run.released), raw: \(raw))")
        #expect(run.selectionAfterUndo == run.expectedBefore)
        #expect(run.afterRedo, "⇧⌘Z replayed it (raw: \(raw))")
        #expect(run.selectionAfterRedo == run.expectedAfter)
        #expect(run.afterSecondUndo, "⌘Z with a new handle attached (raw: \(raw))")
        #expect(run.freshReports == [run.expectedBefore], "the new handle's reports: \(run.freshReports)")
        #expect(run.freshSelection == run.expectedBefore)
    }

    @Test("insertions at one place go in the order given")
    func insertionsAtOnePlaceKeepTheirOrder() async {
        let text = await HandleHarness.callout { () -> String in
            let h = HandleHarness(text: "abc\n", raw: false)
            defer { h.close() }
            h.handle.replace([.init(range: NSRange(location: 1, length: 1), text: "B"),
                              .init(range: NSRange(location: 1, length: 0), text: "1"),
                              .init(range: NSRange(location: 1, length: 0), text: "2")],
                             actionName: "Insert", selectionAfter: NSRange(location: 0, length: 0))
            return h.textView.string
        }
        #expect(text == "a12Bc\n")
    }

    // MARK: - Wiki links (rich text mode)

    private static let linked = """
    One [[Alpha|id-alpha]] and [[Betaa|id-beta]] here.

    Middle words.

    ```
    [[Code|id-code]]
    ```

    Last [[Delta|id-delta]] line.

    """

    private struct LinkRun {
        var saved: [String] = []
        var results: [EditorHandle.ReplaceResult] = []
    }

    /// Applies `edits` (display-text needle to new text), then undoes and redoes,
    /// recording the saved text after each of the three.
    private static func linkRun(_ edits: [(String, String)]) async -> LinkRun {
        await HandleHarness.callout { () -> LinkRun in
            let h = HandleHarness(text: Self.linked, raw: false)
            defer { h.close() }
            var run = LinkRun()
            let replacements = edits.map { EditorHandle.Replacement(range: h.range(of: $0.0), text: $0.1) }
            run.results.append(h.handle.replace(replacements, actionName: "Edit",
                                                selectionAfter: NSRange(location: 0, length: 0)))
            h.turn()
            run.saved.append(h.model.text)
            h.handleUndo()
            h.turn()
            run.saved.append(h.model.text)
            h.handleRedo()
            h.turn()
            run.saved.append(h.model.text)
            return run
        }
    }

    @Test("links no range touches keep their ids when text moves them")
    func untouchedLinksKeepTheirIds() async {
        let run = await Self.linkRun([("One", "Number one"), ("Middle words.", "M.")])
        let expected = Self.linked.replacingOccurrences(of: "One", with: "Number one")
            .replacingOccurrences(of: "Middle words.", with: "M.")
        #expect(run.results == [.applied])
        #expect(run.saved == [expected, Self.linked, expected], "saved: \(run.saved)")
    }

    @Test("new text standing where a link stood does not inherit its id, and undo gives ids back")
    func replacedLinksDoNotPassTheirIdsOn() async {
        // Same lengths, so the new links stand at exactly the old links' ranges.
        let run = await Self.linkRun([("[[Alpha]]", "[[Betaa]]"), ("[[Betaa]]", "[[Alpha]]"),
                                      ("[[Code]]", "[[Node]]"), ("[[Delta]]", "gone")])
        let expected = Self.linked.replacingOccurrences(of: "[[Alpha|id-alpha]] and [[Betaa|id-beta]]",
                                                        with: "[[Betaa]] and [[Alpha]]")
            .replacingOccurrences(of: "[[Code|id-code]]", with: "[[Node]]")
            .replacingOccurrences(of: "[[Delta|id-delta]]", with: "gone")
        #expect(run.results == [.applied])
        #expect(run.saved == [expected, Self.linked, expected], "saved: \(run.saved)")
    }

    @Test("an open composition is committed first: its text is kept and saved, link ids included",
          arguments: [false, true])
    func compositionIsCommittedFirst(raw: Bool) async {
        let run = await HandleHarness.callout { () -> (EditorHandle.ReplaceResult, Bool, String, String) in
            let h = HandleHarness(text: Self.linked, raw: raw)
            defer { h.close() }
            h.textView.setSelectedRange(NSRange(location: 0, length: 0))
            h.turn()
            h.textView.setMarkedText("ka", selectedRange: NSRange(location: 2, length: 0),
                                     replacementRange: NSRange(location: NSNotFound, length: 0))
            let result = h.handle.replace([.init(range: h.range(of: "Middle words."), text: "M.")],
                                          actionName: "Edit", selectionAfter: NSRange(location: 0, length: 0))
            h.turn()
            let marked = h.textView.hasMarkedText()
            let replaced = h.model.text
            h.handleUndo()
            h.turn()
            return (result, marked, replaced, h.model.text)
        }
        #expect(run.0 == .applied)
        #expect(!run.1)
        #expect(run.2 == "ka" + Self.linked.replacingOccurrences(of: "Middle words.", with: "M."),
                "saved (raw: \(raw)): \(run.2)")
        #expect(run.3 == "ka" + Self.linked, "undo takes back the replace only (raw: \(raw)): \(run.3)")
    }
}
