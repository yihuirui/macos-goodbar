import Foundation
import SQLite3
import SystemMonitoring

@main @MainActor struct DevinQuotaChecks {
    static func main() async throws {
        var count = 0
        func check(_ condition: Bool, _ label: String) { precondition(condition, label); count += 1; print("PASS: " + label) }
        func settle(_ condition: () -> Bool) async {
            let deadline = Date().addingTimeInterval(5)
            while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
        }

        let base = FileManager.default.temporaryDirectory.appendingPathComponent("btt-devin-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        func makeDatabase(_ name: String, rows: [(String, String)]) -> URL {
            let url = base.appendingPathComponent(name)
            var database: OpaquePointer?
            precondition(sqlite3_open(url.path, &database) == SQLITE_OK)
            defer { sqlite3_close(database) }
            precondition(sqlite3_exec(database, "CREATE TABLE ItemTable (key TEXT UNIQUE ON CONFLICT REPLACE, value BLOB)", nil, nil, nil) == SQLITE_OK)
            for (key, value) in rows {
                var statement: OpaquePointer?
                precondition(sqlite3_prepare_v2(database, "INSERT INTO ItemTable (key, value) VALUES (?1, ?2)", -1, &statement, nil) == SQLITE_OK)
                let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                sqlite3_bind_text(statement, 1, key, -1, transient)
                sqlite3_bind_text(statement, 2, value, -1, transient)
                precondition(sqlite3_step(statement) == SQLITE_DONE)
                sqlite3_finalize(statement)
            }
            return url
        }
        func plan(weekly: Any, reset: Any, start: Int = 1, strategy: String = "quota", hidden: Bool = false) -> String {
            let object: [String: Any] = [
                "billingStrategy": strategy,
                "startTimestamp": start,
                "quota": [
                    "dailyRemainingPercent": 100,
                    "weeklyRemainingPercent": weekly,
                    "weeklyResetAtUnix": reset,
                    "hideWeeklyQuota": hidden,
                ],
            ]
            return String(data: try! JSONSerialization.data(withJSONObject: object), encoding: .utf8)!
        }
        let key = "windsurf.reactSettings.cachedPlanInfoData:user-test"
        let now = Date()
        let future = Int(now.addingTimeInterval(48 * 3600).timeIntervalSince1970)

        let fresh = DevinQuotaMonitor.readSnapshot(
            databaseURL: makeDatabase("fresh.vscdb", rows: [("windsurfAuthStatus", "{\"apiKey\":\"secret\"}"), (key, plan(weekly: 88, reset: future))]),
            now: now
        )
        check(fresh.remainingPercent == 88 && !fresh.isStale && !fresh.awaitingReset, "weekly remaining percent is read from the cached plan info")
        check(fresh.resetAt == Date(timeIntervalSince1970: TimeInterval(future)), "weekly reset time is read as unix seconds")
        check(fresh.touchBarText == "Devin 7天88%" && fresh.statusBarText == "88%", "fresh snapshot renders compact Touch Bar text and a value-only menu-bar text")
        check(fresh.windowText.hasPrefix("Devin 使用量：7天余 88%") && fresh.windowText.contains("重置") && !fresh.windowText.contains("secret"), "window text shows reset and never leaks other keys")

        let old = DevinQuotaMonitor.readSnapshot(databaseURL: base.appendingPathComponent("fresh.vscdb"), now: now.addingTimeInterval(13 * 3600))
        check(old.isStale && old.touchBarText == "Devin 7天88%·旧" && old.statusBarText == "88%·旧", "snapshot older than twelve hours is marked stale")

        let expired = DevinQuotaMonitor.readSnapshot(
            databaseURL: makeDatabase("expired.vscdb", rows: [(key, plan(weekly: 88, reset: Int(now.addingTimeInterval(-60).timeIntervalSince1970)))]),
            now: now
        )
        check(expired.remainingPercent == nil && expired.awaitingReset && expired.touchBarText == "Devin 7天待更新" && expired.statusBarText == "待更新",
              "expired weekly window never reports the previous remaining percent")

        let latest = DevinQuotaMonitor.readSnapshot(
            databaseURL: makeDatabase("multi.vscdb", rows: [
                ("windsurf.reactSettings.cachedPlanInfoData:user-old", plan(weekly: 10, reset: future, start: 1)),
                ("windsurf.reactSettings.cachedPlanInfoData:user-new", plan(weekly: 64, reset: future, start: 2)),
            ]),
            now: now
        )
        check(latest.remainingPercent == 64, "newest cached plan wins when several accounts are cached")

        let clamped = DevinQuotaMonitor.readSnapshot(databaseURL: makeDatabase("clamp.vscdb", rows: [(key, plan(weekly: 140.4, reset: future))]), now: now)
        check(clamped.remainingPercent == 100, "out-of-range percentages are clamped")
        let numericString = DevinQuotaMonitor.readSnapshot(databaseURL: makeDatabase("string.vscdb", rows: [(key, plan(weekly: "42", reset: String(future)))]), now: now)
        check(numericString.remainingPercent == 42 && numericString.resetAt != nil, "numeric strings are accepted")

        let hidden = DevinQuotaMonitor.readSnapshot(databaseURL: makeDatabase("hidden.vscdb", rows: [(key, plan(weekly: 88, reset: future, hidden: true))]), now: now)
        let credits = DevinQuotaMonitor.readSnapshot(databaseURL: makeDatabase("credits.vscdb", rows: [(key, plan(weekly: 88, reset: future, strategy: "credits"))]), now: now)
        let garbage = DevinQuotaMonitor.readSnapshot(databaseURL: makeDatabase("garbage.vscdb", rows: [(key, "not json")]), now: now)
        let noRows = DevinQuotaMonitor.readSnapshot(databaseURL: makeDatabase("empty.vscdb", rows: [("unrelated", "{}")]), now: now)
        let missing = DevinQuotaMonitor.readSnapshot(databaseURL: base.appendingPathComponent("missing.vscdb"), now: now)
        check([hidden, credits, garbage, noRows, missing].allSatisfy { $0 == .unavailable }, "hidden, non-quota, malformed, absent and missing data stay unavailable")
        check(DevinQuotaSnapshot.unavailable.touchBarText == "Devin 7天 --" && DevinQuotaSnapshot.unavailable.statusBarText == "--", "unavailable text is explicit")
        check(!FileManager.default.fileExists(atPath: base.appendingPathComponent("missing.vscdb").path), "reading a missing database does not create one")

        let authStatus = "{\"apiKey\":\"devin-test-key\",\"apiServerUrl\":\"https://server.self-serve.windsurf.com\",\"other\":[1,2]}"
        let credentials = DevinQuotaMonitor.readCredentials(databaseURL: makeDatabase("auth.vscdb", rows: [("windsurfAuthStatus", authStatus)]))
        check(credentials?.apiKey == "devin-test-key"
              && credentials?.endpoint.absoluteString == "https://server.self-serve.windsurf.com" + DevinQuotaMonitor.userStatusPath,
              "credentials are read from windsurfAuthStatus with the GetUserStatus endpoint")
        check(!"\(credentials!)".contains("devin-test-key") && !String(reflecting: credentials!).contains("devin-test-key"), "credentials never print the token")
        check(DevinQuotaMonitor.readCredentials(databaseURL: makeDatabase("noauth.vscdb", rows: [(key, plan(weekly: 1, reset: future))])) == nil
              && DevinQuotaMonitor.readCredentials(databaseURL: base.appendingPathComponent("missing.vscdb")) == nil
              && DevinQuotaMonitor.readCredentials(databaseURL: makeDatabase("badauth.vscdb", rows: [("windsurfAuthStatus", "not json")])) == nil,
              "missing or malformed credentials are rejected")
        let hostile = ["http://server.self-serve.windsurf.com", "https://evil.example.com", "https://windsurf.com.evil.com",
                       "https://evilwindsurf.com", "https://user@server.windsurf.com", "https://server.windsurf.com:8443",
                       "https://server.windsurf.com/path", "https://server.windsurf.com?x=1", "", "file:///etc/passwd"]
        check(hostile.allSatisfy { DevinQuotaMonitor.endpoint(forServer: $0) == nil }, "the token is never sent to non-Devin or non-https hosts")
        check(DevinQuotaMonitor.endpoint(forServer: "https://windsurf.com/")?.host == "windsurf.com"
              && DevinQuotaMonitor.endpoint(forServer: "https://Server.Codeium.com")?.host == "server.codeium.com",
              "Devin and Codeium hosts are allowed")

        let request = DevinQuotaMonitor.makeRequest(credentials: credentials!, appVersion: "1.2.3")!
        let requestBody = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: [String: String]]
        check(request.httpMethod == "POST" && request.value(forHTTPHeaderField: "Connect-Protocol-Version") == "1"
              && request.value(forHTTPHeaderField: "Content-Type") == "application/json"
              && request.value(forHTTPHeaderField: "Authorization") == nil && !request.httpShouldHandleCookies,
              "request is a cookie-less Connect JSON POST without header credentials")
        check(requestBody["metadata"]?["apiKey"] == "devin-test-key" && requestBody["metadata"]?["ideName"] == "GoodBar"
              && requestBody["metadata"]?["ideVersion"] == "1.2.3" && requestBody["metadata"]?["extensionVersion"] == "1.2.3",
              "request metadata identifies GoodBar honestly")

