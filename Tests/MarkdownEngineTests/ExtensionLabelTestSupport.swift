//
//  ExtensionLabelTestSupport.swift
//  MarkdownEngineTests
//
//  Shared support for the extension-label suites: a hosted editor in a
//  borderless window far off screen, a configurable label extension, four
//  starting layouts, the two label rules written out apart from the engine,
//  pixel reading of drawn labels, and emulated mouse gestures. No event is
//  posted and the general pasteboard is never touched.
//
//  No fixed pauses: the harness waits for a condition (the editor is up, the
//  main queue is drained) with a generous deadline, and a wait that runs out is
//  a test failure with its name. `turn()` is one turn of the run loop plus a
//  drain of the main queue. After an AppKit typing undo or redo the test host
//  does not post the did-change notification, so the harness sends it
//  (`appKitUndo`).
//

import AppKit
import SwiftUI
import Testing
@testable import MarkdownEngine

// MARK: - The hosted editor

@MainActor
final class LabelHarness {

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
        let editable: Bool
        var body: some View {
            var config = base
            config.rawSourceMode = model.raw
            return NativeTextViewWrapper(text: $model.text, configuration: config,
                                         documentId: "doc", isEditable: editable)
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

    /// `quiet: false` leaves the text view's checks as the configuration set them.
    init(text: String, raw: Bool, config: MarkdownEditorConfiguration? = nil,
         editable: Bool = true, quiet: Bool = true) {
        _ = NSApplication.shared
        let config = config ?? LabelHarness.quietConfig
        self.model = Model(text: text, raw: raw)
        window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 700, height: 400),
                          styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Host(model: model, base: config, editable: editable))
        window.orderFrontRegardless()
        Self.wait("the editor is up") { [self] in
            guard let tv = textViewIfAny, let coordinator = tv.delegate as? NativeTextViewCoordinator else { return false }
            return coordinator.didInitialFormatting
        }
        drainMainQueue()
        if quiet { quietChecks() }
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

    /// Types `string` one character at a time at the selection.
    func type(_ string: String) {
        for ch in string {
            textView.insertText(String(ch), replacementRange: textView.selectedRange())
        }
    }

    func appKitUndo() {
        textView.undo(nil)
        coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: textView))
    }

    func appKitRedo() {
        textView.redo(nil)
        coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: textView))
    }

    func range(of needle: String) -> NSRange {
        (textView.string as NSString).range(of: needle)
    }

    /// The rect of `range`'s first line in clip-view space, from AppKit's
    /// text-input geometry; nil when it gives none.
    func firstLineRect(_ range: NSRange) -> CGRect? {
        guard let clip = textView.enclosingScrollView?.contentView else { return nil }
        let screen = textView.firstRect(forCharacterRange: range, actualRange: nil)
        guard screen.height > 0 else { return nil }
        return clip.convert(window.convertFromScreen(screen), from: nil)
    }
}

// MARK: - The extension

/// Content attribute the test extension puts on its open spans: whether the span
/// was styled as active. Carries no drawing.
extension NSAttributedString.Key {
    static let labelExtensionTestActive = NSAttributedString.Key("LabelExtensionTestActive")
}

/// A label extension for tests: `[@key]` by default, shown as a label "(Key)".
struct LabelExtension: MarkdownExtension {
    enum Look: Sendable {
        /// The stored text, styled (the default).
        case styled
        /// One piece, "(Content)", at the span's first character.
        case label
        /// Two pieces: "(Content," at offset 0 and " 2020)" just after the open mark.
        case twoPieces
        /// One piece per `@key` (separated by `;`): "(Alpha;" at offset 0, then
        /// "Beta)" at the second key's `@`, so the space before it is the gap.
        case perKey
        /// Nothing at all.
        case hidden
    }

