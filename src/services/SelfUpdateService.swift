import CryptoKit
import Foundation

struct SelfUpdateService: Sendable {
    static let current = SelfUpdateService()

    let repository: String
    let expectedBundleID: String
    let fetchData: @Sendable (URL) async throws -> (Data, URLResponse)
    let downloadFile: @Sendable (URL, @Sendable @escaping (Double?) -> Void) async throws -> URL
    let extractZip: @Sendable (URL, URL) throws -> Void
    let verifyCodeSignature: @Sendable (URL) throws -> Void
    let launchInstallerScript: @Sendable (URL, [String]) throws -> Void

    init(
        repository: String = "huakwan/maczestkit",
        expectedBundleID: String = "com.huakwan.maczestkit",
        fetchData: @escaping @Sendable (URL) async throws -> (Data, URLResponse) = SelfUpdateService.defaultFetchData,
        downloadFile: @escaping @Sendable (URL, @Sendable @escaping (Double?) -> Void) async throws -> URL = SelfUpdateService.defaultDownloadFile,
        extractZip: @escaping @Sendable (URL, URL) throws -> Void = SelfUpdateService.defaultExtractZip,
        verifyCodeSignature: @escaping @Sendable (URL) throws -> Void = SelfUpdateService.defaultVerifyCodeSignature,
        launchInstallerScript: @escaping @Sendable (URL, [String]) throws -> Void = SelfUpdateService.defaultLaunchInstallerScript
    ) {
        self.repository = repository
        self.expectedBundleID = expectedBundleID
        self.fetchData = fetchData
        self.downloadFile = downloadFile
        self.extractZip = extractZip
        self.verifyCodeSignature = verifyCodeSignature
        self.launchInstallerScript = launchInstallerScript
    }

    var latestReleaseAPIURL: URL {
        URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    }

    func checkForUpdates(currentVersion: String) async -> SelfUpdateCheckResult {
        do {
            let (data, response) = try await fetchData(latestReleaseAPIURL)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                return .failed("GitHub Releases returned HTTP \(http.statusCode).")
            }
            return try Self.parseGitHubRelease(data: data, currentVersion: currentVersion)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    func downloadAndStageUpdate(
        _ release: SelfUpdateRelease,
        onProgress: @Sendable @escaping (Double?) -> Void = { _ in },
        onVerifying: @Sendable @escaping () -> Void = {}
    ) async throws -> URL {
        let zipURL = try await downloadFile(release.zipDownloadURL, onProgress)
        defer { try? FileManager.default.removeItem(at: zipURL) }

        onVerifying()

        var expectedHash = release.expectedSHA256?.lowercased()
        if expectedHash == nil, let checksumURL = release.checksumURL {
            let (data, response) = try await fetchData(checksumURL)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw SelfUpdateError.downloadFailed("Checksum request returned HTTP \(http.statusCode).")
            }
            if let text = String(data: data, encoding: .utf8) {
                expectedHash = Self.parseSHA256(from: text, expectedFilename: release.zipDownloadURL.lastPathComponent)
            }
        }

        if let expectedHash {
            let actualHash = try Self.sha256Hex(of: zipURL)
            guard actualHash == expectedHash else {
                throw SelfUpdateError.checksumMismatch(expected: expectedHash, actual: actualHash)
            }
        }

        let stagingRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacZestKitUpdate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)

