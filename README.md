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
