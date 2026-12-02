import Darwin
import Foundation

struct OrphanedFilesTests {
    private let fixture: OrphanFixture

    static func runAll() throws {
        let tests: [(String, (Self) throws -> Void)] = [
            ("Orphaned Files normalizes names, detects UUIDs, extracts bundle IDs, and enforces skip rules", { $0.testPearFormatUUIDAndSkipRules() }),
            ("Orphaned Files enforces direct-child, protected, excluded-root, and symlink rules", { try $0.testEligibilityDirectChildAndSymlinkProtection() }),
            ("Orphaned Files fails closed when no installed apps or unreadable app folders are found", { try $0.testScanFailsClosedWhenAppsUnavailable() }),
            ("Orphaned Files protects short app names, LaunchServices, CLI tools, nested bundles, and system services", { try $0.testShortNamesLaunchServicesCLINestedAndSystemExclusions() }),
            ("Orphaned Files discovers leftovers with Pearcleaner rules, confidence levels, and sorting", { try $0.testDiscoveryPearcleanerEdgeCasesAndSorting() }),
            ("Orphaned Files filters by name, location, and path", { try $0.testFilteringByNameLocationAndPath() }),
            ("Orphaned Files moves selected items to Trash with TOCTOU, re-verification, and no auto-unlock", { try $0.testRemoveMovesToTrashWithTOCTOUAndSafetyChecks() })
        ]

        for (name, test) in tests {
            let fixture = try OrphanFixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            try test(Self(fixture: fixture))
            print("PASS \(name)")
        }
    }

    func testPearFormatUUIDAndSkipRules() {
        expectEqual(OrphanedFilesService.pearFormat("Google Chrome.app"), "googlechromeapp")
        expectEqual(OrphanedFilesService.pearFormat("com.apple.Icon-Composer_1"), "comappleiconcomposer1")
        expectEqual(OrphanedFilesService.pearFormat("  ---  "), "")

        expect(OrphanedFilesService.isUUIDFormatted("0123456789abcdef0123456789abcdef"))
        expect(!OrphanedFilesService.isUUIDFormatted("0123456789abcdef0123456789abcde"))
        expect(!OrphanedFilesService.isUUIDFormatted("0123456789abcdef0123456789abcdeg"))
        expect(!OrphanedFilesService.isUUIDFormatted("01234567-89ab-cdef-0123-456789abcdef"))

        expect(OrphanedFilesService.isSkipped(URL(fileURLWithPath: "/tmp/com.apple.Safari")))
        expect(OrphanedFilesService.isSkipped(URL(fileURLWithPath: "/tmp/Google")))
        expect(OrphanedFilesService.isSkipped(URL(fileURLWithPath: "/tmp/MacZestKit")))
        expect(OrphanedFilesService.isSkipped(URL(fileURLWithPath: "/tmp/com.1password.1password")))
        expect(OrphanedFilesService.isSkipped(URL(fileURLWithPath: "/tmp/org.cups.PrintingPrefs.plist")))
        expect(!OrphanedFilesService.isSkipped(URL(fileURLWithPath: "/tmp/com.oldvendor.removedapp")))

        expectEqual(OrphanedFilesService.extractedBundleIdentifier(from: "com.oldvendor.removedapp"), "com.oldvendor.removedapp")
        expectEqual(OrphanedFilesService.extractedBundleIdentifier(from: "org.gpgtools.updater.plist"), "org.gpgtools.updater")
        expectEqual(
            OrphanedFilesService.extractedBundleIdentifier(from: "com.axosoft.gitkraken.ShipIt.9E39F573-6A09-59E8-BFF2-F32B0F2D5870.plist"),
            "com.axosoft.gitkraken.ShipIt"
        )
        expectEqual(OrphanedFilesService.extractedBundleIdentifier(from: "net.battle.plist"), "net.battle")
        expectEqual(OrphanedFilesService.extractedBundleIdentifier(from: "MysteryFolder"), nil)
        expectEqual(OrphanedFilesService.extractedBundleIdentifier(from: "default.store"), nil)
        expectEqual(OrphanedFilesService.extractedBundleIdentifier(from: "Creative Cloud Content Manager.node"), nil)
    }

