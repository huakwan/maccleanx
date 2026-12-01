import Darwin
import Foundation

/// Output captured from invoking `/bin/launchctl`.
struct LaunchctlCommandOutput: Equatable, Sendable {
    let exitCode: Int32
    let output: String

    var succeeded: Bool { exitCode == 0 }
}

/// Discovers, inspects, controls, and safely removes launchd services.
struct LaunchServicesService: Sendable {
    var homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    var globalLaunchAgentsDirectory: URL = URL(fileURLWithPath: "/Library/LaunchAgents", isDirectory: true)
    var globalLaunchDaemonsDirectory: URL = URL(fileURLWithPath: "/Library/LaunchDaemons", isDirectory: true)
    var applicationFolders: [URL] = [
        URL(fileURLWithPath: "/Applications", isDirectory: true),
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
    ]
    var currentUID: uid_t = getuid()
    var runLaunchctl: @Sendable ([String]) -> LaunchctlCommandOutput = { arguments in
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        do {
            try process.run()
        } catch {
            return LaunchctlCommandOutput(exitCode: 127, output: error.localizedDescription)
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let output = String(data: data, encoding: .utf8) ?? ""
        return LaunchctlCommandOutput(exitCode: process.terminationStatus, output: output)
    }
    var fileExists: @Sendable (String) -> Bool = { path in
        FileManager.default.fileExists(atPath: path)
    }
    var moveToTrash: @Sendable (URL) throws -> Void = { url in
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }

    static var current: Self { Self() }

    private var userLaunchAgentsDirectory: URL {
        homeDirectory.appendingPathComponent("Library/LaunchAgents", isDirectory: true)
    }

    private var allowedLaunchDirectories: [(url: URL, type: LaunchServiceType, scope: LaunchServiceScope)] {
        [
            (userLaunchAgentsDirectory, .agent, .user),
            (globalLaunchAgentsDirectory, .agent, .global),
            (globalLaunchDaemonsDirectory, .daemon, .systemDaemon)
        ]
    }

    /// Parses the tabular output of `launchctl list` keyed by service label.
    static func parseLaunchctlList(_ output: String) -> [String: LaunchServiceRuntimeStatus] {
        var result: [String: LaunchServiceRuntimeStatus] = [:]
        for rawLine in output.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("PID") {
                continue
            }

            guard let firstSplit = splitFirstToken(trimmed) else { continue }
            let pidToken = firstSplit.token
            guard let secondSplit = splitFirstToken(firstSplit.remainder) else { continue }
            let statusToken = secondSplit.token
            let label = secondSplit.remainder.trimmingCharacters(in: .whitespaces)
            guard !label.isEmpty else { continue }

            let status: LaunchServiceRuntimeStatus
            if pidToken != "-", let pid = Int(pidToken), pid > 0 {
                status = .running(pid: pid)
            } else if let code = Int(statusToken), code != 0 {
                status = .error(exitCode: code)
            } else {
                status = .loaded
            }
            result[label] = status
        }
        return result
    }

