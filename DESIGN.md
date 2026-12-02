# DESIGN.md

Design system and UI specification for **MacZestKit**, derived directly from the current SwiftUI and AppKit implementation.

## 1. Design Direction

MacZestKit uses a native macOS 14+ dark-mode visual language (`preferredColorScheme(.dark)`) with a hidden title bar, translucent white/black surfaces, and **per-menu `SectionTheme` palettes** (emerald/teal for **System Junk**, purple for **Orphaned Files**, ocean blue for **Applications**, soft coral/rose-red for **App Slimmer**, deep pink/rose for **App Updates**, cyan/sky-teal for **Dev Environments**, leaf green for **Launch Services**, and amber for **Homebrew**) that transition smoothly when switching sections.

- **Mood & Hierarchy**: High-contrast white primary typography and soft ice-blue secondary text (`AppPalette.secondary`) over deep blue gradients, keeping focus on the master-detail workspace and the signature circular primary action button.
- **Native Integration**: Uses system SF Symbols, real app icons via `NSWorkspace.shared.icon(forFile:)`, standard macOS sheets/alerts, Finder reveal links, and native accessibility traits.

---

## 2. Window & Layout Architecture

### Window Configuration (`MacZestKitApp.swift`)

- **Scene**: Single `Window("MacZestKit", id: "main")`
- **Initial & Minimum Size**: `1150 × 736 pt` (`window.minSize` locked to `1150 × 736`, frame autosave disabled)
- **Resizability**: `.windowResizability(.contentMinSize)`
- **Chrome**: `.windowStyle(.hiddenTitleBar)` with content extending into the top safe area (`.ignoresSafeArea(.container, edges: .top)`)

### Split Workspace (`MainSplitView.swift`, `SystemJunkView.swift`, & `UninstallerView.swift`)

- **Sidebar**: Fixed `220 pt` width, `14 pt` horizontal padding, `44 pt` top padding (to clear traffic-light window controls), `20 pt` bottom padding, with section navigation (`System Junk`, `Orphaned Files`, `Applications`, `App Slimmer`, `App Updates`, `Dev Environments`, `Launch Services`, `Homebrew`) and `SidebarStorageFooter` (live disk space + Trash card).
- **Main Pane**: Flexible width (`maxWidth: .infinity, maxHeight: .infinity`) with outer workspace padding (`horizontal: 26 pt`, `top: 33 pt`, `bottom: 22 pt`) and `VStack(spacing: 20)`.
- **Master-Detail Split**: `HStack(alignment: .top, spacing: 16)`:
  - **Application List**: `minWidth: 230 pt`, flexible fill, `LazyVStack(spacing: 6)`
  - **Details Panel**: `minWidth: 310 pt`, flexible fill, `AppPalette.surface` fill, `RoundedRectangle(cornerRadius: 16)` with `1 pt` `AppPalette.border` stroke
- **Single-List Workspaces** *(e.g. `OrphanedFilesView`, `AppSlimmerView`)*: When a workspace displays only a list (without a side-by-side detail panel), rows render directly inside `ScrollView` + `LazyVStack(spacing: 6)` with `.padding(.vertical, 2)`—do **not** wrap the list in an outer `AppPalette.surface` / bordered box container.

```text
+-------------------+-------------------------------------------------------------+
|  MacZestKit        |  [Icon]  42 apps                         [Search] Sort [↻]  |
|                   |          18.4 GB including related files                    |
|  [■] Applications +-------------------------------------------------------------+
|                   |  +-----------------------+  +----------------------------+  |
|                   |  | [ ] App A     1.2 GB  |  | [App Icon] App A           |  |
|                   |  | [x] App B     840 MB  |  |            Version 1.2.0   |  |
|                   |  | [-] App C   ≥ 310 MB  |  |                            |  |
|                   |  |                       |  | App size / Related / Total |  |
|                   |  |                       |  | Bundle ID / Location       |  |
|                   |  |                       |  | Browser Profiles (Chrome)  |  |
|                   |  |                       |  | Related files (N)          |  |
|                   |  +-----------------------+  +----------------------------+  |
|                   |                                                             |
|                   |                        (( Uninstall ))                      |
|                   |                   1 app · 4 related files to Trash          |
+-------------------+-------------------------------------------------------------+
```

