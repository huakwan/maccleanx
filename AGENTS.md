# AGENTS.md

Guidance for coding agents working in the **MacZestKit** repository.

## Overview

MacZestKit is a native macOS 14+ application built with SwiftUI and AppKit and zero external dependencies. Builds are driven directly by `swiftc` via `build_app.sh` and `Makefile`, while `Package.swift` provides SwiftPM/editor support.

## Coding Principles (`ub-mode`)

Follow the principles in `.agents/skills/ub-mode/SKILL.md` for every code change in this project:

1. **First Make it Work**
   - Keep one decision in one place and ship the smallest edit that solves the problem.
   - Design data shapes and types so illegal states are impossible; validate external data at boundaries, keep business logic pure, and never share mutable state across concurrent writers.
   - Subtract complexity before adding code; redesign from first principles instead of bolting new behavior onto a mismatched design.
   - Follow TDD when practical: write a failing behavior test first, see it fail for the expected reason, then make the smallest change to pass.

2. **Then Make it Right**
   - Reproduce bugs and fix root causes—never hide crashes behind defensive guards.
   - Sequence work into small, verifiable units and check each before moving on.
   - Test user-visible behavior, not implementation details; eliminate duplication, split complex functions, and refactor only with behavior pinned by tests.

3. **Follow Practice**
   - Keep a concise log of actions and reasons, and report it upon completion.
   - Keep commits small, ordered, and explicit (why, what changed, how verified), and clean up temporary artifacts/worktrees safely.

## Build, Run & Test Commands

| Command | Purpose |
| :--- | :--- |
| `make build` | Builds optimized `build/MacZestKit.app` (`com.huakwan.maczestkit`). |
| `make run` | Builds and launches `build/MacZestKit.app`. |
| `make dev` | Builds or reuses `build/MacZestKitDev.app` (`com.huakwan.maczestkit.dev`) with Swift Hot Reload. |
| `make install` | Builds `build/MacZestKit.app` and installs it to `/Applications/MacZestKit.app`. |
| `make test` | Compiles `src/models/*.swift`, `src/services/*.swift`, and `tests/*.swift` into `build/test_runner` and runs the standalone `@main` test suite using temporary fixtures. |

After making code changes, run `make test` and `make build` to verify both the test suite and app bundle compilation.

## Architecture & Directory Layout

