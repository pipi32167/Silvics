import Foundation

/// 脚本 `--check` 解析出的已装字体名：族名、字重、代表字重的 PostScript 名。
///
/// 只是数据载体。哪些族名 / 字重算「这一族」由 `scripts/install-fonts.sh` 解析 name 表决定，
/// Swift 不另写一份字体名清单，也就不存在两处判定不一致的问题。
struct InstalledFontNames: Equatable, Sendable {
    /// 字体文件里报出的族名（优先拉丁写法，例如 `LXGW WenKai`、`HYKongShanKai`）。
    var family: String
    /// 代表字重的 PostScript 名（`NSFont(name:)` 用它）。
    var postscript: String?
    /// 代表字重（`Regular` / `Light` / `W` …）。
    var weight: String?
    /// 这一族装上的所有字重。
    var weights: [String]

    /// 「LXGW WenKai · Regular」。族名里已经带了这个字重时不再重复。
    var displayName: String {
        guard let weight, !weight.isEmpty,
              !family.localizedCaseInsensitiveContains(weight) else { return family }
        return "\(family) · \(weight)"
    }
}
