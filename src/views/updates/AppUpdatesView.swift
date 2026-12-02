import AppKit
import SwiftUI

private typealias LocalState<Value> = SwiftUI.State<Value>

struct AppUpdatesView: View {
    @ObservedObject var state: AppState
    @LocalState private var search = ""
    @LocalState private var filter: Filter = .all
    private let theme = SectionTheme.appUpdates

    private enum Filter: String, CaseIterable, Identifiable {
        case all = "All"
        case updates = "Updates"
        case upToDate = "Up to Date"
        case unableToCheck = "Unable to Check"

        var id: Self { self }
    }

    private var summary: AppUpdateSummary {
        state.appUpdateSummary ?? AppUpdateSummary(checkedAt: Date(), results: [])
    }

    private var filteredUpdates: [AppUpdateResult] {
        filterResults(summary.updatesAvailable)
    }

    private var filteredUpToDate: [AppUpdateResult] {
        filterResults(summary.upToDate)
    }

    private var filteredUnableToCheck: [AppUpdateResult] {
        filterResults(summary.unableToCheck)
    }

    private var hasVisibleRows: Bool {
        switch filter {
        case .all:
            return !filteredUpdates.isEmpty || !filteredUpToDate.isEmpty || !filteredUnableToCheck.isEmpty
        case .updates:
            return !filteredUpdates.isEmpty
        case .upToDate:
            return !filteredUpToDate.isEmpty
        case .unableToCheck:
            return !filteredUnableToCheck.isEmpty
        }
    }