```text
maczestkit/
├── .agents/skills/ub-mode/SKILL.md # Uncle Bob coding & refactoring principles
├── Makefile                  # build, run, dev, test targets
├── Package.swift             # SwiftPM manifest (macOS 14+, target path: src)
├── VERSION                   # App short version string
├── build_app.sh              # swiftc build, Info.plist generation, icon copy, ad-hoc codesign
├── resources/
│   └── MacZestKit.icns        # App bundle icon
├── src/
│   ├── app/
│   │   ├── MacZestKitApp.swift      # @main entry point, window setup, Full Disk Access prompt
│   │   ├── AppState.swift          # @MainActor observable state, scan/removal/junk orchestration
│   │   ├── HotReloadController.swift # Dev-only file watcher & dylib compiler/loader
│   │   └── ReloadableContent.swift   # Dev-only root view factory (@_cdecl bridge)
│   ├── models/
│   │   ├── InstalledApplication.swift # Sendable models (InstalledApplication, ChromeProfile, RelatedFile, RemovalPlan)
│   │   ├── ApplicationSelection.swift # Per-app / per-file selection coverage state
│   │   ├── AppSlimmer.swift           # SlimArchitecture, SlimmableBinary, SlimmableApplication, AppSlimPlan, AppSlimReport
│   │   ├── AppUpdate.swift            # AppUpdateSource, AppUpdateStatus, AppUpdateResult, AppUpdateSummary, AppVersionComparator
│   │   ├── DevEnvironments.swift      # DevEnvironmentID, DevEnvironmentPathItem, Workspace & Pip models
│   │   ├── Homebrew.swift             # HomebrewEnvironment, HomebrewCatalogPackage, HomebrewCommandResult
│   │   ├── LaunchServices.swift       # LaunchServiceItem, LaunchServiceRuntimeStatus, LaunchServiceRemovalPlan
│   │   ├── OrphanedFiles.swift        # OrphanedFile, OrphanedRemovalPlan, OrphanedRemovalReport
│   │   ├── SystemStorage.swift        # DiskSpaceInfo, TrashStatus, EmptyTrashResult
│   │   └── SystemJunk.swift           # JunkCategoryID, JunkItem, JunkCleanPlan, JunkCleanReport
│   ├── services/
│   │   ├── ApplicationInventory.swift   # App bundle scanning, FileIdentity, size measurement
│   │   ├── AppSlimmerService.swift      # Pure-Swift FAT32/FAT64 Universal binary thinning, safety filters, rollback
│   │   ├── RelatedFileDiscovery.swift   # Library, cache, Hex.app, and Chrome profile discovery
│   │   ├── ApplicationUninstaller.swift # Pre-flight validation, quitting, trashing, RemovalReport
│   │   ├── AppUpdateService.swift       # App Store, Sparkle XML, and Homebrew Cask update checking
│   │   ├── DevEnvironmentsService.swift # Curated dev path scan, Trash removal, VS Code/Cursor workspace & Pip cleaners
│   │   ├── HomebrewService.swift        # Homebrew CLI runner, catalog fetch, cask install/upgrade
│   │   ├── LaunchServicesService.swift  # Launch agents/daemons/app services scan, launchctl control, safe Trash removal
│   │   ├── OrphanedFilesService.swift   # Pearcleaner-style orphan discovery and Trash removal
│   │   ├── RunningApplications.swift    # Running app/helper detection, quit & Quick Look .appex termination
│   │   ├── SystemStorageService.swift   # Disk space, Trash monitoring, and safe Trash emptying
│   │   └── SystemJunkService.swift      # Allowlisted junk scan and safe permanent clean
│   └── views/
│       ├── main/                        # MainSplitView, SectionTheme, SidebarStorageFooter, FinderRevealButton
│       ├── junk/                        # SystemJunkView and permanent-clean confirmation sheet
│       ├── orphans/                     # OrphanedFilesView and confirmation sheet
│       ├── slimmer/                     # AppSlimmerView and confirmation sheet
│       ├── uninstaller/                 # App list, details, progress, checkboxes, confirmation/report views
│       ├── updates/                     # AppUpdatesView and Homebrew adoption confirmation sheet
│       ├── devenvs/                     # DevEnvironmentsView, Workspace Storage Cleaner, Pip inspector, Trash sheets
│       ├── launch/                      # LaunchServicesView and confirmation sheet
│       └── homebrew/                    # HomebrewView and CLI session runner
└── tests/
    ├── ApplicationUninstallerTests.swift # Standalone @main fixture-based test runner
    ├── AppSlimmerTests.swift             # Universal FAT32/FAT64 thinning, risk hiding, TOCTOU, and rollback tests
    ├── AppUpdateTests.swift              # Version comparator, Sparkle XML, Cask catalog, and eligibility tests
    ├── DevEnvironmentsTests.swift        # Dev path expansion, Empty/Trash, TOCTOU, workspace & Pip tests
    ├── HomebrewTests.swift               # Validation, parser, catalog, and CLI routing tests
    ├── LaunchServicesTests.swift         # launchctl parsing, orphan detection, lifecycle control, and Trash safety tests
    ├── OrphanedFilesTests.swift          # Orphan discovery and removal tests
    └── SystemJunkTests.swift             # System Junk scan and safety tests
```

## Key Invariants & Pitfalls

1. **Test Compilation Boundary**
   - `make test` compiles only `src/models/*.swift`, `src/services/*.swift`, and `tests/*.swift` (without `src/app/` or `src/views/`).
   - Never import or reference types from `src/app/` or `src/views/` inside `src/models/` or `src/services/`.

2. **Hot Reload Host Boundary**
   - `build_app.sh` and `HotReloadController.swift` must keep the exact same host file list for `MacZestKitDevHostDigest`:
     `src/app/MacZestKitApp.swift`, `src/app/HotReloadController.swift`, `src/app/ReloadableContent.swift`, `build_app.sh`, `Makefile`, `VERSION`.
   - Reloadable dylib builds (`-D MACZESTKIT_RELOAD_LIBRARY`) must exclude `src/app/MacZestKitApp.swift` and `src/app/HotReloadController.swift` (which remain in the host binary).
   - Changing any host file requires quitting `MacZestKitDev` and re-running `make dev`. Rebuilding the Dev host replaces its ad-hoc signature, which can require re-granting Full Disk Access.

