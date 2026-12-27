import Foundation
import Testing
@testable import BloodSwiftKit

@Suite("BloodSwiftKit Runtime")
struct BloodSwiftKitTests {
    @Test("Version returns packed 0.2.0")
    func versionCheck() {
        #expect(bsk_version() == 0x000200)
    }

    @Test("BSKWindow decodes declarative SwiftUI tree from Blood JSON")
    func viewTreeDecode() throws {
        let tree = BSKWindow(
            app_name: "Demo",
            title: "Counter",
            root: BSKNode(kind: "vstack", spacing: 12, padding: 16, children: [
                BSKNode(kind: "heading", label: "Hello Blood"),
                BSKNode(kind: "button", label: "+1", action: "inc"),
            ])
        )
        let data = BSKWire.encode(tree)
        let decoded = try BSKWire.decode(BSKWindow.self, from: data)
        #expect(decoded == tree)
        #expect(decoded.root.children.count == 2)
    }

    @Test("Event queue round-trips encoded events in FIFO order")
    func eventQueueRoundTrip() throws {
        let queue = BSKEventQueue()
        #expect(queue.isEmpty)
        #expect(queue.peekLength() == 0)

        queue.pushEvent(BSKEvent(action: "increment", value: "btn", number: 42))
        queue.pushEvent(BSKEvent(action: "quit", value: "", number: 0))
        #expect(queue.count == 2)

        let len1 = Int(queue.peekLength())
        #expect(len1 > 0)
        var buf1 = [UInt8](repeating: 0, count: len1)
        let ok1 = buf1.withUnsafeMutableBufferPointer { ptr in
            queue.pop(into: ptr.baseAddress!, length: len1)
        }
        #expect(ok1)
        let decoded1 = try BSKWire.decode(BSKEvent.self, from: Data(buf1))
        #expect(decoded1 == BSKEvent(action: "increment", value: "btn", number: 42))

        let len2 = Int(queue.peekLength())
        var buf2 = [UInt8](repeating: 0, count: len2)
        let ok2 = buf2.withUnsafeMutableBufferPointer { ptr in
            queue.pop(into: ptr.baseAddress!, length: len2)
        }
        #expect(ok2)
        let decoded2 = try BSKWire.decode(BSKEvent.self, from: Data(buf2))
        #expect(decoded2 == BSKEvent(action: "quit", value: "", number: 0))
        #expect(queue.isEmpty)
    }

    @Test("cdecl emit and read event round-trip without Objective-C")
    @MainActor
    func cdeclEmitAndRead() throws {
        BSKHost.shared.resetForTesting()
        let payload = BSKWire.encode(BSKEvent(action: "ping", value: "hello", number: 7))
        payload.withUnsafeBytes { raw in
            let ptr = raw.bindMemory(to: UInt8.self).baseAddress
            bsk_emit_event(ptr, payload.count)
        }
        let nextLen = Int(BSKHost.shared.queue.peekLength())
        #expect(nextLen == payload.count)

        var out = [UInt8](repeating: 0, count: nextLen)
        out.withUnsafeMutableBufferPointer { ptr in
            bsk_read_event(ptr.baseAddress, nextLen)
        }
        let event = try BSKWire.decode(BSKEvent.self, from: Data(out))
        #expect(event == BSKEvent(action: "ping", value: "hello", number: 7))
        BSKHost.shared.resetForTesting()
    }
}
