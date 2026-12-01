import Darwin
import Foundation

struct LaunchServicesTests {
    private let fixture: LaunchFixture

    static func runAll() async throws {
        let tests: [(String, (Self) throws -> Void)] = [
            ("Launch Services parses launchctl list statuses including PIDs, errors, and spaced labels", { $0.testParsesLaunchctlListOutput() }),
            ("Launch Services scans user/global/daemon plists, detects orphans, excludes Apple/MacZestKit, and links embedded plists", { try $0.testScansDirectoriesDetectsOrphansAndLinksEmbedded() }),
            ("Launch Services discovers embedded app-bundle and runtime-only services without allowing Trash", { try $0.testDiscoversEmbeddedAndRuntimeOnlyServices() }),
            ("Launch Services controls user agent lifecycle safely and blocks non-user or redirected items", { try $0.testLifecycleControlAndSafetyGuards() }),
            ("Launch Services trashes verified plists with bootout, TOCTOU, symlink, and permission checks", { try $0.testRemoveToTrashWithBootoutTOCTOUAndPermissionHandling() }),
            ("Launch Services filters by status, scope, orphan state, and search text", { try $0.testFilterLaunchServices() })
        ]

        for (name, test) in tests {
            let fixture = try LaunchFixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            try test(Self(fixture: fixture))
            print("PASS \(name)")
        }
    }

    func testParsesLaunchctlListOutput() {
        let sample = """
        PID\tStatus\tLabel
        -\t0\tcom.example.loaded
        4321\t0\tcom.example.running
        -\t78\tcom.example.failed
        -\t-9\tcom.example.killed
        987\t0\tcom.example.My App Helper
        """

        let parsed = LaunchServicesService.parseLaunchctlList(sample)
        expectEqual(parsed["com.example.loaded"], .loaded)
        expectEqual(parsed["com.example.running"], .running(pid: 4321))
        expectEqual(parsed["com.example.failed"], .error(exitCode: 78))
        expectEqual(parsed["com.example.killed"], .error(exitCode: -9))
        expectEqual(parsed["com.example.My App Helper"], .running(pid: 987))
        expectEqual(parsed.count, 5)
    }

    func testScansDirectoriesDetectsOrphansAndLinksEmbedded() throws {
        let existingBinary = try fixture.createBinary("bin/vendor-agent")
        let missingBinaryPath = fixture.root.appendingPathComponent("bin/deleted-app").path

        try fixture.writePlist(
            at: fixture.userAgents.appendingPathComponent("com.vendor.orphan.plist"),
            contents: [
                "Label": "com.vendor.orphan",
                "ProgramArguments": [missingBinaryPath, "--background"],
                "RunAtLoad": true
            ]
        )
        try fixture.writePlist(
            at: fixture.userAgents.appendingPathComponent("com.vendor.active.plist"),
            contents: [
                "Label": "com.vendor.active",
                "Program": existingBinary.path,
                "KeepAlive": true
            ]
        )
        try fixture.writePlist(
            at: fixture.globalAgents.appendingPathComponent("com.vendor.global.plist"),
            contents: [
                "Label": "com.vendor.global",
                "ProgramArguments": [existingBinary.path]
            ]
        )
        try fixture.writePlist(
            at: fixture.globalDaemons.appendingPathComponent("com.vendor.daemon.plist"),
            contents: [
                "Label": "com.vendor.daemon",
                "Program": existingBinary.path
            ]
        )

        // Exclusions: Apple, application.*, and MacZestKit.
        try fixture.writePlist(
            at: fixture.userAgents.appendingPathComponent("com.apple.excluded.plist"),
            contents: ["Label": "com.apple.excluded", "Program": missingBinaryPath]
        )
        try fixture.writePlist(
            at: fixture.userAgents.appendingPathComponent("com.huakwan.maczestkit.plist"),
            contents: ["Label": "com.huakwan.maczestkit", "Program": missingBinaryPath]
        )

        // Matching embedded plist inside an app bundle.
        let embeddedPlist = try fixture.createAppEmbeddedPlist(
            appName: "VendorTool",
            subpath: "Contents/Library/LaunchAgents",
            filename: "com.vendor.active.plist",
            contents: ["Label": "com.vendor.active", "Program": existingBinary.path]
        )

        let launchctlOutput = """
        PID\tStatus\tLabel
        555\t0\tcom.vendor.active
        -\t0\tcom.vendor.global
        """

        let service = fixture.makeService(launchctlHandler: { args in
            expectEqual(args, ["list"])
            return LaunchctlCommandOutput(exitCode: 0, output: launchctlOutput)
        })

        let items = service.scan()
        expectEqual(items.count, 4)

        // Orphaned items sort first.
        expectEqual(items[0].label, "com.vendor.orphan")
        expect(items[0].isOrphaned)
        expectEqual(items[0].scope, .user)
        expectEqual(items[0].status, .notLoaded)
        expect(items[0].runAtLoad)
        expect(items[0].canRemoveToTrash)
        expect(items[0].canControlLifecycle)

        let active = try unwrap(items.first { $0.label == "com.vendor.active" })
        expect(!active.isOrphaned)
        expectEqual(active.status, .running(pid: 555))
        expect(active.keepAlive)
        expectEqual(active.embeddedPlistURLs.map(\.standardizedFileURL.path), [embeddedPlist.standardizedFileURL.path])

        let globalItem = try unwrap(items.first { $0.label == "com.vendor.global" })
        expectEqual(globalItem.scope, .global)
        expectEqual(globalItem.status, .loaded)
        expect(globalItem.canRemoveToTrash)
        expect(!globalItem.canControlLifecycle)

        let daemonItem = try unwrap(items.first { $0.label == "com.vendor.daemon" })
        expectEqual(daemonItem.type, .daemon)
        expectEqual(daemonItem.scope, .systemDaemon)
        expect(daemonItem.canRemoveToTrash)
        expect(!daemonItem.canControlLifecycle)
    }

