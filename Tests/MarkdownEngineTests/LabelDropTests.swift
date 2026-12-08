//
//  LabelDropTests.swift
//  MarkdownEngineTests
//
//  A text drop whose index lies strictly inside a collapsed label
//  lands at the label's nearer edge (a tie at the end). Driven with a fake
//  drag over a private pasteboard: entered, updated, perform, conclude, ended,
//  as AppKit sends them. The drop point is taken from the drawn label, and the
//  index AppKit itself gives there is read first (the snap is off then).
//
//  `insertionIndexSnapsWhileTracked` reads the insertion index itself while the
//  drag is over the view. With the snap (`characterIndexForInsertion(at:)`)
//  removed, it and both drop-text tests go red: the drop then lands inside the
//  span. A `.hidden` span and a `.styled` extension (no snap:
//  AppKit's own index) are the other two cases.
//

import AppKit
import Testing
@testable import MarkdownEngine

@MainActor
@Suite("Extension drops", .serialized)
struct LabelDropTests {

    /// Layout (a): L = [11, 17).
    static let text = "Alpha beta [@one] gamma delta.\n\nNext."
    static let span = NSRange(location: 11, length: 6)

    private func pasteboard(_ string: String) -> NSPasteboard {
        let pb = NSPasteboard.withUniqueName()
        pb.clearContents()
        pb.setString(string, forType: .string)
        return pb
    }

    /// A point (text-view coordinates) where AppKit's own insertion index is
    /// strictly inside `span`, from the drawn label; nil if there is none.
    private func pointInsideLabel(_ h: LabelHarness, span: NSRange) -> (point: NSPoint, appKitIndex: Int)? {
        let tv = h.textView
        for label in h.drawnLabels() where NSLocationInRange(label.anchor.location, span) {
            let y = label.rect.midY
            for step in 0...20 {
                let x = label.rect.minX + label.rect.width * CGFloat(step) / 20
                let index = tv.characterIndexForInsertion(at: NSPoint(x: x, y: y))
                if index > span.location, index < NSMaxRange(span) { return (NSPoint(x: x, y: y), index) }
            }
        }
        return nil
    }

    private func drop(_ h: LabelHarness, _ string: String, at point: NSPoint,
                      source: Any? = nil, mask: NSDragOperation = .copy) -> Bool {
        let tv = h.textView
        let pb = pasteboard(string)
        defer { pb.releaseGlobally() }
        let drag = LabelFakeDrag(pb, at: tv.convert(point, to: nil), in: h.window, source: source, mask: mask)
        _ = tv.draggingEntered(drag)
        _ = tv.draggingUpdated(drag)
        let performed = tv.performDragOperation(drag)
        tv.concludeDragOperation(drag)
        tv.draggingEnded(drag)
        h.turn()
        return performed
    }

    private func nearerEdge(_ index: Int, _ span: NSRange) -> Int {
        index - span.location < NSMaxRange(span) - index ? span.location : NSMaxRange(span)
    }

    @Test("a copy drop onto a collapsed label lands at its nearer edge; ⌘Z restores the text")
    func copyDropOntoLabel() async {
        let checks = await LabelHarness.callout { () -> LabelChecks in
            var checks = LabelChecks()
            let h = LabelHarness(text: Self.text, raw: false, config: LabelHarness.labelConfig([LabelExtension()]))
            defer { h.close() }
            h.textView.smartInsertDeleteEnabled = false
            h.place(caret: 0)
            checks.expect(h.specCollapsedSpans == [Self.span], "precondition: the span is collapsed")
            guard let target = pointInsideLabel(h, span: Self.span) else {
                checks.expect(false, "precondition: no point on the label where AppKit's index is inside the span")
                return checks
            }
            let edge = nearerEdge(target.appKitIndex, Self.span)
            let expected = (Self.text as NSString).replacingCharacters(in: NSRange(location: edge, length: 0), with: "XY")
            let performed = drop(h, "XY", at: target.point)
            checks.expect(performed, "the drop was not performed")
            checks.expect(h.textView.string == expected,
                          "drop at AppKit index \(target.appKitIndex) gave \(h.textView.string.debugDescription), expected \"XY\" at \(edge)")
            h.checkRule1(&checks, "after the drop")
            h.appKitUndo()
            checks.expect(h.textView.string == Self.text, "⌘Z after the drop gave \(h.textView.string.debugDescription)")
            return checks
        }
        checks.verify(minimum: 4)
    }

    /// Every distinct index AppKit's hit test gives strictly inside `span` over
    /// the drawn labels (read outside a drag, so with no snap), each with a point.
    private func insideIndices(_ h: LabelHarness, span: NSRange) -> [Int: NSPoint] {
        var out: [Int: NSPoint] = [:]
        for label in h.drawnLabels() where NSLocationInRange(label.anchor.location, span) {
            for step in 0...40 {
                let point = NSPoint(x: label.rect.minX + label.rect.width * CGFloat(step) / 40, y: label.rect.midY)
                let index = h.textView.characterIndexForInsertion(at: point)
                if index > span.location, index < NSMaxRange(span), out[index] == nil { out[index] = point }
            }
        }
        return out
    }

