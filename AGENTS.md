# AGENTS.md — BloodSwiftKit

Zero-Objective-C, `@_cdecl`-based Swift/SwiftUI interop library & codegen kit for **Blood `0.0.28`** on macOS.

## Architecture

- `swift/Sources/BloodSwiftKit/` — Pure Swift 6 runtime compiled to `pkg/blood_swift_kit/build/libBloodSwiftKit.a` + `BloodSwiftKit.swiftmodule`. Exports `@_cdecl("bsk_*")` C-ABI entry points, owns `NSApplication` lifecycle, event queue, and `BSKHost` / `BSKStore<State, Event>`.
- `swift/Tests/BloodSwiftKitTests/` — Native `swift test` suite verifying framing, queue semantics, and `@_cdecl` bridge behavior.
- `pkg/blood_swift_kit/` — Reusable Blood library (`blood_swift_kit`): `extern service Bridge`, high-level `AppSession` / `WindowConfig` / `EventEnvelope`, and pure-Blood schema-to-Swift/Blood codegen (`codegen.blood`).
- `apps/cli/` — `bsk` CLI (`doctor`, `init`, `gen`, `--version`) for scaffolding and generating typed Blood ↔ Swift bridges.
- `apps/demo/` — Native macOS SwiftUI demo app proving end-to-end Blood → SwiftUI linkage with zero `.m` files.

## AI Agent Workflow (Blood-Native)

1. **Read before guessing:** run `blood guide overview`, `blood guide ffi`, or `blood guide packages`.
2. **Navigate in one call:** `blood map --sig --deps --smells`.
3. **Before committing:** always run `make pipeline` (fail-fast: `doctor → swift-lib → swift-test → lock → check → lint → quality (bandage) → test → build → dist → dist-verify → security`).

## Hard Rules

- **Zero Objective-C (`.m`/`.mm`) files** in the runtime or demo — Swift exports `@_cdecl` C-ABI symbols directly.
- **No `unsafe`** outside `src/ffi/` (enforced by `make security`).
- **macOS arm64 signing:** `strip` invalidates ad-hoc signatures (causes exit 137). Always package via `make dist`.
