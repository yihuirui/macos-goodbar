import Foundation
func XCTAssertTrue(_ value: @autoclosure () -> Bool) { precondition(value()) }
func XCTAssertFalse(_ value: @autoclosure () -> Bool) { precondition(!value()) }
func XCTAssertNil<T>(_ value: T?) { precondition(value == nil) }
func XCTAssertNotNil<T>(_ value: T?) { precondition(value != nil) }
func XCTAssertEqual<T: Equatable>(_ a:T, _ b:T) { precondition(a == b, "Expected \(b), got \(a)") }
func XCTAssertLessThan<T: Comparable>(_ a:T, _ b:T) { precondition(a < b) }
func XCTAssertThrowsError<T>(_ body:@autoclosure () throws -> T) { do { _ = try body() } catch { return }; preconditionFailure("Expected failure") }
func XCTUnwrap<T>(_ value:T?) throws -> T { guard let value else { throw NSError(domain:"test",code:1) }; return value }

import AppKit
import GoodTouchBar
import SystemMonitoring

@MainActor final class DisplayTests {
    func testOldConfigurationMigratesWithoutLosingScriptsOrUnknownFields() async throws {
        try await MainActor.run {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            defer { try? FileManager.default.removeItem(at:dir) }
            let file = dir.appendingPathComponent("plugins.json")
            let original: [String:Any] = ["order":["gpt.status","future.metric"],"scripts":[["id":"test","name":"Example","script":"/tmp/example.sh"]],"futureSetting":["a":true]]
            let originalData = try JSONSerialization.data(withJSONObject:original)
            try originalData.write(to:file)
            let manager = TouchBarPluginManager(configurationURL:file)
            let migratedData = try Data(contentsOf:file)
            XCTAssertEqual(manager.selectedCPUTemperatureKey,CoreTemperature.selection)
            XCTAssertEqual(try Data(contentsOf:file.appendingPathExtension("before-build40")),originalData)
            // 「AI 速度」默认不常驻：旧配置不会被补上 agent.speed，其余顺序不变。
            XCTAssertEqual(manager.visibleKeys,["gpt.status"])
            XCTAssertTrue(FileManager.default.fileExists(atPath:file.appendingPathExtension("before-agent-speed-ondemand").path))
            // 额度拆分起旧配置会自动在 gpt.usage 后补上「7d 额度」项，其余顺序不变。
            XCTAssertTrue(FileManager.default.fileExists(atPath:file.appendingPathExtension("before-quota-split").path))
            XCTAssertEqual(manager.menuKeys,["gpt.usage","gpt.usage7d","tokens.today","pomodoro"])
            try manager.saveDisplay(order:["system.cpu","system.cpu"],menuOrder:[],catalogOrder:["system.cpu"],cpuTemperatureKey:"TC0F")
            let updated = try XCTUnwrap(JSONSerialization.jsonObject(with:Data(contentsOf:file)) as? [String:Any])
            // 迁移标记持久化：之后的保存不会被再次迁移，选择保持原样。
            XCTAssertEqual(updated["quotaSplitVersion"] as? Int,1)
            XCTAssertEqual(updated["order"] as? [String],["system.cpu","future.metric"])
            XCTAssertNotNil(updated["futureSetting"])
            XCTAssertEqual((updated["scripts"] as? [[String:Any]])?.count,1)
            XCTAssertEqual(try Data(contentsOf:file.appendingPathExtension("before-build33")),migratedData)
            XCTAssertEqual(manager.menuKeys,[])
            XCTAssertTrue(manager.catalogKeys.contains("script.test"))
            XCTAssertThrowsError(try manager.saveDisplay(order:[],menuOrder:[],catalogOrder:[],cpuTemperatureKey:"bad"))
            XCTAssertEqual(try Data(contentsOf:file.appendingPathExtension("before-build33")),migratedData)
            XCTAssertNil(manager.reload()); XCTAssertEqual(manager.visibleKeys,["system.cpu"])
        }
    }
    /// 「AI 速度」改为按需测速：升到版本 2 时把 agent.speed 从 Touch Bar 与菜单栏已选列表移除一次，
    /// 之后用户再勾选要保留，重复加载也不会再被清掉。
    func testAgentSpeedLeavesSavedLayoutsOnceAndStaysOptional() async throws {
        try await MainActor.run {
            XCTAssertFalse(TouchBarPluginKey.defaultOrder.contains(TouchBarPluginKey.agentSpeed))
            XCTAssertTrue(TouchBarPluginKey.allBuiltIns.contains(TouchBarPluginKey.agentSpeed))
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            defer { try? FileManager.default.removeItem(at:dir) }
            let file = dir.appendingPathComponent("plugins.json")
            let original: [String:Any] = [
                "version":2,"agentSpeedVersion":1,"coreTemperatureDisplayVersion":1,"quotaSplitVersion":1,
                "order":["gpt.status","agent.speed","tokens.today"],
                "menuOrder":["gpt.usage","agent.speed"],
                "catalogOrder":["gpt.status","agent.speed","tokens.today"],
                "scripts":[],"futureSetting":["keep":true],
            ]
            let originalData = try JSONSerialization.data(withJSONObject:original,options:[.sortedKeys])
            try originalData.write(to:file)
            let manager = TouchBarPluginManager(configurationURL:file)
            XCTAssertEqual(manager.visibleKeys,["gpt.status","tokens.today"])
            XCTAssertEqual(manager.menuKeys,["gpt.usage"])
            XCTAssertTrue(manager.catalogKeys.contains("agent.speed"))
            XCTAssertTrue(manager.allKeys.contains("agent.speed"))
            XCTAssertEqual(try Data(contentsOf:file.appendingPathExtension("before-agent-speed-ondemand")),originalData)
            var saved = try XCTUnwrap(JSONSerialization.jsonObject(with:Data(contentsOf:file)) as? [String:Any])
            XCTAssertEqual(saved["agentSpeedVersion"] as? Int,2)
            XCTAssertNotNil(saved["futureSetting"])

            // 幂等：重新加载与新实例都不再改动文件。
            let migratedData = try Data(contentsOf:file)
            XCTAssertNil(manager.reload())
            XCTAssertEqual(try Data(contentsOf:file),migratedData)
            XCTAssertEqual(TouchBarPluginManager(configurationURL:file).visibleKeys,["gpt.status","tokens.today"])
            XCTAssertEqual(try Data(contentsOf:file),migratedData)

            // 用户之后再勾选：保存、重新加载、重启后都保留。
            try manager.saveDisplay(order:["gpt.status","agent.speed","tokens.today"],menuOrder:["gpt.usage","agent.speed"],catalogOrder:manager.catalogKeys,cpuTemperatureKey:CoreTemperature.selection)
            XCTAssertEqual(manager.visibleKeys,["gpt.status","agent.speed","tokens.today"])
            XCTAssertEqual(manager.menuKeys,["gpt.usage","agent.speed"])
            XCTAssertNil(manager.reload())
            XCTAssertEqual(manager.visibleKeys,["gpt.status","agent.speed","tokens.today"])
            let reopened = TouchBarPluginManager(configurationURL:file)
            XCTAssertEqual(reopened.visibleKeys,["gpt.status","agent.speed","tokens.today"])
            XCTAssertEqual(reopened.menuKeys,["gpt.usage","agent.speed"])
            saved = try XCTUnwrap(JSONSerialization.jsonObject(with:Data(contentsOf:file)) as? [String:Any])
            XCTAssertEqual(saved["agentSpeedVersion"] as? Int,2)
        }
    }
    /// 「WorkBuddy 监控与自动重试」移除：已保存配置里的 workbuddy.status 从每个列表清掉一次，
    /// 迁移前先备份，未知字段与其余顺序不变，重复加载不再改动文件。
    func testWorkBuddyStatusLeavesSavedLayoutsOnce() async throws {
        try await MainActor.run {
            XCTAssertFalse(TouchBarPluginKey.defaultOrder.contains("workbuddy.status"))
            XCTAssertFalse(TouchBarPluginKey.allBuiltIns.contains("workbuddy.status"))
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            defer { try? FileManager.default.removeItem(at:dir) }
            let file = dir.appendingPathComponent("plugins.json")
            let original: [String:Any] = [
                "version":2,"agentSpeedVersion":2,"coreTemperatureDisplayVersion":1,"quotaSplitVersion":1,
                "order":["gpt.status","workbuddy.status","tokens.today","future.metric"],
                "menuOrder":["workbuddy.status","gpt.usage"],
                "catalogOrder":["gpt.status","workbuddy.status","tokens.today"],
                "futureList":["workbuddy.status","keep.me"],
                "scripts":[],"futureSetting":["keep":true],
            ]
            let originalData = try JSONSerialization.data(withJSONObject:original,options:[.sortedKeys])
            try originalData.write(to:file)
            let manager = TouchBarPluginManager(configurationURL:file)
            XCTAssertEqual(manager.visibleKeys,["gpt.status","tokens.today"])
            XCTAssertEqual(manager.menuKeys,["gpt.usage"])
            XCTAssertFalse(manager.catalogKeys.contains("workbuddy.status"))
            XCTAssertEqual(try Data(contentsOf:file.appendingPathExtension("before-remove-workbuddy-monitor")),originalData)
            let saved = try XCTUnwrap(JSONSerialization.jsonObject(with:Data(contentsOf:file)) as? [String:Any])
            XCTAssertEqual(saved["workbuddyMonitorRemovalVersion"] as? Int,1)
            XCTAssertEqual(saved["order"] as? [String],["gpt.status","tokens.today","future.metric"])
            XCTAssertEqual(saved["menuOrder"] as? [String],["gpt.usage"])
            XCTAssertEqual(saved["catalogOrder"] as? [String],["gpt.status","tokens.today"])
            XCTAssertEqual(saved["futureList"] as? [String],["keep.me"])
            XCTAssertNotNil(saved["futureSetting"])
            XCTAssertTrue(manager.availableBackups.contains { $0.lastPathComponent.hasSuffix("before-remove-workbuddy-monitor") })

            // 幂等：重新加载与新实例都不再改动文件，也不覆盖已有备份。
            let migratedData = try Data(contentsOf:file)
            XCTAssertNil(manager.reload())
            XCTAssertEqual(try Data(contentsOf:file),migratedData)
            XCTAssertEqual(TouchBarPluginManager(configurationURL:file).visibleKeys,["gpt.status","tokens.today"])
            XCTAssertEqual(try Data(contentsOf:file),migratedData)
            XCTAssertEqual(try Data(contentsOf:file.appendingPathExtension("before-remove-workbuddy-monitor")),originalData)
        }
    }
    /// 全新安装的默认布局不含 AI 速度，但设置页仍能看到并勾选它。
    func testFreshConfigurationHasNoAgentSpeedButCatalogsIt() async throws {
        try await MainActor.run {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            defer { try? FileManager.default.removeItem(at:dir) }
            let manager = TouchBarPluginManager(configurationURL:dir.appendingPathComponent("plugins.json"))
            XCTAssertFalse(manager.visibleKeys.contains("agent.speed"))
            XCTAssertFalse(manager.menuKeys.contains("agent.speed"))
            XCTAssertTrue(manager.catalogKeys.contains("agent.speed"))
        }
    }
    func testMalformedConfigurationDoesNotReplaceLastGoodState() async throws {
        try await MainActor.run {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            defer { try? FileManager.default.removeItem(at:dir) }
            let file = dir.appendingPathComponent("plugins.json")
            try Data("{\"order\":[\"system.cpu\"],\"scripts\":[]}".utf8).write(to:file)
            let manager = TouchBarPluginManager(configurationURL:file)
            try Data("broken".utf8).write(to:file)
            XCTAssertNotNil(manager.reload()); XCTAssertEqual(manager.visibleKeys,["system.cpu"])
        }
    }
    /// 备份不能只是"存在"。这里真的恢复一次，验证它能被重新加载成有效配置。
    func testBackupCanBeRestored() async throws {
        try await MainActor.run {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            defer { try? FileManager.default.removeItem(at:dir) }
            let file = dir.appendingPathComponent("plugins.json")
            try Data("{\"order\":[\"system.cpu\"],\"scripts\":[]}".utf8).write(to:file)
            let manager = TouchBarPluginManager(configurationURL:file)
            XCTAssertEqual(manager.visibleKeys,["system.cpu"])
            XCTAssertTrue(manager.availableBackups.contains { $0.lastPathComponent.hasSuffix("before-agent-speed-ondemand") })

            try manager.saveDisplay(order:["system.memory"],menuOrder:[],catalogOrder:["system.memory"],cpuTemperatureKey:"TC0P")
            XCTAssertEqual(manager.visibleKeys,["system.memory"])

            let restored = try manager.restoreLatestBackup()
            XCTAssertTrue(restored.lastPathComponent.hasPrefix("plugins.json.before-"))
            XCTAssertEqual(manager.visibleKeys,["system.cpu"])

            // 恢复本身也要留退路：当前（被覆盖掉的）配置另存为 before-restore-<时间戳>。
            let names = (try? FileManager.default.contentsOfDirectory(atPath:dir.path)) ?? []
            XCTAssertTrue(names.contains { $0.hasPrefix("plugins.json.before-restore-") })
            XCTAssertEqual(manager.selectedCPUTemperatureKey,"cpu.coreMax")
        }
    }
    func testSettingsWindowBuildsWithAllColumnsAndRows() async throws {
        try await MainActor.run {
            _ = NSApplication.shared
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            defer { try? FileManager.default.removeItem(at:dir) }
            let manager = TouchBarPluginManager(configurationURL:dir.appendingPathComponent("plugins.json"))
            let monitor = SystemMetricsMonitor()
            let settings = MonitorSettingsWindow(manager:manager,monitor:monitor,preview: { _ in "--" },didSave:{})
            guard let window = settings.window, let content = window.contentView else { preconditionFailure("No settings window") }
            @MainActor func tables(_ view:NSView) -> [NSTableView] {
                if let table = view as? NSTableView { return [table] }; return view.subviews.flatMap(tables)
            }
            let table = try XCTUnwrap(tables(content).first)
            XCTAssertEqual(table.numberOfColumns,4); XCTAssertEqual(table.numberOfRows,manager.allKeys.count)
            XCTAssertTrue(manager.catalogKeys.contains(MetricID.cpuTemperature.rawValue))
            window.layoutIfNeeded(); content.layoutSubtreeIfNeeded()
            @MainActor func buttons(_ view:NSView) -> [NSButton] {
                if let button = view as? NSButton { return [button] }; return view.subviews.flatMap(buttons)
            }
            let save = try XCTUnwrap(buttons(content).first { $0.title == "保存显示设置" })
            let saveFrame = save.convert(save.bounds,to:content)
            XCTAssertTrue(saveFrame.minY >= 0 && saveFrame.maxY <= content.bounds.height)

            if let bitmap = content.bitmapImageRepForCachingDisplay(in:content.bounds) {
                content.cacheDisplay(in:content.bounds,to:bitmap)
                if let data = bitmap.representation(using:.png,properties:[:]) { try data.write(to:FileManager.default.temporaryDirectory.appendingPathComponent("goodtouchbar-settings-\(UUID().uuidString).png")) }
            }
            monitor.stop(); window.close()
        }
    }
    func testHealthChecksCurrentLayoutInsteadOfFiveOriginalControls() async throws {
        await MainActor.run {
            let monitor = HealthMonitor()
            var probe = TouchBarRuntimeProbe(
        windowReady: true,
        touchBarEnabled: true,
        touchBarInstalled: true,
        touchBarItemReady: true,
        codexTouchBarItemReady: true,
        quotaTouchBarItemReady: true,
        quota7dTouchBarItemReady: true,
        tokenTouchBarItemReady: true,
        renderCount: 0,
        pomodoroRunning: false,
        pomodoroPhase: "focus",
        pomodoroCompletedToday: 0,
        remainingSeconds: 0,
        codexStatus: "idle",
        codexUpdatedAt: nil,
        quotaRemainingPercent: nil,
        quotaMinimumRemainingPercent: nil,
        quotaResetAt: nil,
        todayTokens: nil,
        todayTokensUpdatedAt: nil,
        todayTokensStale: true,
        touchBarLayoutMode: "unknown",
        touchBarResolvedItemCount: 2,
        touchBarVisibleItemCount: 0,
        touchBarLayoutCheckedAt: nil,
        globalTouchBarEnabled: false,
        globalTouchBarSupported: false,
        globalTouchBarPresented: false,
        globalTouchBarActuallyVisible: false,
        globalTouchBarVisibilityCheckedAt: nil,
        globalTouchBarLastError: nil,
        lastError: nil,
        betterTouchToolInstalled: false,
        betterTouchToolRunning: false
    )
            probe.expectedTouchBarItemCount = 2
            probe.visibleMetricKeys = [MetricID.cpu.rawValue,MetricID.memory.rawValue]
            let snapshot = monitor.makeSnapshot(from:probe)
            XCTAssertEqual(snapshot.status,"healthy")
            XCTAssertEqual(snapshot.expectedTouchBarItemCount,2)
            probe.expectedTouchBarItemCount = 3
            XCTAssertEqual(monitor.makeSnapshot(from:probe).status,"waiting")
        }
    }
}

