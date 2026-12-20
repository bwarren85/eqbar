# EQ Bar: project plan (SwiftUI + Rust)

A driverless, per-device parametric EQ for macOS 27.3 that lives in the menu bar. It's a fork of [dylenq/macos-parametric-eq](https://github.com/dylenq/macos-parametric-eq) (v0.7.1, GPL-3.0). Upstream's Rust audio engine stays as the core. The egui UI is replaced by a native SwiftUI app that calls into that core.

Working name `EQ Bar`, bundle ID `local.brad.eqbar`. Rename freely, but keep the bundle ID different from upstream's `com.dylenq.eq` so settings and the audio-capture permission don't collide.

---

## 1. Goals and non-goals

### Goals

1. Each output device gets its own profile: on/off, preamp, and up to 16 bands. The default for a device the app hasn't seen before is Off.
2. When the default output changes, the right profile applies straight away. A device set to Off gets no tap and no aggregate device, so its audio is never touched.
3. It lives in the menu bar only, with no Dock icon. It runs 24/7 and opens at login.
4. The menu bar panel is for viewing: the current device, its on/off switch, a read-only curve, and status. All band editing happens in a separate editor window.
5. It's light: nothing redraws while idle, device changes arrive as events rather than polling, and every timer stops when no UI is visible.
6. `src/audio`, `src/dsp` and `src/state.rs` stay close enough to upstream that engine fixes can be cherry-picked.

### Kept from upstream (in Rust)

- Process tap, private aggregate device, single IOProc, RBJ biquad cascade, lock-free parameter queue with smoothing
- Handling for aggregate and Multi-Output outputs, the float-format check, stream/channel selection, and start retry with backoff
- Clip protection limiter and preamp
- AutoEq / Equalizer APO `ParametricEQ.txt` parsing
- `--status` and `--headless` CLI modes, plus the single-instance lock

### Removed

- egui, eframe, wgpu, egui_kittest, tray-icon, muda, rfd, objc2-app-kit, objc2-service-management (Open at Login moves to Swift)
- Named preset library and built-in presets (a profile is the preset, and *Copy EQ to…* covers sharing between devices)
- Graphic EQ mode, bass/treble tone controls, balance
- Diagnostic sweep, peak marks, A/B
- Update checker, website and Help links, screenshot tests, the docs site, Homebrew cask workflows
- Universal binary (arm64 only)

---

## 2. Architecture

```
┌──────────────────────── EQ Bar.app ────────────────────────┐
│  SwiftUI (main thread)                                     │
│   MenuBarExtra panel (view only)   Editor window           │
│            │      ▲                     │      ▲           │
│            ▼      │ CoreListener        ▼      │           │
│   ┌─────────────────── UniFFI bindings ──────────────────┐ │
│   │  Rust core (libeqcore.a)                             │ │
│   │   Core API ─► control thread ─► Engine (upstream)    │ │
│   │               ▲   store (profiles.json)    │         │ │
│   │   Core Audio listeners                IOProc (RT)    │ │
│   └──────────────────────────────────────────────────────┘ │
└────────────────────────────────────────────────────────────┘
```

### Repo layout

Keep the Rust crate at the repo root with upstream's paths, so cherry-picks apply cleanly. The Swift app lives in `app/`.

```
Cargo.toml           [lib] crate-type = ["staticlib", "lib"], plus a bin target for the CLI
src/
  lib.rs             module tree + UniFFI scaffolding
  main.rs            CLI only: --status, --headless [--watch]
  ffi.rs             the UniFFI surface (Core object, records, CoreListener)
  core/
    adapter.rs       DeviceProfile -> upstream EqState
    control.rs       control thread + reconcile loop
    listeners.rs     Core Audio property listeners -> commands
    store.rs         profiles.json load/save (atomic, debounced)
    autoeq.rs        port of upstream import.rs
  audio/ dsp/ state.rs   frozen upstream core
app/
  EQ Bar.xcodeproj
  EQBar/
    EQBarApp.swift   @main: MenuBarExtra + Window("editor") scenes
    CoreModel.swift  @Observable wrapper around the Rust Core, hops events to MainActor
    Panel/           PanelView, DeviceHeader, MiniCurve, StatusRows
    Editor/          EditorView, DeviceSidebar, CurveEditor, BandTable, ImportSheet
    Shared/          Formatters (Hz/dB/Q), SymbolForTransport, LoginItem
    Generated/       UniFFI Swift bindings (generated, gitignored)
scripts/
  build-core.sh      cargo build + uniffi-bindgen; called from an Xcode build phase
docs/
  PLAN.md  UPSTREAM.md  PERF.md  plans/
```

