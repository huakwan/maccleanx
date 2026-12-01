import Darwin
import Foundation

struct SystemStorageService: Sendable {
    var volumeURL: URL = URL(fileURLWithPath: "/", isDirectory: true)
    var homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    var volumesDirectory: URL = URL(fileURLWithPath: "/Volumes", isDirectory: true)
    var uid: uid_t = getuid()
    var unlockItem: @Sendable (URL) -> Void = { url in
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/chflags")
        process.arguments = ["-R", "nouchg", url.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
    }

    static var current: Self { Self() }

    func diskSpace() -> DiskSpaceInfo? {
        let keys: Set<URLResourceKey> = [
            .volumeNameKey,
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey
        ]
        guard let values = try? volumeURL.resourceValues(forKeys: keys),
              let totalInt = values.volumeTotalCapacity,
              totalInt > 0 else {
            return nil
        }

        let total = Int64(totalInt)
        let baseAvailable = Int64(max(0, values.volumeAvailableCapacity ?? 0))
        let available: Int64
        if let important = values.volumeAvailableCapacityForImportantUsage,
           important >= baseAvailable, important <= total {
            available = important
        } else {
            available = baseAvailable
        }

        let name = values.volumeName.flatMap { $0.isEmpty ? nil : $0 } ?? "Macintosh HD"
        return DiskSpaceInfo(name: name, totalBytes: total, availableBytes: available)
    }

    func trashDirectories() -> [URL] {
        var directories = [homeDirectory.appendingPathComponent(".Trash", isDirectory: true)]
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isDirectoryKey]
        guard let volumeEntries = try? FileManager.default.contentsOfDirectory(
            at: volumesDirectory,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        ) else {
            return directories
        }

        for volume in volumeEntries {
            guard let volumeValues = try? volume.resourceValues(forKeys: keys),
                  volumeValues.isSymbolicLink != true,
                  volumeValues.isDirectory == true else {
                continue
            }
            let trash = volume.appendingPathComponent(".Trashes/\(uid)", isDirectory: true)
            if let trashValues = try? trash.resourceValues(forKeys: keys),
               trashValues.isSymbolicLink != true,
               trashValues.isDirectory == true {
                directories.append(trash)
            }
        }
        return directories
    }

    func trashSignature() -> UInt64 {
        trashDirectories().reduce(0 as UInt64) { hash, directory in
            var st = stat()
            guard lstat(directory.path, &st) == 0 else { return hash }
            let sec = UInt64(bitPattern: Int64(st.st_mtimespec.tv_sec))
            let nsec = UInt64(bitPattern: Int64(st.st_mtimespec.tv_nsec))
            let links = UInt64(st.st_nlink)
            let entryHash = (sec &* 1_000_000_007) ^ nsec ^ links
            return hash &* 31 &+ entryHash
        }
    }

    func trashStatus() -> TrashStatus {
        let directories = trashDirectories()
        guard let primary = directories.first else {
            return .available(bytes: 0, itemCount: 0)
        }

        do {
            _ = try FileManager.default.contentsOfDirectory(
                at: primary,
                includingPropertiesForKeys: nil,
                options: []
            )
        } catch {
            if isPermissionDenied(error) {
                return .needsAccess
            }
        }

        var totalBytes: Int64 = 0
        var totalItems = 0
        for directory in directories {
            guard let items = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: []
            ) else {
                continue
            }
            totalItems += items.count
            for item in items {
                totalBytes += measureAllocatedSize(of: item)
            }
        }
        return .available(bytes: totalBytes, itemCount: totalItems)
    }

    func emptyTrash() -> EmptyTrashResult {
        var freedBytes: Int64 = 0
        var failedCount = 0

        for directory in trashDirectories() {
            guard let items = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: []
            ) else {
                continue
            }
            for item in items {
                let itemSize = measureAllocatedSize(of: item)
                let wasSymlink = isSymbolicLink(item)
                do {
                    try FileManager.default.removeItem(at: item)
                } catch {
                    if !wasSymlink {
                        unlockItem(item)
                        try? FileManager.default.removeItem(at: item)
                    }
                }

                if entryExists(item) {
                    failedCount += 1
                } else {
                    freedBytes += itemSize
                }
            }
        }

        return EmptyTrashResult(freedBytes: freedBytes, failedCount: failedCount)
    }

    private func measureAllocatedSize(of root: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [
            .isDirectoryKey,
            .isSymbolicLinkKey,
            .totalFileAllocatedSizeKey,
            .fileAllocatedSizeKey,
            .fileSizeKey
        ]
        guard let rootValues = try? root.resourceValues(forKeys: keys),
              rootValues.isSymbolicLink != true else {
            return 0
        }
        if rootValues.isDirectory != true {
            return allocatedBytes(from: rootValues)
        }

        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: Array(keys),
            options: [],
            errorHandler: { _, _ in true }
        ) else {
            return 0
        }

        var total: Int64 = 0
        for case let entry as URL in enumerator {
            guard let values = try? entry.resourceValues(forKeys: keys),
                  values.isSymbolicLink != true,
                  values.isDirectory != true else {
                continue
            }
            total += allocatedBytes(from: values)
        }
        return total
    }

    private func allocatedBytes(from values: URLResourceValues) -> Int64 {
        Int64(max(0, values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize ?? 0))
    }

    private func isSymbolicLink(_ url: URL) -> Bool {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFLNK
    }

    private func entryExists(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0
    }

    private func isPermissionDenied(_ error: Error) -> Bool {
        let nsError = error as NSError
        var candidates: [NSError] = [nsError]
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
            candidates.append(underlying)
        }
        for candidate in candidates {
            let isCocoa = candidate.domain == NSCocoaErrorDomain && candidate.code == NSFileReadNoPermissionError
            let isPOSIX = candidate.domain == NSPOSIXErrorDomain
                && (candidate.code == Int(EPERM) || candidate.code == Int(EACCES))
            if isCocoa || isPOSIX {
                return true
            }
        }
        return false
    }
}
