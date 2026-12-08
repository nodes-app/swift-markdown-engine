//
//  CompositionTypingHelperTests.swift
//  MarkdownEngineTests
//
//  An input method's text is marked, replaced on each update, then committed or
//  cancelled. The typing helpers read each of those calls as a key: next to a
//  block equation or an image embed the first update was cancelled and inserted
//  as typed text, so the letters came out doubled; a composed "(" was paired.
//
//  A commit must land where typing the same string lands (the wrap included), as
//  one undo step; a cancel must leave the document as it was. The expected texts
//  are written out from the auto-wrap's rule, and a second editor that only
//  types is the control. Windows are borderless and off every screen.
//

import AppKit
import SwiftUI
import Testing
@testable import MarkdownEngine

@MainActor
@Suite("Input-method composition and the typing helpers", .serialized)
struct CompositionTypingHelperTests {

    struct Place: CustomTestStringConvertible, Sendable {
        let testDescription: String
        let text: String
        let point: Int
        /// The text after "你好" is committed at `point`.
        let committed: String
    }

    nonisolated static let places: [Place] = [
        Place(testDescription: "after an equation", text: "Para one.\n\n$$\nE = mc^2\n$$\n\nPara two.", point: 25,
              committed: "Para one.\n\n$$\nE = mc^2\n$$\n你好\nPara two."),
        Place(testDescription: "before an equation", text: "Para one.\n\n$$\nE = mc^2\n$$\n\nPara two.", point: 11,
              committed: "Para one.\n你好\n$$\nE = mc^2\n$$\n\nPara two."),
        Place(testDescription: "document start, before an equation", text: "$$\nx\n$$\nTail.", point: 0,
              committed: "你好\n$$\nx\n$$\nTail."),
        Place(testDescription: "document end, after an equation", text: "Head.\n$$\nx\n$$", point: 13,
              committed: "Head.\n$$\nx\n$$\n你好"),
        Place(testDescription: "after an image embed", text: "A.\n\n![[pic.png]]\n\nB.", point: 16,
              committed: "A.\n\n![[pic.png]]\n你好\nB."),
    ]

    private static let notFound = NSRange(location: NSNotFound, length: 0)

    @MainActor
    private final class Editor {
        let textView: NativeTextView
        let coordinator: NativeTextViewCoordinator
        let window: NSWindow

        init(_ text: String, caret: Int) {
            _ = NSApplication.shared
            textView = NativeTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
            textView.isEditable = true
            textView.allowsUndo = true
            textView.configuration = .default
            coordinator = NativeTextViewCoordinator(
                text: .constant(text), fontName: "SF Pro Text", fontSize: 14,
                isWikiLinkActive: .constant(false), onLinkClick: nil, onInlineSelectionChange: nil)
            coordinator.textView = textView
            textView.delegate = coordinator
            textView.string = text
            coordinator.lastSyncedText = text
            coordinator.lastComputedStorage = text
            coordinator.previousDisplayLength = (text as NSString).length
            window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 600, height: 400),
                              styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView?.addSubview(textView)
            window.makeFirstResponder(textView)
            textView.setSelectedRange(NSRange(location: caret, length: 0))
            MainRunLoop.spin(0.02)
            textView.undoManager?.removeAllActions()
        }

        func close() {
            window.orderOut(nil)
            window.close()
        }

        func mark(_ string: String) {
            textView.setMarkedText(string, selectedRange: NSRange(location: (string as NSString).length, length: 0),
                                   replacementRange: CompositionTypingHelperTests.notFound)
            MainRunLoop.spin(0.02)
        }

        func insert(_ string: String) {
            textView.insertText(string, replacementRange: CompositionTypingHelperTests.notFound)
            MainRunLoop.spin(0.02)
        }

