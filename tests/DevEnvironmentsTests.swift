import Darwin
import Foundation

struct DevEnvironmentsTests {
    private let fixture: DevEnvFixture

    static func runAll() async throws {
        let tests: [(String, (Self) async throws -> Void)] = [
            ("Dev Environments expands tilde and wildcards, skips empty dirs, and deduplicates", { try $0.testScanExpansionAndDeduplication() }),
            ("Dev Environments supports Move to Trash and Empty Contents modes", { try $0.testMoveFolderVsEmptyContents() }),
            ("Dev Environments enforces TOCTOU, symlink, and eligibility safety checks", { try $0.testTOCTOUSymlinkAndEligibilityChecks() }),
            ("Dev Environments detects orphaned VS Code/Cursor workspaces and ignores remote URIs", { try $0.testOrphanedWorkspacesDetectionAndRemoval() }),
            ("Dev Environments parses Pip packages, validates names, and runs uninstall safely", { try $0.testPipPackageParsingValidationAndUninstall() })
        ]

        for (name, test) in tests {
            let fixture = try DevEnvFixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            try await test(Self(fixture: fixture))
            print("PASS \(name)")
        }
    }

    func testScanExpansionAndDeduplication() throws {
        // Non-empty AndroidStudio wildcard match
        _ = try fixture.createFile(
            "Library/Application Support/Google/AndroidStudio2024.1/cache.bin",
            bytes: 4096
        )
        // Non-matching sibling should not appear under Android Studio
        _ = try fixture.createFile(
            "Library/Application Support/Google/Chrome/Default/Cookies",
            bytes: 4096
        )
        // Empty directory & .DS_Store-only directory should be skipped
        _ = try fixture.createDirectory("Library/Caches/Google/AndroidStudioEmpty")
        _ = try fixture.createFile("Library/Logs/AndroidStudio/.DS_Store", bytes: 512)

        // Wildcard full component match under ~/.nvm/versions/node/*/
        _ = try fixture.createFile(".nvm/versions/node/v20.11.0/bin/node", bytes: 8192)
        _ = try fixture.createFile(".npm/_cacache/index.json", bytes: 2048)

        let service = fixture.makeService()
        let groups = service.scan()

        expectEqual(groups.map(\.id), [.androidStudio, .npm])

        let android = groups.first { $0.id == .androidStudio }
        expect(android != nil)
        expectEqual(android?.items.map(\.url.lastPathComponent), ["AndroidStudio2024.1"])

        let npm = groups.first { $0.id == .npm }
        expect(npm != nil)
        let npmPaths = Set(npm?.items.map(\.url.lastPathComponent) ?? [])
        expect(npmPaths.contains("v20.11.0"))
        expect(npmPaths.contains(".npm"))
        expect(npmPaths.contains(".nvm"))
    }

    func testMoveFolderVsEmptyContents() throws {
        let gradleCache = try fixture.createDirectory(".gradle/caches")
        _ = try fixture.createFile(".gradle/caches/modules-2/a.jar", bytes: 4096)
        _ = try fixture.createFile(".gradle/caches/daemon.log", bytes: 1024)

        let swiftPM = try fixture.createDirectory(".swiftpm")
        _ = try fixture.createFile(".swiftpm/configuration/mirrors.json", bytes: 2048)

        let service = fixture.makeService()
        let groups = service.scan()

        guard let gradleItem = groups.first(where: { $0.id == .gradle })?.items.first(where: { $0.url == gradleCache }),
              let swiftItem = groups.first(where: { $0.id == .swift })?.items.first(where: { $0.url == swiftPM }) else {
            expect(false)
            return
        }

        // Empty Contents should trash children while preserving `.gradle/caches`
        let emptyReport = service.remove(
            DevEnvironmentRemovalPlan(items: [gradleItem], mode: .emptyContentsToTrash)
        )
        expectEqual(emptyReport.failedCount, 0)
        expect(emptyReport.movedCount == 2)
        expect(FileManager.default.fileExists(atPath: gradleCache.path))
        let remaining = try FileManager.default.contentsOfDirectory(atPath: gradleCache.path)
        expect(remaining.isEmpty)

        // Move to Trash should remove `.swiftpm` itself
        let moveReport = service.remove(
            DevEnvironmentRemovalPlan(items: [swiftItem], mode: .moveFolderToTrash)
        )
        expectEqual(moveReport.failedCount, 0)
        expectEqual(moveReport.movedCount, 1)
        expect(!FileManager.default.fileExists(atPath: swiftPM.path))
    }

