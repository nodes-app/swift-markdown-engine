//
//  ModeSwitchTests.swift
//  MarkdownEngineTests
//
//  Switching `rawSourceMode` with `modeSwitchKeepsPlace` on (wiki links off):
//  undo and redo survive the switch, typing on each side of it is its own undo
//  step, an undo or redo in one mode of an edit made in the other carries the
//  current mode's styling, the selection and the line at the top stay, keys
//  typed just before the switch are kept and the switch is an attribute-only
//  edit. With the setting off, or wiki links on, the switch rebuilds as before.
//  `wikiLinksEnabled` off: the text shown is the text saved.
//
//  Every editor sits in a borderless window far off screen; no pasteboard is
//  read or written. No fixed pauses: the harness waits for conditions.
//

import AppKit
import SwiftUI
import Testing
@testable import MarkdownEngine

@MainActor
private final class SwitchEditor {

    final class Model: ObservableObject {
        @Published var text: String
        @Published var raw: Bool
        init(text: String, raw: Bool) {
            self.text = text
            self.raw = raw
        }
    }

    struct Host: View {
        @ObservedObject var model: Model
        let base: MarkdownEditorConfiguration
        var body: some View {
            var config = base
            config.rawSourceMode = model.raw
            return NativeTextViewWrapper(text: $model.text, configuration: config, documentId: "doc")
        }
    }

    /// The default with every automatic text check off.
    nonisolated static func config(keepsPlace: Bool = true, wiki: Bool = false) -> MarkdownEditorConfiguration {
        var config = MarkdownEditorConfiguration.default
        config.spellChecking = SpellCheckingPolicy(continuousSpellChecking: false, grammarChecking: false,
                                                   automaticSpellingCorrection: false,
                                                   automaticQuoteSubstitution: false)
        config.wikiLinksEnabled = wiki
        config.modeSwitchKeepsPlace = keepsPlace
        return config
    }

    let model: Model
    let window: NSWindow

    init(_ text: String, raw: Bool = false, config: MarkdownEditorConfiguration = SwitchEditor.config()) {
        _ = NSApplication.shared
        model = Model(text: text, raw: raw)
        window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 700, height: 400),
                          styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Host(model: model, base: config))
        window.orderFrontRegardless()
        wait("the editor is up") {
            (self.find(self.window.contentView)?.delegate as? NativeTextViewCoordinator)?.didInitialFormatting == true
        }
        drain()
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
    }

    func close() {
        window.orderOut(nil)
        window.contentView = NSView()
        window.close()
    }

    private func find(_ root: NSView?) -> NativeTextView? {
        guard let root else { return nil }
        if let scrollView = root as? NSScrollView, let textView = scrollView.nativeTextView { return textView }
        for sub in root.subviews {
            if let found = find(sub) { return found }
        }
        return nil
    }

    var textView: NativeTextView { find(window.contentView)! }
    var coordinator: NativeTextViewCoordinator { textView.delegate as! NativeTextViewCoordinator }
    var undoManager: UndoManager { textView.undoManager! }
    var storage: NSTextStorage { textView.textStorage! }
    var flips: Int { coordinator.modeSwitch.flipCount }

    func wait(_ what: String, until condition: () -> Bool) {
        let deadline = Date(timeIntervalSinceNow: 10)
        while !condition() {
            guard Date() < deadline else {
                Issue.record("timed out waiting for: \(what)")
                return
            }
            autoreleasepool { _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005)) }
        }
    }

    /// Runs the run loop until a block queued now has run.
    func drain() {
        final class Flag { var isSet = false }
        let flag = Flag()
        DispatchQueue.main.async { flag.isSet = true }
        wait("the main queue drained") { flag.isSet }
    }

    func turn() {
        _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.001))
        drain()
    }

    /// The mode changes in the model, then SwiftUI's update pass runs.
    func flip() {
        model.raw.toggle()
        wait("the mode switch") {
            self.coordinator.configuration.rawSourceMode == self.model.raw && self.coordinator.didInitialFormatting
        }
        drain()
    }

    func range(of needle: String) -> NSRange { (textView.string as NSString).range(of: needle) }

    func place(_ location: Int, length: Int = 0) {
        textView.setSelectedRange(NSRange(location: location, length: length))
    }

    func type(_ string: String) {
        for character in string {
            textView.insertText(String(character), replacementRange: textView.selectedRange())
        }
    }

    /// The test host posts no did-change notification after an AppKit undo, so it is sent here.
    func undo() {
        textView.undo(nil)
        coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: textView))
        turn()
    }

    func redo() {
        textView.redo(nil)
        coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: textView))
        turn()
    }

    /// The top of the line holding `offset`, relative to the top of the visible
    /// area, read from AppKit's text-input geometry and not from the code under
    /// test. nil when the line is off screen.
    func lineBelowTop(_ offset: Int) -> CGFloat? {
        guard let scrollView = textView.enclosingScrollView else { return nil }
        let screen = textView.firstRect(forCharacterRange: NSRange(location: offset, length: 1), actualRange: nil)
        guard screen.height > 0 else { return nil }
        let clip = scrollView.contentView
        let line = clip.convert(window.convertFromScreen(screen), from: nil)
        return line.minY - (clip.bounds.minY + scrollView.contentInsets.top)
    }
}

