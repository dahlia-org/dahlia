import Foundation

/// The OTLP signals the OTel collector forwards.
enum OTLPSignal: String, CaseIterable, Sendable {
    case traces
    case logs
    case metrics
}

/// Writes the few OTLP/protobuf messages the app itself sends (opentelemetry-proto v1): log records and cumulative
/// integer sums. Two serialized requests of one signal concatenate into one request, as protobuf merges repeated fields.
enum OTLPProtobuf {
    struct LogRecord: Equatable, Sendable {
        var timeUnixNano: UInt64
        /// OTLP severity: 9 INFO, 10 INFO2 (notice), 17 ERROR.
        var severityNumber: Int
        var severityText: String
        var body: String
        var attributes: [String: String]
    }

    struct SumPoint: Equatable, Sendable {
        var name: String
        var unit: String
        var attributes: [String: String]
        var value: Int64
    }

    static let scopeName = "dahlia-desktop"

    /// An `ExportLogsServiceRequest`.
    static func logs(_ records: [LogRecord], resource: [String: String]) -> Data {
        let body = records.reduce(into: Data()) { data, record in
            var message = Data()
            message.fixed64(1, record.timeUnixNano)
            message.varint(2, UInt64(record.severityNumber))
            message.string(3, record.severityText)
            message.message(5, anyValue(record.body))
            for attribute in keyValues(record.attributes) {
                message.message(6, attribute)
            }
            message.fixed64(11, record.timeUnixNano)
            data.message(2, message)
        }
        return request(resource: resource, scoped: body)
    }

    /// An `ExportMetricsServiceRequest` of monotonic cumulative sums, one data point each.
    static func sums(_ points: [SumPoint], start: UInt64, time: UInt64, resource: [String: String]) -> Data {
        let body = points.reduce(into: Data()) { data, point in
            var dataPoint = Data()
            dataPoint.fixed64(2, start)
            dataPoint.fixed64(3, time)
            dataPoint.fixed64(6, UInt64(bitPattern: point.value))
            for attribute in keyValues(point.attributes) {
                dataPoint.message(7, attribute)
            }
            var sum = Data()
            sum.message(1, dataPoint)
            sum.varint(2, 2) // AGGREGATION_TEMPORALITY_CUMULATIVE
            sum.varint(3, 1)
            var metric = Data()
            metric.string(1, point.name)
            metric.string(3, point.unit)
            metric.message(7, sum)
            data.message(2, metric)
        }
        return request(resource: resource, scoped: body)
    }

    /// `Resource` (1) and one `Scope*` (2) holding `items`, inside the request's single repeated field (1).
    private static func request(resource: [String: String], scoped items: Data) -> Data {
        var resourceMessage = Data()
        for attribute in keyValues(resource) {
            resourceMessage.message(1, attribute)
        }
        var scope = Data()
        scope.string(1, scopeName)
        var scoped = Data()
        scoped.message(1, scope)
        scoped.append(items)
        var resourceItems = Data()
        resourceItems.message(1, resourceMessage)
        resourceItems.message(2, scoped)
        var request = Data()
        request.message(1, resourceItems)
        return request
    }

    private static func keyValues(_ attributes: [String: String]) -> [Data] {
        attributes.sorted { $0.key < $1.key }.map { key, value in
            var pair = Data()
            pair.string(1, key)
            pair.message(2, anyValue(value))
            return pair
        }
    }

    private static func anyValue(_ value: String) -> Data {
        var data = Data()
        data.string(1, value)
        return data
    }
}

private extension Data {
    mutating func rawVarint(_ value: UInt64) {
        var value = value
        repeat {
            let byte = UInt8(value & 0x7F)
            value >>= 7
            append(value == 0 ? byte : byte | 0x80)
        } while value != 0
    }

    mutating func key(_ field: Int, _ wireType: UInt64) {
        rawVarint(UInt64(field) << 3 | wireType)
    }

    mutating func varint(_ field: Int, _ value: UInt64) {
        key(field, 0)
        rawVarint(value)
    }

    mutating func fixed64(_ field: Int, _ value: UInt64) {
        key(field, 1)
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    mutating func message(_ field: Int, _ value: Data) {
        key(field, 2)
        rawVarint(UInt64(value.count))
        append(value)
    }

    mutating func string(_ field: Int, _ value: String) {
        message(field, Data(value.utf8))
    }
}
