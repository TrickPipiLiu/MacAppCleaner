# MacAppCleaner

**Native Swift macOS Deep App Uninstaller, Developer Cache Cleaner & System Guardian**

[简体中文](./README.md) · [English](./README.en.md) · [MIT License](./LICENSE)

- **Platform**: macOS 14.0+ (Apple Silicon & Intel)
- **Stack**: 100% native public Apple frameworks (`SwiftUI`, `AppKit`, `Security`, `ServiceManagement`), zero third-party dependencies
- **Safety & Privacy**: Zero network/telemetry calls, zero `rm -rf` destructive calls, 100% Trash-based cleanup

## Key Features

- **Deep App Uninstaller with Combined Size Sorting**: Combines `Info.plist`, code-signing `TeamIdentifier` (`Security.framework`), and installer receipts (`/var/db/receipts/*.bom`) into 3 confidence tiers (`Exact`, `High`, `Heuristic`), pre-computing `"App Bundle + Associated Leftovers"` total disk usage in the background.
- **3-in-1 Developer Space Cleaner**:
  - **Global IDE & Package Caches**: Automatically locks the highest installed version of JetBrains IDEs (`Rider`, `IntelliJ`, `PyCharm`, `GoLand`, `WebStorm`) while selecting legacy version caches/logs; cleans `SwiftPM`, `CocoaPods`, `Homebrew`, `npm` (preserving `~/.npmrc` auth tokens), and `.NET NuGet` HTTP caches.
  - **Stale Project Build Artifacts**: Scans `node_modules`, `.NET bin/obj`, `Swift .build`, `.next/.nuxt`, and `target/.gradle` in projects untouched for 7/14/**30**/60/90+ days, strictly verifying sibling manifest files (`.csproj`, `package.json`, `Package.swift`, `Cargo.toml`) so handwritten `bin` script folders are never touched.
  - **iOS Simulator & Docker Disk Inspector**: Detects unavailable/idle `CoreSimulator` devices and `dyld` caches (locking booted simulators); hard-locks `Docker.raw` / `OrbStack` / `Colima` virtual disk images to prevent database volume loss while offering volume-safe `docker image/builder prune`.
- **Orphaned Leftovers & Launch Services Inspector**: Cross-references `/Applications`, `~/Applications`, and Spotlight (`mdfind`) to clean remnants of previously trashed apps, broken `LaunchAgents`/`LaunchDaemons`, `PrivilegedHelperTools`, and `.pkg` receipts (gracefully running `launchctl bootout` beforehand).
- **Menu Bar Guardian (`SMAppService`) & `~/.Trash` Watcher**: Silent menu-bar residency on login; automatically prompts to clean associated leftovers when an app is dragged to Trash (ignoring app-upgrade overwrites).
- **Interactive 53-Check Safety Boundary Audit**: Built-in `SafetyGuard` enforcing a bidirectional **Positive Scope Allowlist + System/Personal Data Blocklist**, verifiable anytime in-app or via `--self-test`.

## Installation & Building from Source

### From GitHub Releases (`.dmg`)
1. Download `MacAppCleaner.dmg` from **Releases** and drag `MacAppCleaner` to `Applications`.
2. Because open-source builds are ad-hoc signed without paid Apple Developer ID notarization, clear the quarantine attribute before first launch:

```bash
xattr -cr /Applications/MacAppCleaner.app
open /Applications/MacAppCleaner.app
```

### Build from Source

Requires **macOS 14.0+** with Xcode or Xcode Command Line Tools (`xcode-select --install`).

```bash
# Build Release .app and run all 53 safety self-tests
./scripts/build_app.sh

# Package drag-to-Applications DMG installer
./scripts/build_dmg.sh --skip-build --open
```

## License

Released under the [MIT License](./LICENSE).
