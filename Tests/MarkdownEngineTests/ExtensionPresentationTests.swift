//
//  ExtensionPresentationTests.swift
//  MarkdownEngineTests
//
//  An extension chooses, per span and from the span's own text,
//  between styled text, a drawn label and nothing; the caret touching or
//  entering the span shows its stored text (the edge rule markers use); the
//  collapse marker covers every label or hidden span, open or not, one marker
//  per span; a label in several pieces puts each piece on its anchor with the
//  whitespace before a later anchor kept as a visible gap.
//
//  Expected values come from the presentation rules in `ExtensionSpanPresentation.swift`
//  with widths measured by AppKit directly.
//

import AppKit
import Testing
@testable import MarkdownEngine

@MainActor
@Suite("Extension presentation", .serialized)
struct ExtensionPresentationTests {

    private static let fontSize: CGFloat = 14
    private static var font: NSFont { NSFont.systemFont(ofSize: fontSize) }
    private static var hiddenSize: CGFloat { MarkdownEditorConfiguration.default.markers.hiddenMarkerFontSize }

    private static func style(_ text: String, _ ext: LabelExtension, caret: Int = -1) -> [StyledRange] {
        var config = MarkdownEditorConfiguration.default
        config.extensions = [ext]
        return MarkdownASTStyler.styleAttributes(text: text, fontName: font.fontName, fontSize: fontSize,
                                                 caretLocation: caret, configuration: config)
    }

    /// The styled ranges carrying the collapse marker.
    private static func markerRanges(_ styled: [StyledRange]) -> [(NSRange, ExtensionSpanMarker)] {
        styled.compactMap { range, attributes in
            (attributes[.extensionCollapsible] as? ExtensionSpanMarker).map { (range, $0) }
        }
    }

    // MARK: - The choice depends on the span's text

    @Test("the choice and the label text come from the span's own text")
    func choiceFromText() {
        // Content "x" stays styled, content starting "hid" is hidden, anything
        // else is a label made from the content.
        let ext = LabelExtension(choose: { span in
            if span.content == "x" { return .styled }
            if span.content.hasPrefix("hid") { return .hidden }
            return .label([ExtensionLabelPiece(text: "<\(span.content.uppercased())>", anchorOffset: 0)])
        })
        let text = "A [@x] b [@hidden] c [@lab] d."
        let ns = text as NSString
        let styledSpan = ns.range(of: "[@x]")
        let hiddenSpan = ns.range(of: "[@hidden]")
        let labelSpan = ns.range(of: "[@lab]")
        let styled = Self.style(text, ext)
        let markers = Self.markerRanges(styled)

        // Styled: no marker, stored text with the extension's content attributes.
        #expect(!markers.contains { NSIntersectionRange($0.0, styledSpan).length > 0 })
        let styledContent = mergedAttributes(styled, at: styledSpan.location + 2)
        #expect(styledContent[.labelExtensionTestActive] as? Bool == false)
        #expect(styledContent[.extensionLabel] == nil)

        // Hidden: marked as hidden over the whole span, no label anywhere in it.
        let hiddenMarkers = markers.filter { $0.0 == hiddenSpan }
        #expect(hiddenMarkers.count == 1)
        #expect(hiddenMarkers.first?.1.isHidden == true)
        for i in hiddenSpan.location..<NSMaxRange(hiddenSpan) {
            #expect(mergedAttributes(styled, at: i)[.extensionLabel] == nil, "hidden span has a label at \(i)")
        }

        // Label: marked as a label; the anchor carries the text built from "lab".
        let labelMarkers = markers.filter { $0.0 == labelSpan }
        #expect(labelMarkers.count == 1)
        #expect(labelMarkers.first?.1.isHidden == false)
        let run = mergedAttributes(styled, at: labelSpan.location)[.extensionLabel] as? ExtensionLabelRun
        #expect(run?.text == "<LAB>")
    }

    // MARK: - Active spans show the stored text

