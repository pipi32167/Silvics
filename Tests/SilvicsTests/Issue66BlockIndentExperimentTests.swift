import XCTest
@testable import Silvics

/// issue #66 追加需求 A 第 1 步：块级组件落在列表项内部时，两种解析各认成什么。
///
/// 这不是功能验收，是**判据表**：`IndentCommand` 能不能把标题 / 引用 / 围栏放宽到第 4、5 级，
/// 取决于这里的每一格。表在 `/tmp/issue66-blockindent/notes.md`，结论是
/// **第 4 / 5 级（6 / 8 个空格）认不出来**（cmark 当段落续行或缩进代码块，逐行扫描却仍认引用 / 围栏），
/// 所以缩进上限没有放宽，这几条用例把「为什么不能放宽」钉在测试里。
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
