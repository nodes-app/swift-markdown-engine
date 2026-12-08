//
//  LabelFindTests.swift
//  MarkdownEngineTests
//
//  Find's Replace and Replace All next to collapsed labels,
//  driven through the real notification path (the bus names, `query`,
//  `replacement`, `currentIndex`) as the find bar posts them. The tests never
//  set the selection before a Replace: the bar targets by index.
//

import AppKit
import Testing
@testable import MarkdownEngine

@MainActor
@Suite("Extension find and replace", .serialized)
struct LabelFindTests {

    /// L = [12, 18).
    static let text = "Say one and [@one] here.\n\nNext."
    static let span = NSRange(location: 12, length: 6)

    /// One editor's bus, with names of its own, and the counts it posted.
    @MainActor
    final class Bus {
        let query = Notification.Name("label-find-query-\(UUID().uuidString)")
        let results = Notification.Name("label-find-results-\(UUID().uuidString)")
        let replaceCurrent = Notification.Name("label-replace-current-\(UUID().uuidString)")
        let replaceAll = Notification.Name("label-replace-all-\(UUID().uuidString)")
        private(set) var counts: [Int] = []
        /// The `skipped` value of each post, nil where the key was absent.
        private(set) var skipped: [Int?] = []
        private var token: NSObjectProtocol?

        /// The `skipped` value of the last post; nil when the key was absent.
        var lastSkipped: Int? { skipped.last ?? nil }

        init() {
            token = NotificationCenter.default.addObserver(forName: results, object: nil, queue: nil) { [weak self] note in
                let count = note.userInfo?["count"] as? Int ?? -1
                let skip = note.userInfo?["skipped"] as? Int
                MainActor.assumeIsolated {
                    self?.counts.append(count)
                    self?.skipped.append(skip)
                }
            }
        }

        func stop() { if let token { NotificationCenter.default.removeObserver(token) }; token = nil }

        func config(_ extensions: [any MarkdownExtension]) -> MarkdownEditorConfiguration {
            var config = LabelHarness.labelConfig(extensions)
            config.services.bus = MarkdownEditorBus(findQuery: query, findResults: results,
                                                    replaceCurrent: replaceCurrent, replaceAll: replaceAll)
            return config
        }

        func post(_ name: Notification.Name, query: String, replacement: String, index: Int = 0) {
            NotificationCenter.default.post(name: name, object: nil,
                                            userInfo: ["query": query, "replacement": replacement, "currentIndex": index])
        }
    }

    private func spanText(_ h: LabelHarness) -> String? {
        guard let span = h.markedSpans.first else { return nil }
        return (h.textView.string as NSString).substring(with: span.range)
    }

    @Test("Replace All skips a match that changes part of a collapsed label, and counts it")
    func replaceAllSkipsPartialMatch() async {
        let checks = await LabelHarness.callout { () -> LabelChecks in
            var checks = LabelChecks()
            let bus = Bus()
            defer { bus.stop() }
            let h = LabelHarness(text: Self.text, raw: false, config: bus.config([LabelExtension()]))
            defer { h.close() }
            h.place(caret: 0)
            checks.expect(h.specCollapsedSpans == [Self.span], "precondition: the span is collapsed")
            let collapsed = h.specCollapsedSpans
            bus.post(bus.replaceAll, query: "one", replacement: "uno")
            h.turn()
            checks.expect(h.textView.string == "Say uno and [@one] here.\n\nNext.",
                          "Replace All \"one\" left \(h.textView.string.debugDescription)")
            checks.expect(spanText(h) == "[@one]", "the label's stored text is \(spanText(h) ?? "gone")")
            checks.expect(bus.counts.last == 1, "Replace All posted \(bus.counts), expected the skipped match counted (1)")
            checks.expect(bus.lastSkipped == 1,
                          "Replace All posted skipped \(bus.skipped), expected the one match it left reported as skipped (1)")
            h.checkRule2(before: Self.text, collapsed: collapsed, &checks, "Replace All one")
            h.checkRule1(&checks, "Replace All one")
            // A match covering the span whole is replaced.
            bus.post(bus.replaceAll, query: "[@one]", replacement: "[@two]")
            h.turn()
            checks.expect(h.textView.string == "Say uno and [@two] here.\n\nNext.",
                          "Replace All \"[@one]\" left \(h.textView.string.debugDescription)")
            checks.expect(bus.counts.last == 0, "Replace All of the whole span posted \(bus.counts)")
            checks.expect(bus.lastSkipped == nil,
                          "Replace All that left nothing posted skipped \(bus.skipped), expected no \"skipped\" key")
            h.appKitUndo()
            checks.expect(h.textView.string == "Say uno and [@one] here.\n\nNext.", "⌘Z gave \(h.textView.string.debugDescription)")
            return checks
        }
        checks.verify(minimum: 10)
    }