    var id = "test-label"
    var open = "[@"
    var close = "]"
    var look: Look = .label
    var closeMayRecur = false
    var exclusions: ExtensionExclusions = []
    /// The colour of every piece; nil leaves it to the theme.
    var pieceColor: NSColor?
    /// The font of every piece; nil leaves it to the inherited font.
    var pieceFont: NSFont?
    /// When set, decides the presentation instead of `look`.
    var choose: (@Sendable (ExtensionSpanContext) -> ExtensionSpanPresentation)?
    /// When set, the span's content runs; nil gives none.
    var runs: (@Sendable (ExtensionSpanContext) -> [ExtensionContentRun])?
    func contentRuns(for span: ExtensionSpanContext) -> [ExtensionContentRun] { runs?(span) ?? [] }

    var inline: InlineSyntax? {
        InlineSyntax(open: open, close: close, parsesContent: false, closeMayRecurInContent: closeMayRecur)
    }

    func contentAttributes(theme: MarkdownEditorTheme) -> [NSAttributedString.Key: Any] { [:] }

    func contentAttributes(for span: ExtensionSpanContext) -> [NSAttributedString.Key: Any] {
        [.labelExtensionTestActive: span.isActive]
    }

    func html(childrenHTML: String) -> String { childrenHTML }

    func presentation(for span: ExtensionSpanContext) -> ExtensionSpanPresentation {
        if let choose { return choose(span) }
        func piece(_ text: String, _ offset: Int) -> ExtensionLabelPiece {
            ExtensionLabelPiece(text: text, anchorOffset: offset, color: pieceColor, font: pieceFont)
        }
        switch look {
        case .styled:
            return .styled
        case .hidden:
            return .hidden
        case .label:
            return .label([piece(Self.labelText(span.content), 0)])
        case .twoPieces:
            return .label([piece("(\(span.content.capitalized),", 0),
                           piece(" 2020)", (open as NSString).length)])
        case .perKey:
            let keys = Self.keys(span.content)
            let ats = Self.atOffsets(span.text)
            guard keys.count == ats.count, !keys.isEmpty else { return .hidden }
            return .label(keys.enumerated().map { index, key in
                let text = (index == 0 ? "(" : "") + key.capitalized + (index == keys.count - 1 ? ")" : ";")
                return piece(text, index == 0 ? 0 : ats[index])
            })
        }
    }

    /// The single-piece label for `content`: "one" → "(One)".
    static func labelText(_ content: String) -> String { "(\(content.capitalized))" }

    /// "@alpha; @beta" → ["alpha", "beta"].
    static func keys(_ content: String) -> [String] {
        content.split(separator: ";").map { part in
            let key = part.trimmingCharacters(in: .whitespaces)
            return key.hasPrefix("@") ? String(key.dropFirst()) : key
        }
    }

    /// UTF-16 offsets of every `@` in `text`.
    static func atOffsets(_ text: String) -> [Int] {
        let ns = text as NSString
        return (0..<ns.length).filter { ns.character(at: $0) == 0x40 }
    }

    /// The perKey pieces' texts for `content`, in order (for expected values).
    static func perKeyTexts(_ content: String) -> [String] {
        let keys = keys(content)
        return keys.enumerated().map { index, key in
            (index == 0 ? "(" : "") + key.capitalized + (index == keys.count - 1 ? ")" : ";")
        }
    }
}

// MARK: - Checks collected inside a callout, asserted after it

/// Hosted tests run inside `LabelHarness.callout` and assert afterwards; this
/// collects what failed (and how many checks ran, so an empty run is visible).
/// `count` holds only checks that can fail; `verify(minimum:)` is met by
/// nothing else.
struct LabelChecks {
    private(set) var failures: [String] = []
    private(set) var count = 0

    mutating func expect(_ condition: Bool, _ message: @autoclosure () -> String) {
        count += 1
        if !condition { failures.append(message()) }
    }

    /// A check of the test's own set-up that a sound run never fails (the
    /// event state the harness resets, say): recorded when it fails, never
    /// counted toward `minimum`.
    mutating func harness(_ condition: Bool, _ message: @autoclosure () -> String) {
        if !condition { failures.append(message()) }
    }

    /// Asserts in the test: every check passed, and at least `minimum` ran.
    func verify(minimum: Int = 1, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(count >= minimum, "only \(count) checks ran", sourceLocation: sourceLocation)
        #expect(failures.isEmpty, "\(failures.joined(separator: "\n"))", sourceLocation: sourceLocation)
    }
}

