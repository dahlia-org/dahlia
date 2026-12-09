#if canImport(Testing)
    import DahliaAI
    import DahliaFoundation
    import Testing

    struct PiBridgeRegistryTests {
        @Test
        func missingHandlersDenyApprovalAndRejectUnknownMethods() async throws {
            let registry = PiBridgeRegistry(handlers: [:])
            #expect(try await registry.handle("approval", .null) == .string("decline"))
            #expect(try await registry.handle("approvalMode", .null) == .string("ask"))
            #expect(try await registry.handle("reviewModel", .null) == .string(""))
            await #expect(throws: PiRuntimeError.invalidProtocolResponse) {
                try await registry.handle("unregistered_method", .null)
            }
        }

        @Test(arguments: PiBridgeMethod.allCases)
        func everyWireMethodReachesOnlyItsRegisteredDomain(_ method: PiBridgeMethod) async throws {
            let payload = JSONValue.string("request")
            let registry = PiBridgeRegistry(handlers: [method.domain: { received, value in
                #expect(received == method)
                #expect(value == payload)
                return .string(received.rawValue)
            }])
            #expect(try await registry.handle(method.rawValue, payload) == .string(method.rawValue))
        }
    }
#endif
