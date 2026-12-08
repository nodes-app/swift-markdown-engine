//
//  NativeTextViewCoordinator+ModeFlip.swift
//  MarkdownEngine
//
//  Switching `rawSourceMode` with `modeSwitchKeepsPlace` on. With wiki links
//  off both modes show the same characters, so the switch restyles the text in
//  place, as an attribute-only edit of the storage: no character changes,
//  nothing reports a text change, and the document's undo stack, the selection
//  and the line at the top of the view survive it. Otherwise the switch
//  rebuilds the document from the binding and drops its undo stack: with the
//  setting off, with wiki links on, and when the same pass switches documents.
//
//  Raw mode shows base attributes only and restyles nothing after an edit, so
//  once undo survives the switch an undo or redo there would put back the other
//  mode's styling with the text it restores (a heading's size). The characters
//  an undo or redo changes are noted while the storage processes them
//  (`observeUndoneEdits`), taken once at the top of the next text change
//  (`takeUndoneRange`), and there set back to the base attributes in raw mode
//  (`resetAttributesUndoPutBack`) or added to the paragraphs the styled mode
//  restyles (`undoneParagraphs`): its own scope follows the caret and an edited
//  range that an undo does not always report.
//

import AppKit

/// The in-place switch's state, held by the coordinator (`modeSwitch`).
final class ModeSwitchState {
    /// In-place switches so far, so tests can tell one from a rebuild.
    var flipCount = 0
    /// What undo and redo changed since the last text change, in the text as it is now.
    var undoneRange: NSRange?
    /// The storage whose edits are watched, and the observer watching them.
    weak var observedStorage: NSTextStorage?
    var observer: NSObjectProtocol?

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }
}

extension NativeTextViewCoordinator {

    /// A mode change in this pass restyles in place: the setting is on, wiki
    /// links are off (both modes then show the same text) and the pass does not
    /// also switch documents.
    func flipsInPlace(isNodeSwitch: Bool) -> Bool {
        configuration.modeSwitchKeepsPlace && !configuration.wikiLinksEnabled && !isNodeSwitch
    }

    // MARK: - The switch

