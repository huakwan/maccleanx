import Darwin
import Foundation

struct LargeOldFilesTests {
    private let fixture: LargeOldFixture

    static func runAll() throws {
        let tests: [(String, (Self) throws -> Void)] = [
            ("Large & Old Files classifies file kinds across extensions", { $0.testKindClassification() }),
            ("Large & Old Files parses mdls dates and formats file ages", { $0.testMDLSDateParsingAndAgeFormatting() }),
            ("Large & Old Files excludes Library, hidden folders, packages, symlinks, and under-threshold files", { try $0.testScanExclusionsAndThreshold() }),
            ("Large & Old Files filters by kind, old-only, query and sorts correctly", { try $0.testFilteringAndSorting() }),
            ("Large & Old Files moves selected files to Trash with TOCTOU and safety guards", { try $0.testRemoveWithTOCTOUAndSafetyGuards() })
        ]

        for (name, test) in tests {
            let fixture = try LargeOldFixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            try test(Self(fixture: fixture))
            print("PASS \(name)")
        }
    }

    func testKindClassification() {
        let cases: [(String, LargeFileKind)] = [
            ("movie.MP4", .video),
            ("archive.tar.gz", .archive),
            ("installer.DMG", .installer),
            ("weights.safetensors", .model),
            ("track.flac", .audio),
            ("photo.HEIC", .image),
            ("deck.pptx", .document),
            ("notes.unknown", .other)
        ]

        for (fileName, expected) in cases {
            let url = URL(fileURLWithPath: "/tmp/\(fileName)")
            expectEqual(LargeFileKind.classify(url: url), expected)
        }
    }

    func testMDLSDateParsingAndAgeFormatting() {
        let parsedUTC = LargeOldFilesService.parseMDLSDate("kMDItemLastUsedDate = 2024-03-05 10:11:12 +0000")
        expectEqual(parsedUTC, Date(timeIntervalSince1970: 1_709_633_472))

        let parsedOffset = LargeOldFilesService.parseMDLSDate("kMDItemLastUsedDate = 2024-03-05 17:11:12 +0700")
        expectEqual(parsedOffset, Date(timeIntervalSince1970: 1_709_633_472))

        expect(LargeOldFilesService.parseMDLSDate("kMDItemLastUsedDate = (null)") == nil)
        expect(LargeOldFilesService.parseMDLSDate("invalid line") == nil)

        let now = Date(timeIntervalSince1970: 2_000_000_000)
        expectEqual(formatFileAge(nil, relativeTo: now), "—")
        expectEqual(formatFileAge(now.addingTimeInterval(-3_600), relativeTo: now), "today")
        expectEqual(formatFileAge(now.addingTimeInterval(-86_400), relativeTo: now), "yesterday")
        expectEqual(formatFileAge(now.addingTimeInterval(-10 * 86_400), relativeTo: now), "10 days ago")
        expectEqual(formatFileAge(now.addingTimeInterval(-95 * 86_400), relativeTo: now), "3 months ago")
        expectEqual(formatFileAge(now.addingTimeInterval(-800 * 86_400), relativeTo: now), "2 years ago")
    }

    func testScanExclusionsAndThreshold() throws {
        let movie = try fixture.createFile("Downloads/movie.mp4", bytes: 32_768)
        let small = try fixture.createFile("Downloads/small.mp4", bytes: 4_096)
        _ = try fixture.createFile("Library/Application Support/Google/Chrome/Default/History", bytes: 32_768)
        _ = try fixture.createFile(".Trash/old.dmg", bytes: 32_768)
        _ = try fixture.createFile("code/.git/objects/pack/p.pack", bytes: 32_768)
        _ = try fixture.createFile("Pictures/Photos Library.photoslibrary/originals/a.heic", bytes: 32_768)
        _ = try fixture.createFile("Music/Music Library.musiclibrary/Library.musicdb", bytes: 32_768)
        _ = try fixture.createFile("Applications/Tool.app/Contents/MacOS/Tool", bytes: 32_768)

        let external = try fixture.createOutsideFile("external.iso", bytes: 32_768)
        let symlink = fixture.home.appendingPathComponent("Downloads/link.iso")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: external)

        let expectedSpotlightDate = Date(timeIntervalSince1970: 1_500_000_000)
        let service = LargeOldFilesService(
            homeDirectory: fixture.home,
            fetchSpotlightLastUsed: { urls in
                urls.map { _ in expectedSpotlightDate }
            }
        )

