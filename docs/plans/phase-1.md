# Phase 1 plan: headless Rust core + FFI surface

Status: approved 2026-12-20. Headless stdin commands and the Terminal permission were both approved.

## Things in PLAN.md to correct or fill in (none changes the design)

1. **UniFFI 0.33 syntax.** `#[uniffi::export(with_foreign)]` is a deprecated alias. Use
   `#[uniffi::export(foreign)]`, since only Swift implements `CoreListener`. Swift bindings come
   from `uniffi-bindgen-swift`, run on `libeqcore.a` in library mode. It's a bin target in our
   crate whose `main` calls `uniffi::uniffi_bindgen_swift()`, with `--swift-sources`, `--headers`
   and `--modulemap`.
2. **`Engine::start` can block for a long time, not briefly.** The tap starts the aggregate, so
   `AudioDeviceStart` waits until something plays or the permission prompt is answered.
   The control thread therefore runs each start on a one-shot starter thread, as upstream does,
   and stays responsive. A start for an output that's no longer wanted is dropped when it returns.
3. **Gaps in the Core API.**
   - Add `system_did_wake()`: the SystemDidWake command needs an entry point from Swift.
   - Add `retry()` for the panel's Error › Retry button.
   - Add `notice: Option<String>` to `Snapshot`, for the "profiles.json was unreadable" line.
4. **Frozen `devices.rs` can't list devices or read their transport.** Its property helpers
   are private, so a small non-frozen `src/core/hw.rs` reimplements those reads (about 60 lines).
   It covers the device list, has-output-streams, transport, is-alive, and the listener
   registration. No frozen file changes.
5. **The clip lamp only lights with the limiter off.** The limiter holds output at −0.1 dBFS, so
   "clipped" means the output peak reached at least 1.0. That's upstream's meaning, kept as is.
6. **An On device costs about 0.8% CPU at idle.** The Phase 0 baseline shows this. Phase 1
   doesn't touch it; Phase 5 decides.

## Crate layout

- **Package and targets.** Package `eqbar` 0.1.0 (license stays GPL-3.0-only). `[lib] name =
  "eqcore"`, crate-type `["staticlib", "lib"]`. Bins: `eqbar-cli` (src/main.rs) and
  `uniffi-bindgen-swift` (src/bin/uniffi-bindgen-swift.rs).
- **lib.rs.** Declares `#[allow(dead_code)] mod audio; mod dsp; mod state;`, unchanged, so their
  `crate::` paths still resolve. Then come `pub mod core`, `mod ffi` and
  `uniffi::setup_scaffolding!()`.
- **Dependencies removed:** eframe, egui_kittest, image, muda, tray-icon, rfd, objc2-app-kit and
  objc2-service-management.
- **Dependencies added:**
  - `uniffi` 0.33 (with the `cli` feature, for the bindgen bin).
  - `jiff`, for `last_seen` with the local UTC offset.
  - `ctrlc`, so Ctrl-C in headless mode shuts down cleanly: audio restored, save flushed.
  - `dirs` stays, because frozen state.rs uses it.

## Files

- **Deleted:**
  - Upstream's app: src/{app,ab,appkit,history,login,menu,tray}.rs and src/ui/.
  - Upstream's website: docs/ site pages, images, llms*.txt, robots, sitemap.
  - Release tooling: .github/workflows/{cask,release}.yml, scripts/{bundle.sh,bump-cask.sh,site-extras.py} and .env.example.
- **Kept for Phase 2:** bundle/ icon assets, scripts/make-icon.*, plus ci.yml, codeql.yml and
  dependabot.yml. ci.yml loses the x86_64 target and the bundle steps.
- **src/import.rs → src/core/autoeq.rs** via `git mv`, so its history follows. It parses
  into `DeviceProfile` and keeps upstream's tests.
