# Verification

## Automated checks

The regression suites use disposable preferences and test windows. UI suites send synthetic AppKit events to real views. Run the full gate using the [isolated build command](BUILD.md#automated-checks).

The unit harness checks command model decoding, grid geometry and padding calculations, preference migration, application blacklist rules, and Carbon-to-AppKit shortcut modifier conversion. The test bundle includes real command resources so migration checks operate on populated command lists. A separate core regression harness exercises focus candidate eligibility, mouse coordinate conversion, shortcut orientation selection, and suspension policy. The `make check` target also runs localization, asset-reference, and current documentation checks.

## Settings and language regression checks

`make test-ui` constructs the real SwiftUI `NavigationSplitView` + Liquid Glass settings window (`920×660`, minimum `800×560`) with an isolated temporary preference domain. It checks the floating sidebar and detail split layout, Reduce Transparency fallback, initial command selection, navigation across Commands / Preferences / About, live command renaming, grid presets, and resize behavior.

`make test-interaction` measures view reuse and timing during command selection, resize, pane switching, section expansion and grid drag previews. It checks normal window levels and focus behavior, the authorization window lifecycle with an injected settings opener, Chinese text wrapping with 8 pt clearance above and below at three widths, and cleanup of the onboarding pulse timer.

`make test-localization` checks language selection, built-in and custom command names, substitution formats, and the resources in the built application. Chinese language/script/region variants use the Simplified Chinese table; English remains available. The test application uses its own bundle identifier and explicitly supplies test locales without writing language preferences.

`make test-grid-editor` runs `tests/GridEditorRegression.swift` in an isolated test bundle (`FrameLitGridEditorTests.app`) with a temporary `UserDefaults` domain and isolated test windows without touching system settings, Accessibility, or other applications. The enlarged-editor action briefly orders its test window front before hiding it. It verifies:
- **Independent enlarged editor**. Opens from the real card button, reuses one native resizable window, adapts its canvas at 1120×828 and 820×598 content sizes, synchronizes committed gestures and resolution presets in both directions, preserves target coordinates on resize, and releases the editor on close or command switch. Light, dark and compact renders are written to `$BUILD_DIR/grid-editor-shots/enlarged-*.png` by default.
- **Quiet neutral canvas & continuous selection rendering**: Preview canvas draws a calm neutral background with subtle hairlines (and major/minor grid line hierarchy at `36 × 18` and `48 × 24` to avoid Moiré) rather than dense white tiles. Selected regions render as a single continuous rectangle with a restrained accent wash and solid accent outline in both Aqua and DarkAqua appearances (with high-contrast and reduce-transparency adaptations). Moving a selection restores the vacated area back to the neutral canvas.
- **Direct manipulation gestures**:
  - Interior drag moves the entire target frame while strictly preserving width and height; moves are clamped within screen boundaries (top, left, bottom, right).
  - All 8 resize handles (4 edges and 4 corners) resize the frame with minimum 1-cell clamping, preventing invert or collapse.
  - One-cell (1×1) selections can be moved by their center and resized outward by their handles.
  - Clicking without dragging (inside the selection, on edges/corners, or on empty canvas) preserves existing frames without mutating or collapsing them.
  - Dragging on empty canvas draws a new rectangular frame.
  - Pressing Escape cancels active gestures without saving or altering the frame.
  - Drag operations do not write preferences repeatedly; changes commit exactly once on `mouseUp` iff modified.
- **Grid presets**: Horizontal (`6 × 3`, `12 × 6`, `24 × 12`, `36 × 18`, `48 × 24`) and vertical (`3 × 6`, `6 × 12`, `12 × 24`, `18 × 36`, `24 × 48`) presets are supported. Switching presets never mutates, snaps, or rounds stored geometry, and unaligned frames render truthful fractional coverage without falsifying window proportions.
- **Multiple segments & stability**: Editing multi-segment commands updates only the active segment and preserves all other segments and their stable UUIDs.
- **Live readout & execution parity**: Header badges update in real time during drag gestures; `GridEditorGeometry` coordinates match `GridGeometry.rect(for:axis:in:)` down to floating-point precision across all resolutions.
- **Layout and theme captures**. Checks layout at the 900×640 minimum. Light and dark PNGs include the `24 × 12`, `36 × 18` and `48 × 24` presets and an edited `48 × 24` selection. The main captures go to `$BUILD_DIR/grid-editor-shots/` by default, and two preview images also go to `$BUILD_DIR/grid-editor/`.

`make test-precision` runs `tests/PrecisionRegression.swift` in an isolated test bundle (`FrameLitPrecisionTests.app`) with a temporary `UserDefaults` suite and multi-process (`Process`) child invocations. It verifies:
- **Per-command preset persistence**. Two horizontal commands and one vertical command retain independent grid presets keyed by UUID across command selection, editor reuse, settings close/reopen and separate write/read processes. Unconfigured commands default to `24 × 12` (horizontal) and `12 × 24` (vertical). Changing presets preserves command frames and leaves command saving and execution idle.
- **True high-resolution grid precision & backward-compatible schema (Item 2)**: Legacy unkeyed `[[x, y], [w, h]]` frames decode on canonical `24 × 12` / `12 × 24` grids and re-encode identically; fine-grid frames (`36 × 18`, `48 × 24`, `18 × 36`, `24 × 48`) encode as versioned objects (`{"version": 1, "grid": {"columns": ..., "rows": ...}, "origin": [x, y], "size": [w, h]}`) with idempotent round-trip decoding and zero rescaling drift. Real editor gestures in `36 × 18`, `48 × 24`, `18 × 36`, and `24 × 48` (1-cell draw, interior move, 4-edge resize, 4-corner resize), command list/menu thumbnails, real resizable `NSWindow` execution via `WindowResizer.execute(_:on:on:)` match expected screen coordinates within `<= 1 pt`.
- **Available and full screen bounds**. Exercises both Dock and menu bar avoidance modes using test windows and fixtures for inset and offset displays.

## Crash regression and diagnostic log checks

`make test-hover` (`tests/HoverRegression.swift`) runs the status-menu builder and `MenuItemView` hover path in a child process of the test executable, so a crash fails the test instead of killing the runner. It verifies that `MenuBuilder` installs native `NSMenuItem` rows (`view == nil`, no per-row `NSVisualEffectView(.menu)` material duplication) with preserved command payloads, targets/actions, keyboard shortcut equivalents, template icons, and separator collapsing, while also stress-testing `MenuItemView` across 20,000 enter/exit pairs without recursion or stuck highlights. It does not open a real system status bar menu or move the real pointer.

`make test-diagnostics` (`tests/DiagnosticLogRegression.swift`, logger in `src/FrameLit/Support/DiagnosticLog.swift`) uses temporary directories only. It checks rotation bounds (file size, file count, whole lines, valid UTF-8 with multibyte text, single-file mode), concurrent writers with a bounded queue and exact written + dropped accounting, flush, rate limiting, an unavailable/blocked/read-only path, recovery, folder deletion at runtime, normal-termination and unclean-session markers (including system report names without reading their contents, and a live other instance), redaction of titles, paths, coordinates, tokens and injected control characters, and a static scan that no `DiagnosticLog` call site passes titles, paths, coordinates or preference values. It does not test the real `~/Library/Logs/FrameLit`, a real crash, or disk-full behaviour.

These checks supplement visual inspection of the installed application. They do not establish long-running stability or verify all macOS integrations.

## Functional regressions

- `make test-command-actions` drives settings controls and confirmation sheets, checks command and divider creation, deletion and reorder, and verifies persistence and notifications. Reorder coverage includes filtered and collapsed lists, invalid drops, scrolling, and pointer tracking before mouse-up. Drop and cancellation remove the temporary preview. The in-progress screenshot goes to `$BUILD_DIR/live-drag/`.
- `make test-runtime-functionality` checks preferences and reset scopes, shortcut startup ordering, Settings routing, reopen behavior, login and sync failure handling, Dock visibility policy, and color-panel action delivery. It injects the login-item and global shortcut dependencies.
- `make test-support-functionality`: UTF-16 Markdown formatting and one-time FrameLift→FrameLit migration with independent temporary domains and a second process. New values win, empty command arrays remain empty, unrelated keys stay excluded, and the old domain stays unchanged.
- `make test-tiling-policy`: regression coverage for the retirement of FrameLit drag snapping and system-tiling ownership; production must not create the removed conductor or conflict prompt.

The test bundles carry their own identifiers and resources. They create only test windows and temporary preferences; the production application is not launched by these suites.

## Launch verification hooks

These launch hooks use the application's normal startup and preferences.

| Variable | Effect |
|---|---|
| `FRAMELIT_OPEN_SETTINGS=1` | Opens Settings at launch |
| `FRAMELIT_OPEN_ABOUT=1` | Opens the About panel at launch |
| `FRAMELIT_RUN_COMMAND=<key>` | Runs the named command after launch |
| `FRAMELIT_TARGET_APP=<name>` | Uses the named running app's Accessibility main window. If either lookup fails, the command follows normal focus-based routing. |

For example:

```sh
FRAMELIT_RUN_COMMAND=command:default.name.left \
FRAMELIT_TARGET_APP='Test Window' \
  ./build/FrameLit.app/Contents/MacOS/FrameLit
```

Confirm the test app's localized name, Accessibility main window and focus before invoking the hook.

## Current runtime coverage

The automated suite does not exercise these flows end to end:

- Invoking global shortcuts, including orientation changes, key conflicts and manually dragging the window after a shortcut layout
- Moving and resizing windows in other apps, including layouts on each physical display
- Login startup across a user session restart
- iCloud preference round trips with an entitled build
- Accessibility permission changes and onboarding in the installed app

For an installation check, read the installed bundle's `Info.plist`, confirm the running process path and verify the bundle with `codesign --verify --deep --strict /Applications/FrameLit.app`. The running session's `launch-finished` log entry records Accessibility trust at startup. When replacing the app, compare saved commands and layouts before and after installation.
