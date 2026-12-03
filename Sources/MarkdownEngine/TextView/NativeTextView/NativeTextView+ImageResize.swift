//
//  NativeTextView+ImageResize.swift
//  MarkdownEngine
//
//  Created by Luca Chen on 03.12.26.
//
//  The resize handle of an open image embed (`ImageEmbedStyle.resizeHandle`):
//  a drag on its corner writes the width into the text as `![[Photo|300]]`,
//  live and as one undo step. The column's edge, or a double-click, takes the
//  width out again. The text stays the one record of the size.
//

import AppKit

extension NativeTextView {

    struct ImageResizeTarget {
        /// Where the embed's `![[` stands.
        let embedStart: Int
        /// The image as drawn, in view coordinates.
        let imageRect: CGRect
        let style: ImageResizeHandleStyle
    }

    static var imageResizeCursor: NSCursor {
        if #available(macOS 15.0, *) {
            return .frameResize(position: .bottomRight, directions: .all)
        }
        return .resizeLeftRight
    }

    /// The open image whose grip is under `viewPoint`, if any.
    func imageResizeTarget(at viewPoint: CGPoint) -> ImageResizeTarget? {
        guard isEditable, configuration.imageEmbed.resizeHandle != nil,
              let tlm = textLayoutManager, let container = textContainer else { return nil }
        let origin = textContainerOrigin
        let point = CGPoint(x: viewPoint.x - origin.x, y: viewPoint.y - origin.y)
        let x = min(max(point.x, 0), max(0, container.size.width - 1))
        // The grip reaches past the image's foot, into the next paragraph's spacing.
        for y in [point.y, point.y - 10] {
            guard let fragment = tlm.textLayoutFragment(for: CGPoint(x: x, y: y)) as? MarkdownTextLayoutFragment else { continue }
            let frame = fragment.layoutFragmentFrame.origin
            for image in fragment.resizableImages() {
                let rect = image.rect.offsetBy(dx: frame.x + origin.x, dy: frame.y + origin.y)
                let grip = CGPoint(x: image.grip.x + frame.x + origin.x, y: image.grip.y + frame.y + origin.y)
                let reach = max(image.style.diameter, 16) / 2 + 2
                if hypot(viewPoint.x - grip.x, viewPoint.y - grip.y) <= reach {
                    return ImageResizeTarget(embedStart: image.range.location, imageRect: rect, style: image.style)
                }
            }
        }
        return nil
    }

    /// Follows the mouse from a press on the grip until it comes up.
    func trackImageResize(from event: NSEvent, target: ImageResizeTarget) {
        let undo = undoManager
        var grouped = false
        func write(_ width: Int?) {
            // The group opens with the first real change: a press that writes
            // nothing must not leave an empty "Resize Image" in Edit.
            guard imageEmbedWidthEdit(width, embedStart: target.embedStart) != nil else { return }
            if !grouped {
                breakUndoCoalescing()
                undo?.beginUndoGrouping()
                grouped = true
            }
            setImageEmbedWidth(width, embedStart: target.embedStart)
            undo?.setActionName("Resize Image")
        }
        defer {
            if grouped {
                undo?.endUndoGrouping()
                undo?.setActionName("Resize Image")
                breakUndoCoalescing()
            }
        }

        if event.clickCount >= 2 {   // natural size
            write(nil)
            return
        }

        let maxWidth = imageEmbedMaxWidth
        let natural = (textStorage?.attribute(.latexImage, at: target.embedStart, effectiveRange: nil) as? NSImage)?.size.width ?? maxWidth
        let minimum = configuration.imageEmbed.minimumWidth
        let step = max(1, target.style.step)
        let startX = convert(event.locationInWindow, from: nil).x
        var written: Int?? = .none

        isResizingImage = true
        redrawImage(at: target.embedStart)
        Self.imageResizeCursor.set()
        defer {
            isResizingImage = false
            redrawImage(at: target.embedStart)
        }

        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if next.type == .leftMouseUp { break }
            let dragged = target.imageRect.width + convert(next.locationInWindow, from: nil).x - startX
            let snapped = max(minimum, (dragged / step).rounded() * step)
            let width: Int?
            if snapped >= maxWidth - step {
                // At the edge the image takes the column: no width if it is that
                // wide by itself, the column's width if it is smaller.
                width = natural >= maxWidth ? nil : Int(maxWidth.rounded(.down))
            } else {
                width = Int(snapped)
            }
            if written != .some(width) {
                write(width)
                written = .some(width)
                displayIfNeeded()
            }
        }
    }

    /// Sets the width of the embed at `embedStart` in its text (`nil` takes it out)
    /// as one edit, keeping its id and the caret inside it so it stays open.
    @discardableResult
    func setImageEmbedWidth(_ width: Int?, embedStart: Int) -> Bool {
        guard let storage = textStorage,
              let (content, new) = imageEmbedWidthEdit(width, embedStart: embedStart) else { return false }
        let id = storage.attribute(.wikiLinkID, at: content.location, effectiveRange: nil)

        let coordinator = delegate as? NativeTextViewCoordinator
        coordinator?.isProgrammaticEdit = true
        defer { coordinator?.isProgrammaticEdit = false }
        guard shouldChangeText(in: content, replacementString: new) else { return false }
        storage.replaceCharacters(in: content, with: new)
        let newContent = NSRange(location: content.location, length: (new as NSString).length)
        if let id { storage.addAttribute(.wikiLinkID, value: id, range: newContent) }
        didChangeText()
        if !NSLocationInRange(selectedRange().location, NSRange(location: embedStart, length: newContent.length + 5)) {
            setSelectedRange(NSRange(location: NSMaxRange(newContent), length: 0))
        }
        return true
    }

    /// The embed's content range and its text with `width` set, or nil when that
    /// changes nothing.
    private func imageEmbedWidthEdit(_ width: Int?, embedStart: Int) -> (range: NSRange, text: String)? {
        guard let content = imageEmbedContentRange(at: embedStart) else { return nil }
        let old = (string as NSString).substring(with: content)
        let new = WikiLinkService.imageEmbedContent(old, settingWidth: width)
        return new == old ? nil : (content, new)
    }

    /// The content of the `![[…]]` that starts at `embedStart`: `Photo|300`.
    func imageEmbedContentRange(at embedStart: Int) -> NSRange? {
        let text = string as NSString
        guard embedStart >= 0, embedStart + 3 <= text.length,
              text.substring(with: NSRange(location: embedStart, length: 3)) == "![[" else { return nil }
        let start = embedStart + 3
        let line = text.lineRange(for: NSRange(location: embedStart, length: 0))
        let close = text.range(of: "]]", options: [], range: NSRange(location: start, length: NSMaxRange(line) - start))
        guard close.location != NSNotFound else { return nil }
        return NSRange(location: start, length: close.location - start)
    }

    /// The widest an image draws: the column, as the styler measures it.
    private var imageEmbedMaxWidth: CGFloat {
        let style = configuration.imageEmbed
        if let container = textContainer {
            let width = container.size.width - container.lineFragmentPadding * 2
            if width > 0 && width < style.unreasonableMaxWidth { return width }
        }
        return style.fallbackMaxWidth
    }

    private func redrawImage(at embedStart: Int) {
        guard let content = imageEmbedContentRange(at: embedStart) else { return }
        layoutBridge?.invalidateDisplay(forCharacterRange: NSRange(location: embedStart, length: content.length + 5))
    }
}