        func response(_ status: [String: Any], planInfo: [String: Any]? = ["billingStrategy": "BILLING_STRATEGY_QUOTA", "hideDailyQuota": true]) -> Data {
            var root: [String: Any] = ["userStatus": ["planStatus": status]]
            if let planInfo { root["planInfo"] = planInfo }
            return try! JSONSerialization.data(withJSONObject: root)
        }
        let liveReset = Int(now.addingTimeInterval(48 * 3600).timeIntervalSince1970)
        let live = DevinQuotaMonitor.parseLiveQuota(
            response(["weeklyQuotaRemainingPercent": 74, "weeklyQuotaResetAtUnix": String(liveReset)]), now: now)
        check(live?.remainingPercent == 74 && live?.resetAt == Date(timeIntervalSince1970: TimeInterval(liveReset)) && live?.fetchedAt == now,
              "live response yields weekly percent and reset time")
        let liveSnapshot = DevinQuotaMonitor.snapshot(from: live!, now: now.addingTimeInterval(60))
        check(liveSnapshot.remainingPercent == 74 && liveSnapshot.isLive && !liveSnapshot.isStale
              && liveSnapshot.statusBarText == "74%" && liveSnapshot.windowText.contains("联网更新于"),
              "live snapshot is fresh and labelled as live")
        let zero = DevinQuotaMonitor.parseLiveQuota(response(["weeklyQuotaResetAtUnix": String(liveReset)]), now: now)
        check(zero?.remainingPercent == 0, "an omitted proto3 zero percentage is read as 0%")
        check(DevinQuotaMonitor.parseLiveQuota(response([:]), now: now) == nil
              && DevinQuotaMonitor.parseLiveQuota(response(["weeklyQuotaRemainingPercent": 5], planInfo: ["billingStrategy": "BILLING_STRATEGY_ACU"]), now: now) == nil
              && DevinQuotaMonitor.parseLiveQuota(response(["weeklyQuotaRemainingPercent": 5], planInfo: ["billingStrategy": "BILLING_STRATEGY_QUOTA", "hideWeeklyQuota": true]), now: now) == nil
              && DevinQuotaMonitor.parseLiveQuota(Data("{}".utf8), now: now) == nil
              && DevinQuotaMonitor.parseLiveQuota(Data("oops".utf8), now: now) == nil,
              "empty, non-quota, hidden and malformed responses are rejected")
        let liveExpired = DevinQuotaMonitor.snapshot(
            from: DevinLiveQuota(remainingPercent: 74, resetAt: now.addingTimeInterval(-1), fetchedAt: now), now: now)
        check(liveExpired.awaitingReset && liveExpired.remainingPercent == nil, "live value past its reset time waits for the new window")

        let monitor = DevinQuotaMonitor(databaseURL: base.appendingPathComponent("fresh.vscdb"), networkQueryEnabled: { false })
        var changes = 0
        monitor.onChange = { changes += 1 }
        monitor.refresh()
        try await Task.sleep(nanoseconds: 100_000_000)
        check(monitor.snapshot == .unavailable && changes == 0, "disabled monitor never reads the database")
        monitor.setEnabled(true)
        await settle { monitor.snapshot.remainingPercent != nil }
        check(monitor.snapshot.remainingPercent == 88 && changes == 1, "enabled monitor publishes the cached quota once")
        monitor.setEnabled(false)
        check(monitor.snapshot == .unavailable && changes == 2, "disabling clears the snapshot")

        print("\(count) devin quota checks passed")
    }
}
