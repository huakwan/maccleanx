import Foundation

struct ApplicationSelection {
    enum Coverage: Equatable {
        case none
        case filesOnly
        case application
    }

    private var includesApp = false
    private var fileIDs: Set<URL> = []

    var coverage: Coverage {
        if includesApp { return .application }
        return fileIDs.isEmpty ? .none : .filesOnly
    }

    mutating func toggleApplication(_ app: InstalledApplication) {
        includesApp.toggle()
        fileIDs = includesApp ? Set(app.relatedFiles.filter(\.canSelect).map(\.id)) : []
    }

    func contains(_ file: RelatedFile) -> Bool {
        file.canSelect && fileIDs.contains(file.id)
    }

    mutating func set(_ file: RelatedFile, selected: Bool) {
        guard file.canSelect else { return }
        if selected {
            fileIDs.insert(file.id)
        } else {
            fileIDs.remove(file.id)
        }
    }

    func removalItem(for app: InstalledApplication) -> RemovalPlan.Item? {
        let files = app.relatedFiles.filter(contains)
        guard includesApp || !files.isEmpty else { return nil }
        return RemovalPlan.Item(app: app, relatedFiles: files, scope: includesApp ? .application : .relatedFiles)
    }
}
