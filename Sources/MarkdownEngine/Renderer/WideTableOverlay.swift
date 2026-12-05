//
//  WideTableOverlay.swift
//  MarkdownEngine
//
//  NSScrollView subview of NativeTextView hosting a wide-table image with
//  native horizontal scrolling. Sidesteps TextKit 2's fragment surface
//  cache that defeats in-fragment custom scrolling.
//

import AppKit

// MARK: - Faint scroller

/// Legacy scroller with a fainter knob.
final class SubtleScroller: NSScroller {
    override func drawKnobSlot(in slot: NSRect, highlight: Bool) {
        // Transparent track — only the knob is drawn.
    }

    override func drawKnob() {
        let knob = rect(for: .knob)
        guard knob.width > 1, knob.height > 1 else { return }
        let thickness: CGFloat = 5
        let pill = knob.insetBy(dx: 2, dy: max(0, (knob.height - thickness) / 2))
        NSColor.secondaryLabelColor.withAlphaComponent(0.3).setFill()   // ← faintness; tweak here
        NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2).fill()
    }
}

// MARK: - Overlay view

final class WideTableOverlay: NSScrollView {

    /// Hash of table source; key for offset persistence + reconcile lookup.
    let sourceID: Int

    /// Document index of the table anchor; click on image moves caret here.
    var anchorTextLocation: Int

    /// Weak parent ref for offset persistence + caret forwarding.
    weak var ownerTextView: NativeTextView?

    /// Table's left-edge offset (breakout: text-column left); scrollable space.
    var leftContentInset: CGFloat = 0 {
        didSet {
            guard abs(contentInsets.left - leftContentInset) > 0.5 else { return }
            contentInsets = NSEdgeInsets(top: 0, left: leftContentInset, bottom: 0, right: 0)
        }
    }

    private let tableImageView: WideTableImageView
    private var image: NSImage

    /// An image view turns its whole image into a bitmap as soon as it has one, off
    /// screen or hidden too, so a table gets its image only near the viewport (#227).
    /// A view drawing the image itself took a full-size backing store each (measured).
    private(set) var isRevealed = false

    init(sourceID: Int, image: NSImage, ownerTextView: NativeTextView, anchorLocation: Int) {
        self.sourceID = sourceID
        self.anchorTextLocation = anchorLocation
        self.ownerTextView = ownerTextView
        self.image = image
        self.tableImageView = WideTableImageView(frame: CGRect(origin: .zero, size: image.size))
        tableImageView.imageScaling = .scaleNone
        tableImageView.imageAlignment = .alignTopLeft

        super.init(frame: .zero)

        hasHorizontalScroller = true
        hasVerticalScroller = false
        // Auto-hide: only show the scroller when the table actually overflows.
        autohidesScrollers = true
        borderType = .noBorder
        drawsBackground = false
        // Legacy scroller, fainter knob (see SubtleScroller).
        scrollerStyle = .legacy
        let subtleScroller = SubtleScroller()
        subtleScroller.scrollerStyle = .legacy
        horizontalScroller = subtleScroller
        horizontalScrollElasticity = .allowed
        verticalScrollElasticity = .none
        usesPredominantAxisScrolling = true
        horizontalScroller?.controlSize = .small
        automaticallyAdjustsContentInsets = false

        documentView = tableImageView
        tableImageView.ownerOverlay = self

        NotificationCenter.default.addObserver(
            self, selector: #selector(scrollOffsetDidChange),
            name: NSScrollView.didLiveScrollNotification, object: self
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(scrollOffsetDidChange),
            name: NSScrollView.didEndLiveScrollNotification, object: self
        )
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    deinit { NotificationCenter.default.removeObserver(self) }

    /// Clamp vertical scroll to 0 on every layout — kills sub-pixel wobble.
    override func tile() {
        super.tile()
        let origin = contentView.bounds.origin
        if origin.y != 0 {
            contentView.scroll(to: NSPoint(x: origin.x, y: 0))
            reflectScrolledClipView(contentView)
        }
    }

    /// Forward everything except clearly-horizontal events to the outer
    /// document scroll. Zero-delta phase/momentum lifecycle events count
    /// as "not horizontal" so the outer scroll view still receives the
    /// gesture-ended notifications it needs to stop cleanly.
    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) {
            super.scrollWheel(with: event)
        } else {
            nextResponder?.scrollWheel(with: event)
        }
    }


    func reveal() {
        guard !isRevealed else { return }
        isRevealed = true
        tableImageView.image = image
    }

    /// Swap the rendered image after a restyle regenerated it.
    func updateImage(_ image: NSImage) {
        if self.image !== image {
            self.image = image
            tableImageView.frame = CGRect(origin: .zero, size: image.size)
            if isRevealed { tableImageView.image = image }
        }
    }

    var horizontalOffset: CGFloat {
        get { contentView.bounds.origin.x }
        set {
            contentView.scroll(to: NSPoint(x: max(0, newValue), y: 0))
            reflectScrolledClipView(contentView)
        }
    }

    @objc private func scrollOffsetDidChange() {
        ownerTextView?.tableHorizontalScrollOffsets[sourceID] = horizontalOffset
    }
}