    /// Scans user/global launchd plists, embedded app-bundle plists, and runtime-only services.
    func scan() -> [LaunchServiceItem] {
        let runtimeOutput = runLaunchctl(["list"])
        let runtimeMap = runtimeOutput.succeeded ? Self.parseLaunchctlList(runtimeOutput.output) : [:]
        let embeddedEntries = collectEmbeddedEntries()
        let embeddedByLabel = Dictionary(grouping: embeddedEntries, by: \.label)

        var items: [LaunchServiceItem] = []
        var seenLabels: Set<String> = []

        for source in allowedLaunchDirectories {
            guard source.url.hasUnredirectedPath,
                  let children = try? FileManager.default.contentsOfDirectory(
                      at: source.url,
                      includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                      options: [.skipsHiddenFiles]
                  ) else {
                continue
            }

            for child in children where child.pathExtension.lowercased() == "plist" {
                guard child.hasUnredirectedPath,
                      let metadata = readPlistMetadata(at: child),
                      let identity = FileIdentity(child) else {
                    continue
                }

                let label = metadata.label ?? child.deletingPathExtension().lastPathComponent
                guard !Self.shouldExclude(label: label) else { continue }

                seenLabels.insert(label)
                let runtimeStatus = runtimeMap[label] ?? .notLoaded
                let isOrphaned = Self.isOrphanedProgram(metadata.programPath, fileExists: fileExists)
                let matchingEmbedded = embeddedByLabel[label] ?? []

                items.append(
                    LaunchServiceItem(
                        id: child.standardizedFileURL.path,
                        label: label,
                        plistURL: child,
                        identity: identity,
                        type: source.type,
                        scope: source.scope,
                        status: runtimeStatus,
                        programPath: metadata.programPath,
                        runAtLoad: metadata.runAtLoad,
                        keepAlive: metadata.keepAlive,
                        isOrphaned: isOrphaned,
                        bundleURL: matchingEmbedded.first?.bundleURL,
                        embeddedPlistURLs: matchingEmbedded.map(\.plistURL)
                    )
                )
            }
        }

        for entry in embeddedEntries where !seenLabels.contains(entry.label) {
            guard !Self.shouldExclude(label: entry.label) else { continue }
            seenLabels.insert(entry.label)
            let runtimeStatus = runtimeMap[entry.label] ?? .notLoaded
            let isOrphaned = Self.isOrphanedProgram(entry.metadata.programPath, fileExists: fileExists)

            items.append(
                LaunchServiceItem(
                    id: entry.plistURL.standardizedFileURL.path,
                    label: entry.label,
                    plistURL: entry.plistURL,
                    identity: entry.identity,
                    type: entry.type,
                    scope: .appBundle,
                    status: runtimeStatus,
                    programPath: entry.metadata.programPath,
                    runAtLoad: entry.metadata.runAtLoad,
                    keepAlive: entry.metadata.keepAlive,
                    isOrphaned: isOrphaned,
                    bundleURL: entry.bundleURL,
                    embeddedPlistURLs: []
                )
            )
        }

        for (label, runtimeStatus) in runtimeMap where !seenLabels.contains(label) {
            guard !Self.shouldExclude(label: label) else { continue }
            seenLabels.insert(label)
            let inferredType = Self.inferType(forRuntimeLabel: label)

            items.append(
                LaunchServiceItem(
                    id: "runtime:\(label)",
                    label: label,
                    plistURL: nil,
                    identity: nil,
                    type: inferredType,
                    scope: .runtimeOnly,
                    status: runtimeStatus,
                    programPath: nil,
                    runAtLoad: false,
                    keepAlive: false,
                    isOrphaned: false,
                    bundleURL: nil,
                    embeddedPlistURLs: []
                )
            )
        }

        return items.sorted { first, second in
            if first.isOrphaned != second.isOrphaned {
                return first.isOrphaned && !second.isOrphaned
            }
            if first.status.sortPriority != second.status.sortPriority {
                return first.status.sortPriority < second.status.sortPriority
            }
            let order = first.label.localizedStandardCompare(second.label)
            return order == .orderedSame ? first.id < second.id : order == .orderedAscending
        }
    }

    /// Runs `bootstrap`, `bootout`, or `kickstart -k` on a user agent in the user's GUI domain.
    func perform(_ action: LaunchServiceAction, on item: LaunchServiceItem) -> LaunchServiceActionResult {
        guard item.canControlLifecycle,
              let plistURL = item.plistURL,
              plistURL.hasUnredirectedPath,
              isDirectPlistChild(plistURL, of: userLaunchAgentsDirectory) else {
            return LaunchServiceActionResult(
                label: item.label,
                action: action,
                succeeded: false,
                message: "Only user launch agents inside ~/Library/LaunchAgents can be controlled here."
            )
        }

        let domain = "gui/\(currentUID)"
        let output: LaunchctlCommandOutput

        switch action {
        case .start:
            output = runLaunchctl(["bootstrap", domain, plistURL.path])
        case .stop:
            let byTarget = runLaunchctl(["bootout", "\(domain)/\(item.label)"])
            if byTarget.succeeded {
                output = byTarget
            } else {
                output = runLaunchctl(["bootout", domain, plistURL.path])
            }
        case .restart:
            output = runLaunchctl(["kickstart", "-k", "\(domain)/\(item.label)"])
        }

        let trimmed = output.output.trimmingCharacters(in: .whitespacesAndNewlines)
        let message: String
        if output.succeeded {
            switch action {
            case .start: message = "Started \(item.label)."
            case .stop: message = "Stopped \(item.label)."
            case .restart: message = "Restarted \(item.label)."
            }
        } else {
            message = trimmed.isEmpty
                ? "launchctl \(action.rawValue) failed with exit code \(output.exitCode)."
                : trimmed
        }

        return LaunchServiceActionResult(
            label: item.label,
            action: action,
            succeeded: output.succeeded,
            message: message
        )
    }

