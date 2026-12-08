//
//  ExtensionSpanPresentation.swift
//  MarkdownEngine
//
//  How an extension (a `MarkdownExtension` with an inline span) presents each
//  of its spans: styled text as before, a drawn label in place of the whole
//  span, or nothing at all. Block-fence extensions are not affected.
//
//  The stored text is never removed. A span shown as a label keeps every
//  character in the text: the characters collapse to nothing (clear colour,
//  the hidden-marker font, negative kern), except one anchor character per
//  label piece, which keeps the inherited font and reserves the piece's width
//  with kern. `MarkdownTextLayoutFragment` draws the piece's text there at
//  paint time, so its colour follows the view's appearance with no restyle.
//
//  The choice is made per span, from the span's own text. When the caret
//  touches or enters the span (the engine's edge rule, the same one markers
//  use), the engine shows the stored text whatever the extension answers.
//
//  Every default below leaves an extension's spans as they are without these
//  hooks: `.styled`, the theme-only content attributes, no exclusions.
//

import AppKit
import Foundation

// MARK: - What the extension is told

/// One inline span of an extension, as the styler sees it while styling. All
/// ranges are UTF-16 ranges in the text view's displayed text.
public struct ExtensionSpanContext {
    /// The whole span, markers included (document coordinates).
    public let range: NSRange
    /// The content between the markers (document coordinates).
    public let contentRange: NSRange
    /// The span's stored text, markers included.
    public let text: String
    /// The stored text between the markers.
    public let content: String
    /// Whether the caret touches or is inside the span (its stored text is
    /// then shown, whatever the extension's presentation says). Always false
    /// when `presentation(for:)` is asked: that answer is for the closed span.
    public let isActive: Bool
    /// The editor's theme.
    public let theme: MarkdownEditorTheme

    /// Creates a context, as the styler does. Useful for testing an extension.
    public init(range: NSRange, contentRange: NSRange, text: String, content: String,
                isActive: Bool, theme: MarkdownEditorTheme) {
        self.range = range
        self.contentRange = contentRange
        self.text = text
        self.content = content
        self.isActive = isActive
        self.theme = theme
    }
}

// MARK: - What the extension answers

/// How a span is shown while the caret is away from it.
public enum ExtensionSpanPresentation: Equatable {
    /// The stored text, styled with the extension's content attributes. The default.
    case styled
    /// A label drawn in place of the whole span, in one or more pieces.
    case label([ExtensionLabelPiece])
    /// Nothing at all: the span collapses to zero width.
    case hidden
}

/// One piece of a label, drawn at an anchor character inside the span. A long
/// label made of several pieces can break across lines between them.
public struct ExtensionLabelPiece: Equatable {
    /// The text drawn.
    public var text: String
    /// The anchor: a UTF-16 offset into the span (markers included). The first
    /// piece's is normally 0; each later one must be greater than the one
    /// before. When the character just before a later anchor is whitespace, it
    /// stays a visible space between the pieces and is where the line may break.
    public var anchorOffset: Int
    /// The colour; nil means `theme.bodyText`. Resolved while drawing, so a
    /// dynamic colour follows the view's light or dark appearance.
    public var color: NSColor?
    /// The font; nil means the font the span's text has at that place.
    public var font: NSFont?

    /// Creates a piece. Pieces whose anchor lies outside the span, does not
    /// increase, or splits a surrogate pair are dropped.
    public init(text: String, anchorOffset: Int = 0, color: NSColor? = nil, font: NSFont? = nil) {
        self.text = text
        self.anchorOffset = anchorOffset
        self.color = color
        self.font = font
    }
}

/// Engine passes an extension's spans can be left out of. Empty by default.
public struct ExtensionExclusions: OptionSet, Sendable, Hashable {
    /// The option bits.
    public let rawValue: Int
    /// Creates a set from its option bits.
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// The faded tint the engine gives `[…]` text that is not a complete link.
    public static let brokenLinkTint = ExtensionExclusions(rawValue: 1 << 0)
    /// Automatic spelling correction while typing.
    public static let autocorrect = ExtensionExclusions(rawValue: 1 << 1)
    /// Spelling and grammar underlines.
    public static let spelling = ExtensionExclusions(rawValue: 1 << 2)
    /// Writing Tools rewrites (the span is reported as an ignored range).
    public static let writingTools = ExtensionExclusions(rawValue: 1 << 3)
}

// MARK: - What the engine puts in the text

/// The label piece the fragment draws at one anchor character. A fresh object
/// per anchor and per styling pass, so two adjacent anchors never merge into
/// one attribute run.
final class ExtensionLabelRun: NSObject {
    /// The text drawn.
    let text: String
    /// Set by the drawing pass the first time this run is painted. A restyle
    /// puts a new run in place, so a stale `true` can never survive one.
    var hasBeenDrawn = false
    /// The font the text is drawn in (the piece's, or the inherited one).
    let font: NSFont
    /// The colour; nil means the theme's body text, resolved at draw time.
    let color: NSColor?
    /// The width reserved for the text, in points.
    let width: CGFloat

    init(text: String, font: NSFont, color: NSColor?, width: CGFloat) {
        self.text = text
        self.font = font
        self.color = color
        self.width = width
    }
}

extension NSAttributedString.Key {
    /// `ExtensionLabelRun` — on each anchor character of a span shown as a label.
    static let extensionLabel = NSAttributedString.Key("MarkdownEngineExtensionLabel")
    /// `ExtensionSpanMarker` — over the whole of every span whose extension shows it
    /// as a label or hides it while the caret is away (or shrinks its
    /// marker runs), whether it is collapsed right now or open. It travels with
    /// its characters, so its range follows edits; the selection and edit rules
    /// read it.
    static let extensionCollapsible = NSAttributedString.Key("MarkdownEngineExtensionCollapsible")
}

/// The value of `.extensionCollapsible`: a fresh object per span, so two adjacent
/// spans never merge into one attribute run.
final class ExtensionSpanMarker: NSObject {
    /// What the span shows while the caret is away.
    enum Kind: Equatable {
        case label
        case hidden
        /// A `.styled` span with marker runs, whose marks shrink
        /// (`ExtensionContentRuns.swift`).
        case shrunkMarks
    }

    let extensionID: String
    let kind: Kind
    /// True for `.hidden` only.
    var isHidden: Bool { kind == .hidden }

    init(extensionID: String, kind: Kind) {
        self.extensionID = extensionID
        self.kind = kind
    }

    convenience init(extensionID: String, isHidden: Bool) {
        self.init(extensionID: extensionID, kind: isHidden ? .hidden : .label)
    }
}

// MARK: - Defaults

public extension MarkdownExtension {
    /// The stored text, styled.
    func presentation(for span: ExtensionSpanContext) -> ExtensionSpanPresentation { .styled }

    /// The theme-only content attributes.
    func contentAttributes(for span: ExtensionSpanContext) -> [NSAttributedString.Key: Any] {
        contentAttributes(theme: span.theme)
    }

    /// No exclusions.
    var exclusions: ExtensionExclusions { [] }
}
