import Foundation

struct InstalledApplication: Identifiable, Sendable {
    var id: URL { url }
    let url: URL
    let name: String
    let bundleID: String
    let version: String
    let size: Int64
    let identity: FileIdentity
    let relatedFiles: [RelatedFile]
    let sharesSupportFiles: Bool
    let isRunning: Bool
    var chromeProfiles: [ChromeProfile] = []

    var relatedSize: Int64 { relatedFiles.reduce(0) { $0 + $1.size } }
    var totalSize: Int64 { size + relatedSize }
    var hasIncompleteRelatedSizes: Bool { relatedFiles.contains { !$0.canSelect } }
}

struct ChromeProfile: Identifiable, Sendable {
    let name: String
    let data: RelatedFile
    let cache: RelatedFile?

    var id: URL { data.url }
    var files: [RelatedFile] { [cache, data].compactMap { $0 } }
    var size: Int64 { files.reduce(0) { $0 + $1.size } }
    var canSelect: Bool { files.allSatisfy(\.canSelect) }
}

struct RelatedFile: Identifiable, Sendable {
    var id: URL { url }
    let url: URL
    let kind: Kind
    let size: Int64
    let identity: FileIdentity
    var readStatus: ReadStatus = .complete

    var canSelect: Bool { readStatus == .complete }

    enum ReadStatus: Equatable, Sendable {
        case complete
        case permissionDenied
        case incomplete
    }

    enum Kind: String, Sendable {
        case cache = "Cache"
        case logs = "Logs"
        case preferences = "Preferences"
        case configuration = "Configuration"
        case support = "Application Support"
        case applicationScripts = "Application Scripts"
        case container = "Container"
        case savedState = "Saved State"
        case recentDocuments = "Recent Documents"
        case webData = "Web Data"
        case browserProfile = "Browser Profiles"
        case namedSupport = "Application Support · Name match"
        case namedLogs = "Logs · Name match"
    }
}

struct RemovalPlan: Identifiable, Sendable {
    let id = UUID()
    let items: [Item]

    struct Item: Sendable {
        enum Scope: Sendable {
            case application
            case relatedFiles
            case profile(ChromeProfile)
        }

        let app: InstalledApplication
        let relatedFiles: [RelatedFile]
        var scope: Scope = .application

        var removesApp: Bool {
            if case .application = scope { return true }
            return false
        }

        var profile: ChromeProfile? {
            if case .profile(let profile) = scope { return profile }
            return nil
        }

        var size: Int64 {
            (removesApp ? app.size : 0) + relatedFiles.reduce(0) { $0 + $1.size }
        }
    }

    var appCount: Int { items.filter(\.removesApp).count }
    var fileCount: Int { items.reduce(0) { $0 + $1.relatedFiles.count } }
    var size: Int64 { items.reduce(0) { $0 + $1.size } }
    var profileOnly: Bool { !items.isEmpty && items.allSatisfy { $0.profile != nil } }
}

struct RemovalReport: Identifiable, Sendable {
    let id = UUID()
    var profileOnly = false
    var movedApps = 0
    var movedRelatedFiles = 0
    var failures: [String] = []
}
