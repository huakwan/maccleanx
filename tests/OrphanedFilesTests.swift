import Darwin
import Foundation

struct OrphanedFilesTests {
    private let fixture: OrphanFixture

    static func runAll() throws {
        let tests: [(String, (Self) throws -> Void)] = [
            ("Orphaned Files normalizes names, detects UUIDs, and enforces skip rules", { $0.testPearFormatUUIDAndSkipRules() }),
            ("Orphaned Files enforces direct-child, protected, and symlink rules", { try $0.testEligibilityDirectChildAndSymlinkProtection() }),
            ("Orphaned Files discovers leftovers with Pearcleaner rules and sorts by size", { try $0.testDiscoveryPearcleanerEdgeCasesAndSorting() }),
            ("Orphaned Files filters by name, location, and path", { try $0.testFilteringByNameLocationAndPath() }),
            ("Orphaned Files moves selected items to Trash with TOCTOU checks", { try $0.testRemoveMovesToTrashWithTOCTOUProtection() })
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
        expect(!OrphanedFilesService.isSkipped(URL(fileURLWithPath: "/tmp/com.oldvendor.removedapp")))
    }

    func testEligibilityDirectChildAndSymlinkProtection() throws {
        let service = OrphanedFilesService(homeDirectory: fixture.home, applicationFolders: [fixture.apps])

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

        let service = OrphanedFilesService(homeDirectory: fixture.home, applicationFolders: [fixture.apps])
        let items = service.scan(runningIdentifiers: ["com.running.externalapp"])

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
        expect(items.allSatisfy { !$0.isSelected })
        expectEqual(items.first?.location, "Application Support")
        expectEqual(items.first { $0.name == "com.oldvendor.assets" }?.location, "Application Support Caches")
    }

    func testFilteringByNameLocationAndPath() throws {
        let supportURL = try fixture.createFile("Library/Application Support/com.oldvendor.alpha/data.bin", bytes: 4_096)
            .deletingLastPathComponent()
        let prefsURL = try fixture.createFile("Library/Preferences/com.legacy.beta.plist", bytes: 4_096)
        let service = OrphanedFilesService(homeDirectory: fixture.home, applicationFolders: [fixture.apps])
        let items = service.scan(runningIdentifiers: [])

        expectEqual(items.map(\.url), [supportURL, prefsURL].sorted { $0.lastPathComponent < $1.lastPathComponent })
        expectEqual(filterOrphanedFiles(items, matching: "  \n ").count, 2)
        expectEqual(filterOrphanedFiles(items, matching: "ALPHA").map(\.name), ["com.oldvendor.alpha"])
        expectEqual(filterOrphanedFiles(items, matching: "Preferences").map(\.name), ["com.legacy.beta.plist"])
        expectEqual(filterOrphanedFiles(items, matching: "Application Support").map(\.name), ["com.oldvendor.alpha"])
        expect(filterOrphanedFiles(items, matching: "missing").isEmpty)
    }

    func testRemoveMovesToTrashWithTOCTOUProtection() throws {
        try fixture.createApp(bundleName: "KeepMe", bundleID: "com.example.keepme", displayName: "KeepMe", pluginBundleIDs: [])
        let keepSupport = try fixture.createFile("Library/Application Support/com.example.keepme/keep.dat", bytes: 4_096)
        let orphanFolder = try fixture.createFile("Library/Application Support/com.oldvendor.deletedapp/orphan.dat", bytes: 8_192)
            .deletingLastPathComponent()
        let lockedOrphan = try fixture.createFile("Library/Application Support/com.oldvendor.lockedapp/locked.dat", bytes: 4_096)
            .deletingLastPathComponent()
        let deniedPrefs = try fixture.createFile("Library/Preferences/com.oldvendor.denied.plist", bytes: 4_096)
        let replacedPrefs = try fixture.createFile("Library/Preferences/com.oldvendor.replaced.plist", bytes: 4_096)

        let scanner = OrphanedFilesService(homeDirectory: fixture.home, applicationFolders: [fixture.apps])
        let scanned = scanner.scan(runningIdentifiers: [])
        expectEqual(
            Set(scanned.map(\.name)),
            ["com.oldvendor.deletedapp", "com.oldvendor.lockedapp", "com.oldvendor.denied.plist", "com.oldvendor.replaced.plist"]
        )

        // Replace file after scan to trigger TOCTOU identity mismatch.
        try FileManager.default.removeItem(at: replacedPrefs)
        try Data(repeating: 9, count: 4_096).write(to: replacedPrefs)

        let trashDir = fixture.root.appendingPathComponent("Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: trashDir, withIntermediateDirectories: true)

        let unlocked = OrphanUnlockedRecorder()
        let lockedAttempted = OrphanUnlockedRecorder()
        let remover = OrphanedFilesService(
            homeDirectory: fixture.home,
            applicationFolders: [fixture.apps],
            unlockItem: { url in unlocked.record(url.lastPathComponent) },
            moveToTrash: { url in
                if url == deniedPrefs {
                    throw CocoaError(.fileWriteNoPermission)
                }
                if url == lockedOrphan && lockedAttempted.names.isEmpty {
                    lockedAttempted.record("first-fail")
                    throw CocoaError(.fileWriteNoPermission)
                }
                try FileManager.default.moveItem(at: url, to: trashDir.appendingPathComponent(UUID().uuidString))
            }
        )

        let plan = OrphanedRemovalPlan(items: scanned)
        let report = remover.remove(plan)

        // orphanFolder + lockedOrphan = 2 moved; deniedPrefs + replacedPrefs = 2 failed.
        expectEqual(report.movedCount, 2)
        expectEqual(report.failedCount, 2)
        expectEqual(report.failures.count, 2)
        expectEqual(report.hasPermissionError, true)
        expect(report.failures.contains { $0.contains("com.oldvendor.denied.plist") })
        expect(report.failures.contains { $0.contains("com.oldvendor.replaced.plist") })
        expect(report.freedBytes > 0)
        expect(!FileManager.default.fileExists(atPath: orphanFolder.path))
        expect(!FileManager.default.fileExists(atPath: lockedOrphan.path))
        expect(FileManager.default.fileExists(atPath: deniedPrefs.path))
        expect(FileManager.default.fileExists(atPath: replacedPrefs.path))
        expect(FileManager.default.fileExists(atPath: keepSupport.path))
        // lockedOrphan succeeded on retry after unlockItem; deniedPrefs also tried unlockItem; replacedPrefs (TOCTOU) did not.
        expectEqual(Set(unlocked.names), ["com.oldvendor.lockedapp", "com.oldvendor.denied.plist"])
    }
}

private final class OrphanUnlockedRecorder: @unchecked Sendable {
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

    func createApp(bundleName: String, bundleID: String, displayName: String, pluginBundleIDs: [String]) throws {
        let appURL = apps.appendingPathComponent("\(bundleName).app", isDirectory: true)
        let contents = appURL.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleIdentifier": bundleID,
            "CFBundleName": bundleName,
            "CFBundleDisplayName": displayName,
            "CFBundlePackageType": "APPL"
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))

        for pluginID in pluginBundleIDs {
            let pluginContents = contents.appendingPathComponent("PlugIns/\(pluginID).appex/Contents", isDirectory: true)
            try FileManager.default.createDirectory(at: pluginContents, withIntermediateDirectories: true)
            let pluginPlist: [String: Any] = ["CFBundleIdentifier": pluginID]
            let pluginData = try PropertyListSerialization.data(fromPropertyList: pluginPlist, format: .xml, options: 0)
            try pluginData.write(to: pluginContents.appendingPathComponent("Info.plist"))
        }
    }
}

private func expect(_ condition: Bool, line: UInt = #line) {
    precondition(condition, "OrphanedFilesTests assertion failed at line \(line)")
}

private func expectEqual<Value: Equatable>(_ actual: Value, _ expected: Value, line: UInt = #line) {
    precondition(actual == expected, "OrphanedFilesTests line \(line): expected \(expected), got \(actual)")
}
