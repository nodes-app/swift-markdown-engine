//
//  MarkdownEditorConfiguration.swift
//  MarkdownEngine
//
//  Created by Luca Chen on 16.03.26.
//
//  Centralized configuration for the Markdown editor engine.
//
//  This struct exposes every spacing, sizing, and behavior knob that is
//  shared across the engine. The defaults reproduce the historical
//  Nodes-app behavior, so passing `.default` keeps existing rendering
//  pixel-identical. Embedders that want a different look-and-feel can
//  override individual fields without forking the engine.
//

import AppKit
import Foundation

// MARK: - Top-level Configuration

/// All tunable values for the Markdown editor engine grouped by concern.
///
/// The struct is deliberately flat-with-nested-groups: top level holds
/// orthogonal feature areas (markers, code blocks, lists, …), each group
/// owns the values that belong together. Default values are the production
/// defaults used by the Nodes app and have been chosen empirically.
public struct MarkdownEditorConfiguration: Sendable {

    public var theme: MarkdownEditorTheme
    public var services: MarkdownEditorServices
    public var markers: MarkerStyle
    public var codeBlock: CodeBlockStyle
    public var inlineCode: InlineCodeStyle
    public var lists: ListStyle
    public var taskCheckbox: TaskCheckboxStyle
    public var headings: HeadingStyle
    public var imageEmbed: ImageEmbedStyle
    public var blockLatex: BlockLatexStyle
    public var inlineLatex: InlineLatexStyle
    public var blockquote: BlockquoteStyle
    public var thematicBreak: ThematicBreakStyle
    public var link: LinkStyle
    public var paragraph: ParagraphStyle
    public var overscroll: OverscrollPolicy
    public var dragSelection: DragSelectionPolicy
    public var safeAreaInsets: SafeAreaInsets
    public var scrollers: ScrollersPolicy
    public var textInsets: TextInsets
    /// Centered reading-column width; wide tables break out to full width. nil = full width (default).
    public var readingWidth: CGFloat?
    /// Whether table images reflow at every width change during live window resize.
    /// Set to false to retain their images while dragging and reflow synchronously
    /// when resizing ends, including any final width delivered by the host afterward.
    public var rendersTablesDuringLiveResize: Bool
    public var spellChecking: SpellCheckingPolicy
    /// How the editor resolves its own height.
    ///
    /// - `.scrolls` (default): the editor scrolls internally within whatever
    ///   height SwiftUI gives it. This is the historical behavior.
    /// - `.fitsContent`: the editor grows to fit its content and reports that
    ///   height to SwiftUI, so an enclosing `ScrollView` scrolls the page
    ///   instead of a nested internal scroller. The editor re-reports its
    ///   height per keystroke as well as after async content changes (image
    ///   loads, font-size changes, header band resizes).
    ///
    /// Switching at runtime is supported; the editor reconfigures immediately
    /// (scroller visibility, overscroll, inflation, and intrinsic size all
    /// update in the same SwiftUI update cycle).
    ///
    /// - SeeAlso: ``HeightBehavior``
    public var heightBehavior: HeightBehavior
    /// Present the document as raw Markdown source: no syntax hiding, no
    /// styling, no wiki-link display transform (`[[Name|UUID]]` shows verbatim).
    /// Stays editable, but smart input (list continuation, auto-wrap, ⇧⇥) is off.
    /// Runtime-switchable; a flip rebuilds immediately and drops the document's
    /// undo stack (actions from the other mode would replay at stale ranges).
    public var rawSourceMode: Bool
    /// Opt-in constructs beyond pure markdown (e.g. `==highlight==`). Empty by
    /// default: unregistered syntax stays literal text. Order defines match
    /// precedence among extensions; built-in constructs always win first.
    public var extensions: [any MarkdownExtension]
    /// Let the caret and the I-beam take the ink of the extension span they sit
    /// in, instead of `theme.bodyText` and the plain system pointer.
    ///
    /// Off by default. It only matters for an extension that INVERTS its
    /// content (dark ink on a light block), where both cursors would otherwise
    /// be drawn in the block's own color and disappear inside it. An extension
    /// whose `contentAttributes` set no foreground is unaffected either way —
    /// so this stays the embedder's explicit decision rather than something the
    /// engine infers from a color it happens to see.
    public var cursorFollowsSpanInk: Bool
    /// Opt-in inline commands (e.g. `@font(size: 18){text}`). Empty by
    /// default: an unregistered name stays literal text. Order defines match
    /// precedence among directives; built-in constructs always win first.
    public var directives: [any MarkdownDirective]
    /// Marker configuration for ``directives`` (default `@`).
    public var directiveSettings: DirectiveRegistrySettings