        let result = service.scan(minBytes: 16_384)
        expect(!result.wasCancelled)
        expectEqual(result.files.map(\.url), [movie])
        expect(result.files.allSatisfy { !$0.isSelected })
        expectEqual(result.files.first?.kind, .video)
        expectEqual(result.files.first?.lastUsed, expectedSpotlightDate)
        expect(!result.files.contains { $0.url == small })
    }

    func testFilteringAndSorting() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let recentDate = now.addingTimeInterval(-30 * 86_400)
        let oldDate = now.addingTimeInterval(-400 * 86_400)
        let veryOldDate = now.addingTimeInterval(-800 * 86_400)

        let alphaURL = try fixture.createFile("Downloads/alpha.mp4", bytes: 16_384)
        let zetaURL = try fixture.createFile("Documents/zeta.zip", bytes: 24_576)
        let betaURL = try fixture.createFile("Desktop/beta.dmg", bytes: 32_768)

        let files = [
            LargeOldFile(
                url: alphaURL,
                name: "alpha.mp4",
                size: 100,
                lastUsed: veryOldDate,
                kind: .video,
                identity: try requireIdentity(alphaURL)
            ),
            LargeOldFile(
                url: zetaURL,
                name: "zeta.zip",
                size: 300,
                lastUsed: recentDate,
                kind: .archive,
                identity: try requireIdentity(zetaURL)
            ),
            LargeOldFile(
                url: betaURL,
                name: "beta.dmg",
                size: 200,
                lastUsed: oldDate,
                kind: .installer,
                identity: try requireIdentity(betaURL)
            )
        ]

        expectEqual(
            filterLargeOldFilesByAge(files, oldOnly: false, now: now).map(\.name),
            ["alpha.mp4", "zeta.zip", "beta.dmg"]
        )
        expectEqual(
            filterLargeOldFilesByAge(files, oldOnly: true, now: now).map(\.name),
            ["alpha.mp4", "beta.dmg"]
        )

        expectEqual(
            filterAndSortLargeOldFiles(files, kind: nil, oldOnly: false, query: "", sort: .size, now: now).map(\.name),
            ["zeta.zip", "beta.dmg", "alpha.mp4"]
        )
        expectEqual(
            filterAndSortLargeOldFiles(files, kind: nil, oldOnly: false, query: "", sort: .oldest, now: now).map(\.name),
            ["alpha.mp4", "beta.dmg", "zeta.zip"]
        )
        expectEqual(
            filterAndSortLargeOldFiles(files, kind: nil, oldOnly: false, query: "", sort: .name, now: now).map(\.name),
            ["alpha.mp4", "beta.dmg", "zeta.zip"]
        )
        expectEqual(
            filterAndSortLargeOldFiles(files, kind: nil, oldOnly: true, query: "", sort: .size, now: now).map(\.name),
            ["beta.dmg", "alpha.mp4"]
        )
        expectEqual(
            filterAndSortLargeOldFiles(files, kind: .archive, oldOnly: false, query: "", sort: .size, now: now).map(\.name),
            ["zeta.zip"]
        )
        expectEqual(
            filterAndSortLargeOldFiles(files, kind: nil, oldOnly: false, query: "Desktop", sort: .size, now: now).map(\.name),
            ["beta.dmg"]
        )
    }

    func testRemoveWithTOCTOUAndSafetyGuards() throws {
        let validFile = try fixture.createFile("Downloads/valid.mov", bytes: 24_576)
        let lockedFile = try fixture.createFile("Downloads/locked.dmg", bytes: 24_576)
        let replacedFile = try fixture.createFile("Downloads/replaced.zip", bytes: 24_576)
        let libraryFile = try fixture.createFile("Library/Caches/protected.bin", bytes: 24_576)
        let hiddenFile = try fixture.createFile(".Trash/hidden.dmg", bytes: 24_576)

        let outside = try fixture.createOutsideFile("outside.iso", bytes: 24_576)
        let symlinkFile = fixture.home.appendingPathComponent("Downloads/symlink.iso")
        try FileManager.default.createSymbolicLink(at: symlinkFile, withDestinationURL: outside)

        let validIdentity = try requireIdentity(validFile)
        let lockedIdentity = try requireIdentity(lockedFile)
        let replacedIdentity = try requireIdentity(replacedFile)
        let libraryIdentity = try requireIdentity(libraryFile)
        let hiddenIdentity = try requireIdentity(hiddenFile)

        // Replace file after scan to trigger TOCTOU identity mismatch.
        try FileManager.default.removeItem(at: replacedFile)
        try Data(repeating: 9, count: 24_576).write(to: replacedFile)

        let trashDir = fixture.root.appendingPathComponent("Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: trashDir, withIntermediateDirectories: true)

        let unlocked = LargeOldRecorder()
        let lockedFirstFailure = LargeOldRecorder()
        let remover = LargeOldFilesService(
            homeDirectory: fixture.home,
            unlockItem: { url in unlocked.record(url.lastPathComponent) },
            moveToTrash: { url in
                if url == lockedFile && lockedFirstFailure.names.isEmpty {
                    lockedFirstFailure.record("first-fail")
                    throw CocoaError(.fileWriteNoPermission)
                }
                try FileManager.default.moveItem(at: url, to: trashDir.appendingPathComponent(UUID().uuidString))
            }
        )

        let plan = LargeOldRemovalPlan(
            items: [
                LargeOldFile(url: validFile, name: "valid.mov", size: 24_576, lastUsed: nil, kind: .video, identity: validIdentity),
                LargeOldFile(url: lockedFile, name: "locked.dmg", size: 24_576, lastUsed: nil, kind: .installer, identity: lockedIdentity),
                LargeOldFile(url: replacedFile, name: "replaced.zip", size: 24_576, lastUsed: nil, kind: .archive, identity: replacedIdentity),
                LargeOldFile(url: libraryFile, name: "protected.bin", size: 24_576, lastUsed: nil, kind: .model, identity: libraryIdentity),
                LargeOldFile(url: hiddenFile, name: "hidden.dmg", size: 24_576, lastUsed: nil, kind: .installer, identity: hiddenIdentity),
                LargeOldFile(url: symlinkFile, name: "symlink.iso", size: 24_576, lastUsed: nil, kind: .installer, identity: validIdentity)
            ],
            hiddenSelectedCount: 0
        )

        let report = remover.remove(plan)
        expectEqual(report.movedCount, 2)
        expectEqual(report.freedBytes, 49_152)
        expectEqual(report.failedCount, 4)
        expectEqual(report.failures.count, 4)
        expect(!FileManager.default.fileExists(atPath: validFile.path))
        expect(!FileManager.default.fileExists(atPath: lockedFile.path))
        expect(FileManager.default.fileExists(atPath: replacedFile.path))
        expect(FileManager.default.fileExists(atPath: libraryFile.path))
        expect(FileManager.default.fileExists(atPath: hiddenFile.path))
        expect(FileManager.default.fileExists(atPath: outside.path))
        expectEqual(unlocked.names, ["locked.dmg"])
    }

    private func requireIdentity(_ url: URL) throws -> FileIdentity {
        guard let identity = FileIdentity(url) else {
            throw CocoaError(.fileNoSuchFile)
        }
        return identity
    }
}

