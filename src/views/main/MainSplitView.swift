import AppKit
import SwiftUI

enum AppPalette {
    static let backgroundStart = Color(red: 4.0 / 255, green: 37.0 / 255, blue: 91.0 / 255)
    static let backgroundEnd = Color(red: 0, green: 105.0 / 255, blue: 200.0 / 255)
    static let backgroundGlow = Color(red: 0, green: 111.0 / 255, blue: 206.0 / 255)
    static let sidebarTop = Color(red: 4.0 / 255, green: 21.0 / 255, blue: 57.0 / 255)
    static let sidebarBottom = Color(red: 3.0 / 255, green: 55.0 / 255, blue: 107.0 / 255)
    static let accent = Color(red: 0.48, green: 0.78, blue: 1)
    static let secondary = Color(red: 0.72, green: 0.81, blue: 0.94)
    static let surface = Color.white.opacity(0.055)
    static let selected = Color.white.opacity(0.18)
    static let border = Color.white.opacity(0.10)
    static let control = Color.black.opacity(0.19)
}

struct SectionTheme: Equatable {
    let backgroundStart: Color
    let backgroundEnd: Color
    let backgroundGlow: Color
    let sidebarTop: Color
    let sidebarBottom: Color
    let accent: Color
    let accentDeep: Color
    let secondary: Color

    static let applications = SectionTheme(
        backgroundStart: AppPalette.backgroundStart,
        backgroundEnd: AppPalette.backgroundEnd,
        backgroundGlow: AppPalette.backgroundGlow,
        sidebarTop: AppPalette.sidebarTop,
        sidebarBottom: AppPalette.sidebarBottom,
        accent: AppPalette.accent,
        accentDeep: .blue,
        secondary: AppPalette.secondary
    )

    static let systemJunk = SectionTheme(
        backgroundStart: Color(red: 8.0 / 255, green: 54.0 / 255, blue: 56.0 / 255),
        backgroundEnd: Color(red: 21.0 / 255, green: 140.0 / 255, blue: 102.0 / 255),
        backgroundGlow: Color(red: 52.0 / 255, green: 217.0 / 255, blue: 154.0 / 255),
        sidebarTop: Color(red: 4.0 / 255, green: 33.0 / 255, blue: 36.0 / 255),
        sidebarBottom: Color(red: 11.0 / 255, green: 74.0 / 255, blue: 56.0 / 255),
        accent: Color(red: 52.0 / 255, green: 217.0 / 255, blue: 154.0 / 255),
        accentDeep: Color(red: 21.0 / 255, green: 140.0 / 255, blue: 102.0 / 255),
        secondary: Color(red: 0.72, green: 0.90, blue: 0.84)
    )

    static let largeOldFiles = SectionTheme(
        backgroundStart: Color(red: 69.0 / 255, green: 24.0 / 255, blue: 16.0 / 255),
        backgroundEnd: Color(red: 191.0 / 255, green: 85.0 / 255, blue: 28.0 / 255),
        backgroundGlow: Color(red: 255.0 / 255, green: 159.0 / 255, blue: 69.0 / 255),
        sidebarTop: Color(red: 44.0 / 255, green: 15.0 / 255, blue: 10.0 / 255),
        sidebarBottom: Color(red: 108.0 / 255, green: 46.0 / 255, blue: 15.0 / 255),
        accent: Color(red: 255.0 / 255, green: 159.0 / 255, blue: 69.0 / 255),
        accentDeep: Color(red: 191.0 / 255, green: 85.0 / 255, blue: 28.0 / 255),
        secondary: Color(red: 0.96, green: 0.84, blue: 0.74)
    )

    static let orphanedFiles = SectionTheme(
        backgroundStart: Color(red: 22.0 / 255, green: 18.0 / 255, blue: 74.0 / 255),
        backgroundEnd: Color(red: 85.0 / 255, green: 60.0 / 255, blue: 200.0 / 255),
        backgroundGlow: Color(red: 150.0 / 255, green: 130.0 / 255, blue: 255.0 / 255),
        sidebarTop: Color(red: 14.0 / 255, green: 11.0 / 255, blue: 48.0 / 255),
        sidebarBottom: Color(red: 47.0 / 255, green: 32.0 / 255, blue: 115.0 / 255),
        accent: Color(red: 150.0 / 255, green: 130.0 / 255, blue: 255.0 / 255),
        accentDeep: Color(red: 85.0 / 255, green: 60.0 / 255, blue: 200.0 / 255),
        secondary: Color(red: 0.80, green: 0.78, blue: 0.96)
    )

