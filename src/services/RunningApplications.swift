import AppKit
import Darwin
import Foundation

enum RunningApplications {
    private static let quickLookPoints: Set<String> = [
        "com.apple.quicklook.preview",
        "com.apple.quicklook.thumbnail"
    ]

    static func contains(_ bundle: ApplicationInventory.AppBundle) -> Bool {
        !matching(bundle).isEmpty
    }

    static func mayBeUsingRelatedData(_ bundle: ApplicationInventory.AppBundle) -> Bool {
        !runningWithKnownIDs(bundle).isEmpty
    }

    static func hasUnresolvedCopy(_ bundle: ApplicationInventory.AppBundle) -> Bool {
        runningWithKnownIDs(bundle).contains { application in
            let locations = [application.bundleURL, application.executableURL].compactMap { $0 }
            return locations.isEmpty || locations.contains { $0.pathComponents.contains("AppTranslocation") }
        }
    }

    static func quit(_ bundle: ApplicationInventory.AppBundle) {
        let deadline = ProcessInfo.processInfo.systemUptime + 15
        let main = matching(bundle).filter { isMain($0, of: bundle) }
        main.forEach { _ = $0.terminate() }
        guard wait(until: deadline, for: { main.allSatisfy(\.isTerminated) }) else { return }

        // Quitting the main app normally stops most of its helpers as part of shutdown.
        var requested = Set<pid_t>()
        _ = wait(until: deadline) {
            let running = matching(bundle)
            for helper in running where !isMain(helper, of: bundle) {
                guard requested.insert(helper.processIdentifier).inserted else { continue }
                // A Quick Look extension can outlive its app and does not handle an app quit request.
                if let executable = helper.executableURL,
                   stopQuickLookExtension(pid: helper.processIdentifier, executable: executable, in: bundle.url) {
                    continue
                }
                _ = helper.terminate()
            }
            return running.isEmpty
        }
    }

    static func stopQuickLookExtension(pid: pid_t, executable: URL, in bundle: URL) -> Bool {
        guard pid > 0, isQuickLookExecutable(executable, in: bundle) else { return false }
        let capacity = 4 * Int(PATH_MAX) // PROC_PIDPATHINFO_MAXSIZE in the macOS SDK.
        var path = [CChar](repeating: 0, count: capacity)
        guard proc_pidpath(pid, &path, UInt32(capacity)) > 0,
              String(cString: path) == executable.path else { return false }
        return kill(pid, SIGTERM) == 0
    }

    static func isQuickLookExecutable(_ executable: URL, in bundle: URL) -> Bool {
        let binaries = executable.deletingLastPathComponent()
        let contents = binaries.deletingLastPathComponent()
        let plugin = contents.deletingLastPathComponent()
        let plugins = bundle.appendingPathComponent("Contents/PlugIns", isDirectory: true)
        guard binaries.lastPathComponent == "MacOS", contents.lastPathComponent == "Contents",
              plugin.pathExtension == "appex", plugin.deletingLastPathComponent().path == plugins.path,
              executable.hasUnredirectedPath else { return false }

        let info = contents.appendingPathComponent("Info.plist")
        guard info.hasUnredirectedPath, let data = try? Data(contentsOf: info),
              let plist = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
              let attributes = plist["NSExtension"] as? [String: Any],
              let point = attributes["NSExtensionPointIdentifier"] as? String else { return false }
        // Icon Composer's extensions omit CFBundleExecutable and use the plug-in name.
        let fallback = plugin.deletingPathExtension().lastPathComponent
        let name = (plist["CFBundleExecutable"] ?? fallback) as? String
        return name == executable.lastPathComponent && quickLookPoints.contains(point)
    }

    static func belongs(to bundle: URL, location: URL) -> Bool {
        let root = bundle.resolvingSymlinksInPath().path
        let path = location.resolvingSymlinksInPath().path
        return path == root || path.hasPrefix(root + "/")
    }

    private static func matching(_ bundle: ApplicationInventory.AppBundle) -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { application in
            guard !application.isTerminated else { return false }
            return [application.bundleURL, application.executableURL].compactMap { $0 }
                .contains { belongs(to: bundle.url, location: $0) }
        }
    }

    private static func runningWithKnownIDs(_ bundle: ApplicationInventory.AppBundle) -> [NSRunningApplication] {
        bundle.bundleIDs.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }
            .filter { !$0.isTerminated }
    }

    private static func isMain(_ application: NSRunningApplication, of bundle: ApplicationInventory.AppBundle) -> Bool {
        application.bundleIdentifier?.caseInsensitiveCompare(bundle.bundleID) == .orderedSame
    }

    private static func wait(until deadline: TimeInterval, for finished: () -> Bool) -> Bool {
        while !finished() {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { return false }
            Thread.sleep(forTimeInterval: min(0.15, remaining))
        }
        return true
    }
}
