# Phase 0 plan: fork and baseline

## What I found (read-only, nothing changed yet)
- PROJECT_PLAN.md read in full. Upstream main is still exactly 4ebb925, so there is nothing newer to worry about.
- 4ebb925 is not the v0.7.1 tag itself: the tag is c8acb06, and 4ebb925 is one docs-only commit after it (CLAUDE.md, README.md). I'll record both in UPSTREAM.md: base 4ebb925, which is v0.7.1 plus docs.
- **Blocker: no Rust toolchain.** `cargo` and `rustup` aren't on PATH. Upstream needs Rust 1.95 or newer, plus the aarch64-apple-darwin target.
- **Conflict: bundle.sh builds a universal binary.** It always runs cargo for both arm64 and x86_64 and then runs `lipo`, so it can't build arm64 only as it stands (see question 2).
- Closing upstream's window only hides it: the tray stays up and polls devices every 500 ms. So "idle with the window closed" is a real state we can measure.

## Steps (after your go-ahead)
1. Save this plan as docs/plans/phase-0.md. It goes into the first commit.
2. Run `gh repo fork dylenq/macos-parametric-eq --fork-name eqbar --clone=false`.
3. In this folder: `git init -b main`, add `origin` (bwarren85/eqbar) and `upstream` (dylenq), fetch both, then `git checkout -b main --track origin/main` so the working tree is 4ebb925. PROJECT_PLAN.md is untracked, so checkout won't touch it.
4. Check that HEAD is 4ebb925, then `git mv`-equivalent: move PROJECT_PLAN.md to docs/PLAN.md and add docs/plans/phase-0.md. Commit "docs: add EQ Bar plan".
5. docs/UPSTREAM.md: base commit, tag relationship, frozen file list (§2), the sync recipe (§7), an empty "frozen-file changes" log and a "last synced" line. Own commit.
6. Before building, check gates: clippy and test pass on the untouched upstream tree. Baseline only, no fixes.
7. Build arm64 only, using whichever route you pick in question 2. Output is target/EQ.app, signed ad hoc with the hardened runtime, bundle ID com.dylenq.eq (upstream's, unchanged).
8. Stop and ask you to launch target/EQ.app yourself, grant System Audio Recording, play audio and confirm the EQ is audible on 27.3.
9. Measure the process you launched with `ps -o rss=,%cpu= -p <pid>`, once a second for 60 s per state, in the foreground. The states: window closed with nothing playing; window closed while playing. I'll ask you before each state.
10. Note on sampling: ps %cpu is a decaying average, so I'll report median and max RSS/CPU per state and include the raw samples in PERF.md. Binary size comes from `stat` on Contents/MacOS/eq and `du -sh` on the bundle.
11. Write docs/PERF.md (machine, macOS build, method, numbers, which audio played). Own commit.
12. Write a new CLAUDE.md for EQ Bar. It carries upstream's gotchas: no nested aggregates, hand-edit Info.plist, the objc2 isEqual panic. It adds this project's rules: frozen files, RT rules, Rust owns the store, the MainActor hop. Own commit. Upstream's CLAUDE.md gets replaced, not kept beside it.
13. Run code-simplifier: no new code in this phase, so I'll note it as N/A.
14. Checkpoint: what to test by hand. Then quit EQ.app and remove it from Login Items before Phase 1.

## Not doing
- No push to origin unless you ask. Nothing runs in the background. No edits to frozen files.

## Questions
1. Rust: please install rustup (`rustup-init` from rustup.rs, not Homebrew) and run `rustup target add aarch64-apple-darwin`. OK, or do you already have it somewhere off PATH?
2. arm64 only: (a, my pick) run bundle.sh's steps by hand for one target, using a throwaway copy of the script in the scratchpad so the repo stays as-is; (b) commit a small patch to bundle.sh now, though Phase 1 rewrites it anyway; (c) build universal as-is, which needs the x86_64 target too.
3. Should I push the Phase 0 commits to your fork at the checkpoint, or keep everything local until you say?
