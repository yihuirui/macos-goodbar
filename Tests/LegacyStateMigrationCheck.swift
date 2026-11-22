import Foundation
import SystemMonitoring

@main struct LegacyStateMigrationChecks {
    static func main() throws {
        var count = 0
        func check(_ condition: Bool, _ label: String) { precondition(condition, label); count += 1; print("PASS: " + label) }
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent("goodbar-migration-" + UUID().uuidString)
        defer { try? fileManager.removeItem(at: root) }

        func write(_ url: URL, _ text: String) throws {
            try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

        let library = root.appendingPathComponent("Library")
        let support = library.appendingPathComponent("Application Support")
        let logs = library.appendingPathComponent("Logs")
        try write(support.appendingPathComponent("GoodTouchBar/plugins.json"), "legacy-plugins")
        try write(support.appendingPathComponent("GoodTouchBar/FanControl/note.txt"), "legacy-fan")
        try write(logs.appendingPathComponent("GoodTouchBar/touchbar-events.jsonl"), "legacy-log")

        let moved = LegacyStateMigration.run(libraryDirectory: library)
        check(moved.count == 2, "both legacy directories move to the new name")
        check(read(support.appendingPathComponent("GoodBar/plugins.json")) == "legacy-plugins", "settings keep their content")
        check(read(support.appendingPathComponent("GoodBar/FanControl/note.txt")) == "legacy-fan", "nested folders move with the directory")
        check(read(logs.appendingPathComponent("GoodBar/touchbar-events.jsonl")) == "legacy-log", "logs keep their content")
        check(!fileManager.fileExists(atPath: support.appendingPathComponent("GoodTouchBar").path), "legacy settings directory is gone")
        check(!fileManager.fileExists(atPath: logs.appendingPathComponent("GoodTouchBar").path), "legacy logs directory is gone")
        check(LegacyStateMigration.run(libraryDirectory: library).isEmpty, "a second run changes nothing")

        try write(support.appendingPathComponent("GoodTouchBar/plugins.json"), "stale-plugins")
        try write(support.appendingPathComponent("GoodTouchBar/pomodoro.json"), "legacy-pomodoro")
        let merged = LegacyStateMigration.run(libraryDirectory: library)
        check(merged == ["pomodoro.json"], "merge only moves files missing from the new directory")
        check(read(support.appendingPathComponent("GoodBar/plugins.json")) == "legacy-plugins", "existing new settings are never overwritten")
        check(read(support.appendingPathComponent("GoodBar/pomodoro.json")) == "legacy-pomodoro", "missing files are carried over")
        check(read(support.appendingPathComponent("GoodTouchBar/plugins.json")) == "stale-plugins", "conflicting legacy files stay for manual review")

        let emptyLibrary = root.appendingPathComponent("EmptyLibrary")
        check(LegacyStateMigration.run(libraryDirectory: emptyLibrary).isEmpty, "a fresh install has nothing to migrate")
        check(!fileManager.fileExists(atPath: emptyLibrary.appendingPathComponent("Application Support/GoodBar").path), "migration never creates directories on its own")

        let symlinkLibrary = root.appendingPathComponent("SymlinkLibrary")
        let target = root.appendingPathComponent("elsewhere")
        try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: symlinkLibrary.appendingPathComponent("Application Support"), withIntermediateDirectories: true)
        try fileManager.createSymbolicLink(at: symlinkLibrary.appendingPathComponent("Application Support/GoodTouchBar"), withDestinationURL: target)
        check(LegacyStateMigration.run(libraryDirectory: symlinkLibrary).isEmpty, "a symlinked legacy directory is left alone")

        let suiteName = "goodbar-migration-test-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("kept", forKey: "menuBarWidthMode")
        let legacyValues: [String: Any] = [
            "touchBarMode": "on",
            "menuBarWidthMode": "full",
            "NSStatusItem VisibleCC io.github.yihuirui.goodtouchbar.summary": true,
        ]
        check(LegacyStateMigration.migrateDefaults(legacyValues: nil, into: defaults) == 0 && !defaults.bool(forKey: LegacyStateMigration.defaultsMarkerKey), "no legacy preferences means nothing is copied or marked")
        check(LegacyStateMigration.migrateDefaults(legacyValues: legacyValues, into: defaults) == 2, "legacy preferences are copied once")
        check(defaults.string(forKey: "touchBarMode") == "on", "plain preference keys keep their values")
        check(defaults.string(forKey: "menuBarWidthMode") == "kept", "existing new preferences are never overwritten")
        check(defaults.object(forKey: "NSStatusItem VisibleCC io.github.yihuirui.goodbar.summary") as? Bool == true, "menu bar item keys follow the new bundle ID")
        check(defaults.object(forKey: "NSStatusItem VisibleCC io.github.yihuirui.goodtouchbar.summary") == nil, "old-named menu bar keys are not copied")
        defaults.set("changed", forKey: "touchBarMode")
        check(LegacyStateMigration.migrateDefaults(legacyValues: legacyValues, into: defaults) == 0 && defaults.string(forKey: "touchBarMode") == "changed", "a second run never reapplies old preferences")

        print("\(count) legacy state migration checks passed")
    }
}
