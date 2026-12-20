# Phase 4 plan: import and polish

Status: approved 2026-12-20.

Goal (PLAN §4 Phase 4): AutoEq import (file and paste), Copy EQ to…, rename, forget, the clip lamp, keyboard nudging, accessibility labels and tooltips.

Phase 3 already built Copy EQ to…, Rename, Forget, keyboard nudging and most accessibility labels. They're tested in this checkpoint, where you have a second device. New work:

## Rust (additive, no frozen files)
- `parse_autoeq` returns a record `{ profile, skipped }` instead of just the profile. The parser already counts filters it left out (unsupported types, or more than 16), but the FFI drops the count, so the editor can't say "2 filters skipped".

## AutoEq import (editor)
- An **Import AutoEq…** button in the footer, with a menu offering *From File…* (`.fileImporter` for `.txt`) and *Paste from Clipboard*.
- Parsed in Rust. The import replaces bands and preamp as one undo step named "Import AutoEq". EQ on/off is untouched.
- Errors show in an alert with the parser's message. Skipped filters show as a short note under the curve until the next edit.
- The file is read once through a security-scoped URL and not kept.

## Clip lamp (panel)
- A small dot at the end of the preamp line (PLAN mockup ◉).
- `TimelineView(.periodic(by: 0.25))` calls `core.meters()` only while the panel is on screen and EQ is running, so idle cost stays zero.
- The dot shows one of three states:
  - grey when quiet;
  - green when signal is present;
  - red for 2 s after any clip.
- Accessibility value: "Quiet" / "Signal" / "Clipped". Tooltip: "Clip indicator: turns red when the output clips".

## Tooltips and accessibility pass
- Add `.help` to every icon-only or non-obvious control:
  - in the editor: the delete button, the type picker, Auto, Add Band, and Import;
  - in the panel: the switch.
- Review VoiceOver names on the panel, sidebar, table and curve handles. Fix anything unnamed.

## Tests
- Rust: the FFI import record (profile plus skipped count).
- Swift: import as one undo step; lamp state logic (pure function of meters plus last-clip time).

## Finish
- Impeccable polish (native first), code-simplifier, CLAUDE.md, and PERF.md (idle with the panel open and the lamp polling).
- Commits run clippy, cargo test and xcodebuild test. No project-file changes expected.

## Checkpoint
- Import an AutoEq headphone profile (`ParametricEQ.txt` from autoeq.app). Confirm the bands and preamp match the file, and undo reverts the import.
- Paste import. Watch the clip lamp with a loud boost.
- Copy the profile to a second device.
- Carried over: Forget Device, Set Up EQ… on a new device, switching devices, unplugging the active device.

## Checkpoint results (2026-12-20, MacBook built-in speakers)

- PASS: AutoEq import from a file matches the source (preamp, types, frequency, gain, Q);
  undo reverts the whole import in one step and redo restores it; paste import; nonsense on
  the clipboard is refused.
- Clip lamp: steady green with music, grey when paused, red for 2 s on a clip with the
  limiter off. (With the limiter on, the output never reaches full scale, so it never goes
  red, which is correct.)
- Fixed at the checkpoint: the lamp stayed grey. Two causes:
  - the panel keeps its views alive between openings, so onAppear/onDisappear can't say
    whether it's on screen; the lamp now watches its window's visibility;
  - the engine's peaks arrive in bursts (one 0.25 s read in three), so the lamp now holds
    "signal" for 0.75 s, as upstream's UI held its peak.
- NOT TESTED (no second device to hand): Copy EQ to, Forget Device, Set Up EQ… on a new
  device, device switching, unplugging the active device. Carried to Phase 5.
