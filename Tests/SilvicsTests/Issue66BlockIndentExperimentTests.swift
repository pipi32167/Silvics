import XCTest
@testable import Silvics

/// issue #66 追加需求 A 第 1 步：块级组件落在列表项内部时，两种解析各认成什么。
///
/// 这不是功能验收，是**判据表**：`IndentCommand` 能不能把标题 / 引用 / 围栏放宽到第 4、5 级，
/// 取决于这里的每一格。表在 `/tmp/issue66-blockindent/notes.md`，结论分两半：
/// - **标题 / 引用 / 围栏（非列表行）的第 4 / 5 级（6 / 8 个空格）认不出来**：cmark 当段落续行或
///   缩进代码块，逐行扫描却仍认引用 / 围栏，所以这些行的缩进上限仍是 2 级。
/// - **列表行不受同一条约束**：行首扫描不看前导空格数，6 / 8 个空格仍是第 4 / 5 级列表。
///   唯一的阻碍是 cmark 把无列表祖先的这类行报进 `codeBlocks`，
///   `MarkdownStyler.excludingListLines` 把列表行挖掉之后两边就一致了，
///   所以列表行的上限放到了 `ListLayout.maxLevel`（见 `testListLineWithoutAncestorIsNotACodeBlock`）。
///
/// 两种解析各管一半屏幕：
/// - `MarkdownStyler.analyze`（`swift-markdown`）给字号、`codeBlocks`、`outline`；
/// - `MarkdownStyler.scan`（逐行）给前缀压宽、列表符号、引用竖线、围栏折殁。
/// 两边不一致时用户看到的就是「标题字号 + `## ` 露原文」「围栏隐形但正文不像代码」这类半拉状态。
///
/// 两种解析各管一半屏幕：
/// - `MarkdownStyler.analyze`（`swift-markdown`）给字号、`codeBlocks`、`outline`；
/// - `MarkdownStyler.scan`（逐行）给前缀压宽、列表符号、引用竖线、围栏折殁。
/// 两边不一致时用户看到的就是「标题字号 + `## ` 露原文」「围栏隐形但正文不像代码」这类半拉状态。
final class Issue66BlockIndentExperimentTests: XCTestCase {

    /// 被问的那一行在两种解析里各自被认成了什么。
    private struct Verdict {
        var cmarkHeading = false
        var scanHeading = false
        var cmarkQuote = false
        var scanQuote = false
        var scanFence = false
        /// 整篇里有没有代码块（围栏块或缩进块）。
        var codeBlock = false
        var table = false
    }

    // MARK: - 工具

    /// 2 个空格一级；问的是 2 / 4 / 6 / 8 个空格（第 2–5 级）。
    private static let widths = [2, 4, 6, 8]

    private func pad(_ width: Int) -> String { String(repeating: " ", count: width) }

    /// 每篇正文第一行都是 `- 甲`（内容列 = 2），被问的行跟在同一段里或隔一个空行。
    private func body(_ component: [String], width: Int, blankLine: Bool = false) -> String {
        var lines = ["- 甲"]
        if blankLine { lines.append("") }
        lines += component.map { pad(width) + $0 }
        return lines.joined(separator: "\n")
    }

    /// `width` 是被问那一行的前导空格数，也是它相对于行首的偏移（前缀压宽从 `start + width` 起）。
    private func verdict(_ text: String, width: Int) -> Verdict {
        let spans = MarkdownStyler.analyze(text)
        let scan = MarkdownStyler.scan(text)
        let ns = text as NSString
        // `- 甲` 之后第一个非空白字符就是被问那一行的内容起点，往前退 `width` 个空格是行首。
        var content = ("- 甲" as NSString).length
        while content < ns.length {
            let ch = ns.character(at: content)
            guard ch == 0x20 || ch == 0x09 || ch == 0x0A || ch == 0x0D else { break }
            content += 1
        }
        let start = content - width
        var out = Verdict()
        out.cmarkHeading = spans.headings.contains { $0.range.location > start }
        out.scanHeading = scan.headings.contains { $0.location == start + width }
        out.cmarkQuote = spans.blockQuotes.contains { $0.location >= start }
        out.scanQuote = scan.quotes.contains { $0.range.location == start }
        out.scanFence = scan.fences.contains { $0.location == start + width }
        out.codeBlock = !spans.codeBlocks.isEmpty
        out.table = !TableLayout.blocks(in: text).isEmpty
        return out
    }

