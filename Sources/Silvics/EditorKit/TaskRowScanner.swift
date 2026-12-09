import Foundation

/// 一行任务引用行的语法。判定规则见 `docs/计划-待办任务双链.md` §6.2。
struct TaskRowLine: Equatable {
    /// 写法。issue #97 之前只认 `- [ ] [[X]]` 一种；用户在日记里用 `[[` 补全新建待办后，
    /// 正文里留下的是裸链接，那种行也要显示成任务。
    enum Form: Equatable {
        /// `- [ ] [[X]]` / `* [x] [[X]]`：GFM 复选框。
        case checkbox
        /// `- [[X]]`：有项目符号，没有复选框。
        case bullet
        /// `[[X]]`：整行只有链接，可以带行尾备注。
        case bare

        /// 悬空时还算不算任务引用行：只有复选框写法算（它已经声明「这是待办」，只差目标还没建）。
        /// 裸链接不声明任何东西，给它挂「新建待办」会让普通引用凭空长出任务入口。
        var allowsDangling: Bool { self == .checkbox }
    }

    /// 行号，从 0 开始。与 `JournalTodos.Item.lineIndex` 同一口径。
    var lineIndex: Int
    /// 写法。决定行首图形的量法与悬空规则。
    var form: Form
    /// 列表标记到文字起点的区间（`- [ ] ` / `- `），整篇 UTF-16 偏移。
    ///
    /// 复选框写法不含行首缩进（与 `TodoLineSyntax` 同一口径，T10）；两种无复选框写法没有
    /// 复选框可藏，区间从行首算起，裸链接是行首的 0 长区间 —— 浮层按这个起点定位这一行。
    var markerRange: NSRange
    /// 原文方括号里的字符。只记录，不用来判断状态。没有复选框的写法一律 false。
    var checked: Bool
    /// 文字部分第一个 `[[ ]]`。区间落在**整篇正文**上，可直接 `nsRange(in: body)`。
    var link: WikiLink
    /// 链接之后的剩余文字，已去首尾空白。只是行内备注，不落盘。
    var trailing: String
}

/// 扫正文找任务引用行：只看语法，不查库。
///
/// 任务引用行 = 一行除链接与行尾备注外没有别的文字，且第一个链接指向任务笔记（类型由
/// `TaskRefs` 查库判断，这里一律不认识类型）。
///
/// 链接取自整篇一次的 `WikiScanner.scan`，不是逐行扫：
/// ① 区间落在正文上，后续步骤直接可用；② `reindex` 建边用同一份口径，
/// 围栏代码块、行内代码里的链接两边都不会认。
enum TaskRowScanner {

    /// 正文里的全部任务引用行，按出现顺序。围栏代码块里的行不算。
    static func rows(in body: String) -> [TaskRowLine] {
        let ns = body as NSString
        let links = WikiScanner.scan(body)
        guard !links.isEmpty else { return [] }

        var linkByStart: [Int: WikiLink] = [:]
        for link in links {
            let location = link.nsRange(in: body).location
            if linkByStart[location] == nil { linkByStart[location] = link }
        }

        var out: [TaskRowLine] = []
        var offset = 0
        var inFence = false
        for (index, raw) in body.components(separatedBy: "\n").enumerated() {
            let length = (raw as NSString).length
            defer { offset += length + 1 }
            let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
            // 与 `JournalTodos.items` 同一条围栏规则：``` 开头的行整段跳过。
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                inFence.toggle()
                continue
            }
            guard !inFence else { continue }
            guard let prefix = prefix(of: line) else { continue }

            // 文字必须**以**链接开头：句子中间的链接不是任务引用行，`甲 [[X]]` 那种行也不算。
            let linkStart = offset + prefix.textStart
            guard let link = linkByStart[linkStart] else { continue }
            let linkEnd = linkStart + link.nsRange(in: body).length
            let lineEnd = offset + length
            guard linkEnd <= lineEnd else { continue }

            out.append(TaskRowLine(
                lineIndex: index,
                form: prefix.form,
                markerRange: NSRange(
                    location: offset + prefix.markerRange.location,
                    length: prefix.markerRange.length
                ),
                checked: prefix.checked,
                link: link,
                trailing: ns.substring(with: NSRange(location: linkEnd, length: lineEnd - linkEnd))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            ))
        }
        return out
    }

    /// 一行的前缀：写法、标记区间（行内 UTF-16 偏移）、文字起点、原文方括号。
    ///
    /// 三种写法按顺序试，前一种吃掉的写法不再往下试：
    /// ① `- [ ] [[X]]` —— 与 `MarkdownStyler` 同一份复选框语法（`TodoLineSyntax`），有序列表不认；
    /// ② `- [[X]]` —— 项目符号后必须有空白，与 ① 同一条（`-[[X]]` 不是列表项）；
    /// ③ `[[X]]` —— 跳过行首缩进后必须紧跟 `[[`，有序列表 `1. [[X]]` 因此不会命中。
    /// 文字不是以链接开头时由 `rows(in:)` 的 `linkByStart` 查空挡掉。
    private static func prefix(
        of line: String
    ) -> (form: TaskRowLine.Form, markerRange: NSRange, textStart: Int, checked: Bool)? {
        // 三种写法的 `markerRange` 一律**从行首算起**（含行首缩进），与
        // `ListMarker.markerRange.location` 同一口径：视图层拿这个 location 当行的定位键
        // （`taskRowsMatchCurrentText` 还要求它是段落起点），绘制层拿它跳过 `- [[X]]` 的项目符号。
        if let parsed = TodoLineSyntax.parse(line) {
            return (.checkbox, NSRange(location: 0, length: parsed.textStart), parsed.textStart, parsed.checked)
        }

        let ns = line as NSString
        var cursor = 0
        while cursor < ns.length, isSpace(ns.character(at: cursor)) { cursor += 1 }
        guard cursor < ns.length else { return nil }

        let first = ns.character(at: cursor)
        if first == 0x2D || first == 0x2A || first == 0x2B {     // - * +
            cursor += 1
            guard cursor < ns.length, isSpace(ns.character(at: cursor)) else { return nil }
            while cursor < ns.length, isSpace(ns.character(at: cursor)) { cursor += 1 }
            return (.bullet, NSRange(location: 0, length: cursor), cursor, false)
        }

        guard first == 0x5B, cursor + 1 < ns.length, ns.character(at: cursor + 1) == 0x5B else {
            return nil
        }
        return (.bare, NSRange(location: 0, length: 0), cursor, false)
    }

    private static func isSpace(_ c: UInt16) -> Bool { c == 0x20 || c == 0x09 }
}