    func testTOCTOUSymlinkAndEligibilityChecks() throws {
        let mavenDir = try fixture.createDirectory(".m2")
        _ = try fixture.createFile(".m2/settings.xml", bytes: 1024)

        let outsideDir = try fixture.createDirectory("Documents/PrivateRepo")
        _ = try fixture.createFile("Documents/PrivateRepo/secret.txt", bytes: 1024)

        // Symlink disguised as ~/.swiftpm
        let symlinkSwift = fixture.home.appendingPathComponent(".swiftpm")
        try FileManager.default.createSymbolicLink(at: symlinkSwift, withDestinationURL: outsideDir)

        let service = fixture.makeService()
        expect(!service.isEligible(outsideDir, for: .maven))
        expect(!service.isEligible(symlinkSwift, for: .swift))
        expect(service.isEligible(mavenDir, for: .maven))

        // Scan must ignore symlinked ~/.swiftpm
        let groups = service.scan()
        expect(!groups.contains(where: { $0.id == .swift }))

        // TOCTOU: replace ~/.m2 with a new directory (different inode) after scan
        guard let mavenItem = groups.first(where: { $0.id == .maven })?.items.first else {
            expect(false)
            return
        }
        try FileManager.default.removeItem(at: mavenDir)
        _ = try fixture.createFile(".m2/new.xml", bytes: 1024)

        let report = service.remove(DevEnvironmentRemovalPlan(items: [mavenItem], mode: .moveFolderToTrash))
        expectEqual(report.movedCount, 0)
        expectEqual(report.failedCount, 1)
        expect(FileManager.default.fileExists(atPath: mavenDir.path))
    }

    func testOrphanedWorkspacesDetectionAndRemoval() throws {
        let existingProject = try fixture.createDirectory("Projects/ActiveApp")
        let missingSpacePath = fixture.home.appendingPathComponent("Projects/Old Project").path

        // 1. Orphaned local project with percent-encoded space
        let orphanHash = "aaaa1111"
        _ = try fixture.createFile("Library/Application Support/Code/User/workspaceStorage/\(orphanHash)/state.vscdb", bytes: 4096)
        let encodedMissing = missingSpacePath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? missingSpacePath
        let orphanJSON = "{\"folder\":\"file://\(encodedMissing)\"}"
        try orphanJSON.write(
            to: fixture.home.appendingPathComponent("Library/Application Support/Code/User/workspaceStorage/\(orphanHash)/workspace.json"),
            atomically: true,
            encoding: .utf8
        )

        // 2. Existing local project (should NOT be flagged)
        let activeHash = "bbbb2222"
        _ = try fixture.createDirectory("Library/Application Support/Code/User/workspaceStorage/\(activeHash)")
        let activeJSON = "{\"folder\":\"file://\(existingProject.path)\"}"
        try activeJSON.write(
            to: fixture.home.appendingPathComponent("Library/Application Support/Code/User/workspaceStorage/\(activeHash)/workspace.json"),
            atomically: true,
            encoding: .utf8
        )

        // 3. Remote workspace (vscode-remote:// must NEVER be flagged as orphaned)
        let remoteHash = "cccc3333"
        _ = try fixture.createDirectory("Library/Application Support/Code/User/workspaceStorage/\(remoteHash)")
        let remoteJSON = "{\"folder\":\"vscode-remote://ssh-remote+devbox/home/user/repo\"}"
        try remoteJSON.write(
            to: fixture.home.appendingPathComponent("Library/Application Support/Code/User/workspaceStorage/\(remoteHash)/workspace.json"),
            atomically: true,
            encoding: .utf8
        )

        let service = fixture.makeService()
        let orphaned = service.scanOrphanedWorkspaces(for: .vsCode)
        expectEqual(orphaned.map(\.storageName), [orphanHash])
        expectEqual(orphaned.first?.missingProjectPath, missingSpacePath)

        let removeReport = service.removeOrphanedWorkspaces(
            OrphanedWorkspaceRemovalPlan(ideTitle: "VS Code", workspaces: orphaned)
        )
        expectEqual(removeReport.movedCount, 1)
        expectEqual(removeReport.failedCount, 0)
        expect(!FileManager.default.fileExists(atPath: fixture.home.appendingPathComponent("Library/Application Support/Code/User/workspaceStorage/\(orphanHash)").path))
        expect(FileManager.default.fileExists(atPath: fixture.home.appendingPathComponent("Library/Application Support/Code/User/workspaceStorage/\(activeHash)").path))
        expect(FileManager.default.fileExists(atPath: fixture.home.appendingPathComponent("Library/Application Support/Code/User/workspaceStorage/\(remoteHash)").path))
    }

