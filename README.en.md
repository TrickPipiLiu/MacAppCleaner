# MacAppCleaner

[![CI — Build & Safety Audit](https://github.com/TrickPipiLiu/MacAppCleaner/actions/workflows/ci.yml/badge.svg)](https://github.com/TrickPipiLiu/MacAppCleaner/actions/workflows/ci.yml)
[![Release — Universal Package & Publish](https://github.com/TrickPipiLiu/MacAppCleaner/actions/workflows/release.yml/badge.svg)](https://github.com/TrickPipiLiu/MacAppCleaner/actions/workflows/release.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](./LICENSE)
![Platform](https://img.shields.io/badge/platform-macOS%2014.0%2B-blue)
![Swift](https://img.shields.io/badge/swift-5.10-orange)

**Native Swift macOS One-Click Smart Care, Deep App Uninstaller, Space Lens Radar, Universal Binary Thinner & Developer Cleaner**

[简体中文](./README.md) · [English](./README.en.md) · [Release Notes (v1.5.1)](./docs/RELEASE_NOTES.md) · [Release Workflow](./docs/RELEASE_WORKFLOW.md) · [Contributing](./CONTRIBUTING.md) · [MIT License](./LICENSE)

- **Platform**: macOS 14.0+ (**Universal Binary: Apple Silicon `arm64` + Intel `x86_64`**)
- **Stack**: 100% native public Apple frameworks (`SwiftUI`, `AppKit`, `Quartz`, `Security`, `ServiceManagement`, `CryptoKit`, `UserNotifications`), zero third-party dependencies and zero `xcselect` developer-tools popups
- **Safety & Privacy**: Novice-proof anti-misoperation design, zero telemetry, 100% offline scanning and cleaning (network access is strictly limited to optional GitHub Releases update checks over HTTPS), zero silent force-kills, zero `rm -rf` destructive calls, 100% Trash-backed cleanup with one-click **Undo / Put Back** restoration, plus Darwin `IOPOL_THROTTLE` disk I/O yielding

![MacAppCleaner One-Click Smart Care](docs/screenshots/smart-care.png)

## Table of Contents

- [Screenshots](#screenshots)
- [Quick Start](#quick-start)
- [Key Features](#key-features)
- [Keyboard Shortcuts](#keyboard-shortcuts)
- [Safety Design](#safety-design)
- [Command-Line Self-Test & Unit Tests](#command-line-self-test--unit-tests)
- [Build & Packaging](#build--packaging)
- [Project Layout](#project-layout)
- [FAQ](#faq)
- [Contributing](#contributing)
- [License](#license)

## Screenshots

| Deep App Uninstaller (Source Badges & Keep-Data Mode) | Interactive Space Lens Radar |
| :---: | :---: |
| ![Deep App Uninstaller](docs/screenshots/uninstaller.png) | ![Space Lens Radar](docs/screenshots/space-lens.png) |
| **Universal Binary Thinner (Zero-lipo & APFS Backup)** | **Daily System & App Junk Cleaner** |
| ![Universal Binary Thinner](docs/screenshots/universal-thinning.png) | ![Daily System Junk Cleaner](docs/screenshots/system-junk.png) |
| **macOS First-Aid Toolbox & Snapshot Thinner** | **Bidirectional Safety Audit Center (83 Checks)** |
| ![macOS First-Aid Toolbox](docs/screenshots/system-toolbox.png) | ![Safety Audit Center](docs/screenshots/safety-audit.png) |

<details>
<summary>Show more: Orphan Remnant Deep Scanner</summary>

![Orphan Remnant Scanner](docs/screenshots/orphan-cleaner.png)

</details>

## Quick Start

### Option 1: One-Line Terminal Installer (Recommended · Zero Gatekeeper + 10-Year Permission Persistence)

Downloads the latest verified Release, enforces SHA-256 & signature checks, automatically sets up a 10-year local `MacAppCleaner Local` code-signing certificate so future in-app updates keep Full Disk Access intact, and clears quarantine attributes (pass `-s -- --no-cert` to skip local cert setup):

```bash
curl -fsSL https://raw.githubusercontent.com/TrickPipiLiu/MacAppCleaner/main/install.sh | bash
```

### Option 2: Manual Drag-and-Drop

1. Download `MacAppCleaner.zip` or `MacAppCleaner.dmg` from [Releases](https://github.com/TrickPipiLiu/MacAppCleaner/releases) and drag `MacAppCleaner` into `Applications`.
2. Because open-source builds are ad-hoc signed without paid Apple notarization, approve first launch via **System Settings → Privacy & Security → Open Anyway**, or run:

```bash
xattr -cr /Applications/MacAppCleaner.app && open /Applications/MacAppCleaner.app
```

3. Grant **Full Disk Access** under System Settings → Privacy & Security so protected sandbox paths such as `~/Library/Containers` can be scanned completely.

## Key Features

- **One-Click Smart Care (100% Pure-Cache Home Overview)**: Scans 5 zero-risk cache domains with bounded concurrency, Darwin disk I/O throttling (`IOPOL_THROTTLE`), and cooperative cancellation, strictly isolating chat histories, credentials, documents, and installers.
- **Deep App Uninstaller (Drag & Drop `.app`, One-Click Reset & Keyboard Navigation)**:
  - Drag any third-party `.app` onto the window or Dock icon to inspect associated leftovers instantly, with native right-click context menus and `↑/↓` keyboard navigation.
  - Labels **App Store** vs. **External** install sources, gently requests running apps to quit without silent force-killing unsaved documents, and offers **One-Click Reset** and **Reinstall Keep-Data** presets that never select the `.app` bundle or user data directories (`Application Support` / `Containers`).
- **Pure-Swift Universal Binary Thinner**: Strips redundant architecture slices using a native Mach-O Fat parser/slicer (zero dependency on `/usr/bin/lipo`), skips `_CodeSignature/CodeResources` sealed files, preserves original file ownership, shields Mac App Store and active running apps, and enforces APFS copy-on-write backups in Trash for atomic rollback.
- **Interactive Space Lens Radar & SHA-256 Duplicate Finder (with Native QuickLook)**:
  - Single-pass POSIX `fts_open` donut radar excluding dataless iCloud placeholders (`SF_DATALESS`), featuring a zero-TCC-popup mode when Full Disk Access is not yet granted, plain-language directory guidance, personal-folder deletion locks, native QuickLook preview, and context menus.
  - 3-stage `Exact Size → Head/Tail Sample → Full Streaming SHA-256` duplicate detector that skips undownloaded iCloud placeholders, `.utm`/`.pvm` VM bundles, and `.photoslibrary`/`.git` packages, blocks `.kdbx`/`.keychain-db` vaults, supports cooperative cancellation & QuickLook preview, and locks at least one original per group.
- **4-in-1 Developer & AI Model Cleaner**: Covers JetBrains legacy versions (locking the highest installed version), `SwiftPM`/`CocoaPods`/`Homebrew`/`npm`/`NuGet` caches, 30-day stale project build artifacts (`node_modules`, `.NET bin/obj`, `Swift .build`), `CoreSimulator` & volume-safe Docker pruning, plus `Cursor`/`VS Code`/`Windsurf`/`Trae` old extension deduplication and `Ollama` (reference-counted shared blob protection) / `HuggingFace` / `LM Studio` model inspection.
- **macOS First-Aid Toolbox & Time Machine Local Snapshot Thinner**: Inspects and reclaims `com.apple.TimeMachine.*.local` APFS snapshots (`tmutil`) without touching external backups, alongside 6 zero-file-deletion repair tools.
- **Unified-Brand Menu Bar Disk + Memory + CPU Control Center**: Features an 18×18pt template shield icon matching the main app icon, customizable APFS free space / Mach VM memory / Darwin CPU indicators, pressure-aware auto-folding Top 3 process lists (with multi-process helper aggregation via `ProcessAttributionHelper`), and explicit confirmation before any gentle quit or cache purge.
- **Pure-Swift Auto-Updater with Background Pre-Download & Instant Restart**:
  - Checks GitHub Releases 8 seconds after launch and every 2 hours (with persisted cooldown), surfaces live progress/verification/ready state in both the main-window inline banner and Menu Bar, gracefully falls back to the Release page when launched from a read-only `/Volumes/` DMG, and stages the update for < 1s restart.
  - Enforces Fail-Closed GitHub/asset host allowlists, mandatory `.zip` + `.zip.sha256` pairing, 256 KB streaming `CryptoKit` SHA-256 verification, `0o700` atomic swap scripts, and pre-swap `codesign` + strict `TeamIdentifier` re-verification; preserves macOS TCC privacy permissions across updates when signed with a persistent certificate (`Developer ID`, free Xcode `Apple Development`, or local self-signed `MacAppCleaner Local`), and uses `launchctl asuser` when replacing `/Applications` with elevated privileges.
- **Progressive Disclosure Modes, Floating Undo Toast & Full Regression Coverage**: Switch between **Standard** and **Developer** modes in the sidebar; undo cleanups directly from the floating toast or Cleanup History; verified by **83 Debug self-tests + 58 Release self-tests + 26 Swift Testing unit tests**.

## Keyboard Shortcuts

| Shortcut | Action |
| --- | --- |
| `⌘R` | Refresh / rescan the active module |
| `⌘F` | Focus the search field on the active page |
| `⌘O` | Pick an external `.app` bundle to analyze & uninstall |
| `⌘1` – `⌘8` | Switch between the 8 core space-cleaning modules |
| `⌘T` | Open the macOS First-Aid Toolbox |
| `⌘9` / `⌘0` | Open Safety Audit & Ignore List / Cleanup History |
| `↑` / `↓` | Navigate adjacent apps in the App Uninstaller list |
| `Esc` or `⌘[` | Step up to parent folder in Space Lens |

## Safety Design

1. **100% Trash-backed & reversible**: Zero `rm -rf` calls on user/system targets. Every cleaned item moves to Trash with full original/trashed path tracking, floating toast **Undo**, and Cleanup History **Put Back** (with restore path allowlist, symlink escape checks, and Base64-encoded privileged payloads).
2. **Bidirectional Allowlist + Blocklist (`SafetyGuard`)**: Every candidate path must match the positive cleanup allowlist and pass the blocklist protecting SIP system paths, `~/Documents`, Desktop files, password vaults, keychains, SSH keys, iCloud Drive, container VM disks, and AI tokens.
3. **Zero silent force-kills & system-friendly I/O**: Running apps are asked to quit gently to protect unsaved documents; heavy scanners run with Darwin `IOPOL_THROTTLE` disk yielding and bounded worker pools.
4. **Transparent Privacy**: Zero telemetry or analytics SDKs. All scanning and cleanup operations run 100% offline; optional update checks exclusively query GitHub Releases over HTTPS with SHA-256 and code-signature verification.

## Command-Line Self-Test & Unit Tests

```bash
# Run all 26 Swift Testing unit tests (including 83 Debug safety & fixture self-tests)
swift test

# Run all 58 offline Release safety boundary self-tests
./dist/MacAppCleaner.app/Contents/MacOS/MacAppCleaner --self-test
```

## Build & Packaging

Requires **macOS 14.0+** with Xcode or Xcode Command Line Tools (`xcode-select --install`).

```bash
# 1. Build Universal (arm64 + x86_64) Release .app with automatic stable-certificate detection
./scripts/build_app.sh

# 1b. Also output versioned .zip + .zip.sha256 for in-app updates:
./scripts/build_app.sh --zip

# 2. Package custom-icon DMG, clean --norsrc ZIP, and .sha256 checksums
./scripts/build_dmg.sh --skip-build --open
```

### Automated Release via GitHub Actions

Daily CI (`.github/workflows/ci.yml`) and tag-based releases (`.github/workflows/release.yml`) are separated into dedicated workflows and gated by `scripts/release.sh` (see [docs/RELEASE_WORKFLOW.md](./docs/RELEASE_WORKFLOW.md)):

```bash
# 1. Bump Info.plist & AppUpdateChecker fallback version/build, then update docs/RELEASE_NOTES.md
./scripts/release.sh --bump 1.5.2

# 2. Run preflight checks, commit, and push main first (wait for ci.yml to pass)
./scripts/release.sh --check
git add -A && git commit -m "chore(release): 准备发布 v1.5.2"
git push origin main

# 3. Create annotated tag from docs/RELEASE_NOTES.md and push the tag to trigger release.yml
./scripts/release.sh --tag
git push origin v1.5.2
```

## Project Layout

```text
MacAppCleaner/
├── install.sh                     # One-line installer (zero Gatekeeper + SHA-256 + auto 10-year local signing cert)
├── Package.swift                  # SwiftPM manifest (zero external dependencies)
├── CONTRIBUTING.md                # Contribution guidelines, safety invariants & PR checklist
├── docs/
│   ├── RELEASE_NOTES.md           # GitHub Releases changelog & novice install guide
│   ├── RELEASE_WORKFLOW.md        # End-to-end commit, CI/Release split, hotfix & rollback workflow
│   └── screenshots/               # README UI screenshots (excluded from .app bundle)
├── Resources/
│   └── Info.plist                 # App metadata, version, and Dock .app drop declaration
├── Sources/MacAppCleaner/
│   ├── MacAppCleanerApp.swift     # App lifecycle, 84pt window chrome engine, menu bar & shortcuts
│   ├── Core/                      # SafetyGuard, POSIX fts, I/O throttle, ProcessAttribution, Updater engine & audit suite
│   ├── Models/                    # Data models and multi-dimensional sort rules
│   ├── ViewModels/                # AppViewModel coordinator + domain stores
│   └── Views/                     # Nordic Slate & Royal Indigo design system, inline update banner, sidebar, MenuBar & views
├── Tests/MacAppCleanerTests/      # Swift Testing automated unit test suite (26 tests)
├── scripts/
│   ├── generate_icon.swift        # CoreGraphics / ImageIO AppIcon.icns generator
│   ├── generate_dmg_assets.swift  # Retina DMG background & novice PDF guide generator
│   ├── build_app.sh               # Universal Release build + multi-tier cert detection + self-test + --zip/.sha256
│   ├── build_dmg.sh               # Unified DMG + clean ZIP + SHA-256 builder (local & CI)
│   ├── release.sh                 # Standardized release helper (--bump / --check / --tag)
│   └── setup_local_cert.sh        # One-click 10-year local code-signing cert setup & app re-sign
└── .github/
    ├── workflows/ci.yml           # Daily main/PR CI (swift test + Universal build + concurrency dedup)
    ├── workflows/release.yml      # Dedicated v* tag release pipeline (consistency gate + 6-asset publish)
    ├── pull_request_template.md   # Standardized PR template & verification checklist
    └── ISSUE_TEMPLATE/            # Standardized Bug Report & Feature Request templates
```

## FAQ

**Q: Why are some app leftovers missing from scan results?**
`~/Library/Containers` and `Group Containers` are TCC-protected and require Full Disk Access.

**Q: How do I keep macOS privacy permissions across updates?**
For personal long-term use, install with the one-line installer (`install.sh`) or run `./scripts/setup_local_cert.sh --resign-app` once to create and trust a 10-year local self-signed `MacAppCleaner Local` code-signing certificate in your Login Keychain and re-sign `/Applications/MacAppCleaner.app`. After re-granting Full Disk Access once, all future local builds and in-app GitHub updates automatically re-sign with the same certificate so TCC permissions stay intact on your Mac.

**Q: How do I undo a cleanup?**
Click **Undo** directly on the floating status toast or open **Cleanup Audit Log** in the sidebar and click **Put Back** on any single item or entire batch.

**Q: Does the app send any telemetry?**
No. There are zero analytics or crash-reporting SDKs. All scans and cleanups run 100% offline; optional update checks only contact GitHub Releases over HTTPS and can be turned off in Menu Bar settings.

## Contributing

Please review [CONTRIBUTING.md](./CONTRIBUTING.md) and [docs/RELEASE_WORKFLOW.md](./docs/RELEASE_WORKFLOW.md) before opening a PR:

1. Branch from `main` (`feat/your-feature` or `fix/your-fix`) and follow Conventional Commits.
2. Ensure `swift test` and `./scripts/build_app.sh` pass with zero compiler warnings.
3. Add regression coverage in `SelfTestRunner` or `Tests/MacAppCleanerTests` when modifying scanning, cleanup, privileged operations, or update logic, and keep documentation in sync.

## License

Released under the [MIT License](./LICENSE).
