import DahliaStorage
@testable import DahliaDomain
@testable import DahliaUI
#if canImport(Testing)
    import DahliaFoundation
    import Darwin
    import Foundation
    import GRDB
    import Synchronization
    import Testing
    @testable import Dahlia

    /// Socket reads must not occupy the cooperative executor needed by the server's async resolver.
    func withBrokerClientThread<Value: Sendable>(_ operation: @escaping @Sendable () throws -> Value) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            Thread { continuation.resume(with: Result { try operation() }) }.start()
        }
    }

    func brokerTestExecutableURL() -> URL {
        var path = [CChar](repeating: 0, count: Int(PATH_MAX))
        let count = proc_pidpath(getpid(), &path, UInt32(path.count))
        return URL(filePath: String(decoding: path.prefix(Int(count)).map { UInt8(bitPattern: $0) }, as: UTF8.self))
    }

    /// Deliberately ignores cancellation so a timed-out request still occupies its resolver slot.
    private actor BrokerResolutionGate {
        private var isOpen = false
        private var waiters: [CheckedContinuation<Void, Never>] = []

        func wait() async {
            guard !isOpen else { return }
            await withCheckedContinuation { waiters.append($0) }
        }

        func release() {
            isOpen = true
            let pending = waiters
            waiters.removeAll()
            for waiter in pending {
                waiter.resume()
            }
        }
    }

    @MainActor
    struct DahliaImageBrokerTests {
        @Test
        func transfersBinaryImagesAndRejectsUntrustedExecutables() async throws {
            let root = URL(filePath: "/tmp/dahlia-image-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            let socket = root.appending(path: "image.sock")
            let request = DahliaImageBrokerProtocol.Request(workspaceId: .v7(), meetingId: .v7(), screenshotId: .v7())
            let bytes = Data(repeating: 0xAB, count: 128 * 1024)
            let broker = DahliaImageBrokerServer(helperURL: brokerTestExecutableURL()) { _ in bytes }
            try broker.start(socketURL: socket)
            defer { broker.stop() }
            let received = try await withBrokerClientThread {
                try DahliaImageBrokerProtocol.requestImage(request, socketURL: socket)
            }
            #expect(received == bytes)
            broker.stop()
            #expect(!FileManager.default.fileExists(atPath: socket.path))
            let called = Mutex(false)
            let denied = DahliaImageBrokerServer(helperURL: root.appending(path: "different-helper")) { _ in
                called.withLock { $0 = true }
                return bytes
            }
            try denied.start(socketURL: socket)
            defer { denied.stop() }
            await #expect(throws: (any Error).self) {
                try await withBrokerClientThread {
                    try DahliaImageBrokerProtocol.requestImage(request, socketURL: socket)
                }
            }
            #expect(!called.withLock { $0 })
        }

        @Test
        func databaseResolverRejectsCrossWorkspaceRequests() async throws {
            let root = URL(filePath: "/tmp/dahlia-image-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            let socket = root.appending(path: "image.sock")
            let db = try AppDatabaseManager(path: ":memory:")
            let workspace = WorkspaceRecord(id: .v7(), path: nil, name: "Fixture", createdAt: .now, lastOpenedAt: .now)
            let meeting = MeetingRecord(id: .v7(), workspaceId: workspace.id, projectId: nil, name: "Fixture", createdAt: .now, updatedAt: .now)
            let imageId = UUID.v7()
            try await db.dbQueue.write { db in
                try workspace.insert(db)
                try meeting.insert(db)
                try MeetingScreenshotRecord(
                    id: imageId,
                    meetingId: meeting.id,
                    capturedAt: .now,
                    imageData: Data([1, 2, 3]),
                    mimeType: "image/png"
                ).insertLegacyForTesting(db)
            }
            let broker = DahliaImageBrokerServer(dbQueue: db.dbQueue, helperURL: brokerTestExecutableURL())
            try broker.start(socketURL: socket)
            defer { broker.stop() }
            let valid = DahliaImageBrokerProtocol.Request(workspaceId: workspace.id, meetingId: meeting.id, screenshotId: imageId)
            #expect(try await withBrokerClientThread { try DahliaImageBrokerProtocol.requestImage(valid, socketURL: socket) } == Data([1, 2, 3]))
            let invalid = DahliaImageBrokerProtocol.Request(workspaceId: .v7(), meetingId: meeting.id, screenshotId: imageId)
            await #expect(throws: (any Error).self) {
                try await withBrokerClientThread { try DahliaImageBrokerProtocol.requestImage(invalid, socketURL: socket) }
            }
        }

        @Test(.timeLimit(.minutes(1)))
        func textRetrievalCanOutlastTheImageDeadline() async throws {
            let root = URL(filePath: "/tmp/dahlia-text-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            let socket = root.appending(path: "text.sock")
            let pages = Mutex(0)
            let broker = DahliaImageBrokerServer(helperURL: brokerTestExecutableURL(), imageDeadline: .milliseconds(500)) { _ in
                // Simulated healthy page latency; the aggregate exceeds both image IPC deadlines.
                for _ in 0 ..< 3 {
                    try await Task.sleep(for: .milliseconds(600))
                    pages.withLock { $0 += 1 }
                }
                return Data("complete transcript".utf8)
            }
            try broker.start(socketURL: socket)
            defer { broker.stop() }
            let request = DahliaImageBrokerProtocol.Request(workspaceId: .v7(), text: .init(operation: .transcript, meetingId: .v7()))
            let data = try await withBrokerClientThread {
                try DahliaImageBrokerProtocol.requestImage(request, socketURL: socket, imageTimeout: 1)
            }
            #expect(data == Data("complete transcript".utf8))
            #expect(pages.withLock { $0 } == 3)
        }

        @Test(.timeLimit(.minutes(1)), arguments: [false, true])
        func stoppingBrokerCancelsItsInFlightRetrieval(text: Bool) async throws {
            let root = URL(filePath: "/tmp/dahlia-image-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            let socket = root.appending(path: "image.sock")
            let (events, continuation) = AsyncStream.makeStream(of: String.self)
            let broker = DahliaImageBrokerServer(helperURL: brokerTestExecutableURL()) { _ in
                continuation.yield("started")
                do {
                    // Stand in for a suspended network read; only cancellation completes it.
                    try await Task.sleep(for: .seconds(300))
                } catch {
                    continuation.yield("cancelled")
                    throw error
                }
                return Data([1])
            }
            try broker.start(socketURL: socket)
            let request = text
                ? DahliaImageBrokerProtocol.Request(workspaceId: .v7(), text: .init(operation: .transcript, meetingId: .v7()))
                : DahliaImageBrokerProtocol.Request(workspaceId: .v7(), meetingId: .v7(), screenshotId: .v7())
            let client = Task { try await withBrokerClientThread { try DahliaImageBrokerProtocol.requestImage(request, socketURL: socket) } }
            var iterator = events.makeAsyncIterator()
            #expect(await iterator.next() == "started")
            broker.stop()
            #expect(await iterator.next() == "cancelled")
            await #expect(throws: (any Error).self) { try await client.value }
        }

        @Test(.timeLimit(.minutes(1)))
        func timedOutResolversKeepTheirAdmissionSlotsUntilTheyFinish() async throws {
            let root = URL(filePath: "/tmp/dahlia-image-bound-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            let socket = root.appending(path: "image.sock")
            let gate = BrokerResolutionGate()
            let starts = Mutex(0)
            let (events, continuation) = AsyncStream.makeStream(of: Int.self)
            defer { continuation.finish() }
            let broker = DahliaImageBrokerServer(helperURL: brokerTestExecutableURL(), imageDeadline: .milliseconds(30)) { _ in
                let ordinal = starts.withLock { $0 += 1
                    return $0
                }
                continuation.yield(ordinal)
                await gate.wait()
                return Data([1])
            }
            try broker.start(socketURL: socket)
            defer { broker.stop() }
            let request = DahliaImageBrokerProtocol.Request(workspaceId: .v7(), meetingId: .v7(), screenshotId: .v7())
            var iterator = events.makeAsyncIterator()
            for ordinal in 1 ... 2 {
                let client = Task {
                    try await withBrokerClientThread { try DahliaImageBrokerProtocol.requestImage(request, socketURL: socket) }
                }
                #expect(await iterator.next() == ordinal)
                await #expect(throws: (any Error).self) { try await client.value }
            }
            await #expect(throws: (any Error).self) {
                try await withBrokerClientThread { try DahliaImageBrokerProtocol.requestImage(request, socketURL: socket) }
            }
            #expect(starts.withLock { $0 } == 2)
            await gate.release()
            await broker.stopAndWait()
        }

        @Test(arguments: ["offline", "authorizationRequired", "incomplete"])
        func textErrorsPreserveTheirMeaningAcrossBroker(code: String) async throws {
            let root = URL(filePath: "/tmp/dahlia-text-errors-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            let socket = root.appending(path: "text.sock")
            let broker = DahliaImageBrokerServer(helperURL: brokerTestExecutableURL()) { _ in
                if code == "offline" { throw URLError(.notConnectedToInternet) }
                if code == "authorizationRequired" { throw TextContentError.authorizationRequired }
                throw TextContentError.incomplete
            }
            try broker.start(socketURL: socket)
            let request = DahliaImageBrokerProtocol.Request(workspaceId: .v7(), text: .init(operation: .transcript, meetingId: .v7()))
            let expected = try #require(TextContentError(rawValue: code))
            await #expect(throws: expected) {
                try await withBrokerClientThread { try DahliaImageBrokerProtocol.requestImage(request, socketURL: socket) }
            }
            broker.stop()
            await #expect(throws: TextContentError.unavailable) {
                try await withBrokerClientThread { try DahliaImageBrokerProtocol.requestImage(request, socketURL: socket) }
            }
        }

    }
#endif
