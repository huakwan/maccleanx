import Foundation

enum HomebrewTab: String, CaseIterable, Identifiable, Sendable {
    case maintenance = "Maintenance"
    case browse = "Browse"
    case taps = "Taps"

    var id: Self { self }

    var symbol: String {
        switch self {
        case .maintenance: "wrench.and.screwdriver"
        case .browse: "square.grid.2x2"
        case .taps: "spigot"
        }
    }
}

struct HomebrewEnvironment: Equatable, Sendable {
    let executablePath: String
    let version: String
    let prefix: String
    let latestVersion: String?

    init(
        executablePath: String,
        version: String,
        prefix: String,
        latestVersion: String? = nil
    ) {
        self.executablePath = executablePath
        self.version = version
        self.prefix = prefix
        self.latestVersion = latestVersion
    }

    var hasNewerVersion: Bool {
        guard let latestVersion else { return false }
        return isNewerHomebrewVersion(latestVersion, than: version)
    }
}

func isNewerHomebrewVersion(_ candidate: String, than current: String) -> Bool {
    let lhs = parseHomebrewVersionComponents(candidate)
    let rhs = parseHomebrewVersionComponents(current)
    guard !lhs.isEmpty, !rhs.isEmpty else { return false }

    let count = max(lhs.count, rhs.count)
    for index in 0..<count {
        let a = index < lhs.count ? lhs[index] : 0
        let b = index < rhs.count ? rhs[index] : 0
        if a != b {
            return a > b
        }
    }
    return false
}

private func parseHomebrewVersionComponents(_ raw: String) -> [Int] {
    var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.hasPrefix("Homebrew ") {
        trimmed = String(trimmed.dropFirst("Homebrew ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
        trimmed = String(trimmed.dropFirst())
    }
    if let suffixIndex = trimmed.firstIndex(where: { $0 == "-" || $0 == "+" }) {
        trimmed = String(trimmed[..<suffixIndex])
    }
    guard !trimmed.isEmpty else { return [] }
    let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
    var components: [Int] = []
    components.reserveCapacity(parts.count)
    for part in parts {
        guard let value = Int(part) else { return [] }
        components.append(value)
    }
    return components
}

enum HomebrewPackageKind: String, CaseIterable, Identifiable, Sendable {
    case formula = "Formula"
    case cask = "Cask"

    var id: Self { self }
}

struct HomebrewOutdatedPackage: Identifiable, Equatable, Sendable {
    let name: String
    let kind: HomebrewPackageKind
    let installedVersion: String
    let currentVersion: String
    let isPinned: Bool

    var id: String { "\(kind.rawValue):\(name)" }
}

struct HomebrewCleanupPreview: Equatable, Sendable {
    let itemCount: Int
    let estimatedReclaimable: String?
    let entries: [String]
}

struct HomebrewDoctorReport: Equatable, Sendable {
    let isHealthy: Bool
    let warnings: [String]
    let rawOutput: String
}

struct HomebrewCommandResult: Equatable, Sendable {
    let command: String
    let exitCode: Int32
    let stdout: String
    let stderr: String

    var isSuccess: Bool { exitCode == 0 }

    var combinedOutput: String {
        [stdout, stderr]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }
}

struct HomebrewCLISession: Identifiable, Equatable, Sendable {
    let id: UUID
    let title: String
    let command: String
    var output: String
    var isRunning: Bool
    var exitCode: Int32?
    var isRefreshingStatus: Bool

    var isFinished: Bool { !isRunning && !isRefreshingStatus }
    var isSuccess: Bool { exitCode == 0 }
}

struct HomebrewCatalogPackage: Identifiable, Equatable, Hashable, Sendable {
    let name: String
    let displayName: String
    let kind: HomebrewPackageKind
    let version: String
    let summary: String
    let homepage: String?
    let tap: String
    var isInstalled: Bool
    let isDeprecated: Bool

    var id: String { "\(kind.rawValue):\(name)" }
}

struct HomebrewTap: Identifiable, Equatable, Sendable {
    let name: String
    let user: String
    let repo: String
    let path: String
    let remoteURL: String?
    let isOfficial: Bool
    let formulaCount: Int
    let caskCount: Int
    let formulaNames: [String]
    let caskTokens: [String]

    var id: String { name }
    var totalPackages: Int { formulaCount + caskCount }
}

enum HomebrewBrowseFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "All"
    case installed = "Installed"
    case formulae = "Formulae"
    case casks = "Casks"

    var id: Self { self }
}

struct HomebrewStatusSnapshot: Equatable, Sendable {
    let environment: HomebrewEnvironment?
    let installedFormulae: Set<String>
    let installedCasks: Set<String>
    let outdated: [HomebrewOutdatedPackage]
    let taps: [HomebrewTap]
    let cleanupPreview: HomebrewCleanupPreview?

    static let missing = HomebrewStatusSnapshot(
        environment: nil,
        installedFormulae: [],
        installedCasks: [],
        outdated: [],
        taps: [],
        cleanupPreview: nil
    )
}

struct HomebrewCleanupConfirmation: Identifiable, Equatable, Sendable {
    let id = UUID()
    let pruneAll: Bool
    let preview: HomebrewCleanupPreview?
}

func validateHomebrewPackageName(_ raw: String) -> String? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty,
          !trimmed.hasPrefix("-"),
          !trimmed.contains("..") else {
        return nil
    }
    let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._+@/-")
    guard trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
        return nil
    }
    return trimmed
}