    private func makeService(
        applicationFolders: [URL]? = nil,
        cliBinaryFolders: [URL] = [],
        homebrewPackageFolders: [URL] = [],
        systemServiceFolders: [URL] = [],
        isBundleRegistered: @escaping @Sendable (String) -> Bool = { _ in false },
        minimumInstalledAppCount: Int = 1,
        moveToTrash: @escaping @Sendable (URL) throws -> Void = { url in
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        }
    ) -> OrphanedFilesService {
        OrphanedFilesService(
            homeDirectory: fixture.home,
            applicationFolders: applicationFolders ?? [fixture.apps],
            cliBinaryFolders: cliBinaryFolders,
            homebrewPackageFolders: homebrewPackageFolders,
            systemServiceFolders: systemServiceFolders,
            isBundleRegistered: isBundleRegistered,
            minimumInstalledAppCount: minimumInstalledAppCount,
            moveToTrash: moveToTrash
        )
    }

    func testEligibilityDirectChildAndSymlinkProtection() throws {
        let service = makeService()

        for root in OrphanedFilesService.roots {
            expect(!service.isEligible(fixture.home.appendingPathComponent(root.relativePath)))
        }

        let blockedPaths = [
            "Library/Caches/com.google.Chrome",
            ".Trash/old.dmg",
            "Documents/thesis.docx",
            "Library/Mail/V10",
            "Library/Keychains/login.keychain-db",
            "Library/Application Support/../Caches/com.old.app",
            "Library/Application Support/com.oldvendor.app/nested.dat",
            "Library/Preferences/com.oldvendor.app/sub.plist",
            "Library/LaunchAgents/com.old.agent.plist",
            "Library/PreferencePanes/Old.prefPane",
            "Library/Internet Plug-Ins/Old.plugin",
            "Library/Application Support/Google",
            "Library/Application Support/MacZestKit",
            "Library/Containers/com.apple.Safari",
            "Library/Preferences/com.apple.mail.plist"
        ]
        for relativePath in blockedPaths {
            expect(!service.isEligible(fixture.home.appendingPathComponent(relativePath)))
        }

        _ = try fixture.createDirectory("Library/Application Support")
        let symlink = fixture.home.appendingPathComponent("Library/Application Support/SymlinkOrphan")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: fixture.root)
        expect(!service.isEligible(symlink))

