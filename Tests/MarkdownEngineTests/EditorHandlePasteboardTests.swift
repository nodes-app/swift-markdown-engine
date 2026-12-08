//
//  EditorHandlePasteboardTests.swift
//  MarkdownEngineTests
//
//  Cut, copy and paste through a private pasteboard. Every test
//  here uses `NSPasteboard.withUniqueName()` and never reads or writes the
//  system pasteboard.
//

import AppKit
import Testing
@testable import MarkdownEngine

@MainActor
@Suite("EditorHandle: clipboard", .serialized)
struct EditorHandlePasteboardTests {

    private struct ClipRun {
        var copied: String?
        var afterCut = ""
        var cutWritten: String?
        var afterCutUndo = ""
        var cutActionName: String?
        var afterPaste = ""
        var original = ""
        var afterEmptyPaste = ""
        var afterEmptyCut = ""
        var emptyCopyLeftPasteboard = false
        /// Selection reads and writes AppKit tried on the system pasteboard
        /// (refused, so nothing reached it).
        var systemPasteboardAccesses = -1
    }

    @Test("copy, cut and paste use the private pasteboard", arguments: [false, true])
    func copyCutPasteUsePrivate(raw: Bool) async {
        let run = await HandleHarness.callout { () -> ClipRun in
            let pasteboard = NSPasteboard.withUniqueName()
            defer { pasteboard.releaseGlobally() }
            let handle = EditorHandle()
            handle.pasteboard = pasteboard   // set before the editor exists
            let h = HandleHarness(text: "Alpha beta gamma.\n", raw: raw, handle: handle)
            defer { h.close() }
            var run = ClipRun()
            run.original = h.textView.string
            h.textView.setSelectedRange(NSRange(location: 6, length: 4))   // "beta"
            h.textView.copy(nil)
            run.copied = pasteboard.string(forType: .string)
            h.turn()
            h.textView.cut(nil)
            run.afterCut = h.textView.string
            run.cutWritten = pasteboard.string(forType: .string)
            run.cutActionName = h.undoManager.undoActionName
            h.turn()
            h.appKitUndo()
            run.afterCutUndo = h.textView.string
            h.turn()
            pasteboard.clearContents()
            pasteboard.setString("  Pasted\n\n\n\nText  ", forType: .string)
            h.textView.setSelectedRange(NSRange(location: 0, length: 0))
            h.textView.paste(nil)
            run.afterPaste = h.textView.string
            h.turn()
            // Empty private pasteboard: paste inserts nothing and never falls back
            // to the system one. A fallback would be refused and counted, so the
            // result does not depend on what is on the user's clipboard.
            pasteboard.clearContents()
            let before = h.textView.string
            h.textView.paste(nil)
            h.textView.pasteAsPlainText(nil)
            run.afterEmptyPaste = h.textView.string == before ? "unchanged" : h.textView.string
            // Cut and copy with nothing selected do nothing, on either pasteboard.
            pasteboard.setString("kept", forType: .string)
            h.textView.setSelectedRange(NSRange(location: 2, length: 0))
            h.textView.cut(nil)
            h.textView.copy(nil)
            run.afterEmptyCut = h.textView.string == before ? "unchanged" : h.textView.string
            run.emptyCopyLeftPasteboard = pasteboard.string(forType: .string) == "kept"
            run.systemPasteboardAccesses = h.textView.foreignPasteboardAccesses
            return run
        }
        #expect(run.copied == "beta")
        #expect(run.afterCut == "Alpha  gamma.\n")
        #expect(run.cutWritten == "beta")
        #expect(run.cutActionName == "Cut")
        #expect(run.afterCutUndo == run.original)
        #expect(run.afterPaste == "Pasted\n\nText" + run.original, "today's trimming and line-break collapsing")
        #expect(run.afterEmptyPaste == "unchanged")
        #expect(run.afterEmptyCut == "unchanged")
        #expect(run.emptyCopyLeftPasteboard)
        #expect(run.systemPasteboardAccesses == 0, "the empty-selection copy and the empty paste tried the system pasteboard")
    }

    private struct PlainPasteRun {
        var afterPaste = ""
        var expected = ""
        var actionName: String?
        var afterUndo = false
        var systemPasteboardAccesses = -1
    }

    @Test("Paste and Match Style through the private pasteboard goes in as AppKit's paste does, cleaned up",
          arguments: [false, true])
    func pasteAndMatchStyle(raw: Bool) async {
        let run = await HandleHarness.callout { () -> PlainPasteRun in
            let pasteboard = NSPasteboard.withUniqueName()
            defer { pasteboard.releaseGlobally() }
            let handle = EditorHandle()
            handle.pasteboard = pasteboard
            let h = HandleHarness(text: "Start.\n", raw: raw, handle: handle)
            defer { h.close() }
            var run = PlainPasteRun()
            let end = (h.textView.string as NSString).length
            h.textView.setSelectedRange(NSRange(location: end, length: 0))
            h.type("a")
            h.turn()
            let typed = h.utf16
            pasteboard.clearContents()
            pasteboard.setString("• one\n\n\n\ntwo", forType: .string)
            h.textView.pasteAsPlainText(nil)
            run.afterPaste = h.textView.string
            run.expected = "Start.\na- one\n\ntwo"
            run.actionName = h.undoManager.undoActionName
            h.turn()
            // Its own undo step: one ⌘Z leaves the typing before it.
            h.appKitUndo()
            h.turn()
            run.afterUndo = h.utf16 == typed
            run.systemPasteboardAccesses = h.textView.foreignPasteboardAccesses
            return run
        }
        #expect(run.afterPaste == run.expected, "bullets become `- `, three or more line breaks become two (raw: \(raw))")
        #expect(run.actionName == "Paste")
        #expect(run.afterUndo, "the paste is one undo step of its own (raw: \(raw))")
        #expect(run.systemPasteboardAccesses == 0)
    }

    @Test("a text view has no pasteboard of its own until a handle sets one (nothing is read)")
    func defaultHasNoOverride() async {
        let hasNone = await HandleHarness.callout { () -> Bool in
            let h = HandleHarness(text: "Text.\n", raw: false)
            defer { h.close() }
            return h.textView.pasteboardOverride == nil
        }
        #expect(hasNone)
    }

    @Test("the private pasteboard follows the handle to the next document's editor")
    func reattachKeepsPrivatePasteboard() async {
        let run = await HandleHarness.callout { () -> (Bool, Bool, String?) in
            let pasteboard = NSPasteboard.withUniqueName()
            defer { pasteboard.releaseGlobally() }
            let handle = EditorHandle()
            handle.pasteboard = pasteboard
            let first = HandleHarness(text: "First document.\n", raw: false, handle: handle, documentId: "A")
            let firstView = first.textView
            first.close()
            // A new editor for another document, the way `.id(documentId)` rebuilds it.
            let second = HandleHarness(text: "Second document.\n", raw: false, handle: handle, documentId: "B")
            defer { second.close() }
            let moved = second.textView !== firstView && second.textView.pasteboardOverride === pasteboard
            second.textView.setSelectedRange(NSRange(location: 0, length: 6))
            second.textView.copy(nil)
            return (handle.isAttached, moved, pasteboard.string(forType: .string))
        }
        #expect(run.0)
        #expect(run.1)
        #expect(run.2 == "Second")
    }
}