---

## 3. Color System & Gradients (`AppPalette`)

### Color Tokens

| Token | SwiftUI Value | Approximate Hex / Alpha | Usage |
| :--- | :--- | :--- | :--- |
| `backgroundStart` | `rgb(4/255, 37/255, 91/255)` | `#04255B` | Main workspace gradient top-leading stop |
| `backgroundEnd` | `rgb(0, 105/255, 200/255)` | `#0069C8` | Main workspace gradient bottom-trailing & dialog end stop |
| `backgroundGlow` | `rgb(0, 111/255, 206/255)` @ `0.38` | `#006FCE` @ `38%` | Top-right radial ambient glow (`UnitPoint(0.94, 0.08)`, radius `0–420`) |
| `sidebarTop` | `rgb(4/255, 21/255, 57/255)` | `#041539` | Sidebar vertical gradient top & dialog start stop |
| `sidebarBottom` | `rgb(3/255, 55/255, 107/255)` | `#03376B` | Sidebar vertical gradient bottom & dialog mid stop |
| `accent` | `rgb(0.48, 0.78, 1.0)` | `#7AC7FF` | App tint, focused row stroke, CTA/progress top stop |
| `secondary` | `rgb(0.72, 0.81, 0.94)` | `#B8CFF0` | Subtitles, metadata labels, path captions, footer summary |
| `surface` | `.white.opacity(0.055)` | `#FFFFFF` @ `5.5%` | Details panel, unselected app rows, detail sub-cards, dialog box |
| `selected` | `.white.opacity(0.18)` | `#FFFFFF` @ `18%` | Active sidebar item, focused app row, secondary dialog button |
| `border` | `.white.opacity(0.10)` | `#FFFFFF` @ `10%` | Details container stroke, dividers |
| `control` | `.black.opacity(0.19)` | `#000000` @ `19%` | Search input background |

### Per-Menu `SectionTheme` Palettes

Each sidebar section defines a `SectionTheme` (`backgroundStart`, `backgroundEnd`, `backgroundGlow`, `sidebarTop`, `sidebarBottom`, `accent`, `accentDeep`, `secondary`) applied to the workspace background, sidebar background, `.tint(...)`, sidebar icon badges, circular primary action buttons, progress/hero emblems, and confirmation sheets, animated with `.easeInOut(duration: 0.3)`:

- **Applications (`SectionTheme.applications`)**: Ocean-blue tokens from `AppPalette`.
- **System Junk (`SectionTheme.systemJunk`)**: Emerald/teal tokens (`#083638` → `#158C66`, glow/accent `#34D99A`, sidebar `#042124` → `#0B4A38`, secondary `rgb(0.72, 0.90, 0.84)`).
- **Orphaned Files (`SectionTheme.orphanedFiles`)**: Deep indigo/purple tokens (`#16124A` → `#553CC8`, glow/accent `#9682FF`, sidebar `#0E0B30` → `#2F2073`).
- **App Slimmer (`SectionTheme.appSlimmer`)**: Soft coral/rose-red tokens (`#34181A` → `#8A3E3E`, glow `#E07A76`, accent `#F4928A` / `#B2544E`, sidebar `#241012` → `#542628`, secondary `rgb(0.95, 0.85, 0.84)`).
- **App Updates (`SectionTheme.appUpdates`)**: Deep pink/rose tokens (`#2E0A20` → `#98205C`, glow `#E05898`, accent `#FF86C2` / `#BA2870`, sidebar `#1E0614` → `#521234`, secondary `rgb(0.96, 0.80, 0.88)`), paired with a dark translucent capsule and bright mint-green (`rgb(0.56, 0.98, 0.74)`) `Up to date` badge for crisp contrast.
- **Dev Environments (`SectionTheme.devEnvironments`)**: Cyan/sky-teal tokens (`#0A2234` → `#0E7490`, glow `#38BDF8`, accent `#56D4F5` / `#0E8AAA`, sidebar `#061624` → `#0A3E52`, secondary `rgb(0.74, 0.89, 0.95)`).
- **Launch Services (`SectionTheme.launchServices`)**: Leaf-green tokens (`#14301C` → `#2E7D32`, glow `#6EE76B`, accent `#86EF80` / `#3E9B42`, sidebar `#0D2012` → `#1D4B22`, secondary `rgb(0.77, 0.92, 0.79)`).
- **Homebrew (`SectionTheme.homebrew`)**: Warm amber tokens (`#342008` → `#B06612`, glow `#F5B041`, accent `#FBBF54` / `#CC7616`, sidebar `#221405` → `#5E360A`).