        expect(service.isEligible(fixture.home.appendingPathComponent("Library/Application Support/com.oldvendor.app")))
        expect(service.isEligible(fixture.home.appendingPathComponent("Library/Preferences/com.oldvendor.app.plist")))
        expect(service.isEligible(fixture.home.appendingPathComponent("Library/Application Support/Caches/com.oldvendor.assets")))
    }

    func testScanFailsClosedWhenAppsUnavailable() throws {
        _ = try fixture.createFile("Library/Application Support/com.oldvendor.removedapp/leftover.dat", bytes: 4_096)

        // Zero installed apps -> must fail instead of flagging everything as orphaned.
        let emptyResult = makeService(applicationFolders: []).scan(runningIdentifiers: [])
        guard case .failed(let emptyMessage) = emptyResult else {
            expect(false)
            return
        }
        expect(emptyMessage.contains("No installed applications"))

        // Existing but unreadable applications folder -> must fail.
        let unreadableApps = fixture.root.appendingPathComponent("UnreadableApps", isDirectory: true)
        try FileManager.default.createDirectory(at: unreadableApps, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: unreadableApps.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: unreadableApps.path) }

        let unreadableResult = makeService(applicationFolders: [unreadableApps]).scan(runningIdentifiers: [])
        guard case .failed(let unreadableMessage) = unreadableResult else {
            expect(false)
            return
        }
        expect(unreadableMessage.contains("Could not read"))
    }

    func testShortNamesLaunchServicesCLINestedAndSystemExclusions() throws {
        try fixture.createApp(
            bundleName: "Hex",
            bundleID: "anomaly.hex",
            displayName: "Hex",
            executableName: "Hex"
        )
        try fixture.createApp(
            bundleName: "Visual Studio Code",
            bundleID: "com.microsoft.VSCode",
            displayName: "Code",
            executableName: "Electron",
            nestedBundles: [
                ("Library/LoginItems/Helper.app", "com.example.loginhelper", "Login Helper"),
                ("XPCServices/Worker.xpc", "com.example.xpcworker", nil)
            ]
        )

        let cliDir = fixture.root.appendingPathComponent("cli-bin", isDirectory: true)
        let brewDir = fixture.root.appendingPathComponent("Caskroom", isDirectory: true)
        let sysDir = fixture.root.appendingPathComponent("SystemDaemons", isDirectory: true)
        try FileManager.default.createDirectory(at: cliDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: brewDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sysDir, withIntermediateDirectories: true)
        try Data().write(to: cliDir.appendingPathComponent("go"))
        try FileManager.default.createDirectory(at: brewDir.appendingPathComponent("zoxide", isDirectory: true), withIntermediateDirectories: true)
        try Data().write(to: sysDir.appendingPathComponent("com.apple.localizationswitcherd.plist"))

        // Short app names, nested bundles, LaunchServices-registered, CLI, Homebrew, and system services -> excluded.
        _ = try fixture.createFile("Library/Application Support/hex/model.bin", bytes: 4_096)
        _ = try fixture.createFile("Library/Application Support/Code/settings.json", bytes: 4_096)
        _ = try fixture.createFile("Library/Containers/com.example.loginhelper/data.bin", bytes: 4_096)
        _ = try fixture.createFile("Library/Preferences/com.example.xpcworker.plist", bytes: 4_096)
        _ = try fixture.createFile("Library/HTTP Storages/org.gpgtools.updater/cache.db", bytes: 4_096)
        _ = try fixture.createFile("Library/Preferences/org.gpgtools.updater.plist", bytes: 4_096)
        _ = try fixture.createFile("Library/Application Support/go/env", bytes: 4_096)
        _ = try fixture.createFile("Library/Application Support/zoxide/db.zo", bytes: 4_096)
        _ = try fixture.createFile("Library/Preferences/localizationswitcherd.plist", bytes: 4_096)
        _ = try fixture.createFile("Library/Preferences/org.cups.PrintingPrefs.plist", bytes: 4_096)

        // Real reverse-DNS orphan (.likely) and ambiguous non-reverse-DNS folder (.needsReview).
        _ = try fixture.createFile("Library/Application Support/com.oldvendor.removedapp/leftover.dat", bytes: 8_192)
        _ = try fixture.createFile("Library/Application Support/MysteryFolder/mystery.dat", bytes: 16_384)

        let service = makeService(
            cliBinaryFolders: [cliDir],
            homebrewPackageFolders: [brewDir],
            systemServiceFolders: [sysDir],
            isBundleRegistered: { $0 == "org.gpgtools.updater" }
        )

        guard case .completed(let items) = service.scan(runningIdentifiers: []) else {
            expect(false)
            return
        }

        expectEqual(items.map(\.name), ["com.oldvendor.removedapp", "MysteryFolder"])
        expectEqual(items.map(\.confidence), [.likely, .needsReview])
    }

    func testDiscoveryPearcleanerEdgeCasesAndSorting() throws {
        try fixture.createApp(
            bundleName: "InstalledApp",
            bundleID: "com.example.installedapp",
            displayName: "Fancy Studio",
            pluginBundleIDs: ["com.example.installedapp.QuickLook"]
        )
        try fixture.createApp(
            bundleName: "Test",
            bundleID: "com.short.tool",
            displayName: "Test",
            pluginBundleIDs: []
        )

        // Installed app data & running external app -> excluded.
        _ = try fixture.createFile("Library/Application Support/com.example.installedapp/data.bin", bytes: 4_096)
        _ = try fixture.createFile("Library/Application Support/Fancy Studio/workspace.bin", bytes: 4_096)
        _ = try fixture.createFile("Library/Containers/com.example.installedapp.QuickLook/ql.bin", bytes: 4_096)
        _ = try fixture.createFile("Library/Application Support/com.running.externalapp/run.bin", bytes: 4_096)

        // UUID container belonging to installed app via metadata plist -> excluded.
        let uuidContainer = try fixture.createDirectory("Library/Containers/12345678-1234-1234-1234-1234567890AB")
        let meta = try PropertyListSerialization.data(
            fromPropertyList: ["MCMMetadataIdentifier": "com.example.installedapp"],
            format: .xml,
            options: 0
        )
        try meta.write(to: uuidContainer.appendingPathComponent(".com.apple.containermanagerd.metadata.plist"))
        _ = try fixture.createFile("Library/Containers/12345678-1234-1234-1234-1234567890AB/cache.bin", bytes: 4_096)

        // Raw 32-hex UUID, skip terms, .DS_Store, zero-byte, and symlink -> excluded.
        _ = try fixture.createFile("Library/Application Support/0123456789abcdef0123456789abcdef/blob.dat", bytes: 4_096)
        _ = try fixture.createFile("Library/Containers/com.apple.Safari/prefs.plist", bytes: 4_096)
        _ = try fixture.createFile("Library/Application Support/Google/chrome.dat", bytes: 4_096)
        _ = try fixture.createFile("Library/Application Support/.DS_Store", bytes: 1_024)
        _ = try fixture.createFile("Library/Preferences/zero.plist", bytes: 0)
        try FileManager.default.createSymbolicLink(
            at: fixture.home.appendingPathComponent("Library/Preferences/com.oldvendor.link.plist"),
            withDestinationURL: fixture.root
        )

        // Real orphans (including nested orphan roots and orphan containing short-name "test").
        _ = try fixture.createFile("Library/Application Support/com.oldvendor.removedapp/leftover.dat", bytes: 12_288)
        _ = try fixture.createFile("Library/Application Support/Caches/com.oldvendor.assets/entry.bin", bytes: 8_192)
        _ = try fixture.createFile("Library/Preferences/com.oldvendor.removedapp.plist", bytes: 4_096)
        _ = try fixture.createFile("Library/Preferences/ByHost/com.oldvendor.host.plist", bytes: 4_096)
        _ = try fixture.createFile("Library/Application Support/com.unrelated.testrunner/runner.dat", bytes: 4_096)

        let service = makeService()
        guard case .completed(let items) = service.scan(runningIdentifiers: ["com.running.externalapp"]) else {
            expect(false)
            return
        }

        expectEqual(
            items.map(\.name),
            [
                "com.oldvendor.removedapp",
                "com.oldvendor.assets",
                "com.oldvendor.host.plist",
                "com.oldvendor.removedapp.plist",
                "com.unrelated.testrunner"
            ]
        )
        expect(items.allSatisfy { !$0.isSelected && $0.confidence == .likely })
        expectEqual(items.first?.location, "Application Support")
        expectEqual(items.first { $0.name == "com.oldvendor.assets" }?.location, "Application Support Caches")
    }

    func testFilteringByNameLocationAndPath() throws {
        try fixture.createApp(bundleName: "DummyApp", bundleID: "com.example.dummy", displayName: "Dummy")
        let supportURL = try fixture.createFile("Library/Application Support/com.oldvendor.alpha/data.bin", bytes: 4_096)
            .deletingLastPathComponent()
        let prefsURL = try fixture.createFile("Library/Preferences/com.legacy.beta.plist", bytes: 4_096)
        let service = makeService()
        guard case .completed(let items) = service.scan(runningIdentifiers: []) else {
            expect(false)
            return
        }

        expectEqual(items.map(\.url), [supportURL, prefsURL].sorted { $0.lastPathComponent < $1.lastPathComponent })
        expectEqual(filterOrphanedFiles(items, matching: "  \n ").count, 2)
        expectEqual(filterOrphanedFiles(items, matching: "ALPHA").map(\.name), ["com.oldvendor.alpha"])
        expectEqual(filterOrphanedFiles(items, matching: "Preferences").map(\.name), ["com.legacy.beta.plist"])
        expectEqual(filterOrphanedFiles(items, matching: "Application Support").map(\.name), ["com.oldvendor.alpha"])
        expect(filterOrphanedFiles(items, matching: "missing").isEmpty)
    }

    func testRemoveMovesToTrashWithTOCTOUAndSafetyChecks() throws {
        try fixture.createApp(bundleName: "KeepMe", bundleID: "com.example.keepme", displayName: "KeepMe")
        let keepSupport = try fixture.createFile("Library/Application Support/com.example.keepme/keep.dat", bytes: 4_096)
        let orphanFolder = try fixture.createFile("Library/Application Support/com.oldvendor.deletedapp/orphan.dat", bytes: 8_192)
            .deletingLastPathComponent()
        let lockedPrefs = try fixture.createFile("Library/Preferences/com.oldvendor.locked.plist", bytes: 4_096)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: lockedPrefs.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: lockedPrefs.path) }

        let deniedPrefs = try fixture.createFile("Library/Preferences/com.oldvendor.denied.plist", bytes: 4_096)
        let replacedPrefs = try fixture.createFile("Library/Preferences/com.oldvendor.replaced.plist", bytes: 4_096)
        let reinstalledAppData = try fixture.createFile("Library/Application Support/com.oldvendor.reinstalled/data.bin", bytes: 4_096)
            .deletingLastPathComponent()
        let newlyRunningPrefs = try fixture.createFile("Library/Preferences/com.oldvendor.nowrunning.plist", bytes: 4_096)

        let scanner = makeService()
        guard case .completed(let scanned) = scanner.scan(runningIdentifiers: []) else {
            expect(false)
            return
        }
        expectEqual(
            Set(scanned.map(\.name)),
            [
                "com.oldvendor.deletedapp",
                "com.oldvendor.locked.plist",
                "com.oldvendor.denied.plist",
                "com.oldvendor.replaced.plist",
                "com.oldvendor.reinstalled",
                "com.oldvendor.nowrunning.plist"
            ]
        )

        // Install an app after scan and replace another file to trigger post-scan & TOCTOU guards.
        try fixture.createApp(bundleName: "Reinstalled", bundleID: "com.oldvendor.reinstalled", displayName: "Reinstalled")
        try FileManager.default.removeItem(at: replacedPrefs)
        try Data(repeating: 9, count: 4_096).write(to: replacedPrefs)

        let trashDir = fixture.root.appendingPathComponent("Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: trashDir, withIntermediateDirectories: true)

        let moveAttempts = OrphanRecordedNames()
        let remover = makeService(
            moveToTrash: { url in
                moveAttempts.record(url.lastPathComponent)
                if url == deniedPrefs {
                    throw CocoaError(.fileWriteNoPermission)
                }
                if url == lockedPrefs {
                    throw CocoaError(.fileWriteNoPermission)
                }
                try FileManager.default.moveItem(at: url, to: trashDir.appendingPathComponent(UUID().uuidString))
            }
        )

        let plan = OrphanedRemovalPlan(items: scanned)
        let report = remover.remove(plan, runningIdentifiers: ["com.oldvendor.nowrunning"])

        // Only orphanFolder moves; locked, denied, replaced, reinstalled, and now-running fail safely.
        expectEqual(report.movedCount, 1)
        expectEqual(report.failedCount, 5)
        expectEqual(report.failures.count, 5)
        expectEqual(report.hasPermissionError, true)
        expect(report.failures.contains { $0.contains("com.oldvendor.locked.plist") && $0.contains("locked") })
        expect(report.failures.contains { $0.contains("com.oldvendor.denied.plist") })
        expect(report.failures.contains { $0.contains("com.oldvendor.replaced.plist") })
        expect(report.failures.contains { $0.contains("com.oldvendor.reinstalled") })
        expect(report.failures.contains { $0.contains("com.oldvendor.nowrunning.plist") })
        expect(report.freedBytes > 0)
        expect(!FileManager.default.fileExists(atPath: orphanFolder.path))
        expect(FileManager.default.fileExists(atPath: lockedPrefs.path))
        expect(FileManager.default.fileExists(atPath: deniedPrefs.path))
        expect(FileManager.default.fileExists(atPath: replacedPrefs.path))
        expect(FileManager.default.fileExists(atPath: reinstalledAppData.path))
        expect(FileManager.default.fileExists(atPath: newlyRunningPrefs.path))
        expect(FileManager.default.fileExists(atPath: keepSupport.path))
        // Replaced, reinstalled, and now-running items must never even reach moveToTrash.
        expectEqual(Set(moveAttempts.names), ["com.oldvendor.deletedapp", "com.oldvendor.locked.plist", "com.oldvendor.denied.plist"])
    }
}

