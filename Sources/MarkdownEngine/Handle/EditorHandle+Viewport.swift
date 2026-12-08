//
//  EditorHandle+Viewport.swift
//  MarkdownEngine
//
//  Scrolling a range into place and reading the visible range.
//
//  The scroll's own measuring lays out only the first and last lines of the
//  target (two short enumerations, from the target, or backwards from the
//  document end for a caret there), paints nothing (unlike Find, which paints
//  highlights and lays out the whole document), and clamps its own target
//  against the height already measured. It does not call `clampToInsets`.
//  But every clip move it makes posts a bounds change, and the engine's own
//  observer then runs as on any scroll: `ensureVisibleLayout` lays out from
//  the document head down to the visible bottom, and `clampToInsets` may
//  measure the document end. That walk is the engine's behaviour on every
//  scroll and is not changed here; the handle keeps the number of clip moves
//  down instead.
//
//  Below text that is not laid out, TextKit 2 places a line by estimate, and
//  the estimate moves as layout proceeds: laying out the viewport, the
//  engine's own scroll observer laying out from the top, or simply measuring
//  again (Apple Developer Forums thread 761364: a fragment's position is not
//  final until the text above it is laid out). The document height the engine
//  measured last is such an estimate too. So a jump first relocates
//  TextKit's viewport to the target, then measures and places the line until
//  two measurements in a row agree and the clip needs no move, letting the
//  scroll view reach the line when the estimate puts it below the height last
//  measured.
//

import AppKit

extension EditorHandle {

    /// Measure-and-place passes before the scroll settles for the last one.
    /// The estimates normally settle in a few passes.
    static let maxScrollPasses = 12

    /// The target's first line, and the span from its first line to its last,
    /// in clip-view space.
    struct TargetGeometry {
        let first: CGRect
        let whole: CGRect
    }

    /// Scrolls `range` to the top, the centre, or just into view. Does not move
    /// the selection. Reports the visible range once, at the end.
    public func scroll(to range: NSRange, position: ScrollPosition) {
        guard let tv = attachedTextView else { return }
        visibleRangeHolds += 1
        lastScrollPasses = Self.scrollIntoPlace(range, position: position, in: tv)
        releaseVisibleRangeHold()
    }

    /// The scroll itself, for a text view whether or not a handle is attached
    /// (an undo after the handle is gone). Returns the passes it took.
    @discardableResult
    static func scrollIntoPlace(_ range: NSRange, position: ScrollPosition, in tv: NativeTextView) -> Int {
        guard let scrollView = tv.enclosingScrollView,
              let tlm = tv.textLayoutManager,
              let start = targetGeometry(for: range, in: tv) else { return 0 }
        let viewport = tlm.textViewportLayoutController
        let clip = scrollView.contentView
        (scrollView as? ClampedScrollView)?.cancelPendingScrollRestore()
        // A jump: let TextKit lay out the target and anchor its estimates there.
        if !start.first.intersects(clip.bounds), let location = startLocation(of: range, in: tv) {
            _ = viewport.relocateViewport(to: location)
        }
        var previous: CGRect?
        var passes = 0
        for _ in 0..<maxScrollPasses {
            guard let target = targetGeometry(for: range, in: tv) else { break }
            passes += 1
            ensureScrollableHeight(reaching: target.whole, in: tv, scrollView: scrollView)
            let moved = moveClipView(scrollView, toShow: target, position: position)
            if !moved, let previous,
               abs(previous.minY - target.whole.minY) <= 0.5, abs(previous.maxY - target.whole.maxY) <= 0.5 {
                break
            }
            previous = target.whole
            viewport.layoutViewport()
        }
        return passes
    }

    /// The character range on screen, from the first visible line to the end of
    /// the last. Kept current after every edit and scroll. `deferReport`: the
    /// value is computed and reported on the next turn.
    nonisolated func refreshVisibleRange(deferReport: Bool = false) {
        MainActor.assumeIsolated { refreshVisibleRangeOnMain(deferReport: deferReport) }
    }

