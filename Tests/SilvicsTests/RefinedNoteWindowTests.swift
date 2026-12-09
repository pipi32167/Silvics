import XCTest
@testable import Silvics

/// 新版笔记主窗口（issue #100 试做）里两个可纯函数化的规则：侧栏上下键的选中移动、
/// 引用入口的开关（含「切回详情」）。
///
/// 都是参数进、值出，不碰视图：键盘路由与点击通道要真窗口才能跑，覆盖情况见验收报告。
final class RefinedNoteWindowTests: XCTestCase {

    // MARK: - 上下键移动选中

    func testStepMovesSelectionDownAndUp() {
        let ids = ["a", "b", "c"]

        XCTAssertEqual(RefinedSelection.step(current: "a", ids: ids, delta: 1), "b")
        XCTAssertEqual(RefinedSelection.step(current: "b", ids: ids, delta: 1), "c")
        XCTAssertEqual(RefinedSelection.step(current: "c", ids: ids, delta: -1), "b")
        XCTAssertEqual(RefinedSelection.step(current: "b", ids: ids, delta: -1), "a")
    }

    func testStepClampsAtBothEnds() {
        let ids = ["a", "b", "c"]

        XCTAssertEqual(RefinedSelection.step(current: "a", ids: ids, delta: -1), "a", "第一条再按 ↑ 不动")
        XCTAssertEqual(RefinedSelection.step(current: "c", ids: ids, delta: 1), "c", "最后一条再按 ↓ 不动")
    }

    func testStepWithoutSelectionEntersFromThePressedEnd() {
        let ids = ["a", "b", "c"]

        XCTAssertEqual(RefinedSelection.step(current: nil, ids: ids, delta: 1), "a", "↓ 从第一条开始")
        XCTAssertEqual(RefinedSelection.step(current: nil, ids: ids, delta: -1), "c", "↑ 从最后一条开始")
    }

    /// 选中被搜索或范围排除时（不在 `ids` 里）不猜位置，按「没有选中」处理。
    func testStepIgnoresSelectionOutsideTheList() {
        let ids = ["a", "b"]

        XCTAssertEqual(RefinedSelection.step(current: "gone", ids: ids, delta: 1), "a")
        XCTAssertEqual(RefinedSelection.step(current: "gone", ids: ids, delta: -1), "b")
    }

    func testStepReturnsNilForEmptyList() {
        XCTAssertNil(RefinedSelection.step(current: "a", ids: [], delta: 1))
        XCTAssertNil(RefinedSelection.step(current: nil, ids: [], delta: -1))
    }

    // MARK: - 引用入口

    func testReferenceEntryOpensCollapsedPanelOnDetails() {
        let next = RefinedReferenceEntry.afterToggle(
            isNarrow: false, showsPanel: false, showsPopover: false, tab: .ai
        )

        XCTAssertTrue(next.showsPanel, "收着就要打开")
        XCTAssertFalse(next.showsPopover, "宽窗不开浮层")
        XCTAssertTrue(next.switchesToDetails, "上次停在 AI 时要切回详情，否则点引用看到的是 AI")
    }

    func testReferenceEntrySwitchesTabWithoutClosingOpenPanel() {
        let next = RefinedReferenceEntry.afterToggle(
            isNarrow: false, showsPanel: true, showsPopover: false, tab: .ai
        )

        XCTAssertTrue(next.showsPanel, "已经开着就不能关：这次是「切到详情」")
        XCTAssertTrue(next.switchesToDetails)
    }

    func testReferenceEntryClosesWhenAlreadyOpenOnDetails() {
        let next = RefinedReferenceEntry.afterToggle(
            isNarrow: false, showsPanel: true, showsPopover: false, tab: .details
        )

        XCTAssertFalse(next.showsPanel, "开着且就在详情 → 收起")
        XCTAssertFalse(next.switchesToDetails, "页签没变，不写设置")
    }

    func testReferenceEntryUsesPopoverInNarrowWindow() {
        let open = RefinedReferenceEntry.afterToggle(
            isNarrow: true, showsPanel: false, showsPopover: false, tab: .ai
        )
        XCTAssertTrue(open.showsPopover)
        XCTAssertFalse(open.showsPanel, "窄窗不碰固定栏的开关")
        XCTAssertTrue(open.switchesToDetails)

        let close = RefinedReferenceEntry.afterToggle(
            isNarrow: true, showsPanel: false, showsPopover: true, tab: .details
        )
        XCTAssertFalse(close.showsPopover)
        XCTAssertFalse(close.switchesToDetails)
    }
}