@main @MainActor struct DisplayChecks { static func main() async throws { let suite = DisplayTests()
try await suite.testHealthChecksCurrentLayoutInsteadOfFiveOriginalControls(); print("PASS: dynamic layout health")
try await suite.testOldConfigurationMigratesWithoutLosingScriptsOrUnknownFields(); print("PASS: testOldConfigurationMigratesWithoutLosingScriptsOrUnknownFields")
try await suite.testAgentSpeedLeavesSavedLayoutsOnceAndStaysOptional(); print("PASS: testAgentSpeedLeavesSavedLayoutsOnceAndStaysOptional")
try await suite.testWorkBuddyStatusLeavesSavedLayoutsOnce(); print("PASS: testWorkBuddyStatusLeavesSavedLayoutsOnce")
try await suite.testFreshConfigurationHasNoAgentSpeedButCatalogsIt(); print("PASS: testFreshConfigurationHasNoAgentSpeedButCatalogsIt")
try await suite.testMalformedConfigurationDoesNotReplaceLastGoodState(); print("PASS: testMalformedConfigurationDoesNotReplaceLastGoodState")
try await suite.testBackupCanBeRestored(); print("PASS: testBackupCanBeRestored")
try await suite.testSettingsWindowBuildsWithAllColumnsAndRows(); print("PASS: testSettingsWindowBuildsWithAllColumnsAndRows")
} }