    /// Restyles the text for `raw` in place. Runs inside a SwiftUI update pass;
    /// leaves `didInitialFormatting` set, so the pass ends at its early return
    /// and no rebuild follows.
    func flipModeInPlace(_ tv: NativeTextView, in scrollView: NSScrollView, toRaw raw: Bool) {
        // Text an input method still holds is committed as it shows, so the
        // restyle below does not take its marked look away mid-composition.
        // The commit comes first: an input method may answer
        // `discardMarkedText` with an empty update that cancels the letters.
        let committedComposition = tv.hasMarkedText()
        if committedComposition {
            tv.unmarkText()
            tv.inputContext?.discardMarkedText()
        }
        configuration.rawSourceMode = raw
        tv.configuration.rawSourceMode = raw
        guard let storage = tv.textStorage else { return }
        modeSwitch.flipCount += 1
        // The whole text is restyled below, so nothing is left to reset.
        modeSwitch.undoneRange = nil

        // What the reader has now: the selection and the line at the top.
        let selection = tv.selectedRanges
        let affinity = tv.selectionAffinity
        let anchor = topAnchor(of: tv, in: scrollView)
        // Typing after the switch is its own undo step. The stack itself stays.
        tv.breakUndoCoalescing()

        // The selection handler that the edits below re-enter is redundant here,
        // as in a rebuild; its one lasting side effect is replayed at the end.
        isRebuildingDocument = true
        defer { isRebuildingDocument = false }
        resolvedCaretColor = nil

        // One fresh parse of the text as it stands.
        let text = tv.string
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        parseState.invalidate()
        cachedParsedDocument = nil
        parseGeneration &+= 1
        pendingBacktickWindow = nil
        backtickCensusNeedsRescan = false
        previousBacktickCount = MarkdownDetection.tripleBacktickCount(in: nsText)
        previousDisplayLength = nsText.length
        lastComputedStorage = text
        wikiLinkMetadata = [:]
        // The layout below is this document's one whole-document layout.
        didEnsureLayoutForCurrentDocument = true

        let (baseFont, paragraph) = TextStylingService.makeBaseFontAndStyle(
            fontName: fontName,
            fontSize: fontSize,
            layoutBridge: layoutBridge,
            configuration: configuration
        )
        let baseAttrs = TextStylingService.makeBaseTypingAttributes(
            font: baseFont, paragraphStyle: paragraph, theme: configuration.theme)

        // The new mode's attributes, computed as `rebuildTextStorageAndStyle`
        // computes them, written over the same characters.
        var parsed: ParsedDocument?
        storage.beginEditing()
        storage.setAttributes(baseAttrs, range: fullRange)
        if raw {
            activeTokenIndices = []
            cachedCodeBlockTokens = []
            lastCodeSelKey = nil
        } else {
            let document = parsedDocument(for: text)
            parsed = document
            cachedCodeBlockTokens = document.codeBlockTokensWithIndices
            lastCodeSelKey = nil
            // The caret's own token is revealed, as for the caret a rebuild restores.
            let styledSelection = selection.first?.rangeValue ?? tv.selectedRange()
            activeTokenIndices = activeTokenIndices(
                parsed: document,
                selection: styledSelection,
                in: nsText,
                suppressed: !tv.isEditable
            )
            let ranges = MarkdownStyler.styleAttributes(
                text: text,
                fontName: fontName,
                fontSize: fontSize,
                layoutBridge: layoutBridge,
                caretLocation: tv.isEditable ? styledSelection.location : -1,
                selection: tv.isEditable ? styledSelection : nil,
                activeTokenIndices: activeTokenIndices,
                wikiLinkIDProvider: { [weak self] range in self?.wikiLinkID(for: range) },
                precomputedTokens: document.tokens,
                classified: document.classified,
                precomputedBlocks: document.blocks,
                configuration: configuration
            )
            // One `setAttributes` per coalesced run, as the rebuild writes them.
            for (range, attrs) in MarkdownStyler.flattenedRuns(ranges, base: baseAttrs,
                                                                documentLength: fullRange.length) {
                storage.setAttributes(attrs, range: range)
            }
        }
        storage.endEditing()
        tv.typingAttributes = baseAttrs

        // The selection as it was. An attribute edit does not move it; it is set
        // again only if something did.
        if tv.selectedRanges != selection {
            tv.setSelectedRanges(selection, affinity: affinity, stillSelecting: false)
        }

        // Layout, then the line that was at the top goes back to the top.
        if let tlm = tv.textLayoutManager {
            tlm.invalidateLayout(for: tlm.documentRange)
            tlm.ensureLayout(for: tlm.documentRange)
        }
        tv.updateWideTableOverlays()
        tv.recalcOverscroll(for: scrollView)
        (scrollView as? ClampedScrollView)?.clampToInsets()
        if let anchor { restore(anchor, in: tv, scrollView: scrollView) }

        // What the rebuild's selection replay and the wrapper's tail would do.
        if let document = parsed, !isWritingToolsActive {
            let finalSelection = tv.selectedRange()
            updateAutocorrectSettings(
                tv,
                caretLocation: finalSelection.location,
                codeTokens: document.codeTokens,
                latexTokens: document.latexTokens,
                allTokens: document.tokens
            )
            previousActiveTokenIndices = activeTokenIndices
            previousCaretLocation = finalSelection.location
            previousSelectedRange = finalSelection
        }
        tv.refreshPlaceholderVisibility()
        let target = documentId
        DispatchQueue.main.async { [weak self, weak tv] in
            guard let self, let tv else { return }
            self.updateCodeBlockSelection(textView: tv)
            // A SwiftUI binding: written after the update pass.
            self.isWikiLinkActive = false
            // A composition committed above reported no text change of its own.
            if committedComposition, self.bindingFollows(target), tv.string != self.lastSyncedText {
                self.lastSyncedText = tv.string
                self.text = tv.string
            }
        }
    }

    // MARK: - The line at the top

