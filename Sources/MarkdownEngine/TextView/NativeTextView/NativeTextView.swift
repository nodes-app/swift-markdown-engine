//
//  NativeTextView.swift
//  MarkdownEngine
//
//  Created by Luca Chen on 18.02.26.
//
//  AppKit `NSTextView` subclass used by the markdown editor. Stored state
//  lives here; behavior is split across `NativeTextView+<Feature>.swift`
//  files in this folder (frame & overscroll, caret workarounds, click remap,
//  paste handling, drag-select boost, task checkbox, spelling policy, Writing
//  Tools).
//
//  Bottom-overscroll math lives in `BottomOverscrollPolicy.swift`.
//  Pasteboard image inspection lives in `PasteboardImageReader.swift`.
//

import AppKit
import UniformTypeIdentifiers

final class NativeTextView: NSTextView {
    // MARK: Frame & overscroll state
    var baseContentHeight: CGFloat = 0
    var activeBottomOverscroll: CGFloat = 0
    var isApplyingManagedFrameSize = false
    /// Set on switch/resize to force full-layout height measurement until the cascade settles.
    var pendingFullLayoutMeasure = false
    /// Coalesces wide-table overlay updates to once per runloop (resize fires many per frame).
    var pendingWideTableOverlayUpdate = false
    /// Coalesces table restyles to the latest width once per run-loop turn.
    var pendingTableWidthChangeUpdate = false
    var suppressAutoRevealOnce: Bool = false
    /// An image's resize handle is being dragged: no caret reveal (the source line
    /// may be far above a tall image's corner), and the grip draws filled.
    var isResizingImage = false
    // Set by clickedOnLink during a mouseDown: did the delegate fire (so
    // mouseDown can re-dispatch a click AppKit dropped), and did it navigate
    // (so the pre-click caret is restored — a link click isn't caret placement).
    var linkClickDidFire = false
    var linkClickDidNavigate = false

    // MARK: Configuration
    var configuration: MarkdownEditorConfiguration = .default {
        didSet {
            overscrollPercent = configuration.overscroll.percent
            maxOverscrollPoints = configuration.overscroll.maxPoints
            minOverscrollPoints = configuration.overscroll.minPoints
        }
    }
    var overscrollPercent: CGFloat = MarkdownEditorConfiguration.default.overscroll.percent
    var maxOverscrollPoints: CGFloat = MarkdownEditorConfiguration.default.overscroll.maxPoints
    var minOverscrollPoints: CGFloat = MarkdownEditorConfiguration.default.overscroll.minPoints

    // MARK: Editor wiring
    var onPasteImage: ((NSPasteboard) -> String?)?
    /// Files dropped onto the text (`NativeTextView+FileDrop`). Only whether one is
    /// set changes the registered drag types.
    var fileDrop: EditorFileDrop? {
        didSet {
            guard (oldValue == nil) != (fileDrop == nil) else { return }
            updateDragTypeRegistration()
            (superview as? NativeTextViewContainer)?.updateFileDropRegistration()
        }
    }
    /// The files of the drag in progress, read once per drag (`draggedFiles(for:)`).
    var draggedFilesCache: (key: String, files: DraggedFiles?)?
    var onFocusChange: ((Bool) -> Void)?
    private var reportedFocus = false
    /// `nil` preserves AppKit-owned focus. A value represents the latest
    /// explicit host request and stays pending until the view has a window.
    var requestedFocus: Bool? {
        didSet {
            guard requestedFocus != oldValue else { return }
            hasPendingFocusRequest = requestedFocus != nil
        }
    }
    private var hasPendingFocusRequest = false
    weak var layoutBridge: LayoutBridge?
    var baseFont: NSFont = NSFont.systemFont(ofSize: NSFont.systemFontSize)

    // MARK: Caret-workaround state
    var caretIndicatorObservation: NSKeyValueObservation?
    weak var observedCaretIndicator: NSView?
    var isApplyingCaretShift: Bool = false
    /// From a drag entering the text until it leaves, drops or ends. AppKit shows the
    /// drop point with the caret's own indicator, so the caret workarounds, which place
    /// it by the SELECTION, stay out: they pinned the drop point to the selection's line.
    var isTrackingDrag = false

    // MARK: Drag-select state
    var dragStartMouseScreenLoc: NSPoint?

    // MARK: Placeholder state
    /// Click-through ghost-text label shown while the document is empty;
    /// managed by `NativeTextView+Placeholder.swift`.
    weak var placeholderView: PlaceholderLabelView?

    // MARK: Cursor exclusion
    /// Embedder-supplied predicate that suppresses the I-beam cursor in edit mode.
    /// Called on every mouse-move with the event location in window coordinates.
    /// Return `true` to show the arrow cursor instead of the edit-mode I-beam.
    var isCursorExcluded: ((CGPoint) -> Bool)?

    // MARK: Wide-table overlay state
    /// Live NSScrollView per wide table; keyed by source-ID hash.
    var wideTableOverlays: [Int: WideTableOverlay] = [:]
    /// Persisted horizontal scroll offset per wide table; survives restyles.
    var tableHorizontalScrollOffsets: [Int: CGFloat] = [:]

