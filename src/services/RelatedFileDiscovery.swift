import Darwin
import Foundation

struct RelatedFileDiscovery {
    let library: URL
    let darwinCache: URL?

    func locations(
        for app: ApplicationInventory.AppBundle, among installed: [ApplicationInventory.AppBundle]
    ) -> [(URL, RelatedFile.Kind)] {
        let others = installed.filter { $0.url.path != app.url.path }
        let otherIDs = Set(others.flatMap(\.bundleIDs).map { $0.lowercased() })
        let mainID = app.bundleID.lowercased()
        let ids = [app.bundleID] + app.embeddedIDs.sorted().filter { !otherIDs.contains($0.lowercased()) }
        let idKeys = Set(ids.map { $0.lowercased() })

        var results: [(URL, RelatedFile.Kind)] = []
        if !otherIDs.contains(mainID) {
            results = ids.flatMap(exactLocations(for:))
            results += chromeLocations(for: mainID)
            results += hexLocations(for: mainID)
            results += recentDocuments(for: idKeys)
            results += hostPreferences(for: idKeys)
            if let darwinCache {
                results += Self.children(of: darwinCache).filter {
                    idKeys.contains($0.lastPathComponent.lowercased())
                }.map { ($0, .cache) }
            }
        }

        // A name can identify an app's data directory, but it is weaker evidence than a bundle ID.
        let otherNames = Set(others.flatMap(\.alternateNames).map { $0.lowercased() })
        let names = Set(app.alternateNames.map { $0.lowercased() }.filter {
            $0.count >= 3 && !$0.hasPrefix(".") && !$0.hasPrefix("com.apple.")
        }).subtracting(otherNames).subtracting(otherIDs).subtracting(idKeys)

        for (folder, kind) in [("Application Support", RelatedFile.Kind.namedSupport), ("Logs", .namedLogs)] {
            let root = library.appendingPathComponent(folder, isDirectory: true)
            results += Self.children(of: root).filter {
                names.contains($0.lastPathComponent.lowercased()) &&
                    (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            }.map { ($0, kind) }
        }

        enum Key: Hashable {
            case identity(FileIdentity)
            case path(String)
        }
        var seen = Set<Key>()
        return results.filter { url, _ in
            let key: Key = FileIdentity(url).map(Key.identity) ?? .path(url.path)
            return seen.insert(key).inserted
        }
    }

    private func hexLocations(for bundleID: String) -> [(URL, RelatedFile.Kind)] {
        // These are Hex.app's documented locations. Elixir's Hex uses ~/.hex.
        guard bundleID == "anomaly.hex" else { return [] }
        let home = library.deletingLastPathComponent()
        let paths: [(URL, RelatedFile.Kind)] = [
            (library.appendingPathComponent("Application Support/hex", isDirectory: true), .support),
            (home.appendingPathComponent(".config/hex", isDirectory: true), .configuration)
        ]
        return paths.filter { (try? $0.0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
    }

    private func exactLocations(for id: String) -> [(URL, RelatedFile.Kind)] {
        let paths: [(String, RelatedFile.Kind)] = [
            ("Caches/\(id)", .cache),
            ("Logs/\(id)", .logs),
            ("Preferences/\(id).plist", .preferences),
            ("Application Support/\(id)", .support),
            ("Application Scripts/\(id)", .applicationScripts),
            ("Containers/\(id)", .container),
            ("Saved Application State/\(id).savedState", .savedState),
            ("WebKit/\(id)", .webData),
            ("HTTPStorages/\(id)", .webData),
            ("HTTPStorages/\(id).binarycookies", .webData),
            ("Cookies/\(id).binarycookies", .webData)
        ]
        return paths.map { (library.appendingPathComponent($0.0), $0.1) }
    }

    private func chromeRoots(for bundleID: String) -> (data: URL, cache: URL)? {
        // Chrome's macOS profile and cache paths use its channel name under a shared vendor directory.
        let channel: String
        switch bundleID {
        case "com.google.chrome": channel = "Chrome"
        case "com.google.chrome.beta": channel = "Chrome Beta"
        case "com.google.chrome.dev": channel = "Chrome Dev"
        case "com.google.chrome.canary": channel = "Chrome Canary"
        case "com.google.chrome.for.testing": channel = "Chrome for Testing"
        default: return nil
        }

        return (
            library.appendingPathComponent("Application Support/Google/\(channel)", isDirectory: true),
            library.appendingPathComponent("Caches/Google/\(channel)", isDirectory: true)
        )
    }

    private func chromeLocations(for bundleID: String) -> [(URL, RelatedFile.Kind)] {
        guard let roots = chromeRoots(for: bundleID) else { return [] }
        let paths: [(URL, RelatedFile.Kind)] = [
            (roots.data, .browserProfile),
            (roots.cache, .cache)
        ]
        return paths.filter { (try? $0.0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
    }

    func chromeProfiles(
        for app: ApplicationInventory.AppBundle, among installed: [ApplicationInventory.AppBundle]
    ) -> [(name: String, data: URL, cache: URL?)] {
        let id = app.bundleID.lowercased()
        guard let roots = chromeRoots(for: id), !installed.contains(where: {
            $0.url.path != app.url.path && $0.bundleIDs.contains { $0.lowercased() == id }
        }) else { return [] }

        let names = chromeProfileNames(in: roots.data)
        return Self.children(of: roots.data).compactMap { directory in
            let folder = directory.lastPathComponent
            let preferences = directory.appendingPathComponent("Preferences")
            guard folder.range(of: #"\A(?:Default|Profile [0-9]+)\z"#, options: .regularExpression) != nil,
                  directory.hasUnredirectedPath, preferences.hasUnredirectedPath,
                  (try? preferences.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            else { return nil }

            let cache = roots.cache.appendingPathComponent(folder, isDirectory: true)
            let hasCache = cache.hasUnredirectedPath &&
                (try? cache.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            return (names[folder] ?? folder, directory, hasCache ? cache : nil)
        }
    }

    private func chromeProfileNames(in directory: URL) -> [String: String] {
        let localState = directory.appendingPathComponent("Local State")
        guard localState.hasUnredirectedPath,
              (try? localState.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              let data = try? Data(contentsOf: localState),
              let state = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let profiles = state["profile"] as? [String: Any],
              let cache = profiles["info_cache"] as? [String: [String: Any]]
        else { return [:] }

        return cache.compactMapValues {
            guard let name = $0["name"] as? String, !name.isEmpty else { return nil }
            return name
        }
    }

    private func recentDocuments(for ids: Set<String>) -> [(URL, RelatedFile.Kind)] {
        let root = library.appendingPathComponent(
            "Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments",
            isDirectory: true
        )
        return Self.children(of: root).filter {
            ["sfl", "sfl2", "sfl3", "sfl4"].contains($0.pathExtension.lowercased()) &&
                ids.contains($0.deletingPathExtension().lastPathComponent.lowercased()) &&
                (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }.map { ($0, .recentDocuments) }
    }

    private func hostPreferences(for ids: Set<String>) -> [(URL, RelatedFile.Kind)] {
        let root = library.appendingPathComponent("Preferences/ByHost", isDirectory: true)
        return Self.children(of: root).filter { url in
            let stem = url.deletingPathExtension()
            return url.pathExtension.lowercased() == "plist" && UUID(uuidString: stem.pathExtension) != nil &&
                ids.contains(stem.deletingPathExtension().lastPathComponent.lowercased()) &&
                (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }.map { ($0, .preferences) }
    }

    static func children(of root: URL) -> [URL] {
        guard root.hasUnredirectedPath else { return [] }
        let entries = try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey], options: [.skipsHiddenFiles]
        )
        return (entries ?? []).sorted { $0.path < $1.path }
    }

    static func userCacheDirectory() -> URL? {
        let key = _CS_DARWIN_USER_CACHE_DIR
        let size = confstr(key, nil, 0)
        guard size > 1 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard confstr(key, &buffer, size) == size else { return nil }
        let path = String(cString: buffer)
        // macOS may report the same directory under either /var or /private/var.
        let physicalPath = path.hasPrefix("/var/") ? "/private" + path : path
        return URL(fileURLWithPath: physicalPath, isDirectory: true)
    }
}