/// Attributes at `index`, merged in emission order (a later range wins per
/// key, as `TextStylingService.applyStyledRanges` applies them).
func mergedAttributes(_ styled: [StyledRange], at index: Int) -> [NSAttributedString.Key: Any] {
    var merged: [NSAttributedString.Key: Any] = [:]
    for (range, attributes) in styled where NSLocationInRange(index, range) {
        merged.merge(attributes) { _, new in new }
    }
    return merged
}

func isClear(_ value: Any?) -> Bool {
    guard let color = (value as? NSColor)?.usingColorSpace(.sRGB) else { return false }
    return color.alphaComponent == 0
}

// MARK: - The four layouts

struct LabelLayout: Sendable {
    /// One starting selection; a right-anchored one is made by placing the caret
    /// at the right end and extending leftward.
    struct Start: Sendable, CustomStringConvertible {
        let range: NSRange
        let anchoredRight: Bool
        var description: String {
            range.length == 0 ? "caret \(range.location)"
                : "[\(range.location),\(NSMaxRange(range))]\(anchoredRight ? " ←" : " →")"
        }
    }

    let name: String
    let text: String
    let spans: [NSRange]
    let carets: [Int]
    /// (start, end, anchored left and right?) — false means left-anchored only.
    let selections: [(Int, Int, Bool)]

    var starts: [Start] {
        carets.map { Start(range: NSRange(location: $0, length: 0), anchoredRight: false) }
            + selections.flatMap { lo, hi, both -> [Start] in
                let range = NSRange(location: lo, length: hi - lo)
                return both ? [Start(range: range, anchoredRight: false), Start(range: range, anchoredRight: true)]
                    : [Start(range: range, anchoredRight: false)]
            }
    }

    /// (a) A span in the middle of a sentence.
    static let a = LabelLayout(
        name: "a", text: "Alpha beta [@one] gamma delta.\n\nNext.",
        spans: [NSRange(location: 11, length: 6)],
        carets: [10, 11, 12, 16, 17, 18],
        selections: [(10, 18, true), (12, 18, true)])

    /// (b) Two spans directly side by side.
    static let b = LabelLayout(
        name: "b", text: "Alpha [@one][@two] gamma.",
        spans: [NSRange(location: 6, length: 6), NSRange(location: 12, length: 6)],
        carets: [5, 6, 7, 11, 12, 13, 17, 18, 19],
        selections: [(5, 12, true), (12, 19, true), (5, 19, true)])

    /// (c) A span alone in its paragraph.
    static let c = LabelLayout(
        name: "c", text: "First.\n\n[@one]\n\nLast.",
        spans: [NSRange(location: 8, length: 6)],
        carets: [7, 8, 9, 13, 14, 15],
        selections: [(7, 15, true)])

    /// (d) Spans at the first and the last position of the document.
    static let d = LabelLayout(
        name: "d", text: "[@one] middle text [@two]",
        spans: [NSRange(location: 0, length: 6), NSRange(location: 19, length: 6)],
        carets: [0, 1, 5, 6, 7, 18, 19, 20, 24, 25],
        selections: [(0, 25, true), (5, 20, true), (6, 19, true)])

    static let all = [a, b, c, d]
}

// MARK: - Event state

@MainActor
enum LabelTestEvents {
    /// Makes sure the application object exists. It never touches the event
    /// queue. In the test host, posting events (`NSApp.postEvent`) and
    /// dequeuing them (`NSApp.nextEvent`, also run by AppKit's own
    /// mouse-tracking loop) ended the test process mid-run: the run loop the
    /// async test main runs on returned and `exit` was called, with no crash
    /// report and no summary. Since nothing in these tests dequeues events,
    /// `NSApp.currentEvent` never becomes a mouse drag; key cases check that
    /// with `isDragEvent`.
    static func resetEventState() {
        _ = NSApplication.shared
    }

    /// Whether `NSApp.currentEvent` would make the engine treat a selection
    /// change as a drag in progress.
    static var isDragEvent: Bool {
        let type = NSApp.currentEvent?.type
        return type == .leftMouseDragged || type == .periodic
    }
}

// MARK: - Label helpers on the hosted editor

