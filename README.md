# swift-baobab

![platform](https://img.shields.io/badge/platform-macOS%2015%2B-blue)
![swift](https://img.shields.io/badge/Swift-6-orange)
![license](https://img.shields.io/badge/license-GPL--2.0-green)

A macOS disk usage analyzer written in **SwiftUI**, cloning [GNOME Baobab](https://apps.gnome.org/Baobab/)
(Disk Usage Analyzer). Scan a folder, a volume or a recent location and explore
where the space goes with a sunburst **rings chart**, a **treemap** and a
sortable **file tree**.

![Rings chart of a real 184 GB home directory](Screenshots/rings-chart.png)

*The rings chart rendering of a real 184 GB home directory — five levels,
836 sectors, drawn from the same code the app runs.*

- Swift Package Manager only — no Xcode project to maintain
- Minimum deployment: **macOS 15 (Sequoia)**
- AppKit is used only where SwiftUI has no API (Finder integration, pasteboard,
  busy cursor, window activity check), isolated in `Sources/Baobab/Support/AppKitShim.swift`

## Building and running

```sh
swift build          # debug build
swift run            # launch the app
swift test           # run the test suite (47 tests)
```

To get a real `.app` bundle (bundle identifier, Dock icon, notifications):

```sh
./Scripts/make-app.sh
open "build/Disk Usage Analyzer.app"     # or double-click it in Finder
```

The bundle carries its own icon (`Packaging/AppIcon.icns`, regenerate with
`swift Scripts/generate-icon.swift`).

**Code signing:** `make-app.sh` signs the bundle with the first valid identity
in your login keychain (shown as `Signing as: …`) and verifies the result with
`codesign --verify --deep --strict`. Override the identity with
`SIGN_IDENTITY="Apple Development: you (TEAMID)" ./Scripts/make-app.sh`.
The app uses no entitlements, so no provisioning profile is needed; check the
result any time with:

```sh
codesign -dv --verbose=4 "build/Disk Usage Analyzer.app"
```

> **Launch behavior:** the app never calls `NSApp.activate()` during its own
> launch — doing so was measured to *cancel* the system's pending activation
> and leave the window backgrounded. Bundled runs rely on LaunchServices;
> bare `swift run` binaries have no Info.plist, so an `AppDelegate` claims the
> regular activation policy before launch finishes (otherwise macOS registers
> them as background-only: no Dock icon, no Cmd+Tab entry). If some launch
> path still leaves the window behind, the Dock icon bounces after a second.

You can also open `Package.swift` in Xcode and run the `baobab` scheme.

### Creating a DMG

```sh
./Scripts/make-dmg.sh          # → build/swift-baobab-1.0.dmg
```

Stages the signed app next to an `Applications` symlink (the standard
drag-to-install layout), creates a compressed (`UDZO`, HFS+) image, then
verifies the bundle *inside* the mounted image — it must exist and pass
`codesign --verify --deep --strict` — before reporting success. The version
in the file name comes from `Packaging/Info.plist`.

> **Distribution:** the bundle is signed with your local development
> identity, so other Macs will show Gatekeeper's "unidentified developer"
> warning (right-click → Open, or remove the quarantine attribute with
> `xattr -d com.apple.quarantine`). Smooth double-click installs for other
> people require a **Developer ID Application** certificate plus
> notarization (`notarytool submit --staple`).

## Features

| Area | What's implemented |
|---|---|
| Home page | "This Device" (Home, main volume, other volumes), "Remote Locations", "Recent Locations" (max 5, clearable), volume usage bars that go red at 90% |
| Scanning | `getattrlistbulk(2)` bulk enumeration (≈3× fewer syscalls than per-file `lstat`) with a Foundation fallback, two-phase per directory (attach every child, then measure subtrees), dedicated low-priority queues for walk + reads, allocated-size preference with logical fallback, hard-link de-duplication, mount points are not crossed, cancellable, live progress + busy cursor, "Scan completed" notification when unfocused |
| During a scan | Only a spinner and the processed **`N files · M directories`** counters are shown (plus the header's running size/total) — baobab's original behavior. Events keep being applied off-screen in bounded main-actor chunks (≤2,000 events / ≤8 ms per pass), so the tree and chart appear **complete the instant the scan finishes** — no catch-up lag, no trickling rows |
| Charts | Rings chart (sunburst with continuation arcs) and treemap, baobab's exact six-color palette, hover highlight + tooltip (percent clamped 0–100 %), click to re-root, pinch / ⌘= ⌘− zoom (1–5 levels), geometry memoized per (root, size, zoom, epoch) so hover and redraws never re-sort the tree; if a chart is ever shown mid-scan, in-progress directories render in a dimmed palette hue until they finalize |
| Robustness | Directory opens run behind a 3 s deadline: a blocked `open()` (e.g. protected app-container paths where even `du` can hang) degrades that folder to "unreadable" and aborts cleanly after 16 hits instead of hanging the whole scan |
| Results view | Path bar breadcrumbs (click to re-root), sortable column headers (Folder/Size/Contents/Modified), current-folder header row (click = go up), tree list with share-of-parent percentage bars, context menu (Open in Finder / Copy Path / Move to Trash) |
| Extras | Drag & drop a folder onto the window, Scan Folder… (⌘O), Rescan (⌘R), Preferences with "Locations to Ignore", error toasts, banner when logical sizes are shown, keyboard shortcuts sheet, About window |

### Keyboard shortcuts

| | |
|---|---|
| Scan Folder… / Rescan | ⌘O / ⌘R |
| Go to parent folder | ⌥↑ |
| Expand / collapse selected folder | → / ← |
| Rings / Treemap chart | ⌘1 / ⌘2 |
| Zoom in / out | ⌘= / ⌘− |
| Preferences / Shortcuts sheet | ⌘, / ⌘/ |

## Structure

```
Sources/Baobab/
  App/         BaobabApp (@main), AppModel, menu commands
  Model/       DirectoryScanner (filesystem walk + streaming event queue),
               ScanNode (tree), ScanSession, Location/VolumeProvider,
               Recent & Exclusions stores
  UI/Home      Devices & Locations page
  UI/Results   Results page: path bar, folder header, outline list
  UI/Charts    Chart layout maths (pure, testable), rings & treemap views,
               shared hover/tooltip/zoom interaction
  UI/Shared    Toast, banner, About, shortcuts
  Support/     BulkStat (getattrlistbulk reader), AppKitShim, notifications,
               formatters
Tests/BaobabTests/   scanner, scan-session UX contract, bulk-stat parser,
                     chart layout/render, stores and guard tests
                     (plus skip-by-default benchmark + home validation)
```

## Benchmark

```sh
BAOBAB_BENCH=1 swift test --filter ScanBench                     # ~/Library
BAOBAB_BENCH=1 BAOBAB_BULK=0 swift test --filter ScanBench      # force Foundation path
BAOBAB_BENCH=1 BAOBAB_BENCH_PATH=/Applications swift test --filter ScanBench
```

Measured on this machine (debug build, same tree, back-to-back):

| Tree | Foundation walk | `getattrlistbulk` |
|---|---|---|
| `/Applications` (48.0 GB, 447k elements) | 49.15 s (earlier run), 83.5 s (busier session) | **14.9–18.9 s (3.3–4.4×)** |

The bulk result matches `du -sk` byte-for-byte (46,883,180 KB). The bench also prints a
stage breakdown (`enumerate … / other …`); absolute numbers swing with machine load, so
always compare back-to-back runs.

Two measured findings baked into the design:

- **`.background` QoS throttles hard** (macOS duty-cycles background threads): interleaved
  A/B runs showed 44 s vs 37 s on the same warm tree — the queues use `.utility` instead,
  still below the UI's interactive priority.
- **Main-thread hot spots were profiled away**: per-event ancestor total updates became a
  per-chunk delta flush, chart arcs are native `addArc` paths (not point-sampled polygons),
  chart geometry is cached, the home page's volume `TimelineView` only ticks while visible,
  and the chart body takes the hovered sector as a value (mouse moves no longer re-evaluate it).

Chart geometry lives in `ChartLayout.swift` as pure functions over
`CGSize`, which makes the sunburst/treemap placement and hit testing unit-testable.

## Deliberate divergences from GNOME Baobab

- The recent list is a separate "Recent Locations" section (stored in
  `UserDefaults`) instead of being mixed into "This Device" — closer to macOS
  conventions.
- File/folder SF Symbols in tree rows; column-based list instead of GTK's
  `Gtk.ColumnView` (macOS 15 `Table` has no hierarchical mode).
- Expand/collapse also available via buttons, context menu and →/← keys;
  ⌥↑ replaces the bare ↑ for "go up" so plain arrows keep moving the list
  selection as macOS users expect.
- Mount points are always excluded when scanning (baobab offers a checkbox in
  the file chooser).
- Unmounted volumes are not enumerated (the original uses GVolume); mounted
  local and network volumes are listed.
- Notifications require the `.app` bundle (`Scripts/make-app.sh`); running
  via `swift run` silently skips them.

## Acknowledgements

- [GNOME Baobab](https://apps.gnome.org/Baobab/) — the application being
  cloned; its design, behavior and the ported chart/formatting code are
  credited in the License section and in the About window.
- **MiMo-V2.6-Flash** — the AI coding assistant that developed this
  codebase: the scanner, charts, streaming UI, tests and the debugging
  sessions behind the measured findings above.

## License

GPL-2.0 — see [COPYING](COPYING). This is a port of the design and behavior of
GNOME Baobab; credits to Fabio Marzocca, Paolo Borelli, Benoît Dejean,
Ryan Lortie, Stefano Facchini and the Igalia contributors (rings chart and
treemap widgets) appear in the About window.
