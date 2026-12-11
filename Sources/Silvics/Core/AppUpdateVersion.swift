import Foundation

/// 稳定版版本号：`major.minor.patch` 三段十进制。
///
/// 只认三段数字，带预发布后缀（`0.18.0-beta.1`）的一律解析失败：更新通道只跟正式版，
/// 把 beta 当成正式版比较会让用户装上不该上的包。
struct AppUpdateVersion: Comparable, Equatable, Sendable, CustomStringConvertible {

    let major: Int
    let minor: Int
    let patch: Int

    init?(major: Int, minor: Int, patch: Int) {
        guard major >= 0, minor >= 0, patch >= 0 else { return nil }
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    /// `v0.17.10` 与 `0.17.10` 都收，但每段必须是数字。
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

    var description: String { "\(major).\(minor).\(patch)" }

    static func < (lhs: AppUpdateVersion, rhs: AppUpdateVersion) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }
}
