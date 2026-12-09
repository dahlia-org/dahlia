import DahliaFoundation
import Foundation
import JavaScriptCore
import Security

/// Wire budgets shared with Server documents/core.ts and documents/model.ts.
package enum DocumentLimits {
    package static let stateBytes = 8 * 1024 * 1024
    package static let encodedUpdateBytes = ((stateBytes + 2) / 3) * 4
}

package struct DocumentBlock: Codable, Sendable, Equatable {
    package var id: String
    package var type: String
    package var text: String

    package init(id: String, type: String, text: String) {
        self.id = id
        self.type = type
        self.text = text
    }
}

package struct DocumentCoreResult: Codable, Sendable {
    package struct Projection: Codable, Sendable {
        package var text: String
        package var blocks: [DocumentBlock]

        package init(text: String, blocks: [DocumentBlock]) {
            self.text = text
            self.blocks = blocks
        }
    }

    package var checkpoint: String
    package var vector: String
    package var update: String
    package var projection: Projection
    package var removed: [DocumentBlock]
    package var purged: Bool?
    package var changed: Bool?
    package var runtimeThrough: Int64?
    package struct Batch: Codable, Sendable {
        package var update: String?
        package var through: Int64?

        package init(update: String? = nil, through: Int64? = nil) {
            self.update = update
            self.through = through
        }
    }

    package var batch: Batch?

    package init(
        checkpoint: String,
        vector: String,
        update: String,
        projection: Projection,
        removed: [DocumentBlock],
        purged: Bool? = nil,
        changed: Bool? = nil,
        runtimeThrough: Int64? = nil,
        batch: Batch? = nil
    ) {
        self.checkpoint = checkpoint
        self.vector = vector
        self.update = update
        self.projection = projection
        self.removed = removed
        self.purged = purged
        self.changed = changed
        self.runtimeThrough = runtimeThrough
        self.batch = batch
    }
}

package struct DocumentCoreCommand: Encodable, Sendable {
    package struct Pending: Encodable, Sendable {
        package var sequence: Int64
        package var update: String

        package init(sequence: Int64, update: String) {
            self.sequence = sequence
            self.update = update
        }
    }

    package struct Runtime: Encodable, Sendable {
        package var key: String
        package var baseline: String
        package var entries: [Pending]
        package var recoveryThrough: Int64?
        package var after: Int64?
        package var prerequisites: [String]?
        package var draft: String?
        package var action: String?

        package init(
            key: String,
            baseline: String,
            entries: [Pending],
            recoveryThrough: Int64? = nil,
            after: Int64? = nil,
            prerequisites: [String]? = nil,
            draft: String? = nil,
            action: String? = nil
        ) {
            self.key = key
            self.baseline = baseline
            self.entries = entries
            self.recoveryThrough = recoveryThrough
            self.after = after
            self.prerequisites = prerequisites
            self.draft = draft
            self.action = action
        }
    }

    package var pending: [Pending]?
    package var checkpoint: String?
    package var updates: [String]?
    package var text: String?
    package var vector: String?
    package var purgeBefore: Double?
    package var local: Bool?
    package var lightweight: Bool?
    package var sending: Bool?
    package var runtime: Runtime?

    package init(
        pending: [Pending]? = nil,
        checkpoint: String? = nil,
        updates: [String]? = nil,
        text: String? = nil,
        vector: String? = nil,
        purgeBefore: Double? = nil,
        local: Bool? = nil,
        lightweight: Bool? = nil,
        sending: Bool? = nil,
        runtime: Runtime? = nil
    ) {
        self.pending = pending
        self.checkpoint = checkpoint
        self.updates = updates
        self.text = text
        self.vector = vector
        self.purgeBefore = purgeBefore
        self.local = local
        self.lightweight = lightweight
        self.sending = sending
        self.runtime = runtime
    }
}

package enum DocumentCoreError: LocalizedError {
    case unavailable, invalidCommand, failed, unsupportedSchema, tooLarge, privateDataRequiresLocalCopy, editPreservedPrivately
    package var errorDescription: String? {
        switch self {
        case .privateDataRequiresLocalCopy: L10n.documentKeepLocal
        case .unsupportedSchema: L10n.documentUnsupportedSchema
        case .tooLarge: L10n.documentTooLarge
        default: L10n.documentSaveFailed
        }
    }
}

