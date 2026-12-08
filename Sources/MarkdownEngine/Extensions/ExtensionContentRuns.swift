//
//  ExtensionContentRuns.swift
//  MarkdownEngine
//
//  Per-part styling for an extension's stored text, opt-in.
//
//  `contentAttributes(for:)` styles a span's content as one piece. An extension
//  whose content has parts (keys, values and separators, say) can
//  also answer `contentRuns(for:)`: ranges inside the span, each with its own
//  attributes, applied after the content attributes whenever the stored text
//  shows (a `.styled` span, or a label span the caret touches). A run marked
//  `isMarker` is syntax: it is muted like the span's own open and close marks,
//  and shrunk with them while the caret is away (the engine's edge rule, so it
//  is full size again as soon as the caret touches the span).
//
//  The extension's answer is outside input. A run is used only when it lies inside
//  the span and splits no surrogate pair; any other run is dropped, and the
//  rest still apply. With no runs (the default) the styler's output is exactly
//  what it was before this file existed.
//
//  Two hooks call in: the stored-text branch of `styleExtensionSpan`
//  (`MarkdownASTStyler+ExtensionLabels.swift`) and the `.ext` case of
//  `shrinkInlineMarkers` (`MarkdownASTStyler.swift`).
//
//  A `.styled` span with a marker run also carries the collapse marker
//  (`shrunkMarksMarker`, one more line in that branch), so the label guard
//  (`NativeTextViewCoordinator+LabelGuard.swift`) keeps it whole while its marks
//  are shrunk.
//

import AppKit
import Foundation

/// One part of an extension span's stored text, with the attributes it takes.
public struct ExtensionContentRun: @unchecked Sendable {
    /// UTF-16 range relative to the span's start, markers included.
    public let range: NSRange
    /// Attributes applied over the part (after the content attributes).
    public let attributes: [NSAttributedString.Key: Any]
    /// Syntax: muted, and shrunk with the span's marks while the caret is away.
    public let isMarker: Bool

    /// Creates a run. A run that leaves the span, is empty, or splits a
    /// surrogate pair is dropped.
    public init(range: NSRange, attributes: [NSAttributedString.Key: Any] = [:], isMarker: Bool = false) {
        self.range = range
        self.attributes = attributes
        self.isMarker = isMarker
    }
}

// MARK: - Default

public extension MarkdownExtension {
    /// No runs: the span's content is styled as one piece.
    func contentRuns(for span: ExtensionSpanContext) -> [ExtensionContentRun] { [] }
}

// MARK: - Styler helpers

extension MarkdownASTStyler {

    /// The extension's runs for `node` that lie inside the span and split no
    /// surrogate pair; `isActive` overrides the caret's own answer.
    static func usableContentRuns(_ node: ExtensionInlineNode, ext: any MarkdownExtension,
                                  ctx: Ctx, isActive: Bool? = nil) -> [ExtensionContentRun] {
        let isActive = isActive ?? ctx.isActive(node.range)
        let span = ExtensionSpanContext(range: node.range, contentRange: node.contentRange,
                                    text: ctx.ns.substring(with: node.range),
                                    content: ctx.ns.substring(with: node.contentRange),
                                    isActive: isActive, theme: ctx.theme)
        let runs = ext.contentRuns(for: span)
        guard !runs.isEmpty else { return [] }
        let start = node.range.location
        return runs.filter { run in
            let r = run.range
            guard r.location >= 0, r.length > 0, r.location <= node.range.length - r.length else { return false }
            if UTF16.isTrailSurrogate(ctx.ns.character(at: start + r.location)) { return false }
            if UTF16.isLeadSurrogate(ctx.ns.character(at: start + NSMaxRange(r) - 1)) { return false }
            return true
        }
    }

    /// The usable runs in document coordinates; marker runs carry the muted
    /// colour under their own attributes.
    static func extensionRunAttributes(_ node: ExtensionInlineNode, ext: any MarkdownExtension,
                                   ctx: Ctx) -> [StyledRange] {
        usableContentRuns(node, ext: ext, ctx: ctx).map { run in
            let range = NSRange(location: node.range.location + run.range.location, length: run.range.length)
            guard run.isMarker else { return (range, run.attributes) }
            let attributes = [NSAttributedString.Key.foregroundColor: ctx.theme.mutedText as Any]
                .merging(run.attributes) { _, own in own }
            return (range, attributes)
        }
    }

    /// Document ranges of the usable marker runs; empty when the node's id has
    /// no extension (directives) or the extension gives none.
    static func extensionMarkerRuns(_ node: ExtensionInlineNode, ctx: Ctx) -> [NSRange] {
        guard let ext = ctx.extensionsByID[node.extensionID] else { return [] }
        return usableContentRuns(node, ext: ext, ctx: ctx).filter(\.isMarker).map {
            NSRange(location: node.range.location + $0.range.location, length: $0.range.length)
        }
    }

    // MARK: - The guard for shrunk marks

    /// The collapse marker for a `.styled` span (the caller's
    /// branch) whose extension gives at least one usable marker run with the caret
    /// away: over the whole span, open or closed, as a label span has. The two
    /// rules (`NativeTextViewCoordinator+LabelGuard.swift`) then keep the span
    /// whole while its marks are shrunk, by the same edge rule that shrinks them,
    /// so no edit or selection end reaches a mark the writer cannot see. Empty
    /// for any other span: with no marker run (the default) nothing is written.
    static func shrunkMarksMarker(_ node: ExtensionInlineNode, ext: any MarkdownExtension,
                                  ctx: Ctx) -> [StyledRange] {
        guard usableContentRuns(node, ext: ext, ctx: ctx, isActive: false).contains(where: \.isMarker) else { return [] }
        return [(node.range, [.extensionCollapsible: ExtensionSpanMarker(extensionID: node.extensionID, kind: .shrunkMarks)])]
    }
}
