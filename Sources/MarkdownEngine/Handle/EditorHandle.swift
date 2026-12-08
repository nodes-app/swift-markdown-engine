//
//  EditorHandle.swift
//  MarkdownEngine
//
//  The embedder's handle on one editor, the same in rich text and in raw source
//  mode: the text, the selection, scrolling and the
//  visible range (`EditorHandle+Viewport.swift`), a replacement at one or several
//  places as one undo step, the document's undo manager, the clipboard cut, copy
//  and paste use, and the document's headings.
//
//  Pass one to `NativeTextViewWrapper(..., handle:)`. When the wrapper drops the handle, or gives its
//  editor another one, the handle is detached: it reads as empty, and its
//  setters, `scroll` and `replace` do nothing.
//
//  Ranges are UTF-16 offsets into the text the view shows (`text`). In rich text
//  mode that is the display form, where `[[Name|id]]` shows as `[[Name]]`; in raw
//  source mode it is the stored text.
//
//  Reports. Edits, selection moves and the handle's own scrolls report
//  synchronously, in the same run-loop turn as the change; a grouped replace or
//  a scroll reports the visible range once, at its end. Reports that start
//  inside a SwiftUI update (a document rebuild, a mode flip), a clip-view frame
//  change or a clip-view bounds change (any scroll that is not the handle's own)
//  are sent on the next turn, with the value as it is then, so a consumer may
//  write @Observable state from them. Every report is dropped when it repeats
//  the value delivered last. The heading report fires when the sequence of
//  (level, title) pairs changes; ranges that only shift do not report, so read
//  current ranges from `headings`. A mode flip can move ranges without a report.
//
//  The grouped replace, its undo and its redo publish no `onTextMutation`: an
//  app that mirrors edits must take these from its own `replace` call, or read
//  `text` after an undo or redo.
//
//  A consumer must not edit the text from inside a report (`onSelectionChange`
//  fires in the middle of a keystroke): dispatch such an edit to the main queue.
//

import AppKit

/// One ATX heading (`# Title`) of the document, as the editor's block list sees it.
public struct EditorHeading: Equatable, Sendable {
    /// 1 to 6: the number of `#` marks.
    public let level: Int
    /// The heading's line, without its line break.
    public let range: NSRange
    /// The heading's content: the text after the `#` marks and the spaces that
    /// follow them, without trailing spaces or a closing `#` sequence.
    public let title: String

    /// Creates a heading value.
    public init(level: Int, range: NSRange, title: String) {
        self.level = level
        self.range = range
        self.title = title
    }
}

/// A handle on one live editor, for an app that has to reach into it: an outline,
/// a table of contents, find and replace, a command that moves a section.
///
/// Create one, keep it, and pass it to ``NativeTextViewWrapper``. It works in rich
/// text and in raw source mode. While no editor holds it, it reads as empty and
/// its setters, ``scroll(to:position:)`` and
/// ``replace(_:actionName:selectionAfter:)`` do nothing.
///
/// Ranges are UTF-16 offsets into ``text``, the text the view shows. In rich text
/// mode a wiki link shows as `[[Name]]` without its id.
///
/// Edits, selection moves and the handle's own scrolls report in the same
/// run-loop turn. Reports that start in a SwiftUI update (a document or mode
/// switch) or in a scroll the handle did not make arrive on the next turn. A
/// report that repeats the last value delivered is dropped.
///
/// Do not edit the text from inside one of the handle's reports (the selection
/// report fires in the middle of a keystroke): dispatch such an edit to the main
/// queue.
@MainActor
public final class EditorHandle {

    /// Where ``scroll(to:position:)`` puts a range.
    public enum ScrollPosition: Sendable {
        /// The range's first line at the top of the visible area.
        case top
        /// The range's first line in the middle of the visible area.
        case center
        /// No move when the range is already on screen; otherwise the nearest
        /// edge. A range taller than the visible area goes to the top.
        case visible
    }

    /// One place to replace: `range` in the text before the call, and its new text.
    public struct Replacement: Equatable, Sendable {
        /// UTF-16 range in the text before the call; length 0 inserts.
        public var range: NSRange
        /// The text to put there; empty deletes.
        public var text: String

        /// Creates one replacement.
        public init(range: NSRange, text: String) {
            self.range = range
            self.text = text
        }
    }

