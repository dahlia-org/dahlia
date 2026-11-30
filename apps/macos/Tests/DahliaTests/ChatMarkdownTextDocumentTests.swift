#if canImport(Testing)
    import AppKit
    import Testing
    @testable import Dahlia

    @MainActor
    struct ChatMarkdownTextDocumentTests {
        @Test func textUsesAdaptiveColorsAcrossBlockTypes() throws {
            let document = ChatMarkdownTextDocument.attributedString(for: [
                .heading(level: 1, text: AttributedString("Heading")),
                .paragraph(AttributedString("Body")),
                .unorderedList([AttributedString("Bullet")]),
                .orderedList([ChatMarkdownRenderedOrderedItem(marker: "1.", text: AttributedString("Numbered"))]),
                .table(ChatMarkdownRenderedTable(
                    header: [AttributedString("Header")],
                    rows: [[AttributedString("Cell")]],
                    alignments: [.left]
                )),
                .blockquote(AttributedString("Quote")),
                .code(language: nil, text: "Code"),
            ])
            let source = document.string as NSString
            for text in ["Heading", "Body", "Bullet", "Numbered", "Header", "Cell", "Quote", "Code"] {
                let range = source.range(of: text)
                let color = try #require(document.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? NSColor)
                #expect(color == (["Quote", "Code"].contains(text) ? DahliaDesign.secondaryTextNSColor : DahliaDesign.primaryTextNSColor))
                for name in [NSAppearance.Name.aqua, .darkAqua] {
                    let appearance = try #require(NSAppearance(named: name))
                    appearance.performAsCurrentDrawingAppearance {
                        #expect(color.usingColorSpace(.sRGB) != NSColor.windowBackgroundColor.usingColorSpace(.sRGB))
                    }
                }
            }
        }

        @Test func groupsAdjacentTextBlocksAroundCodeBlocks() {
            let blocks: [ChatMarkdownRenderedBlock] = [
                .heading(level: 2, text: AttributedString("Heading")),
                .paragraph(AttributedString("Before")),
                .code(language: "swift", text: "let value = 1"),
                .blockquote(AttributedString("After")),
                .divider,
            ]

            #expect(ChatMarkdownRenderedGroup.build(from: blocks) == [
                .text(Array(blocks[0 ... 1])),
                .code(language: "swift", text: "let value = 1"),
                .text(Array(blocks[3 ... 4])),
            ])
        }

        @Test func buildsOneSelectableDocumentAcrossTextBlockTypes() throws {
            let link = try AttributedString(
                markdown: "**Bold** and [link](https://example.com)",
                options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            )
            let document = ChatMarkdownTextDocument.attributedString(for: [
                .heading(level: 2, text: AttributedString("Heading")),
                .paragraph(link),
                .unorderedList([
                    AttributedString("First"),
                    AttributedString("Second"),
                ]),
                .orderedList([
                    ChatMarkdownRenderedOrderedItem(
                        marker: "3.",
                        text: AttributedString("Third")
                    ),
                ]),
                .blockquote(AttributedString("Quoted")),
                .divider,
                .paragraph(AttributedString("Ending")),
            ])

            #expect(ChatMarkdownTextDocument.plainText(
                from: document,
                range: NSRange(location: 0, length: document.length)
            ) == [
                "Heading",
                "Bold and link",
                "•\tFirst",
                "•\tSecond",
                "3.\tThird",
                "Quoted",
                "",
                "Ending",
            ].joined(separator: "\n"))

            let source = document.string as NSString
            let selectionStart = source.range(of: "Heading").location
            let selectionEnd = NSMaxRange(source.range(of: "Second"))
            let selection = NSRange(location: selectionStart, length: selectionEnd - selectionStart)
            #expect(ChatMarkdownTextDocument.plainText(
                from: document,
                range: selection
            ) == [
                "Heading",
                "Bold and link",
                "•\tFirst",
                "•\tSecond",
            ].joined(separator: "\n"))

            let linkRange = source.range(of: "link")
            #expect(document.attribute(.link, at: linkRange.location, effectiveRange: nil) as? URL == URL(string: "https://example.com"))

            let boldRange = source.range(of: "Bold")
            let boldFont = document.attribute(.font, at: boldRange.location, effectiveRange: nil) as? NSFont
            #expect(boldFont.map { NSFontManager.shared.traits(of: $0).contains(.boldFontMask) } == true)

            let quoteRange = source.range(of: "Quoted")
            let quoteStyle = document.attribute(
                .paragraphStyle,
                at: quoteRange.location,
                effectiveRange: nil
            ) as? NSParagraphStyle
            #expect(quoteStyle?.textBlocks.count == 1)
        }

        @Test func appliesTypographyAndQuoteColorRoles() throws {
            let document = ChatMarkdownTextDocument.attributedString(for: [
                .heading(level: 1, text: AttributedString("Page heading")),
                .heading(level: 2, text: AttributedString("Section heading")),
                .paragraph(AttributedString("Body")),
                .blockquote(AttributedString("Quote")),
            ])
            let source = document.string as NSString

            func font(for text: String) throws -> NSFont {
                let range = source.range(of: text)
                return try #require(document.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont)
            }

            #expect(try font(for: "Page heading").pointSize == NSFont.preferredFont(forTextStyle: .title3).pointSize)
            #expect(try font(for: "Section heading").pointSize == 14)
            #expect(try font(for: "Body").pointSize == 14)
            #expect(try font(for: "Quote").pointSize == 14)
            #expect(try NSFontManager.shared.traits(of: font(for: "Page heading")).contains(.boldFontMask) == false)
            #expect(try NSFontManager.shared.traits(of: font(for: "Section heading")).contains(.boldFontMask))

            let quoteRange = source.range(of: "Quote")
            let quoteColor = try #require(
                document.attribute(.foregroundColor, at: quoteRange.location, effectiveRange: nil) as? NSColor
            )
            #expect(quoteColor == DahliaDesign.secondaryTextNSColor)
        }

        @Test func rendersTableCellsAndCopiesRowsWithTabs() {
            let document = ChatMarkdownTextDocument.attributedString(for: [
                .table(ChatMarkdownRenderedTable(
                    header: [
                        AttributedString("Item"),
                        AttributedString("Value"),
                    ],
                    rows: [
                        [
                            AttributedString("Markdown"),
                            AttributedString("100"),
                        ],
                    ],
                    alignments: [.left, .right]
                )),
                .paragraph(AttributedString("After")),
            ])

            #expect(ChatMarkdownTextDocument.plainText(
                from: document,
                range: NSRange(location: 0, length: document.length)
            ) == "Item\tValue\nMarkdown\t100\nAfter")

            let source = document.string as NSString
            let tableCellRange = source.range(of: "Markdown")
            let tableCellStyle = document.attribute(
                .paragraphStyle,
                at: tableCellRange.location,
                effectiveRange: nil
            ) as? NSParagraphStyle
            #expect(tableCellStyle?.textBlocks.first is NSTextTableBlock)
            let tableCellFont = document.attribute(.font, at: tableCellRange.location, effectiveRange: nil) as? NSFont
            #expect(tableCellFont?.pointSize == 14)

            let lastCellStyle = document.attribute(
                .paragraphStyle,
                at: source.range(of: "100").location,
                effectiveRange: nil
            ) as? NSParagraphStyle
            #expect(lastCellStyle?.textBlocks.first is NSTextTableBlock)
            let afterStyle = document.attribute(
                .paragraphStyle,
                at: source.range(of: "After").location - 2,
                effectiveRange: nil
            ) as? NSParagraphStyle
            #expect(afterStyle?.textBlocks.isEmpty == true)
            #expect(afterStyle?.minimumLineHeight == 10)

            let headerRange = source.range(of: "Item")
            let headerFont = document.attribute(.font, at: headerRange.location, effectiveRange: nil) as? NSFont
            #expect(headerFont.map { NSFontManager.shared.traits(of: $0).contains(.boldFontMask) } == true)
        }

        @Test func leavesSpacingBeforeCodeToTheEnclosingStack() throws {
            let table = ChatMarkdownRenderedBlock.table(ChatMarkdownRenderedTable(
                header: [AttributedString("Header")],
                rows: [[AttributedString("Cell")]],
                alignments: [.left]
            ))
            let groups = ChatMarkdownRenderedGroup.build(from: [table, .code(language: nil, text: "code")])
            #expect(groups.count == 2)
            guard case let .text(blocks) = try #require(groups.first) else {
                Issue.record("Expected a selectable text group before code")
                return
            }
            let document = ChatMarkdownTextDocument.attributedString(for: blocks)
            #expect(!document.string.contains("\u{200B}"))
            #expect(ChatMarkdownTextDocument.plainText(
                from: document,
                range: NSRange(location: 0, length: document.length)
            ) == "Header\nCell")
        }

        @Test func updatesTableSpacingWhenFollowingBlocksStreamInAndOut() throws {
            let table = ChatMarkdownRenderedBlock.table(ChatMarkdownRenderedTable(
                header: [AttributedString("Header")],
                rows: [[AttributedString("Cell")]],
                alignments: [.left]
            ))
            let textView = ChatSelectableTextView()
            textView.setBlocks([table])
            #expect(!textView.string.contains("\u{200B}"))

            for suffix in [ChatMarkdownRenderedBlock.paragraph(AttributedString("After")), table] {
                textView.setBlocks([table, suffix])
                #expect(textView.string.filter { $0 == "\u{200B}" }.count == 1)
                let expected = ChatMarkdownTextDocument.attributedString(for: [table, suffix])
                #expect(textView.string == expected.string)
                let spacer = (textView.string as NSString).range(of: "\u{200B}")
                try #require(spacer.location != NSNotFound)
                let style = textView.attributedString().attribute(
                    .paragraphStyle, at: spacer.location, effectiveRange: nil
                ) as? NSParagraphStyle
                #expect(style?.minimumLineHeight == 10)
                #expect(style?.textBlocks.isEmpty == true)
                #expect(ChatMarkdownTextDocument.plainText(
                    from: textView.attributedString(),
                    range: NSRange(location: 0, length: textView.attributedString().length)
                ) == ChatMarkdownTextDocument.plainText(
                    from: expected, range: NSRange(location: 0, length: expected.length)
                ))

                textView.setBlocks([table])
                #expect(!textView.string.contains("\u{200B}"))
            }
        }

        @Test func preservesAndClipsSelectionWhenStreamingDocumentChanges() {
            let textView = ChatSelectableTextView()
            textView.setBlocks([.paragraph(AttributedString("Hello"))])
            textView.setSelectedRange(NSRange(location: 1, length: 4))

            textView.setBlocks([.paragraph(AttributedString("Hello world"))])
            #expect(textView.selectedRange() == NSRange(location: 1, length: 4))

            textView.setBlocks([.paragraph(AttributedString("Hel"))])
            #expect(textView.selectedRange() == NSRange(location: 1, length: 2))

            textView.setSelectedRange(NSRange(location: 3, length: 0))
            textView.setBlocks([.paragraph(AttributedString("H"))])
            #expect(textView.selectedRange() == NSRange(location: 1, length: 0))
        }

        @Test func reusesUnchangedDocumentPrefixDuringStreamingUpdates() {
            let textView = ChatSelectableTextView()
            textView.setBlocks([
                .paragraph(AttributedString("Stable prefix")),
                .paragraph(AttributedString("Old suffix")),
            ])
            let marker = NSAttributedString.Key("test.stable-prefix")
            textView.textStorage?.addAttribute(
                marker,
                value: true,
                range: NSRange(location: 0, length: 13)
            )

            textView.setBlocks([
                .paragraph(AttributedString("Stable prefix")),
                .paragraph(AttributedString("New suffix")),
            ])

            #expect(textView.string == "Stable prefix\nNew suffix")
            #expect(textView.attributedString().attribute(
                marker,
                at: 0,
                effectiveRange: nil
            ) as? Bool == true)
        }

        @Test func rebuildsFontsWhenDynamicTypeSizeChanges() {
            let textView = ChatSelectableTextView()
            let blocks: [ChatMarkdownRenderedBlock] = [.paragraph(AttributedString("Stable text"))]
            textView.setBlocks(blocks, dynamicTypeSize: .medium)
            let marker = NSAttributedString.Key("test.stable-font-resize")
            textView.textStorage?.addAttribute(marker, value: true, range: NSRange(location: 0, length: 6))

            textView.setBlocks(blocks, dynamicTypeSize: .large)

            let font = textView.attributedString().attribute(.font, at: 0, effectiveRange: nil) as? NSFont
            #expect(font?.pointSize == 14)
            #expect(textView.attributedString().attribute(marker, at: 0, effectiveRange: nil) == nil)
        }

        @Test func preservesLiteralZeroWidthSpacesWhenCopyingAcrossDivider() {
            let literalZeroWidthSpace = "\u{200B}"
            let document = ChatMarkdownTextDocument.attributedString(for: [
                .paragraph(AttributedString("Before\(literalZeroWidthSpace)after")),
                .divider,
                .paragraph(AttributedString("Ending")),
            ])

            #expect(ChatMarkdownTextDocument.plainText(
                from: document,
                range: NSRange(location: 0, length: document.length)
            ) == "Before\(literalZeroWidthSpace)after\n\nEnding")
        }

        @Test func serializesAllSelectedRangesInDocumentOrder() {
            let document = NSAttributedString(string: "Alpha middle Omega")

            #expect(ChatMarkdownTextDocument.plainText(
                from: document,
                ranges: [
                    NSRange(location: 13, length: 5),
                    NSRange(location: 0, length: 5),
                ]
            ) == "Alpha\nOmega")
        }

        @Test func boundsInitialLayoutForLargeDocument() {
            let textView = ChatSelectableTextView()
            let largeText = String(repeating: "Streaming Markdown line\n", count: 1000)
            textView.setBlocks([.paragraph(AttributedString(largeText))])

            let height = textView.measuredHeight(constrainedTo: 320)

            #expect(height != nil)
            let firstUnlaidGlyphIndex = textView.layoutManager?.firstUnlaidGlyphIndex() ?? 0
            let glyphCount = textView.layoutManager?.numberOfGlyphs ?? 0
            #expect(firstUnlaidGlyphIndex < glyphCount)
        }

        @Test func continuesBoundedLayoutFromReusableStreamingPrefix() {
            let textView = ChatSelectableTextView()
            let largeText = String(repeating: "Streaming Markdown line\n", count: 1000)
            textView.setBlocks([.paragraph(AttributedString(largeText))])
            _ = textView.measuredHeight(constrainedTo: 320)
            let firstLayoutEnd = textView.layoutManager?.firstUnlaidGlyphIndex() ?? 0

            textView.setBlocks([.paragraph(AttributedString("\(largeText)Appended"))])
            _ = textView.measuredHeight(constrainedTo: 320)
            let secondLayoutEnd = textView.layoutManager?.firstUnlaidGlyphIndex() ?? 0
            let glyphCount = textView.layoutManager?.numberOfGlyphs ?? 0

            #expect(secondLayoutEnd > firstLayoutEnd)
            #expect(secondLayoutEnd < glyphCount)
        }

        @Test func updatesMeasuredHeightWhenDocumentShrinksAtEnd() {
            let textView = ChatSelectableTextView()
            textView.setBlocks([
                .paragraph(AttributedString("First")),
                .paragraph(AttributedString(String(repeating: "Second\n", count: 20))),
            ])
            let expandedHeight = textView.measuredHeight(constrainedTo: 320) ?? 0

            textView.setBlocks([.paragraph(AttributedString("First"))])
            let collapsedHeight = textView.measuredHeight(constrainedTo: 320) ?? 0

            #expect(collapsedHeight < expandedHeight)
        }
    }
#endif
