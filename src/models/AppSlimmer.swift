import Foundation

enum SlimArchitecture: String, Equatable, Sendable {
    case arm64
    case x86_64

    static var current: SlimArchitecture {
        #if arch(arm64)
        .arm64
        #else
        .x86_64
        #endif
    }

    var cpuType: UInt32 {
        switch self {
        case .arm64: 0x0100_000C
        case .x86_64: 0x0100_0007
        }
    }

    var displayName: String {
        switch self {
        case .arm64: "Apple Silicon (arm64)"
        case .x86_64: "Intel (x86_64)"
        }
    }

    var removedArchitectureName: String {
        switch self {
        case .arm64: "Intel (x86_64)"
        case .x86_64: "Apple Silicon (arm64)"
        }
    }
}

struct SlimmableBinary: Identifiable, Equatable, Sendable {
    var id: URL { url }
    let url: URL
    let relativePath: String
    let identity: FileIdentity
    let originalSize: Int64
    let targetSliceOffset: UInt64
    let targetSliceSize: UInt64

    var estimatedSavings: Int64 {
        max(0, originalSize - Int64(targetSliceSize))
    }
}

struct SlimmableApplication: Identifiable, Sendable {
    var id: URL { url }
    let url: URL
    let name: String
    let bundleID: String
    let version: String
    let identity: FileIdentity
    let bundleSize: Int64
    let binaries: [SlimmableBinary]
    let isRunning: Bool
    var isSelected: Bool = false

    var binaryCount: Int { binaries.count }
    var estimatedSavings: Int64 { binaries.reduce(0) { $0 + $1.estimatedSavings } }
    var estimatedSizeAfter: Int64 { max(0, bundleSize - estimatedSavings) }
    var savingsPercentage: Int {
        bundleSize > 0 ? Int((Double(estimatedSavings) / Double(bundleSize)) * 100) : 0
    }
}

struct AppSlimPlan: Identifiable, Sendable {
    let id = UUID()
    let apps: [SlimmableApplication]

    var appCount: Int { apps.count }
    var binaryCount: Int { apps.reduce(0) { $0 + $1.binaryCount } }
    var estimatedSavings: Int64 { apps.reduce(0) { $0 + $1.estimatedSavings } }
    var runningApps: [SlimmableApplication] { apps.filter(\.isRunning) }
}

struct AppSlimReport: Identifiable, Equatable, Sendable {
    let id = UUID()
    var slimmedApps = 0
    var slimmedBinaries = 0
    var freedBytes: Int64 = 0
    var slimmedAppURLs: Set<URL> = []
    var rolledBackApps: [String] = []
    var failures: [String] = []

    var hasIssues: Bool { !rolledBackApps.isEmpty || !failures.isEmpty }
}

enum AppSlimmerStage: Equatable, Sendable {
    case results
    case done(AppSlimReport)
}