    /// The line holding the top edge of the visible area: its first character,
    /// and how far its top lies below that edge (only above the first line, in
    /// the text inset; zero otherwise).
    struct TopAnchor {
        let offset: Int
        let gap: CGFloat
    }

    func topAnchor(of tv: NativeTextView, in scrollView: NSScrollView) -> TopAnchor? {
        guard tv.configuration.heightBehavior == .scrolls,
              let tlm = tv.textLayoutManager, let tcm = tlm.textContentManager,
              (tv.textStorage?.length ?? 0) > 0 else { return nil }
        let clip = scrollView.contentView
        let visibleTop = clip.bounds.minY + scrollView.contentInsets.top
        let inTextView = tv.convert(NSPoint(x: clip.bounds.minX, y: visibleTop), from: clip)
        let point = CGPoint(x: 1, y: max(0, inTextView.y - tv.textContainerOrigin.y))
        guard let from = tlm.textLayoutFragment(for: point)?.rangeInElement.location
                ?? tlm.textViewportLayoutController.viewportRange?.location else { return nil }
        // The first line whose bottom lies below the edge, by more than the point
        // `restore` may leave a line below it: an edge on a line's top, or in the
        // paragraph spacing above it, names that line, not the one before.
        let docStart = tlm.documentRange.location
        var found: Int?
        tlm.enumerateTextLayoutFragments(from: from, options: []) { fragment in
            let frame = fragment.layoutFragmentFrame
            let start = tcm.offset(from: docStart, to: fragment.rangeInElement.location)
            for line in fragment.textLineFragments where frame.minY + line.typographicBounds.maxY > point.y + 1 {
                found = start + line.characterRange.location
                return false
            }
            return true
        }
        guard let offset = found, let lineTop = lineTop(at: offset, in: tv) else { return nil }
        // A distance below the edge is kept only above the first line (the text inset).
        return TopAnchor(offset: offset, gap: offset == 0 ? max(0, lineTop - visibleTop) : 0)
    }

    /// The top, in clip-view space, of the line holding `offset`, laid out first.
    func lineTop(at offset: Int, in tv: NativeTextView) -> CGFloat? {
        guard let tlm = tv.textLayoutManager, let tcm = tlm.textContentManager,
              let clip = tv.enclosingScrollView?.contentView,
              let location = tcm.location(tlm.documentRange.location, offsetBy: offset) else { return nil }
        var top: CGFloat?
        tlm.enumerateTextLayoutFragments(from: location, options: [.ensuresLayout]) { fragment in
            let start = tcm.offset(from: tlm.documentRange.location, to: fragment.rangeInElement.location)
            let local = offset - start
            let line = fragment.textLineFragments.first { NSLocationInRange(local, $0.characterRange) }
                ?? fragment.textLineFragments.first
            let y = fragment.layoutFragmentFrame.minY + (line?.typographicBounds.minY ?? 0)
                + tv.textContainerOrigin.y
            // Through `convert`: the header band and reading column move the text view's origin.
            top = clip.convert(NSPoint(x: 0, y: y), from: tv).y
            return false
        }
        return top
    }

