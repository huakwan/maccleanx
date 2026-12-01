import Foundation

struct AppUpdateService: Sendable {
    typealias DataFetcher = @Sendable (_ url: URL) async throws -> Data
    typealias InstalledCaskTokensProvider = @Sendable () -> Set<String>
    typealias HomebrewAvailableProvider = @Sendable () -> Bool

    static let current = AppUpdateService()
    static let defaultCaskAPIURL = URL(string: "https://formulae.brew.sh/api/cask.json")!

    private let fetcher: DataFetcher
    private let installedCaskTokensProvider: InstalledCaskTokensProvider
    private let isHomebrewAvailableProvider: HomebrewAvailableProvider
    private let caskAPIURL: URL

    init(
        fetcher: @escaping DataFetcher = { try await AppUpdateService.liveFetch(url: $0) },
        installedCaskTokensProvider: @escaping InstalledCaskTokensProvider = { AppUpdateService.liveInstalledCaskTokens() },
        isHomebrewAvailableProvider: @escaping HomebrewAvailableProvider = { HomebrewService.current.detectExecutablePath() != nil },
        caskAPIURL: URL = AppUpdateService.defaultCaskAPIURL
    ) {
        self.fetcher = fetcher
        self.installedCaskTokensProvider = installedCaskTokensProvider
        self.isHomebrewAvailableProvider = isHomebrewAvailableProvider
        self.caskAPIURL = caskAPIURL
    }

    struct CaskCatalogEntry: Equatable, Sendable {
        let token: String
        let version: String
        let homepage: URL?
        let downloadURL: URL?
        let appBundleNames: [String]
        let referencedBundleIDs: Set<String>
        let hasPkgArtifact: Bool
    }

    struct SparkleRelease: Equatable, Sendable {
        let version: String
        let downloadURL: URL?
        let releaseNotes: String?
    }

    struct BundleUpdateMetadata: Equatable, Sendable {
        let isAppStore: Bool
        let sparkleFeedURL: URL?
    }

    func checkUpdates(for apps: [InstalledApplication]) async -> AppUpdateSummary {
        guard !apps.isEmpty else {
            return AppUpdateSummary(checkedAt: Date(), results: [])
        }

        async let caskCatalogResult = fetchCaskCatalog()
        async let installedTokensTask = Task.detached(priority: .userInitiated) { [installedCaskTokensProvider] in
            installedCaskTokensProvider()
        }.value

        let (caskEntries, caskCatalogLoadFailed) = await caskCatalogResult
        let installedCaskTokens = await installedTokensTask
        let isHomebrewAvailable = isHomebrewAvailableProvider()

        let results = await withTaskGroup(of: AppUpdateResult.self, returning: [AppUpdateResult].self) { group in
            for app in apps {
                group.addTask {
                    await checkUpdate(
                        for: app,
                        caskEntries: caskEntries,
                        caskCatalogLoadFailed: caskCatalogLoadFailed,
                        installedCaskTokens: installedCaskTokens,
                        isHomebrewAvailable: isHomebrewAvailable
                    )
                }
            }

            var collected: [AppUpdateResult] = []
            collected.reserveCapacity(apps.count)
            for await result in group {
                collected.append(result)
            }
            return collected
        }

        return AppUpdateSummary(checkedAt: Date(), results: results)
    }

    private func fetchCaskCatalog() async -> (entries: [CaskCatalogEntry], failed: Bool) {
        do {
            let data = try await fetcher(caskAPIURL)
            let entries = try Self.parseCaskCatalog(data)
            return (entries, false)
        } catch {
            return ([], true)
        }
    }