private func inserting(_ insert: String, at location: Int, in text: String) -> String {
    (text as NSString).replacingCharacters(in: NSRange(location: location, length: 0), with: insert)
}

private let smallText = "# Title\n\nFirst paragraph with **bold** words.\n\nSecond paragraph ends here.\n"

@MainActor
@Suite("Mode switch keeps undo, caret and place", .serialized)
struct ModeSwitchTests {

    @Test("both switches are off by default")
    func defaults() {
        #expect(MarkdownEditorConfiguration.default.wikiLinksEnabled)
        #expect(!MarkdownEditorConfiguration.default.modeSwitchKeepsPlace)
    }

    @Test("type, switch, then undo and redo cross the switch", arguments: [false, true])
    func undoRedoAcrossSwitch(startRaw: Bool) async {
        await MainRunLoop.callout {
            let editor = SwitchEditor(smallText, raw: startRaw)
            defer { editor.close() }
            let at = editor.range(of: "Second").location
            editor.place(at)
            editor.type("123")
            editor.turn()
            let typed = inserting("123", at: at, in: smallText)
            editor.flip()
            #expect(editor.flips == 1)
            #expect(editor.textView.string == typed)
            #expect(editor.undoManager.canUndo)
            editor.undo()
            #expect(editor.textView.string == smallText)
            editor.redo()
            #expect(editor.textView.string == typed)
            #expect(editor.model.text == typed)
        }
    }

    @Test("the switch ends the typing undo step", arguments: [false, true])
    func switchEndsTheTypingUndoStep(startRaw: Bool) async {
        await MainRunLoop.callout {
            let editor = SwitchEditor(smallText, raw: startRaw)
            defer { editor.close() }
            let at = editor.range(of: "Second").location
            editor.place(at)
            editor.type("12")
            editor.turn()
            editor.flip()
            editor.type("345")
            editor.turn()
            #expect(editor.textView.string == inserting("12345", at: at, in: smallText))
            editor.undo()
            #expect(editor.textView.string == inserting("12", at: at, in: smallText))
            editor.undo()
            #expect(editor.textView.string == smallText)
        }
    }

