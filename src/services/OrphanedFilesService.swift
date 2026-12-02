import AppKit
import Darwin
import Foundation

struct OrphanedFilesService: Sendable {
    private struct ScanFailure: Error {
        let message: String
    }

    private struct InstalledInventory {
        var appCount: Int = 0
        var substringIdentifiers: Set<String> = []
        var exactNames: Set<String> = []

        mutating func insert(_ rawValue: String, allowSubstring: Bool = true) {
            let formatted = OrphanedFilesService.pearFormat(rawValue)
            guard formatted.count >= 2 else { return }
            exactNames.insert(formatted)
            if allowSubstring, formatted.count >= 5 {
                substringIdentifiers.insert(formatted)
            }
        }
    }

    var homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    var applicationFolders: [URL] = [
        URL(fileURLWithPath: "/Applications", isDirectory: true),
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true),
        URL(fileURLWithPath: "/System/Applications", isDirectory: true),
        URL(fileURLWithPath: "/System/Library/CoreServices", isDirectory: true)
    ]
    var cliBinaryFolders: [URL] = [
        URL(fileURLWithPath: "/opt/homebrew/bin", isDirectory: true),
        URL(fileURLWithPath: "/usr/local/bin", isDirectory: true),
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin", isDirectory: true),
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cargo/bin", isDirectory: true),
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("go/bin", isDirectory: true),
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".go/bin", isDirectory: true)
    ]
    var homebrewPackageFolders: [URL] = [
        URL(fileURLWithPath: "/opt/homebrew/Cellar", isDirectory: true),
        URL(fileURLWithPath: "/opt/homebrew/Caskroom", isDirectory: true),
        URL(fileURLWithPath: "/usr/local/Cellar", isDirectory: true),
        URL(fileURLWithPath: "/usr/local/Caskroom", isDirectory: true)
    ]
    var systemServiceFolders: [URL] = [
        URL(fileURLWithPath: "/System/Library/LaunchAgents", isDirectory: true),
        URL(fileURLWithPath: "/System/Library/LaunchDaemons", isDirectory: true),
        URL(fileURLWithPath: "/usr/libexec", isDirectory: true)
    ]
    var isBundleRegistered: @Sendable (String) -> Bool = { bundleID in
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }
    var minimumInstalledAppCount: Int = 1
    var moveToTrash: @Sendable (URL) throws -> Void = { url in
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }

    static var current: Self { Self() }

    static let roots: [(relativePath: String, label: String)] = [
        ("Library/Application Scripts", "Application Scripts"),
        ("Library/Application Support", "Application Support"),
        ("Library/Application Support/Caches", "Application Support Caches"),
        (
            "Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments",
            "Recent Documents"
        ),
        ("Library/Containers", "Containers"),
        ("Library/HTTPStorages", "HTTP Storages"),
        ("Library/Preferences", "Preferences"),
        ("Library/Preferences/ByHost", "Preferences ByHost"),
        ("Library/Saved Application State", "Saved State"),
        ("Library/WebKit", "WebKit")
    ]

    static let skipTerms: [String] = [
        "apple", "temporary", "btserver", "proapps", "scripteditor", "ilife", "livefsd",
        "siritoday", "addressbook", "animoji", "appstore", "askpermission", "callhistory",
        "clouddocs", "diskimages", "dock", "facetime", "fileprovider", "instruments",
        "knowledge", "mobilesync", "syncservices", "homeenergyd", "icloud", "icdd",
        "networkserviceproxy", "familycircle", "geoservices", "installation", "passkit",
        "sharedimagecache", "desktop", "mbuseragent", "swiftpm", "baseband", "coresimulator",
        "photoslegacyupgrade", "photosupgrade", "siritts", "ipod", "globalpreferences",
        "apmanalytics", "apmexperiment", "avatarcache", "byhost", "contextstoreagent",
        "mobilemeaccounts", "mobiledocuments", "mobile", "intentbuilderc", "loginwindow",
        "momc", "replayd", "sharedfilelist", "clang", "audiocomponent", "csexattrcryptoservice",
        "livetranscriptionagent", "sandboxhelper", "statuskitagent", "betaenrollmentd",
        "contentlinkingd", "diagnosticextensionsd", "gamed", "heard", "homed",
        "itunescloudd", "lldb", "mds", "mediaanalysisd", "metrickitd", "mobiletimerd",
        "proactived", "ptpcamerad", "studentd", "talagent", "watchlistd", "apptranslocation",
        "xcrun", "dsstore", "caches", "crashreporter", "trash", "maczestkit", "pearcleaner",
        "amsdatamigratortool", "arfilecache", "assistant", "chromium", "cloudkit", "webkit",
        "databases", "diagnostic", "cache", "gamekit", "homebrew", "logi", "microsoft",
        "mozilla", "firefox", "brave", "safari", "sync", "google", "sentinel", "hexnode",
        "sentry", "tvappservices", "reminders", "pbs", "notarytool", "differentialprivacy",
        "storeassetd", "webpush", "storedownloadd", "fsck", "crash", "python", "discrecording",
        "photossearch", "pylint", "jamf", "scopedbookmarkagent", "anonymous", "identifier",
        "isolated", "nobackup", "privacypreservingmeasurement", "symbols", "stickersd",
        "privatecloudcomputed", "tipsd", "controlcenter", "contactsd", "staticcheck",
        "index", "segment", "sparkle", "summaryevents", "launchdarkly", "identityservicesd",
        "embeddedbinaryvalidationutility", "aaprofilepicture", "minilauncher", "jna",
        "automator", "locationaccessstored", "spotlight", "cef", "daemonnameoridentifierhere",
        "cups"
    ]

    private static let knownFileSuffixes = [".plist", ".savedState", ".binarycookies", ".sfl2", ".sfl3", ".sfl4"]

    private static let commonReverseDNSTLDs: Set<String> = [
        "com", "org", "net", "io", "app", "dev", "co", "me", "us", "uk", "de", "jp",
        "fr", "ch", "nl", "eu", "ai", "so", "to", "sh", "gg", "fm", "tv", "cc", "it",
        "kr", "cn", "au", "ca", "ru", "se", "no", "fi", "es", "pl", "cz", "at", "be",
        "dk", "nz", "sg", "th", "tw", "hk", "in", "br", "mx"
    ]

    private static let nestedBundleExtensions: Set<String> = ["app", "appex", "xpc", "systemextension"]

    private static let nestedBundleSubdirectories = [
        "PlugIns",
        "Library/LoginItems",
        "XPCServices",
        "Library/LaunchServices",
        "Helpers",
        "Library/SystemExtensions",
        "Frameworks"
    ]

    private static let bundleInfoKeys = [
        "CFBundleIdentifier",
        "CFBundleDisplayName",
        "CFBundleName",
        "CFBundleExecutable"
    ]

    static func pearFormat(_ value: String) -> String {
        var result = ""
        result.reserveCapacity(value.count)
        for scalar in value.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                result.unicodeScalars.append(scalar)
            }
        }
        return result.lowercased()
    }

    static func isUUIDFormatted(_ normalizedName: String) -> Bool {
        normalizedName.count == 32 && normalizedName.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 48 && scalar.value <= 57) ||
                (scalar.value >= 97 && scalar.value <= 102)
        }
    }

    static func strippingKnownSuffix(_ filename: String) -> String {
        let lowercased = filename.lowercased()
        for suffix in knownFileSuffixes where lowercased.hasSuffix(suffix.lowercased()) {
            return String(filename.dropLast(suffix.count))
        }
        return filename
    }

    static func extractedBundleIdentifier(from filename: String) -> String? {
        let stem = strippingKnownSuffix(filename)
        var segments = stem.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        if segments.count >= 2,
           let trailing = segments.last,
           trailing.count == 36,
           trailing.contains("-"),
           UUID(uuidString: trailing) != nil {
            segments.removeLast()
        }

        let isValidSegment: (String) -> Bool = { segment in
            !segment.isEmpty && segment.unicodeScalars.allSatisfy { scalar in
                (scalar.value >= 48 && scalar.value <= 57) ||
                    (scalar.value >= 65 && scalar.value <= 90) ||
                    (scalar.value >= 97 && scalar.value <= 122) ||
                    scalar.value == 95 || scalar.value == 45
            }
        }
        guard segments.allSatisfy(isValidSegment) else { return nil }

        if segments.count >= 3 {
            return segments.joined(separator: ".")
        }
        if segments.count == 2, commonReverseDNSTLDs.contains(segments[0].lowercased()) {
            return segments.joined(separator: ".")
        }
        return nil
    }

    static func isSkipped(_ url: URL) -> Bool {
        if SystemJunkService.isProtected(url) {
            return true
        }
        let normalizedName = pearFormat(url.lastPathComponent)
        return skipTerms.contains { normalizedName.contains($0) }
    }

    func isEligible(_ url: URL) -> Bool {
        let homePath = homeDirectory.standardized.path
        guard !homePath.isEmpty,
              !url.pathComponents.contains("..") else {
            return false
        }

        if url.lstatExists, !url.hasUnredirectedPath {
            return false
        }

        return matchingRelativeRoot(for: url) != nil && !Self.isSkipped(url)
    }

    func scan(runningIdentifiers: Set<String>) -> OrphanedScanOutcome {
        let inventory: InstalledInventory
        switch collectInstalledInventory(runningIdentifiers: runningIdentifiers) {
        case .success(let collected):
            inventory = collected
        case .failure(let failure):
            return .failed(failure.message)
        }

        var items: [OrphanedFile] = []
        var seenPaths: Set<String> = []

        for root in Self.roots {
            let rootURL = homeDirectory.appendingPathComponent(root.relativePath, isDirectory: true)
            guard rootURL.hasUnredirectedPath,
                  let children = try? FileManager.default.contentsOfDirectory(
                      at: rootURL,
                      includingPropertiesForKeys: nil,
                      options: []
                  ) else {
                continue
            }

            for child in children {
                let standardizedKey = child.standardized.path.lowercased()
                guard seenPaths.insert(standardizedKey).inserted else { continue }

                let name = child.lastPathComponent
                guard name != ".DS_Store",
                      isEligible(child),
                      let identity = FileIdentity(child),
                      let confidence = classifyOrphan(
                          child,
                          relativeRoot: root.relativePath,
                          inventory: inventory
                      ) else {
                    continue
                }

                let size = child.allocatedDiskSize()
                guard size > 0 else { continue }

                items.append(
                    OrphanedFile(
                        url: child,
                        name: name,
                        location: root.label,
                        size: size,
                        identity: identity,
                        confidence: confidence
                    )
                )
            }
        }

        items.sort { first, second in
            if first.confidence != second.confidence {
                return first.confidence < second.confidence
            }
            if first.size != second.size {
                return first.size > second.size
            }
            let order = first.name.localizedStandardCompare(second.name)
            return order == .orderedSame ? first.url.path < second.url.path : order == .orderedAscending
        }

        return .completed(items)
    }

    func remove(_ plan: OrphanedRemovalPlan, runningIdentifiers: Set<String> = []) -> OrphanedRemovalReport {
        let inventory: InstalledInventory
        switch collectInstalledInventory(runningIdentifiers: runningIdentifiers) {
        case .success(let collected):
            inventory = collected
        case .failure(let failure):
            return OrphanedRemovalReport(
                movedCount: 0,
                freedBytes: 0,
                failedCount: plan.items.count,
                failures: plan.items.map { "\($0.url.displayPath): \(failure.message)" },
                hasPermissionError: false
            )
        }

        var movedCount = 0
        var freedBytes: Int64 = 0
        var failedCount = 0
        var failures: [String] = []
        var hasPermissionError = false

        for item in plan.items {
            guard isEligible(item.url),
                  FileIdentity(item.url) == item.identity else {
                failedCount += 1
                failures.append("\(item.url.displayPath): the item changed or is no longer available.")
                continue
            }

            guard let relativeRoot = matchingRelativeRoot(for: item.url),
                  classifyOrphan(item.url, relativeRoot: relativeRoot, inventory: inventory) != nil else {
                failedCount += 1
                failures.append("\(item.url.displayPath): skipped because it now belongs to an installed or running app.")
                continue
            }

            do {
                try moveToTrash(item.url)
                if item.url.lstatExists {
                    failedCount += 1
                    failures.append("\(item.url.displayPath): the item could not be moved to Trash.")
                } else {
                    movedCount += 1
                    freedBytes += item.size
                }
            } catch {
                failedCount += 1
                let isLocked = (try? item.url.resourceValues(forKeys: [.isUserImmutableKey]).isUserImmutable) == true
                if isLocked {
                    failures.append("\(item.url.displayPath): item is locked. Unlock it in Finder before moving to Trash.")
                } else {
                    failures.append("\(item.url.displayPath): \(error.localizedDescription)")
                    if isPermissionDenied(error) {
                        hasPermissionError = true
                    }
                }
            }
        }

        return OrphanedRemovalReport(
            movedCount: movedCount,
            freedBytes: freedBytes,
            failedCount: failedCount,
            failures: failures,
            hasPermissionError: hasPermissionError
        )
    }

    private func matchingRelativeRoot(for url: URL) -> String? {
        let itemPath = url.standardized.path
        let parentPath = url.deletingLastPathComponent().standardized.path
        let caseInsensitive = !homeDirectory.volumeSupportsCaseSensitiveNames

        let rootEntries = Self.roots.map { root in
            (
                relativePath: root.relativePath,
                path: homeDirectory.appendingPathComponent(root.relativePath, isDirectory: true).standardized.path
            )
        }

        let isRootItself = rootEntries.contains { entry in
            caseInsensitive ? entry.path.caseInsensitiveCompare(itemPath) == .orderedSame : entry.path == itemPath
        }
        guard !isRootItself else { return nil }

        return rootEntries.first { entry in
            caseInsensitive
                ? parentPath.caseInsensitiveCompare(entry.path) == .orderedSame
                : parentPath == entry.path
        }?.relativePath
    }

    private func isPermissionDenied(_ error: Error) -> Bool {
        let nsError = error as NSError
        var candidates: [NSError] = [nsError]
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
            candidates.append(underlying)
        }
        for candidate in candidates {
            let isCocoa = candidate.domain == NSCocoaErrorDomain
                && (candidate.code == NSFileWriteNoPermissionError || candidate.code == NSFileReadNoPermissionError)
            let isPOSIX = candidate.domain == NSPOSIXErrorDomain
                && (candidate.code == Int(EPERM) || candidate.code == Int(EACCES))
            if isCocoa || isPOSIX {
                return true
            }
        }
        return false
    }

    private func collectInstalledInventory(runningIdentifiers: Set<String>) -> Result<InstalledInventory, ScanFailure> {
        var inventory = InstalledInventory()
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey, .isVolumeKey]

        for folder in applicationFolders {
            guard folder.lstatExists else { continue }
            guard folder.hasUnredirectedPath else {
                return .failure(ScanFailure(
                    message: "Could not read installed applications folder (\(folder.displayPath)). Scan stopped to avoid false positives."
                ))
            }
            do {
                _ = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            } catch {
                return .failure(ScanFailure(
                    message: "Could not read installed applications folder (\(folder.displayPath)). Scan stopped to avoid false positives."
                ))
            }

            guard let enumerator = FileManager.default.enumerator(
                at: folder,
                includingPropertiesForKeys: Array(keys),
                options: [.skipsHiddenFiles],
                errorHandler: { _, _ in true }
            ) else {
                return .failure(ScanFailure(
                    message: "Could not read installed applications folder (\(folder.displayPath)). Scan stopped to avoid false positives."
                ))
            }

            for case let url as URL in enumerator {
                guard let values = try? url.resourceValues(forKeys: keys) else {
                    enumerator.skipDescendants()
                    continue
                }
                if values.isSymbolicLink == true || values.isVolume == true {
                    enumerator.skipDescendants()
                    continue
                }
                if url.pathExtension.lowercased() == "app" {
                    enumerator.skipDescendants()
                    inventory.appCount += 1
                    collectAppIdentifiers(from: url, into: &inventory)
                } else if values.isPackage == true {
                    enumerator.skipDescendants()
                }
            }
        }

        guard inventory.appCount >= minimumInstalledAppCount else {
            return .failure(ScanFailure(
                message: "No installed applications were detected. Scan stopped to avoid false positives."
            ))
        }

        for runningID in runningIdentifiers {
            inventory.insert(runningID)
        }

        collectCLIToolAndHomebrewNames(into: &inventory)
        collectSystemServiceNames(into: &inventory)

        return .success(inventory)
    }

    private func collectAppIdentifiers(from appURL: URL, into inventory: inout InstalledInventory) {
        inventory.insert(appURL.deletingPathExtension().lastPathComponent)
        collectBundlePlistIdentifiers(at: appURL, into: &inventory)

        let contentsURL = appURL.appendingPathComponent("Contents", isDirectory: true)
        for subdirectory in Self.nestedBundleSubdirectories {
            let folderURL = contentsURL.appendingPathComponent(subdirectory, isDirectory: true)
            collectNestedBundles(in: folderURL, depthRemaining: 2, into: &inventory)
        }
    }

    private func collectBundlePlistIdentifiers(at bundleURL: URL, into inventory: inout InstalledInventory) {
        let infoURL = bundleURL.appendingPathComponent("Contents/Info.plist")
        guard let info = NSDictionary(contentsOf: infoURL) else { return }

        for key in Self.bundleInfoKeys {
            guard let value = info[key] as? String else { continue }
            inventory.insert(value)
            if key == "CFBundleIdentifier",
               let lastComponent = value.split(separator: ".").last {
                inventory.insert(String(lastComponent), allowSubstring: false)
            }
        }
    }

    private func collectNestedBundles(
        in folderURL: URL,
        depthRemaining: Int,
        into inventory: inout InstalledInventory
    ) {
        guard depthRemaining > 0,
              let children = try? FileManager.default.contentsOfDirectory(
                  at: folderURL,
                  includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                  options: [.skipsHiddenFiles]
              ) else {
            return
        }

        for child in children {
            guard let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  values.isSymbolicLink != true else {
                continue
            }
            let ext = child.pathExtension.lowercased()
            if Self.nestedBundleExtensions.contains(ext) {
                collectBundlePlistIdentifiers(at: child, into: &inventory)
            } else if values.isDirectory == true && depthRemaining > 1 {
                collectNestedBundles(in: child, depthRemaining: depthRemaining - 1, into: &inventory)
            }
        }
    }

    private func collectCLIToolAndHomebrewNames(into inventory: inout InstalledInventory) {
        for folder in cliBinaryFolders + homebrewPackageFolders {
            guard let children = try? FileManager.default.contentsOfDirectory(
                at: folder,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }
            for child in children {
                inventory.insert(child.lastPathComponent, allowSubstring: false)
            }
        }
    }

    private func collectSystemServiceNames(into inventory: inout InstalledInventory) {
        for folder in systemServiceFolders {
            guard let children = try? FileManager.default.contentsOfDirectory(
                at: folder,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }
            for child in children {
                if child.pathExtension.lowercased() == "plist" {
                    let stem = child.deletingPathExtension().lastPathComponent
                    inventory.insert(stem)
                    if let lastComponent = stem.split(separator: ".").last {
                        inventory.insert(String(lastComponent), allowSubstring: false)
                    }
                } else {
                    inventory.insert(child.lastPathComponent, allowSubstring: false)
                }
            }
        }
    }

    private func isRegisteredInLaunchServices(_ bundleID: String) -> Bool {
        if isBundleRegistered(bundleID) {
            return true
        }
        let segments = bundleID.split(separator: ".")
        if segments.count > 3 {
            return isBundleRegistered(segments.prefix(3).joined(separator: "."))
        }
        return false
    }

    private func containerBundleIdentifier(at url: URL) -> String? {
        let metadataURL = url.appendingPathComponent(".com.apple.containermanagerd.metadata.plist")
        guard let metadata = NSDictionary(contentsOf: metadataURL) else { return nil }
        return metadata["MCMMetadataIdentifier"] as? String
    }

    private func classifyOrphan(
        _ url: URL,
        relativeRoot: String,
        inventory: InstalledInventory
    ) -> OrphanedConfidence? {
        let normalizedName = Self.pearFormat(url.lastPathComponent)
        let normalizedStem = Self.pearFormat(Self.strippingKnownSuffix(url.lastPathComponent))
        let normalizedPath = Self.pearFormat(url.standardized.path)

        if Self.isUUIDFormatted(normalizedName) {
            return nil
        }

        if relativeRoot == "Library/Containers",
           let containerBundleID = containerBundleIdentifier(at: url) {
            let formattedMeta = Self.pearFormat(containerBundleID)
            if Self.skipTerms.contains(where: { formattedMeta.contains($0) }) {
                return nil
            }
            if inventory.exactNames.contains(formattedMeta) {
                return nil
            }
            if inventory.substringIdentifiers.contains(where: { identifier in
                formattedMeta.contains(identifier) || (formattedMeta.count >= 5 && identifier.contains(formattedMeta))
            }) {
                return nil
            }
            if isRegisteredInLaunchServices(containerBundleID) {
                return nil
            }
            return .likely
        }

        if inventory.exactNames.contains(normalizedName) ||
            (!normalizedStem.isEmpty && inventory.exactNames.contains(normalizedStem)) {
            return nil
        }

        if inventory.substringIdentifiers.contains(where: { normalizedPath.contains($0) }) {
            return nil
        }

        if let bundleID = Self.extractedBundleIdentifier(from: url.lastPathComponent) {
            if isRegisteredInLaunchServices(bundleID) {
                return nil
            }
            return .likely
        }

        return .needsReview
    }
}