/// One drawn label piece, in text-view coordinates.
struct DrawnLabel {
    let anchor: NSRange
    let run: ExtensionLabelRun
    let rect: CGRect
    /// The rect of the layout fragment (paragraph) holding it, in text-view coordinates.
    let fragment: CGRect
}

/// RGBA, 0…1, of one rendered pixel.
struct LabelPixel {
    let r, g, b, a: CGFloat
    var brightness: CGFloat { (r + g + b) / 3 }
}

@MainActor
extension LabelHarness {

    /// The quiet engine default with `extensions` registered.
    static func labelConfig(_ extensions: [any MarkdownExtension],
                            readingWidth: CGFloat? = nil) -> MarkdownEditorConfiguration {
        var config = quietConfig
        config.extensions = extensions
        if let readingWidth { config.readingWidth = readingWidth }
        return config
    }

    var storage: NSTextStorage { textView.textStorage! }

    /// Puts the selection at `range` and lets the selection restyle land.
    func place(_ range: NSRange) {
        textView.setSelectedRange(range)
        turn()
    }

    func place(caret: Int) { place(NSRange(location: caret, length: 0)) }

    /// The label run on the character at `index`, if any.
    func labelRun(at index: Int) -> ExtensionLabelRun? {
        storage.attribute(.extensionLabel, at: index, effectiveRange: nil) as? ExtensionLabelRun
    }

    /// Every anchor carrying a label run, in order.
    var labelRuns: [(anchor: NSRange, run: ExtensionLabelRun)] {
        var out: [(NSRange, ExtensionLabelRun)] = []
        storage.enumerateAttribute(.extensionLabel, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            if let run = value as? ExtensionLabelRun { out.append((range, run)) }
        }
        return out
    }

    /// The collapse marker at `index` and the whole range it covers.
    func collapseMarker(at index: Int) -> (marker: ExtensionSpanMarker, range: NSRange)? {
        guard index < storage.length else { return nil }
        var range = NSRange(location: NSNotFound, length: 0)
        guard let marker = storage.attribute(.extensionCollapsible, at: index, longestEffectiveRange: &range,
                                             in: NSRange(location: 0, length: storage.length)) as? ExtensionSpanMarker
        else { return nil }
        return (marker, range)
    }

    /// Every drawn label piece, laid out first, in text-view coordinates.
    func drawnLabels() -> [DrawnLabel] {
        let tv = textView
        guard let tlm = tv.textLayoutManager else { return [] }
        tlm.ensureLayout(for: tlm.documentRange)
        let origin = tv.textContainerOrigin
        var out: [DrawnLabel] = []
        tlm.enumerateTextLayoutFragments(from: tlm.documentRange.location, options: [.ensuresLayout]) { fragment in
            guard let fragment = fragment as? MarkdownTextLayoutFragment else { return true }
            let frame = fragment.layoutFragmentFrame
            for placement in fragment.extensionLabelPlacements(at: frame.origin) {
                out.append(DrawnLabel(anchor: placement.anchor, run: placement.run,
                                      rect: placement.rect.offsetBy(dx: origin.x, dy: origin.y),
                                      fragment: frame.offsetBy(dx: origin.x, dy: origin.y)))
            }
            return true
        }
        return out
    }

    /// The baseline (text-view y) and x of the character at `index`, laid out first.
    func glyphPosition(at index: Int) -> (x: CGFloat, baselineY: CGFloat, fragment: CGRect)? {
        let tv = textView
        guard let tlm = tv.textLayoutManager, let tcm = tlm.textContentManager,
              let location = tcm.location(tlm.documentRange.location, offsetBy: index) else { return nil }
        var found: (CGFloat, CGFloat, CGRect)?
        let origin = tv.textContainerOrigin
        tlm.enumerateTextLayoutFragments(from: location, options: [.ensuresLayout]) { fragment in
            guard let fragment = fragment as? MarkdownTextLayoutFragment,
                  let position = fragment.drawPosition(forDocumentCharAt: index, point: fragment.layoutFragmentFrame.origin)
            else { return false }
            found = (position.x + origin.x, position.baselineY + origin.y,
                     fragment.layoutFragmentFrame.offsetBy(dx: origin.x, dy: origin.y))
            return false
        }
        guard let found else { return nil }
        return (found.0, found.1, found.2)
    }