    static let homebrew = SectionTheme(
        backgroundStart: Color(red: 52.0 / 255, green: 32.0 / 255, blue: 8.0 / 255),
        backgroundEnd: Color(red: 176.0 / 255, green: 102.0 / 255, blue: 18.0 / 255),
        backgroundGlow: Color(red: 245.0 / 255, green: 176.0 / 255, blue: 65.0 / 255),
        sidebarTop: Color(red: 34.0 / 255, green: 20.0 / 255, blue: 5.0 / 255),
        sidebarBottom: Color(red: 94.0 / 255, green: 54.0 / 255, blue: 10.0 / 255),
        accent: Color(red: 251.0 / 255, green: 191.0 / 255, blue: 84.0 / 255),
        accentDeep: Color(red: 204.0 / 255, green: 118.0 / 255, blue: 22.0 / 255),
        secondary: Color(red: 0.96, green: 0.87, blue: 0.74)
    )

    static let appUpdates = SectionTheme(
        backgroundStart: Color(red: 46.0 / 255, green: 10.0 / 255, blue: 32.0 / 255),
        backgroundEnd: Color(red: 152.0 / 255, green: 32.0 / 255, blue: 92.0 / 255),
        backgroundGlow: Color(red: 224.0 / 255, green: 88.0 / 255, blue: 152.0 / 255),
        sidebarTop: Color(red: 30.0 / 255, green: 6.0 / 255, blue: 20.0 / 255),
        sidebarBottom: Color(red: 82.0 / 255, green: 18.0 / 255, blue: 52.0 / 255),
        accent: Color(red: 255.0 / 255, green: 134.0 / 255, blue: 194.0 / 255),
        accentDeep: Color(red: 186.0 / 255, green: 40.0 / 255, blue: 112.0 / 255),
        secondary: Color(red: 0.96, green: 0.80, blue: 0.88)
    )

    static let appSlimmer = SectionTheme(
        backgroundStart: Color(red: 52.0 / 255, green: 24.0 / 255, blue: 26.0 / 255),
        backgroundEnd: Color(red: 138.0 / 255, green: 62.0 / 255, blue: 62.0 / 255),
        backgroundGlow: Color(red: 224.0 / 255, green: 122.0 / 255, blue: 118.0 / 255),
        sidebarTop: Color(red: 36.0 / 255, green: 16.0 / 255, blue: 18.0 / 255),
        sidebarBottom: Color(red: 84.0 / 255, green: 38.0 / 255, blue: 40.0 / 255),
        accent: Color(red: 244.0 / 255, green: 146.0 / 255, blue: 138.0 / 255),
        accentDeep: Color(red: 178.0 / 255, green: 84.0 / 255, blue: 78.0 / 255),
        secondary: Color(red: 0.95, green: 0.85, blue: 0.84)
    )

    static let devEnvironments = SectionTheme(
        backgroundStart: Color(red: 10.0 / 255, green: 34.0 / 255, blue: 52.0 / 255),
        backgroundEnd: Color(red: 14.0 / 255, green: 116.0 / 255, blue: 144.0 / 255),
        backgroundGlow: Color(red: 56.0 / 255, green: 189.0 / 255, blue: 248.0 / 255),
        sidebarTop: Color(red: 6.0 / 255, green: 22.0 / 255, blue: 36.0 / 255),
        sidebarBottom: Color(red: 10.0 / 255, green: 62.0 / 255, blue: 82.0 / 255),
        accent: Color(red: 86.0 / 255, green: 212.0 / 255, blue: 245.0 / 255),
        accentDeep: Color(red: 14.0 / 255, green: 138.0 / 255, blue: 170.0 / 255),
        secondary: Color(red: 0.74, green: 0.89, blue: 0.95)
    )

