import Darwin
import Foundation

struct AppSlimmerTests {
    private let fixture: SlimmerFixture

    static func runAll() async throws {
        let tests: [(String, (Self) async throws -> Void)] = [
            ("App Slimmer parses and thins FAT32 and FAT64 binaries preserving permissions and xattrs", {
                try await $0.testParsesAndThinsFat32AndFat64BinariesPreservingPermissionsAndXattrs()
            }),
            ("App Slimmer skips single-arch binaries and symlinks", {
                try await $0.testSkipsSingleArchAndSymlinkBinaries()
            }),
            ("App Slimmer hides risky, Apple, App Store, SystemExtension, and Rosetta apps", {
                try $0.testHidesRiskyAppsFromScan()
            }),
            ("App Slimmer hides permission-blocked apps from scan", {
                try $0.testHidesPermissionBlockedAppsFromScan()
            }),
            ("App Slimmer quits running apps and aborts if still running or unresolved", {
                try await $0.testQuitsRunningAppAndAbortsIfStillRunningOrUnresolved()
            }),
            ("App Slimmer rejects binaries modified after scan (TOCTOU)", {
                try await $0.testRejectsBinaryModifiedAfterScanTOCTOU()
            }),
            ("App Slimmer automatically rolls back all binaries when post-slim signature fails", {
                try await $0.testAutomaticallyRollsBackWhenPostSlimSignatureFails()
            })
        ]

        for (name, test) in tests {
            let fixture = try SlimmerFixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            try await test(Self(fixture: fixture))
            print("PASS \(name)")
        }
    }

    func testParsesAndThinsFat32AndFat64BinariesPreservingPermissionsAndXattrs() async throws {
        let armSlice32 = SlimmerFixture.makeSingleArchPayload(fill: 0xAA, size: 4096)
        let x86Slice32 = SlimmerFixture.makeSingleArchPayload(fill: 0x55, size: 4096)
        let fat32 = SlimmerFixture.makeFat32Binary(arm64: armSlice32, x86_64: x86Slice32)

        let armSlice64 = SlimmerFixture.makeSingleArchPayload(fill: 0xBB, size: 6144)
        let x86Slice64 = SlimmerFixture.makeSingleArchPayload(fill: 0x66, size: 6144)
        let fat64 = SlimmerFixture.makeFat64Binary(arm64: armSlice64, x86_64: x86Slice64)

        let appURL = try fixture.createApp(name: "FatApp", bundleID: "com.example.fatapp")
        let bin32URL = try fixture.writeFile("Contents/MacOS/FatApp", in: appURL, data: fat32)
        let bin64URL = try fixture.writeFile("Contents/Frameworks/Helper.dylib", in: appURL, data: fat64)

        try fixture.setPermissions(0o755, at: bin32URL)
        try fixture.setPermissions(0o755, at: bin64URL)
        let xattrValue = Data("custom-attr-value".utf8)
        try fixture.setXattr("com.example.test", value: xattrValue, at: bin32URL)
        try fixture.setXattr("com.example.test", value: xattrValue, at: bin64URL)

        let service = fixture.service(target: .arm64, minimumSavingsBytes: 1, verifySignature: { _ in true })
        let scanned = service.scan(runningBundleIDs: [])
        expectEqual(scanned.count, 1)
        expectEqual(scanned[0].binaryCount, 2)

        let report = await service.slim(AppSlimPlan(apps: scanned))
        expectEqual(report.slimmedApps, 1)
        expectEqual(report.slimmedBinaries, 2)
        expect(report.failures.isEmpty)
        expect(report.rolledBackApps.isEmpty)
        expect(report.freedBytes > 0)

        expectEqual(try Data(contentsOf: bin32URL), armSlice32)
        expectEqual(try Data(contentsOf: bin64URL), armSlice64)
        expectEqual(try fixture.permissions(at: bin32URL), 0o755)
        expectEqual(try fixture.permissions(at: bin64URL), 0o755)
        expectEqual(try fixture.xattr("com.example.test", at: bin32URL), xattrValue)
        expectEqual(try fixture.xattr("com.example.test", at: bin64URL), xattrValue)

        // Idempotency: re-scanning after slimming finds nothing left to thin.
        expect(service.scan(runningBundleIDs: []).isEmpty)
    }

