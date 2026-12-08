//
//  NativeTextViewCoordinator+LabelGuard.swift
//  MarkdownEngine
//
//  The two rules that keep a collapsed extension span (one shown as
//  a label, or hidden; see `ExtensionSpanPresentation.swift`) whole while its stored
//  text is out of sight:
//
//  1. No selection ends strictly inside a collapsed span (the clamp). It runs
//     in the will-change-selection delegate method, which covers keys, the
//     mouse, `setSelectedRange` and the handle's setter; during a drag also in
//     `NativeTextView.setSelectedRanges(_:affinity:stillSelecting:)`; on the range
//     AppKit sets as a mouse gesture ends (`clampRelease`); and as
//     a backstop after every text change and after every undo and redo.
//  2. No edit changes part of a collapsed span (the edit guard, called from
//     `shouldChangeTextIn`). An insertion inside goes to the nearer edge, a
//     deletion that runs into one is clipped to the part outside it, and any
//     other partial overlap is refused with no change. Find's handlers, which
//     skip that delegate, ask the same predicate (`replaceableFindMatches`,
//     `prepareLabelReplace`). Of a `.shrunkMarks` span, whose
//     stored text is on screen, only its marker characters count for rule 2
//     (`changesMarkerCharacter`).
//
//  "Collapsed under a selection S": the span carries `.extensionCollapsible` and
//  the engine's edge rule (`MarkdownASTStyler.Ctx.isActive`) leaves it closed
//  for S — S's start is outside [L.loc, L.max]. Everything reads the marker,
//  which only a `.label` or `.hidden` presentation writes, or a
//  `.styled` one with marker runs, whose marks shrink under the same rule: with
//  no extension, or a `.styled` one without marker runs, there is no marker and
//  every path below is a no-op.
//

import AppKit
import Foundation

/// One marked extension span, whole.
struct ExtensionMarkedSpan: Equatable {
    let range: NSRange
    let kind: ExtensionSpanMarker.Kind
    var isHidden: Bool { kind == .hidden }

    init(range: NSRange, kind: ExtensionSpanMarker.Kind) {
        self.range = range
        self.kind = kind
    }

    init(range: NSRange, isHidden: Bool) {
        self.init(range: range, kind: isHidden ? .hidden : .label)
    }
}

enum ExtensionLabelRules {

    /// Every marked span that `range` touches (one character beyond each end
    /// included, so an insertion point at an edge finds its span), whole.
    /// With no marker in the window it reads only the attribute runs there:
    /// the longest effective range, which walks every run sharing the value
    /// (with no extension, the whole document), is taken for a marker only.
    static func markedSpans(in storage: NSAttributedString, around range: NSRange) -> [ExtensionMarkedSpan] {
        let length = storage.length
        guard length > 0 else { return [] }
        let lo = max(0, min(range.location, length) - 1)
        let hi = min(length, NSMaxRange(range) + 1)
        guard hi > lo else { return [] }
        var spans: [ExtensionMarkedSpan] = []
        var index = lo
        while index < hi {
            var effective = NSRange(location: NSNotFound, length: 0)
            if let marker = storage.attribute(.extensionCollapsible, at: index, effectiveRange: &effective) as? ExtensionSpanMarker {
                effective = wholeSpan(at: index, in: storage)
                spans.append(ExtensionMarkedSpan(range: effective, kind: marker.kind))
            }
            index = max(index + 1, NSMaxRange(effective))
        }
        return spans
    }

    /// The characters of `storage`, read in place. Reading `string` from Swift
    /// copies the whole document (it bridges the storage's mutable string), so
    /// the paths that run on every key read the text through this instead.
    static func characters(of storage: NSAttributedString) -> NSString {
        (storage as? NSMutableAttributedString)?.mutableString ?? (storage.string as NSString)
    }

    /// The marked span holding `index` strictly inside (`L.loc < index < L.max`).
    static func spanStrictlyContaining(_ index: Int, in storage: NSAttributedString) -> ExtensionMarkedSpan? {
        guard index > 0, index < storage.length,
              let marker = storage.attribute(.extensionCollapsible, at: index, effectiveRange: nil) as? ExtensionSpanMarker
        else { return nil }
        let whole = wholeSpan(at: index, in: storage)
        guard whole.location < index, index < NSMaxRange(whole) else { return nil }
        return ExtensionMarkedSpan(range: whole, kind: marker.kind)
    }

    /// The whole range of the marker at `index`: a span's text can be several
    /// attribute runs (bold inside it, the label run on its anchor).
    private static func wholeSpan(at index: Int, in storage: NSAttributedString) -> NSRange {
        var whole = NSRange(location: NSNotFound, length: 0)
        _ = storage.attribute(.extensionCollapsible, at: index, longestEffectiveRange: &whole,
                              in: NSRange(location: 0, length: storage.length))
        return whole
    }