    /// One piece per character of the span: every index of it is an edge of
    /// some drawn piece, so AppKit's hit test reaches every index inside it.
    private static let piecePerCharacter = LabelExtension(choose: { span in
        .label((0..<span.range.length).map { ExtensionLabelPiece(text: "\($0)", anchorOffset: $0) })
    })

    @Test("while a text drag is over the view, the insertion index over a collapsed label is its nearer edge; once the drag has left, AppKit's")
    func insertionIndexSnapsWhileTracked() async {
        let checks = await LabelHarness.callout { () -> LabelChecks in
            var checks = LabelChecks()
            let h = LabelHarness(text: Self.text, raw: false, config: LabelHarness.labelConfig([LabelExtension()]))
            defer { h.close() }
            let tv = h.textView
            h.place(caret: 0)
            checks.expect(h.specCollapsedSpans == [Self.span], "precondition: the span is collapsed")
            guard let target = pointInsideLabel(h, span: Self.span) else {
                checks.expect(false, "precondition: no point on the label where AppKit's index is inside the span")
                return checks
            }
            let pb = pasteboard("XY")
            defer { pb.releaseGlobally() }
            let drag = LabelFakeDrag(pb, at: tv.convert(target.point, to: nil), in: h.window)
            _ = tv.draggingEntered(drag)
            _ = tv.draggingUpdated(drag)
            let tracked = tv.characterIndexForInsertion(at: target.point)
            tv.draggingExited(drag)
            let untracked = tv.characterIndexForInsertion(at: target.point)
            let edge = nearerEdge(target.appKitIndex, Self.span)
            checks.expect(tracked == edge,
                          "during the drag the insertion index at AppKit's \(target.appKitIndex) is \(tracked), expected the nearer edge \(edge)")
            checks.expect(untracked == target.appKitIndex,
                          "after the drag left the insertion index is \(untracked), expected AppKit's \(target.appKitIndex)")
            checks.expect(tv.string == Self.text, "the drag over the view changed the text")
            return checks
        }
        checks.verify(minimum: 4)
    }

    @Test("a drop at each index AppKit gives inside a collapsed label lands at the nearer edge, a tie at the end; ⌘Z restores the text")
    func dropAtEveryInsideIndex() async {
        let checks = await LabelHarness.callout { () -> LabelChecks in
            var checks = LabelChecks()
            var reached: Set<Int> = []
            let looks: [(String, LabelExtension)] = [("one piece", LabelExtension()), ("two pieces", LabelExtension(look: .twoPieces)),
                                                 ("a piece per character", Self.piecePerCharacter)]
            for (name, ext) in looks {
                let h = LabelHarness(text: Self.text, raw: false, config: LabelHarness.labelConfig([ext]))
                defer { h.close() }
                h.textView.smartInsertDeleteEnabled = false
                h.place(caret: 0)
                checks.expect(h.specCollapsedSpans == [Self.span], "\(name): precondition: the span is collapsed")
                let points = insideIndices(h, span: Self.span)
                for index in points.keys.sorted() {
                    h.place(caret: 0)
                    // The rule: the start when nearer to it, otherwise (a tie too) the end.
                    let edge = index - Self.span.location < NSMaxRange(Self.span) - index
                        ? Self.span.location : NSMaxRange(Self.span)
                    let expected = (Self.text as NSString).replacingCharacters(in: NSRange(location: edge, length: 0), with: "XY")
                    let performed = drop(h, "XY", at: points[index]!)
                    checks.expect(performed, "\(name): the drop at AppKit's index \(index) was not performed")
                    checks.expect(h.textView.string == expected,
                                  "\(name): the drop at AppKit's index \(index) gave \(h.textView.string.debugDescription), expected \"XY\" at \(edge)")
                    h.appKitUndo()
                    h.turn()
                    checks.expect(h.textView.string == Self.text,
                                  "\(name): ⌘Z after the drop at \(index) gave \(h.textView.string.debugDescription)")
                    reached.insert(index)
                }
            }
            let inside = Set((Self.span.location + 1)..<NSMaxRange(Self.span))
            checks.expect(inside.isSubset(of: reached),
                          "precondition: the drops reached AppKit's indices \(reached.sorted()), not every index inside the span \(inside.sorted())")
            return checks
        }
        checks.verify(minimum: 16)
    }

