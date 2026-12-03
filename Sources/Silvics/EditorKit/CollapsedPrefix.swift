import Foundation

/// 行首折叠前缀：压到 ≈ 0 宽、字符却仍在正文里的那几段（issue #61）。
///
/// 这一组区间是：行首缩进、无序 / 有序 / 待办列表前缀（`ListMarker.markerRange`，含缩进）、
/// 引用前缀（每条 `> `）、标题前缀（`# `）。它们在屏幕上看不见，插入点本来能落进去 ——
/// 一落进去打字就变成「在标记中间插字」：`- [ ] 甲` 里插一个「乙」得到 `- [ ]乙 甲`，
/// 语法失配，复选框与项目符号整段消失；退格则一个字符一个字符地啃标记，
/// 最后剩下 `[ ]甲` 这种半截形状（issue #61 的两条症状）。
///
/// 这里只有区间计算与判定，纯函数，不碰 `NSTextView`。吸附与整段删除由 UI 层调
/// （`EditorView` 的 `textViewDidChangeSelection` / `doCommand` / `deleteBackward` / `deleteForward`）。
///
/// **不参与的一套**（别往这里加）：围栏代码行与表格分隔行是整行折叠、光标进段落就露原文
/// （S65 / S66）；行内标记（`**`、`` ` ``、`[文字](url)`、`[[ ]]`）按 S62 只在光标落进该段时露定界符，
/// 插入点必须能落进它们内部。这几类的字符位置是用户能看见、能改的。
enum CollapsedPrefix {

    /// 一次逐行扫描结果里的全部折叠前缀：相交或首尾相接的合并成一段，按位置升序。
    ///
    /// 相邻也合：`  ## 甲` 的缩进 `  ` 与标题前缀 `## ` 是两段、都压宽，
    /// 插入点落在缩进里该归到 `## ` 之后（正文起点），不能停在两段之间。
    static func ranges(in scan: LineScan) -> [NSRange] {
        var raw: [NSRange] = scan.listMarkers.map(\.markerRange)
        raw.append(contentsOf: scan.headings)
        raw.append(contentsOf: scan.indents)
        for quote in scan.quotes { raw.append(contentsOf: quote.allPrefixes) }
        return merged(raw)
    }

    /// 合并相交与首尾相接的区间，丢掉空区间。
    static func merged(_ ranges: [NSRange]) -> [NSRange] {
        let sorted = ranges
            .filter { $0.location >= 0 && $0.length > 0 }
            .sorted { $0.location != $1.location ? $0.location < $1.location : $0.length > $1.length }
        var out: [NSRange] = []
        for range in sorted {
            if let last = out.last, range.location <= last.location + last.length {
                let end = max(last.location + last.length, range.location + range.length)
                out[out.count - 1] = NSRange(location: last.location, length: end - last.location)
            } else {
                out.append(range)
            }
        }
        return out
    }

    /// 插入点吸附：`index` 落在某段前缀的 [起点, 末尾) 里时给出合法位置。
    ///
    /// 前缀**起点**也不许停：那里的插入点画在正文起点上，可打出来的字进的是标记之前
    /// （`x- [ ] 甲`），同样破坏语法。
    ///
    /// - `movingBackward`（这次往左移：`←`、`⌘←`、Shift+`←`）落进前缀时归到前缀**之前**，
    ///   也就是上一行行尾。一律归到前缀末尾的话，正文起点就成了这一行的死胡同，
    ///   方向键再也出不了这一行。
    ///   从正文第一格之后往左走到这里 == 「跳过正文起点」，所以那两格由
    ///   `backwardCaret(from:in:extending:)` 在按键那一层直接给落点（issue #66）。
    /// - 其余情况（点击、往右移、程序化写入）归到前缀末尾 = 正文起点。
    static func snapCaret(_ index: Int, in prefixes: [NSRange], movingBackward: Bool = false) -> Int {
        for prefix in prefixes {
            let start = prefix.location
            let end = start + prefix.length
            guard index >= start, index < end else { continue }
            return movingBackward && start > 0 ? start - 1 : end
        }
        return index
    }

    /// 选区吸附：端点落进前缀深处时向外夹紧，前缀要么整段在选区里、要么整段不在。
    ///
    /// 前端退到前缀起点、后端进到前缀末尾，所以复制 / 替换都不会只拿到半截标记。
    /// 端点正好停在前缀起点或末尾是合法位置（`⌘A` 的起点就是这样），不动它。
    static func snapSelection(
        _ range: NSRange,
        in prefixes: [NSRange],
        movingBackward: Bool = false
    ) -> NSRange {
        guard range.length > 0 else {
            let caret = snapCaret(range.location, in: prefixes, movingBackward: movingBackward)
            return NSRange(location: caret, length: 0)
        }
        let lower = expandStart(range.location, in: prefixes)
        let upper = expandEnd(range.location + range.length, in: prefixes)
        return NSRange(location: lower, length: max(0, upper - lower))
    }

