import Darwin
import Foundation

struct SystemJunkTests {
    private let fixture: JunkFixture

    static func runAll() throws {
        let tests: [(String, (Self) throws -> Void)] = [
            ("System Junk categories follow expected order, metadata, and defaults", { $0.testCategoryOrderMetadataAndDefaults() }),
            ("System Junk computes selection state, search filtering, and clean plan metrics", { try $0.testCategorySelectionStateFilteringAndPlanMetrics() }),
            ("System Junk checks protected names and running app caches", { $0.testProtectedAndRunningAppMatching() }),
            ("System Junk enforces allowlist, symlinks, and protected names", { try $0.testSafetyAllowlistSymlinksAndProtectedItems() }),
            ("System Junk scans all 7 categories, excludes invalid entries, and sorts by size", { try $0.testScansAllSevenCategoriesAndSortsDescending() }),
            ("System Junk cleans safely with TOCTOU checks, Trash unlock retry, and error counts", { try $0.testCleanTOCTOUUnlockRetryAndFailureReporting() })
        ]

        for (name, test) in tests {
            let fixture = try JunkFixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            try test(Self(fixture: fixture))
            print("PASS \(name)")
        }
    }

    func testCategoryOrderMetadataAndDefaults() {
        expectEqual(
            JunkCategoryID.allCases,
            [
                .userCaches,
                .logs,
                .developerCaches,
                .mlModelCaches,
                .xcodeJunk,
                .mailAttachments,
                .trash
            ]
        )
        expectEqual(JunkCategoryID.logs.title, "User Log Files")

        for category in JunkCategoryID.allCases {
            expect(!category.title.isEmpty)
            expect(!category.detail.isEmpty)
            expect(!category.symbol.isEmpty)
            expect(!category.relativeRoots.isEmpty)
        }

        expectEqual(JunkCategoryID.userCaches.defaultSelected, true)
        expectEqual(JunkCategoryID.logs.defaultSelected, true)
        expectEqual(JunkCategoryID.developerCaches.defaultSelected, true)
        expectEqual(JunkCategoryID.mlModelCaches.defaultSelected, false)
        expectEqual(JunkCategoryID.xcodeJunk.defaultSelected, true)
        expectEqual(JunkCategoryID.mailAttachments.defaultSelected, false)
        expectEqual(JunkCategoryID.trash.defaultSelected, true)
    }

    func testCategorySelectionStateFilteringAndPlanMetrics() throws {
        let emptyCategory = JunkCategory(id: .userCaches, items: [])
        expectEqual(emptyCategory.totalSize, 0)
        expectEqual(emptyCategory.selectedSize, 0)
        expectEqual(emptyCategory.selectedCount, 0)
        expectEqual(emptyCategory.hasInUseItems, false)
        expectEqual(emptyCategory.selectionState, .none)
        expect(emptyCategory.filteredItems(matching: "foo").isEmpty)

        let alphaURL = try fixture.createFile("Library/Caches/com.oldvendor.alpha/data.bin", bytes: 4_096)
        let betaURL = try fixture.createFile("Library/Logs/com.legacy.beta.log", bytes: 2_048)
        let gammaURL = try fixture.createFile(".Trash/com.removed.gamma.dmg", bytes: 1_024)

        guard let alphaID = FileIdentity(alphaURL),
              let betaID = FileIdentity(betaURL),
              let gammaID = FileIdentity(gammaURL) else {
            preconditionFailure("Expected valid FileIdentity for fixture files")
        }

        let alpha = JunkItem(url: alphaURL, name: "com.oldvendor.alpha", size: 4_096, identity: alphaID, isInUse: false, isSelected: true)
        let beta = JunkItem(url: betaURL, name: "com.legacy.beta.log", size: 2_048, identity: betaID, isInUse: true, isSelected: false)
        let gamma = JunkItem(url: gammaURL, name: "com.removed.gamma.dmg", size: 1_024, identity: gammaID, isInUse: false, isSelected: true)

        let mixed = JunkCategory(id: .userCaches, items: [alpha, beta, gamma])
        expectEqual(mixed.totalSize, 7_168)
        expectEqual(mixed.selectedSize, 5_120)
        expectEqual(mixed.selectedCount, 2)
        expectEqual(mixed.hasInUseItems, true)
        expectEqual(mixed.selectionState, .mixed)

        let allSelected = JunkCategory(id: .logs, items: [alpha, gamma])
        expectEqual(allSelected.selectionState, .all)

        let noneSelected = JunkCategory(id: .mlModelCaches, items: [beta])
        expectEqual(noneSelected.selectionState, .none)

        // Filtering by name, path segment, case-insensitively, and blank/whitespace query.
        expectEqual(mixed.filteredItems(matching: "   \n ").map(\.name), ["com.oldvendor.alpha", "com.legacy.beta.log", "com.removed.gamma.dmg"])
        expectEqual(mixed.filteredItems(matching: "OLDVENDOR").map(\.name), ["com.oldvendor.alpha"])
        expectEqual(mixed.filteredItems(matching: "  Logs  ").map(\.name), ["com.legacy.beta.log"])
        expectEqual(mixed.filteredItems(matching: ".Trash").map(\.name), ["com.removed.gamma.dmg"])
        expect(mixed.filteredItems(matching: "nonexistent-app").isEmpty)

        let plan = JunkCleanPlan(items: [alpha, beta], trashItemCount: 1)
        expectEqual(plan.itemCount, 2)
        expectEqual(plan.totalSize, 6_144)
        expectEqual(plan.trashItemCount, 1)
    }