    static let launchServices = SectionTheme(
        backgroundStart: Color(red: 20.0 / 255, green: 48.0 / 255, blue: 28.0 / 255),
        backgroundEnd: Color(red: 46.0 / 255, green: 125.0 / 255, blue: 50.0 / 255),
        backgroundGlow: Color(red: 110.0 / 255, green: 231.0 / 255, blue: 107.0 / 255),
        sidebarTop: Color(red: 13.0 / 255, green: 32.0 / 255, blue: 18.0 / 255),
        sidebarBottom: Color(red: 29.0 / 255, green: 75.0 / 255, blue: 34.0 / 255),
        accent: Color(red: 134.0 / 255, green: 239.0 / 255, blue: 128.0 / 255),
        accentDeep: Color(red: 62.0 / 255, green: 155.0 / 255, blue: 66.0 / 255),
        secondary: Color(red: 0.77, green: 0.92, blue: 0.79)
    )
}

extension SidebarSection {
    var theme: SectionTheme {
        switch self {
        case .systemJunk: .systemJunk
        case .largeOldFiles: .largeOldFiles
        case .orphanedFiles: .orphanedFiles
        case .applications: .applications
        case .appSlimmer: .appSlimmer
        case .appUpdates: .appUpdates
        case .devEnvironments: .devEnvironments
        case .launchServices: .launchServices
        case .homebrew: .homebrew
        }
    }
}

struct MainSplitView: View {
    @ObservedObject var state: AppState

    private var activeTheme: SectionTheme { state.selectedSection.theme }

