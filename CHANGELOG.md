# Changelog

All notable changes to swift-markdown-engine are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- `ImageEmbedStyle.resizeHandle` (`ImageResizeHandleStyle`) puts a grip on the open image's bottom-right corner and a line round the image. Dragging it writes the width into the text as `![[Name|300]]`, live, in steps of `step` points and as one undo step ("Resize Image"). At the column's edge the width comes out again (an image narrower than the column gets the column's width instead), and a double-click takes it out. Off by default. With a handle the widest image stops short of the column by the grip's overhang (`diameter / 2 + lineWidth`), so the grip stays on the corner at full width: the text view clips at the column.

### Changed
- An image embed's size shows in its display form: `![[Name|<id>|300]]` displays as `![[Name|300]]`, only the id hidden, as a link's is. The size used to be hidden with the id, so the width an image was drawn at could neither be seen nor edited in the text. Storage still writes the id right after the name.

### Fixed
- A size typed into an image embed stays when the caret leaves it. The name sync took `Photo|300` for a drifted name and wrote `Photo` back; it now corrects only the name, up to the first `|`. An embed stored as `![[Name|300|<id>]]` (where a typed size used to land) finds its target again and is written back as `![[Name|<id>|300]]`.
- The `![[` picker opens only while the caret is in the name, not while a size is typed after it.
- Over a fenced code block the pointer is the system I-beam again. With `cursorFollowsSpanInk` on, any run with a background and an ink of its own got the recolored I-beam, and every syntax-colored code token has both (the highlighter's background, the token's color), so the I-beam was redrawn in token colors and looked see-through. Only an extension's own content gets it now, recognised by the exact ink and block its `contentAttributes` paint. That also brings it to a block painted with `.markdownBlockBackground` (an inverted `==highlight==`), which the old test did not see, so the system I-beam disappeared into the block there.
- A click just beside a closed link's words puts the caret outside the link, as a click on its outer edge does: after `)` or `]]` on the right, before `[` or `[[` on the left. The link's syntax stays in the text, drawn near zero width beside its words, and a click there used to park the caret somewhere inside it (in the URL, say) with no link click reported, so the link opened with the caret in its URL. A link that is already open keeps the caret where the click put it.
- An editor taken off screen is freed, with its text and its layout (#227). NotificationCenter kept every editor ever shown alive: the two observers that follow the viewport's size and scroll were never removed, and they held the scroll view, the text view and the coordinator. Finder's Quick Look preview builds an editor for every Markdown file it shows, in a process it keeps running, so the memory piled up file after file (7.5 GB reported). A parked editor (`parkingKey`) keeps its observers until it is let go.
- Rendered tables no longer pile up in memory (#227). A table's image keeps its bitmap once it has been drawn, about 8 MB for a table that fills a 700 pt column, and the cache of those images was bounded only by count (2048), so a process that outlives its editors, as Quick Look's does, kept every table it had shown. The cache now holds at most 64 MB of them. A wide table also gets its image only once it comes within a screen of the viewport: its scrolling view used to turn every wide table in the document into a bitmap at mount, on screen or not.
- `MarkdownEngineLatex` holds SwiftMath at 1.7.x. SwiftMath 1.8.0 (2 December) breaks a formula into lines at its label's current width, and the bridge typesets before it gives the label a size, so a package resolved fresh got 1.8.0 and an inline formula came out at the size of the block one (seen on macOS 15). Moving to 1.8 is a change of its own.

## [0.16.0] - 2026-11-15

### Added
- `NativeTextViewWrapper(parkingKey:)` keeps the editor when the embedder removes it from the hierarchy (routing to another screen) and hands the same text view, undo stacks and scroll position to the next editor created with that key, whatever document it opens. AppKit's undo actions belong to the text view instance, so this is what keeps ⌘Z across a route away and back. One editor per key; the text and link bindings are reconnected to the new view. Off by default.
- `NativeTextViewWrapper.fileDrop` (`EditorFileDrop`) takes files dragged onto the text. Per drop the embedder decides: insert Markdown where the files land (AppKit's insertion point shows while dragging, and the text lands on lines of its own as one undo step), hand the files off to itself, or refuse. Over an image, a formula or a table the drop goes above or below all of it, by the half the pointer is in, so its source is never cut, however many lines it spans. A file still to be written (a promise from Photos, Mail or a browser, or a browser's bare image data, named after its address) is written to a temporary folder on drop and goes the same way. Over the margins beside the column and over the header band the drag goes to the text too; the header's own views never take it (an editing title's field editor typed a dropped file's path into it). Links go in as `[[Name]]` with their id beside the text (in raw source mode as stored, id and all). Without it the text view keeps AppKit's own drag handling.

### Changed
- The extension and directive seams' syntax types (`InlineSyntax`, `BlockSyntax`, `DirectiveSyntax` and its values) and `MarkdownToken`'s attribute keys are in their own files, apart from styling (#208). No API or behaviour change.

### Fixed
- An image pasted with ⌘V goes in as `![[Name]]` with its id beside the text, like a link inserted any other way; with its source showing, the `|<id>` used to show.
- Copied links keep their ids: a copy carries the text as stored (`[[Name|id]]`) in the private flavor, and our paste puts it back in its display form with the id on `.wikiLinkID`. Copied links used to come back name-only (`[[Name]]`) and broke on the next rename. Other apps still get the text as shown.
- A space typed at the right edge of a wrapped line shows where the next character will go: the caret is drawn at the start of the next line, or of the new line below a paragraph's last line, and ↑ ↓ ⌘← ⌘→ start from there. TextKit clamped it to the margin, where the clipped text view cut it off, so the space looked like it did nothing.
- Switching to a document with the same text as the open one (two empty notes) completes. The editor kept the old `documentId` for the rest of its life: a scrolling header snapped instead of animating on every height change, and undo filed the new document's edits under the old one.
- VoiceOver no longer scrolls the text about 75 pt each time its cursor lands on it. The text view now reports only its visible part as its accessibility frame; an element taller than the viewport was scrolled until its top sat near the scroll area's top, past the header band.
- While dragging onto the text, the insertion point follows the pointer. AppKit draws it with the caret's own indicator, which the caret workarounds placed by the selection: with the caret on an empty last line, it stayed on that line.
- An image whose source is showing stays on screen while scrolling when it ends the document. TextKit drops the paragraph spacing after the last paragraph, where the image is drawn, so its fragment's frame covered the source line alone and the image vanished with the line.
- Selected text on an opaque `.markdownBlockBackground` fill keeps its own colour. AppKit turns selected glyphs white in Dark Mode, but the fill is painted over the selection highlight, so black ink on a white block (an inverted `==highlight==`) went white on white. A translucent fill lets the highlight through and keeps AppKit's colour.
- A Writing Tools result taken from its panel (Summary, Key Points, List, Table: Replace) reaches the binding as soon as it lands. The editor held it for the end of the session, which AppKit does not report while the panel's session lingers: the text showed but was never saved, and switching documents dropped it along with anything typed after it.
- A Key Points or List result from the Writing Tools panel arrives as Markdown list items (`- `, or `1. ` for a numbered list, a tab per level). Writing Tools hand lists over as `NSParagraphStyle.textLists`, which hold no characters, and the styler replaced the paragraph style, so the bullets vanished and the note had no list. The conversion is its own undo step.
- After a Writing Tools panel result, Return continues lists again and the cursor reveals syntax again. AppKit keeps the panel's session open, and the editor treated every keystroke as a Writing Tools edit until the next document switch.
- ⌘Z works again after switching a tab to another file and back. Undo stacks were pruned with `retainedScrollDocumentIds`, the embedder's open documents, and a file whose tab switches away is no longer among them. They are now kept for the ten most recently shown documents, whatever the tabs hold.
- ⌘Z survives a document switch whose text arrives one update after its `documentId` (Nodes loads the file after the switch). Since a switch completes on its first update, the rewritten-while-away check compared the document's snapshot with the outgoing document's text and cleared its undo stack on every switch back. The check now waits for the document's own text.
- A parked editor (`parkingKey`) takes the keyboard back when it returns, if it had it when it was removed and no other text is being typed into by then (a SwiftUI screen that took focus leaves it on the hosting view when it goes, so "the window holds it" is not the test). Removal hands the keyboard to the window, so ⌘Z right after the way back went to the window's own undo manager and did nothing until a click into the text.
- A document comes back where the reader was when the document shown before it is shorter. A switch whose text arrives one update after its `documentId` (Nodes) ran the scroll restore on the first update, against the outgoing document's text: clamped to that document's height, it then counted as tried and nothing was armed when the document itself arrived. That update no longer counts as the document's chance; a restore kept this way is dropped after a second, so it cannot fire later.
- The selection comes back with its document. Replacing the text leaves the caret at the end, so after a switch away and back (or a removal with `parkingKey`) the next keystroke landed at the end of the document and scrolled there. The selection is now kept when a document is left and put back when the same text is shown again; a document rewritten meanwhile gets none. It is set inside the rebuild, so no link preview opens and nothing snaps back.
- Coming back from a removal (`parkingKey`) onto the document that was parked puts the reader back where they were. A parked editor's return is not a switch, so the scroll restore was never armed and the remount's empty first update left the view at the top.
- ⌘Z survives coming back from a removal (`parkingKey`) straight onto a document left earlier. The remounted editor's first update carries that document's id with the embedder's still-empty buffer, and the switch's rewritten-while-away check took the empty buffer for a rewrite and cleared the stack. The switch no longer judges staleness at all; the check below, at the moment the stack is used, is the only one.
- ⌘Z never replays a stack over text replaced from outside since it was recorded (a reload from the binding, a file rewritten while switched away or parked). The text it was recorded on is kept at the replacement and checked before the stack is used again: ⌘Z, ⇧⌘Z or the next edit. A mismatch clears the stack instead of corrupting the text.

## [0.15.0] - 2026-10-22

### Added
- `NativeTextViewWrapper.isFocused` provides optional two-way first-responder
  coordination for embedders without changing AppKit-owned focus by default.
- `CodeBlockButton(onHover:)` reports the pointer over the copy button, so an
  embedder can route it into `isCursorExcluded` and show the arrow there
  instead of the text view's I-beam.
- `HighlightJSBridge` lexes the code highlight.js leaves unscoped — in
  Python every name, call and operator — the way CodeMirror's modes do:
  `identifier`, `title.function.invoke`, `property`, `operator` and
  `punctuation`, in 23 code languages with no per-language rules. Markup,
  data and shells are left alone, and lexing runs after detection, so
  `highlightAuto` picks the same language as before. Themes colour the new
  scopes like any other (the GitHub themes leave names and punctuation at
  the foreground colour).

### Changed
- **Breaking:** `MarkdownEngineCodeBlocks` no longer depends on
  HighlighterSwift. `HighlighterSwiftBridge` is replaced by
  `HighlightJSBridge`, which runs the same highlight.js 11.11.1 build
  (bundled, all 192 languages) and colours its token tree from a
  `CodeHighlightTheme` — a Swift colour per highlight.js scope — instead
  of a CSS theme. HighlighterSwift's CSS parser dropped compound
  selectors, so a nested scope took its parent's colour: function names
  (`title.function`) coloured as `title`, `self`/`this`
  (`variable.language`) as `variable`. Theme names become
  `CodeHighlightTheme` values, and the default is now
  `.githubLight`/`.githubDark` (was atom-one).
- A fenced block's language is the info string's first word
  (```` ```python title="x.py" ````), and a half-typed or mislabelled
  block still highlights (highlight.js's `ignoreIllegals`).
- Writing Tools use the inline experience again (`writingToolsBehavior =
  .complete`, was `.limited`): a rewrite or proofread morphs in place instead of
  landing in the popover. Code, formulas, links, embeds and tables are excluded
  from rewrites and proofreading. On macOS 27 four AppKit bugs in that experience are
  worked around in `NativeTextView`, so the rewritten paragraphs no longer go
  missing and nothing below the edit (text, lists, quotes, code blocks, rules,
  tables) shows twice while it slides into place, and stepping through a
  proofread to a suggestion that was off screen puts its explanation under the
  word instead of beside the text view. Stepping through a proofread no longer
  crashes ("suggestion … already been invalidated by previous edits") or moves
  suggestions onto other characters: UIFoundation's edit tracker miscounts when
  a suggestion is re-applied, in a plain NSTextView too, and the engine replaces
  that one step (`WritingToolsEditTrackerFix`). Switching documents while
  Writing Tools are streaming waits for them to settle instead of crashing
  AppKit, and drops the session's result instead of writing it into the next
  document. Known: on 15.1–26 the text below a mid-document rewrite still dims
  for the animation, because AppKit's older path wants the text view directly
  inside the clip view.
- The text view always sits at its container's origin (#205): the header band
  and the reading column's offset are the container's bounds origin, so on
  macOS 27 a grammar suggestion no longer jumps up and to the left when the
  layout changes during its animation. Embedders that read
  `textView.frame.origin` for its on-screen position should convert with
  `convert(_:to:)` instead.

### Fixed
- Switching documents drops AppKit's blue autocorrection underline; it stood over the incoming document, and its range moved into the new text.
- A configured bottom safe-area inset (`safeAreaInsets.bottom`) survives `recalcOverscroll`; it was reset to 0 on every pass, so the gap left for a control above the editor went missing.
- Smart paste keeps tables, lists and headings that arrive wrapped in elements the converter doesn't know (Gemini's `<response-element>`/`<table-block>` web components, `<section>`, a Google Docs `<b>` wrapper); they used to collapse into one line of text.
- Writing Tools on macOS 27: switching documents while a proofread's suggestions show, or pressing ⌘Z during a rewrite, no longer crashes when the session ends. AppKit's own end replayed the session's ranges over the next document or the undone text; the engine now ends the session at the switch and at the undo. Until then the next document also took no updates.
- After a proofread the next keystroke reports its `onTextMutation` again.

## [0.14.0] - 2026-10-04

### Added
- `SpellCheckingPolicy.automaticQuoteSubstitution` (default `true`, unchanged behavior) lets embedders editing raw Markdown/LaTeX source keep straight `'` and `"`; smart quotes were forced on at creation and re-enabled on every caret move out of a code/LaTeX/link span. The Smart Quotes menu toggle is now captured like the spelling toggles.
- **Directive glyph presentation**: a self-contained call (`@marker`,
  `@glyph(star.fill)`) collapses its source behind an SF Symbol, replacement
  text, or an image supplied by the directive's `presentation`, and reveals the
  real characters again under the caret. The source is never removed from the
  storage — it collapses to zero width the same way inline LaTeX does — so
  selection, find, copy, and undo still see it. `Demo/` gains `@icon`, `@flag`,
  `@emoji`, and `@pagebreak` as embedder-side directives — anything carrying
  curated data or document policy is an app concern, not an engine primitive.
- **Directive autocomplete** for both directive names and argument values,
  riding the existing inline-preview seam (`onDirectiveCompletion`,
  `pendingDirectiveCompletion`); the engine detects the trigger, ranks the
  candidates from the registry and from the directive's own
  `valueCompletions`, routes ↑/↓/↵/Esc, and ships no picker UI. The default
  `valueCompletions` already answers anything the declared schema can — closed
  keyword sets and booleans — so a directive implements it only when its domain
  is dynamic or too large to declare.

### Fixed
- Nested lists keep their levels both ways: copied out as nested HTML/RTF
  instead of one flat list, and read back from WebKit's sibling-sublist shape
  (Mail, Notes) instead of dropping its items. Task boxes render with the list
  helpers turned off.
- A trackpad held against the top or bottom of the editor no longer flickers.
  AppKit applies a scroll on the next display refresh, after `scrollWheel(with:)`
  has returned, so the clamp there only ever corrected the PREVIOUS event — with
  the rubber band allowed, every refresh committed a fresh overshoot (12–24pt)
  and every event pulled it back. `ClampedScrollView` now disables vertical
  elasticity; the document view is already sized to the real content height, so
  AppKit stops exactly at the edge and the clamp is a backstop again.
- A programmatic content swap — a document switch, or the SwiftUI `text` binding
  changing from outside the editor — left the code-block selection pass reading
  the PREVIOUS document's ranges: only the typing and caret paths refreshed that
  cache, never the rebuild. The length guard from #151 stops the resulting
  `NSRangeException`, but only for ranges that no longer fit; an incoming
  document that is LONGER keeps them in bounds, so a copy button was reported
  over ordinary prose, carrying a slice of that prose as its code. The rebuild
  now hands its own parse to the cache.

### Changed
- Raw source mode reports no code blocks. It draws no overlays either way, but
  the token cache used to survive the switch into it, so an embedder arriving
  from styled mode kept its copy buttons while one opening straight into raw
  mode never had them. Now neither does.

## [0.13.0] - 2026-09-20

### Added
- `rendersTablesDuringLiveResize` lets embedders defer table reflow until resize ends while preserving synchronous final-width updates.
- **Directive seam (parsing)**: opt-in named inline commands with typed
  arguments, for constructs that need a name and parameters rather than
  delimiters. A `MarkdownDirective` declares a name, a form — self-contained
  (`@pagebreak`) or container (`@font(size: 18){text}`) — and a parameter
  schema; register instances via `MarkdownEditorConfiguration.directives`.
  Directives never emit ranges and project into the AST as extension-shaped
  nodes under a reserved `directive.` id namespace, so marker shrink, caret
  reveal, token projection, incremental restyle, and rich copy apply unchanged.
  The directive registry folds into the existing grammar fingerprint, so a
  directive-free registry is byte-identical to before. The marker defaults to
  `@` and is configurable per registry and per directive; unregistered names
  stay literal text. Styling and autocomplete follow separately. A directive whose body
  contains a span claimed by an earlier pass — a code span or a backslash
  escape — stays literal as a whole; constructs claimed in the same pass or
  later (`$…$`, links, emphasis, nesting) compose normally.
- **Directive styling**: a container directive's `style` composes over the font
  inherited at that point in the tree, so `@font(size: 18){**bold**}` is bold
  AND 18pt rather than one overwriting the other. `FontDirective` and
  `ColorDirective` ship as opt-in reference directives, off by default like the
  bundled extensions. `MarkdownHTMLRenderer.html(from:extensions:directives:)`
  takes the registered set so rich copy matches what is on screen.
- `NativeTextViewWrapper.onTextMutation` reports exact, completed native edits
  for embedders that maintain their own source authority or mirror edits into
  another presentation.
- `MarkdownEditorConfiguration.thematicBreak` (`ThematicBreakStyle`) gives each
  thematic-break marker its own look. CommonMark treats `---`, `***` and `___`
  as one construct with one rendering, so an embedder who wanted a novel-style
  star divider on `***` had no way to ask for one without inventing syntax.
  Setting `asteriskMark` draws that string centred in the text container in
  place of the full-width rule; `dashMark` and `underscoreMark` do the same for
  their markers. All three default to nil, so every existing embedder keeps the
  rule it already has. Presentation only — the source text is untouched, the
  caret still reveals the raw `***`, the construct still exports as `<hr>`, and
  a document written this way reads correctly in any other editor. The mark is
  a literal string rather than a symbol name, so pick one whose glyphs exist in
  every font you ship: a glyph the body font lacks does not draw as tofu, it
  silently falls back to another typeface (`⁂` asked for in a serif renders as
  Helvetica), and the engine cannot tell that from a deliberate choice. A mark carries a `scale` (a multiple of the
  body font size, 1 by default), and above 1 the break's line grows to fit
  rather than the mark overlapping its neighbours. Marks are centred on their
  INK rather than their layout box, because a glyph like `*` is drawn high in
  its em — its optical centre sits about a quarter of the font size above the
  lowercase centre, and that gap grows with the size, so box-centring would let
  a larger mark climb toward the top of its line.

### Changed
- The span-density regression tests assert on counted work instead of elapsed
  time, so they run on CI again. `InlineParser.parse` can report an
  `InlineParseCost` — claimed-range probes and containment tests — which is a
  pure function of the input and therefore reads the same on a laptop and on a
  contended runner. Linear measures 6.0x for 6x the spans; the pre-rewrite
  pairwise containment measures 33.9x. The wall-clock assertions stay for
  absolute numbers, still opt-in via `MDE_PERF=1`.
- An ordered list's painted number no longer reverts to the source digit under
  the caret or a selection. The number is positional, so in a run written
  `1./1./1.` a click inside a marker — or a select-all — flipped every number
  below an insertion back to whatever the file happens to say. The source marker
  is hidden by size now, like every other marker the engine hides: a selection
  repaints selected glyphs opaque, so a colour-hidden marker came back under the
  highlight and collided with the number drawn over it. The marker's
  caret-crossing restyle signal went with the reveal.

### Fixed
- Block LaTeX formulas now use display typesetting, so large-operator limits
  and fractions render correctly.
- Rendered tables now follow every live editor-width change, including
  fractional widths, and settle at the final width when window resizing ends.

### Performance
- Scoped restyles inside a contiguous list parse and style only intersecting
  items instead of rebuilding the whole list block. Marker, indentation,
  line-break, programmatic, and undo/redo edits still widen ordered-list runs
  when downstream display numbers can change.

### Fixed
- A live swap of `MarkdownEditorConfiguration` now reaches the styler. Only a
  handful of fields (`heightBehavior`, `rawSourceMode`, `lists`, and the
  fingerprint-gated `services` / `extensions` / `directives`) used to sync in
  `updateNSView`; everything else — `theme`, `paragraph`, `link`, `markers`,
  `codeBlock`, `inlineCode`, `taskCheckbox`, `blockquote`, `headings`,
  `imageEmbed`, `blockLatex`, `inlineLatex`, `thematicBreak`,
  `cursorFollowsSpanInk` — was captured once in `makeCoordinator` and never
  refreshed, so an embedder flipping between two configurations (a light/dark
  palette toggle, a heading-metric change, a link-ink update) kept whatever
  those fields were at first mount. `updateNSView` now compares the pure-style
  fields via an internal `styleSignature`, copies them across when they
  differ, and forces a rebuild so the new palette / metrics reach text
  storage. The fingerprint-gated paths above stay as they were — services and
  grammar changes still restyle through their own branches, and a
  configuration whose style fields are unchanged pays only a struct compare.
  Value-typed configuration sub-structs (`MarkdownEditorTheme`, `MarkerStyle`,
  `HeadingStyle`, `LinkStyle`, `ParagraphStyle`, and the rest) now conform to
  `Equatable` so the compare is a synthesized member-by-member check rather
  than a bespoke traversal.

## [0.12.0] - 2026-08-10

### Added
- `onPersistScrollOffset` / `restoreScrollOffset` on `NativeTextViewWrapper` —
  scroll memory an embedder can keep somewhere that outlives the editor. The
  engine's own per-document offsets live on the coordinator, so an embedder that
  routes to a different screen and back lost them: nothing recorded the offset on
  the way out (there was no `dismantleNSView` at all), and the restore was gated
  on a document switch, which a remount is not — `makeCoordinator` seeds
  `documentId`, so the first update pass never looks like one. Teardown now hands
  the offset over, and the restore is latched instead of gated, retrying for a
  bounded few passes because the first pass after a remount still carries the
  embedder's empty buffer. Both closures are asked at call time, so the
  embedder's own retention rules can see changes made on the way out. Passing
  neither leaves behavior unchanged.

- `NSAttributedString.Key.markdownBlockBackground` — a background painted
  across the whole line box by `MarkdownTextLayoutFragment` instead of the
  glyph box AppKit's `.backgroundColor` covers. Embedder extensions can use it
  wherever a fill should read as a block.

### Changed
- **Inline parse cost is linear in the spans per region, not quadratic.** Every
  pass after the first consulted the claimed ranges by scanning the whole array
  — once per character in `scanEscapes` and `collectDelimiterRuns`, once per
  candidate in `scanLinkFamily` — and `buildTree` decided containment by testing
  each span against every other. The passes walk the string left to right and
  claimed ranges never partially overlap, so a cursor over the sorted ranges answers both
  questions in amortised constant time, and sorting spans by start ascending /
  length descending turns containment into a single ordered walk. A paragraph of
  240 code spans parses in 0.5ms rather than 33ms; 6x the spans now costs 6x the
  parse instead of ~30x. Affects every claimed-span construct — code, escapes,
  links, images, wiki links, inline LaTeX, emphasis, and extension spans. No
  parse result changes.
- `==highlight==` fills the line box. AppKit paints `.backgroundColor` over
  ascent + descent only, so the marker fell short of the line height by the
  leading plus `paragraph.lineHeightExtraSpacing`, and a highlight that wrapped
  came out as a stack of bands. `HighlightExtension` returns
  `.markdownBlockBackground` now, so the block is continuous at any font size.
  Table cells rasterize their own text and keep the glyph-box fill.

### Fixed
- Bare URLs and emails survive rich copy as real links. The editor styler
  linkifies them with `NSDataDetector`, but the HTML renderer emitted them as
  plain text, so the pasteboard's HTML/RTF/web-archive flavors carried no anchor
  at all, and whether a copied URL arrived clickable was left to the receiving
  app — Apple Mail runs its own detection and linkifies anyway, a consumer that
  takes the rich flavor verbatim pastes dead text. `MarkdownHTMLRenderer` now
  wraps detector matches in `<a href>` (emails as `mailto:`) using the same
  system detector as the styler; the RTF and web-archive flavors are derived
  from that HTML, so all three inherit the link. Explicit `[title](url)` links
  were already correct; a URL-shaped run inside a link's own title stays plain
  so anchors never nest, and code spans remain excluded, matching the styler.
  Table cells are unaffected: they render no inline markup on the copy path.
- Markdown link labels may hold inline code and escaped punctuation —
  ``[`App`](/tmp/App.swift:56)`` stayed literal. Code spans and escapes are
  claimed before links so they stay opaque, and the link pass rejected every
  candidate overlapping a claimed span, including one lying entirely inside the
  label. Spans contained in the label are permitted now, links act as
  containers when the tree is built, and partial overlaps or spans crossing the
  label boundary are still rejected.
- Initially narrow tables reflow when the editor width shrinks instead of
  retaining stale image geometry until an unrelated full restyle.

## [0.11.0] - 2026-07-31

### Added
- **Ordered lists render their position.** An item's number is computed from its
  place in the run and painted over the source digits, so typing, deleting,
  merging and pasting renumber live. The `.md` file is never rewritten — the
  source stays valid CommonMark whatever it says. The whole source marker is
  hidden as one unit and the slot is kerned to the display width, so the dot
  travels with the digits at any digit count; the raw digits are revealed while
  they are edited.
- `MarkdownEditorConfiguration.cursorFollowsSpanInk` (opt-in, off by default):
  the caret and the I-beam take the ink of the extension span they sit in. It
  matters for an extension that INVERTS its content — dark ink on a light block
  — where both cursors are otherwise drawn in the block's own color and
  disappear inside it. `InvertedIBeamCursor` recolors the live `NSCursor.iBeam`
  image, which keeps the system shape and the user's pointer size.

### Fixed
- Find-in-document no longer erases other backgrounds. Clearing its highlights
  removed `.backgroundColor` across the whole document, which blanked extension
  spans, code fences and table cells until some unrelated restyle repainted
  them. Find now marks its own backgrounds and restyles only the paragraphs it
  touched.

### Performance
- **Large notes open ~14× faster.** Measured on a 346k-char / 5,241-block note
  (Release): first open 19.5 s → 1.35 s, warm open 1.1 s → 590 ms, switching
  away 440 ms → 115 ms. Styling is built on a detached string and transferred
  with one `setAttributedString` — per-key `addAttribute` on live TextKit-2
  storage left weak tombstones in Foundation's attribute-intern table, which
  turned quadratic. The restyle apply uses a paragraph overlap index above 32
  paragraphs, the redundant second full-document parse and the re-entrant
  full-document layout during rebuild are gone, and the SwiftMath render cache
  persists to disk (717 ms → 35 ms on relaunch, byte-identical geometry).
- **Editing long ordered lists.** One Return in an 800-item loose list:
  944 ms → 67 ms (was quadratic in list length). Typing in a 1,600-item ordered
  list: 89 ms → 41 ms per key. Resolving the caret ink across 1,600 spans:
  0.134 ms → 0.002 ms per keystroke.

### Known limitations
- A list item's continuation line is a paragraph and ends the run, so a
  multi-line item switches numbering off below it.
- A loose list keeps stale numbers after a pure digit edit (a digit edit is not
  classified as structural).
- Ordered task items (`1. [ ] x`) consume a number but render none.

## [0.10.1] - 2026-07-22

### Added
- Custom SF Symbols for task checkboxes: `MarkdownEditorConfiguration` accepts
  custom unchecked and checked symbols for `- [ ]` / `- [x]` task-list items
  (opt-in; the defaults are unchanged).

### Fixed
- List markers no longer disappear while a selection covers them, and selecting
  a list item now reveals its raw marker syntax like other inline constructs.
- An unclosed ``` fence no longer swallows the rest of the document: typing an
  opening fence above existing content left every block below it (tables,
  block LaTeX, thematic breaks, links) unrendered until the closing fence was
  typed. A fence now forms a code block only once its closing fence exists.

## [0.10.0] - 2026-07-15

### Added
- **Extension seam**: opt-in constructs beyond pure markdown. A
  `MarkdownExtension` contributes an inline form (`==highlight==`), a fenced
  block form (`::: … :::`), or both — plus content attributes and an HTML
  wrapper for the clean-copy path; register instances via
  `MarkdownEditorConfiguration.extensions`. Extensions never emit ranges — the
  parser derives all geometry, so a misbehaving extension can at worst restyle
  its own construct. Marker/fence hiding, caret reveal, incremental restyle,
  table cells, and rich copy are handled generically. Registered extensions can
  change at runtime; all parse caches key on the registry.
- `HighlightExtension` (`==text==`) and `StrikethroughExtension` (`~~text~~`),
  the former built-ins repackaged as extensions, and `ContainerExtension`
  (`::: … :::`), the first fenced block extension.

### Changed
- **Breaking**: `==highlight==` and `~~strikethrough~~` are no longer part of
  the core grammar. Unregistered, the syntax stays literal text. To keep the
  previous behavior:
  `configuration.extensions = [HighlightExtension(), StrikethroughExtension()]`.
  The formatting actions (context menu, `applyHighlightRequest` /
  `applyStrikethroughRequest`) still insert/remove the markers either way;
  construct detection (toggle-off, selection state) requires the extension.

### Fixed
- A pre-existing incremental-parse gap surfaced by the seam review:
  backspace-joining two paragraphs could leave transiently wrong styling
  (extra spacing or a stray emphasis/code span across the join) until the next
  edit re-parsed the region.

## [0.9.0] - 2026-07-13

### Added
- `MarkdownEditorConfiguration.rawSourceMode`: present the document as raw
  Markdown source — no syntax hiding, no markdown styling, and no wiki-link
  display transform (`[[Name|UUID]]` shows verbatim). The editor keeps base
  font/paragraph styling and stays fully editable; smart Markdown input
  handling (list continuation, `$$`/`![[` auto-wrap, ⇧⇥ outdent) is disabled
  while raw. Runtime switching is supported and rebuilds the document
  immediately; the current document's undo stack is dropped on a switch
  because undo actions recorded against the other mode's display text would
  replay at stale ranges. Default `false` — existing embedders are unaffected.
- Find & replace: two optional bus notifications, `replaceCurrent` (replace the
  focused match and advance) and `replaceAll` (replace every match in one undo
  step, back-to-front so ranges stay valid). Both edit the engine's displayed
  text with proper `shouldChangeText`/`didChangeText` undo registration and
  report the remaining count via `findResults`. Purely additive — embedders that
  don't set the bus names are unaffected.
- Clean clipboard: ⌘C copies the selection as rich text (RTF + `com.apple.webarchive`)
  built from the AST rather than the raw storage form, and paste converts HTML to
  Markdown. Wiki-link `[[Name|UUID]]` side-channels no longer leak into copied text.

### Fixed
- Find/jump scroll now works without a reading column. The TextKit 2
  fragment-enumeration scroll path (with `.ensuresLayout`) runs universally
  instead of only when `readingWidth` was set; the unreliable
  `NSTextView.scrollRangeToVisible` (which routes through the absent TextKit 1
  layout manager for off-screen content) is now only the last-resort fallback.
- Inline syntax markers (`**`, `*`, `~~`, `==`) now use `mutedText` foreground
  color while the caret is inside the corresponding span, matching the existing
  behavior of inline code backticks and link/wiki-link brackets. This makes
  highlight `==` markers visually distinct from body text in edit state.
- Web links `[text](url)` now share the wiki-link "edit zone": clicking the outer
  ~30% of the link's first/last visible character places the caret just outside the
  markers (before `[` / after `)`) and reveals the source for editing instead of
  navigating, matching `[[…]]` behavior. Previously the edit zone only resolved
  `.wikiLink` tokens, so a web link dropped the caret between its brackets and did
  not reveal. Middle-of-link clicks still navigate; read-only links stay navigable.
- Auto-linking (`NSDataDetector`) no longer linkifies a URL that sits inside a
  markdown or wiki link's own range. A link's `(url)` previously got its own
  competing `.link` attribute on top of the link — making the raw URL independently
  navigable and offsetting the click edit zone. Bare URLs outside links still
  autolink; URLs inside code were already excluded.
- Wiki links: UUID-robust labels/embeds and keyboard navigation in the inline
  autocomplete list.

### Contributors
- Find/jump scroll fix and find & replace by @ChristineTham
- Inline syntax-marker color fix by @sospartan
- rawSourceMode, clean clipboard, web-link edit zone, and wiki-link robustness by @luca-chen198

## [0.8.0] - 2026-06-28

### Added
- `MarkdownEditorBus.findQuery` / `findResults`: query-based in-document find. The host posts a
  search string (+ current index) and the engine matches against its OWN displayed text,
  highlighting in display coordinates and posting the match count back. This is correct where the
  displayed text differs from the source — e.g. node links rendered shorter than `[[Name|UUID]]`,
  LaTeX, or images — which the legacy `findScrollToRange` (host-computed source-coordinate ranges)
  highlighted at the wrong offset. Opt-in; `findScrollToRange` is unchanged for existing embedders.
- `NativeTextView.isCursorExcluded: ((CGPoint) -> Bool)?` — embedder-supplied
  predicate that suppresses the edit-mode I-beam cursor when the mouse is inside
  a defined exclusion zone (e.g. a formatting toolbar). When the closure returns
  `true`, `mouseMoved:` skips calling `super.mouseMoved` to avoid NSTextView's
  built-in I-beam cursor, setting the arrow cursor instead. Exposed through
  `NativeTextViewWrapper.isCursorExcluded`.
- `NativeTextViewWrapper.onBuildContextMenu: ((NSMenu, NSRange) -> NSMenu)?` —
  embedder hook to build the editor's right-click menu. The engine hands over the
  default `NSMenu` + the current selection; the embedder returns the menu to show
  (driving the `didMarkdown*` actions through the bus). Keeps the engine UI-free.
- `==highlight==` inline markup: double-equals markers around text apply a
  background color (configurable via `MarkdownEditorTheme.highlightColor`,
  default `.systemOrange.withAlphaComponent(0.4)`). Content is recursively parsed so nested emphasis,
  code, etc. work inside highlights.
- `MarkdownEditorBus.applyHighlightRequest` /
  `selectionHighlightDidChange`: bus notification names for driving a
  highlight toolbar button from host UI.
- `MarkdownEditorBus` extended with nine new notification types for
  formatting toolbar integration: `applyStrikethroughRequest`,
  `applyInlineCodeRequest`, `applyBlockquoteRequest`,
  `applyUnorderedListRequest`, `applyOrderedListRequest`,
  `applyLinkRequest`, `applyCodeBlockRequest`,
  `applyHorizontalRuleRequest`, `applyImageRequest`. Embedders wire
  these into `NotificationCenter` to trigger formatting from
  external UI (toolbars, menus) without reaching into the editor's
  view hierarchy.
- New formatting actions on the coordinator (callable directly or
  via the bus above): `didMarkdownStrikethrough`, `didMarkdownInlineCode`,
  `didMarkdownBlockquote`, `didMarkdownLink`, `didMarkdownCodeBlock`,
  `didMarkdownHorizontalRule`, `didMarkdownImage`.
- Word-boundary detection in inline formatting: when the cursor is
  placed inside an English word with no active text selection, bold,
  italic, strikethrough, and inline-code actions now auto-select the
  containing word before wrapping. If no word character is adjacent
  to the cursor, empty markers are inserted as before. The cursor's
  relative offset within the word is preserved after wrapping
  (e.g. `wo|rd` → `**wo|rd**`).
- Headless test suite for formatting actions (`FormattingActionTests`
  — 21 tests covering bold, strikethrough, inline code, blockquote,
  link, code block, horizontal rule, and image insertion).

### Changed
- The engine no longer ships a built-in right-click "Format" context menu — menus
  are now embedder-supplied via `onBuildContextMenu` (above). The system rich-text
  "Font" submenu (Bold/Italic/Show Colors…) is stripped from the default menu, since
  those font traits don't apply to Markdown.

### Fixed
- Blockquote removal no longer doubles trailing newlines when the
  original line already carries one.

## [0.7.1] - 2026-06-20

### Added
- `MarkdownEditorConfiguration.heightBehavior` (`.scrolls` default / `.fitsContent`):
  in `.fitsContent` the editor grows to its content height and reports it to
  SwiftUI, so an enclosing `ScrollView` scrolls the page instead of a nested
  internal scroller. Opt-in, off by default — no change for existing embedders. (#75)
- `BlockquoteStyle` configuration struct with `extraLineHeight` to control line
  spacing inside blockquotes, following the `ListStyle.extraLineHeight` /
  `ParagraphStyle.lineHeightExtraSpacing` pattern. Defaults to `0` (no extra
  spacing), preserving existing rendering. (#76)

### Fixed
- Mouse-wheel / trackball scrolling no longer clamps back at the bottom past a
  stale-small content-height measurement. (#71)
- Inspector clip mask and caret reveal at the document end. (#73)
- Scroll position is remembered per document across switches, and Writing Tools
  results stay styled and visible after accept. (#70)
- Empty-file placeholder no longer clips to one line after a view rebuild. (#69)

### Added
- Scroll-away header: `NativeTextViewWrapper` gains `header: AnyView?`,
  `headerCollapsedHeight: CGFloat`, and `headerExpanded: Bool`. The engine
  hosts the supplied SwiftUI view above the document body, scrolling with
  it; collapsing animates the reserved band down to `headerCollapsedHeight`
  (the top row stays visible, lower rows clip away). The hosted content
  refreshes on every SwiftUI update and stays fully interactive. Composes
  with `readingWidth`. See the README's *Scrolling Header* section.

### Changed
- The scroll view's `documentView` is now always an engine-internal
  container view (hosting the text view, the optional scroll-away header,
  and the reading column's breakout overlays) rather than sometimes the
  `NSTextView` itself. Embedders that reached into
  `scrollView.documentView` expecting an `NSTextView` must adapt — the
  document view's class was never API.
- **Breaking**: The editor's enclosing scroll view no longer applies a
  hard-coded `top: 55.4` content inset. The default is now `0` on every
  edge, matching the most common embedding case where the editor fills
  its container exactly. Embedders that previously relied on the engine
  reserving header space (e.g. for a translucent toolbar) must opt in
  explicitly:

  ```swift
  var config = MarkdownEditorConfiguration.default
  config.safeAreaInsets = SafeAreaInsets(top: 55.4)
  ```

### Added
- `SafeAreaInsets` struct exposing `top` / `leading` / `trailing` / `bottom`
  inset knobs for the editor's enclosing scroll view, configurable via
  `MarkdownEditorConfiguration.safeAreaInsets`.
- `MarkdownASTStyler` now stamps `.spellingState: 0` on fenced code blocks
  and inline `` `code` `` spans, completing the engine's existing
  spell-check suppression convention (links, wiki-links, LaTeX, and tables
  already carry the same attribute). The system spell-checker no longer
  underlines tokens inside code regions even when continuous spell
  checking is enabled.

### Fixed
- Undo is now kept per `documentId`, so Cmd+Z keeps working after switching
  files. The single reused `NSTextView` previously wiped its undo manager on
  every document switch; the editor now vends a per-document `UndoManager`
  (via the new `undoManager(for:)` delegate method) whose undo/redo stack
  survives switching away and back. (#77)
- A document's surviving undo stack is dropped when its text is reloaded
  *changed* while it was switched away (e.g. renaming a node rewrites the
  `[[label]]` in every file that links it), so Cmd+Z can no longer replay
  stale ranges against the rewritten content. (#78)
- `NativeTextViewWrapper` keeps links clickable and text selectable
  when `isEditable: false`; `isSelectable` is no longer coupled to
  `isEditable`. (#31)
- `NativeTextViewWrapper` now applies its initial styling pass even when
  the bound text starts at its final value (e.g. supplied as a SwiftUI
  `@State` initializer). Previously the editor would render the raw
  Markdown source until the user clicked into the document, because the
  coordinator's `lastSyncedText` already matched the bound text at first
  `updateNSView`. The early-return now also requires `didInitialFormatting`
  to be true, which only flips after the first styling pass completes.

### Added
- Initial public API surface:
  - `NativeTextViewWrapper` — SwiftUI bridge for the AppKit-backed editor
  - `MarkdownEditorConfiguration` — every spacing / sizing / behavior knob
  - `MarkdownEditorTheme` — color palette, defaults to system colors
  - `MarkdownEditorServices` — container for the four service protocols
  - Service protocols: `WikiLinkResolver`, `EmbeddedImageProvider`,
    `SyntaxHighlighter`, `LatexRenderer`
  - No-op default implementations: `NoOpWikiLinkResolver`,
    `NoOpEmbeddedImageProvider`, `PlainTextSyntaxHighlighter`,
    `NoOpLatexRenderer`
  - `WikiLinkService` — bidirectional storage / display roundtrip helper
  - `PasteboardImageReader` — pasteboard image inspection helpers
  - Selection / replacement value types: `WikiLinkSelection`,
    `InlineSelectionState`, `InlineReplacementRequest`, `CodeBlockSelection`
  - `CodeBlockButton` — drop-in copy button overlay
- DocC documentation catalog with landing page and topic groups
- Triple-slash documentation comments on the full public API surface

[Unreleased]: https://github.com/nodes-app/swift-markdown-engine/compare/0.7.1...HEAD
[0.7.1]: https://github.com/nodes-app/swift-markdown-engine/compare/0.7.0...0.7.1
