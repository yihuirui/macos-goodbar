import Foundation
import SQLite3

struct DevinQuotaSnapshot: Equatable {
    let remainingPercent: Int?
    let resetAt: Date?
    let updatedAt: Date?
    let isStale: Bool
    var awaitingReset = false
    var isLive = false

    static let unavailable = DevinQuotaSnapshot(
        remainingPercent: nil,
        resetAt: nil,
        updatedAt: nil,
        isStale: true
    )

    var touchBarText: String {
        if awaitingReset { return "Devin 7天待更新" }
        guard let remainingPercent else { return "Devin 7天 --" }
        return "Devin 7天\(remainingPercent)%" + (isStale ? "·旧" : "")
    }

    /// Value only. The menu bar draws the Devin icon in front of it.
    var statusBarText: String {
        if awaitingReset { return "待更新" }
        guard let remainingPercent else { return "--" }
        return "\(remainingPercent)%" + (isStale ? "·旧" : "")
    }

    var windowText: String {
        if awaitingReset { return "Devin 使用量：7天 待更新" }
        guard let remainingPercent else { return "Devin 使用量：7天 --" }
        let reset = resetAt.map { " · \(Self.resetText($0))重置" } ?? ""
        let freshness = updatedAt.map { " · \(isLive ? "联网" : "")更新于\(CodexQuotaSnapshot.ageText($0))" } ?? " · 更新时间未知"
        return "Devin 使用量：7天余 \(remainingPercent)%\(reset)\(freshness)" + (isStale ? " · 数据较旧" : "")
    }

    private static func resetText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from: date)
    }
}

struct DevinLiveCredentials: Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    let apiKey: String
    let endpoint: URL
    var description: String { "DevinLiveCredentials(redacted)" }
    var debugDescription: String { description }
}

struct DevinLiveQuota: Equatable {
    let remainingPercent: Double
    let resetAt: Date?
    let fetchedAt: Date
}

private final class DevinNoRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

/// Reads the weekly quota that the Devin desktop app caches in its own
/// `state.vscdb`. That value is only as fresh as the Devin app.
///
/// When the opt-in `devinNetworkQuery` preference is on, it also reads the
/// access token the Devin app stores locally (`windsurfAuthStatus`) and asks
/// Devin's own `GetUserStatus` endpoint for the live value every five minutes.
/// The token is only sent to an allow-listed https host, never refreshed,
/// logged or copied anywhere else; any failure falls back to the cache.
@MainActor
final class DevinQuotaMonitor: NSObject {
    nonisolated private static let maxEventAge: TimeInterval = 12 * 60 * 60
    nonisolated private static let planInfoKeyPattern = "windsurf.reactSettings.cachedPlanInfoData:%"
    nonisolated static let liveRefreshInterval: TimeInterval = 5 * 60
    nonisolated static let liveMaxAge: TimeInterval = 30 * 60
    nonisolated static let allowedHostSuffixes = ["windsurf.com", "codeium.com"]
    nonisolated static let userStatusPath = "/exa.seat_management_pb.SeatManagementService/GetUserStatus"
    nonisolated private static let liveSession = URLSession(
        configuration: {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.urlCache = nil
            configuration.httpCookieStorage = nil
            configuration.httpShouldSetCookies = false
            configuration.timeoutIntervalForRequest = 15
            configuration.timeoutIntervalForResource = 20
            return configuration
        }(),
        delegate: DevinNoRedirectDelegate(),
        delegateQueue: nil
    )

