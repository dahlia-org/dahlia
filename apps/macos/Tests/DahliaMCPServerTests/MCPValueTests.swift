#if canImport(Testing)
    import Foundation
    import Testing
    @testable import DahliaMCPServerLib

    struct MCPValueTests {
        @Test(arguments: ["9007199254740993", "9223372036854775807", "-9223372036854775808", "0.125"])
        func preservesJSONNumbersAcrossRoundTrip(number: String) throws {
            let value = try JSONDecoder().decode(MCPValue.self, from: Data(number.utf8))
            #expect(try String(decoding: value.data(), as: UTF8.self) == number)
        }

        @Test
        func booleansAndFractionalNumbersCannotBecomeIntegerArguments() throws {
            #expect(MCPValue.bool(true).intValue == nil)
            #expect(try MCPValue.number(#require(Decimal(string: "1.5"))).intValue == nil)
            #expect(try MCPValue.number(#require(Decimal(string: "9223372036854775808"))).intValue == nil)
            #expect(MCPValue.number(Decimal(42)).intValue == 42)
        }
    }
#endif
