import Foundation

/// 组字期间把任务行按当前正文重新对齐（issue #97 第 4 项）。
///
/// 组字期间 `restyle` 让路（I01–I04），`refreshDecorationsDuringComposition` 只补了一部分装饰，
/// 任务行（`TaskRefs.rows` 的产物）仍停在组字前的正文上：`taskRowsLength` 与当前正文长度
/// 一对不上，`taskRowsMatchCurrentText` 就整批作废。复选框写法还有 `listMarkers` 兜着，
/// `- [[X]]` / `[[X]]` 只认这一批 —— 于是它们的行首图形整片消失。
///
/// 这里只搬区间：按 `lineIndex` 重扫同一行，`markerRange` / `linkRange` 换成当前正文里的位置；
/// 任务 id、状态、原文方括号、行尾备注一律沿用旧值（组字不改任务）。组字结束后
/// `setTaskRows(...)` 会拿真正的解析结果替掉这一批，不留残留。
///
/// 两种情况丢掉这一行：① 当前正文的行数不够，`lineIndex` 已经不存在；② 这一行已经不是
/// 同一条任务引用（写法变了，或 `[[ ]]` 里的目标变了）。宁可少画一个图形，也不能把图形挂到
/// 别的行上：点击与勾选态都按这份结果查。
enum TaskRowRealign {

    /// 旧的 `[TaskRowRef]` → 对齐到 `text` 之后的那一批，顺序与输入一致。
    ///
    /// 纯函数，不碰 `NSTextView`：区间全部重新从 `text` 算，不拿旧偏移加长度差。
    /// 旧偏移加差算不准两种情况 —— 组字串插在本行前缀之间（文字起点跟着挪）、
    /// 以及组字吃掉/换掉本行的字符。
    static func realigned(_ rows: [TaskRowRef], in text: String) -> [TaskRowRef] {
        guard !rows.isEmpty else { return [] }
        // 与 `TaskRefs.rows` 同一份语法口径（含围栏代码块、行内代码的排除），只按行号取回。
        var byLine: [Int: TaskRowLine] = [:]
        for line in TaskRowScanner.rows(in: text) where byLine[line.lineIndex] == nil {
            byLine[line.lineIndex] = line
        }
        return rows.compactMap { row in
            guard let line = byLine[row.lineIndex],
                  line.form == row.form,
                  line.link.target == row.target else { return nil }
            var out = row
            out.markerRange = line.markerRange
            out.linkRange = line.link.nsRange(in: text)
            return out
        }
    }
}