### Gradients & Semantic Colors

- **Main Background**: `LinearGradient(backgroundStart → backgroundEnd)` from `.topLeading` to `.bottomTrailing`, overlaid with the `backgroundGlow` `RadialGradient`.
- **Sidebar Background**: `LinearGradient(sidebarTop → sidebarBottom)` from `.top` to `.bottom`.
- **Removal Dialog Background**: 3-stop `LinearGradient(sidebarTop → sidebarBottom → backgroundEnd)` from `.topLeading` to `.bottomTrailing`.
- **Icon & Primary Action Badges**: `.blue.gradient` (sidebar icon, header icon, confirmation/success dialog icon, prominent dialog buttons) and `LinearGradient([AppPalette.accent, .blue])` (circular `Uninstall` CTA and progress emblem).
- **Status Accents**: `.blue` for normal/success dialogs; `.orange` for warning/failure dialogs and `exclamationmark.circle` rows.

---

## 4. Typography & Data Formatting

MacZestKit relies on the system **SF Pro** font stack with tabular numerals for file sizes.

| Role | Font / Style | Usage |
| :--- | :--- | :--- |
| Progress Title | `.system(size: 26, weight: .semibold)` | Scanning and moving-to-Trash screens |
| Header Count | `.system(size: 25, weight: .semibold)` | `"\(count) apps"` in workspace header |
| Section / Detail Title | `.title2.weight(.semibold)` | App name in details panel; dialog titles |
| Brand Title | `.system(size: 20, weight: .semibold)` | `"MacZestKit"` in sidebar |
| Primary Circular CTA | `.system(size: 16, weight: .semibold)` | `"Uninstall"` / `"Trash Files"` |
| Subsection Heading | `.headline` | `"Browser Profiles"`, `"Related files (N)"` |
| Progress Subtitle | `.system(size: 14)` | Explanatory message beneath progress title |
| Controls & Nav | `.system(size: 13, weight: .medium / .semibold)` | Header search/sort/refresh (medium); sidebar nav & dialog buttons (semibold) |
| Metadata & Rows | `.caption`, `.callout` | Row versions, grid metadata, profile cards, dialog summaries |
| File Sizes | `.caption.monospacedDigit()` | Right-aligned bundle, profile, and related-file sizes |

- **Size Formatting**: Uses `ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)`.
- **Incomplete Scan Indicator**: App rows prefix `"≥ "` when `app.hasIncompleteRelatedSizes` is `true`; detail grid labels switch to `"Related files scanned"` / `"Total scanned"`.

---

## 5. Components & UI States

### Sidebar (`MainSplitView.swift` & `SidebarStorageFooter.swift`)

- Vertical stack (`spacing: 23`) with `"MacZestKit"` header, `SidebarSection` buttons (`System Junk` and `Applications`, each with its own `26 × 26` `SectionTheme` gradient icon badge), `Spacer()`, and `SidebarStorageFooter` (live startup disk usage bar and Trash card with inline two-step `Empty` / `Sure?` confirmation).
- Active row uses `8 pt` padding, `AppPalette.selected` fill, and `RoundedRectangle(cornerRadius: 11)`.

### Workspace Header (`UninstallerView.swift`)