private final class OrphanRecordedNames: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []

    var names: [String] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func record(_ name: String) {
        lock.lock()
        recorded.append(name)
        lock.unlock()
    }
}

private struct OrphanFixture {
    let root: URL
    let home: URL
    let apps: URL

    init() throws {
        let temporaryPath = FileManager.default.temporaryDirectory.path
        guard let resolvedPath = realpath(temporaryPath, nil) else {
            throw CocoaError(.fileNoSuchFile)
        }
        defer { free(resolvedPath) }
        root = URL(fileURLWithFileSystemRepresentation: resolvedPath, isDirectory: true, relativeTo: nil)
            .appendingPathComponent("MacZestKitOrphanTests-\(UUID().uuidString)", isDirectory: true)
        home = root.appendingPathComponent("Home", isDirectory: true)
        apps = root.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
    }

    @discardableResult
    func createDirectory(_ relativePath: String) throws -> URL {
        let url = home.appendingPathComponent(relativePath, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    func createFile(_ relativePath: String, bytes: Int) throws -> URL {
        let url = home.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 7, count: bytes).write(to: url)
        return url
    }

    func createApp(
        bundleName: String,
        bundleID: String,
        displayName: String,
        executableName: String? = nil,
        pluginBundleIDs: [String] = [],
        nestedBundles: [(relativePath: String, bundleID: String, name: String?)] = []
    ) throws {
        let appURL = apps.appendingPathComponent("\(bundleName).app", isDirectory: true)
        let contents = appURL.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        var plist: [String: Any] = [
            "CFBundleIdentifier": bundleID,
            "CFBundleName": bundleName,
            "CFBundleDisplayName": displayName,
            "CFBundlePackageType": "APPL"
        ]
        if let executableName {
            plist["CFBundleExecutable"] = executableName
        }
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))

