//
//  EditorHandleViewportTests.swift
//  MarkdownEngineTests
//
//  Scrolling a range to the top, centre or just into view without painting find
//  highlights or laying out the whole document, and the visible range with its
//  report. Both modes. Where a line ends up is measured with AppKit's text-input
//  geometry (`HandleHarness.firstLineRect`), not with the handle's own.
//

import AppKit
import Testing
@testable import MarkdownEngine

@MainActor
@Suite("EditorHandle: viewport", .serialized)
struct EditorHandleViewportTests {

    private struct ScrollRun {
        var topOffset: CGFloat = .nan
        var centerOffset: CGFloat = .nan
        var lineHeight: CGFloat = 0
        var visibleNoMove = false
        var visibleBroughtIn = false
        var findAttributes = false
    }

    @Test("top, centre and just-into-view, with no find highlight painted", arguments: [false, true])
    func scrollTopCenterVisible(raw: Bool) async {
        let run = await HandleHarness.callout { () -> ScrollRun in
            let h = HandleHarness(text: HandleFixtures.document(), raw: raw)
            defer { h.close() }
            var run = ScrollRun()
            let clip = h.textView.enclosingScrollView!.contentView
            let target = h.range(of: HandleFixtures.middle)   // mid-document
            h.handle.scroll(to: target, position: .top)
            if let rect = h.firstLineRect(target) {
                run.lineHeight = rect.height
                run.topOffset = rect.minY - h.visibleClipRect.minY
            }
            h.handle.scroll(to: target, position: .center)
            if let rect = h.firstLineRect(target) {
                run.centerOffset = rect.midY - h.visibleClipRect.midY
            }
            // Already on screen: no move.
            let origin = clip.bounds.origin
            h.handle.scroll(to: target, position: .visible)
            run.visibleNoMove = clip.bounds.origin == origin
            // Off screen: brought in.
            let far = h.range(of: HandleFixtures.lineB)
            h.handle.scroll(to: far, position: .visible)
            run.visibleBroughtIn = h.isOnScreen(far)
            // Nothing painted.
            let storage = h.textView.textStorage!
            var found = false
            storage.enumerateAttribute(NSAttributedString.Key.findHighlight,
                                       in: NSRange(location: 0, length: storage.length)) { value, _, stop in
                if value != nil { found = true; stop.pointee = true }
            }
            run.findAttributes = found
            return run
        }
        #expect(run.lineHeight > 0)
        #expect(abs(run.topOffset) <= run.lineHeight, "top: \(run.topOffset)")
        #expect(abs(run.centerOffset) <= run.lineHeight, "centre: \(run.centerOffset)")
        #expect(run.visibleNoMove)
        #expect(run.visibleBroughtIn)
        #expect(!run.findAttributes)
    }

    private struct LayoutRun {
        var statesBefore: [String] = []
        var onScreen = false
        var sampled = 0
    }

    private static func state(_ fragment: NSTextLayoutFragment) -> String {
        switch fragment.state {
        case .none: return "none"
        case .estimatedUsageBounds: return "estimated"
        case .calculatedUsageBounds: return "calculated"
        case .layoutAvailable: return "laidOut"
        @unknown default: return "unknown"
        }
    }

    @Test("scrolling to the end lays out the target, not the document above it", arguments: [false, true])
    func scrollDoesNotItselfLayOutDocument(raw: Bool) async {
        let run = await HandleHarness.callout { () -> LayoutRun in
            let h = HandleHarness(text: HandleFixtures.document(total: 200_000), raw: raw)
            defer { h.close() }
            var run = LayoutRun()
            // The engine's own scroll observer lays out from the top on every
            // scroll: take it out so only the handle's scroll is measured.
            h.coordinator.stopObservingViewport()
            let tv = h.textView
            let tlm = tv.textLayoutManager!
            let tcm = tlm.textContentManager!
            let length = tv.textStorage!.length
            // Invalidate, scroll, check — no run-loop turn in between.
            tlm.invalidateLayout(for: tlm.documentRange)
            let target = NSRange(location: length - 20, length: 0)   // in the last screenful
            h.handle.scroll(to: target, position: .top)
            // The states first: measuring on screen afterwards may lay out more.
            for fraction in [0.1, 0.25, 0.5] {
                let offset = Int(Double(length) * fraction)
                guard let location = tcm.location(tlm.documentRange.location, offsetBy: offset) else { continue }
                tlm.enumerateTextLayoutFragments(from: location, options: []) { fragment in
                    run.statesBefore.append(Self.state(fragment))
                    return false
                }
                run.sampled += 1
            }
            // Checked at once: with the whole layout dropped (a state made for this
            // test) TextKit's estimate keeps moving until everything is laid out.
            run.onScreen = h.isOnScreen(target)
            return run
        }
        #expect(run.sampled == 3)
        #expect(run.statesBefore.allSatisfy { $0 != "laidOut" }, "states at 10/25/50%: \(run.statesBefore)")
        #expect(run.onScreen)
    }

