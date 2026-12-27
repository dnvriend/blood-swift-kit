import BloodSwiftKit
import SwiftUI

public struct DemoState: Codable, Sendable, Equatable {
    public var title: String
    public var count: Int64
    public var status: String

    public init(title: String = "BloodSwiftKit Demo", count: Int64 = 0, status: String = "Ready") {
        self.title = title
        self.count = count
        self.status = status
    }
}

struct DemoView: View {
    @ObservedObject var store: BSKStore<DemoState>

    var body: some View {
        VStack(spacing: 18) {
            Text(store.state.title)
                .font(.title2.bold())
            Text("\(store.state.count)")
                .font(.system(size: 56, weight: .semibold, design: .rounded))
                .monospacedDigit()
            HStack(spacing: 12) {
                Button("−1") { store.send("dec") }
                    .buttonStyle(.bordered)
                Button("Reset") { store.send("reset") }
                    .buttonStyle(.bordered)
                Button("+1") { store.send("inc") }
                    .buttonStyle(.borderedProminent)
            }
            Text(store.state.status)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(32)
        .frame(minWidth: 380, minHeight: 240)
    }
}

@_cdecl("bsk_demo_register")
public func bsk_demo_register() {
    MainActor.assumeIsolated {
        BSKHost.shared.registerSwiftUI(
            config: BSKWindowConfig(
                appName: "BloodSwiftKit Demo",
                title: "BloodSwiftKit Demo",
                width: 440,
                height: 280,
                minWidth: 380,
                minHeight: 240
            ),
            initial: DemoState(),
            title: { $0.title }
        ) { store in
            DemoView(store: store)
        }
    }
}