    /// 前端落进前缀深处时退到前缀起点。
    private static func expandStart(_ index: Int, in prefixes: [NSRange]) -> Int {
        for prefix in prefixes where index > prefix.location && index < prefix.location + prefix.length {
            return prefix.location
        }
        return index
    }

    /// 后端落进前缀深处时进到前缀末尾。
    private static func expandEnd(_ index: Int, in prefixes: [NSRange]) -> Int {
        for prefix in prefixes where index > prefix.location && index < prefix.location + prefix.length {
            return prefix.location + prefix.length
        }
        return index
    }

    /// 退格该整段删掉的区间：插入点正好在前缀末尾（正文起点）时给出整段前缀（含缩进）。
    ///
    /// 只在正文起点整段删。正文中间退格仍然只删一个字，不能把用户的正文一起带走。
    static func backwardDeletion(at index: Int, in prefixes: [NSRange]) -> NSRange? {
        prefixes.first { $0.location + $0.length == index }
    }

    /// 插入点停在前缀末尾（正文起点）时，往右一格的插入点；别的位置返回 `nil`。
    ///
    /// 为什么要单独算：AppKit 的 `moveRight` 在这个位置上原地不动 —— 前缀被压到 ≈ 0 宽，
    /// TextKit 2 把「前缀末尾」与「正文第一格之前」当成同一个落点，按一次键只发一条
    /// `didChangeSelection` 通知、位置不变（issue #66 实测）。`⌘→`（行尾）/ `⌥→`（词）
    /// 不受影响，所以只补 `→` / `⇧→` 两条命令。
    ///
    /// 正文起点就是文末时返回 `nil`：无处可去，交回 AppKit。
    static func forwardCaret(after index: Int, in prefixes: [NSRange], limit: Int) -> Int? {
        guard index < limit, prefixes.contains(where: { $0.location + $0.length == index }) else {
            return nil
        }
        return index + 1
    }

    /// 插入点停在前缀末尾两格（正文起点 / 正文第一格之后）时，`←` / `⇧←` 的活动端该落到哪；
    /// 别的位置返回 `nil`，交回 AppKit。
    ///
    /// 为什么要单独算：前缀压到 ≈ 0 宽之后，前缀内部几个插入位的 x 与实际位置**不单调**
    /// （实测 `- 12334` 的前缀 {4,2}：位 5 的 x=36.08 反而在位 6 的 x=33.02 右边），
    /// TextKit 2 的 `←` 按几何取左邻，于是从正文第一格之后（位 7）直接落进前缀内部（位 5），
    /// 正文起点（位 6）这一档被跳过 —— 吸附再按「往左就归到前缀之前」把插入点送到位 3，
    /// 用户看到的是「光标跳到上一行」（issue #66）。深缩进前缀上 `⇧←` 还会干脆原地不动
    /// （位 12 → `{12, 0}`），整段前缀根本带不进选区。
    ///
    /// - 正文第一格之后（`index == 末尾 + 1`）：`←` / `⇧←` 都退到正文起点。
    /// - 正文起点（`index == 末尾`）：`⇧←` 把整段前缀带进选区（活动端落到前缀起点）；
    ///   `←` 返回 `nil` —— 那一档要退出这一行，落到上一行行尾由 `snapCaret(movingBackward:)` 给。
    ///
    /// `⌘←` / `⌥←` / `⌘↑` 不在这一条里：它们的落点是「行首 / 词首 / 段首」，
    /// 与「往左一格」不是同一件事。实测它们从正文第一格之后仍会经吸附落到上一行行尾
    /// （同一个几何原因），本轮没改，留给 issue #66 的后续。
    static func backwardCaret(from index: Int, in prefixes: [NSRange], extending: Bool) -> Int? {
        for prefix in prefixes {
            let start = prefix.location
            let end = start + prefix.length
            if index == end + 1 { return end }
            if index == end, extending { return start }
        }
        return nil
    }

    /// 前向删除该整段删掉的区间：插入点正好在前缀起点时给出整段前缀。
    ///
    /// 吸附之后插入点不会停在前缀起点（那里会归到末尾），这条是兜底：
    /// 任何写入选区的路径都不该留下半截标记。
    static func forwardDeletion(at index: Int, in prefixes: [NSRange]) -> NSRange? {
        prefixes.first { $0.location == index }
    }
}