    private func checkUpdate(
        for app: InstalledApplication,
        caskEntries: [CaskCatalogEntry],
        caskCatalogLoadFailed: Bool,
        installedCaskTokens: Set<String>,
        isHomebrewAvailable: Bool
    ) async -> AppUpdateResult {
        let currentVersion = app.version.trimmingCharacters(in: .whitespacesAndNewlines)
        if currentVersion.isEmpty {
            return AppUpdateResult(
                appURL: app.url,
                appName: app.name,
                bundleID: app.bundleID,
                currentVersion: app.version,
                status: .unableToCheck(reason: "No version metadata in app bundle")
            )
        }

        let normalizedBundleID = app.bundleID.lowercased()
        if normalizedBundleID.hasPrefix("com.apple.") && normalizedBundleID != "com.apple.iconcomposer" {
            return AppUpdateResult(
                appURL: app.url,
                appName: app.name,
                bundleID: app.bundleID,
                currentVersion: app.version,
                status: .unableToCheck(reason: "Managed by macOS Software Update")
            )
        }

        let matchedCask = Self.matchCask(for: app, in: caskEntries)
        let isInstalledViaBrew = matchedCask.map { installedCaskTokens.contains($0.token) } ?? false
        let brewEligible = Self.canUpdateViaHomebrew(
            appURL: app.url,
            cask: matchedCask,
            isHomebrewAvailable: isHomebrewAvailable
        )
        let metadata = Self.readBundleMetadata(at: app.url)

        if metadata.isAppStore {
            if let lookup = await fetchITunesLookup(bundleID: app.bundleID) {
                if AppVersionComparator.isNewer(lookup.version, than: currentVersion) {
                    return AppUpdateResult(
                        appURL: app.url,
                        appName: app.name,
                        bundleID: app.bundleID,
                        currentVersion: app.version,
                        status: .updateAvailable(
                            latestVersion: lookup.version,
                            source: .appStore,
                            actionURL: lookup.storeURL,
                            releaseNotes: nil,
                            caskToken: nil,
                            installedViaHomebrew: false,
                            canUpdateViaHomebrew: false
                        )
                    )
                }
                return AppUpdateResult(
                    appURL: app.url,
                    appName: app.name,
                    bundleID: app.bundleID,
                    currentVersion: app.version,
                    status: .upToDate(
                        latestVersion: lookup.version,
                        source: .appStore,
                        caskToken: nil,
                        installedViaHomebrew: false
                    )
                )
            }

            if metadata.sparkleFeedURL == nil && matchedCask == nil {
                return AppUpdateResult(
                    appURL: app.url,
                    appName: app.name,
                    bundleID: app.bundleID,
                    currentVersion: app.version,
                    status: .unableToCheck(reason: "App Store lookup unavailable")
                )
            }
        }

        if let feedURL = metadata.sparkleFeedURL,
           let data = try? await fetcher(feedURL),
           let release = Self.parseSparkleAppcast(data) {
            if AppVersionComparator.isNewer(release.version, than: currentVersion) {
                return AppUpdateResult(
                    appURL: app.url,
                    appName: app.name,
                    bundleID: app.bundleID,
                    currentVersion: app.version,
                    status: .updateAvailable(
                        latestVersion: release.version,
                        source: .sparkle,
                        actionURL: release.downloadURL ?? matchedCask?.homepage ?? matchedCask?.downloadURL,
                        releaseNotes: release.releaseNotes,
                        caskToken: matchedCask?.token,
                        installedViaHomebrew: isInstalledViaBrew,
                        canUpdateViaHomebrew: brewEligible
                    )
                )
            }
            return AppUpdateResult(
                appURL: app.url,
                appName: app.name,
                bundleID: app.bundleID,
                currentVersion: app.version,
                status: .upToDate(
                    latestVersion: release.version,
                    source: .sparkle,
                    caskToken: matchedCask?.token,
                    installedViaHomebrew: isInstalledViaBrew
                )
            )
        }

        if let cask = matchedCask {
            if AppVersionComparator.isRollingVersion(cask.version) {
                return AppUpdateResult(
                    appURL: app.url,
                    appName: app.name,
                    bundleID: app.bundleID,
                    currentVersion: app.version,
                    status: .unableToCheck(reason: "Homebrew Cask tracks rolling 'latest' version")
                )
            }

            let displayLatest = AppVersionComparator.normalize(cask.version)
            let latestVersion = displayLatest.isEmpty ? cask.version : displayLatest
            if AppVersionComparator.isNewer(cask.version, than: currentVersion) {
                return AppUpdateResult(
                    appURL: app.url,
                    appName: app.name,
                    bundleID: app.bundleID,
                    currentVersion: app.version,
                    status: .updateAvailable(
                        latestVersion: latestVersion,
                        source: .homebrewCask,
                        actionURL: cask.homepage ?? cask.downloadURL,
                        releaseNotes: nil,
                        caskToken: cask.token,
                        installedViaHomebrew: isInstalledViaBrew,
                        canUpdateViaHomebrew: brewEligible
                    )
                )
            }
            return AppUpdateResult(
                appURL: app.url,
                appName: app.name,
                bundleID: app.bundleID,
                currentVersion: app.version,
                status: .upToDate(
                    latestVersion: latestVersion,
                    source: .homebrewCask,
                    caskToken: cask.token,
                    installedViaHomebrew: isInstalledViaBrew
                )
            )
        }

        let reason = caskCatalogLoadFailed
            ? "No App Store or Sparkle feed; Homebrew catalog unavailable"
            : "No App Store, Sparkle feed, or Homebrew Cask match"
        return AppUpdateResult(
            appURL: app.url,
            appName: app.name,
            bundleID: app.bundleID,
            currentVersion: app.version,
            status: .unableToCheck(reason: reason)
        )
    }