    /// A far jump (200,000 characters, to the last screenful) with the engine's
    /// own scroll observer in place, in the document as the engine keeps it:
    /// checked when `scroll` returns, after two more viewport layouts, and after
    /// a run-loop turn plus a display pass.
    @Test("a far jump lands and stays on screen", arguments: [false, true])
    func farJumpStaysOnScreen(raw: Bool) async {
        let run = await HandleHarness.callout { () -> [Bool] in
            let h = HandleHarness(text: HandleFixtures.document(total: 200_000), raw: raw)
            defer { h.close() }
            let tv = h.textView
            let target = NSRange(location: tv.textStorage!.length - 20, length: 0)
            h.handle.scroll(to: target, position: .top)
            var onScreen = [h.isOnScreen(target)]
            tv.textLayoutManager!.textViewportLayoutController.layoutViewport()
            tv.textLayoutManager!.textViewportLayoutController.layoutViewport()
            onScreen.append(h.isOnScreen(target))
            h.turn()
            tv.needsDisplay = true    // so the display pass really draws the text view
            h.window.displayIfNeeded()
            onScreen.append(h.isOnScreen(target))
            return onScreen
        }
        #expect(run == [true, true, true], "after scroll, viewport layouts, display (raw: \(raw)): \(run)")
    }

    private struct EndRun {
        var scrolledCaretOnScreen = false
        var scrolledLastLineOnScreen = false
        var replacedCaretOnScreen = false
        var replacedLastLineOnScreen = false
        var caretAtEnd = false
    }

    @Test("a caret at the very end of a document ending in a line break is scrolled into view",
          arguments: [false, true])
    func scrollToDocumentEnd(raw: Bool) async {
        let run = await HandleHarness.callout { () -> EndRun in
            let h = HandleHarness(text: HandleFixtures.document(), raw: raw)
            defer { h.close() }
            var run = EndRun()
            let length = (h.textView.string as NSString).length
            h.handle.scroll(to: NSRange(location: length, length: 0), position: .visible)
            run.scrolledCaretOnScreen = h.isOnScreen(NSRange(location: length, length: 0))
            run.scrolledLastLineOnScreen = h.isOnScreen(h.range(of: "The end."))
            // Back to the top, then a replace that appends a paragraph and puts the caret after it.
            h.handle.scroll(to: NSRange(location: 0, length: 0), position: .top)
            h.turn()
            let appended = "Appended last paragraph.\n"
            let newLength = length + (appended as NSString).length
            h.handle.replace([.init(range: NSRange(location: length, length: 0), text: appended)],
                             actionName: "Append", selectionAfter: NSRange(location: newLength, length: 0))
            run.caretAtEnd = h.textView.selectedRange() == NSRange(location: newLength, length: 0)
            run.replacedCaretOnScreen = h.isOnScreen(NSRange(location: newLength, length: 0))
            run.replacedLastLineOnScreen = h.isOnScreen(h.range(of: "Appended last paragraph."))
            return run
        }
        #expect(run.scrolledCaretOnScreen, "scroll(to: end) shows the caret (raw: \(raw))")
        #expect(run.scrolledLastLineOnScreen)
        #expect(run.caretAtEnd)
        #expect(run.replacedCaretOnScreen, "the replace shows the caret it put at the end (raw: \(raw))")
        #expect(run.replacedLastLineOnScreen)
    }

    private struct TallRun {
        var fromAboveStartAtTop: CGFloat = .nan
        var fromBelowStartAtTop: CGFloat = .nan
        var lineHeight: CGFloat = 0
        var passes: [Int] = []
        var taller = false
    }

    @Test("a range taller than the window, scrolled just into view, shows its start at the top",
          arguments: [false, true])
    func tallRangeShowsItsStart(raw: Bool) async {
        let run = await HandleHarness.callout { () -> TallRun in
            let h = HandleHarness(text: HandleFixtures.document(), raw: raw)
            defer { h.close() }
            var run = TallRun()
            let start = h.range(of: HandleFixtures.middle).location
            let end = start + 10_000    // about 120 paragraphs
            let tall = NSRange(location: start, length: end - start)
            // Measured with layout fragments: both ends are off screen here, where
            // AppKit's text-input geometry (`firstLineRect`) gives no rect at all.
            if let top = h.fragmentRect(at: start), let bottom = h.fragmentRect(at: end - 1) {
                run.taller = bottom.maxY - top.minY > h.visibleClipRect.height
            }
            // From above: the window is at the document head.
            h.handle.scroll(to: tall, position: .visible)
            run.passes.append(h.handle.lastScrollPasses)
            if let rect = h.firstLineRect(NSRange(location: start, length: 1)) {
                run.lineHeight = rect.height
                run.fromAboveStartAtTop = rect.minY - h.visibleClipRect.minY
            }
            // From below: the window is past the range's end.
            h.handle.scroll(to: h.range(of: HandleFixtures.lineB), position: .top)
            h.handle.scroll(to: tall, position: .visible)
            run.passes.append(h.handle.lastScrollPasses)
            if let rect = h.firstLineRect(NSRange(location: start, length: 1)) {
                run.fromBelowStartAtTop = rect.minY - h.visibleClipRect.minY
            }
            return run
        }
        #expect(run.taller, "the range must be taller than the window for this test")
        #expect(abs(run.fromAboveStartAtTop) <= run.lineHeight, "from above: start at \(run.fromAboveStartAtTop)")
        #expect(abs(run.fromBelowStartAtTop) <= run.lineHeight, "from below: start at \(run.fromBelowStartAtTop)")
        #expect(run.passes.allSatisfy { $0 < EditorHandle.maxScrollPasses }, "settled without bouncing: \(run.passes)")
    }

