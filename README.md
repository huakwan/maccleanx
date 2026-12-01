# Mac Zest Kit

A native macOS utility built with SwiftUI and AppKit for cleaning system junk and uninstalling installed applications with their related files.

![MacZestKit](resources/screenshot.webp)

## Requirements

- macOS 14.0 or later
- Apple Command Line Tools or Xcode

## Installation

### Homebrew Cask (Recommended)

```sh
brew tap huakwan/maczestkit https://github.com/huakwan/maczestkit
brew install --cask huakwan/maczestkit/maczestkit
```

To update later:

```sh
brew upgrade --cask maczestkit
```

### DMG Installer

1. Download `MacZestKit-<version>.dmg` from GitHub Releases.
2. Open the `.dmg` and drag `MacZestKit.app` into `Applications`.
3. Follow `How to Open.txt` inside the disk image if macOS Gatekeeper blocks the first launch (**System Settings → Privacy & Security → Open Anyway**, or `xattr -cr /Applications/MacZestKit.app`).

### Updating Inside the App

MacZestKit checks GitHub Releases on launch and adds an **Update Available** banner in the sidebar when a newer version is published (or choose **MacZestKit → Check for Updates…**). It downloads the signed `.zip` archive, verifies its SHA-256 checksum and bundle signature, replaces the app bundle, and relaunches automatically.

### Publishing a Release

Releases are created locally with `make` and published by GitHub Actions (`.github/workflows/release.yml`) only when a version tag (`v*`) is pushed. Normal code pushes to `main` do not trigger the release workflow.

1. Bump `VERSION`, commit it, and create an annotated `vX.Y.Z` tag:
   - `make release` (bumps the patch version, e.g. `1.1.2` → `1.1.3`)
   - `make release-minor` (bumps the minor version, e.g. `1.1.2` → `1.2.0`)
   - `make release-major` (bumps the major version, e.g. `1.1.2` → `2.0.0`)
   - `make release VERSION=X.Y.Z` (sets an explicit version)
   - Add `DRY_RUN=1` to preview the bump and recent commits without modifying git, or `PUSH=1` to push immediately.
2. Push the commit and tag to trigger the workflow (`git push origin main --follow-tags`, or pass `PUSH=1`).
3. GitHub Actions runs `make test`, builds Universal `.dmg` and `.zip` archives with `.sha256` checksums, publishes the GitHub Release, and updates `Casks/maczestkit.rb` on `main`.

## Quick Start

```sh
make run
```

### Commands

| Command                 | Description                                                                                                                                     |
| :---------------------- | :---------------------------------------------------------------------------------------------------------------------------------------------- |
| `make run`              | Builds and launches `build/MacZestKit.app`.                                                                                                     |
| `make build`            | Builds `build/MacZestKit.app` for the current Mac architecture.                                                                                 |
| `make dev`              | Builds or reopens `build/MacZestKitDev.app` with Hot Reload enabled.                                                                            |
| `make install`          | Builds `build/MacZestKit.app` and installs it to `/Applications/MacZestKit.app`.                                                                |
| `make dmg`              | Builds a Universal (`arm64` + `x86_64`) `MacZestKit.app` and packages `.dmg` + `.zip` archives with `.sha256` checksums.                        |
| `make release`          | Bumps `VERSION` (`patch` by default, or `VERSION=X.Y.Z` / `BUMP=minor\|major`), commits, and tags `vX.Y.Z` (supports `DRY_RUN=1`, `PUSH=1`).      |
| `make release-minor`    | Bumps the minor version in `VERSION`, commits, and creates tag `vX.Y.0` (supports `DRY_RUN=1`, `PUSH=1`).                                       |
| `make release-major`    | Bumps the major version in `VERSION`, commits, and creates tag `vX.0.0` (supports `DRY_RUN=1`, `PUSH=1`).                                       |
| `make test`             | Runs fixture-based filesystem and uninstaller tests (`build/test_runner`).                                                                      |
| `make clear-icon-cache` | Refreshes Launch Services registration for existing MacZestKit and MacZestKit Dev builds and restarts the current user's Dock if it is running. |

