#if MACZESTKIT_DEV && !MACZESTKIT_RELOAD_LIBRARY
import CryptoKit
import Darwin
import Foundation
import SwiftUI

@MainActor
final class HotReloadController: ObservableObject {
    @Published private(set) var content: AnyView
    @Published private(set) var generation = 0
    @Published private(set) var status: String?

    private let project = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
    private var canReload: @MainActor () -> Bool
    private var lastAttempt: [SwiftSource]?
    private var hostAtLaunch: [SwiftSource?]?
    private var isWatching = false

    init() {
        let initial = makeReloadableContent()
        content = initial.view
        canReload = initial.canReload
    }

    func startWatching() {
        guard !isWatching else { return }
        isWatching = true
        Task { await watch() }
    }

    private func watch() async {
        defer { isWatching = false }

        var observed = sources()
        guard !observed.isEmpty else {
            status = "Dev source folder unavailable"
            return
        }
        guard hostIsCurrent() else {
            status = "Quit and run make dev to rebuild the reload host"
            return
        }
        if lastAttempt == nil {
            if matchesBuiltDigest("MacZestKitDevSourceDigest", sources: observed) {
                lastAttempt = observed
                status = "Watching Swift files"
                NSLog("[MacZestKit Dev] Watching Swift files")
            }
        }

        while !Task.isCancelled {
            guard hostIsCurrent() else {
                status = "Quit and run make dev to rebuild the reload host"
                return
            }
            let latest = sources()
            if !latest.isEmpty, latest == observed, latest != lastAttempt, canReload() {
                lastAttempt = latest
                await rebuild(latest)
            }
            observed = latest
            do {
                try await Task.sleep(for: .milliseconds(400))
            } catch {
                return
            }
        }
    }

    private func rebuild(_ snapshot: [SwiftSource]) async {
        status = "Building changes…"

        let project = self.project
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: scratch) }
        do {
            let library = try await Task.detached(priority: .userInitiated) {
                try Self.compile(snapshot, project: project, scratch: scratch)
            }.value
            while !canReload() {
                status = "Reload queued until the current action finishes"
                try await Task.sleep(for: .milliseconds(400))
            }
            try Task.checkCancellation()
            guard hostIsCurrent() else { return }
            guard sources() == snapshot else {
                status = "New changes queued"
                return
            }
            try load(library)
            generation += 1
            status = "Reloaded #\(generation)"
            NSLog("[MacZestKit Dev] Reloaded #%ld", generation)
        } catch is CancellationError {
            lastAttempt = nil
        } catch {
            let diagnostic = error.localizedDescription
            let headline = diagnostic.split(separator: "\n").first { $0.contains("error:") }
                ?? diagnostic.split(separator: "\n").first
            status = "Reload failed · \(headline.map(String.init) ?? "See console")"
            NSLog("[MacZestKit Dev] Reload failed: %@", diagnostic)
        }
    }

    private func sources() -> [SwiftSource] {
        let root = project.appendingPathComponent("src", isDirectory: true)
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        let excluded = ["src/app/MacZestKitApp.swift", "src/app/HotReloadController.swift"]
            .map { project.appendingPathComponent($0).path }
        guard let entries = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        ) else { return [] }

        return entries.compactMap { entry -> SwiftSource? in
            guard let url = entry as? URL, url.pathExtension == "swift",
                  !excluded.contains(url.path) else { return nil }
            return SwiftSource(url)
        }.sorted { $0.path.utf8.lexicographicallyPrecedes($1.path.utf8) }
    }

    private func hostIsCurrent() -> Bool {
        let host = ["src/app/MacZestKitApp.swift", "src/app/HotReloadController.swift",
         "src/app/ReloadableContent.swift", "build_app.sh", "Makefile", "VERSION"].map {
            SwiftSource(project.appendingPathComponent($0))
        }
        if host == hostAtLaunch { return true }
        guard matchesBuiltDigest("MacZestKitDevHostDigest", sources: host.compactMap({ $0 })) else { return false }
        hostAtLaunch = host
        return true
    }

    private func matchesBuiltDigest(_ key: String, sources: [SwiftSource]) -> Bool {
        guard let expected = Bundle.main.object(forInfoDictionaryKey: key) as? String else { return false }

        func hex(_ digest: SHA256.Digest) -> String {
            digest.map { String(format: "%02x", $0) }.joined()
        }

        // Use the same relative paths and line format as shasum in build_app.sh.
        let prefix = project.path + "/"
        var digest = SHA256()
        for source in sources {
            guard source.path.hasPrefix(prefix),
                  let data = try? Data(contentsOf: URL(fileURLWithPath: source.path)) else { return false }
            let relativePath = source.path.dropFirst(prefix.count)
            digest.update(data: Data("\(hex(SHA256.hash(data: data)))  \(relativePath)\n".utf8))
        }
        return hex(digest.finalize()) == expected
    }

    private func load(_ library: URL) throws {
        guard let handle = dlopen(library.path, RTLD_NOW | RTLD_LOCAL) else {
            throw ReloadError(message: String(cString: dlerror()))
        }
        // SwiftUI and the Swift runtime can retain type metadata from previous generations.
        // Keep the libraries mapped for the life of the dev process.
        guard let symbol = dlsym(handle, "maczestkit_create_reloadable_content") else {
            throw ReloadError(message: "The reload library did not export its view factory.")
        }
        typealias Factory = @convention(c) () -> UnsafeMutableRawPointer
        let factory = unsafeBitCast(symbol, to: Factory.self)
        let pointer = factory().assumingMemoryBound(to: ReloadableContent.self)
        let next = pointer.move()
        pointer.deallocate()
        canReload = next.canReload
        content = next.view
    }

    private nonisolated static func compile(
        _ snapshot: [SwiftSource], project: URL, scratch: URL
    ) throws -> URL {
        try FileManager.default.createDirectory(
            at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )
        let module = "MacZestKitReload_" + scratch.lastPathComponent.replacingOccurrences(of: "-", with: "")
        let library = scratch.appendingPathComponent("lib\(module).dylib")
        let cache = project.appendingPathComponent("build/module-cache", isDirectory: true)

        let compiler = Process()
        compiler.currentDirectoryURL = project
        compiler.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        compiler.arguments = [
            "--sdk", "macosx", "swiftc", "-emit-library", "-Onone",
            "-D", "DEBUG", "-D", "MACZESTKIT_DEV", "-D", "MACZESTKIT_RELOAD_LIBRARY",
            "-module-name", module, "-module-cache-path", cache.path,
            "-target", "\(architecture)-apple-macosx14.0",
            "-o", library.path
        ] + snapshot.map(\.path)
        let output = Pipe()
        compiler.standardOutput = output
        compiler.standardError = output
        try compiler.run()
        let diagnostic = output.fileHandleForReading.readDataToEndOfFile()
        compiler.waitUntilExit()
        guard compiler.terminationStatus == 0 else {
            let message = String(decoding: diagnostic, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw ReloadError(message: message.isEmpty ? "Swift exited with status \(compiler.terminationStatus)." : message)
        }
        return library
    }

    private nonisolated static var architecture: String {
        #if arch(arm64)
        "arm64"
        #else
        "x86_64"
        #endif
    }
}

private struct SwiftSource: Equatable, Sendable {
    let path: String
    let modified: Date
    let size: Int

    init?(_ url: URL) {
        guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true,
              let modified = values.contentModificationDate, let size = values.fileSize else { return nil }
        path = url.path
        self.modified = modified
        self.size = size
    }
}

private struct ReloadError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
#endif