    func testSkipsSingleArchAndSymlinkBinaries() async throws {
        let singleArch = SlimmerFixture.makeSingleArchPayload(fill: 0x11, size: 4096)
        let armSlice = SlimmerFixture.makeSingleArchPayload(fill: 0xAA, size: 4096)
        let x86Slice = SlimmerFixture.makeSingleArchPayload(fill: 0x55, size: 4096)
        let universal = SlimmerFixture.makeFat32Binary(arm64: armSlice, x86_64: x86Slice)

        let externalTarget = fixture.root.appendingPathComponent("external-universal.dylib")
        try universal.write(to: externalTarget)

        // App 1: Only single-arch + symlink -> should not show up in scan at all.
        let singleOnlyApp = try fixture.createApp(name: "SingleOnly", bundleID: "com.example.singleonly")
        _ = try fixture.writeFile("Contents/MacOS/SingleOnly", in: singleOnlyApp, data: singleArch)
        let symlink1 = singleOnlyApp.appendingPathComponent("Contents/Frameworks/Linked.dylib")
        try FileManager.default.createDirectory(at: symlink1.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: symlink1, withDestinationURL: externalTarget)

        // App 2: Has one real universal binary + one symlink to externalTarget.
        let mixedApp = try fixture.createApp(name: "MixedApp", bundleID: "com.example.mixedapp")
        let realBinURL = try fixture.writeFile("Contents/MacOS/MixedApp", in: mixedApp, data: universal)
        let symlink2 = mixedApp.appendingPathComponent("Contents/Frameworks/Linked.dylib")
        try FileManager.default.createDirectory(at: symlink2.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: symlink2, withDestinationURL: externalTarget)

        let service = fixture.service(target: .arm64, minimumSavingsBytes: 1, verifySignature: { _ in true })
        let scanned = service.scan(runningBundleIDs: [])
        expectEqual(scanned.map(\.bundleID), ["com.example.mixedapp"])
        expectEqual(scanned[0].binaries.map(\.url), [realBinURL])

        let report = await service.slim(AppSlimPlan(apps: scanned))
        expectEqual(report.slimmedApps, 1)
        expectEqual(try Data(contentsOf: realBinURL), armSlice)
        // Symlink remains a symlink and external target was never modified.
        let values = try symlink2.resourceValues(forKeys: [.isSymbolicLinkKey])
        expectEqual(values.isSymbolicLink, true)
        expectEqual(try Data(contentsOf: externalTarget), universal)
    }