- **Left Summary**: `44 × 44` `shippingbox.fill` icon (`19 pt medium`) on `.blue.gradient` (`cornerRadius: 12`), paired with app count and total estimated size.
- **Right Controls (`spacing: 8`)**:
  - **Search Field**: `30 pt` height, `130–180 pt` width, `RoundedRectangle(cornerRadius: 7)`, `10 pt` horizontal padding, `AppPalette.control` fill, borderless, placeholder in `AppPalette.secondary.opacity(0.55)`.
  - **Sort Pills (`HeaderPillStyle`)**: `"Sort"` label + `"Name"` and `"Size"` `26 pt`-high `Capsule` buttons (`11 pt` horizontal padding; active white fill `0.26`, inactive `0.08`, `+0.14` on press).
  - **Refresh Button**: `Label("Refresh", systemImage: "arrow.clockwise")` using `HeaderPillStyle(fill: 0.15)`; disabled with `0.72` opacity while busy.

### Application List & Rows (`UninstallerView.swift`, `SelectionCheckbox.swift`)

- **Empty / No Match States**: `ContentUnavailableView` with `"No Applications Found"` (`shippingbox`) or `"No Matches"` (`magnifyingglass`).
- **App Row**: `minHeight: 52`, `RoundedRectangle(cornerRadius: 10)`, no focus border stroke.
  - **Unfocused**: `AppPalette.surface` fill.
  - **Focused**: `AppPalette.selected` fill.
- **Row Anatomy**:
  - `SelectionCheckbox` (`14 × 14`, `cornerRadius: 4`, `.white.opacity(0.16)` fill, `11 pt semibold` `minus` or `checkmark`, `0.45` opacity when disabled) inside a `24 × 32` hit target.
  - `ApplicationIcon` (`32 × 32`, falls back to `app.dashed` at `0.7×` size while loading).
  - App name (`.medium`, 1 line) + optional version (`.caption`, `AppPalette.secondary`) + right-aligned monospaced size.

### Application Details Panel (`ApplicationDetails.swift`)

- Scrollable container (`16 pt` inner padding, hidden scroll indicators, `spacing: 14`).
- **App Header**: `56 × 56` `ApplicationIcon`, `.title2` semibold name, optional `"Version …"` subtitle.
- **Metadata `Grid`**: Two-column `.caption` grid (`horizontalSpacing: 12`, `verticalSpacing: 8`) showing App size, Related files, Total found (`.semibold`), selectable Bundle ID, and underlined Location button (opens Finder selection).
- **Browser Profiles** *(shown when `chromeProfiles` is non-empty)*:
  - Cards (`8 pt` padding, `AppPalette.surface`, `cornerRadius: 6`) with `person.crop.circle` icon, profile display name, folder name, size (or `"Access required"` / `"Scan incomplete"`), and a `.bordered` `trash` button (disabled if browser is running or profile unreadable).
- **Related Files**:
  - Sorted alphabetically by `kind.rawValue`, then `url.path`.
  - Toggle cards (`7 pt` padding, `AppPalette.surface`, `cornerRadius: 6`) using `SelectionCheckboxStyle`.
  - Shows kind (`"All browser data"` for `.browserProfile`), middle-truncated tilde path, and size (`"Access required"` for `.permissionDenied`, `"Scan incomplete"` for `.incomplete`, disabling the toggle).
  - Context menu on each card: `"Show in Finder"`.

### Circular Primary Action Footer (`UninstallerView.swift`)

- **Button (`UninstallButtonStyle`)**:
  - Inner circle: `94 × 94`, `LinearGradient([AppPalette.accent, .blue])` when enabled; `[.white.opacity(0.18), .white.opacity(0.10)]` when disabled.
  - Outer frame: `112 × 112` with `2 pt` ring stroke (`.white.opacity(0.32)` enabled, `0.13` disabled).
  - Press state scales down to `0.96`.
  - Label adapts dynamically: `"Trash Files"` when only related files are selected, `"Uninstall"` otherwise.
