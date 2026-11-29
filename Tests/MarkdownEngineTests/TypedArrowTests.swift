//
//  TypedArrowTests.swift
//  MarkdownEngine
//
//  Typed arrows: "->" becomes "→" and "<-" becomes "←" as they are typed
//  (nodes-app/Nodes#1186 asked for the left one). Both go through the same
//  interceptor, so both keep the storage form in sync and the keystroke
//  trusted, and neither fires inside code.
//

import AppKit
import SwiftUI
import Testing
@testable import MarkdownEngine

@MainActor
@Suite("Typed arrows")
struct TypedArrowTests {

    /// Editor wired like production, as in InterceptorStorageSyncTests.
    private func makeEditor(text: String) -> (NativeTextView, NativeTextViewCoordinator) {
        _ = NSApplication.shared   // selection-change path reads NSApp.currentEvent
        let textView = NativeTextView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        textView.isEditable = true
        textView.configuration = .default
        let coordinator = NativeTextViewCoordinator(
            text: .constant(text),
            fontName: "SF Pro Text",
            fontSize: 14,
            isWikiLinkActive: .constant(false),
            onLinkClick: nil,
            onInlineSelectionChange: nil
        )
        coordinator.textView = textView
        textView.delegate = coordinator
        textView.string = text
        coordinator.lastSyncedText = text
        coordinator.lastComputedStorage = text
        coordinator.previousDisplayLength = (text as NSString).length
        return (textView, coordinator)
    }

    /// Types `key` at `location` the way a keystroke arrives.
    private func type(_ key: String, at location: Int, in text: String) -> (NativeTextView, NativeTextViewCoordinator) {
        let (tv, coord) = makeEditor(text: text)
        tv.setSelectedRange(NSRange(location: location, length: 0))
        tv.insertText(key, replacementRange: NSRange(location: location, length: 0))
        return (tv, coord)
    }

    // MARK: - Left arrow

    /// The issue's line: "<- use zines?" typed at the start of a line.
    @Test func lessThanDashAtLineStartBecomesALeftArrow() {
        let (tv, coord) = type("-", at: 1, in: "< use zines?")

        #expect(tv.string == "← use zines?")
        #expect(coord.lastComputedStorage == "← use zines?")
        #expect(tv.selectedRange() == NSRange(location: 1, length: 0))
    }

    @Test func lessThanDashMidLineBecomesALeftArrow() {
        let (tv, coord) = type("-", at: 5, in: "abc < def")

        #expect(tv.string == "abc ← def")
        #expect(coord.lastComputedStorage == "abc ← def")
        #expect(coord.debugLastEditWasTrusted == true)
    }

    @Test func leftArrowStaysLiteralInInlineCode() {
        // Caret right after the "<" inside `a < b`.
        let (tv, _) = type("-", at: 6, in: "x `a < b` y")

        #expect(tv.string == "x `a <- b` y")
    }

    @Test func leftArrowStaysLiteralInAFencedCodeBlock() {
        // Caret right after the "<" on the code line.
        let (tv, _) = type("-", at: 7, in: "```\nx < y\n```")

        #expect(tv.string == "```\nx <- y\n```")
    }

    /// "<!--" opens an HTML comment: its second dash follows "-", not "<".
    @Test func anHTMLCommentOpenerIsUntouched() {
        let (tv, _) = type("-", at: 3, in: "<!-")

        #expect(tv.string == "<!--")
    }

    @Test func aDashAfterAnythingElseIsPlain() {
        let (tv, _) = type("-", at: 1, in: "a")

        #expect(tv.string == "a-")
    }

    /// Typing over a selection replaces it; it never builds an arrow.
    @Test func typingADashOverASelectionIsPlain() {
        let (tv, _) = makeEditor(text: "a <x b")
        tv.setSelectedRange(NSRange(location: 3, length: 1))
        tv.insertText("-", replacementRange: NSRange(location: 3, length: 1))

        #expect(tv.string == "a <- b")
    }

    // MARK: - Right arrow, unchanged

    @Test func dashGreaterThanStillBecomesARightArrow() {
        let (tv, coord) = type(">", at: 1, in: "- Posters")

        #expect(tv.string == "→ Posters")
        #expect(coord.lastComputedStorage == "→ Posters")
    }

    @Test func rightArrowStillStaysLiteralInInlineCode() {
        let (tv, _) = type(">", at: 5, in: "x `a- b` y")

        #expect(tv.string == "x `a-> b` y")
    }
}