    @Test("a single Replace of a match inside a collapsed label opens it and replaces in one press")
    func replaceCurrentInCollapsedSpanActs() async {
        let checks = await LabelHarness.callout { () -> LabelChecks in
            var checks = LabelChecks()
            let bus = Bus()
            defer { bus.stop() }
            let h = LabelHarness(text: Self.text, raw: false, config: bus.config([LabelExtension()]))
            defer { h.close() }
            h.place(caret: 0)
            checks.expect(h.specCollapsedSpans == [Self.span], "precondition: the span is collapsed")
            // Matches of "one": 4..<7 (outside), 14..<17 (inside the label). Index 1 is the inside one.
            bus.post(bus.replaceCurrent, query: "one", replacement: "two", index: 1)
            checks.expect(h.textView.string != Self.text, "Replace left the text unchanged")
            checks.expect(h.textView.string == "Say one and [@two] here.\n\nNext.",
                          "Replace gave \(h.textView.string.debugDescription)")
            checks.expect(h.textView.selectedRange() == NSRange(location: 17, length: 0),
                          "selection after Replace is \(h.textView.selectedRange()), expected the end of the replacement (17)")
            h.turn()
            checks.expect(h.specCollapsedSpans.isEmpty, "the span is still collapsed after Replace")
            h.checkDrawnMatchesRule(&checks, "after Replace")
            h.checkRule1(&checks, "after Replace")
            checks.expect(bus.counts.last == 1, "Replace posted \(bus.counts), expected 1 remaining")
            h.appKitUndo()
            checks.expect(h.textView.string == Self.text, "⌘Z gave \(h.textView.string.debugDescription)")
            return checks
        }
        checks.verify(minimum: 8)
    }

    @Test("a single Replace of a match that crosses into a collapsed label never changes part of it")
    func replaceCurrentStraddlingSpanNeverPartlyEdits() async {
        let checks = await LabelHarness.callout { () -> LabelChecks in
            var checks = LabelChecks()
            let bus = Bus()
            defer { bus.stop() }
            let h = LabelHarness(text: Self.text, raw: false, config: bus.config([LabelExtension()]))
            defer { h.close() }
            h.place(caret: 0)
            let collapsed = h.specCollapsedSpans
            checks.expect(collapsed == [Self.span], "precondition: the span is collapsed")
            let selectionBefore = h.textView.selectedRange()
            // "and [@" is 8..<14: it starts before the span and ends inside it.
            bus.post(bus.replaceCurrent, query: "and [@", replacement: "X", index: 0)
            h.turn()
            checks.expect(spanText(h) == "[@one]", "the label's stored text is \(spanText(h) ?? "gone")")
            h.checkRule2(before: Self.text, collapsed: collapsed, &checks, "straddling Replace")
            h.checkRule1(&checks, "straddling Replace")
            checks.expect(bus.counts.last == 1, "straddling Replace posted \(bus.counts), expected the match still counted")
            checks.expect(bus.lastSkipped == 1,
                          "straddling Replace posted skipped \(bus.skipped), expected the match reported as skipped (1)")
            checks.expect(h.textView.selectedRange() == selectionBefore,
                          "straddling Replace left the selection at \(h.textView.selectedRange()), expected it unchanged (\(selectionBefore))")
            return checks
        }
        checks.verify(minimum: 6)
    }

    @Test("with no extension, Find, Replace and Replace All never post a \"skipped\" key")
    func noExtensionPostsNoSkipped() async {
        let result = await LabelHarness.callout { () -> (counts: [Int], skipped: [Int?], text: String) in
            let bus = Bus()
            defer { bus.stop() }
            let h = LabelHarness(text: Self.text, raw: false, config: bus.config([]))
            defer { h.close() }
            h.place(caret: 0)
            bus.post(bus.query, query: "one", replacement: "")
            bus.post(bus.replaceCurrent, query: "one", replacement: "two", index: 1)
            h.turn()
            bus.post(bus.replaceAll, query: "one", replacement: "uno")
            h.turn()
            return (bus.counts, bus.skipped, h.textView.string)
        }
        // Find: "one" twice; Replace of the second (inside the brackets) leaves one; Replace All leaves none.
        #expect(result.text == "Say uno and [@two] here.\n\nNext.", "the edits gave \(result.text.debugDescription)")
        #expect(result.counts == [2, 1, 0], "posted counts \(result.counts)")
        #expect(result.skipped.count == 3 && result.skipped.allSatisfy { $0 == nil },
                "posted skipped \(result.skipped), expected no \"skipped\" key on any of the three")
    }

    @Test("with no extension, and outside every span, a single Replace is unchanged")
    func replaceCurrentOutsideSpansUnchanged() async {
        let checks = await LabelHarness.callout { () -> LabelChecks in
            var checks = LabelChecks()
            for index in [0, 1] {
                let controlBus = Bus()
                let control = LabelHarness(text: Self.text, raw: false, config: controlBus.config([]))
                control.place(caret: 0)
                controlBus.post(controlBus.replaceCurrent, query: "one", replacement: "two", index: index)
                control.turn()
                let expected = (Self.text as NSString).replacingCharacters(
                    in: index == 0 ? NSRange(location: 4, length: 3) : NSRange(location: 14, length: 3), with: "two")
                checks.expect(control.textView.string == expected,
                              "no extension, index \(index): Replace gave \(control.textView.string.debugDescription)")
                let controlSelection = control.textView.selectedRange()
                let controlCounts = controlBus.counts
                control.close()
                controlBus.stop()
                guard index == 0 else { continue }

                // The label editor, on the match outside the span: the same result.
                let bus = Bus()
                let h = LabelHarness(text: Self.text, raw: false, config: bus.config([LabelExtension()]))
                h.place(caret: 0)
                bus.post(bus.replaceCurrent, query: "one", replacement: "two", index: 0)
                h.turn()
                checks.expect(h.textView.string == expected, "label editor: Replace gave \(h.textView.string.debugDescription)")
                checks.expect(h.textView.selectedRange() == controlSelection,
                              "label editor selection \(h.textView.selectedRange()) ≠ control \(controlSelection)")
                checks.expect(bus.counts == controlCounts, "label editor posted \(bus.counts), control \(controlCounts)")
                h.close()
                bus.stop()
            }
            return checks
        }
        checks.verify(minimum: 5)
    }
}
