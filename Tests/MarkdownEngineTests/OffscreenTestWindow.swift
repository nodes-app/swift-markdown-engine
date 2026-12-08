//
//  OffscreenTestWindow.swift
//  MarkdownEngineTests
//
//  A test window that never appears on the screen of whoever runs the suite.
//
//  AppKit moves a window with a title bar onto a screen when it is created,
//  whatever `contentRect` asks for, so a titled window asked for at
//  (-30000, -30000) comes back in full view, and ordering it front puts it over
//  the runner's work. This one moves itself back off-screen after creation and
//  opts out of AppKit's later on-screen corrections. AppKit still treats it as
//  visible, so TextKit lays out its viewport as before.
//

import AppKit

final class OffscreenTestWindow: NSWindow {
    static let origin = NSPoint(x: -30000, y: -30000)

    override init(
        contentRect: NSRect,
        styleMask style: NSWindow.StyleMask,
        backing backingStoreType: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        super.init(contentRect: contentRect, styleMask: style, backing: backingStoreType, defer: flag)
        setFrameOrigin(Self.origin)
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}