    @Test("a span the caret is inside shows its stored text, whatever the extension answers",
          arguments: [LabelExtension.Look.label, .hidden])
    func activeShowsStoredText(look: LabelExtension.Look) async {
        let layout = LabelLayout.a
        let span = layout.spans[0]   // [11,17) "[@one]"
        let checks = await LabelHarness.callout { () -> LabelChecks in
            // Out of the broken-link tint, so the open span's markers show the plain mute.
            let h = LabelHarness(text: layout.text, raw: false,
                                  config: LabelHarness.labelConfig([LabelExtension(look: look, exclusions: [.brokenLinkTint])]))
            defer { h.close() }
            var checks = LabelChecks()
            let base = h.textView.baseFont.pointSize
            let muted = LabelHarness.labelConfig([]).theme.mutedText

            h.place(caret: span.location + 1)
            checks.expect(h.labelRuns.isEmpty, "a label is still drawn with the caret inside: \(h.labelRuns.map(\.anchor))")
            for i in span.location..<NSMaxRange(span) {
                let font = h.storage.attribute(.font, at: i, effectiveRange: nil) as? NSFont
                checks.expect(font?.pointSize == base, "open span: font at \(i) is \(font?.pointSize ?? -1), not \(base)")
                checks.expect(!isClear(h.storage.attribute(.foregroundColor, at: i, effectiveRange: nil)),
                              "open span: character \(i) is still clear")
            }
            // Content attributes were asked for with isActive = true.
            let content = NSRange(location: span.location + 2, length: span.length - 3)
            for i in content.location..<NSMaxRange(content) {
                checks.expect(h.storage.attribute(.labelExtensionTestActive, at: i, effectiveRange: nil) as? Bool == true,
                              "open span: content at \(i) not styled as active")
            }
            // Markers are muted, as for every other construct.
            for i in [span.location, span.location + 1, NSMaxRange(span) - 1] {
                let color = h.storage.attribute(.foregroundColor, at: i, effectiveRange: nil) as? NSColor
                checks.expect(color == muted, "open span: marker at \(i) is \(String(describing: color)), not muted")
            }

            // Moving away collapses it again.
            h.place(caret: 0)
            let content0 = h.storage.attribute(.font, at: span.location + 2, effectiveRange: nil) as? NSFont
            checks.expect(content0?.pointSize ?? 99 < 1, "caret away: content at \(span.location + 2) not collapsed")
            if case .label = look {
                checks.expect(h.labelRun(at: span.location)?.text == "(One)",
                              "caret away: no \"(One)\" label at \(span.location)")
            }
            return checks
        }
        checks.verify(minimum: 10)
    }

    @Test("the caret at either edge of a span opens it; one character outside leaves it collapsed",
          arguments: [LabelExtension.Look.label, .hidden])
    func bothEdgesReveal(look: LabelExtension.Look) async {
        let layout = LabelLayout.a
        let span = layout.spans[0]   // [11,17)
        // Edge rule: a bare caret opens L when L.loc ≤ c ≤ L.max.
        let cases: [(caret: Int, open: Bool)] = [(10, false), (11, true), (12, true),
                                                 (16, true), (17, true), (18, false)]
        let checks = await LabelHarness.callout { () -> LabelChecks in
            let h = LabelHarness(text: layout.text, raw: false,
                                  config: LabelHarness.labelConfig([LabelExtension(look: look)]))
            defer { h.close() }
            var checks = LabelChecks()
            let base = h.textView.baseFont.pointSize
            let probe = span.location + 3   // inside the content
            for (caret, open) in cases {
                h.place(caret: caret)
                let size = (h.storage.attribute(.font, at: probe, effectiveRange: nil) as? NSFont)?.pointSize ?? -1
                let hasLabel = h.labelRun(at: span.location) != nil
                if open {
                    checks.expect(size == base && !hasLabel,
                                  "caret \(caret): span should show its stored text (size \(size), label \(hasLabel))")
                } else {
                    checks.expect(size < 1, "caret \(caret): span should be collapsed (size \(size))")
                    if case .label = look {
                        checks.expect(hasLabel, "caret \(caret): collapsed span has no label")
                    }
                }
            }
            return checks
        }
        checks.verify(minimum: 6)
    }