        for pluginID in pluginBundleIDs {
            let pluginContents = contents.appendingPathComponent("PlugIns/\(pluginID).appex/Contents", isDirectory: true)
            try FileManager.default.createDirectory(at: pluginContents, withIntermediateDirectories: true)
            let pluginPlist: [String: Any] = ["CFBundleIdentifier": pluginID]
            let pluginData = try PropertyListSerialization.data(fromPropertyList: pluginPlist, format: .xml, options: 0)
            try pluginData.write(to: pluginContents.appendingPathComponent("Info.plist"))
        }

        for nested in nestedBundles {
            let nestedContents = contents.appendingPathComponent("\(nested.relativePath)/Contents", isDirectory: true)
            try FileManager.default.createDirectory(at: nestedContents, withIntermediateDirectories: true)
            var nestedPlist: [String: Any] = ["CFBundleIdentifier": nested.bundleID]
            if let name = nested.name {
                nestedPlist["CFBundleName"] = name
            }
            let nestedData = try PropertyListSerialization.data(fromPropertyList: nestedPlist, format: .xml, options: 0)
            try nestedData.write(to: nestedContents.appendingPathComponent("Info.plist"))
        }
    }
}

private func expect(_ condition: Bool, line: UInt = #line) {
    precondition(condition, "OrphanedFilesTests assertion failed at line \(line)")
}

private func expectEqual<Value: Equatable>(_ actual: Value, _ expected: Value, line: UInt = #line) {
    precondition(actual == expected, "OrphanedFilesTests line \(line): expected \(expected), got \(actual)")
}
