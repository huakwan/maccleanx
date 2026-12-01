import Darwin
import Foundation

struct LargeOldFilesService: Sendable {
    var homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    var fetchSpotlightLastUsed: @Sendable ([URL]) -> [Date?] = { LargeOldFilesService.spotlightLastUsed(for: $0) }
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

    static let packageExtensions: Set<String> = [
        "app", "photoslibrary", "photolibrary", "migratedphotolibrary", "aplibrary",
        "musiclibrary", "tvlibrary", "imovielibrary", "fcpbundle", "logicx", "band",
        "lrdata", "xcodeproj", "xcworkspace", "bundle", "framework", "plugin", "kext",
        "dsym", "pkg", "mpkg", "rtfd", "pages", "numbers", "key", "vmwarevm", "pvm",
        "sparsebundle"
    ]

    static func isPackageName(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return !ext.isEmpty && packageExtensions.contains(ext)
    }

    func isEligible(_ url: URL) -> Bool {
        let homePath = homeDirectory.standardizedFileURL.path
        guard !homePath.isEmpty,
              !url.pathComponents.contains(".."),
              url.hasUnredirectedPath else {
            return false
        }

        let itemPath = url.standardizedFileURL.path
        let prefix = homePath.hasSuffix("/") ? homePath : homePath + "/"
        let caseInsensitive = !homeDirectory.volumeSupportsCaseSensitiveNames

        let matchesHome = caseInsensitive
            ? itemPath.range(of: prefix, options: [.anchored, .caseInsensitive]) != nil
            : itemPath.hasPrefix(prefix)
        guard matchesHome else {
            return false
        }

        let relativePath = String(itemPath.dropFirst(prefix.count))
        let components = relativePath.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard let firstComponent = components.first else {
            return false
        }

        let isLibrary = caseInsensitive
            ? firstComponent.caseInsensitiveCompare("Library") == .orderedSame
            : firstComponent == "Library"
        if isLibrary {
            return false
        }

        if components.contains(where: { $0.hasPrefix(".") }) {
            return false
        }

        for ancestor in components.dropLast() where Self.isPackageName(ancestor) {
            return false
        }

        var st = stat()
        guard lstat(url.path, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG else {
            return false
        }
        return true
    }

    func scan(
        minBytes: Int64,
        isCancelled: @Sendable () -> Bool = { false },
        onProgress: @Sendable (Int) -> Void = { _ in }
    ) -> LargeOldScanResult {
        guard homeDirectory.hasUnredirectedPath else {
            return LargeOldScanResult(files: [], checkedCount: 0, wasCancelled: false)
        }

        let homePath = homeDirectory.standardizedFileURL.path
        let caseInsensitive = !homeDirectory.volumeSupportsCaseSensitiveNames
        let keys: Set<URLResourceKey> = [
            .isDirectoryKey,
            .isRegularFileKey,
            .isSymbolicLinkKey,
            .isPackageKey,
            .isVolumeKey
        ]

        guard let enumerator = FileManager.default.enumerator(
            at: homeDirectory,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles],
            errorHandler: { _, _ in true }
        ) else {
            return LargeOldScanResult(files: [], checkedCount: 0, wasCancelled: false)
        }

        var found: [LargeOldFile] = []
        var checkedCount = 0
        var wasCancelled = false

        for case let url as URL in enumerator {
            if isCancelled() {
                wasCancelled = true
                break
            }

            checkedCount += 1
            if checkedCount % 250 == 0 {
                onProgress(checkedCount)
            }

            let name = url.lastPathComponent
            if name.hasPrefix(".") {
                enumerator.skipDescendants()
                continue
            }

            guard let values = try? url.resourceValues(forKeys: keys) else {
                enumerator.skipDescendants()
                continue
            }

            if values.isSymbolicLink == true || values.isVolume == true {
                enumerator.skipDescendants()
                continue
            }

            if values.isDirectory == true {
                let parentPath = url.deletingLastPathComponent().standardizedFileURL.path
                let isHomeChild = caseInsensitive
                    ? parentPath.caseInsensitiveCompare(homePath) == .orderedSame
                    : parentPath == homePath
                let isLibrary = caseInsensitive
                    ? name.caseInsensitiveCompare("Library") == .orderedSame
                    : name == "Library"

                if (isHomeChild && isLibrary) || values.isPackage == true || Self.isPackageName(name) {
                    enumerator.skipDescendants()
                }
                continue
            }

            guard values.isRegularFile == true else { continue }

            var st = stat()
            guard lstat(url.path, &st) == 0,
                  (st.st_mode & S_IFMT) == S_IFREG,
                  st.st_blocks > 0 else {
                continue
            }

            let allocatedBytes = Int64(st.st_blocks) * 512
            guard allocatedBytes >= minBytes,
                  isEligible(url),
                  let identity = FileIdentity(url) else {
                continue
            }

            let fallbackDate = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
            found.append(
                LargeOldFile(
                    url: url,
                    name: name,
                    size: allocatedBytes,
                    lastUsed: fallbackDate,
                    kind: LargeFileKind.classify(url: url),
                    identity: identity,
                    isSelected: false
                )
            )
        }

        onProgress(checkedCount)

        if !wasCancelled && !found.isEmpty {
            let spotlightDates = fetchSpotlightLastUsed(found.map(\.url))
            if spotlightDates.count == found.count {
                for index in found.indices {
                    if let spotlightDate = spotlightDates[index] {
                        let existing = found[index]
                        found[index] = LargeOldFile(
                            url: existing.url,
                            name: existing.name,
                            size: existing.size,
                            lastUsed: spotlightDate,
                            kind: existing.kind,
                            identity: existing.identity,
                            isSelected: false
                        )
                    }
                }
            }
        }

        found.sort { first, second in
            if first.size != second.size {
                return first.size > second.size
            }
            let order = first.name.localizedStandardCompare(second.name)
            return order == .orderedSame ? first.url.path < second.url.path : order == .orderedAscending
        }

        return LargeOldScanResult(files: found, checkedCount: checkedCount, wasCancelled: wasCancelled)
    }

    static func spotlightLastUsed(for urls: [URL]) -> [Date?] {
        guard !urls.isEmpty else { return [] }
        var output: [Date?] = []
        output.reserveCapacity(urls.count)

        let chunkSize = 100
        var start = 0
        while start < urls.count {
            let end = min(start + chunkSize, urls.count)
            let chunk = Array(urls[start..<end])
            start = end

            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/mdls")
            process.arguments = ["-name", "kMDItemLastUsedDate"] + chunk.map(\.path)
            let stdoutPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = FileHandle.nullDevice

            do {
                try process.run()
                let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()

                let text = String(data: data, encoding: .utf8) ?? ""
                let parsed = text
                    .split(whereSeparator: \.isNewline)
                    .map(String.init)
                    .filter { $0.hasPrefix("kMDItemLastUsedDate") }
                    .map(parseMDLSDate(_:))

                if parsed.count == chunk.count {
                    output.append(contentsOf: parsed)
                } else {
                    output.append(contentsOf: repeatElement(nil, count: chunk.count))
                }
            } catch {
                output.append(contentsOf: repeatElement(nil, count: chunk.count))
            }
        }

        return output
    }

    static func parseMDLSDate(_ line: String) -> Date? {
        guard let separatorIndex = line.firstIndex(of: "=") else { return nil }
        let value = line[line.index(after: separatorIndex)...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value != "(null)" else { return nil }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        return formatter.date(from: value)
    }

    func remove(_ plan: LargeOldRemovalPlan) -> LargeOldRemovalReport {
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

        return LargeOldRemovalReport(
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
}
