//
//  ExtensionDefaultStylingTests.swift
//  MarkdownEngineTests
//
//  The presentation hooks change nothing until an extension answers them: an
//  extension that implements none of them, the bundled inline extensions and a
//  directive are styled exactly as before the hooks existed. The expected dump
//  was captured by running `defaultDump()` on the commit before the hooks, so
//  this file uses only types that existed then.
//

import AppKit
import Testing
@testable import MarkdownEngine

/// A `.styled` extension, `[@ … ]`, that implements none of the new hooks.
private struct PlainStyledExtension: MarkdownExtension {
    var id = "plain-styled"
    var inline: InlineSyntax? { InlineSyntax(open: "[@", close: "]", parsesContent: false) }
    func contentAttributes(theme: MarkdownEditorTheme) -> [NSAttributedString.Key: Any] {
        [.kern: 1.5]
    }
    func html(childrenHTML: String) -> String { childrenHTML }
}

@MainActor
@Suite("Extension default styling")
struct ExtensionDefaultStylingTests {

    private static let fontSize: CGFloat = 14

    /// Fonts by size and numbers by value. Other values (colours, paragraph
    /// styles) follow the system release, so only their key is compared.
    private static func describe(_ key: NSAttributedString.Key, _ value: Any) -> String {
        switch value {
        case let font as NSFont:
            return "\(key.rawValue)=\(String(format: "%.1f", font.pointSize))"
        case let number as NSNumber:
            return "\(key.rawValue)=\(String(format: "%.1f", number.doubleValue))"
        default:
            return key.rawValue
        }
    }

    /// One line per styled range, in emission order: location, length, and each
    /// attribute (keys sorted).
    private static func dump(_ text: String, caret: Int) -> [String] {
        var config = MarkdownEditorConfiguration.default
        config.extensions = [PlainStyledExtension(), HighlightExtension(), StrikethroughExtension()]
        config.directives = [SizedDirective()]
        let styled = MarkdownASTStyler.styleAttributes(
            text: text, fontName: NSFont.systemFont(ofSize: fontSize).fontName, fontSize: fontSize,
            caretLocation: caret, configuration: config)
        return styled.map { range, attributes in
            let parts = attributes.keys.sorted { $0.rawValue < $1.rawValue }.map { describe($0, attributes[$0]!) }
            return "\(range.location) \(range.length) \(parts.joined(separator: " "))"
        }
    }

    private static let text = "A [@one; @two] b ==c== ~~d~~ [open @font(size: 18){e}."

    private static func defaultDump() -> String {
        var out: [String] = []
        for (name, caret) in [("away", -1), ("inside", 5)] {
            out.append("# caret \(name)")
            out.append(contentsOf: dump(text, caret: caret))
        }
        return out.joined(separator: "\n")
    }

    @Test("with no new hook answered, the styled ranges are what they were before the hooks")
    func defaultStylingUnchanged() {
        let dump = Self.defaultDump()
        #expect(dump == Self.expected, "styled ranges now:\n\(dump)")
    }

    private static let expected = """
    # caret away
    4 9 NSKern=1.5
    19 1 MarkdownBlockBackground
    25 1 NSStrikethrough=1.0 NSStrikethroughColor
    51 1 NSFont=14.0
    35 16 NSSpellingState=0.0
    52 1 NSSpellingState=0.0
    2 2 NSFont=0.1 NSKern=-0.1
    13 1 NSFont=0.1 NSKern=-0.1
    17 2 NSFont=0.1 NSKern=-0.1
    20 2 NSFont=0.1 NSKern=-0.1
    23 2 NSFont=0.1 NSKern=-0.1
    26 2 NSFont=0.1 NSKern=-0.1
    35 16 NSFont=0.1 NSKern=-0.1
    52 1 NSFont=0.1 NSKern=-0.1
    29 1 NSColor
    30 10 NSColor
    40 1 NSColor
    41 8 NSColor
    49 1 NSColor
    50 4 NSColor
    2 1 NSColor
    3 10 NSColor
    13 1 NSColor
    # caret inside
    4 9 NSKern=1.5
    2 2 NSColor
    13 1 NSColor
    19 1 MarkdownBlockBackground
    25 1 NSStrikethrough=1.0 NSStrikethroughColor
    51 1 NSFont=14.0
    35 16 NSSpellingState=0.0
    52 1 NSSpellingState=0.0
    17 2 NSFont=0.1 NSKern=-0.1
    20 2 NSFont=0.1 NSKern=-0.1
    23 2 NSFont=0.1 NSKern=-0.1
    26 2 NSFont=0.1 NSKern=-0.1
    35 16 NSFont=0.1 NSKern=-0.1
    52 1 NSFont=0.1 NSKern=-0.1
    29 1 NSColor
    30 10 NSColor
    40 1 NSColor
    41 8 NSColor
    49 1 NSColor
    50 4 NSColor
    2 1 NSColor
    3 10 NSColor
    13 1 NSColor
    """
}
