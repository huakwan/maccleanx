import Darwin
import Foundation

struct SystemJunkService: Sendable {
    var homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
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
        let homePath = homeDirectory.standardized.path
        guard !homePath.isEmpty,
              !url.pathComponents.contains("..") else {
            return false
        }

        if url.lstatExists, !url.hasUnredirectedPath {
            return false
        }

        let itemPath = url.standardized.path
        let caseInsensitive = !homeDirectory.volumeSupportsCaseSensitiveNames

        return Self.allowedRoots.contains { root in
            let rootURL = homeDirectory.appendingPathComponent(root, isDirectory: true)
            let rootPath = rootURL.standardized.path
            let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
            let isInside: Bool
            if caseInsensitive {
                isInside = itemPath.count > prefix.count &&
                    itemPath.lowercased().hasPrefix(prefix.lowercased())
            } else {
                isInside = itemPath.hasPrefix(prefix) && itemPath != rootPath
            }
            guard isInside else { return false }
            return root == ".Trash" || !Self.isProtected(url)
        }
    }

    func scan(runningIdentifiers: Set<String>) -> [JunkCategory] {
        JunkCategoryID.allCases.map { categoryID in
            var items: [JunkItem] = []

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
                    let name = child.lastPathComponent
                    guard name != ".DS_Store",
                          isDeletable(child),
                          let identity = FileIdentity(child) else {
                        continue
                    }

                    let size = child.allocatedDiskSize()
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

    func clean(_ plan: JunkCleanPlan) -> JunkCleanReport {
        let trashURL = homeDirectory.appendingPathComponent(".Trash", isDirectory: true)
        let trashPath = trashURL.standardized.path
        let trashPrefix = trashPath.hasSuffix("/") ? trashPath : trashPath + "/"
        let caseInsensitive = !homeDirectory.volumeSupportsCaseSensitiveNames

        var freedBytes: Int64 = 0
        var cleanedCount = 0
        var failedCount = 0

        for item in plan.items {
            guard isDeletable(item.url),
                  FileIdentity(item.url) == item.identity else {
                failedCount += 1
                continue
            }

            let itemPath = item.url.standardized.path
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

            if didRemove && !item.url.lstatExists {
                cleanedCount += 1
                freedBytes += item.size
            } else {
                failedCount += 1
            }
        }

        return JunkCleanReport(freedBytes: freedBytes, cleanedCount: cleanedCount, failedCount: failedCount)
    }
}

extension URL {
    var lstatExists: Bool {
        var st = stat()
        return lstat(path, &st) == 0
    }

    var volumeSupportsCaseSensitiveNames: Bool {
        (try? resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames) ?? false
    }

    func allocatedDiskSize() -> Int64 {
        let keys: Set<URLResourceKey> = [
            .isDirectoryKey,
            .isSymbolicLinkKey,
            .totalFileAllocatedSizeKey,
            .fileAllocatedSizeKey,
            .fileSizeKey
        ]
        guard let rootValues = try? resourceValues(forKeys: keys),
              rootValues.isSymbolicLink != true else {
            return 0
        }
        if rootValues.isDirectory != true {
            return allocatedBytes(from: rootValues)
        }

        guard let enumerator = FileManager.default.enumerator(
            at: self,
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
}