    private var sidebarTitle: String {
        #if MACZESTKIT_DEV
        "Mac Zest Kit [Dev]"
        #else
        "Mac Zest Kit"
        #endif
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 220)
            Group {
                switch state.selectedSection {
                case .systemJunk:
                    SystemJunkView(state: state)
                case .largeOldFiles:
                    LargeOldFilesView(state: state)
                case .orphanedFiles:
                    OrphanedFilesView(state: state)
                case .applications:
                    UninstallerView(state: state)
                        .task {
                            guard !state.hasScanned else { return }
                            await state.refresh()
                        }
                case .appSlimmer:
                    AppSlimmerView(state: state)
                        .task {
                            guard !state.hasScannedSlimmer else { return }
                            await state.scanSlimmableApps()
                        }
                case .appUpdates:
                    AppUpdatesView(state: state)
                        .task {
                            guard !state.hasCheckedAppUpdates else { return }
                            await state.checkAppUpdates()
                        }
                case .devEnvironments:
                    DevEnvironmentsView(state: state)
                        .task {
                            guard !state.hasScannedDevEnvironments else { return }
                            await state.scanDevEnvironments()
                        }
                case .launchServices:
                    LaunchServicesView(state: state)
                        .task {
                            guard !state.hasScannedLaunchServices else { return }
                            await state.scanLaunchServices()
                        }
                case .homebrew:
                    HomebrewView(state: state)
                        .task {
                            guard !state.hasLoadedHomebrew else { return }
                            await state.refreshHomebrew()
                        }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { mainBackground }
        }
        .foregroundStyle(.white)
        .tint(activeTheme.accent)
        .ignoresSafeArea(.container, edges: .top)
        .task { await state.monitorStorage() }
        .task { await state.checkForSelfUpdate(userInitiated: false) }
        .onReceive(NotificationCenter.default.publisher(for: .macZestKitCheckForUpdates)) { _ in
            Task { await state.checkForSelfUpdate(userInitiated: true) }
        }
        .sheet(isPresented: $state.showsSelfUpdateSheet) {
            SelfUpdateSheet(state: state)
        }
        .alert(
            "Operation in Progress",
            isPresented: Binding(
                get: { state.navigationBlockedMessage != nil },
                set: { if !$0 { state.navigationBlockedMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {
                state.navigationBlockedMessage = nil
            }
        } message: {
            Text(state.navigationBlockedMessage ?? "")
        }
    }

    private var mainBackground: some View {
        LinearGradient(
            colors: [activeTheme.backgroundStart, activeTheme.backgroundEnd],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay {
            RadialGradient(
                colors: [activeTheme.backgroundGlow.opacity(0.32), .clear],
                center: UnitPoint(x: 0.94, y: 0.08),
                startRadius: 0,
                endRadius: 420
            )
        }
        .animation(.easeInOut(duration: 0.3), value: state.selectedSection)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(sidebarTitle)
                .font(.system(size: 20, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.horizontal, 8)

            VStack(spacing: 4) {
                ForEach(SidebarSection.allCases) { section in
                    let isSelected = state.selectedSection == section
                    Button {
                        state.selectSection(section)
                    } label: {
                        HStack(spacing: 6) {
                            Label {
                                Text(section.title)
                                    .font(.system(size: 13, weight: .semibold))
                            } icon: {
                                Image(systemName: section.symbol)
                                    .font(.system(size: 14, weight: .semibold))
                                    .frame(width: 26, height: 26)
                                    .background(
                                        LinearGradient(
                                            colors: [section.theme.accent, section.theme.accentDeep],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                        .opacity(isSelected ? 1 : 0.78),
                                        in: RoundedRectangle(cornerRadius: 8)
                                    )
                            }
                            Spacer(minLength: 4)
                            if section == .appUpdates && state.availableAppUpdateCount > 0 {
                                Text("\(state.availableAppUpdateCount)")
                                    .font(.caption2.weight(.bold).monospacedDigit())
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(section.theme.accentDeep, in: Capsule())
                            } else if section == .launchServices && state.orphanedLaunchServiceCount > 0 {
                                Text("\(state.orphanedLaunchServiceCount)")
                                    .font(.caption2.weight(.bold).monospacedDigit())
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.orange.opacity(0.85), in: Capsule())
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 7)
                        .background(
                            isSelected ? AppPalette.selected : .clear,
                            in: RoundedRectangle(cornerRadius: 11)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 11))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                }
            }

            Spacer(minLength: 4)

            if let release = state.availableSelfUpdate {
                Button {
                    state.showsSelfUpdateSheet = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(activeTheme.accent)
                        Text("Update Available · v\(release.version)")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(AppPalette.surface, in: RoundedRectangle(cornerRadius: 10))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(activeTheme.accent.opacity(0.45))
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }

            VStack(spacing: 10) {
                SidebarStorageFooter(state: state)

                let appVersion = AppVersionComparator.normalize(state.currentAppVersion)
                Link(destination: URL(string: "https://github.com/huakwan/maczestkit")!) {
                    Text(appVersion.isEmpty ? "by hu@KwaN" : "v\(appVersion) · by hu@KwaN")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(activeTheme.secondary.opacity(0.68))
                        .frame(maxWidth: .infinity)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                .help("Created by hu@KwaN")
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 44)
        .padding(.bottom, 14)
        .frame(maxHeight: .infinity)
        .background {
            LinearGradient(
                colors: [activeTheme.sidebarTop, activeTheme.sidebarBottom],
                startPoint: .top,
                endPoint: .bottom
            )
            .animation(.easeInOut(duration: 0.3), value: state.selectedSection)
        }
    }
}

struct FinderRevealButton: View {
    let url: URL
    private typealias LocalState<Value> = SwiftUI.State<Value>
    @LocalState private var isHovering = false

    var body: some View {
        Button {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } label: {
            Image(systemName: "folder")
                .font(.system(size: 11, weight: .medium))
                .frame(width: 26, height: 24)
        }
        .buttonStyle(FinderRevealButtonStyle(isHovering: isHovering))
        .onHover { isHovering = $0 }
        .help("Show in Finder")
        .accessibilityLabel("Show \(url.lastPathComponent) in Finder")
    }
}

private struct FinderRevealButtonStyle: ButtonStyle {
    let isHovering: Bool

    func makeBody(configuration: Configuration) -> some View {
        let opacity: Double = configuration.isPressed ? 0.22 : isHovering ? 0.14 : 0.08
        configuration.label
            .foregroundStyle(.white.opacity(0.9))
            .background(Color.white.opacity(opacity), in: RoundedRectangle(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(AppPalette.border) }
            .contentShape(RoundedRectangle(cornerRadius: 6))
    }
}
