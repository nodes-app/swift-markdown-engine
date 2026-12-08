//
//  LabelMovementTests.swift
//  MarkdownEngineTests
//
//  Where the label rules leave caret and selection movement to
//  AppKit, AppKit's own behaviour survives:
//  * ⇧↓ moves the column as AppKit does. A selection that starts in a
//    paragraph holding a collapsed label is extended down through a long
//    line, a short one and a long one again; after every press the moving end
//    is where it is in a plain control editor with the same text, at the same
//    x. (With no extension, this engine does not carry the column across an
//    empty or short line; the label editor is held to exactly that.)
//  * ← and → far from a label are AppKit's, even in a paragraph that holds
//    one: at a soft line wrap the engine does not take the key.
//
//  Commands are sent with `doCommand(by:)`, as a key binding sends them; no
//  NSEvent is ever posted or dequeued (see `LabelTestEvents`). The control is
//  the engine editor with no extension, so AppKit's answer is the expected one.
//

import AppKit
import Testing
@testable import MarkdownEngine

@MainActor
extension LabelHarness {
    /// The offsets where the lines of the paragraph holding `offset` start, laid out first.
    func lineStarts(inParagraphAt offset: Int) -> [Int] {
        guard let tlm = textView.textLayoutManager, let tcm = tlm.textContentManager,
              let location = tcm.location(tlm.documentRange.location, offsetBy: offset) else { return [] }
        let docStart = tlm.documentRange.location
        var starts: [Int] = []
        tlm.enumerateTextLayoutFragments(from: location, options: [.ensuresLayout]) { fragment in
            let base = tcm.offset(from: docStart, to: fragment.rangeInElement.location)
            starts = fragment.textLineFragments.map { base + $0.characterRange.location }
            return false
        }
        return starts
    }

    /// The x of a caret at `index`, from AppKit's text-input geometry.
    func caretX(at index: Int) -> CGFloat? {
        firstLineRect(NSRange(location: index, length: 0))?.minX
    }
}

@MainActor
@Suite("Label movement", .serialized)
struct LabelMovementTests {

    /// Paragraphs with blank lines between, and the same lines with none.
    @Test("⇧↓ from a selection starting before a collapsed label keeps AppKit's column, as with no extension",
          arguments: ["\n\n", "\n"])
    func shiftDownKeepsColumn(separator: String) async {
        let long2 = "The second paragraph is a long line of plain words to cross."
        let short3 = "Short."
        let long4 = "The fourth paragraph is also a long line of plain words here."
        let text = "Intro [@one] text." + separator + long2 + separator + short3 + separator + long4
        let ns = text as NSString
        let span = ns.range(of: "[@one]")
        let p2 = ns.range(of: long2), p4 = ns.range(of: long4)
        let anchor = 2
        let head = p2.location + 40
        let down = #selector(NSResponder.moveDownAndModifySelection(_:))
        let checks = await LabelHarness.callout { () -> LabelChecks in
            var checks = LabelChecks()
            LabelTestEvents.resetEventState()
            let h = LabelHarness(text: text, raw: false, config: LabelHarness.labelConfig([LabelExtension()]))
            let c = LabelHarness.control(text)
            defer { h.close(); c.close() }
            for editor in [h, c] {
                editor.place(caret: anchor)
                editor.place(NSRange(location: anchor, length: head - anchor))
            }
            // Preconditions: the label is collapsed and drawn so; the moving end is
            // the selection's end; paragraphs 2 and 4 are one line each; the
            // label editor's rules act here (the selection holds a marked span).
            let marked = h.markedSpans
            checks.expect(marked.map(\.range) == [span], "precondition: the marked spans are \(marked)")
            checks.expect(marked.allSatisfy { h.isDrawnCollapsed($0) }, "precondition: the label is not drawn collapsed")
            checks.expect(h.textView.labelSelectionHeadAtEnd, "precondition: the label editor's moving end is not the selection's end")
            checks.expect(!ExtensionLabelRules.markedSpans(in: h.storage, around: h.textView.selectedRange()).isEmpty,
                          "precondition: the selection holds no marked span, so the label rules would not act")
            for (name, paragraph) in [("2", p2), ("4", p4)] {
                checks.expect(c.lineStarts(inParagraphAt: paragraph.location).count == 1,
                              "precondition: paragraph \(name) wraps: \(c.lineStarts(inParagraphAt: paragraph.location))")
            }
            checks.expect(h.textView.selectedRange() == c.textView.selectedRange(),
                          "precondition: the starts differ: \(h.textView.selectedRange()) vs \(c.textView.selectedRange())")

            for step in 1...4 {
                c.command(down)
                c.turn()
                h.command(down)
                h.turn()
                let hSel = h.textView.selectedRange(), cSel = c.textView.selectedRange()
                checks.expect(hSel == cSel, "⇧↓ \(step): the label editor's selection is \(hSel), the control's \(cSel)")
                let hX = h.caretX(at: NSMaxRange(hSel)), cX = c.caretX(at: NSMaxRange(cSel))
                checks.expect(hX != nil && cX != nil && abs(hX! - cX!) < 0.5,
                              "⇧↓ \(step): the moving end's x is \(hX.map { "\($0)" } ?? "nil") in the label editor, \(cX.map { "\($0)" } ?? "nil") in the control")
                h.checkRule1(&checks, "⇧↓ \(step)")
            }
            return checks
        }
        // With no extension this editor does not carry the column across an empty
        // or short line, so the label editor is held to the control, not to a
        // column kept through the short line.
        checks.verify(minimum: 18)
    }