    private func fetchITunesLookup(bundleID: String) async -> (version: String, storeURL: URL?)? {
        var components = URLComponents(string: "https://itunes.apple.com/lookup")
        components?.queryItems = [URLQueryItem(name: "bundleId", value: bundleID)]
        guard let url = components?.url, let data = try? await fetcher(url) else {
            return nil
        }
        return Self.parseITunesLookup(data)
    }

    // MARK: - Bundle Metadata

    static func readBundleMetadata(at appURL: URL) -> BundleUpdateMetadata {
        let contentsURL = appURL.appendingPathComponent("Contents", isDirectory: true)
        let receiptURL = contentsURL.appendingPathComponent("_MASReceipt/receipt", isDirectory: false)
        let isAppStore = FileManager.default.fileExists(atPath: receiptURL.path)

        let infoPlistURL = contentsURL.appendingPathComponent("Info.plist", isDirectory: false)
        var sparkleFeedURL: URL?
        if let data = try? Data(contentsOf: infoPlistURL),
           let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
           let rawFeed = plist["SUFeedURL"] as? String {
            let trimmed = rawFeed.trimmingCharacters(in: .whitespacesAndNewlines)
            if let parsed = URL(string: trimmed),
               let scheme = parsed.scheme?.lowercased(),
               scheme == "https" || scheme == "http" {
                sparkleFeedURL = parsed
            }
        }

        return BundleUpdateMetadata(isAppStore: isAppStore, sparkleFeedURL: sparkleFeedURL)
    }

    // MARK: - Parsers & Matchers

