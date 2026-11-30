import AppKit

extension ChatMarkdownTextDocument {
    static func appendTable(
        _ renderedTable: ChatMarkdownRenderedTable,
        to document: NSMutableAttributedString
    ) {
        let rows = [renderedTable.header] + renderedTable.rows
        guard let columnCount = rows.first?.count, columnCount > 0 else { return }

        let table = NSTextTable()
        table.numberOfColumns = columnCount
        table.collapsesBorders = true

        for (rowIndex, row) in rows.enumerated() {
            for columnIndex in 0 ..< columnCount {
                let isHeaderRow = rowIndex == 0
                let isLastColumn = columnIndex == columnCount - 1
                let location = document.length
                document.append(NSAttributedString(row[columnIndex]))
                let isLastCell = rowIndex == rows.count - 1 && isLastColumn
                let separator = isLastCell ? "" : isLastColumn ? "\n" : "\t"
                document.append(NSAttributedString(
                    string: "\n",
                    attributes: [copyReplacementAttribute: separator]
                ))

                let range = NSRange(location: location, length: document.length - location)
                let cell = NSTextTableBlock(
                    table: table,
                    startingRow: rowIndex,
                    rowSpan: 1,
                    startingColumn: columnIndex,
                    columnSpan: 1
                )
                cell.setWidth(1, type: .absoluteValueType, for: .border)
                cell.setBorderColor(.separatorColor)
                cell.setWidth(6, type: .absoluteValueType, for: .padding)
                if isHeaderRow {
                    cell.backgroundColor = .controlBackgroundColor
                }

                let style = NSMutableParagraphStyle()
                style.textBlocks = [cell]
                style.alignment = textAlignment(renderedTable.alignments[columnIndex])
                document.addAttribute(.paragraphStyle, value: style, range: range)
                applyBodyFont(to: document, range: range)
                if isHeaderRow {
                    let font = NSFont.dahliaBody
                    document.addAttribute(
                        .font,
                        value: NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask),
                        range: range
                    )
                }
            }
        }
        appendTableSpacer(to: document)
    }

    /// AppKit ignores table and cell margins, so a fixed-height paragraph supplies the gap before the next block.
    private static func appendTableSpacer(to document: NSMutableAttributedString) {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = paragraphSpacing
        style.maximumLineHeight = paragraphSpacing
        document.append(NSAttributedString(
            string: dividerCharacter,
            attributes: [.paragraphStyle: style, dividerAttribute: true]
        ))
    }

    private static func textAlignment(
        _ alignment: ChatMarkdownTableAlignment
    ) -> NSTextAlignment {
        switch alignment {
        case .left: .left
        case .center: .center
        case .right: .right
        }
    }
}
