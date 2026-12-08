//
//  MarkdownASTStyler+ExtensionLabels.swift
//  MarkdownEngine
//
//  Styling for extension spans shown as a label or hidden (see
//  `ExtensionSpanPresentation.swift`). Three hooks in `MarkdownASTStyler.swift` call in:
//  the extension branch of `styleInlines`, the `.ext` case of
//  `shrinkInlineMarkers`, and the broken-link tint pass.
//
//  A collapsed span keeps every character. Per character:
//  * the anchor of each label piece keeps the inherited font, so the line
//    keeps its full height, and carries a clear colour, the piece
//    (`.extensionLabel`) and kern that makes its advance exactly the piece's width;
//  * the whitespace character just before a later anchor (the gap) keeps the
//    inherited font and a clear colour with no kern: the visible space between
//    pieces, and where the line may break;
//  * every other character takes the hidden-marker font, a clear colour and
//    the negative kern that collapses its run to zero width.
//  `.hidden` treats every character as "other".
//
//  Whether open or collapsed, a span whose extension answers `.label` or
//  `.hidden` carries `.extensionCollapsible` over its whole range: a fresh marker
//  object per span, so adjacent spans never merge into one attribute run.
//  So does a `.styled` span with marker runs (`ExtensionContentRuns.swift`).
//

import AppKit
import Foundation

extension MarkdownASTStyler {

    /// The extension branch of `styleInlines`. Returns true when the span is
    /// collapsed: it is then fully styled here, and the caller skips the marker
    /// mute and the children (whose fonts would undo the collapse).
    static func styleExtensionSpan(node: ExtensionInlineNode, ext: any MarkdownExtension, font: NSFont,
                               ctx: Ctx, into attrs: inout [StyledRange]) -> Bool {
        let isActive = ctx.isActive(node.range)
        let collapsed = collapsedPresentation(of: node, ext: ext, ctx: ctx)
        if let collapsed {
            attrs.append((node.range, [.extensionCollapsible: ExtensionSpanMarker(extensionID: node.extensionID,
                                                                          isHidden: collapsed.isEmpty)]))
        }
        guard let pieces = collapsed, !isActive else {
            // Stored text shows: styled, or a label span the caret touches.
            attrs.append((node.contentRange, ext.contentAttributes(for: spanContext(node, isActive: isActive, ctx: ctx))))
            attrs.append(contentsOf: extensionRunAttributes(node, ext: ext, ctx: ctx))
            if collapsed == nil { attrs.append(contentsOf: shrunkMarksMarker(node, ext: ext, ctx: ctx)) }
            return false
        }
        collapse(node.range, pieces: pieces, font: font, ctx: ctx, into: &attrs)
        return true
    }

    /// The `.ext` case of `shrinkInlineMarkers`: a collapsed span is already
    /// styled whole, so its markers and children are left alone.
    static func isCollapsedExtensionSpan(_ node: ExtensionInlineNode, ctx: Ctx) -> Bool {
        guard !ctx.isActive(node.range), let ext = ctx.extensionsByID[node.extensionID] else { return false }
        return collapsedPresentation(of: node, ext: ext, ctx: ctx) != nil
    }

    /// Spans the broken-link tint skips: every collapsed span (it shows no
    /// stored text, and a tint would paint its anchor), and every span of an
    /// extension that sets `.brokenLinkTint`. Empty with no extension registered.
    static func extensionTintExclusions(in blocks: [BlockNode], ctx: Ctx) -> [NSRange] {
        guard !ctx.extensionsByID.isEmpty else { return [] }
        var ranges: [NSRange] = []
        func walk(_ nodes: [InlineNode]) {
            for node in nodes {
                switch node {
                case .emphasis(_, _, _, let children), .link(_, _, _, _, let children):
                    walk(children)
                case .ext(let ext):
                    if let registered = ctx.extensionsByID[ext.extensionID],
                       registered.exclusions.contains(.brokenLinkTint) || isCollapsedExtensionSpan(ext, ctx: ctx) {
                        ranges.append(ext.range)
                    } else {
                        walk(ext.children)
                    }
                default:
                    break
                }
            }
        }
        for block in blocks where ctx.inScope(block.range) {
            switch block {
            case .paragraph(_, let inlines), .heading(_, _, _, let inlines), .blockquote(_, let inlines):
                walk(inlines)
            case .list(_, let items):
                for item in items { walk(item.inlines) }
            case .ext(let node):
                walk(node.inlines)
            default:
                break
            }
        }
        return ranges
    }

