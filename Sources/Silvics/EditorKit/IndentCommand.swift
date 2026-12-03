import Foundation

/// Tab / Shift+Tab 该改哪几个字符（issue #66 第 2 条）。
///
/// 只在正文上算区间与新文本，不碰 `NSTextView`：吸不吸附、撤不撤销、通知谁，
/// 都是 UI 层的事（`EditorView` 的 `insertTab` / `insertBacktab` 与 `Coordinator.indentLine`）。
///
/// 三条规则：
/// - **行首缩进按「级」算，一级 = 2 个空格。** 行首缩进一律改写成「2 空格 × (级 - 1)」：
///   原来用 tab 或 3 个空格缩进的行（S51 / S54）Tab 之后也落在整齐的一级上，
///   不会出现「加了 2 个空格却没升级」的假动作（tab 是 1 个字符、4 个宽度）。
/// - **列表 / 待办 / 有序最多到 `ListLayout.maxLevel` 级**（5 级 = 8 个空格），
///   而且从第 3 级起只有**上一行也是列表行**时才给（那样它才是子项）；
///   **标题、引用、普通段落只到第 2 级**（2 个空格）。理由都是同一条：
///   标题与引用只认 ≤3 个前导空格（S53），其余情况 4 个空格起是**缩进代码块**（CommonMark），
///   `swift-markdown` 会把整行当代码上色。按一次 Tab 把标题或段落变成代码块不算缩进。
///   列表行不受这条限制：行首缩进由 `MarkdownStyler` 的逐行扫描认（前缀正则 `^([ \t]*)`），
///   6 / 8 个空格仍是嵌套列表，`spans.codeBlocks` 里没有它。
/// - **围栏代码块里不做行级缩进**（那会改代码自己的层级），只在插入点补 2 个空格。
///   缩进代码块（4 个空格的段落）同理：它已经是代码，行级缩进没有意义。
enum IndentCommand {

    enum Action {
        case indent
        case outdent
    }

    /// 一次缩进要做的替换。
    ///
    /// 多行选区也只给**一处**替换：一次缩进就是一步撤销，不能拆成每行一步。
    struct Edit: Equatable {
        /// 被替换的区间。
        var range: NSRange
        /// 换上去的文本。
        var replacement: String
        /// 改完之后的新选区。
        var selection: NSRange
    }

    /// 一级缩进的宽度。
    static let spacesPerLevel = 2

    /// 标题、引用、普通段落的缩进上限（级）。上限的理由见类型注释。
    static let nonListMaxLevel = 2

    /// 第 `level` 级（从 1 起）对应的行首缩进文本。
    static func indentText(forLevel level: Int) -> String {
        String(repeating: " ", count: max(0, level - 1) * spacesPerLevel)
    }

