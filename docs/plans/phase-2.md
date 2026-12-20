# Phase 2 plan: SwiftUI app shell and panel

Status: approved 2026-12-20. Decisions: remove the UI-test target; clip lamp in Phase 4; testing Open at login from the Debug build is OK (turn it off afterwards).

## Things to flag

0. **Xcode 27 wrote the project in its new text format**, `EQ Bar.xcodeproj/project.xcproj`
   (JSON-like, documented in apple/xcode-project-format), not `project.pbxproj`. The ground
   rules about pbxproj apply to this file instead: keep edits minimal, prefer the xcconfig, and
   show the diff before committing. Edits are checked with Xcode's `xcrun xcprojformatter`. The
   format supports what we need:
   - one xcconfig per configuration (`specialized-configurations`);
   - script phases (`shell`, `script`, `input-paths`, `output-paths`, `run-on-every-build`);
   - folder exception sets.

   The template also brings:
   - `ENABLE_APP_SANDBOX = YES`, which we turn off, as upstream does;
   - `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`, so the Rust listener class must be marked
     `nonisolated`;
   - a UI-test target (`EQ BarUITests`), which isn't in the plan.
1. **The Xcode steps follow CLAUDE_CODE_PROMPT.md**, which you added to the working folder.
   That means Swift Testing is on (there will be a test target) and the project is saved
   inside `app/`.
2. **SwiftUI documents no way to close a `.window` MenuBarExtra from code.** The first build step
   is a spike to answer this. It tries `@Environment(\.dismiss)` inside the panel, and also checks
   whether activating the app and opening the editor closes the panel anyway.
   - If either works reliably, we keep MenuBarExtra.
   - If not, we switch to the documented macOS 27 fallback: an `NSStatusItem` with
     `expandedInterfaceDelegate`, showing an `NSPanel` (`NSHostingView(PanelView)`) in
     `statusItem(_:didBegin:)`, hiding it in `statusItemDidEndExpandedInterfaceSession`, and
     closing from code via `expandedInterfaceSession?.cancel()`. The views don't change.
3. **The dimmed icon is also a spike item.** A status-bar image is drawn as a template, so
   SwiftUI's `.opacity(0.45)` may be ignored. The fallback is an `NSImage` with alpha baked in,
   which fits naturally with the NSStatusItem route. `slider.vertical.3` exists on 27.3 (checked).
4. **The clip lamp is listed in both §3 (panel) and Phase 4.** I'll build it in Phase 4, as §4
   says. The Phase 2 panel line reads "Preamp −3.5 dB · 6 bands", without the lamp.
5. **Testing Open at login from a Debug build registers the copy in DerivedData.** Turn it off
   again after the test. Phase 5 installs to /Applications and turns it on for real.

## Your one-off manual step: create the Xcode project (from CLAUDE_CODE_PROMPT.md)

1. **Check signing.** In Xcode › Settings › Accounts, make sure you're signed in with your
   Apple ID, so a *Personal Team* exists. It gives builds a stable signature, so the audio
   permission sticks (PLAN §6).
2. **New project.** File › New › Project… › **macOS** › **App** › Next.
3. **Project options:**
   - Product Name `EQ Bar`.
   - Team: your Personal Team.
   - Organization Identifier `local.brad` (the bundle ID becomes `local.brad.EQ-Bar`; the
     xcconfig changes it to `local.brad.eqbar`).
   - Interface **SwiftUI**, Language **Swift**.
   - Testing System **Swift Testing**, Storage **None**.
4. **Save it.** Save it inside the repo's `app` folder and **untick "Create Git repository"**,
   because the repo already exists. Click Create, then quit Xcode.
5. **Tell me it's done.** Xcode will have made `app/EQ Bar/` holding `EQ Bar.xcodeproj`, an
   `EQ Bar/` source folder and an `EQ BarTests/` folder. I'll flatten that to PLAN §2's layout:
   - `app/EQ Bar.xcodeproj`
   - sources in `app/EQBar/`, next to the existing `Generated/`
   - tests in `app/EQBarTests/`

   That changes the synchronised folder paths in project.xcproj, and I'll show you the diff
   before committing.

## Build settings: app/EQBar.xcconfig (base configuration for both Debug and Release)

- **Identity and platform:** `PRODUCT_BUNDLE_IDENTIFIER = local.brad.eqbar`,
  `MACOSX_DEPLOYMENT_TARGET = 27.3`, `ARCHS = arm64`.
- **Info.plist:** `INFOPLIST_KEY_LSUIElement = YES`. `NSAudioCaptureUsageDescription` comes from a
  build-setting key if Xcode recognises it; otherwise from a minimal `app/EQBar/Info.plist`
  holding only that key, which is merged with the generated one.
- **Sandbox and hardened runtime:** `ENABLE_APP_SANDBOX = NO`, `ENABLE_HARDENED_RUNTIME = YES`,
  and `ENABLE_RESOURCE_ACCESS_AUDIO_INPUT = YES` (the Audio Input entitlement).
- **Linking the Rust library:**
  - `SWIFT_INCLUDE_PATHS = $(SRCROOT)/EQBar/Generated`, for the `eqcoreFFI` module map.
  - `LIBRARY_SEARCH_PATHS = $(SRCROOT)/../target/aarch64-apple-darwin/release`.
  - `OTHER_LDFLAGS = -leqcore -framework CoreAudio -framework AudioToolbox`.
- **Script sandboxing:** `ENABLE_USER_SCRIPT_SANDBOXING = NO`, because the build script writes
  into target/ and Generated/.
