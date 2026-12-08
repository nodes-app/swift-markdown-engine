//
//  EditorHandleTestSupport.swift
//  MarkdownEngineTests
//
//  A hosted editor with an `EditorHandle`, in a borderless window far off
//  screen, for the EditorHandle* suites. Every test
//  runs its editor inside `HandleHarness.callout` (a `MainRunLoop.callout` that
//  also fails the test when a condition wait timed out) and checks its results
//  after.
//
//  No fixed pauses: the harness waits for a condition (the editor is up, a
//  rebuild is done, the main queue is drained) with a generous deadline, and a
//  wait that runs out is a test failure with its name. `turn()` is one turn of
//  the run loop plus a drain of the main queue, so the next action follows at
//  once, as a person's next key would. Typing goes through `insertText`. After
//  an AppKit typing undo or redo the test host does not post the did-change
//  notification, so the harness sends it (`appKitUndo`); the handle's own undo
//  posts it itself.
//

import AppKit
import SwiftUI
import Testing
@testable import MarkdownEngine

@MainActor
final class HandleHarness {

    final class Model: ObservableObject {
        @Published var text: String
        @Published var raw: Bool
        @Published var documentId: String
        /// The handle the wrapper is given; nil gives it none.
        @Published var handle: EditorHandle?
        init(text: String, raw: Bool, documentId: String, handle: EditorHandle?) {
            self.text = text
            self.raw = raw
            self.documentId = documentId
            self.handle = handle
        }
    }

    struct Host: View {
        @ObservedObject var model: Model
        let base: MarkdownEditorConfiguration
        let editable: Bool
        var body: some View {
            var config = base
            config.rawSourceMode = model.raw
            return NativeTextViewWrapper(text: $model.text, configuration: config,
                                         documentId: model.documentId, isEditable: editable,
                                         handle: model.handle)
        }
    }

    /// The engine default with every automatic text check off.
    static var quietConfig: MarkdownEditorConfiguration {
        var config = MarkdownEditorConfiguration.default
        config.spellChecking = SpellCheckingPolicy(continuousSpellChecking: false, grammarChecking: false,
                                                   automaticSpellingCorrection: false,
                                                   automaticQuoteSubstitution: false)
        return config
    }

    // MARK: - Condition waits

    /// Names of the waits that ran out in the current callout.
    private static var waitFailures: [String] = []

    /// `MainRunLoop.callout`, then a check that no condition wait inside it ran out.
    static func callout<T>(_ body: @escaping @MainActor () -> T,
                           sourceLocation: SourceLocation = #_sourceLocation) async -> T {
        let (value, failures) = await MainRunLoop.callout { () -> (T, [String]) in
            let saved = waitFailures
            waitFailures = []
            let value = body()
            let failures = waitFailures
            waitFailures = saved
            return (value, failures)
        }
        #expect(failures.isEmpty, "condition waits ran out: \(failures)", sourceLocation: sourceLocation)
        return value
    }