    /// 给出这次 Tab / Shift+Tab 要做的替换；`nil` 表示正文一个字符都不该动。
    ///
    /// - Parameters:
    ///   - codeBlocks: 当前正文的代码块区间（`EditorSpans.codeBlocks`，围栏块与缩进块都算）。
    ///   - listMarkers: 当前正文解析出的列表标记。只有列表行能缩进到第 3 级及更深。
    static func edit(
        in text: String,
        selection: NSRange,
        action: Action,
        codeBlocks: [NSRange],
        listMarkers: [ListMarker]
    ) -> Edit? {
        let ns = text as NSString
        guard selection.location >= 0, NSMaxRange(selection) <= ns.length else { return nil }
        if isInCodeBlock(selection, in: ns, codeBlocks: codeBlocks) {
            return softEdit(selection, in: ns, action: action)
        }

        let starts = affectedLineStarts(in: ns, selection: selection)
        guard !starts.isEmpty else { return nil }

        /// 每一行缩进前后的样子。区间记在原文里，重建的文本按顺序拼。
        struct Line {
            var start: Int
            var contentEnd: Int
            var oldIndent: Int
            var newIndentText: String
            var changed: Bool

            var newIndent: Int { (newIndentText as NSString).length }
        }

        var lines: [Line] = []
        var rebuilt = ""
        for (index, start) in starts.enumerated() {
            let contentEnd = contentEndOfParagraph(at: start, in: ns)
            let oldIndent = leadingWhitespaceCount(in: ns, from: start, to: contentEnd)
            let oldIndentText = indentText(in: ns, at: start, length: oldIndent)
            let currentLevel = ListLayout.level(forIndent: Substring(oldIndentText))
            let isListLine = listMarkers.contains { $0.markerRange.location == start }
            let maxLevel = isListLine && canNest(in: ns, at: start, listMarkers: listMarkers)
                ? ListLayout.maxLevel
                : nonListMaxLevel
            let targetLevel: Int
            switch action {
            case .indent:
                // 到顶了就不动，而且**永远不反向缩进**：比上限还深的行（粘贴进来的深缩进）
                // 按原样留着。`min` 单独用时，第 3 级以上的非列表行会被算成 `min(4, 2) = 2`，
                // 按一次 Tab 反而从 4 个空格缩回 2 个。
                targetLevel = max(currentLevel, min(currentLevel + 1, maxLevel))
            case .outdent: targetLevel = max(currentLevel - 1, 1)
            }
            // Tab 只在真的升级时改正文（到顶了就不动，tab 与奇数个空格也不顺手归一）。
            // ⇧Tab 的用处就是「去掉一个缩进单位」：第 1 级上多出来的那 1 个空格 / 1 个 tab 也一起去掉。
            let canonical = indentText(forLevel: targetLevel)
            let changed: Bool
            let newIndentText: String
            switch action {
            case .indent:
                changed = targetLevel != currentLevel
                newIndentText = changed ? canonical : oldIndentText
            case .outdent:
                changed = canonical != oldIndentText
                newIndentText = canonical
            }
            lines.append(Line(
                start: start,
                contentEnd: contentEnd,
                oldIndent: oldIndent,
                newIndentText: newIndentText,
                changed: changed
            ))

            rebuilt += newIndentText
            rebuilt += ns.substring(with: NSRange(
                location: start + oldIndent, length: contentEnd - start - oldIndent
            ))
            if index < starts.count - 1 {
                // 行尾换行原样搬（`\r\n` 也照搬）：只换行首缩进，不动别的字符。
                let next = starts[index + 1]
                rebuilt += ns.substring(with: NSRange(location: contentEnd, length: max(0, next - contentEnd)))
            }
        }

        guard lines.contains(where: \.changed) else { return nil }
        guard let first = lines.first, let last = lines.last else { return nil }

        func map(_ index: Int) -> Int {
            var shift = 0
            for line in lines {
                if index < line.start { break }
                // 落在缩进里（含行首）：贴到新缩进之后。行首那个位置也是缩进的一部分。
                if index <= line.start + line.oldIndent {
                    return line.start + shift + line.newIndent
                }
                shift += line.newIndent - line.oldIndent
                if index <= line.contentEnd { return index + shift }
            }
            return index + shift
        }

        let mappedStart = map(selection.location)
        let mappedEnd = map(NSMaxRange(selection))
        return Edit(
            range: NSRange(location: first.start, length: last.contentEnd - first.start),
            replacement: rebuilt,
            selection: NSRange(location: mappedStart, length: max(0, mappedEnd - mappedStart))
        )
    }

    /// 这一行能不能继续往深嵌（第 3 级起，最多到 `ListLayout.maxLevel`）。
    ///
    /// 判据是「往上第一条非空行也是列表行」：`- 甲` 后面跟着 4 / 6 / 8 个空格的 `- 乙` 在 CommonMark 里
    /// 都是甲的子项；而标题、段落、或空行之后直接来一行 4 个空格缩进的东西，那是**缩进代码块**。
    /// 后者一旦被 Tab 造出来，`swift-markdown` 会把它当代码上色，列表符号与正文就变成两种排版。
    private static func canNest(in ns: NSString, at lineStart: Int, listMarkers: [ListMarker]) -> Bool {
        guard let previous = previousContentLineStart(in: ns, before: lineStart) else { return false }
        return listMarkers.contains { $0.markerRange.location == previous }
    }

    /// 往上最近一条非空行的起点。上一行就是空行时接着往上找，找不到返回 nil。
    private static func previousContentLineStart(in ns: NSString, before lineStart: Int) -> Int? {
        var index = lineStart
        while index > 0 {
            let start = ns.paragraphRange(for: NSRange(location: index - 1, length: 0)).location
            let end = contentEndOfParagraph(at: start, in: ns)
            if end > start {
                let content = ns.substring(with: NSRange(location: start, length: end - start))
                if !content.trimmingCharacters(in: .whitespaces).isEmpty { return start }
            }
            guard start < index else { return nil }
            index = start
        }
        return nil
    }

    // MARK: - 围栏 / 缩进代码块：软 Tab

