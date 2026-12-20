# EQ Bar

A menu-bar-only, per-device parametric EQ for macOS 27.3 on Apple silicon. A fork of
dylenq/macos-parametric-eq: upstream's Rust audio engine is the core (static library), and a
native SwiftUI app calls it through UniFFI 0.33. The spec is `docs/PLAN.md`, and it is the source
of truth. Per-phase plans live in `docs/plans/`, upstream tracking in `docs/UPSTREAM.md`, and
measurements in `docs/PERF.md`.

## Commands
- Before every commit: `cargo clippy --all-targets -- -D warnings` and `cargo test`. From
  Phase 2, also `xcodebuild -project "app/EQ Bar.xcodeproj" -scheme "EQ Bar" build`.
- `cargo test aggregate -- --ignored` builds real aggregates on the built-in speakers and mic.
  It needs the audio capture permission. It plays nothing and leaves the default output alone.
- arm64 only (`--target aarch64-apple-darwin`). No universal builds.
- Run the app from a bundle, not `cargo run`, or macOS won't grant system-audio capture.
- `--status` gives a read-only report. `--headless` runs without a UI. Run either in the
  foreground only, and stop it when the test is done.

## Rules
- Frozen upstream core: `src/audio/*`, `src/dsp/*`, `src/state.rs`. Don't edit them. If a
  change there is unavoidable, make it its own commit and log why in `docs/UPSTREAM.md`. Map
  profiles onto upstream's `EqState` in `src/core/adapter.rs`.
- The real-time IOProc never allocates, locks, logs, or calls Objective-C or Swift.
- Rust owns `profiles.json`. Swift never writes it: Swift calls Core methods.
- Every `CoreListener` callback arrives on a Rust thread. Hop to the MainActor before touching
  SwiftUI state, and do no other work on the Rust thread.
- Bundle ID `local.brad.eqbar`, kept distinct from upstream's `com.dylenq.eq`. Never run upstream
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

## Gotchas
- Edit Info.plist files by hand or with sed: PlistBuddy rewrites the whole file's formatting.
- objc2's debug message-send type check panics on `isEqual:` against Swift-backed NSStrings
  (BOOL encoding 'B' vs 'c'). Compare `description` text in tests instead.
- The System Audio Recording permission is tied to the code signature. An ad hoc build changes
  that signature on every build, so the permission has to be granted again each time.
