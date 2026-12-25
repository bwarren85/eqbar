# EQ Bar

A menu-bar-only, per-device parametric EQ for macOS 27.3 on Apple silicon. A fork of
dylenq/macos-parametric-eq: upstream's Rust audio engine is the core (static library), and a
native SwiftUI app calls it through UniFFI 0.33. The spec is `docs/PLAN.md`, and it is the source
of truth. Per-phase plans live in `docs/plans/`, upstream tracking in `docs/UPSTREAM.md`, and
measurements in `docs/PERF.md`.

## Commands
- Before every commit: `cargo clippy --all-targets -- -D warnings` and `cargo test`. From
  Phase 2, also `xcodebuild -project "app/EQ Bar.xcodeproj" -scheme "EQ Bar" -derivedDataPath
  build/DerivedData test` (builds the app and runs the Swift tests). Always pass
  `-derivedDataPath build/DerivedData`: the default writes outside the repo.
- `./scripts/install.sh` builds Release and installs `/Applications/EQ Bar.app`. The user runs
  it: it writes outside the repo. Release signing uses only `app/EQBar.entitlements`
  (audio input). `CODE_SIGN_INJECT_BASE_ENTITLEMENTS` is off for Release, so get-task-allow
  stays out. Turning injection off without the file drops audio input too, which breaks capture.
- `./scripts/make-dmg.sh` makes `build/EQ-Bar-<version>-<build>.dmg` for the user's own Macs
  (app, Applications link, LICENSE, Source.txt). Not notarized: the signing certificate is
  Apple Development, which also carries the user's email, so it isn't for other people.
- For soak tests, `eqbar-cli --headless --watch | tee build/soak.log` keeps the log if the
  window closes. It can't run while the app does (one instance, one tap per device).
- Run the app in the foreground for a test:
  `"build/DerivedData/Build/Products/Debug/EQ Bar.app/Contents/MacOS/EQ Bar"`.
- `./scripts/build-core.sh`: release `libeqcore.a` (arm64) + Swift bindings in
  `app/EQBar/Generated/` (gitignored). Xcode's Run Script phase calls it.
- `eqbar-cli --status` (read-only report). `eqbar-cli --headless --watch` runs the Core
  without the app and logs events and decisions. Type `help` while it runs for the commands
  (on/off/import/limiter/quit). Foreground only; stop it when the test is done.
- `cargo test -- --ignored` runs the hardware tests (real aggregates, listeners, device list).
  The aggregate tests need the audio capture permission. None of them play anything or change
  the default output.
- rustup lives in `~/.cargo/bin`, which isn't on the Bash tool's PATH: prefix commands with
  `export PATH="$HOME/.cargo/bin:$PATH";`.
- arm64 only (`--target aarch64-apple-darwin`). No universal builds.

## Layout
- `src/lib.rs`: the `eqcore` crate (staticlib + lib). It declares the frozen `audio`, `dsp`
  and `state` modules with `#[allow(dead_code)]`, then `core`, `ffi` and the UniFFI scaffolding.
- `src/core/`:
  - `model`: DeviceProfile, Snapshot and the other records.
  - `store`: profiles.json.
  - `adapter`: profile → EqState, plus `response_db`.
  - `reconcile`: the pure `decide` + Debounce.
  - `control`: the control thread.
  - `listeners` and `hw`: Core Audio listeners and device reads.
  - `autoeq`, `lock`, `status`.
- `src/ffi.rs`: the UniFFI `Core` object and the `CoreListener` foreign trait.
- `scripts/make-app-icon.swift` regenerates `app/EQBar/AppIcon.icon` (Icon Composer layers).
  The menu bar glyph is drawn in code (`MenuBarIcon` in `EQBarApp.swift`) to match it.
- `src/main.rs`: `eqbar-cli`. `src/bin/uniffi-bindgen-swift.rs`: the bindings generator.
- `app/EQ Bar.xcodeproj`: Xcode 27's text `project.xcproj` format. Check edits with
  `xcrun xcprojformatter --update "app/EQ Bar.xcodeproj"`. A script phase is `"kind": "script"`.
  Target settings live in `app/EQBar.xcconfig` and `app/EQBarTests.xcconfig`.
- `app/EQBar/`: `EQBarApp` (scenes, AppDelegate owning the model, MenuBarIcon), `CoreModel`
  (snapshots in, Core calls out), `Panel/`, `Editor/` (`EditorModel` owns the working copy and
  undo), `Shared/` (`BandMath`: parsing, nudges, axes, Auto preamp). `app/EQBarTests/`: Swift
  Testing. The tests run inside the app, which skips starting the core under XCTest.

## Rules
- Frozen upstream core: `src/audio/*`, `src/dsp/*`, `src/state.rs`. Don't edit them. If a
  change there is unavoidable, make it its own commit and log why in `docs/UPSTREAM.md`. Map
  profiles onto upstream's `EqState` in `src/core/adapter.rs`. When the frozen code lacks
  something (for example, `devices.rs` keeps its property helpers private), add it under
  `src/core/` instead.