- **New code:**
  - `src/core/model.rs`: DeviceProfile, Band, BandKind (serialised snake_case: `low_shelf`), and the store schema v1 from PLAN §2.
  - `src/core/store.rs`: load/save with temp file + rename, a 1 s debounce, corrupt-file backup to `profiles.json.bad-<timestamp>`, and new devices recorded as `enabled: false` with no bands.
  - `src/core/adapter.rs`: `eq_state()` as in PLAN §2, plus `response_db()` built on `Stages::magnitude_db`.
  - `src/core/reconcile.rs`: a pure `decide(profile, engine, device) -> Action`, so it can be tested without hardware.
  - `src/core/control.rs`: the control thread and its commands. Device events are debounced by 150 ms. A rate change, wake or service restart triggers a full rebuild. It ports upstream's `RETRY_FIRST`/`RETRY_MAX` backoff and the 8 s "no audio yet" hint (from app.rs at 4ebb925).
  - `src/core/listeners.rs`: `AudioObjectAddPropertyListener` on the system object (default output, devices, service restarted) and on the active device (nominal rate, is-alive, re-registered on each switch). Callbacks only send a command.
  - `src/core/lock.rs`: single-instance lock at `~/Library/Application Support/local.brad.eqbar/eqbar.lock`. The CLI and the app share it.
  - `src/core/status.rs`: upstream's `--status` report, moved out of main.rs.
  - `src/ffi.rs`: the `Core` object, records and enums from PLAN §2 plus the three additions above. Each method only sends a command; `snapshot`, `profile`, `response_db`, `parse_autoeq` and `meters` read shared state or compute.
  - `src/main.rs` (CLI): `--status`, `--version`, and `--headless [--watch]`, which runs until Ctrl-C. `--watch` logs every device event, UID and reconcile decision.
  - `scripts/build-core.sh`: `cargo build --release --target aarch64-apple-darwin` + uniffi-bindgen-swift writing into `app/EQBar/Generated/` (gitignored).

## Headless controls (needed to test without a UI)

In `--headless --watch`, read simple commands from stdin, each calling the same Core method the
app will use:

- `list`
- `on` / `off` (the current device)
- `import <path>`
- `limiter on|off`
- `quit`

## Tests

- **Store:** round-trip, corrupt file backed up and started empty, new device stored as Off.
- **Adapter:** disabled bands are dropped, kinds map correctly, and graphic/tone/balance/sweep stay neutral.
- **`response_db`:** matches `Stages::magnitude_db` within 1e-4 dB at 200 log-spaced points.
- **Debounce:** a burst of events within 150 ms gives one reconcile (injected clock).
- **Reconcile (table-driven):** covers unknown, off, on (start / already running same device → push params / other device → rebuild), unsupported, failed with backoff, and rate change → rebuild.
- **AutoEq:** upstream's tests, ported.
- **Real hardware:** listener registration and engine start only in `#[ignore]` tests, like upstream's.

## Commits (clippy + test before each)

1. docs: this plan
2. chore: remove the website, cask/release tooling and bundle script
3. refactor: split into the eqcore lib and the CLI bin; remove the egui UI, tray and presets
4. feat(core): profile model and store
5. feat(core): adapter and response_db
6. feat(core): port AutoEq import
7. feat(core): hw helpers and Core Audio listeners
8. feat(core): control thread, reconcile, retry and silence hint
9. feat(ffi): UniFFI surface
10. feat(cli): headless --watch with stdin commands
11. build: build-core.sh and Swift bindgen
12. docs: CLAUDE.md, README, UPSTREAM.md (file removals noted)
13. code-simplifier pass (its own commit if it changes anything)

## Checkpoint (you test)

- `./scripts/build-core.sh` produces `target/aarch64-apple-darwin/release/libeqcore.a` and
  `app/EQBar/Generated/{eqcore.swift, eqcoreFFI.h, eqcoreFFI.modulemap}`.
- In a visible Terminal: `eqbar-cli --headless --watch`.
  - Type `on` for the speakers and import an AutoEq file: it's audible.
  - Switch to an Off device: the log shows no tap.
  - Unplug the active USB device: it falls back cleanly.
  - Change the sample rate in Audio MIDI Setup: the log shows a rebuild.
  - `quit`: audio returns to normal.
- Frozen files unchanged: `git diff --stat 4ebb925 -- src/audio src/dsp src/state.rs` is empty.

## Checkpoint results (2026-12-20, MacBook Air Speakers)

- build-core.sh produced libeqcore.a and the Swift bindings (which typecheck): pass
- Typed `import` + `on`: muffled high shelf audible. `off`: audio back to normal at once: pass
- Sample rate 48 → 44.1 → 48 kHz in Audio MIDI Setup: full tap/aggregate rebuild each time,
  still audible afterwards: pass
- `quit`: audio restored: pass
- Switching to another device, and unplugging the active one: **not tested yet** (no second
  device to hand). Carried to the start of Phase 2, or Phase 5's soak test at the latest.
- Frozen files unchanged since 4ebb925: pass

Noted for later: creating or removing our own private aggregate fires `DevicesChanged`, which
re-reads the output and pushes the same parameters again. Harmless, but it could be filtered.
