//
//  ExtensionLabelDrawingTests.swift
//  MarkdownEngineTests
//
//  Labels drawn for real, in a hosted editor in a borderless
//  window at -30000,-30000, rendered with `cacheDisplay` (or, where the proof
//  is about what the screen repaints, by the window's display cycle alone,
//  `displayAsTheScreenDoes`):
//  * the colour is resolved while drawing, in the text view's own appearance
//    (never the app's): dark ink in light mode, light ink in dark mode, and a
//    live appearance flip changes the pixels with no restyle;
//  * the fragment drawn on its own into a bitmap, with the current drawing
//    appearance light and the view dark, paints the label for the view;
//  * a label in pieces keeps a visible space between them and can wrap there;
//  * a label alone in its paragraph sits on a full-height line, inside its fragment;
//  * every label piece lies inside its fragment's rendering surface, so
//    TextKit does not clip it (a heading; a piece larger than its line).
//
//  The text view draws no background (`backgroundColor = .clear`), so the
//  drawn ink is what has alpha.
//

import AppKit
import Testing
@testable import MarkdownEngine

@MainActor
@Suite("Extension labels: drawing", .serialized)
struct ExtensionLabelDrawingTests {

    private static let sentence = "Alpha beta [@one] gamma delta."
    private static let spanStart = 11

    private static func opposite(_ name: NSAppearance.Name) -> NSAppearance.Name {
        name == .darkAqua ? .aqua : .darkAqua
    }

    /// Sets the window's appearance, and the app's to the opposite one, so a
    /// colour resolved against the app instead of the view comes out wrong.
    private static func setAppearance(_ name: NSAppearance.Name, _ h: LabelHarness) {
        h.window.appearance = NSAppearance(named: name)
        NSApplication.shared.appearance = NSAppearance(named: opposite(name))
        h.turn()
    }

    private struct Ink {
        var count = 0
        var brightness: CGFloat = .nan
        var red: CGFloat = .nan
        var green: CGFloat = .nan
    }

    private static func ink(_ h: LabelHarness, _ rect: CGRect) -> Ink {
        let pixels = inkPixels(h.pixels(in: rect))
        guard !pixels.isEmpty else { return Ink() }
        let n = CGFloat(pixels.count)
        return Ink(count: pixels.count, brightness: meanBrightness(pixels),
                   red: pixels.map(\.r).reduce(0, +) / n, green: pixels.map(\.g).reduce(0, +) / n)
    }

    // MARK: - Light and dark

    @Test("the label is drawn in the theme's body colour for the view's appearance",
          arguments: [NSAppearance.Name.aqua, .darkAqua])
    func lightDark(appearance: NSAppearance.Name) async {
        let savedApp = NSApplication.shared.appearance
        defer { NSApplication.shared.appearance = savedApp }
        let result = await LabelHarness.callout { () -> (labels: Int, text: String?, ink: Ink) in
            let h = LabelHarness(text: Self.sentence, raw: false,
                                  config: LabelHarness.labelConfig([LabelExtension(look: .label)]))
            defer { h.close() }
            h.place(caret: 0)
            Self.setAppearance(appearance, h)
            let labels = h.drawnLabels()
            guard let label = labels.first else { return (0, nil, Ink()) }
            return (labels.count, label.run.text, Self.ink(h, label.rect))
        }
        #expect(result.labels == 1)
        #expect(result.text == "(One)")
        #expect(result.ink.count > 20, "the label drew \(result.ink.count) ink pixels")
        if appearance == .darkAqua {
            #expect(result.ink.brightness > 0.65, "dark mode: label ink brightness \(result.ink.brightness)")
        } else {
            #expect(result.ink.brightness < 0.35, "light mode: label ink brightness \(result.ink.brightness)")
        }
    }