    func testPipPackageParsingValidationAndUninstall() throws {
        // Strict package name validation
        expect(DevEnvironmentsService.isValidPipPackageName("numpy"))
        expect(DevEnvironmentsService.isValidPipPackageName("scikit-learn"))
        expect(DevEnvironmentsService.isValidPipPackageName("ruamel.yaml"))
        expect(!DevEnvironmentsService.isValidPipPackageName(""))
        expect(!DevEnvironmentsService.isValidPipPackageName("--extra-index-url"))
        expect(!DevEnvironmentsService.isValidPipPackageName("pkg;rm -rf /"))
        expect(!DevEnvironmentsService.isValidPipPackageName("pkg name"))

        let sitePackages = try fixture.createDirectory("venv/lib/python3.12/site-packages")
        _ = try fixture.createFile("venv/lib/python3.12/site-packages/scikit_learn/__init__.py", bytes: 4096)
        _ = try fixture.createFile("venv/lib/python3.12/site-packages/scikit_learn-1.5.0.dist-info/METADATA", bytes: 2048)

        let recordedCommands = LockedBox<[(String, [String])]>([])
        let service = DevEnvironmentsService(
            homeDirectory: fixture.home,
            includeSystemAbsolutePaths: false,
            isExecutable: { $0 == "/mock/bin/python3" },
            runProcess: { executable, args in
                recordedCommands.append((executable, args))
                if args == ["-m", "pip", "list", "--format=json"] {
                    return PipCommandResult(
                        exitCode: 0,
                        stdout: "[{\"name\":\"scikit-learn\",\"version\":\"1.5.0\"},{\"name\":\"attrs\",\"version\":\"24.2.0\"}]",
                        stderr: ""
                    )
                }
                if args == ["-m", "pip", "show", "scikit-learn"] {
                    return PipCommandResult(
                        exitCode: 0,
                        stdout: "Name: scikit-learn\nVersion: 1.5.0\nLocation: \(sitePackages.path)\n",
                        stderr: ""
                    )
                }
                if args == ["-m", "pip", "uninstall", "-y", "scikit-learn"] {
                    return PipCommandResult(exitCode: 0, stdout: "Successfully uninstalled scikit-learn", stderr: "")
                }
                return PipCommandResult(exitCode: 1, stdout: "", stderr: "unexpected command")
            }
        )

        let listed = try service.listPipPackages(pythonPath: "/mock/bin/python3").get()
        expectEqual(listed.map(\.name), ["attrs", "scikit-learn"])

        let size = service.measurePipPackageSize(pythonPath: "/mock/bin/python3", packageName: "scikit-learn")
        expect(size >= 6144)

        let uninstallResult = service.uninstallPipPackages(
            PipUninstallPlan(pythonPath: "/mock/bin/python3", packages: [listed[1]])
        )
        expect(uninstallResult.succeeded)

        // Invalid package name must be rejected before invoking process
        let invalidResult = service.uninstallPipPackages(
            PipUninstallPlan(
                pythonPath: "/mock/bin/python3",
                packages: [PipPackageInfo(name: "--break-system-packages", version: "1.0")]
            )
        )
        expect(!invalidResult.succeeded)
        expect(!recordedCommands.snapshot().contains { $0.1.contains("--break-system-packages") })
    }
}

private final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ initialValue: Value) {
        self.value = initialValue
    }

    func append<Element>(_ element: Element) where Value == [Element] {
        lock.lock()
        value.append(element)
        lock.unlock()
    }

    func snapshot() -> Value {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

private struct DevEnvFixture {
    let root: URL
    let home: URL
    let trash: URL

    init() throws {
        let temporaryPath = FileManager.default.temporaryDirectory.path
        guard let resolvedPath = realpath(temporaryPath, nil) else {
            throw CocoaError(.fileNoSuchFile)
        }
        defer { free(resolvedPath) }
        root = URL(fileURLWithFileSystemRepresentation: resolvedPath, isDirectory: true, relativeTo: nil)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        home = root.appendingPathComponent("Home", isDirectory: true)
        trash = root.appendingPathComponent("Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
    }

    func makeService() -> DevEnvironmentsService {
        DevEnvironmentsService(
            homeDirectory: home,
            includeSystemAbsolutePaths: false,
            unlockItem: { _ in },
            moveToTrash: { [trash] url in
                try FileManager.default.moveItem(at: url, to: trash.appendingPathComponent(UUID().uuidString))
            }
        )
    }

    @discardableResult
    func createDirectory(_ relativePath: String) throws -> URL {
        let url = home.appendingPathComponent(relativePath, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    func createFile(_ relativePath: String, bytes: Int) throws -> URL {
        let url = home.appendingPathComponent(relativePath, isDirectory: false)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: bytes).write(to: url)
        return url
    }
}

private func expect(_ condition: Bool, line: UInt = #line) {
    precondition(condition, "DevEnvironmentsTests assertion failed at line \(line)")
}

private func expectEqual<Value: Equatable>(_ actual: Value, _ expected: Value, line: UInt = #line) {
    precondition(actual == expected, "DevEnvironmentsTests line \(line): expected \(expected), got \(actual)")
}
