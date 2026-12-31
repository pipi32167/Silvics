import Foundation

/// 稳定版版本号：`Year.Week.minor`（ISO 周年.ISO 周号.minor，例 `2026.48.1`），
/// 兼容旧的 `0.x.y` 三段数字。数值比较按三段依次比：`2026.48.1 > 0.17.20`。
///
/// 只认三段数字，带预发布后缀（`2026.48.1-beta.1`）的一律解析失败：更新通道只跟正式版，
/// 把 beta 当成正式版比较会让用户装上不该上的包。
struct AppUpdateVersion: Comparable, Equatable, Sendable, CustomStringConvertible {

    /// 新格式下是 ISO 周年，旧 `0.x.y` 下是主版本号。
    let major: Int
    /// 新格式下是 ISO 周号，旧 `0.x.y` 下是次版本号。
    let minor: Int
    /// 新格式下是同一 ISO 年周内的递增序号，旧 `0.x.y` 下是 patch。
    let patch: Int

    init?(major: Int, minor: Int, patch: Int) {
        guard major >= 0, minor >= 0, patch >= 0 else { return nil }
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    /// `v2026.07.1`、`v0.17.10` 与不带 `v` 的写法都收，但每段必须是数字。
    init?(_ raw: String) {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") {
            text.removeFirst()
        }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }),
              let major = Int(parts[0]),
              let minor = Int(parts[1]),
              let patch = Int(parts[2])
        else { return nil }
        self.init(major: major, minor: minor, patch: patch)
    }

    /// App 当前版本。Info.plist 缺失或写坏时回 `0.0.0`：界面上仍能显示，比较时也不会把
    /// 任意远端版本当成旧版。
    static func current(bundle: Bundle = .main) -> AppUpdateVersion {
        let raw = bundle.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        return AppUpdateVersion(raw) ?? AppUpdateVersion(major: 0, minor: 0, patch: 0)!
    }

    /// 4 位年份（新格式）的第二段补零到两位，如 `2026.7.1` 显示为 `2026.07.1`；
    /// 旧 `0.x`/`1.x` 版本保持原样不补零。
    var description: String {
        if (1000...9999).contains(major) {
            return String(format: "%04d.%02d.%d", major, minor, patch)
        }
        return "\(major).\(minor).\(patch)"
    }

    static func < (lhs: AppUpdateVersion, rhs: AppUpdateVersion) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }
}