        do {
            try extractZip(zipURL, stagingRoot)
            let appURL = try locateAppBundle(in: stagingRoot)
            try validateExtractedApp(at: appURL, expectedVersion: release.version)
            return appURL
        } catch {
            try? FileManager.default.removeItem(at: stagingRoot)
            throw error
        }
    }

    func validateExtractedApp(at appURL: URL, expectedVersion: String) throws {
        let infoPlistURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let plistData = try? Data(contentsOf: infoPlistURL),
              let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any] else {
            throw SelfUpdateError.invalidBundle("Missing or unreadable Info.plist.")
        }

        guard let bundleID = plist["CFBundleIdentifier"] as? String, bundleID == expectedBundleID else {
            let found = plist["CFBundleIdentifier"] as? String ?? "unknown"
            throw SelfUpdateError.invalidBundle("Unexpected bundle identifier '\(found)'.")
        }

        let rawVersion = plist["CFBundleShortVersionString"] as? String ?? ""
        let normalizedBundleVersion = AppVersionComparator.normalize(rawVersion)
        let normalizedExpectedVersion = AppVersionComparator.normalize(expectedVersion)
        guard !normalizedBundleVersion.isEmpty, normalizedBundleVersion == normalizedExpectedVersion else {
            throw SelfUpdateError.invalidBundle("Bundle version '\(rawVersion)' does not match release '\(expectedVersion)'.")
        }

        guard let executableName = plist["CFBundleExecutable"] as? String, !executableName.isEmpty else {
            throw SelfUpdateError.invalidBundle("Missing CFBundleExecutable.")
        }
        let executableURL = appURL
            .appendingPathComponent("Contents/MacOS", isDirectory: true)
            .appendingPathComponent(executableName)
        guard FileManager.default.isExecutableFile(atPath: executableURL.path) else {
            throw SelfUpdateError.invalidBundle("Missing executable '\(executableName)'.")
        }

        try verifyCodeSignature(appURL)
    }

    func scheduleInstall(stagedApp: URL, targetApp: URL, currentPID: Int32) throws {
        guard targetApp.pathExtension == "app",
              !targetApp.lastPathComponent.contains("Dev") else {
            throw SelfUpdateError.cannotUpdateDevBuild
        }

        let parentDir = targetApp.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parentDir.path) else {
            throw SelfUpdateError.targetNotWritable(parentDir.path)
        }

        let stagingRoot = stagedApp.deletingLastPathComponent()
        let backupApp = stagingRoot.appendingPathComponent("MacZestKit.backup.app", isDirectory: true)
        let scriptURL = stagingRoot.appendingPathComponent("install_update.sh")

        do {
            try Self.makeInstallScript().write(to: scriptURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
            try launchInstallerScript(
                scriptURL,
                [stagedApp.path, targetApp.path, String(currentPID), backupApp.path, stagingRoot.path]
            )
        } catch let error as SelfUpdateError {
            throw error
        } catch {
            throw SelfUpdateError.installScriptFailed(error.localizedDescription)
        }
    }

    private func locateAppBundle(in stagingRoot: URL) throws -> URL {
        let preferred = stagingRoot.appendingPathComponent("MacZestKit.app", isDirectory: true)
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: preferred.path, isDirectory: &isDirectory), isDirectory.boolValue {
            return preferred
        }

        let children = (try? FileManager.default.contentsOfDirectory(
            at: stagingRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        if let app = children.first(where: { $0.pathExtension == "app" }) {
            return app
        }
        throw SelfUpdateError.invalidBundle("MacZestKit.app was not found inside the downloaded archive.")
    }

    // MARK: - Pure Helpers

    private struct GitHubReleasePayload: Decodable {
        struct Asset: Decodable {
            let name: String
            let browserDownloadURL: URL

            enum CodingKeys: String, CodingKey {
                case name
                case browserDownloadURL = "browser_download_url"
            }
        }

        let tagName: String
        let body: String?
        let htmlURL: URL
        let draft: Bool
        let publishedAt: Date?
        let assets: [Asset]

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case body
            case htmlURL = "html_url"
            case draft
            case publishedAt = "published_at"
            case assets
        }
    }

    static func parseGitHubRelease(data: Data, currentVersion: String) throws -> SelfUpdateCheckResult {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let payload: GitHubReleasePayload
        do {
            payload = try decoder.decode(GitHubReleasePayload.self, from: data)
        } catch {
            throw SelfUpdateError.invalidReleaseResponse
        }

        guard !payload.draft else {
            throw SelfUpdateError.invalidReleaseResponse
        }

        let latestVersion = AppVersionComparator.normalize(payload.tagName)
        let normalizedCurrent = AppVersionComparator.normalize(currentVersion)
        guard !latestVersion.isEmpty else {
            throw SelfUpdateError.invalidReleaseResponse
        }

        guard AppVersionComparator.isNewer(latestVersion, than: normalizedCurrent) else {
            return .upToDate(currentVersion: normalizedCurrent, latestVersion: latestVersion)
        }

        let preferredZipName = "MacZestKit-\(latestVersion).zip".lowercased()
        let zipAsset = payload.assets.first(where: { $0.name.lowercased() == preferredZipName })
            ?? payload.assets.first(where: {
                let lower = $0.name.lowercased()
                return lower.hasPrefix("maczestkit") && lower.hasSuffix(".zip")
            })

        guard let zipAsset else {
            throw SelfUpdateError.noCompatibleAsset
        }

        let expectedChecksumName = "\(zipAsset.name).sha256".lowercased()
        let checksumAsset = payload.assets.first(where: { $0.name.lowercased() == expectedChecksumName })
            ?? payload.assets.first(where: { $0.name.lowercased() == "sha256sums.txt" })

        let trimmedNotes = payload.body?.trimmingCharacters(in: .whitespacesAndNewlines)
        let release = SelfUpdateRelease(
            version: latestVersion,
            tagName: payload.tagName,
            releaseNotes: (trimmedNotes?.isEmpty == false) ? trimmedNotes : nil,
            publishedAt: payload.publishedAt,
            htmlURL: payload.htmlURL,
            zipDownloadURL: zipAsset.browserDownloadURL,
            checksumURL: checksumAsset?.browserDownloadURL,
            expectedSHA256: nil
        )
        return .updateAvailable(release)
    }

    static func parseSHA256(from text: String, expectedFilename: String) -> String? {
        let lines = text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        for line in lines {
            let tokens = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard let hash = tokens.first, isValidSHA256Hex(hash) else { continue }
            if tokens.count == 1 {
                if lines.count == 1 {
                    return hash.lowercased()
                }
                continue
            }
            let fileToken = tokens.dropFirst().joined(separator: " ")
            let normalizedFile = URL(fileURLWithPath: fileToken.replacingOccurrences(of: "*", with: "")).lastPathComponent
            if normalizedFile.caseInsensitiveCompare(expectedFilename) == .orderedSame {
                return hash.lowercased()
            }
        }
        return nil
    }

    private static func isValidSHA256Hex(_ candidate: String) -> Bool {
        guard candidate.count == 64 else { return false }
        return candidate.unicodeScalars.allSatisfy { scalar in
            (scalar >= "0" && scalar <= "9")
                || (scalar >= "a" && scalar <= "f")
                || (scalar >= "A" && scalar <= "F")
        }
    }

    static func sha256Hex(of fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }

        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 65_536) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func makeInstallScript() -> String {
        """
        #!/bin/sh
        set -eu
        trap '' HUP

        STAGED_APP="$1"
        TARGET_APP="$2"
        PID="$3"
        BACKUP_APP="$4"
        STAGING_ROOT="$5"

        i=0
        while kill -0 "$PID" 2>/dev/null; do
            i=$((i + 1))
            if [ "$i" -ge 30 ]; then
                exit 1
            fi
            sleep 0.5
        done

        [ -d "$STAGED_APP" ] || exit 1

        rm -rf "$BACKUP_APP"
        if [ -e "$TARGET_APP" ]; then
            mv "$TARGET_APP" "$BACKUP_APP"
        fi

        if ! mv "$STAGED_APP" "$TARGET_APP"; then
            if [ -e "$BACKUP_APP" ] && [ ! -e "$TARGET_APP" ]; then
                mv "$BACKUP_APP" "$TARGET_APP" || true
            fi
            exit 1
        fi

        rm -rf "$BACKUP_APP" "$STAGING_ROOT"
        /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$TARGET_APP" >/dev/null 2>&1 || true

        if [ "${MACZESTKIT_SKIP_RELAUNCH:-0}" != "1" ]; then
            open "$TARGET_APP"
        fi
        """
    }

    // MARK: - Default System Implementations

    @Sendable
    private static func defaultFetchData(_ url: URL) async throws -> (Data, URLResponse) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("MacZestKit-Updater", forHTTPHeaderField: "User-Agent")
        return try await URLSession.shared.data(for: request)
    }

    @Sendable
    private static func defaultDownloadFile(
        _ url: URL,
        onProgress: @Sendable @escaping (Double?) -> Void
    ) async throws -> URL {
        let delegate = DownloadSessionDelegate(onProgress: onProgress)
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        return try await withCheckedThrowingContinuation { continuation in
            delegate.setContinuation(continuation)
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 120)
            request.setValue("MacZestKit-Updater", forHTTPHeaderField: "User-Agent")
            let task = session.downloadTask(with: request)
            task.resume()
        }
    }

    @Sendable
    private static func defaultExtractZip(_ zipURL: URL, to destinationDir: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-xk", zipURL.path, destinationDir.path]
        let errorPipe = Pipe()
        process.standardError = errorPipe
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
            let message = String(data: errorData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            throw SelfUpdateError.extractionFailed(message?.isEmpty == false ? message! : "ditto exited with status \(process.terminationStatus).")
        }
    }

    @Sendable
    private static func defaultVerifyCodeSignature(_ appURL: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = ["--verify", "--deep", "--strict", appURL.path]
        let errorPipe = Pipe()
        process.standardError = errorPipe
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
            let message = String(data: errorData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            throw SelfUpdateError.invalidBundle(message?.isEmpty == false ? message! : "Code signature verification failed.")
        }
    }

    @Sendable
    private static func defaultLaunchInstallerScript(_ scriptURL: URL, arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [scriptURL.path] + arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }
}