3. **Deletion Safety & TOCTOU Checks**
   - Application uninstaller always moves items to Trash (`FileManager.default.trashItem`) after user confirmation (`SelectionRemovalConfirmation` / `ProfileRemovalConfirmation`), never permanently deleting app data.
   - System Junk permanently deletes only after explicit confirmation (`JunkCleanConfirmationSheet`), strictly gated by `SystemJunkService.allowedRoots` under `homeDirectory`, exact-depth sandboxed container caches (`Library/Containers/<id>/Data/Library/Caches/<child>`), allowlisted Electron/Chromium cache directories under `Library/Application Support` (bounded depth, never touching profiles/data), aged direct children of Darwin user temporary/cache directories (`temporaryDirectories`), `protectedNames` and word-boundary `protectedWords` (except inside `.Trash`), running-app checks, incomplete-scan reporting (`unreadableCount`), and `FileIdentity` + `URL.hasUnredirectedPath` re-verification immediately before removal.
   - App Slimmer hides all risky/unwritable apps (Apple, App Store `_MASReceipt`, System/Kernel Extensions, Rosetta, integrity-sensitive denylist, and any non-writable/locked binary), parses `FAT_MAGIC` / `FAT_MAGIC_64` in pure Swift, streams target slices atomically preserving permissions and xattrs, and verifies `codesign --verify --deep --strict` afterward with full byte-for-byte rollback if verification fails.
   - Dev Environments validates paths against curated environment patterns, `FileIdentity`, and `URL.hasUnredirectedPath` before trashing (Move or Empty Contents), skips non-local IDE workspace URIs (such as `vscode-remote://`), and validates Pip package names strictly before running `python -m pip uninstall -y`.
   - Launch Services invokes `/bin/launchctl` directly (no shell interpolation, no `sudo`), limits `bootstrap`/`bootout`/`kickstart -k` lifecycle controls to direct `.plist` children of `~/Library/LaunchAgents`, and re-verifies `FileIdentity` + `URL.hasUnredirectedPath` before trashing user/global launchd plists (booting out user agents first).
   - Re-verify `FileIdentity` (`device`, `inode`, `creationDate`) and `URL.hasUnredirectedPath` (reject symlinks/path redirections) immediately before trashing or deleting.
   - Protect MacZestKit itself (`com.huakwan.maczestkit`, `com.huakwan.maczestkit.dev`) and Apple system apps (except standalone `com.apple.IconComposer`).
   - Exclude browser web-app shims (`CrAppModeShortcutID` / `CrAppModeShortcutURL`) in `ApplicationInventory.appBundle(at:)` so PWAs like YouTube or Google Meet are omitted from Applications and App Updates.
   - Keep workspaces, user documents, shared app-group containers, and system-wide service files outside discovery.
   - Preserve special exclusions such as `anomaly.hex` (Hex.app uses `~/Library/Application Support/hex` and `~/.config/hex`; never include Elixir's `~/.hex`).
   - Files with `readStatus != .complete` (e.g., `.permissionDenied` / `.incomplete`) must remain unselectable (`canSelect == false`).
   - Keep shared related files when multiple copies of an app bundle exist. Before moving files, verify no copy is running or running from an unresolved/AppTranslocation path, and quit running main apps and declared helpers (including Quick Look `.appex` extensions). Abort and report if any stay open.

4. **Concurrency**
   - `AppState` is `@MainActor`. Execute filesystem scanning and removal off the main actor via `Task.detached(priority: .userInitiated)` using `Sendable` models and services.

5. **Testing Conventions**
   - Add fixture-based tests to `tests/ApplicationUninstallerTests.swift` for discovery, selection, and safety rules.
   - Use dependency-injected closures on `ApplicationUninstaller` (`moveToTrash`, `isRunning`, `requestQuit`, `isRelatedDataInUse`, `hasUnresolvedCopy`) rather than mutating real user directories or live processes.