    /// What `replace` did. Every case but `.applied` changed nothing: not the
    /// text, not the selection, not the undo stack, not an open composition.
    public enum ReplaceResult: Equatable, Sendable {
        /// Done. When every replacement equals the text already there, the
        /// text and the undo stack are left alone and only the selection moves.
        case applied
        /// The handle is not attached to an editor.
        case notAttached
        /// The editor is read-only.
        case notEditable
        /// An inline Writing Tools rewrite is showing. AppKit replays its ranges
        /// over the text when the session ends, so an edit now would corrupt it.
        case writingToolsActive
        /// No replacements were given.
        case noReplacements
        /// A range lies outside the text.
        case rangeOutOfBounds
        /// Two ranges overlap, or an insertion falls inside another range.
        case overlappingRanges
        /// `selectionAfter` lies outside the text the replacement produces.
        case selectionOutOfBounds
    }

    /// One edit of a grouped change: a range in the text before it, and what goes there.
    struct GroupedEdit {
        let range: NSRange
        let content: NSAttributedString
    }

    private struct HeadingKey: Equatable {
        let level: Int
        let title: String
    }

    weak var textView: NativeTextView?
    weak var coordinator: NativeTextViewCoordinator?
    /// The pasteboard set through `pasteboard`; nil means the system one.
    private var customPasteboard: NSPasteboard?
    /// True while a grouped edit runs on the attached editor: selection changes
    /// AppKit makes inside it are passing values, not selections.
    var isApplyingEdit = false
    private var lastDeliveredSelection: NSRange?
    private var selectionDeliveryPending = false
    private var deliveredHeadingKeys: [HeadingKey]?
    private var headingsDeliveryPending = false
    /// Visible-range state (`EditorHandle+Viewport.swift`).
    var lastDeliveredVisibleRange: NSRange?
    var visibleRangeDeliveryPending = false
    /// Above zero while the handle's own scroll or grouped edit runs: the
    /// visible range is reported once, when the last of them ends.
    var visibleRangeHolds = 0
    /// Measure-and-place passes the last `scroll` took. For tests.
    var lastScrollPasses = 0

    /// Creates a handle that no editor holds yet.
    public init() {}

    // MARK: - Attachment

    /// Whether the handle is attached to a live editor.
    public var isAttached: Bool {
        textView != nil && coordinator?.editorHandle === self
    }

    /// Called by the wrapper when it creates the text view, and again on an
    /// update pass when the handle or the text view changed.
    func attach(textView: NativeTextView, coordinator: NativeTextViewCoordinator, resync: Bool) {
        if let old = self.coordinator, old !== coordinator, old.editorHandle === self {
            old.editorHandle = nil
        }
        if let oldView = self.textView, oldView !== textView {
            oldView.pasteboardOverride = nil
        }
        if let other = coordinator.editorHandle, other !== self {
            other.detach()
        }
        self.textView = textView
        self.coordinator = coordinator
        coordinator.editorHandle = self
        textView.pasteboardOverride = customPasteboard
        // Raw mode without a handle never updates this; the first key after
        // the attach must see the true length.
        coordinator.previousDisplayLength = (textView.string as NSString).length
        lastDeliveredSelection = nil
        deliveredHeadingKeys = nil
        guard resync else { return }
        // A re-attach outside a rebuild: read the current block list (a cache
        // hit when nothing changed since the last parse) and report it later.
        let parsed = coordinator.parsedDocument(for: textView.string)
        blocksDidChange(parsed.blocks, text: textView.string as NSString, deferReport: true)
        refreshVisibleRange(deferReport: true)
    }

    /// Called when the wrapper drops the handle or gives its editor another
    /// one. The handle then acts as not attached.
    func detach() {
        if let coordinator, coordinator.editorHandle === self {
            coordinator.editorHandle = nil
        }
        if let textView, textView.pasteboardOverride === customPasteboard {
            textView.pasteboardOverride = nil
        }
        textView = nil
        coordinator = nil
    }

    /// The text view, while the handle is attached to it.
    var attachedTextView: NativeTextView? {
        isAttached ? textView : nil
    }

    // MARK: - Text and selection

    /// The text the view shows, read on demand. Empty when not attached.
    public var text: String { attachedTextView?.string ?? "" }