    // MARK: - Hidden

    @Test("a hidden span collapses to nothing: zero width, clear, no label, no spelling")
    func hiddenCollapsesToNothing() async {
        let layout = LabelLayout.a
        let span = layout.spans[0]
        let checks = await LabelHarness.callout { () -> LabelChecks in
            let h = LabelHarness(text: layout.text, raw: false,
                                  config: LabelHarness.labelConfig([LabelExtension(look: .hidden)]))
            defer { h.close() }
            var checks = LabelChecks()
            h.place(caret: 0)
            checks.expect(h.labelRuns.isEmpty, "a hidden span drew a label: \(h.labelRuns.map(\.anchor))")
            for i in span.location..<NSMaxRange(span) {
                let font = h.storage.attribute(.font, at: i, effectiveRange: nil) as? NSFont
                checks.expect(font?.pointSize == Self.hiddenSize, "hidden: font at \(i) is \(font?.pointSize ?? -1)")
                checks.expect(isClear(h.storage.attribute(.foregroundColor, at: i, effectiveRange: nil)),
                              "hidden: character \(i) is not clear")
                checks.expect(h.storage.attribute(.spellingState, at: i, effectiveRange: nil) as? Int == 0,
                              "hidden: character \(i) is still spell-checked")
            }
            // The text after the span starts where the span starts.
            if let start = h.glyphPosition(at: span.location), let after = h.glyphPosition(at: NSMaxRange(span)) {
                checks.expect(abs(after.x - start.x) < 0.5,
                              "hidden span still takes \(after.x - start.x) pt")
            } else {
                checks.expect(false, "no layout position for the hidden span")
            }
            return checks
        }
        checks.verify(minimum: 20)
    }

    // MARK: - The collapse marker

    @Test("the collapse marker covers each label span whole, one per span, open or collapsed")
    func markerOnActiveAndInactive() async {
        let layout = LabelLayout.b
        let (l1, l2) = (layout.spans[0], layout.spans[1])   // [6,12), [12,18)
        let checks = await LabelHarness.callout { () -> LabelChecks in
            var checks = LabelChecks()
            do {
                let h = LabelHarness(text: layout.text, raw: false,
                                      config: LabelHarness.labelConfig([LabelExtension(look: .label)]))
                defer { h.close() }
                for caret in [0, l1.location + 1, l2.location + 1, NSMaxRange(l2)] {
                    h.place(caret: caret)
                    let m1 = h.collapseMarker(at: l1.location)
                    let m2 = h.collapseMarker(at: l2.location)
                    checks.expect(m1?.range == l1, "caret \(caret): marker at \(l1.location) covers \(String(describing: m1?.range)), not \(l1)")
                    checks.expect(m2?.range == l2, "caret \(caret): marker at \(l2.location) covers \(String(describing: m2?.range)), not \(l2)")
                    checks.expect(m1 != nil && m2 != nil && m1!.marker !== m2!.marker,
                                  "caret \(caret): adjacent spans share one marker object")
                    checks.expect(h.collapseMarker(at: l1.location - 1) == nil, "caret \(caret): marker before the span")
                    checks.expect(h.collapseMarker(at: NSMaxRange(l2)) == nil, "caret \(caret): marker after the spans")
                }
            }
            // A styled extension, and no extension at all, write no marker.
            for config in [LabelHarness.labelConfig([LabelExtension(look: .styled)]), LabelHarness.labelConfig([])] {
                let h = LabelHarness(text: layout.text, raw: false, config: config)
                defer { h.close() }
                h.place(caret: 0)
                var found = false
                h.storage.enumerateAttribute(.extensionCollapsible, in: NSRange(location: 0, length: h.storage.length)) { value, _, _ in
                    if value != nil { found = true }
                }
                checks.expect(!found, "a marker was written with \(config.extensions.isEmpty ? "no extension" : "a styled extension")")
            }
            return checks
        }
        checks.verify(minimum: 22)
    }