    /// The edge rule: is `span` closed for `selection`? (Read-only shows every
    /// span closed, as the styler does with no caret.)
    static func isCollapsed(_ span: NSRange, under selection: NSRange, in text: NSString, editable: Bool) -> Bool {
        guard editable else { return true }
        let caret = selection.location
        if caret >= span.location, caret < NSMaxRange(span) { return false }
        guard span.length > 0, caret == NSMaxRange(span), caret <= text.length else { return true }
        let last = text.character(at: caret - 1)
        return last == 0x0A || last == 0x0D
    }

    /// Rule 1 for one proposed range. `old` gives the direction each end moved
    /// in: an end that moved down snaps to the span's start, any other to its
    /// end. While dragging, a span drawn collapsed counts as collapsed whatever
    /// the edge rule says (the restyle waits for the release), and the start
    /// snaps out of one too. A double or triple click
    /// (`multiClick`) on a `.shrunkMarks` span, whose keys are on screen, is not
    /// treated as a drag there: it selects the word or paragraph clicked, as
    /// AppKit does with no extension, and the edge rule then opens the span.
    static func clamp(_ proposed: NSRange, from old: NSRange, in storage: NSAttributedString,
                      editable: Bool, dragging: Bool, multiClick: Bool = false,
                      isDrawnCollapsed: (ExtensionMarkedSpan) -> Bool) -> NSRange {
        guard proposed.length > 0, proposed.location != NSNotFound else { return proposed }
        var start = proposed.location
        var end = NSMaxRange(proposed)
        func drawnDrag(_ span: ExtensionMarkedSpan) -> Bool {
            dragging && !(multiClick && span.kind == .shrunkMarks) && isDrawnCollapsed(span)
        }
        if let span = spanStrictlyContaining(start, in: storage), drawnDrag(span) {
            start = start < old.location ? span.range.location : NSMaxRange(span.range)
        }
        let probe = NSRange(location: min(start, end), length: abs(end - start))
        if let span = spanStrictlyContaining(end, in: storage),
           isCollapsed(span.range, under: probe, in: characters(of: storage), editable: editable)
            || drawnDrag(span) {
            end = end < NSMaxRange(old) ? span.range.location : NSMaxRange(span.range)
        }
        return NSRange(location: min(start, end), length: abs(end - start))
    }

    /// Rule 1 for the selection AppKit sets as a mouse gesture ends. Its
    /// tracking loop sets the range once more from where the press landed, not
    /// from the selection the drag left on screen, and with no drag in progress
    /// (the event is the mouse-up), so `clamp` would read it by the edge rule
    /// alone: a drag pressed inside a drawn label was shown starting after the
    /// label while dragging and ended starting inside it, and the next key
    /// replaced part of the span. An end strictly inside a span drawn collapsed
    /// goes to that span's edge where the shown selection has an end (what the
    /// drag showed); with no end there, `clamp` decides as while dragging.
    static func clampRelease(_ proposed: NSRange, shown: NSRange, in storage: NSAttributedString,
                             editable: Bool, multiClick: Bool,
                             isDrawnCollapsed: (ExtensionMarkedSpan) -> Bool) -> NSRange {
        guard proposed.length > 0, proposed.location != NSNotFound, shown.location != NSNotFound else { return proposed }
        func shownEdge(_ index: Int, startFirst: Bool) -> Int {
            guard let span = spanStrictlyContaining(index, in: storage),
                  !(multiClick && span.kind == .shrunkMarks), isDrawnCollapsed(span) else { return index }
            let ends = startFirst ? [shown.location, NSMaxRange(shown)] : [NSMaxRange(shown), shown.location]
            return ends.first { $0 == span.range.location || $0 == NSMaxRange(span.range) } ?? index
        }
        let start = shownEdge(proposed.location, startFirst: true)
        let end = shownEdge(NSMaxRange(proposed), startFirst: false)
        return clamp(NSRange(location: min(start, end), length: abs(end - start)), from: shown, in: storage,
                     editable: editable, dragging: true, multiClick: multiClick, isDrawnCollapsed: isDrawnCollapsed)
    }

    /// A drag pressed strictly inside a span drawn collapsed (`pressSpan`) has
    /// its fixed end there, and AppKit proposes every step, and the release,
    /// from that press. `clamp` would read the re-proposed fixed end as an end
    /// that moved and snap it to the other edge each step, so the highlight
    /// would jump between including and leaving out the span while dragging. An
    /// end strictly inside `pressSpan` goes to its end edge, every step: the
    /// drag selects from just after the span.
    static func anchoredOutside(_ range: NSRange, pressSpan: NSRange) -> NSRange {
        func out(_ index: Int) -> Int {
            index > pressSpan.location && index < NSMaxRange(pressSpan) ? NSMaxRange(pressSpan) : index
        }
        let start = out(range.location), end = out(NSMaxRange(range))
        return NSRange(location: min(start, end), length: abs(end - start))
    }
}

extension NativeTextViewCoordinator {

    // MARK: - Rule 1: the clamp

