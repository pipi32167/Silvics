import Foundation

/// 后台检查更新的判定。纯函数，方便单测。
///
/// 规则：
/// - 每 10 分钟查一次；启动后先等 10 秒，避开首屏加载。
/// - 一次只跑一个任务：检查 / 下载 / 安装中都不再开新的检查。
/// - 测试进程与演示模式（`SILVICS_NO_UPDATE=1`）一律不联网。
/// - 自动更新开关不参与判定：关掉自动更新仍要检查，只是不自动下载。
enum AppUpdateScheduler {

    static let interval: TimeInterval = 10 * 60
    static let startupDelay: TimeInterval = 10
    /// 计时器多久醒一次去问 `shouldCheck`。不需要精确到 10 分钟那一刻。
    static let tick: TimeInterval = 60

    /// 演示模式与测试进程：后台检查一律不跑。
    ///
    /// 测试宿主是完整 App，启动就会走这条路径；不挡的话每次全量测试都去敲 api.github.com。
    static let isSuppressed: Bool = {
        if ProcessInfo.processInfo.environment["SILVICS_NO_UPDATE"] == "1" { return true }
        #if DEBUG
        if TestEnvironment.isRunningTests() { return true }
        #endif
        return false
    }()

    static func shouldCheck(
        now: Date,
        startedAt: Date,
        lastCheck: Date?,
        isBusy: Bool,
        suppressed: Bool = false
    ) -> Bool {
        guard !suppressed, !isBusy else { return false }
        guard let lastCheck else {
            return now.timeIntervalSince(startedAt) >= startupDelay
        }
        return now.timeIntervalSince(lastCheck) >= interval
    }
}
