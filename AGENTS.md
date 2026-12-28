# FrameLit development

Native macOS window manager in Swift, SwiftUI (Liquid Glass), and AppKit, using system frameworks only.

- `make sign` builds `build/FrameLit.app` and its login helper. See [build and signing](docs/BUILD.md); normal signing requires the configured Apple Development team.
- `make check` runs localization, assets, documentation and 13 regression suites. Use an isolated `BUILD_DIR` for checks. See [verification and limits](docs/VERIFICATION.md).
- Product sources: `src/FrameLit/`; helper: `src/FrameLitLauncher/`; regressions: `tests/`; checks: `tools/`.
- Current behavior is documented in [README](README.md). Version comes from `src/FrameLit/Resources/Info.plist`; do not infer installed state from it.
- Drag snapping, green-button menus, destination overlays and system-tiling ownership are retired. Legacy preference/JSON fields are compatibility data, not permission to restore those features.
- Preserve `com.xxkingstuggle.FrameLit` identity, signing continuity and existing user preferences. Tests use temporary preference domains and test windows; do not reset TCC or production preferences.
- Next validation gaps: global shortcuts followed by manual dragging, foreign-app window control, physical multi-display behavior, login restart and entitled iCloud round trips. Keep unverified results explicit.
