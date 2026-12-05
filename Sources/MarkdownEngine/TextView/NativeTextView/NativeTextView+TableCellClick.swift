import AppKit

extension NativeTextView {
    func placeCaretInClickedTableCell(event: NSEvent) -> Bool {
        guard event.clickCount == 1,
              event.modifierFlags.intersection([.shift, .command, .option, .control]).isEmpty,
              let location = tableCellCaretLocation(at: convert(event.locationInWindow, from: nil)) else { return false }
        window?.makeFirstResponder(self)
        setSelectedRange(NSRange(location: location, length: 0))
        return true
    }

    func tableCellCaretLocation(at viewPoint: CGPoint) -> Int? {
        guard let tlm = textLayoutManager, let storage = textStorage else { return nil }
        let origin = textContainerOrigin
        let point = CGPoint(x: viewPoint.x - origin.x, y: viewPoint.y - origin.y)
        guard let fragment = tlm.textLayoutFragment(for: point) as? MarkdownTextLayoutFragment else { return nil }
        let frame = fragment.layoutFragmentFrame.origin
        for table in fragment.renderedTables() {
            let rect = table.rect.offsetBy(dx: frame.x, dy: frame.y)
            guard rect.contains(point) else { continue }
            let local = CGPoint(x: point.x - rect.minX, y: point.y - rect.minY)
            return Self.tableCellCaretLocation(anchor: table.anchor, geometry: table.geometry, imagePoint: local, in: storage)
        }
        return nil
    }

    static func tableCellCaretLocation(anchor: Int, geometry: MarkdownStyler.TableCellGeometry,
                                       imagePoint: CGPoint, in storage: NSTextStorage) -> Int? {
        guard anchor >= 0, anchor < storage.length,
              let cell = geometry.cell(at: imagePoint),
              let tableRange = (storage.attribute(.renderedBlockRange, at: anchor, effectiveRange: nil) as? NSValue)?.rangeValue
        else { return nil }
        return MarkdownStyler.tableCellCaretLocation(row: cell.row, column: cell.column,
                                                     tableRange: tableRange, in: storage.string as NSString)
    }
}
