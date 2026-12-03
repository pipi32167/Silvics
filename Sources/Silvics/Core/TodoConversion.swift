import Foundation

/// 行内待办转待办（任务）：正文改写与建任务两半。
///
/// 规则见 `docs/计划-待办任务双链.md` §6.5 与用例 T20 / T21：
///
/// 1. 取行内待办的文字当待办标题；
/// 2. 用这段文字建一条 `status = todo` 的待办，正文留给任务模板（第 5 步）；
/// 3. 把这一行的 `- [ ] 文字` 改成 `- [ ] [[文字]]`，复选框与标记原样保留。
///
/// 重名时不动正文，也不建第二条（T21）。改正文是纯函数，建任务是仓储动作：
/// 界面层拿到改写后的正文后整篇替换，替换走 `applyExternalText`（§6.5）。
enum TodoConversion {

    /// 跳过的一条。
    struct Skipped: Equatable {
        /// 这一行的原文（已去首尾空白）。
        var title: String
        var reason: Reason

        enum Reason: Equatable {
            /// 已有同名笔记（待办、笔记或剪藏）：不建、不改正文（T21）。
            case duplicate
            /// 文字为空，或含 `[` `]` `|` 这类包不进 `[[ ]]` 的字符。
            case unwrappable
        }
    }

    /// 一次转换的结果。
    struct Result: Equatable {
        /// 改写后的正文。没有可转换的行时与传入的正文逐字节相同。
        var body: String
        /// 建出的待办标题，按出现顺序。
        var created: [String]
        /// 跳过的一条条，带上原因。
        var skipped: [Skipped]
    }

    /// 这段文字能不能直接包进 `[[ ]]`。
    ///
    /// `[` `]` 会破坏链接语法，`|` 是显示名的分隔符（`[[标题|显示名]]`），
    /// 包进去目标就变了一半。这类行原样留着，用户自己决定怎么写。
    static func isWrappable(_ title: String) -> Bool {
        !title.isEmpty && !title.contains(where: { "[].|\n\r".contains($0) })
    }

    /// 把 `lineIndex` 这一行行内待办的文字换成 `[[title]]`。
    ///
    /// 标记（`- [ ] `）、缩进与行尾的 `\r` 原样保留；文字前后的空白随文字一起换掉，
    /// 结果就是 `- [ ] [[标题]]`。这一行不是行内待办时返回 nil（正文刚变过就是这么来的）。
    static func wrappingLink(in body: String, at lineIndex: Int, title: String) -> String? {
        let ns = body as NSString
        var offset = 0
        var current = 0
        while offset <= ns.length {
            let rest = NSRange(location: offset, length: ns.length - offset)
            let newline = ns.range(of: "\n", range: rest)
            let lineEnd = newline.location == NSNotFound ? ns.length : newline.location
            if current == lineIndex {
                let raw = ns.substring(with: NSRange(location: offset, length: lineEnd - offset))
                let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
                guard let parsed = TodoLineSyntax.parse(line) else { return nil }
                // 末尾的 `\r` 不属于这一行的正文：替换区间停在它前面。
                let textEnd = lineEnd - (raw.hasSuffix("\r") ? 1 : 0)
                let range = NSRange(location: offset + parsed.textStart, length: textEnd - offset - parsed.textStart)
                guard range.location >= 0, NSMaxRange(range) <= ns.length else { return nil }
                let mutable = NSMutableString(string: body)
                mutable.replaceCharacters(in: range, with: "[[\(title)]]")
                return mutable as String
            }
            guard newline.location != NSNotFound else { return nil }
            offset = lineEnd + 1
            current += 1
        }
        return nil
    }
}

extension GRDBNoteRepository {

    /// 把正文里的行内待办转成待办（§6.5）。
    ///
    /// - Parameter lineIndices: `nil` = 本篇全部行内待办；给了行号就只转这几行，其余原样。
    ///
    /// 不算行内待办的行一律不动：围栏代码块里的（与 `JournalTodos` 同一份行解析）、
    /// 已经是任务行的（`taskRowLines`，含悬空行）。所以重复跑是幂等的。
    /// 判重走 `titleTaken`：同名的不建待办、也不改正文（T21）。
    ///
    /// 只负责建待办与算出新正文，**不保存日记**：保存与整篇替换由调用方做。
    func convertInlineTodos(in note: Note, lineIndices: [Int]?) throws -> TodoConversion.Result {
        let wanted = lineIndices.map(Set.init)
        let taskLines = try taskRowLines(in: note.body)
        let items = JournalTodos.items(in: note.body, skippingLines: taskLines)
            .filter { wanted?.contains($0.lineIndex) ?? true }

        var body = note.body
        var created: [String] = []
        var skipped: [TodoConversion.Skipped] = []
        for item in items {
            let title = item.text
            guard TodoConversion.isWrappable(title) else {
                skipped.append(TodoConversion.Skipped(title: title, reason: .unwrappable))
                continue
            }
            if try titleTaken(TextNormalizer.key(title), excluding: "") {
                skipped.append(TodoConversion.Skipped(title: title, reason: .duplicate))
                continue
            }
            guard let next = TodoConversion.wrappingLink(in: body, at: item.lineIndex, title: title) else {
                skipped.append(TodoConversion.Skipped(title: title, reason: .unwrappable))
                continue
            }
            // 先建待办再改正文：建失败就整条跳过，正文不会出现指向不存在待办的链接。
            _ = try createTodoTask(title: title)
            body = next
            created.append(title)
        }
        return TodoConversion.Result(body: body, created: created, skipped: skipped)
    }
}
