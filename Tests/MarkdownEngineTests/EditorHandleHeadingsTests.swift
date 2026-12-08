//
//  EditorHandleHeadingsTests.swift
//  MarkdownEngineTests
//
//  The heading list in both modes, reported in the same run-loop turn as the
//  edit, and raw source mode keeping it through the incremental parse.
//

import AppKit
import Testing
@testable import MarkdownEngine

@MainActor
@Suite("EditorHandle: headings", .serialized)
struct EditorHandleHeadingsTests {

    // MARK: - Title extraction, literal expectations

    private static func extract(_ text: String) -> [EditorHeading] {
        EditorHandle.headings(from: BlockParser.computeBlocks(text), in: text as NSString)
    }

    @Test("level and title are read off the line as the AST reads them")
    func titleExtraction() {
        #expect(Self.extract("## Title\n") == [EditorHeading(level: 2, range: NSRange(location: 0, length: 8), title: "Title")])
        #expect(Self.extract("  ### Indented\n") == [EditorHeading(level: 3, range: NSRange(location: 0, length: 14), title: "Indented")])
        #expect(Self.extract("#    Spaced") == [EditorHeading(level: 1, range: NSRange(location: 0, length: 11), title: "Spaced")])
        // CommonMark: a closing `#` run after a space or tab is not content,
        // nor are trailing spaces or tabs; `## ##` is an empty level-2 heading.
        #expect(Self.extract("## ##\n").map(\.title) == [""])
        #expect(Self.extract("## Title ##\n") == [EditorHeading(level: 2, range: NSRange(location: 0, length: 11), title: "Title")])
        #expect(Self.extract("# Title   \t\n").map(\.title) == ["Title"])
        #expect(Self.extract("### Title ###   \n").map(\.title) == ["Title"])
        #expect(Self.extract("# Title#\n").map(\.title) == ["Title#"], "a # run with no space before it is content")
        #expect(Self.extract("# C# and F#\n").map(\.title) == ["C# and F#"])
        #expect(Self.extract("## Title #\t\n").map(\.title) == ["Title"])
        #expect(Self.extract("## \n") == [EditorHeading(level: 2, range: NSRange(location: 0, length: 3), title: "")])
        #expect(Self.extract("####### Seven\n").isEmpty, "seven marks are not a heading")
        #expect(Self.extract("#NoSpace\n").isEmpty)
        #expect(Self.extract("Body\n\n# One\r\nText\n## Two").map(\.title) == ["One", "Two"])
    }

    // MARK: - Typing

    private struct TypedRun {
        var lastReport: [EditorHeading] = []
        var expectedRange = NSRange()
        var equalsReference = false
    }

    @Test("a heading typed appears in the report in the same turn", arguments: [false, true])
    func headingTypedAppearsSameTurn(raw: Bool) async {
        let run = await HandleHarness.callout { () -> TypedRun in
            let h = HandleHarness(text: "Intro paragraph.\n\nBody text here.\n", raw: raw)
            defer { h.close() }
            var run = TypedRun()
            h.handle.onHeadingsChange = { run.lastReport = $0 }
            let end = (h.textView.string as NSString).length
            h.textView.setSelectedRange(NSRange(location: end, length: 0))
            h.turn()
            h.type("\n## New")
            // No turn of the run loop since the last key.
            run.expectedRange = NSRange(location: end + 1, length: 6)
            run.equalsReference = h.handle.headings == h.referenceHeadings
            return run
        }
        #expect(run.lastReport.last == EditorHeading(level: 2, range: run.expectedRange, title: "New"))
        #expect(run.equalsReference)
    }

    // MARK: - Raw source mode parses incrementally

    private static func longDocument() -> String {
        var body = "# Book\n\n"
        var i = 0
        while (body as NSString).length < 100_000 {
            if i % 40 == 0 { body += "## Chapter \(i / 40)\n\n" }
            body += "Paragraph \(i) has plain words, enough of them to read like prose in a book.\n\n"
            i += 1
        }
        return body
    }

#if DEBUG
    private struct IncrementalRun {
        var mismatches: [String] = []
        var keys = 0
        var spliced = 0
        var fullBlockParses = 0
        var fullTokenPasses = 0
    }

    @Test("raw source mode keeps the heading list with no whole-document parse per key")
    func rawModeIsIncremental() async {
        let run = await HandleHarness.callout { () -> IncrementalRun in
            let h = HandleHarness(text: Self.longDocument(), raw: true)
            defer { h.close() }
            var run = IncrementalRun()
            let state = h.coordinator.parseState
            let spliced = state.debugSplicedBuffers
            let blocks = state.debugFullBlockParses
            let tokens = state.debugFullTokenPasses
            // Typing inside paragraphs, then turning paragraph lines into headings.
            for n in stride(from: 3, to: 600, by: 60) {
                for (needle, offset, keys) in [("Paragraph \(n) has", 19, "abc"), ("Paragraph \(n + 1) has", 0, "# ")] {
                    let at = h.range(of: needle).location + offset
                    h.textView.setSelectedRange(NSRange(location: at, length: 0))
                    h.type(keys)
                    run.keys += keys.count
                    h.turn()
                    if h.handle.headings != h.referenceHeadings { run.mismatches.append(needle) }
                }
            }
            run.spliced = state.debugSplicedBuffers - spliced
            run.fullBlockParses = state.debugFullBlockParses - blocks
            run.fullTokenPasses = state.debugFullTokenPasses - tokens
            return run
        }
        #expect(run.mismatches.isEmpty, "headings differ from a full parse after: \(run.mismatches)")
        #expect(run.keys == 50)
        #expect(run.spliced == run.keys, "every key spliced the parse buffer")
        #expect(run.fullBlockParses == 0)
        #expect(run.fullTokenPasses == 0)
    }

