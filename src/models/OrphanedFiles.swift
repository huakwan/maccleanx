import Foundation

enum OrphanedConfidence: String, Hashable, Sendable, Comparable {
    case likely
    case needsReview

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs == .likely && rhs == .needsReview
    }
}

struct OrphanedFile: Identifiable, Hashable, Sendable {
    let url: URL
    let name: String
    let location: String
    let size: Int64
    let identity: FileIdentity
    var confidence: OrphanedConfidence = .likely
    var isSelected: Bool = false

    var id: URL { url }
}

enum OrphanedScanOutcome: Equatable, Sendable {
    case completed([OrphanedFile])
    case failed(String)
}

struct OrphanedRemovalPlan: Identifiable, Sendable {
    let id = UUID()
    let items: [OrphanedFile]

    var itemCount: Int { items.count }
    var totalSize: Int64 { items.reduce(0) { $0 + $1.size } }
}

struct OrphanedRemovalReport: Equatable, Sendable {
    let movedCount: Int
    let freedBytes: Int64
    let failedCount: Int
    var failures: [String] = []
    var hasPermissionError: Bool = false
}

enum OrphanedStage: Equatable, Sendable {
    case intro
    case results
    case done(OrphanedRemovalReport)
    case error(String)
}

func filterOrphanedFiles(_ items: [OrphanedFile], matching query: String) -> [OrphanedFile] {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return items }
    return items.filter {
        $0.name.localizedStandardContains(trimmed) ||
            $0.location.localizedStandardContains(trimmed) ||
            $0.url.displayPath.localizedStandardContains(trimmed)
    }
}
