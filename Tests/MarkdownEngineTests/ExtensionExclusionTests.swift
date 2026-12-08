//
//  ExtensionExclusionTests.swift
//  MarkdownEngineTests
//
//  An extension's opt-outs (`ExtensionExclusions`) and the Writing Tools
//  rule for collapsed spans, each checked at its decision point with an
//  opposite control: the same extension without the opt-in.
//
//  * autocorrect: the caret inside an opted-in span turns automatic spelling
//    correction off, as inside a link; without the opt-in it stays on;
//  * spelling: a spelling mark on an opted-in span is refused; without the
//    opt-in it is applied. A grammar mark is refused only wholly inside the
//    span: the sentence holding it keeps its grammar mark;
//  * Writing Tools: every collapsed span is ignored, opt-in or not; an
//    opted-in extension's open or styled spans are ignored too; with no extension,
//    or a `.styled` one without the opt-in, the ranges are the built-in ones exactly;
//  * broken-link tint: absent on an opted-in span, present on the same span
//    without the opt-in (styled, or a label span the caret has opened).
//
//  Expected values come from the rules: the editor's own ignored kinds (code,
//  formulas, links, embeds, images, tables; see
//  `WritingToolsIgnoredRangesTests`) and `ExtensionExclusions`.
//

import AppKit
import Testing
@testable import MarkdownEngine

@MainActor
@Suite("Extension exclusions", .serialized)
struct ExtensionExclusionTests {

    // MARK: - Helpers