    func testHidesRiskyAppsFromScan() throws {
        let armSlice = SlimmerFixture.makeSingleArchPayload(fill: 0xAA, size: 4096)
        let x86Slice = SlimmerFixture.makeSingleArchPayload(fill: 0x55, size: 4096)
        let universal = SlimmerFixture.makeFat32Binary(arm64: armSlice, x86_64: x86Slice)

        // 1. Apple app (even standalone Icon Composer must be hidden)
        let iconComposer = try fixture.createApp(name: "Icon Composer", bundleID: "com.apple.IconComposer")
        _ = try fixture.writeFile("Contents/MacOS/Icon Composer", in: iconComposer, data: universal)

        // 2. Mac App Store app (_MASReceipt)
        let masApp = try fixture.createApp(name: "StoreApp", bundleID: "com.example.storeapp")
        _ = try fixture.writeFile("Contents/MacOS/StoreApp", in: masApp, data: universal)
        _ = try fixture.writeFile("Contents/_MASReceipt/receipt", in: masApp, data: Data([1, 2, 3]))

        // 3. SystemExtensions app
        let sysExtApp = try fixture.createApp(name: "SysExtApp", bundleID: "com.example.sysext")
        _ = try fixture.writeFile("Contents/MacOS/SysExtApp", in: sysExtApp, data: universal)
        _ = try fixture.writeFile("Contents/Library/SystemExtensions/ext.systemextension/Info.plist", in: sysExtApp, data: Data([1]))

        // 4. Denylisted apps
        let firefox = try fixture.createApp(name: "Firefox", bundleID: "org.mozilla.firefox")
        _ = try fixture.writeFile("Contents/MacOS/firefox", in: firefox, data: universal)

        let onePassword = try fixture.createApp(name: "1Password", bundleID: "com.1password.1password")
        _ = try fixture.writeFile("Contents/MacOS/1Password", in: onePassword, data: universal)

        // 5. Rosetta-preferred app
        let rosettaApp = try fixture.createApp(
            name: "RosettaApp",
            bundleID: "com.example.rosetta",
            extraPlist: ["LSArchitecturePriority": ["x86_64", "arm64"]]
        )
        _ = try fixture.writeFile("Contents/MacOS/RosettaApp", in: rosettaApp, data: universal)

        // 6. Safe, writable Universal app
        let safeApp = try fixture.createApp(name: "SafeUniversal", bundleID: "com.example.safeuniversal")
        _ = try fixture.writeFile("Contents/MacOS/SafeUniversal", in: safeApp, data: universal)

        let service = fixture.service(target: .arm64, minimumSavingsBytes: 1, verifySignature: { _ in true })
        let scanned = service.scan(runningBundleIDs: [])
        expectEqual(scanned.map(\.bundleID), ["com.example.safeuniversal"])
    }

    func testHidesPermissionBlockedAppsFromScan() throws {
        let armSlice = SlimmerFixture.makeSingleArchPayload(fill: 0xAA, size: 4096)
        let x86Slice = SlimmerFixture.makeSingleArchPayload(fill: 0x55, size: 4096)
        let universal = SlimmerFixture.makeFat32Binary(arm64: armSlice, x86_64: x86Slice)

        let blockedApp = try fixture.createApp(name: "LockedApp", bundleID: "com.example.lockedapp")
        _ = try fixture.writeFile("Contents/MacOS/LockedApp", in: blockedApp, data: universal)
        let lockedBinary = try fixture.writeFile("Contents/Frameworks/Locked.dylib", in: blockedApp, data: universal)

        try fixture.setPermissions(0o444, at: lockedBinary)
        defer { try? fixture.setPermissions(0o644, at: lockedBinary) }

        let service = fixture.service(target: .arm64, minimumSavingsBytes: 1, verifySignature: { _ in true })
        let scanned = service.scan(runningBundleIDs: [])
        expect(scanned.isEmpty)
    }

    func testQuitsRunningAppAndAbortsIfStillRunningOrUnresolved() async throws {
        let armSlice = SlimmerFixture.makeSingleArchPayload(fill: 0xAA, size: 4096)
        let x86Slice = SlimmerFixture.makeSingleArchPayload(fill: 0x55, size: 4096)
        let universal = SlimmerFixture.makeFat32Binary(arm64: armSlice, x86_64: x86Slice)

        let appURL = try fixture.createApp(name: "RunningApp", bundleID: "com.example.running")
        let binURL = try fixture.writeFile("Contents/MacOS/RunningApp", in: appURL, data: universal)

        // Case A: Unresolved copy -> abort before touching binaries.
        let unresolvedService = AppSlimmerService(
            inventory: fixture.inventory,
            targetArchitecture: .arm64,
            minimumSavingsBytes: 1,
            isRunning: { _ in false },
            hasUnresolvedCopy: { _ in true },
            requestQuit: { _ in },
            verifyCodeSignature: { _ in true }
        )
        let initialScan = unresolvedService.scan(runningBundleIDs: [])
        expectEqual(initialScan.count, 1)
        let unresolvedReport = await unresolvedService.slim(AppSlimPlan(apps: initialScan))
        expectEqual(unresolvedReport.slimmedApps, 0)
        expectEqual(unresolvedReport.failures.count, 1)
        expectEqual(try Data(contentsOf: binURL), universal)

        // Case B: Still running after requestQuit -> abort without touching binaries.
        let stuckRunningService = AppSlimmerService(
            inventory: fixture.inventory,
            targetArchitecture: .arm64,
            minimumSavingsBytes: 1,
            isRunning: { _ in true },
            hasUnresolvedCopy: { _ in false },
            requestQuit: { _ in },
            verifyCodeSignature: { _ in true }
        )
        let stuckReport = await stuckRunningService.slim(AppSlimPlan(apps: initialScan))
        expectEqual(stuckReport.slimmedApps, 0)
        expectEqual(stuckReport.failures.count, 1)
        expectEqual(try Data(contentsOf: binURL), universal)

        // Case C: App quits cleanly when requested -> slim succeeds.
        let state = LockedBool(true)
        let quitCleanlyService = AppSlimmerService(
            inventory: fixture.inventory,
            targetArchitecture: .arm64,
            minimumSavingsBytes: 1,
            isRunning: { _ in state.get() },
            hasUnresolvedCopy: { _ in false },
            requestQuit: { _ in state.set(false) },
            verifyCodeSignature: { _ in true }
        )
        let quitReport = await quitCleanlyService.slim(AppSlimPlan(apps: initialScan))
        expectEqual(quitReport.slimmedApps, 1)
        expect(quitReport.failures.isEmpty)
        expectEqual(try Data(contentsOf: binURL), armSlice)
    }