    /// What the screen's display cycle draws, and nothing more: the window
    /// displays what is marked as needing display, then the Core Animation
    /// commit draws the layers marked as needing it. TextKit 2 draws layout
    /// fragments in layers that are drawn at that commit: straight after a
    /// restyle, `displayIfNeeded` alone left every new label unpainted, and the
    /// commit painted them. Nothing is forced.
    func displayAsTheScreenDoes() {
        window.displayIfNeeded()
        CATransaction.flush()
    }

    /// Every pixel inside `rect` (text-view coordinates), drawn the way the screen draws it.
    func pixels(in rect: CGRect) -> [LabelPixel] {
        let tv = textView
        tv.display()
        let area = rect.integral.intersection(tv.bounds)
        guard !area.isEmpty, let rep = tv.bitmapImageRepForCachingDisplay(in: area) else { return [] }
        tv.cacheDisplay(in: area, to: rep)
        var out: [LabelPixel] = []
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                out.append(LabelPixel(r: c.redComponent, g: c.greenComponent, b: c.blueComponent, a: c.alphaComponent))
            }
        }
        return out
    }
}

/// The text view draws no background (`backgroundColor = .clear`), so ink is
/// what has alpha: the pixels at least this opaque are the drawn glyphs' cores.
func inkPixels(_ pixels: [LabelPixel], minimumAlpha: CGFloat = 0.6) -> [LabelPixel] {
    pixels.filter { $0.a >= minimumAlpha }
}

func meanBrightness(_ pixels: [LabelPixel]) -> CGFloat {
    pixels.isEmpty ? .nan : pixels.map(\.brightness).reduce(0, +) / CGFloat(pixels.count)
}

/// Width of `text` in `font`, measured by AppKit directly (not the engine's cache).
func measuredWidth(_ text: String, _ font: NSFont) -> CGFloat {
    (text as NSString).size(withAttributes: [.font: font]).width
}

// MARK: - The two rules (storage edits, control editor, rule checks)

/// Records every character edit the storage processes, with its exact range in
/// the text before the edit. Observes the storage's will-process notification
/// (before AppKit's attribute fixing widens the edited range to the paragraph)
/// rather than becoming its delegate, so the engine's own delegate stays.
@MainActor
final class StorageEditRecorder {
    struct Edit: Equatable, CustomStringConvertible {
        /// The replaced range, in the text before the edit.
        let preRange: NSRange
        /// The length of what replaced it.
        let replacementLength: Int
        var description: String { "\(preRange)→\(replacementLength)" }
    }

    private(set) var edits: [Edit] = []
    private var token: NSObjectProtocol?

    init(_ storage: NSTextStorage) {
        token = NotificationCenter.default.addObserver(forName: NSTextStorage.willProcessEditingNotification,
                                                       object: storage, queue: nil) { [weak self] note in
            guard let storage = note.object as? NSTextStorage,
                  storage.editedMask.contains(.editedCharacters) else { return }
            let range = storage.editedRange
            let edit = Edit(preRange: NSRange(location: range.location, length: range.length - storage.changeInLength),
                            replacementLength: range.length)
            MainActor.assumeIsolated { self?.edits.append(edit) }
        }
    }

    func stop() {
        if let token { NotificationCenter.default.removeObserver(token) }
        token = nil
    }
}

/// A marked span as the tests see it: its range and whether it is `.hidden`
/// (or a `.styled` span whose marks shrink).
struct TestMarkedSpan: Equatable, CustomStringConvertible {
    let range: NSRange
    let isHidden: Bool
    var shrunkMarks = false
    var description: String {
        "[\(range.location),\(NSMaxRange(range)))\(isHidden ? " hidden" : "")\(shrunkMarks ? " shrunk marks" : "")"
    }
}

