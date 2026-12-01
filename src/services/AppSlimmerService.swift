import Darwin
import Foundation

struct AppSlimmerService: Sendable {
    struct ParsedFatSlice: Equatable, Sendable {
        let originalSize: Int64
        let sliceOffset: UInt64
        let sliceSize: UInt64
    }

    private static let fatMagic: UInt32 = 0xCAFE_BABE
    private static let fatMagic64: UInt32 = 0xCAFE_BABF
    private static let validMachOMagics: Set<UInt32> = [
        0xFEED_FACF,
        0xCFFA_EDFE,
        0xFEED_FACE,
        0xCEFA_EDFE
    ]

    private static let highRiskBundleIDPrefixes = [
        "org.mozilla.",
        "app.zen-browser.",
        "io.gitlab.librewolf",
        "com.1password.",
        "com.adobe.",
        "com.vmware.",
        "com.parallels.",
        "com.riotgames.",
        "com.blizzard."
    ]

    private static let highRiskBundleIDs: Set<String> = [
        "com.microsoft.word",
        "com.microsoft.excel",
        "com.microsoft.powerpoint",
        "com.microsoft.outlook",
        "com.microsoft.onenote.mac",
        "com.microsoft.teams2",
        "com.microsoft.autoupdate2",
        "com.docker.docker",
        "com.valvesoftware.steam",
        "com.dropbox.client",
        "com.google.drivefs"
    ]