- **The xcproj edits stay minimal:**
  - Set the xcconfig as the base configuration.
  - Delete the template's target-level copies of these settings, which would otherwise override
    the xcconfig.
  - Add a Run Script phase ahead of Compile Sources, calling `../scripts/build-core.sh`.
  - Possibly add a membership exception so the header and module map aren't copied as resources.

  I'll show you every xcproj diff before committing it.

## Swift files (app/EQBar/, a folder-synchronised group)

- **`EQBarApp.swift`:** `@main`, with a `MenuBarExtra { PanelView() }.menuBarExtraStyle(.window)`
  scene (or the NSStatusItem route, after the spike) and `Window("Edit Bands", id: "editor")`.
  - An `NSApplicationDelegateAdaptor` calls `core.shutdown()` on terminate, including logout.
  - It forwards `NSWorkspace.didWakeNotification` to `core.systemDidWake()`.
- **`CoreModel.swift`:** an `@Observable @MainActor` class that owns the `Core`, the latest
  `Snapshot` and the active device's profile.
  - A small `Listener: CoreListener` object holds a weak reference to the model. Its
    `stateChanged` does only `Task { @MainActor in model?.apply(snapshot) }`.
  - Startup errors are kept for display: "already running" when the CLI is open, or a failed start.
- **`Panel/`:** these match PLAN §3 at about 340 pt wide.
  - `PanelView`.
  - `DeviceHeader`: transport SF Symbol, name, "USB · 48 kHz · EQ on", and a native `Toggle`
    switch.
  - `MiniCurve`: a `Canvas` drawing `core.responseDb` at about 160 points, recomputed only when
    the profile or sample rate changes, and dimmed when EQ is off.
  - `StatusRows`: the preamp and band-count line, plus the alternate states, each replacing the
    curve block:
    - Not set up: **Set Up EQ…** creates a flat, enabled profile and opens the editor.
    - Can't EQ: shows upstream's message and disables the switch.
    - No audio yet: a button opens the System Audio Recording privacy pane.
    - Error: the message and **Retry**.
    - The notice line.
  - The menu rows: **Edit bands… ⌘E**, **Limiter On/Off**, **Open at login ✓** and
    **Quit EQ Bar ⌘Q**. They highlight on hover like native menu rows.
- **`Editor/EditorView.swift`:** a placeholder ("Band editing arrives in Phase 3"), there so
  **Edit bands…** can be tested now.
- **`Shared/`:**
  - `Formatters`: Hz, kHz and dB with a real minus sign.
  - `SymbolForTransport`.
  - `LoginItem`: an `SMAppService.mainApp` wrapper with status, register and unregister.
- **Idle cost:** nothing runs while the panel is closed. There are no timers, and the curve is
  computed only on change.

## Approach

- Use the SwiftUI skill's rules, plus Context7 for each API before using it.
- Run the Impeccable guidance in a polish pass at the end of the phase. Native controls and
  macOS 27 conventions win over it.

## Commits (clippy + test + xcodebuild before each)

1. docs: this plan
2. build: move the Xcode project into app/, add the xcconfig, Run Script and linking (xcproj
   diff shown first)
3. spike result: MenuBarExtra or NSStatusItem shell, recorded in this file
4. feat(app): CoreModel and the listener hop to the MainActor
5. feat(app): panel (header, mini curve, status line, alternate states, menu rows)
6. feat(app): Open at login, Quit with shutdown, wake forwarding, editor placeholder
7. polish pass (Impeccable guidance, native-first), then code-simplifier
8. docs: CLAUDE.md, PERF.md idle numbers

Swift Testing target: unit tests for the formatters (loose Hz/dB/Q text, real minus sign) and
for CoreModel's snapshot handling with a fake snapshot. `xcodebuild … test` joins the
pre-commit checks once the target builds.

## Checkpoint (you test)

- Clicking the icon opens and closes the panel like a system menu extra, and there's no Dock icon.
- The switch turns EQ on and off per device. With the panel open, switching outputs updates it
  live.
- The alternate states show correctly: a new device shows Not set up.
- The icon is dimmed when the current device is Off.
- **Edit bands…** closes the panel and brings the editor placeholder to the front.
- Quit restores audio.
- Idle CPU is 0.0% with the panel closed, measured as in Phase 0. That uses cumulative CPU time,
  with EQ Off on the active device.
- Leftover from Phase 1: switching to a second device, and unplugging the active one.

## Spike results (2026-12-20, macOS 27.3)

- **No Dock icon, panel opens and closes like a menu extra:** pass.
- **`@Environment(\.dismiss)` inside the `.window` MenuBarExtra closes the panel:** pass.
- **`openWindow(id:)` + `NSApp.activate()` alone:** the editor comes to the front, but the panel
  stays open until the next click. Adding `dismiss()` closes it. **Edit bands…** uses all three.
- **`.opacity()` on the MenuBarExtra label:** ignored. **`.foregroundStyle(.tertiary)`:** only
  changes the symbol's size. **A template `NSImage` with the alpha baked in:** dims properly.
- **Decision:** keep MenuBarExtra. The `NSStatusItem` fallback isn't needed.

## Checkpoint results (2026-12-20, MacBook built-in speakers)

- PASS: no Dock icon, icon dimmed when Off; panel content (Built-in · 48 kHz, 1 band); switch
  on (muffled, icon full strength, curve blue); switch off; Edit Bands… opens the editor and
  closes the panel; Limiter toggles; Open at Login sets and clears; Quit restores audio.
- NOT TESTED (no second device to hand): Not set up / Set Up EQ… on a new device, device
  switching, unplugging the active device. Carried to Phase 3.
- Idle with the panel closed: ≈0.02% of one core, 77 MB (docs/PERF.md).