    /// Boots out user agents if needed and moves verified launchd plists to Trash.
    func remove(_ plan: LaunchServiceRemovalPlan) -> LaunchServiceRemovalReport {
        var removedCount = 0
        var removedIDs: Set<String> = []
        var systemItemRemoved = false
        var failures: [String] = []
        var hasPermissionError = false

        for item in plan.items {
            guard item.canRemoveToTrash,
                  let plistURL = item.plistURL,
                  let expectedIdentity = item.identity,
                  plistURL.hasUnredirectedPath,
                  isAllowedRemovalTarget(plistURL, scope: item.scope) else {
                failures.append("\(item.displayPath): item is not eligible for Trash removal.")
                continue
            }

            guard FileIdentity(plistURL) == expectedIdentity else {
                failures.append("\(item.displayPath): file changed after scan. Refresh and review again.")
                continue
            }

            if item.scope == .user {
                _ = runLaunchctl(["bootout", "gui/\(currentUID)", plistURL.path])
            }

            do {
                try moveToTrash(plistURL)
                if plistURL.lstatExists {
                    failures.append("\(item.displayPath): the item could not be moved to Trash.")
                } else {
                    removedCount += 1
                    removedIDs.insert(item.id)
                    if item.scope == .global || item.scope == .systemDaemon {
                        systemItemRemoved = true
                    }
                }
            } catch {
                failures.append("\(item.displayPath): \(error.localizedDescription)")
                if isPermissionDenied(error) {
                    hasPermissionError = true
                }
            }
        }

        return LaunchServiceRemovalReport(
            removedCount: removedCount,
            removedIDs: removedIDs,
            systemItemRemoved: systemItemRemoved,
            failures: failures,
            hasPermissionError: hasPermissionError
        )
    }

    // MARK: - Helpers

    private struct PlistMetadata {
        let label: String?
        let programPath: String?
        let runAtLoad: Bool
        let keepAlive: Bool
    }

    private struct EmbeddedEntry {
        let label: String
        let plistURL: URL
        let bundleURL: URL
        let type: LaunchServiceType
        let identity: FileIdentity
        let metadata: PlistMetadata
    }

    private func collectEmbeddedEntries() -> [EmbeddedEntry] {
        var entries: [EmbeddedEntry] = []
        let subpaths: [(relative: String, type: LaunchServiceType)] = [
            ("Contents/Library/LaunchAgents", .agent),
            ("Contents/Library/LaunchDaemons", .daemon),
            ("Contents/XPCServices", .xpcService)
        ]

        for folder in applicationFolders {
            guard folder.hasUnredirectedPath,
                  let apps = try? FileManager.default.contentsOfDirectory(
                      at: folder,
                      includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                      options: [.skipsHiddenFiles]
                  ) else {
                continue
            }

            for appURL in apps where appURL.pathExtension.lowercased() == "app" {
                guard appURL.hasUnredirectedPath else { continue }
                for subpath in subpaths {
                    let directory = appURL.appendingPathComponent(subpath.relative, isDirectory: true)
                    guard directory.hasUnredirectedPath,
                          let plists = try? FileManager.default.contentsOfDirectory(
                              at: directory,
                              includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                              options: [.skipsHiddenFiles]
                          ) else {
                        continue
                    }

                    for plistURL in plists where plistURL.pathExtension.lowercased() == "plist" {
                        guard plistURL.hasUnredirectedPath,
                              let metadata = readPlistMetadata(at: plistURL),
                              let identity = FileIdentity(plistURL) else {
                            continue
                        }
                        let label = metadata.label ?? plistURL.deletingPathExtension().lastPathComponent
                        guard !Self.shouldExclude(label: label) else { continue }

                        entries.append(
                            EmbeddedEntry(
                                label: label,
                                plistURL: plistURL,
                                bundleURL: appURL,
                                type: subpath.type,
                                identity: identity,
                                metadata: metadata
                            )
                        )
                    }
                }
            }
        }

        return entries
    }