The build refreshes the icon after signing and before any launch. Reopening an existing Dev build skips the refresh.

## Features

### System Junk

- Scans on demand from the **System Junk** intro screen across 8 categories:
  1. **User Cache Files** (`~/Library/Caches`)
  2. **User Log Files** (`~/Library/Logs`)
  3. **Orphaned Files** (leftover support files, preferences, and containers from uninstalled apps via Pearcleaner-style reverse-path matching; unchecked by default for review)
  4. **Developer Caches** (`~/.npm/_cacache`, `~/.gradle/caches`)
  5. **ML Model Caches** (`~/.cache/huggingface`, `~/.cache/torch`; unchecked by default)
  6. **Xcode Junk** (`DerivedData`, `iOS DeviceSupport`, `CoreSimulator/Caches`)
  7. **Mail Attachments** (`~/Library/Containers/com.apple.mail/Data/Library/Mail Downloads`; unchecked by default)
  8. **Trash** (`~/.Trash`)
- Marks caches belonging to running applications as **In use** and leaves them unchecked.
- Protects sign-in/iCloud caches, credentials, browser profiles, and active/system app data, and confirms before permanently deleting selected items.

### Application Discovery

- Scans `/Applications` and `~/Applications` (including ordinary subfolders) for third-party apps and standalone Icon Composer.
- Excludes browser web-app shims (such as Chrome PWAs carrying `CrAppModeShortcutID` or `CrAppModeShortcutURL`).
- Search by app name or bundle ID and sort by name or combined size (app bundle plus discovered related files).
- Removal summaries reflect the selected app and/or selected related files.

### App Slimmer

- Auto-scans on open to list safe, writable Universal apps (`FAT_MAGIC` / `FAT_MAGIC_64`) with at least 1 MB of unused architecture slices.
- Automatically hides Apple apps (including Icon Composer), Mac App Store apps (`_MASReceipt`), apps with System or Kernel Extensions, Rosetta-preferred apps (`LSArchitecturePriority`), integrity-sensitive denylisted apps, and any app with non-writable, locked, or symlink-redirected binaries.
- Quits running apps, performs TOCTOU `FileIdentity` checks, streams target slices atomically while preserving POSIX permissions and extended attributes (`xattr`), runs `codesign --verify --deep --strict` afterward, and automatically restores all original binaries if signature verification fails (no `.lproj` translation pruning).

### App Updates

- Checks only the installed applications discovered in the **Applications** inventory against **Mac App Store** (`_MASReceipt` + iTunes Lookup API), **Sparkle** (`SUFeedURL` Appcast XML), and the **Homebrew Cask** catalog (`cask.json`) with bundle-ID false-positive guards.
- Groups results into **Updates Available**, **Up to Date**, and **Unable to Check** (with search and filter controls).
- Supports direct 1-click updates (**Update via Brew** via `brew upgrade --cask` or **Adopt & Update** via `brew install --cask --force`) for eligible non-`.pkg` apps in `/Applications`, with confirmation and automatic app quit before updating, plus official App Store or download links for other sources.

### Dev Environments

- Scans 26 developer toolchains, SDKs, package managers, and IDE caches (including Xcode, Android Studio, Cargo, CocoaPods, Composer, Conda, Cursor, Deno, Go Modules, Gradle, Haskell Stack, IntelliJ IDEA, Maven, Nix, Npm/nvm/pnpm/bun, Pip, Poetry, Pub/Flutter, Pyenv, Ruby Gems, SwiftPM, Uv, VS Code, Yarn, and Zed) with wildcard path expansion and size breakdown.
- Supports both **Move to Trash** and **Empty Contents** (keeping the parent directory intact) with TOCTOU `FileIdentity` and symlink checks before moving items to Trash.
- Includes a **Workspace Storage Cleaner** for VS Code and Cursor that finds `workspaceStorage` folders whose local `file://` project folder no longer exists (ignoring `vscode-remote://` workspaces).
- Includes a **Pip Packages** inspector to switch Python interpreters, list/measure installed packages, and run `pip uninstall -y` after confirmation.

