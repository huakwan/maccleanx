import CryptoKit
import Foundation

struct SelfUpdateTests {
    static func runAll() async throws {
        let tests: [(String, () async throws -> Void)] = [
            ("SelfUpdateService parses GitHub releases, skips drafts, and detects up-to-date versions", { try testGitHubReleaseParsing() }),
            ("SelfUpdateService parses SHA-256 checksum lines and rejects malformed hashes", { testSHA256Parsing() }),
            ("SelfUpdateService computes streaming SHA-256 file digests", { try testSHA256FileHashing() }),
            ("SelfUpdateService stages verified updates and rejects bad checksums or bundle IDs", { try await testDownloadAndStageVerification() }),
            ("SelfUpdateService enforces install guards and swaps or rolls back bundles safely", { try testScheduleAndInstallScript() })
        ]

        for (name, test) in tests {
            try await test()
            print("PASS \(name)")
        }
    }

    private static func testGitHubReleaseParsing() throws {
        let json = """
        {
          "tag_name": "v0.2.0",
          "body": "Bug fixes and improvements.",
          "html_url": "https://github.com/huakwan/maczestkit/releases/tag/v0.2.0",
          "draft": false,
          "published_at": "2026-12-01T07:00:00Z",
          "assets": [
            {
              "name": "MacZestKit-0.2.0.dmg",
              "browser_download_url": "https://github.com/huakwan/maczestkit/releases/download/v0.2.0/MacZestKit-0.2.0.dmg"
            },
            {
              "name": "MacZestKit-0.2.0.zip",
              "browser_download_url": "https://github.com/huakwan/maczestkit/releases/download/v0.2.0/MacZestKit-0.2.0.zip"
            },
            {
              "name": "MacZestKit-0.2.0.zip.sha256",
              "browser_download_url": "https://github.com/huakwan/maczestkit/releases/download/v0.2.0/MacZestKit-0.2.0.zip.sha256"
            }
          ]
        }
        """.data(using: .utf8)!

        let available = try SelfUpdateService.parseGitHubRelease(data: json, currentVersion: "0.1.0")
        guard case .updateAvailable(let release) = available else {
            throw Failure("Expected updateAvailable for 0.1.0 -> 0.2.0")
        }
        expect(release.version == "0.2.0")
        expect(release.tagName == "v0.2.0")
        expect(release.releaseNotes == "Bug fixes and improvements.")
        expect(release.zipDownloadURL.lastPathComponent == "MacZestKit-0.2.0.zip")
        expect(release.checksumURL?.lastPathComponent == "MacZestKit-0.2.0.zip.sha256")

        let upToDate = try SelfUpdateService.parseGitHubRelease(data: json, currentVersion: "0.2.0")
        expect(upToDate == .upToDate(currentVersion: "0.2.0", latestVersion: "0.2.0"))

        let draftJSON = """
        {
          "tag_name": "v0.3.0",
          "body": "",
          "html_url": "https://github.com/huakwan/maczestkit/releases/tag/v0.3.0",
          "draft": true,
          "assets": []
        }
        """.data(using: .utf8)!
        do {
            _ = try SelfUpdateService.parseGitHubRelease(data: draftJSON, currentVersion: "0.1.0")
            throw Failure("Expected draft release to throw invalidReleaseResponse")
        } catch let error as SelfUpdateError {
            expect(error == .invalidReleaseResponse)
        }
    }

    private static func testSHA256Parsing() {
        let validHash = String(repeating: "a", count: 64)
        let upperHash = String(repeating: "B", count: 64)

        expect(SelfUpdateService.parseSHA256(
            from: "\(upperHash)  MacZestKit-0.2.0.zip\n",
            expectedFilename: "MacZestKit-0.2.0.zip"
        ) == upperHash.lowercased())

        let multiLine = """
        \(String(repeating: "1", count: 64))  MacZestKit-0.2.0.dmg
        \(validHash) *MacZestKit-0.2.0.zip
        """
        expect(SelfUpdateService.parseSHA256(
            from: multiLine,
            expectedFilename: "MacZestKit-0.2.0.zip"
        ) == validHash)

        expect(SelfUpdateService.parseSHA256(
            from: validHash,
            expectedFilename: "MacZestKit-0.2.0.zip"
        ) == validHash)

        expect(SelfUpdateService.parseSHA256(
            from: "not-a-hash  MacZestKit-0.2.0.zip",
            expectedFilename: "MacZestKit-0.2.0.zip"
        ) == nil)
    }

    private static func testSHA256FileHashing() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let file = root.appendingPathComponent("sample.bin")
        let payload = Data("maczestkit-update-payload".utf8)
        try payload.write(to: file)