    func testDiscoversEmbeddedAndRuntimeOnlyServices() throws {
        let existingBinary = try fixture.createBinary("bin/helper")

        // Installed user agent with the same label should win over embedded duplicate.
        try fixture.writePlist(
            at: fixture.userAgents.appendingPathComponent("com.vendor.shared.plist"),
            contents: ["Label": "com.vendor.shared", "Program": existingBinary.path]
        )
        _ = try fixture.createAppEmbeddedPlist(
            appName: "SharedApp",
            subpath: "Contents/Library/LaunchAgents",
            filename: "com.vendor.shared.plist",
            contents: ["Label": "com.vendor.shared", "Program": existingBinary.path]
        )

        // App-bundle-only daemon and XPC service.
        _ = try fixture.createAppEmbeddedPlist(
            appName: "SharedApp",
            subpath: "Contents/Library/LaunchDaemons",
            filename: "com.vendor.embeddeddaemon.plist",
            contents: ["Label": "com.vendor.embeddeddaemon", "Program": "Contents/MacOS/Helper"]
        )
        _ = try fixture.createAppEmbeddedPlist(
            appName: "SharedApp",
            subpath: "Contents/XPCServices",
            filename: "com.vendor.xpc.plist",
            contents: ["Label": "com.vendor.xpc"]
        )

        let launchctlOutput = """
        PID\tStatus\tLabel
        900\t0\tcom.vendor.runtimeonly
        901\t0\tcom.apple.system.ignore
        902\t0\tapplication.com.vendor.App.123
        """

        let service = fixture.makeService(launchctlHandler: { _ in
            LaunchctlCommandOutput(exitCode: 0, output: launchctlOutput)
        })

        let items = service.scan()
        expectEqual(items.filter { $0.label == "com.vendor.shared" }.count, 1)

        let embeddedDaemon = try unwrap(items.first { $0.label == "com.vendor.embeddeddaemon" })
        expectEqual(embeddedDaemon.scope, .appBundle)
        expectEqual(embeddedDaemon.type, .daemon)
        expect(!embeddedDaemon.isOrphaned) // Relative path inside bundle is not marked orphaned
        expect(!embeddedDaemon.canRemoveToTrash)
        expect(!embeddedDaemon.canControlLifecycle)

        let xpc = try unwrap(items.first { $0.label == "com.vendor.xpc" })
        expectEqual(xpc.type, .xpcService)
        expectEqual(xpc.scope, .appBundle)
        expect(!xpc.canRemoveToTrash)

        let runtimeOnly = try unwrap(items.first { $0.label == "com.vendor.runtimeonly" })
        expectEqual(runtimeOnly.scope, .runtimeOnly)
        expectEqual(runtimeOnly.displayPath, "Runtime Only")
        expectEqual(runtimeOnly.status, .running(pid: 900))
        expect(!runtimeOnly.canRemoveToTrash)
        expect(!runtimeOnly.canControlLifecycle)
        expect(!items.contains { $0.label == "com.apple.system.ignore" })
        expect(!items.contains { $0.label.hasPrefix("application.") })
    }

