import SwiftUI

struct ProfileRemovalConfirmation: View {
    let plan: RemovalPlan
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        RemovalDialog(
            title: "Move profile files to Trash?",
            summary: "\(plan.fileCount) profile \(plan.fileCount == 1 ? "item" : "items") · \(formattedSize(plan.size))",
            symbol: "trash",
            symbolColor: .blue
        ) {
            Text("To remove the profile from Chrome’s profile list, use Manage Chrome profiles.")
                .font(.callout)
                .foregroundStyle(AppPalette.secondary)
                .fixedSize(horizontal: false, vertical: true)

            RemovalDialogDetails {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(plan.items, id: \.app.id) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.profile?.name ?? item.app.name).fontWeight(.semibold)
                            ForEach(item.relatedFiles) { file in
                                Label(file.url.displayPath, systemImage: "doc")
                                    .foregroundStyle(AppPalette.secondary)
                                    .font(.caption)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        } actions: {
            Button("Cancel", role: .cancel, action: cancel)
                .buttonStyle(RemovalDialogButtonStyle(prominent: false))
                .keyboardShortcut(.cancelAction)
            Button("Move to Trash", role: .destructive, action: confirm)
                .buttonStyle(RemovalDialogButtonStyle())
        }
    }
}

struct RemovalResultView: View {
    let report: RemovalReport
    let close: () -> Void

    var body: some View {
        RemovalDialog(
            title: succeeded ? "Moved to Trash" : "Removal Results",
            summary: summary,
            symbol: report.failures.isEmpty ? (succeeded ? "checkmark" : "trash") : "exclamationmark",
            symbolColor: report.failures.isEmpty ? .blue : .orange
        ) {
            if !report.failures.isEmpty {
                RemovalDialogDetails {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(report.failures.indices, id: \.self) { index in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Image(systemName: "exclamationmark.circle")
                                    .foregroundStyle(.orange)
                                    .accessibilityHidden(true)
                                Text(report.failures[index])
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .font(.callout)
                }
            }
        } actions: {
            Button("Done", action: close)
                .buttonStyle(RemovalDialogButtonStyle())
                .keyboardShortcut(.defaultAction)
        }
    }

    private var succeeded: Bool {
        report.failures.isEmpty && (report.movedApps > 0 || report.movedRelatedFiles > 0)
    }

    private var summary: String {
        if report.movedApps == 0 && report.movedRelatedFiles == 0 { return "No files moved." }
        let apps = "\(report.movedApps) \(report.movedApps == 1 ? "app" : "apps")"
        let files = "\(report.movedRelatedFiles) \(report.movedRelatedFiles == 1 ? "related file" : "related files")"
        let items: String
        if report.profileOnly {
            items = "\(report.movedRelatedFiles) profile \(report.movedRelatedFiles == 1 ? "item" : "items")"
        } else if report.movedApps == 0 {
            items = files
        } else if report.movedRelatedFiles == 0 {
            items = apps
        } else {
            items = "\(apps) and \(files)"
        }
        return succeeded ? items : "Moved \(items) to Trash."
    }
}

private struct RemovalDialog<Content: View, Actions: View>: View {
    let title: String
    let summary: String
    let symbol: String
    let symbolColor: Color
    @ViewBuilder let content: Content
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 21, weight: .semibold))
                    .frame(width: 48, height: 48)
                    .background(symbolColor.gradient, in: RoundedRectangle(cornerRadius: 13))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 5) {
                    Text(title)
                        .font(.title2.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text(summary)
                        .font(.callout)
                        .foregroundStyle(AppPalette.secondary)
                }
            }
            content
            HStack(spacing: 8) {
                Spacer()
                actions
            }
        }
        .padding(24)
        .frame(width: 485, alignment: .leading)
        .foregroundStyle(.white)
        .background {
            LinearGradient(
                colors: [AppPalette.sidebarTop, AppPalette.sidebarBottom, AppPalette.backgroundEnd],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
        }
    }
}

private struct RemovalDialogDetails<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ViewThatFits(in: .vertical) {
            content.fixedSize(horizontal: false, vertical: true)
            ScrollView { content }
                .scrollIndicators(.never)
        }
        .frame(maxWidth: .infinity, maxHeight: 180, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(12)
        .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct RemovalDialogButtonStyle: ButtonStyle {
    var prominent = true

    func makeBody(configuration: Configuration) -> some View {
        let fill = prominent ? AnyShapeStyle(Color.blue.gradient) : AnyShapeStyle(AppPalette.selected)
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 18)
            .frame(minHeight: 32)
            .foregroundStyle(.white)
            .background(fill, in: Capsule())
            .overlay {
                Capsule().fill(.black.opacity(configuration.isPressed ? 0.16 : 0))
                    .allowsHitTesting(false)
            }
            .contentShape(Capsule())
    }
}
