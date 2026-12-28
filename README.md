# FrameLit

**A native macOS window manager for arranging windows with keyboard shortcuts and menu commands.**

FrameLit is an independent Swift, SwiftUI, and AppKit project built with native macOS Liquid Glass surfaces. It provides a menu bar app, editable coordinate-grid window layouts, keyboard shortcuts, and window positioning through macOS Accessibility APIs.

FrameLit is in early development. On its first normal launch, it migrates its settings from FrameLift. See [Privacy](docs/PRIVACY.md) for the migration scope and [Verification](docs/VERIFICATION.md) for current test coverage.

## Build

FrameLit targets macOS 26 or newer on Apple Silicon.

```sh
make sign
open build/FrameLit.app
```

Grant Accessibility permission to move other apps' windows. Toolchain, signing and isolated test commands are in the [Build guide](docs/BUILD.md).

## Project status

The grid editor supports moving and resizing selected regions and stores the grid resolution for each command. Available presets span `6 × 3` to `48 × 24` for horizontal layouts and `3 × 6` to `24 × 48` for vertical layouts.

Command edits in Settings take effect in the menu bar without relaunching. The former **Next Display** and **Previous Display** commands are removed from existing configurations as well as new ones. Other saved commands and shortcuts are kept.

In **Settings → Preferences → Spacing**, **Avoid Dock and menu bar** is enabled by default. It uses the screen’s available desktop area for window layouts and centring. Turn it off to calculate against the full screen instead; macOS or the target app may still constrain the final window. Window target overlays and command flashes were removed in 0.1.9. In 0.1.10, drag snapping, activation-area controls and the system-tiling conflict prompt are removed. In **Settings → Preferences → General**, **Hide icon in Dock** defaults to on and applies while settings are open as well. Keyboard and menu commands remain available.

Launching or reopening **FrameLit.app** from Finder, Applications, Launchpad, Spotlight, or the Dock opens or raises the Settings window, while login-item startup stays quiet in the background. **Auto-center focused window** (off by default) moves newly focused standard windows to the center of their display while keeping their current size and honoring **Avoid Dock and menu bar**, the ignore list, and active mouse drags. Toggle it from the Settings toolbar button, **Settings → Preferences → Window Behavior**, or the menu bar menu.

The target-area card’s **Enlarge** button opens an independent resizable editor with synchronized target geometry and per-command grid resolution. Window size and position are remembered separately from the main settings window.

## Diagnostic log

FrameLit keeps a local, bounded diagnostic log to help debug periodic crashes and Accessibility problems. Diagnostic data is not uploaded; no diagnostic upload service, daemon, or telemetry is configured. Optional preference sync uses Apple’s iCloud API; see [Privacy](docs/PRIVACY.md). Choose **Open Diagnostic Log** (打开诊断日志) in the menu bar menu to reveal it in Finder. The item's tooltip shows the current session ID.

- **Location:** `~/Library/Logs/FrameLit/`. The active file is `FrameLit.log`; older files are `FrameLit.1.log` (newest) to `FrameLit.4.log`. `FrameLit-session.json` is a small marker used to tell whether the previous session ended normally.
- **Bounds:** each file rotates at 2 MiB and at most 5 files are kept, so the log never exceeds 10 MiB. Files are owner-only (0600/0700).
- **Line format:** `2026-10-26T13:10:19.123+08:00 up=12.345s pid=123 sid=1a2b3c4d INFO lifecycle launch-finished accessibility=trusted`: ISO timestamp with UTC offset, process uptime, process ID, session ID, severity, category, event, then `key=value` fields. Every file starts with a header line carrying version, build, and time zone; the session-start line adds the macOS version.
- **What is recorded:** launch and normal termination, Accessibility trust changes, command begin/end/error (command UUID, category, special type, axis), settings and authorization window open/close, preference sync/login-item/command-list load errors, and the diagnostic menu action.
- **What is not recorded:** window titles, application names or paths, mouse coordinates, keystrokes or shortcut contents, preference names or values, and tokens. Fields are sanitized before writing (control characters removed, absolute paths and sensitive-looking keys redacted, long values truncated on character boundaries). Errors are logged as `domain#code`. FrameLit's older `NSLog` messages still go to the macOS unified log, not to this file, and some of them include window titles.
- **Performance:** callers only enqueue; one utility-priority queue writes the file off the main thread. The queue holds at most 2048 lines; beyond that lines are dropped and counted (`log-lines-dropped`). Repeated events can be limited to one line per 5 s with a `suppressed=N` count.
- **Failure behaviour:** if the folder or file cannot be created or written, the log drops and counts lines and retries every 30 s. It never blocks the app, and a deleted log folder is recreated. On quit the app waits at most 2 s for the queue to flush.
- **Previous-session check:** each start reports `previous-session state=none|clean|unclean|other-instance-running`. `unclean` means the last session left no clean-exit marker. It does not prove a crash: force quit, `kill`, power loss, or a logout that skips termination look the same. When it applies, the log lists the names (not contents) of `FrameLit-*.ips`/`.crash` files in `~/Library/Logs/DiagnosticReports` that appeared since that session started. macOS writes those reports; FrameLit installs no signal handler and does not try to capture a stack in a crashed process.
- **Limits:** a crash loses lines still waiting in the queue (typically milliseconds of events). Two FrameLit copies running at once share the folder and the session marker. This describes the diagnostic logger, not a guarantee of immediate notification when macOS permissions change.

## Contributing

Contributions are welcome once the repository is published. Please include the macOS version and steps to reproduce for behavior changes. Tests and build instructions are in [docs/VERIFICATION.md](docs/VERIFICATION.md) and [docs/BUILD.md](docs/BUILD.md).

## License

Released under the [MIT License](LICENSE).
