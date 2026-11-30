import AppKit
import SwiftUI

private typealias LocalState<Value> = SwiftUI.State<Value>

struct AppSlimmerView: View {
    @ObservedObject var state: AppState
    @LocalState private var sort = Sort.savings
    @FocusState private var focusedSort: Sort?
    private let theme = SectionTheme.appSlimmer

    private enum Sort: String, CaseIterable {
        case savings = "Savings"
        case size = "Size"
        case name = "Name"
    }

    private var visibleApps: [SlimmableApplication] {
        state.slimmableApps.sorted { first, second in
            switch sort {
            case .savings:
                if first.estimatedSavings != second.estimatedSavings {
                    return first.estimatedSavings > second.estimatedSavings
                }
                if first.savingsPercentage != second.savingsPercentage {
                    return first.savingsPercentage > second.savingsPercentage
                }
            case .size:
                if first.bundleSize != second.bundleSize {
                    return first.bundleSize > second.bundleSize
                }
            case .name:
                break
            }
            let order = first.name.localizedStandardCompare(second.name)
            return order == .orderedSame ? first.url.path < second.url.path : order == .orderedAscending
        }
    }

    var body: some View {
        Group {
            if state.isSlimmingApps {
                ApplicationProgressView(
                    symbol: "scissors",
                    title: "Slimming apps…",
                    message: "Removing unused architecture slices and verifying code signatures.",
                    theme: theme
                )
            } else if state.isScanningSlimmer || !state.hasScannedSlimmer {
                ApplicationProgressView(
                    symbol: "scissors",
                    title: "Scanning Universal apps…",
                    message: "Checking app permissions, safety rules, and reclaimable slices.",
                    theme: theme
                )
            } else {
                switch state.slimmerStage {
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
        .sheet(item: $state.appSlimConfirmation) { plan in
            AppSlimConfirmationSheet(plan: plan) {
                state.appSlimConfirmation = nil
            } confirm: {
                Task { await state.confirmSlimApps(plan) }
            }
        }
    }

    private func doneView(_ report: AppSlimReport) -> some View {
        let appWord = report.slimmedApps == 1 ? "app" : "apps"
        let binWord = report.slimmedBinaries == 1 ? "binary" : "binaries"
        let subtitle: String
        if report.slimmedApps > 0 {
            subtitle = "Slimmed \(report.slimmedApps) \(appWord) (\(report.slimmedBinaries) \(binWord)) and verified code signatures."
        } else if !report.rolledBackApps.isEmpty {
            subtitle = "Apps whose signature verification failed were restored to their original binaries."
        } else {
            subtitle = "No applications were modified."
        }

        return VStack(spacing: 20) {
            Spacer()
            heroEmblem(symbol: report.hasIssues ? "exclamationmark" : "checkmark")
            VStack(spacing: 8) {
                Text("\(formattedSize(report.freedBytes)) reclaimed")
                    .font(.system(size: 30, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 14))
                    .foregroundStyle(theme.secondary)
                    .multilineTextAlignment(.center)
            }

            if !report.rolledBackApps.isEmpty || !report.failures.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(report.rolledBackApps.indices, id: \.self) { index in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Image(systemName: "arrow.uturn.backward.circle")
                                    .foregroundStyle(theme.accent)
                                    .accessibilityHidden(true)
                                Text(report.rolledBackApps[index])
                                    .font(.caption)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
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
                .frame(maxWidth: 580, maxHeight: 170)
                .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(AppPalette.border) }
            }

            Button("Done") {
                state.dismissSlimmerDone()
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

    private var resultsView: some View {
        VStack(spacing: 16) {
            header
            safetyBanner
            appList
                .disabled(state.isSlimmerBusy)
            footer
        }
    }

    private var header: some View {
        HStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "scissors")
                    .font(.system(size: 19, weight: .medium))
                    .frame(width: 44, height: 44)
                    .background(
                        LinearGradient(colors: [theme.accent, theme.accentDeep], startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: 12)
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text("\(state.slimmableApps.count) universal \(state.slimmableApps.count == 1 ? "app" : "apps")")
                        .font(.system(size: 25, weight: .semibold))
                        .monospacedDigit()
                    Text("\(formattedSize(state.slimmerTotalSavings)) reclaimable · keeping \(SlimArchitecture.current.displayName)")
                        .font(.caption)
                        .foregroundStyle(theme.secondary)
                        .lineLimit(1)
                }
            }
            .layoutPriority(1)

            Spacer(minLength: 12)

            HStack(spacing: 8) {
                sortControls
                    .padding(.trailing, 4)
                Button {
                    Task { await state.scanSlimmableApps() }
                } label: {
                    Label("Scan again", systemImage: "arrow.clockwise")
                }
                .buttonStyle(HeaderPillStyle(fill: 0.15))
                .fixedSize()
                .keyboardShortcut("r", modifiers: .command)
                .disabled(state.isSlimmerBusy)
                .opacity(state.isSlimmerBusy ? 0.72 : 1)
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
            let cases = Sort.allCases
            guard let index = cases.firstIndex(of: sort) else { return }
            switch direction {
            case .left:
                sort = cases[max(0, index - 1)]
            case .right:
                sort = cases[min(cases.count - 1, index + 1)]
            default:
                return
            }
            focusedSort = sort
        }
    }

    private var safetyBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.shield.fill")
                .foregroundStyle(theme.accent)
                .accessibilityHidden(true)
            Text("Only safe, writable Universal apps are shown. System, App Store, Rosetta, and protected apps are hidden automatically. Nothing is selected automatically.")
                .font(.caption)
                .foregroundStyle(theme.secondary)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(AppPalette.border) }
    }

    private var appList: some View {
        let items = visibleApps

        return Group {
            if items.isEmpty {
                ContentUnavailableView(
                    "No Slimmable Universal Apps Found",
                    systemImage: "checkmark.circle",
                    description: Text("All safe, writable apps already use a single architecture or have less than 1 MB to reclaim.")
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(items) { app in
                            appRow(app)
                        }
                    }
                    .id(sort)
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.never)
                .accessibilityLabel("Universal Apps")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func appRow(_ app: SlimmableApplication) -> some View {
        HStack(spacing: 10) {
            Toggle(isOn: Binding(
                get: { app.isSelected },
                set: { state.setSlimmableAppSelected(app.url, selected: $0) }
            )) {
                EmptyView()
            }
            .toggleStyle(SelectionCheckboxStyle())
            .labelsHidden()

            Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                .resizable()
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)

            Button {
                NSWorkspace.shared.activateFileViewerSelecting([app.url])
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(app.name)
                            .font(.callout.weight(.medium))
                            .lineLimit(1)
                        if !app.version.isEmpty {
                            Text("v\(app.version)")
                                .font(.caption2)
                                .foregroundStyle(theme.secondary.opacity(0.8))
                        }
                    }
                    Text("\(app.binaryCount) \(app.binaryCount == 1 ? "binary" : "binaries") · \(app.url.displayPath)")
                        .font(.caption2)
                        .foregroundStyle(theme.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Click to reveal in Finder")

            if app.isRunning {
                Text("Running")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.orange.opacity(0.16), in: Capsule())
            }

            Text("\(formattedSize(app.bundleSize)) → \(formattedSize(app.estimatedSizeAfter))")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(theme.secondary)
                .lineLimit(1)

            Text("Save \(formattedSize(app.estimatedSavings)) (\(app.savingsPercentage)%)")
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(theme.accentDeep.opacity(0.85), in: Capsule())
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 8))
        .contextMenu {
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([app.url])
            }
        }
    }