    /// The ignored ranges Writing Tools is given for the whole text, as the
    /// substrings they cover.
    private static func writingToolsIgnored(_ h: LabelHarness, in range: NSRange? = nil) -> [String] {
        let ns = h.textView.string as NSString
        guard #available(macOS 15.0, *) else { return ["macOS 15 needed"] }
        return h.coordinator.textView(h.textView,
                                      writingToolsIgnoredRangesInEnclosingRange: range ?? NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.rangeValue) }
    }

    /// Whether any character of `range` carries a non-zero spelling state as
    /// the layout manager renders it (where `setSpellingState` puts it).
    private static func spellingMarked(_ h: LabelHarness, in range: NSRange) -> Bool {
        guard let tlm = h.textView.textLayoutManager, let tcm = tlm.textContentManager else { return false }
        let docStart = tlm.documentRange.location
        var found = false
        tlm.enumerateRenderingAttributes(from: docStart, reverse: false) { _, attributes, textRange in
            let lo = tcm.offset(from: docStart, to: textRange.location)
            let hi = tcm.offset(from: docStart, to: textRange.endLocation)
            if let state = attributes[.spellingState] as? Int, state != 0,
               min(hi, NSMaxRange(range)) > max(lo, range.location) {
                found = true
                return false
            }
            return true
        }
        return found
    }

    /// The spelling state the layout manager renders on the character at
    /// `index` (0 when none): the raw value of `NSAttributedString.SpellingState`
    /// `.spelling`, `.grammar`, or both.
    private static func spellingState(_ h: LabelHarness, at index: Int) -> Int {
        guard let tlm = h.textView.textLayoutManager, let tcm = tlm.textContentManager else { return -1 }
        let docStart = tlm.documentRange.location
        var state = 0
        tlm.enumerateRenderingAttributes(from: docStart, reverse: false) { _, attributes, textRange in
            let lo = tcm.offset(from: docStart, to: textRange.location)
            let hi = tcm.offset(from: docStart, to: textRange.endLocation)
            guard lo <= index else { return false }
            if index < hi {
                state = attributes[.spellingState] as? Int ?? 0
                return false
            }
            return true
        }
        return state
    }

    private static func sameColor(_ a: Any?, _ b: NSColor) -> Bool {
        guard let a = (a as? NSColor)?.usingColorSpace(.sRGB), let b = b.usingColorSpace(.sRGB) else { return false }
        return abs(a.redComponent - b.redComponent) < 0.002 && abs(a.greenComponent - b.greenComponent) < 0.002
            && abs(a.blueComponent - b.blueComponent) < 0.002 && abs(a.alphaComponent - b.alphaComponent) < 0.002
    }

    // MARK: - Autocorrect

    @Test("autocorrect: the caret inside an opted-in span turns automatic correction off; without the opt-in it stays on")
    func autocorrect() async {
        let text = "Alpha [@one] beta."
        let span = (text as NSString).range(of: "[@one]")
        let inside = span.location + 2
        for optedIn in [true, false] {
            let checks = await LabelHarness.callout { () -> LabelChecks in
                var config = LabelHarness.labelConfig([LabelExtension(look: .label, exclusions: optedIn ? [.autocorrect] : [])])
                config.spellChecking = SpellCheckingPolicy(continuousSpellChecking: false, grammarChecking: false,
                                                           automaticSpellingCorrection: true,
                                                           automaticQuoteSubstitution: false)
                let h = LabelHarness(text: text, raw: false, config: config)
                defer { h.close() }
                var checks = LabelChecks()
                let label = optedIn ? "with the opt-in" : "without the opt-in"

                // The decision point itself.
                checks.expect(h.coordinator.isInsideSpellcheckSuppressedToken(location: inside, in: text) == optedIn,
                              "isInsideSpellcheckSuppressedToken at \(inside) is not \(optedIn) \(label)")
                checks.expect(!h.coordinator.isInsideSpellcheckSuppressedToken(location: 1, in: text),
                              "isInsideSpellcheckSuppressedToken outside the span is true \(label)")

                // What the user gets: correction on outside the span, and inside
                // it off only with the opt-in.
                h.place(caret: (text as NSString).length)
                h.coordinator.cachedSpellingDisabled = nil
                h.place(caret: 1)
                checks.expect(h.textView.isAutomaticSpellingCorrectionEnabled,
                              "precondition: automatic correction is off with the caret outside the span \(label)")
                h.place(caret: inside)
                checks.expect(h.textView.isAutomaticSpellingCorrectionEnabled == !optedIn,
                              "automatic correction with the caret inside the span is \(h.textView.isAutomaticSpellingCorrectionEnabled ? "on" : "off") \(label)")
                return checks
            }
            checks.verify(minimum: 4)
        }
    }

    // MARK: - Spelling

    @Test("spelling: a spelling mark on an opted-in span is refused; without the opt-in it is applied")
    func spelling() async {
        let text = "Alpha [@onee] betta."
        let ns = text as NSString
        let span = ns.range(of: "[@onee]")
        let content = NSRange(location: span.location + 2, length: span.length - 3)
        let outside = ns.range(of: "betta")
        for optedIn in [true, false] {
            let checks = await LabelHarness.callout { () -> LabelChecks in
                let h = LabelHarness(text: text, raw: false,
                                      config: LabelHarness.labelConfig([LabelExtension(look: .label,
                                                                                    exclusions: optedIn ? [.spelling] : [])]))
                defer { h.close() }
                var checks = LabelChecks()
                let label = optedIn ? "with the opt-in" : "without the opt-in"
                // The stored text shows: the caret is inside the span.
                h.place(caret: content.location + 1)

                checks.expect(h.coordinator.touchesExcludedExtensionSpan(.spelling, range: content, in: text) == optedIn,
                              "the spelling exclusion test on the span is not \(optedIn) \(label)")
                checks.expect(!Self.spellingMarked(h, in: content), "precondition: the span is already marked \(label)")

                h.textView.setSpellingState(1, range: content)
                h.textView.setSpellingState(1, range: outside)
                h.turn()
                checks.expect(Self.spellingMarked(h, in: content) == !optedIn,
                              "spelling mark on the span \(Self.spellingMarked(h, in: content) ? "applied" : "refused") \(label)")
                checks.expect(Self.spellingMarked(h, in: outside),
                              "spelling mark on a word outside the span was refused \(label)")
                return checks
            }
            checks.verify(minimum: 4)
        }
    }

    @Test("spelling opt-out: a spelling mark touching the span, or a grammar mark wholly inside it, is refused; a grammar mark on the sentence holding it is applied")
    func spellingOptOutKeepsSentenceGrammar() async {
        let text = "Alpha [@onee] betta gamma."
        let ns = text as NSString
        let span = ns.range(of: "[@onee]")
        let content = NSRange(location: span.location + 2, length: span.length - 3)
        let sentence = NSRange(location: 0, length: ns.length)
        let gamma = ns.range(of: "gamma").location
        let spelling = NSAttributedString.SpellingState.spelling.rawValue
        let grammar = NSAttributedString.SpellingState.grammar.rawValue
        let checks = await LabelHarness.callout { () -> LabelChecks in
            let h = LabelHarness(text: text, raw: false,
                                  config: LabelHarness.labelConfig([LabelExtension(look: .label, exclusions: [.spelling])]))
            defer { h.close() }
            var checks = LabelChecks()
            // The stored text shows: the caret is inside the span.
            h.place(caret: content.location + 1)
            checks.expect(h.coordinator.touchesExcludedExtensionSpan(.spelling, range: sentence, in: text),
                          "precondition: the sentence does not touch the opted-out span")
            checks.expect(!Self.spellingMarked(h, in: sentence), "precondition: the sentence is already marked")

            // A spelling mark on the span, then a grammar mark wholly inside it: both refused.
            h.textView.setSpellingState(spelling, range: content)
            h.textView.setSpellingState(grammar, range: content)
            h.turn()
            checks.expect(Self.spellingState(h, at: content.location) == 0,
                          "a spelling or grammar mark inside the span was applied (state \(Self.spellingState(h, at: content.location)))")

            // Both flags over a range running from outside into the span: the grammar mark only.
            h.textView.setSpellingState(spelling | grammar, range: NSRange(location: 0, length: NSMaxRange(span)))
            h.turn()
            checks.expect(Self.spellingState(h, at: 1) == grammar,
                          "both flags from outside into the span: state \(Self.spellingState(h, at: 1)) outside it, expected the grammar mark only (\(grammar))")
            checks.expect(Self.spellingState(h, at: content.location) == grammar,
                          "both flags from outside into the span: state \(Self.spellingState(h, at: content.location)) inside it, expected the grammar mark only (\(grammar))")

            // A grammar mark on the whole sentence holding the span: applied, over the span too.
            h.textView.setSpellingState(grammar, range: sentence)
            h.turn()
            checks.expect(Self.spellingState(h, at: gamma) == grammar,
                          "the grammar mark on the sentence was refused (state at \"gamma\" \(Self.spellingState(h, at: gamma)))")
            checks.expect(Self.spellingState(h, at: content.location) == grammar,
                          "the grammar mark on the sentence is missing over the span (state \(Self.spellingState(h, at: content.location)))")
            return checks
        }
        checks.verify(minimum: 7)
    }

    // MARK: - Writing Tools

    /// Code, one span collapsed (`[@one]`) and one opened by the caret (`[@two]`).
    private static let writingToolsText = "Run `code` here [@one] and [@two] end."

    @Test("Writing Tools: an opted-in extension's open and styled spans are ignored, with the collapsed ones")
    func writingToolsIgnoredRanges() async {
        let text = Self.writingToolsText
        let open = (text as NSString).range(of: "[@two]")
        for look in [LabelExtension.Look.label, .styled] {
            let kept = await LabelHarness.callout { () -> [String] in
                let h = LabelHarness(text: text, raw: false,
                                      config: LabelHarness.labelConfig([LabelExtension(look: look, exclusions: [.writingTools])]))
                defer { h.close() }
                h.place(caret: open.location + 2)
                return Self.writingToolsIgnored(h)
            }
            #expect(kept == ["`code`", "[@one]", "[@two]"], "look \(look)")
        }
    }

    @Test("Writing Tools: collapsed spans are always ignored, opt-in or not; an open span without the opt-in is not",
          arguments: [LabelExtension.Look.label, .hidden])
    func writingToolsAlwaysIgnoresCollapsed(look: LabelExtension.Look) async {
        let text = Self.writingToolsText
        let ns = text as NSString
        let open = ns.range(of: "[@two]")
        let result = await LabelHarness.callout { () -> (whole: [String], clipped: [String]) in
            let h = LabelHarness(text: text, raw: false, config: LabelHarness.labelConfig([LabelExtension(look: look)]))
            defer { h.close() }
            h.place(caret: open.location + 2)
            // An enclosing range that ends inside the collapsed span is clipped to it.
            let start = ns.range(of: "here").location
            let clipped = NSRange(location: start, length: ns.range(of: "[@one]").location + 3 - start)
            return (Self.writingToolsIgnored(h), Self.writingToolsIgnored(h, in: clipped))
        }
        // Upstream's ranges (the code span), then the collapsed span.
        #expect(result.whole == ["`code`", "[@one]"])
        #expect(result.clipped == ["[@o"])
    }

    @Test("Writing Tools: with no extension, or a styled one without the opt-in, the ranges are the built-in ones exactly")
    func writingToolsDefaultUnchanged() async {
        let text = """
        Fix this sentence, run `brew install foo` and see $e=mc^2$ with [@smith2020].

        ```
        let x = 1
        ```

        Read [[Some Note]], the [docs](https://example.com), [@jones; @lee] and ![chart](chart.png).
        """
        // Upstream's rules: inline code, inline and block formulas, code blocks,
        // links, wiki links, image embeds and links, tables; nothing else.
        let builtIn = ["`brew install foo`", "$e=mc^2$", "```\nlet x = 1\n```", "[[Some Note]]",
                        "[docs](https://example.com)", "![chart](chart.png)"]
        let noExtension = await LabelHarness.callout { () -> [String] in
            let h = LabelHarness.control(text)
            defer { h.close() }
            return Self.writingToolsIgnored(h)
        }
        #expect(noExtension == builtIn, "no extension")
        let styled = await LabelHarness.callout { () -> (ignored: [String], spans: Int) in
            let h = LabelHarness(text: text, raw: false, config: LabelHarness.labelConfig([LabelExtension(look: .styled)]))
            defer { h.close() }
            let spans = h.coordinator.parsedDocument(for: h.textView.string).tokens.filter {
                $0.kind == .extensionSpan("test-label")
            }
            return (Self.writingToolsIgnored(h), spans.count)
        }
        #expect(styled.spans == 2, "precondition: the styled extension's two spans are parsed")
        #expect(styled.ignored == builtIn, "a styled extension without the opt-in")
    }

    // MARK: - Broken-link tint

    @Test("broken-link tint: absent on an opted-in span, present without the opt-in (styled, and a label span opened by the caret)")
    func brokenLinkTint() {
        let text = "A [@one] b."
        let span = (text as NSString).range(of: "[@one]")
        let contentChar = span.location + 3
        for (look, caret) in [(LabelExtension.Look.styled, 0), (.label, span.location + 2)] {
            for optedIn in [true, false] {
                var config = MarkdownEditorConfiguration.default
                config.extensions = [LabelExtension(look: look, exclusions: optedIn ? [.brokenLinkTint] : [])]
                let faded = config.theme.incompleteLink.withAlphaComponent(config.link.incompleteLinkAlpha)
                let styled = MarkdownASTStyler.styleAttributes(text: text, fontName: NSFont.systemFont(ofSize: 14).fontName,
                                                               fontSize: 14, caretLocation: caret, configuration: config)
                let color = mergedAttributes(styled, at: contentChar)[.foregroundColor]
                #expect(Self.sameColor(color, faded) == !optedIn,
                        "look \(look), \(optedIn ? "with" : "without") the opt-in: the content colour is \(String(describing: color))")
            }
        }
    }
}
