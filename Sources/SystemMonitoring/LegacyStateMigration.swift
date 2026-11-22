import Foundation

public enum LegacyStateMigration {
    public static let legacyName = "GoodTouchBar"
    public static let currentName = "GoodBar"
    public static let legacyBundleID = "io.github.yihuirui.goodtouchbar"
    public static let currentBundleID = "io.github.yihuirui.goodbar"
    public static let defaultsMarkerKey = "legacyDefaultsMigrated"

    @discardableResult
    public static func migrateDefaults(
        legacyValues: [String: Any]? = UserDefaults.standard.persistentDomain(forName: legacyBundleID),
        into defaults: UserDefaults = .standard
    ) -> Int {
        guard let legacyValues, !legacyValues.isEmpty, !defaults.bool(forKey: defaultsMarkerKey) else { return 0 }
        var copied = 0
        for (key, value) in legacyValues {
            let currentKey = key.replacingOccurrences(of: legacyBundleID, with: currentBundleID)
            guard defaults.object(forKey: currentKey) == nil else { continue }
            defaults.set(value, forKey: currentKey)
            copied += 1
        }
        defaults.set(true, forKey: defaultsMarkerKey)
        return copied
    }

    @discardableResult
    public static func run(libraryDirectory: URL? = nil, fileManager: FileManager = .default) -> [String] {
        let library = libraryDirectory
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library", isDirectory: true)
        var moved: [String] = []
        for parent in ["Application Support", "Logs"] {
            let base = library.appendingPathComponent(parent, isDirectory: true)
            moved += migrate(
                from: base.appendingPathComponent(legacyName, isDirectory: true),
                to: base.appendingPathComponent(currentName, isDirectory: true),
                fileManager: fileManager
            )
        }
        return moved
    }

    private static func migrate(from legacy: URL, to current: URL, fileManager: FileManager) -> [String] {
        guard isPlainDirectory(legacy, fileManager: fileManager) else { return [] }
        guard fileManager.fileExists(atPath: current.path) else {
            do {
                try fileManager.moveItem(at: legacy, to: current)
                return [current.lastPathComponent]
            } catch {
                return []
            }
        }
        guard isPlainDirectory(current, fileManager: fileManager),
              let children = try? fileManager.contentsOfDirectory(atPath: legacy.path) else { return [] }
        var moved: [String] = []
        for child in children {
            let source = legacy.appendingPathComponent(child)
            let destination = current.appendingPathComponent(child)
            guard !fileManager.fileExists(atPath: destination.path) else { continue }
            if (try? fileManager.moveItem(at: source, to: destination)) != nil { moved.append(child) }
        }
        if (try? fileManager.contentsOfDirectory(atPath: legacy.path))?.isEmpty == true {
            try? fileManager.removeItem(at: legacy)
        }
        return moved
    }

    private static func isPlainDirectory(_ url: URL, fileManager: FileManager) -> Bool {
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeDirectory else { return false }
        return true
    }
}
