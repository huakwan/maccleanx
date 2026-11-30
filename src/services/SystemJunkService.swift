import Darwin
import Foundation

struct SystemJunkService: Sendable {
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
    var removeItem: @Sendable (URL) throws -> Void = { url in
        try FileManager.default.removeItem(at: url)
    }

    static var current: Self { Self() }

    static let allowedRoots: [String] = JunkCategoryID.allCases.flatMap(\.relativeRoots)
    static let orphanedRoots: Set<String> = Set(JunkCategoryID.orphanedFiles.relativeRoots)

    static let protectedNames: Set<String> = [
        "cloudkit",
        "com.apple.akd",
        "com.apple.bird",
        "com.apple.clouddocs",
        "com.apple.cloudd",
        "com.apple.icloudhelper",
        "com.apple.homed",
        "com.apple.passd",
        "com.apple.nsurlsessiond",
        "com.apple.containermanagerd",
        "familycircle"
    ]

    static let protectedWords: [String] = [
        "keychain",
        "password",
        "1password",
        "bitwarden",
        "lastpass",
        "dashlane",
        "credential",
        "token",
        "auth",
        "account",
        "login"
    ]

    static let skipOrphanTerms: [String] = [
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
        "xcrun", "dsstore", "caches", "crashreporter", "trash", "maccleanx", "pearcleaner",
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

    static func isSkippedOrphan(_ url: URL) -> Bool {
        if isProtected(url) {
            return true
        }
        let normalizedName = pearFormat(url.lastPathComponent)
        return skipOrphanTerms.contains { normalizedName.contains($0) }
    }

    static func isProtected(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        return protectedNames.contains(name) || protectedWords.contains { name.contains($0) }
    }

    static func isUsedByRunningApp(name: String, runningIdentifiers: Set<String>) -> Bool {
        let lowercased = name.lowercased()
        return runningIdentifiers.contains { identifier in
            !identifier.isEmpty && (lowercased == identifier || lowercased.hasPrefix("\(identifier)."))
        }
    }

    func isDeletable(_ url: URL) -> Bool {
        let homePath = homeDirectory.standardizedFileURL.path
        guard !homePath.isEmpty,
              !url.pathComponents.contains("..") else {
            return false
        }

        if entryExists(url), !url.hasUnredirectedPath {
            return false
        }

        let itemPath = url.standardizedFileURL.path
        let parentPath = url.deletingLastPathComponent().standardizedFileURL.path
        let caseInsensitive = !volumeSupportsCaseSensitiveNames(at: homeDirectory)

        let rootPaths = Self.allowedRoots.map {
            homeDirectory.appendingPathComponent($0, isDirectory: true).standardizedFileURL.path
        }
        let isRootItself = rootPaths.contains { rootPath in
            caseInsensitive ? rootPath.caseInsensitiveCompare(itemPath) == .orderedSame : rootPath == itemPath
        }
        if isRootItself {
            return false
        }

        return Self.allowedRoots.contains { root in
            let rootURL = homeDirectory.appendingPathComponent(root, isDirectory: true)
            let rootPath = rootURL.standardizedFileURL.path
            let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
            let isInside: Bool
            if caseInsensitive {
                isInside = itemPath.count > prefix.count &&
                    itemPath.lowercased().hasPrefix(prefix.lowercased())
            } else {
                isInside = itemPath.hasPrefix(prefix) && itemPath != rootPath
            }
            guard isInside else { return false }
            if root == ".Trash" {
                return true
            }
            if Self.orphanedRoots.contains(root) {
                let isDirectChild = caseInsensitive
                    ? parentPath.caseInsensitiveCompare(rootPath) == .orderedSame
                    : parentPath == rootPath
                return isDirectChild && !Self.isSkippedOrphan(url)
            }
            return !Self.isProtected(url)
        }
    }

    func scan(runningIdentifiers: Set<String>) -> [JunkCategory] {
        let installedIdentifiers = installedAppIdentifiers(runningIdentifiers: runningIdentifiers)

        return JunkCategoryID.allCases.map { categoryID in
            var items: [JunkItem] = []
            var seenPaths: Set<String> = []

            for root in categoryID.relativeRoots {
                let rootURL = homeDirectory.appendingPathComponent(root, isDirectory: true)
                guard rootURL.hasUnredirectedPath,
                      let children = try? FileManager.default.contentsOfDirectory(
                          at: rootURL,
                          includingPropertiesForKeys: nil,
                          options: []
                      ) else {
                    continue
                }

                for child in children {
                    let standardizedKey = child.standardizedFileURL.path.lowercased()
                    guard seenPaths.insert(standardizedKey).inserted else { continue }

                    let name = child.lastPathComponent
                    guard name != ".DS_Store",
                          isDeletable(child),
                          let identity = FileIdentity(child) else {
                        continue
                    }

                    if categoryID == .orphanedFiles,
                       isRelatedOrExcludedOrphan(
                           child,
                           root: root,
                           installedIdentifiers: installedIdentifiers
                       ) {
                        continue
                    }

                    let size = measureAllocatedSize(of: child)
                    guard size > 0 else { continue }

                    let isInUse = categoryID == .userCaches &&
                        Self.isUsedByRunningApp(name: name, runningIdentifiers: runningIdentifiers)
                    let isSelected = categoryID.defaultSelected && !isInUse

                    items.append(
                        JunkItem(
                            url: child,
                            name: name,
                            size: size,
                            identity: identity,
                            isInUse: isInUse,
                            isSelected: isSelected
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

            return JunkCategory(id: categoryID, items: items)
        }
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

    private func isRelatedOrExcludedOrphan(
        _ url: URL,
        root: String,
        installedIdentifiers: Set<String>
    ) -> Bool {
        let normalizedName = Self.pearFormat(url.lastPathComponent)
        let normalizedPath = Self.pearFormat(url.standardizedFileURL.path)

        if root == "Library/Containers",
           let containerBundleID = containerBundleIdentifier(at: url) {
            let formattedMeta = Self.pearFormat(containerBundleID)
            if Self.skipOrphanTerms.contains(where: { formattedMeta.contains($0) }) {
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

    func clean(_ plan: JunkCleanPlan) -> JunkCleanReport {
        let trashURL = homeDirectory.appendingPathComponent(".Trash", isDirectory: true)
        let trashPath = trashURL.standardizedFileURL.path
        let trashPrefix = trashPath.hasSuffix("/") ? trashPath : trashPath + "/"
        let caseInsensitive = !volumeSupportsCaseSensitiveNames(at: homeDirectory)

        var freedBytes: Int64 = 0
        var cleanedCount = 0
        var failedCount = 0

        for item in plan.items {
            guard isDeletable(item.url),
                  FileIdentity(item.url) == item.identity else {
                failedCount += 1
                continue
            }

            let itemPath = item.url.standardizedFileURL.path
            let isInTrash = caseInsensitive
                ? itemPath.lowercased().hasPrefix(trashPrefix.lowercased())
                : itemPath.hasPrefix(trashPrefix)

            var didRemove = false
            do {
                try removeItem(item.url)
                didRemove = true
            } catch {
                if isInTrash {
                    unlockItem(item.url)
                    if (try? removeItem(item.url)) != nil {
                        didRemove = true
                    }
                }
            }

            if didRemove && !entryExists(item.url) {
                cleanedCount += 1
                freedBytes += item.size
            } else {
                failedCount += 1
            }
        }

        return JunkCleanReport(freedBytes: freedBytes, cleanedCount: cleanedCount, failedCount: failedCount)
    }

    private func measureAllocatedSize(of root: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [
            .isDirectoryKey,
            .isSymbolicLinkKey,
            .totalFileAllocatedSizeKey,
            .fileAllocatedSizeKey,
            .fileSizeKey
        ]
        guard let rootValues = try? root.resourceValues(forKeys: keys),
              rootValues.isSymbolicLink != true else {
            return 0
        }
        if rootValues.isDirectory != true {
            return allocatedBytes(from: rootValues)
        }

        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: Array(keys),
            options: [],
            errorHandler: { _, _ in true }
        ) else {
            return 0
        }

        var total: Int64 = 0
        for case let entry as URL in enumerator {
            guard let values = try? entry.resourceValues(forKeys: keys),
                  values.isSymbolicLink != true,
                  values.isDirectory != true else {
                continue
            }
            total += allocatedBytes(from: values)
        }
        return total
    }

    private func allocatedBytes(from values: URLResourceValues) -> Int64 {
        Int64(max(0, values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize ?? 0))
    }

    private func entryExists(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0
    }

    private func volumeSupportsCaseSensitiveNames(at url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames) ?? false
    }
}