    func testLifecycleControlAndSafetyGuards() throws {
        let userPlist = fixture.userAgents.appendingPathComponent("com.vendor.agent.plist")
        try fixture.writePlist(at: userPlist, contents: ["Label": "com.vendor.agent"])
        let globalPlist = fixture.globalAgents.appendingPathComponent("com.vendor.global.plist")
        try fixture.writePlist(at: globalPlist, contents: ["Label": "com.vendor.global"])

        let recorder = CommandRecorder()
        let service = fixture.makeService(uid: 501, launchctlHandler: { args in
            recorder.record(args)
            if args == ["list"] {
                return LaunchctlCommandOutput(exitCode: 0, output: "")
            }
            // Simulate `bootout gui/501/label` failing so path fallback runs.
            if args == ["bootout", "gui/501/com.vendor.agent"] {
                return LaunchctlCommandOutput(exitCode: 113, output: "Could not find service")
            }
            return LaunchctlCommandOutput(exitCode: 0, output: "")
        })

        let scanned = service.scan()
        let userItem = try unwrap(scanned.first { $0.label == "com.vendor.agent" })
        let globalItem = try unwrap(scanned.first { $0.label == "com.vendor.global" })

        let startResult = service.perform(.start, on: userItem)
        expect(startResult.succeeded)
        expectEqual(recorder.last(), ["bootstrap", "gui/501", userPlist.path])

        let stopResult = service.perform(.stop, on: userItem)
        expect(stopResult.succeeded)
        expectEqual(recorder.all().suffix(2).map { $0 }, [
            ["bootout", "gui/501/com.vendor.agent"],
            ["bootout", "gui/501", userPlist.path]
        ])

        let restartResult = service.perform(.restart, on: userItem)
        expect(restartResult.succeeded)
        expectEqual(recorder.last(), ["kickstart", "-k", "gui/501/com.vendor.agent"])

        // Global agent cannot be controlled via user domain.
        let globalBlocked = service.perform(.start, on: globalItem)
        expect(!globalBlocked.succeeded)

        // Symlinked plist path is rejected even if forged into item.
        let symlinkPlist = fixture.userAgents.appendingPathComponent("com.vendor.symlink.plist")
        try FileManager.default.createSymbolicLink(at: symlinkPlist, withDestinationURL: userPlist)
        let forgedSymlinkItem = LaunchServiceItem(
            id: symlinkPlist.path,
            label: "com.vendor.symlink",
            plistURL: symlinkPlist,
            identity: userItem.identity,
            type: .agent,
            scope: .user,
            status: .notLoaded,
            programPath: nil,
            runAtLoad: false,
            keepAlive: false,
            isOrphaned: false,
            bundleURL: nil,
            embeddedPlistURLs: []
        )
        expect(!service.perform(.start, on: forgedSymlinkItem).succeeded)
    }

    func testRemoveToTrashWithBootoutTOCTOUAndPermissionHandling() throws {
        let userPlist = fixture.userAgents.appendingPathComponent("com.vendor.user.plist")
        let changedPlist = fixture.userAgents.appendingPathComponent("com.vendor.changed.plist")
        let globalPlist = fixture.globalAgents.appendingPathComponent("com.vendor.global.plist")
        let deniedPlist = fixture.globalDaemons.appendingPathComponent("com.vendor.denied.plist")

        try fixture.writePlist(at: userPlist, contents: ["Label": "com.vendor.user"])
        try fixture.writePlist(at: changedPlist, contents: ["Label": "com.vendor.changed"])
        try fixture.writePlist(at: globalPlist, contents: ["Label": "com.vendor.global"])
        try fixture.writePlist(at: deniedPlist, contents: ["Label": "com.vendor.denied"])

        let recorder = CommandRecorder()
        let service = LaunchServicesService(
            homeDirectory: fixture.home,
            globalLaunchAgentsDirectory: fixture.globalAgents,
            globalLaunchDaemonsDirectory: fixture.globalDaemons,
            applicationFolders: [fixture.apps],
            currentUID: 501,
            runLaunchctl: { args in
                recorder.record(args)
                return LaunchctlCommandOutput(exitCode: 0, output: "")
            },
            moveToTrash: { url in
                if url == deniedPlist {
                    throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)
                }
                let destination = fixture.trash.appendingPathComponent(url.lastPathComponent)
                try FileManager.default.moveItem(at: url, to: destination)
            }
        )

