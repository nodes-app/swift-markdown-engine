//
//  MarkdownTextLayoutFragment+ExtensionLabels.swift
//  MarkdownEngine
//
//  Draws extension label pieces (`.extensionLabel`, see
//  `ExtensionSpanPresentation.swift`) at their anchor characters. The text is drawn
//  live, not rasterised, inside the text view's own appearance, so a dynamic
//  colour (the theme's body text by default) resolves for light or dark at
//  paint time and follows an appearance change with no restyle.
//

import AppKit

extension MarkdownTextLayoutFragment {

    /// Where one label piece sits in this fragment.
    struct ExtensionLabelPlacement {
        /// The anchor character(s), in document coordinates.
        let anchor: NSRange
        let run: ExtensionLabelRun
        /// The piece's text box: x at the anchor, width the reserved piece
        /// width, from the font's ascender down to its descender. In the same
        /// coordinate space as `point` (pass the fragment frame's origin for
        /// text-container coordinates).
        let rect: CGRect
    }

    /// Every label piece in this fragment, placed relative to `point`.
    func extensionLabelPlacements(at point: CGPoint) -> [ExtensionLabelPlacement] {
        guard let storage = textStorage, let range = fragmentNSRange, range.length > 0 else { return [] }
        var placements: [ExtensionLabelPlacement] = []
        storage.enumerateAttribute(.extensionLabel, in: range, options: []) { value, anchor, _ in
            guard let run = value as? ExtensionLabelRun,
                  let position = drawPosition(forDocumentCharAt: anchor.location, point: point) else { return }
            let top = position.baselineY - run.font.ascender
            placements.append(ExtensionLabelPlacement(
                anchor: anchor, run: run,
                rect: CGRect(x: position.x, y: top, width: run.width,
                             height: run.font.ascender - run.font.descender)))
        }
        return placements
    }

    func drawExtensionLabels(at point: CGPoint, in context: CGContext) {
        let placements = extensionLabelPlacements(at: point)
        guard !placements.isEmpty else { return }

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)

        let textView = textLayoutManager?.textContainer?.textView
        let theme = (textView as? NativeTextView)?.configuration.theme ?? .default
        let paint = {
            for placement in placements {
                let run = placement.run
                (run.text as NSString).draw(at: placement.rect.origin, withAttributes: [
                    .font: run.font,
                    .foregroundColor: run.color ?? theme.bodyText,
                ])
                run.hasBeenDrawn = true
            }
        }
        if let appearance = textView?.effectiveAppearance {
            appearance.performAsCurrentDrawingAppearance(paint)
        } else {
            paint()
        }
    }
}