- **Summary Caption**: Single-line `.caption` in `AppPalette.secondary` (`"Select apps or related files to move to Trash"` or `"<N> apps · <M> related files · <Size> to Trash"`).

### Progress Screen (`ApplicationProgressView.swift`)

- Centered `224 × 224` emblem over workspace background:
  - Ambient `RadialGradient` (`AppPalette.accent.opacity(0.32)` → `.clear`, radius `30–112`)
  - `162 × 162` base track (`2 pt` `.white.opacity(0.20)`)
  - `160 × 160` rotating arc (`trim(0...0.26)`, `5 pt` round stroke `.white.opacity(0.93)`, `1.8s` period via `TimelineView`)
  - `134 × 134` center gradient circle (`[AppPalette.accent, .blue]`, `1 pt` `.white.opacity(0.28)` border) with `59 pt` `shippingbox` (scanning) or `trash` (removing) symbol.

### System Junk Workspace (`SystemJunkView.swift`)

- Uses `SectionTheme.systemJunk` across four states:
  - **Intro**: Centered `224 × 224` hero emblem (`sparkles`), `"System Junk"` title/subtitle, and circular `"Scan"` button (`UninstallButtonStyle(theme: .systemJunk)`).
  - **Busy**: `ApplicationProgressView` (`"Looking for junk…"` or `"Cleaning up…"`).
  - **Results**: Header with total reclaimable size, lock reassurance caption, and `"Scan again"` (`⌘R`) pill; master-detail split with 8 category rows (`SelectionCheckbox`, category-tinted `32 × 32` badge, item count, monospaced size, `AppPalette.selected` highlight without border) on the left and item toggles (`SelectionCheckboxStyle`, `FinderRevealButton`, `"In use"` orange badge) on the right; circular `"Clean"` footer button.
  - **Done**: Centered checkmark emblem showing freed space (and any skipped item count) with a circular `"Done"` button returning to results.

### Shared Row Controls (`FinderRevealButton` in `MainSplitView.swift`)

- **Finder Reveal Button**: `26 × 24 pt` `folder` icon button (`11 pt medium`) using `FinderRevealButtonStyle` (`.white.opacity(0.08)` resting, `0.14` hover, `0.22` pressed, `1 pt` `AppPalette.border` stroke, `cornerRadius: 6`) instead of macOS `.bordered` so its appearance stays consistent across focused and unfocused windows. Used on trailing item rows in System Junk, Orphaned Files, and Dev Environments.
- **Toggle Pill Button**: Boolean toggle buttons in toolbars and detail filter bars (such as `"Prune All"` in `HomebrewView.swift` and `"Show in use"` in `SystemJunkView.swift`) must use a `Button` with `Label("<Title>", systemImage: isOn ? "checkmark.circle.fill" : "circle")`, `.buttonStyle(HeaderPillStyle(fill: isOn ? 0.26 : 0.08))`, and `.accessibilityAddTraits(isOn ? [.isSelected] : [])` instead of native macOS `.switch` toggles.

### Dialogs, Alerts & Dev Status (`RemovalViews.swift`, `SystemJunkView.swift`, `MacZestKitApp.swift`)

- **Removal Sheets (`RemovalDialog`)**: `485 pt` wide, `24 pt` padding, `48 × 48` `RoundedRectangle(cornerRadius: 13)` icon badge, scrollable detail well (`RemovalDialogDetails`, `maxHeight: 180`, `12 pt` padding, `AppPalette.surface`, `cornerRadius: 12`), and capsule action buttons (`RemovalDialogButtonStyle`, `minHeight: 32`, `18 pt` horizontal padding).
  - `SelectionRemovalConfirmation`: `"Move N app(s) to Trash?"` or `"Move N related file(s) to Trash?"` with `Cancel` and destructive `Uninstall <Size>` / `Move to Trash`.
  - `ProfileRemovalConfirmation`: `"Move profile files to Trash?"` with `Cancel` and destructive `Move to Trash`.
  - `JunkCleanConfirmationSheet`: `"Delete N item(s) permanently?"` in `SectionTheme.systemJunk` with Trash permanent-deletion warning when Trash items are included, `Cancel`, and `Clean <Size>`.
  - `RemovalResultView`: `"Moved to Trash"` (checkmark/trash on `.blue`) or `"Removal Results"` (exclamation mark on `.orange` with selectable failure lines) and `Done`.
