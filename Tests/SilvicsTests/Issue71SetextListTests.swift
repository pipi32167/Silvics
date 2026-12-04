import XCTest
@testable import Silvics

/// issue #71 第 2 条：无序列表的空条目按 Tab 之后，上面一行变成二级标题、那一行多出 `-`。
///
/// 根因：缩进本身是对的（`- ` → `  - `），但 `swift-markdown` 把「`- 乙` 后面跟一行只有
/// 短划线的 `  -`」读成 Setext 二级标题下划线。逐行扫描说那一行是第 2 级列表项，
/// 两套判断打架：上一行按 H2 排（字变大），下划线行又按标题下划线处理（插入点进去时
/// 露成可见色，看起来多了一个 `-`）。
///
/// 判据：**列表行的下一行如果只是 1–3 个 `-`，一律按空列表项算，不是标题下划线。**
/// 真 Setext（`甲\n---`、`- 甲\n  ===`）不受影响。
final class Issue71SetextListTests: XCTestCase {

    private func spans(_ text: String) -> EditorSpans {
        MarkdownStyler.analyze(text, lineScan: MarkdownStyler.scan(text))
    }

    private func levels(_ text: String) -> [Int] {
        MarkdownStyler.listMarkers(in: text).map(\.level)
    }

    // MARK: - 空列表项不是标题下划线

    /// issue 里的原样正文：三条无序列表，插入点在最后一条（空条目）末尾按 Tab。
    func testEmptyListItemTabDoesNotBecomeHeading() {
        let before = "- 早上 6 点叫九九起床补英语作业。\n- 晚上回家\n- "
        let after = "- 早上 6 点叫九九起床补英语作业。\n- 晚上回家\n  - "

        XCTAssertTrue(spans(before).headings.isEmpty, "Tab 之前就不该有标题")
        let result = spans(after)
        XCTAssertTrue(result.headings.isEmpty, "上一行不能变成二级标题：\(result.headings)")
        XCTAssertTrue(result.setextUnderlines.isEmpty, "第 3 行的 `-` 不是下划线：\(result.setextUnderlines)")
        XCTAssertTrue(result.outline.isEmpty, "大纲里不该凭空多一个二级标题")
        XCTAssertEqual(levels(after), [1, 1, 2], "第 3 行仍是第 2 级列表项")
    }

    /// 同一个 bug 的几种写法：末尾有没有空格 / 换行、缩进几级都成立。
    func testEmptyListItemVariantsAreNotHeadings() {
        let cases: [(text: String, levels: [Int], why: String)] = [
            ("- 甲\n- 乙\n  - ", [1, 1, 2], "带尾空格的空条目（issue 原样）"),
            ("- 甲\n- 乙\n  -", [1, 1], "删掉尾空格的空条目：`-` 后无空格不算列表项（S28），仍不当标题"),
            ("- 甲\n- 乙\n  - \n", [1, 1, 2], "文末还有换行"),
            ("- 甲\n- 乙\n    - ", [1, 1, 3], "第 3 级的空条目"),
            ("- [ ] 甲\n- 乙\n  - [ ] ", [1, 1, 2], "空待办条目"),
            ("* 甲\n* 乙\n  * ", [1, 1, 2], "星号项目符号"),
            ("1. 甲\n1. 乙\n  1. ", [1, 1, 2], "有序列表的空条目"),
            ("> 引用\n- 乙\n  - ", [1, 2], "引用行之后：正文行仍是列表行"),
        ]
        for item in cases {
            let result = spans(item.text)
            XCTAssertTrue(result.headings.isEmpty, "\(item.why)：不该有标题 \(result.headings)")
            XCTAssertTrue(result.setextUnderlines.isEmpty, "\(item.why)：不该有下划线")
            XCTAssertEqual(levels(item.text), item.levels, "\(item.why)：层级")
        }
    }

    /// 空条目本身必须是「可编辑的空列表项」：正文里就是 `  - `，点进去接着打字不吞字符。
    func testEmptyListItemKeepsItsMarkerRange() {
        let text = "- 甲\n  - "
        let marker = MarkdownStyler.listMarkers(in: text).last
        XCTAssertEqual(marker?.markerRange, NSRange(location: 4, length: 4), "缩进 + `- ` 一起算前缀")
        XCTAssertEqual(marker?.level, 2)
        XCTAssertEqual(marker?.indentChars, 2)
    }

    // MARK: - 真 Setext 不受影响

    func testRealSetextHeadingsStillWork() {
        let h2 = "甲\n---"
        XCTAssertEqual(spans(h2).headings.map(\.level), [2], "普通段落 + `---` 仍是二级标题")
        XCTAssertEqual(spans(h2).setextUnderlines.count, 1, "下划线行仍要折殁")

        let h1 = "甲\n==="
        XCTAssertEqual(spans(h1).headings.map(\.level), [1], "`===` 是一级标题")

        let listAsHeadingBody = "- 甲\n  ==="
        XCTAssertEqual(spans(listAsHeadingBody).headings.map(\.level), [1],
                       "`=` 下划线不是空列表项，列表里的 Setext 一级标题保留")

        // 规则故意定在 1–3 个 `-`：4 个以上不是「缩进后的空列表项」的写法，保守地仍按标题处理。
        let fourDashes = "- 甲\n- 乙\n  ----"
        XCTAssertEqual(spans(fourDashes).headings.map(\.level), [2], "`----` 不在 1–3 之内，仍按 Setext 处理")
    }

    /// 文档开头只有一个 `-`：没有上一段可当下划线，既不是标题也不是列表项（保持原状）。
    func testLoneDashAtDocumentStartIsNeither() {
        let result = spans("-")
        XCTAssertTrue(result.headings.isEmpty)
        XCTAssertTrue(result.setextUnderlines.isEmpty)
    }
}