### Related Files

- Reviews related files grouped by type and ordered by path within each group.
- Covers user Library data (Application Support, Caches, Logs, Preferences, Saved Application State), Application Scripts, Containers, recent-document lists, per-host settings (`Preferences/ByHost`), web storage (`WebKit`, `HTTPStorages`, `Cookies`), and macOS per-user caches matched to the app or its declared embedded components.
- Items blocked by macOS permissions are labeled **Access required** and cannot be selected.

### Selection & Safe Removal

- Nothing is selected automatically after a scan.
- Check individual related files in an app's details to clean them while keeping the app (indicated by a minus mark in the app list).
- Check an app in the list to select the app bundle together with all selectable related files.
- Clicking **Uninstall** / **Trash Files** opens a confirmation dialog listing the selected apps, related files, and total size before moving items to Trash.
- MacZestKit asks running apps (and declared helpers) to quit before moving files. If an app remains open, its files are kept and the results explain what to do.

## Safety & Exclusions

- Scans target known application data locations only.
- Workspaces, user documents, shared app-group containers, and system-wide service files stay outside the search.
- Developer tools with separate data paths are preserved: for example, Hex.app matches `~/Library/Application Support/hex` and `~/.config/hex`, while Elixir's `~/.hex` remains outside Hex.app's removal list.

## Full Disk Access

On first launch, MacZestKit offers to open **System Settings → Full Disk Access** so it can scan protected app data. You can skip the prompt and open **Full Disk Access…** from the app menu at any time.

After granting access, reopen the app. Note that the regular bundle (`MacZestKit.app`) and the Dev bundle (`MacZestKitDev.app`) have separate macOS permissions.

## Development (Hot Reload)

```sh
make dev
```

- Builds `build/MacZestKitDev.app` on the first run and reopens the same ad-hoc signed bundle on subsequent runs when host files are unchanged.
- Automatically compiles and reloads saved Swift changes both while Dev is open and on relaunch. The lower-right corner shows the reload status.
- If a change fails to compile, the current view remains open and the status badge reports the first error; save a fix to retry.
- Successful reloads refresh the app list and clear the current search and selection. Reloads wait until active scans, removals, confirmations, or report dialogs finish.
- Keep `MacZestKitDev.app` inside `build/` so it can locate `src/`.
- Quit Dev and run `make dev` again after editing the app entry point (`MacZestKitApp.swift`), the reload controller/bridge (`HotReloadController.swift`, `ReloadableContent.swift`), or build files (`build_app.sh`, `Makefile`, `VERSION`). Rebuilding the Dev host updates its ad-hoc signature and can require granting Full Disk Access again.
- The regular bundle built by `make run` / `make build` runs without the file watcher.

## Project Structure

```text
├── Makefile
├── Package.swift
├── VERSION
├── build_app.sh
├── resources/      # App icon (MacZestKit.icns)
├── src/
│   ├── app/        # App entry point, AppState, and Dev Hot Reload
│   ├── models/     # Application, App Slimmer, update, dev environment, orphan, Homebrew, storage, and System Junk models
│   ├── services/   # Inventory, App Slimmer, update checking, dev environment, related-file, storage, System Junk, orphan, Homebrew, and uninstaller services
│   └── views/      # SwiftUI split view (main/, junk/, orphans/, slimmer/, uninstaller/, updates/, devenvs/, homebrew/)
└── tests/          # Temporary-fixture uninstaller, App Slimmer, Dev Environments, System Junk, orphan, Homebrew, and App Update tests
```

## Credits

Created by **[hu@KwaN](https://github.com/huakwan)**.

MacZestKit was inspired by two projects.

- The uninstaller layout, System Junk categories, and section themes were inspired by [MacSweep by Nihal Ahmed](https://github.com/nihal4/macsweep).
- The approach to finding leftover files from uninstalled apps was inspired by [Pearcleaner by Alin Lupascu](https://github.com/alienator88/Pearcleaner).

## License

MacZestKit is released under the [MIT License](LICENSE).
