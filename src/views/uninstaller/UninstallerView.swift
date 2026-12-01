import AppKit
import SwiftUI

// Use the State property wrapper on Command Line Tools SDKs without SwiftUI macros.
private typealias LocalState<Value> = SwiftUI.State<Value>

func formattedSize(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

struct UninstallerView: View {
    @ObservedObject var state: AppState
    @LocalState private var search = ""
    @LocalState private var sort = Sort.name
    @FocusState private var focusedSort: Sort?

    private enum Sort: String, CaseIterable {
        case name = "Name"
        case size = "Size"
    }

    private var visibleApps: [InstalledApplication] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return state.apps.filter {
            query.isEmpty || $0.name.localizedStandardContains(query) ||
                $0.bundleID.localizedStandardContains(query)
        }.sorted { first, second in
            if sort == .size {
                let firstSize = first.totalSize
                let secondSize = second.totalSize
                if firstSize != secondSize { return firstSize > secondSize }
            }
            let order = first.name.localizedStandardCompare(second.name)
            return order == .orderedSame ? first.url.path < second.url.path : order == .orderedAscending
        }
    }

    var body: some View {
        Group {
            if state.isRemoving {
                ApplicationProgressView(
                    symbol: "trash",
                    title: "Moving to Trash…",
                    message: "If an app asks you to save, finish the dialog to continue."
                )
            } else if state.isScanning || !state.hasScanned {
                ApplicationProgressView(
                    symbol: "shippingbox",
                    title: "Scanning applications…",
                    message: "Finding installed apps and measuring their related files."
                )
            } else {
                applications
            }
        }
        .padding(.horizontal, 26)
        .padding(.top, 33)
        .padding(.bottom, 22)
        .sheet(item: $state.confirmation) { plan in
            if plan.profileOnly {
                ProfileRemovalConfirmation(plan: plan) {
                    state.confirmation = nil
                } confirm: {
                    Task { await state.confirmRemoval(plan) }
                }
            } else {
                SelectionRemovalConfirmation(plan: plan) {
                    state.confirmation = nil
                } confirm: {
                    Task { await state.confirmRemoval(plan) }
                }
            }
        }
        .sheet(item: $state.report) { report in
            RemovalResultView(report: report) { state.report = nil }
        }
    }

    private var applications: some View {
        VStack(spacing: 20) {
            header
            HStack(alignment: .top, spacing: 16) {
                appList
                    .frame(minWidth: 230, maxWidth: .infinity, maxHeight: .infinity)
                details
                    .frame(minWidth: 310, maxWidth: .infinity, maxHeight: .infinity)
                    .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 16))
                    .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(AppPalette.border) }
            }
            .disabled(state.isBusy)
            footer(state.selection)
        }
    }

    private var header: some View {
        HStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "shippingbox.fill")
                    .font(.system(size: 19, weight: .medium))
                    .frame(width: 44, height: 44)
                    .background(.blue.gradient, in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text("\(state.apps.count) apps")
                        .font(.system(size: 25, weight: .semibold))
                    Text("\(formattedSize(state.estimatedSize)) including related files")
                        .font(.caption)
                        .foregroundStyle(AppPalette.secondary)
                        .lineLimit(1)
                }
            }
            .layoutPriority(1)

            Spacer(minLength: 12)
            headerControls
        }
    }

    private var headerControls: some View {
        HStack(spacing: 8) {
            searchField
                .padding(.trailing, 4)
            sortControls
                .padding(.trailing, 4)
            refreshButton
        }
        .font(.system(size: 13, weight: .medium))
    }

    private var searchField: some View {
        let prompt = Text("Search apps").foregroundStyle(AppPalette.secondary.opacity(0.55))
        return TextField("Search apps", text: $search, prompt: prompt)
            .textFieldStyle(.plain)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .frame(minWidth: 130, idealWidth: 180, maxWidth: 180)
            .background(AppPalette.control, in: RoundedRectangle(cornerRadius: 7))
    }

    private var sortControls: some View {
        HStack(spacing: 6) {
            Text("Sort")
                .foregroundStyle(AppPalette.secondary)
                .accessibilityHidden(true)

            ForEach(Sort.allCases, id: \.self) { option in
                Button {
                    sort = option
                } label: {
                    Text(option.rawValue)
                }
                .buttonStyle(HeaderPillStyle(fill: sort == option ? 0.26 : 0.08))
                .focused($focusedSort, equals: option)
                .accessibilityLabel("Sort by \(option.rawValue.lowercased())")
                .accessibilityAddTraits(sort == option ? [.isSelected] : [])
            }
        }
        .fixedSize()
        .onMoveCommand { direction in
            switch direction {
            case .left: sort = .name
            case .right: sort = .size
            default: return
            }
            focusedSort = sort
        }
    }

    private var refreshButton: some View {
        Button {
            Task { await state.refresh() }
        } label: {
            Label("Refresh", systemImage: "arrow.clockwise")
        }
        .buttonStyle(HeaderPillStyle(fill: 0.15))
        .fixedSize()
        .keyboardShortcut("r", modifiers: .command)
        .disabled(state.isBusy)
        .opacity(state.isBusy ? 0.72 : 1)
    }

    private var appList: some View {
        Group {
            if visibleApps.isEmpty {
                ContentUnavailableView(
                    state.apps.isEmpty ? "No Applications Found" : "No Matches",
                    systemImage: state.apps.isEmpty ? "shippingbox" : "magnifyingglass",
                    description: Text(state.apps.isEmpty
                        ? "Looks in /Applications and ~/Applications for eligible apps."
                        : "Try a different name or bundle ID.")
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(visibleApps) { app in
                            appRow(app)
                        }
                    }
                }
                .scrollIndicators(.never)
                .accessibilityLabel("Applications")
            }
        }
    }

    private func appRow(_ app: InstalledApplication) -> some View {
        HStack(spacing: 10) {
            selectionControl(for: app)

            Button {
                state.focusedAppID = app.id
            } label: {
                HStack(spacing: 10) {
                    ApplicationIcon(url: app.url, size: 32)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(app.name).fontWeight(.medium).lineLimit(1)
                        if !app.version.isEmpty {
                            Text(app.version)
                                .font(.caption)
                                .foregroundStyle(AppPalette.secondary)
                        }
                    }
                    Spacer(minLength: 4)
                    Text((app.hasIncompleteRelatedSizes ? "≥ " : "") + formattedSize(app.totalSize))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(AppPalette.secondary)
                        .help(app.hasIncompleteRelatedSizes
                              ? "Measured size. Some related files could not be scanned."
                              : "App and all related files found")
                }
                .frame(minHeight: 52)
                .padding(.trailing, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(state.focusedAppID == app.id ? [.isSelected] : [])
        }
        .background(
            state.focusedAppID == app.id ? AppPalette.selected : AppPalette.surface,
            in: RoundedRectangle(cornerRadius: 10)
        )
    }

    private func selectionControl(for app: InstalledApplication) -> some View {
        let coverage = state.coverage(for: app)
        let checkboxState: SelectionCheckbox.State
        let value: String
        switch coverage {
        case .none:
            checkboxState = .unchecked
            value = "Unselected"
        case .filesOnly:
            checkboxState = .mixed
            value = "Related files selected"
        case .application:
            checkboxState = .checked
            value = "App selected"
        }
        let action = coverage == .application ? "Clear selection" : "Select app and related files"

        return Button {
            state.toggle(app)
        } label: {
            SelectionCheckbox(state: checkboxState)
                .frame(width: 24, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.leading, 8)
        .help(action)
        .accessibilityLabel(app.name)
        .accessibilityValue(value)
        .accessibilityHint(action)
    }

    private var details: some View {
        Group {
            if let app = state.focusedApp {
                ApplicationDetails(app: app, state: state)
            } else {
                ContentUnavailableView(
                    "Select an Application",
                    systemImage: "macwindow",
                    description: Text("Inspect its details and related files.")
                )
            }
        }
    }

    private func footer(_ selection: RemovalPlan) -> some View {
        let title = selection.appCount == 0 && selection.fileCount > 0 ? "Trash Files" : "Uninstall"

        return VStack(spacing: 9) {
            Button(title) {
                state.requestRemoval()
            }
            .buttonStyle(UninstallButtonStyle())
            .disabled(selection.items.isEmpty || state.isBusy || state.isEmptyingTrash || state.isCleaningJunk || state.isRemovingOrphans)
            Text(footerSummary(selection))
                .font(.caption)
                .foregroundStyle(AppPalette.secondary)
                .lineLimit(1)
        }
    }

    private func footerSummary(_ selection: RemovalPlan) -> String {
        if selection.items.isEmpty { return "Select apps or related files to move to Trash" }
        let files = "\(selection.fileCount) related files"
        let summary = selection.appCount > 0 ? "\(selection.appCount) apps · \(files)" : files
        return "\(summary) · \(formattedSize(selection.size)) to Trash"
    }
}

struct UninstallButtonStyle: ButtonStyle {
    var theme: SectionTheme = .applications
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let colors: [Color] = isEnabled
            ? [theme.accent, theme.accentDeep]
            : [.white.opacity(0.18), .white.opacity(0.10)]

        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .multilineTextAlignment(.center)
            .foregroundStyle(.white.opacity(isEnabled ? 1 : 0.52))
            .padding(.horizontal, 6)
            .frame(width: 94, height: 94)
            .background {
                Circle().fill(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
            }
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .frame(width: 104, height: 104)
            .overlay {
                Circle().strokeBorder(.white.opacity(isEnabled ? 0.32 : 0.13), lineWidth: 2)
                    .allowsHitTesting(false)
            }
            .contentShape(Circle())
    }
}

private struct HeaderPillLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: 5) {
            configuration.icon
            configuration.title
        }
        .lineLimit(1)
    }
}

struct HeaderPillStyle: ButtonStyle {
    let fill: Double

    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: 0) {
            configuration.label
        }
        .labelStyle(HeaderPillLabelStyle())
        .lineLimit(1)
        .padding(.horizontal, 11)
        .frame(height: 26, alignment: .center)
        .background(.white.opacity(fill + (configuration.isPressed ? 0.14 : 0)), in: Capsule())
        .contentShape(Capsule())
    }
}

struct ApplicationIcon: View {
    let url: URL
    let size: CGFloat
    @LocalState private var icon: NSImage?

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon).resizable().scaledToFit()
            } else {
                Image(systemName: "app.dashed").font(.system(size: size * 0.7))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .task(id: url) { icon = NSWorkspace.shared.icon(forFile: url.path) }
    }
}
