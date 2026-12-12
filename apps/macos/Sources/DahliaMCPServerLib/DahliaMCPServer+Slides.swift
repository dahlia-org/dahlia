import DahliaDomain
import DahliaFoundation
import Foundation

extension DahliaMCPServer {
    func executeSlidesTool(named name: String, arguments: [String: MCPValue]) throws -> [String: MCPValue] {
        switch name {
        case "list_slides":
            let limit = try integer(arguments, key: "limit") ?? 50
            guard (1 ... SlidesArtifact.maximumListLimit).contains(limit) else {
                throw MeetingAccessError.invalidLimit(maximum: SlidesArtifact.maximumListLimit)
            }
            let artifacts = try store.listSlides(meetingID: optionalUUID(arguments, key: "meeting_id"), limit: limit)
            return try structuredResult(["artifacts": MCPValue(artifacts.map { artifact in
                [
                    "artifact_id": MCPValue(artifact.id.uuidString.lowercased()),
                    "title": MCPValue(artifact.title),
                    "page_count": MCPValue(artifact.pageCount),
                    "meeting_ids": MCPValue(artifact.meetingIDs.map { $0.uuidString.lowercased() }),
                    "updated_at": MCPValue(ISO8601DateFormatter().string(from: artifact.updatedAt)),
                    "slides_url": MCPValue(SlidesLink.url(artifactID: artifact.id).absoluteString),
                ] as [String: MCPValue]
            })])
        case "get_slides":
            let pageIDs = try (arguments["page_ids"]?.arrayValue ?? []).map { value in
                guard let string = value.stringValue, let id = UUID(uuidString: string) else { throw ParameterError("page_ids must be page TypeIDs") }
                return id
            }
            return try structuredResult(slidesObject(store.slides(artifactID: requiredUUID(arguments, key: "artifact_id"), pageIDs: pageIDs)))
        case "get_slides_image":
            let formatName = try string(arguments, key: "format") ?? CanvasImageRenderer.Format.webp.rawValue
            guard let format = CanvasImageRenderer.Format(rawValue: formatName) else {
                throw ParameterError("format must be one of \(CanvasImageRenderer.Format.allCases.map(\.rawValue))")
            }
            let artifactID = try requiredUUID(arguments, key: "artifact_id"), pageID = try requiredUUID(arguments, key: "page_id")
            // The whole deck builds, so page numbers and links match the window.
            let state = try store.slides(artifactID: artifactID, pageIDs: nil)
            guard let index = state.pages.firstIndex(where: { $0.id == pageID }) else {
                throw SlidesNotationError(message: "page_id: no page of this artifact has this id")
            }
            let image = try SlidesImageRenderer.renderBlocking(state, pageIndex: index, format: format, pageURL: slidesPageURL)
            let object: [String: MCPValue] = [
                "artifact_id": MCPValue(artifactID.uuidString.lowercased()), "page_id": MCPValue(pageID.uuidString.lowercased()),
                "revision": MCPValue(state.revision),
                "width": MCPValue(image.width), "height": MCPValue(image.height), "scale": MCPValue(image.scale),
                "mime_type": MCPValue(image.mimeType),
            ]
            return try structuredResult(object, image: image)
        case "update_slides":
            guard let operations = arguments["operations"]?.arrayValue, !operations.isEmpty else {
                throw ParameterError("operations must be a non-empty array")
            }
            // Bounded before the write transaction, so a large update never holds the database the recording also writes.
            let data = try MCPValue.array(operations).data()
            guard data.count <= MeetingCanvas.maximumBytes else {
                throw ParameterError("operations must be at most \(MeetingCanvas.maximumBytes) bytes; split the update")
            }
            let result = try store.updateSlides(
                artifactID: optionalUUID(arguments, key: "artifact_id"),
                meetingID: optionalUUID(arguments, key: "meeting_id"),
                operations: JSONDecoder().decode([DahliaFoundation.JSONValue].self, from: data)
            )
            var object = slidesObject(result.state)
            object["inserted_page_ids"] = MCPValue(result.insertedPageIDs.map { $0.uuidString.lowercased() })
            object["broken_links"] = MCPValue(result.brokenLinks.map { ["page_id": $0.pageID.uuidString.lowercased(), "target": $0.target] })
            return try structuredResult(object)
        default:
            throw ParameterError("Unknown tool: \(name)")
        }
    }

    /// Built by hand: the snake_case encoder would rename the pages' own keys.
    private func slidesObject(_ state: SlidesArtifactState) -> [String: MCPValue] {
        [
            "artifact_id": MCPValue(state.id.uuidString.lowercased()),
            "title": MCPValue(state.title),
            "header": MCPValue(Self.foundationValue(state.header)),
            "revision": MCPValue(state.revision),
            "pages": MCPValue(state.pages.map { page in
                var object: [String: MCPValue] = ["page_id": MCPValue(page.id.uuidString.lowercased()), "revision": MCPValue(page.revision)]
                if let body = page.body { object["body"] = Self.foundationValue(body) }
                return object
            }),
            "meeting_ids": MCPValue(state.meetingIDs.map { $0.uuidString.lowercased() }),
            "slides_url": MCPValue(SlidesLink.url(artifactID: state.id).absoluteString),
        ]
    }

    private static func foundationValue(_ value: JSONValue) -> MCPValue {
        switch value {
        case let .object(object): .object(object.mapValues(foundationValue))
        case let .array(array): .array(array.map(foundationValue))
        case let .string(string): .string(string)
        case let .number(number): MCPValue(number)
        case let .bool(bool): .bool(bool)
        case .null: MCPValue.null
        }
    }
}
