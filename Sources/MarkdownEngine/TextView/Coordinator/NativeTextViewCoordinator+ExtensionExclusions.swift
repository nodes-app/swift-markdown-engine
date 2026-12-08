//
//  NativeTextViewCoordinator+ExtensionExclusions.swift
//  MarkdownEngine
//
//  The engine passes an extension's spans can be left out of
//  (`MarkdownExtension.exclusions`, see `ExtensionSpanPresentation.swift`), and the
//  Writing Tools rule for collapsed spans. One line in each pass calls in:
//  * autocorrect — `updateAutocorrectSettings` and
//    `isInsideSpellcheckSuppressedToken(location:in:)` treat a span of an extension
//    that sets `.autocorrect` like a link: the caret inside turns the automatic
//    checks off;
//  * spelling — `NativeTextView.setSpellingState` drops a spelling mark
//    touching a span of an extension that sets `.spelling`, and a grammar mark
//    lying wholly inside one (`extensionSpellingState`);
//  * Writing Tools — `writingToolsIgnoredRangesInEnclosingRange` adds every
//    collapsed span (a label or hidden span the selection leaves closed: its
//    stored text is not on screen), and every span of an extension that sets
//    `.writingTools`, open or styled.
//  With no extension, or extensions with no exclusions and no label or hidden
//  presentation, each of these adds nothing and every pass is unchanged.
//

import AppKit
import Foundation

extension NativeTextViewCoordinator {

    /// The ids of the registered extensions that set `exclusion`. Empty (and
    /// cheap) with no extension, or none that sets it.
    func extensionIDs(withExclusion exclusion: ExtensionExclusions) -> Set<String> {
        var ids: Set<String> = []
        for ext in configuration.extensions where ext.exclusions.contains(exclusion) {
            ids.insert(ext.id)
        }
        return ids
    }

    /// Whether `token` is a span of one of the extensions in `ids`.
    static func isExtensionSpan(_ token: MarkdownToken, of ids: Set<String>) -> Bool {
        guard !ids.isEmpty, case .extensionSpan(let id) = token.kind else { return false }
        return ids.contains(id)
    }

    /// Whether `range` touches a span of an extension that sets `exclusion`
    /// (the same test `isInsideSpellcheckSuppressedToken(range:in:)` uses).
    func touchesExcludedExtensionSpan(_ exclusion: ExtensionExclusions, range: NSRange, in text: String) -> Bool {
        let ids = extensionIDs(withExclusion: exclusion)
        guard !ids.isEmpty else { return false }
        return parsedDocument(for: text).tokens.contains { token in
            Self.isExtensionSpan(token, of: ids) && NSIntersectionRange(token.range, range).length > 0
        }
    }

    /// The part of the spelling state `value` that `setSpellingState` may show
    /// over `range`, given the extensions that set `.spelling`: the spelling flag
    /// goes where `range` touches one of their spans, the grammar flag where
    /// `range` lies wholly inside one (a grammar mark on the sentence holding a
    /// span stays). With no such extension, `value` unchanged and `text` not read.
    func extensionSpellingState(_ value: Int, range: NSRange, in text: @autoclosure () -> String) -> Int {
        let ids = extensionIDs(withExclusion: .spelling)
        guard !ids.isEmpty else { return value }
        let spellingFlag = NSAttributedString.SpellingState.spelling.rawValue
        let grammarFlag = NSAttributedString.SpellingState.grammar.rawValue
        var kept = value
        for token in parsedDocument(for: text()).tokens where Self.isExtensionSpan(token, of: ids) {
            if kept & spellingFlag != 0, NSIntersectionRange(token.range, range).length > 0 {
                kept &= ~spellingFlag
            }
            if kept & grammarFlag != 0, range.location >= token.range.location,
               NSMaxRange(range) <= NSMaxRange(token.range) {
                kept &= ~grammarFlag
            }
        }
        return kept
    }

    /// The ranges Writing Tools must also leave alone, after the built-in ones
    /// (`builtIn`, not repeated): every span collapsed under the selection
    /// now, and every span of an extension that sets `.writingTools`, each
    /// clipped to `enclosingRange`, in document order.
    func extensionWritingToolsIgnoredRanges(_ textView: NSTextView, in enclosingRange: NSRange,
                                        after builtIn: [NSValue]) -> [NSValue] {
        var ranges: [NSRange] = []
        if !configuration.rawSourceMode, let storage = textView.textStorage {
            let text = storage.string as NSString
            let selection = textView.selectedRange()
            for span in ExtensionLabelRules.markedSpans(in: storage, around: enclosingRange)
            where ExtensionLabelRules.isCollapsed(span.range, under: selection, in: text, editable: textView.isEditable) {
                ranges.append(span.range)
            }
        }
        let ids = extensionIDs(withExclusion: .writingTools)
        if !ids.isEmpty {
            for token in parsedDocument(for: textView.string).tokens where Self.isExtensionSpan(token, of: ids) {
                ranges.append(token.range)
            }
        }
        guard !ranges.isEmpty else { return [] }
        let already = Set(builtIn.map(\.rangeValue).map { [$0.location, $0.length] })
        var seen: Set<[Int]> = []
        return ranges
            .map { NSIntersectionRange($0, enclosingRange) }
            .filter { $0.length > 0 }
            .sorted { ($0.location, $0.length) < ($1.location, $1.length) }
            .filter { range in
                let key = [range.location, range.length]
                return !already.contains(key) && seen.insert(key).inserted
            }
            .map { NSValue(range: $0) }
    }
}