    // MARK: - 标题

    /// 标题当列表项的子块：cmark 认到 4 个空格，逐行扫描只认到 2 个（`leadingSpaces <= 3`）。
    ///
    /// 4 个空格这一格是「半拉」：字号与 outline 有了，`## ` 前缀不压宽，露出原文。
    func testHeadingInsideItemIsASubBlockUpToFourSpaces() {
        for width in Self.widths {
            let v = verdict(body(["## 乙"], width: width), width: width)
            let why = "\(width) 个空格的 `## 乙`"
            switch width {
            case 2:
                XCTAssertTrue(v.cmarkHeading, "\(why)：cmark 认成列表项内的标题")
                XCTAssertTrue(v.scanHeading, "\(why)：逐行扫描也认前缀")
            case 4:
                XCTAssertTrue(v.cmarkHeading, "\(why)：cmark 仍认成标题（内容列 + 2 个空格）")
                XCTAssertFalse(v.scanHeading, "\(why)：逐行扫描的前缀判据只认 ≤3 个前导空格")
            default:
                XCTAssertFalse(v.cmarkHeading, "\(why)：\(width) 个空格时 cmark 已经不是标题")
                XCTAssertFalse(v.scanHeading, "\(why)：逐行扫描也不认")
            }
            XCTAssertFalse(v.codeBlock, "\(why)：中间不空行时不进代码块（cmark 当段落续行）")
        }
    }

    /// 标题前面隔一个空行：6 / 8 个空格就是缩进代码块 —— 这是「宁可不做」的直接证据。
    func testHeadingAfterBlankLineBecomesAnIndentedCodeBlockAtSixSpaces() {
        for width in Self.widths {
            let v = verdict(body(["## 乙"], width: width, blankLine: true), width: width)
            let why = "空行之后 \(width) 个空格的 `## 乙`"
            XCTAssertEqual(v.scanHeading, width <= 2, "\(why)：逐行扫描的前缀判据只认 ≤3 个前导空格")
            XCTAssertEqual(v.codeBlock, width >= 6, "\(why)：6 / 8 个空格进缩进代码块，4 个空格仍是标题")
            if width >= 6 {
                XCTAssertFalse(v.cmarkHeading, "\(why)：cmark 把它当代码，标题字号与 outline 都没了")
            }
        }
    }

    /// 嵌套一层（祖先第 2 级，内容列 = 4）时上限跟着右移 2 格：cmark 认到 6 个空格。
    ///
    /// 这条解释了为什么不能给一个固定上限：能认到多深取决于祖先的内容列。
    func testNestedAncestorRaisesTheHeadingLimitByOneLevel() {
        for width in Self.widths {
            let text = "- 甲\n  - 乙\n" + pad(width) + "## 丙"
            let spans = MarkdownStyler.analyze(text)
            XCTAssertEqual(
                spans.headings.count, width <= 6 ? 1 : 0,
                "祖先第 2 级（内容列 = 4）时 \(width) 个空格还认不认标题"
            )
        }
    }

    // MARK: - 无列表祖先的深缩进列表行