    @Test("flipping the live view's appearance recolours the label with no restyle")
    func liveAppearanceFlip() async {
        let savedApp = NSApplication.shared.appearance
        defer { NSApplication.shared.appearance = savedApp }
        struct Run {
            var light = Ink(), dark = Ink()
            var sameRun = false, sameRect = false, drawn = false, repaintedAfterFlip = false
        }
        let run = await LabelHarness.callout { () -> Run in
            let h = LabelHarness(text: Self.sentence, raw: false,
                                  config: LabelHarness.labelConfig([LabelExtension(look: .label)]))
            defer { h.close() }
            var run = Run()
            h.place(caret: 0)
            Self.setAppearance(.aqua, h)
            // Drawn by the window's own display (only what it has marked as
            // needing display), before any forced render reads the pixels.
            h.displayAsTheScreenDoes()
            guard let before = h.drawnLabels().first else { return run }
            run.drawn = before.run.hasBeenDrawn
            run.light = Self.ink(h, before.rect)
            // Whether the flip alone makes the window repaint the label.
            before.run.hasBeenDrawn = false
            Self.setAppearance(.darkAqua, h)
            h.displayAsTheScreenDoes()
            run.repaintedAfterFlip = before.run.hasBeenDrawn
            guard let after = h.drawnLabels().first else { return run }
            run.dark = Self.ink(h, after.rect)
            // A restyle puts a new run object in place; the same object means none ran.
            run.sameRun = before.run === after.run
            run.sameRect = before.rect == after.rect
            return run
        }
        #expect(run.drawn, "the window's own display did not draw the label")
        #expect(run.repaintedAfterFlip, "after the appearance flip the window's own display did not repaint the label")
        #expect(run.sameRun, "the appearance flip restyled the span")
        #expect(run.sameRect)
        #expect(run.light.count > 20 && run.dark.count > 20, "ink: \(run.light.count) / \(run.dark.count)")
        #expect(run.light.brightness < 0.35, "light: brightness \(run.light.brightness)")
        #expect(run.dark.brightness > 0.65, "after the flip to dark: brightness \(run.dark.brightness)")
    }