    private func refreshVisibleRangeOnMain(deferReport: Bool) {
        // The handle's own scroll or grouped edit reports once, at its end.
        guard visibleRangeHolds == 0 else { return }
        guard deferReport else {
            updateAndDeliverVisibleRange()
            return
        }
        guard !visibleRangeDeliveryPending else { return }
        visibleRangeDeliveryPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.visibleRangeDeliveryPending = false
            self.updateAndDeliverVisibleRange()
        }
    }

    /// Ends one hold; the last to end reports the visible range.
    func releaseVisibleRangeHold() {
        visibleRangeHolds -= 1
        if visibleRangeHolds == 0 { updateAndDeliverVisibleRange() }
    }

    private func updateAndDeliverVisibleRange() {
        guard visibleRangeHolds == 0, let tv = attachedTextView else { return }
        // No line found at the top (text not laid out there): keep the last value.
        if let range = computeVisibleRange(in: tv) { visibleRange = range }
        guard visibleRange != lastDeliveredVisibleRange else { return }
        lastDeliveredVisibleRange = visibleRange
        onVisibleRangeChange?(visibleRange)
    }

    // MARK: - Geometry

    /// The clip-view rects of the line holding `range`'s start and of the span
    /// to the line holding its end. Lays out only those two lines' fragments.
    static func targetGeometry(for range: NSRange, in tv: NativeTextView) -> TargetGeometry? {
        let length = tv.textStorage?.length ?? 0
        let startOffset = range.location == NSNotFound ? length : min(max(range.location, 0), length)
        let endOffset = min(max(startOffset + max(range.length, 0), startOffset), length)
        guard let first = containerLineRect(at: startOffset, length: length, in: tv) else { return nil }
        var whole = first
        // The end's line is the one holding the range's last character.
        if endOffset > startOffset, let last = containerLineRect(at: endOffset - 1, length: length, in: tv) {
            whole = first.union(last)
        }
        return TargetGeometry(first: clipRect(first, in: tv), whole: clipRect(whole, in: tv))
    }

    /// The text-container rect of the line holding `offset`. A caret at the
    /// document end sits on the last line, or on the extra line fragment after
    /// a final line break; a forward walk from the end finds no fragment, so
    /// that one is found backwards, as `measuredBaseContentHeight` does.
    private static func containerLineRect(at offset: Int, length: Int, in tv: NativeTextView) -> CGRect? {
        guard let tlm = tv.textLayoutManager, let tcm = tlm.textContentManager else { return nil }
        let docStart = tlm.documentRange.location
        var rect: CGRect?
        if offset >= length {
            tlm.enumerateTextLayoutFragments(from: tlm.documentRange.endLocation,
                                             options: [.reverse, .ensuresLayout, .ensuresExtraLineFragment]) { fragment in
                let fragmentStart = tcm.offset(from: docStart, to: fragment.rangeInElement.location)
                rect = lineRect(in: fragment, atLocal: offset - fragmentStart)
                return false
            }
        } else {
            guard let location = tcm.location(docStart, offsetBy: offset) else { return nil }
            tlm.enumerateTextLayoutFragments(from: location, options: [.ensuresLayout]) { fragment in
                let fragmentStart = tcm.offset(from: docStart, to: fragment.rangeInElement.location)
                rect = lineRect(in: fragment, atLocal: offset - fragmentStart)
                return false
            }
        }
        return rect
    }

    private static func clipRect(_ containerRect: CGRect, in tv: NativeTextView) -> CGRect {
        let origin = tv.textContainerOrigin
        return tv.rectInClipView(containerRect.offsetBy(dx: origin.x, dy: origin.y))
    }

    /// The line fragment holding the local offset, in text container
    /// coordinates; past the last character, the last line (with
    /// `.ensuresExtraLineFragment`, the extra one after a final line break).
    static func lineRect(in fragment: NSTextLayoutFragment, atLocal local: Int) -> CGRect? {
        let frame = fragment.layoutFragmentFrame
        let lines = fragment.textLineFragments
        guard !lines.isEmpty else { return frame }
        var chosen = lines[lines.count - 1]
        for line in lines {
            let r = line.characterRange
            if local >= r.location && local < NSMaxRange(r) { chosen = line; break }
        }
        let bounds = chosen.typographicBounds
        return CGRect(x: frame.minX + bounds.minX, y: frame.minY + bounds.minY,
                      width: max(bounds.width, 1), height: max(bounds.height, 1))
    }

    /// The document location of `range`'s start, clamped to the text.
    private static func startLocation(of range: NSRange, in tv: NativeTextView) -> NSTextLocation? {
        guard let tlm = tv.textLayoutManager, let tcm = tlm.textContentManager else { return nil }
        let length = tv.textStorage?.length ?? 0
        let offset = range.location == NSNotFound ? length : min(max(range.location, 0), length)
        return tcm.location(tlm.documentRange.location, offsetBy: offset)
    }

    /// Lets the scroll view reach `rect` (clip-view space). The height last
    /// measured is an estimate wherever text is not laid out, and so is the
    /// line's place: when the line ends below that height, measure the
    /// document end again (its last fragments only, never a whole-document
    /// layout) and take at least the bottom of the line. Never shrinks; the
    /// engine's own next measurement owns that.
    private static func ensureScrollableHeight(reaching rect: CGRect, in tv: NativeTextView, scrollView: NSScrollView) {
        guard tv.configuration.heightBehavior == .scrolls,
              let container = scrollView.documentView as? NativeTextViewContainer else { return }
        let lineBottom = ceil(rect.maxY - container.headerHeight + tv.textContainerInset.height)
        guard lineBottom > tv.baseContentHeight else { return }
        let lineHeight = layoutBridgeDefaultLineHeight(for: tv.baseFont, using: tv.layoutBridge)
        let measured = tv.measuredBaseContentHeight(minimumHeight: lineHeight, forceFullLayout: false)
        tv.baseContentHeight = max(measured, lineBottom)
        tv.reapplyOverscrollPolicy(for: scrollView)
        tv.applyManagedFrameSize(width: tv.frame.width)
    }

    /// Moves the clip view so the target sits at `position`. Returns whether it moved.
    @discardableResult
    private static func moveClipView(_ scrollView: NSScrollView, toShow target: TargetGeometry,
                                     position: ScrollPosition) -> Bool {
        let clip = scrollView.contentView
        let insetTop = scrollView.contentInsets.top
        let insetBottom = scrollView.contentInsets.bottom
        let visibleTop = clip.bounds.origin.y + insetTop
        let visibleBottom = clip.bounds.origin.y + clip.bounds.height - insetBottom
        let visibleHeight = clip.bounds.height - insetTop - insetBottom
        let whole = target.whole
        var y: CGFloat
        switch position {
        case .top:
            y = target.first.minY - insetTop
        case .center:
            y = target.first.midY - insetTop - visibleHeight / 2
        case .visible:
            if whole.height > visibleHeight {
                // Taller than the window: its start at the top, as AppKit does.
                y = target.first.minY - insetTop
            } else {
                if whole.minY >= visibleTop && whole.maxY <= visibleBottom { return false }
                y = whole.minY < visibleTop
                    ? whole.minY - insetTop
                    : whole.maxY - clip.bounds.height + insetBottom
            }
        }
        // Clamp here, against the height already measured. `clampToInsets` would
        // re-measure with a whole-document layout for a target near the end.
        let minY = -insetTop
        let contentHeight = (scrollView.documentView as? NativeTextViewContainer)?.scrollableContentHeight
            ?? scrollView.documentView?.bounds.height ?? 0
        let maxY = max(minY, contentHeight - clip.bounds.height)
        y = floor(min(max(y, minY), maxY))
        guard abs(y - clip.bounds.origin.y) > 0.5 else { return false }
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: y))
        scrollView.reflectScrolledClipView(clip)
        return true
    }

    private func computeVisibleRange(in tv: NativeTextView) -> NSRange? {
        guard let tlm = tv.textLayoutManager, let tcm = tlm.textContentManager else { return nil }
        let length = tv.textStorage?.length ?? 0
        guard length > 0 else { return NSRange(location: 0, length: 0) }
        let visible = tv.visibleRect
        guard visible.height > 0 else { return nil }
        let origin = tv.textContainerOrigin
        let top = CGPoint(x: 1, y: max(0, visible.minY - origin.y))
        let bottom = CGPoint(x: 1, y: max(0, visible.maxY - origin.y - 1))
        let docStart = tlm.documentRange.location

        func offset(at point: CGPoint, lineEnd: Bool) -> Int? {
            guard let fragment = tlm.textLayoutFragment(for: point) else { return nil }
            let fragmentStart = tcm.offset(from: docStart, to: fragment.rangeInElement.location)
            let frame = fragment.layoutFragmentFrame
            let lines = fragment.textLineFragments
            guard !lines.isEmpty else {
                return lineEnd ? tcm.offset(from: docStart, to: fragment.rangeInElement.endLocation) : fragmentStart
            }
            var chosen = lines[0]
            for line in lines {
                let lineTop = frame.minY + line.typographicBounds.minY
                if point.y >= lineTop { chosen = line } else { break }
            }
            let r = chosen.characterRange
            return fragmentStart + (lineEnd ? NSMaxRange(r) : r.location)
        }

        // No fragment at the top probe: the range is unknown, not the document head.
        guard let topOffset = offset(at: top, lineEnd: false) else { return nil }
        let start = min(topOffset, length)
        // No fragment at the bottom probe: below the last line, so the end.
        let end = min(max(offset(at: bottom, lineEnd: true) ?? length, start), length)
        return NSRange(location: start, length: end - start)
    }
}