    /// The selection. Setting it clamps to the text and reports through
    /// `onSelectionChange`. Not attached: reads empty, and setting does nothing.
    public var selectedRange: NSRange {
        get { attachedTextView?.selectedRange() ?? NSRange(location: 0, length: 0) }
        set {
            guard let tv = attachedTextView else { return }
            let length = tv.textStorage?.length ?? 0
            let location = newValue.location == NSNotFound ? length : min(max(newValue.location, 0), length)
            let end = min(max(location + max(newValue.length, 0), location), length)
            tv.setSelectedRange(NSRange(location: location, length: end - location))
        }
    }

    /// Fires when the selection changes, in both modes. Repeated values are dropped.
    public var onSelectionChange: ((NSRange) -> Void)?

    /// Entry points the engine calls (the coordinator is not main-actor
    /// isolated, but runs on the main thread). Same for `blocksDidChange` and
    /// `refreshVisibleRange`.
    nonisolated func selectionDidChange(_ range: NSRange, deferReport: Bool = false, duringRebuild: Bool = false) {
        MainActor.assumeIsolated {
            selectionDidChangeOnMain(range, deferReport: deferReport, duringRebuild: duringRebuild)
        }
    }

    private func selectionDidChangeOnMain(_ range: NSRange, deferReport: Bool, duringRebuild: Bool) {
        guard !isApplyingEdit else { return }
        if !duringRebuild, coordinator?.isRebuildingDocument == true { return }
        guard deferReport else {
            deliverSelection(range)
            return
        }
        guard !selectionDeliveryPending else { return }
        selectionDeliveryPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.selectionDeliveryPending = false
            // The selection as it is now, not as it was when the report started.
            guard let tv = self.attachedTextView else { return }
            self.deliverSelection(tv.selectedRange())
        }
    }

    private func deliverSelection(_ range: NSRange) {
        guard range != lastDeliveredSelection else { return }
        lastDeliveredSelection = range
        onSelectionChange?(range)
    }

    // MARK: - Viewport (`EditorHandle+Viewport.swift`)

    /// The character range on screen, from the first visible line to the end of
    /// the last, in both modes.
    public internal(set) var visibleRange = NSRange(location: 0, length: 0)

    /// Fires when `visibleRange` changes.
    public var onVisibleRangeChange: ((NSRange) -> Void)?

    // MARK: - Undo and clipboard

    /// The shown document's own undo manager (the one ⌘Z uses). Never a new one.
    public var undoManager: UndoManager? { attachedTextView?.undoManager }

    /// The pasteboard the editor's cut, copy and paste use: the system one by
    /// default. Kept on the handle and applied to every editor it attaches to.
    ///
    /// With another one set, the editor never reads or writes the selection on
    /// the system pasteboard; drag and drop is unchanged. Cut is then the
    /// engine's copy followed by an undoable delete.
    public var pasteboard: NSPasteboard {
        get { customPasteboard ?? .general }
        set {
            customPasteboard = newValue === NSPasteboard.general ? nil : newValue
            attachedTextView?.pasteboardOverride = customPasteboard
        }
    }

    // MARK: - Headings

    /// The document's headings, current after every edit, in both modes.
    public private(set) var headings: [EditorHeading] = []

    /// Fires when the sequence of (level, title) pairs changes.
    public var onHeadingsChange: (([EditorHeading]) -> Void)?

    nonisolated func blocksDidChange(_ blocks: [Block], text: NSString, deferReport: Bool = false) {
        MainActor.assumeIsolated {
            blocksDidChangeOnMain(blocks, text: text, deferReport: deferReport)
        }
    }

    private func blocksDidChangeOnMain(_ blocks: [Block], text: NSString, deferReport: Bool) {
        headings = Self.headings(from: blocks, in: text)
        guard deferReport else {
            deliverHeadings()
            return
        }
        guard !headingsDeliveryPending else { return }
        headingsDeliveryPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.headingsDeliveryPending = false
            self.deliverHeadings()
        }
    }

    private func deliverHeadings() {
        let keys = headings.map { HeadingKey(level: $0.level, title: $0.title) }
        guard keys != deliveredHeadingKeys else { return }
        deliveredHeadingKeys = keys
        onHeadingsChange?(headings)
    }

    /// Level and title of each `.heading` block, read off its line as CommonMark
    /// reads an ATX heading: optional indent, the `#` marks, the spaces after
    /// them, then the content up to the line break, without trailing spaces or
    /// tabs and without a closing `#` sequence (one preceded by a space or tab,
    /// or making up the whole content).
    nonisolated static func headings(from blocks: [Block], in text: NSString) -> [EditorHeading] {
        var result: [EditorHeading] = []
        let hash: unichar = 0x23, space: unichar = 0x20, tab: unichar = 0x09
        for block in blocks where block.kind == .heading {
            let start = block.range.location
            var end = min(NSMaxRange(block.range), text.length)
            while end > start, text.character(at: end - 1) == 0x0A || text.character(at: end - 1) == 0x0D {
                end -= 1
            }
            let lineEnd = end
            var i = start
            while i < end, text.character(at: i) == space || text.character(at: i) == tab { i += 1 }
            var level = 0
            while i < end, text.character(at: i) == hash { level += 1; i += 1 }
            while i < end, text.character(at: i) == space { i += 1 }
            var contentEnd = end
            func trimTrailingBlanks() {
                while contentEnd > i, text.character(at: contentEnd - 1) == space || text.character(at: contentEnd - 1) == tab {
                    contentEnd -= 1
                }
            }
            trimTrailingBlanks()
            var closing = contentEnd
            while closing > i, text.character(at: closing - 1) == hash { closing -= 1 }
            if closing < contentEnd,
               closing == i || text.character(at: closing - 1) == space || text.character(at: closing - 1) == tab {
                contentEnd = closing
                trimTrailingBlanks()
            }
            let title = text.substring(with: NSRange(location: i, length: contentEnd - i))
            result.append(EditorHeading(level: level,
                                        range: NSRange(location: start, length: lineEnd - start),
                                        title: title))
        }
        return result
    }

    // MARK: - Grouped replacement

    /// Replaces one or several ranges as ONE undo step named `actionName`, then
    /// puts the selection at `selectionAfter` (in the text after the change) and
    /// scrolls it into view. ⌘Z restores the text exactly and the selection held
    /// before the call; ⇧⌘Z replays both. Styling and the heading list are redone
    /// at each changed place, not over everything between them. The undo step
    /// belongs to the text view: it works after the handle is gone.
    ///
    /// Wiki links (rich text mode): ranges and new text are in the display form,
    /// which carries no ids. A link no range touches keeps its id, and undo gives
    /// every replaced link its id back. A link written by a replacement has no id,
    /// even when its name was copied from a link that had one.
    ///
    /// The replace, its undo and its redo call no `onTextMutation`.
    ///
    /// Ranges are in the text before the call and must not overlap. Several
    /// insertions at one location go in the order given; an insertion at the
    /// start of a replaced range goes before its replacement.
    @discardableResult
    public func replace(_ replacements: [Replacement], actionName: String, selectionAfter: NSRange) -> ReplaceResult {
        guard let tv = attachedTextView, let coordinator, let storage = tv.textStorage else { return .notAttached }
        guard tv.isEditable else { return .notEditable }
        if coordinator.isWritingToolsActive, !coordinator.writingToolsEditIsFinal(tv) { return .writingToolsActive }
        guard !replacements.isEmpty else { return .noReplacements }
        let length = storage.length
        for r in replacements {
            guard r.range.location != NSNotFound, r.range.location >= 0, r.range.length >= 0,
                  NSMaxRange(r.range) <= length else { return .rangeOutOfBounds }
        }
        let ordered = Self.ordered(replacements)
        for (a, b) in zip(ordered, ordered.dropFirst()) where NSMaxRange(a.range) > b.range.location {
            return .overlappingRanges
        }
        let postLength = ordered.reduce(length) { $0 + ($1.text as NSString).length - $1.range.length }
        guard selectionAfter.location != NSNotFound, selectionAfter.location >= 0, selectionAfter.length >= 0,
              NSMaxRange(selectionAfter) <= postLength else { return .selectionOutOfBounds }

        // Nothing would change: no edit and no undo step (⌘Z would seem to do
        // nothing). Compared unit for unit, not by Unicode equivalence.
        let current = storage.mutableString
        if ordered.allSatisfy({ current.substring(with: $0.range).utf16.elementsEqual($0.text.utf16) }) {
            tv.setSelectedRange(selectionAfter)
            scroll(to: selectionAfter, position: .visible)
            return .applied
        }

        // Forward call only — never on the undo or redo path: commit a
        // composition (no typing lost), drop a stack recorded on text replaced
        // from outside, and close the open typing group.
        if tv.hasMarkedText() { coordinator.commitComposition(in: tv) }
        coordinator.validateUndoBaseline(tv)
        tv.breakUndoCoalescing()

        let attributes = coordinator.baseTypingAttributesForGroupedEdit()
        let edits = ordered.map {
            GroupedEdit(range: $0.range, content: NSAttributedString(string: $0.text, attributes: attributes))
        }
        Self.apply(edits, to: tv, selectionBefore: tv.selectedRange(), selectionAfter: selectionAfter,
                   actionName: actionName, restoringLinks: nil)
        return .applied
    }

    /// Ascending by location; at one location insertions first, then input order.
    private static func ordered(_ replacements: [Replacement]) -> [Replacement] {
        replacements.enumerated().sorted { a, b in
            if a.element.range.location != b.element.range.location {
                return a.element.range.location < b.element.range.location
            }
            let aInsert = a.element.range.length == 0, bInsert = b.element.range.length == 0
            if aInsert != bInsert { return aInsert }
            return a.offset < b.offset
        }.map(\.element)
    }

    /// The grouped edit itself, shared by the forward call, its undo and its
    /// redo. `edits` are ascending and non-overlapping, in the current text.
    /// The text view records no undo of its own (no should-change call); this
    /// registers the reverse edit against the text view it edited, which
    /// registers the redo when it runs. Both selections are the ones the
    /// forward call saw, never the one live when ⌘Z is pressed. Reports go to
    /// whatever handle is attached to that text view then, if any.
    /// `restoringLinks` is nil on the forward call; undo and redo pass the
    /// wiki-link map of the text they bring back.
    static func apply(_ edits: [GroupedEdit], to tv: NativeTextView,
                      selectionBefore: NSRange, selectionAfter: NSRange, actionName: String,
                      restoringLinks: [WikiLinkService.RangeKey: WikiLinkService.LinkMetadata]?) {
        guard let coordinator = tv.delegate as? NativeTextViewCoordinator,
              let storage = tv.textStorage else { return }
        // Undo and redo replay ranges recorded on the text as it was. When it
        // was replaced in a way the baseline check did not see (an app calling
        // the undo manager directly), refuse rather than crash or corrupt it.
        let length = storage.length
        guard edits.allSatisfy({ $0.range.location >= 0 && NSMaxRange($0.range) <= length }) else { return }
        let handle = coordinator.editorHandle.flatMap { $0.textView === tv ? $0 : nil }

        var shift = 0
        var postRanges: [NSRange] = []
        var reverse: [GroupedEdit] = []
        for edit in edits {
            let post = NSRange(location: edit.range.location + shift, length: edit.content.length)
            postRanges.append(post)
            // Attributed, so an undo over a link brings back its id as well.
            reverse.append(GroupedEdit(range: post, content: storage.attributedSubstring(from: edit.range)))
            shift += edit.content.length - edit.range.length
        }

        handle?.isApplyingEdit = true
        handle?.visibleRangeHolds += 1
        // Bookkeeping BEFORE the storage edit: AppKit runs the selection handler
        // inside endEditing, and it must already see this edit.
        coordinator.beginGroupedEdit(
            preEditText: storage.mutableString,
            edits: edits.map { ($0.range, $0.content.string) },
            postEditRanges: postRanges
        )
        let linksBefore = coordinator.wikiLinkMetadata
        coordinator.wikiLinkMetadata = restoringLinks ?? coordinator.wikiLinkMetadata(after: edits)
        coordinator.isProgrammaticEdit = true
        storage.beginEditing()
        for edit in edits.reversed() {
            storage.replaceCharacters(in: edit.range, with: edit.content)
        }
        storage.endEditing()
        let finalLength = storage.length
        let location = min(selectionAfter.location, finalLength)
        let selection = NSRange(location: location, length: min(selectionAfter.length, finalLength - location))
        tv.setSelectedRange(selection)
        tv.didChangeText()
        coordinator.isProgrammaticEdit = false

        if let undoManager = tv.undoManager {
            undoManager.registerUndo(withTarget: tv) { tv in
                MainActor.assumeIsolated {
                    EditorHandle.apply(reverse, to: tv, selectionBefore: selection,
                                       selectionAfter: selectionBefore, actionName: actionName,
                                       restoringLinks: linksBefore)
                }
            }
            undoManager.setActionName(actionName)
        }
        tv.breakUndoCoalescing()
        if let handle {
            handle.isApplyingEdit = false
            handle.scroll(to: selection, position: .visible)
            handle.releaseVisibleRangeHold()
            handle.selectionDidChange(tv.selectedRange())
        } else {
            scrollIntoPlace(selection, position: .visible, in: tv)
        }
    }
}