func validateHomebrewTapName(_ raw: String) -> String? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let segments = trimmed.split(separator: "/", omittingEmptySubsequences: false)
    guard segments.count == 2 else { return nil }

    let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-")
    for segment in segments {
        guard !segment.isEmpty,
              !segment.hasPrefix("-"),
              !segment.hasPrefix("."),
              segment.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            return nil
        }
    }
    return trimmed
}

func filterHomebrewPackages(
    _ packages: [HomebrewCatalogPackage],
    query: String,
    filter: HomebrewBrowseFilter
) -> [HomebrewCatalogPackage] {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

    let filtered = packages.filter { package in
        switch filter {
        case .all:
            break
        case .installed:
            guard package.isInstalled else { return false }
        case .formulae:
            guard package.kind == .formula else { return false }
        case .casks:
            guard package.kind == .cask else { return false }
        }

        guard !trimmed.isEmpty else { return true }
        return package.name.localizedStandardContains(trimmed) ||
            package.displayName.localizedStandardContains(trimmed) ||
            package.summary.localizedStandardContains(trimmed) ||
            package.tap.localizedStandardContains(trimmed)
    }

    return filtered.sorted { lhs, rhs in
        if !trimmed.isEmpty {
            let lhsExact = lhs.name.lowercased() == trimmed || lhs.displayName.lowercased() == trimmed
            let rhsExact = rhs.name.lowercased() == trimmed || rhs.displayName.lowercased() == trimmed
            if lhsExact != rhsExact {
                return lhsExact
            }

            let lhsPrefix = lhs.name.lowercased().hasPrefix(trimmed) || lhs.displayName.lowercased().hasPrefix(trimmed)
            let rhsPrefix = rhs.name.lowercased().hasPrefix(trimmed) || rhs.displayName.lowercased().hasPrefix(trimmed)
            if lhsPrefix != rhsPrefix {
                return lhsPrefix
            }
        }

        if lhs.isInstalled != rhs.isInstalled {
            return lhs.isInstalled
        }

        let order = lhs.name.localizedStandardCompare(rhs.name)
        if order != .orderedSame {
            return order == .orderedAscending
        }
        return lhs.kind.rawValue < rhs.kind.rawValue
    }
}

func filterHomebrewTaps(_ taps: [HomebrewTap], query: String) -> [HomebrewTap] {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    let filtered: [HomebrewTap]
    if trimmed.isEmpty {
        filtered = taps
    } else {
        filtered = taps.filter { tap in
            tap.name.localizedStandardContains(trimmed) ||
                tap.user.localizedStandardContains(trimmed) ||
                tap.repo.localizedStandardContains(trimmed) ||
                tap.formulaNames.contains { $0.localizedStandardContains(trimmed) } ||
                tap.caskTokens.contains { $0.localizedStandardContains(trimmed) }
        }
    }

    return filtered.sorted { lhs, rhs in
        if lhs.isOfficial != rhs.isOfficial {
            return lhs.isOfficial
        }
        return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
    }
}
