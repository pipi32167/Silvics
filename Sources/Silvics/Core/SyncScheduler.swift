import Foundation

/// 定时同步的判定。纯函数，方便单测。
///
/// 规则：
/// - 演示模式（`SILVICS_NO_SYNC=1`）一律不跑。
/// - 关掉开关、正在同步、有未处理冲突时都不跑。
/// - 正常间隔用用户设置的分钟数；失败后按 5 / 15 / 60 分钟退避。
/// - 启动后先等 10 秒，避开首次启动的索引重建。
enum SyncScheduler {

    static let startupDelay: TimeInterval = 10
    static let backoffMinutes = [5, 15, 60]

    /// 失焦同步的节流：距上次至少 5 分钟，同样走 `shouldRun` 判定。
    static let resignActiveIntervalMinutes = 5

    /// 演示模式（`SILVICS_NO_SYNC=1`）与测试进程：后台同步一律不跑。
    ///
    /// 沙箱库挡不住后台同步开关（它在 UserDefaults 里），所以演示与取证启动必须带这个变量。
    /// 测试进程同理：它跑的是临时库与临时 vault，定时同步会把演示数据推到真实远端（issue #70）。
    /// 全仓只有这里判抑制，别处一律读这个属性，不要各判一遍。
    static let isSuppressed: Bool = {
        if ProcessInfo.processInfo.environment["SILVICS_NO_SYNC"] == "1" { return true }
        #if DEBUG
        if TestEnvironment.isRunningTests() { return true }
        #endif
        return false
    }()

    static func backoff(failures: Int) -> TimeInterval {
        guard failures > 0 else { return 0 }
        let index = min(failures - 1, backoffMinutes.count - 1)
        return TimeInterval(backoffMinutes[index] * 60)
    }

    static func shouldRun(
        now: Date,
        startedAt: Date,
        lastAttempt: Date?,
        consecutiveFailures: Int,
        enabled: Bool,
        intervalMinutes: Int,
        isSyncing: Bool,
        hasConflicts: Bool,
        suppressed: Bool = false
    ) -> Bool {
        // 演示模式一票否决：它挡的是「演示数据被推到真实 vault」（issue #70 事故）。
        guard !suppressed else { return false }
        guard enabled, !isSyncing, !hasConflicts else { return false }
        guard intervalMinutes > 0 else { return false }

        // 第一次：只要过了启动延迟就跑一次，不必等满一个间隔。
        guard let lastAttempt else {
            return now.timeIntervalSince(startedAt) >= startupDelay
        }
        let wait: TimeInterval = consecutiveFailures > 0
            ? backoff(failures: consecutiveFailures)
            : TimeInterval(intervalMinutes * 60)
        return now.timeIntervalSince(lastAttempt) >= wait
    }
}
