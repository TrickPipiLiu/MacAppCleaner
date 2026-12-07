# MacAppCleaner

[![Build & Safety Audit CI](https://github.com/TrickPipiLiu/MacAppCleaner/actions/workflows/ci.yml/badge.svg)](https://github.com/TrickPipiLiu/MacAppCleaner/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](./LICENSE)
![Platform](https://img.shields.io/badge/platform-macOS%2014.0%2B-blue)
![Swift](https://img.shields.io/badge/swift-5.10-orange)

**Native Swift macOS One-Click Smart Care, Deep App Uninstaller, Space Lens Radar, Universal Binary Thinner & Developer Cleaner**

[简体中文](./README.md) · [English](./README.en.md) · [MIT License](./LICENSE)

- **Platform**: macOS 14.0+ (**Universal Binary: Apple Silicon `arm64` + Intel `x86_64`**)
- **Stack**: 100% native public Apple frameworks (`SwiftUI`, `AppKit`, `Quartz`, `Security`, `ServiceManagement`, `CryptoKit`, `UserNotifications`), zero third-party dependencies and zero `xcselect` developer-tools popups
- **Safety & Privacy**: Novice-proof anti-misoperation design, zero network/telemetry calls, zero silent force-kills, zero `rm -rf` destructive calls, 100% Trash-backed cleanup with one-click **Put Back** restoration, plus Darwin `IOPOL_THROTTLE` disk I/O yielding so scans never slow down other running apps

![MacAppCleaner One-Click Smart Care](docs/screenshots/smart-care.png)

## Table of Contents

- [Screenshots](#screenshots)
- [Quick Start](#quick-start)
- [Key Features](#key-features)
- [Keyboard Shortcuts](#keyboard-shortcuts)
- [Safety Design](#safety-design)
- [Command-Line Self-Test](#command-line-self-test)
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
| **macOS First-Aid Toolbox & Snapshot Thinner** | **Bidirectional Safety Audit Center (81 / 81)** |
| ![macOS First-Aid Toolbox](docs/screenshots/system-toolbox.png) | ![Safety Audit Center](docs/screenshots/safety-audit.png) |

<details>
<summary>Show more: Orphan Remnant Deep Scanner</summary>

![Orphan Remnant Scanner](docs/screenshots/orphan-cleaner.png)

</details>

## Quick Start

1. Download `MacAppCleaner.zip` or `MacAppCleaner.dmg` from [Releases](https://github.com/TrickPipiLiu/MacAppCleaner/releases) and drag `MacAppCleaner` into `Applications`.
2. Because open-source builds are ad-hoc signed without paid Apple notarization, approve first launch via **System Settings → Privacy & Security → Open Anyway**, or run:

```bash
xattr -cr /Applications/MacAppCleaner.app && open /Applications/MacAppCleaner.app
```

3. Grant **Full Disk Access** under System Settings → Privacy & Security so protected sandbox paths such as `~/Library/Containers` can be scanned completely.

## Key Features

- **One-Click Smart Care (100% Pure-Cache Home Overview)**: Scans 5 zero-risk cache domains with bounded concurrency, Darwin disk I/O throttling (`IOPOL_THROTTLE`), and cooperative cancellation, strictly isolating chat histories, credentials, documents, and installers.
- **Deep App Uninstaller (Drag & Drop `.app`, Source Badges & Reinstall Keep-Data Mode)**:
  - Drag any third-party `.app` (from `/Applications`, `~/Downloads`, or `~/Desktop`) onto the window or Dock icon to inspect associated leftovers instantly, with native right-click context menus (QuickLook, Reveal in Finder, Copy Path / Bundle ID, Ignore).
  - Labels **App Store** vs. **External** install sources, gently requests running apps to quit without silent force-killing unsaved documents, and offers a **Reinstall Keep-Data** preset protecting local chat histories and databases.
- **Pure-Swift Universal Binary Thinner**: Strips redundant architecture slices using a native Mach-O Fat parser/slicer (zero dependency on `/usr/bin/lipo`), skips `_CodeSignature/CodeResources` sealed files, shields Mac App Store and active running apps, and enforces APFS copy-on-write backups in Trash for instant rollback.
- **Interactive Space Lens Radar & SHA-256 Duplicate Finder (with Native QuickLook)**:
  - Single-pass POSIX `fts_open` donut radar excluding dataless iCloud placeholders (`SF_DATALESS`), featuring a zero-TCC-popup mode when Full Disk Access is not yet granted, plain-language directory guidance, personal-folder deletion locks, native QuickLook preview, and context menus.
  - 3-stage `Exact Size → Head/Tail Sample → Full Streaming SHA-256` duplicate detector that skips undownloaded iCloud placeholders, `.utm`/`.pvm` VM bundles, and `.photoslibrary`/`.git` packages, blocks `.kdbx`/`.keychain-db` vaults, supports cooperative cancellation & QuickLook preview, and locks at least one original per group.
- **4-in-1 Developer & AI Model Cleaner**: Covers JetBrains legacy versions (locking the highest installed version), `SwiftPM`/`CocoaPods`/`Homebrew`/`npm`/`NuGet` caches, 30-day stale project build artifacts (`node_modules`, `.NET bin/obj`, `Swift .build`), `CoreSimulator` & volume-safe Docker pruning, plus `Cursor`/`VS Code`/`Windsurf`/`Trae` old extension deduplication and `Ollama` (reference-counted shared blob protection) / `HuggingFace` / `LM Studio` model inspection.
- **macOS First-Aid Toolbox & Time Machine Local Snapshot Thinner**: Inspects and reclaims `com.apple.TimeMachine.*.local` APFS snapshots (`tmutil`) without touching external backups, alongside 6 zero-file-deletion repair tools (Flush DNS, Rebuild LaunchServices Open-With menu, Reset QuickLook thumbnails, Clear user font cache, Gentle restart Finder/Dock, Scrub clipboard).
- **Menu Bar Disk + Memory + CPU Control Center**: Customizable menu bar indicators for APFS free space (with 6-hour deduplicated low-space alerts), Mach VM memory pressure, and Darwin CPU load with live settings preview and silky auto-sizing popover height. Features dual Memory/CPU cards with multi-process aggregated Top 3 consumers, explicit confirmation before any gentle quit or cache purge, and adaptive polling that stops timers completely when hidden.
- **7-Group Accordion Sidebar, Ignore Allowlist, Put Back & 81 Safety Checks**: Consolidates all 13 modules into a 7-group collapsible sidebar backed by `NSCache` icon caching and auto-dismissing status toasts; permanently exclude items via the Ignore Allowlist, restore any batch via Put Back, and verify all **81 bidirectional safety checks** in-app or via CLI.

## Keyboard Shortcuts

| Shortcut | Action |
| --- | --- |
| `⌘R` | Refresh / rescan the active module |
| `⌘F` | Focus the search field on the active page |
| `⌘O` | Pick an external `.app` bundle to analyze & uninstall |
| `⌘1` – `⌘8` | Switch between the 8 core space-cleaning modules |
| `⌘T` | Open the macOS First-Aid Toolbox |
| `⌘9` / `⌘0` | Open Safety Audit & Ignore List / Cleanup History |
| `Esc` or `⌘[` | Step up to parent folder in Space Lens |

## Safety Design

1. **100% Trash-backed & reversible**: Zero `rm -rf` calls on user/system targets. Every cleaned item moves to Trash with full original/trashed path tracking and one-click Put Back restoration (with overwrite protection and per-item isolated privileged batching).
2. **Bidirectional Allowlist + Blocklist (`SafetyGuard`)**: Every candidate path must match the positive cleanup allowlist and pass the blocklist protecting SIP system paths, `~/Documents`, Desktop files, password vaults, keychains, SSH keys, iCloud Drive, container VM disks, and AI tokens.
3. **Zero silent force-kills & system-friendly I/O**: Running apps are asked to quit gently to protect unsaved documents; heavy scanners run with Darwin `IOPOL_THROTTLE` disk yielding and bounded worker pools so foreground apps stay responsive.
4. **Zero network requests**: All scanning and cleanup operations run 100% offline.

## Command-Line Self-Test

Run all 81 safety boundary and fixture regression checks headlessly:

```bash
./dist/MacAppCleaner.app/Contents/MacOS/MacAppCleaner --self-test
```

## Build & Packaging

Requires **macOS 14.0+** with Xcode or Xcode Command Line Tools (`xcode-select --install`).

```bash
# 1. Build Universal (arm64 + x86_64) Release .app and run all 81 safety checks
./scripts/build_app.sh

# 2. Package custom-icon DMG, clean --norsrc ZIP, and .sha256 checksums
./scripts/build_dmg.sh --skip-build --open
```

### Automated Release via GitHub Actions

Push a `v*` tag matching `CFBundleShortVersionString` in `Resources/Info.plist`:

```bash
git tag v1.4.0
git push origin main --tags
```

## Project Layout

```text
MacAppCleaner/
├── Package.swift                  # SwiftPM manifest (zero external dependencies)
├── docs/screenshots/              # README UI screenshots (excluded from .app bundle)
├── Resources/
│   └── Info.plist                 # App metadata, version, and Dock .app drop declaration
├── Sources/MacAppCleaner/
│   ├── MacAppCleanerApp.swift     # App lifecycle, 84pt window chrome engine, menu bar & shortcuts
│   ├── Core/                      # SafetyGuard, POSIX fts, I/O throttle, QuickLook, FileIconCache, CPU/Memory/Disk monitors & 81-check audit suite
│   ├── Models/                    # Data models and multi-dimensional sort rules
│   ├── ViewModels/                # AppViewModel coordinator + domain stores (SpaceLensStore / DevCleanerStore / SystemToolboxStore)
│   └── Views/                     # Nordic Slate & Royal Indigo design system, 7-group accordion sidebar, MenuBar & DevCleaner subviews
├── scripts/
│   ├── generate_icon.swift        # CoreGraphics / ImageIO AppIcon.icns generator
│   ├── generate_dmg_assets.swift  # Retina DMG background & novice PDF guide generator
│   ├── build_app.sh               # Universal Release build + 81 safety checks + signed .app
│   └── build_dmg.sh               # Unified DMG + clean ZIP + SHA-256 builder (local & CI)
└── .github/workflows/ci.yml       # Universal build, tag-version gate, and Release publisher
```

## FAQ

**Q: Why are some app leftovers missing from scan results?**
`~/Library/Containers` and `Group Containers` are TCC-protected and require Full Disk Access.

**Q: How do I undo a cleanup?**
Open **Cleanup Audit Log** in the sidebar and click **Put Back** on any single item or entire batch.

**Q: Does the app access the network?**
No. There is zero networking, telemetry, or auto-update code.

## Contributing

1. Fork and create a feature branch (`git checkout -b feature/your-feature`).
2. Ensure `./scripts/build_app.sh` passes all 81 safety boundary checks.
3. Add regression coverage in `SelfTestRunner` when modifying scanning or cleanup rules.

## License

Released under the [MIT License](./LICENSE).