    @Test("← and → at a soft line wrap far from a label in the same paragraph are AppKit's")
    func arrowsAtSoftWrapAreAppKits() async {
        let text = "[@one] Alpha bravo charlie delta echo foxtrot golf hotel india juliet kilo lima mike november oscar papa quebec romeo sierra tango uniform victor whiskey."
        let span = (text as NSString).range(of: "[@one]")
        let checks = await LabelHarness.callout { () -> LabelChecks in
            var checks = LabelChecks()
            LabelTestEvents.resetEventState()
            let h = LabelHarness(text: text, raw: false,
                                  config: LabelHarness.labelConfig([LabelExtension()], readingWidth: 220))
            defer { h.close() }
            h.place(caret: (text as NSString).length)
            let starts = h.lineStarts(inParagraphAt: 0)
            checks.expect(starts.count >= 3, "precondition: the paragraph is \(starts.count) line(s), needs 3 or more")
            guard starts.count >= 3 else { return checks }
            // The wrap between the second and third lines: far from the label in the first.
            let wrap = starts[2]
            h.place(caret: wrap)
            checks.expect(h.textView.selectedRange() == NSRange(location: wrap, length: 0), "precondition: the caret is not at \(wrap)")
            checks.expect(h.specCollapsedSpans == [span] && h.markedSpans.allSatisfy { h.isDrawnCollapsed($0) },
                          "precondition: the label is not collapsed and drawn so")
            let ns = h.textView.string as NSString
            checks.expect(wrap > NSMaxRange(span) + 1 && ns.character(at: wrap - 1) != 0x0A,
                          "precondition: \(wrap) is not a soft wrap away from the label \(span)")
            for (name, selector) in [("→", #selector(NSResponder.moveRight(_:))), ("←", #selector(NSResponder.moveLeft(_:)))] {
                h.place(caret: wrap)
                let taken = h.coordinator.textView(h.textView, doCommandBy: selector)
                checks.expect(!taken, "\(name) at the soft wrap \(wrap) was taken by the engine, not left to AppKit")
                checks.expect(h.textView.selectedRange() == NSRange(location: wrap, length: 0) || taken,
                              "\(name): the engine declined the key but moved the caret to \(h.textView.selectedRange())")
            }
            return checks
        }
        checks.verify(minimum: 7)
    }
}
