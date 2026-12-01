import Foundation

struct HomebrewService: Sendable {
    typealias OutputHandler = @Sendable (String) -> Void
    typealias CommandRunner = @Sendable (_ executable: String, _ arguments: [String], _ environment: [String: String]) -> HomebrewCommandResult
    typealias StreamingCommandRunner = @Sendable (_ executable: String, _ arguments: [String], _ environment: [String: String], _ onOutput: @escaping OutputHandler) -> HomebrewCommandResult
    typealias DataFetcher = @Sendable (_ url: URL) async throws -> Data

    static let current = HomebrewService()

    private static let formulaAPIURL = URL(string: "https://formulae.brew.sh/api/formula.json")!
    private static let caskAPIURL = URL(string: "https://formulae.brew.sh/api/cask.json")!
    private static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/Homebrew/brew/releases/latest")!
    private static let defaultPath = "/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/local/sbin:/usr/bin:/bin:/usr/sbin:/sbin"

    private let candidatePaths: [String]
    private let isExecutable: @Sendable (String) -> Bool
    private let streamingRunner: StreamingCommandRunner
    private let fetcher: DataFetcher

    init(
        candidatePaths: [String] = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"],
        isExecutable: @escaping @Sendable (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) },
        runner: CommandRunner? = nil,
        fetcher: @escaping DataFetcher = { try await HomebrewService.liveFetch(url: $0) }
    ) {
        self.candidatePaths = candidatePaths
        self.isExecutable = isExecutable
        if let runner {
            self.streamingRunner = { executable, arguments, environment, onOutput in
                let result = runner(executable, arguments, environment)
                let output = result.combinedOutput
                if !output.isEmpty {
                    onOutput(output)
                }
                return result
            }
        } else {
            self.streamingRunner = { executable, arguments, environment, onOutput in
                HomebrewService.liveRunStreaming(
                    executable: executable,
                    arguments: arguments,
                    environment: environment,
                    onOutput: onOutput
                )
            }
        }
        self.fetcher = fetcher
    }

    func detectExecutablePath() -> String? {
        candidatePaths.first(where: isExecutable)
    }

    func loadStatus(shouldCancel: @Sendable () -> Bool = { false }) -> HomebrewStatusSnapshot {
        guard let brew = detectExecutablePath() else {
            return .missing
        }

        let env = makeEnvironment(allowAutoUpdate: false)
        if shouldCancel() { return .missing }
        let versionResult = streamingRunner(brew, ["--version"], env) { _ in }
        if shouldCancel() { return .missing }
        let prefixResult = streamingRunner(brew, ["--prefix"], env) { _ in }
        if shouldCancel() { return .missing }
        let formulaeResult = streamingRunner(brew, ["list", "--formula", "-1"], env) { _ in }
        if shouldCancel() { return .missing }
        let casksResult = streamingRunner(brew, ["list", "--cask", "-1"], env) { _ in }
        if shouldCancel() { return .missing }
        let outdatedResult = streamingRunner(brew, ["outdated", "--json=v2"], env) { _ in }
        if shouldCancel() { return .missing }
        let tapsResult = streamingRunner(brew, ["tap-info", "--json", "--installed"], env) { _ in }
        if shouldCancel() { return .missing }
        let cleanupResult = streamingRunner(brew, ["cleanup", "--dry-run"], env) { _ in }

        let version = Self.parseVersion(versionResult.stdout)
        let prefix = prefixResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let environment = HomebrewEnvironment(
            executablePath: brew,
            version: version.isEmpty ? "Homebrew" : version,
            prefix: prefix.isEmpty ? URL(fileURLWithPath: brew).deletingLastPathComponent().deletingLastPathComponent().path : prefix
        )

        let installedFormulae = Self.parseLineSet(formulaeResult.stdout)
        let installedCasks = Self.parseLineSet(casksResult.stdout)
        let outdated = Self.parseOutdatedJSON(Data(outdatedResult.stdout.utf8))
        let taps = Self.parseTapsJSON(Data(tapsResult.stdout.utf8))
        let cleanupPreview = Self.parseCleanupPreview(cleanupResult.combinedOutput)

        return HomebrewStatusSnapshot(
            environment: environment,
            installedFormulae: installedFormulae,
            installedCasks: installedCasks,
            outdated: outdated,
            taps: taps,
            cleanupPreview: cleanupPreview
        )
    }

    func updateBrew(onOutput: @escaping OutputHandler = { _ in }) -> HomebrewCommandResult {
        runBrew(["update"], allowAutoUpdate: true, onOutput: onOutput)
    }

    func upgradeAll(onOutput: @escaping OutputHandler = { _ in }) -> HomebrewCommandResult {
        runBrew(["upgrade"], onOutput: onOutput)
    }

    func upgradePackage(_ package: HomebrewOutdatedPackage, onOutput: @escaping OutputHandler = { _ in }) -> HomebrewCommandResult {
        upgradeCatalogPackage(name: package.name, kind: package.kind, onOutput: onOutput)
    }

    func runDoctor(onOutput: @escaping OutputHandler = { _ in }) -> (HomebrewDoctorReport, HomebrewCommandResult) {
        let result = runBrew(["doctor"], onOutput: onOutput)
        let report = Self.parseDoctorOutput(stdout: result.stdout, stderr: result.stderr, exitCode: result.exitCode)
        return (report, result)
    }

    func previewCleanup(pruneAll: Bool = false) -> HomebrewCleanupPreview {
        var args = ["cleanup", "--dry-run"]
        if pruneAll {
            args.append("--prune=all")
        }
        let result = runBrew(args)
        return Self.parseCleanupPreview(result.combinedOutput)
    }

    func runCleanup(pruneAll: Bool, onOutput: @escaping OutputHandler = { _ in }) -> HomebrewCommandResult {
        var args = ["cleanup"]
        if pruneAll {
            args.append("--prune=all")
        }
        return runBrew(args, onOutput: onOutput)
    }

    func fetchLatestVersion() async -> String? {
        guard let data = try? await fetcher(Self.latestReleaseAPIURL) else {
            return nil
        }
        return Self.parseLatestReleaseTag(data)
    }

    func fetchCatalog(
        installedFormulae: Set<String>,
        installedCasks: Set<String>
    ) async throws -> [HomebrewCatalogPackage] {
        async let formulaData = fetcher(Self.formulaAPIURL)
        async let caskData = fetcher(Self.caskAPIURL)
        return try Self.parseCatalog(
            formulaData: try await formulaData,
            caskData: try await caskData,
            installedFormulae: installedFormulae,
            installedCasks: installedCasks
        )
    }

    func installPackage(name: String, kind: HomebrewPackageKind, onOutput: @escaping OutputHandler = { _ in }) -> HomebrewCommandResult {
        packageCommand("install", name: name, kind: kind, onOutput: onOutput)
    }

    func uninstallPackage(name: String, kind: HomebrewPackageKind, onOutput: @escaping OutputHandler = { _ in }) -> HomebrewCommandResult {
        packageCommand("uninstall", name: name, kind: kind, onOutput: onOutput)
    }

    func upgradeCatalogPackage(name: String, kind: HomebrewPackageKind, onOutput: @escaping OutputHandler = { _ in }) -> HomebrewCommandResult {
        packageCommand("upgrade", name: name, kind: kind, onOutput: onOutput)
    }

    func installCaskForce(name: String, onOutput: @escaping OutputHandler = { _ in }) -> HomebrewCommandResult {
        guard let validated = validateHomebrewPackageName(name) else {
            let message = "Invalid package name '\(name)'."
            onOutput(message)
            return HomebrewCommandResult(
                command: "brew install --cask --force \(name)",
                exitCode: 2,
                stdout: "",
                stderr: message
            )
        }
        return runBrew(["install", "--cask", "--force", validated], onOutput: onOutput)
    }

    func addTap(_ rawName: String, onOutput: @escaping OutputHandler = { _ in }) -> HomebrewCommandResult {
        guard let tapName = validateHomebrewTapName(rawName) else {
            let message = "Invalid tap name. Use the format user/repo (for example, homebrew/cask-fonts)."
            onOutput(message)
            return HomebrewCommandResult(
                command: "brew tap \(rawName)",
                exitCode: 2,
                stdout: "",
                stderr: message
            )
        }
        return runBrew(["tap", tapName], onOutput: onOutput)
    }

    func removeTap(_ rawName: String, onOutput: @escaping OutputHandler = { _ in }) -> HomebrewCommandResult {
        guard let tapName = validateHomebrewTapName(rawName) else {
            let message = "Invalid tap name. Use the format user/repo."
            onOutput(message)
            return HomebrewCommandResult(
                command: "brew untap \(rawName)",
                exitCode: 2,
                stdout: "",
                stderr: message
            )
        }
        return runBrew(["untap", tapName], onOutput: onOutput)
    }

    private func packageCommand(
        _ subcommand: String,
        name: String,
        kind: HomebrewPackageKind,
        onOutput: @escaping OutputHandler = { _ in }
    ) -> HomebrewCommandResult {
        guard let validated = validateHomebrewPackageName(name) else {
            let message = "Invalid package name '\(name)'."
            onOutput(message)
            return HomebrewCommandResult(
                command: "brew \(subcommand) \(name)",
                exitCode: 2,
                stdout: "",
                stderr: message
            )
        }
        var args = [subcommand]
        if kind == .cask {
            args.append("--cask")
        }
        args.append(validated)
        return runBrew(args, onOutput: onOutput)
    }

    private func runBrew(
        _ arguments: [String],
        allowAutoUpdate: Bool = false,
        onOutput: @escaping OutputHandler = { _ in }
    ) -> HomebrewCommandResult {
        guard let brew = detectExecutablePath() else {
            let message = "Homebrew executable was not found in /opt/homebrew/bin or /usr/local/bin."
            onOutput(message)
            return HomebrewCommandResult(
                command: (["brew"] + arguments).joined(separator: " "),
                exitCode: 127,
                stdout: "",
                stderr: message
            )
        }
        return streamingRunner(brew, arguments, makeEnvironment(allowAutoUpdate: allowAutoUpdate), onOutput)
    }

    func makeEnvironment(allowAutoUpdate: Bool) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let existingPath = env["PATH"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        env["PATH"] = existingPath.isEmpty ? Self.defaultPath : "\(Self.defaultPath):\(existingPath)"
        env["HOMEBREW_NO_COLOR"] = "1"
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        env["NONINTERACTIVE"] = "1"
        if allowAutoUpdate {
            env.removeValue(forKey: "HOMEBREW_NO_AUTO_UPDATE")
        } else {
            env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        }
        return env
    }

    // MARK: - Live Process & Network

    private final class DataBox: @unchecked Sendable {
        var data = Data()
    }

    static func liveRun(
        executable: String,
        arguments: [String],
        environment: [String: String]
    ) -> HomebrewCommandResult {
        liveRunStreaming(executable: executable, arguments: arguments, environment: environment) { _ in }
    }

    static func liveRunStreaming(
        executable: String,
        arguments: [String],
        environment: [String: String],
        onOutput: @escaping OutputHandler
    ) -> HomebrewCommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = FileHandle.nullDevice

        let commandLabel = (["brew"] + arguments).joined(separator: " ")

        do {
            try process.run()
        } catch {
            onOutput(error.localizedDescription)
            return HomebrewCommandResult(
                command: commandLabel,
                exitCode: 1,
                stdout: "",
                stderr: error.localizedDescription
            )
        }

        let group = DispatchGroup()
        let stdoutBox = DataBox()
        let stderrBox = DataBox()
        let queue = DispatchQueue.global(qos: .userInitiated)

        group.enter()
        queue.async {
            let handle = stdoutPipe.fileHandleForReading
            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                stdoutBox.data.append(chunk)
                onOutput(String(decoding: chunk, as: UTF8.self))
            }
            group.leave()
        }

        group.enter()
        queue.async {
            let handle = stderrPipe.fileHandleForReading
            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                stderrBox.data.append(chunk)
                onOutput(String(decoding: chunk, as: UTF8.self))
            }
            group.leave()
        }

        process.waitUntilExit()
        group.wait()

        return HomebrewCommandResult(
            command: commandLabel,
            exitCode: process.terminationStatus,
            stdout: String(decoding: stdoutBox.data, as: UTF8.self),
            stderr: String(decoding: stderrBox.data, as: UTF8.self)
        )
    }

    static func liveFetch(url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        if url.host == "api.github.com" {
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("MacZestKit", forHTTPHeaderField: "User-Agent")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        return data
    }

    // MARK: - Pure Parsers

    static func parseLatestReleaseTag(_ data: Data) -> String? {
        guard !data.isEmpty,
              let dto = try? JSONDecoder().decode(LatestReleaseDTO.self, from: data) else {
            return nil
        }
        var tag = dto.tagName.trimmingCharacters(in: .whitespacesAndNewlines)
        if tag.hasPrefix("v") || tag.hasPrefix("V") {
            tag = String(tag.dropFirst())
        }
        return tag.isEmpty ? nil : tag
    }

    static func parseVersion(_ output: String) -> String {
        guard let firstLine = output
            .components(separatedBy: .newlines)
            .map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) })
            .first(where: { !$0.isEmpty }) else {
            return ""
        }
        if firstLine.hasPrefix("Homebrew ") {
            return String(firstLine.dropFirst("Homebrew ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return firstLine
    }

    static func parseLineSet(_ output: String) -> Set<String> {
        Set(
            output
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        )
    }

    static func parseOutdatedJSON(_ data: Data) -> [HomebrewOutdatedPackage] {
        guard !data.isEmpty,
              let decoded = try? JSONDecoder().decode(OutdatedResponseDTO.self, from: data) else {
            return []
        }

        let formulae = decoded.formulae.map { item in
            HomebrewOutdatedPackage(
                name: item.name,
                kind: .formula,
                installedVersion: item.installedVersions.joined(separator: ", "),
                currentVersion: item.currentVersion,
                isPinned: item.pinned ?? false
            )
        }
        let casks = decoded.casks.map { item in
            HomebrewOutdatedPackage(
                name: item.name,
                kind: .cask,
                installedVersion: item.installedVersions.values.joined(separator: ", "),
                currentVersion: item.currentVersion,
                isPinned: item.pinned ?? false
            )
        }

        return (formulae + casks).sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    static func parseDoctorOutput(stdout: String, stderr: String, exitCode: Int32) -> HomebrewDoctorReport {
        let combined = [stdout, stderr]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")

        let readyText = "Your system is ready to brew."
        if exitCode == 0 && (combined.isEmpty || combined.contains(readyText)) {
            return HomebrewDoctorReport(
                isHealthy: true,
                warnings: [],
                rawOutput: combined.isEmpty ? readyText : combined
            )
        }

        var warnings: [String] = []
        var currentBlock: [String] = []
        var isCollectingWarning = false

        for line in combined.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("Warning:") {
                if isCollectingWarning {
                    let block = currentBlock.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !block.isEmpty {
                        warnings.append(block)
                    }
                }
                let body = String(trimmed.dropFirst("Warning:".count)).trimmingCharacters(in: .whitespaces)
                currentBlock = body.isEmpty ? [] : [body]
                isCollectingWarning = true
            } else if isCollectingWarning {
                currentBlock.append(line)
            }
        }
        if isCollectingWarning {
            let block = currentBlock.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !block.isEmpty {
                warnings.append(block)
            }
        }

        let cleanedWarnings = warnings.filter { !$0.isEmpty }
        if cleanedWarnings.isEmpty && !combined.isEmpty {
            return HomebrewDoctorReport(
                isHealthy: false,
                warnings: [combined],
                rawOutput: combined
            )
        }

        return HomebrewDoctorReport(
            isHealthy: cleanedWarnings.isEmpty && exitCode == 0,
            warnings: cleanedWarnings,
            rawOutput: combined
        )
    }

    static func parseCleanupPreview(_ output: String) -> HomebrewCleanupPreview {
        var entries: [String] = []
        var estimatedReclaimable: String?

        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            if line.hasPrefix("Would remove") {
                entries.append(line)
            } else if line.contains("would free approximately ") {
                if let range = line.range(of: "would free approximately ") {
                    var remainder = String(line[range.upperBound...])
                    if let suffixRange = remainder.range(of: " of disk space") {
                        remainder = String(remainder[..<suffixRange.lowerBound])
                    }
                    let cleaned = remainder.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
                    if !cleaned.isEmpty {
                        estimatedReclaimable = cleaned
                    }
                }
            }
        }

        return HomebrewCleanupPreview(
            itemCount: entries.count,
            estimatedReclaimable: estimatedReclaimable,
            entries: entries
        )
    }

    static func parseTapsJSON(_ data: Data) -> [HomebrewTap] {
        guard !data.isEmpty,
              let decoded = try? JSONDecoder().decode([TapInfoDTO].self, from: data) else {
            return []
        }

        return decoded.map { item in
            let formulas = item.formulaNames ?? []
            let casks = item.caskTokens ?? []
            let parts = item.name.split(separator: "/", maxSplits: 1).map(String.init)
            let user = item.user ?? (parts.first ?? "")
            let repo = item.repo ?? (parts.count > 1 ? parts[1] : "")

            return HomebrewTap(
                name: item.name,
                user: user,
                repo: repo,
                path: item.path ?? "",
                remoteURL: item.remote,
                isOfficial: item.official ?? (user.lowercased() == "homebrew"),
                formulaCount: formulas.count,
                caskCount: casks.count,
                formulaNames: formulas,
                caskTokens: casks
            )
        }
        .sorted { lhs, rhs in
            if lhs.isOfficial != rhs.isOfficial {
                return lhs.isOfficial
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    static func parseCatalog(
        formulaData: Data,
        caskData: Data,
        installedFormulae: Set<String>,
        installedCasks: Set<String>
    ) throws -> [HomebrewCatalogPackage] {
        let decoder = JSONDecoder()
        let formulaDTOs = try decoder.decode([FormulaCatalogDTO].self, from: formulaData)
        let caskDTOs = try decoder.decode([CaskCatalogDTO].self, from: caskData)

        var seenFormulae = Set<String>()
        var packages: [HomebrewCatalogPackage] = []
        packages.reserveCapacity(formulaDTOs.count + caskDTOs.count)

        for dto in formulaDTOs {
            seenFormulae.insert(dto.name)
            packages.append(
                HomebrewCatalogPackage(
                    name: dto.name,
                    displayName: dto.name,
                    kind: .formula,
                    version: dto.versions?.stable ?? "HEAD",
                    summary: dto.desc ?? "",
                    homepage: dto.homepage,
                    tap: dto.tap ?? "homebrew/core",
                    isInstalled: installedFormulae.contains(dto.name),
                    isDeprecated: dto.deprecated ?? false
                )
            )
        }

        var seenCasks = Set<String>()
        for dto in caskDTOs {
            seenCasks.insert(dto.token)
            let displayName = dto.name?.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? dto.token
            packages.append(
                HomebrewCatalogPackage(
                    name: dto.token,
                    displayName: displayName,
                    kind: .cask,
                    version: dto.version ?? "latest",
                    summary: dto.desc ?? "",
                    homepage: dto.homepage,
                    tap: dto.tap ?? "homebrew/cask",
                    isInstalled: installedCasks.contains(dto.token),
                    isDeprecated: dto.deprecated ?? false
                )
            )
        }

        for formulaName in installedFormulae.sorted() where !seenFormulae.contains(formulaName) {
            packages.append(
                HomebrewCatalogPackage(
                    name: formulaName,
                    displayName: formulaName.split(separator: "/").last.map(String.init) ?? formulaName,
                    kind: .formula,
                    version: "Installed",
                    summary: "Installed formula (custom tap or local)",
                    homepage: nil,
                    tap: inferredTap(from: formulaName),
                    isInstalled: true,
                    isDeprecated: false
                )
            )
        }

        for caskToken in installedCasks.sorted() where !seenCasks.contains(caskToken) {
            packages.append(
                HomebrewCatalogPackage(
                    name: caskToken,
                    displayName: caskToken.split(separator: "/").last.map(String.init) ?? caskToken,
                    kind: .cask,
                    version: "Installed",
                    summary: "Installed cask (custom tap or local)",
                    homepage: nil,
                    tap: inferredTap(from: caskToken),
                    isInstalled: true,
                    isDeprecated: false
                )
            )
        }

        return packages
    }

    private static func inferredTap(from fullName: String) -> String {
        let parts = fullName.split(separator: "/")
        if parts.count >= 3 {
            return "\(parts[0])/\(parts[1])"
        }
        return "custom/tap"
    }
}

// MARK: - Decodable DTOs

private struct OutdatedResponseDTO: Decodable {
    let formulae: [OutdatedFormulaDTO]
    let casks: [OutdatedCaskDTO]
}

private struct OutdatedFormulaDTO: Decodable {
    let name: String
    let installedVersions: [String]
    let currentVersion: String
    let pinned: Bool?

    enum CodingKeys: String, CodingKey {
        case name
        case installedVersions = "installed_versions"
        case currentVersion = "current_version"
        case pinned
    }
}

private struct OutdatedCaskDTO: Decodable {
    let name: String
    let installedVersions: FlexibleStringList
    let currentVersion: String
    let pinned: Bool?

    enum CodingKeys: String, CodingKey {
        case name
        case installedVersions = "installed_versions"
        case currentVersion = "current_version"
        case pinned
    }
}

private struct FlexibleStringList: Decodable {
    let values: [String]

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let list = try? container.decode([String].self) {
            values = list
        } else if let single = try? container.decode(String.self) {
            values = [single]
        } else {
            values = []
        }
    }
}

private struct TapInfoDTO: Decodable {
    let name: String
    let user: String?
    let repo: String?
    let path: String?
    let remote: String?
    let official: Bool?
    let formulaNames: [String]?
    let caskTokens: [String]?

    enum CodingKeys: String, CodingKey {
        case name
        case user
        case repo
        case path
        case remote
        case official
        case formulaNames = "formula_names"
        case caskTokens = "cask_tokens"
    }
}

private struct FormulaCatalogDTO: Decodable {
    struct VersionsDTO: Decodable {
        let stable: String?
    }

    let name: String
    let desc: String?
    let homepage: String?
    let tap: String?
    let versions: VersionsDTO?
    let deprecated: Bool?
}

private struct CaskCatalogDTO: Decodable {
    let token: String
    let name: [String]?
    let desc: String?
    let homepage: String?
    let tap: String?
    let version: String?
    let deprecated: Bool?
}

private struct LatestReleaseDTO: Decodable {
    let tagName: String

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
    }
}
