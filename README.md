# BloodSwiftKit

BloodSwiftKit is a native macOS GUI library for building desktop applications, inspectors, code editors, DAWs, and hardware-accelerated 2D/3D Metal viewports. Built for [Blood](https://blood-lang.org) developers and visual RAD builders such as Visual Blood, it delivers native Apple desktop interfaces without `.m` Objective-C glue, `.swift` view files in consuming repos, or untyped dictionary bridges. Application state, typed messages, layout trees, and event handling are written 100% in pure Blood `0.0.28` and bridged over a thin `@_cdecl` Swift staticlib (`libBloodSwiftKit.a`) to SwiftUI, AppKit, and Metal with zero Objective-C and least-privilege capabilities.

<div align="center">
  <img alt="BloodSwiftKit — Zero-Swift, Zero-ObjC Native SwiftUI for Blood on macOS" src="docs/media/hero.png" width="100%">
</div>

## Architecture

<div align="center">
  <img alt="BloodSwiftKit Direct ARM64 C-ABI SwiftUI Architecture" src="docs/media/architecture.png" width="100%">
</div>

- **Zero Swift & Zero Objective-C in your app repo:** Write 100% `.blood` using `blood_swift_kit.Window` and composable SwiftUI nodes (`vstack`, `hstack`, `toolbar`, `hsplit`, `vsplit`, `scroll`, `card`, `settings_group`, `pie_chart`, `log_viewer`, `canvas`, `draw_view`, `draw_view_interactive`, `metal_viewport`, `metal_surface`, `table`, `list`, `button`, `text_field`, `search_field`, `segmented`, `text_editor`).
- **Direct ARM64 C ABI (`@_cdecl`):** `libBloodSwiftKit.a` exports `@_cdecl("bsk_*")` symbols directly — zero `.m` middleman, zero IPC overhead, one signed native macOS binary (`513 KB` demo `.app`).
- **Menu Bar Apps, Charts, Log Viewer & System Settings (`v0.11`–`v0.13`):** Full-color Retina pie/donut `NSStatusItem` (`status_item_popover`, `pie_slice`), `NSPopover`, zero-Dock `menu_bar_only` (`LSUIElement`) mode, Swift Charts `SectorMark` (`pie_chart`), native `NSTextView` severity-highlighted `log_viewer` (`⌘F` find, `⌘C` copy, line numbers, live filter), floating `NSPanel` close delegates, and Apple System Settings grouped containers (`settings_group`).
- **Hardware-Accelerated 2D, 3D & Audio (`v0.10.x`):** Interactive 2D vector/raster `BSKDrawView` (`minmax_wave`, `polygon`, `heatmap` spectrograms), retained Metal 3 `metal_viewport` & raw `CAMetalLayer` `metal_surface` flat C-ABI, and `AVAudioPlayer` timeline-synced playback (`audio_load`/`audio_play`/`audio_seek`/`audio_time`).
- **Testable via Blood Capabilities:** `Bridge` is an `extern service`, so Blood app state, reducers, and UI trees run headlessly in `blood test --guard`.
- **Built-in Codegen (`bsk` CLI):** Generate matching Blood `@derive(std.Json)` structs and Swift `Codable` structs from a single JSON schema when you also want custom Swift extensions.

## Interactive 2D Drawing (`BSKDrawView`), Input & Cursors

`BSKDrawView` renders pure-Blood JSON draw command streams natively on SwiftUI `Canvas` with an AppKit `NSView` event overlay for low-latency DAW, timeline, charting, and CAD interfaces.

### 2D Vector & Raster Primitives

In addition to `rect`, `rrect`, `line`, `circle`, `grid`, `wave`, `polyline`, and `text`, `BSKDrawView` supports:

| Op | Purpose | Key JSON fields |
|---|---|---|
| `minmax_wave` | Dual-tone asymmetric peak + inner RMS waveform (Audacity-style) | `x`, `y`, `w`, `h`, `mins`, `maxs` (`-1.0..1.0`), optional `rms`, `color` (peak), `color2` (RMS), `alpha` |
| `polygon` | Filled or stroked arbitrary 2D curves and shapes | `points` (`[[x, y], ...]`), `color`, `stroke` (`bool`), `closed` (`bool`, default `true`), `line_width`, `alpha` |
| `heatmap` | Cached `CGImage` 2D spectrogram / grid tile renderer | `x`, `y`, `w`, `h`, `cols`, `rows`, row-major `cells` (`0..255`), `palette` (`"roseus"`, `"classic"`, `"grayscale"`), `alpha` |

Heatmap tiles are backed by the thread-safe bounded `BSKHeatmapCache` (24-entry cache with 256-entry RGB palette LUTs for `roseus`, `classic`, and `grayscale`).

### Native macOS Input & Modifier Encoding

`BSKDrawView` emits full AppKit pointer, scroll, pinch, hover, right-click, double-click, and keyboard modifier events through the existing `Event` struct with **100% backwards compatibility**:

- **`phase = event.number % 10`** (`0..7`):
  - `0` — left mouse down (`"x:y"`)
  - `1` — mouse drag (`"x:y"`, ≥3 px movement threshold)
  - `2` — left mouse up (`"x:y"`)
  - `3` — right-click (`"x:y"`; yields automatically when `with_context_menu` is attached)
  - `4` — double-click (`"x:y"`)
  - `5` — hover (`"x:y"`, throttled when `track_hover: true`)
  - `6` — scroll wheel / trackpad pan (`"dx:dy"`)
  - `7` — trackpad pinch / magnify (`"delta_x1000:x:y"`)
- **`mods = event.number / 10`** (bitmask offsets added to `phase`):
  - `Shift`: `+10` (bit 0) · `Cmd`: `+20` (bit 1) · `Opt`: `+40` (bit 2) · `Ctrl`: `+80` (bit 3)

Existing handlers that check `event.number == 0 | 1 | 2` without modifiers continue to work unchanged.

### Dynamic `NSCursor` & Blood API Helpers

Any `Node` can declare a native macOS cursor hint via `BSKNode.cursor` (`"arrow"`, `"ibeam"`, `"crosshair"`, `"hand"`, `"resize_ew"`, `"resize_ns"`, `"open_hand"`, `"closed_hand"`):

```blood
// Interactive 2D canvas with cursor rect and throttled hover tracking (phase = 5)
let timeline = blood_swift_kit.draw_view_interactive(
    cmds_json, 960.0, 220.0, "timeline_input", "ibeam", true,
)

// Attach a dynamic hover cursor to any SwiftUI node
let play_btn = blood_swift_kit.with_cursor(
    blood_swift_kit.primary_button("Play", "play", ""),
    "hand",
)
```

## Quickstart

Requires Blood `0.0.28` (pinned in [`workspace.blood`](workspace.blood)) on macOS (Apple Silicon / Xcode Command Line Tools).

```sh
make pipeline       # doctor -> swift-lib -> swift-test -> lock -> check -> lint -> quality -> test -> build -> dist -> dist-verify -> security
make run-demo       # launch the 100% pure-Blood native SwiftUI demo app
make run-cli        # run the bsk CLI
make media-stills   # regenerate docs/media/{hero,architecture,og-social}.png via Bloodshot
```

Direct Blood workspace commands (after `make swift-lib`):

```sh
blood check --all-errors --format=compact   # typecheck, ownership, and capability audit across pkg/ and apps/
blood test --guard                          # run Blood unit & cdecl bridge tests with overflow/underflow guards
blood run blood_swift_kit_demo.main         # launch the native SwiftUI demo app
blood run blood_swift_kit_cli.main -- --version
```

## Using BloodSwiftKit in Your Blood App

Add `blood_swift_kit` to your `package.blood` — **no `ffi:` block, no `.swift` files, and no `swiftc` step needed**:

```blood
deps: [
    Dep {
        name: "blood_swift_kit"
        source: .Git { url: "https://github.com/dnvriend/blood-swift-kit", tag: "v0.14.0", path: "pkg/blood_swift_kit" }
        caps: []
        allow_ffi: true
    }
]
```

Then render native SwiftUI directly from Blood:

```blood
provide { blood_swift_kit.Bridge } {
    blood_swift_kit.prepare("My App", "")
    blood_swift_kit.render(blood_swift_kit.Window {
        app_name: "My App",
        title: "Hello from Blood",
        root: blood_swift_kit.vstack(16.0, 24.0, [
            blood_swift_kit.heading("100% Blood · Native SwiftUI"),
            blood_swift_kit.primary_button("Click me", "click", ""),
        ]),
    })
}
```

## Media & Social Preview

Canonical stills and the `1280×640` GitHub/X Social Preview card (`docs/media/og-social.png`) are generated from [`media/bloodshot/main.blood`](media/bloodshot/main.blood) via [Bloodshot](https://github.com/blood-lang/bloodshot):

| Hero (`1920×1080`) | Architecture (`1920×1080`) | Social Preview (`1280×640`) |
|---|---|---|
| ![Hero](docs/media/hero.png) | ![Architecture](docs/media/architecture.png) | ![OG Social](docs/media/og-social.png) |