    @Test("centre puts the range's first line in the middle, for a range of several paragraphs",
          arguments: [false, true])
    func centreUsesFirstLine(raw: Bool) async {
        let run = await HandleHarness.callout { () -> (CGFloat, CGFloat) in
            let h = HandleHarness(text: HandleFixtures.document(), raw: raw)
            defer { h.close() }
            let start = h.range(of: HandleFixtures.middle).location
            let end = start + 600    // about seven paragraphs
            h.handle.scroll(to: NSRange(location: start, length: end - start), position: .center)
            guard let rect = h.firstLineRect(NSRange(location: start, length: 1)) else { return (.nan, 0) }
            return (rect.midY - h.visibleClipRect.midY, rect.height)
        }
        #expect(abs(run.0) <= run.1, "first line's distance from the middle: \(run.0)")
    }

    @Test("the visible range keeps its value when the top line cannot be found", arguments: [false, true])
    func visibleRangeKeptWithoutTopLine(raw: Bool) async {
        let run = await HandleHarness.callout { () -> (NSRange, NSRange) in
            let h = HandleHarness(text: HandleFixtures.document(), raw: raw)
            defer { h.close() }
            h.handle.scroll(to: h.range(of: HandleFixtures.middle), position: .top)
            h.turn()
            let settled = h.handle.visibleRange
            // Every fragment's layout dropped, as an edit does for the ones it touches.
            let tlm = h.textView.textLayoutManager!
            tlm.invalidateLayout(for: tlm.documentRange)
            h.handle.refreshVisibleRange()
            return (settled, h.handle.visibleRange)
        }
        #expect(run.0.location > 0)
        #expect(run.1.location > 0, "visible range jumped to the document head: \(run.1) (was \(run.0))")
    }

    private struct VisibleRun {
        var containsTarget = false
        var reportedByScroll: [NSRange] = []
        var final = NSRange()
        var userScrolled = false
        var reportsInUserScrollTurn = 0
        var reportedAfterUserScroll: [NSRange] = []
        var valueAfterUserScroll = NSRange()
        var userTop = 0
    }

    @Test("the handle's scroll reports the visible range once, at its end; a user scroll reports next turn",
          arguments: [false, true])
    func visibleRangeReport(raw: Bool) async {
        let run = await HandleHarness.callout { () -> VisibleRun in
            let h = HandleHarness(text: HandleFixtures.document(), raw: raw)
            defer { h.close() }
            var run = VisibleRun()
            h.turn()
            var reports: [NSRange] = []
            h.handle.onVisibleRangeChange = { reports.append($0) }
            let target = h.range(of: HandleFixtures.lineB)
            h.handle.scroll(to: target, position: .center)
            run.reportedByScroll = reports
            run.final = h.handle.visibleRange
            run.containsTarget = NSLocationInRange(target.location, h.handle.visibleRange)
            h.turn()
            // A scroll the handle did not make (the scroll wheel): reported next turn.
            reports.removeAll()
            // The middle is off screen, where `firstLineRect` gives nothing: place
            // the scroll with its layout fragment.
            let middle = h.range(of: HandleFixtures.middle)
            let scrollView = h.textView.enclosingScrollView!
            let before = scrollView.contentView.bounds.origin.y
            if let rect = h.fragmentRect(at: middle.location) {
                scrollView.contentView.scroll(to: NSPoint(x: 0, y: rect.minY - scrollView.contentInsets.top))
                scrollView.reflectScrolledClipView(scrollView.contentView)
            }
            run.userScrolled = abs(scrollView.contentView.bounds.origin.y - before) > 1
            run.reportsInUserScrollTurn = reports.count
            h.drainMainQueue()
            run.reportedAfterUserScroll = reports
            run.valueAfterUserScroll = h.handle.visibleRange
            run.userTop = middle.location
            return run
        }
        #expect(run.containsTarget, "visible \(run.final)")
        #expect(run.reportedByScroll == [run.final], "one report per scroll: \(run.reportedByScroll)")
        #expect(run.userScrolled, "the user scroll moved the clip view")
        #expect(run.reportsInUserScrollTurn == 0, "a user scroll reports on the next turn, not inside it")
        #expect(run.reportedAfterUserScroll == [run.valueAfterUserScroll], "reports: \(run.reportedAfterUserScroll)")
        #expect(NSLocationInRange(run.userTop, run.valueAfterUserScroll)
                || abs(run.valueAfterUserScroll.location - run.userTop) < 200,
                "the value is the one after the scroll: \(run.valueAfterUserScroll), top \(run.userTop)")
    }
}
