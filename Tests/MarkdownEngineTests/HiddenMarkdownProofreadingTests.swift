//
//  HiddenMarkdownProofreadingTests.swift
//  MarkdownEngineTests
//
//  Spelling and grammar marks stay off syntax the styler hides, even when
//  AppKit reports one range that covers hidden and visible text.
//

import AppKit
import SwiftUI
import Testing
@testable import MarkdownEngine

@MainActor
struct HiddenMarkdownProofreadingTests {
    @Test func hidesProofreadingMarksOnlyOnCollapsedSyntax() throws {
        _ = NSApplication.shared
        let source = "Mispelled **wurd** remanes.\n\nEnd"
        let text = source as NSString
        let markedLine = text.range(of: "Mispelled **wurd** remanes.")
        let marker = text.range(of: "**")
        let word = text.range(of: "wurd")
        let caret = NSRange(location: text.range(of: "End").location, length: 0)
        let coordinator = NativeTextViewCoordinator(
            text: .constant(""), fontName: NSFont.systemFont(ofSize: 14).fontName, fontSize: 14,
            isWikiLinkActive: .constant(false), onLinkClick: nil, onInlineSelectionChange: nil
        )
        let editor = NativeTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        let layout = try #require(editor.textLayoutManager)
        let content = try #require(layout.textContentManager)
        coordinator.layoutBridge = LayoutBridge(layout)
        editor.isEditable = true
        editor.delegate = coordinator
        coordinator.textView = editor
        coordinator.rebuildTextStorageAndStyle(editor, from: source, restoring: caret)
        let flags = NSAttributedString.SpellingState.spelling.rawValue | NSAttributedString.SpellingState.grammar.rawValue

        func renderingState(at offset: Int) throws -> Int? {
            let location = try #require(content.location(content.documentRange.location, offsetBy: offset))
            var state: Int?
            layout.enumerateRenderingAttributes(from: location, reverse: false) { _, attributes, range in
                if range.contains(location) { state = attributes[.spellingState] as? Int }
                return false
            }
            return state
        }

        editor.setSpellingState(flags, range: markedLine)
        #expect(try renderingState(at: marker.location) != flags)
        #expect(try renderingState(at: 0) == flags)
        #expect(try renderingState(at: word.location) == flags)
        #expect(try renderingState(at: NSMaxRange(markedLine) - 1) == flags)

        editor.setSelectedRange(NSRange(location: word.location + 1, length: 0))
        #expect(editor.textStorage?.attribute(.spellingState, at: marker.location, effectiveRange: nil) == nil)
        editor.setSpellingState(flags, range: marker)
        #expect(try renderingState(at: marker.location) == flags)

        editor.setSelectedRange(caret)
        #expect(try renderingState(at: marker.location) != flags)
        #expect(editor.string == source)
    }
}