    /// 上面三张表的缺口正在这里：**没有列表祖先**、行首是列表标记、缩进 4 / 6 / 8 个空格。
    ///
    /// 实测（本用例前身直接打印 `MarkdownStyler.analyze` 的结果，表在 `notes.md`）：
    /// `## 甲` 或 `甲段` 后面隔一个空行、再来一行 `    - 乙`，cmark 会把 `- 乙` 报进
    /// `codeBlocks`（`[{10, 3}]`）；紧跟标题不隔空行时也一样；紧跟段落时是段落续行、不报。
    /// 而逐行扫描（真正决定列表符号与左缘的那条路）一律认成第 3 / 4 / 5 级列表。
    ///
    /// 两条解析打架时用户看到的是「列表符号照画、正文是等宽字 + 灰底」的半个代码块，
    /// 所以 `analyze` 把列表行从 `codeBlocks` 里挖掉（`excludingListLines`），
    /// 让行首扫描当唯一真相。这条用例就是那个门禁的判据：新旧任一版本回退都会红。
    func testListLineWithoutAncestorIsNotACodeBlock() {
        for parent in ["## 甲", "甲段", "> 甲"] {
            for width in [4, 6, 8] {
                for blankLine in [false, true] {
                    let text = parent + (blankLine ? "\n\n" : "\n") + pad(width) + "- 乙"
                    let why = "「\(parent)\(blankLine ? " + 空行" : "")」下面 \(width) 个空格的 `- 乙`"
                    let spans = MarkdownStyler.analyze(text)
                    XCTAssertEqual(spans.codeBlocks, [], "\(why)：列表行不算代码块")
                    let listLine = (text as NSString).range(of: "- 乙")
                    XCTAssertFalse(
                        spans.codeBlocks.contains { NSIntersectionRange($0, listLine).length > 0 },
                        "\(why)：那一行本身不得落在代码块里"
                    )
                    XCTAssertEqual(
                        MarkdownStyler.scan(text).listMarkers.map(\.level),
                        [ListLayout.level(forIndent: Substring(pad(width)))],
                        "\(why)：逐行扫描按前导空格算级"
                    )
                }
            }
        }
    }

    /// 挖的只是列表行：同一个缩进块里的非列表行仍是代码。
    ///
    /// 这一条是上面那条的对称面——没有它，「列表行不算代码块」很可能被写成「有列表行就整块不算」，
    /// 于是用户在缩进代码块里写一句 `- 甲` 就把上下文的代码样式一起弄丢了。
    func testOnlyTheListLineIsRemovedFromAnIndentedCodeBlock() {
        let text = "甲段\n\n    乙行\n    - 丙"
        let spans = MarkdownStyler.analyze(text)
        let ns = text as NSString
        let codeLine = ns.range(of: "乙行")
        let listLine = ns.range(of: "- 丙")
        XCTAssertTrue(
            spans.codeBlocks.contains { NSIntersectionRange($0, codeLine).length > 0 },
            "缩进代码块里的普通行还在代码块里（段落 + 空行 + 4 个空格那条限制不变）"
        )
        XCTAssertFalse(
            spans.codeBlocks.contains { NSIntersectionRange($0, listLine).length > 0 },
            "同一块里的列表行被挖掉"
        )
        // 整块就是一个段落时不许被挖（`Issue66IndentCommandTests` 里那条 6 空格段落用例同口径）。
        XCTAssertFalse(MarkdownStyler.analyze("甲\n\n      乙").codeBlocks.isEmpty)
    }

    // MARK: - 引用

    /// 引用只靠 cmark 认到 4 个空格；6 / 8 个空格时逐行扫描仍认（竖线、压宽都在），两边打架。
    func testQuoteInsideItemIsASubBlockUpToFourSpaces() {
        for width in Self.widths {
            let v = verdict(body(["> 丙"], width: width), width: width)
            let why = "\(width) 个空格的 `> 丙`"
            XCTAssertEqual(v.cmarkQuote, width <= 4, "\(why)：≤4 个空格 cmark 认成列表项内的引用")
            XCTAssertTrue(v.scanQuote, "\(why)：逐行扫描的前缀含缩进，任何缩进都认")
            XCTAssertFalse(v.codeBlock, "\(why)：引用不是代码块")
        }
    }