    public init(
        theme: MarkdownEditorTheme = .default,
        services: MarkdownEditorServices = .default,
        markers: MarkerStyle = .default,
        codeBlock: CodeBlockStyle = .default,
        inlineCode: InlineCodeStyle = .default,
        lists: ListStyle = .default,
        taskCheckbox: TaskCheckboxStyle = .default,
        headings: HeadingStyle = .default,
        imageEmbed: ImageEmbedStyle = .default,
        blockLatex: BlockLatexStyle = .default,
        inlineLatex: InlineLatexStyle = .default,
        blockquote: BlockquoteStyle = .default,
        thematicBreak: ThematicBreakStyle = .default,
        link: LinkStyle = .default,
        paragraph: ParagraphStyle = .default,
        overscroll: OverscrollPolicy = .default,
        dragSelection: DragSelectionPolicy = .default,
        safeAreaInsets: SafeAreaInsets = .default,
        scrollers: ScrollersPolicy = .default,
        textInsets: TextInsets = .default,
        readingWidth: CGFloat? = nil,
        rendersTablesDuringLiveResize: Bool = true,
        spellChecking: SpellCheckingPolicy = .default,
        heightBehavior: HeightBehavior = .scrolls,
        rawSourceMode: Bool = false,
        extensions: [any MarkdownExtension] = [],
        cursorFollowsSpanInk: Bool = false,
        directives: [any MarkdownDirective] = [],
        directiveSettings: DirectiveRegistrySettings = .default
    ) {
        self.theme = theme
        self.services = services
        self.markers = markers
        self.codeBlock = codeBlock
        self.inlineCode = inlineCode
        self.lists = lists
        self.taskCheckbox = taskCheckbox
        self.headings = headings
        self.imageEmbed = imageEmbed
        self.blockLatex = blockLatex
        self.inlineLatex = inlineLatex
        self.blockquote = blockquote
        self.thematicBreak = thematicBreak
        self.link = link
        self.paragraph = paragraph
        self.overscroll = overscroll
        self.dragSelection = dragSelection
        self.safeAreaInsets = safeAreaInsets
        self.scrollers = scrollers
        self.textInsets = textInsets
        self.readingWidth = readingWidth
        self.rendersTablesDuringLiveResize = rendersTablesDuringLiveResize
        self.spellChecking = spellChecking
        self.heightBehavior = heightBehavior
        self.rawSourceMode = rawSourceMode
        self.extensions = extensions
        self.cursorFollowsSpanInk = cursorFollowsSpanInk
        self.directives = directives
        self.directiveSettings = directiveSettings
    }

    public static let `default` = MarkdownEditorConfiguration()
}

// MARK: - Style-only reconciliation

extension MarkdownEditorConfiguration {
    /// Snapshot of the value-typed style fields, compared in `updateNSView`
    /// to decide whether a live swap needs a restyle. Excludes fingerprint-
    /// gated fields (services, extensions/directives) and lifecycle knobs —
    /// they have their own sync paths.
    internal var styleSignature: StyleSignature {
        StyleSignature(
            theme: theme,
            markers: markers,
            codeBlock: codeBlock,
            inlineCode: inlineCode,
            taskCheckbox: taskCheckbox,
            headings: headings,
            imageEmbed: imageEmbed,
            blockLatex: blockLatex,
            inlineLatex: inlineLatex,
            blockquote: blockquote,
            thematicBreak: thematicBreak,
            link: link,
            paragraph: paragraph,
            cursorFollowsSpanInk: cursorFollowsSpanInk
        )
    }

    /// Copy every style-only field from `other` into `self`. Fields that
    /// already have their own sync path in `updateNSView` are left alone.
    internal mutating func adoptStyleFields(from other: MarkdownEditorConfiguration) {
        theme = other.theme
        markers = other.markers
        codeBlock = other.codeBlock
        inlineCode = other.inlineCode
        taskCheckbox = other.taskCheckbox
        headings = other.headings
        imageEmbed = other.imageEmbed
        blockLatex = other.blockLatex
        inlineLatex = other.inlineLatex
        blockquote = other.blockquote
        thematicBreak = other.thematicBreak
        link = other.link
        paragraph = other.paragraph
        cursorFollowsSpanInk = other.cursorFollowsSpanInk
    }