    @Test("a piece's own dynamic colour resolves for the view's appearance at draw time")
    func customDynamicColor() async {
        let savedApp = NSApplication.shared.appearance
        defer { NSApplication.shared.appearance = savedApp }
        let red = NSColor(srgbRed: 0.9, green: 0, blue: 0, alpha: 1)
        let green = NSColor(srgbRed: 0, green: 0.8, blue: 0, alpha: 1)
        let dynamic = NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? green : red }
        let result = await LabelHarness.callout { () -> (light: Ink, dark: Ink, sameRun: Bool) in
            let h = LabelHarness(text: Self.sentence, raw: false,
                                  config: LabelHarness.labelConfig([LabelExtension(look: .label, pieceColor: dynamic)]))
            defer { h.close() }
            h.place(caret: 0)
            Self.setAppearance(.aqua, h)
            guard let before = h.drawnLabels().first else { return (Ink(), Ink(), false) }
            let light = Self.ink(h, before.rect)
            Self.setAppearance(.darkAqua, h)
            guard let after = h.drawnLabels().first else { return (light, Ink(), false) }
            return (light, Self.ink(h, after.rect), before.run === after.run)
        }
        #expect(result.sameRun, "the appearance flip restyled the span")
        #expect(result.light.count > 20 && result.dark.count > 20)
        #expect(result.light.red > result.light.green + 0.3, "light: r \(result.light.red) g \(result.light.green)")
        #expect(result.dark.green > result.dark.red + 0.3, "dark: r \(result.dark.red) g \(result.dark.green)")
    }

    // MARK: - Pieces

    /// The editor's default body font (`NativeTextViewWrapper`: "SF Pro", 16).
    private static var editorFont: NSFont { NSFont(name: "SF Pro", size: 16) ?? .systemFont(ofSize: 16) }

    @Test("a label in two pieces wraps between them in a narrow column")
    func piecesWrapInNarrowWindow() async {
        let text = "[@alexandramontgomery; @bartholomewfeatherstone]\n\nAfter."
        let pieces = LabelExtension.perKeyTexts("@alexandramontgomery; @bartholomewfeatherstone")
        let font = Self.editorFont
        let w1 = measuredWidth(pieces[0], font), w2 = measuredWidth(pieces[1], font)
        let space = measuredWidth(" ", font)
        // Each piece fits on a line by itself; both, with the space, do not.
        let column = ceil(max(w1, w2) + 24)
        struct Run {
            var fontMatches = false
            var labels: [DrawnLabel] = []
            var lineStart: CGFloat = .nan
            var inks: [Int] = []
        }
        let run = await LabelHarness.callout { () -> Run in
            let h = LabelHarness(text: text, raw: false,
                                  config: LabelHarness.labelConfig([LabelExtension(look: .perKey)], readingWidth: column))
            defer { h.close() }
            var run = Run()
            run.fontMatches = h.textView.baseFont.fontName == font.fontName && h.textView.baseFont.pointSize == font.pointSize
            h.place(caret: h.storage.length)   // in "After.", away from the span
            run.labels = h.drawnLabels()
            run.lineStart = h.textView.textContainerOrigin.x
            run.inks = run.labels.map { Self.ink(h, $0.rect).count }
            return run
        }
        #expect(run.fontMatches, "precondition: the editor's font is not \(font.fontName) 16; widths would be wrong")
        #expect(column < w1 + space + w2, "precondition: both pieces fit on one line")
        #expect(run.labels.count == 2, "drawn labels: \(run.labels.map(\.run.text))")
        guard run.labels.count == 2 else { return }
        let (first, second) = (run.labels[0], run.labels[1])
        #expect(first.run.text == pieces[0] && second.run.text == pieces[1])
        #expect(second.rect.minY >= first.rect.maxY - 0.5,
                "the second piece did not move to the next line: \(first.rect) / \(second.rect)")
        #expect(abs(second.rect.minX - run.lineStart) < 1, "the second piece does not start its line: \(second.rect.minX)")
        #expect(first.rect.maxX <= run.lineStart + column + 0.5 && second.rect.maxX <= run.lineStart + column + 0.5,
                "a piece runs past the column")
        #expect(run.inks.allSatisfy { $0 > 20 }, "ink per piece: \(run.inks)")
    }

    @Test("the space before a later piece's anchor stays a visible gap between the pieces")
    func pieceGapPixels() async {
        let text = "See [@alpha; @beta] here."
        let font = Self.editorFont
        let space = measuredWidth(" ", font)
        struct Run {
            var fontMatches = false
            var labels: [DrawnLabel] = []
            var inks: [Int] = []
            var gapInk = -1
        }
        let run = await LabelHarness.callout { () -> Run in
            let h = LabelHarness(text: text, raw: false,
                                  config: LabelHarness.labelConfig([LabelExtension(look: .perKey)]))
            defer { h.close() }
            var run = Run()
            run.fontMatches = h.textView.baseFont.fontName == font.fontName && h.textView.baseFont.pointSize == font.pointSize
            h.place(caret: 0)
            run.labels = h.drawnLabels()
            run.inks = run.labels.map { Self.ink(h, $0.rect).count }
            if run.labels.count == 2 {
                let (a, b) = (run.labels[0].rect, run.labels[1].rect)
                // The gap, less a point each side for anti-aliasing and overhang.
                let gap = CGRect(x: a.maxX + 1, y: a.minY, width: max(0, b.minX - a.maxX - 2), height: a.height)
                run.gapInk = gap.width > 0 ? inkPixels(h.pixels(in: gap), minimumAlpha: 0.2).count : -1
            }
            return run
        }
        #expect(run.fontMatches, "precondition: the editor's font is not \(font.fontName) 16")
        #expect(run.labels.count == 2)
        guard run.labels.count == 2 else { return }
        let (a, b) = (run.labels[0].rect, run.labels[1].rect)
        #expect(abs(a.minY - b.minY) < 0.5, "the pieces are not on one line: \(a) / \(b)")
        #expect(abs((b.minX - a.maxX) - space) < 0.5,
                "gap between pieces is \(b.minX - a.maxX) pt, a space is \(space) pt")
        #expect(run.gapInk == 0, "the gap has \(run.gapInk) ink pixels")
        #expect(run.inks.allSatisfy { $0 > 10 }, "ink per piece: \(run.inks)")
    }

    // MARK: - Alone on its line

    @Test("a label alone in its paragraph sits on a full-height line, inside its fragment")
    func aloneOnLineInsideFragment() async {
        let layout = LabelLayout.c   // "First.\n\n[@one]\n\nLast.", L = [8,14)
        struct Run {
            var label: DrawnLabel?
            var firstBaselineOffset: CGFloat = .nan
            var ink = 0
        }
        let run = await LabelHarness.callout { () -> Run in
            let h = LabelHarness(text: layout.text, raw: false,
                                  config: LabelHarness.labelConfig([LabelExtension(look: .label)]))
            defer { h.close() }
            var run = Run()
            h.place(caret: 0)
            run.label = h.drawnLabels().first
            if let first = h.glyphPosition(at: 0) {
                run.firstBaselineOffset = first.baselineY - first.fragment.minY
            }
            if let label = run.label { run.ink = Self.ink(h, label.rect).count }
            return run
        }
        guard let label = run.label else {
            Issue.record("no label drawn for the span alone in its paragraph")
            return
        }
        #expect(label.anchor.location == layout.spans[0].location)
        #expect(label.rect.minY >= label.fragment.minY - 0.5 && label.rect.maxY <= label.fragment.maxY + 0.5,
                "label \(label.rect) outside its fragment \(label.fragment)")
        // The label's baseline sits where body text's baseline sits in its paragraph.
        let labelBaselineOffset = label.rect.minY + label.run.font.ascender - label.fragment.minY
        #expect(abs(labelBaselineOffset - run.firstBaselineOffset) < 0.5,
                "label baseline at \(labelBaselineOffset) in its fragment, body text at \(run.firstBaselineOffset)")
        #expect(run.ink > 20, "the label drew \(run.ink) ink pixels")
    }

    // MARK: - The fragment drawn on its own

    /// The laid-out fragment holding the first label piece, and that piece.
    private static func labelFragment(_ h: LabelHarness) -> (MarkdownTextLayoutFragment, MarkdownTextLayoutFragment.ExtensionLabelPlacement)? {
        guard let tlm = h.textView.textLayoutManager else { return nil }
        tlm.ensureLayout(for: tlm.documentRange)
        var found: (MarkdownTextLayoutFragment, MarkdownTextLayoutFragment.ExtensionLabelPlacement)?
        tlm.enumerateTextLayoutFragments(from: tlm.documentRange.location, options: [.ensuresLayout]) { fragment in
            guard let fragment = fragment as? MarkdownTextLayoutFragment,
                  let placement = fragment.extensionLabelPlacements(at: .zero).first else { return true }
            found = (fragment, placement)
            return false
        }
        return found
    }

    @Test("drawing the fragment itself paints the label in the view's dark appearance while the current drawing appearance is light")
    func fragmentDrawUsesViewAppearance() async {
        let savedApp = NSApplication.shared.appearance
        defer { NSApplication.shared.appearance = savedApp }
        struct Run {
            var viewIsDark = false
            var currentWasLight = false
            var text: String?
            var ink = Ink()
        }
        let run = await LabelHarness.callout { () -> Run in
            let h = LabelHarness(text: Self.sentence, raw: false,
                                  config: LabelHarness.labelConfig([LabelExtension(look: .label)]))
            defer { h.close() }
            var run = Run()
            h.place(caret: 0)
            Self.setAppearance(.darkAqua, h)   // the view dark, the app light
            run.viewIsDark = h.textView.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            guard let found = Self.labelFragment(h) else { return run }
            let (fragment, placement) = found
            run.text = placement.run.text
            // A bitmap of the fragment's rendering surface, flipped as a text
            // view draws (y down), at one pixel per point.
            let surface = fragment.renderingSurfaceBounds.integral
            guard surface.width > 0, surface.height > 0,
                  let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(surface.width),
                                             pixelsHigh: Int(surface.height), bitsPerSample: 8, samplesPerPixel: 4,
                                             hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                             bytesPerRow: 0, bitsPerPixel: 0),
                  let context = NSGraphicsContext(bitmapImageRep: rep) else { return run }
            let cg = context.cgContext
            cg.translateBy(x: 0, y: surface.height)
            cg.scaleBy(x: 1, y: -1)
            let origin = CGPoint(x: -surface.minX, y: -surface.minY)
            NSAppearance(named: .aqua)!.performAsCurrentDrawingAppearance {
                run.currentWasLight = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .aqua
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = context
                fragment.draw(at: origin, in: cg)
                NSGraphicsContext.restoreGraphicsState()
            }
            // The label's box in the bitmap (y down from its top row).
            let box = placement.rect.offsetBy(dx: origin.x, dy: origin.y).integral
                .intersection(CGRect(x: 0, y: 0, width: surface.width, height: surface.height))
            var pixels: [LabelPixel] = []
            if !box.isEmpty {
                for y in Int(box.minY)..<Int(box.maxY) {
                    for x in Int(box.minX)..<Int(box.maxX) {
                        guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                        pixels.append(LabelPixel(r: c.redComponent, g: c.greenComponent, b: c.blueComponent, a: c.alphaComponent))
                    }
                }
            }
            let ink = inkPixels(pixels)
            run.ink = Ink(count: ink.count, brightness: meanBrightness(ink))
            return run
        }
        #expect(run.viewIsDark, "precondition: the text view's appearance is not dark")
        #expect(run.currentWasLight, "precondition: the current drawing appearance around the draw was not light")
        #expect(run.text == "(One)")
        #expect(run.ink.count > 20, "the fragment drew \(run.ink.count) ink pixels in the label's box")
        #expect(run.ink.brightness > 0.65,
                "the label was painted for the light drawing appearance, not the view's dark one: brightness \(run.ink.brightness)")
    }

    // MARK: - Clipping

    @Test("every label piece lies inside its fragment's rendering surface: in a # heading, and a piece 1.5 times the body size",
          arguments: ["heading", "large piece", "large piece in a heading"])
    func labelInsideRenderingSurface(_ kind: String) async {
        let bodySize = Self.editorFont.pointSize
        let large = kind.hasPrefix("large")
        let text = kind.hasSuffix("heading") ? "# Title [@one] here\n\nAfter." : "Alpha beta [@one] gamma delta.\n\nAfter."
        struct Placed {
            let rect: CGRect
            let surface: CGRect
            let fontSize: CGFloat
        }
        let placed = await LabelHarness.callout { () -> [Placed] in
            let ext = LabelExtension(look: .label, pieceFont: large ? NSFont.systemFont(ofSize: bodySize * 1.5) : nil)
            let h = LabelHarness(text: text, raw: false, config: LabelHarness.labelConfig([ext]))
            defer { h.close() }
            h.place(caret: h.storage.length)   // in "After.", away from the span
            guard let tlm = h.textView.textLayoutManager else { return [] }
            tlm.ensureLayout(for: tlm.documentRange)
            var out: [Placed] = []
            tlm.enumerateTextLayoutFragments(from: tlm.documentRange.location, options: [.ensuresLayout]) { fragment in
                guard let fragment = fragment as? MarkdownTextLayoutFragment else { return true }
                for placement in fragment.extensionLabelPlacements(at: .zero) {
                    out.append(Placed(rect: placement.rect, surface: fragment.renderingSurfaceBounds,
                                      fontSize: placement.run.font.pointSize))
                }
                return true
            }
            return out
        }
        #expect(placed.count == 1, "\(kind): \(placed.count) label pieces placed")
        if large {
            #expect(placed.allSatisfy { abs($0.fontSize - bodySize * 1.5) < 0.01 }, "precondition: piece sizes \(placed.map(\.fontSize))")
        }
        for piece in placed {
            #expect(piece.surface.insetBy(dx: -0.5, dy: -0.5).contains(piece.rect),
                    "\(kind): the label \(piece.rect) reaches outside the fragment's rendering surface \(piece.surface), so it is clipped")
        }
    }
}
