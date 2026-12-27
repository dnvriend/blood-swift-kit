import Foundation

/// Standard event envelope matching `blood_swift_kit.EventEnvelope` on the Blood side.
public struct BSKEvent: Codable, Sendable, Equatable {
    public var action: String
    public var value: String
    public var number: Int64

    public init(action: String, value: String = "", number: Int64 = 0) {
        self.action = action
        self.value = value
        self.number = number
    }
}

/// Wire encoding/decoding helpers for Blood <-> Swift payloads.
public enum BSKWire {
    private static let encoder: JSONEncoder = {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        return enc
    }()

    private static let decoder = JSONDecoder()

    public static func encode<T: Encodable>(_ value: T) -> Data {
        (try? encoder.encode(value)) ?? Data()
    }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try decoder.decode(type, from: data)
    }

    public static func decodeJSONObject(from data: Data) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: data, options: [])) as? [String: Any] ?? [:]
    }
}

/// FIFO queue of serialized event payloads waiting to be drained by Blood.
public final class BSKEventQueue {
    private var items: [Data] = []

    public init() {}

    public var isEmpty: Bool { items.isEmpty }
    public var count: Int { items.count }

    public func push(_ data: Data) {
        guard !data.isEmpty else { return }
        items.append(data)
    }

    public func pushEvent(_ event: BSKEvent) {
        push(BSKWire.encode(event))
    }

    public func peekLength() -> UInt64 {
        guard let first = items.first else { return 0 }
        return UInt64(first.count)
    }

    public func popData(expectedLength: Int) -> Data? {
        guard let first = items.first, first.count == expectedLength else { return nil }
        items.removeFirst()
        return first
    }

    public func pop(into buffer: UnsafeMutablePointer<UInt8>, length: Int) -> Bool {
        guard let first = popData(expectedLength: length) else { return false }
        first.copyBytes(to: buffer, count: length)
        return true
    }

    public func clear() {
        items.removeAll()
    }
}