### Rust ↔ Swift bridge (UniFFI 0.33, proc-macros, no UDL)

The Rust store is the single source of truth, so the headless CLI and the app behave the same way. Swift never writes `profiles.json`.

```rust
#[derive(uniffi::Object)] pub struct Core { /* channel to control thread */ }

#[uniffi::export]
impl Core {
    #[uniffi::constructor] fn start(listener: Arc<dyn CoreListener>) -> Result<Arc<Self>, CoreError>;
    fn snapshot(&self) -> Snapshot;                       // devices, active uid, status, limiter
    fn profile(&self, uid: String) -> Option<DeviceProfile>;
    fn set_profile(&self, uid: String, profile: DeviceProfile);   // live-applies + debounced save
    fn set_enabled(&self, uid: String, enabled: bool);
    fn set_limiter(&self, on: bool);
    fn copy_profile(&self, from: String, to: String);
    fn rename_device(&self, uid: String, name: String);
    fn forget_device(&self, uid: String);
    fn response_db(&self, profile: DeviceProfile, sample_rate: f64, points: u32) -> Vec<f32>;
    fn parse_autoeq(&self, text: String) -> Result<DeviceProfile, ImportError>;
    fn meters(&self) -> Meters;                           // peaks since last call + clipped flag
    fn shutdown(&self);                                   // drop engine, restore audio
}

#[uniffi::export(with_foreign)]
pub trait CoreListener: Send + Sync { fn state_changed(&self, snapshot: Snapshot); }
```

Records: `Snapshot { devices: Vec<DeviceInfo>, active_uid: Option<String>, status: EngineStatus, limiter: bool }`, `DeviceInfo { uid, name, transport, connected, sample_rate, configured, enabled }`, `DeviceProfile { enabled, preamp_db, bands }`, `Band { kind, freq, gain, q, enabled }`, and the `EngineStatus` enum: `Off`, `Running`, `Unsupported { reason }`, `NoAudioYet` (permission hint) and `Failed { message }`.

