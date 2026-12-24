# Upstream

EQ Bar is a fork of [dylenq/macos-parametric-eq](https://github.com/dylenq/macos-parametric-eq) (GPL-3.0-only).

## Base

- Base commit: `4ebb9258a207783bc1ee3faab4d8f0f6c52c7cfd` (`4ebb925`), "docs: release steps include the guide pages' footer version".
- That commit is tag `v0.7.1` (`c8acb06`) plus one docs-only commit, which touched only `CLAUDE.md` and `README.md`. The engine and DSP code are the same as v0.7.1.
- Last synced: `2fa6987` (2026-12-24, v0.7.3). No frozen file changed. The v0.7.3 importer fixes (decimal commas, touching units, grouped thousands) were ported by hand into `src/core/autoeq.rs`; the v0.7.2 license notices were skipped.

## Frozen files

Leave these as upstream wrote them, so engine fixes can be cherry-picked:

```
src/audio/mod.rs
src/audio/tap.rs
src/audio/aggregate.rs
src/audio/devices.rs
src/audio/engine.rs
src/dsp/mod.rs
src/dsp/biquad.rs
src/dsp/chain.rs
src/dsp/stages.rs
src/dsp/response.rs
src/dsp/sweep.rs
src/dsp/graphic.rs
src/state.rs        (only EqState / Band / FilterKind are used)
```

To check that none of them has changed since the base:

```
git diff --stat 4ebb925 -- src/audio src/dsp src/state.rs
```

## Syncing

```
git fetch upstream
git log --oneline <last-synced>..upstream/main -- src/audio src/dsp src/state.rs
git cherry-pick <sha>        # engine/DSP fixes only; skip UI and feature commits
```

After each sync, update "Last synced" above.

## What EQ Bar removed or moved (not frozen; skip upstream commits that touch these)

- Removed in Phase 1: `src/{app,ab,appkit,history,login,menu,tray}.rs` and `src/ui/` (the egui
  app), the website under `docs/`, `.github/workflows/{cask,release}.yml`,
  `scripts/{bundle.sh,bump-cask.sh,site-extras.py}` and `.env.example`.
- Moved: `src/import.rs` became `src/core/autoeq.rs` (it now parses into a `DeviceProfile`),
  upstream's `--status` moved from `src/main.rs` to `src/core/status.rs`, and the instance lock
  moved to `src/core/lock.rs`. AutoEq parser fixes upstream can be ported by hand.
- `app.rs`'s device following, retry backoff and silence hint are reimplemented in
  `src/core/control.rs` and `src/core/reconcile.rs`.

## Changes to frozen files

Every change to a frozen file goes in its own commit and is logged here, with the reason.

| Date | Commit | File(s) | Why |
|---|---|---|---|
| (none yet) | | | |
