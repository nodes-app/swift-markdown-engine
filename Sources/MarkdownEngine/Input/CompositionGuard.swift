//
//  CompositionGuard.swift
//  MarkdownEngine
//
//  Keeps the typing helpers away from input-method composition. An input method
//  (pinyin, Hindi transliteration, kana, dead keys) sends its text to the view
//  twice: first as MARKED text, which it replaces on each update and may cancel,
//  then as a commit. The helpers read each of those calls as a typed key, so the
//  block-`$$` / image-embed wrap and the pair and arrow substitutions cancelled
//  the composition and inserted its letters themselves: the next update marked
//  them again and the commit landed behind both.
//
//  1. While an input method sets, commits or unmarks text, the helpers stand
//     aside.
//  2. A composition begun at the edge of a block equation or an image embed is
//     typed there when it commits: the marked letters are taken away as a
//     cancel takes them and the committed string is inserted as a keystroke, so
//     the wrap, the caret and the undo step are those of typing it. Its marked
//     letters are not recorded for undo, or AppKit would leave a step behind
//     that changes nothing.
//  3. An unmark the app forces commits what is shown and moves nothing.
//

import AppKit

/// Which input-method call the view is inside. The delegate is asked about the
/// edit from within it, where `hasMarkedText()` tells neither the update that
/// opens a composition from a later one, nor an unmark's own insert from typing.
enum MarkedTextCall {
    case opening, updating, unmarking
}

extension NativeTextViewCoordinator {

    /// Whether the typing helpers must leave this edit alone. On the update that
    /// opens a composition, also notes whether it is at the edge of a block
    /// equation or an image embed: the places the auto-wrap acts on.
    func compositionSkipsTypingHelpers(_ textView: NSTextView, range: NSRange, replacement: String?,
                                       parsed: ParsedDocument) -> Bool {
        guard let textView = textView as? NativeTextView,
              let call = textView.markedTextCall ?? (textView.hasMarkedText() ? .updating : nil)
        else { return false }
        if call == .opening, range.length == 0, let replacement, !replacement.isEmpty, replacement != "\n",
           [parsed.blockLatexTokens, parsed.imageEmbedTokens].contains(where: { tokens in
               tokens.contains { range.location == NSMaxRange($0.range) || range.location == $0.range.location }
           }) {
            textView.compositionAtEdge = true
            textView.keepComposedLettersOutOfUndo()
        }
        return true
    }
}

extension NativeTextView {

    /// AppKit records the first marked update as a typing step, which the cancel
    /// in `retypeComposedCommit` would leave behind as a step that changes
    /// nothing. `setMarkedText` turns registration back on before it returns.
    func keepComposedLettersOutOfUndo() {
        guard compositionUndoOff == nil, let manager = undoManager else { return }
        manager.disableUndoRegistration()
        compositionUndoOff = manager
    }

    func recordUndoAfterComposedLetters() {
        compositionUndoOff?.enableUndoRegistration()
        compositionUndoOff = nil
    }

    /// The commit of a composition begun at an edge: the letters go as a
    /// cancelled composition's go, then the committed string is typed where they
    /// were.
    private func retypeComposedCommit(_ string: Any) {
        let notFound = NSRange(location: NSNotFound, length: 0)
        let point = markedRange().location
        compositionAtEdge = false
        // Not recorded, like the letters: the typed insert is the one step.
        let manager = undoManager
        manager?.disableUndoRegistration()
        setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: notFound)
        unmarkText()
        manager?.enableUndoRegistration()
        setSelectedRange(NSRange(location: point, length: 0))
        super.insertText(string, replacementRange: notFound)
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        if compositionAtEdge, hasMarkedText(), markedTextCall != .unmarking {
            let marked = markedRange()
            if replacementRange.location == NSNotFound || replacementRange == marked {
                retypeComposedCommit(string)
                return
            }
            // A commit of part of the marked text goes to AppKit as it is.
            compositionAtEdge = false
        }
        super.insertText(string, replacementRange: replacementRange)
    }

    // AppKit's unmark takes the marked letters away and inserts them again with
    // nothing marked; the delegate is asked about that insert from inside here.
    override func unmarkText() {
        let outer = markedTextCall
        markedTextCall = .unmarking
        super.unmarkText()
        markedTextCall = outer
    }
}