- `state_changed` runs on a Rust thread. `CoreModel` copies the snapshot onto the `MainActor` before any SwiftUI state changes.
- The curve maths is computed in Rust (`response_db`) from upstream's `Coeffs::magnitude_db`, so the drawn curve exactly matches what's processed. Swift only draws it.
- Build: an Xcode *Run Script* phase runs `scripts/build-core.sh`. That script runs `cargo build --release --target aarch64-apple-darwin`, then `uniffi-bindgen` (from the crate's own bin target) writes the Swift file, header and modulemap into `app/EQBar/Generated/`. The app links `libeqcore.a` plus `CoreAudio`, `AudioToolbox` and `Foundation`.

### Threads (Rust side)

| Thread | Owns | Does |
|---|---|---|
| Control | `Option<Engine>`, store, current device UID | Starts, stops and rebuilds the engine. Debounces device events. Pushes `ChainParams`. Calls `CoreListener` |
| Core Audio listener callbacks | Nothing | Forward events to the control thread, then return immediately |
| IOProc (real-time) | `Chain`, rtrb consumer | DSP only, unchanged from upstream |

FFI calls from Swift just send a command over a channel and return. Nothing blocks the main thread, including `Engine::start`, which can wait briefly while an aggregate's streams appear.

### Control thread

Commands: `DefaultOutputChanged`, `DevicesChanged`, `DeviceAliveChanged`, `SampleRateChanged`, `ServiceRestarted`, `SystemDidWake` (sent from Swift via `NSWorkspace.didWakeNotification`), `ProfileChanged`, `LimiterChanged`, `Shutdown`.

- Debounce device events by about 150 ms, then re-read the default output and reconcile.
- Reconciling means: if the profile is missing or disabled, drop the engine (audio goes back to normal). If it's enabled, start the engine, or push new params if it's already running on that device.
- For sample-rate change, wake from sleep and service restart, do a **full teardown and rebuild** of the tap and the aggregate. Developer forum reports show that restarting only the IOProc or only the aggregate can leave the tap delivering silence.
- Port upstream's retry and backoff (`RETRY_FIRST`/`RETRY_MAX` in `src/app.rs`) and its "no audio after 8 s" hint, which becomes `EngineStatus::NoAudioYet`.

### Device events (replaces upstream's 500 ms poll)

Register with `AudioObjectAddPropertyListener` on:

- the system object: `kAudioHardwarePropertyDefaultOutputDevice`, `kAudioHardwarePropertyDevices`, `kAudioHardwarePropertyServiceRestarted`
- the active device: `kAudioDevicePropertyNominalSampleRate`, `kAudioDevicePropertyDeviceIsAlive` (re-register on each device change)

### Frozen upstream core

Leave these files unedited:

```
src/audio/{mod,tap,aggregate,devices,engine}.rs
src/dsp/{mod,biquad,chain,stages,response,sweep,graphic}.rs
src/state.rs        (only its EqState / Band / FilterKind types are used)
```

`dsp` and `engine` depend on `crate::state::EqState` and `dsp::sweep`, so keep those files and map profiles onto them in one adapter:

```rust
fn eq_state(profile: &DeviceProfile, limiter: bool) -> EqState {
    EqState {
        mode: Mode::Parametric,
        bands: profile.bands.iter().filter(|b| b.enabled).map(to_band).collect(),
        preamp_db: profile.preamp_db,
        clip_protection: limiter,
        bypass: false,
        ..EqState::default()   // graphic, tone, balance neutral; sweep.enabled is false
    }
}
```

Put `#[allow(dead_code)]` on the frozen modules so `clippy -D warnings` passes. If the frozen core really needs a change, make it a separate small commit and log it in `docs/UPSTREAM.md`.

### Data model

`~/Library/Application Support/local.brad.eqbar/profiles.json`, written by Rust only. It's atomic (temp file, then rename) and debounced by 1 s.

```json
{
  "version": 1,
  "limiter": true,
  "devices": {
    "AppleUSBAudioEngine:Audioengine:A2+:...": {
      "name": "Audioengine A2+",
      "transport": "usb",
      "enabled": true,
      "preamp_db": -3.5,
      "bands": [
        { "kind": "low_shelf", "freq": 105.0, "gain": -2.0, "q": 0.71, "enabled": true },
        { "kind": "peak",      "freq": 2800.0, "gain": 1.5, "q": 1.4,  "enabled": true }
      ],
      "last_seen": "2026-12-20T14:30:00+11:00"
    }
  }
}
```

- The device UID is the key. The stored name lets disconnected devices still show properly.
- Each band has its own `enabled` flag. Disabled bands are filtered out before reaching the DSP.
- A device seen for the first time is recorded with `enabled: false` and no bands, so it shows as "Not set up".
- If `profiles.json` is unreadable, back it up to `profiles.json.bad-<timestamp>`, start empty, and report it in the snapshot so the panel can show a one-line notice.

---

## 3. UI design (SwiftUI, macOS 27.3)

### App shell

- Set `LSUIElement = YES` in Info.plist, so there's no Dock icon.
- `@main` has two scenes: `MenuBarExtra(...) { PanelView() }.menuBarExtraStyle(.window)` and `Window("Edit Bands", id: "editor") { EditorView() }`.
- *Edit Bands…* calls `openWindow(id: "editor")` and `NSApp.activate()`, then closes the panel.
- The menu bar icon is an SF Symbol (try `slider.vertical.3` and verify it exists). Dim it (opacity 0.45) when the current device is Off, unsupported or failed, so you can tell at a glance whether EQ is active.
- Open at Login uses `SMAppService.mainApp` from Swift.

**Verify early (Phase 2):** confirm the panel can be closed from code when *Edit Bands…* is clicked, and that the panel behaves properly under macOS 27's new status item rules. If `MenuBarExtra` falls short on either, switch to an `NSStatusItem` that uses macOS 27's `expandedInterfaceDelegate`, showing an `NSPanel` that hosts the same `PanelView` through `NSHostingView`. That's a small, contained Swift file, and the views don't change.

### Menu bar panel (view only, ~340 pt wide)

This matches the mockup we agreed on:

```
┌──────────────────────────────────────────┐
│ 🔊  Audioengine A2+                 [●━] │  device + on/off switch
│     USB · 48 kHz · EQ on                 │
│──────────────────────────────────────────│
│      ╭─╮                                 │  read-only curve
│ ────╯  ╰──────────╮____╭──────────────── │  dims when off
│ 20    100     1k      10k    20k         │
│ Preamp           −3.5 dB · 6 bands · ◉   │  ◉ clip lamp
│──────────────────────────────────────────│
│ Edit bands…                          ⌘E  │
│ Limiter                              On  │
│ Open at login                         ✓  │
│──────────────────────────────────────────│
│ Quit EQ Bar                          ⌘Q  │
└──────────────────────────────────────────┘
```

- The only things that change state from the panel are the switch, the Limiter row, Open at login, and Quit. There's no band or preamp editing here.
- Rows highlight on hover the way menu rows do, so the panel reads like a native menu extra.

Alternate states replace the curve block:

- **Not set up**: "No EQ for this device yet" + **Set Up EQ…**, which creates a flat profile, enables it, and opens the editor on that device.
- **Can't EQ**: for encoded passthrough on HDMI, for example. Show upstream's message and disable the switch.
- **No audio yet**: "Not hearing anything? Allow System Audio Recording" + a button that opens `x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture`.
- **Error**: a short message plus **Retry**.

The clip lamp polls `core.meters()` at 4 Hz through a `TimelineView` that exists only while the panel is on screen.

### Editor window

A `NavigationSplitView` with the standard Liquid Glass sidebar and a unified toolbar.

```
┌─────────────┬─────────────────────────────────────────────────────┐
│ ● A2+   EQ  │  Audioengine A2+                         [●━]       │
│ ○ AirPods   │  USB · 48 kHz · active                              │
│   Off       │  ┌───────────────────────────────────────────────┐  │
│ ○ MacBook   │  │ +12   ①        ②                ③             │  │  interactive curve
│   Speakers  │  │ ──╯╲──────╱╲─────────────╲__╱────────         │  │
│   Not set up│  │ −12  20   100    1k      10k   20k            │  │
│             │  └───────────────────────────────────────────────┘  │
│             │  On  Type        Freq      Gain     Q               │
│             │  ☑   Low shelf   105 Hz   −2.0 dB  0.71   ⊖         │  band table
│             │  ☑   Peak        2.8 kHz  +1.5 dB  1.40   ⊖         │
│             │  [+ Band]  Preamp −3.5 dB [Auto]   [Import AutoEq…] │
└─────────────┴─────────────────────────────────────────────────────┘
```

**Sidebar.** Connected devices first, then the rest. Each row has a status dot (active / connected / disconnected) and a state label: EQ, Off or Not set up. The context menu has *Copy EQ to…*, *Rename* and *Forget Device*. The editor opens on the active device.

**Curve.**
- Drawn with SwiftUI `Canvas` from `core.response_db(...)` on a log frequency axis from 20 Hz to 20 kHz. The gain axis auto-ranges to ±12 dB and expands to ±24 dB when needed.
- The combined response is a heavy line, each band's response faint, with numbered handles in the accent colour.
- Drag a handle (`DragGesture`) to change frequency and gain. Scroll or pinch (`MagnifyGesture` plus a scroll-wheel handler) changes Q. Double-click empty space adds a peak band. Selection stays in sync with the band table.
- Recompute the curve only when the profile changes (debounce to the display's frame rate while dragging).
- Each handle gets an accessibility label like "Band 2, peak, 2.8 kilohertz, plus 1.5 decibels" and adjustable actions.

**Band table.**
- SwiftUI `Table` or a `Grid` with an on toggle, a type picker (Peak, Low shelf, High shelf, Low pass, High pass), and frequency, gain and Q fields, plus delete.
- Fields take loose input ("1.2k", "2800", "-3", "3 dB") and clamp to upstream's ranges: 20 Hz to 20 kHz, ±24 dB, Q 0.1 to 18. Gain is disabled for the pass filters.
- Arrow keys nudge the focused field: frequency by 1/12 octave (Shift for 1/3), gain by 0.1 dB (Shift for 1 dB), Q by 0.05.
- 16 bands at most.

**Preamp and Auto.** *Auto* sets the preamp to the negative of the curve's highest positive peak, rounded to 0.5 dB.

**Import AutoEq.** Use `.fileImporter` for `.txt`, or paste from the clipboard. Parse it in Rust with `core.parse_autoeq`. Import replaces the bands and preamp, and can be undone.

**Undo/redo.** Use the window's `UndoManager`, with one group per drag or field commit. Undo calls `set_profile` with the previous profile.

**Live apply.** Every edit calls `set_profile` straight away (upstream's smoothing prevents clicks). Rust debounces the save.

---

## 4. Phases

Each phase starts in plan mode, ends at a review checkpoint where you test by hand, and commits once per logical change.

### Phase 0: fork and baseline

- Fork into your GitHub account as `eqbar` (GPL-3.0 stays), bring it into the project folder, add the `upstream` remote, and create `docs/UPSTREAM.md` recording the base commit (`4ebb925`, v0.7.1) and the frozen file list.
- Build upstream as-is (arm64 only), run it from the bundle, and confirm it works on 27.3. Record baseline RSS, idle CPU, CPU while playing, and binary size in `docs/PERF.md`.

**Checkpoint:** baseline numbers recorded. **Quit and remove upstream EQ.app from Login Items before testing anything**, because two process taps on the same device from different processes interfere with each other.

### Phase 1: headless Rust core + FFI surface

- Strip everything on the removed list. Delete the egui UI and `app.rs` once their device, retry and silence-hint logic has been ported into the control thread.
- Add `lib.rs`, `core/*` and `ffi.rs` with the UniFFI surface above. Turn `main.rs` into a CLI-only target, with `--headless --watch` logging every device event and reconcile decision.
- Add `scripts/build-core.sh` (staticlib plus generated Swift bindings into `app/EQBar/Generated/`).
- Unit tests: store round-trip and corrupt-file backup, the adapter mapping, debounce coalescing, reconcile decisions (table-driven: unknown, off, on, unsupported, failed), AutoEq parsing (port upstream's tests), and that `response_db` matches upstream's `Stages::magnitude_db`.

**Checkpoint:** with `eqbar-cli --headless --watch` running in a visible Terminal window, switch outputs. Enabled devices process, Off devices create no tap, unplugging falls back cleanly, and a sample-rate change rebuilds. `build-core.sh` produces the library and bindings.

### Phase 2: SwiftUI app shell and panel

- **One-off manual step:** you create the Xcode project (UI steps are in the Claude Code prompt file). Claude Code takes over from there.
- Run Script phase, linking, Info.plist (`LSUIElement`, `NSAudioCaptureUsageDescription`), and entitlements: App Sandbox off (like upstream), Hardened Runtime on with Audio Input.
- `CoreModel` with listener hop to the `MainActor`. `MenuBarExtra` panel exactly as in §3, with all its states, the dimmed icon state, Open at Login, Quit (calls `core.shutdown()` first).
- Run the `MenuBarExtra` checks from §3 and switch to the `NSStatusItem` fallback if needed.

**Checkpoint:** click the icon and the panel opens and closes like a system menu extra. The switch turns EQ on and off per device, and the panel updates live when you switch outputs while it's open. No Dock icon. Idle CPU is 0.0% with the panel closed.

### Phase 3: editor window

- Sidebar, curve editor, band table, preamp and Auto, undo/redo, live apply. *Set Up EQ…* and *Edit bands…* open the editor on the right device.

**Checkpoint:** build an A2+ profile from scratch by typing alone and again by dragging alone. Undo works across both. Closing the editor brings memory back near the Phase 2 idle figure.

### Phase 4: import and polish

- AutoEq import (file and paste), *Copy EQ to…*, rename, forget, the clip lamp, keyboard nudging, accessibility labels and tooltips.

**Checkpoint:** import an AutoEq headphone profile and confirm it matches the source. Copy it to a second device.

### Phase 5: hardening, performance, install

- Soak test: sleep and wake, Bluetooth headphones switching into call mode (A2DP to HFP rate change), unplugging the active USB device mid-playback, `sudo killall coreaudiod`, and switching outputs rapidly 20 times.
- Idle investigation: measure CPU with nothing playing. If the IOProc keeps firing at idle, decide whether stopping the engine after a period of silence is worth it. Only do it if the numbers justify it.
- Release build signed with your personal team, installed to `/Applications`, Open at Login enabled. Update `docs/PERF.md`.

**Checkpoint:** a week of daily use with no audio dropouts or stuck mutes.

---

## 5. Targets

These are goals to measure against the Phase 0 baseline, not guarantees.

| Metric | Target |
|---|---|
| CPU, panel and editor closed, no audio playing | 0.0% |
| CPU while playing through 8 bands | under 1% of one core |
| Memory, idle, no windows | under 45 MB |
| Memory with editor open | under 100 MB |
| Device switch to correct EQ audible | under 300 ms |
| Wakeups while idle (Activity Monitor › Energy) | near zero |

---

## 6. Signing and the audio-capture permission

macOS ties the System Audio Recording permission to the app's code signature. Upstream signs ad hoc, which changes on every build, so you'd re-approve the permission each time. With Xcode it's simpler: open Xcode › Settings › Accounts, sign in with your Apple ID, and pick that *Personal Team* under the target's Signing & Capabilities. Builds then share a stable identity and the permission sticks.

---

## 7. Syncing with upstream

```
git fetch upstream
git log --oneline <last-synced>..upstream/main -- src/audio src/dsp src/state.rs
git cherry-pick <sha>        # engine/DSP fixes only
```

Update the "last synced" commit in `docs/UPSTREAM.md` after each sync. Skip upstream UI and feature commits.

---

## 8. Risks

| Risk | Mitigation |
|---|---|
| `MenuBarExtra` can't close the panel from code, or misbehaves under macOS 27's status item rules | Check it first in Phase 2. The fallback is an `NSStatusItem` + `NSPanel` hosting the same SwiftUI views |
| Two toolchains (cargo + Xcode) drift | One build script called from Xcode. Generated bindings are gitignored and rebuilt every build |
| Calls from Rust threads into Swift | Every `CoreListener` callback hops to the `MainActor` before touching state. The listener does no work on the Rust thread |
| Tap delivers silence after a sample-rate change | Full tap + aggregate rebuild on every rate change (§2) |
| Two taps on one device fight | Single-instance lock, and upstream EQ.app must not be running |
| Bluetooth or AirPlay UIDs change between sessions | Log the UID on each switch in `--watch` mode. *Copy EQ to…* covers duplicates. Matching by name can be added later if needed |