    /// 代码块里只在插入点补 2 个空格（反缩进删掉插入点前最多 2 个空格）。
    ///
    /// 有选区也只补在选区起点、不替换选区：选中一段代码按 Tab 就把代码删掉太狠了。
    private static func softEdit(_ selection: NSRange, in ns: NSString, action: Action) -> Edit? {
        let indent = indentText(forLevel: 2)
        switch action {
        case .indent:
            return Edit(
                range: NSRange(location: selection.location, length: 0),
                replacement: indent,
                selection: NSRange(
                    location: selection.location + (indent as NSString).length,
                    length: selection.length
                )
            )
        case .outdent:
            var index = selection.location
            var removedChars = 0
            var removedWidth = 0
            while removedWidth < spacesPerLevel, index > 0 {
                let ch = ns.character(at: index - 1)
                if ch == 0x20 {
                    index -= 1
                    removedChars += 1
                    removedWidth += 1
                } else if ch == 0x09, removedWidth == 0 {
                    // 一个 tab 算一整级（与 `ListLayout.level(forIndent:)` 同口径）。
                    index -= 1
                    removedChars += 1
                    removedWidth = spacesPerLevel
                } else {
                    break
                }
            }
            guard removedChars > 0 else { return nil }
            return Edit(
                range: NSRange(location: index, length: removedChars),
                replacement: "",
                selection: NSRange(location: index, length: selection.length)
            )
        }
    }

    /// 插入点所在的那一行落在代码块里（含围栏行本身）。
    ///
    /// 判据按**行**给，不按插入点：围栏行的行首（块起点）与块内任意位置是同一行，
    /// 按插入点判会让「点在围栏行最左边按 Tab」变成整行缩进，同一行两种行为。
    /// 不用 `continueListOnNewline` 那个 `caret > 起点` 口径：那是为了「回车在块起点要能续列表」。
    private static func isInCodeBlock(_ selection: NSRange, in ns: NSString, codeBlocks: [NSRange]) -> Bool {
        guard !codeBlocks.isEmpty else { return false }
        let start = paragraphStart(in: ns, at: selection.location)
        let end = contentEndOfParagraph(at: start, in: ns)
        return codeBlocks.contains { block in
            start < block.location + block.length && end > block.location
        }
    }

    // MARK: - 行

    /// 选区覆盖到的每一行的起点，升序。
    ///
    /// 末行按「最后一个被选中的字符」算：选区正好停在下一行行首（最后一个字符是换行）时，
    /// 下一行不算选中 —— 与 TextEdit / VS Code 一致。
    private static func affectedLineStarts(in ns: NSString, selection: NSRange) -> [Int] {
        guard ns.length > 0 else { return [0] }
        let first = paragraphStart(in: ns, at: selection.location)
        let end = NSMaxRange(selection)
        var lastIndex = end
        if selection.length > 0, end > first, end <= ns.length, isLineBreak(ns.character(at: end - 1)) {
            lastIndex = end - 1
        }
        let last = paragraphStart(in: ns, at: lastIndex)

        var starts: [Int] = []
        var cursor = first
        while true {
            starts.append(cursor)
            let paragraph = ns.paragraphRange(for: NSRange(location: cursor, length: 0))
            let next = paragraph.location + paragraph.length
            guard next > cursor, cursor < last else { break }
            cursor = next
        }
        return starts
    }

    /// 某个偏移所在段落的起点。文末（`index == length`）按最后一个字符算。
    private static func paragraphStart(in ns: NSString, at index: Int) -> Int {
        guard ns.length > 0 else { return 0 }
        let probe = min(max(0, index), ns.length - 1)
        return ns.paragraphRange(for: NSRange(location: probe, length: 0)).location
    }

    /// 段落内容末尾（不含行尾换行）。
    private static func contentEndOfParagraph(at start: Int, in ns: NSString) -> Int {
        guard ns.length > 0 else { return 0 }
        let paragraph = ns.paragraphRange(for: NSRange(location: min(start, ns.length - 1), length: 0))
        var end = paragraph.location + paragraph.length
        while end > start, isLineBreak(ns.character(at: end - 1)) { end -= 1 }
        return end
    }

    private static func leadingWhitespaceCount(in ns: NSString, from start: Int, to end: Int) -> Int {
        var count = 0
        var index = start
        while index < end {
            let ch = ns.character(at: index)
            guard ch == 0x20 || ch == 0x09 else { break }
            count += 1
            index += 1
        }
        return count
    }

    private static func indentText(in ns: NSString, at start: Int, length: Int) -> String {
        guard length > 0 else { return "" }
        return ns.substring(with: NSRange(location: start, length: length))
    }

    private static func isLineBreak(_ ch: unichar) -> Bool {
        ch == 0x0A || ch == 0x0D
    }
}