    @Test("an undo of an edit made in the other mode takes the current mode's styling", arguments: [false, true])
    func undoneEditTakesCurrentModeStyling(editRaw: Bool) async {
        let original = "Intro words.\n\n# Heading Two\n\nSome **bold** words.\n\nLast paragraph.\n"
        await MainRunLoop.callout {
            let editor = SwitchEditor(original, raw: editRaw)
            defer { editor.close() }
            editor.place((original as NSString).length)
            let heading = editor.range(of: "# Heading Two\n\n")
            editor.textView.insertText("", replacementRange: heading)
            editor.turn()
            editor.flip()
            editor.undo()
            #expect(editor.textView.string == original)

            // The oracle: a fresh editor with the same text, mode and caret.
            let oracle = SwitchEditor(original, raw: !editRaw)
            defer { oracle.close() }
            oracle.place(editor.textView.selectedRange().location, length: editor.textView.selectedRange().length)
            let at = editor.range(of: "Heading").location
            let mine = editor.storage.attribute(.font, at: at, effectiveRange: nil) as? NSFont
            let fresh = oracle.storage.attribute(.font, at: at, effectiveRange: nil) as? NSFont
            #expect(mine == fresh)
        }
    }

    @Test("the selection and the line at the top are kept, both ways", arguments: [false, true])
    func selectionAndTopLineKept(startRaw: Bool) async {
        var document = ""
        for i in 0..<300 {
            if i % 6 == 0 { document += "## Section \(i / 6)\n\n" }
            document += "Paragraph \(i) with plain words that fill the document so that it wraps onto another line.\n\n"
        }
        let text = document
        await MainRunLoop.callout {
            let editor = SwitchEditor(text, raw: startRaw)
            defer { editor.close() }
            let anchor = editor.range(of: "Paragraph 150 ").location
            editor.place(anchor + 20, length: 12)
            let scrollView = editor.textView.enclosingScrollView!
            if let top = editor.coordinator.lineTop(at: anchor, in: editor.textView) {
                scrollView.contentView.scroll(to: NSPoint(x: 0, y: floor(top - scrollView.contentInsets.top)))
                scrollView.reflectScrolledClipView(scrollView.contentView)
            }
            editor.drain()
            #expect(editor.lineBelowTop(anchor).map { abs($0) <= 1 } == true)
            let selection = editor.textView.selectedRange()
            for _ in 0..<2 {
                editor.flip()
                #expect(editor.textView.selectedRange() == selection)
                #expect(editor.lineBelowTop(anchor).map { abs($0) <= 1 } == true,
                        "the line that was at the top is \(String(describing: editor.lineBelowTop(anchor))) pt below it")
            }
        }
    }

    @Test("keys typed just before the switch, their binding writes still queued, are kept", arguments: [false, true])
    func typingJustBeforeTheSwitchIsKept(startRaw: Bool) async {
        await MainRunLoop.callout {
            let editor = SwitchEditor(smallText, raw: startRaw)
            defer { editor.close() }
            let at = editor.range(of: "Second").location
            editor.place(at)
            editor.type("abcde")
            editor.flip()
            editor.turn()
            let expected = inserting("abcde", at: at, in: smallText)
            #expect(editor.textView.string == expected)
            #expect(editor.model.text == expected)
        }
    }

    @Test("text an input method still holds is committed by the switch and saved", arguments: [false, true])
    func compositionIsCommitted(startRaw: Bool) async {
        await MainRunLoop.callout {
            let editor = SwitchEditor(smallText, raw: startRaw)
            defer { editor.close() }
            let at = editor.range(of: "Second").location
            editor.place(at)
            editor.textView.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0),
                                          replacementRange: NSRange(location: at, length: 0))
            #expect(editor.textView.hasMarkedText())
            editor.flip()
            editor.turn()
            #expect(!editor.textView.hasMarkedText())
            #expect(editor.textView.string == inserting("ni", at: at, in: smallText))
            #expect(editor.model.text == inserting("ni", at: at, in: smallText))
        }
    }

    @Test("the switch edits attributes only: no text change is reported")
    func switchIsAttributeOnly() async {
        await MainRunLoop.callout {
            final class Record {
                var masks: [NSTextStorageEditActions] = []
                var textChanges = 0
            }
            let editor = SwitchEditor(smallText)
            defer { editor.close() }
            let record = Record()
            let center = NotificationCenter.default
            let tokens = [
                center.addObserver(forName: NSTextStorage.didProcessEditingNotification,
                                   object: editor.storage, queue: nil) { note in
                    if let storage = note.object as? NSTextStorage { record.masks.append(storage.editedMask) }
                },
                center.addObserver(forName: NSText.didChangeNotification, object: editor.textView, queue: nil) { _ in
                    record.textChanges += 1
                },
            ]
            defer { tokens.forEach { center.removeObserver($0) } }
            editor.flip()
            editor.flip()
            #expect(editor.flips == 2)
            #expect(!record.masks.isEmpty)
            #expect(record.masks.allSatisfy { $0 == .editedAttributes })
            #expect(record.textChanges == 0)
        }
    }

    @Test("with the setting off, or wiki links on, the switch rebuilds and drops the undo stack",
          arguments: [(keepsPlace: false, wiki: false), (keepsPlace: true, wiki: true), (keepsPlace: false, wiki: true)])
    func otherwiseTheSwitchRebuilds(keepsPlace: Bool, wiki: Bool) async {
        await MainRunLoop.callout {
            let editor = SwitchEditor(smallText, config: SwitchEditor.config(keepsPlace: keepsPlace, wiki: wiki))
            defer { editor.close() }
            editor.place(editor.range(of: "Second").location)
            editor.type("123")
            editor.turn()
            #expect(editor.undoManager.canUndo)
            editor.flip()
            editor.turn()
            #expect(editor.flips == 0)
            #expect(!editor.undoManager.canUndo)
        }
    }
}

