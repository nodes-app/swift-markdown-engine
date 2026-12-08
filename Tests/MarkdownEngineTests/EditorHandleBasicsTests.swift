//
//  EditorHandleBasicsTests.swift
//  MarkdownEngineTests
//
//  The handle's text, selection and undo manager, in both modes;
//  a detached handle; reports never repeat the value delivered last.
//

import AppKit
import Testing
@testable import MarkdownEngine

@MainActor
@Suite("EditorHandle: basics", .serialized)
struct EditorHandleBasicsTests {

    private struct BasicsRun {
        var attached = false
        var textMatches = false
        var caretAfterSet = NSRange()
        var clampedSelection = NSRange()
        var reports: [NSRange] = []
        var length = 0
    }

    @Test("text on demand, selection readable and settable, selection reports", arguments: [false, true])
    func textAndSelection(raw: Bool) async {
        let run = await HandleHarness.callout { () -> BasicsRun in
            let h = HandleHarness(text: "First line.\n\nSecond line.\n", raw: raw)
            defer { h.close() }
            var run = BasicsRun()
            run.attached = h.handle.isAttached
            run.textMatches = h.handle.text == h.textView.string
            // The harness is quiet (its reports delivered): collect from here on.
            h.handle.onSelectionChange = { run.reports.append($0) }
            h.handle.selectedRange = NSRange(location: 4, length: 2)
            run.caretAfterSet = h.textView.selectedRange()
            h.turn()
            // A keyboard-style move made by the text view itself.
            h.textView.setSelectedRange(NSRange(location: 7, length: 0))
            h.turn()
            h.handle.selectedRange = NSRange(location: 9_999, length: 5)
            run.clampedSelection = h.textView.selectedRange()
            run.length = (h.textView.string as NSString).length
            h.turn()
            return run
        }
        #expect(run.attached)
        #expect(run.textMatches)
        #expect(run.caretAfterSet == NSRange(location: 4, length: 2))
        #expect(run.clampedSelection == NSRange(location: run.length, length: 0))
        #expect(run.reports == [NSRange(location: 4, length: 2), NSRange(location: 7, length: 0),
                                NSRange(location: run.length, length: 0)],
                "reports: \(run.reports)")
    }

    private struct UndoRun {
        var sameAsView = false
        var sameAsDocumentMap = false
        var canUndoAfterTyping = false
        var otherDocumentManagerDiffers = false
        var otherDocumentIsMap = false
    }

    @Test("the undo manager is the document's own", arguments: [false, true])
    func undoManagerIsTheViewsOwn(raw: Bool) async {
        let run = await HandleHarness.callout { () -> UndoRun in
            let h = HandleHarness(text: "Some text.\n", raw: raw, documentId: "A")
            defer { h.close() }
            var run = UndoRun()
            let first = h.handle.undoManager
            run.sameAsView = first === h.textView.undoManager
            run.sameAsDocumentMap = first === h.coordinator.undoManagers["A"]
            h.textView.setSelectedRange(NSRange(location: 4, length: 0))
            h.type("x")
            h.turn()
            run.canUndoAfterTyping = h.handle.undoManager?.canUndo == true
            h.model.documentId = "B"
            h.model.text = "Other document.\n"
            h.waitForRebuild("the switch to document B")
            run.otherDocumentManagerDiffers = h.handle.undoManager !== first
            run.otherDocumentIsMap = h.handle.undoManager === h.coordinator.undoManagers["B"]
            return run
        }
        #expect(run.sameAsView)
        #expect(run.sameAsDocumentMap)
        #expect(run.canUndoAfterTyping)
        #expect(run.otherDocumentManagerDiffers)
        #expect(run.otherDocumentIsMap)
    }

    private struct DetachRun {
        var attachedBefore = false
        var attachedAfter = true
        var text = "?"
        var selection = NSRange(location: 99, length: 99)
        var viewSelectionKept = false
        var scrollMoved = true
        var undoManagerNil = false
        var replaceResult: EditorHandle.ReplaceResult?
        var viewTextKept = false
    }

    @Test("a handle the wrapper dropped acts as not attached", arguments: [false, true])
    func detachedHandleDoesNothing(raw: Bool) async {
        let run = await HandleHarness.callout { () -> DetachRun in
            let h = HandleHarness(text: HandleFixtures.document(), raw: raw)
            defer { h.close() }
            var run = DetachRun()
            let kept = h.handle
            run.attachedBefore = kept.isAttached
            h.model.handle = nil
            HandleHarness.wait("the wrapper dropped the handle") { h.coordinator.editorHandle == nil }
            h.drainMainQueue()
            run.attachedAfter = kept.isAttached
            run.text = kept.text
            let viewSelection = h.textView.selectedRange()
            run.selection = kept.selectedRange
            kept.selectedRange = NSRange(location: 10, length: 3)
            run.viewSelectionKept = h.textView.selectedRange() == viewSelection
            let origin = h.textView.enclosingScrollView!.contentView.bounds.origin
            kept.scroll(to: h.range(of: HandleFixtures.lineB), position: .top)
            run.scrollMoved = h.textView.enclosingScrollView!.contentView.bounds.origin != origin
            run.undoManagerNil = kept.undoManager == nil
            let before = h.utf16
            run.replaceResult = kept.replace([.init(range: NSRange(location: 0, length: 2), text: "X")],
                                             actionName: "X", selectionAfter: NSRange(location: 0, length: 0))
            run.viewTextKept = h.utf16 == before
            return run
        }
        #expect(run.attachedBefore)
        #expect(!run.attachedAfter)
        #expect(run.text == "", "text reads empty when detached")
        #expect(run.selection == NSRange(location: 0, length: 0))
        #expect(run.viewSelectionKept, "setting the selection does nothing when detached")
        #expect(!run.scrollMoved, "scroll does nothing when detached")
        #expect(run.undoManagerNil)
        #expect(run.replaceResult == .notAttached)
        #expect(run.viewTextKept)
    }

    @Test("a deferred selection report does not repeat a value already delivered")
    func deferredSelectionReportIsNotRepeated() async {
        let reports = await HandleHarness.callout { () -> [NSRange] in
            let h = HandleHarness(text: "First line.\n\nSecond line.\n", raw: false)
            defer { h.close() }
            var reports: [NSRange] = []
            h.handle.onSelectionChange = { reports.append($0) }
            // A rebuild's report, sent on the next turn, as the engine sends it ...
            h.handle.selectionDidChange(NSRange(location: 2, length: 0), deferReport: true, duringRebuild: true)
            // ... and the app sets the selection in the same turn.
            h.handle.selectedRange = NSRange(location: 6, length: 1)
            h.drainMainQueue()
            return reports
        }
        #expect(reports == [NSRange(location: 6, length: 1)], "reports: \(reports)")
    }
}