/// The edge rule, written out apart from the engine: a span is open for
/// a selection whose start lies in [L.loc, L.max] (the end only when the
/// character before it is not a line break); read-only opens nothing.
func specIsCollapsed(_ span: NSRange, under selection: NSRange, text: NSString, editable: Bool = true) -> Bool {
    guard editable else { return true }
    let c = selection.location
    if c >= span.location && c < NSMaxRange(span) { return false }
    if c == NSMaxRange(span), span.length > 0 {
        let last = text.character(at: c - 1)
        return last == 0x0A || last == 0x0D
    }
    return true
}

/// Rule 1, written out apart from the engine: an
/// end strictly inside a span collapsed under the new selection snaps to the
/// span's start when it moved down, otherwise to its end.
func specClamp(_ proposed: NSRange, from old: NSRange, spans: [NSRange], text: NSString) -> NSRange {
    guard proposed.length > 0 else { return proposed }
    let end = NSMaxRange(proposed)
    for span in spans where span.location < end && end < NSMaxRange(span)
        && specIsCollapsed(span, under: proposed, text: text) {
        let newEnd = end < NSMaxRange(old) ? span.location : NSMaxRange(span)
        return NSRange(location: proposed.location, length: newEnd - proposed.location)
    }
    return proposed
}

/// Rule 2 for a `.shrunkMarks` span, whose stored text is on
/// screen: only its marker characters (drawn in the hidden-marker font before
/// the edit) count. For label and hidden spans every character counts.
struct ShrunkMarkRule {
    /// The `.shrunkMarks` spans.
    let spans: [NSRange]
    /// The characters drawn in the hidden-marker font.
    let markers: IndexSet

    /// Whether changing `range` changes a character of `span` that counts.
    func counts(_ span: NSRange, _ range: NSRange) -> Bool {
        guard spans.contains(span) else { return true }
        let overlap = NSIntersectionRange(span, range)
        return overlap.length > 0 && markers.intersects(integersIn: overlap.location..<NSMaxRange(overlap))
    }
}

/// Rule 2 between two texts: the edit (the changed region, aligned both ways
/// round runs of equal characters) changes no span of `collapsed` in part —
/// it leaves each alone or covers it whole, and inserts nothing strictly inside.
/// With `rule`, a partial change of a `.shrunkMarks` span that
/// changes none of its marker characters is allowed.
func specRule2Holds(before: String, collapsed: [NSRange], after: String, rule: ShrunkMarkRule? = nil) -> Bool {
    let a = Array(before.utf16), b = Array(after.utf16)
    if a == b { return true }
    func region(prefixFirst: Bool) -> (lo: Int, hi: Int) {
        var p = 0, s = 0
        if prefixFirst {
            while p < a.count, p < b.count, a[p] == b[p] { p += 1 }
            while s < a.count - p, s < b.count - p, a[a.count - 1 - s] == b[b.count - 1 - s] { s += 1 }
        } else {
            while s < a.count, s < b.count, a[a.count - 1 - s] == b[b.count - 1 - s] { s += 1 }
            while p < a.count - s, p < b.count - s, a[p] == b[p] { p += 1 }
        }
        return (p, a.count - s)
    }
    func allowed(_ r: (lo: Int, hi: Int)) -> Bool {
        collapsed.allSatisfy { span in
            if r.hi == r.lo { return !(r.lo > span.location && r.lo < NSMaxRange(span)) }
            let overlap = min(r.hi, NSMaxRange(span)) - max(r.lo, span.location)
            if overlap <= 0 { return true }
            if r.lo <= span.location && r.hi >= NSMaxRange(span) { return true }
            return rule.map { !$0.counts(span, NSRange(location: r.lo, length: r.hi - r.lo)) } ?? false
        }
    }
    return allowed(region(prefixFirst: true)) || allowed(region(prefixFirst: false))
}

/// Just enough of a drag for the text view's drop: a pasteboard, a point in
/// window coordinates, a source and an operation mask.
final class LabelFakeDrag: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    let draggingLocation: NSPoint
    let draggingDestinationWindow: NSWindow?
    let draggingSource: Any?
    let draggingSourceOperationMask: NSDragOperation
    init(_ pasteboard: NSPasteboard, at location: NSPoint, in window: NSWindow?,
         source: Any? = nil, mask: NSDragOperation = .copy) {
        draggingPasteboard = pasteboard
        draggingLocation = location
        draggingDestinationWindow = window
        draggingSource = source
        draggingSourceOperationMask = mask
    }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSequenceNumber: Int { 7 }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?,
                                classes classArray: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
}

