# Phase 5 plan: hardening, performance, install

Status: approved 2026-12-20.

Goal (PLAN §4 Phase 5): survive the soak tests, settle the idle-CPU question with numbers, and install a signed Release build in /Applications with Open at Login.

## 1. Idle investigation (me, measured first)
- Measure the Release app's CPU over 60 s in three states:
  - EQ on, nothing playing;
  - EQ on, playing;
  - EQ off.
- Use cumulative `ps -o time` plus wakeups from `top`.
- Upstream fired its IOProc at idle (≈0.8%). If ours does too, I'll write up the numbers and the trade-off: stopping the engine after N seconds of silence saves that CPU, but the first sound after a pause would be unequalized until the engine restarts (≈100–300 ms, measured).
- You decide whether to build it. If yes, it goes in `reconcile`/`control` as a tested decision, with no frozen-file changes.

## 2. Hardening (code)
- Run the existing hardware tests (`cargo test -- --ignored`) and the headless watcher through each soak step, reading its log for wrong decisions.
- Likely fixes, made only if a soak step shows them needed:
  - debounce rapid output switches;
  - make sure a coreaudiod restart rebuilds rather than wedges;
  - handle a rate change on a Bluetooth device switching into call mode.
- Each fix comes with a reconcile table test.
- Check that a failed or wedged engine never leaves the system muted: Quit, crash or kill all restore audio.

## 3. Release build and install
- Build the Release configuration with `xcodebuild -configuration Release` into `build/` and check the signature: personal team, hardened runtime, the audio-input entitlement, arm64 only.
- New `scripts/install.sh`:
  - builds Release;
  - quits a running EQ Bar;
  - copies the app to `/Applications/EQ Bar.app` with `ditto`;
  - opens it.
- Writing to /Applications is outside this folder, so you run the script yourself (or tell me to). It never touches launch agents.
- Open at Login gets turned on from the installed app's panel, so the login item points at /Applications and not at the Debug build. I'll tell you to untick the Debug one first.
- An app icon from the existing `scripts/make-icon.sh`, if it suits (Finder and Login Items show it). I'll show you before committing.

## 4. Docs
- PERF.md gets the Release numbers: binary and bundle size, RSS idle and playing, CPU in the three states, wakeups.
- README gets install instructions. CLAUDE.md gets anything the soak teaches.
- Code-simplifier over any new code.

## Checkpoint
- **You run the soak list:**
  - sleep and wake;
  - Bluetooth headphones going into call mode;
  - unplugging the active device mid-playback;
  - `sudo killall coreaudiod`;
  - 20 rapid output switches.
- **Carried-over device tests:** Copy EQ to, Forget, Set Up EQ… on a new device, switching devices.
- **Then a week of daily use** with no dropouts or stuck mutes.

## Progress (2026-12-20)

- Idle: measured on the installed Release build (docs/PERF.md). Decision: no stop-after-silence.
  Devices that aren't set up are already Off and get no engine.
- Release build: personal team, hardened runtime, only the audio-input entitlement (no
  get-task-allow). Installed with `scripts/install.sh`.
- Soak, MacBook speakers, headless watcher: sleep and wake PASS; `sudo killall coreaudiod`
  PASS (EQ back within seconds, no stuck mute). Closing the watcher's Terminal mid-run restored
  normal audio. The logs were lost with the window; the results are by ear.
- To do, at the monitor: unplugging the Audioengines mid-playback, 20 rapid output switches,
  Bluetooth call mode; the leftover device tests (Copy EQ to, Forget, Set Up EQ… on a new
  device, switching devices); then the week of daily use.

## Wrap-up (2026-12-20)

- App icon (faders on blue, layered Icon Composer icon) and a matching 18 pt menu bar glyph.
- Installed from `scripts/install.sh`.
- Handed over for the week of daily use. The remaining soak and device tests happen during it,
  and anything that goes wrong comes back as a bug report:
  - unplugging the Audioengines mid-playback;
  - 20 rapid output switches;
  - Bluetooth call mode;
  - Copy EQ to, Forget, Set Up EQ… on a new device;
  - switching devices.

## Week-of-use results

- Switching output mid-playback (Audioengines → MacBook speakers): EQ stopped and moved with
  the output. The editor stayed on the old device until `d77d358` made it follow the output.
  Retested: PASS.
- Unplugging the Audioengines mid-playback: output fell back to the MacBook speakers with no
  EQ (not set up), as expected. PASS.
- Plugging the Audioengines back in mid-playback: EQ came back with the output. PASS.
- 20 rapid output switches: audio played where it could during the switching, and it settled
  on the last device picked with the right EQ state. PASS.
- Connecting Bluetooth headphones: they appeared as a new device, became the output and showed
  as Not set up (no EQ). PASS. Call mode still to test.

## Additions during the week

- AutoEq export (`7474dc2`): Export AutoEq in the editor saves the bands and preamp as a
  ParametricEQ.txt, or copies it to the clipboard. A `# EQ Bar: <device>` comment heads the
  file (kept by choice; Equalizer APO skips comments). Tested: the export matches the editor.
- Device symbols in the sidebar (`500721c`): each row leads with the panel's symbol for the
  device, and the status dot moved to the trailing edge. AirPods get their model's symbol:
  `airpods.pro.gen3` for AirPods Pro (Pro 2 shares the name), `airpods.max` for AirPods Max
  (macOS 27 has no Max 2 symbol yet), `airpods.gen4` for plain AirPods. Checked by eye.
