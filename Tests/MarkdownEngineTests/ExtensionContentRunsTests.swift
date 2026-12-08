//
//  ExtensionContentRunsTests.swift
//  MarkdownEngineTests
//
//  Per-part styling for an extension's stored text
//  (`MarkdownExtension.contentRuns(for:)`): each part takes its own attributes,
//  marker parts are muted and shrink with the span's own marks, and a run that
//  does not fit the span is dropped. What an extension without runs gets is
//  pinned by `ExtensionDefaultStylingTests`.
//

import AppKit
import Testing
@testable import MarkdownEngine

@MainActor
@Suite("Extension content runs", .serialized)
struct ExtensionContentRunsTests {

    private static let fontSize: CGFloat = 14
    private static var fontName: String { NSFont.systemFont(ofSize: fontSize).fontName }

    static func style(_ text: String, extensions: [any MarkdownExtension] = [],
                      directives: [any MarkdownDirective] = [], caret: Int = -1) -> [StyledRange] {
        var config = MarkdownEditorConfiguration.default
        config.extensions = extensions
        config.directives = directives
        return MarkdownASTStyler.styleAttributes(text: text, fontName: fontName, fontSize: fontSize,
                                                 caretLocation: caret, configuration: config)
    }

    // MARK: - Runs

    typealias Sample = ContentRunsSample
    static let keyColor = Sample.keyColor
    static let locatorColor = Sample.locatorColor
    static let strayColor = Sample.strayColor
    static let text = Sample.text
    static let span = Sample.span
    static let markerParts = Sample.markerParts
    static let keyParts = Sample.keyParts
    static let locatorParts = Sample.locatorParts
    static let separatorParts = Sample.separatorParts
    static var muted: NSColor { MarkdownEditorConfiguration.default.theme.mutedText }
    static var hiddenSize: CGFloat { MarkdownEditorConfiguration.default.markers.hiddenMarkerFontSize }

    static func ext(_ look: LabelExtension.Look) -> LabelExtension {
        LabelExtension(look: look, exclusions: [.brokenLinkTint], runs: Sample.partRuns)
    }

    static func indices(_ parts: [NSRange]) -> [Int] {
        parts.flatMap { (span.location + $0.location)..<(span.location + NSMaxRange($0)) }
    }

    static func color(_ styled: [StyledRange], _ index: Int) -> NSColor? {
        mergedAttributes(styled, at: index)[.foregroundColor] as? NSColor
    }

    /// The font size the character shows: the styled font's, or the body size when none was set.
    static func size(_ styled: [StyledRange], _ index: Int) -> CGFloat {
        (mergedAttributes(styled, at: index)[.font] as? NSFont)?.pointSize ?? fontSize
    }

    @Test("a styled extension's runs colour their parts: keys, locators, separators muted")
    func runsColourSubranges() {
        let styled = Self.style(Self.text, extensions: [Self.ext(.styled)])
        for i in Self.indices(Self.keyParts) {
            #expect(Self.color(styled, i) == Self.keyColor, "key character \(i) is \(String(describing: Self.color(styled, i)))")
        }
        for i in Self.indices(Self.locatorParts) {
            #expect(Self.color(styled, i) == Self.locatorColor, "locator character \(i)")
        }
        for i in Self.indices(Self.separatorParts) {
            #expect(Self.color(styled, i) == Self.muted, "separator character \(i) is not muted")
        }
        for i in Self.indices(Self.markerParts) {
            #expect(Self.color(styled, i) == Self.muted, "marker character \(i) is not muted")
        }
        // Nothing outside the span takes a run colour.
        for i in 0..<(Self.text as NSString).length where !NSLocationInRange(i, Self.span) {
            let c = Self.color(styled, i)
            #expect(c != Self.keyColor && c != Self.locatorColor, "character \(i) outside the span took a run colour")
        }
    }

