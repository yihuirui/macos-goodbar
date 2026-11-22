import Foundation

/// The privileged service accepts structured, versioned requests only.
@objc public protocol GoodBarFanHelperProtocol {
    func handle(_ request: Data, withReply reply: @escaping (Data) -> Void)
}

public enum FanHelperIdentity {
    public static let machService = "io.github.yihuirui.goodbar.fan-helper"
    public static let policyPath = "/Library/Application Support/GoodBar/FanControl/client-policy.json"
    public static let markerPath = "/Library/Application Support/GoodBar/FanControl/pending-fans.json"
}
