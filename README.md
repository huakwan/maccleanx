# MacCleanX

A native macOS utility built with SwiftUI and AppKit for uninstalling installed applications, cleaning their related files, and managing Chrome profiles.

## Requirements

- macOS 14.0 or later
- Apple Command Line Tools or Xcode

## Quick Start

```sh
make run
```

### Commands

| Command | Description |
| :--- | :--- |
| `make run` | Builds and launches `build/MacCleanX.app`. |
| `make build` | Builds `build/MacCleanX.app` for the current Mac architecture. |
| `make dev` | Builds or reopens `build/MacCleanXDev.app` with Hot Reload enabled. |
| `make test` | Runs fixture-based filesystem and uninstaller tests (`build/test_runner`). |

## Features

### Application Discovery

- Scans `/Applications` and `~/Applications` (including ordinary subfolders) for third-party apps and standalone Icon Composer.
- Search by app name or bundle ID and sort by name or combined size (app bundle plus discovered related files).
- Removal summaries reflect the selected app and/or selected related files.

### Related Files

- Reviews related files grouped by type and ordered by path within each group.
- Covers user Library data (Application Support, Caches, Logs, Preferences, Saved Application State), Application Scripts, Containers, recent-document lists, per-host settings (`Preferences/ByHost`), web storage (`WebKit`, `HTTPStorages`, `Cookies`), and macOS per-user caches matched to the app or its declared embedded components.
- Items blocked by macOS permissions are labeled **Access required** and cannot be selected.

### Chrome Profiles

- Detects Chrome channel profiles and caches under the Google vendor directories (`~/Library/Application Support/Google/...` and `~/Library/Caches/Google/...`).
- Lists each detected profile and its size under **Browser Profiles**.
- Lets you move an individual profile's local data and cache to Trash after quitting Chrome while keeping the browser app, other profiles, and Chrome's profile list intact. Use Chrome's **Manage Chrome profiles** to remove the entry from Chrome's list.

### Selection & Safe Removal

- Nothing is selected automatically after a scan.
- Check individual related files in an app's details to clean them while keeping the app (indicated by a minus mark in the app list).
- Check an app in the list to select the app bundle together with all selectable related files.
- **Move to Trash** starts immediately and shows progress until the application list refreshes.
- MacCleanX asks running apps (and declared helpers) to quit before moving files. If an app remains open, its files are kept and the results explain what to do.

## Safety & Exclusions

- Scans target known application data locations only.
- Workspaces, user documents, shared app-group containers, and system-wide service files stay outside the search.
- Developer tools with separate data paths are preserved: for example, Hex.app matches `~/Library/Application Support/hex` and `~/.config/hex`, while Elixir's `~/.hex` remains outside Hex.app's removal list.

## Full Disk Access

On first launch, MacCleanX offers to open **System Settings → Full Disk Access** so it can scan protected app data. You can skip the prompt and open **Full Disk Access…** from the app menu at any time.

After granting access, reopen the app. Note that the regular bundle (`MacCleanX.app`) and the Dev bundle (`MacCleanXDev.app`) have separate macOS permissions.

## Development (Hot Reload)

```sh
make dev
```

- Builds `build/MacCleanXDev.app` on the first run and reopens the same ad-hoc signed bundle on subsequent runs when host files are unchanged.
- Automatically compiles and reloads saved Swift changes both while Dev is open and on relaunch. The lower-right corner shows the reload status.
- If a change fails to compile, the current view remains open and the status badge reports the first error; save a fix to retry.
- Successful reloads refresh the app list and clear the current search and selection. Reloads wait until active scans, removals, confirmations, or report dialogs finish.
- Keep `MacCleanXDev.app` inside `build/` so it can locate `src/`.
- Quit Dev and run `make dev` again after editing the app entry point (`MacCleanXApp.swift`), the reload controller/bridge (`HotReloadController.swift`, `ReloadableContent.swift`), or build files (`build_app.sh`, `Makefile`, `VERSION`). Rebuilding the Dev host updates its ad-hoc signature and can require granting Full Disk Access again.
- The regular bundle built by `make run` / `make build` runs without the file watcher.

## Project Structure

```text
├── Makefile
├── Package.swift
├── VERSION
├── build_app.sh
├── src/
│   ├── app/        # App entry point, AppState, and Dev Hot Reload
│   ├── models/     # Application, related-file, and selection models
│   ├── services/   # Inventory scanning, discovery, running-app checks, uninstaller
│   └── views/      # SwiftUI split view and uninstaller UI
└── tests/          # Temporary-fixture filesystem & uninstaller tests
```

## Credits

The project layout and local build follow MailX. The uninstaller layout and workflow draw on [MacSweep by Nihal Ahmed](https://github.com/nihal4/macsweep).
