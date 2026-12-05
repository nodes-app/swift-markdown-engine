import AppKit
import Testing
@testable import MarkdownEngine

@Suite("Table cell click")
@MainActor
struct TableCellClickTests {

    private let source = "| Name | Role |\n|---|---|\n| Ada | Math |\n|  | x \\| y |\n\nAfter"

    private func location(row: Int, column: Int) -> Int? {
        let ns = source as NSString
        let table = NSRange(location: 0, length: ns.range(of: "\n\nAfter").location)
        return MarkdownStyler.tableCellCaretLocation(row: row, column: column, tableRange: table, in: ns)
    }

    private func end(of text: String) -> Int {
        NSMaxRange((source as NSString).range(of: text))
    }

    @Test func caretGoesToTheEndOfTheClickedCellsText() {
        #expect(location(row: 0, column: 0) == end(of: "Name"))
        #expect(location(row: 0, column: 1) == end(of: "Role"))
        #expect(location(row: 1, column: 0) == end(of: "Ada"))
        #expect(location(row: 1, column: 1) == end(of: "Math"))
    }

    @Test func escapedPipeStaysInsideItsCell() {
        #expect(location(row: 2, column: 1) == end(of: "x \\| y"))
    }

    @Test func emptyCellTakesTheCaretAfterItsOpeningPipe() {
        let emptyCell = (source as NSString).range(of: "|  |").location
        #expect(location(row: 2, column: 0) == emptyCell + 2)
    }

    @Test func rowPastTheTableHasNoCell() {
        #expect(location(row: 3, column: 0) == nil)
    }

    @Test func clickOnTheDrawnTableLandsInThatCellsSource() throws {
        let stack = HeightBehaviorStack(viewport: NSSize(width: 600, height: 400))
        let tv = stack.textView
        let delegate = MarkdownLayoutManagerDelegate()
        tv.textLayoutManager?.delegate = delegate
        defer { withExtendedLifetime(delegate) {} }
        tv.string = source
        let bridge = tv.textLayoutManager.map { LayoutBridge($0) }
        tv.layoutBridge = bridge
        let (font, style) = TextStylingService.makeBaseFontAndStyle(
            fontName: "Helvetica", fontSize: 15, configuration: .default
        )
        TextStylingService.restyle(
            textView: tv,
            layoutBridge: bridge,
            paragraphCandidates: [NSRange(location: 0, length: (source as NSString).length)],
            baseFont: font,
            paragraphStyle: style,
            caretLocation: (source as NSString).length,
            activeTokenIndices: [],
            wikiLinkIDProvider: { _ in nil }
        )
        let tlm = try #require(tv.textLayoutManager)
        let tcm = try #require(tlm.textContentManager)
        tlm.ensureLayout(for: tcm.documentRange)

        var drawn: CGRect?
        tlm.enumerateTextLayoutFragments(from: tcm.documentRange.location, options: [.ensuresLayout]) { fragment in
            guard let fragment = fragment as? MarkdownTextLayoutFragment,
                  let table = fragment.renderedTables().first else { return true }
            drawn = table.rect.offsetBy(dx: fragment.layoutFragmentFrame.minX + tv.textContainerOrigin.x,
                                        dy: fragment.layoutFragmentFrame.minY + tv.textContainerOrigin.y)
            return false
        }
        let rect = try #require(drawn)

        #expect(tv.tableCellCaretLocation(at: CGPoint(x: rect.minX + 4, y: rect.minY + 4)) == end(of: "Name"))
        #expect(tv.tableCellCaretLocation(at: CGPoint(x: rect.maxX - 4, y: rect.maxY - 4)) == end(of: "x \\| y"))
        #expect(tv.tableCellCaretLocation(at: CGPoint(x: rect.maxX + 40, y: rect.midY)) == nil)
    }
}
