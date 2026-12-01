import Darwin
import Foundation

extension URL {
    var displayPath: String { (path as NSString).abbreviatingWithTildeInPath }

    var hasUnredirectedPath: Bool {
        guard let values = try? resourceValues(forKeys: [.isSymbolicLinkKey, .volumeSupportsCaseSensitiveNamesKey]),
              values.isSymbolicLink == false else { return false }
        let resolved = resolvingSymlinksInPath().path
        let standardized = standardizedFileURL.path
        if resolved == standardized { return true }
        guard values.volumeSupportsCaseSensitiveNames == false else { return false }
        return resolved.caseInsensitiveCompare(standardized) == .orderedSame
    }
}

struct FileIdentity: Hashable, Sendable {
    let device: UInt64
    let inode: UInt64
    let creationDate: Date?

    init?(_ url: URL) {
        guard url.hasUnredirectedPath,
              let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let device = attributes[.systemNumber] as? NSNumber,
              let inode = attributes[.systemFileNumber] as? NSNumber else { return nil }
        self.device = device.uint64Value
        self.inode = inode.uint64Value
        creationDate = attributes[.creationDate] as? Date
    }
}

struct ApplicationInventory: Sendable {
    static let ownBundleID = "com.huakwan.maczestkit"
    private static let protectedBundleIDs = [ownBundleID, ownBundleID + ".dev"]
    private static let standaloneAppleBundleIDs: Set<String> = ["com.apple.iconcomposer"]
    let applicationFolders: [URL]
    let library: URL
    var darwinCache: URL? = nil

    var relatedFiles: RelatedFileDiscovery {
        RelatedFileDiscovery(library: library, darwinCache: darwinCache)
    }

    static var current: Self {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return Self(
            applicationFolders: [
                URL(fileURLWithPath: "/Applications", isDirectory: true),
                home.appendingPathComponent("Applications", isDirectory: true)
            ],
            library: home.appendingPathComponent("Library", isDirectory: true),
            darwinCache: RelatedFileDiscovery.userCacheDirectory()
        )
    }

    func scan(runningBundleIDs: Set<String>) -> [InstalledApplication] {
        let bundles = installedBundles()
        let counts = bundleCounts(bundles)
        return bundles.map { bundle in
            let sharesSupportFiles = counts[bundle.bundleID.lowercased(), default: 0] > 1
            let profiles = relatedFiles.chromeProfiles(for: bundle, among: bundles).compactMap { location -> ChromeProfile? in
                guard let data = relatedFile(at: location.data, kind: .browserProfile) else { return nil }
                return ChromeProfile(name: location.name, data: data, cache: location.cache.flatMap {
                    relatedFile(at: $0, kind: .cache)
                })
            }
            return InstalledApplication(
                url: bundle.url,
                name: bundle.name,
                bundleID: bundle.bundleID,
                version: bundle.version,
                size: measureSize(bundle.url).bytes,
                identity: bundle.identity,
                relatedFiles: sharesSupportFiles ? [] : relatedFiles.locations(for: bundle, among: bundles)
                    .compactMap { relatedFile(at: $0.0, kind: $0.1) },
                sharesSupportFiles: sharesSupportFiles,
                isRunning: bundle.bundleIDs.contains { runningBundleIDs.contains($0.lowercased()) },
                chromeProfiles: profiles
            )
        }
    }

    private func relatedFile(at url: URL, kind: RelatedFile.Kind) -> RelatedFile? {
        guard let identity = FileIdentity(url) else { return nil }
        let measurement = measureSize(url)
        return RelatedFile(url: url, kind: kind, size: measurement.bytes, identity: identity,
                           readStatus: measurement.status)
    }