- **Full Disk Access Alert**: Native macOS `.alert` on first launch (and reachable anytime via **Full Disk Access…** in the app menu).
- **Dev Hot Reload Overlay (`#if MACZESTKIT_DEV`)**: Bottom-trailing `.caption` `Capsule` with `.regularMaterial` background, `10 × 5 pt` padding, `12 pt` outer margin, non-interactive (`.allowsHitTesting(false)`).

---

## 6. Interaction, Keyboard & Accessibility

- **Keyboard Shortcuts**:
  - `⌘R`: Refresh application inventory (disabled while scanning or removing).
  - `←` / `→` on Sort controls: Switches between `Name` and `Size` and updates focus.
  - `Esc` / `Return`: Bound to `.cancelAction` and `.defaultAction` in removal sheets.
- **Accessibility**:
  - Decorative icons and background tracks are marked `.accessibilityHidden(true)`.
  - `SelectionCheckboxStyle` exposes native macOS checkbox semantics via `.accessibilityRepresentation { Toggle(configuration).toggleStyle(.checkbox) }`.
  - App-level checkboxes report `"Unselected"`, `"Related files selected"`, or `"App selected"` with action hints; sort pills and focused app rows expose `.isSelected`.
  - `ApplicationProgressView` pauses arc rotation at `-90°` when `accessibilityReduceMotion` is enabled.
- **Busy & Safety Locking**:
  - Both the list and details pane are `.disabled(state.isBusy)` during scans and removals.
  - Files with `readStatus != .complete` cannot be toggled; running browsers disable individual profile trash buttons.

---

## 7. View File Map

| File | Responsibility |
| :--- | :--- |
| [MacZestKitApp.swift](src/app/MacZestKitApp.swift) | Window sizing (`1150 × 736`), dark color scheme, hidden title bar, Full Disk Access prompt, Dev status pill |
| [MainSplitView.swift](src/views/main/MainSplitView.swift) | `AppPalette`, `SectionTheme` per-menu palettes, `220 pt` sidebar, animated gradient background, `FinderRevealButton` |
| [SidebarStorageFooter.swift](src/views/main/SidebarStorageFooter.swift) | Live startup disk usage bar and Trash card with two-step empty action |
| [SystemJunkView.swift](src/views/junk/SystemJunkView.swift) | System Junk intro, results master-detail, item rows, done screen, and `JunkCleanConfirmationSheet` |
| [DevEnvironmentsView.swift](src/views/devenvs/DevEnvironmentsView.swift) | Dev Environments scanner, Sort (`Name` / `Size`), Workspace Storage Cleaner, Pip inspector, and Trash sheets |
| [UninstallerView.swift](src/views/uninstaller/UninstallerView.swift) | Header controls, search/sort, app list rows, `UninstallButtonStyle`, `HeaderPillStyle`, `ApplicationIcon` |
| [ApplicationDetails.swift](src/views/uninstaller/ApplicationDetails.swift) | App metadata grid, Finder reveal, Chrome profile cards, sorted related-file toggles |
| [SelectionCheckbox.swift](src/views/uninstaller/SelectionCheckbox.swift) | Tri-state checkbox (`unchecked`/`mixed`/`checked`) and accessible `ToggleStyle` |
| [ApplicationProgressView.swift](src/views/uninstaller/ApplicationProgressView.swift) | Animated circular progress indicator for scan, clean, and Trash operations |
| [RemovalViews.swift](src/views/uninstaller/RemovalViews.swift) | `RemovalDialog`, `SelectionRemovalConfirmation`, `ProfileRemovalConfirmation`, `RemovalResultView`, capsule button styles |