private final class DownloadSessionDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let onProgress: @Sendable (Double?) -> Void
    private var continuation: CheckedContinuation<URL, Error>?
    private var downloadedURL: URL?

    init(onProgress: @escaping @Sendable (Double?) -> Void) {
        self.onProgress = onProgress
    }

    func setContinuation(_ continuation: CheckedContinuation<URL, Error>) {
        lock.lock()
        self.continuation = continuation
        lock.unlock()
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else {
            onProgress(nil)
            return
        }
        let fraction = min(max(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite), 0), 1)
        onProgress(fraction)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacZestKit-\(UUID().uuidString).zip")
        do {
            try FileManager.default.moveItem(at: location, to: destination)
            lock.lock()
            downloadedURL = destination
            lock.unlock()
        } catch {
            complete(with: .failure(SelfUpdateError.downloadFailed(error.localizedDescription)))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            cleanupDownloadedFile()
            complete(with: .failure(SelfUpdateError.downloadFailed(error.localizedDescription)))
            return
        }
        if let http = task.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            cleanupDownloadedFile()
            complete(with: .failure(SelfUpdateError.downloadFailed("HTTP \(http.statusCode)")))
            return
        }
        lock.lock()
        let fileURL = downloadedURL
        lock.unlock()
        if let fileURL {
            complete(with: .success(fileURL))
        } else {
            complete(with: .failure(SelfUpdateError.downloadFailed("No file was received.")))
        }
    }

    private func cleanupDownloadedFile() {
        lock.lock()
        let url = downloadedURL
        downloadedURL = nil
        lock.unlock()
        if let url {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func complete(with result: Result<URL, Error>) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(with: result)
    }
}