        let expected = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let actual = try SelfUpdateService.sha256Hex(of: file)
        expect(actual == expected)
    }

    private static func testDownloadAndStageVerification() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let fakeZip = root.appendingPathComponent("MacZestKit-0.2.0.zip")
        let zipPayload = Data("fake-zip-bytes".utf8)
        try zipPayload.write(to: fakeZip)
        let expectedHash = SHA256.hash(data: zipPayload).map { String(format: "%02x", $0) }.joined()
        let checksumText = "\(expectedHash)  MacZestKit-0.2.0.zip\n"

        let zipURL = URL(string: "https://example.com/MacZestKit-0.2.0.zip")!
        let checksumURL = URL(string: "https://example.com/MacZestKit-0.2.0.zip.sha256")!
        let release = SelfUpdateRelease(
            version: "0.2.0",
            tagName: "v0.2.0",
            releaseNotes: nil,
            publishedAt: nil,
            htmlURL: URL(string: "https://example.com/release")!,
            zipDownloadURL: zipURL,
            checksumURL: checksumURL,
            expectedSHA256: nil
        )

        let validService = SelfUpdateService(
            fetchData: { url in
                let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (Data(checksumText.utf8), response)
            },
            downloadFile: { _, onProgress in
                let copy = root.appendingPathComponent("dl-\(UUID().uuidString).zip")
                try FileManager.default.copyItem(at: fakeZip, to: copy)
                onProgress(1.0)
                return copy
            },
            extractZip: { _, destination in
                try createAppBundle(
                    in: destination,
                    name: "MacZestKit",
                    bundleID: "com.huakwan.maczestkit",
                    version: "0.2.0"
                )
            },
            verifyCodeSignature: { _ in }
        )

        let stagedApp = try await validService.downloadAndStageUpdate(release)
        defer { try? FileManager.default.removeItem(at: stagedApp.deletingLastPathComponent()) }
        expect(stagedApp.lastPathComponent == "MacZestKit.app")
        expect(FileManager.default.fileExists(atPath: stagedApp.path))

        // Checksum mismatch
        let badHashService = SelfUpdateService(
            fetchData: { url in
                let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                let wrong = "\(String(repeating: "0", count: 64))  MacZestKit-0.2.0.zip\n"
                return (Data(wrong.utf8), response)
            },
            downloadFile: validService.downloadFile,
            extractZip: validService.extractZip,
            verifyCodeSignature: { _ in }
        )
        do {
            _ = try await badHashService.downloadAndStageUpdate(release)
            throw Failure("Expected checksumMismatch error")
        } catch let error as SelfUpdateError {
            if case .checksumMismatch = error { } else {
                throw Failure("Unexpected error: \(error)")
            }
        }

        // Wrong bundle ID
        let wrongBundleService = SelfUpdateService(
            fetchData: validService.fetchData,
            downloadFile: validService.downloadFile,
            extractZip: { _, destination in
                try createAppBundle(
                    in: destination,
                    name: "MacZestKit",
                    bundleID: "com.example.malicious",
                    version: "0.2.0"
                )
            },
            verifyCodeSignature: { _ in }
        )
        do {
            _ = try await wrongBundleService.downloadAndStageUpdate(release)
            throw Failure("Expected invalidBundle error for wrong bundle ID")
        } catch let error as SelfUpdateError {
            if case .invalidBundle = error { } else {
                throw Failure("Unexpected error: \(error)")
            }
        }
    }

    private static func testScheduleAndInstallScript() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let service = SelfUpdateService(launchInstallerScript: { _, _ in })
        let devTarget = root.appendingPathComponent("MacZestKitDev.app", isDirectory: true)
        let stagedDummy = root.appendingPathComponent("staged/MacZestKit.app", isDirectory: true)
        do {
            try service.scheduleInstall(stagedApp: stagedDummy, targetApp: devTarget, currentPID: 999_999)
            throw Failure("Expected cannotUpdateDevBuild")
        } catch let error as SelfUpdateError {
            expect(error == .cannotUpdateDevBuild)
        }

        let lockedDir = root.appendingPathComponent("locked", isDirectory: true)
        try FileManager.default.createDirectory(at: lockedDir, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: lockedDir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: lockedDir.path) }
        do {
            try service.scheduleInstall(
                stagedApp: stagedDummy,
                targetApp: lockedDir.appendingPathComponent("MacZestKit.app"),
                currentPID: 999_999
            )
            throw Failure("Expected targetNotWritable")
        } catch let error as SelfUpdateError {
            if case .targetNotWritable = error { } else {
                throw Failure("Unexpected error: \(error)")
            }
        }

        // Test successful swap using makeInstallScript
        let appsDir = root.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: appsDir, withIntermediateDirectories: true)
        let targetApp = try createAppBundle(
            in: appsDir,
            name: "MacZestKit",
            bundleID: "com.huakwan.maczestkit",
            version: "0.1.0"
        )
        try Data("old-marker".utf8).write(to: targetApp.appendingPathComponent("Contents/marker.txt"))

        let stagingRoot = root.appendingPathComponent("staging", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        let stagedApp = try createAppBundle(
            in: stagingRoot,
            name: "MacZestKit",
            bundleID: "com.huakwan.maczestkit",
            version: "0.2.0"
        )
        try Data("new-marker".utf8).write(to: stagedApp.appendingPathComponent("Contents/marker.txt"))
        let backupApp = stagingRoot.appendingPathComponent("MacZestKit.backup.app", isDirectory: true)

        let scriptURL = stagingRoot.appendingPathComponent("install_update.sh")
        let installScript = SelfUpdateService.makeInstallScript()
        expect(installScript.contains("trap '' HUP"))
        try installScript.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let missingStaged = stagingRoot.appendingPathComponent("Missing.app", isDirectory: true)
        let missingStatus = try runInstallScript(
            scriptURL: scriptURL,
            arguments: [missingStaged.path, targetApp.path, "999999", backupApp.path, stagingRoot.path]
        )
        expect(missingStatus != 0)
        let preservedMarker = try String(contentsOf: targetApp.appendingPathComponent("Contents/marker.txt"), encoding: .utf8)
        expect(preservedMarker == "old-marker")

        let status = try runInstallScript(
            scriptURL: scriptURL,
            arguments: [stagedApp.path, targetApp.path, "999999", backupApp.path, stagingRoot.path]
        )
        expect(status == 0)
        let updatedMarker = try String(contentsOf: targetApp.appendingPathComponent("Contents/marker.txt"), encoding: .utf8)
        expect(updatedMarker == "new-marker")
        expect(!FileManager.default.fileExists(atPath: stagingRoot.path))

        // Test waiting for a live process PID before swapping
        let liveStagingRoot = root.appendingPathComponent("live-staging", isDirectory: true)
        try FileManager.default.createDirectory(at: liveStagingRoot, withIntermediateDirectories: true)
        let liveStagedApp = try createAppBundle(
            in: liveStagingRoot,
            name: "MacZestKit",
            bundleID: "com.huakwan.maczestkit",
            version: "0.3.0"
        )
        try Data("live-marker".utf8).write(to: liveStagedApp.appendingPathComponent("Contents/marker.txt"))
        let liveBackupApp = liveStagingRoot.appendingPathComponent("MacZestKit.backup.app", isDirectory: true)
        let liveScriptURL = liveStagingRoot.appendingPathComponent("install_update.sh")
        try installScript.write(to: liveScriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: liveScriptURL.path)

        let sleeper = Process()
        sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleeper.arguments = ["0.3"]
        try sleeper.run()
        let sleeperPID = sleeper.processIdentifier
        let reaped = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            sleeper.waitUntilExit()
            reaped.signal()
        }

        let liveStatus = try runInstallScript(
            scriptURL: liveScriptURL,
            arguments: [liveStagedApp.path, targetApp.path, String(sleeperPID), liveBackupApp.path, liveStagingRoot.path]
        )
        reaped.wait()
        expect(liveStatus == 0)
        let liveUpdatedMarker = try String(contentsOf: targetApp.appendingPathComponent("Contents/marker.txt"), encoding: .utf8)
        expect(liveUpdatedMarker == "live-marker")
        expect(!FileManager.default.fileExists(atPath: liveStagingRoot.path))
    }

    private static func runInstallScript(scriptURL: URL, arguments: [String]) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [scriptURL.path] + arguments
        var env = ProcessInfo.processInfo.environment
        env["MACZESTKIT_SKIP_RELAUNCH"] = "1"
        process.environment = env
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    private static func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SelfUpdateTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @discardableResult
    private static func createAppBundle(
        in parentDir: URL,
        name: String,
        bundleID: String,
        version: String
    ) throws -> URL {
        let appURL = parentDir.appendingPathComponent("\(name).app", isDirectory: true)
        let contents = appURL.appendingPathComponent("Contents", isDirectory: true)
        let macOS = contents.appendingPathComponent("MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)

        let execURL = macOS.appendingPathComponent(name)
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: execURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: execURL.path)

        let plist: [String: Any] = [
            "CFBundleIdentifier": bundleID,
            "CFBundleShortVersionString": version,
            "CFBundleExecutable": name,
            "CFBundleName": name
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: contents.appendingPathComponent("Info.plist"))
        return appURL
    }
}

private struct Failure: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

private func expect(_ condition: Bool, line: UInt = #line) {
    precondition(condition, "SelfUpdateTests assertion failed at line \(line)")
}