    let inventory: ApplicationInventory
    var targetArchitecture: SlimArchitecture = .current
    var minimumSavingsBytes: Int64 = 1_048_576
    var isRunning: @Sendable (ApplicationInventory.AppBundle) async -> Bool = {
        await RunningApplications.contains($0)
    }
    var hasUnresolvedCopy: @Sendable (ApplicationInventory.AppBundle) async -> Bool = {
        await RunningApplications.hasUnresolvedCopy($0)
    }
    var requestQuit: @Sendable (ApplicationInventory.AppBundle) async -> Void = {
        await RunningApplications.quit($0)
    }
    var verifyCodeSignature: @Sendable (URL) -> Bool = { url in
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = ["--verify", "--deep", "--strict", url.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }

    static var current: Self {
        Self(inventory: .current)
    }

    func scan(runningBundleIDs: Set<String>) -> [SlimmableApplication] {
        let bundles = inventory.installedBundles().filter(isEligibleApp)
        return bundles.compactMap { bundle -> SlimmableApplication? in
            guard let binaries = collectSlimmableBinaries(in: bundle),
                  !binaries.isEmpty else {
                return nil
            }
            let totalSavings = binaries.reduce(0) { $0 + $1.estimatedSavings }
            guard totalSavings >= minimumSavingsBytes else { return nil }

            let bundleSize = inventory.measureSize(bundle.url).bytes
            let running = bundle.bundleIDs.contains { runningBundleIDs.contains($0.lowercased()) }
            return SlimmableApplication(
                url: bundle.url,
                name: bundle.name,
                bundleID: bundle.bundleID,
                version: bundle.version,
                identity: bundle.identity,
                bundleSize: bundleSize,
                binaries: binaries,
                isRunning: running
            )
        }
        .sorted { first, second in
            if first.estimatedSavings != second.estimatedSavings {
                return first.estimatedSavings > second.estimatedSavings
            }
            if first.savingsPercentage != second.savingsPercentage {
                return first.savingsPercentage > second.savingsPercentage
            }
            let order = first.name.localizedStandardCompare(second.name)
            return order == .orderedSame ? first.url.path < second.url.path : order == .orderedAscending
        }
    }

    func slim(_ plan: AppSlimPlan) async -> AppSlimReport {
        var report = AppSlimReport()

        for app in plan.apps {
            guard !app.binaries.isEmpty else { continue }
            guard let bundle = inventory.appBundle(at: app.url),
                  bundle.bundleID == app.bundleID,
                  bundle.identity == app.identity,
                  isEligibleApp(bundle) else {
                report.failures.append("\(app.name): the app changed or is no longer eligible. Scan again and review.")
                continue
            }

            if await hasUnresolvedCopy(bundle) {
                report.failures.append("\(app.name): macOS could not verify the location of a running copy. Quit it and try again.")
                continue
            }

            if await isRunning(bundle) {
                await requestQuit(bundle)
                if await isRunning(bundle) {
                    report.failures.append("\(app.name): the app or a helper is still running. Quit it and try again.")
                    continue
                }
                guard let rechecked = inventory.appBundle(at: app.url),
                      rechecked.bundleID == app.bundleID,
                      rechecked.identity == app.identity,
                      isEligibleApp(rechecked) else {
                    report.failures.append("\(app.name): the app changed while quitting. Scan again and review.")
                    continue
                }
            }

            guard !Task.isCancelled else { break }

            guard preflightBinaries(app.binaries) else {
                report.failures.append("\(app.name): one or more binaries changed or are not writable. Scan again and review.")
                continue
            }

            let wasSignedValid = verifyCodeSignature(app.url)
            let result = slimAppBinaries(app, wasSignedValid: wasSignedValid)
            switch result {
            case .success(let freedBytes):
                report.slimmedApps += 1
                report.slimmedBinaries += app.binaries.count
                report.freedBytes += freedBytes
                report.slimmedAppURLs.insert(app.url)
            case .rolledBack(let message):
                report.rolledBackApps.append(message)
            case .failed(let message):
                report.failures.append(message)
            }
        }

        return report
    }

    func isEligibleApp(_ bundle: ApplicationInventory.AppBundle) -> Bool {
        let normalizedID = bundle.bundleID.lowercased()
        guard !normalizedID.hasPrefix("com.apple.") else { return false }
        guard !Self.highRiskBundleIDs.contains(normalizedID),
              !Self.highRiskBundleIDPrefixes.contains(where: { normalizedID.hasPrefix($0) }) else {
            return false
        }

        let contents = bundle.url.appendingPathComponent("Contents", isDirectory: true)
        let masReceiptDir = contents.appendingPathComponent("_MASReceipt", isDirectory: true)
        let masReceiptFile = masReceiptDir.appendingPathComponent("receipt", isDirectory: false)
        if FileManager.default.fileExists(atPath: masReceiptDir.path) ||
            FileManager.default.fileExists(atPath: masReceiptFile.path) {
            return false
        }

        let libraryDir = contents.appendingPathComponent("Library", isDirectory: true)
        for protectedFolder in ["SystemExtensions", "KernelExtensions"] {
            let folderURL = libraryDir.appendingPathComponent(protectedFolder, isDirectory: true)
            if FileManager.default.fileExists(atPath: folderURL.path) {
                return false
            }
        }

        if targetArchitecture == .arm64 && prefersRosetta(bundle: bundle) {
            return false
        }

        return isWritableAndUnlocked(bundle.url)
    }

    func parseUniversalBinary(at url: URL, target: SlimArchitecture? = nil) -> ParsedFatSlice? {
        let targetArch = target ?? targetArchitecture
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        guard let fileSize = try? handle.seekToEnd(),
              fileSize > 8,
              fileSize <= UInt64(Int64.max) else {
            return nil
        }

        do {
            try handle.seek(toOffset: 0)
            guard let headerData = try handle.read(upToCount: 8), headerData.count == 8 else {
                return nil
            }
            let magic = headerData.readBigEndianUInt32(at: 0)
            let nfatArch = headerData.readBigEndianUInt32(at: 4)

            guard magic == Self.fatMagic || magic == Self.fatMagic64,
                  nfatArch >= 2, nfatArch <= 32 else {
                return nil
            }

            let is64 = (magic == Self.fatMagic64)
            let entrySize: UInt64 = is64 ? 32 : 20
            let headerEnd = 8 + UInt64(nfatArch) * entrySize
            guard headerEnd < fileSize else { return nil }

            let tableLength = Int(UInt64(nfatArch) * entrySize)
            guard let archData = try handle.read(upToCount: tableLength),
                  archData.count == tableLength else {
                return nil
            }

            var matchedSlice: (offset: UInt64, size: UInt64)?
            for index in 0..<Int(nfatArch) {
                let base = index * Int(entrySize)
                let cpuType = archData.readBigEndianUInt32(at: base)
                let sliceOffset: UInt64
                let sliceSize: UInt64
                if is64 {
                    sliceOffset = archData.readBigEndianUInt64(at: base + 8)
                    sliceSize = archData.readBigEndianUInt64(at: base + 16)
                } else {
                    sliceOffset = UInt64(archData.readBigEndianUInt32(at: base + 8))
                    sliceSize = UInt64(archData.readBigEndianUInt32(at: base + 12))
                }

                if cpuType == targetArch.cpuType {
                    matchedSlice = (sliceOffset, sliceSize)
                    break
                }
            }

            guard let slice = matchedSlice,
                  slice.offset >= headerEnd,
                  slice.size > 4,
                  slice.offset <= fileSize,
                  slice.size <= fileSize - slice.offset,
                  slice.size < fileSize else {
                return nil
            }

            try handle.seek(toOffset: slice.offset)
            guard let sliceMagicData = try handle.read(upToCount: 4),
                  sliceMagicData.count == 4 else {
                return nil
            }
            let sliceMagic = sliceMagicData.readBigEndianUInt32(at: 0)
            guard Self.validMachOMagics.contains(sliceMagic) else {
                return nil
            }

            return ParsedFatSlice(
                originalSize: Int64(fileSize),
                sliceOffset: slice.offset,
                sliceSize: slice.size
            )
        } catch {
            return nil
        }
    }

    func isWritableAndUnlocked(_ url: URL) -> Bool {
        guard url.hasUnredirectedPath else { return false }
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return false }
        guard (st.st_mode & S_IFMT) != S_IFLNK else { return false }
        let lockedFlags = UInt32(UF_IMMUTABLE | SF_IMMUTABLE | SF_RESTRICTED)
        guard (st.st_flags & lockedFlags) == 0 else { return false }
        return access(url.path, W_OK) == 0
    }