    @Test("a drop onto a hidden span lands outside it; ⌘Z restores the text")
    func dropOntoHiddenSpan() async {
        let checks = await LabelHarness.callout { () -> LabelChecks in
            var checks = LabelChecks()
            let h = LabelHarness(text: Self.text, raw: false, config: LabelHarness.labelConfig([LabelExtension(look: .hidden)]))
            defer { h.close() }
            h.textView.smartInsertDeleteEnabled = false
            h.place(caret: 0)
            checks.expect(h.markedSpans == [TestMarkedSpan(range: Self.span, isHidden: true)],
                          "precondition: the marked spans are \(h.markedSpans)")
            checks.expect(h.specCollapsedSpans == [Self.span], "precondition: the hidden span is collapsed")
            guard let glyph = h.glyphPosition(at: Self.span.location) else {
                checks.expect(false, "precondition: no position for the hidden span's first character")
                return checks
            }
            let point = NSPoint(x: glyph.x, y: glyph.baselineY - 4)
            let appKitIndex = h.textView.characterIndexForInsertion(at: point)
            let performed = drop(h, "XY", at: point)
            checks.expect(performed, "the drop was not performed")
            let after = h.textView.string as NSString
            let at = after.range(of: "XY").location
            checks.expect(at != NSNotFound && (at <= Self.span.location || at >= NSMaxRange(Self.span)),
                          "the drop at AppKit's index \(appKitIndex) put \"XY\" at \(at), strictly inside the hidden span \(Self.span)")
            checks.expect(at != NSNotFound
                          && after.replacingCharacters(in: NSRange(location: at, length: 2), with: "") == Self.text,
                          "the drop changed more than inserting \"XY\": \(after)")
            h.appKitUndo()
            h.turn()
            checks.expect(h.textView.string == Self.text, "⌘Z after the drop gave \(h.textView.string.debugDescription)")
            return checks
        }
        checks.verify(minimum: 6)
    }

    @Test("with a .styled extension, the insertion index during a drag is AppKit's own over every character of the span")
    func styledExtensionInsertionIndexUnchanged() async {
        let checks = await LabelHarness.callout { () -> LabelChecks in
            var checks = LabelChecks()
            let h = LabelHarness(text: Self.text, raw: false, config: LabelHarness.labelConfig([LabelExtension(look: .styled)]))
            defer { h.close() }
            let tv = h.textView
            h.place(caret: 0)
            checks.expect(h.markedSpans.isEmpty, "precondition: a .styled span carries a collapse marker")
            // Points over every character of the span; AppKit's index read outside a drag.
            var points: [(point: NSPoint, appKit: Int)] = []
            for i in Self.span.location..<NSMaxRange(Self.span) {
                guard let glyph = h.glyphPosition(at: i), let next = h.glyphPosition(at: i + 1) else { continue }
                for x in [glyph.x + 0.5, (glyph.x + next.x) / 2, next.x - 0.5] {
                    let point = NSPoint(x: x, y: glyph.baselineY - 4)
                    points.append((point, tv.characterIndexForInsertion(at: point)))
                }
            }
            checks.expect(points.contains { $0.appKit > Self.span.location && $0.appKit < NSMaxRange(Self.span) },
                          "precondition: no point over the span gives an index inside it")
            let pb = pasteboard("XY")
            defer { pb.releaseGlobally() }
            let drag = LabelFakeDrag(pb, at: tv.convert(points.first?.point ?? .zero, to: nil), in: h.window)
            _ = tv.draggingEntered(drag)
            _ = tv.draggingUpdated(drag)
            for (point, appKit) in points {
                let tracked = tv.characterIndexForInsertion(at: point)
                checks.expect(tracked == appKit, "during the drag the index at x \(point.x) is \(tracked), AppKit's is \(appKit)")
            }
            tv.draggingExited(drag)
            return checks
        }
        checks.verify(minimum: 12)
    }

    // A move drop (moveDropOntoLabel) cannot be faked here. Measured: AppKit
    // performs nothing for a fake drag whose source is this view (its own drag
    // session is not running), and refuses a move-only drag from another view.
    // The move shares the copy's drop index (`characterIndexForInsertion`), which
    // `copyDropOntoLabel` proves snaps; the move itself is not covered here.

    @Test("with no extension, a drop lands at AppKit's own index with AppKit's text")
    func noExtensionDropUnchanged() async {
        let checks = await LabelHarness.callout { () -> LabelChecks in
            var checks = LabelChecks()
            // Where the label editor's label is drawn, the control has its stored text.
            let h = LabelHarness(text: Self.text, raw: false, config: LabelHarness.labelConfig([LabelExtension()]))
            h.place(caret: 0)
            let target = pointInsideLabel(h, span: Self.span)
            h.close()
            guard let target else {
                checks.expect(false, "precondition: no point on the label")
                return checks
            }
            let control = LabelHarness.control(Self.text)
            defer { control.close() }
            control.textView.smartInsertDeleteEnabled = false
            control.place(caret: 0)
            let index = control.textView.characterIndexForInsertion(at: target.point)
            let expected = (Self.text as NSString).replacingCharacters(in: NSRange(location: index, length: 0), with: "XY")
            let performed = drop(control, "XY", at: target.point)
            checks.expect(performed, "the control's drop was not performed")
            checks.expect(control.textView.string == expected,
                          "control drop gave \(control.textView.string.debugDescription), expected \"XY\" at AppKit's index \(index)")
            return checks
        }
        checks.verify(minimum: 2)
    }
}