    /// Snapshot of the pure-style fields, compared to decide whether a live
    /// configuration swap needs a restyle. Internal because the layout that
    /// makes it convenient here is an implementation detail — callers ask
    /// via `styleSignature` and let Equatable do the compare.
    internal struct StyleSignature: Equatable {
        let theme: MarkdownEditorTheme
        let markers: MarkerStyle
        let codeBlock: CodeBlockStyle
        let inlineCode: InlineCodeStyle
        let taskCheckbox: TaskCheckboxStyle
        let headings: HeadingStyle
        let imageEmbed: ImageEmbedStyle
        let blockLatex: BlockLatexStyle
        let inlineLatex: InlineLatexStyle
        let blockquote: BlockquoteStyle
        let thematicBreak: ThematicBreakStyle
        let link: LinkStyle
        let paragraph: ParagraphStyle
        let cursorFollowsSpanInk: Bool
    }
}

// MARK: - Spell checking

/// Initial state for the three "Spelling and Grammar" toggles. Only consulted
/// at `makeNSView` time; afterwards the user's context-menu choices take
/// precedence and are surfaced via ``NativeTextViewWrapper/onSpellCheckingPolicyChanged``.
public struct SpellCheckingPolicy: Sendable, Equatable {
    /// Mirrors `NSTextView.isContinuousSpellCheckingEnabled`.
    public var continuousSpellChecking: Bool
    /// Mirrors `NSTextView.isGrammarCheckingEnabled`.
    public var grammarChecking: Bool
    /// Mirrors `NSTextView.isAutomaticSpellingCorrectionEnabled`.
    public var automaticSpellingCorrection: Bool
    /// Mirrors `NSTextView.isAutomaticQuoteSubstitutionEnabled` (smart quotes).
    /// Markdown/LaTeX source usually wants straight `'` and `"`, so embedders
    /// editing plain source can turn this off.
    public var automaticQuoteSubstitution: Bool

    public init(
        continuousSpellChecking: Bool = true,
        grammarChecking: Bool = true,
        automaticSpellingCorrection: Bool = true,
        automaticQuoteSubstitution: Bool = true
    ) {
        self.continuousSpellChecking = continuousSpellChecking
        self.grammarChecking = grammarChecking
        self.automaticSpellingCorrection = automaticSpellingCorrection
        self.automaticQuoteSubstitution = automaticQuoteSubstitution
    }

    public static let `default` = SpellCheckingPolicy()
}

// MARK: - Scroll bars

/// Scroll bar visibility. Default: vertical only, autohide on.
public struct ScrollersPolicy: Sendable, Equatable {
    public var hasVerticalScroller: Bool
    public var hasHorizontalScroller: Bool
    public var autohidesScrollers: Bool

    public init(
        hasVerticalScroller: Bool = true,
        hasHorizontalScroller: Bool = false,
        autohidesScrollers: Bool = true
    ) {
        self.hasVerticalScroller = hasVerticalScroller
        self.hasHorizontalScroller = hasHorizontalScroller
        self.autohidesScrollers = autohidesScrollers
    }

    public static let `default` = ScrollersPolicy()
    /// No scrollers (use with a custom scroll overlay).
    public static let hidden = ScrollersPolicy(hasVerticalScroller: false, hasHorizontalScroller: false)
    /// Vertical only — same as `.default`.
    public static let vertical = ScrollersPolicy(hasVerticalScroller: true, hasHorizontalScroller: false)
    /// Both axes (code-heavy / wide content).
    public static let both = ScrollersPolicy(hasVerticalScroller: true, hasHorizontalScroller: true)
    /// Vertical, no auto-hide.
    public static let alwaysVisible = ScrollersPolicy(hasVerticalScroller: true, autohidesScrollers: false)
}

// MARK: - Text insets

/// Margins inside the text view (`NSTextView.textContainerInset`). Scroll bar stays at the outer edge.
public struct TextInsets: Sendable, Equatable {
    public var horizontal: CGFloat
    public var vertical: CGFloat

    public init(horizontal: CGFloat = 0, vertical: CGFloat = 0) {
        self.horizontal = horizontal
        self.vertical = vertical
    }

    public static let `default` = TextInsets()
}

// MARK: - Marker visibility

