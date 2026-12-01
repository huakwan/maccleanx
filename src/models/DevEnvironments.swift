import Foundation

enum DevEnvironmentID: String, CaseIterable, Identifiable, Hashable, Sendable {
    case androidStudio
    case cargo
    case carthage
    case cocoaPods
    case composer
    case conda
    case cursor
    case deno
    case goModules
    case gradle
    case haskellStack
    case intellijIDEA
    case maven
    case nix
    case npm
    case pip
    case poetry
    case pub
    case pyenv
    case rubyGems
    case swift
    case uv
    case vsCode
    case xcode
    case yarn
    case zed

    var id: Self { self }

    var title: String {
        switch self {
        case .androidStudio: "Android Studio"
        case .cargo: "Cargo"
        case .carthage: "Carthage"
        case .cocoaPods: "CocoaPods"
        case .composer: "Composer"
        case .conda: "Conda"
        case .cursor: "Cursor"
        case .deno: "Deno"
        case .goModules: "Go Modules"
        case .gradle: "Gradle"
        case .haskellStack: "Haskell Stack"
        case .intellijIDEA: "IntelliJ IDEA"
        case .maven: "Maven"
        case .nix: "Nix"
        case .npm: "Npm"
        case .pip: "Pip"
        case .poetry: "Poetry"
        case .pub: "Pub"
        case .pyenv: "Pyenv"
        case .rubyGems: "Ruby Gems"
        case .swift: "Swift"
        case .uv: "Uv"
        case .vsCode: "VS Code"
        case .xcode: "Xcode"
        case .yarn: "Yarn"
        case .zed: "Zed"
        }
    }

    var symbol: String {
        switch self {
        case .androidStudio: "cpu"
        case .cargo: "shippingbox"
        case .carthage: "cube"
        case .cocoaPods: "tray.full"
        case .composer: "music.note.list"
        case .conda: "square.stack.3d.up"
        case .cursor: "chevron.left.forwardslash.chevron.right"
        case .deno: "bolt.horizontal"
        case .goModules: "cube.transparent"
        case .gradle: "gearshape.2"
        case .haskellStack: "function"
        case .intellijIDEA: "sparkles.rectangle.stack"
        case .maven: "building.columns"
        case .nix: "snowflake"
        case .npm: "shippingbox.fill"
        case .pip: "puzzlepiece.extension"
        case .poetry: "book.closed"
        case .pub: "paperplane"
        case .pyenv: "terminal"
        case .rubyGems: "suit.diamond"
        case .swift: "swift"
        case .uv: "bolt"
        case .vsCode: "chevron.left.forwardslash.chevron.right"
        case .xcode: "hammer"
        case .yarn: "link"
        case .zed: "bolt.square"
        }
    }

    var supportsWorkspaceCleaner: Bool {
        self == .vsCode || self == .cursor
    }

    var supportsPipCleaner: Bool {
        self == .pip
    }

    var pathPatterns: [String] {
        switch self {
        case .androidStudio:
            [
                "~/.android/",
                "~/Library/Application Support/Google/AndroidStudio*/",
                "~/Library/Logs/AndroidStudio/",
                "~/Library/Caches/Google/AndroidStudio*/"
            ]
        case .cargo:
            [
                "~/.cargo/",
                "~/.cargo/git/",
                "~/.cargo/registry/"
            ]
        case .carthage:
            [
                "~/Carthage/",
                "~/Library/Caches/org.carthage.CarthageKit/"
            ]
        case .cocoaPods:
            [
                "~/Library/Caches/CocoaPods/",
                "~/.cocoapods/repos/"
            ]
        case .composer:
            [
                "~/.composer/cache/"
            ]
        case .conda:
            [
                "~/.conda/",
                "~/anaconda3/",
                "~/miniconda3/"
            ]
        case .cursor:
            [
                "~/Library/Application Support/Cursor/",
                "~/Library/Application Support/Cursor/Cache",
                "~/Library/Application Support/Cursor/GPUCache",
                "~/Library/Application Support/Cursor/CachedConfigurations",
                "~/Library/Application Support/Cursor/CachedData",
                "~/Library/Application Support/Cursor/CachedExtensionVSIXs",
                "~/Library/Application Support/Cursor/CachedExtensions",
                "~/Library/Application Support/Cursor/CachedProfilesData",
                "~/Library/Application Support/Cursor/Code Cache",
                "~/Library/Application Support/Cursor/User",
                "~/.cursor/",
                "~/.cursor/extensions/"
            ]
        case .deno:
            [
                "~/Library/Caches/deno"
            ]
        case .goModules:
            [
                "~/go/bin/",
                "~/go/pkg/mod/"
            ]
        case .gradle:
            [
                "~/.gradle/caches/",
                "~/.gradle/wrapper/"
            ]
        case .haskellStack:
            [
                "~/.stack/",
                "~/.stack/global-project/",
                "~/.stack/snapshots/"
            ]
        case .intellijIDEA:
            [
                "~/Library/Application Support/JetBrains/",
                "~/Library/Caches/JetBrains/",
                "~/Library/Logs/JetBrains/"
            ]
        case .maven:
            [
                "~/.m2/"
            ]
        case .nix:
            [
                "/nix/store/",
                "~/.cache/nix/"
            ]
        case .npm:
            [
                "/usr/local/lib/node_modules/",
                "~/.nvm/versions/node/*/",
                "~/.npm/",
                "~/.nvm/",
                "~/Library/pnpm/store",
                "~/.bun/install/cache"
            ]
        case .pip:
            [
                "~/Library/Caches/pip/"
            ]
        case .poetry:
            [
                "~/Library/Caches/pypoetry/",
                "~/Library/Application Support/pypoetry/"
            ]
        case .pub:
            [
                "~/.pub-cache/",
                "~/Library/Caches/flutter_engine/"
            ]
        case .pyenv:
            [
                "~/.pyenv/",
                "~/.pyenv/cache/"
            ]
        case .rubyGems:
            [
                "~/.gem/",
                "~/.gem/ruby/*/"
            ]
        case .swift:
            [
                "~/.swiftpm/"
            ]
        case .uv:
            [
                "~/.cache/uv/",
                "~/.config/uv/",
                "~/.local/share/uv/"
            ]
        case .vsCode:
            [
                "~/Library/Application Support/Code/",
                "~/Library/Application Support/Code/Cache",
                "~/Library/Application Support/Code/GPUCache",
                "~/Library/Application Support/Code/CachedConfigurations",
                "~/Library/Application Support/Code/CachedData",
                "~/Library/Application Support/Code/CachedExtensionVSIXs",
                "~/Library/Application Support/Code/CachedExtensions",
                "~/Library/Application Support/Code/CachedProfilesData",
                "~/Library/Application Support/Code/Code Cache",
                "~/Library/Application Support/Code/User",
                "~/.vscode/",
                "~/.vscode/extensions/",
                "~/.vscode/cli/"
            ]
        case .xcode:
            [
                "~/Library/Caches/com.apple.dt.xcodebuild/",
                "~/Library/Caches/com.apple.dt.Xcode.sourcecontrol.Git/",
                "~/Library/Developer/CoreSimulator/Devices/",
                "~/Library/Developer/DeveloperDiskImages/",
                "~/Library/Developer/Xcode/Archives/",
                "~/Library/Developer/Xcode/DerivedData/",
                "~/Library/Developer/Xcode/DocumentationCache/",
                "~/Library/Developer/Xcode/iOS DeviceSupport/",
                "~/Library/Developer/Xcode/tvOS DeviceSupport/",
                "~/Library/Developer/Xcode/watchOS DeviceSupport/",
                "~/Library/Developer/Xcode/macOS DeviceSupport/",
                "~/Library/Developer/Xcode/UserData/"
            ]
        case .yarn:
            [
                "~/.cache/yarn/",
                "~/.yarn-cache/",
                "~/.yarn/global/"
            ]
        case .zed:
            [
                "~/.config/zed/",
                "~/Library/Caches/Zed/",
                "~/Library/Application Support/Zed/",
                "~/Library/Application Support/Zed/node/cache/"
            ]
        }
    }
}