    private func filterResults(_ items: [AppUpdateResult]) -> [AppUpdateResult] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return items }
        return items.filter {
            $0.appName.localizedStandardContains(query) ||
                $0.bundleID.localizedStandardContains(query) ||
                ($0.githubRepo?.slug.localizedStandardContains(query) ?? false)
        }
    }

    var body: some View {
        Group {
            if state.isScanning || state.isCheckingAppUpdates || !state.hasCheckedAppUpdates {
                ApplicationProgressView(
                    symbol: "arrow.down.app",
                    title: state.isScanning ? "Scanning applications…" : "Checking for updates…",
                    message: state.isScanning
                        ? "Finding installed apps in Applications folders."
                        : "Checking App Store, Sparkle feeds, Homebrew Cask, and GitHub Releases.",
                    theme: theme
                )
            } else {
                content
            }
        }
        .padding(.horizontal, 26)
        .padding(.top, 33)
        .padding(.bottom, 22)
        .sheet(item: $state.appHomebrewUpdateConfirmation) { plan in
            AppHomebrewUpdateConfirmationSheet(plan: plan, theme: theme) {
                state.appHomebrewUpdateConfirmation = nil
            } confirm: {
                Task { await state.confirmHomebrewUpdate(plan) }
            }
        }
        .sheet(item: $state.appGitHubLinkTarget) { target in
            AppGitHubRepoLinkSheet(target: target, theme: theme) {
                state.appGitHubLinkTarget = nil
            } remove: {
                Task { await state.saveGitHubLink(nil, for: target) }
            } save: { repo in
                Task { await state.saveGitHubLink(repo, for: target) }
            }
        }
        .alert(
            "Unable to Update",
            isPresented: Binding(
                get: { state.appUpdateActionError != nil },
                set: { if !$0 { state.appUpdateActionError = nil } }
            )
        ) {
            Button("OK", role: .cancel) {
                state.appUpdateActionError = nil
            }
        } message: {
            Text(state.appUpdateActionError ?? "")
        }
    }

    private var content: some View {
        VStack(spacing: 18) {
            header
            controlsBar
            resultsArea
        }
    }

    private var header: some View {
        HStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "arrow.down.app.fill")
                    .font(.system(size: 19, weight: .medium))
                    .frame(width: 44, height: 44)
                    .background(
                        LinearGradient(
                            colors: [theme.accent, theme.accentDeep],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        in: RoundedRectangle(cornerRadius: 12)
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text("App Updates")
                        .font(.system(size: 25, weight: .semibold))
                    Text("\(summary.updatesAvailable.count) updates available · \(summary.upToDate.count) up to date · \(summary.unableToCheck.count) unable to check")
                        .font(.caption)
                        .foregroundStyle(theme.secondary)
                        .lineLimit(1)
                }
            }
            .layoutPriority(1)

            Spacer(minLength: 12)

            Button {
                Task { await state.checkAppUpdates(forceRescanApps: true) }
            } label: {
                Label("Check Again", systemImage: "arrow.clockwise")
            }
            .buttonStyle(HeaderPillStyle(fill: 0.16))
            .font(.system(size: 13, weight: .medium))
            .fixedSize()
            .keyboardShortcut("r", modifiers: .command)
            .disabled(state.isBusy || state.isCheckingAppUpdates)
            .opacity(state.isBusy || state.isCheckingAppUpdates ? 0.65 : 1)
        }
    }

    private var controlsBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                ForEach(Filter.allCases) { option in
                    Button {
                        filter = option
                    } label: {
                        Text(filterLabel(for: option))
                    }
                    .buttonStyle(HeaderPillStyle(fill: filter == option ? 0.26 : 0.08))
                    .accessibilityAddTraits(filter == option ? [.isSelected] : [])
                }
            }
            .fixedSize()

            Spacer(minLength: 12)

            let prompt = Text("Search apps").foregroundStyle(theme.secondary.opacity(0.55))
            TextField("Search apps", text: $search, prompt: prompt)
                .textFieldStyle(.plain)
                .padding(.horizontal, 10)
                .frame(height: 30)
                .frame(minWidth: 160, idealWidth: 210, maxWidth: 240)
                .background(AppPalette.control, in: RoundedRectangle(cornerRadius: 7))
        }
        .font(.system(size: 13, weight: .medium))
    }

    private func filterLabel(for option: Filter) -> String {
        switch option {
        case .all:
            return "All (\(summary.results.count))"
        case .updates:
            return "Updates (\(summary.updatesAvailable.count))"
        case .upToDate:
            return "Up to Date (\(summary.upToDate.count))"
        case .unableToCheck:
            return "Unable to Check (\(summary.unableToCheck.count))"
        }
    }

    private var resultsArea: some View {
        Group {
            if summary.results.isEmpty {
                ContentUnavailableView(
                    "No Applications Found",
                    systemImage: "shippingbox",
                    description: Text("Looks in /Applications and ~/Applications for eligible apps.")
                )
            } else if !hasVisibleRows {
                ContentUnavailableView(
                    "No Matches",
                    systemImage: "magnifyingglass",
                    description: Text("Try a different filter, name, or bundle ID.")
                )
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        if (filter == .all || filter == .updates) && !filteredUpdates.isEmpty {
                            sectionBlock(
                                title: "Updates Available (\(filteredUpdates.count))",
                                subtitle: nil,
                                items: filteredUpdates
                            )
                        }
                        if (filter == .all || filter == .upToDate) && !filteredUpToDate.isEmpty {
                            sectionBlock(
                                title: "Up to Date (\(filteredUpToDate.count))",
                                subtitle: nil,
                                items: filteredUpToDate
                            )
                        }
                        if (filter == .all || filter == .unableToCheck) && !filteredUnableToCheck.isEmpty {
                            sectionBlock(
                                title: "Unable to Check (\(filteredUnableToCheck.count))",
                                subtitle: "These apps could not be checked automatically. Link a GitHub repository to track their releases.",
                                items: filteredUnableToCheck
                            )
                        }
                    }
                    .padding(.bottom, 8)
                }
                .scrollIndicators(.never)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func sectionBlock(title: String, subtitle: String?, items: [AppUpdateResult]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(theme.secondary)
                }
            }
            .padding(.horizontal, 2)

            LazyVStack(spacing: 6) {
                ForEach(items) { result in
                    appRow(result)
                }
            }
        }
    }

    private func appRow(_ result: AppUpdateResult) -> some View {
        HStack(spacing: 12) {
            ApplicationIcon(url: result.appURL, size: 32)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(result.appName)
                        .fontWeight(.medium)
                        .lineLimit(1)

                    if let source = result.source {
                        sourceBadge(source)
                    }

                    if let repo = result.githubRepo {
                        Text(repo.slug)
                            .font(.caption2.monospaced())
                            .foregroundStyle(theme.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                rowSubtitle(result)
            }

            Spacer(minLength: 10)

            rowTrailing(result)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(AppPalette.border)
        }
        .contextMenu {
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([result.appURL])
            }

            if isGitHubLinkEligible(result) {
                Button(result.githubRepo == nil ? "Link GitHub Repo…" : "Edit GitHub Repo…") {
                    state.requestGitHubLink(for: result)
                }
            }

            if let repo = result.githubRepo {
                Button("Open GitHub Releases") {
                    state.openUpdateURL(repo.releasesPageURL)
                }
            }

            if result.isManualGitHubRepo {
                Button("Remove GitHub Link", role: .destructive) {
                    let target = AppGitHubLinkTarget(
                        appURL: result.appURL,
                        appName: result.appName,
                        bundleID: result.bundleID,
                        currentRepo: result.githubRepo,
                        isManualLink: result.isManualGitHubRepo
                    )
                    Task { await state.saveGitHubLink(nil, for: target) }
                }
            }
        }
    }

    private func isGitHubLinkEligible(_ result: AppUpdateResult) -> Bool {
        let trimmedBundleID = result.bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let trimmedVersion = result.currentVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBundleID.isEmpty, !trimmedVersion.isEmpty else {
            return false
        }
        if trimmedBundleID.hasPrefix("com.apple.") && trimmedBundleID != "com.apple.iconcomposer" {
            return false
        }
        return true
    }

    @ViewBuilder
    private func rowSubtitle(_ result: AppUpdateResult) -> some View {
        switch result.status {
        case .updateAvailable(let latestVersion, _, _, _, _, _, _):
            HStack(spacing: 5) {
                Text(result.currentVersion.isEmpty ? "Unknown" : result.currentVersion)
                    .foregroundStyle(theme.secondary)
                Image(systemName: "arrow.right")
                    .font(.caption2)
                    .foregroundStyle(theme.secondary)
                    .accessibilityHidden(true)
                Text(latestVersion)
                    .fontWeight(.semibold)
                    .foregroundStyle(theme.accent)
            }
            .font(.caption.monospacedDigit())

        case .upToDate:
            Text(result.currentVersion.isEmpty ? "Version unknown" : "Version \(result.currentVersion)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(theme.secondary)

        case .unableToCheck(let reason):
            HStack(spacing: 6) {
                if !result.currentVersion.isEmpty {
                    Text("v\(result.currentVersion)")
                        .monospacedDigit()
                }
                Text("·")
                Text(result.bundleID)
                    .textSelection(.enabled)
                Text("·")
                Text(reason)
            }
            .font(.caption)
            .foregroundStyle(theme.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
        }
    }

    @ViewBuilder
    private func rowTrailing(_ result: AppUpdateResult) -> some View {
        switch result.status {
        case .updateAvailable(_, let source, let actionURL, _, let caskToken, let installedViaHomebrew, let canUpdateViaHomebrew):
            HStack(spacing: 8) {
                if canUpdateViaHomebrew, caskToken != nil {
                    Button {
                        state.requestHomebrewUpdate(for: result)
                    } label: {
                        Label(
                            installedViaHomebrew ? "Update via Brew" : "Adopt & Update",
                            systemImage: installedViaHomebrew ? "mug.fill" : "arrow.down.circle.fill"
                        )
                    }
                    .buttonStyle(HeaderPillStyle(fill: 0.26))
                    .font(.system(size: 12, weight: .semibold))
                    .disabled(state.isHomebrewBusy || state.activeInProgressMessage != nil)

                    if let actionURL {
                        Button {
                            state.openUpdateURL(actionURL)
                        } label: {
                            Label(
                                sourceActionLabel(for: source, isSecondary: true),
                                systemImage: "arrow.up.right.square"
                            )
                        }
                        .buttonStyle(HeaderPillStyle(fill: 0.12))
                        .font(.system(size: 12, weight: .medium))
                    }
                } else if source == .appStore, let actionURL {
                    Button {
                        state.openUpdateURL(actionURL)
                    } label: {
                        Label("Open App Store", systemImage: "bag")
                    }
                    .buttonStyle(HeaderPillStyle(fill: 0.24))
                    .font(.system(size: 12, weight: .semibold))
                } else if let actionURL {
                    Button {
                        state.openUpdateURL(actionURL)
                    } label: {
                        Label(
                            sourceActionLabel(for: source, isSecondary: false),
                            systemImage: "arrow.up.right.square"
                        )
                    }
                    .buttonStyle(HeaderPillStyle(fill: 0.24))
                    .font(.system(size: 12, weight: .semibold))
                } else {
                    Text("Update in app")
                        .font(.caption)
                        .foregroundStyle(theme.secondary)
                }
            }

        case .upToDate:
            Label("Up to date", systemImage: "checkmark.circle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color(red: 0.56, green: 0.98, blue: 0.74))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(.black.opacity(0.26), in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(Color(red: 0.56, green: 0.98, blue: 0.74).opacity(0.32))
                }

        case .unableToCheck:
            if isGitHubLinkEligible(result) {
                Button {
                    state.requestGitHubLink(for: result)
                } label: {
                    Label(result.isManualGitHubRepo ? "Edit GitHub" : "Link GitHub", systemImage: "link")
                }
                .buttonStyle(HeaderPillStyle(fill: 0.14))
                .font(.system(size: 12, weight: .medium))
            } else {
                Text("Not checked")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(theme.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.white.opacity(0.08), in: Capsule())
            }
        }
    }

    private func sourceActionLabel(for source: AppUpdateSource, isSecondary: Bool) -> String {
        switch source {
        case .sparkle:
            return "Download"
        case .githubRelease:
            return "Open Release"
        case .appStore, .homebrewCask:
            return isSecondary ? "Website" : "Open Website"
        }
    }

    private func sourceBadge(_ source: AppUpdateSource) -> some View {
        Text(source.rawValue)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(theme.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(.white.opacity(0.10), in: Capsule())
    }
}

private struct AppHomebrewUpdateConfirmationSheet: View {
    let plan: AppHomebrewUpdatePlan
    let theme: SectionTheme
    let cancel: () -> Void
    let confirm: () -> Void

    private var actionTitle: String {
        plan.isAdoption ? "Adopt & Update" : "Update via Brew"
    }

    private var summaryLine: String {
        let current = plan.result.currentVersion.isEmpty ? "Unknown" : plan.result.currentVersion
        let latest = plan.result.latestVersion ?? "Latest"
        return "\(plan.result.appName) · \(current) → \(latest)"
    }

    var body: some View {
        RemovalDialog(
            title: plan.isAdoption ? "Adopt & Update with Homebrew?" : "Update with Homebrew?",
            summary: summaryLine,
            symbol: plan.isAdoption ? "arrow.down.circle.fill" : "mug.fill",
            symbolColor: theme.accentDeep
        ) {
            VStack(alignment: .leading, spacing: 10) {
                Text(
                    plan.isAdoption
                        ? "Homebrew will install the latest version into /Applications and adopt \(plan.result.appName) for future 1-click updates. Your user data and settings in ~/Library are preserved."
                        : "Homebrew will upgrade \(plan.result.appName) to the latest cask version while preserving your user data and settings."
                )
                .font(.callout)
                .foregroundStyle(AppPalette.secondary)
                .fixedSize(horizontal: false, vertical: true)

                if plan.isRunning {
                    Label(
                        "\(plan.result.appName) is currently running. MacZestKit will quit it before updating.",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                }

                RemovalDialogDetails {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Command")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppPalette.secondary)
                        Text(plan.command)
                            .font(.system(size: 12, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        } actions: {
            Button("Cancel", role: .cancel, action: cancel)
                .buttonStyle(RemovalDialogButtonStyle(prominent: false))
                .keyboardShortcut(.cancelAction)
            Button(actionTitle, action: confirm)
                .buttonStyle(RemovalDialogButtonStyle(theme: theme))
        }
    }
}

private struct AppGitHubRepoLinkSheet: View {
    let target: AppGitHubLinkTarget
    let theme: SectionTheme
    let cancel: () -> Void
    let remove: () -> Void
    let save: (GitHubRepo) -> Void

    @LocalState private var input: String

    init(
        target: AppGitHubLinkTarget,
        theme: SectionTheme,
        cancel: @escaping () -> Void,
        remove: @escaping () -> Void,
        save: @escaping (GitHubRepo) -> Void
    ) {
        self.target = target
        self.theme = theme
        self.cancel = cancel
        self.remove = remove
        self.save = save
        _input = LocalState(initialValue: target.currentRepo?.slug ?? "")
    }

    private var parsedRepo: GitHubRepo? {
        GitHubRepo.parse(input)
    }

    var body: some View {
        RemovalDialog(
            title: target.currentRepo == nil ? "Link GitHub Repository" : "Edit GitHub Repository",
            summary: "\(target.appName) · \(target.bundleID)",
            symbol: "link.badge.plus",
            symbolColor: theme.accentDeep,
            theme: theme
        ) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Enter a GitHub repository slug or URL to check for updates from its GitHub Releases.")
                    .font(.callout)
                    .foregroundStyle(AppPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                RemovalDialogDetails {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Repository")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppPalette.secondary)

                        let prompt = Text("owner/repo or https://github.com/owner/repo")
                            .foregroundStyle(AppPalette.secondary.opacity(0.55))
                        TextField("Repository", text: $input, prompt: prompt)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13, design: .monospaced))
                            .padding(.horizontal, 10)
                            .frame(height: 32)
                            .background(AppPalette.control, in: RoundedRectangle(cornerRadius: 7))
                            .onSubmit {
                                if let parsedRepo {
                                    save(parsedRepo)
                                }
                            }

                        if let parsedRepo {
                            Text(parsedRepo.releasesPageURL.absoluteString)
                                .font(.caption)
                                .foregroundStyle(theme.accent)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        } else {
                            Text("Example: jub0t/concat or https://github.com/jub0t/concat")
                                .font(.caption)
                                .foregroundStyle(AppPalette.secondary)
                        }
                    }
                }
            }
        } actions: {
            Button("Cancel", role: .cancel, action: cancel)
                .buttonStyle(RemovalDialogButtonStyle(prominent: false, theme: theme))
                .keyboardShortcut(.cancelAction)

            if target.isManualLink {
                Button("Remove Link", role: .destructive, action: remove)
                    .buttonStyle(RemovalDialogButtonStyle(prominent: false, theme: theme))
            }

            Button("Save & Check") {
                if let parsedRepo {
                    save(parsedRepo)
                }
            }
            .buttonStyle(RemovalDialogButtonStyle(theme: theme))
            .disabled(parsedRepo == nil)
            .opacity(parsedRepo == nil ? 0.5 : 1)
        }
    }
}
