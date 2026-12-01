import AppKit
import SwiftUI
import UniformTypeIdentifiers

private typealias LocalState<Value> = SwiftUI.State<Value>

struct DevEnvironmentsView: View {
    @ObservedObject var state: AppState
    @LocalState private var search = ""
    @LocalState private var sort: Sort = .name
    @FocusState private var focusedSort: Sort?
    @LocalState private var pipSort: PipSort = .name
    private let theme = SectionTheme.devEnvironments

    private enum Sort: String, CaseIterable {
        case name = "Name"
        case size = "Size"
    }

    private enum PipSort: String, CaseIterable {
        case name = "Name"
        case size = "Size"
    }

    private var sortedGroups: [DevEnvironmentGroup] {
        state.devEnvironmentGroups
            .map { group in
                let sortedItems = group.items.sorted { first, second in
                    if sort == .size, first.size != second.size {
                        return first.size > second.size
                    }
                    let order = first.url.displayPath.localizedStandardCompare(second.url.displayPath)
                    return order == .orderedSame ? first.url.path < second.url.path : order == .orderedAscending
                }
                return DevEnvironmentGroup(id: group.id, items: sortedItems)
            }
            .sorted { first, second in
                if sort == .size, first.totalSize != second.totalSize {
                    return first.totalSize > second.totalSize
                }
                return first.id.title.localizedStandardCompare(second.id.title) == .orderedAscending
            }
    }

    private var visibleGroups: [DevEnvironmentGroup] {
        let baseGroups: [DevEnvironmentGroup]
        switch state.focusedDevEnvironment {
        case .all:
            baseGroups = sortedGroups
        case .environment(let envID):
            baseGroups = sortedGroups.filter { $0.id == envID }
        }

        let trimmed = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return baseGroups }