/// How Markdown syntax markers (e.g. `**`, `*`, `$`) are visualized when
/// the cursor is not inside the corresponding token.
///
/// The engine's default approach is to keep markers in the text storage but
/// shrink them to a near-zero font size (`hiddenMarkerFontSize`). This avoids
/// any range translation between displayed and stored text — cursor movement,
/// find/replace, selection, and copy/paste all stay trivially correct.
/// The trade-off is a sub-pixel residue at extreme zoom levels.
public struct MarkerStyle: Sendable, Equatable {
    /// Font size used for "hidden" inline markers. Effectively invisible at
    /// normal zoom while keeping displayed-range == stored-range.
    public var hiddenMarkerFontSize: CGFloat
    /// Alpha applied to inline-code's secondary marker color.
    public var inlineCodeMarkerAlpha: CGFloat
    /// Alpha applied to non-focused find matches when in-document search
    /// highlights are visible. The focused match is drawn at full opacity.
    public var findMatchHighlightAlpha: CGFloat

    public init(
        hiddenMarkerFontSize: CGFloat = 0.1,
        inlineCodeMarkerAlpha: CGFloat = 0.5,
        findMatchHighlightAlpha: CGFloat = 0.65
    ) {
        self.hiddenMarkerFontSize = hiddenMarkerFontSize
        self.inlineCodeMarkerAlpha = inlineCodeMarkerAlpha
        self.findMatchHighlightAlpha = findMatchHighlightAlpha
    }

    public static let `default` = MarkerStyle()
}

// MARK: - Code blocks

/// Styling for fenced code blocks (```language ... ```).
public struct CodeBlockStyle: Sendable, Equatable {
    /// Code-block font size as a fraction of the document base font size.
    public var fontSizeScale: CGFloat
    /// Vertical paragraph spacing applied above and below the code block.
    public var paragraphSpacing: CGFloat
    /// Left/right indent (in points) so code blocks don't run into the gutter.
    public var horizontalIndent: CGFloat

    public init(
        fontSizeScale: CGFloat = 0.85,
        paragraphSpacing: CGFloat = 2.0,
        horizontalIndent: CGFloat = 12.0
    ) {
        self.fontSizeScale = fontSizeScale
        self.paragraphSpacing = paragraphSpacing
        self.horizontalIndent = horizontalIndent
    }

    public static let `default` = CodeBlockStyle()
}

// MARK: - Inline code

/// Styling for inline `` `code` `` spans.
public struct InlineCodeStyle: Sendable, Equatable {
    /// Inline-code reuses the code block font size scale by default.
    public var fontSizeScale: CGFloat

    public init(fontSizeScale: CGFloat = 0.85) {
        self.fontSizeScale = fontSizeScale
    }

    public static let `default` = InlineCodeStyle()
}

// MARK: - Lists

/// Behavior toggles and metrics for ordered / unordered list editing.
public struct ListStyle: Sendable, Equatable {
    /// Master switch for list-related editing helpers (auto-continue,
    /// auto-indent, marker conversion). When `false`, lists are still
    /// rendered, but typing-time conveniences are skipped.
    public var helpersEnabled: Bool
    /// Master switch for auto-closing pairs `()`, `{}`, `[]` while typing.
    public var autoClosePairsEnabled: Bool
    /// Indent (in points) that one nesting level adds to the list item.
    public var indentPerLevel: CGFloat
    /// Maximum nesting level reachable by pressing Tab inside a list.
    public var maximumNestingLevel: Int
    /// Extra line height added on top of the default to give list items room.
    public var extraLineHeight: CGFloat

    public init(
        helpersEnabled: Bool = true,
        autoClosePairsEnabled: Bool = true,
        indentPerLevel: CGFloat = 27.5,
        maximumNestingLevel: Int = 3,
        extraLineHeight: CGFloat = 2
    ) {
        self.helpersEnabled = helpersEnabled
        self.autoClosePairsEnabled = autoClosePairsEnabled
        self.indentPerLevel = indentPerLevel
        self.maximumNestingLevel = maximumNestingLevel
        self.extraLineHeight = extraLineHeight
    }

    public static let `default` = ListStyle()
}

// MARK: - Task checkboxes

/// SF Symbol names used to draw task-list checkboxes (`- [ ]` / `- [x]`).
///
/// Any SF Symbol available on the deployment target can be substituted, for
/// example `"circle"` / `"checkmark.circle.fill"`. A name that doesn't
/// resolve falls back to the corresponding default symbol at draw time, so a
/// typo degrades to the stock look instead of drawing nothing. Tint colors
/// stay theme-driven (`MarkdownEditorTheme/mutedText` unchecked,
/// `MarkdownEditorTheme/bodyText` checked).
public struct TaskCheckboxStyle: Sendable, Equatable {
    /// SF Symbol drawn for an unchecked task item (`[ ]`).
    public var uncheckedSymbolName: String
    /// SF Symbol drawn for a checked task item (`[x]`).
    public var checkedSymbolName: String