        let scanned = service.scan()
        let userItem = try unwrap(scanned.first { $0.label == "com.vendor.user" })
        let changedItem = try unwrap(scanned.first { $0.label == "com.vendor.changed" })
        let globalItem = try unwrap(scanned.first { $0.label == "com.vendor.global" })
        let deniedItem = try unwrap(scanned.first { $0.label == "com.vendor.denied" })

        // Replace changedPlist after scan to trigger TOCTOU identity mismatch.
        try FileManager.default.removeItem(at: changedPlist)
        try fixture.writePlist(at: changedPlist, contents: ["Label": "com.vendor.changed", "RunAtLoad": true])

        let report = service.remove(LaunchServiceRemovalPlan(items: [userItem, changedItem, globalItem, deniedItem]))
        expectEqual(report.removedCount, 2)
        expectEqual(report.removedIDs, Set([userItem.id, globalItem.id]))
        expect(report.systemItemRemoved)
        expectEqual(report.failedCount, 2)
        expect(report.hasPermissionError)
        expect(!FileManager.default.fileExists(atPath: userPlist.path))
        expect(!FileManager.default.fileExists(atPath: globalPlist.path))
        expect(FileManager.default.fileExists(atPath: changedPlist.path))
        expect(FileManager.default.fileExists(atPath: deniedPlist.path))
        expect(recorder.all().contains(["bootout", "gui/501", userPlist.path]))
        expect(!recorder.all().contains(["bootout", "gui/501", globalPlist.path]))
    }

    func testFilterLaunchServices() throws {
        let missingProgram = fixture.root.appendingPathComponent("bin/missing").path
        let existingProgram = try fixture.createBinary("bin/present").path

        let items = [
            LaunchServiceItem(
                id: "1",
                label: "com.alpha.orphan",
                plistURL: fixture.userAgents.appendingPathComponent("com.alpha.orphan.plist"),
                identity: nil,
                type: .agent,
                scope: .user,
                status: .notLoaded,
                programPath: missingProgram,
                runAtLoad: true,
                keepAlive: false,
                isOrphaned: true,
                bundleURL: nil,
                embeddedPlistURLs: []
            ),
            LaunchServiceItem(
                id: "2",
                label: "com.beta.daemon",
                plistURL: fixture.globalDaemons.appendingPathComponent("com.beta.daemon.plist"),
                identity: nil,
                type: .daemon,
                scope: .systemDaemon,
                status: .running(pid: 42),
                programPath: existingProgram,
                runAtLoad: false,
                keepAlive: true,
                isOrphaned: false,
                bundleURL: nil,
                embeddedPlistURLs: [fixture.apps.appendingPathComponent("Beta.app/Contents/Library/LaunchDaemons/com.beta.daemon.plist")]
            ),
            LaunchServiceItem(
                id: "3",
                label: "com.gamma.loaded",
                plistURL: fixture.userAgents.appendingPathComponent("com.gamma.loaded.plist"),
                identity: nil,
                type: .agent,
                scope: .user,
                status: .loaded,
                programPath: existingProgram,
                runAtLoad: false,
                keepAlive: false,
                isOrphaned: false,
                bundleURL: nil,
                embeddedPlistURLs: []
            )
        ]

        expectEqual(filterLaunchServices(items, filter: .all, search: "").map(\.id), ["1", "2", "3"])
        expectEqual(filterLaunchServices(items, filter: .orphaned, search: "").map(\.id), ["1"])
        expectEqual(filterLaunchServices(items, filter: .running, search: "").map(\.id), ["2"])
        expectEqual(filterLaunchServices(items, filter: .loaded, search: "").map(\.id), ["2", "3"])
        expectEqual(filterLaunchServices(items, filter: .notLoaded, search: "").map(\.id), ["1"])
        expectEqual(filterLaunchServices(items, filter: .agents, search: "").map(\.id), ["1", "3"])
        expectEqual(filterLaunchServices(items, filter: .daemons, search: "").map(\.id), ["2"])
        expectEqual(filterLaunchServices(items, filter: .appServices, search: "").map(\.id), ["2"])
        expectEqual(filterLaunchServices(items, filter: .all, search: "Beta.app").map(\.id), ["2"])
    }
}