    func testProtectedAndRunningAppMatching() {
        let running: Set<String> = ["com.google.chrome", "google chrome", ""]
        expect(SystemJunkService.isUsedByRunningApp(name: "com.google.Chrome", runningIdentifiers: running))
        expect(SystemJunkService.isUsedByRunningApp(name: "com.google.Chrome.helper", runningIdentifiers: running))
        expect(!SystemJunkService.isUsedByRunningApp(name: "com.google.Chromecast", runningIdentifiers: running))
        expect(!SystemJunkService.isUsedByRunningApp(name: "Homebrew", runningIdentifiers: running))
        expect(!SystemJunkService.isUsedByRunningApp(name: "", runningIdentifiers: running))

        expect(SystemJunkService.isProtected(URL(fileURLWithPath: "/tmp/CloudKit")))
        expect(SystemJunkService.isProtected(URL(fileURLWithPath: "/tmp/com.apple.AKD")))
        expect(SystemJunkService.isProtected(URL(fileURLWithPath: "/tmp/com.1password.1password")))
        expect(SystemJunkService.isProtected(URL(fileURLWithPath: "/tmp/my-AuthService")))
        expect(!SystemJunkService.isProtected(URL(fileURLWithPath: "/tmp/com.example.NormalApp")))
    }

    func testSafetyAllowlistSymlinksAndProtectedItems() throws {
        let service = SystemJunkService(homeDirectory: fixture.home)

        for category in JunkCategoryID.allCases {
            for root in category.relativeRoots {
                expect(SystemJunkService.allowedRoots.contains(root))
                expect(!service.isDeletable(fixture.home.appendingPathComponent(root)))
            }
        }

        let blockedPaths = [
            "Library/Application Support/Google/Chrome/Default",
            "Library/Application Support/Firefox/Profiles",
            "Library/Application Support/com.oldvendor.app",
            "Library/Preferences/com.oldvendor.app.plist",
            "Library/Mail/V10",
            "Library/Keychains/login.keychain-db",
            "Library/Cookies/Cookies.binarycookies",
            "Library/Containers/com.apple.Safari",
            "Documents/thesis.docx",
            "Library/Caches/../Application Support/Google",
            "Library/Caches/CloudKit",
            "Library/Caches/com.apple.akd",
            "Library/Caches/com.1password.1password",
            "Library/Caches/com.app.AuthService"
        ]
        for relativePath in blockedPaths {
            expect(!service.isDeletable(fixture.home.appendingPathComponent(relativePath)))
        }

        // Symlinks on disk are always rejected by isDeletable.
        _ = try fixture.createDirectory("Library/Caches")
        _ = try fixture.createDirectory(".Trash")
        let cacheSymlink = fixture.home.appendingPathComponent("Library/Caches/SymlinkCache")
        let trashSymlink = fixture.home.appendingPathComponent(".Trash/SymlinkTrash")
        try FileManager.default.createSymbolicLink(at: cacheSymlink, withDestinationURL: fixture.root)
        try FileManager.default.createSymbolicLink(at: trashSymlink, withDestinationURL: fixture.root)
        expect(!service.isDeletable(cacheSymlink))
        expect(!service.isDeletable(trashSymlink))

        // Valid targets & Trash bypass of protectedWords.
        expect(service.isDeletable(fixture.home.appendingPathComponent("Library/Caches/com.google.Chrome")))
        expect(service.isDeletable(fixture.home.appendingPathComponent("Library/Caches/Homebrew")))
        expect(service.isDeletable(fixture.home.appendingPathComponent(".Trash/old.dmg")))
        expect(service.isDeletable(fixture.home.appendingPathComponent(".Trash/passwords-backup.txt")))
    }

