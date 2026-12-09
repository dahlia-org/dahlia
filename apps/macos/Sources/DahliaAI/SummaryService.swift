import DahliaDomain
import DahliaFoundation
import Foundation

/// 内蔵 Pi で文字起こしを要約し、Obsidian 互換の Markdown を生成するサービス。
package enum SummaryService {
    package typealias GeneratedSummary = DahliaFoundation.GeneratedSummary

    package static func runner(
        runtime: PiRuntimeService,
        contentProvider: ScreenshotContentProvider = ScreenshotContentProvider()
    ) -> SummaryGenerationRunner {
        { input in
            try await runtime.requireConfigured()
            return try await generateSummary(
                promptContext: input.promptContext, transcriptText: input.transcriptText,
                noteText: input.noteText, screenshots: input.screenshots,
                recordingSessions: input.recordingSessions, generationSettings: input.generationSettings,
                runtime: runtime, contentProvider: contentProvider
            )
        }
    }

    /// 要約を生成し、Markdown と関連メタデータを返す。
    @concurrent
    package static func generateSummary(
        promptContext: SummaryPromptContext,
        transcriptText: String,
        noteText: String? = nil,
        screenshots: [MeetingScreenshotRecord] = [],
        recordingSessions: [RecordingSessionTimeline] = [],
        generationSettings: SummaryGenerationSettings? = nil,
        runtime: PiRuntimeService,
        contentProvider: ScreenshotContentProvider = ScreenshotContentProvider(),
        userProfile: (@Sendable () async -> String)? = nil
    ) async throws -> GeneratedSummary {
        let generationSettings: SummaryGenerationSettings = if let generationSettings {
            generationSettings
        } else {
            runtime.preferences.withDefaults { .loadDefaults(from: $0) }
        }
        let profile = if let userProfile { await userProfile() } else { await UserProfile.load(preferences: runtime.preferences) }
        try Task.checkCancellation()
        // Jobs persisted without captured preferences keep the input they had: every candidate.
        let screenshots = if let preferences = generationSettings.workspacePreferences {
            try await SummaryScreenshotSelection.select(
                screenshots, settings: preferences, runtime: runtime, contentProvider: contentProvider
            )
        } else {
            screenshots
        }

        let systemPrompt = summaryGenerationInstructions(generationSettings: generationSettings, userProfile: profile)
        let inputs = try await makeAgentInputs(.init(
            promptContext: promptContext,
            transcriptText: transcriptText,
            noteText: noteText,
            screenshots: screenshots,
            recordingSessions: recordingSessions
        ), contentProvider: contentProvider)

        let models = try await runtime.models()
        let fallbackModel = generationSettings.workspacePreferences?.local.fallbackModel?.nilIfBlank.map {
            PiRuntimeService.matchingModel($0, in: models, directory: runtime.directory)?.model ?? $0
        }
        let selected = try? PiRuntimeService.resolvedModel(
            for: .init(
                model: generationSettings.modelID,
                requiresExactModel: fallbackModel != nil,
                developerInstructions: "",
                inputs: [],
                outputSchema: Data()
            ),
            in: models, directory: runtime.directory
        )
        let context = SummaryRenderContext(
            meetingId: promptContext.meetingId,
            createdAt: promptContext.recordedAt,
            screenshots: screenshots
        )
        var document = try await GenerationModelFallback.run(
            model: selected?.model ?? generationSettings.modelID, fallbackModel: fallbackModel,
            substitute: { await runtime.substituteModel(for: $0, requiresImageInput: false) }
        ) { model in
            let selected = model.flatMap { PiRuntimeService.matchingModel($0, in: models, directory: runtime.directory) }
            let effort = selected?.supportedReasoningEfforts.contains { $0.reasoningEffort == generationSettings.reasoningEffort } == true
                ? generationSettings.reasoningEffort : selected?.defaultReasoningEffort ?? generationSettings.reasoningEffort
            let responseText = try await runtime.generate(.init(
                model: selected?.model ?? model,
                requiresExactModel: true,
                reasoningEffort: effort,
                developerInstructions: systemPrompt,
                inputs: inputs,
                outputSchema: SummaryDocumentResponse.outputSchema
            ))
            var document = try generatedDocument(from: responseText, context: context)
            document.metadata = SummaryMetadata(
                generatedBy: "local_codex",
                inputTypes: ["context", "transcript"] + (screenshots.isEmpty ? [] : ["image"]) + (noteText?.isEmpty == false ? ["note"] : []),
                detailLevel: SummaryDetailLevel.allCases.first { $0.instruction == generationSettings.detailLevelInstruction }?.rawValue,
                outputLanguage: SummaryLanguage.allCases.first { $0.displayName == generationSettings.languageDisplayName }?.rawValue,
                request: .init(model: selected?.model ?? model, reasoning: .init(effort: effort))
            )
            return document
        }
        document.tags = resolvedTags(document.tags)
        let rendered = ObsidianMarkdownSummaryRenderer.render(document: document, context: context)

        return GeneratedSummary(
            document: document,
            fileName: rendered.fileName,
            markdown: rendered.markdown
        )
    }

    /// DB に保存した Workspace 相対パスから要約ファイルを解決する。
    package static func findSummaryFile(
        storedRelativePath: String?,
        workspaceURL: URL
    ) -> URL? {
        WorkspaceSummaryFileLocator.findSummaryFile(
            storedRelativePath: storedRelativePath,
            workspaceURL: workspaceURL
        )
    }

    package static func resolvedTags(_ resultTags: [String]) -> [String] {
        var tags: [String] = []
        appendUniqueTags(resultTags, to: &tags)
        return tags
    }

    private static let tagAllowedCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789_")
    private static let tagTrimCharacters = CharacterSet(charactersIn: "_")

    package static func decodeSummaryDocument(from responseText: String, context: SummaryRenderContext) -> SummaryDocument {
        guard let data = responseText.data(using: .utf8) else {
            return LegacyMarkdownSummaryParser.parse(markdown: responseText, context: context)
        }

        if let response = try? JSONDecoder().decode(SummaryDocumentResponse.self, from: data) {
            return document(from: response, context: context)
        }

        if let legacy = try? JSONDecoder().decode(SummaryResult.self, from: data) {
            var document = LegacyMarkdownSummaryParser.parse(
                markdown: legacy.summary,
                title: legacy.title,
                context: context
            )
            document.tags = legacy.tags
            document.actionItems = normalizedActionItems(legacy.actionItems, context: context)
            return document
        }

        return LegacyMarkdownSummaryParser.parse(markdown: responseText, context: context)
    }

    package static func generatedDocument(from responseText: String, context: SummaryRenderContext) throws -> SummaryDocument {
        // Not every provider enforces the schema, so a non-conforming reply fails instead of becoming Markdown.
        guard let response = try? JSONDecoder().decode(SummaryDocumentResponse.self, from: Data(responseText.utf8)) else {
            throw PiRuntimeError.invalidProtocolResponse
        }
        let document = document(from: response, context: context)
        // Headings, references and Markdown placeholders alone must not replace the saved summary.
        guard !document.title.isEmpty, response.sections.contains(where: { section in
            section.blocks.contains(where: hasBodyText)
        }) else {
            throw PiRuntimeError.emptyResponse
        }
        return document
    }

    private static func hasBodyText(_ block: SummaryDocumentResponse.BlockDTO) -> Bool {
        let texts: [String]
        switch block.type {
        case "code": return block.content.text.rangeOfCharacter(from: .alphanumerics) != nil
        case "paragraph", "quote": texts = [block.content.text]
        case "bulleted_list", "numbered_list", "checklist": texts = block.items.map(\.text)
        default: return false
        }
        return texts.contains { text in
            let body = LegacyMarkdownSummaryParser.removingObsidianLinks(from: text)
            guard let parsed = try? AttributedString(markdown: body) else { return false }
            return parsed.runs.contains { run in
                let isHeading = run.presentationIntent?.components.contains { component in
                    if case .header = component.kind { return true }
                    return false
                } ?? false
                return run.link == nil && run.imageURL == nil
                    && !isHeading
                    && String(parsed[run.range].characters).rangeOfCharacter(from: .alphanumerics) != nil
            }
        }
    }

    private static func document(from response: SummaryDocumentResponse, context: SummaryRenderContext) -> SummaryDocument {
        let sections = response.sections
            .map { sectionDTO in
                SummarySection(
                    id: .v7(),
                    heading: LegacyMarkdownSummaryParser.normalizeInlineMarkdown(sectionDTO.heading),
                    blocks: sectionDTO.blocks.flatMap { blocks(from: $0, context: context) }
                )
            }
            .filter { !$0.heading.isEmpty || !$0.blocks.isEmpty }

        return SummaryDocument(
            // The schema's length limits reach only OpenAI; Claude and Gemini are sent the schema without them.
            title: String(LegacyMarkdownSummaryParser.normalizeInlineMarkdown(response.title).prefix(120)),
            description: normalizedDescription(response.description),
            sections: sections,
            tags: response.tags,
            actionItems: normalizedActionItems(response.actionItems, context: context)
        )
    }

    private static func normalizedDescription(_ value: String) -> String {
        let oneLine = value
            .split(whereSeparator: \.isNewline)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(oneLine.prefix(240))
    }

    private static func blocks(from dto: SummaryDocumentResponse.BlockDTO, context: SummaryRenderContext) -> [SummaryBlock] {
        let content = normalizedText(dto.content)

        switch dto.type {
        case "paragraph":
            return blocksByAttaching(content.transcriptRef, to: LegacyMarkdownSummaryParser.parseInlineBlocks(content.text, context: context))
        case "bulleted_list":
            let items = normalizedItemTexts(dto.items)
            return items.isEmpty ? [] : [.bulletedList(items: items)]
        case "numbered_list":
            let items = normalizedItemTexts(dto.items)
            return items.isEmpty ? [] : [.numberedList(items: items)]
        case "checklist":
            let items = normalizedChecklistItems(dto.items)
            return items.isEmpty ? [] : [.checklist(items: items)]
        case "quote":
            return content.text.isEmpty ? [] : [.quote(content)]
        case "code":
            let codeContent = SummaryText(
                dto.content.text,
                transcriptRef: normalizedTranscriptRef(dto.content.transcriptRef)
            )
            return codeContent.text.isEmpty ? [] : [.code(language: dto.language, content: codeContent)]
        case "image":
            guard let screenshotId = UUID(uuidString: dto.imageId),
                  context.screenshots.contains(where: { $0.id == screenshotId }) else {
                return blocksByAttaching(content.transcriptRef, to: LegacyMarkdownSummaryParser.parseInlineBlocks(content.text, context: context))
            }
            return [
                .image(
                    screenshotId: screenshotId,
                    caption: content
                ),
            ]
        case "heading":
            return content.text.isEmpty ? [] : [
                .heading(
                    level: max(3, dto.level),
                    content: content
                ),
            ]
        default:
            return blocksByAttaching(content.transcriptRef, to: LegacyMarkdownSummaryParser.parseInlineBlocks(content.text, context: context))
        }
    }

    private static func blocksByAttaching(_ ref: TranscriptReference?, to blocks: [SummaryBlock]) -> [SummaryBlock] {
        guard let ref else { return blocks }

        return blocks.map { block in
            SummaryBlock(id: block.id, content: contentByAttaching(ref, to: block.content))
        }
    }

    private static func contentByAttaching(_ ref: TranscriptReference, to content: SummaryBlockContent) -> SummaryBlockContent {
        switch content {
        case let .paragraph(text):
            .paragraph(text.withFallbackTranscriptRef(ref))
        case let .bulletedList(items):
            .bulletedList(items: items.map { $0.withFallbackTranscriptRef(ref) })
        case let .numberedList(items):
            .numberedList(items: items.map { $0.withFallbackTranscriptRef(ref) })
        case let .checklist(items):
            .checklist(items: items.map { item in
                .init(text: item.text.withFallbackTranscriptRef(ref), checked: item.checked)
            })
        case let .quote(text):
            .quote(text.withFallbackTranscriptRef(ref))
        case let .code(language, text):
            .code(language: language, content: text.withFallbackTranscriptRef(ref))
        case let .image(screenshotId, caption):
            .image(screenshotId: screenshotId, caption: caption.withFallbackTranscriptRef(ref))
        case let .heading(level, text):
            .heading(level: level, content: text.withFallbackTranscriptRef(ref))
        case let .table(headers, rows):
            .table(
                headers: headers.map { $0.withFallbackTranscriptRef(ref) },
                rows: rows.map { $0.map { $0.withFallbackTranscriptRef(ref) } }
            )
        }
    }

    private static func normalizedItemTexts(_ items: [SummaryDocumentResponse.ItemDTO]) -> [SummaryText] {
        items.compactMap(normalizedItemText)
    }

    private static func normalizedChecklistItems(_ items: [SummaryDocumentResponse.ItemDTO]) -> [SummaryBlock.ChecklistItem] {
        items.compactMap { item -> SummaryBlock.ChecklistItem? in
            guard let text = normalizedItemText(item) else { return nil }
            return SummaryBlock.ChecklistItem(
                text: text,
                checked: item.checked
            )
        }
    }

    private static func normalizedItemText(_ item: SummaryDocumentResponse.ItemDTO) -> SummaryText? {
        let text = normalizedText(text: item.text, transcriptRef: item.transcriptRef)
        return text.text.nilIfBlank.map { SummaryText($0, transcriptRef: text.transcriptRef) }
    }

    private static func normalizedText(_ dto: SummaryDocumentResponse.TextDTO) -> SummaryText {
        normalizedText(text: dto.text, transcriptRef: dto.transcriptRef)
    }

    private static func normalizedText(text: String, transcriptRef: String?) -> SummaryText {
        let normalized = LegacyMarkdownSummaryParser.normalizedTextAndRefs(text)
        return SummaryText(
            normalized.text,
            transcriptRef: normalizedTranscriptRef(transcriptRef) ?? normalized.refs.first
        )
    }

    private static func normalizedTranscriptRef(_ ref: String?) -> TranscriptReference? {
        guard let time = ref?.nilIfBlank,
              time.firstMatch(of: /^\d{2}:\d{2}:\d{2}$/) != nil else {
            return nil
        }
        return TranscriptReference(time: time)
    }

    private static func normalizedActionItems(
        _ actionItems: [SummaryActionItem],
        context: SummaryRenderContext
    ) -> [SummaryActionItem] {
        actionItems.map { item in
            let text = LegacyMarkdownSummaryParser.parseInlineBlocks(item.title, context: context)
                .compactMap { block -> String? in
                    switch block.content {
                    case let .paragraph(text):
                        text.text
                    case let .image(_, caption):
                        caption.text.nilIfBlank
                    default:
                        nil
                    }
                }
                .joined(separator: " ")
            return SummaryActionItem(
                title: text.nilIfBlank ?? LegacyMarkdownSummaryParser.normalizeInlineMarkdown(item.title),
                assignee: item.assignee
            )
        }
    }

    // MARK: - Private Helpers

    package static func summaryGenerationInstructions(
        generationSettings: SummaryGenerationSettings,
        userProfile: String? = nil
    ) -> String {
        // 旧テンプレートの選択にかかわらず既定値を使う。
        var sections = [
            AppPreferences.defaultSummaryPrompt,
            inputTrustInstruction,
        ]
        if let profile = UserProfile.prompt(userProfile) {
            sections.append(profile)
        }
        if let instructions = generationSettings.customInstructions?.nilIfBlank {
            sections.append("# User's custom instructions for summary generation\n" + instructions)
        }
        sections.append("# Detail Level\n\(generationSettings.detailLevelInstruction)")
        sections.append("# Language\nWrite the summary in \(generationSettings.languageDisplayName).")
        return sections.joined(separator: "\n\n") + structuredInstruction
    }

    private static func appendUniqueTags(_ candidates: [String], to tags: inout [String]) {
        for candidate in candidates {
            guard let tag = normalizedTag(candidate), !tags.contains(tag) else { continue }
            tags.append(tag)
        }
    }

    private static func normalizedTag(_ candidate: String) -> String? {
        var normalized = ""
        var lastWasSeparator = false

        for scalar in candidate.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().unicodeScalars {
            if tagAllowedCharacters.contains(scalar) {
                normalized.unicodeScalars.append(scalar)
                lastWasSeparator = false
            } else if !lastWasSeparator {
                normalized.append("_")
                lastWasSeparator = true
            }
        }

        let tag = normalized.trimmingCharacters(in: tagTrimCharacters)
        guard tag.contains(where: { !$0.isNumber }) else { return nil }
        return tag
    }

}

private extension SummaryText {
    package func withFallbackTranscriptRef(_ ref: TranscriptReference) -> SummaryText {
        SummaryText(text, transcriptRef: transcriptRef ?? ref)
    }
}
