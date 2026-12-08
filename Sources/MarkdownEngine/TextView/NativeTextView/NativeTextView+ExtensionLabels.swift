//
//  NativeTextView+ExtensionLabels.swift
//  MarkdownEngine
//
//  The text view's part of the label rules (see
//  `NativeTextViewCoordinator+LabelGuard.swift`):
//  * `setSelectedRanges(_:affinity:stillSelecting:)` records AppKit's
//    still-selecting flag, so the clamp knows a drag is in progress, and
//    clamps the drag's ranges itself, and the range set as a mouse gesture
//    ends;
//  * `transpose(_:)` swaps a collapsed span with its neighbour as a unit;
//  * while a text drag is over the view, `characterIndexForInsertion(at:)`
//    moves a drop index strictly inside a collapsed span to its nearer edge.
//  With no marked span every override hands AppKit's own answer through.
//

import AppKit

extension NativeTextView {

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        let saved = labelStillSelecting
        labelStillSelecting = stillSelecting
        defer { labelStillSelecting = saved }
        var ranges = ranges
        if let coordinator = delegate as? NativeTextViewCoordinator {
            if stillSelecting {
                ranges = coordinator.clampedLabelRanges(self, from: selectedRanges, to: ranges, dragging: true)
            } else if labelTrackingClickCount > 0 {
                // The range AppKit's mouse tracking sets as the gesture ends.
                ranges = coordinator.clampedLabelRanges(self, from: selectedRanges, to: ranges,
                                                        dragging: false, release: true)
            }
        }
        let before = selectedRange()
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        labelSelectionHeadAtEnd = Self.labelHeadAtEnd(from: before, to: selectedRange(), previous: labelSelectionHeadAtEnd)
    }

    /// Which end moved from `before` to `after`: the end (true) or the start.
    /// Unchanged when both or neither moved; a caret counts as its end.
    static func labelHeadAtEnd(from before: NSRange, to after: NSRange, previous: Bool) -> Bool {
        guard after.length > 0 else { return true }
        if before.length == 0 { return after.location == before.location || NSMaxRange(after) != before.location }
        let startMoved = after.location != before.location
        let endMoved = NSMaxRange(after) != NSMaxRange(before)
        if endMoved, !startMoved { return true }
        if startMoved, !endMoved { return false }
        return previous
    }

    override func transpose(_ sender: Any?) {
        if let coordinator = delegate as? NativeTextViewCoordinator, coordinator.transposeAroundLabel(self) { return }
        super.transpose(sender)
    }

    override func characterIndexForInsertion(at point: NSPoint) -> Int {
        let index = super.characterIndexForInsertion(at: point)
        guard isTrackingTextDrop else { return index }
        return labelDropTarget(forIndex: index)
    }

    /// Where a text drop at AppKit's `index` lands: there, unless that lies
    /// strictly inside a collapsed span, then the span's nearer edge.
    private func labelDropTarget(forIndex index: Int) -> Int {
        guard let coordinator = delegate as? NativeTextViewCoordinator else { return index }
        return coordinator.labelDropIndex(for: index, in: self)
    }

    /// The engine's step after AppKit's click tracking, with no event in it, so
    /// `mouseDown` and the tests run the same code: a plain click (no travel,
    /// no modifier, one click) on a drawn label opens it. A click whose link
    /// navigated is no caret placement: `mouseDown` has put the selection back
    /// as it was, and it stays.
    func finishLabelClick(target: LabelClickTarget?, travel: CGFloat, modifiers: NSEvent.ModifierFlags,
                          clickCount: Int, linkNavigated: Bool) {
        guard travel < 2, modifiers.isEmpty, clickCount == 1, !linkNavigated else { return }
        placeCaretForLabelClick(target)
    }

    /// After a plain click on a drawn label (`target`, read before the click
    /// moved the caret: opening a span reflows the line): when the caret landed
    /// outside that label's span, it goes to the span's edge on the side of the
    /// label that was clicked, which opens it. AppKit's hit test does not follow
    /// the drawn label: in two labels side by side, a click on the second one's
    /// label put the caret inside the first span.
    func placeCaretForLabelClick(_ target: LabelClickTarget?) {
        let selection = selectedRange()
        guard selection.length == 0, let target,
              selection.location < target.span.location || selection.location > NSMaxRange(target.span) else { return }
        setSelectedRange(NSRange(location: target.index, length: 0))
    }

    /// The marked span drawn collapsed that a single-click
    /// press at `viewPoint` lands strictly inside, by AppKit's hit test; nil when
    /// none, and for a double or triple click (its word or paragraph is AppKit's,
    /// clamped as before).
    func labelPressSpan(at viewPoint: NSPoint, clickCount: Int) -> NSRange? {
        guard clickCount == 1, let coordinator = delegate as? NativeTextViewCoordinator,
              !coordinator.configuration.rawSourceMode, let storage = textStorage, storage.length > 0,
              let span = ExtensionLabelRules.spanStrictlyContaining(characterIndexForInsertion(at: viewPoint), in: storage),
              NativeTextViewCoordinator.isDrawnCollapsed(span, in: storage,
                                                         hiddenMarkerSize: coordinator.configuration.markers.hiddenMarkerFontSize)
        else { return nil }
        return span.range
    }

    /// A drawn label under the pointer: its span, and the edge on the clicked half.
    struct LabelClickTarget {
        let span: NSRange
        let index: Int
    }

    /// The marked span whose drawn label lies under `viewPoint`, and the edge on
    /// the clicked half of the label.
    func labelClickTarget(at viewPoint: NSPoint) -> LabelClickTarget? {
        guard let coordinator = delegate as? NativeTextViewCoordinator, !coordinator.configuration.rawSourceMode,
              let layoutManager = textLayoutManager, let storage = textStorage else { return nil }
        let origin = textContainerOrigin
        let point = CGPoint(x: viewPoint.x - origin.x, y: viewPoint.y - origin.y)
        guard let fragment = layoutManager.textLayoutFragment(for: point) as? MarkdownTextLayoutFragment else { return nil }
        for placement in fragment.extensionLabelPlacements(at: fragment.layoutFragmentFrame.origin)
        where placement.rect.contains(point) {
            guard let span = ExtensionLabelRules.markedSpans(in: storage, around: placement.anchor)
                .first(where: { NSLocationInRange(placement.anchor.location, $0.range) }) else { continue }
            let index = point.x < placement.rect.midX ? span.range.location : NSMaxRange(span.range)
            return LabelClickTarget(span: span.range, index: index)
        }
        return nil
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        isTrackingTextDrop = false
        super.concludeDragOperation(sender)
    }
}
