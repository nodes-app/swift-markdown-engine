//
//  NativeTextView+SpellingPolicy.swift
//  MarkdownEngine
//
//  Created by Luca Chen on 16.03.26.
//
//  Spell-check suppression inside code spans, code blocks, LaTeX, and other
//  coordinator-flagged tokens — anything that should be exempt from the
//  default underline pass.
//

import AppKit

extension NativeTextView {
    override func setSpellingState(_ value: Int, range charRange: NSRange) {
        // Spell-checker callback — fires from AppKit, potentially several
        // times per keystroke, and does full-document contains() scans below;
        // accumulate so the cost shows up in the PERF frame.
        PerfTrace.accumulate("spellCb") { applySpellingPolicy(value, range: charRange) }
    }

    private func applySpellingPolicy(_ value: Int, range charRange: NSRange) {
        guard value != 0, let storage = textStorage else {
            super.setSpellingState(value, range: charRange)
            return
        }

        let validRange = NSIntersectionRange(charRange, NSRange(location: 0, length: storage.length))
        guard validRange.length > 0 else { return }

        // The styler stores zero on suppressed source. AppKit's proofreading marks
        // are temporary rendering attributes and can span both hidden and visible text.
        var visible: [NSRange] = []
        storage.enumerateAttribute(.spellingState, in: validRange) { state, range, _ in
            if state as? Int != 0 { visible.append(range) }
        }
        guard !visible.isEmpty else { return }

        let text = string
        let coordinator = delegate as? NativeTextViewCoordinator
        let hasCode = text.contains("`")
        let hasLatex = text.contains("$")

        for range in visible {
            if hasCode {
                let inCode = coordinator?.isInsideCode(range: range, in: text)
                    ?? MarkdownDetection.isInsideCodeBlock(range: range, in: text, registry: configuration.extensionRegistry)
                if inCode { continue }
            }

            if hasLatex {
                let inLatex = coordinator?.isInsideLatex(location: range.location, in: text)
                    ?? MarkdownDetection.isInsideLatex(location: range.location, in: text, registry: configuration.extensionRegistry)
                if inLatex { continue }
            }

            if coordinator?.isInsideSpellcheckSuppressedToken(range: range, in: text) == true { continue }

            super.setSpellingState(value, range: range)
        }
    }
}
