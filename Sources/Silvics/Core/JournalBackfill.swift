import Foundation

/// 补记日记的日期计算。全部是纯函数，不读库、不碰界面。
///
/// 日期在全程都是 `YYYY-MM-DD` 字符串：格式固定 10 位，字典序即时间序，
/// 跨月跨年不需要 Calendar 参与比较（加减天数仍交给 `JournalDate.offset`）。
enum JournalBackfill {

    /// 从 `start` 往前（含 `start`）找最近一个不在 `known` 里的日期。
    ///
    /// 回看 `limit` 天仍全被占用时返回 nil，调用方退回 `start`。
    /// `start` 不是合法日期时不猜，返回 nil（`offset` 退不动）。
    static func nearestMissingDay(startingAt start: String, known: Set<String>, limit: Int = 60) -> String? {
        var day = start
        for _ in 0..<max(limit, 0) {
            if !known.contains(day) { return day }
            let earlier = JournalDate.offset(day, by: -1)
            // 日期不合法时 offset 原样返回，再循环也是同一天。
            if earlier == day { return nil }
            day = earlier
        }
        return nil
    }

    /// 日期是否晚于今天。格式固定 10 位，直接用字符串比较。
    static func isFuture(_ day: String, today: String) -> Bool {
        day > today
    }
}