    /// Scrolls so the anchor's line starts at the top of the visible area (the
    /// first line: the same distance below it as before).
    func restore(_ anchor: TopAnchor, in tv: NativeTextView, scrollView: NSScrollView) {
        guard let lineTop = lineTop(at: anchor.offset, in: tv) else { return }
        let clip = scrollView.contentView
        let insetTop = scrollView.contentInsets.top
        let minY = -insetTop
        let contentHeight = (scrollView.documentView as? NativeTextViewContainer)?.scrollableContentHeight
            ?? scrollView.documentView?.bounds.height ?? 0
        let maxY = max(minY, contentHeight - clip.bounds.height)
        let y = floor(min(max(lineTop - anchor.gap - insetTop, minY), maxY))
        if abs(y - clip.bounds.origin.y) > 0.5 {
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: y))
            scrollView.reflectScrolledClipView(clip)
        }
        (scrollView as? ClampedScrollView)?.clampToInsets()
    }

    // MARK: - Undo and redo put back the other mode's styling

    /// Watches the text view's storage, once, when the setting is on: the
    /// characters an undo or redo changes are noted for the next text change.
    /// Called when a document's undo manager is made, which is before anything
    /// can be undone.
    func observeUndoneEdits(in tv: NSTextView) {
        guard configuration.modeSwitchKeepsPlace, let storage = tv.textStorage,
              modeSwitch.observedStorage !== storage else { return }
        if let observer = modeSwitch.observer { NotificationCenter.default.removeObserver(observer) }
        modeSwitch.observedStorage = storage
        modeSwitch.observer = NotificationCenter.default.addObserver(
            forName: NSTextStorage.didProcessEditingNotification, object: storage, queue: nil
        ) { [weak self] note in
            guard let storage = note.object as? NSTextStorage else { return }
            self?.noteUndoneEdit(in: storage)
        }
    }

    private func noteUndoneEdit(in storage: NSTextStorage) {
        guard storage.editedMask.contains(.editedCharacters),
              let manager = undoManagers[documentId ?? "__default__"],
              manager.isUndoing || manager.isRedoing else { return }
        let edited = storage.editedRange
        guard edited.location != NSNotFound else { return }
        guard let earlier = modeSwitch.undoneRange else {
            modeSwitch.undoneRange = edited
            return
        }
        // An earlier edit of the same undo, moved by this one, then joined to it.
        let delta = storage.changeInLength
        let replacedEnd = NSMaxRange(edited) - delta
        let moved: NSRange
        if earlier.location >= replacedEnd {
            moved = NSRange(location: earlier.location + delta, length: earlier.length)
        } else if NSMaxRange(earlier) <= edited.location {
            moved = earlier
        } else {
            let start = min(earlier.location, edited.location)
            moved = NSRange(location: start, length: max(NSMaxRange(earlier) + delta, NSMaxRange(edited)) - start)
        }
        modeSwitch.undoneRange = NSUnionRange(moved, edited)
    }

    /// What undo and redo changed since the last text change, and the note
    /// cleared. Taken once, at the top of `textDidChange`, so no early return
    /// there can leave it for a later edit.
    func takeUndoneRange() -> NSRange? {
        defer { modeSwitch.undoneRange = nil }
        return modeSwitch.undoneRange
    }

    /// In raw mode, sets the paragraphs an undo or redo changed (`undone`, from
    /// `takeUndoneRange`) back to the base attributes, where they differ.
    func resetAttributesUndoPutBack(_ tv: NSTextView, undone: NSRange?) {
        guard let undone, configuration.rawSourceMode,
              let storage = tv.textStorage, storage.length > 0 else { return }
        let text = storage.string as NSString
        let start = min(undone.location, text.length)
        let end = min(NSMaxRange(undone), text.length)
        let scope = text.paragraphRange(for: NSRange(location: start, length: end - start))
        let (baseFont, paragraph) = TextStylingService.makeBaseFontAndStyle(
            fontName: fontName,
            fontSize: fontSize,
            layoutBridge: layoutBridge,
            configuration: configuration
        )
        let base = TextStylingService.makeBaseTypingAttributes(
            font: baseFont, paragraphStyle: paragraph, theme: configuration.theme)
        var stale: [NSRange] = []
        storage.enumerateAttributes(in: scope, options: []) { attrs, range, _ in
            if !(attrs as NSDictionary).isEqual(to: base) { stale.append(range) }
        }
        guard !stale.isEmpty else { return }
        storage.beginEditing()
        for range in stale { storage.setAttributes(base, range: range) }
        storage.endEditing()
    }

    /// In the styled mode, the paragraphs an undo or redo changed (`undone`,
    /// from `takeUndoneRange`), for `textDidChange` to restyle with the rest.
    func undoneParagraphs(_ undone: NSRange?, in text: NSString) -> [NSRange] {
        guard let undone else { return [] }
        let start = min(undone.location, text.length)
        let end = min(NSMaxRange(undone), text.length)
        return [text.paragraphRange(for: NSRange(location: start, length: end - start))]
    }
}