/// The condition protects the mailbox only. JSContext/JSValue are created, used, and destroyed on one Thread.
package final class DocumentCoreWorker: @unchecked Sendable {
    private struct Work: Sendable {
        package var command: String
        package var continuation: CheckedContinuation<String, any Error>

        package init(command: String, continuation: CheckedContinuation<String, any Error>) {
            self.command = command
            self.continuation = continuation
        }
    }

    private let condition = NSCondition()
    private var mailbox: [Work] = []
    private var stopped = false
    private var thread: Thread?

    private let scriptURL: URL?

    package init(scriptURL: URL?) {
        self.scriptURL = scriptURL
        let thread = Thread { [weak self] in self?.run() }
        thread.name = "Dahlia.Documents"
        thread.qualityOfService = .utility
        self.thread = thread
        thread.start()
    }

    package func process(_ command: DocumentCoreCommand) async throws -> DocumentCoreResult {
        let json = try String(decoding: JSONEncoder().encode(command), as: UTF8.self)
        let result: String = try await withCheckedThrowingContinuation { continuation in
            condition.lock()
            if stopped {
                condition.unlock()
                continuation.resume(throwing: DocumentCoreError.unavailable)
                return
            }
            mailbox.append(Work(command: json, continuation: continuation))
            condition.signal()
            condition.unlock()
        }
        return try JSONDecoder().decode(DocumentCoreResult.self, from: Data(result.utf8))
    }

    package func stop() {
        condition.lock()
        stopped = true
        condition.signal()
        condition.unlock()
    }

    private func run() {
        let initialization = ApplicationDiagnostics.performance.beginInterval("DocumentCoreInitialization")
        let context = JSContext()!
        let random: @convention(block) (Int) -> [UInt8]? = { count in
            guard (0 ... 65536).contains(count) else { return nil }
            var bytes = [UInt8](repeating: 0, count: count)
            guard SecRandomCopyBytes(kSecRandomDefault, count, &bytes) == errSecSuccess else { return nil }
            return bytes
        }
        let encode: @convention(block) (String) -> [UInt8] = { Array($0.utf8) }
        let decode: @convention(block) ([UInt8]) -> String? = { String(bytes: $0, encoding: .utf8) }
        context.setObject(random, forKeyedSubscript: "hostRandom" as NSString)
        context.setObject(encode, forKeyedSubscript: "hostEncode" as NSString)
        context.setObject(decode, forKeyedSubscript: "hostDecode" as NSString)
        context.evaluateScript("""
        globalThis.crypto = {
          getRandomValues(array) {
            const bytes = hostRandom(array.byteLength);
            if (!bytes) throw new Error('random_unavailable');
            new Uint8Array(array.buffer, array.byteOffset, array.byteLength).set(bytes);
            return array;
          },
          randomUUID() {
            const bytes = this.getRandomValues(new Uint8Array(16));
            bytes[6] = (bytes[6] & 15) | 64; bytes[8] = (bytes[8] & 63) | 128;
            const hex = Array.from(bytes, b => b.toString(16).padStart(2, '0')).join('');
            return hex.slice(0,8)+'-'+hex.slice(8,12)+'-'+hex.slice(12,16)+'-'+hex.slice(16,20)+'-'+hex.slice(20);
          }
        };
        globalThis.TextEncoder = class {
          encode(text) { return new Uint8Array(hostEncode(text)); }
          encodeInto(text, destination) {
            const bytes = this.encode(text);
            if (bytes.length > destination.length) throw new Error('encoding_capacity');
            destination.set(bytes); return {read:text.length,written:bytes.length};
          }
        };
        globalThis.TextDecoder = class {
          decode(bytes) {
            const text = hostDecode(Array.from(bytes || []));
            if (text == null) throw new Error("invalid_utf8");
            return text;
          }
        };
        globalThis.console = { log(){}, warn(){}, error(){} };
        """)
        if let url = scriptURL,
           let source = try? String(contentsOf: url, encoding: .utf8) {
            context.evaluateScript(source)
        }
        let entry = context.objectForKeyedSubscript("DahliaDocuments")?.objectForKeyedSubscript("run")
        ApplicationDiagnostics.performance.endInterval("DocumentCoreInitialization", initialization)
        while true {
            condition.lock()
            while mailbox.isEmpty, !stopped {
                condition.wait()
            }
            if mailbox.isEmpty, stopped { condition.unlock()
                break
            }
            let work = mailbox.removeFirst()
            condition.unlock()
            autoreleasepool {
                context.exception = nil
                if let result = entry?.call(withArguments: [work.command]), context.exception == nil, let value = result.toString() {
                    work.continuation.resume(returning: value)
                } else {
                    let message = context.exception?.toString() ?? ""
                    let error: DocumentCoreError = message.contains("document_runtime_unavailable") ? .unavailable
                        : message.contains("unsupported_document_schema") ? .unsupportedSchema
                        : message.contains("document_too_large") ? .tooLarge : .failed
                    work.continuation.resume(throwing: error)
                }
            }
        }
    }
}