    public func textView(_ textView: NSTextView,
                         willChangeSelectionFromCharacterRanges oldSelectedCharRanges: [NSValue],
                         toCharacterRanges newSelectedCharRanges: [NSValue]) -> [NSValue] {
        // Nothing to do for a caret: touching or entering a span opens it.
        guard newSelectedCharRanges.contains(where: { $0.rangeValue.length > 0 }) else { return newSelectedCharRanges }
        if textView.hasMarkedText() { return newSelectedCharRanges }
        // A probe (`extendFromMovingEnd`) wants AppKit's own step, unclamped.
        if (textView as? NativeTextView)?.labelMoveProbe == true { return newSelectedCharRanges }
        if let undoManager = textView.undoManager, undoManager.isUndoing || undoManager.isRedoing {
            return newSelectedCharRanges
        }
        let dragging = isLabelDragSelecting(textView)
        // Inside AppKit's mouse tracking with no drag in progress
        // is the range set as the gesture ends (`ExtensionLabelRules.clampRelease`).
        let release = !dragging && ((textView as? NativeTextView)?.labelTrackingClickCount ?? 0) > 0
        return clampedLabelRanges(textView, from: oldSelectedCharRanges, to: newSelectedCharRanges,
                                  dragging: dragging, release: release)
    }

    /// Rule 1 over a list of ranges (an unchanged list when nothing moved).
    /// `release`: the ranges AppKit sets as a mouse gesture ends, with
    /// `old` the selection on screen (`ExtensionLabelRules.clampRelease`).
    func clampedLabelRanges(_ textView: NSTextView, from old: [NSValue], to new: [NSValue],
                            dragging: Bool, release: Bool = false) -> [NSValue] {
        guard !configuration.rawSourceMode, let storage = textView.textStorage, storage.length > 0 else { return new }
        let editable = textView.isEditable
        let hiddenSize = configuration.markers.hiddenMarkerFontSize
        let multiClick = ((textView as? NativeTextView)?.labelTrackingClickCount ?? 0) > 1
        // The span a drag was pressed inside (`anchoredOutside`).
        let pressSpan = dragging || release ? (textView as? NativeTextView)?.labelTrackingPressSpan : nil
        var changed = false
        let clamped: [NSValue] = new.enumerated().map { index, value in
            let given = value.rangeValue
            guard given.length > 0 else { return value }
            let proposed = pressSpan.map { ExtensionLabelRules.anchoredOutside(given, pressSpan: $0) } ?? given
            let previous = (index < old.count ? old[index] : old.first)?.rangeValue ?? proposed
            let drawn: (ExtensionMarkedSpan) -> Bool = { span in
                Self.isDrawnCollapsed(span, in: storage, hiddenMarkerSize: hiddenSize)
            }
            let result = release
                ? ExtensionLabelRules.clampRelease(proposed, shown: previous, in: storage, editable: editable,
                                               multiClick: multiClick, isDrawnCollapsed: drawn)
                : ExtensionLabelRules.clamp(proposed, from: previous, in: storage, editable: editable,
                                        dragging: dragging, multiClick: multiClick, isDrawnCollapsed: drawn)
            if result != given { changed = true }
            return NSValue(range: result)
        }
        return changed ? clamped : new
    }

    /// The label is on screen in place of the stored text right now: an anchor
    /// carries a label run, or a hidden span's text has the hidden-marker font
    /// (or a shrunk-marks span's open mark has it).
    static func isDrawnCollapsed(_ span: ExtensionMarkedSpan, in storage: NSAttributedString,
                                 hiddenMarkerSize: CGFloat) -> Bool {
        if span.isHidden || span.kind == .shrunkMarks {
            guard let font = storage.attribute(.font, at: span.range.location, effectiveRange: nil) as? NSFont
            else { return false }
            return font.pointSize <= hiddenMarkerSize + 0.001
        }
        var found = false
        storage.enumerateAttribute(.extensionLabel, in: span.range) { value, _, stop in
            if value is ExtensionLabelRun { found = true; stop.pointee = true }
        }
        return found
    }

    /// A drag in progress: AppKit's still-selecting flag, or the event the
    /// selection pass already treats as a drag (`isDragSelecting`).
    func isLabelDragSelecting(_ textView: NSTextView) -> Bool {
        if (textView as? NativeTextView)?.labelStillSelecting == true { return true }
        let type = NSApp.currentEvent?.type
        return type == .leftMouseDragged || type == .periodic
    }

    /// The backstop: rule 1 on the selection as it stands, set directly. Runs
    /// after every text change (`textDidChange`, all exits) and after every undo
    /// and redo, with no undo suspension; skipped only while text is marked.
    func enforceLabelSelectionBackstop(_ textView: NSTextView) {
        guard !configuration.rawSourceMode, !textView.hasMarkedText() else { return }
        let ranges = textView.selectedRanges
        guard ranges.contains(where: { $0.rangeValue.length > 0 }) else { return }
        let clamped = clampedLabelRanges(textView, from: ranges, to: ranges, dragging: false)
        guard clamped != ranges else { return }
        textView.setSelectedRanges(clamped, affinity: textView.selectionAffinity, stillSelecting: false)
    }

