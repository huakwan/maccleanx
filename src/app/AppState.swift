import AppKit
import SwiftUI

@MainActor
final class AppState: ObservableObject {
    private let inventory = ApplicationInventory.current

    @Published private(set) var apps: [InstalledApplication] = []
    @Published private var selections: [URL: ApplicationSelection] = [:]
    @Published private(set) var isScanning = false
    private(set) var hasScanned = false
    @Published private(set) var isRemoving = false
    @Published var focusedAppID: URL?
    @Published var confirmation: RemovalPlan?
    @Published var report: RemovalReport?

    var isBusy: Bool { isScanning || isRemoving }
    var focusedApp: InstalledApplication? { apps.first { $0.id == focusedAppID } }
    var estimatedSize: Int64 { apps.reduce(0) { $0 + $1.totalSize } }

    var selection: RemovalPlan {
        RemovalPlan(items: apps.compactMap { selections[$0.id]?.removalItem(for: $0) })
    }

    func coverage(for app: InstalledApplication) -> ApplicationSelection.Coverage {
        selections[app.id]?.coverage ?? .none
    }

    func toggle(_ app: InstalledApplication) {
        selections[app.id, default: ApplicationSelection()].toggleApplication(app)
        focusedAppID = app.id
    }

    func isSelected(_ file: RelatedFile, for app: InstalledApplication) -> Bool {
        selections[app.id]?.contains(file) == true
    }

    func select(_ file: RelatedFile, for app: InstalledApplication, selected: Bool) {
        selections[app.id, default: ApplicationSelection()].set(file, selected: selected)
    }

    func refresh() async {
        guard !isBusy else { return }
        isScanning = true
        await loadInventory()
        hasScanned = true
        isScanning = false
    }

    func confirmProfileRemoval(_ profile: ChromeProfile, from app: InstalledApplication) {
        guard !isBusy, !app.isRunning, profile.canSelect else { return }
        confirmation = RemovalPlan(items: [.init(app: app, relatedFiles: profile.files, scope: .profile(profile))])
    }

    func removeSelection() async {
        guard confirmation == nil else { return }
        await remove(selection)
    }

    func removeConfirmedProfile(_ plan: RemovalPlan) async {
        guard confirmation?.id == plan.id else { return }
        await remove(plan)
    }

    private func remove(_ plan: RemovalPlan) async {
        guard !isBusy, report == nil, !plan.items.isEmpty else { return }
        confirmation = nil
        isRemoving = true
        let uninstaller = ApplicationUninstaller(inventory: inventory)
        let result = await Task.detached(priority: .userInitiated) {
            await uninstaller.remove(plan)
        }.value
        await loadInventory()
        isRemoving = false
        report = result
    }

    private func loadInventory() async {
        let inventory = self.inventory
        let running = Set(
            NSWorkspace.shared.runningApplications
                .filter { !$0.isTerminated }
                .compactMap { $0.bundleIdentifier?.lowercased() }
        )
        apps = await Task.detached(priority: .userInitiated) {
            inventory.scan(runningBundleIDs: running)
        }.value
        selections.removeAll()
        if focusedApp == nil {
            focusedAppID = nil
        }
    }
}