    // MARK: - Several pieces

    @Test("a label in pieces: each anchor carries its piece and width, the space before a later anchor is a visible gap")
    func multiPieceAttributes() {
        let text = "See [@alpha; @beta] here."
        let ns = text as NSString
        let span = ns.range(of: "[@alpha; @beta]")          // [4,19)
        let secondAnchor = ns.range(of: "@beta").location   // 13
        let gap = secondAnchor - 1                           // 12, a space
        let styled = Self.style(text, LabelExtension(look: .perKey))
        let font = Self.font

        // Spelling off over the whole span; one label marker over it.
        for i in span.location..<NSMaxRange(span) {
            #expect(mergedAttributes(styled, at: i)[.spellingState] as? Int == 0, "spelling on at \(i)")
        }
        let markers = Self.markerRanges(styled)
        #expect(markers.count == 1 && markers.first?.0 == span && markers.first?.1.isHidden == false)

        // First anchor: "[" carries "(Alpha;", the inherited font, clear, and
        // kern = piece width − the anchor's own advance.
        let first = mergedAttributes(styled, at: span.location)
        let run1 = first[.extensionLabel] as? ExtensionLabelRun
        #expect(run1?.text == "(Alpha;")
        #expect((first[.font] as? NSFont)?.pointSize == Self.fontSize)
        #expect(isClear(first[.foregroundColor]))
        let kern1 = first[.kern] as? CGFloat ?? .nan
        #expect(abs(kern1 - (measuredWidth("(Alpha;", font) - measuredWidth("[", font))) < 0.01,
                "first anchor kern \(kern1)")

        // The gap: the space before "@beta" keeps the inherited font, clear, no kern, no label.
        let gapAttributes = mergedAttributes(styled, at: gap)
        #expect(ns.character(at: gap) == 0x20)
        #expect((gapAttributes[.font] as? NSFont)?.pointSize == Self.fontSize, "gap font")
        #expect(isClear(gapAttributes[.foregroundColor]), "gap colour")
        #expect(gapAttributes[.kern] == nil, "gap has kern \(String(describing: gapAttributes[.kern]))")
        #expect(gapAttributes[.extensionLabel] == nil)

        // Second anchor: "@" of "@beta" carries "Beta)".
        let second = mergedAttributes(styled, at: secondAnchor)
        let run2 = second[.extensionLabel] as? ExtensionLabelRun
        #expect(run2?.text == "Beta)")
        #expect((second[.font] as? NSFont)?.pointSize == Self.fontSize)
        let kern2 = second[.kern] as? CGFloat ?? .nan
        #expect(abs(kern2 - (measuredWidth("Beta)", font) - measuredWidth("@", font))) < 0.01,
                "second anchor kern \(kern2)")
        #expect(run1 !== run2)

        // Everything else in the span collapses: hidden font, clear, negative kern.
        let others = Array((span.location + 1)..<gap) + Array((secondAnchor + 1)..<NSMaxRange(span))
        for i in others {
            let attributes = mergedAttributes(styled, at: i)
            #expect((attributes[.font] as? NSFont)?.pointSize == Self.hiddenSize, "font at \(i)")
            #expect(isClear(attributes[.foregroundColor]), "colour at \(i)")
            #expect((attributes[.kern] as? CGFloat ?? 0) < 0, "kern at \(i)")
            #expect(attributes[.extensionLabel] == nil, "label at \(i)")
        }
        // Nothing outside the span is touched.
        #expect(mergedAttributes(styled, at: span.location - 1)[.extensionLabel] == nil)
        #expect(mergedAttributes(styled, at: NSMaxRange(span))[.kern] == nil)
    }
}