    private var footer: some View {
        let plan = state.appSlimPlan
        let count = plan.appCount

        return VStack(spacing: 9) {
            Button("Slim Selected") {
                state.requestSlimApps()
            }
            .buttonStyle(UninstallButtonStyle(theme: theme))
            .disabled(
                count == 0
                    || state.isSlimmerBusy
                    || state.isRemoving
                    || state.isCleaningJunk
                    || state.isRemovingOrphans
                    || state.isEmptyingTrash
            )

            Text(count == 0
                 ? "Select Universal apps to slim unused architecture slices"
                 : "\(count) \(count == 1 ? "app" : "apps") · \(plan.binaryCount) \(plan.binaryCount == 1 ? "binary" : "binaries") · Save \(formattedSize(plan.estimatedSavings))")
                .font(.caption)
                .foregroundStyle(theme.secondary)
                .lineLimit(1)
        }
    }
}

private struct AppSlimConfirmationSheet: View {
    let plan: AppSlimPlan
    let cancel: () -> Void
    let confirm: () -> Void
    private let theme = SectionTheme.appSlimmer

    var body: some View {
        RemovalDialog(
            title: "Slim \(plan.appCount) \(plan.appCount == 1 ? "app" : "apps")?",
            summary: "\(plan.binaryCount) \(plan.binaryCount == 1 ? "binary" : "binaries") · Save \(formattedSize(plan.estimatedSavings))",
            symbol: "scissors",
            symbolColor: theme.accent,
            theme: theme
        ) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Unused \(SlimArchitecture.current.removedArchitectureName) slices will be removed permanently. Each app's code signature is verified immediately afterward, and all binaries are restored automatically if verification fails.")
                    .font(.callout)
                    .foregroundStyle(theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if !plan.runningApps.isEmpty {
                    Text("Running apps (\(plan.runningApps.map(\.name).joined(separator: ", "))) will be asked to quit before slimming.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            RemovalDialogDetails {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(plan.apps) { app in
                        HStack(spacing: 8) {
                            Label(app.name, systemImage: "app")
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .foregroundStyle(theme.secondary)
                            Spacer(minLength: 8)
                            Text("-\(formattedSize(app.estimatedSavings))")
                                .monospacedDigit()
                                .foregroundStyle(theme.secondary)
                        }
                        .font(.caption)
                    }
                }
            }
        } actions: {
            Button("Cancel", role: .cancel, action: cancel)
                .buttonStyle(RemovalDialogButtonStyle(prominent: false, theme: theme))
                .keyboardShortcut(.cancelAction)
            Button("Slim Apps", role: .destructive, action: confirm)
                .buttonStyle(RemovalDialogButtonStyle(theme: theme))
                .keyboardShortcut(.defaultAction)
        }
    }
}