    /// Turns the run loop until `condition` holds. After a generous deadline it
    /// gives up and records `what`, which fails the test (`callout`).
    @discardableResult
    static func wait(_ what: String, timeout: TimeInterval = 10, until condition: () -> Bool) -> Bool {
        let deadline = Date(timeIntervalSinceNow: timeout)
        while !condition() {
            if Date() >= deadline {
                waitFailures.append(what)
                return false
            }
            autoreleasepool { _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005)) }
        }
        return true
    }

    // MARK: - The editor

    let model: Model
    let window: NSWindow

    /// The handle the wrapper has now. Tests that take it away keep their own reference.
    var handle: EditorHandle { model.handle! }

    /// `attachHandle: false` mounts the editor with no handle (`handle` is then
    /// set on `model` later).
    init(text: String, raw: Bool, config: MarkdownEditorConfiguration? = nil,
         handle: EditorHandle? = nil, attachHandle: Bool = true, editable: Bool = true, documentId: String = "doc") {
        _ = NSApplication.shared
        let config = config ?? HandleHarness.quietConfig
        let handle = attachHandle ? (handle ?? EditorHandle()) : nil
        self.model = Model(text: text, raw: raw, documentId: documentId, handle: handle)
        window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 700, height: 400),
                          styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Host(model: model, base: config, editable: editable))
        window.orderFrontRegardless()
        Self.wait("the editor is up") { [self] in
            guard let tv = textViewIfAny, let coordinator = tv.delegate as? NativeTextViewCoordinator else { return false }
            return coordinator.didInitialFormatting && (handle?.isAttached ?? true)
        }
        drainMainQueue()
        quietChecks()
    }

    func quietChecks() {
        guard let tv = textViewIfAny else { return }
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.isGrammarCheckingEnabled = false
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticDataDetectionEnabled = false
        tv.isAutomaticLinkDetectionEnabled = false
    }

    func close() {
        window.orderOut(nil)
        window.contentView = NSView()
        window.close()
    }

    var textViewIfAny: NativeTextView? { Self.findTextView(window.contentView) }
    var textView: NativeTextView { textViewIfAny! }
    var coordinator: NativeTextViewCoordinator { textView.delegate as! NativeTextViewCoordinator }
    var undoManager: UndoManager { textView.undoManager! }

    static func findTextView(_ root: NSView?) -> NativeTextView? {
        guard let root else { return nil }
        if let sv = root as? NSScrollView, let tv = sv.nativeTextView { return tv }
        for sub in root.subviews {
            if let found = findTextView(sub) { return found }
        }
        return nil
    }

    /// One run-loop turn, then the main queue drained (binding writes land).
    func turn() {
        _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.001))
        drainMainQueue()
    }

    /// Runs the run loop until a block queued now has run: deterministic, not a pause.
    func drainMainQueue() {
        final class Flag { var isSet = false }
        let flag = Flag()
        DispatchQueue.main.async { flag.isSet = true }
        Self.wait("the main queue drained") { flag.isSet }
    }

    /// Waits until the editor has rebuilt for the model's current mode and
    /// document (a SwiftUI update pass), then drains the reports it deferred.
    func waitForRebuild(_ what: String) {
        Self.wait(what) { [self] in
            guard let tv = textViewIfAny, let coordinator = tv.delegate as? NativeTextViewCoordinator else { return false }
            return coordinator.configuration.rawSourceMode == model.raw
                && coordinator.documentId == model.documentId
                && coordinator.didInitialFormatting
        }
        drainMainQueue()
    }

    /// Types `string` one character at a time at the selection.
    func type(_ string: String) {
        for ch in string {
            textView.insertText(String(ch), replacementRange: textView.selectedRange())
        }
    }

    /// Deletes the `length` characters before the caret, as Backspace would.
    func backspace(at location: Int, length: Int = 1) {
        textView.insertText("", replacementRange: NSRange(location: location - length, length: length))
    }

    func appKitUndo() {
        textView.undo(nil)
        coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: textView))
    }

    func appKitRedo() {
        textView.redo(nil)
        coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: textView))
    }

    /// The handle's own undo and redo post the did-change notification themselves.
    func handleUndo() { textView.undo(nil) }
    func handleRedo() { textView.redo(nil) }

    var utf16: [UInt16] { Array(textView.string.utf16) }

    /// The headings a whole-document block parse of the current text gives.
    var referenceHeadings: [EditorHeading] {
        let text = textView.string
        return EditorHandle.headings(from: BlockParser.computeBlocks(text), in: text as NSString)
    }

    func range(of needle: String) -> NSRange {
        (textView.string as NSString).range(of: needle)
    }

    // MARK: - Geometry, measured apart from the handle

    /// The rect of `range`'s first line in clip-view space, from AppKit's
    /// text-input geometry (`firstRect(forCharacterRange:)`, in screen space,
    /// converted back through the window): independent of the handle's own
    /// layout-fragment arithmetic, header band and container origin.
    func firstLineRect(_ range: NSRange) -> CGRect? {
        guard let clip = textView.enclosingScrollView?.contentView else { return nil }
        let screen = textView.firstRect(forCharacterRange: range, actualRange: nil)
        guard screen.height > 0 else { return nil }
        let inWindow = window.convertFromScreen(screen)
        return clip.convert(inWindow, from: nil)
    }

    /// The rect of the layout fragment (paragraph) holding `offset`, in
    /// clip-view space, laid out first. Unlike `firstLineRect`, this works for
    /// text outside the visible area: AppKit's text-input geometry gives no rect
    /// there. For placing a scroll and sizing a fixture, never for deciding
    /// whether something is on screen (that stays with `firstLineRect`).
    func fragmentRect(at offset: Int) -> CGRect? {
        let tv = textView
        guard let tlm = tv.textLayoutManager, let tcm = tlm.textContentManager,
              let clip = tv.enclosingScrollView?.contentView,
              let location = tcm.location(tlm.documentRange.location, offsetBy: offset) else { return nil }
        var frame: CGRect?
        tlm.enumerateTextLayoutFragments(from: location, options: [.ensuresLayout]) { fragment in
            frame = fragment.layoutFragmentFrame
            return false
        }
        guard let frame else { return nil }
        let origin = tv.textContainerOrigin
        return clip.convert(frame.offsetBy(dx: origin.x, dy: origin.y), from: tv)
    }

    /// The visible part of the clip view (its bounds without the content insets).
    var visibleClipRect: CGRect {
        let scrollView = textView.enclosingScrollView!
        let bounds = scrollView.contentView.bounds
        let insets = scrollView.contentInsets
        return CGRect(x: bounds.minX, y: bounds.minY + insets.top,
                      width: bounds.width, height: bounds.height - insets.top - insets.bottom)
    }

    /// Whether `range`'s first line lies wholly inside the visible area.
    func isOnScreen(_ range: NSRange) -> Bool {
        guard let rect = firstLineRect(range) else { return false }
        let visible = visibleClipRect
        return rect.minY >= visible.minY - 0.5 && rect.maxY <= visible.maxY + 0.5
    }
}

enum HandleFixtures {
    static let existingHeading = "## Existing"
    static let lineA = "Line A to move."
    static let lineB = "Line B target."
    static let middle = "Middle paragraph that nothing should restyle."

    /// About `total` characters: a heading and a bold run near the top, line A
    /// near the top, a middle paragraph about halfway to B, line B 100,000
    /// characters below A, then filler and a last line.
    static func document(total: Int = 120_000, distance: Int = 100_000) -> String {
        var s = "\(existingHeading)\n\nSome **bold** words to compare against.\n\n\(lineA)\n\n"
        let aLocation = (s as NSString).range(of: lineA).location
        var i = 0
        var placedMiddle = false
        while (s as NSString).length < aLocation + distance {
            if !placedMiddle, (s as NSString).length >= aLocation + distance / 2 {
                s += "\(middle)\n\n"
                placedMiddle = true
            }
            s += "Paragraph \(i) with plain words that fill the document so that it is long enough.\n\n"
            i += 1
        }
        s += "\(lineB)\n\n"
        while (s as NSString).length < total {
            s += "Paragraph \(i) with plain words that fill the document so that it is long enough.\n\n"
            i += 1
        }
        s += "The end.\n"
        return s
    }
}