    nonisolated static var defaultDatabaseURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Devin/User/globalStorage/state.vscdb")
    }

    private let databaseURL: URL
    private let networkQueryEnabled: () -> Bool
    private var timer: Timer?
    private var enabled = false, inFlight = false, generation = 0
    private var liveQuota: DevinLiveQuota?
    private var lastLiveAttempt = Date.distantPast

    private(set) var snapshot = DevinQuotaSnapshot.unavailable
    var onChange: (() -> Void)?

    init(
        databaseURL: URL = DevinQuotaMonitor.defaultDatabaseURL,
        networkQueryEnabled: @escaping () -> Bool = { GoodTouchBarRuntimeConfiguration.devinNetworkQueryEnabled() }
    ) {
        self.databaseURL = databaseURL
        self.networkQueryEnabled = networkQueryEnabled
        super.init()
    }

    func setEnabled(_ value: Bool) {
        if value {
            enabled = true
            start()
        } else {
            enabled = false
            stop()
            liveQuota = nil
            lastLiveAttempt = .distantPast
            update(.unavailable)
        }
    }

    func start() {
        guard enabled, timer == nil else { return }
        refresh()
        let newTimer = Timer(timeInterval: 60, target: self, selector: #selector(handleRefresh), userInfo: nil, repeats: true)
        timer = newTimer
        RunLoop.main.add(newTimer, forMode: .common)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        generation += 1
        inFlight = false
    }

    func refresh() {
        guard enabled, !inFlight else { return }
        inFlight = true
        let url = databaseURL, gen = generation
        let networkAllowed = networkQueryEnabled()
        if !networkAllowed { liveQuota = nil }
        let fetchLive = networkAllowed && Date().timeIntervalSince(lastLiveAttempt) >= Self.liveRefreshInterval
        if fetchLive { lastLiveAttempt = Date() }
        LocalJSONLFileSupport.queue.async { [weak self] in
            let cached = Self.readSnapshot(databaseURL: url, now: Date())
            guard fetchLive, let credentials = Self.readCredentials(databaseURL: url) else {
                DispatchQueue.main.async { self?.finishRefresh(cached: cached, fetched: nil, generation: gen) }
                return
            }
            Self.fetchLiveQuota(credentials: credentials) { fetched in
                DispatchQueue.main.async { self?.finishRefresh(cached: cached, fetched: fetched, generation: gen) }
            }
        }
    }

    /// Call after the opt-in preference changes so the new mode applies immediately.
    func networkQueryPreferenceChanged() {
        liveQuota = nil
        lastLiveAttempt = .distantPast
        generation += 1
        inFlight = false
        refresh()
    }

    private func finishRefresh(cached: DevinQuotaSnapshot, fetched: DevinLiveQuota?, generation gen: Int) {
        guard generation == gen else { return }
        inFlight = false
        if let fetched { liveQuota = fetched }
        let now = Date()
        if networkQueryEnabled(), let liveQuota, now.timeIntervalSince(liveQuota.fetchedAt) < Self.liveMaxAge {
            update(Self.snapshot(from: liveQuota, now: now))
        } else {
            update(cached)
        }
    }

    @objc private func handleRefresh() {
        refresh()
    }

    private func update(_ next: DevinQuotaSnapshot) {
        guard next != snapshot else { return }
        snapshot = next
        onChange?()
    }

    nonisolated static func readSnapshot(databaseURL: URL, now: Date) -> DevinQuotaSnapshot {
        guard let plan = latestPlanInfo(in: databaseURL),
              plan["billingStrategy"] as? String == "quota",
              let quota = plan["quota"] as? [String: Any],
              quota["hideWeeklyQuota"] as? Bool != true,
              let remaining = number(quota["weeklyRemainingPercent"])
        else {
            return .unavailable
        }

        let updatedAt = databaseUpdatedAt(databaseURL)
        let isStale = updatedAt.map { now.timeIntervalSince($0) > maxEventAge } ?? true
        let resetAt = unixDate(quota["weeklyResetAtUnix"])
        if let resetAt, resetAt <= now {
            return DevinQuotaSnapshot(
                remainingPercent: nil,
                resetAt: resetAt,
                updatedAt: updatedAt,
                isStale: isStale,
                awaitingReset: true
            )
        }
        return DevinQuotaSnapshot(
            remainingPercent: Int(max(0, min(100, remaining.rounded()))),
            resetAt: resetAt,
            updatedAt: updatedAt,
            isStale: isStale
        )
    }

    nonisolated private static func latestPlanInfo(in url: URL) -> [String: Any]? {
        var database: OpaquePointer?
        guard sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let database else {
            sqlite3_close(database)
            return nil
        }
        defer { sqlite3_close(database) }
        sqlite3_busy_timeout(database, 500)

        var statement: OpaquePointer?
        let query = "SELECT value FROM ItemTable WHERE key LIKE ?1"
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK, let statement else {
            sqlite3_finalize(statement)
            return nil
        }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, planInfoKeyPattern, -1, transient)

        var best: (start: Double, plan: [String: Any])?
        while sqlite3_step(statement) == SQLITE_ROW {
            let length = Int(sqlite3_column_bytes(statement, 0))
            guard length > 0, length <= 256 * 1024, let bytes = sqlite3_column_blob(statement, 0),
                  let plan = try? JSONSerialization.jsonObject(with: Data(bytes: bytes, count: length)) as? [String: Any]
            else {
                continue
            }
            let start = number(plan["startTimestamp"]) ?? 0
            if best == nil || start > best!.start { best = (start, plan) }
        }
        return best?.plan
    }

    nonisolated static func readCredentials(databaseURL: URL) -> DevinLiveCredentials? {
        var database: OpaquePointer?
        guard sqlite3_open_v2(databaseURL.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let database else {
            sqlite3_close(database)
            return nil
        }
        defer { sqlite3_close(database) }
        sqlite3_busy_timeout(database, 500)

        var statement: OpaquePointer?
        let query = """
            SELECT json_extract(CAST(value AS TEXT), '$.apiKey'), json_extract(CAST(value AS TEXT), '$.apiServerUrl')
            FROM ItemTable WHERE key = 'windsurfAuthStatus' LIMIT 1
            """
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK, let statement else {
            sqlite3_finalize(statement)
            return nil
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW,
              let keyPointer = sqlite3_column_text(statement, 0),
              let serverPointer = sqlite3_column_text(statement, 1)
        else {
            return nil
        }
        let apiKey = String(cString: keyPointer)
        guard !apiKey.isEmpty, apiKey.utf8.count <= 4096, apiKey.allSatisfy({ !$0.isWhitespace && !$0.isNewline }),
              let endpoint = endpoint(forServer: String(cString: serverPointer))
        else {
            return nil
        }
        return DevinLiveCredentials(apiKey: apiKey, endpoint: endpoint)
    }

    /// The token may only be sent to Devin's own https hosts.
    nonisolated static func endpoint(forServer server: String) -> URL? {
        guard var components = URLComponents(string: server.trimmingCharacters(in: .whitespacesAndNewlines)),
              components.scheme?.lowercased() == "https",
              components.user == nil, components.password == nil,
              components.port == nil || components.port == 443,
              components.query == nil, components.fragment == nil,
              components.path.isEmpty || components.path == "/",
              let host = components.host?.lowercased(),
              allowedHostSuffixes.contains(where: { host == $0 || host.hasSuffix("." + $0) })
        else {
            return nil
        }
        components.scheme = "https"
        components.host = host
        components.path = userStatusPath
        return components.url
    }

    nonisolated static func makeRequest(credentials: DevinLiveCredentials, appVersion: String) -> URLRequest? {
        let metadata: [String: String] = [
            "apiKey": credentials.apiKey,
            "ideName": "GoodBar",
            "ideVersion": appVersion,
            "extensionVersion": appVersion,
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: ["metadata": metadata]) else { return nil }
        var request = URLRequest(url: credentials.endpoint, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.httpBody = body
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
        request.setValue("GoodBar/\(appVersion)", forHTTPHeaderField: "User-Agent")
        return request
    }

    nonisolated static func fetchLiveQuota(credentials: DevinLiveCredentials, completion: @escaping (DevinLiveQuota?) -> Void) {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        guard let request = makeRequest(credentials: credentials, appVersion: version) else {
            completion(nil)
            return
        }
        liveSession.dataTask(with: request) { data, response, error in
            guard error == nil, (response as? HTTPURLResponse)?.statusCode == 200,
                  let data, data.count <= 4 * 1024 * 1024
            else {
                completion(nil)
                return
            }
            completion(parseLiveQuota(data, now: Date()))
        }.resume()
    }

    nonisolated static func parseLiveQuota(_ data: Data, now: Date) -> DevinLiveQuota? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let status = (root["userStatus"] as? [String: Any])?["planStatus"] as? [String: Any]
        else {
            return nil
        }
        let planInfo = status["planInfo"] as? [String: Any] ?? root["planInfo"] as? [String: Any]
        if let strategy = planInfo?["billingStrategy"] as? String, strategy != "BILLING_STRATEGY_QUOTA" { return nil }
        if planInfo?["hideWeeklyQuota"] as? Bool == true { return nil }
        let resetAt = unixDate(status["weeklyQuotaResetAtUnix"])
        guard let remaining = number(status["weeklyQuotaRemainingPercent"]) ?? (resetAt == nil ? nil : 0) else { return nil }
        return DevinLiveQuota(remainingPercent: remaining, resetAt: resetAt, fetchedAt: now)
    }

    nonisolated static func snapshot(from live: DevinLiveQuota, now: Date) -> DevinQuotaSnapshot {
        let isStale = now.timeIntervalSince(live.fetchedAt) > maxEventAge
        if let resetAt = live.resetAt, resetAt <= now {
            return DevinQuotaSnapshot(
                remainingPercent: nil,
                resetAt: resetAt,
                updatedAt: live.fetchedAt,
                isStale: isStale,
                awaitingReset: true,
                isLive: true
            )
        }
        return DevinQuotaSnapshot(
            remainingPercent: Int(max(0, min(100, live.remainingPercent.rounded()))),
            resetAt: live.resetAt,
            updatedAt: live.fetchedAt,
            isStale: isStale,
            isLive: true
        )
    }

    nonisolated private static func databaseUpdatedAt(_ url: URL) -> Date? {
        [url, URL(fileURLWithPath: url.path + "-wal")].compactMap { file in
            try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        }.max()
    }

    nonisolated private static func number(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue.isFinite ? number.doubleValue : nil }
        if let string = value as? String, let number = Double(string), number.isFinite { return number }
        return nil
    }

    nonisolated private static func unixDate(_ value: Any?) -> Date? {
        guard let numeric = number(value), numeric > 0 else { return nil }
        let seconds = numeric > 1_000_000_000_000 ? numeric / 1000 : numeric
        guard (946684800...4102444800).contains(seconds) else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }
}
