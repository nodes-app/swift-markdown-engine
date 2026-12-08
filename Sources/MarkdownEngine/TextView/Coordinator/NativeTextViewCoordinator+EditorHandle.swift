//
//  NativeTextViewCoordinator+EditorHandle.swift
//  MarkdownEngine
//
//  The coordinator's side of `EditorHandle`: the block list kept current in raw
//  source mode, and the bookkeeping for the handle's grouped edit, wiki-link
//  ids included. Stored state (`editorHandle`, `pendingGroupedEditRanges`)
//  lives in the class body.
//

import AppKit

extension NativeTextViewCoordinator {

    // MARK: - Raw mode keeps its block list

    /// Raw mode does no styling, but with a handle attached it keeps the block
    /// list current through the same incremental path rich text uses: a typed
    /// key carries a trusted descriptor (one tracked edit), so the parse state
    /// splices its buffer in O(edit) and re-parses only a window of blocks.
    /// Undo, redo and grouped edits carry none and take one O(doc) buffer diff,
    /// still followed by a window parse. Heading report in the same turn.
    /// Without a handle raw mode parses nothing.
    func keepBlocksInRawMode(_ tv: NSTextView, singleTrackedEdit: Bool, editedRange: NSRange?) {
        let docString = tv.string
        let length = (docString as NSString).length
        let delta = previousDisplayLength >= 0 ? length - previousDisplayLength : Int.min
        previousDisplayLength = length
        // As textDidChange's rich path: a trusted length-changing edit already
        // invalidated the cache by length; anything else must bump (an AppKit
        // undo never passes shouldChangeTextIn, which is where the bump lives).
        if !(singleTrackedEdit && delta != 0 && delta != Int.min) {
            parseGeneration &+= 1
        }
        let edit: ParseEditDescriptor? = {
            guard singleTrackedEdit, let editedRange else { return nil }
            return ParseEditDescriptor(editedRange: editedRange, delta: delta)
        }()
        let parsed = parsedDocument(for: docString, edit: edit)
        editorHandle?.blocksDidChange(parsed.blocks, text: docString as NSString)
    }

    // MARK: - Grouped edit bookkeeping

    /// Everything `shouldChangeTextIn` would note for a keystroke, noted once for
    /// all the handle's ranges, before the storage edit. `edits` are in pre-edit
    /// coordinates; `postEditRanges` the same places after the edit.
    func beginGroupedEdit(preEditText pre: NSString,
                          edits: [(range: NSRange, replacement: String)],
                          postEditRanges: [NSRange]) {
        parseGeneration &+= 1
        if let first = postEditRanges.first {
            pendingEditedRange = postEditRanges.dropFirst().reduce(first) { NSUnionRange($0, $1) }
        }
        pendingGroupedEditRanges = postEditRanges
        // No single tracked edit: the fast paths that trust one descriptor stay off.
        pendingEditCount = 0
        pendingTextMutation = nil
        pendingBacktickWindow = nil
        pendingPreEditActiveTokenIndices = nil
        var structural = false
        var fenceTouched = false
        for edit in edits {
            let range = edit.range
            let replacement = edit.replacement
            fenceTouched = fenceTouched || editWindowTouchesExtensionFence(in: pre, around: range)
            let addsBreak = replacement.utf16.contains { $0 == 0x0A || $0 == 0x0D }
            let removesBreak = range.length > 0
                && pre.rangeOfCharacter(from: .newlines, options: [], range: range).location != NSNotFound
            let addsTab = replacement.utf16.contains { $0 == 0x09 }
            let removesTab = range.length > 0
                && pre.rangeOfCharacter(from: CharacterSet(charactersIn: "\t"), options: [], range: range).location != NSNotFound
            structural = structural || addsBreak || removesBreak || addsTab || removesTab
                || editChangesListStructure(in: pre, range: range, replacement: replacement)
        }
        pendingListStructureEdit = structural
        pendingExtFenceTouched = fenceTouched
    }

    /// Takes the grouped edit's ranges, clamped to the text. Called at the very
    /// top of `textDidChange`, before any early return, so a range noted in one
    /// mode can never reach a later keystroke in the other.
    func takeGroupedEditRanges(documentLength: Int) -> [NSRange]? {
        guard let ranges = pendingGroupedEditRanges else { return nil }
        pendingGroupedEditRanges = nil
        return ranges.map { range in
            let location = min(max(range.location, 0), documentLength)
            return NSRange(location: location, length: min(range.length, documentLength - location))
        }
    }

    /// Base attributes for the handle's inserted text, as a rebuild sets them —
    /// not `typingAttributes`, which carry keys inherited from the caret's place.
    func baseTypingAttributesForGroupedEdit() -> [NSAttributedString.Key: Any] {
        let (font, paragraph) = TextStylingService.makeBaseFontAndStyle(
            fontName: fontName,
            fontSize: fontSize,
            layoutBridge: layoutBridge,
            configuration: configuration
        )
        return TextStylingService.makeBaseTypingAttributes(font: font, paragraphStyle: paragraph,
                                                           theme: configuration.theme)
    }

    // MARK: - An open composition

    /// Commits marked text and runs it through the normal end of an edit, before
    /// a grouped edit starts. While text is marked `textDidChange` does nothing,
    /// so the link map, the saved text and the length still describe the document
    /// as it was before the composition began.
    func commitComposition(in tv: NSTextView) {
        let marked = tv.markedRange()
        let length = (tv.string as NSString).length
        guard marked.location != NSNotFound, NSMaxRange(marked) <= length else {
            tv.unmarkText()
            return
        }
        // The composition as one edit: what stood there before, now `marked`.
        let delta = previousDisplayLength >= 0 ? length - previousDisplayLength : 0
        let replaced = NSRange(location: marked.location, length: max(0, marked.length - delta))
        let composed = (tv.string as NSString).substring(with: marked)
        wikiLinkMetadata = wikiLinkMetadata(after: [
            EditorHandle.GroupedEdit(range: replaced, content: NSAttributedString(string: composed))
        ])
        parseGeneration &+= 1
        pendingEditedRange = marked
        pendingGroupedEditRanges = [marked]
        pendingEditCount = 0
        pendingTextMutation = nil
        tv.unmarkText()
        // Unless unmarking already reported the change.
        if pendingGroupedEditRanges != nil { tv.didChangeText() }
    }

    // MARK: - Wiki-link ids across a grouped edit

    /// The link map (display range to id) after `edits`, which are ascending, not
    /// overlapping and in the current text. A link an edit does not touch moves
    /// with the text; a link an edit replaces or cuts into is dropped, so new
    /// text standing where it stood cannot inherit its id.
    func wikiLinkMetadata(after edits: [EditorHandle.GroupedEdit])
        -> [WikiLinkService.RangeKey: WikiLinkService.LinkMetadata] {
        var result: [WikiLinkService.RangeKey: WikiLinkService.LinkMetadata] = [:]
        for (key, link) in wikiLinkMetadata {
            var shift = 0
            var touched = false
            for edit in edits {
                if NSMaxRange(edit.range) <= key.location {
                    shift += edit.content.length - edit.range.length
                } else if edit.range.location < key.location + key.length {
                    touched = true
                    break
                }
            }
            guard !touched else { continue }
            result[WikiLinkService.RangeKey(NSRange(location: key.location + shift, length: key.length))] = link
        }
        return result
    }
}