enum DevEnvironmentSelectionState: Equatable, Sendable {
    case none
    case mixed
    case all
}

struct DevEnvironmentPathItem: Identifiable, Hashable, Sendable {
    let url: URL
    let environmentID: DevEnvironmentID
    let size: Int64
    let isDirectory: Bool
    let isEmptyDirectory: Bool
    let identity: FileIdentity
    var isSelected: Bool = false

    var id: URL { url }
}

struct DevEnvironmentGroup: Identifiable, Hashable, Sendable {
    let id: DevEnvironmentID
    var items: [DevEnvironmentPathItem]

    var totalSize: Int64 {
        items.reduce(0) { $0 + $1.size }
    }

    var selectedSize: Int64 {
        items.filter(\.isSelected).reduce(0) { $0 + $1.size }
    }

    var selectedCount: Int {
        items.filter(\.isSelected).count
    }

    var selectionState: DevEnvironmentSelectionState {
        let count = selectedCount
        if count == 0 || items.isEmpty {
            return .none
        } else if count == items.count {
            return .all
        } else {
            return .mixed
        }
    }
}

enum DevEnvironmentRemovalMode: String, CaseIterable, Sendable {
    case moveFolderToTrash = "Move to Trash"
    case emptyContentsToTrash = "Empty Contents"
}

struct DevEnvironmentRemovalPlan: Identifiable, Sendable {
    let id = UUID()
    let items: [DevEnvironmentPathItem]
    let mode: DevEnvironmentRemovalMode

    var itemCount: Int { items.count }
    var totalSize: Int64 { items.reduce(0) { $0 + $1.size } }
}

struct DevEnvironmentRemovalReport: Equatable, Sendable {
    let movedCount: Int
    let freedBytes: Int64
    let failedCount: Int
    var failures: [String] = []
    var hasPermissionError: Bool = false
}

enum DevEnvironmentStage: Equatable, Sendable {
    case results
    case done(DevEnvironmentRemovalReport)
}

struct OrphanedIDEWorkspace: Identifiable, Hashable, Sendable {
    let url: URL
    let environmentID: DevEnvironmentID
    let storageName: String
    let missingProjectPath: String
    let size: Int64
    let identity: FileIdentity

    var id: URL { url }
}

struct OrphanedWorkspaceRemovalPlan: Identifiable, Sendable {
    let id = UUID()
    let ideTitle: String
    let workspaces: [OrphanedIDEWorkspace]

    var itemCount: Int { workspaces.count }
    var totalSize: Int64 { workspaces.reduce(0) { $0 + $1.size } }
}

struct PipPackageInfo: Identifiable, Hashable, Sendable {
    let name: String
    let version: String
    var sizeBytes: Int64?
    var isSelected: Bool = false

    var id: String { name.lowercased() }
}

struct PipUninstallPlan: Identifiable, Sendable {
    let id = UUID()
    let pythonPath: String
    let packages: [PipPackageInfo]
}

struct PipCommandResult: Equatable, Sendable {
    let exitCode: Int32
    let stdout: String
    let stderr: String

    var succeeded: Bool { exitCode == 0 }
}

enum DevEnvironmentFocus: Hashable, Sendable {
    case all
    case environment(DevEnvironmentID)
}
