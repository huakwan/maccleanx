import Foundation

enum JunkCategoryID: String, CaseIterable, Identifiable, Hashable, Sendable {
    case userCaches
    case logs
    case orphanedFiles
    case developerCaches
    case mlModelCaches
    case xcodeJunk
    case mailAttachments
    case trash

    var id: Self { self }

    var title: String {
        switch self {
        case .userCaches: "User Cache Files"
        case .logs: "User Log Files"
        case .orphanedFiles: "Orphaned Files"
        case .developerCaches: "Developer Caches"
        case .mlModelCaches: "ML Model Caches"
        case .xcodeJunk: "Xcode Junk"
        case .mailAttachments: "Mail Attachments"
        case .trash: "Trash"
        }
    }

    var detail: String {
        switch self {
        case .userCaches: "Temporary files apps rebuild on their own"
        case .logs: "Activity and crash logs"
        case .orphanedFiles: "Leftover support files, preferences, and containers from uninstalled apps"
        case .developerCaches: "npm and Gradle download caches"
        case .mlModelCaches: "Hugging Face & PyTorch downloads — re-downloaded when needed"
        case .xcodeJunk: "DerivedData, old device support, simulator caches"
        case .mailAttachments: "Attachments Mail saved on this Mac"
        case .trash: "Everything in your Trash"
        }
    }

    var symbol: String {
        switch self {
        case .userCaches: "sparkles"
        case .logs: "doc.text"
        case .orphanedFiles: "folder.badge.questionmark"
        case .developerCaches: "terminal"
        case .mlModelCaches: "brain"
        case .xcodeJunk: "hammer"
        case .mailAttachments: "envelope"
        case .trash: "trash"
        }
    }

    var relativeRoots: [String] {
        switch self {
        case .userCaches: ["Library/Caches"]
        case .logs: ["Library/Logs"]
        case .xcodeJunk: [
            "Library/Developer/Xcode/DerivedData",
            "Library/Developer/Xcode/iOS DeviceSupport",
            "Library/Developer/CoreSimulator/Caches"
        ]
        case .developerCaches: [".npm/_cacache", ".gradle/caches"]
        case .mlModelCaches: [".cache/huggingface", ".cache/torch"]
        case .mailAttachments: ["Library/Containers/com.apple.mail/Data/Library/Mail Downloads"]
        case .orphanedFiles: [
            "Library/Application Scripts",
            "Library/Application Support",
            "Library/Application Support/Caches",
            "Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments",
            "Library/Containers",
            "Library/HTTPStorages",
            "Library/Internet Plug-Ins",
            "Library/LaunchAgents",
            "Library/Preferences",
            "Library/PreferencePanes",
            "Library/Preferences/ByHost",
            "Library/Saved Application State",
            "Library/WebKit"
        ]
        case .trash: [".Trash"]
        }
    }

    var defaultSelected: Bool {
        switch self {
        case .userCaches, .logs, .xcodeJunk, .developerCaches, .trash:
            true
        case .mlModelCaches, .mailAttachments, .orphanedFiles:
            false
        }
    }
}

enum JunkSelectionState: Equatable, Sendable {
    case none
    case mixed
    case all
}

struct JunkItem: Identifiable, Hashable, Sendable {
    let url: URL
    let name: String
    let size: Int64
    let identity: FileIdentity
    let isInUse: Bool
    var isSelected: Bool

    var id: URL { url }
}

struct JunkCategory: Identifiable, Hashable, Sendable {
    let id: JunkCategoryID
    var items: [JunkItem]

    var totalSize: Int64 {
        items.reduce(0) { $0 + $1.size }
    }

    var selectedSize: Int64 {
        items.filter(\.isSelected).reduce(0) { $0 + $1.size }
    }

    var selectedCount: Int {
        items.filter(\.isSelected).count
    }

    var hasInUseItems: Bool {
        items.contains(where: \.isInUse)
    }

    var selectionState: JunkSelectionState {
        let count = selectedCount
        if count == 0 {
            return .none
        } else if count == items.count {
            return .all
        } else {
            return .mixed
        }
    }
}

struct JunkCleanPlan: Identifiable, Sendable {
    let id = UUID()
    let items: [JunkItem]
    let trashItemCount: Int

    var totalSize: Int64 {
        items.reduce(0) { $0 + $1.size }
    }

    var itemCount: Int {
        items.count
    }
}

struct JunkCleanReport: Equatable, Sendable {
    let freedBytes: Int64
    let cleanedCount: Int
    let failedCount: Int
}

enum JunkStage: Equatable, Sendable {
    case intro
    case results
    case done(JunkCleanReport)
}