@MainActor
enum LabelKillRing {
    /// Seeds AppKit's kill ring with `word` by ⌃K (delete to end of paragraph)
    /// in a scratch text view that is never in a window. No pasteboard involved.
    static func seed(_ word: String = "killed") {
        let scratch = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 40))
        scratch.string = word
        scratch.setSelectedRange(NSRange(location: 0, length: 0))
        scratch.deleteToEndOfParagraph(nil)
    }
}

@MainActor
extension LabelHarness {

    /// The control editor: the same engine editor and text with no extension, in
    /// its own borderless window at (-30000, -30000).
    static func control(_ text: String) -> LabelHarness {
        LabelHarness(text: text, raw: false, config: quietConfig)
    }

    /// Every marked span in the text, whole, in order.
    var markedSpans: [TestMarkedSpan] {
        var out: [TestMarkedSpan] = []
        let length = storage.length
        var index = 0
        while index < length {
            var range = NSRange(location: NSNotFound, length: 0)
            let value = storage.attribute(.extensionCollapsible, at: index, longestEffectiveRange: &range,
                                          in: NSRange(location: 0, length: length))
            if let marker = value as? ExtensionSpanMarker {
                out.append(TestMarkedSpan(range: range, isHidden: marker.isHidden, shrunkMarks: marker.kind == .shrunkMarks))
            }
            index = max(index + 1, NSMaxRange(range))
        }
        return out
    }

    /// The marked spans the spec's edge rule closes for the selection now.
    var specCollapsedSpans: [NSRange] {
        let text = textView.string as NSString
        let selection = textView.selectedRange()
        return markedSpans.map(\.range).filter {
            specIsCollapsed($0, under: selection, text: text, editable: textView.isEditable)
        }
    }

    /// Whether `span` is drawn collapsed now: an anchor carries a label run, or
    /// (hidden, or shrunk marks) its first character has the hidden-marker font.
    func isDrawnCollapsed(_ span: TestMarkedSpan) -> Bool {
        if span.isHidden || span.shrunkMarks {
            let font = storage.attribute(.font, at: span.range.location, effectiveRange: nil) as? NSFont
            return (font?.pointSize ?? 99) <= coordinator.configuration.markers.hiddenMarkerFontSize + 0.001
        }
        return labelRuns.contains { NSIntersectionRange($0.anchor, span.range).length > 0 }
    }

    /// Rule 1, read from the marker and the drawn state: no selection end lies
    /// strictly inside a span that the edge rule closes or that is drawn closed.
    /// One check per non-empty selected range. A caret adds none: by the edge
    /// rule it opens any span it is inside (whether the drawing agrees is
    /// `checkDrawnMatchesRule`'s check).
    func checkRule1(_ checks: inout LabelChecks, _ context: @autoclosure () -> String) {
        let text = textView.string as NSString
        for value in textView.selectedRanges {
            let range = value.rangeValue
            guard range.length > 0 else { continue }
            let end = NSMaxRange(range)
            let inside = markedSpans.first { $0.range.location < end && end < NSMaxRange($0.range) }
            let violated = inside.map {
                specIsCollapsed($0.range, under: range, text: text, editable: textView.isEditable) || isDrawnCollapsed($0)
            } ?? false
            checks.expect(!violated,
                          "rule 1: end \(end) of \(range) strictly inside collapsed span \(inside?.description ?? "") (\(context()))")
        }
    }

    /// Rule 2 between `before` (with the spans collapsed then) and the text now;
    /// `rule` is read before the edit.
    func checkRule2(before: String, collapsed: [NSRange], _ checks: inout LabelChecks,
                    _ context: @autoclosure () -> String, rule: ShrunkMarkRule? = nil) {
        let after = textView.string
        checks.expect(specRule2Holds(before: before, collapsed: collapsed, after: after, rule: rule),
                      "rule 2: the edit changed part of collapsed span \(collapsed) (\(context())): \(before.debugDescription) → \(after.debugDescription)")
    }