    func installedBundles() -> [AppBundle] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey, .isVolumeKey]
        return applicationFolders.filter(\.hasUnredirectedPath).flatMap { folder in
            guard let entries = FileManager.default.enumerator(
                at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles],
                errorHandler: { _, _ in true }
            ) else { return [AppBundle]() }

            var apps: [AppBundle] = []
            for case let url as URL in entries {
                guard let values = try? url.resourceValues(forKeys: keys) else {
                    entries.skipDescendants()
                    continue
                }
                if values.isSymbolicLink == true || values.isVolume == true {
                    entries.skipDescendants()
                } else if url.pathExtension.lowercased() == "app" {
                    entries.skipDescendants()
                    if let bundle = appBundle(at: url) {
                        apps.append(bundle)
                    }
                } else if values.isPackage == true {
                    entries.skipDescendants()
                }
            }
            return apps
        }
    }

    func bundleCounts(_ bundles: [AppBundle]) -> [String: Int] {
        Dictionary(grouping: bundles, by: { $0.bundleID.lowercased() }).mapValues(\.count)
    }

    func appBundle(at url: URL) -> AppBundle? {
        guard url.pathExtension.lowercased() == "app",
              isInsideApplicationFolder(url),
              let identity = FileIdentity(url),
              (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return nil }

        guard let plist = bundleInfo(at: url),
              isApplicationBundle(at: url, plist: plist),
              !Self.isBrowserWebAppShim(plist: plist),
              let bundleID = plist["CFBundleIdentifier"] as? String,
              Self.isValidBundleID(bundleID) else { return nil }

        let normalizedID = bundleID.lowercased()
        guard !Self.protectedBundleIDs.contains(normalizedID),
              !normalizedID.hasPrefix("com.apple.") || Self.standaloneAppleBundleIDs.contains(normalizedID)
        else { return nil }

        return AppBundle(
            url: url,
            identity: identity,
            bundleID: bundleID,
            name: (plist["CFBundleDisplayName"] as? String ?? plist["CFBundleName"] as? String)
                .flatMap { $0.isEmpty ? nil : $0 } ?? url.deletingPathExtension().lastPathComponent,
            version: plist["CFBundleShortVersionString"] as? String ?? plist["CFBundleVersion"] as? String ?? "",
            alternateNames: [plist["CFBundleDisplayName"] as? String, plist["CFBundleName"] as? String,
                             url.deletingPathExtension().lastPathComponent].compactMap { $0 },
            embeddedIDs: embeddedBundleIDs(in: url, parentID: bundleID)
        )
    }

    private func isApplicationBundle(at url: URL, plist: [String: Any]) -> Bool {
        if let type = plist["CFBundlePackageType"] { return type as? String == "APPL" }

        // Some standalone apps, including Icon Composer, omit CFBundlePackageType.
        guard let name = plist["CFBundleExecutable"] as? String,
              !name.isEmpty, name != ".", name != "..", !name.contains("/") else { return false }
        let executable = url.appendingPathComponent("Contents/MacOS", isDirectory: true)
            .appendingPathComponent(name, isDirectory: false)
        return executable.hasUnredirectedPath &&
            (try? executable.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true &&
            FileManager.default.isExecutableFile(atPath: executable.path)
    }

    private static func isBrowserWebAppShim(plist: [String: Any]) -> Bool {
        plist["CrAppModeShortcutID"] != nil || plist["CrAppModeShortcutURL"] != nil
    }

    private static func isValidBundleID(_ id: String) -> Bool {
        id.range(of: #"^[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+$"#, options: .regularExpression) != nil
    }

    private func bundleInfo(at url: URL) -> [String: Any]? {
        let plistURL = url.appendingPathComponent("Contents/Info.plist")
        guard plistURL.hasUnredirectedPath, let data = try? Data(contentsOf: plistURL) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }

    private func embeddedBundleIDs(in app: URL, parentID: String) -> Set<String> {
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        let plugins = contents.appendingPathComponent("PlugIns", isDirectory: true)
        let folders = ["Frameworks", "Helpers", "Library/LoginItems", "XPCServices"].map {
            contents.appendingPathComponent($0, isDirectory: true)
        }
        let frameworks = RelatedFileDiscovery.children(
            of: contents.appendingPathComponent("Frameworks", isDirectory: true)
        )
        let versionedHelpers = frameworks.filter { $0.pathExtension.lowercased() == "framework" }.flatMap {
            let versions = $0.appendingPathComponent("Versions", isDirectory: true)
            return RelatedFileDiscovery.children(of: versions).map {
                $0.appendingPathComponent("Helpers", isDirectory: true)
            }
        }

        let extensions: Set<String> = ["app", "xpc", "appex", "bundle", "plugin"]
        return Set((folders + [plugins] + versionedHelpers).flatMap { folder in
            RelatedFileDiscovery.children(of: folder).compactMap { child -> String? in
                let suffix = child.pathExtension.lowercased()
                guard extensions.contains(suffix), let plist = bundleInfo(at: child),
                      let id = plist["CFBundleIdentifier"] as? String, Self.isValidBundleID(id)
                else { return nil }
                if id.lowercased().hasPrefix(parentID.lowercased() + ".") { return id }

                // Some app extensions append a name directly, such as IconComposerThumbnailExtension.
                guard folder == plugins, suffix == "appex", id.hasPrefix(parentID),
                      id.dropFirst(parentID.count).first?.isUppercase == true, id.hasSuffix("Extension"),
                      let extensionInfo = plist["NSExtension"] as? [String: Any],
                      let point = extensionInfo["NSExtensionPointIdentifier"] as? String, !point.isEmpty
                else { return nil }
                return id
            }
        })
    }

    private func isInsideApplicationFolder(_ url: URL) -> Bool {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isVolumeKey]
        var parent = url.deletingLastPathComponent()
        guard applicationFolders.contains(where: { url.path.hasPrefix($0.path + "/") }),
              !url.lastPathComponent.hasPrefix(".") else { return false }

        while !applicationFolders.contains(where: { $0.path == parent.path }) {
            guard !parent.lastPathComponent.hasPrefix("."),
                  parent.pathExtension.lowercased() != "app",
                  let values = try? parent.resourceValues(forKeys: keys),
                  values.isDirectory == true, values.isPackage == false, values.isVolume == false else {
                return false
            }
            parent.deleteLastPathComponent()
        }
        return true
    }

    func measureSize(_ root: URL) -> (bytes: Int64, status: RelatedFile.ReadStatus) {
        let keys: Set<URLResourceKey> = [
            .isDirectoryKey,
            .isSymbolicLinkKey,
            .totalFileAllocatedSizeKey,
            .fileAllocatedSizeKey,
            .fileSizeKey
        ]
        var status = RelatedFile.ReadStatus.complete

        func record(_ error: Error, at url: URL) {
            let problem = error as NSError
            let underlying = problem.userInfo[NSUnderlyingErrorKey] as? NSError
            let causes = [problem, underlying].compactMap { $0 }
            if causes.contains(where: {
                ($0.domain == NSCocoaErrorDomain && $0.code == NSFileReadNoPermissionError) ||
                    ($0.domain == NSPOSIXErrorDomain && ($0.code == Int(EPERM) || $0.code == Int(EACCES)))
            }) {
                status = .permissionDenied
            } else if status == .complete {
                // Entries in live caches can disappear between enumeration and the size lookup.
                let disappeared = causes.contains {
                    ($0.domain == NSCocoaErrorDomain &&
                        ($0.code == NSFileNoSuchFileError || $0.code == NSFileReadNoSuchFileError)) ||
                        ($0.domain == NSPOSIXErrorDomain && $0.code == Int(ENOENT))
                }
                if url.path == root.path || !disappeared { status = .incomplete }
            }
        }

        do {
            let values = try root.resourceValues(forKeys: keys)
            if values.isSymbolicLink == true { return (0, .complete) }
            guard values.isDirectory == true else { return (values.allocatedDiskBytes, .complete) }
            guard let entries = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: Array(keys), errorHandler: { url, error in
                    record(error, at: url)
                    return true
                }
            ) else { return (0, status == .complete ? .incomplete : status) }

            var size: Int64 = 0
            for case let entry as URL in entries {
                do {
                    let values = try entry.resourceValues(forKeys: keys)
                    // The enumerator does not follow symlinks.
                    if values.isSymbolicLink != true, values.isDirectory == false {
                        size += values.allocatedDiskBytes
                    }
                } catch {
                    record(error, at: entry)
                }
            }
            return (size, status)
        } catch {
            record(error, at: root)
            return (0, status)
        }
    }

    struct AppBundle {
        let url: URL
        let identity: FileIdentity
        let bundleID: String
        let name: String
        let version: String
        let alternateNames: [String]
        let embeddedIDs: Set<String>

        var bundleIDs: [String] { [bundleID] + embeddedIDs }
    }
}