// MARK: - Document view inside the overlay

/// Forwards mouseDown to caret-into-table (so clicking switches to edit mode).
final class WideTableImageView: NSImageView {

    weak var ownerOverlay: WideTableOverlay?

    override func mouseDown(with event: NSEvent) {
        guard let overlay = ownerOverlay,
              let textView = overlay.ownerTextView else {
            super.mouseDown(with: event)
            return
        }
        let location = overlay.anchorTextLocation
        let docLen = (textView.string as NSString).length
        guard location >= 0, location <= docLen else {
            super.mouseDown(with: event)
            return
        }
        textView.window?.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: cellLocation(for: event, in: textView) ?? location, length: 0))
    }

    private func cellLocation(for event: NSEvent, in textView: NativeTextView) -> Int? {
        guard let image, let geometry = MarkdownStyler.tableCellGeometry(for: image),
              let storage = textView.textStorage,
              let anchor = ownerOverlay?.anchorTextLocation else { return nil }
        let viewPoint = convert(event.locationInWindow, from: nil)
        let imagePoint = CGPoint(x: viewPoint.x, y: isFlipped ? viewPoint.y : bounds.height - viewPoint.y)
        return NativeTextView.tableCellCaretLocation(anchor: anchor, geometry: geometry,
                                                     imagePoint: imagePoint, in: storage)
    }
}

// MARK: - NativeTextView reconcile extension

extension NativeTextView {

    /// Coalesce overlay updates to one per runloop tick (resize fires bursts).
    /// The first run is synchronous to avoid a load flash.
    /// Width-change restyles can reconcile immediately so the visible overlay
    /// never trails the storage attributes by one resize turn.
    func updateWideTableOverlays(
        immediately: Bool = false,
        layoutAlreadySettled: Bool = false,
        knownWideTableAnchorRanges: [NSRange]? = nil
    ) {
        if immediately || wideTableOverlays.isEmpty {
            pendingWideTableOverlayUpdate = false
            performWideTableOverlayUpdate(
                layoutAlreadySettled: layoutAlreadySettled,
                knownWideTableAnchorRanges: knownWideTableAnchorRanges
            )
            return
        }
        if pendingWideTableOverlayUpdate { return }
        pendingWideTableOverlayUpdate = true
        RunLoop.main.perform(inModes: [.default, .eventTracking]) { [weak self] in
            guard let self else { return }
            guard self.pendingWideTableOverlayUpdate else { return }
            self.pendingWideTableOverlayUpdate = false
            self.performWideTableOverlayUpdate()
        }
    }

    /// Cheap per-frame overlay reposition on width change (no layout) — keeps tables glued to the text during resize.
    func repositionWideTableOverlaysForWidthChange(insetDelta: CGFloat) {
        guard configuration.readingWidth != nil, !wideTableOverlays.isEmpty else { return }
        // Overlays live in the full-width reading-column container; span its visible width.
        let hostBounds = (superview ?? self).bounds
        for (_, overlay) in wideTableOverlays {
            var f = overlay.frame
            f.origin.x = hostBounds.minX
            f.size.width = hostBounds.width
            overlay.frame = f
            overlay.leftContentInset = max(0, overlay.leftContentInset + insetDelta)
        }
    }