    static func parseITunesLookup(_ data: Data) -> (version: String, storeURL: URL?)? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]],
              let first = results.first,
              let rawVersion = first["version"] as? String else {
            return nil
        }
        let version = rawVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !version.isEmpty else { return nil }

        var storeURL: URL?
        if let trackID = first["trackId"] as? NSNumber {
            storeURL = URL(string: "macappstore://itunes.apple.com/app/id\(trackID.int64Value)")
        } else if let viewString = first["trackViewUrl"] as? String {
            storeURL = URL(string: viewString)
        }
        return (version, storeURL)
    }

    static func parseCaskCatalog(_ data: Data) throws -> [CaskCatalogEntry] {
        guard let rawItems = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }

        var entries: [CaskCatalogEntry] = []
        entries.reserveCapacity(rawItems.count)

        for item in rawItems {
            guard let token = item["token"] as? String, !token.isEmpty else { continue }
            let version = (item["version"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let homepage = (item["homepage"] as? String).flatMap(URL.init(string:))
            let downloadURL = (item["url"] as? String).flatMap(URL.init(string:))

            var appNames: [String] = []
            var bundleIDs: Set<String> = []
            var hasPkgArtifact = false

            if let artifacts = item["artifacts"] as? [Any] {
                for artifact in artifacts {
                    guard let dict = artifact as? [String: Any] else { continue }
                    if let pkgItems = dict["pkg"] as? [Any], !pkgItems.isEmpty {
                        hasPkgArtifact = true
                    } else if let pkgStr = dict["pkg"] as? String, !pkgStr.isEmpty {
                        hasPkgArtifact = true
                    }
                    if let apps = dict["app"] as? [Any] {
                        for appItem in apps {
                            if let str = appItem as? String {
                                let base = URL(fileURLWithPath: str).lastPathComponent.lowercased()
                                if !base.isEmpty { appNames.append(base) }
                            } else if let pair = appItem as? [Any], !pair.isEmpty {
                                var targetPath = pair[0] as? String
                                if pair.count > 1,
                                   let opts = pair[1] as? [String: Any],
                                   let renamed = opts["target"] as? String {
                                    targetPath = renamed
                                }
                                if let targetPath {
                                    let base = URL(fileURLWithPath: targetPath).lastPathComponent.lowercased()
                                    if !base.isEmpty { appNames.append(base) }
                                }
                            }
                        }
                    }

                    if let uninstallEntries = dict["uninstall"] as? [Any] {
                        for entry in uninstallEntries {
                            if let entryDict = entry as? [String: Any] {
                                collectQuitBundleIDs(from: entryDict["quit"], into: &bundleIDs)
                            }
                        }
                    } else if let uninstallDict = dict["uninstall"] as? [String: Any] {
                        collectQuitBundleIDs(from: uninstallDict["quit"], into: &bundleIDs)
                    }

                    if let zapEntries = dict["zap"] as? [Any] {
                        for entry in zapEntries {
                            if let entryDict = entry as? [String: Any] {
                                collectTrashBundleIDs(from: entryDict["trash"], into: &bundleIDs)
                            }
                        }
                    } else if let zapDict = dict["zap"] as? [String: Any] {
                        collectTrashBundleIDs(from: zapDict["trash"], into: &bundleIDs)
                    }
                }
            }

            guard !appNames.isEmpty else { continue }
            entries.append(
                CaskCatalogEntry(
                    token: token,
                    version: version,
                    homepage: homepage,
                    downloadURL: downloadURL,
                    appBundleNames: Array(Set(appNames)),
                    referencedBundleIDs: bundleIDs,
                    hasPkgArtifact: hasPkgArtifact
                )
            )
        }

        return entries
    }

    static func canUpdateViaHomebrew(
        appURL: URL,
        cask: CaskCatalogEntry?,
        isHomebrewAvailable: Bool
    ) -> Bool {
        guard isHomebrewAvailable, let cask, !cask.hasPkgArtifact else {
            return false
        }
        return appURL.deletingLastPathComponent().standardizedFileURL.path == "/Applications"
    }

    static func matchCask(for app: InstalledApplication, in entries: [CaskCatalogEntry]) -> CaskCatalogEntry? {
        let normalizedBundleID = app.bundleID.lowercased()
        if normalizedBundleID.hasPrefix("com.apple.") && normalizedBundleID != "com.apple.iconcomposer" {
            return nil
        }

        let targetAppName = app.url.lastPathComponent.lowercased()
        let candidates = entries.filter { entry in
            guard entry.appBundleNames.contains(targetAppName) else { return false }
            if !entry.referencedBundleIDs.isEmpty && !entry.referencedBundleIDs.contains(normalizedBundleID) {
                return false
            }
            return true
        }

        guard !candidates.isEmpty else { return nil }

        return candidates.min { lhs, rhs in
            let lhsMatchesID = lhs.referencedBundleIDs.contains(normalizedBundleID)
            let rhsMatchesID = rhs.referencedBundleIDs.contains(normalizedBundleID)
            if lhsMatchesID != rhsMatchesID {
                return lhsMatchesID
            }

            let lhsPre = isPrereleaseCaskToken(lhs.token)
            let rhsPre = isPrereleaseCaskToken(rhs.token)
            if lhsPre != rhsPre {
                return !lhsPre
            }

            if lhs.token.count != rhs.token.count {
                return lhs.token.count < rhs.token.count
            }
            return lhs.token < rhs.token
        }
    }

    static func parseSparkleAppcast(_ data: Data) -> SparkleRelease? {
        let parser = SparkleAppcastXMLParser(data: data)
        let items = parser.parse()
        var best: SparkleRelease?
        for item in items {
            guard !item.version.isEmpty else { continue }
            if let currentBest = best {
                if AppVersionComparator.isNewer(item.version, than: currentBest.version) {
                    best = item
                }
            } else {
                best = item
            }
        }
        return best
    }

    // MARK: - Helpers

    private static func isPrereleaseCaskToken(_ token: String) -> Bool {
        let lower = token.lowercased()
        let markers = ["@beta", "@nightly", "@dev", "@canary", "-beta", "-nightly"]
        return markers.contains { lower.contains($0) }
    }

    private static func collectQuitBundleIDs(from raw: Any?, into result: inout Set<String>) {
        if let single = raw as? String {
            let trimmed = single.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if isLikelyReverseDNS(trimmed) {
                result.insert(trimmed)
            }
        } else if let list = raw as? [Any] {
            for item in list {
                if let str = item as? String {
                    let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if isLikelyReverseDNS(trimmed) {
                        result.insert(trimmed)
                    }
                }
            }
        }
    }

    private static func collectTrashBundleIDs(from raw: Any?, into result: inout Set<String>) {
        let paths: [String]
        if let single = raw as? String {
            paths = [single]
        } else if let list = raw as? [Any] {
            paths = list.compactMap { $0 as? String }
        } else {
            return
        }

        for path in paths {
            var component = URL(fileURLWithPath: path).lastPathComponent.lowercased()
            for suffix in [".plist", ".savedstate", ".binarycookies"] {
                if component.hasSuffix(suffix) {
                    component = String(component.dropLast(suffix.count))
                    break
                }
            }
            if isLikelyReverseDNS(component) {
                result.insert(component)
            }
        }
    }

    private static func isLikelyReverseDNS(_ value: String) -> Bool {
        value.range(
            of: #"^[a-z0-9-]+(?:\.[a-z0-9-]+){2,}$"#,
            options: .regularExpression
        ) != nil
    }

    static func liveInstalledCaskTokens() -> Set<String> {
        guard let brew = HomebrewService.current.detectExecutablePath() else {
            return []
        }
        let env = HomebrewService.current.makeEnvironment(allowAutoUpdate: false)
        let result = HomebrewService.liveRun(executable: brew, arguments: ["list", "--cask", "-1"], environment: env)
        guard result.isSuccess else {
            return []
        }
        return Set(
            result.stdout
                .split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        )
    }

    static func liveFetch(url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("MacZestKit", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw NSError(
                domain: "AppUpdateService",
                code: http.statusCode,
                userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode) while fetching \(url.host ?? url.absoluteString)"]
            )
        }
        return data
    }
}

