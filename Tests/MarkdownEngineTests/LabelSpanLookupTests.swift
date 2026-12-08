//
//  LabelSpanLookupTests.swift
//  MarkdownEngineTests
//
//  The span lookups the label rules run on every command, edit
//  and selection change (`ExtensionLabelRules.markedSpans`,
//  `spanStrictlyContaining`) find each marked span whole, even when its text
//  is split into several attribute runs (bold inside it, the label run
//  on its anchor), and keep two touching spans apart. A plain effective range
//  stops at the first run boundary, so a span made of several runs is the case
//  that needs the longest effective range.
//
//  Expected spans come from the marker ranges the test lays down itself: the
//  window rule ("every span the range touches, one character beyond each end
//  included") and "strictly inside" (`L.loc < index < L.max`) are worked out
//  here from those ranges, apart from the engine.
//

import AppKit
import Testing
@testable import MarkdownEngine

@Suite("Extension span lookup")
struct LabelSpanLookupTests {

    /// Three marked spans, the first two touching. The first holds four runs
    /// (a label run on its anchor, plain text, bold, plain text); the second, a
    /// hidden one, holds two (a kern change in its middle).
    static func fixture() -> (storage: NSAttributedString, spans: [ExtensionMarkedSpan]) {
        let text = "See [@one **bold** two][@three] and [@four] end."
        let ns = text as NSString
        let body = NSFont.systemFont(ofSize: 14)
        let storage = NSMutableAttributedString(string: text, attributes: [.font: body])
        let first = ns.range(of: "[@one **bold** two]")
        let second = ns.range(of: "[@three]")
        let third = ns.range(of: "[@four]")
        storage.addAttribute(.extensionCollapsible, value: ExtensionSpanMarker(extensionID: "cite", isHidden: false), range: first)
        storage.addAttribute(.extensionCollapsible, value: ExtensionSpanMarker(extensionID: "cite", isHidden: true), range: second)
        storage.addAttribute(.extensionCollapsible, value: ExtensionSpanMarker(extensionID: "cite", isHidden: false), range: third)
        storage.addAttribute(.extensionLabel, value: ExtensionLabelRun(text: "(One)", font: body, color: nil, width: 30),
                             range: NSRange(location: first.location, length: 1))
        storage.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 14), range: ns.range(of: "**bold**"))
        storage.addAttribute(.kern, value: 0.5, range: NSRange(location: second.location + 3, length: 3))
        return (storage, [ExtensionMarkedSpan(range: first, kind: .label),
                          ExtensionMarkedSpan(range: second, kind: .hidden),
                          ExtensionMarkedSpan(range: third, kind: .label)])
    }

    @Test("precondition: the first two spans are each split into several attribute runs")
    func spansHaveSeveralRuns() {
        let (storage, spans) = Self.fixture()
        for span in spans.prefix(2) {
            var runs = 0
            storage.enumerateAttributes(in: span.range) { _, _, _ in runs += 1 }
            #expect(runs >= 2, "span \(span.range) is \(runs) run(s): the lookups would pass with a plain effective range")
        }
    }

    @Test("markedSpans returns every span the range touches (one character beyond each end), whole, in order")
    func markedSpansWhole() {
        let (storage, spans) = Self.fixture()
        let length = storage.length
        var cases = 0
        var failures: [String] = []
        for location in 0...length {
            for size in [0, 1, 2, 5, 12] where location + size <= length {
                let range = NSRange(location: location, length: size)
                // The window: one character before the range and one after, inside the text.
                let lo = max(0, location - 1)
                let hi = min(length, location + size + 1)
                let expected = spans.filter { $0.range.location < hi && NSMaxRange($0.range) > lo }
                let found = ExtensionLabelRules.markedSpans(in: storage, around: range)
                cases += 1
                if found != expected {
                    failures.append("around \(range): \(found.map(\.range)), expected \(expected.map(\.range))")
                }
            }
        }
        #expect(cases > 200, "only \(cases) ranges tried")
        #expect(failures.isEmpty, "\(failures.count) wrong lookups; the first: \(failures.prefix(8).joined(separator: "; "))")
    }

    @Test("spanStrictlyContaining returns the whole span for every index strictly inside it, nil elsewhere")
    func strictlyContainingWhole() {
        let (storage, spans) = Self.fixture()
        var failures: [String] = []
        for index in 0...storage.length {
            let expected = spans.first { $0.range.location < index && index < NSMaxRange($0.range) }
            let found = ExtensionLabelRules.spanStrictlyContaining(index, in: storage)
            if found != expected {
                failures.append("at \(index): \(found.map { "\($0.range)" } ?? "nil"), expected \(expected.map { "\($0.range)" } ?? "nil")")
            }
        }
        #expect(failures.isEmpty, "\(failures.count) wrong lookups; the first: \(failures.prefix(8).joined(separator: "; "))")
    }
}
