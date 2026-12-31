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

/// Thread-safe FIFO queue of serialized event payloads waiting to be drained by Blood.
public final class BSKEventQueue: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [Data] = []

    public init() {}

    public var isEmpty: Bool {
        lock.lock()
        defer { lock.unlock() }
        return items.isEmpty
    }

    public var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return items.count
    }

    public func push(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.lock()
        items.append(data)
        lock.unlock()
    }

    public func pushEvent(_ event: BSKEvent) {
        push(BSKWire.encode(event))
    }

    public func peekLength() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        guard let first = items.first else { return 0 }
        return UInt64(first.count)
    }

    public func popData(expectedLength: Int) -> Data? {
        lock.lock()
        defer { lock.unlock() }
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
        lock.lock()
        items.removeAll()
        lock.unlock()
    }
}

/// Shared non-isolated event queue backing `BSKHost.shared.queue` so background threads
/// (e.g. `bsk_spawn_async`) can enqueue completion events safely before waking the main runloop.
internal let bskSharedEventQueue = BSKEventQueue()