    func testScansAllSevenCategoriesAndSortsDescending() throws {
        // 1. User Caches (running vs non-running + tie-breaking + excluded entries)
        _ = try fixture.createFile("Library/Caches/com.google.Chrome/cache.bin", bytes: 8_192)
        _ = try fixture.createFile("Library/Caches/com.google.Chrome.helper/helper.bin", bytes: 4_096)
        _ = try fixture.createFile("Library/Caches/com.google.Chromecast/cast.bin", bytes: 16_384)
        _ = try fixture.createFile("Library/Caches/BetaCache/a.bin", bytes: 4_096)
        _ = try fixture.createFile("Library/Caches/AlphaCache/a.bin", bytes: 4_096)
        _ = try fixture.createFile("Library/Caches/CloudKit/sync.bin", bytes: 4_096)
        _ = try fixture.createFile("Library/Caches/.DS_Store", bytes: 1_024)
        _ = try fixture.createFile("Library/Caches/zero-byte.bin", bytes: 0)
        try FileManager.default.createSymbolicLink(
            at: fixture.home.appendingPathComponent("Library/Caches/SymlinkedCache"),
            withDestinationURL: fixture.home
        )

        // 2. Logs
        _ = try fixture.createFile("Library/Logs/app.log", bytes: 4_096)
        // 3. Developer Caches
        _ = try fixture.createFile(".npm/_cacache/index-v5", bytes: 4_096)
        _ = try fixture.createFile(".gradle/caches/modules.bin", bytes: 8_192)
        // 4. ML Model Caches
        _ = try fixture.createFile(".cache/huggingface/model.safetensors", bytes: 12_288)
        _ = try fixture.createFile(".cache/torch/weights.pt", bytes: 4_096)
        // 5. Xcode Junk
        _ = try fixture.createFile("Library/Developer/Xcode/DerivedData/MyApp/build.db", bytes: 8_192)
        _ = try fixture.createFile("Library/Developer/Xcode/iOS DeviceSupport/17.0/symbols", bytes: 4_096)
        _ = try fixture.createFile("Library/Developer/CoreSimulator/Caches/dyld.bin", bytes: 4_096)
        // 6. Mail Attachments
        _ = try fixture.createFile("Library/Containers/com.apple.mail/Data/Library/Mail Downloads/invoice.pdf", bytes: 4_096)
        // 7. Trash
        _ = try fixture.createFile(".Trash/old-installer.dmg", bytes: 4_096)

        let service = SystemJunkService(homeDirectory: fixture.home)
        let categories = service.scan(runningIdentifiers: ["com.google.chrome", "google chrome"])

        expectEqual(categories.map(\.id), JunkCategoryID.allCases)

        func category(_ id: JunkCategoryID) -> JunkCategory {
            guard let found = categories.first(where: { $0.id == id }) else {
                preconditionFailure("Missing category \(id)")
            }
            return found
        }

        let caches = category(.userCaches)
        // Largest first, alphabetical tie-breaking for equal-sized items (AlphaCache before BetaCache before Chrome.helper).
        expectEqual(
            caches.items.map(\.name),
            ["com.google.Chromecast", "com.google.Chrome", "AlphaCache", "BetaCache", "com.google.Chrome.helper"]
        )
        expectEqual(caches.items.first { $0.name == "com.google.Chrome" }?.isInUse, true)
        expectEqual(caches.items.first { $0.name == "com.google.Chrome" }?.isSelected, false)
        expectEqual(caches.items.first { $0.name == "com.google.Chrome.helper" }?.isInUse, true)
        expectEqual(caches.items.first { $0.name == "com.google.Chrome.helper" }?.isSelected, false)
        expectEqual(caches.items.first { $0.name == "com.google.Chromecast" }?.isInUse, false)
        expectEqual(caches.items.first { $0.name == "com.google.Chromecast" }?.isSelected, true)
        expectEqual(caches.selectionState, .mixed)

        expectEqual(category(.logs).items.map(\.name), ["app.log"])
        expectEqual(category(.logs).items.first?.isSelected, true)

        expectEqual(category(.developerCaches).items.map(\.name), ["modules.bin", "index-v5"])
        expect(category(.developerCaches).items.allSatisfy(\.isSelected))

        expectEqual(category(.mlModelCaches).items.map(\.name), ["model.safetensors", "weights.pt"])
        expect(category(.mlModelCaches).items.allSatisfy { !$0.isSelected })

        expectEqual(Set(category(.xcodeJunk).items.map(\.name)), ["MyApp", "17.0", "dyld.bin"])
        expect(category(.xcodeJunk).items.allSatisfy(\.isSelected))

        expectEqual(category(.mailAttachments).items.map(\.name), ["invoice.pdf"])
        expectEqual(category(.mailAttachments).items.first?.isSelected, false)

        expectEqual(category(.trash).items.map(\.name), ["old-installer.dmg"])
        expectEqual(category(.trash).items.first?.isSelected, true)
    }