    func testRejectsBinaryModifiedAfterScanTOCTOU() async throws {
        let armSlice = SlimmerFixture.makeSingleArchPayload(fill: 0xAA, size: 4096)
        let x86Slice = SlimmerFixture.makeSingleArchPayload(fill: 0x55, size: 4096)
        let universal = SlimmerFixture.makeFat32Binary(arm64: armSlice, x86_64: x86Slice)

        let appURL = try fixture.createApp(name: "ChangedApp", bundleID: "com.example.changed")
        let binURL = try fixture.writeFile("Contents/MacOS/ChangedApp", in: appURL, data: universal)

        let service = fixture.service(target: .arm64, minimumSavingsBytes: 1, verifySignature: { _ in true })
        let scanned = service.scan(runningBundleIDs: [])
        expectEqual(scanned.count, 1)

        // Replace file with a new inode after scan.
        let replacementData = SlimmerFixture.makeFat32Binary(
            arm64: SlimmerFixture.makeSingleArchPayload(fill: 0xCC, size: 4096),
            x86_64: x86Slice
        )
        try FileManager.default.removeItem(at: binURL)
        try replacementData.write(to: binURL)

        let report = await service.slim(AppSlimPlan(apps: scanned))
        expectEqual(report.slimmedApps, 0)
        expectEqual(report.failures.count, 1)
        expectEqual(try Data(contentsOf: binURL), replacementData)
    }

    func testAutomaticallyRollsBackWhenPostSlimSignatureFails() async throws {
        let armSlice1 = SlimmerFixture.makeSingleArchPayload(fill: 0xAA, size: 4096)
        let x86Slice1 = SlimmerFixture.makeSingleArchPayload(fill: 0x55, size: 4096)
        let universal1 = SlimmerFixture.makeFat32Binary(arm64: armSlice1, x86_64: x86Slice1)

        let armSlice2 = SlimmerFixture.makeSingleArchPayload(fill: 0xDD, size: 4096)
        let x86Slice2 = SlimmerFixture.makeSingleArchPayload(fill: 0x77, size: 4096)
        let universal2 = SlimmerFixture.makeFat64Binary(arm64: armSlice2, x86_64: x86Slice2)

        let appURL = try fixture.createApp(name: "StrictSignedApp", bundleID: "com.example.strict")
        let bin1URL = try fixture.writeFile("Contents/MacOS/StrictSignedApp", in: appURL, data: universal1)
        let bin2URL = try fixture.writeFile("Contents/Frameworks/StrictLib.dylib", in: appURL, data: universal2)

        let verifyCalls = LockedInt(0)
        let service = fixture.service(target: .arm64, minimumSavingsBytes: 1, verifySignature: { _ in
            let count = verifyCalls.incrementAndGet()
            return count == 1 // Pre-slim valid, post-slim fails.
        })

        let scanned = service.scan(runningBundleIDs: [])
        expectEqual(scanned.count, 1)
        expectEqual(scanned[0].binaryCount, 2)

        let report = await service.slim(AppSlimPlan(apps: scanned))
        expectEqual(report.slimmedApps, 0)
        expectEqual(report.slimmedBinaries, 0)
        expectEqual(report.freedBytes, 0)
        expect(report.slimmedAppURLs.isEmpty)
        expectEqual(report.rolledBackApps.count, 1)
        expect(report.failures.isEmpty)

        // Both binaries must be restored byte-for-byte to their original universal content.
        expectEqual(try Data(contentsOf: bin1URL), universal1)
        expectEqual(try Data(contentsOf: bin2URL), universal2)
    }
}

