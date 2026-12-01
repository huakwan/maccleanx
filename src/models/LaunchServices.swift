import Foundation

/// Kind of launchd or embedded service item.
enum LaunchServiceType: String, CaseIterable, Hashable, Sendable {
    case agent = "Launch Agent"
    case daemon = "Launch Daemon"
    case xpcService = "XPC Service"

    var symbol: String {
        switch self {
        case .agent: "person.circle"
        case .daemon: "gearshape.circle"
        case .xpcService: "network"
        }
    }
}

/// Ownership / installation scope of a launch service item.
enum LaunchServiceScope: String, CaseIterable, Hashable, Sendable {
    case user = "User Agent"
    case global = "Global Agent"
    case systemDaemon = "System Daemon"
    case appBundle = "App Bundle"
    case runtimeOnly = "Runtime Only"
}

/// Live runtime status parsed from `launchctl list`.
enum LaunchServiceRuntimeStatus: Hashable, Sendable {
    case running(pid: Int)
    case loaded
    case error(exitCode: Int)
    case notLoaded

    var isLoaded: Bool {
        switch self {
        case .notLoaded: false
        case .running, .loaded, .error: true
        }
    }

    var isRunning: Bool {
        if case .running = self { return true }
        return false
    }

    var pid: Int? {
        if case .running(let pid) = self { return pid }
        return nil
    }

    var displayText: String {
        switch self {
        case .running: "Running"
        case .loaded: "Loaded"
        case .error(let code): "Error (Exit \(code))"
        case .notLoaded: "Not Loaded"
        }
    }

    var sortPriority: Int {
        switch self {
        case .running: 0
        case .error: 1
        case .loaded: 2
        case .notLoaded: 3
        }
    }
}

/// Supported `launchctl` lifecycle operations for user agents.
enum LaunchServiceAction: String, Hashable, Sendable {
    case start
    case stop
    case restart

    var title: String {
        switch self {
        case .start: "Start"
        case .stop: "Stop"
        case .restart: "Restart"
        }
    }
}

/// Filter options for the Launch Services list.
enum LaunchServiceFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "All"
    case orphaned = "Orphaned"
    case running = "Running"
    case loaded = "Loaded"
    case notLoaded = "Not Loaded"
    case agents = "Agents"
    case daemons = "Daemons"
    case appServices = "App Services"

    var id: Self { self }
}

/// Represents a launch agent, daemon, embedded bundle service, or runtime-only launchd entry.
struct LaunchServiceItem: Identifiable, Hashable, Sendable {
    let id: String
    let label: String
    let plistURL: URL?
    let identity: FileIdentity?
    let type: LaunchServiceType
    let scope: LaunchServiceScope
    let status: LaunchServiceRuntimeStatus
    let programPath: String?
    let runAtLoad: Bool
    let keepAlive: Bool
    let isOrphaned: Bool
    let bundleURL: URL?
    let embeddedPlistURLs: [URL]
    var isSelected: Bool = false

    var canRemoveToTrash: Bool {
        plistURL != nil && identity != nil && (scope == .user || scope == .global || scope == .systemDaemon)
    }

    var canControlLifecycle: Bool {
        scope == .user && plistURL != nil
    }

    var canStart: Bool {
        canControlLifecycle && !status.isLoaded
    }

    var canStop: Bool {
        canControlLifecycle && status.isLoaded
    }

    var canRestart: Bool {
        canControlLifecycle && status.isLoaded
    }

    var displayPath: String {
        plistURL?.displayPath ?? "Runtime Only"
    }
}

/// Result of executing a single `launchctl` lifecycle action.
struct LaunchServiceActionResult: Equatable, Sendable {
    let label: String
    let action: LaunchServiceAction
    let succeeded: Bool
    let message: String
}

/// Confirmed batch removal plan for moving launchd plists to Trash.
struct LaunchServiceRemovalPlan: Identifiable, Sendable {
    let id = UUID()
    let items: [LaunchServiceItem]

    var itemCount: Int { items.count }
    var orphanedCount: Int { items.filter(\.isOrphaned).count }
    var activeAppCount: Int { items.filter { !$0.isOrphaned }.count }
    var systemScopeCount: Int { items.filter { $0.scope == .global || $0.scope == .systemDaemon }.count }
}

/// Summary report produced after moving launchd plists to Trash.
struct LaunchServiceRemovalReport: Equatable, Sendable {
    let removedCount: Int
    let removedIDs: Set<String>
    let systemItemRemoved: Bool
    var failures: [String] = []
    var hasPermissionError: Bool = false

    var failedCount: Int { failures.count }
}

/// Presentation stage for the Launch Services workspace.
enum LaunchServicesStage: Equatable, Sendable {
    case results
    case done(LaunchServiceRemovalReport)
}

/// Filters launch services by category/state and free-text query.
func filterLaunchServices(
    _ items: [LaunchServiceItem],
    filter: LaunchServiceFilter,
    search: String
) -> [LaunchServiceItem] {
    let byFilter: [LaunchServiceItem]
    switch filter {
    case .all:
        byFilter = items
    case .orphaned:
        byFilter = items.filter(\.isOrphaned)
    case .running:
        byFilter = items.filter { $0.status.isRunning }
    case .loaded:
        byFilter = items.filter { $0.status.isLoaded }
    case .notLoaded:
        byFilter = items.filter { !$0.status.isLoaded }
    case .agents:
        byFilter = items.filter { $0.type == .agent }
    case .daemons:
        byFilter = items.filter { $0.type == .daemon }
    case .appServices:
        byFilter = items.filter { $0.scope == .appBundle || $0.type == .xpcService || !$0.embeddedPlistURLs.isEmpty }
    }

    let trimmed = search.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return byFilter }

    return byFilter.filter { item in
        item.label.localizedStandardContains(trimmed)
            || item.displayPath.localizedStandardContains(trimmed)
            || (item.programPath?.localizedStandardContains(trimmed) ?? false)
            || (item.bundleURL?.displayPath.localizedStandardContains(trimmed) ?? false)
            || item.embeddedPlistURLs.contains { $0.displayPath.localizedStandardContains(trimmed) }
    }
}
