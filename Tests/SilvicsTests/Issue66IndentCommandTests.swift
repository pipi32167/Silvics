import XCTest
@testable import Silvics

/// issue #66 第 2 条：Tab 该做行级缩进，不是往插入点插一个字面制表符。
///
/// 判据全在纯函数上（`IndentCommand` / `CollapsedPrefix.forwardCaret`），
/// 不建 `NSTextView`：行级缩进的每一处都是「正文里哪几个字符换成什么」。
///
/// 规则表（与 `docs/acceptance/keys-…/report.md` 一致）：
/// - 一级 = 2 个空格；行首缩进一律改写成「2 空格 × (级 - 1)」，tab 与 3 个空格都归一。
/// - 列表 / 待办 / 有序到第 5 级（8 个空格，`ListLayout.maxLevel`），不看上一行是什么；
///   标题、引用、普通段落只到第 2 级（2 个空格）—— 4 个前导空格会让它们不再是它们（S53）。
/// - 围栏代码块里不做行级缩进，只在插入点补 2 个空格。
final class Issue66IndentCommandTests: XCTestCase {

    // MARK: - 工具

    /// 代码块区间在真实调用方那里来自 `EditorSpans.codeBlocks`（`swift-markdown` 解析）。
    /// 这里只按「整篇就是这个围栏块」给：围栏用例的正文本来就只有一块。
    /// 大多数用例不需要解析正文，这里把 `codeBlocks` 当空（围栏用例自己给一整块）；
    /// 需要同时钉住「渲染端认不认」的用 `liveEdit`。
    private func edit(
        _ text: String,
        _ selection: NSRange,
        _ action: IndentCommand.Action
    ) -> IndentCommand.Edit? {
        let length = (text as NSString).length
        let codeBlocks = text.hasPrefix("```") ? [NSRange(location: 0, length: length)] : []
        return IndentCommand.edit(
            in: text,
            selection: selection,
            action: action,
            codeBlocks: codeBlocks,
            listMarkers: MarkdownStyler.listMarkers(in: text)
        )
    }

    private func edit(_ text: String, caret: Int, _ action: IndentCommand.Action) -> IndentCommand.Edit? {
        edit(text, NSRange(location: caret, length: 0), action)
    }