private final class LargeOldRecorder: @unchecked Sendable {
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

private struct LargeOldFixture {
    let root: URL
    let home: URL

    init() throws {
        let temporaryPath = FileManager.default.temporaryDirectory.path
        guard let resolvedPath = realpath(temporaryPath, nil) else {
            throw CocoaError(.fileNoSuchFile)
        }
        defer { free(resolvedPath) }
        root = URL(fileURLWithFileSystemRepresentation: resolvedPath, isDirectory: true, relativeTo: nil)
            .appendingPathComponent("MacZestKitLargeOldTests-\(UUID().uuidString)", isDirectory: true)
        home = root.appendingPathComponent("Home", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    @discardableResult
    func createFile(_ relativePath: String, bytes: Int) throws -> URL {
        let url = home.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 5, count: bytes).write(to: url)
        return url
    }

    @discardableResult
    func createOutsideFile(_ name: String, bytes: Int) throws -> URL {
        let url = root.appendingPathComponent(name)
        try Data(repeating: 3, count: bytes).write(to: url)
        return url
    }
}

private func expect(_ condition: Bool, line: UInt = #line) {
    precondition(condition, "LargeOldFilesTests assertion failed at line \(line)")
}

private func expectEqual<Value: Equatable>(_ actual: Value, _ expected: Value, line: UInt = #line) {
    precondition(actual == expected, "LargeOldFilesTests line \(line): expected \(expected), got \(actual)")
}