    /// Rule 2's shrunk-marks refinement as the text stands now.
    func shrunkMarkRule() -> ShrunkMarkRule {
        let limit = coordinator.configuration.markers.hiddenMarkerFontSize + 0.001
        var markers = IndexSet()
        storage.enumerateAttribute(.font, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            if let font = value as? NSFont, font.pointSize <= limit {
                markers.insert(integersIn: range.location..<NSMaxRange(range))
            }
        }
        return ShrunkMarkRule(spans: markedSpans.filter(\.shrunkMarks).map(\.range), markers: markers)
    }

    /// The drawn state agrees with the edge rule for every marked span.
    func checkDrawnMatchesRule(_ checks: inout LabelChecks, _ context: @autoclosure () -> String) {
        let text = textView.string as NSString
        let selection = textView.selectedRange()
        for span in markedSpans {
            let expected = specIsCollapsed(span.range, under: selection, text: text, editable: textView.isEditable)
            checks.expect(isDrawnCollapsed(span) == expected,
                          "drawn state of \(span) is \(isDrawnCollapsed(span) ? "collapsed" : "open"), the edge rule says \(expected ? "collapsed" : "open") for \(selection) (\(context()))")
        }
    }

    /// Sends a responder command as a key binding would.
    func command(_ selector: Selector) {
        textView.doCommand(by: selector)
    }

    /// The body font size, read from a plain character of the text.
    func bodyFontSize(at index: Int) -> CGFloat {
        (storage.attribute(.font, at: index, effectiveRange: nil) as? NSFont)?.pointSize ?? 0
    }
}

// MARK: - Emulated mouse gestures

@MainActor
extension LabelHarness {

    /// A click at `point` (text-view coordinates), emulated through the calls
    /// AppKit's click makes, with no events: the hit test
    /// (`characterIndexForInsertion(at:)`), the word (2) or paragraph (3) range
    /// for a multiple click, or, extending (⇧-click), the range from the end of
    /// the selection away from the click; then the selection set while still
    /// selecting, and once more on release; then the engine's own after-click
    /// step, the one `mouseDown` calls (`finishLabelClick`): no travel, ⇧ when
    /// extending, no link navigated.
    func emulateClick(at point: NSPoint, clickCount: Int = 1, extending: Bool = false) {
        let tv = textView
        let labelTarget = tv.labelClickTarget(at: point)
        let index = tv.characterIndexForInsertion(at: point)
        var range = NSRange(location: index, length: 0)
        if clickCount == 2 {
            range = tv.selectionRange(forProposedRange: range, granularity: .selectByWord)
        } else if clickCount >= 3 {
            range = tv.selectionRange(forProposedRange: range, granularity: .selectByParagraph)
        }
        if extending {
            let selection = tv.selectedRange()
            let middle = selection.location + selection.length / 2
            range = index < middle
                ? NSRange(location: index, length: NSMaxRange(selection) - index)
                : NSRange(location: selection.location, length: max(0, index - selection.location))
        }
        // The click count `mouseDown` records while AppKit tracks the click.
        tv.labelTrackingClickCount = clickCount
        tv.setSelectedRange(range, affinity: .downstream, stillSelecting: true)
        tv.setSelectedRange(tv.selectedRange(), affinity: .downstream, stillSelecting: false)
        tv.labelTrackingClickCount = 0
        tv.finishLabelClick(target: labelTarget, travel: 0, modifiers: extending ? [.shift] : [],
                            clickCount: clickCount, linkNavigated: false)
    }

    /// Makes the layout start `start`: a caret or left-anchored range directly; a
    /// right-anchored one by the caret at its right end and ⇧← to its left end.
    /// The clamp may change a start whose end lies inside a collapsed span; the
    /// caller checks rule 1 on what results.
    func apply(_ start: LabelLayout.Start) {
        guard start.anchoredRight, start.range.length > 0 else {
            place(start.range)
            return
        }
        place(caret: NSMaxRange(start.range))
        for _ in 0..<(start.range.length * 3) where textView.selectedRange().location > start.range.location {
            command(#selector(NSResponder.moveLeftAndModifySelection(_:)))
        }
        turn()
    }
}