    /// While Writing Tools slide the text below an edit into place: the rest of the
    /// edited paragraph; fragments from its end on are not drawn (`NativeTextView+WritingTools`).
    var writingToolsHiddenRemainder: NSTextRange?
    /// Where each Writing Tools context starts in the document: its ranges are
    /// relative to it (a proofread's context is one paragraph, a rewrite's the document).
    var writingToolsContextStarts: [UUID: Int] = [:]

    /// Set by a layout fragment while it draws selected text that sits on an
    /// opaque fill: the fill hides the selection highlight, so the glyphs keep
    /// their own colour instead of `selectedTextColor` (#215). TextKit reads the
    /// getter below while it draws.
    var drawsSelectedTextInOwnColors = false

    override var selectedTextAttributes: [NSAttributedString.Key: Any] {
        get {
            var attributes = super.selectedTextAttributes
            if drawsSelectedTextInOwnColors { attributes[.foregroundColor] = nil }
            return attributes
        }
        set { super.selectedTextAttributes = newValue }
    }

    // MARK: Input-method composition (`Input/CompositionGuard.swift`)
    /// The input-method call the view is inside, if any.
    var markedTextCall: MarkedTextCall?
    /// The composition under way began at a block equation's or image embed's edge.
    var compositionAtEdge = false
    /// The undo manager whose registration is off while such letters are marked.
    var compositionUndoOff: UndoManager?

    /// Whether the view held the keyboard when it last left a window.
    private var heldFocusOnRemoval = false
    /// Set when a parked editor is handed out again (`parkingKey`): the view
    /// takes the keyboard back if it had it, or ⌘Z after the way back goes to
    /// the window and does nothing.
    var returnsFocusAfterParking = false

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let window, window !== newWindow {
            heldFocusOnRemoval = window.firstResponder === self
            NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: window)
            reportFocusLossOnRemoval()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {
            NotificationCenter.default.addObserver(
                self, selector: #selector(focusWindowWillClose(_:)),
                name: NSWindow.willCloseNotification, object: window
            )
        }
        reconcileRequestedFocus()
        if window != nil, returnsFocusAfterParking {
            returnsFocusAfterParking = false
            guard heldFocusOnRemoval else { return }
            // One turn later, and only if nothing else is being typed into (a new
            // note's title field). Not "the window holds it": a SwiftUI screen that
            // took focus leaves it on the hosting view when it goes.
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window, !(window.firstResponder is NSText) else { return }
                window.makeFirstResponder(self)
            }
        }
    }

    @objc private func focusWindowWillClose(_ notification: Notification) {
        reportFocusLossOnRemoval()
    }

    private func reportFocusLossOnRemoval() {
        hasPendingFocusRequest = false
        guard reportedFocus else { return }
        reportedFocus = false
        onFocusChange?(false)
    }

    override func becomeFirstResponder() -> Bool {
        let didBecome = super.becomeFirstResponder()
        if didBecome && !reportedFocus {
            reportedFocus = true
            onFocusChange?(true)
        }
        return didBecome
    }

    override func resignFirstResponder() -> Bool {
        let didResign = super.resignFirstResponder()
        if didResign && reportedFocus {
            reportedFocus = false
            onFocusChange?(false)
        }
        return didResign
    }

    func reconcileRequestedFocus() {
        guard hasPendingFocusRequest, let requestedFocus, let window else { return }
        // Consume before calling AppKit: responder callbacks can update the host.
        hasPendingFocusRequest = false
        if requestedFocus {
            if window.firstResponder !== self {
                window.makeFirstResponder(self)
            }
        } else if window.firstResponder === self {
            window.makeFirstResponder(nil)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        // Forward appearance changes to the embedder's highlighter via its registered notification.
        if let name = configuration.services.syntaxHighlighter.appearanceDidChangeNotification {
            NotificationCenter.default.post(name: name, object: self)
        }
    }

    // setMarkedText skips textDidChange, so restyle the marked paragraph to apply markdown attrs.
    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        // The delegate is asked from within `super` and must know which call it is.
        let opens = !hasMarkedText()
        if opens { compositionAtEdge = false }
        let outer = markedTextCall   // `unmarkText` makes its own empty update
        markedTextCall = outer ?? (opens ? .opening : .updating)
        if compositionAtEdge { keepComposedLettersOutOfUndo() }
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        recordUndoAfterComposedLetters()
        markedTextCall = outer
        guard hasMarkedText(),
              let coord = delegate as? NativeTextViewCoordinator else { return }
        let marked = markedRange()
        guard marked.location != NSNotFound, marked.length > 0 else { return }
        // The composition mutated the storage without textDidChange, and
        // shouldChangeTextIn's own parse re-cached the PRE-edit string at the
        // current generation — bump so the restyle below reparses instead of
        // serving that stale document (same-length composition updates).
        coord.parseGeneration &+= 1
        // Census bookkeeping never saw this mutation → next census full-scans.
        coord.backtickCensusNeedsRescan = true
        let nsText = self.string as NSString
        let paragraph = nsText.paragraphRange(for: marked)
        coord.restyleParagraphs([paragraph], in: self)
    }

    deinit { caretIndicatorObservation?.invalidate() }
}
