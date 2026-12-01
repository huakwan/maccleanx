import Darwin
import Foundation

enum DevEnvironmentPipError: Error, LocalizedError, Sendable {
    case pythonNotExecutable(String)
    case commandFailed(String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .pythonNotExecutable(let path):
            return "Python executable not found at \(path)."
        case .commandFailed(let message):
            return message.isEmpty ? "Pip command failed." : message
        case .invalidResponse:
            return "Could not parse pip output."
        }
    }
}

struct DevEnvironmentsService: Sendable {
    var homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    var includeSystemAbsolutePaths: Bool = true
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
    var isExecutable: @Sendable (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    var runProcess: @Sendable (_ executable: String, _ arguments: [String]) -> PipCommandResult = { executable, arguments in
        DevEnvironmentsService.liveRunProcess(executable: executable, arguments: arguments)
    }

    static var current: Self { Self() }

    private static let candidatePythonPaths = [
        "/opt/homebrew/bin/python3",
        "/usr/local/bin/python3",
        "/usr/bin/python3"
    ]

    // MARK: - Environment Scanning

    func scan() -> [DevEnvironmentGroup] {
        var groups: [DevEnvironmentGroup] = []
        let fileManager = FileManager.default

        for envID in DevEnvironmentID.allCases {
            var seenPaths: Set<String> = []
            var items: [DevEnvironmentPathItem] = []

            for pattern in envID.pathPatterns {
                for candidate in expandPattern(pattern) {
                    let key = candidate.standardizedFileURL.path.lowercased()
                    guard seenPaths.insert(key).inserted else { continue }
                    guard candidate.hasUnredirectedPath,
                          let identity = FileIdentity(candidate) else {
                        continue
                    }

                    var isDir: ObjCBool = false
                    guard fileManager.fileExists(atPath: candidate.path, isDirectory: &isDir) else {
                        continue
                    }

                    let isDirectory = isDir.boolValue
                    var isEmptyDirectory = false
                    if isDirectory {
                        guard let contents = try? fileManager.contentsOfDirectory(atPath: candidate.path) else {
                            continue
                        }
                        let nonDSStore = contents.filter { $0 != ".DS_Store" }
                        guard !nonDSStore.isEmpty else {
                            continue
                        }
                        isEmptyDirectory = false
                    }

                    let size = candidate.allocatedDiskSize()
                    items.append(
                        DevEnvironmentPathItem(
                            url: candidate,
                            environmentID: envID,
                            size: size,
                            isDirectory: isDirectory,
                            isEmptyDirectory: isEmptyDirectory,
                            identity: identity
                        )
                    )
                }
            }

            if !items.isEmpty {
                items.sort { first, second in
                    first.url.path.localizedStandardCompare(second.url.path) == .orderedAscending
                }
                groups.append(DevEnvironmentGroup(id: envID, items: items))
            }
        }

        groups.sort { first, second in
            first.id.title.localizedStandardCompare(second.id.title) == .orderedAscending
        }

        return groups
    }

    func isEligible(_ url: URL, for environmentID: DevEnvironmentID) -> Bool {
        guard !url.pathComponents.contains(".."),
              url.hasUnredirectedPath else {
            return false
        }
        let caseInsensitive = !homeDirectory.volumeSupportsCaseSensitiveNames
        let targetPath = url.standardizedFileURL.path

        return environmentID.pathPatterns.contains { pattern in
            matchesPattern(pattern, targetPath: targetPath, caseInsensitive: caseInsensitive)
        }
    }

    // MARK: - Trash Removal

    func remove(_ plan: DevEnvironmentRemovalPlan) -> DevEnvironmentRemovalReport {
        var movedCount = 0
        var freedBytes: Int64 = 0
        var failedCount = 0
        var failures: [String] = []
        var hasPermissionError = false

        for item in plan.items {
            guard isEligible(item.url, for: item.environmentID),
                  FileIdentity(item.url) == item.identity else {
                failedCount += 1
                failures.append("\(item.url.displayPath): the item changed or is no longer available.")
                continue
            }

            if plan.mode == .emptyContentsToTrash && item.isDirectory {
                let result = emptyDirectoryContents(item)
                movedCount += result.movedCount
                freedBytes += result.freedBytes
                failedCount += result.failedCount
                failures.append(contentsOf: result.failures)
                if result.hasPermissionError {
                    hasPermissionError = true
                }
            } else {
                let failure = trashSingleURL(item.url)
                if let failure {
                    failedCount += 1
                    failures.append(failure.message)
                    if failure.permissionDenied {
                        hasPermissionError = true
                    }
                } else {
                    movedCount += 1
                    freedBytes += item.size
                }
            }
        }

        return DevEnvironmentRemovalReport(
            movedCount: movedCount,
            freedBytes: freedBytes,
            failedCount: failedCount,
            failures: failures,
            hasPermissionError: hasPermissionError
        )
    }

    private func emptyDirectoryContents(_ item: DevEnvironmentPathItem) -> DevEnvironmentRemovalReport {
        let fileManager = FileManager.default
        guard let children = try? fileManager.contentsOfDirectory(
            at: item.url,
            includingPropertiesForKeys: nil,
            options: []
        ) else {
            return DevEnvironmentRemovalReport(
                movedCount: 0,
                freedBytes: 0,
                failedCount: 1,
                failures: ["\(item.url.displayPath): could not read directory contents."],
                hasPermissionError: true
            )
        }

        var movedCount = 0
        var freedBytes: Int64 = 0
        var failedCount = 0
        var failures: [String] = []
        var hasPermissionError = false

        for child in children {
            guard child.hasUnredirectedPath else {
                failedCount += 1
                failures.append("\(child.displayPath): skipped symbolic link or redirected path.")
                continue
            }
            let childSize = child.allocatedDiskSize()
            if let failure = trashSingleURL(child) {
                failedCount += 1
                failures.append(failure.message)
                if failure.permissionDenied {
                    hasPermissionError = true
                }
            } else {
                movedCount += 1
                freedBytes += childSize
            }
        }

        return DevEnvironmentRemovalReport(
            movedCount: movedCount,
            freedBytes: freedBytes,
            failedCount: failedCount,
            failures: failures,
            hasPermissionError: hasPermissionError
        )
    }

    private func trashSingleURL(_ url: URL) -> (message: String, permissionDenied: Bool)? {
        var lastError: Error?
        do {
            try moveToTrash(url)
        } catch {
            unlockItem(url)
            do {
                try moveToTrash(url)
            } catch {
                lastError = error
            }
        }

        if let error = lastError {
            return ("\(url.displayPath): \(error.localizedDescription)", isPermissionDenied(error))
        }
        if url.lstatExists {
            return ("\(url.displayPath): the item could not be moved to Trash.", false)
        }
        return nil
    }

    // MARK: - IDE Workspace Storage Cleaner

    func workspaceStorageRoot(for environmentID: DevEnvironmentID) -> URL? {
        switch environmentID {
        case .vsCode:
            homeDirectory.appendingPathComponent("Library/Application Support/Code/User/workspaceStorage", isDirectory: true)
        case .cursor:
            homeDirectory.appendingPathComponent("Library/Application Support/Cursor/User/workspaceStorage", isDirectory: true)
        default:
            nil
        }
    }

    func scanOrphanedWorkspaces(for environmentID: DevEnvironmentID) -> [OrphanedIDEWorkspace] {
        guard let root = workspaceStorageRoot(for: environmentID),
              root.hasUnredirectedPath,
              let children = try? FileManager.default.contentsOfDirectory(
                  at: root,
                  includingPropertiesForKeys: [.isDirectoryKey],
                  options: [.skipsHiddenFiles]
              ) else {
            return []
        }

        let fileManager = FileManager.default
        var results: [OrphanedIDEWorkspace] = []

        for child in children {
            guard child.hasUnredirectedPath,
                  let identity = FileIdentity(child) else {
                continue
            }
            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: child.path, isDirectory: &isDir), isDir.boolValue else {
                continue
            }

            let workspaceJSON = child.appendingPathComponent("workspace.json", isDirectory: false)
            guard workspaceJSON.hasUnredirectedPath,
                  let projectPath = extractMissingLocalProjectPath(from: workspaceJSON, fileManager: fileManager) else {
                continue
            }

            let size = child.allocatedDiskSize()
            results.append(
                OrphanedIDEWorkspace(
                    url: child,
                    environmentID: environmentID,
                    storageName: child.lastPathComponent,
                    missingProjectPath: projectPath,
                    size: size,
                    identity: identity
                )
            )
        }

        results.sort { first, second in
            if first.size != second.size {
                return first.size > second.size
            }
            return first.storageName.localizedStandardCompare(second.storageName) == .orderedAscending
        }

        return results
    }