- The real-time IOProc never allocates, locks, logs, or calls Objective-C or Swift.
- Rust owns `profiles.json`. Swift never writes it: Swift calls Core methods. Core methods
  only send a command to the control thread, or read published state.
- Every `CoreListener` callback arrives on a Rust thread (the control thread). Hop to the
  MainActor before touching SwiftUI state, and do no other work on the Rust thread.
- Bundle ID `local.brad.eqbar`, kept distinct from upstream's `com.dylenq.eq`. Debug builds are
  `local.brad.eqbar.debug`, shown as "EQ Bar Debug" (set in `app/EQBar.xcconfig`), so a Debug copy
  or test host never takes over the installed app's menu bar entry. Never run upstream
  EQ.app alongside EQ Bar: two process taps on one device interfere with each other.
- Xcode: add Swift files by putting them in `app/EQBar/`, which is a folder-synchronised group.
  Keep `project.pbxproj` edits minimal and prefer the `.xcconfig`. Show any pbxproj diff
  before committing it.
- No Homebrew installs, launch agents, daemons or cron jobs.

## Audio pipeline (src/audio, from upstream)
- Process tap on the default output (`tap.rs`, muted while read) + private aggregate of the
  output device and the tap (`aggregate.rs`). One IOProc reads the tap and writes the hardware.
- Core Audio does not nest aggregates: an aggregate inside ours has no output streams, so the
  tap mutes everything and nothing plays (upstream issue #4). When the output is itself an
  aggregate (an Audio MIDI Setup aggregate or a Multi-Output Device), its composition
  (sub-devices, main, clock, stacked) is copied into ours instead. `Engine::start` refuses to run
  if our aggregate's output streams differ from the output's, rather than muting the system.
- `Engine::start` can block until something plays or the permission prompt is answered (the tap
  auto-starts the aggregate). The control thread therefore starts engines on a one-shot thread,
  tagged with a generation number so a late start nobody wants any more is dropped.
- A running engine's IOProc keeps firing with nothing playing (about 0.8% CPU, docs/PERF.md).
  Devices set to Off get no engine at all.

## Gotchas
- The Swift targets use `SWIFT_DEFAULT_ACTOR_ISOLATION = nonisolated`. Main-actor-by-default
  makes the generated bindings main-actor code, yet Rust calls them on its own thread. Mark UI
  types `@MainActor` explicitly.
- MenuBarExtra (`.window`) closes from code with `@Environment(\.dismiss)`. Opening the editor
  needs `openWindow` + `NSApp.activate()` + `dismiss()`. The menu bar ignores SwiftUI opacity on
  the label, so the dimmed icon is a template `NSImage` with the alpha baked in.
- `Core.set_profile` is applied on the control thread, so `profile()` straight afterwards can
  be stale. `CoreModel.profile(for:)` returns the last profile Swift sent. The EQ switch owns
  `enabled`: editor edits take it from there, never from the working copy.
- SwiftUI has no scroll-wheel modifier. The curve uses a local `NSEvent` monitor while it's on
  screen. `NSEvent` isn't Sendable: read the event outside `MainActor.assumeIsolated`.
- Swift tests that use an `UndoManager` set `groupsByEvent = false`, so wrap every change in
  `beginUndoGrouping()`/`endUndoGrouping()`. An undo registered outside a group raises an
  Objective-C exception that wedges the main queue: every later main-actor test hangs with no
  error. Run `xcodebuild … test` under `timeout 300` so a hang shows up as one.
- `NSAudioCaptureUsageDescription` has no `INFOPLIST_KEY_` setting: it lives in
  `app/EQBar-Info.plist`, merged into the generated Info.plist.
- Edit Info.plist files by hand or with sed: PlistBuddy rewrites the whole file's formatting.
- objc2's debug message-send type check panics on `isEqual:` against Swift-backed NSStrings
  (BOOL encoding 'B' vs 'c'). Compare `description` text in tests instead.
- The System Audio Recording permission is tied to the code signature. An ad hoc build changes
  that signature on every build, so the permission has to be granted again each time. From
  Terminal, the permission belongs to the terminal app.
- UniFFI 0.33: foreign traits are `#[uniffi::export(foreign)]` (`with_foreign` is deprecated).
  The generated `eqcore.swift` imports the C module `eqcoreFFI`, so the modulemap is generated
  with `--module-name eqcoreFFI`, as the default name `eqcore` doesn't match.
- jiff 1.x names its zoned type `jiff::ZonedDateTime`, not `Zoned`.
- Core Audio listener client data must be a thin pointer: the closure is boxed inside a
  `Client` struct and deliberately leaked, because a notification may still be in flight when a
  listener is removed.