    /// 引用写成 6 个空格以上时的真实处境：压宽与竖线还在，cmark 却把这一行并进上一段。
    ///
    /// 单独拎出来是因为它是「两边不一致」里最不显眼的一个 —— 看起来像引用，
    /// 但 `outline` / 段落间距 / 复制出去的重排都按普通段落算。
    func testQuoteAtSixSpacesIsRenderedButNotParsed() {
        for width in [6, 8] {
            let v = verdict(body(["> 丙"], width: width), width: width)
            XCTAssertFalse(v.cmarkQuote, "\(width) 个空格：cmark 当段落续行，不是引用")
            XCTAssertTrue(v.scanQuote, "\(width) 个空格：逐行扫描仍画出引用前缀")
        }
    }

    // MARK: - 围栏代码块

    /// 围栏只在 ≤4 个空格时两边都认。6 / 8 个空格时 cmark 整段当段落续行，
    /// 逐行扫描仍把这几行当围栏折殁 —— 围栏隐形、代码正文变成普通段落。
    func testFenceInsideItemStopsBeingAFenceAtSixSpaces() {
        for width in Self.widths {
            let v = verdict(body(["```swift", "let x = 1", "```"], width: width), width: width)
            let why = "\(width) 个空格的围栏"
            XCTAssertEqual(v.codeBlock, width <= 4, "\(why)：≤4 个空格 cmark 报围栏代码块，6 / 8 个空格里没有代码块")
            XCTAssertTrue(v.scanFence, "\(why)：逐行扫描（`fenceContentStart` 跳过缩进）任何缩进都认围栏")
        }
    }

    /// 围栏前面隔一个空行、又缩进 6 个以上时最坏：cmark 报的是**缩进代码块**（内容里含字面围栏），
    /// 逐行扫描却把首尾两行当围栏折殁。同一个文件两种解释。
    func testFenceAfterBlankLineAtSixSpacesIsAnIndentedCodeBlock() {
        for width in [6, 8] {
            let v = verdict(body(["```swift", "let x = 1", "```"], width: width, blankLine: true), width: width)
            XCTAssertTrue(v.codeBlock, "\(width) 个空格 + 空行：cmark 报缩进代码块")
            XCTAssertTrue(v.scanFence, "\(width) 个空格 + 空行：逐行扫描仍当围栏折殁")
        }
    }

    // MARK: - 段落与表格

    /// 普通段落只有「空行之后 + 6 / 8 个空格」才是缩进代码块；紧跟列表行时是段落续行，不是代码。
    func testParagraphIsCodeBlockOnlyAfterABlankLineAndSixSpaces() {
        for width in Self.widths {
            XCTAssertFalse(
                verdict(body(["丙段"], width: width), width: width).codeBlock,
                "紧跟列表行：\(width) 个空格不是代码块"
            )
            XCTAssertEqual(
                verdict(body(["丙段"], width: width, blankLine: true), width: width).codeBlock, width >= 6,
                "空行之后：\(width) 个空格 → 6 / 8 是缩进代码块"
            )
        }
    }

    /// 表格是唯一「任何缩进都认」的块，但它不看容器也不看 cmark：列表外的 pipe 文本同样成表。
    ///
    /// 记下来是为了别把「表格能认」当成「放宽缩进安全」的证据。
    func testTableIsRecognizedAtEveryIndentOutsideAnyContainer() {
        for width in Self.widths {
            XCTAssertTrue(
                verdict(body(["| a | b |", "| --- | --- |", "| 1 | 2 |"], width: width), width: width).table,
                "列表项里 \(width) 个空格的表格"
            )
            let outside = pad(width) + "| a | b |\n" + pad(width) + "| --- | --- |\n" + pad(width) + "| 1 | 2 |"
            XCTAssertTrue(TableLayout.blocks(in: outside).isEmpty == false,
                          "列表外 \(width) 个空格也成表：`TableLayout` 是纯行级识别，不看容器")
        }
    }
}
