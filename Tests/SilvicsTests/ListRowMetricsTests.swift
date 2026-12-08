import AppKit
import SwiftUI
import XCTest
@testable import Silvics

/// 列表行行高（`ListRowMetrics`）。
///
/// 缺陷来源：`List` 报行高时按窗口宽度量，列表栏只有 200–360 pt，标题折成两行后行高
/// 不跟着变，副信息被挤掉。这里把「标题几行 + 副信息占多高」变成纯函数，直接量。
final class ListRowMetricsTests: XCTestCase {

    /// issue #70 验收里被裁的那一行：13 个汉字，在 150 pt 宽度里折成两行。
    private let twoLineTitle = "核对迁移后的行数与校验和"
    private let detail = "完成于 12-03"

    private func linesOfTwoLineTitle() -> Int {
        ListRowMetrics.titleLines(for: twoLineTitle, availableWidth: 150, limit: 2)
    }

    func testTwoLineTitleWrapsAtNarrowWidth() {
        XCTAssertEqual(linesOfTwoLineTitle(), 2, "162 pt 宽的标题在 150 pt 栏里必须折两行")
        XCTAssertEqual(
            ListRowMetrics.titleLines(for: twoLineTitle, availableWidth: 400, limit: 2), 1,
            "宽栏里同一串只占一行：折行数跟着宽度走"
        )
    }

    /// 回归本体：两行标题 + 副信息的行高必须比一行标题 + 副信息高出整整一行标题，
    /// 否则副信息就被挤没了（旧实现两行标题那一行与一行标题一样高，都是 44）。
    func testTwoLineTitleWithDetailReservesBothLines() {
        let narrow = ListRowMetrics.height(
            title: twoLineTitle, detail: detail, limit: 2, availableWidth: 150
        )
        let wide = ListRowMetrics.height(
            title: twoLineTitle, detail: detail, limit: 2, availableWidth: 400
        )

        XCTAssertEqual(narrow, 64, "2 行标题 20×2 + 行距 2 + 副信息 14 + 上下内边距 8")
        XCTAssertEqual(wide, 44, "1 行标题 20 + 行距 2 + 副信息 14 + 上下内边距 8")
        XCTAssertGreaterThan(narrow, wide, "多折一行就要多留一行的高度，不能两行标题挤掉副信息")
    }

    /// 副信息那块高度不能省：有没有副信息，行高差正好是行距 + 一行副信息。
    func testDetailCostsOneLinePlusSpacing() {
        // 用两行标题做基数，免得被最小行高 34 兜住看不出差额。
        let withDetail = ListRowMetrics.height(
            title: twoLineTitle, detail: detail, limit: 2, availableWidth: 150
        )
        let without = ListRowMetrics.height(
            title: twoLineTitle, detail: "", limit: 2, availableWidth: 150
        )

        XCTAssertEqual(without, 48, "两行标题 20×2 + 上下内边距 8")
        XCTAssertEqual(withDetail - without, ListRowMetrics.titleToDetailSpacing + ListRowMetrics.detailLineHeight)
        XCTAssertEqual(
            ListRowMetrics.height(title: "确认 PG 版本", detail: "", limit: 2, availableWidth: 400),
            ListRowMetrics.minimumHeight,
            "一行标题、无副信息：就是列表最小行高"
        )
    }

    /// 行高下限与列表的 `defaultMinListRowHeight` 一致：短行不能被压得比一行还矮。
    func testHeightNeverDropsBelowListMinimum() {
        XCTAssertEqual(
            ListRowMetrics.height(title: "回到顶部", detail: "", limit: 1, availableWidth: 400),
            ListRowMetrics.minimumHeight
        )
        XCTAssertEqual(
            ListRowMetrics.height(title: "", detail: "", limit: 1, availableWidth: 0),
            ListRowMetrics.minimumHeight
        )
    }

    /// 六十个汉字的标题折五行也只会显示两行（`lineLimit(2)`）：行高按上限算。
    func testLinesStopAtTitleLineLimit() {
        XCTAssertEqual(
            ListRowMetrics.titleLines(for: DebugCapture.longTaskTitle, availableWidth: 150, limit: 2), 2
        )
        XCTAssertEqual(
            ListRowMetrics.titleLines(for: "短标题", availableWidth: 150, limit: 1), 1
        )
    }

    /// 还没量到宽度时按上限给高度：先给足再收，不能先裁。
    func testUnmeasuredWidthAssumesLineLimit() {
        XCTAssertEqual(ListRowMetrics.titleLines(for: twoLineTitle, availableWidth: 0, limit: 2), 2)
        XCTAssertEqual(
            ListRowMetrics.height(title: twoLineTitle, detail: detail, limit: 2, availableWidth: 0),
            64
        )
    }

    /// 常量不是拍的：拿 SwiftUI `Text` 真排一遍，行高得对得上。
    @MainActor
    func testLineHeightsMatchSwiftUILayout() {
        func height(of text: String, font: Font) -> CGFloat {
            let host = NSHostingView(rootView: Text(text).font(font))
            host.layoutSubtreeIfNeeded()
            return host.fittingSize.height
        }

        let title = height(of: "行", font: Tokens.serif(Tokens.TypeScale.listTitle.size))
        let detail = height(of: "到期 12-06", font: .system(size: Tokens.TypeScale.label.size))

        XCTAssertEqual(title, ListRowMetrics.titleLineHeight, accuracy: 0.5, "13.5 pt 衬线标题一行 20 pt")
        XCTAssertEqual(detail, ListRowMetrics.detailLineHeight, accuracy: 0.5, "11 pt 系统字形副信息一行 14 pt")
    }

    /// 待办行的图标槽换成 emoji 后行高不变（issue #94 第 2 条）：emoji 与 SF Symbol 同占
    /// 16 pt 槽、字号都取 `Tokens.TypeScale.label.size`，行高仍按标题与副信息算，emoji 不撑高。
    @MainActor
    func testEmojiGlyphKeepsRowHeight() {
        func height(_ glyph: ListRowGlyph) -> CGFloat {
            let row = ListRowBody(
                glyph: glyph,
                iconTint: Tokens.ink2,
                title: "确认 PG 版本",
                detail: "到期 12-06",
                titleLines: 2,
                isSelected: false
            )
            .environment(\.listTitleWidth, 240)
            let host = NSHostingView(rootView: row)
            host.layoutSubtreeIfNeeded()
            return host.fittingSize.height
        }

        let emoji = height(.emoji(TaskStatus.workInProgress.emoji))
        XCTAssertEqual(emoji, height(.symbol("circle.lefthalf.filled")), accuracy: 0.5, "换图标不改行高")
        XCTAssertEqual(
            emoji,
            ListRowMetrics.height(title: "确认 PG 版本", detail: "到期 12-06", limit: 2, availableWidth: 240),
            accuracy: 0.5,
            "行高仍由标题与副信息算，emoji 不撑高"
        )
    }
}