    public init(
        uncheckedSymbolName: String = "square",
        checkedSymbolName: String = "checkmark.square.fill"
    ) {
        self.uncheckedSymbolName = uncheckedSymbolName
        self.checkedSymbolName = checkedSymbolName
    }

    public static let `default` = TaskCheckboxStyle()
}

// MARK: - Thematic breaks

/// How each thematic-break marker draws.
///
/// CommonMark gives `---`, `***` and `___` one meaning and one rendering — a
/// horizontal rule. The marker character survives into this struct so an
/// embedder can give one of the three a different look without inventing
/// syntax: a novel-style star divider on `***`, say, while `---` stays a rule.
/// Every marker still parses as a thematic break and still exports as `<hr>`,
/// so a document written this way reads correctly in any other editor.
///
/// A nil mark (the default for all three) draws the full-width rule. A non-nil
/// mark is drawn CENTERED in the text container instead, in the body font, and
/// the source characters stay hidden the way they already are — put a literal
/// string here (`"* * *"`), not a symbol name. Pick one whose glyphs exist in
/// EVERY font you ship: a glyph the body font lacks does not draw as tofu, it
/// silently falls back to another typeface — `⁂` asked for in a serif lands as
/// Helvetica mid-page — and the engine cannot tell that from a deliberate
/// choice. An ASCII `*` is the safe end of that spectrum.
///
/// The mark is presentation only. The source text is untouched, the caret
/// still reveals the raw `***` when it enters the line, and copy, export and
/// find all see the original characters.
public struct ThematicBreakStyle: Sendable, Equatable {

    /// A centered mark and the size it draws at.
    ///
    /// `scale` is a multiple of the body font size, so a mark keeps its
    /// proportion when the reader changes the editor's font size. Above 1 the
    /// break's line grows to fit, rather than the mark overlapping the
    /// paragraphs around it.
    ///
    /// The mark is centered on its INK, not on its layout box. An asterisk is
    /// drawn high in its em — its optical center sits about a quarter of the
    /// font size above the lowercase center, and that gap grows with the size
    /// — so box-centering would let the mark drift toward the top of the line
    /// as it got bigger. Ink-centering holds it at the optical center of the
    /// break at any scale, in any font, with no per-font tuning.
    ///
    /// A bare string literal works wherever a `Mark` is expected:
    /// `config.thematicBreak.asteriskMark = "* * *"` is scale 1.
    public struct Mark: Sendable, Equatable, ExpressibleByStringLiteral {
        /// The literal text drawn, e.g. `"* * *"`.
        public var text: String
        /// Multiple of the body font size. 1 draws at body size.
        public var scale: CGFloat

        public init(_ text: String, scale: CGFloat = 1) {
            self.text = text
            self.scale = max(0.01, scale)
        }

        public init(stringLiteral value: String) {
            self.init(value)
        }
    }

    /// Centered mark drawn for a `---` break; nil draws the full-width rule.
    public var dashMark: Mark?
    /// Centered mark drawn for a `***` break; nil draws the full-width rule.
    public var asteriskMark: Mark?
    /// Centered mark drawn for a `___` break; nil draws the full-width rule.
    public var underscoreMark: Mark?

    public init(
        dashMark: Mark? = nil,
        asteriskMark: Mark? = nil,
        underscoreMark: Mark? = nil
    ) {
        self.dashMark = dashMark
        self.asteriskMark = asteriskMark
        self.underscoreMark = underscoreMark
    }

    public static let `default` = ThematicBreakStyle()
}

extension ThematicBreakStyle {
    /// The mark configured for a marker character, or nil to draw the rule.
    /// The parser has already proven the character is one of the three
    /// (`BlockParser.isThematicBreak`), so `default` is unreachable in practice
    /// and falls back to the rule rather than guessing.
    func mark(forMarker marker: unichar) -> Mark? {
        switch marker {
        case 0x2D: return dashMark        // -
        case 0x2A: return asteriskMark    // *
        case 0x5F: return underscoreMark  // _
        default: return nil
        }
    }
}

// MARK: - Headings

/// Per-level heading metrics. Defaults follow the historical Nodes ratios,
/// which are loosely based on browser default heading sizes.
public struct HeadingStyle: Sendable, Equatable {
    /// Font-size multiplier per heading level (1...6).
    public var fontMultipliers: [CGFloat]
    /// Top spacing in `em` units per heading level (1...6).
    public var topSpacingEm: [CGFloat]