    private func readPlistMetadata(at url: URL) -> PlistMetadata? {
        guard url.hasUnredirectedPath,
              let data = try? Data(contentsOf: url),
              let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            return nil
        }

        let label = (dict["Label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedLabel = (label?.isEmpty == false) ? label : nil

        let program = (dict["Program"] as? String)
            ?? ((dict["ProgramArguments"] as? [Any])?.first as? String)
        let resolvedProgram = (program?.isEmpty == false) ? program : nil

        let runAtLoad = (dict["RunAtLoad"] as? Bool) ?? false
        let keepAlive: Bool
        if let boolValue = dict["KeepAlive"] as? Bool {
            keepAlive = boolValue
        } else if let dictValue = dict["KeepAlive"] as? [String: Any] {
            keepAlive = !dictValue.isEmpty
        } else {
            keepAlive = false
        }

        return PlistMetadata(
            label: resolvedLabel,
            programPath: resolvedProgram,
            runAtLoad: runAtLoad,
            keepAlive: keepAlive
        )
    }

    private func isAllowedRemovalTarget(_ url: URL, scope: LaunchServiceScope) -> Bool {
        switch scope {
        case .user:
            return isDirectPlistChild(url, of: userLaunchAgentsDirectory)
        case .global:
            return isDirectPlistChild(url, of: globalLaunchAgentsDirectory)
        case .systemDaemon:
            return isDirectPlistChild(url, of: globalLaunchDaemonsDirectory)
        case .appBundle, .runtimeOnly:
            return false
        }
    }

    private func isDirectPlistChild(_ url: URL, of directory: URL) -> Bool {
        guard url.pathExtension.lowercased() == "plist",
              directory.hasUnredirectedPath else {
            return false
        }
        let parentPath = url.deletingLastPathComponent().standardizedFileURL.path
        let directoryPath = directory.standardizedFileURL.path
        let caseInsensitive = !(
            (try? directory.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames) ?? true
        )
        if caseInsensitive {
            return parentPath.caseInsensitiveCompare(directoryPath) == .orderedSame
        }
        return parentPath == directoryPath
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

    private static func splitFirstToken(_ text: String) -> (token: String, remainder: String)? {
        let trimmed = text.drop(while: { $0.isWhitespace })
        guard !trimmed.isEmpty else { return nil }
        guard let spaceIndex = trimmed.firstIndex(where: { $0.isWhitespace }) else {
            return (String(trimmed), "")
        }
        return (String(trimmed[..<spaceIndex]), String(trimmed[spaceIndex...]))
    }

    private static func shouldExclude(label: String) -> Bool {
        let lowered = label.lowercased()
        return lowered.hasPrefix("com.apple.")
            || lowered.hasPrefix("application.")
            || lowered == ApplicationInventory.ownBundleID
            || lowered == "\(ApplicationInventory.ownBundleID).dev"
    }

    private static func isOrphanedProgram(_ programPath: String?, fileExists: (String) -> Bool) -> Bool {
        guard let programPath, programPath.hasPrefix("/") else { return false }
        return !fileExists(programPath)
    }

    private static func inferType(forRuntimeLabel label: String) -> LaunchServiceType {
        let lowered = label.lowercased()
        if lowered.contains(".daemon") || lowered.contains(".helper") {
            return .daemon
        }
        if lowered.contains(".xpc") || lowered.contains("service") {
            return .xpcService
        }
        return .agent
    }
}