@MainActor
@Suite("Wiki links off shows the saved text", .serialized)
struct WikiLinksDisabledTests {

    private static let stored = "See [[Note|abc-123]] here.\n"

    @Test("the stored text is shown and saved byte for byte, in both modes")
    func shownIsSaved() async {
        await MainRunLoop.callout {
            let editor = SwitchEditor(Self.stored, config: SwitchEditor.config(keepsPlace: false))
            defer { editor.close() }
            #expect(editor.textView.string == Self.stored)
            editor.place((Self.stored as NSString).length)
            editor.type("x")
            editor.turn()
            #expect(editor.model.text == Self.stored + "x")
            editor.flip()
            #expect(editor.textView.string == Self.stored + "x")
        }
    }

    // With bracket pairing off, only the wiki collapse can add the closing pair.
    @Test("typing [[ gets no wiki collapse")
    func noWikiCollapse() async {
        await MainRunLoop.callout {
            for (wiki, expected) in [(true, "[[]]"), (false, "[[")] {
                var config = SwitchEditor.config(keepsPlace: false, wiki: wiki)
                config.lists.autoClosePairsEnabled = false
                let editor = SwitchEditor("", config: config)
                defer { editor.close() }
                editor.place(0)
                editor.type("[[")
                editor.turn()
                #expect(editor.textView.string == expected)
            }
        }
    }

    @Test("an inserted fragment and a copied range keep the stored form")
    func insertionAndCopyKeepStoredForm() async {
        await MainRunLoop.callout {
            let editor = SwitchEditor("", config: SwitchEditor.config(keepsPlace: false))
            defer { editor.close() }
            editor.coordinator.applyInlineReplacement(
                InlineReplacementRequest(
                    documentId: "doc",
                    selection: WikiLinkSelection(displayRange: NSRange(location: 0, length: 0),
                                                 storageRange: nil, placeholder: ""),
                    storageFragment: "[[Note|abc-123]]",
                    isImageEmbedMode: false),
                to: editor.textView)
            editor.turn()
            #expect(editor.textView.string == "[[Note|abc-123]]")
            #expect(editor.textView.selectedRange() == NSRange(location: 16, length: 0))
            #expect(editor.textView.storageMarkdown(in: NSRange(location: 0, length: 16)) == "[[Note|abc-123]]")
            editor.textView.insertStorageMarkdown(" [[Two|def]]", replacing: NSRange(location: 16, length: 0),
                                                  actionName: "Paste")
            editor.turn()
            #expect(editor.model.text == "[[Note|abc-123]] [[Two|def]]")
        }
    }
}
