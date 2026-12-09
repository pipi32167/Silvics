import Foundation

/// 网页检索的本机设置。与 `AISettings` 一样存 UserDefaults，不进 vault。
struct WebSearchSettings: Codable, Equatable {
    /// 总开关。关掉后 `search_web` 不进工具表，模型看不到这条通道。
    var enabled: Bool = true
    /// 每次检索要几条。1...10。
    var maxResults: Int = 5
    /// 单个通道的超时（秒）。5...60。
    var timeoutSeconds: Int = 20

    static let defaultsKey = "silvics.websearch.settings"
    static let allowedMaxResults = 1...10
    static let allowedTimeoutSeconds = 5...60

    /// 设置页「结果条数」的候选项。
    static let presetMaxResults = [3, 5, 8, 10]
    /// 设置页「单通道超时」的候选项（秒）。
    static let presetTimeoutSeconds = [10, 20, 30]

    /// 测试可换成独立 suite，避免污染真实 UserDefaults。
    nonisolated(unsafe) static var defaults: UserDefaults = .standard

    init(enabled: Bool = true, maxResults: Int = 5, timeoutSeconds: Int = 20) {
        self.enabled = enabled
        self.maxResults = maxResults
        self.timeoutSeconds = timeoutSeconds
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = WebSearchSettings()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? fallback.enabled
        maxResults = try c.decodeIfPresent(Int.self, forKey: .maxResults) ?? fallback.maxResults
        timeoutSeconds = try c.decodeIfPresent(Int.self, forKey: .timeoutSeconds) ?? fallback.timeoutSeconds
        self = repaired()
    }

    /// 越界值钳回允许区间。手改过 UserDefaults 也不能把检索弄坏。
    func repaired() -> WebSearchSettings {
        var copy = self
        copy.maxResults = min(max(copy.maxResults, Self.allowedMaxResults.lowerBound), Self.allowedMaxResults.upperBound)
        copy.timeoutSeconds = min(
            max(copy.timeoutSeconds, Self.allowedTimeoutSeconds.lowerBound),
            Self.allowedTimeoutSeconds.upperBound
        )
        return copy
    }

    // MARK: - 读写

    static func load(from defaults: UserDefaults = WebSearchSettings.defaults) -> WebSearchSettings {
        guard let data = defaults.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode(WebSearchSettings.self, from: data)
        else { return WebSearchSettings() }
        return decoded.repaired()
    }

    func save(to defaults: UserDefaults = WebSearchSettings.defaults) {
        guard let data = try? JSONEncoder().encode(repaired()) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }

    static func clear(from defaults: UserDefaults = WebSearchSettings.defaults) {
        defaults.removeObject(forKey: defaultsKey)
    }
}
