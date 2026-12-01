import Foundation

enum LargeFileKind: String, CaseIterable, Identifiable, Hashable, Sendable {
    case video
    case archive
    case installer
    case model
    case audio
    case image
    case document
    case other

    var id: Self { self }

    var title: String {
        switch self {
        case .video: "Videos"
        case .archive: "Archives"
        case .installer: "Installers & Disk Images"
        case .model: "Models & Data"
        case .audio: "Audio"
        case .image: "Images"
        case .document: "Documents"
        case .other: "Other"
        }
    }

    var symbol: String {
        switch self {
        case .video: "film"
        case .archive: "doc.zipper"
        case .installer: "opticaldiscdrive"
        case .model: "cpu"
        case .audio: "waveform"
        case .image: "photo"
        case .document: "doc.text"
        case .other: "doc"
        }
    }

    static func classify(url: URL) -> LargeFileKind {
        switch url.pathExtension.lowercased() {
        case "mp4", "mov", "mkv", "avi", "m4v", "webm", "wmv", "flv":
            return .video
        case "zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "zst":
            return .archive
        case "dmg", "iso", "pkg", "img", "ipa", "xip", "app":
            return .installer
        case "pt", "pth", "ckpt", "safetensors", "onnx", "h5", "npy", "npz", "parquet", "gguf", "bin", "tflite",
             "pkl", "db", "sqlite":
            return .model
        case "mp3", "wav", "flac", "aac", "m4a", "aiff", "ogg":
            return .audio
        case "jpg", "jpeg", "png", "heic", "tif", "tiff", "psd", "raw", "cr2", "nef", "arw", "gif", "webp":
            return .image
        case "pdf", "doc", "docx", "ppt", "pptx", "xls", "xlsx", "key", "pages", "numbers", "epub", "txt", "csv",
             "json":
            return .document
        default:
            return .other
        }
    }
}

enum LargeFileThreshold: Int64, CaseIterable, Identifiable, Sendable {
    case mb50 = 50
    case mb100 = 100
    case mb500 = 500
    case gb1 = 1000

    var id: Self { self }

    var minBytes: Int64 { rawValue * 1_000_000 }

    var pillLabel: String {
        rawValue >= 1000 ? "\(rawValue / 1000) GB+" : "\(rawValue) MB+"
    }

    var limitLabel: String {
        rawValue >= 1000 ? "\(rawValue / 1000) GB" : "\(rawValue) MB"
    }
}

enum LargeFileSort: String, CaseIterable, Identifiable, Sendable {
    case size = "Size"
    case oldest = "Oldest"
    case name = "Name"

    var id: Self { self }
}

struct LargeOldFile: Identifiable, Hashable, Sendable {
    let url: URL
    let name: String
    let size: Int64
    let lastUsed: Date?
    let kind: LargeFileKind
    let identity: FileIdentity
    var isSelected: Bool = false

    var id: URL { url }

    func isOld(relativeTo now: Date = Date()) -> Bool {
        guard let lastUsed else { return false }
        return now.timeIntervalSince(lastUsed) > 365 * 86_400
    }
}

struct LargeOldScanResult: Equatable, Sendable {
    let files: [LargeOldFile]
    let checkedCount: Int
    let wasCancelled: Bool
}

struct LargeOldRemovalPlan: Identifiable, Sendable {
    let id = UUID()
    let items: [LargeOldFile]
    let hiddenSelectedCount: Int

    var itemCount: Int { items.count }
    var totalSize: Int64 { items.reduce(0) { $0 + $1.size } }
}

struct LargeOldRemovalReport: Equatable, Sendable {
    let movedCount: Int
    let freedBytes: Int64
    let failedCount: Int
    var failures: [String] = []
    var hasPermissionError: Bool = false
}

enum LargeOldFilesStage: Equatable, Sendable {
    case intro
    case results
    case done(LargeOldRemovalReport)
}

func formatFileAge(_ date: Date?, relativeTo now: Date = Date()) -> String {
    guard let date else { return "—" }
    let seconds = max(0, now.timeIntervalSince(date))
    let days = Int(seconds / 86_400)
    switch days {
    case 0:
        return "today"
    case 1:
        return "yesterday"
    case 2...59:
        return "\(days) days ago"
    case 60...729:
        return "\(days / 30) months ago"
    default:
        return "\(days / 365) years ago"
    }
}

func filterLargeOldFilesByAge(
    _ files: [LargeOldFile],
    oldOnly: Bool,
    now: Date = Date()
) -> [LargeOldFile] {
    guard oldOnly else { return files }
    return files.filter { $0.isOld(relativeTo: now) }
}

func filterAndSortLargeOldFiles(
    _ files: [LargeOldFile],
    kind: LargeFileKind?,
    oldOnly: Bool,
    query: String,
    sort: LargeFileSort,
    now: Date = Date()
) -> [LargeOldFile] {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)

    let filtered = files.filter { file in
        if let kind, file.kind != kind {
            return false
        }
        if oldOnly, !file.isOld(relativeTo: now) {
            return false
        }
        if !trimmed.isEmpty {
            return file.name.localizedStandardContains(trimmed)
                || file.url.displayPath.localizedStandardContains(trimmed)
        }
        return true
    }

    return filtered.sorted { first, second in
        switch sort {
        case .size:
            if first.size != second.size {
                return first.size > second.size
            }
        case .oldest:
            switch (first.lastUsed, second.lastUsed) {
            case let (lhs?, rhs?) where lhs != rhs:
                return lhs < rhs
            case (.some, .none):
                return true
            case (.none, .some):
                return false
            default:
                if first.size != second.size {
                    return first.size > second.size
                }
            }
        case .name:
            break
        }

        let order = first.name.localizedStandardCompare(second.name)
        return order == .orderedSame ? first.url.path < second.url.path : order == .orderedAscending
    }
}