        return baseGroups.compactMap { group in
            let matchesGroup = group.id.title.localizedStandardContains(trimmed)
            let filteredItems = matchesGroup
                ? group.items
                : group.items.filter { $0.url.displayPath.localizedStandardContains(trimmed) }
            guard !filteredItems.isEmpty else { return nil }
            return DevEnvironmentGroup(id: group.id, items: filteredItems)
        }
    }

    private var additionalToolIDs: [DevEnvironmentID] {
        let present = Set(state.devEnvironmentGroups.map(\.id))
        return [.cursor, .pip, .vsCode].filter { !present.contains($0) }
    }

    private var sortedPipPackages: [PipPackageInfo] {
        let trimmed = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = trimmed.isEmpty
            ? state.pipPackages
            : state.pipPackages.filter { $0.name.localizedStandardContains(trimmed) }
        return filtered.sorted { first, second in
            if pipSort == .size {
                let s1 = first.sizeBytes ?? -1
                let s2 = second.sizeBytes ?? -1
                if s1 != s2 { return s1 > s2 }
            }
            return first.name.localizedStandardCompare(second.name) == .orderedAscending
        }
    }

    var body: some View {
        Group {
            if state.isCleaningDevEnvironments {
                ApplicationProgressView(
                    symbol: "trash",
                    title: "Moving to Trash…",
                    message: "Moving selected development environment items to Trash.",
                    theme: theme
                )
            } else if state.isUninstallingPipPackages {
                ApplicationProgressView(
                    symbol: "puzzlepiece.extension",
                    title: "Uninstalling Pip Packages…",
                    message: "Running pip uninstall for the selected Python packages.",
                    theme: theme
                )
            } else if state.isScanningDevEnvironments || !state.hasScannedDevEnvironments {
                ApplicationProgressView(
                    symbol: "terminal",
                    title: "Scanning Dev Environments…",
                    message: "Checking SDKs, package caches, build artifacts, and IDE storage.",
                    theme: theme
                )
            } else {
                switch state.devEnvironmentStage {
                case .results:
                    resultsView
                case .done(let report):
                    doneView(report)
                }
            }
        }
        .padding(.horizontal, 26)
        .padding(.top, 33)
        .padding(.bottom, 22)
        .sheet(item: $state.devEnvironmentRemovalConfirmation) { plan in
            DevEnvRemovalConfirmationSheet(plan: plan) {
                state.devEnvironmentRemovalConfirmation = nil
            } confirm: { updatedMode in
                let adjusted = DevEnvironmentRemovalPlan(items: plan.items, mode: updatedMode)
                state.devEnvironmentRemovalConfirmation = adjusted
                Task { await state.confirmRemoveDevEnvironments(adjusted) }
            }
        }
        .sheet(item: $state.workspaceRemovalConfirmation) { plan in
            WorkspaceRemovalConfirmationSheet(plan: plan) {
                state.workspaceRemovalConfirmation = nil
            } confirm: {
                Task { await state.confirmRemoveWorkspaces(plan) }
            }
        }
        .sheet(item: $state.pipUninstallConfirmation) { plan in
            PipUninstallConfirmationSheet(plan: plan) {
                state.pipUninstallConfirmation = nil
            } confirm: {
                Task { await state.confirmUninstallPipPackages(plan) }
            }
        }
    }

    // MARK: - Results Workspace

    private var resultsView: some View {
        VStack(spacing: 20) {
            header
            HStack(alignment: .top, spacing: 16) {
                environmentSidebar
                    .frame(minWidth: 245, maxWidth: 300, maxHeight: .infinity)
                detailsPanel
                    .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
                    .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 16))
                    .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(AppPalette.border) }
            }
            .disabled(state.isDevEnvBusy)
            footer
        }
    }

    private var header: some View {
        HStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "terminal")
                    .font(.system(size: 19, weight: .medium))
                    .frame(width: 44, height: 44)
                    .background(
                        LinearGradient(colors: [theme.accent, theme.accentDeep], startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: 12)
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text("Dev Environments")
                        .font(.system(size: 25, weight: .semibold))
                    let envCount = state.devEnvironmentGroups.count
                    let pathCount = state.devEnvTotalPathCount
                    Text("\(formattedSize(state.devEnvTotalSize)) · \(envCount) \(envCount == 1 ? "environment" : "environments") · \(pathCount) \(pathCount == 1 ? "path" : "paths") found")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(theme.secondary)
                        .lineLimit(1)
                }
            }
            .layoutPriority(1)

            Spacer(minLength: 12)

            HStack(spacing: 8) {
                searchField
                    .padding(.trailing, 4)
                sortControls
                    .padding(.trailing, 4)
                Button {
                    Task { await state.scanDevEnvironments() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .buttonStyle(HeaderPillStyle(fill: 0.15))
                .fixedSize()
                .keyboardShortcut("r", modifiers: .command)
                .disabled(state.isDevEnvBusy)
                .opacity(state.isDevEnvBusy ? 0.72 : 1)
            }
            .font(.system(size: 13, weight: .medium))
        }
    }

    private var sortControls: some View {
        HStack(spacing: 6) {
            Text("Sort")
                .foregroundStyle(theme.secondary)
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

    private var searchField: some View {
        let prompt = Text("Filter paths or tools").foregroundStyle(theme.secondary.opacity(0.55))
        return HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.secondary.opacity(0.7))
                .accessibilityHidden(true)

            TextField("", text: $search, prompt: prompt)
                .textFieldStyle(.plain)
                .font(.system(size: 13))

            if !search.isEmpty {
                Button {
                    search = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.secondary.opacity(0.7))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear filter")
            }
        }
        .padding(.horizontal, 10)
        .frame(width: 190, height: 30)
        .background(AppPalette.control, in: RoundedRectangle(cornerRadius: 7))
    }

    // MARK: - Left Environment List

    private var environmentSidebar: some View {
        ScrollView {
            LazyVStack(spacing: 6) {
                allEnvironmentsRow

                ForEach(sortedGroups) { group in
                    environmentRow(group)
                }

                if !additionalToolIDs.isEmpty {
                    Text("TOOLS")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(theme.secondary.opacity(0.7))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.top, 8)
                        .padding(.bottom, 2)

                    ForEach(additionalToolIDs) { envID in
                        additionalToolRow(envID)
                    }
                }
            }
        }
        .scrollIndicators(.never)
        .accessibilityLabel("Development Environments")
    }

    private var allEnvironmentsRow: some View {
        let isFocused = state.focusedDevEnvironment == .all
        return HStack(spacing: 10) {
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(
                    LinearGradient(colors: [theme.accent, theme.accentDeep], startPoint: .top, endPoint: .bottom),
                    in: RoundedRectangle(cornerRadius: 8)
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("All Environments")
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Text("\(state.devEnvTotalPathCount) \(state.devEnvTotalPathCount == 1 ? "path" : "paths")")
                    .font(.caption)
                    .foregroundStyle(theme.secondary)
            }

            Spacer(minLength: 8)

            Text(formattedSize(state.devEnvTotalSize))
                .font(.caption.monospacedDigit())
                .foregroundStyle(theme.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isFocused ? AppPalette.selected : AppPalette.surface, in: RoundedRectangle(cornerRadius: 10))
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onTapGesture {
            state.focusedDevEnvironment = .all
        }
        .accessibilityAddTraits(isFocused ? [.isSelected] : [])
    }

    private func environmentRow(_ group: DevEnvironmentGroup) -> some View {
        let isFocused = state.focusedDevEnvironment == .environment(group.id)
        let checkboxState: SelectionCheckbox.State
        switch group.selectionState {
        case .none: checkboxState = .unchecked
        case .mixed: checkboxState = .mixed
        case .all: checkboxState = .checked
        }

        return HStack(spacing: 10) {
            Button {
                state.toggleDevEnvGroup(group.id)
            } label: {
                SelectionCheckbox(state: checkboxState)
                    .frame(width: 24, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(group.id.title) selection")

            Image(systemName: group.id.symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(theme.accentDeep.opacity(0.65), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(group.id.title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Text("\(group.items.count) \(group.items.count == 1 ? "path" : "paths")")
                    .font(.caption)
                    .foregroundStyle(theme.secondary)
            }

            Spacer(minLength: 8)

            Text(formattedSize(group.totalSize))
                .font(.caption.monospacedDigit())
                .foregroundStyle(theme.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isFocused ? AppPalette.selected : AppPalette.surface, in: RoundedRectangle(cornerRadius: 10))
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onTapGesture {
            state.focusedDevEnvironment = .environment(group.id)
        }
        .accessibilityAddTraits(isFocused ? [.isSelected] : [])
    }

    private func additionalToolRow(_ envID: DevEnvironmentID) -> some View {
        let isFocused = state.focusedDevEnvironment == .environment(envID)
        return HStack(spacing: 10) {
            Image(systemName: envID.symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 30, height: 30)
                .background(theme.accentDeep.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(envID.title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Text(envID.supportsWorkspaceCleaner ? "Workspace cleaner" : "Pip inspector")
                    .font(.caption)
                    .foregroundStyle(theme.secondary)
            }

            Spacer(minLength: 8)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isFocused ? AppPalette.selected : AppPalette.surface, in: RoundedRectangle(cornerRadius: 10))
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onTapGesture {
            state.focusedDevEnvironment = .environment(envID)
        }
        .accessibilityAddTraits(isFocused ? [.isSelected] : [])
    }

    // MARK: - Right Details Panel

    private var detailsPanel: some View {
        let focusedTitle: String
        let focusedEnvID: DevEnvironmentID?
        switch state.focusedDevEnvironment {
        case .all:
            focusedTitle = "All Environments"
            focusedEnvID = nil
        case .environment(let envID):
            focusedTitle = envID.title
            focusedEnvID = envID
        }

        let visibleItemCount = visibleGroups.reduce(0) { $0 + $1.items.count }
        let visibleSize = visibleGroups.reduce(0) { $0 + $1.totalSize }

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: focusedEnvID?.symbol ?? "terminal")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(
                        LinearGradient(colors: [theme.accent, theme.accentDeep], startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: 10)
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(focusedTitle)
                        .font(.title3.weight(.semibold))
                    Text("\(visibleItemCount) \(visibleItemCount == 1 ? "path" : "paths") · \(formattedSize(visibleSize))")
                        .font(.caption)
                        .foregroundStyle(theme.secondary)
                        .monospacedDigit()
                }

                Spacer()

                if visibleItemCount > 0 {
                    HStack(spacing: 6) {
                        Button("Select All") {
                            state.setAllDevEnvSelection(in: focusedEnvID, selected: true)
                        }
                        .buttonStyle(HeaderPillStyle(fill: 0.12))

                        Button("Clear") {
                            state.setAllDevEnvSelection(in: focusedEnvID, selected: false)
                        }
                        .buttonStyle(HeaderPillStyle(fill: 0.08))
                    }
                    .font(.caption.weight(.medium))
                }
            }

            Divider()
                .overlay(AppPalette.border)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if let focusedEnvID, focusedEnvID.supportsWorkspaceCleaner {
                        workspaceCleanerCard(for: focusedEnvID)
                    } else if focusedEnvID == .pip {
                        pipCleanerCard
                    }

                    if visibleGroups.isEmpty {
                        if focusedEnvID == nil || (!focusedEnvID!.supportsWorkspaceCleaner && focusedEnvID != .pip) {
                            ContentUnavailableView(
                                search.isEmpty ? "No Development Caches Found" : "No Matching Paths",
                                systemImage: search.isEmpty ? "terminal" : "magnifyingglass",
                                description: Text(
                                    search.isEmpty
                                        ? "No caches, SDK leftovers, or tool directories were detected for this selection."
                                        : "No paths match \"\(search)\"."
                                )
                            )
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 36)
                        }
                    } else {
                        ForEach(visibleGroups) { group in
                            if state.focusedDevEnvironment == .all {
                                HStack {
                                    Label(group.id.title, systemImage: group.id.symbol)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(theme.accent)
                                    Spacer()
                                    Text(formattedSize(group.totalSize))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(theme.secondary)
                                }
                                .padding(.top, 4)
                            }

                            ForEach(group.items) { item in
                                pathItemRow(item)
                            }
                        }
                    }
                }
            }
            .scrollIndicators(.never)
        }
        .padding(16)
    }

    private func pathItemRow(_ item: DevEnvironmentPathItem) -> some View {
        HStack(spacing: 10) {
            Toggle(
                isOn: Binding(
                    get: { item.isSelected },
                    set: { _ in state.toggleDevEnvItem(item.url) }
                )
            ) {
                EmptyView()
            }
            .toggleStyle(SelectionCheckboxStyle())
            .labelsHidden()

            Image(systemName: item.isDirectory ? "folder" : "doc")
                .font(.system(size: 13))
                .foregroundStyle(theme.accent)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.url.lastPathComponent)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Text(item.url.displayPath)
                    .font(.caption)
                    .foregroundStyle(theme.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 8)

            Text(formattedSize(item.size))
                .font(.caption.monospacedDigit())
                .foregroundStyle(theme.secondary)

            FinderRevealButton(url: item.url)
        }
        .padding(10)
        .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(AppPalette.border) }
        .contextMenu {
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            }
        }
    }

    // MARK: - Workspace Storage Cleaner Card

    private func workspaceCleanerCard(for envID: DevEnvironmentID) -> some View {
        let workspaces = state.orphanedWorkspaces[envID] ?? []
        let hasScanned = state.scannedWorkspaceIDEs.contains(envID)
        let totalWorkspaceSize = workspaces.reduce(0) { $0 + $1.size }

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "macwindow")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(theme.accentDeep.opacity(0.65), in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Workspace Storage Cleaner")
                        .font(.headline)
                    Text("Find \(envID.title) workspace storage whose local project folder no longer exists")
                        .font(.caption)
                        .foregroundStyle(theme.secondary)
                }

                Spacer()

                Button {
                    Task { await state.scanOrphanedWorkspaces(for: envID) }
                } label: {
                    if state.isScanningWorkspaces {
                        Text("Scanning…")
                    } else {
                        Label("Scan Workspaces", systemImage: "magnifyingglass")
                    }
                }
                .buttonStyle(HeaderPillStyle(fill: 0.16))
                .font(.caption.weight(.medium))
                .disabled(state.isScanningWorkspaces)
            }

            if hasScanned {
                if workspaces.isEmpty {
                    Text("No orphaned workspace storage found.")
                        .font(.caption)
                        .foregroundStyle(theme.secondary)
                } else {
                    HStack {
                        Text("\(workspaces.count) orphaned \(workspaces.count == 1 ? "workspace" : "workspaces") · \(formattedSize(totalWorkspaceSize))")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                            .monospacedDigit()
                        Spacer()
                        Button("Trash All") {
                            state.requestRemoveWorkspaces(ide: envID, workspaces: workspaces)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    VStack(spacing: 6) {
                        ForEach(workspaces) { workspace in
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(workspace.storageName)
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                    Text(workspace.missingProjectPath)
                                        .font(.caption2)
                                        .foregroundStyle(theme.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Spacer()
                                Text(formattedSize(workspace.size))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(theme.secondary)
                                Button("Trash") {
                                    state.requestRemoveWorkspaces(ide: envID, workspaces: [workspace])
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                            .padding(8)
                            .background(AppPalette.control, in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(AppPalette.border) }
    }

    // MARK: - Pip Package Cleaner Card

    private var pipCleanerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "puzzlepiece.extension")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(theme.accentDeep.opacity(0.65), in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Pip Packages")
                        .font(.headline)
                    HStack(spacing: 6) {
                        Text("Python:")
                            .foregroundStyle(theme.secondary)
                        Text(state.pipPythonPath.isEmpty ? "/usr/bin/python3" : state.pipPythonPath)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button("Change…") {
                            choosePythonExecutable()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                    .font(.caption)
                }

                Spacer()

                Button {
                    Task { await state.scanPipPackages(measureSizes: true) }
                } label: {
                    if state.isScanningPipPackages {
                        Text("Scanning…")
                    } else {
                        Label("Scan Packages", systemImage: "arrow.clockwise")
                    }
                }
                .buttonStyle(HeaderPillStyle(fill: 0.16))
                .font(.caption.weight(.medium))
                .disabled(state.isScanningPipPackages)
            }

            if let errorMessage = state.pipErrorMessage {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if state.hasScannedPipPackages && state.pipPackages.isEmpty && state.pipErrorMessage == nil {
                Text("No pip packages found for this Python interpreter.")
                    .font(.caption)
                    .foregroundStyle(theme.secondary)
            } else if !state.pipPackages.isEmpty {
                HStack(spacing: 8) {
                    Text("\(sortedPipPackages.count) \(sortedPipPackages.count == 1 ? "package" : "packages")")
                        .font(.caption)
                        .foregroundStyle(theme.secondary)
                        .monospacedDigit()

                    Spacer()

                    HStack(spacing: 4) {
                        ForEach(PipSort.allCases, id: \.self) { option in
                            Button(option.rawValue) {
                                pipSort = option
                                if option == .size {
                                    Task { await state.loadPipPackageSizes() }
                                }
                            }
                            .buttonStyle(HeaderPillStyle(fill: pipSort == option ? 0.24 : 0.08))
                            .font(.caption2.weight(.medium))
                        }
                    }

                    if !state.selectedPipPackages.isEmpty {
                        Button("Uninstall (\(state.selectedPipPackages.count))") {
                            state.requestUninstallPipPackages(state.selectedPipPackages)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }

                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(sortedPipPackages) { package in
                            HStack(spacing: 8) {
                                Toggle(
                                    isOn: Binding(
                                        get: { package.isSelected },
                                        set: { _ in state.togglePipPackage(package.id) }
                                    )
                                ) {
                                    EmptyView()
                                }
                                .toggleStyle(SelectionCheckboxStyle())
                                .labelsHidden()

                                Text(package.name)
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)

                                Text(package.version)
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(theme.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(AppPalette.control, in: Capsule())

                                Spacer()

                                if let bytes = package.sizeBytes {
                                    Text(formattedSize(bytes))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(theme.secondary)
                                } else {
                                    Text("…")
                                        .font(.caption)
                                        .foregroundStyle(theme.secondary.opacity(0.6))
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(AppPalette.control, in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }
                .scrollIndicators(.never)
                .frame(maxHeight: 240)
            }
        }
        .padding(12)
        .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(AppPalette.border) }
        .onAppear {
            state.initializePipPythonIfNeeded()
        }
    }

    private func choosePythonExecutable() {
        let panel = NSOpenPanel()
        panel.title = "Select Python 3 Executable"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.unixExecutable, .executable]
        if panel.runModal() == .OK, let url = panel.url {
            state.setPipPythonPath(url.path)
        }
    }

    // MARK: - Footer & Done

    private var footer: some View {
        let count = state.devEnvSelectedCount
        let summary: String
        if count == 0 {
            summary = "Select folders or caches to move to Trash"
        } else {
            let word = count == 1 ? "path" : "paths"
            summary = "\(count) \(word) · \(formattedSize(state.devEnvSelectedSize)) to Trash"
        }

        return VStack(spacing: 8) {
            Button("Move to Trash") {
                state.requestRemoveDevEnvironments()
            }
            .buttonStyle(UninstallButtonStyle(theme: theme))
            .disabled(count == 0 || state.isDevEnvBusy)

            Text(summary)
                .font(.caption)
                .foregroundStyle(theme.secondary)
                .monospacedDigit()
        }
    }

    private func doneView(_ report: DevEnvironmentRemovalReport) -> some View {
        let subtitle: String
        if report.failedCount > 0 {
            let noun = report.failedCount == 1 ? "1 item" : "\(report.failedCount) items"
            subtitle = "\(noun) could not be moved to Trash."
        } else {
            subtitle = "You can restore moved items from Trash anytime."
        }

        return VStack(spacing: 20) {
            Spacer()
            heroEmblem(symbol: report.failedCount > 0 ? "exclamationmark" : "checkmark")
            VStack(spacing: 8) {
                Text("\(formattedSize(report.freedBytes)) moved to Trash")
                    .font(.system(size: 30, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 14))
                    .foregroundStyle(theme.secondary)
                    .multilineTextAlignment(.center)
            }

            if !report.failures.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(report.failures.indices, id: \.self) { index in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Image(systemName: "exclamationmark.circle")
                                    .foregroundStyle(.orange)
                                    .accessibilityHidden(true)
                                Text(report.failures[index])
                                    .font(.caption)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(12)
                }
                .scrollIndicators(.never)
                .frame(maxWidth: 560, maxHeight: 160)
                .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(AppPalette.border) }
            }

            Button("Done") {
                state.dismissDevEnvDone()
            }
            .buttonStyle(UninstallButtonStyle(theme: theme))
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func heroEmblem(symbol: String) -> some View {
        ZStack {
            RadialGradient(
                colors: [theme.accent.opacity(0.32), .clear],
                center: .center,
                startRadius: 30,
                endRadius: 112
            )

            Circle()
                .strokeBorder(.white.opacity(0.20), lineWidth: 2)
                .frame(width: 162, height: 162)

            Image(systemName: symbol)
                .font(.system(size: 56, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 134, height: 134)
                .background {
                    Circle().fill(
                        LinearGradient(colors: [theme.accent, theme.accentDeep], startPoint: .top, endPoint: .bottom)
                    )
                }
                .overlay { Circle().strokeBorder(.white.opacity(0.28)) }
        }
        .frame(width: 224, height: 224)
        .accessibilityHidden(true)
    }
}

// MARK: - Confirmation Sheets

private struct DevEnvRemovalConfirmationSheet: View {
    let plan: DevEnvironmentRemovalPlan
    let cancel: () -> Void
    let confirm: (DevEnvironmentRemovalMode) -> Void

    @LocalState private var mode: DevEnvironmentRemovalMode
    private let theme = SectionTheme.devEnvironments

    init(
        plan: DevEnvironmentRemovalPlan,
        cancel: @escaping () -> Void,
        confirm: @escaping (DevEnvironmentRemovalMode) -> Void
    ) {
        self.plan = plan
        self.cancel = cancel
        self.confirm = confirm
        _mode = LocalState(initialValue: plan.mode)
    }

    var body: some View {
        let noun = plan.itemCount == 1 ? "item" : "items"
        let hasDirectories = plan.items.contains(where: \.isDirectory)

        RemovalDialog(
            title: mode == .emptyContentsToTrash
                ? "Empty \(plan.itemCount) \(noun) to Trash?"
                : "Move \(plan.itemCount) \(noun) to Trash?",
            summary: mode == .emptyContentsToTrash
                ? "Contents inside the selected folders (\(formattedSize(plan.totalSize))) will be moved to Trash, keeping the folders intact."
                : "Selected development caches and folders (\(formattedSize(plan.totalSize))) will be moved to Trash.",
            symbol: "trash",
            symbolColor: theme.accentDeep,
            theme: theme
        ) {
            VStack(alignment: .leading, spacing: 10) {
                if hasDirectories {
                    Picker("Action", selection: $mode) {
                        ForEach(DevEnvironmentRemovalMode.allCases, id: \.self) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                RemovalDialogDetails {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(plan.items) { item in
                            HStack(spacing: 8) {
                                Text(item.environmentID.title)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(theme.accent)
                                Text(item.url.displayPath)
                                    .font(.caption)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                Text(formattedSize(item.size))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(theme.secondary)
                            }
                        }
                    }
                }
            }
        } actions: {
            Button("Cancel", role: .cancel, action: cancel)
                .buttonStyle(RemovalDialogButtonStyle(prominent: false, theme: theme))
                .keyboardShortcut(.cancelAction)

            Button(mode == .emptyContentsToTrash ? "Empty to Trash" : "Move to Trash", role: .destructive) {
                confirm(mode)
            }
            .buttonStyle(RemovalDialogButtonStyle(prominent: true, theme: theme))
            .keyboardShortcut(.defaultAction)
        }
    }
}

private struct WorkspaceRemovalConfirmationSheet: View {
    let plan: OrphanedWorkspaceRemovalPlan
    let cancel: () -> Void
    let confirm: () -> Void
    private let theme = SectionTheme.devEnvironments

    var body: some View {
        let noun = plan.itemCount == 1 ? "workspace" : "workspaces"
        RemovalDialog(
            title: "Move \(plan.itemCount) orphaned \(noun) to Trash?",
            summary: "These \(plan.ideTitle) workspaceStorage folders (\(formattedSize(plan.totalSize))) reference local project paths that no longer exist.",
            symbol: "macwindow",
            symbolColor: theme.accentDeep,
            theme: theme
        ) {
            RemovalDialogDetails {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(plan.workspaces) { workspace in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(workspace.storageName)
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                                Text(workspace.missingProjectPath)
                                    .font(.caption2)
                                    .foregroundStyle(theme.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer()
                            Text(formattedSize(workspace.size))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(theme.secondary)
                        }
                    }
                }
            }
        } actions: {
            Button("Cancel", role: .cancel, action: cancel)
                .buttonStyle(RemovalDialogButtonStyle(prominent: false, theme: theme))
                .keyboardShortcut(.cancelAction)

            Button("Move to Trash", role: .destructive, action: confirm)
                .buttonStyle(RemovalDialogButtonStyle(prominent: true, theme: theme))
                .keyboardShortcut(.defaultAction)
        }
    }
}

private struct PipUninstallConfirmationSheet: View {
    let plan: PipUninstallPlan
    let cancel: () -> Void
    let confirm: () -> Void
    private let theme = SectionTheme.devEnvironments

    var body: some View {
        let noun = plan.packages.count == 1 ? "package" : "packages"
        RemovalDialog(
            title: "Uninstall \(plan.packages.count) pip \(noun)?",
            summary: "Runs `pip uninstall -y` using \(plan.pythonPath).",
            symbol: "puzzlepiece.extension",
            symbolColor: theme.accentDeep,
            theme: theme
        ) {
            RemovalDialogDetails {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(plan.packages) { package in
                        HStack {
                            Text(package.name)
                                .font(.caption.weight(.medium))
                            Text(package.version)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(theme.secondary)
                            Spacer()
                            if let bytes = package.sizeBytes {
                                Text(formattedSize(bytes))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(theme.secondary)
                            }
                        }
                    }
                }
            }
        } actions: {
            Button("Cancel", role: .cancel, action: cancel)
                .buttonStyle(RemovalDialogButtonStyle(prominent: false, theme: theme))
                .keyboardShortcut(.cancelAction)

            Button("Uninstall", role: .destructive, action: confirm)
                .buttonStyle(RemovalDialogButtonStyle(prominent: true, theme: theme))
                .keyboardShortcut(.defaultAction)
        }
    }
}
