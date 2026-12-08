//
//  NativeTextView+Pasteboard.swift
//  MarkdownEngine
//
//  The pasteboard cut, copy and paste use. The system one unless an
//  `EditorHandle` set another (`pasteboardOverride`, stored in the class body):
//  an app with its own clipboard, or a test that must not touch the user's.
//  With no override everything below is AppKit's own path.
//

import AppKit

extension NativeTextView {

    /// Where cut, copy and paste read and write.
    var activePasteboard: NSPasteboard { pasteboardOverride ?? .general }

    /// AppKit's cut writes the system pasteboard with its own flavours. With an
    /// override, cut is copy (the Markdown writer, to the override) plus an
    /// undoable delete named "Cut". Nothing happens with nothing selected.
    override func cut(_ sender: Any?) {
        guard pasteboardOverride != nil else {
            super.cut(sender)
            return
        }
        let selection = selectedRange()
        guard isEditable, selection.length > 0 else { return }
        copy(sender)
        breakUndoCoalescing()
        if shouldChangeText(in: selection, replacementString: "") {
            textStorage?.replaceCharacters(in: selection, with: "")
            didChangeText()
            undoManager?.setActionName("Cut")
        }
        breakUndoCoalescing()
    }

    /// Paste and Match Style, and paste's last fallback. AppKit's reads the
    /// system pasteboard; with an override, the override's plain string goes
    /// in the way AppKit's paste puts text in (should-change, replace,
    /// did-change, sanitized as `paste` does), not through the typing path,
    /// whose input rules (pairing, list continuation) would rewrite it.
    override func pasteAsPlainText(_ sender: Any?) {
        guard let pasteboard = pasteboardOverride else {
            super.pasteAsPlainText(sender)
            return
        }
        guard isEditable, let string = pasteboard.string(forType: .string) else { return }
        let text = sanitizePastedText(string)
        guard !text.isEmpty else { return }
        let selection = selectedRange()
        breakUndoCoalescing()
        if shouldChangeText(in: selection, replacementString: text) {
            textStorage?.replaceCharacters(in: selection, with: NSAttributedString(string: text, attributes: typingAttributes))
            setSelectedRange(NSRange(location: selection.location + (text as NSString).length, length: 0))
            didChangeText()
            undoManager?.setActionName("Paste")
        }
        breakUndoCoalescing()
    }

    override func pasteAsRichText(_ sender: Any?) {
        guard pasteboardOverride != nil else {
            super.pasteAsRichText(sender)
            return
        }
        paste(sender)
    }

    /// With an override set, AppKit's own copy and paste paths may still name
    /// the system pasteboard. Refuse (and count) any selection read or write on
    /// it, so the user's clipboard is never touched; drag and drop (the drag
    /// pasteboard) is left alone. No override: AppKit's own behaviour.
    override func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        if pasteboardOverride != nil, pboard.name == .general {
            foreignPasteboardAccesses += 1
            return false
        }
        return super.writeSelection(to: pboard, types: types)
    }

    override func readSelection(from pboard: NSPasteboard) -> Bool {
        if pasteboardOverride != nil, pboard.name == .general {
            foreignPasteboardAccesses += 1
            return false
        }
        return super.readSelection(from: pboard)
    }

    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        if pasteboardOverride != nil, pboard.name == .general {
            foreignPasteboardAccesses += 1
            return false
        }
        return super.readSelection(from: pboard, type: type)
    }

    /// Menu validation for the paste commands when an override is set; nil
    /// leaves the decision to the existing path.
    func validatePasteWithOverride(_ item: any NSValidatedUserInterfaceItem) -> Bool? {
        guard pasteboardOverride != nil else { return nil }
        switch item.action {
        case #selector(paste(_:)), #selector(pasteAsPlainText(_:)), #selector(pasteAsRichText(_:)):
            let types: [NSPasteboard.PasteboardType] = [MarkdownPasteboardWriter.markdownType, .string, .html]
            return isEditable && activePasteboard.availableType(from: types) != nil
        default:
            return nil
        }
    }
}
