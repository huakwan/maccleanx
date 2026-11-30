import AppKit
import SwiftUI

struct ApplicationDetails: View {
    let app: InstalledApplication
    @ObservedObject var state: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    ApplicationIcon(url: app.url, size: 56)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(app.name).font(.title2.weight(.semibold))
                        if !app.version.isEmpty {
                            Text("Version \(app.version)").foregroundStyle(AppPalette.secondary)
                        }
                    }
                }

                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                    detail("App size") { Text(formattedSize(app.size)) }
                    detail(app.hasIncompleteRelatedSizes ? "Related files scanned" : "Related files") {
                        Text(formattedSize(app.relatedSize))
                    }
                    detail(app.hasIncompleteRelatedSizes ? "Total scanned" : "Total found") {
                        Text(formattedSize(app.totalSize)).fontWeight(.semibold)
                    }
                    detail("Bundle ID") { Text(app.bundleID).textSelection(.enabled) }
                    detail("Location") {
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([app.url])
                        } label: {
                            Text(app.url.displayPath).underline()
                        }
                        .buttonStyle(.plain)
                        .help("Show in Finder")
                    }
                }
                .font(.caption)

                if !app.chromeProfiles.isEmpty {
                    Divider().overlay(AppPalette.border)
                    Text("Browser Profiles").font(.headline)
                    browserProfiles
                }

                Divider().overlay(AppPalette.border)
                Text("Related files (\(app.relatedFiles.count))").font(.headline)
                relatedFiles
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
    }

    private var browserProfiles: some View {
        VStack(spacing: 7) {
            if app.isRunning {
                Text("Quit the browser before removing individual profile files.")
                    .font(.caption)
                    .foregroundStyle(AppPalette.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(app.chromeProfiles) { profile in
                HStack(spacing: 10) {
                    Image(systemName: "person.crop.circle")
                        .foregroundStyle(AppPalette.secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(profile.name).fontWeight(.medium).lineLimit(1)
                        Text(profile.data.url.lastPathComponent)
                            .foregroundStyle(AppPalette.secondary)
                    }
                    Spacer(minLength: 4)
                    Text(profile.canSelect ? formattedSize(profile.size)
                         : profile.files.contains(where: { $0.readStatus == .permissionDenied })
                            ? "Access required" : "Scan incomplete")
                        .monospacedDigit()
                    Button {
                        state.confirmProfileRemoval(profile, from: app)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.bordered)
                    .disabled(app.isRunning || !profile.canSelect)
                    .help("Move profile files to Trash")
                    .accessibilityLabel("Move files for \(profile.name) to Trash")
                }
                .font(.caption)
                .padding(8)
                .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 6))
            }
        }
    }

    private var relatedFiles: some View {
        VStack(alignment: .leading, spacing: 7) {
            if app.sharesSupportFiles {
                Text("Multiple copies share this bundle ID. Their related files will be kept.")
                    .font(.caption)
                    .foregroundStyle(AppPalette.secondary)
            } else if app.relatedFiles.isEmpty {
                Text("No related files found.")
                    .font(.caption)
                    .foregroundStyle(AppPalette.secondary)
            } else {
                Text("Select individual files here, or select the app in the list to include all its related files.")
                    .font(.caption)
                    .foregroundStyle(AppPalette.secondary)

                if app.relatedFiles.contains(where: { $0.kind == .browserProfile }) {
                    Text("All browser data includes every local profile and shared browser settings.")
                        .font(.caption)
                        .foregroundStyle(AppPalette.secondary)
                }

                ForEach(sortedRelatedFiles) { file in
                    Toggle(isOn: Binding(
                        get: { state.isSelected(file, for: app) },
                        set: { state.select(file, for: app, selected: $0) }
                    )) {
                        HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(file.kind == .browserProfile ? "All browser data" : file.kind.rawValue)
                                Text(file.url.displayPath)
                                    .foregroundStyle(AppPalette.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer(minLength: 4)
                            Text(sizeLabel(for: file)).monospacedDigit()
                        }
                        .font(.caption)
                    }
                    .toggleStyle(SelectionCheckboxStyle())
                    .disabled(!file.canSelect)
                    .padding(7)
                    .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 6))
                    .help(file.url.displayPath)
                    .contextMenu {
                        Button("Show in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([file.url])
                        }
                    }
                }
            }
        }
    }

    private var sortedRelatedFiles: [RelatedFile] {
        app.relatedFiles.sorted { first, second in
            if first.kind != second.kind {
                return first.kind.rawValue.localizedStandardCompare(second.kind.rawValue) == .orderedAscending
            }
            return first.url.path.localizedStandardCompare(second.url.path) == .orderedAscending
        }
    }

    private func sizeLabel(for file: RelatedFile) -> String {
        switch file.readStatus {
        case .complete: formattedSize(file.size)
        case .permissionDenied: "Access required"
        case .incomplete: "Scan incomplete"
        }
    }

    private func detail<Value: View>(_ label: String, @ViewBuilder value: () -> Value) -> some View {
        GridRow {
            Text(label).foregroundStyle(AppPalette.secondary)
            value()
        }
    }
}