    public init(
        fontMultipliers: [CGFloat] = [2.0, 1.5, 1.17, 1.0, 0.83, 0.67],
        topSpacingEm: [CGFloat] = [0.35, 0.30, 0.25, 0.20, 0.15, 0.10]
    ) {
        self.fontMultipliers = fontMultipliers
        self.topSpacingEm = topSpacingEm
    }

    public func fontMultiplier(for level: Int) -> CGFloat {
        let index = max(1, min(level, fontMultipliers.count)) - 1
        return fontMultipliers[index]
    }

    public func topSpacingEm(for level: Int) -> CGFloat {
        let index = max(1, min(level, topSpacingEm.count)) - 1
        return topSpacingEm[index]
    }

    public static let `default` = HeadingStyle()
}

// MARK: - Image embeds (![[...]])

/// Sizing and spacing rules for `![[Name]]` image embeds.
public struct ImageEmbedStyle: Sendable, Equatable {
    /// Minimum allowed display width (points) for an embedded image.
    public var minimumWidth: CGFloat
    /// Fallback maximum width if no usable text container width is available.
    public var fallbackMaxWidth: CGFloat
    /// Sanity bound — container widths above this are treated as invalid.
    public var unreasonableMaxWidth: CGFloat
    /// Vertical paragraph spacing above/below the image paragraph.
    public var paragraphSpacing: CGFloat
    /// Gap between the source line and the rendered image (visibleSource mode).
    public var imageGap: CGFloat
    /// A handle on the open image's bottom-right corner: dragging it writes the
    /// width into the text (`![[Photo|300]]`), dragging to the column's edge or
    /// double-clicking it takes the width out again. Nil (the default) draws none.
    /// With a handle, the widest image stops short of the column's edge by the
    /// grip's overhang, so the grip stays on the corner at full width.
    public var resizeHandle: ImageResizeHandleStyle?

    public init(
        minimumWidth: CGFloat = 50,
        fallbackMaxWidth: CGFloat = 650,
        unreasonableMaxWidth: CGFloat = 1_000_000,
        paragraphSpacing: CGFloat = 8,
        imageGap: CGFloat = 8,
        resizeHandle: ImageResizeHandleStyle? = nil
    ) {
        self.minimumWidth = minimumWidth
        self.fallbackMaxWidth = fallbackMaxWidth
        self.unreasonableMaxWidth = unreasonableMaxWidth
        self.paragraphSpacing = paragraphSpacing
        self.imageGap = imageGap
        self.resizeHandle = resizeHandle
    }

    public static let `default` = ImageEmbedStyle()

    /// The widest an embed draws: the column, less the grip's overhang. The text
    /// view clips at the column, so a full-width image cut its grip in half.
    func maxWidth(in container: NSTextContainer?) -> CGFloat {
        var width = fallbackMaxWidth
        if let container {
            let column = container.size.width - container.lineFragmentPadding * 2
            if column > 0 && column < unreasonableMaxWidth { width = column }
        }
        return width - (resizeHandle?.reach ?? 0)
    }
}

/// How an open image's resize handle draws: a line round the image in `color`
/// and a round grip on its bottom-right corner, `fill` inside a `color` ring,
/// filled with `color` while it is dragged.
public struct ImageResizeHandleStyle: Hashable, Sendable {
    public var color: NSColor
    public var fill: NSColor
    /// Diameter of the grip, in points.
    public var diameter: CGFloat
    /// Width of the line round the image and of the grip's ring.
    public var lineWidth: CGFloat
    /// Widths the drag snaps to, in points.
    public var step: CGFloat

    public init(
        color: NSColor,
        fill: NSColor = .white,
        diameter: CGFloat = 12,
        lineWidth: CGFloat = 1.5,
        step: CGFloat = 10
    ) {
        self.color = color
        self.fill = fill
        self.diameter = diameter
        self.lineWidth = lineWidth
        self.step = step
    }

    /// How far the grip reaches past the image's corner.
    var reach: CGFloat { diameter / 2 + lineWidth }
}

// MARK: - LaTeX

/// Vertical spacing for block-LaTeX `$$...$$` paragraphs.
public struct BlockLatexStyle: Sendable, Equatable {
    /// Top spacing for $$...$$ block paragraphs.
    public var paragraphSpacingBefore: CGFloat
    /// Bottom spacing for $$...$$ block paragraphs.
    public var paragraphSpacing: CGFloat
    /// Extra bottom padding added to single-letter formulas to avoid clipping.
    public var singleLetterPaddingBottom: CGFloat