    func testCleanTOCTOUUnlockRetryAndFailureReporting() throws {
        let normalCache = try fixture.createFile("Library/Caches/normal.cache", bytes: 4_096)
        let replacedCache = try fixture.createFile("Library/Caches/replaced.cache", bytes: 4_096)
        let lockedCache = try fixture.createFile("Library/Caches/locked.cache", bytes: 4_096)
        let lockedTrash = try fixture.createFile(".Trash/locked.dmg", bytes: 8_192)

        let scanner = SystemJunkService(homeDirectory: fixture.home)
        let scanned = scanner.scan(runningIdentifiers: [])

        // Simulate TOCTOU replacement after scan.
        try FileManager.default.removeItem(at: replacedCache)
        try Data(repeating: 9, count: 4_096).write(to: replacedCache)

        let unlocked = JunkUnlockedRecorder()
        let lockedTrashAttempted = JunkUnlockedRecorder()
        let cleanService = SystemJunkService(
            homeDirectory: fixture.home,
            unlockItem: { url in unlocked.record(url.lastPathComponent) },
            removeItem: { url in
                if url == lockedCache {
                    throw CocoaError(.fileWriteNoPermission)
                }
                if url == lockedTrash && lockedTrashAttempted.names.isEmpty {
                    lockedTrashAttempted.record("first-fail")
                    throw CocoaError(.fileWriteNoPermission)
                }
                try FileManager.default.removeItem(at: url)
            }
        )

        let planItems = scanned.flatMap(\.items)
        let trashCount = scanned.first { $0.id == .trash }?.items.count ?? 0
        let plan = JunkCleanPlan(items: planItems, trashItemCount: trashCount)
        let report = cleanService.clean(plan)

        // normalCache + lockedTrash = 2 cleaned; replacedCache (TOCTOU) + lockedCache = 2 failed.
        expectEqual(report.cleanedCount, 2)
        expectEqual(report.failedCount, 2)
        expect(report.freedBytes > 0)
        expect(!FileManager.default.fileExists(atPath: normalCache.path))
        expect(!FileManager.default.fileExists(atPath: lockedTrash.path))
        expect(FileManager.default.fileExists(atPath: replacedCache.path))
        expect(FileManager.default.fileExists(atPath: lockedCache.path))
        // Only Trash items invoke unlockItem; non-Trash locked items must never invoke unlockItem.
        expectEqual(unlocked.names, ["locked.dmg"])
    }
}

private final class JunkUnlockedRecorder: @unchecked Sendable {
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

private struct JunkFixture {
    let root: URL
    let home: URL

    init() throws {
        let temporaryPath = FileManager.default.temporaryDirectory.path
        guard let resolvedPath = realpath(temporaryPath, nil) else {
            throw CocoaError(.fileNoSuchFile)
        }
        defer { free(resolvedPath) }
        root = URL(fileURLWithFileSystemRepresentation: resolvedPath, isDirectory: true, relativeTo: nil)
            .appendingPathComponent("MacZestKitJunkTests-\(UUID().uuidString)", isDirectory: true)
        home = root.appendingPathComponent("Home", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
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
}

private func expect(_ condition: Bool, line: UInt = #line) {
    precondition(condition, "SystemJunkTests assertion failed at line \(line)")
}

private func expectEqual<Value: Equatable>(_ actual: Value, _ expected: Value, line: UInt = #line) {
    precondition(actual == expected, "SystemJunkTests line \(line): expected \(expected), got \(actual)")
}
