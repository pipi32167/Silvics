import Foundation

/// 自动更新的本机设置。存 UserDefaults，不进 vault。
///
/// 只有「自动下载并在退出时安装」这一个偏好。检查更新本身不归它管：关掉自动更新后
/// 后台仍会每 10 分钟查一次版本，设置页也能手动检查。
struct AppUpdateSettings: Codable, Equatable {
    /// 默认关：自动替换 App 是重操作，装上后由用户自己决定打开。
    var autoUpdateEnabled: Bool = false

    static let defaultsKey = "silvics.updates.settings"

    /// 测试可换成独立 suite，避免污染真实 UserDefaults。
    nonisolated(unsafe) static var defaults: UserDefaults = .standard

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        autoUpdateEnabled = try c.decodeIfPresent(Bool.self, forKey: .autoUpdateEnabled) ?? false
    }

    // MARK: - 读写

    static func load(from defaults: UserDefaults = AppUpdateSettings.defaults) -> AppUpdateSettings {
        guard let data = defaults.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode(AppUpdateSettings.self, from: data)
        else { return AppUpdateSettings() }
        return decoded
    }

    func save(to defaults: UserDefaults = AppUpdateSettings.defaults) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }

    static func clear(from defaults: UserDefaults = AppUpdateSettings.defaults) {
        defaults.removeObject(forKey: defaultsKey)
    }
}