    private func applied(_ text: String, _ edit: IndentCommand.Edit?) -> String {
        guard let edit else { return text }
        return (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
    }

    // MARK: - 一级 = 2 个空格，行首缩进按级改写

    func testTabIndentsEachBlockKindByOneLevel() {
        let cases = [
            "- 甲", "  - 甲",
            "1. 甲", "  1. 甲",
            "- [ ] 甲", "  - [ ] 甲",
            "## 甲", "  ## 甲",
            "> 甲", "  > 甲",
            "甲", "  甲",
        ]
        for offset in stride(from: 0, to: cases.count, by: 2) {
            let before = cases[offset]
            let after = cases[offset + 1]
            let result = applied(before, edit(before, caret: 0, .indent))
            XCTAssertEqual(result, after, "「\(before)」Tab 应加一级（2 个空格）")
        }
    }

    func testTabWritesCaretAfterTheNewIndent() {
        // 插入点在行首：Tab 之后要停在缩进之后，接着打字才是正文。
        let edit = edit("甲", caret: 0, .indent)
        XCTAssertEqual(edit?.selection, NSRange(location: 2, length: 0))
    }

    func testTabKeepsCaretRelativeToTextInsideTheLine() {
        // 插入点在正文中间：行首多了 2 个字符，插入点跟着右移 2 格。
        let text = "甲乙丙丁"
        let edit = edit(text, caret: 2, .indent)
        XCTAssertEqual(applied(text, edit), "  甲乙丙丁")
        XCTAssertEqual(edit?.selection, NSRange(location: 4, length: 0))
    }

    func testTabNormalizesTabAndOddSpaceIndentToLevels() {
        // `\t` 是 1 个字符、4 个宽度（S51）：再往后加 2 个空格只到 3 个单位，看起来没动。
        // 所以按级改写：tab 那一行是第 2 级，Tab 之后写成第 3 级的 4 个空格。
        // 上一行必须是列表行，否则 4 个空格是缩进代码块（见下面那条用例）。
        XCTAssertEqual(applied("- 甲\n\t- 乙", edit("- 甲\n\t- 乙", caret: 4, .indent)), "- 甲\n    - 乙")
        // 3 个空格也是第 2 级（S54），Tab 之后写成第 3 级。
        XCTAssertEqual(applied("- 甲\n   - 乙", edit("- 甲\n   - 乙", caret: 4, .indent)), "- 甲\n    - 乙")
    }

    // MARK: - 上限

    func testTabStopsAtLevelFiveForListLines() {
        // 逐级往上：2 → 4 → 6 → 8 个空格，第 5 级到顶。
        var text = "- 甲\n  - 乙"
        for expected in ["- 甲\n    - 乙", "- 甲\n      - 乙", "- 甲\n        - 乙"] {
            guard let edit = listEdit(text, caret: 4) else {
                return XCTFail("「\(text.debugDescription)」还该能再升一级")
            }
            text = applied(text, edit)
            XCTAssertEqual(text, expected)
        }
        XCTAssertNil(listEdit(text, caret: 4), "第 5 级（8 个空格）到顶，Tab 不改正文")
        // 比上限还深的缩进（粘贴进来的）也不反向缩进：Tab 一个字符都不动。
        XCTAssertNil(listEdit("- 甲\n          - 乙", caret: 4), "超过 5 级也不反向缩进")
        XCTAssertNil(listEdit("- 甲\n        - [ ] 乙", caret: 4), "待办也到 5 级为止，Tab 不再插字面 tab")
    }

    /// 只吃 `IndentCommand` 的纯缩进逻辑，`codeBlocks` 当空（列表行本来就不该在代码块里）。
    /// 需要确认「没被当成代码块」的用例用 `liveEdit`。
    private func listEdit(
        _ text: String,
        caret: Int,
        action: IndentCommand.Action = .indent
    ) -> IndentCommand.Edit? {
        IndentCommand.edit(
            in: text,
            selection: NSRange(location: caret, length: 0),
            action: action,
            codeBlocks: [],
            listMarkers: MarkdownStyler.listMarkers(in: text)
        )
    }

    /// 真实调用方的输入：`codeBlocks` 也走 `MarkdownStyler.analyze`。
    ///
    /// 用得很少：`analyze` 比 `listMarkers` 贵得多，只有需要同时钉住「渲染端认不认」时才用它。
    private func liveEdit(
        _ text: String,
        caret: Int,
        action: IndentCommand.Action = .indent
    ) -> IndentCommand.Edit? {
        IndentCommand.edit(
            in: text,
            selection: NSRange(location: caret, length: 0),
            action: action,
            codeBlocks: MarkdownStyler.analyze(text).codeBlocks,
            listMarkers: MarkdownStyler.listMarkers(in: text)
        )
    }

    func testDeepLevelsDoNotNeedAParentListItem() {
        // 第 2 级（2 个空格）任何时候都给：2 个空格的段落、标题、引用都还是它们自己。
        // 插入点在列表行起点 = 6（`## 标题` 占 0–4，第 5 个字符是换行符，那一格算上一行）。
        XCTAssertEqual(applied("## 标题\n- 甲", listEdit("## 标题\n- 甲", caret: 6)), "## 标题\n  - 甲")
        // 第 3 级起也不再要「上一行也是列表行」（issue #66 实测：标题下面那行按一次 Tab 就不动了）。
        // 列表行的层级只看行首缩进；6 / 8 个空格的列表行不进 `codeBlocks`（`excludingListLines`），
        // 所以不会再出现「Tab 一下变缩进代码块」。
        for text in ["## 标题\n  - 甲", "段落\n  - 甲", "\n  - 甲"] {
            let caret = (text as NSString).range(of: "- 甲").location
            XCTAssertEqual(
                applied(text, listEdit(text, caret: caret)),
                (text as NSString).replacingCharacters(in: NSRange(location: caret, length: 0), with: "  "),
                "「\(text.debugDescription)」还应再升一级"
            )
        }
        // 上一行是列表行的时候照旧能嵌下去。
        XCTAssertEqual(applied("- 甲\n  - 乙", listEdit("- 甲\n  - 乙", caret: 4)), "- 甲\n    - 乙")
        XCTAssertEqual(applied("- 甲\n    - 乙", listEdit("- 甲\n    - 乙", caret: 4)), "- 甲\n      - 乙")
        XCTAssertEqual(applied("- 甲\n      - 乙", listEdit("- 甲\n      - 乙", caret: 4)), "- 甲\n        - 乙")
    }

    /// 用户实测的那篇日记：`## 2` 下面紧跟一行 `- 甲`，连按四次 Tab 到 8 个空格，第五次不动。
    ///
    /// 与上面几条的区别是它也把**渲染端的判据**带上了：每一步都用真实 `EditorSpans.codeBlocks`
    /// （`MarkdownStyler.analyze`）喂给 `IndentCommand`，并断言这几行始终不是代码块。
    /// 只有这样才能同时钉住两件事：Tab 不软插入、没被当成缩进代码块上色。
    func testListLineUnderHeadingOrParagraphReachesLevelFiveWithoutBecomingCode() {
        for prefix in ["## 标题\n\n", "段落\n\n", ""] {
            let why = prefix.isEmpty ? "文首" : "「\(prefix.hasPrefix("#") ? "标题" : "段落") + 空行」之后"
            var text = prefix + "- 甲"
            for level in 2...ListLayout.maxLevel {
                let caret = (text as NSString).range(of: "- 甲").location
                guard let edit = liveEdit(text, caret: caret) else {
                    return XCTFail("\(why)：第 \(level - 1) 级还该能再升一级")
                }
                text = applied(text, edit)
                XCTAssertEqual(
                    text, prefix + IndentCommand.indentText(forLevel: level) + "- 甲",
                    "\(why)：第 \(level) 级（\(IndentCommand.indentText(forLevel: level).count) 个空格）"
                )
                XCTAssertEqual(
                    MarkdownStyler.analyze(text).codeBlocks, [],
                    "\(why)：第 \(level) 级的列表行不许被当成代码块"
                )
            }
            // 第 5 级到顶：Tab 一个字符都不动。
            let top = (text as NSString).range(of: "- 甲").location
            XCTAssertNil(liveEdit(text, caret: top), "\(why)：第 5 级到顶，Tab 不改正文")

            // ⇧Tab 逐级退回第 1 级，每一级都还不是代码块。
            for level in stride(from: ListLayout.maxLevel - 1, through: 1, by: -1) {
                let caret = (text as NSString).range(of: "- 甲").location
                guard let edit = liveEdit(text, caret: caret, action: .outdent) else {
                    return XCTFail("\(why)：第 \(level + 1) 级还该能再退一级")
                }
                text = applied(text, edit)
                XCTAssertEqual(text, prefix + IndentCommand.indentText(forLevel: level) + "- 甲")
                XCTAssertEqual(MarkdownStyler.analyze(text).codeBlocks, [], "\(why)：⇧Tab 之后也不是代码块")
            }
            XCTAssertNil(liveEdit(text, caret: (text as NSString).range(of: "- 甲").location, action: .outdent),
                         "\(why)：第 1 级上 ⇧Tab 不改正文")
        }
    }

    /// 6 / 8 个空格在 CommonMark 里是缩进代码块，但它前面是列表行时就只是**更深的子项**。
    ///
    /// 一行代码都不能改：判据全在解析结果上（列表标记认出来、`codeBlocks` 里没有它）。
    func testSixAndEightSpaceListLinesAreListsNotCodeBlocks() {
        let text = "- 一级\n  - 二级\n    - 三级\n      - 四级\n        - 五级\n收尾"
        XCTAssertEqual(MarkdownStyler.listMarkers(in: text).map(\.level), [1, 2, 3, 4, 5])
        XCTAssertEqual(MarkdownStyler.analyze(text).codeBlocks, [], "五级嵌套列表不是代码块")
        // 单独一段 6 / 8 个空格的正文仍然是缩进代码块（那条限制还在，别被上面的用例带没）。
        XCTAssertFalse(MarkdownStyler.analyze("甲\n\n      乙").codeBlocks.isEmpty)
    }

    func testShiftTabWalksAllTheWayBackFromLevelFive() {
        var text = "- 甲\n        - 乙"
        for expected in ["- 甲\n      - 乙", "- 甲\n    - 乙", "- 甲\n  - 乙", "- 甲\n- 乙"] {
            guard let edit = listEdit(text, caret: 4, action: .outdent) else {
                return XCTFail("「\(text.debugDescription)」还该能再退一级")
            }
            text = applied(text, edit)
            XCTAssertEqual(text, expected)
        }
        XCTAssertNil(listEdit(text, caret: 4, action: .outdent), "第 1 级上 ⇧Tab 不改正文")
    }

    func testTabStopsAtLevelTwoForHeadingQuoteAndParagraph() {
        // 4 个前导空格的标题、引用不再是标题、引用（S53 / CommonMark）。
        // 4 个空格的普通段落是缩进代码块，`swift-markdown` 会把它当代码块上色。
        for line in ["  ## 甲", "  > 甲", "  甲"] {
            XCTAssertNil(edit(line, caret: 0, .indent), "「\(line)」已到上限，Tab 不改正文")
        }
    }

    // MARK: - Shift+Tab

    func testShiftTabOutdentsOneLevel() {
        let cases = [
            "  - 甲", "- 甲",
            "    - 甲", "  - 甲",
            "  ## 甲", "## 甲",
            "  甲", "甲",
        ]
        for offset in stride(from: 0, to: cases.count, by: 2) {
            let before = cases[offset]
            let after = cases[offset + 1]
            XCTAssertEqual(
                applied(before, edit(before, caret: 0, .outdent)), after,
                "「\(before)」⇧Tab 应减一级"
            )
        }
    }

    func testShiftTabNormalizesTabAndOddSpaceIndent() {
        XCTAssertEqual(applied("\t- 甲", edit("\t- 甲", caret: 0, .outdent)), "- 甲")
        XCTAssertEqual(applied("   - 甲", edit("   - 甲", caret: 0, .outdent)), "- 甲")
        XCTAssertEqual(applied(" - 甲", edit(" - 甲", caret: 0, .outdent)), "- 甲")
    }

    func testShiftTabAtTopLevelDoesNotChangeTheBody() {
        XCTAssertNil(edit("- 甲", caret: 0, .outdent))
        XCTAssertNil(edit("## 甲", caret: 0, .outdent))
        XCTAssertNil(edit("甲", caret: 0, .outdent))
    }

    // MARK: - 多行选区

    func testMultiLineSelectionIndentsEveryLineAndKeepsTheSelection() {
        let text = "- 甲\n- 乙\n- 丙"
        guard let edit = edit(text, NSRange(location: 0, length: 6), .indent) else {
            return XCTFail("应该给出一处替换")
        }
        let result = applied(text, edit)
        XCTAssertEqual(result, "  - 甲\n  - 乙\n- 丙", "选中两行就缩进两行，第三行不动")
        // 选区跟着插入的缩进一起长：两行各 +2，起点也 +2，所以长度 6 → 8。
        XCTAssertEqual(edit.selection, NSRange(location: 2, length: 8))
        // 真正要保的是「选中的还是原来那段正文」：区间跟着插入的缩进一起往后挪，
        // 起点 +2 让掉第一行新加的缩进，长度 +2 收进第二行新加的缩进，
        // 所以选中子串是「原文第一行 + 第二行的两个空格」，不是带前导空格的整段。
        XCTAssertEqual(
            (result as NSString).substring(with: edit.selection), "- 甲\n  - ",
            "选区端点围着原来那段文字，没有被缩进挤到别处"
        )
    }

    func testSelectionEndingRightAfterNewlineDoesNotTouchTheNextLine() {
        // 选区正好停在下一行行首（最后一个字符是换行）：下一行不算被选中。
        let text = "- 甲\n- 乙"
        XCTAssertEqual(applied(text, edit(text, NSRange(location: 0, length: 4), .indent)), "  - 甲\n- 乙")
    }

    func testSelectionInsideOneLineOnlyIndentsThatLine() {
        let text = "甲乙丙\n丁"
        let result = applied(text, edit(text, NSRange(location: 1, length: 1), .indent))
        XCTAssertEqual(result, "  甲乙丙\n丁")
    }

    func testMultiLineShiftTabOutdentsEachLine() {
        let text = "  - 甲\n    - 乙"
        let result = applied(text, edit(text, NSRange(location: 0, length: 10), .outdent))
        XCTAssertEqual(result, "- 甲\n  - 乙")
    }

    // MARK: - 一次替换

    func testMultiLineIndentIsASingleEdit() {
        // 一次缩进 = 一次替换 = 一步撤销。分成多次替换会在撤销栈里留下半截状态。
        let text = "- 甲\n- 乙"
        guard let edit = edit(text, NSRange(location: 0, length: 7), .indent) else {
            return XCTFail("应该给出一处替换")
        }
        XCTAssertEqual(edit.range, NSRange(location: 0, length: 7))
        XCTAssertEqual(edit.replacement, "  - 甲\n  - 乙")
    }

    // MARK: - 围栏代码块

    func testTabInsideFenceInsertsTwoSpacesAtTheCaret() {
        let text = "```swift\nlet a = 1\n```"
        let caret = (text as NSString).range(of: "let a = 1").location + 9
        guard let edit = edit(text, caret: caret, .indent) else { return XCTFail("代码块里应该有替换") }
        XCTAssertEqual(edit.range, NSRange(location: caret, length: 0), "只在插入点补空格，不动整行")
        XCTAssertEqual(edit.replacement, "  ")
        XCTAssertEqual(applied(text, edit), "```swift\nlet a = 1  \n```")
    }

    func testTabOnTheFenceLineItselfIsSoft() {
        let text = "```swift\nlet a = 1\n```"
        let fence = (text as NSString).range(of: "```swift").location
        guard let edit = edit(text, caret: fence, .indent) else { return XCTFail("围栏行也按代码块算") }
        XCTAssertEqual(edit.range, NSRange(location: fence, length: 0))
        XCTAssertEqual(edit.replacement, "  ")
    }

    func testShiftTabInsideFenceRemovesUpToTwoSpacesBeforeTheCaret() {
        let text = "```\nab  \n```"
        let caret = (text as NSString).range(of: "ab").location + 4
        guard let edit = edit(text, caret: caret, .outdent) else { return XCTFail("应该删掉两个空格") }
        XCTAssertEqual(edit.range, NSRange(location: caret - 2, length: 2))
        XCTAssertEqual(applied(text, edit), "```\nab\n```")
    }

    func testShiftTabInsideFenceWithoutLeadingSpacesDoesNothing() {
        let text = "```\nab\n```"
        let caret = (text as NSString).range(of: "ab").location + 2
        XCTAssertNil(edit(text, caret: caret, .outdent))
    }

    func testTabWithSelectionInsideFenceDoesNotDeleteTheSelection() {
        // 有选区时也只在选区起点补空格，不把选区里的代码换掉。
        let text = "```\nabcdef\n```"
        let start = (text as NSString).range(of: "abc").location
        guard let edit = edit(text, NSRange(location: start, length: 3), .indent) else {
            return XCTFail("应该有替换")
        }
        XCTAssertEqual(edit.range, NSRange(location: start, length: 0))
        XCTAssertEqual(applied(text, edit), "```\n  abcdef\n```")
        XCTAssertEqual(edit.selection, NSRange(location: start + 2, length: 3))
    }

    // MARK: - 空行与空正文

    func testTabOnEmptyLineInsertsOneLevel() {
        let text = "甲\n\n乙"
        let edit = edit(text, caret: 2, .indent)
        XCTAssertEqual(applied(text, edit), "甲\n  \n乙")
        XCTAssertEqual(edit?.selection, NSRange(location: 4, length: 0))
    }

    func testTabInEmptyNoteInsertsOneLevel() {
        let edit = edit("", caret: 0, .indent)
        XCTAssertEqual(applied("", edit), "  ")
        XCTAssertEqual(edit?.selection, NSRange(location: 2, length: 0))
    }

    func testEmptyLinesInASelectionAreIndentedAndOutdentedBack() {
        let text = "- 甲\n\n- 乙"
        let indented = applied(text, edit(text, NSRange(location: 0, length: 8), .indent))
        XCTAssertEqual(indented, "  - 甲\n  \n  - 乙")
        XCTAssertEqual(
            applied(indented, edit(indented, NSRange(location: 0, length: 14), .outdent)),
            text
        )
    }

    // MARK: - 前缀末尾往右一格

    func testForwardCaretStepsIntoTheBodyFromAPrefixEnd() {
        // `- [ ] ` = 24..<30；插入点停在 30（正文起点）时，→ 要落到 31。
        let prefix = NSRange(location: 24, length: 6)
        XCTAssertEqual(CollapsedPrefix.forwardCaret(after: 30, in: [prefix], limit: 82), 31)
    }

    func testForwardCaretIgnoresPositionsThatAreNotAPrefixEnd() {
        let prefix = NSRange(location: 24, length: 6)
        XCTAssertNil(CollapsedPrefix.forwardCaret(after: 24, in: [prefix], limit: 82), "前缀起点不归它管")
        XCTAssertNil(CollapsedPrefix.forwardCaret(after: 27, in: [prefix], limit: 82), "前缀内部先吸附")
        XCTAssertNil(CollapsedPrefix.forwardCaret(after: 31, in: [prefix], limit: 82), "正文里 AppKit 自己能走")
    }

    func testForwardCaretStopsAtTheEndOfTheText() {
        let prefix = NSRange(location: 0, length: 2)
        XCTAssertNil(CollapsedPrefix.forwardCaret(after: 2, in: [prefix], limit: 2), "正文起点就是文末，无处可去")
    }
}
