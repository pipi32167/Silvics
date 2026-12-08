import Foundation

/// 列表项 + 复选框的单行解析：`[-*+] [ ] 文字`（有序列表可选）。
///
/// 全文只有这一份：`JournalTodos.items`、`JournalMerge.openTodos` 与 `TaskRowScanner`
/// 都从这里取「是否勾选 / 文字 / 标记区间」，不再各写一份循环或正则。
///
/// 区间都是**行内** UTF-16 偏移（`NSRange` 口径），换行符不在行里。
enum TodoLineSyntax {

    /// 一行的解析结果。
    struct Line: Equatable {
        /// 列表标记（`-` / `*` / `+` / `1.` / `1)`）的区间，从缩进之后算起。
        var bulletRange: NSRange
        /// 原文方括号里是 `x` / `X`。**只记录**：行内待办把它当状态，任务行不看它
        /// （任务状态在任务笔记的 `task.status` 里，见 `docs/计划-待办任务双链.md` §6.3）。
        var checked: Bool
        /// 复选框 `[ ]` 的区间。
        var checkRange: NSRange
        /// 列表标记到文字起点的区间，含 `]` 后的全部空白（不含行首缩进）。
        var markerRange: NSRange
        /// 文字起点的行内 UTF-16 偏移。
        var textStart: Int
        /// 文字起点之后的原文，**未去首尾空白**。
        var text: String
    }

    /// 解析一行。不满足「列表标记 + 空白 + `[ x/X ]` + 空白」时返回 nil。
    ///
    /// - Parameter allowsOrderedList: `1.` / `1)` 是否也算列表项。`JournalMerge` 认
    ///   （跨天要搬的有序清单不能掉），`JournalTodos` 与任务行不认（有序列表不表达待办）。
    static func parse(_ line: String, allowsOrderedList: Bool = false) -> Line? {
        let ns = line as NSString
        let length = ns.length
        var cursor = 0

        func peek(_ index: Int) -> UInt16? { index < length ? ns.character(at: index) : nil }
        func isSpace(_ c: UInt16) -> Bool { c == 0x20 || c == 0x09 }

        while let c = peek(cursor), isSpace(c) { cursor += 1 }
        let bulletStart = cursor

        if let marker = peek(cursor), marker == 0x2D || marker == 0x2A || marker == 0x2B {
            cursor += 1
        } else if allowsOrderedList, let first = peek(cursor), isDigit(first) {
            while let c = peek(cursor), isDigit(c) { cursor += 1 }
            guard let punct = peek(cursor), punct == 0x2E || punct == 0x29 else { return nil }
            cursor += 1
        } else {
            return nil
        }
        let bulletEnd = cursor

        // 标记后必须有空白（`- [ ]` 与 `-[ ]` 不是两种写法，是两种东西）。
        guard let spacer = peek(cursor), isSpace(spacer) else { return nil }
        while let c = peek(cursor), isSpace(c) { cursor += 1 }

        guard peek(cursor) == 0x5B else { return nil }     // [
        let checkStart = cursor
        cursor += 1
        guard let mark = peek(cursor), mark == 0x20 || mark == 0x78 || mark == 0x58 else { return nil }
        cursor += 1
        guard peek(cursor) == 0x5D else { return nil }     // ]
        cursor += 1
        let checkEnd = cursor

        // `]` 后必须有一个空白，与 `MarkdownStyler` 的 S09 同口径。
        guard let separator = peek(cursor), isSpace(separator) else { return nil }
        while let c = peek(cursor), isSpace(c) { cursor += 1 }

        let textStart = cursor
        return Line(
            bulletRange: NSRange(location: bulletStart, length: bulletEnd - bulletStart),
            checked: mark != 0x20,
            checkRange: NSRange(location: checkStart, length: checkEnd - checkStart),
            markerRange: NSRange(location: bulletStart, length: textStart - bulletStart),
            textStart: textStart,
            text: ns.substring(from: textStart)
        )
    }

    /// 插入点是否落在待办行的链接文字里：`- [ ] [[…`，光标在 `[[` 之后。
    ///
    /// 补全面板用它决定新建的默认类型（issue #90）：待办行里新建待办，
    /// 其他位置新建笔记。只判语法，悬空行（目标还没建）也算。
    ///
    /// - Parameter caretOffset: 插入点在**行内**的 UTF-16 偏移。
    static func isTodoRow(_ line: String, caretOffset: Int) -> Bool {
        guard let parsed = parse(line) else { return false }
        return parsed.text.hasPrefix("[[") && caretOffset >= parsed.textStart
    }

    /// `1.` / `1)` 的数字判断。与 `Character.isNumber` 同口径（含全角数字），不只看 ASCII。
    private static func isDigit(_ c: UInt16) -> Bool {
        guard let scalar = UnicodeScalar(c) else { return false }
        return Character(scalar).isNumber
    }
}