    // MARK: - Private

    /// The extension's answer for the span with the caret away, as pieces: nil for
    /// `.styled`, empty for `.hidden` (or a label with no usable piece).
    private static func collapsedPresentation(of node: ExtensionInlineNode, ext: any MarkdownExtension,
                                              ctx: Ctx) -> [ExtensionLabelPiece]? {
        switch ext.presentation(for: spanContext(node, isActive: false, ctx: ctx)) {
        case .styled:
            return nil
        case .hidden:
            return []
        case .label(let pieces):
            // The extension's answer is outside input: keep only anchors inside the
            // span, strictly increasing, and not splitting a surrogate pair.
            var usable: [ExtensionLabelPiece] = []
            var last = -1
            for piece in pieces where piece.anchorOffset > last && piece.anchorOffset < node.range.length {
                let unit = ctx.ns.character(at: node.range.location + piece.anchorOffset)
                if UTF16.isTrailSurrogate(unit) { continue }
                usable.append(piece)
                last = piece.anchorOffset
            }
            return usable
        }
    }

    private static func spanContext(_ node: ExtensionInlineNode, isActive: Bool, ctx: Ctx) -> ExtensionSpanContext {
        ExtensionSpanContext(range: node.range, contentRange: node.contentRange,
                         text: ctx.ns.substring(with: node.range),
                         content: ctx.ns.substring(with: node.contentRange),
                         isActive: isActive, theme: ctx.theme)
    }

    private static func collapse(_ span: NSRange, pieces: [ExtensionLabelPiece], font: NSFont,
                                 ctx: Ctx, into attrs: inout [StyledRange]) {
        attrs.append((span, [.spellingState: 0]))
        let ns = ctx.ns
        let markerFont = ctx.inlineMarkerFont
        let end = NSMaxRange(span)

        func hide(_ start: Int, _ stop: Int) {
            guard stop > start else { return }
            let range = NSRange(location: start, length: stop - start)
            attrs.append((range, [
                .foregroundColor: NSColor.clear,
                .font: markerFont,
                .kern: -MarkdownStyler.hiddenRunKern(ns.substring(with: range), font: markerFont),
            ]))
        }

        var cursor = span.location
        for (index, piece) in pieces.enumerated() {
            let anchorStart = span.location + piece.anchorOffset
            // The gap: whitespace just before a later anchor, not itself the previous anchor.
            var hiddenStop = anchorStart
            if index > 0, anchorStart - 1 >= cursor,
               let scalar = UnicodeScalar(ns.character(at: anchorStart - 1)),
               CharacterSet.whitespaces.contains(scalar) {
                hiddenStop = anchorStart - 1
            }
            hide(cursor, hiddenStop)
            if hiddenStop < anchorStart {
                attrs.append((NSRange(location: hiddenStop, length: 1),
                              [.foregroundColor: NSColor.clear, .font: font]))
            }

            // The anchor: one composed character, ending before the next anchor.
            let nextAnchor = index + 1 < pieces.count ? span.location + pieces[index + 1].anchorOffset : end
            var anchor = ns.rangeOfComposedCharacterSequence(at: anchorStart)
            anchor.length = min(NSMaxRange(anchor), nextAnchor) - anchorStart
            anchor.location = anchorStart
            let pieceFont = piece.font ?? font
            let width = HeadingHelpers.textWidth(piece.text, font: pieceFont)
            let advance = HeadingHelpers.textWidth(ns.substring(with: anchor), font: font)
            attrs.append((anchor, [
                .foregroundColor: NSColor.clear,
                .font: font,
                .kern: width - advance,
                .extensionLabel: ExtensionLabelRun(text: piece.text, font: pieceFont, color: piece.color, width: width),
            ]))
            cursor = NSMaxRange(anchor)
        }
        hide(cursor, end)
    }
}