    func removeOrphanedWorkspaces(_ plan: OrphanedWorkspaceRemovalPlan) -> DevEnvironmentRemovalReport {
        var movedCount = 0
        var freedBytes: Int64 = 0
        var failedCount = 0
        var failures: [String] = []
        var hasPermissionError = false

        let caseInsensitive = !homeDirectory.volumeSupportsCaseSensitiveNames

        for workspace in plan.workspaces {
            guard let root = workspaceStorageRoot(for: workspace.environmentID),
                  isDirectChild(workspace.url, of: root, caseInsensitive: caseInsensitive),
                  workspace.url.hasUnredirectedPath,
                  FileIdentity(workspace.url) == workspace.identity else {
                failedCount += 1
                failures.append("\(workspace.url.displayPath): the workspace changed or is no longer available.")
                continue
            }

            if let failure = trashSingleURL(workspace.url) {
                failedCount += 1
                failures.append(failure.message)
                if failure.permissionDenied {
                    hasPermissionError = true
                }
            } else {
                movedCount += 1
                freedBytes += workspace.size
            }
        }

        return DevEnvironmentRemovalReport(
            movedCount: movedCount,
            freedBytes: freedBytes,
            failedCount: failedCount,
            failures: failures,
            hasPermissionError: hasPermissionError
        )
    }

