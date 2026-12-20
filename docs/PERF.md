# Performance

## Phase 0 baseline: upstream EQ 0.7.1, as-is

Measured 2026-12-20 on a MacBook Air (Apple M5, 16 GB), macOS 27.3 (26C62).

**Build.** Upstream at `4ebb925`, release, arm64 only, built from a scratch copy of
`scripts/bundle.sh` with the x86_64 target and `lipo` removed. Ad hoc signature, hardened runtime,
bundle ID `com.dylenq.eq`.

**Setup.** Output: MacBook Air Speakers at 48 kHz. Equalizer on, 7 parametric bands (6 peaks at
0 dB and a high shelf, 3 kHz, −15 dB, Q 0.71), preamp 0 dB, Clip Protection on (upstream's
default). The window was closed, with EQ running from its menu bar icon. Music played from a
music app for the "playing" state.

| Metric | Idle (nothing playing) | Playing |
|---|---|---|
| Binary size (`Contents/MacOS/eq`) | 15,070,592 bytes (14.4 MiB) | |
| Bundle size (`du -sh`) | 16 MB | |
| RSS | 140.8 MB (144,192 KB, steady) | 140.3 MB (143,664 KB, steady) |
| CPU, cumulative time | **0.8% of one core** (0.24 s in 30 s) | **0.8% of one core** (0.24 s in 30 s) |
| CPU, `top` instantaneous | 0.0–0.7% | 0.0–0.7% |
| CPU, `ps %cpu` median / max | 0.0 / 0.6 | 0.0 / 0.4 |
| Idle wakeups (`top` IDLEW) | about 3 a second | about 3 a second |

### How it was sampled

- **RSS and `ps %cpu`:** `ps -o rss=,%cpu= -p <pid>`, once a second for 60 s per state, in the
  foreground, against the EQ process the user launched from `target/EQ.app`. RSS didn't change
  by a single KB within a run.
- **Cumulative CPU:** macOS's `ps %cpu` is a decaying estimate and under-reads short, regular
  work: it gave a median of 0.0% while `top` showed 0.7%. So the CPU figure we rely on is
  `ps -o time=` read 30 s apart, as CPU seconds divided by wall seconds. A 3 s settle came
  before the idle run.
- **Idle wakeups:** `top -l 3 -s 2 -pid <pid> -stats pid,cpu,threads,idlew`, read as the
  increase in IDLEW between samples. This is approximate.
- **Binary and bundle size:** `stat -f %z` on the binary and `du -sh` on the bundle.

### Findings

- **CPU is the same idle and playing.** With EQ on, upstream's tap, aggregate and IOProc keep
  running whether or not anything plays, so the DSP cost never stops. That 0.8% at idle is what
  Phase 5's idle investigation should compare against. For EQ Bar it applies only to devices
  set to On: Off devices get no engine at all.
- **Memory is mostly the egui/wgpu stack.** About 141 MB stays resident with the window closed.
  EQ Bar's target is under 45 MB, which depends on dropping eframe/wgpu.
- **The 500 ms device poll and egui repaint** add to the idle wakeups. EQ Bar replaces the poll
  with Core Audio property listeners.

### Against the targets (docs/PLAN.md §5)

| Metric | Target | Upstream baseline |
|---|---|---|
| CPU, no UI, nothing playing | 0.0% | 0.8% |
| CPU while playing (8 bands) | under 1% of one core | 0.8% (7 bands) |
| Memory, idle, no windows | under 45 MB | 141 MB |
| Binary size | (no target) | 14.4 MiB |

## Phase 2: EQ Bar app, idle (2026-12-20)

Debug build, panel closed, active device Off (so no engine), measured over 60 s after a
10 s settle with cumulative `ps -o time`.

| Measure | EQ Bar | Upstream baseline |
| --- | --- | --- |
| CPU | 0.01 s in 60 s (≈0.02% of one core) | 0.8% |
| RSS | 77 MB | ≈141 MB |
| Bundle (Debug) | 7.7 MB | 16 MB (Release, universal) |

A device with EQ on still runs upstream's IOProc (about 0.8%, see the baseline). Release
numbers come in Phase 5.

## Phase 3: editor window (2026-12-20)

EQ on, music playing, Debug build. RSS before opening the editor, then after each of three
open-and-close cycles: 145.6, 145.8, 146.0, 146.1 MB. The window adds no lasting memory, as SwiftUI
keeps the closed window's contents and reuses them. With EQ on and nothing playing it's ≈81 MB:
most of the playing figure is the audio engine, as with upstream (≈141 MB playing).

## Phase 5: Release build, installed (2026-12-20)

`/Applications/EQ Bar.app`, Release, arm64. Binary 8.5 MB, bundle 8.1 MB (upstream: 15 MB
binary, 16 MB bundle). CPU is cumulative `ps -o time` over 60 s.

| State | CPU (one core) | RSS |
| --- | --- | --- |
| EQ on, nothing playing | 0.83% (0.50 s) | 91 MB |
| EQ on, playing | 0.68% (0.41 s) | 91 MB |
| EQ off | 0.02% (0.01 s) | 90 MB |
| Upstream, idle or playing | 0.8% | ≈141 MB |

`top`'s IDLEW column is cumulative since launch, not a rate: it rose by only 1–2 a second
across these samples, so it doesn't count the IOProc's callbacks. CPU time is the measure.

**Decision: no stop-after-silence.** A running engine costs ≈0.8% whether or not anything
plays, as upstream's did. Stopping it after a silence would leave the first moments after every
pause unequalized while the engine restarts, and rebuilding the tap risks a click or gap: the
failure modes the Phase 5 week of use is meant to rule out. Devices set to Off, which is every
device until it's set up, already get no engine and cost 0.02%. With EQ only on for the
speakers it's built for, the idle cost only applies while they're the output.
