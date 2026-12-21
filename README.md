# EQ Bar

A per-device parametric EQ for macOS 27.3 on Apple silicon that lives in the menu bar.
Each output device has its own profile: on/off, preamp and up to 16 bands. When the
default output changes, the right profile applies straight away, and a device set to Off
is never touched.

EQ Bar is a fork of [dylenq/macos-parametric-eq](https://github.com/dylenq/macos-parametric-eq)
(EQ v0.7.1). Upstream's Rust audio engine (process tap, private aggregate device, RBJ biquad
cascade, limiter) is kept as the core, and its egui window is being replaced by a native
SwiftUI menu bar app that calls the core through UniFFI. Like upstream, it needs no audio
driver or kernel extension.

**Status:** in development. The Rust core and command-line tool work. The SwiftUI app
arrives in Phase 2 (see [docs/PLAN.md](docs/PLAN.md)).

## Building

Needs Xcode and Rust (via [rustup](https://rustup.rs)) with the `aarch64-apple-darwin` target.

```sh
cargo clippy --all-targets -- -D warnings
cargo test
./scripts/build-core.sh     # libeqcore.a + Swift bindings in app/EQBar/Generated/
```

The app builds with `xcodebuild -project "app/EQ Bar.xcodeproj" -scheme "EQ Bar"
-derivedDataPath build/DerivedData test`, which also runs the Swift tests.

## Installing

```sh
./scripts/install.sh
```

This builds the Release app and installs it as `/Applications/EQ Bar.app`, quitting a running
copy first. Signing uses the team in `app/EQ Bar.xcodeproj`. Change it to your own Personal Team
in Xcode (Signing & Capabilities). The first time EQ turns on, macOS asks for System Audio
Recording. Turn on **Open at Login** from the menu bar panel.

For another Mac of your own, `./scripts/make-dmg.sh` makes `build/EQ-Bar-<version>-<build>.dmg`:
the app, an Applications shortcut to drag it onto, and the licence. The app isn't notarized, so
the first time it opens on that Mac, macOS blocks it: go to System Settings → Privacy & Security
and click **Open Anyway**.

To uninstall, quit EQ Bar, turn off Open at Login first, and move the app to the Bin. Profiles
live in `~/Library/Application Support/local.brad.eqbar/`.

## Command-line tool

```sh
cargo build --release --bin eqbar-cli
target/release/eqbar-cli --status             # the output device and whether EQ can run on it
target/release/eqbar-cli --headless --watch   # run without the app; type `help` for commands
```

Run from Terminal, macOS asks for the System Audio Recording permission on behalf of the
terminal app. Profiles are kept in `~/Library/Application Support/local.brad.eqbar/profiles.json`.
The app and the CLI can't run at the same time.

## Documentation

- [docs/PLAN.md](docs/PLAN.md): the project plan and design
- [docs/UPSTREAM.md](docs/UPSTREAM.md): the upstream base commit, frozen files and syncing
- [docs/PERF.md](docs/PERF.md): performance measurements
- [docs/plans/](docs/plans/): the plan for each phase

## License

GPL-3.0-only, as upstream. See [LICENSE](LICENSE).