    private func extractMissingLocalProjectPath(from workspaceJSON: URL, fileManager: FileManager) -> String? {
        guard let data = try? Data(contentsOf: workspaceJSON),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let folderString = json["folder"] as? String,
              let folderURL = URL(string: folderString),
              folderURL.isFileURL else {
            return nil
        }

        let path = folderURL.path
        guard !path.isEmpty, !fileManager.fileExists(atPath: path) else {
            return nil
        }
        return path
    }

    // MARK: - Pip Package Inspector

    func detectPythonPath() -> String {
        Self.candidatePythonPaths.first(where: isExecutable) ?? "/usr/bin/python3"
    }

    static func isValidPipPackageName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 128 else { return false }
        let scalars = Array(name.unicodeScalars)
        guard let first = scalars.first,
              isASCIIAlphanumeric(first) else {
            return false
        }
        return scalars.allSatisfy { scalar in
            isASCIIAlphanumeric(scalar) || scalar == "." || scalar == "_" || scalar == "-"
        }
    }

    func listPipPackages(pythonPath: String) -> Result<[PipPackageInfo], Error> {
        guard isExecutable(pythonPath) else {
            return .failure(DevEnvironmentPipError.pythonNotExecutable(pythonPath))
        }

        let result = runProcess(pythonPath, ["-m", "pip", "list", "--format=json"])
        guard result.succeeded else {
            let detail = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return .failure(DevEnvironmentPipError.commandFailed(detail.isEmpty ? result.stdout : detail))
        }

        guard let data = result.stdout.data(using: .utf8) else {
            return .failure(DevEnvironmentPipError.invalidResponse)
        }

        struct Entry: Decodable {
            let name: String
            let version: String
        }

        do {
            let entries = try JSONDecoder().decode([Entry].self, from: data)
            let packages = entries
                .map { PipPackageInfo(name: $0.name, version: $0.version) }
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            return .success(packages)
        } catch {
            return .failure(error)
        }
    }

    func measurePipPackageSize(pythonPath: String, packageName: String) -> Int64 {
        guard isExecutable(pythonPath),
              Self.isValidPipPackageName(packageName) else {
            return 0
        }

        let result = runProcess(pythonPath, ["-m", "pip", "show", packageName])
        guard result.succeeded else {
            return 0
        }

        var locationPath: String?
        for line in result.stdout.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("Location:") {
                let value = trimmed.dropFirst("Location:".count).trimmingCharacters(in: .whitespaces)
                if !value.isEmpty {
                    locationPath = value
                }
                break
            }
        }

        guard let locationPath else { return 0 }
        let locationURL = URL(fileURLWithPath: locationPath, isDirectory: true)
        guard locationURL.hasUnredirectedPath,
              let contents = try? FileManager.default.contentsOfDirectory(
                  at: locationURL,
                  includingPropertiesForKeys: nil,
                  options: []
              ) else {
            return 0
        }

        let normalized = packageName.replacingOccurrences(of: "-", with: "_").lowercased()
        let lowerRaw = packageName.lowercased()
        var totalSize: Int64 = 0

        for child in contents {
            guard child.hasUnredirectedPath else { continue }
            let nameLower = child.lastPathComponent.lowercased()
            if nameLower == normalized
                || nameLower == lowerRaw
                || nameLower.hasPrefix(normalized + "-")
                || nameLower.hasPrefix(lowerRaw + "-") {
                totalSize += child.allocatedDiskSize()
            }
        }

        return totalSize
    }

    func uninstallPipPackages(_ plan: PipUninstallPlan) -> PipCommandResult {
        guard isExecutable(plan.pythonPath) else {
            return PipCommandResult(exitCode: 1, stdout: "", stderr: "Python executable not found at \(plan.pythonPath).")
        }
        let names = plan.packages.map(\.name)
        guard !names.isEmpty, names.allSatisfy(Self.isValidPipPackageName) else {
            return PipCommandResult(exitCode: 1, stdout: "", stderr: "Invalid pip package selection.")
        }
        return runProcess(plan.pythonPath, ["-m", "pip", "uninstall", "-y"] + names)
    }

    // MARK: - Pattern Expansion & Helpers

    private func expandPattern(_ pattern: String) -> [URL] {
        guard let resolvedBase = resolvePatternBase(pattern) else {
            return []
        }

        let trimmed = resolvedBase.hasSuffix("/") && resolvedBase.count > 1
            ? String(resolvedBase.dropLast())
            : resolvedBase

        if trimmed.contains("*") {
            let baseURL = URL(fileURLWithPath: trimmed)
            let parentURL = baseURL.deletingLastPathComponent()
            let wildcardComponent = baseURL.lastPathComponent

            guard parentURL.hasUnredirectedPath,
                  let entries = try? FileManager.default.contentsOfDirectory(
                      at: parentURL,
                      includingPropertiesForKeys: nil,
                      options: []
                  ) else {
                return []
            }

            if wildcardComponent == "*" {
                return entries.filter { $0.lastPathComponent != ".DS_Store" }
            } else if wildcardComponent.hasSuffix("*") {
                let prefix = String(wildcardComponent.dropLast())
                return entries.filter {
                    $0.lastPathComponent != ".DS_Store" && $0.lastPathComponent.hasPrefix(prefix)
                }
            }
            return []
        }

        return [URL(fileURLWithPath: trimmed)]
    }

    private func matchesPattern(_ pattern: String, targetPath: String, caseInsensitive: Bool) -> Bool {
        guard let resolvedBase = resolvePatternBase(pattern) else {
            return false
        }

        let trimmed = resolvedBase.hasSuffix("/") && resolvedBase.count > 1
            ? String(resolvedBase.dropLast())
            : resolvedBase

        if trimmed.contains("*") {
            let patternURL = URL(fileURLWithPath: trimmed)
            let parentPath = patternURL.deletingLastPathComponent().standardizedFileURL.path
            let wildcardComponent = patternURL.lastPathComponent

            let targetURL = URL(fileURLWithPath: targetPath)
            let targetParentPath = targetURL.deletingLastPathComponent().standardizedFileURL.path
            let targetName = targetURL.lastPathComponent

            let parentMatches = caseInsensitive
                ? targetParentPath.caseInsensitiveCompare(parentPath) == .orderedSame
                : targetParentPath == parentPath
            guard parentMatches, targetName != ".DS_Store" else {
                return false
            }

            if wildcardComponent == "*" {
                return true
            }
            if wildcardComponent.hasSuffix("*") {
                let prefix = String(wildcardComponent.dropLast())
                return caseInsensitive
                    ? targetName.lowercased().hasPrefix(prefix.lowercased())
                    : targetName.hasPrefix(prefix)
            }
            return false
        }

        let canonicalPattern = URL(fileURLWithPath: trimmed).standardizedFileURL.path
        return caseInsensitive
            ? targetPath.caseInsensitiveCompare(canonicalPattern) == .orderedSame
            : targetPath == canonicalPattern
    }

    private func resolvePatternBase(_ pattern: String) -> String? {
        if pattern == "~" {
            return homeDirectory.path
        }
        if pattern.hasPrefix("~/") {
            let relative = String(pattern.dropFirst(2))
            return homeDirectory.appendingPathComponent(relative).path
        }
        if !includeSystemAbsolutePaths {
            return nil
        }
        return pattern
    }

    private func isDirectChild(_ url: URL, of parent: URL, caseInsensitive: Bool) -> Bool {
        let childParent = url.deletingLastPathComponent().standardizedFileURL.path
        let parentPath = parent.standardizedFileURL.path
        return caseInsensitive
            ? childParent.caseInsensitiveCompare(parentPath) == .orderedSame
            : childParent == parentPath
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

    private static func isASCIIAlphanumeric(_ scalar: UnicodeScalar) -> Bool {
        (scalar.value >= 48 && scalar.value <= 57) ||
            (scalar.value >= 65 && scalar.value <= 90) ||
            (scalar.value >= 97 && scalar.value <= 122)
    }

    private static func liveRunProcess(executable: String, arguments: [String]) -> PipCommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return PipCommandResult(exitCode: 1, stdout: "", stderr: error.localizedDescription)
        }

        let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        let stdout = String(data: stdoutData, encoding: .utf8) ?? ""
        let stderr = String(data: stderrData, encoding: .utf8) ?? ""
        return PipCommandResult(exitCode: process.terminationStatus, stdout: stdout, stderr: stderr)
    }
}
