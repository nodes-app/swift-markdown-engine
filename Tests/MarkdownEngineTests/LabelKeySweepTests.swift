//
//  LabelKeySweepTests.swift
//  MarkdownEngineTests
//
//  Every command a key can send (NSResponder's movement, selection and deletion
//  selectors, joined with every binding in AppKit's standard key-binding file),
//  from every start of each layout, on an editor whose spans are shown as a
//  label, hidden, or styled with shrunk marks. After each command: rule 1 (no
//  selection end strictly inside a collapsed span), rule 2 (no collapsed span
//  changed in part), and an undo that gives back every character.
//
//  Commands are sent with `doCommand(by:)`, as a key binding sends them; no
//  NSEvent is posted or dequeued. Cut, copy and paste are left out because they
//  use the general pasteboard; deletion through `delete:` and the delete keys
//  covers the same edit path. Yank uses AppKit's kill ring, not the pasteboard.
//

import AppKit
import Testing
@testable import MarkdownEngine

@MainActor
private enum SweepCommands {
    static let bindingsPath = "/System/Library/Frameworks/AppKit.framework/Resources/StandardKeyBinding.dict"

    static let base: [String] = {
        let moves = ["moveForward:", "moveRight:", "moveBackward:", "moveLeft:", "moveUp:", "moveDown:",
                     "moveWordForward:", "moveWordBackward:", "moveToBeginningOfLine:", "moveToEndOfLine:",
                     "moveToBeginningOfParagraph:", "moveToEndOfParagraph:", "moveToEndOfDocument:",
                     "moveToBeginningOfDocument:", "moveWordRight:", "moveWordLeft:",
                     "moveToLeftEndOfLine:", "moveToRightEndOfLine:"]
        let modifying = moves.map { String($0.dropLast()) + "AndModifySelection:" }
            + ["moveParagraphForwardAndModifySelection:", "moveParagraphBackwardAndModifySelection:",
               "pageUpAndModifySelection:", "pageDownAndModifySelection:"]
        let selects = ["selectAll:", "selectWord:", "selectLine:", "selectParagraph:"]
        let deletes = ["delete:", "deleteForward:", "deleteBackward:", "deleteBackwardByDecomposingPreviousCharacter:",
                       "deleteWordForward:", "deleteWordBackward:", "deleteToBeginningOfLine:", "deleteToEndOfLine:",
                       "deleteToBeginningOfParagraph:", "deleteToEndOfParagraph:", "deleteToMark:"]
        let others = ["pageUp:", "pageDown:", "transpose:", "yank:", "setMark:", "selectToMark:", "swapWithMark:",
                      "insertNewline:", "insertTab:", "insertBacktab:"]
        return moves + modifying + selects + deletes + others
    }()

    /// Bound keys that are never sent: they act outside the text.
    static let excluded: Set<String> = [
        "cycleToNextInputKeyboardLayout:", "cycleToNextInputScript:", "togglePlatformInputSystem:",
        "complete:", "cancelOperation:", "cut:", "copy:", "paste:",
    ]

    /// Selector lists, sent in order; an empty list means typing "x".
    static func all(in textView: NSTextView) -> [[String]] {
        let bindings = NSDictionary(contentsOfFile: bindingsPath) as? [String: Any] ?? [:]
        var bound: [[String]] = bindings.values.compactMap { value in
            (value as? String).map { [$0] } ?? (value as? [String])
        }
        bound.sort { $0.joined() < $1.joined() }
        var seen = Set<[String]>()
        let all = base.map { [$0] } + bound
        return all.filter { selectors in
            seen.insert(selectors).inserted
                && selectors.allSatisfy { !excluded.contains($0) && textView.responds(to: NSSelectorFromString($0)) }
        } + [[]]
    }
}

@MainActor
@Suite("Label key sweep", .serialized)
struct LabelKeySweepTests {

    enum Look: String, Sendable { case label, hidden, shrunkMarks }

    private static func editor(_ layout: LabelLayout, _ look: Look) -> LabelHarness {
        let ext: LabelExtension
        switch look {
        case .label: ext = LabelExtension()
        case .hidden: ext = LabelExtension(look: .hidden)
        case .shrunkMarks: ext = LabelExtension.shrinking()
        }
        return LabelHarness(text: layout.text, raw: false, config: LabelHarness.labelConfig([ext]))
    }

    private static func sweep(_ layout: LabelLayout, _ look: Look) async {
        let (checks, commandCount) = await LabelHarness.callout { () -> (LabelChecks, Int) in
            var checks = LabelChecks()
            var h = Self.editor(layout, look)
            defer { h.close() }
            let commands = SweepCommands.all(in: h.textView)
            for start in layout.starts {
                for command in commands {
                    let name = "layout \(layout.name) \(look), \(command.isEmpty ? "typing x" : command.joined(separator: " + ")) from \(start)"
                    LabelTestEvents.resetEventState()
                    h.textView.breakUndoCoalescing()
                    h.undoManager.removeAllActions()
                    h.apply(start)
                    h.checkRule1(&checks, "start of \(name)")
                    let before = h.textView.string
                    let collapsed = h.specCollapsedSpans
                    let rule = look == .shrunkMarks ? h.shrunkMarkRule() : nil
                    if command.isEmpty {
                        h.textView.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
                    }
                    for selector in command {
                        if selector == "yank:" { LabelKillRing.seed() }
                        h.textView.doCommand(by: NSSelectorFromString(selector))
                    }
                    h.checkRule1(&checks, name)
                    h.checkRule2(before: before, collapsed: collapsed, &checks, name, rule: rule)
                    guard h.textView.string != before else { continue }
                    h.appKitUndo()
                    checks.expect(h.textView.string == before,
                                  "\(name): undo gave \(h.textView.string.debugDescription), not \(before.debugDescription)")
                    h.checkRule1(&checks, "undo after \(name)")
                    // A failed undo must not carry into the next case.
                    if h.textView.string != layout.text {
                        h.close()
                        h = Self.editor(layout, look)
                    }
                }
            }
            return (checks, commands.count)
        }
        #expect(commandCount >= 60, "only \(commandCount) commands: the standard key bindings were not read")
        #expect(checks.count >= layout.starts.count * 60, "only \(checks.count) checks ran")
        #expect(checks.failures.isEmpty,
                "\(checks.failures.count) checks failed; the first 20:\n\(checks.failures.prefix(20).joined(separator: "\n"))")
    }

    @Test("every key command keeps both rules next to a label", arguments: ["a", "b", "c", "d"])
    func labels(_ name: String) async {
        await Self.sweep(LabelLayout.all.first { $0.name == name }!, .label)
    }

    @Test("every key command keeps both rules next to a hidden span")
    func hidden() async {
        await Self.sweep(.a, .hidden)
    }

    @Test("every key command keeps both rules next to a span with shrunk marks", arguments: ["e", "f"])
    func shrunkMarks(_ name: String) async {
        await Self.sweep(name == "e" ? .e : .f, .shrunkMarks)
    }
}