private final class LockedBool: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Bool

    init(_ initial: Bool) {
        self.value = initial
    }

    func get() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func set(_ newValue: Bool) {
        lock.lock()
        value = newValue
        lock.unlock()
    }
}

private final class LockedInt: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int

    init(_ initial: Int) {
        self.value = initial
    }

    func incrementAndGet() -> Int {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }
}

private struct SlimmerFixture {
    let root: URL
    let applications: URL
    let library: URL

    init() throws {
        let temporaryPath = FileManager.default.temporaryDirectory.path
        guard let resolvedPath = realpath(temporaryPath, nil) else {
            throw CocoaError(.fileNoSuchFile)
        }
        defer { free(resolvedPath) }
        root = URL(fileURLWithFileSystemRepresentation: resolvedPath, isDirectory: true, relativeTo: nil)
            .appendingPathComponent("slimmer-\(UUID().uuidString)", isDirectory: true)
        applications = root.appendingPathComponent("Applications", isDirectory: true)
        library = root.appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createDirectory(at: applications, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
    }

    var inventory: ApplicationInventory {
        ApplicationInventory(applicationFolders: [applications], library: library, darwinCache: nil)
    }

    func service(
        target: SlimArchitecture,
        minimumSavingsBytes: Int64,
        verifySignature: @escaping @Sendable (URL) -> Bool
    ) -> AppSlimmerService {
        AppSlimmerService(
            inventory: inventory,
            targetArchitecture: target,
            minimumSavingsBytes: minimumSavingsBytes,
            isRunning: { _ in false },
            hasUnresolvedCopy: { _ in false },
            requestQuit: { _ in },
            verifyCodeSignature: verifySignature
        )
    }

    func createApp(name: String, bundleID: String, extraPlist: [String: Any] = [:]) throws -> URL {
        let appURL = applications.appendingPathComponent("\(name).app", isDirectory: true)
        let contents = appURL.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        var plist: [String: Any] = [
            "CFBundleIdentifier": bundleID,
            "CFBundleName": name,
            "CFBundlePackageType": "APPL"
        ]
        for (key, value) in extraPlist {
            plist[key] = value
        }
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
        return appURL
    }

    @discardableResult
    func writeFile(_ relativePath: String, in appURL: URL, data: Data) throws -> URL {
        let url = appURL.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return url
    }

    func setPermissions(_ mode: mode_t, at url: URL) throws {
        guard chmod(url.path, mode) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    func permissions(at url: URL) throws -> mode_t {
        var st = stat()
        guard lstat(url.path, &st) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return st.st_mode & 0o7777
    }

    func setXattr(_ name: String, value: Data, at url: URL) throws {
        let result = value.withUnsafeBytes { bytes in
            setxattr(url.path, name, bytes.baseAddress, bytes.count, 0, XATTR_NOFOLLOW)
        }
        guard result == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    func xattr(_ name: String, at url: URL) throws -> Data? {
        let size = getxattr(url.path, name, nil, 0, 0, XATTR_NOFOLLOW)
        guard size >= 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: max(size, 1))
        let readSize = getxattr(url.path, name, &buffer, size, 0, XATTR_NOFOLLOW)
        guard readSize >= 0 else { return nil }
        return Data(buffer.prefix(readSize))
    }

    static func makeSingleArchPayload(fill: UInt8, size: Int) -> Data {
        var data = Data(repeating: fill, count: max(size, 16))
        // Write MH_MAGIC_64 (0xfeedfacf big-endian / 0xcffaedfe little-endian) in the first 4 bytes.
        data.replaceSubrange(0..<4, with: [0xCF, 0xFA, 0xED, 0xFE])
        return data
    }

    static func makeFat32Binary(arm64: Data, x86_64: Data) -> Data {
        let headerSize: UInt32 = 8 + 2 * 20
        let x86Offset = alignUp(headerSize, to: 16)
        let armOffset = alignUp(x86Offset + UInt32(x86_64.count), to: 16)

        var data = Data()
        data.appendBigEndian(UInt32(0xCAFE_BABE))
        data.appendBigEndian(UInt32(2))

        // x86_64 fat_arch
        data.appendBigEndian(SlimArchitecture.x86_64.cpuType)
        data.appendBigEndian(UInt32(3))
        data.appendBigEndian(x86Offset)
        data.appendBigEndian(UInt32(x86_64.count))
        data.appendBigEndian(UInt32(4))

        // arm64 fat_arch
        data.appendBigEndian(SlimArchitecture.arm64.cpuType)
        data.appendBigEndian(UInt32(0))
        data.appendBigEndian(armOffset)
        data.appendBigEndian(UInt32(arm64.count))
        data.appendBigEndian(UInt32(4))

        data.padTo(Int(x86Offset))
        data.append(x86_64)
        data.padTo(Int(armOffset))
        data.append(arm64)
        return data
    }

    static func makeFat64Binary(arm64: Data, x86_64: Data) -> Data {
        let headerSize: UInt64 = 8 + 2 * 32
        let x86Offset = alignUp64(headerSize, to: 16)
        let armOffset = alignUp64(x86Offset + UInt64(x86_64.count), to: 16)

        var data = Data()
        data.appendBigEndian(UInt32(0xCAFE_BABF))
        data.appendBigEndian(UInt32(2))

        // x86_64 fat_arch_64
        data.appendBigEndian(SlimArchitecture.x86_64.cpuType)
        data.appendBigEndian(UInt32(3))
        data.appendBigEndian(x86Offset)
        data.appendBigEndian(UInt64(x86_64.count))
        data.appendBigEndian(UInt32(4))
        data.appendBigEndian(UInt32(0))

        // arm64 fat_arch_64
        data.appendBigEndian(SlimArchitecture.arm64.cpuType)
        data.appendBigEndian(UInt32(0))
        data.appendBigEndian(armOffset)
        data.appendBigEndian(UInt64(arm64.count))
        data.appendBigEndian(UInt32(4))
        data.appendBigEndian(UInt32(0))

        data.padTo(Int(x86Offset))
        data.append(x86_64)
        data.padTo(Int(armOffset))
        data.append(arm64)
        return data
    }

    private static func alignUp(_ value: UInt32, to alignment: UInt32) -> UInt32 {
        ((value + alignment - 1) / alignment) * alignment
    }

    private static func alignUp64(_ value: UInt64, to alignment: UInt64) -> UInt64 {
        ((value + alignment - 1) / alignment) * alignment
    }
}

private extension Data {
    mutating func appendBigEndian(_ value: UInt32) {
        var be = value.bigEndian
        Swift.withUnsafeBytes(of: &be) { append(contentsOf: $0) }
    }

    mutating func appendBigEndian(_ value: UInt64) {
        var be = value.bigEndian
        Swift.withUnsafeBytes(of: &be) { append(contentsOf: $0) }
    }

    mutating func padTo(_ count: Int) {
        if self.count < count {
            append(Data(repeating: 0, count: count - self.count))
        }
    }
}

private func expect(_ condition: Bool, line: UInt = #line) {
    precondition(condition, "AppSlimmerTests assertion failed at line \(line)")
}

private func expectEqual<Value: Equatable>(_ actual: Value, _ expected: Value, line: UInt = #line) {
    precondition(actual == expected, "AppSlimmerTests line \(line): expected \(expected), got \(actual)")
}
