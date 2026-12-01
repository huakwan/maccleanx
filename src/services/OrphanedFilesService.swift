import Darwin
import Foundation

struct OrphanedFilesService: Sendable {
    var homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    var applicationFolders: [URL] = [
        URL(fileURLWithPath: "/Applications", isDirectory: true),
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true),
        URL(fileURLWithPath: "/System/Applications", isDirectory: true),
        URL(fileURLWithPath: "/System/Library/CoreServices", isDirectory: true)
    ]
    var unlockItem: @Sendable (URL) -> Void = { url in
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/chflags")
        process.arguments = ["-R", "nouchg", url.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
    }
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
        ("Library/Internet Plug-Ins", "Internet Plug-Ins"),
        ("Library/LaunchAgents", "Launch Agents"),
        ("Library/Preferences", "Preferences"),
        ("Library/PreferencePanes", "Preference Panes"),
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
        "automator", "locationaccessstored", "spotlight", "cef", "daemonnameoridentifierhere"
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

        let itemPath = url.standardized.path
        let parentPath = url.deletingLastPathComponent().standardized.path
        let caseInsensitive = !homeDirectory.volumeSupportsCaseSensitiveNames

        let rootPaths = Self.roots.map {
            homeDirectory.appendingPathComponent($0.relativePath, isDirectory: true).standardized.path
        }
        let isRootItself = rootPaths.contains { rootPath in
            caseInsensitive ? rootPath.caseInsensitiveCompare(itemPath) == .orderedSame : rootPath == itemPath
        }
        if isRootItself {
            return false
        }

        return rootPaths.contains { rootPath in
            let isDirectChild = caseInsensitive
                ? parentPath.caseInsensitiveCompare(rootPath) == .orderedSame
                : parentPath == rootPath
            return isDirectChild && !Self.isSkipped(url)
        }
    }

    func scan(runningIdentifiers: Set<String>) -> [OrphanedFile] {
        let installedIdentifiers = installedAppIdentifiers(runningIdentifiers: runningIdentifiers)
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
                      !isRelatedOrExcluded(
                          child,
                          relativeRoot: root.relativePath,
                          installedIdentifiers: installedIdentifiers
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
                        identity: identity
                    )
                )
            }
        }

        items.sort { first, second in
            if first.size != second.size {
                return first.size > second.size
            }
            let order = first.name.localizedStandardCompare(second.name)
            return order == .orderedSame ? first.url.path < second.url.path : order == .orderedAscending
        }

        return items
    }

    func remove(_ plan: OrphanedRemovalPlan) -> OrphanedRemovalReport {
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

            var lastError: Error?
            do {
                try moveToTrash(item.url)
            } catch {
                unlockItem(item.url)
                do {
                    try moveToTrash(item.url)
                } catch {
                    lastError = error
                }
            }

            if let error = lastError {
                failedCount += 1
                failures.append("\(item.url.displayPath): \(error.localizedDescription)")
                if isPermissionDenied(error) {
                    hasPermissionError = true
                }
            } else if item.url.lstatExists {
                failedCount += 1
                failures.append("\(item.url.displayPath): the item could not be moved to Trash.")
            } else {
                movedCount += 1
                freedBytes += item.size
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

    private func installedAppIdentifiers(runningIdentifiers: Set<String>) -> Set<String> {
        var identifiers: Set<String> = []
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey, .isVolumeKey]

        for folder in applicationFolders where folder.hasUnredirectedPath {
            guard let enumerator = FileManager.default.enumerator(
                at: folder,
                includingPropertiesForKeys: Array(keys),
                options: [.skipsHiddenFiles],
                errorHandler: { _, _ in true }
            ) else {
                continue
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
                    collectAppIdentifiers(from: url, into: &identifiers)
                } else if values.isPackage == true {
                    enumerator.skipDescendants()
                }
            }
        }

        for runningID in runningIdentifiers {
            let formatted = Self.pearFormat(runningID)
            if formatted.count >= 5 {
                identifiers.insert(formatted)
            }
        }

        return identifiers
    }

    private func collectAppIdentifiers(from appURL: URL, into identifiers: inout Set<String>) {
        let appBaseName = Self.pearFormat(appURL.deletingPathExtension().lastPathComponent)
        if appBaseName.count >= 5 {
            identifiers.insert(appBaseName)
        }

        let infoURL = appURL.appendingPathComponent("Contents/Info.plist")
        if let info = NSDictionary(contentsOf: infoURL) {
            for key in ["CFBundleIdentifier", "CFBundleDisplayName", "CFBundleName"] {
                if let value = info[key] as? String {
                    let formatted = Self.pearFormat(value)
                    if formatted.count >= 5 {
                        identifiers.insert(formatted)
                    }
                }
            }
        }

        let plugInsURL = appURL.appendingPathComponent("Contents/PlugIns", isDirectory: true)
        if let plugIns = try? FileManager.default.contentsOfDirectory(
            at: plugInsURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) {
            for plugin in plugIns where plugin.pathExtension.lowercased() == "appex" {
                let pluginInfoURL = plugin.appendingPathComponent("Contents/Info.plist")
                if let pluginInfo = NSDictionary(contentsOf: pluginInfoURL),
                   let pluginID = pluginInfo["CFBundleIdentifier"] as? String {
                    let formatted = Self.pearFormat(pluginID)
                    if formatted.count >= 5 {
                        identifiers.insert(formatted)
                    }
                }
            }
        }
    }

    private func containerBundleIdentifier(at url: URL) -> String? {
        let metadataURL = url.appendingPathComponent(".com.apple.containermanagerd.metadata.plist")
        guard let metadata = NSDictionary(contentsOf: metadataURL) else { return nil }
        return metadata["MCMMetadataIdentifier"] as? String
    }

    private func isRelatedOrExcluded(
        _ url: URL,
        relativeRoot: String,
        installedIdentifiers: Set<String>
    ) -> Bool {
        let normalizedName = Self.pearFormat(url.lastPathComponent)
        let normalizedPath = Self.pearFormat(url.standardized.path)

        if relativeRoot == "Library/Containers",
           let containerBundleID = containerBundleIdentifier(at: url) {
            let formattedMeta = Self.pearFormat(containerBundleID)
            if Self.skipTerms.contains(where: { formattedMeta.contains($0) }) {
                return true
            }
            if installedIdentifiers.contains(where: { identifier in
                formattedMeta.contains(identifier) || (formattedMeta.count >= 5 && identifier.contains(formattedMeta))
            }) {
                return true
            }
        }

        if Self.isUUIDFormatted(normalizedName) {
            return true
        }

        return installedIdentifiers.contains { normalizedPath.contains($0) }
    }
}
