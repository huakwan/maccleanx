import AppKit
import Foundation

struct ApplicationUninstaller: Sendable {
    let inventory: ApplicationInventory
    var moveToTrash: @Sendable (URL) throws -> Void = { url in
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }
    var isRunning: @Sendable (ApplicationInventory.AppBundle) async -> Bool = { await RunningApplications.contains($0) }
    var requestQuit: @Sendable (ApplicationInventory.AppBundle) async -> Void = { await RunningApplications.quit($0) }
    var isRelatedDataInUse: @Sendable (ApplicationInventory.AppBundle) async -> Bool = {
        await RunningApplications.mayBeUsingRelatedData($0)
    }
    var hasUnresolvedCopy: @Sendable (ApplicationInventory.AppBundle) async -> Bool = {
        await RunningApplications.hasUnresolvedCopy($0)
    }

    func remove(_ plan: RemovalPlan) async -> RemovalReport {
        var report = RemovalReport(profileOnly: plan.profileOnly)
        let bundles = inventory.installedBundles()
        let counts = inventory.bundleCounts(bundles)

        for item in plan.items {
            let app = item.app
            guard let current = inventory.appBundle(at: app.url),
                  current.bundleID == app.bundleID, current.identity == app.identity else {
                report.failures.append("\(app.name): the app changed or is no longer available. Refresh and review again.")
                continue
            }
            if await isRunning(current) {
                guard item.profile == nil else {
                    report.failures.append("\(app.name): quit the app and its running helpers before removing profile files.")
                    continue
                }
                if !item.removesApp {
                    guard !app.sharesSupportFiles, counts[app.bundleID.lowercased()] == 1 else {
                        report.failures.append("\(app.name): related files were kept because another copy shares them.")
                        continue
                    }
                    let allowed = Set(inventory.relatedFiles.locations(for: current, among: bundles).map { $0.0.path })
                    guard item.relatedFiles.contains(where: { canMove($0, among: allowed) }) else {
                        report.failures.append("\(app.name): the selected files changed or are no longer available. Refresh and review again.")
                        continue
                    }
                }
                await requestQuit(current)
                guard await !isRunning(current) else {
                    report.failures.append("\(app.name): the app or a helper is still running. Finish any save dialogs, quit it, and try again.")
                    continue
                }
                guard let rechecked = inventory.appBundle(at: app.url),
                      rechecked.bundleID == app.bundleID, rechecked.identity == app.identity else {
                    report.failures.append("\(app.name): the app changed while quitting. Refresh and review again.")
                    continue
                }
            }

            if item.removesApp {
                guard await !isRunning(current) else {
                    report.failures.append("\(app.name): the app started again before removal. Quit it and try again.")
                    continue
                }
                guard await !hasUnresolvedCopy(current) else {
                    report.failures.append("\(app.name): macOS could not verify the location of a running copy. Quit it and try again.")
                    continue
                }
                do {
                    try moveToTrash(app.url)
                    report.movedApps += 1
                } catch {
                    report.failures.append("\(app.url.displayPath): \(error.localizedDescription)")
                    continue
                }
            }

            guard !item.relatedFiles.isEmpty else { continue }
            let remaining = inventory.installedBundles()
            guard !app.sharesSupportFiles, counts[app.bundleID.lowercased()] == 1,
                  !remaining.contains(where: {
                      (item.removesApp || $0.url.path != current.url.path) &&
                          $0.bundleID.caseInsensitiveCompare(app.bundleID) == .orderedSame
                  })
            else {
                report.failures.append("\(app.name): related files were kept because another copy shares them.")
                continue
            }
            let installed = bundles + remaining
            let allowed: Set<String>
            if let profile = item.profile {
                let location = inventory.relatedFiles.chromeProfiles(for: current, among: installed)
                    .first { $0.data.path == profile.id.path }
                if let location {
                    allowed = Set([location.data, location.cache].compactMap { $0?.path })
                } else {
                    allowed = []
                }
                guard profile.canSelect, allowed == Set(item.relatedFiles.map(\.url.path)),
                      item.relatedFiles.allSatisfy({
                          $0.canSelect && FileIdentity($0.url) == $0.identity &&
                              (try? FileManager.default.contentsOfDirectory(
                                  at: $0.url, includingPropertiesForKeys: nil
                              )) != nil
                      })
                else {
                    report.failures.append("\(profile.name): the profile changed or is no longer available. Refresh and review again.")
                    continue
                }
            } else {
                allowed = Set(inventory.relatedFiles.locations(for: current, among: installed).map { $0.0.path })
            }

            for file in item.relatedFiles {
                guard canMove(file, among: allowed) else {
                    report.failures.append("\(file.url.displayPath): the file changed, is shared, or is no longer available.")
                    if item.profile != nil { break }
                    continue
                }
                var inUse = await isRunning(current)
                if !inUse { inUse = await isRelatedDataInUse(current) }
                if inUse {
                    report.failures.append("\(app.name): related files are still in use by a running app or helper.")
                    break
                }
                do {
                    try moveToTrash(file.url)
                    report.movedRelatedFiles += 1
                } catch {
                    report.failures.append("\(file.url.displayPath): \(error.localizedDescription)")
                    if item.profile != nil { break }
                }
            }
        }
        return report
    }

    private func canMove(_ file: RelatedFile, among allowed: Set<String>) -> Bool {
        file.canSelect && allowed.contains(file.url.path) && FileIdentity(file.url) == file.identity
    }
}