    /// Walk storage; create / position / destroy overlays to match attrs.
    func performWideTableOverlayUpdate(
        layoutAlreadySettled: Bool = false,
        knownWideTableAnchorRanges: [NSRange]? = nil
    ) {
        guard let storage = textStorage,
              let bridge = layoutBridge,
              let container = bridge.firstTextContainer,
              let tlm = textLayoutManager else {
            removeAllWideTableOverlays()
            return
        }

        let containerWidth = container.size.width
        guard containerWidth.isFinite, containerWidth > 0 else { return }
        // Breakout: tables span full width, flush with the text column's left.
        let breakout = configuration.readingWidth != nil
        // Breakout host: the full-width reading-column container, else the text view itself.
        let host: NSView = breakout ? (superview ?? self) : self
        let hostBounds = host.bounds

        let anchorRanges: [NSRange]
        if let knownWideTableAnchorRanges {
            anchorRanges = knownWideTableAnchorRanges
        } else {
            // Ordinary edits do not carry table results, so discover anchors
            // once. Width restyles pass their exact new anchor set and avoid
            // this full-storage walk entirely.
            let scanStarted = DispatchTime.now().uptimeNanoseconds
            var discovered: [NSRange] = []
            let fullRange = NSRange(location: 0, length: storage.length)
            storage.enumerateAttribute(
                .scrollableBlockSourceID,
                in: fullRange,
                options: []
            ) { value, attrRange, _ in
                if value is Int { discovered.append(attrRange) }
            }
            anchorRanges = discovered
            let scanMs = Double(
                DispatchTime.now().uptimeNanoseconds - scanStarted
            ) / 1_000_000
            if scanMs > 0.3 {
                PerfTrace.stamp(
                    "wideTableOverlay.anchorScan",
                    scanMs,
                    "wide=\(anchorRanges.isEmpty ? 0 : 1) docLen=\(storage.length)"
                )
            }
        }
        guard !anchorRanges.isEmpty else {
            removeAllWideTableOverlays()
            return
        }

        var seenSourceIDs: Set<Int> = []

        // Settle layout before measuring — stale fragments would yield wrong anchor Ys.
        let overlayT0 = DispatchTime.now().uptimeNanoseconds
        if !layoutAlreadySettled {
            tlm.ensureLayout(for: tlm.documentRange)
        }
        PerfTrace.stamp("wideTableOverlay.ensureLayout(fullDoc)",
                        Double(DispatchTime.now().uptimeNanoseconds - overlayT0) / 1_000_000,
                        "settled=\(layoutAlreadySettled ? 1 : 0) docLen=\(storage.length)")

        for attrRange in anchorRanges {
            guard attrRange.location != NSNotFound,
                  attrRange.location >= 0,
                  attrRange.length > 0,
                  attrRange.length <= storage.length,
                  attrRange.location <= storage.length - attrRange.length,
                  let sourceID = storage.attribute(
                    .scrollableBlockSourceID,
                    at: attrRange.location,
                    effectiveRange: nil
                  ) as? Int,
                  let image = storage.attribute(
                    .latexImage,
                    at: attrRange.location,
                    effectiveRange: nil
                  ) as? NSImage else { continue }
            seenSourceIDs.insert(sourceID)

            let anchorRect = bridge.boundingRect(forCharacterRange: attrRange, in: container)
            guard !anchorRect.isEmpty else { continue }

            let totalHeight = (storage.attribute(.scrollableBlockTotalHeight, at: attrRange.location, effectiveRange: nil) as? CGFloat) ?? image.size.height
            // In breakout the overlay lives in the container and spans its visible width,
            // so the column's left edge is measured from the container's visible left.
            let anchorTopLeft = NSPoint(x: textContainerOrigin.x + anchorRect.minX,
                                        y: textContainerOrigin.y + anchorRect.minY)
            let anchorInHost = convert(anchorTopLeft, to: host)
            let columnLeft = breakout ? anchorInHost.x - hostBounds.minX : anchorTopLeft.x
            let overlayFrame: NSRect = breakout
                ? NSRect(x: hostBounds.minX, y: anchorInHost.y, width: hostBounds.width, height: totalHeight)
                : NSRect(x: columnLeft, y: anchorTopLeft.y, width: containerWidth, height: totalHeight)
            // Breakout: table starts at the text column's left edge; the left margin is scrollable space.
            let leftContentInset: CGFloat = breakout ? max(0, columnLeft) : 0

            if let existing = wideTableOverlays[sourceID] {
                if !existing.frame.equalTo(overlayFrame) {
                    // Invalidate both old + new region so the vacated area redraws.
                    host.setNeedsDisplay(existing.frame)
                    existing.frame = overlayFrame
                    host.setNeedsDisplay(overlayFrame)
                }
                existing.leftContentInset = leftContentInset
                existing.updateImage(image)
                existing.anchorTextLocation = attrRange.location
            } else {
                let overlay = WideTableOverlay(
                    sourceID: sourceID, image: image,
                    ownerTextView: self, anchorLocation: attrRange.location
                )
                overlay.frame = overlayFrame
                overlay.leftContentInset = leftContentInset
                host.addSubview(overlay)
                wideTableOverlays[sourceID] = overlay
                let savedOffset = tableHorizontalScrollOffsets[sourceID] ?? 0
                if savedOffset > 0 { overlay.horizontalOffset = savedOffset }
            }
        }

        for (sourceID, overlay) in wideTableOverlays where !seenSourceIDs.contains(sourceID) {
            host.setNeedsDisplay(overlay.frame)
            overlay.removeFromSuperview()
            wideTableOverlays.removeValue(forKey: sourceID)
        }
        revealWideTablesNearViewport()
    }

    /// Reveals each wide table within a screen of the viewport. Called on every
    /// scroll and resize of the viewport, and whenever the overlays move.
    func revealWideTablesNearViewport() {
        guard wideTableOverlays.values.contains(where: { !$0.isRevealed }) else { return }
        // Only an editor that scrolls itself hears its viewport move.
        guard configuration.heightBehavior == .scrolls, let clip = enclosingScrollView?.contentView else {
            for overlay in wideTableOverlays.values { overlay.reveal() }
            return
        }
        let near = clip.bounds.insetBy(dx: 0, dy: -clip.bounds.height)
        for overlay in wideTableOverlays.values where !overlay.isRevealed {
            guard let host = overlay.superview else { continue }
            if clip.convert(overlay.frame, from: host).intersects(near) { overlay.reveal() }
        }
    }

    /// Drop all overlays synchronously (file switch path).
    func removeAllWideTableOverlays() {
        for (_, overlay) in wideTableOverlays { overlay.removeFromSuperview() }
        wideTableOverlays.removeAll()
    }
}
