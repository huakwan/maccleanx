import AppKit
import SwiftUI

@MainActor
final class AppState: ObservableObject {
    private let inventory = ApplicationInventory.current
    private let storageService = SystemStorageService.current

    @Published private(set) var apps: [InstalledApplication] = []
    @Published private var selections: [URL: ApplicationSelection] = [:]
    @Published private(set) var isScanning = false
    private(set) var hasScanned = false
    @Published private(set) var isRemoving = false
    @Published var focusedAppID: URL?
    @Published var confirmation: RemovalPlan?
    @Published var report: RemovalReport?

    @Published private(set) var diskSpace: DiskSpaceInfo?
    @Published private(set) var trashStatus: TrashStatus = .loading
    @Published private(set) var isEmptyingTrash = false
    @Published private(set) var isConfirmingEmptyTrash = false
    @Published private(set) var trashEmptyNote: String?

    private var lastTrashSignature: UInt64?
    private var isMeasuringTrash = false
    private var confirmResetTask: Task<Void, Never>?
    private var emptyNoteResetTask: Task<Void, Never>?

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

    func monitorStorage() async {
        while !Task.isCancelled {
            await refreshStorage(forceTrashScan: lastTrashSignature == nil)
            do {
                try await Task.sleep(for: .seconds(2))
            } catch {
                return
            }
        }
    }

    func refreshStorage(forceTrashScan: Bool = false) async {
        let storageService = self.storageService
        let snapshot = await Task.detached(priority: .utility) {
            (storageService.diskSpace(), storageService.trashSignature())
        }.value

        diskSpace = snapshot.0
        let signature = snapshot.1

        if (forceTrashScan || signature != lastTrashSignature), !isMeasuringTrash, !isEmptyingTrash {
            lastTrashSignature = signature
            isMeasuringTrash = true
            let measuredStatus = await Task.detached(priority: .utility) {
                storageService.trashStatus()
            }.value
            trashStatus = measuredStatus
            isMeasuringTrash = false

            if !measuredStatus.hasItems {
                confirmResetTask?.cancel()
                confirmResetTask = nil
                isConfirmingEmptyTrash = false
            }
        }
    }

    func handleEmptyTrashTap() {
        guard !isEmptyingTrash, !isRemoving, trashStatus.hasItems else { return }

        if isConfirmingEmptyTrash {
            confirmResetTask?.cancel()
            confirmResetTask = nil
            isConfirmingEmptyTrash = false
            Task { await emptyTrash() }
        } else {
            isConfirmingEmptyTrash = true
            confirmResetTask?.cancel()
            confirmResetTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
                self?.isConfirmingEmptyTrash = false
                self?.confirmResetTask = nil
            }
        }
    }

    private func emptyTrash() async {
        guard !isEmptyingTrash, !isRemoving else { return }
        isEmptyingTrash = true
        emptyNoteResetTask?.cancel()
        emptyNoteResetTask = nil
        trashEmptyNote = nil

        let storageService = self.storageService
        let result = await Task.detached(priority: .userInitiated) {
            storageService.emptyTrash()
        }.value

        isEmptyingTrash = false
        await refreshStorage(forceTrashScan: true)

        if result.failedCount > 0 {
            let noun = result.failedCount == 1 ? "1 item" : "\(result.failedCount) items"
            let pronoun = result.failedCount == 1 ? "It" : "They"
            trashEmptyNote = "\(noun) couldn't be deleted. \(pronoun) may be in use; try again after quitting apps."
            emptyNoteResetTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(12))
                guard !Task.isCancelled else { return }
                self?.trashEmptyNote = nil
                self?.emptyNoteResetTask = nil
            }
        }
    }

    private func remove(_ plan: RemovalPlan) async {
        guard !isBusy, !isEmptyingTrash, report == nil, !plan.items.isEmpty else { return }
        confirmation = nil
        isRemoving = true
        let uninstaller = ApplicationUninstaller(inventory: inventory)
        let result = await Task.detached(priority: .userInitiated) {
            await uninstaller.remove(plan)
        }.value
        await loadInventory()
        await refreshStorage(forceTrashScan: true)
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