    @Test("without a handle, raw source mode parses nothing while typing")
    func rawModeWithoutHandleParsesNothing() async {
        let run = await HandleHarness.callout { () -> [Int] in
            let h = HandleHarness(text: "# One\n\nBody.\n", raw: true, attachHandle: false)
            defer { h.close() }
            let state = h.coordinator.parseState
            let before = [state.debugSplicedBuffers, state.debugFullBlockParses, state.debugFullTokenPasses]
            h.textView.setSelectedRange(NSRange(location: 5, length: 0))
            h.type("abc")
            h.turn()
            let after = [state.debugSplicedBuffers, state.debugFullBlockParses, state.debugFullTokenPasses]
            return zip(after, before).map { $0 - $1 }
        }
        #expect(run == [0, 0, 0])
    }
#endif

    // MARK: - Mode flips

    private struct FlipRun {
        var equalsReference: [Bool] = []
        var hasHeading: [Bool] = []
    }

    @Test("the heading list is right after a mode flip either way, with wiki links in the text")
    func headingsAfterModeFlip() async {
        let run = await HandleHarness.callout { () -> FlipRun in
            // Engine default config (wiki links on): `[[Name|id]]` shows shorter
            // in rich text, so the heading's range differs between the modes.
            let text = "Intro with [[Name|0123456789]] link.\n\n## After Link\n\nBody.\n"
            let h = HandleHarness(text: text, raw: false)
            defer { h.close() }
            var run = FlipRun()
            @MainActor func record() {
                run.equalsReference.append(h.handle.headings == h.referenceHeadings)
                run.hasHeading.append(h.handle.headings.map(\.title) == ["After Link"])
            }
            record()
            h.model.raw = true
            h.waitForRebuild("the flip to raw source mode")
            record()
            h.model.raw = false
            h.waitForRebuild("the flip back to rich text")
            record()
            return run
        }
        #expect(run.equalsReference == [true, true, true])
        #expect(run.hasHeading == [true, true, true])
    }

    // MARK: - Attach mid-session, deferred reports

#if DEBUG
    @Test("raw source mode: a handle attached after typing without one still splices the first key")
    func attachMidSessionKeepsTheKeyIncremental() async {
        let run = await HandleHarness.callout { () -> (Int, Bool) in
            let h = HandleHarness(text: "Intro paragraph.\n\nBody text here.\n", raw: true, attachHandle: false)
            defer { h.close() }
            // Typing with no handle: raw source mode keeps no length of its own then.
            h.textView.setSelectedRange(NSRange(location: 5, length: 0))
            h.type("abc")
            h.turn()
            let handle = EditorHandle()
            h.model.handle = handle
            HandleHarness.wait("the handle is attached") { handle.isAttached }
            h.drainMainQueue()
            let state = h.coordinator.parseState
            let before = state.debugSplicedBuffers
            let end = (h.textView.string as NSString).length
            h.textView.setSelectedRange(NSRange(location: end, length: 0))
            h.type("x")
            return (state.debugSplicedBuffers - before, handle.headings == h.referenceHeadings)
        }
        #expect(run.0 == 1, "the first key after the attach spliced the parse buffer")
        #expect(run.1)
    }
#endif

    @Test("a deferred heading report does not repeat a list already delivered")
    func deferredHeadingReportIsNotRepeated() async {
        let reports = await HandleHarness.callout { () -> [[EditorHeading]] in
            let h = HandleHarness(text: "# One\n\nBody.\n", raw: false)
            defer { h.close() }
            var reports: [[EditorHeading]] = []
            h.handle.onHeadingsChange = { reports.append($0) }
            // A rebuild's report (another text), sent on the next turn ...
            let other = "# Other\n" as NSString
            h.handle.blocksDidChange(BlockParser.computeBlocks(other as String), text: other, deferReport: true)
            // ... then a heading added in the same turn (one edit), reported at once.
            let end = (h.textView.string as NSString).length
            h.textView.insertText("\n## Two", replacementRange: NSRange(location: end, length: 0))
            h.drainMainQueue()
            return reports
        }
        #expect(reports.count == 1, "reports: \(reports.map { $0.map(\.title) })")
        #expect(reports.last?.map(\.title) == ["One", "Two"])
    }
}
