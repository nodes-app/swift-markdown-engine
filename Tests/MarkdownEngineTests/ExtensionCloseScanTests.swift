//
//  ExtensionCloseScanTests.swift
//  MarkdownEngineTests
//
//  `InlineSyntax.closeMayRecurInContent`: with the opt-in, a
//  lone occurrence of the close mark's first character inside the content no
//  longer aborts the span, so `<!-- a - b -->` is one span closing at the first
//  exact `-->`. Without it the default rule holds; a newline aborts either way.
//  The flag is part of the grammar fingerprint, so parse caches never mix them.
//

import Foundation
import Testing
@testable import MarkdownEngine

@Suite("Extension scanner: close mark may recur in content")
struct ExtensionCloseScanTests {

    private static func comment(closeMayRecur: Bool) -> LabelExtension {
        LabelExtension(id: "comment", open: "<!--", close: "-->", look: .styled, closeMayRecur: closeMayRecur)
    }

    private static func spans(_ text: String, closeMayRecur: Bool) -> [ExtensionInlineNode] {
        let registry = ExtensionRegistry(extensions: [comment(closeMayRecur: closeMayRecur)])
        return InlineParser.parse(text, registry: registry).compactMap { node in
            if case .ext(let ext) = node { return ext }
            return nil
        }
    }

    /// The span the rule describes: from `<!--` to the end of the FIRST exact
    /// `-->` after it; content between the two marks.
    private static func expected(_ text: String) -> (range: NSRange, content: NSRange) {
        let ns = text as NSString
        let open = ns.range(of: "<!--")
        let close = ns.range(of: "-->", options: [], range: NSRange(location: NSMaxRange(open),
                                                                     length: ns.length - NSMaxRange(open)))
        return (NSRange(location: open.location, length: NSMaxRange(close) - open.location),
                NSRange(location: NSMaxRange(open), length: close.location - NSMaxRange(open)))
    }

    @Test("with the opt-in, a lone '-' in the content does not end the span")
    func closeMayRecur() {
        let text = "x <!-- a - b --> y"
        let found = Self.spans(text, closeMayRecur: true)
        let want = Self.expected(text)
        #expect(found.count == 1)
        #expect(found.first?.range == want.range)
        #expect(found.first?.contentRange == want.content)
        #expect(found.first?.markers == [NSRange(location: want.range.location, length: 4),
                                         NSRange(location: NSMaxRange(want.content), length: 3)])
    }

    @Test("without it, the default rule holds: a lone '-' aborts the span")
    func defaultStillAborts() {
        #expect(Self.spans("x <!-- a - b --> y", closeMayRecur: false).isEmpty)
        // And a span with no lone '-' still parses the same with or without the flag.
        let plain = "x <!-- a b --> y"
        let without = Self.spans(plain, closeMayRecur: false)
        #expect(without.count == 1 && without.first?.range == Self.expected(plain).range)
        #expect(Self.spans(plain, closeMayRecur: true).map(\.range) == without.map(\.range))
    }

    @Test("a newline still aborts the span with the opt-in")
    func newlineAbortsWithFlag() {
        #expect(Self.spans("<!-- a - b\nc -->", closeMayRecur: true).isEmpty)
        #expect(Self.spans("<!-- a\n -->", closeMayRecur: true).isEmpty)
    }

    @Test("'--->' closes at the first exact '-->', keeping the extra '-' in the content")
    func tripleDashClose() {
        let text = "<!-- a --->"
        let found = Self.spans(text, closeMayRecur: true)
        // Content " a -" (4…7), close "-->" (8…10), the whole string is the span.
        #expect(found.count == 1)
        #expect(found.first?.range == NSRange(location: 0, length: 11))
        #expect(found.first?.contentRange == NSRange(location: 4, length: 4))
        #expect(found.first?.contentRange == Self.expected(text).content)
    }

    @Test("lone and double dashes inside the content are content")
    func loneAndDoubleDashInContent() {
        let text = "before <!-- a - b -- c --> after <!-- d -->"
        let found = Self.spans(text, closeMayRecur: true)
        let ns = text as NSString
        let first = Self.expected(text)
        let secondOpen = ns.range(of: "<!-- d").location
        #expect(found.count == 2)
        #expect(found.first?.range == first.range)
        #expect(ns.substring(with: found.first?.contentRange ?? NSRange()) == " a - b -- c ")
        #expect(found.last?.range == NSRange(location: secondOpen, length: ns.length - secondOpen))
    }

    @Test("the flag is part of the grammar fingerprint; existing fingerprints are unchanged")
    func fingerprintDiffers() {
        let off = ExtensionRegistry(extensions: [Self.comment(closeMayRecur: false)])
        let on = ExtensionRegistry(extensions: [Self.comment(closeMayRecur: true)])
        let offAgain = ExtensionRegistry(extensions: [Self.comment(closeMayRecur: false)])
        #expect(off.fingerprint != on.fingerprint)
        #expect(off.fingerprint == offAgain.fingerprint)
        #expect(on.fingerprint == ExtensionRegistry(extensions: [Self.comment(closeMayRecur: true)]).fingerprint)
        // The earlier form, written out from its rule: id, "i", open, close and the
        // four earlier flags, free text length-prefixed. A registry without the new
        // flag keeps exactly this.
        #expect(off.fingerprint == "7.comment,i,4.<!--,3.-->,false,true,true,false")
    }
}
