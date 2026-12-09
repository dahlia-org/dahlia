import DahliaDomain
import DahliaFoundation
import Foundation
@testable import DahliaMCPServerLib

#if canImport(Testing)
    extension DahliaMCPServer {
        func handleInternalTestLine(_ line: String) -> String? {
            guard var envelope = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  var params = envelope["params"] as? [String: Any],
                  envelope["method"] as? String == "tools/call" else { return handleLine(line) }
            if let arguments = params["arguments"], !(arguments is [String: Any]) { return handleLine(line) }
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            var publicArguments = (try? PublicIDWire.transform(arguments, shape: "mcpInput", direction: .encode)) as? [String: Any] ?? arguments
            if let ids = arguments["meeting_ids"] as? [String] {
                // get_meetings decodes each ID itself; anything that is not a UUID stays as sent.
                publicArguments["meeting_ids"] = ids.map { UUID(uuidString: $0).map { TypeID.encode($0, as: .meeting) } ?? $0 }
            }
            params["arguments"] = publicArguments
            envelope["params"] = params
            guard let data = try? JSONSerialization.data(withJSONObject: envelope),
                  let result = handleLine(String(decoding: data, as: UTF8.self)) else { return nil }
            guard var response = try? JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any],
                  var toolResult = response["result"] as? [String: Any],
                  let publicBody = toolResult["structuredContent"],
                  var internalBody = try? PublicIDWire.transform(publicBody, shape: "mcpResult", direction: .decode)
            else { return result }
            if params["name"] as? String == "get_meetings", var object = internalBody as? [String: Any],
               let meetings = (publicBody as? [String: Any])?["meetings"],
               let decoded = try? PublicIDWire.transform(meetings, shape: "array:mcpResult", direction: .decode) {
                object["meetings"] = decoded
                internalBody = object
            }
            let body = restoreCasing(internalBody, original: publicBody)
            toolResult["structuredContent"] = body
            if var content = toolResult["content"] as? [[String: Any]], !content.isEmpty,
               let bytes = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]) {
                content[0]["text"] = String(decoding: bytes, as: UTF8.self)
                toolResult["content"] = content
            }
            response["result"] = toolResult
            return (try? JSONSerialization.data(withJSONObject: response)).map { String(decoding: $0, as: UTF8.self) }
        }

        private func restoreCasing(_ value: Any, original: Any) -> Any {
            if let string = value as? String, string != original as? String, UUID(uuidString: string) != nil { return string.uppercased() }
            if let object = value as? [String: Any], let source = original as? [String: Any] {
                return object.reduce(into: [String: Any]()) { result, entry in
                    result[entry.key] = restoreCasing(entry.value, original: source[entry.key] ?? NSNull())
                }
            }
            if let array = value as? [Any], let source = original as? [Any] { return zip(array, source).map { restoreCasing($0, original: $1) } }
            return value
        }
    }
#endif
