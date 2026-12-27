# BloodSwiftKit

**Direct, zero-Objective-C Swift & SwiftUI interop for [Blood](https://blood-lang.org) on macOS.**

BloodSwiftKit eliminates `.m` Objective-C glue, manual `next_event`/`read_event` byte-buffer polling, and untyped `NSDictionary` / `[String: Any]` dictionaries when building native macOS apps in Blood.

## How It Works

```text
Blood App (.blood)
  └── blood_swift_kit (extern service Bridge, zero unsafe)
        └── ARM64 C ABI (@_cdecl "bsk_*") — zero Objective-C (.m)
              └── libBloodSwiftKit.a (pure Swift 6 runtime + BSKHost + BSKStore)
                    └── Your SwiftUI / AppKit views (import BloodSwiftKit)
```

- **Zero Objective-C:** Swift exports `@_cdecl("bsk_*")` directly into `libBloodSwiftKit.a` alongside `BloodSwiftKit.swiftmodule`.
- **Typed State & Events:** SwiftUI views bind to `BSKHost` / `BSKStore<State, Event>` with `Codable` structs instead of `[String: Any]`.
- **Testable via Blood Capabilities:** `Bridge` is an `extern service`, so Blood app logic and event loops run headlessly in `blood test --guard` with mock layers.
- **Built-in Codegen (`bsk` CLI):** Generate matching Blood `@derive(std.Json)` structs and Swift `Codable` structs from a single JSON schema.

## Quickstart

```sh
make pipeline     # doctor -> swift-lib -> swift-test -> demo-swift -> lock -> check -> lint -> quality -> test -> build -> dist -> dist-verify -> security
make run-demo     # launch the native SwiftUI demo app
make run-cli      # run the bsk CLI
```

## Using BloodSwiftKit in Your Blood App

1. Build `libBloodSwiftKit.a` and `BloodSwiftKit.swiftmodule`:
   ```sh
   make -C /path/to/blood-swift-kit swift-lib
   ```
2. Compile your app's SwiftUI views with `-I /path/to/blood-swift-kit/pkg/blood_swift_kit/build` and `import BloodSwiftKit`.
3. Depend on `blood_swift_kit` in your `package.blood` (with `allow_ffi: true`) and call `blood_swift_kit.prepare(...)`, `blood_swift_kit.present(...)`, and `blood_swift_kit.next_event()`!
