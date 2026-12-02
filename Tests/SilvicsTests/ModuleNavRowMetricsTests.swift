import XCTest
@testable import Silvics

/// 模块栏窄行的取舍：内边距先收紧，再撤快捷键提示，标题宽度一次都不许退到截断。
///
/// 数字来自实测（2× 渲染）：无滚动条时行内容 96 pt，系统「始终显示滚动条」时
/// 右侧被吃掉 17 pt、只剩 78.5 pt；「孤儿笔记」这类四字标题 11.5 pt 下要 46 pt。
final class ModuleNavRowMetricsTests: XCTestCase {

    func testNarrowestNavDropsShortcut() {
        // 140 pt 是可拖到的最窄一档。
        let style = ModuleNavRowMetrics.style(listWidth: 140)
        XCTAssertFalse(style.showsShortcut)
        XCTAssertEqual(style.horizontalPadding, Tokens.Space.xxs)
    }

    func testDefaultNavKeepsShortcut() {
        for width in [156.0, 200.0] as [CGFloat] {
            XCTAssertTrue(ModuleNavRowMetrics.style(listWidth: width).showsShortcut, "\(width) pt 应保留快捷键")
        }
    }

    func testRoomyNavKeepsRegularPadding() {
        // 常规内边距（6 pt）配快捷键也放得下四字标题时，不再收紧。
        let style = ModuleNavRowMetrics.style(listWidth: 200)
        XCTAssertEqual(style.horizontalPadding, Tokens.Space.sm)
    }

    func testNarrowestNavFitsFourCharacterTitleWithThreeDigitCount() {
        // 最窄一档 + 三位计数：标题仍然要拿得到 46 pt。
        let style = ModuleNavRowMetrics.style(listWidth: 140)
        let titleWidth = ModuleNavRowMetrics.titleWidth(
            listWidth: 140,
            rowPadding: style.horizontalPadding,
            showsShortcut: style.showsShortcut
        )
        XCTAssertGreaterThanOrEqual(titleWidth, 46)
    }

    func testShortcutNeverEatsFourCharacterTitle() {
        // 显示快捷键的每一档都要留得下四字标题：从 141 到 320 pt 逐点扫。
        for width in stride(from: 141.0, through: 320.0, by: 1.0) {
            let style = ModuleNavRowMetrics.style(listWidth: width)
            let titleWidth = ModuleNavRowMetrics.titleWidth(
                listWidth: width,
                rowPadding: style.horizontalPadding,
                showsShortcut: style.showsShortcut
            )
            XCTAssertGreaterThanOrEqual(titleWidth, 46, "\(width) pt 时标题只剩 \(titleWidth) pt")
        }
    }
}
