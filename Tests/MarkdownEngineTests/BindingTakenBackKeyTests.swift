//
//  BindingTakenBackKeyTests.swift
//  MarkdownEngineTests
//
//  The editor writes the binding one main-queue turn after a change, and used to
//  compare each change with the last text it had written. A key and its
//  Backspace (or undo) handled before the first write ran: the second change
//  matched the last written text, was not written, and the queued write then
//  left the deleted key in the embedder's document.
//

import AppKit
import SwiftUI
import Testing
@testable import MarkdownEngine

@MainActor
@Suite("The binding follows a key that is taken back at once", .serialized)
struct BindingTakenBackKeyTests {

    nonisolated static let start = "Alpha beta."

    /// The embedder's document.
    @MainActor
    private final class Document {
        var text = BindingTakenBackKeyTests.start
    }

    @MainActor
    private static func editor(_ document: Document, raw: Bool) -> (NativeTextView, NativeTextViewCoordinator, NSWindow) {
        _ = NSApplication.shared
        let textView = NativeTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        textView.isEditable = true
        textView.allowsUndo = true
        var configuration = MarkdownEditorConfiguration.default
        configuration.rawSourceMode = raw
        textView.configuration = configuration
        let coordinator = NativeTextViewCoordinator(
            text: Binding(get: { document.text }, set: { document.text = $0 }),
            fontName: "SF Pro Text", fontSize: 14,
            isWikiLinkActive: .constant(false), onLinkClick: nil, onInlineSelectionChange: nil)
        coordinator.configuration = configuration
        coordinator.textView = textView
        textView.delegate = coordinator
        textView.string = start
        coordinator.lastSyncedText = start
        coordinator.lastComputedStorage = start
        coordinator.previousDisplayLength = (start as NSString).length
        let window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 600, height: 400),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(textView)
        window.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: (start as NSString).length, length: 0))
        MainRunLoop.spin(0.02)
        return (textView, coordinator, window)
    }

    private enum Way: CaseIterable { case backspace, undo }

    private static func run(_ way: Way, raw: Bool) -> (shown: String, bound: String) {
        let document = Document()
        let (textView, coordinator, window) = editor(document, raw: raw)
        defer {
            window.orderOut(nil)
            window.close()
        }
        // No run-loop turn between the two: the first write is still queued.
        textView.insertText("z", replacementRange: textView.selectedRange())
        switch way {
        case .backspace: textView.deleteBackward(nil)
        case .undo:
            textView.undo(nil)
            // The app's key window posts this after an undo; the test host does
            // not (as in `UndoRandomWalkTests`).
            coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: textView))
        }
        MainRunLoop.spin(0.1)
        return withExtendedLifetime(coordinator) { (textView.string, document.text) }
    }

    @Test("typed then deleted with Backspace before the write", arguments: [false, true])
    func backspace(raw: Bool) async {
        let result = await MainRunLoop.callout { Self.run(.backspace, raw: raw) }
        #expect(result.shown == Self.start)
        #expect(result.bound == Self.start)
    }

    @Test("typed then undone before the write", arguments: [false, true])
    func undo(raw: Bool) async {
        let result = await MainRunLoop.callout { Self.run(.undo, raw: raw) }
        #expect(result.shown == Self.start)
        #expect(result.bound == Self.start)
    }

    /// Writing Tools keep their session open after a panel result, and typing
    /// during it reaches the binding through this call.
    @Test("the Writing Tools write follows a change taken back before it ran")
    func writingToolsSync() async {
        let bound = await MainRunLoop.callout { () -> String in
            let document = Document()
            let (textView, coordinator, window) = Self.editor(document, raw: false)
            defer {
                window.orderOut(nil)
                window.close()
            }
            textView.string = Self.start + "z"
            coordinator.syncBindingDuringWritingTools(textView)
            textView.string = Self.start
            coordinator.syncBindingDuringWritingTools(textView)
            MainRunLoop.spin(0.1)
            return document.text
        }
        #expect(bound == Self.start)
    }
}
