# Phase 3 plan: editor window

Status: approved 2026-12-20.

Goal (PLAN §3 editor, §4 Phase 3): sidebar, interactive curve, band table, preamp and Auto, undo/redo, live apply. Set Up EQ… and Edit Bands… open the editor on the right device. AutoEq import stays in Phase 4.

## Rust (small, additive)
- Export a `limits()` record (max bands 16, freq 20 Hz–20 kHz, ±24 dB, Q 0.1–18) from upstream's constants, so Swift doesn't duplicate them.
- Export `band_response_db(band, sample_rate, points)` for the faint per-band curves, if `response_db` on a one-band profile isn't accurate enough. Adapter tests cover it either way.
- No changes to frozen files.

## Swift model
- `EditorModel` (@MainActor @Observable), owned by the editor window. It holds the selected device uid, a working copy of that device's profile, the selected band, and the curve points.
- Every edit calls `core.setProfile` straight away (live apply; Rust debounces the save). While a handle is dragged, curve recomputes are coalesced to one per display frame.
- `CoreModel` gets `editorTarget: String?`. The panel sets it before opening the editor, so the editor opens on the device that Set Up EQ… or Edit Bands… was used for.
- Undo: the window's `UndoManager`. There's one group per drag, field commit, toggle, add, delete or Auto. Undo calls `setProfile` with the previous profile.

## Views (Editor/)
- `EditorView`: a `NavigationSplitView` with the standard sidebar and a unified toolbar.
- `DeviceSidebar`: connected devices first. Each row has a status dot and a label (EQ / Off / Not set up). The context menu has Copy EQ to…, Rename… and Forget Device.
- Detail header: the device name and switch, plus "USB · 48 kHz · active".
- `CurveEditor`: a Canvas with a log axis and a ±12 dB range that widens to ±24 dB. It draws a heavy combined line, faint per-band lines, and numbered accent handles.
  - Drag a handle to change frequency and gain. Scroll or pinch changes Q. Double-click empty space adds a peak band.
  - Each handle has an accessibility label and adjustable actions.
- `BandTable` (a Grid): on toggle, type picker, then frequency, gain and Q fields, plus delete.
  - Loose input ("1.2k", "-3 dB") is parsed by a tested `ValueParser` and clamped to the limits. Gain is disabled for the pass filters.
  - Arrow keys nudge: frequency by 1/12 octave (Shift for 1/3), gain by 0.1 dB (Shift for 1), Q by 0.05.
  - The table's selection stays in sync with the curve.
- Footer: + Band (disabled at 16), the preamp field, and Auto (−highest positive peak, rounded to 0.5 dB).

## Memory
- Measure RSS with the editor open, then after closing it. If SwiftUI keeps the closed window's state alive, drop the `EditorModel` on close so memory returns near the Phase 2 figure (77 MB).

## Tests
- Swift Testing for ValueParser, nudging, Auto preamp, undo grouping in EditorModel, and the frequency↔x mapping. Rust tests for the new exports.

## Finish
- Impeccable polish (native first), code-simplifier, CLAUDE.md, PERF.md.
- Each commit runs clippy, cargo test and xcodebuild test. Any project-file diff gets shown to you first (none expected).

## Checkpoint
- Build an A2+ profile by typing alone, then again by dragging alone. Undo works across both. Closing the editor brings memory back near idle.
- Carried over: Set Up EQ… on a new device, switching devices, and unplugging the active device.

## Checkpoint results (2026-12-20, MacBook built-in speakers)

- PASS: editor opens on the active device; a profile built by typing alone (loose input,
  arrow and Shift-arrow nudges while a field is being edited) and again by dragging alone
  (double-click to add, drag handles, scroll/pinch for Q); undo/redo across both, one step per
  drag; Auto preamp; title-bar and panel switches agree; Rename.
- Memory: opening and closing the editor three times added ≈0.5 MB (docs/PERF.md). The
  Phase 2 idle figure was measured with EQ off; the fair comparison is the figure before
  opening the editor.
- Fixed at the checkpoint: arrow keys in a field being edited, numeric column alignment,
  band curves drawn as filled areas, the title-bar switch's size and glass bubble.
- NOT TESTED (no second device to hand): Copy EQ to, Forget Device, Set Up EQ… on a new
  device, device switching, unplugging the active device. Carried to Phase 4.