    private func prefersRosetta(bundle: ApplicationInventory.AppBundle) -> Bool {
        let plistURL = bundle.url.appendingPathComponent("Contents/Info.plist")
        guard plistURL.hasUnredirectedPath,
              let data = try? Data(contentsOf: plistURL),
              let plist = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
              let priority = plist["LSArchitecturePriority"] as? [String],
              let first = priority.first?.lowercased() else {
            return false
        }
        return first == "x86_64" || first == "i386"
    }

    private func collectSlimmableBinaries(in bundle: ApplicationInventory.AppBundle) -> [SlimmableBinary]? {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey]
        guard let enumerator = FileManager.default.enumerator(
            at: bundle.url,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles],
            errorHandler: { _, _ in true }
        ) else {
            return nil
        }

        let bundleRootPath = bundle.url.standardizedFileURL.path
        var binaries: [SlimmableBinary] = []

        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: Set(keys)) else { continue }
            if values.isSymbolicLink == true {
                if values.isDirectory == true { enumerator.skipDescendants() }
                continue
            }
            guard values.isRegularFile == true, fileURL.hasUnredirectedPath else { continue }

            guard let parsed = parseUniversalBinary(at: fileURL, target: targetArchitecture) else {
                continue
            }

            let parentURL = fileURL.deletingLastPathComponent()
            guard isWritableAndUnlocked(fileURL),
                  isWritableAndUnlocked(parentURL),
                  let identity = FileIdentity(fileURL) else {
                // Reject the entire app if any universal binary cannot be safely modified.
                return nil
            }

            let fullPath = fileURL.standardizedFileURL.path
            let relativePath = fullPath.hasPrefix(bundleRootPath + "/")
                ? String(fullPath.dropFirst(bundleRootPath.count + 1))
                : fileURL.lastPathComponent

            binaries.append(
                SlimmableBinary(
                    url: fileURL,
                    relativePath: relativePath,
                    identity: identity,
                    originalSize: parsed.originalSize,
                    targetSliceOffset: parsed.sliceOffset,
                    targetSliceSize: parsed.sliceSize
                )
            )
        }

        return binaries
    }

    private func preflightBinaries(_ binaries: [SlimmableBinary]) -> Bool {
        for binary in binaries {
            guard FileIdentity(binary.url) == binary.identity,
                  isWritableAndUnlocked(binary.url),
                  isWritableAndUnlocked(binary.url.deletingLastPathComponent()),
                  let parsed = parseUniversalBinary(at: binary.url, target: targetArchitecture),
                  parsed.sliceOffset == binary.targetSliceOffset,
                  parsed.sliceSize == binary.targetSliceSize else {
                return false
            }
        }
        return true
    }

    private enum AppSlimOutcome {
        case success(Int64)
        case rolledBack(String)
        case failed(String)
    }

    private func slimAppBinaries(_ app: SlimmableApplication, wasSignedValid: Bool) -> AppSlimOutcome {
        let fm = FileManager.default
        let backupDir: URL
        do {
            backupDir = try fm.url(
                for: .itemReplacementDirectory,
                in: .userDomainMask,
                appropriateFor: app.url,
                create: true
            )
        } catch {
            return .failed("\(app.name): could not create backup staging directory (\(error.localizedDescription)).")
        }
        defer { try? fm.removeItem(at: backupDir) }

        var backups: [(backup: URL, original: URL)] = []
        var appFreedBytes: Int64 = 0

        func restoreBackups() {
            for entry in backups.reversed() {
                if fm.fileExists(atPath: entry.original.path) {
                    try? fm.removeItem(at: entry.original)
                }
                try? fm.moveItem(at: entry.backup, to: entry.original)
            }
        }

        for (index, binary) in app.binaries.enumerated() {
            let parentDir = binary.url.deletingLastPathComponent()
            let tempURL = parentDir.appendingPathComponent(".\(binary.url.lastPathComponent).maczestkit-slim.\(UUID().uuidString)")
            let backupURL = backupDir.appendingPathComponent("\(index)-\(binary.url.lastPathComponent)")

            do {
                try extractSliceStreamingly(
                    from: binary.url,
                    to: tempURL,
                    offset: binary.targetSliceOffset,
                    size: binary.targetSliceSize
                )
                try copyAttributes(from: binary.url, to: tempURL)

                try fm.moveItem(at: binary.url, to: backupURL)
                backups.append((backup: backupURL, original: binary.url))

                try fm.moveItem(at: tempURL, to: binary.url)
                appFreedBytes += binary.estimatedSavings
            } catch {
                try? fm.removeItem(at: tempURL)
                restoreBackups()
                return .failed("\(app.name): failed to slim \(binary.relativePath) (\(error.localizedDescription)). Original files were restored.")
            }
        }

        if wasSignedValid && !verifyCodeSignature(app.url) {
            restoreBackups()
            return .rolledBack("\(app.name): Restored original binaries because code signature verification failed after slimming.")
        }

        try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: app.url.path)
        return .success(appFreedBytes)
    }

    private func extractSliceStreamingly(
        from sourceURL: URL,
        to destinationURL: URL,
        offset: UInt64,
        size: UInt64
    ) throws {
        guard FileManager.default.createFile(atPath: destinationURL.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }

        let reader = try FileHandle(forReadingFrom: sourceURL)
        defer { try? reader.close() }

        let writer = try FileHandle(forWritingTo: destinationURL)
        defer { try? writer.close() }

        try reader.seek(toOffset: offset)

        let chunkSize = 1_048_576
        var remaining = size
        while remaining > 0 {
            let toRead = Int(min(remaining, UInt64(chunkSize)))
            guard let chunk = try reader.read(upToCount: toRead), !chunk.isEmpty else {
                throw CocoaError(.fileReadCorruptFile)
            }
            try writer.write(contentsOf: chunk)
            remaining -= UInt64(chunk.count)
        }
        try writer.synchronize()
    }

    private func copyAttributes(from sourceURL: URL, to destinationURL: URL) throws {
        var st = stat()
        guard lstat(sourceURL.path, &st) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        let mode = st.st_mode & 0o7777
        guard chmod(destinationURL.path, mode) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }

        let listSize = listxattr(sourceURL.path, nil, 0, XATTR_NOFOLLOW)
        guard listSize > 0 else { return }

        var nameBuffer = [CChar](repeating: 0, count: listSize)
        let readListSize = listxattr(sourceURL.path, &nameBuffer, listSize, XATTR_NOFOLLOW)
        guard readListSize > 0 else { return }

        var start = 0
        while start < readListSize {
            let attrName = nameBuffer.withUnsafeBufferPointer { buffer -> String in
                let ptr = buffer.baseAddress!.advanced(by: start)
                return String(cString: ptr)
            }
            start += attrName.utf8.count + 1
            guard !attrName.isEmpty else { continue }

            let valueSize = getxattr(sourceURL.path, attrName, nil, 0, 0, XATTR_NOFOLLOW)
            guard valueSize >= 0 else { continue }

            var valueBuffer = [UInt8](repeating: 0, count: max(valueSize, 1))
            let actualSize = valueSize == 0
                ? 0
                : getxattr(sourceURL.path, attrName, &valueBuffer, valueSize, 0, XATTR_NOFOLLOW)
            guard actualSize >= 0 else { continue }

            let status = setxattr(destinationURL.path, attrName, valueBuffer, actualSize, 0, XATTR_NOFOLLOW)
            if status != 0 {
                // Ignore system-managed Apple xattrs (e.g. provenance/MACL) that cannot be reapplied by user code.
                if attrName.hasPrefix("com.apple.") && (errno == EPERM || errno == EACCES || errno == ENOTSUP) {
                    continue
                }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
    }
}

private extension Data {
    func readBigEndianUInt32(at offset: Int) -> UInt32 {
        withUnsafeBytes {
            $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self).bigEndian
        }
    }

    func readBigEndianUInt64(at offset: Int) -> UInt64 {
        withUnsafeBytes {
            $0.loadUnaligned(fromByteOffset: offset, as: UInt64.self).bigEndian
        }
    }
}