private final class SparkleAppcastXMLParser: NSObject, XMLParserDelegate {
    private let data: Data
    private var releases: [AppUpdateService.SparkleRelease] = []

    private var insideItem = false
    private var currentElement = ""
    private var textBuffer = ""

    private var shortVersionString = ""
    private var buildVersion = ""
    private var enclosureURL: URL?
    private var linkURL: URL?
    private var descriptionText = ""
    private var itemOS: String?

    init(data: Data) {
        self.data = data
    }

    func parse() -> [AppUpdateService.SparkleRelease] {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.shouldProcessNamespaces = false
        parser.parse()
        return releases
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let localName = Self.stripPrefix(elementName).lowercased()
        currentElement = localName
        textBuffer = ""

        if localName == "item" {
            insideItem = true
            shortVersionString = ""
            buildVersion = ""
            enclosureURL = nil
            linkURL = nil
            descriptionText = ""
            itemOS = nil
            return
        }

        guard insideItem else { return }

        if localName == "enclosure" {
            if let os = Self.attribute(attributeDict, matching: "os")?.lowercased(), !os.isEmpty {
                itemOS = os
            }
            if let shortVer = Self.attribute(attributeDict, matching: "shortVersionString"), !shortVer.isEmpty {
                shortVersionString = shortVer
            }
            if let ver = Self.attribute(attributeDict, matching: "version"), !ver.isEmpty {
                buildVersion = ver
            }
            if let rawURL = Self.attribute(attributeDict, matching: "url"),
               let parsed = URL(string: rawURL.trimmingCharacters(in: .whitespacesAndNewlines)) {
                enclosureURL = parsed
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard insideItem else { return }
        textBuffer.append(string)
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        guard insideItem, let text = String(data: CDATABlock, encoding: .utf8) else { return }
        textBuffer.append(text)
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        guard insideItem else { return }
        let localName = Self.stripPrefix(elementName).lowercased()
        let trimmed = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)

        switch localName {
        case "shortversionstring":
            if !trimmed.isEmpty { shortVersionString = trimmed }
        case "version":
            if !trimmed.isEmpty { buildVersion = trimmed }
        case "link":
            if !trimmed.isEmpty, let url = URL(string: trimmed) { linkURL = url }
        case "description":
            if !trimmed.isEmpty { descriptionText = trimmed }
        case "item":
            if itemOS == nil || itemOS == "macos" {
                let version = !shortVersionString.isEmpty ? shortVersionString : buildVersion
                if !version.isEmpty {
                    releases.append(
                        AppUpdateService.SparkleRelease(
                            version: version,
                            downloadURL: enclosureURL ?? linkURL,
                            releaseNotes: descriptionText.isEmpty ? nil : descriptionText
                        )
                    )
                }
            }
            insideItem = false
        default:
            break
        }

        currentElement = ""
        textBuffer = ""
    }

    private static func stripPrefix(_ name: String) -> String {
        if let colon = name.lastIndex(of: ":") {
            return String(name[name.index(after: colon)...])
        }
        return name
    }

    private static func attribute(_ dict: [String: String], matching localKey: String) -> String? {
        if let exact = dict[localKey] { return exact }
        let target = localKey.lowercased()
        for (key, value) in dict {
            if stripPrefix(key).lowercased() == target {
                return value
            }
        }
        return nil
    }
}