    public init(
        paragraphSpacingBefore: CGFloat = 16,
        paragraphSpacing: CGFloat = 20,
        singleLetterPaddingBottom: CGFloat = 1.0
    ) {
        self.paragraphSpacingBefore = paragraphSpacingBefore
        self.paragraphSpacing = paragraphSpacing
        self.singleLetterPaddingBottom = singleLetterPaddingBottom
    }

    public static let `default` = BlockLatexStyle()
}

/// Reserved for future inline-LaTeX (`$...$`) tuning. Currently has no
/// effect; inline LaTeX inherits font size from the surrounding context.
public struct InlineLatexStyle: Sendable, Equatable {
    /// Reserved for future inline-LaTeX tuning — currently the engine inherits
    /// font size from the surrounding heading context.
    public var placeholder: Void

    public init() { self.placeholder = () }

    /// Two `InlineLatexStyle` values are always equal — the struct exists as
    /// a reservation point and carries no state. Written by hand because the
    /// synthesized conformance can't compare `Void`.
    public static func == (lhs: InlineLatexStyle, rhs: InlineLatexStyle) -> Bool { true }

    public static let `default` = InlineLatexStyle()
}

// MARK: - Blockquote

/// Extra line height added to blockquote lines.
///
/// By default blockquote lines use the font's natural line height with no
/// extra spacing. Set `extraLineHeight` to add breathing room, matching
/// the pattern used by `ListStyle.extraLineHeight` and
/// `ParagraphStyle.lineHeightExtraSpacing`.
public struct BlockquoteStyle: Sendable, Equatable {
    /// Extra height (points) added to the default line height for blockquote lines.
    public var extraLineHeight: CGFloat

    public init(extraLineHeight: CGFloat = 0) {
        self.extraLineHeight = extraLineHeight
    }

    public static let `default` = BlockquoteStyle()
}

// MARK: - Links

/// Foreground alpha values applied to link content in different states.
public struct LinkStyle: Sendable, Equatable {
    /// Foreground alpha for the visible label of an active markdown link.
    public var activeLinkAlpha: CGFloat
    /// Foreground alpha applied to "incomplete" link content (e.g. `[text]`
    /// without a target).
    public var incompleteLinkAlpha: CGFloat

    public init(activeLinkAlpha: CGFloat = 0.55, incompleteLinkAlpha: CGFloat = 0.7) {
        self.activeLinkAlpha = activeLinkAlpha
        self.incompleteLinkAlpha = incompleteLinkAlpha
    }

    public static let `default` = LinkStyle()
}

// MARK: - Paragraphs

/// Default paragraph spacing and line height applied to body text.
public struct ParagraphStyle: Sendable, Equatable {
    /// Extra paragraph spacing as a fraction of the document's default line height.
    public var spacingFactor: CGFloat
    /// Extra height (points) added to the default paragraph line height.
    public var lineHeightExtraSpacing: CGFloat

    public init(spacingFactor: CGFloat = 0.3, lineHeightExtraSpacing: CGFloat = 2) {
        self.spacingFactor = spacingFactor
        self.lineHeightExtraSpacing = lineHeightExtraSpacing
    }

    public static let `default` = ParagraphStyle()
}

// MARK: - Bottom overscroll

/// Controls the empty space below the last line so that typing at the bottom
/// of a long document remains comfortable instead of pinning to the viewport
/// bottom edge.
public struct OverscrollPolicy: Sendable, Equatable {
    /// Desired overscroll as a fraction of the visible viewport height.
    public var percent: CGFloat
    /// Hard upper bound for the overscroll in points.
    public var maxPoints: CGFloat
    /// Hard lower bound for the overscroll in points.
    public var minPoints: CGFloat
    /// Fraction of the viewport above which overscroll starts ramping up.
    public var activationStartFraction: CGFloat
    /// Fraction of the viewport over which overscroll fully ramps in.
    public var activationRangeFraction: CGFloat

    public init(
        percent: CGFloat = 0.5,
        maxPoints: CGFloat = 450,
        minPoints: CGFloat = 40,
        activationStartFraction: CGFloat = 0.15,
        activationRangeFraction: CGFloat = 0.85
    ) {
        self.percent = percent
        self.maxPoints = maxPoints
        self.minPoints = minPoints
        self.activationStartFraction = activationStartFraction
        self.activationRangeFraction = activationRangeFraction
    }

    public static let `default` = OverscrollPolicy()
}

// MARK: - Drag selection