    @Test("with the caret away, every marker run is shrunk to the hidden-marker size")
    func markerRunsShrinkWhenInactive() {
        let styled = Self.style(Self.text, extensions: [Self.ext(.styled)])
        for i in Self.indices(Self.markerParts) {
            #expect(Self.size(styled, i) == Self.hiddenSize, "marker character \(i) is \(Self.size(styled, i)) pt")
        }
        // Keys, locators and separators keep the body size.
        for i in Self.indices(Self.keyParts + Self.locatorParts + Self.separatorParts) {
            #expect(Self.size(styled, i) == Self.fontSize, "character \(i) is \(Self.size(styled, i)) pt")
        }
    }

    @Test("caret at the start edge, inside or at the end edge: every marker run at body size; one beyond either edge: shrunk again")
    func markerRunsFullSizeWhenActive() {
        let span = Self.span
        for caret in [span.location, span.location + 3, span.location + 10, NSMaxRange(span)] {
            let styled = Self.style(Self.text, extensions: [Self.ext(.styled)], caret: caret)
            for i in Self.indices(Self.markerParts) {
                #expect(Self.size(styled, i) == Self.fontSize, "caret \(caret): marker character \(i) is \(Self.size(styled, i)) pt")
                #expect(Self.color(styled, i) == Self.muted, "caret \(caret): marker character \(i) is not muted")
            }
        }
        for caret in [span.location - 1, NSMaxRange(span) + 1] {
            let styled = Self.style(Self.text, extensions: [Self.ext(.styled)], caret: caret)
            for i in Self.indices(Self.markerParts) {
                #expect(Self.size(styled, i) == Self.hiddenSize, "caret \(caret): marker character \(i) is \(Self.size(styled, i)) pt")
            }
        }
    }

    @Test("runs outside the span, empty, negative or splitting a surrogate pair are dropped; the rest apply")
    func runsOutsideSpanDropped() {
        // "[@a, {𝑝. 3}]": 𝑝 (U+1D45D) is the pair at offsets 6 and 7; the span is 13 units.
        let text = "Alpha [@a, {𝑝. 3}] beta."
        let span = (text as NSString).range(of: "[@a, {𝑝. 3}]")
        #expect(span.length == 13)
        let stray: [NSAttributedString.Key: Any] = [.foregroundColor: Self.strayColor]
        let ext = LabelExtension(look: .styled, exclusions: [.brokenLinkTint], runs: { _ in [
            ExtensionContentRun(range: NSRange(location: 0, length: 2), isMarker: true),
            ExtensionContentRun(range: NSRange(location: 2, length: 1), attributes: [.foregroundColor: Self.keyColor]),
            ExtensionContentRun(range: NSRange(location: 12, length: 1), isMarker: true),
            ExtensionContentRun(range: NSRange(location: 10, length: 5), attributes: stray),                  // partly outside
            ExtensionContentRun(range: NSRange(location: 20, length: 2), attributes: stray, isMarker: true),  // wholly outside
            ExtensionContentRun(range: NSRange(location: -1, length: 2), attributes: stray, isMarker: true),  // negative start
            ExtensionContentRun(range: NSRange(location: 3, length: -1), attributes: stray),                  // negative length
            ExtensionContentRun(range: NSRange(location: 3, length: 0), attributes: stray, isMarker: true),   // empty
            ExtensionContentRun(range: NSRange(location: 7, length: 2), attributes: stray, isMarker: true),   // starts on the trail
            ExtensionContentRun(range: NSRange(location: 4, length: 3), attributes: stray),                   // ends on the lead
        ] })
        let styled = Self.style(text, extensions: [ext])
        for i in 0..<(text as NSString).length {
            #expect(Self.color(styled, i) != Self.strayColor, "a dropped run coloured character \(i)")
        }
        for i in [span.location, span.location + 1, NSMaxRange(span) - 1] {
            #expect(Self.size(styled, i) == Self.hiddenSize, "kept marker run: character \(i) is not shrunk")
        }
        for i in (span.location + 2)..<(NSMaxRange(span) - 1) {
            #expect(Self.size(styled, i) == Self.fontSize, "character \(i) was shrunk by a dropped run")
        }
        #expect(Self.color(styled, span.location + 2) == Self.keyColor, "the kept key run did not apply")
    }

