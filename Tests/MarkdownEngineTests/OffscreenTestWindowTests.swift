//
//  OffscreenTestWindowTests.swift
//  MarkdownEngineTests
//
//  Test windows must stay off every screen, including titled ones that AppKit
//  would otherwise pull into view.
//

import AppKit
import Testing

@MainActor
@Suite("Off-screen test window")
struct OffscreenTestWindowTests {

    private static func isOnAnyScreen(_ window: NSWindow) -> Bool {
        NSScreen.screens.contains { $0.frame.intersects(window.frame) }
    }

    @Test("a test window stays off every screen when created, shown and resized",
          arguments: [NSWindow.StyleMask.titled, [.titled, .resizable], .borderless])
    func staysOffScreen(style: NSWindow.StyleMask) {
        _ = NSApplication.shared
        let window = OffscreenTestWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 650),
            styleMask: style, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0  // invisible even if a check below fails
        defer { window.orderOut(nil) }

        #expect(!Self.isOnAnyScreen(window), "off-screen after creation")
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        #expect(window.isVisible)
        #expect(!Self.isOnAnyScreen(window), "off-screen after being ordered front")
        window.setContentSize(NSSize(width: 600, height: 650))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        #expect(!Self.isOnAnyScreen(window), "off-screen after a resize")
    }
}