/// Tuning for the auto-scroll boost that engages while the user drags a
/// selection past the visible viewport edges.
public struct DragSelectionPolicy: Sendable, Equatable {
    /// Movement threshold (points) before the auto-scroll boost engages.
    public var movementThreshold: CGFloat
    /// Distance from the window edge that triggers the boost.
    public var edgeTriggerDistance: CGFloat
    /// Pixels per tick scrolled while the boost is active.
    public var scrollStepPerTick: CGFloat
    /// Boost timer frequency (ticks per second).
    public var ticksPerSecond: Double

    public init(
        movementThreshold: CGFloat = 5.0,
        edgeTriggerDistance: CGFloat = 5.0,
        scrollStepPerTick: CGFloat = 12.0,
        ticksPerSecond: Double = 60.0
    ) {
        self.movementThreshold = movementThreshold
        self.edgeTriggerDistance = edgeTriggerDistance
        self.scrollStepPerTick = scrollStepPerTick
        self.ticksPerSecond = ticksPerSecond
    }

    public static let `default` = DragSelectionPolicy()
}

// MARK: - Safe-area insets

/// Reserves space on the scroll view for system overlays (e.g. a translucent toolbar to scroll underneath). Maps to `NSScrollView.contentInsets`; scroll bar follows the inset.
public struct SafeAreaInsets: Sendable, Equatable {
    public var top: CGFloat
    public var leading: CGFloat
    public var trailing: CGFloat
    public var bottom: CGFloat

    public init(
        top: CGFloat = 0,
        leading: CGFloat = 0,
        trailing: CGFloat = 0,
        bottom: CGFloat = 0
    ) {
        self.top = top
        self.leading = leading
        self.trailing = trailing
        self.bottom = bottom
    }

    public static let `default` = SafeAreaInsets()
}

// MARK: - Height behavior

extension MarkdownEditorConfiguration {
    /// How the editor resolves its own height.
    ///
    /// ## Usage
    ///
    /// ```swift
    /// // Inline editor inside a page scroll view:
    /// ScrollView {
    ///     NativeTextViewWrapper(
    ///         text: $text,
    ///         configuration: .init(heightBehavior: .fitsContent)
    ///     )
    /// }
    /// ```
    ///
    /// ## Behavior
    ///
    /// In `.fitsContent` mode:
    /// - The editor reports `headerHeight + text content height` to SwiftUI.
    /// - Typing grows/shrinks the block per keystroke; SwiftUI re-lays-out.
    /// - An empty document shows at least one body line of height.
    /// - Scroll-wheel events pass through to the enclosing scroll view.
    /// - Caret visibility propagates to the enclosing (page-level) scroll
    ///   view so editing at the bottom of a tall block keeps the caret
    ///   on-screen.
    /// - Async content changes (image/LaTeX finishing layout, font-size
    ///   change) re-report size via `invalidateIntrinsicContentSize`.
    /// - Switching between `.scrolls` and `.fitsContent` at runtime is
    ///   supported; the editor reconfigures immediately.
    ///
    /// ## Composition
    ///
    /// - **Reading column** (`readingWidth`): the centered fixed-width column
    ///   is preserved; height grows to the column's content height.
    /// - **Scroll-away header**: a static header's band is included in the
    ///   reported height. The collapse-on-scroll animation is driven by the
    ///   inner scroll offset, which is always zero in `.fitsContent`, so the
    ///   collapse never triggers. Combining a collapsing header with
    ///   `.fitsContent` is allowed but the collapse behavior is not meaningful.
    ///
    /// ## Trade-offs
    ///
    /// `.fitsContent` forces full-document layout so the total height is known.
    /// For small-to-medium documents this is fine; for very large documents it
    /// forgoes TextKit-2 viewport virtualization.
    public enum HeightBehavior: Sendable {
        /// The editor scrolls internally within the height SwiftUI gives it.
        /// This is the historical behavior and the default.
        case scrolls

        /// The editor grows to fit its content and reports that height back to
        /// SwiftUI, so an enclosing scroll view / page scrolls instead of a
        /// nested scroll view. Internal scrolling and bottom-overscroll slack
        /// are disabled in this mode.
        case fitsContent

        /// Whether the vertical scroller should be shown for this height
        /// behavior and scroller policy combination.
        ///
        /// In `.fitsContent` the editor never scrolls internally, so the
        /// vertical scroller is always hidden regardless of the policy.
        /// In `.scrolls` the policy's `hasVerticalScroller` is respected.
        public func wantsVerticalScroller(for scrollers: ScrollersPolicy) -> Bool {
            switch self {
            case .fitsContent: return false
            case .scrolls:     return scrollers.hasVerticalScroller
            }
        }
    }
}