    @Test("label look: a span the caret touches shows its runs; with the caret away it is collapsed, with no run colour")
    func labelLookOpenUsesRuns() {
        let span = Self.span
        let open = Self.style(Self.text, extensions: [Self.ext(.label)], caret: span.location + 3)
        for i in Self.indices(Self.keyParts) {
            #expect(Self.color(open, i) == Self.keyColor, "open label span: key character \(i)")
        }
        for i in Self.indices(Self.locatorParts) {
            #expect(Self.color(open, i) == Self.locatorColor, "open label span: locator character \(i)")
        }
        for i in Self.indices(Self.markerParts) {
            #expect(Self.size(open, i) == Self.fontSize, "open label span: marker character \(i) is shrunk")
        }
        #expect(mergedAttributes(open, at: span.location)[.extensionLabel] == nil, "open label span still has a label")

        let closed = Self.style(Self.text, extensions: [Self.ext(.label)])
        for i in span.location..<NSMaxRange(span) {
            let c = Self.color(closed, i)
            #expect(c != Self.keyColor && c != Self.locatorColor, "collapsed span: character \(i) took a run colour")
        }
        let run = mergedAttributes(closed, at: span.location)[.extensionLabel] as? ExtensionLabelRun
        #expect(run?.text == LabelExtension.labelText("one, {p. 3}; @two"), "collapsed span: no label at its anchor")
    }

    @Test("raw (Markdown) mode: no character takes a run colour")
    func rawModeUntouched() async {
        let found = await LabelHarness.callout { () -> [Int] in
            let h = LabelHarness(text: Self.text, raw: true, config: LabelHarness.labelConfig([Self.ext(.styled)]))
            defer { h.close() }
            var found: [Int] = []
            for i in 0..<h.storage.length {
                let c = h.storage.attribute(.foregroundColor, at: i, effectiveRange: nil) as? NSColor
                if c == Self.keyColor || c == Self.locatorColor { found.append(i) }
            }
            return found
        }
        #expect(found.isEmpty, "raw mode: run colours at \(found)")
    }
}

/// The sample span of the run tests and its parts, worked out by hand.
enum ContentRunsSample {
    static let keyColor = NSColor(srgbRed: 0.1, green: 0.3, blue: 0.9, alpha: 1)
    static let locatorColor = NSColor(srgbRed: 0.8, green: 0.4, blue: 0.0, alpha: 1)
    static let strayColor = NSColor(srgbRed: 0.9, green: 0.0, blue: 0.9, alpha: 1)

    /// "Alpha [@one, {p. 3}; @two] beta.": the span is [6, 26).
    static let text = "Alpha [@one, {p. 3}; @two] beta."
    static let span = NSRange(location: 6, length: 20)

    /// Offsets into the span: "[@", "{", "}", the second "@", "]".
    static let markerParts = [NSRange(location: 0, length: 2), NSRange(location: 7, length: 1),
                              NSRange(location: 12, length: 1), NSRange(location: 15, length: 1),
                              NSRange(location: 19, length: 1)]
    /// "one", "two".
    static let keyParts = [NSRange(location: 2, length: 3), NSRange(location: 16, length: 3)]
    /// "p. 3".
    static let locatorParts = [NSRange(location: 8, length: 4)]
    /// ", " and "; ".
    static let separatorParts = [NSRange(location: 5, length: 2), NSRange(location: 13, length: 2)]

    static let partRuns: @Sendable (ExtensionSpanContext) -> [ExtensionContentRun] = { span in
        ContentRunsSample.markerParts.map { ExtensionContentRun(range: $0, isMarker: true) }
            + ContentRunsSample.keyParts.map {
                ExtensionContentRun(range: $0, attributes: [.foregroundColor: ContentRunsSample.keyColor]) }
            + ContentRunsSample.locatorParts.map {
                ExtensionContentRun(range: $0, attributes: [.foregroundColor: ContentRunsSample.locatorColor]) }
            + ContentRunsSample.separatorParts.map {
                ExtensionContentRun(range: $0, attributes: [.foregroundColor: span.theme.mutedText]) }
    }
}
