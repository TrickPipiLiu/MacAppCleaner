# MacAppCleaner

[![Build & Safety Audit CI](https://github.com/TrickPipiLiu/MacAppCleaner/actions/workflows/ci.yml/badge.svg)](https://github.com/TrickPipiLiu/MacAppCleaner/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](./LICENSE)
![Platform](https://img.shields.io/badge/platform-macOS%2014.0%2B-blue)
![Swift](https://img.shields.io/badge/swift-5.10-orange)

**Native Swift macOS Deep App Uninstaller, Developer Cache Cleaner & System Guardian**

[简体中文](./README.md) · [English](./README.en.md) · [MIT License](./LICENSE)

- **Platform**: macOS 14.0+ (Apple Silicon & Intel)
- **Stack**: 100% native public Apple frameworks (`SwiftUI`, `AppKit`, `Security`, `ServiceManagement`), zero third-party dependencies
- **Safety & Privacy**: Zero network/telemetry calls, zero `rm -rf` destructive calls, 100% Trash-based cleanup

## Table of Contents

- [Quick Start](#quick-start)
- [Key Features](#key-features)
- [Usage Guide](#usage-guide)
- [Safety Design](#safety-design)
- [Command-Line Self-Test](#command-line-self-test)
- [Installation & Packaging](#installation--packaging)
- [Project Layout](#project-layout)
- [FAQ](#faq)
- [Contributing](#contributing)
- [License](#license)

## Quick Start

1. Download `MacAppCleaner.dmg` from [Releases](https://github.com/TrickPipiLiu/MacAppCleaner/releases) and drag it into `Applications`.
2. Clear the quarantine attribute before the first launch (open-source builds are ad-hoc signed without Apple notarization):

```bash
xattr -cr /Applications/MacAppCleaner.app
open /Applications/MacAppCleaner.app
```

3. Grant `MacAppCleaner` **Full Disk Access** under System Settings → Privacy & Security, otherwise protected paths such as `~/Library/Containers` will not be scanned completely.
4. Pick a module in the sidebar → scan → select entries → confirm cleanup. Every deletion only moves files to the Trash.

## Key Features

- **Deep App Uninstaller with Combined Size Sorting**: Combines `Info.plist`, code-signing `TeamIdentifier` (`Security.framework`), and installer receipts (`/var/db/receipts/*.bom`) into 3 confidence tiers (`Exact`, `High`, `Heuristic`), pre-computing `"App Bundle + Associated Leftovers"` total disk usage in the background.
- **Daily System & App Junk Cleaner (Zero Logout / Zero Chat Loss)**: Reclaims third-party app caches (`~/Library/Caches`), pure sandbox caches (`Data/Library/Caches`, strictly isolating chat databases and `Data/Documents`), historical crash dumps (`DiagnosticReports`), stale saved window states, and forgotten `~/Downloads/*.dmg|*.pkg` installers (unchecked by default).
- **Large File Radar & Cryptographic SHA-256 Duplicate Finder**: Pinpoints large files (50MB–1GB+ thresholds) while skipping `.app`, `.photoslibrary`, and `.git` bundles; detects 100% byte-identical duplicates via a 3-stage `Exact Size → Head/Tail Sample → Full Streaming SHA-256` pipeline with a hard **Keep-At-Least-One-Original** lock.
- **3-in-1 Developer Space Cleaner**:
  - **Global IDE & Package Caches**: Automatically locks the highest installed version of JetBrains IDEs (`Rider`, `IntelliJ`, `PyCharm`, `GoLand`, `WebStorm`) while selecting legacy version caches/logs; cleans `SwiftPM`, `CocoaPods`, `Homebrew`, `npm` (preserving `~/.npmrc` auth tokens), and `.NET NuGet` HTTP caches.
  - **Stale Project Build Artifacts**: Scans `node_modules`, `.NET bin/obj`, `Swift .build`, `.next/.nuxt`, and `target/.gradle` in projects untouched for 7/14/**30**/60/90+ days, strictly verifying sibling manifest files (`.csproj`, `package.json`, `Package.swift`, `Cargo.toml`) so handwritten `bin` script folders are never touched.
  - **iOS Simulator & Docker Disk Inspector**: Detects unavailable/idle `CoreSimulator` devices and `dyld` caches (locking booted simulators); hard-locks `Docker.raw` / `OrbStack` / `Colima` virtual disk images to prevent database volume loss while offering volume-safe `docker image/builder prune`.
- **Orphaned Leftovers & Launch Services Inspector**: Cross-references `/Applications`, `~/Applications`, and Spotlight (`mdfind`) to clean remnants of previously trashed apps, broken `LaunchAgents`/`LaunchDaemons`, `PrivilegedHelperTools`, and `.pkg` receipts (gracefully running `launchctl bootout` beforehand).
- **Menu Bar Guardian (`SMAppService`) & `~/.Trash` Watcher**: Silent menu-bar residency on login; automatically prompts to clean associated leftovers when an app is dragged to Trash (ignoring app-upgrade overwrites).
- **Interactive 62-Check Safety Boundary Audit**: Built-in `SafetyGuard` enforcing a bidirectional **Positive Scope Allowlist + System/Personal Data Blocklist**, verifiable anytime in-app or via `--self-test`.

## Usage Guide

The sidebar contains 9 modules. Scanning is always an explicit, on-demand action — nothing runs silently in the background.

### Deep App Uninstaller
- Opening the module immediately lists third-party apps under `/Applications` and `~/Applications` (bundled Apple apps excluded) and concurrently computes the "bundle + associated leftovers" footprint of each app in the background.
- The search field filters by display name, bundle name, and bundle identifier; the sort menu switches between combined size / leftovers size / bundle size / name / recently updated.
- Selecting an app lists its leftovers grouped by **Exact**, **High**, and **Heuristic** confidence. Heuristic items are unchecked by default and must be opted into manually.
- Clicking clean opens a confirmation checklist; confirmed items are all moved to the Trash.

### Daily System Junk & Large/Duplicate File Cleaner
- **Daily Junk Cleaner**: Separates safe regenerable caches/logs from running apps' caches; `~/Downloads` `.dmg`/`.pkg` installers remain unchecked by default until reviewed.
- **Large & Duplicate Cleaner**: Scan user-chosen folders (such as `~/Downloads` or `~/Movies`) with customizable thresholds; in the SHA-256 Duplicate tab, at least one original copy in every group is hard-locked from selection so you can never accidentally delete all copies.

### Developer Cache & Project Cleaner
Three sub-tabs:

- **Global Tool & Package Caches**: After scanning, filter by ecosystem (JetBrains / SwiftPM / CocoaPods / Homebrew / npm / NuGet). The currently installed highest JetBrains version's config and plugin directories are locked and called out separately — only legacy version caches and logs can be selected.
- **Stale Project Artifacts**: Add project roots first (they are remembered and reloaded next time), then pick a staleness threshold (7 / 14 / **30 (recommended)** / 60 / 90 days, or show all). Scans validate sibling manifest files, so directories without `package.json` / `.csproj` / `Package.swift` / `Cargo.toml` are never matched.
- **Simulators & Docker Space**: Shows each simulator instance's status (running & locked / unavailable / idle for N days) plus shared symbol cache size. The Docker section contrasts the virtual disk's APFS physical usage with its sparse logical cap and offers `prune` operations that only reclaim images and build cache without touching Volumes.

### Orphaned Leftovers
Scans for remnants outside the existing-app allowlist: orphaned `Containers` / `Group Containers`, stale preferences, and launch items pointing at missing executables. Select by group and clean.

### Background Services & Receipts
Lists third-party `LaunchDaemons`, `LaunchAgents`, `PrivilegedHelperTools`, and `/var/db/receipts`. Filters include all third-party items / orphan-only / daemons / agents / helpers / receipts. System-level daemons are stopped with `launchctl bootout` before removal, and root-owned entries require a single admin authorization.

### Trash Watcher & Launch at Login
- With launch-at-login enabled, the app stays resident in the menu bar in `.accessory` mode and watches `~/.Trash`; dragging an `.app` to the Trash triggers a prompt to clean its associated leftovers.
- Optionally hide the Dock icon when the window closes, keeping only the menu bar entry that can summon the main window at any time.

### Safety Boundary Audit
- Runs all 62 regression checks in one click and reports pass/block reasoning per check.
- The custom path probe is a read-only sandbox simulation: type any path to see whether it hits the positive allowlist or the blocklist, without performing any file operation.

### Cleanup Audit Log
Every cleanup records timestamp, target name, operation type, freed bytes, and a per-entry "original path → trashed path" mapping. To restore, retrieve the item from the Trash using the original path preserved in the log.

## Safety Design

1. **100% Trash-based cleanup**: zero `rm -rf` destructive calls across the project. Regular directories go through `FileManager.trashItem`; root-owned system remnants are moved into the user Trash under a single admin authorization with symlink-traversal protection (`/bin/mv -n --` + `/usr/sbin/chown -Rh --`), and the original paths are preserved in the audit log for restoration at any time.
2. **Bidirectional allowlist + blocklist (`SafetyGuard`)**: every candidate path must both hit the positive allowlist of controlled cleanup directories and avoid the blocklist covering the SIP system area, `~/Documents`, Desktop, keychains, SSH keys, iCloud Drive, and developer credentials.
3. **Zero network requests**: no analytics SDK, crash reporting, or auto-update logic; all scanning and cleaning happens 100% locally and offline.

## Command-Line Self-Test

Run the full safety regression suite without opening the UI — ideal for CI or pre-release validation:

```bash
./dist/MacAppCleaner.app/Contents/MacOS/MacAppCleaner --self-test
```

A non-zero exit code means a boundary or destructive-deletion risk exists and must be fixed before shipping.

## Installation & Packaging

### From GitHub Releases (`.dmg`)
1. Download `MacAppCleaner.dmg` from **Releases** (a `.sha256` checksum is provided alongside).
2. Open the image and drag `MacAppCleaner` to `Applications`.
3. Because open-source builds are ad-hoc signed without paid Apple Developer ID notarization, clear the quarantine attribute before first launch:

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

# Run the safety self-test suite standalone
./dist/MacAppCleaner.app/Contents/MacOS/MacAppCleaner --self-test
```

### Automated Release via GitHub Actions

Push a `v*` tag and CI builds the DMG, generates the `.sha256` file, and creates a GitHub Release automatically:

```bash
git tag v1.0.0
git push origin v1.0.0
```

## Project Layout

```text
MacAppCleaner/
├── Package.swift                  # SwiftPM manifest (zero external deps, native frameworks only)
├── Resources/
│   └── Info.plist                 # App metadata and minimum system version
├── Sources/MacAppCleaner/
│   ├── MacAppCleanerApp.swift     # App lifecycle, chrome-less window and menu bar entry
│   ├── Core/                      # SafetyGuard, signing/receipt parsing, scanners, trash services, 53-check suite
│   ├── Models/                    # Data models and multi-dimensional sort rules
│   ├── ViewModels/                # Global state orchestration and concurrent scan scheduling
│   └── Views/                     # Nordic Slate & Royal Indigo design system and 7 feature views
├── scripts/
│   ├── generate_icon.swift        # CoreGraphics / ImageIO generated AppIcon.icns
│   ├── build_app.sh               # Release build + 53 safety checks + atomic signed .app assembly
│   └── build_dmg.sh               # One-shot .dmg builder with Applications symlink and Retina background
└── .github/workflows/ci.yml       # Build + audit CI; publishes a Release on version tags
```

## FAQ

**Q: macOS says "MacAppCleaner is damaged" or "cannot verify the developer".**
Open-source builds are ad-hoc signed, not notarized. Run `xattr -cr /Applications/MacAppCleaner.app` and reopen; functionality is unaffected.

**Q: Why are some app leftovers missing from scan results?**
`~/Library/Containers` and `Group Containers` are TCC-protected and require Full Disk Access. Grant it and rescan. Also quit the target app before scanning to avoid locked files.

**Q: Does cleaning require an admin password?**
Only root-owned system-level entries (some `LaunchDaemons`, `PrivilegedHelperTools`, `.pkg` receipts) require a single authorization. Leftovers under your home directory do not.

**Q: How do I undo a cleanup?**
Everything is removed via the Trash. The Cleanup Audit Log keeps both the original and trashed path for every entry — drag it back to the original path to restore.

**Q: Can it delete my own project files?**
`SafetyGuard` applies bidirectional validation: a path must hit the positive allowlist and must not touch the SIP area, `~/Documents`, Desktop, keychains, SSH keys, or iCloud Drive. Project artifact scanning additionally requires sibling manifest files, so handwritten `bin` script folders are never treated as build output. You can verify any path beforehand in Safety Boundary Audit → custom path probe.

**Q: Does the app access the network?**
No. There is no network code, analytics SDK, crash reporting, or auto-update logic.

## Contributing

Issues and pull requests are welcome:

1. Fork and create a feature branch (`git checkout -b feature/your-feature`).
2. Make sure `./scripts/build_app.sh` passes (it runs the 53-check safety audit).
3. If you change scanning or cleaning logic, add a matching regression case to the `SafetyGuard` suite.
4. Open a PR describing the motivation, implementation, and verification results.

Follow the Swift API Design Guidelines and reuse the design tokens in `DesignSystem.swift`; do not introduce third-party dependencies.

## License

Released under the [MIT License](./LICENSE).