    /// Observes undo and redo on a document's undo manager, for the backstop.
    /// Called once per manager, when `undoManager(for:)` creates it.
    func observeLabelUndo(_ undoManager: UndoManager) {
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(labelUndoManagerDidChange(_:)),
                           name: .NSUndoManagerDidUndoChange, object: undoManager)
        center.addObserver(self, selector: #selector(labelUndoManagerDidChange(_:)),
                           name: .NSUndoManagerDidRedoChange, object: undoManager)
    }

    @objc private func labelUndoManagerDidChange(_ notification: Notification) {
        guard let tv = textView, let manager = notification.object as? UndoManager,
              manager === tv.undoManager else { return }
        enforceLabelSelectionBackstop(tv)
    }

    // MARK: - Rule 1: extending by one character next to a span

    /// ⇧→ and ⇧← (and their forward/backward forms) next to a marked span step
    /// here, by one character from the selection's moving end, instead of in
    /// AppKit: TextKit 2 steps from its own record of that end, which the clamp
    /// cannot move, so after a clamp its next step started inside the span, and
    /// it stepped over a collapsed span's zero-width characters several at a
    /// time. A step that would end strictly inside a span collapsed for the new
    /// selection goes on to the span's far edge, in the direction of the step.
    /// It acts while the moving end is next to a marked span, its paragraph
    /// holds one, or the selection touches one, so AppKit does not take over
    /// from its own stale record of the moving end. With no marked span there,
    /// AppKit steps as usual. ← and → (and ⌃F, ⌃B) without ⇧ are taken only
    /// next to a marked span: elsewhere, a soft line wrap included, AppKit moves.
    /// Moves to a line's edge without ⇧ are taken on a selection
    /// that is not empty, under the same conditions (`collapseToLineEdge`).
    func extendSelectionAroundLabel(_ textView: NSTextView, _ selector: Selector) -> Bool {
        guard !configuration.rawSourceMode, !textView.hasMarkedText(), textView.selectedRanges.count == 1,
              let nativeTextView = textView as? NativeTextView,
              let storage = textView.textStorage, storage.length > 0 else { return false }
        let text = ExtensionLabelRules.characters(of: storage)
        let selection = textView.selectedRange()
        let headAtEnd = selection.length == 0 || nativeTextView.labelSelectionHeadAtEnd
        let anchor = headAtEnd ? selection.location : NSMaxRange(selection)
        let head = headAtEnd ? NSMaxRange(selection) : selection.location
        // Only with a marked span near: two characters either side of the moving
        // end, its paragraph, or the selection.
        let window = NSRange(location: max(0, head - 1), length: min(2, text.length - max(0, head - 1)))
        let nearHead = ExtensionLabelRules.markedSpans(in: storage, around: window).contains {
            head >= $0.range.location - 1 && head <= NSMaxRange($0.range) + 1
        }
        let paragraph = text.paragraphRange(for: NSRange(location: min(head, text.length), length: 0))
        guard nearHead || !ExtensionLabelRules.markedSpans(in: storage, around: NSUnionRange(paragraph, selection)).isEmpty
        else { return false }
        // Right and left are forward and backward only in left-to-right text.
        let leftToRight = textView.userInterfaceLayoutDirection == .leftToRight
            && textView.baseWritingDirection != .rightToLeft
        let forward: Bool
        switch selector {
        case #selector(NSResponder.moveForwardAndModifySelection(_:)): forward = true
        case #selector(NSResponder.moveBackwardAndModifySelection(_:)): forward = false
        case #selector(NSResponder.moveRightAndModifySelection(_:)), #selector(NSResponder.moveLeftAndModifySelection(_:)):
            guard leftToRight else { return false }
            forward = selector == #selector(NSResponder.moveRightAndModifySelection(_:))
        case #selector(NSResponder.moveForward(_:)), #selector(NSResponder.moveBackward(_:)):
            guard nearHead else { return false }
            return moveCaretOneCharacter(nativeTextView, forward: selector == #selector(NSResponder.moveForward(_:)))
        case #selector(NSResponder.moveRight(_:)), #selector(NSResponder.moveLeft(_:)):
            guard leftToRight, nearHead else { return false }
            return moveCaretOneCharacter(nativeTextView, forward: selector == #selector(NSResponder.moveRight(_:)))
        default:
            guard selection.length > 0 else { return false }
            if Self.labelProbedExtends.contains(selector) {
                return extendFromMovingEnd(nativeTextView, selector, anchor: anchor, head: head, growsPastAnchor: false)
            }
            if Self.labelEdgeExtends.contains(selector) {
                return extendFromMovingEnd(nativeTextView, selector, anchor: anchor, head: head, growsPastAnchor: true)
            }
            if Self.labelLineEdgeMoves.contains(selector) {
                let rightOrLeft = selector == #selector(NSResponder.moveToRightEndOfLine(_:))
                    || selector == #selector(NSResponder.moveToLeftEndOfLine(_:))
                guard leftToRight || !rightOrLeft else { return false }
                let forward = selector == #selector(NSResponder.moveToEndOfLine(_:))
                    || selector == #selector(NSResponder.moveToRightEndOfLine(_:))
                return collapseToLineEdge(nativeTextView, selector, forward: forward)
            }
            return false
        }
        // At the document's edge the moving end stays; AppKit would move the other one.
        guard forward ? head < text.length : head > 0 else { return selection.length > 0 }
        var newHead = forward ? NSMaxRange(text.rangeOfComposedCharacterSequence(at: head))
                              : text.rangeOfComposedCharacterSequence(at: head - 1).location
        func range(to end: Int) -> NSRange { NSRange(location: min(anchor, end), length: abs(end - anchor)) }
        if let span = ExtensionLabelRules.spanStrictlyContaining(newHead, in: storage),
           ExtensionLabelRules.isCollapsed(span.range, under: range(to: newHead), in: text, editable: textView.isEditable) {
            newHead = forward ? NSMaxRange(span.range) : span.range.location
        }
        let headEnds = newHead >= anchor
        // The moving end is recorded on the side it is drawn
        // on (`collapseToLineEdge` reads it): an end after the last selected
        // character on that character's line (upstream), a start on its first
        // character's line (downstream).
        textView.setSelectedRange(range(to: newHead), affinity: headEnds ? .upstream : .downstream, stillSelecting: false)
        nativeTextView.labelSelectionHeadAtEnd = headEnds
        textView.scrollRangeToVisible(NSRange(location: newHead, length: 0))
        return true
    }

    /// The ⇧ steps by word, line or page that `extendFromMovingEnd` takes over
    /// next to a marked span: the moving end goes, and may pass the fixed end.
    static let labelProbedExtends: Set<Selector> = [
        #selector(NSResponder.moveWordForwardAndModifySelection(_:)),
        #selector(NSResponder.moveWordBackwardAndModifySelection(_:)),
        #selector(NSResponder.moveWordRightAndModifySelection(_:)),
        #selector(NSResponder.moveWordLeftAndModifySelection(_:)),
        #selector(NSResponder.moveUpAndModifySelection(_:)),
        #selector(NSResponder.moveDownAndModifySelection(_:)),
        #selector(NSResponder.pageUpAndModifySelection(_:)),
        #selector(NSResponder.pageDownAndModifySelection(_:)),
    ]

    /// The ⇧ steps to a line, paragraph or document edge that
    /// `extendFromMovingEnd` takes over: the moving end goes, but an edge past
    /// the fixed end grows the selection to it instead (AppKit's own result:
    /// [10,18] made with ⇧→, then ⇧ to the paragraph's start, is [0,18]).
    static let labelEdgeExtends: Set<Selector> = [
        #selector(NSResponder.moveToBeginningOfLineAndModifySelection(_:)),
        #selector(NSResponder.moveToEndOfLineAndModifySelection(_:)),
        #selector(NSResponder.moveToLeftEndOfLineAndModifySelection(_:)),
        #selector(NSResponder.moveToRightEndOfLineAndModifySelection(_:)),
        #selector(NSResponder.moveToBeginningOfParagraphAndModifySelection(_:)),
        #selector(NSResponder.moveToEndOfParagraphAndModifySelection(_:)),
        #selector(NSResponder.moveParagraphForwardAndModifySelection(_:)),
        #selector(NSResponder.moveParagraphBackwardAndModifySelection(_:)),
        #selector(NSResponder.moveToBeginningOfDocumentAndModifySelection(_:)),
        #selector(NSResponder.moveToEndOfDocumentAndModifySelection(_:)),
    ]

    /// The moves to a line's edge without ⇧ that `collapseToLineEdge` takes
    /// over on a selection that is not empty. ↑ and ↓ are left to AppKit: from a
    /// selection made with ⇧← whose start is a soft wrap, AppKit's own ↑ already
    /// puts the caret on the line directly above that start.
    static let labelLineEdgeMoves: Set<Selector> = [
        #selector(NSResponder.moveToEndOfLine(_:)),
        #selector(NSResponder.moveToRightEndOfLine(_:)),
        #selector(NSResponder.moveToBeginningOfLine(_:)),
        #selector(NSResponder.moveToLeftEndOfLine(_:)),
    ]

    /// A ⇧ step by word, line, page, or to an edge, on a selection that is not
    /// empty. TextKit 2 extends from its own idea of which end moves, and
    /// a selection set by the engine (the clamp, the one-character steps above)
    /// does not carry it: after ⇧← it moved the far end instead. So AppKit
    /// makes the step itself
    /// from a caret at the moving end, with the engine's selection pass and the
    /// clamp standing aside, nothing restyled; the selection is put back, then
    /// set from the fixed end to where the step landed, through the clamp.
    private func extendFromMovingEnd(_ textView: NativeTextView, _ selector: Selector, anchor: Int, head: Int,
                                     growsPastAnchor: Bool) -> Bool {
        let original = textView.selectedRanges
        // The probe caret is read on the side the highlight is
        // drawn on. A caret set with no affinity is upstream, which at a soft wrap
        // read a moving end reached with ⇧← as the end of the line above, so ⇧⌘→,
        // ⇧↓ and ⇧PgDn from it did nothing where AppKit's own selection moves. An
        // edge step reads the start of the selection downstream and its end
        // upstream; a word, line or page step reads it downstream (an upstream
        // caret at a soft wrap does not move on ⇧↓ or ⇧PgDn).
        let headAffinity: NSSelectionAffinity = growsPastAnchor && head > anchor ? .upstream : .downstream
        let step = probeStep(textView, selector, at: head, affinity: headAffinity)
        let probe = step.range
        let newHead = probe.location == head ? NSMaxRange(probe) : probe.location
        let headEnds = newHead >= anchor
        let passed = head > anchor ? newHead < anchor : newHead > anchor
        let range: NSRange
        if growsPastAnchor, passed {
            let selection = original[0].rangeValue
            let lo = min(selection.location, newHead), hi = max(NSMaxRange(selection), newHead)
            range = NSRange(location: lo, length: hi - lo)
        } else {
            range = NSRange(location: min(anchor, newHead), length: abs(newHead - anchor))
        }
        // `newHead` is an end of the new range (the union's
        // too), recorded on the side AppKit's own step drew it on.
        textView.setSelectedRange(range, affinity: step.affinity, stillSelecting: false)
        textView.labelSelectionHeadAtEnd = headEnds
        let landed = textView.selectedRange()
        textView.scrollRangeToVisible(NSRange(location: headEnds ? NSMaxRange(landed) : landed.location, length: 0))
        return true
    }

    /// AppKit's own step for `selector` from a caret at `index` read with
    /// `affinity`, with the engine's selection pass and the clamp standing
    /// aside, nothing restyled; the selection is put back. Returns where the
    /// step landed and the affinity TextKit 2 gave it.
    private func probeStep(_ textView: NativeTextView, _ selector: Selector, at index: Int,
                           affinity: NSSelectionAffinity) -> (range: NSRange, affinity: NSSelectionAffinity) {
        let original = textView.selectedRanges
        let originalAffinity = textView.selectionAffinity
        let headAtEnd = textView.labelSelectionHeadAtEnd
        let landed: (range: NSRange, affinity: NSSelectionAffinity)
        do {
            textView.labelMoveProbe = true
            defer { textView.labelMoveProbe = false }
            textView.setSelectedRange(NSRange(location: index, length: 0), affinity: affinity, stillSelecting: false)
            _ = textView.perform(selector, with: nil)
            let drawn = textView.textLayoutManager?.textSelections.first?.affinity
            landed = (textView.selectedRange(),
                      drawn.map { $0 == .upstream ? .upstream : .downstream } ?? textView.selectionAffinity)
            textView.setSelectedRanges(original, affinity: originalAffinity, stillSelecting: false)
        }
        textView.labelSelectionHeadAtEnd = headAtEnd
        return landed
    }

    /// ⌘→ and ⌘← (and the other moves to a line's edge) on a selection collapse
    /// it as its highlight shows it: AppKit moves from the selection's end
    /// (forward) or its start read downstream (backward), and the caret is kept
    /// where that step lands. AppKit itself moves from NSTextView's private
    /// record of which end is fixed, which no setter writes and which records
    /// every range the engine sets (the clamp, the one-character steps) as fixed
    /// at its start: after ⇧← to a soft wrap, ⌘→ went to the end of the line
    /// above. A forward move from a moving end is probed on the side its
    /// selection recorded (`selectionAffinity`): after ⇧↓ from a line's start,
    /// its end at a soft wrap is drawn at the start of the line below, and ⌘→
    /// goes to that line's end, as in AppKit. Every backward move reads the
    /// start downstream, and a forward move from a fixed end reads the end
    /// upstream. AppKit does not follow the recorded side backward.
    private func collapseToLineEdge(_ textView: NativeTextView, _ selector: Selector, forward: Bool) -> Bool {
        let selection = textView.selectedRange()
        let affinity: NSSelectionAffinity = !forward ? .downstream
            : (textView.labelSelectionHeadAtEnd ? textView.selectionAffinity : .upstream)
        let landed = probeStep(textView, selector, at: forward ? NSMaxRange(selection) : selection.location,
                               affinity: affinity)
        textView.setSelectedRange(landed.range, affinity: landed.affinity, stillSelecting: false)
        textView.labelSelectionHeadAtEnd = true
        textView.scrollRangeToVisible(NSRange(location: landed.range.location, length: 0))
        return true
    }

    /// ←, →, ⌃F, ⌃B next to a marked span move by one character in the text
    /// (a selection collapses to its start or end, as AppKit does). TextKit 2
    /// moves by drawn position, and a collapsed span's characters sit almost on
    /// top of one another: ← from just after a label put the caret in the
    /// middle of its stored text.
    private func moveCaretOneCharacter(_ textView: NativeTextView, forward: Bool) -> Bool {
        guard let storage = textView.textStorage else { return false }
        let text = ExtensionLabelRules.characters(of: storage)   // read in place, no document copy
        let selection = textView.selectedRange()
        let target: Int
        if selection.length > 0 {
            target = forward ? NSMaxRange(selection) : selection.location
        } else {
            let caret = selection.location
            guard forward ? caret < text.length : caret > 0 else { return false }
            target = forward ? NSMaxRange(text.rangeOfComposedCharacterSequence(at: caret))
                             : text.rangeOfComposedCharacterSequence(at: caret - 1).location
        }
        textView.setSelectedRange(NSRange(location: target, length: 0), affinity: forward ? .downstream : .upstream,
                                  stillSelecting: false)
        textView.labelSelectionHeadAtEnd = true
        textView.scrollRangeToVisible(NSRange(location: target, length: 0))
        return true
    }

    // MARK: - Rule 2: the edit guard

    /// The edit guard, for `shouldChangeTextIn`. Nil lets the edit through
    /// unchanged; false means it was refused, or replaced by a substitute edit
    /// this method made itself.
    func labelEditVerdict(_ textView: NSTextView, range: NSRange, replacement: String?) -> Bool? {
        // An attribute-only change moves no text.
        guard let replacement, let storage = textView.textStorage, storage.length > 0 else { return nil }
        let marked = ExtensionLabelRules.markedSpans(in: storage, around: range)
        guard !marked.isEmpty else { return nil }
        let text = ExtensionLabelRules.characters(of: storage)
        let selection = textView.selectedRange()
        let spans = marked.filter {
            ExtensionLabelRules.isCollapsed($0.range, under: selection, in: text, editable: textView.isEditable)
        }
        guard !spans.isEmpty else { return nil }

        if range.length == 0 {
            guard !replacement.isEmpty,
                  let span = spans.first(where: { $0.range.location < range.location
                                                  && range.location < NSMaxRange($0.range) }) else { return nil }
            // Inside: to the nearer edge, a tie to the end.
            let toStart = range.location - span.range.location < NSMaxRange(span.range) - range.location
            let edge = toStart ? span.range.location : NSMaxRange(span.range)
            substituteLabelEdit(textView, replace: NSRange(location: edge, length: 0), with: replacement,
                                caret: edge + (replacement as NSString).length)
            return false
        }

        let partial = spans.filter { span in
            NSIntersectionRange(span.range, range).length > 0
                && !(range.location <= span.range.location && NSMaxRange(range) >= NSMaxRange(span.range))
                && changesMarkerCharacter(span, range, in: storage)
        }
        guard !partial.isEmpty else { return nil }
        guard replacement.isEmpty else { return refuseLabelEdit() }

        // A deletion running into a collapsed span: only its part outside.
        var lo = range.location
        var hi = NSMaxRange(range)
        for span in partial {
            let s = span.range
            if lo >= s.location, lo < NSMaxRange(s) { lo = NSMaxRange(s) }
            if hi > s.location, hi <= NSMaxRange(s) { hi = s.location }
        }
        guard hi > lo else { return refuseLabelEdit() }
        substituteLabelEdit(textView, replace: NSRange(location: lo, length: hi - lo), with: "", caret: lo)
        return false
    }

    /// A refused edit never lands: drop what `shouldChangeTextIn` recorded for it.
    private func refuseLabelEdit() -> Bool {
        pendingEditCount = max(0, pendingEditCount - 1)
        if pendingEditCount == 0 {
            pendingEditedRange = nil
            pendingTextMutation = nil
        }
        pendingPreEditActiveTokenIndices = nil
        return false
    }

    /// The edit made instead of a guarded one: its own undo step, then the
    /// caret put where the guard says.
    private func substituteLabelEdit(_ textView: NSTextView, replace range: NSRange, with string: String, caret: Int) {
        textView.breakUndoCoalescing()
        MarkdownLists.performEdit(textView, replace: range, with: string)
        textView.breakUndoCoalescing()
        let length = textView.textStorage?.length ?? 0
        textView.setSelectedRange(NSRange(location: min(max(caret, 0), length), length: 0))
    }

    // MARK: - Transpose

    /// ⌃T next to a collapsed span swaps the whole span with its neighbour, as
    /// one undo step. False when the characters AppKit would swap touch no
    /// collapsed span (AppKit then transposes as usual).
    func transposeAroundLabel(_ textView: NSTextView) -> Bool {
        guard !configuration.rawSourceMode, textView.isEditable,
              let storage = textView.textStorage, storage.length >= 2 else { return false }
        let selection = textView.selectedRange()
        guard selection.length == 0 else { return false }
        let text = ExtensionLabelRules.characters(of: storage)
        let caret = selection.location
        // AppKit's pair: either side of the caret, or the two before it at a line end.
        let atLineEnd = caret == text.length || text.character(at: caret) == 0x0A || text.character(at: caret) == 0x0D
        let secondEnd = atLineEnd ? caret : caret + 1
        guard secondEnd >= 2, secondEnd <= text.length else { return false }
        var second = text.rangeOfComposedCharacterSequence(at: secondEnd - 1)
        guard second.location > 0 else { return false }
        var first = text.rangeOfComposedCharacterSequence(at: second.location - 1)
        let spans = ExtensionLabelRules.markedSpans(in: storage, around: NSUnionRange(first, second)).filter {
            ExtensionLabelRules.isCollapsed($0.range, under: selection, in: text, editable: true)
        }
        var touched = false
        for span in spans {
            if NSIntersectionRange(span.range, first).length > 0 { first = span.range; touched = true }
            if NSIntersectionRange(span.range, second).length > 0 { second = span.range; touched = true }
        }
        guard touched, NSMaxRange(first) == second.location else { return false }
        let whole = NSUnionRange(first, second)
        let swapped = text.substring(with: second) + text.substring(with: first)
        textView.breakUndoCoalescing()
        MarkdownLists.performEdit(textView, replace: whole, with: swapped)
        textView.undoManager?.setActionName("Transpose")
        textView.breakUndoCoalescing()
        textView.setSelectedRange(NSRange(location: NSMaxRange(whole), length: 0))
        return true
    }

    // MARK: - Drop

    /// A drop index strictly inside a collapsed span, moved to the nearer edge
    /// (a tie to the end); any other index unchanged.
    func labelDropIndex(for index: Int, in textView: NSTextView) -> Int {
        guard !configuration.rawSourceMode, let storage = textView.textStorage,
              let span = ExtensionLabelRules.spanStrictlyContaining(index, in: storage),
              ExtensionLabelRules.isCollapsed(span.range, under: textView.selectedRange(),
                                          in: ExtensionLabelRules.characters(of: storage),
                                          editable: textView.isEditable)
        else { return index }
        let toStart = index - span.range.location < NSMaxRange(span.range) - index
        return toStart ? span.range.location : NSMaxRange(span.range)
    }

    // MARK: - Find

    /// Whether `range` changes part of a span collapsed under `selection`.
    func partlyOverlapsCollapsedLabel(_ range: NSRange, in textView: NSTextView, selection: NSRange) -> Bool {
        guard !configuration.rawSourceMode, range.length > 0, let storage = textView.textStorage else { return false }
        let partial = ExtensionLabelRules.markedSpans(in: storage, around: range).filter { span in
            NSIntersectionRange(span.range, range).length > 0
                && !(range.location <= span.range.location && NSMaxRange(range) >= NSMaxRange(span.range))
                && changesMarkerCharacter(span, range, in: storage)
        }
        guard !partial.isEmpty else { return false }
        let text = ExtensionLabelRules.characters(of: storage)
        return partial.contains {
            ExtensionLabelRules.isCollapsed($0.range, under: selection, in: text, editable: textView.isEditable)
        }
    }

    /// Whether `range` changes a character of `span` that
    /// counts for rule 2. Every character of a label or hidden span does (its
    /// text is out of sight). Of a `.shrunkMarks` span only a marker character
    /// does: one drawn now in the hidden-marker font, the test `isDrawnCollapsed`
    /// uses. Its other characters (the content between the marks) are on
    /// screen, so Find's Replace All and Replace change them as they find them.
    func changesMarkerCharacter(_ span: ExtensionMarkedSpan, _ range: NSRange, in storage: NSAttributedString) -> Bool {
        guard span.kind == .shrunkMarks else { return true }
        let overlap = NSIntersectionRange(span.range, range)
        guard overlap.length > 0 else { return false }
        let limit = configuration.markers.hiddenMarkerFontSize + 0.001
        var found = false
        storage.enumerateAttribute(.font, in: overlap) { value, _, stop in
            if let font = value as? NSFont, font.pointSize <= limit { found = true; stop.pointee = true }
        }
        return found
    }

    /// Replace All: the matches it may change — each covers any collapsed span
    /// whole or lies outside them. A match that changes part of one is left
    /// (the re-find count then still includes it).
    func replaceableFindMatches(_ matches: [NSRange], in textView: NSTextView) -> [NSRange] {
        let selection = textView.selectedRange()
        return matches.filter { !partlyOverlapsCollapsedLabel($0, in: textView, selection: selection) }
    }

    /// Single Replace on `target`. A target that changes part of a collapsed
    /// span is selected first: a target starting inside the span opens it, and
    /// the replace goes ahead (true). A target that still changes part of a
    /// collapsed span after that — it crosses into one from outside — is
    /// skipped (false), and the selection is put back exactly as it was.
    /// Untouched (true, nothing selected) for every other target.
    func prepareLabelReplace(_ target: NSRange, in textView: NSTextView) -> (proceed: Bool, selected: Bool) {
        guard partlyOverlapsCollapsedLabel(target, in: textView, selection: textView.selectedRange())
        else { return (true, false) }
        let before = textView.selectedRanges
        let affinity = textView.selectionAffinity
        let headAtEnd = (textView as? NativeTextView)?.labelSelectionHeadAtEnd
        textView.setSelectedRange(target)
        guard partlyOverlapsCollapsedLabel(target, in: textView, selection: textView.selectedRange())
        else { return (true, true) }
        textView.setSelectedRanges(before, affinity: affinity, stillSelecting: false)
        if let headAtEnd { (textView as? NativeTextView)?.labelSelectionHeadAtEnd = headAtEnd }
        return (false, false)
    }
}