        /// Undo until there is nothing left: the text after each step.
        func unwind() -> [String] {
            var texts: [String] = []
            while textView.undoManager?.canUndo == true, texts.count < 8 {
                textView.undo(nil)
                MainRunLoop.spin(0.02)
                texts.append(textView.string)
            }
            return texts
        }
    }

    private struct Seen {
        var whileComposing: [String] = []
        var stayedMarked = true
        var text = ""
        var stored = ""
        var caret = 0
        var undone: [String] = []
        var typedText = ""
        var typedCaret = 0
        var typedUndone: [String] = []
    }

    @Test("composing beside an equation or embed stays composing, and commits as typing does", arguments: places)
    func commitAtAnEdge(place: Place) async {
        let seen = await MainRunLoop.callout { () -> Seen in
            var seen = Seen()
            let editor = Editor(place.text, caret: place.point)
            defer { editor.close() }
            for letters in ["n", "ni", "ni hao"] {
                editor.mark(letters)
                seen.stayedMarked = seen.stayedMarked && editor.textView.hasMarkedText()
                seen.whileComposing.append(editor.textView.string)
            }
            editor.insert("你好")
            seen.text = editor.textView.string
            seen.stored = editor.coordinator.lastComputedStorage
            seen.caret = editor.textView.selectedRange().location
            seen.undone = editor.unwind()

            let typing = Editor(place.text, caret: place.point)
            defer { typing.close() }
            typing.insert("你好")
            seen.typedText = typing.textView.string
            seen.typedCaret = typing.textView.selectedRange().location
            seen.typedUndone = typing.unwind()
            return seen
        }
        let composing = ["n", "ni", "ni hao"].map {
            (place.text as NSString).replacingCharacters(in: NSRange(location: place.point, length: 0), with: $0)
        }
        #expect(seen.stayedMarked, "the composition was cancelled")
        #expect(seen.whileComposing == composing)
        #expect(seen.text == place.committed)
        #expect(seen.stored == place.committed)
        #expect(seen.typedText == place.committed, "the control: what typing gives")
        #expect(seen.caret == seen.typedCaret)
        #expect(seen.undone == [place.text], "one undo step, with nothing behind it")
        #expect(seen.typedUndone == [place.text], "the control")
    }

    @Test("a composition cancelled beside an equation or embed leaves the document as it was", arguments: places)
    func cancelAtAnEdge(place: Place) async {
        let (text, caret, canUndo) = await MainRunLoop.callout { () -> (String, Int, Bool) in
            let editor = Editor(place.text, caret: place.point)
            defer { editor.close() }
            editor.mark("n")
            editor.mark("ni")
            editor.mark("")
            editor.textView.unmarkText()
            MainRunLoop.spin(0.02)
            return (editor.textView.string, editor.textView.selectedRange().location,
                    editor.textView.undoManager?.canUndo ?? false)
        }
        #expect(text == place.text)
        #expect(caret == place.point)
        #expect(!canUndo, "nothing was changed, so there is nothing to undo")
    }

    @Test("an unmark forced by the app keeps the letters where they are shown")
    func forcedUnmark() async {
        let (text, marked, undone) = await MainRunLoop.callout { () -> (String, Bool, [String]) in
            let editor = Editor("Para one.\n\n$$\nE = mc^2\n$$\n\nPara two.", caret: 25)
            defer { editor.close() }
            editor.mark("ni")
            editor.textView.unmarkText()
            MainRunLoop.spin(0.02)
            let text = editor.textView.string
            let marked = editor.textView.hasMarkedText()
            return (text, marked, editor.unwind())
        }
        #expect(text == "Para one.\n\n$$\nE = mc^2\n$$ni\n\nPara two.")
        #expect(!marked)
        #expect(undone == ["Para one.\n\n$$\nE = mc^2\n$$\n\nPara two."])
    }

    @Test("composing a character that is auto-paired when typed is left alone")
    func composedBracketIsNotPaired() async {
        let (composing, marked, committed) = await MainRunLoop.callout { () -> (String, Bool, String) in
            let editor = Editor("Alpha beta.", caret: 6)
            defer { editor.close() }
            editor.mark("(")
            let composing = editor.textView.string
            let marked = editor.textView.hasMarkedText()
            editor.insert("(")
            return (composing, marked, editor.textView.string)
        }
        #expect(marked)
        #expect(composing == "Alpha (beta.")
        #expect(committed == "Alpha (beta.")
    }
}