private final class CommandRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var commands: [[String]] = []

    func record(_ args: [String]) {
        lock.lock()
        commands.append(args)
        lock.unlock()
    }

    func all() -> [[String]] {
        lock.lock()
        defer { lock.unlock() }
        return commands
    }

    func last() -> [String]? {
        lock.lock()
        defer { lock.unlock() }
        return commands.last
    }
}

private struct LaunchFixture {
    let root: URL
    let home: URL
    let userAgents: URL
    let globalAgents: URL
    let globalDaemons: URL
    let apps: URL
    let trash: URL

    init() throws {
        let temporaryPath = FileManager.default.temporaryDirectory.path
        guard let resolvedPath = realpath(temporaryPath, nil) else {
            throw CocoaError(.fileNoSuchFile)
        }
        defer { free(resolvedPath) }
        root = URL(fileURLWithFileSystemRepresentation: resolvedPath, isDirectory: true, relativeTo: nil)
            .appendingPathComponent("MacZestKitLaunchTests-\(UUID().uuidString)", isDirectory: true)
        home = root.appendingPathComponent("Home", isDirectory: true)
        userAgents = home.appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        globalAgents = root.appendingPathComponent("Global/LaunchAgents", isDirectory: true)
        globalDaemons = root.appendingPathComponent("Global/LaunchDaemons", isDirectory: true)
        apps = root.appendingPathComponent("Applications", isDirectory: true)
        trash = root.appendingPathComponent("Trash", isDirectory: true)

        for directory in [userAgents, globalAgents, globalDaemons, apps, trash] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }

    func makeService(
        uid: uid_t = 501,
        launchctlHandler: @escaping @Sendable ([String]) -> LaunchctlCommandOutput
    ) -> LaunchServicesService {
        LaunchServicesService(
            homeDirectory: home,
            globalLaunchAgentsDirectory: globalAgents,
            globalLaunchDaemonsDirectory: globalDaemons,
            applicationFolders: [apps],
            currentUID: uid,
            runLaunchctl: launchctlHandler,
            moveToTrash: { url in
                let destination = trash.appendingPathComponent(url.lastPathComponent)
                try FileManager.default.moveItem(at: url, to: destination)
            }
        )
    }

    func writePlist(at url: URL, contents: [String: Any]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(fromPropertyList: contents, format: .xml, options: 0)
        try data.write(to: url)
    }

    @discardableResult
    func createBinary(_ relativePath: String) throws -> URL {
        let url = root.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([0xCF, 0xFA, 0xED, 0xFE]).write(to: url)
        return url
    }

    @discardableResult
    func createAppEmbeddedPlist(
        appName: String,
        subpath: String,
        filename: String,
        contents: [String: Any]
    ) throws -> URL {
        let plistURL = apps
            .appendingPathComponent("\(appName).app", isDirectory: true)
            .appendingPathComponent(subpath, isDirectory: true)
            .appendingPathComponent(filename)
        try writePlist(at: plistURL, contents: contents)
        return plistURL
    }
}

private func expect(_ condition: Bool, line: UInt = #line) {
    precondition(condition, "LaunchServicesTests assertion failed at line \(line)")
}

private func expectEqual<Value: Equatable>(_ actual: Value, _ expected: Value, line: UInt = #line) {
    precondition(actual == expected, "LaunchServicesTests line \(line): expected \(expected), got \(actual)")
}

private func unwrap<Value>(_ value: Value?, line: UInt = #line) throws -> Value {
    guard let value else {
        preconditionFailure("LaunchServicesTests line \(line): expected non-nil value")
    }
    return value
}
