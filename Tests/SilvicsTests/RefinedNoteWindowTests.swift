import AppKit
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

    // MARK: - 主题取色（issue #108）

    /// 苔绿浅色沿用 issue #100 的取色，深色按概念稿第 9 页。
    func testMossPaletteKeepsConceptValues() {
        let light = RefinedStyle.palette(theme: .moss, dark: false)
        XCTAssertEqual(rgb(light.paper), [0xFF, 0xFD, 0xF8], "纸面 #FFFDF8")
        XCTAssertEqual(rgb(light.panelAccent), [0x32, 0x5B, 0x45], "右栏强调 #325B45")

        let dark = RefinedStyle.palette(theme: .moss, dark: true)
        XCTAssertEqual(rgb(dark.paper), [0x22, 0x27, 0x20], "深色纸面 #222720（概念稿第 9 页）")
        XCTAssertEqual(rgb(dark.panel), [0x2D, 0x34, 0x2B], "深色右栏 #2D342B")
    }

    /// 其余四套主题按 `Tokens` 色板派生。每类文字与自己所在的底色都要过对比度：
    /// 常规文字 4.5∶1，识别状态与控件所需的图形 3∶1。
    func testEveryThemeKeepsInkReadableOnItsOwnSurface() {
        for theme in AppearanceSettings.ThemeColor.allCases {
            for dark in [false, true] {
                let palette = RefinedStyle.palette(theme: theme, dark: dark)
                let label = "\(theme.title)\(dark ? "深色" : "浅色")"
                XCTAssertGreaterThanOrEqual(contrastRatio(palette.ink, palette.paper), 4.5, "纸面正文 \(label)")
                XCTAssertGreaterThanOrEqual(contrastRatio(palette.panelInk, palette.panel), 4.5, "右栏标题 \(label)")
                XCTAssertGreaterThanOrEqual(contrastRatio(palette.panelInk2, palette.panel), 4.5, "右栏次要文字 \(label)")
                XCTAssertGreaterThanOrEqual(contrastRatio(palette.panelAccent, palette.panel), 4.5, "右栏强调 \(label)")
                XCTAssertGreaterThanOrEqual(contrastRatio(palette.panelQuoteBar, palette.panel), 3.0, "引用竖线 \(label)")
                XCTAssertGreaterThanOrEqual(contrastRatio(palette.sidebarInk, palette.sidebar), 4.5, "侧栏文字 \(label)")
                XCTAssertGreaterThanOrEqual(contrastRatio(palette.sidebarInk2, palette.sidebar), 4.5, "侧栏次要文字 \(label)")
            }
        }
    }

    private func rgb(_ color: NSColor) -> [Int] {
        guard let srgb = color.usingColorSpace(.sRGB) else { return [] }
        return [
            Int((srgb.redComponent * 255).rounded()),
            Int((srgb.greenComponent * 255).rounded()),
            Int((srgb.blueComponent * 255).rounded()),
        ]
    }

    private func contrastRatio(_ a: NSColor, _ b: NSColor) -> CGFloat {
        func luminance(_ color: NSColor) -> CGFloat {
            guard let srgb = color.usingColorSpace(.sRGB) else { return 0 }
            func channel(_ value: CGFloat) -> CGFloat {
                value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channel(srgb.redComponent)
                + 0.7152 * channel(srgb.greenComponent)
                + 0.0722 * channel(srgb.blueComponent)
        }
        let left = luminance(a)
        let right = luminance(b)
        return (max(left, right) + 0.05) / (min(left, right) + 0.05)
    }

    // MARK: - 默认开关（issue #108）

    /// 没写过（新装 / 从没关过）默认开；显式关掉过就尊重那次选择。
    /// 取存值而不碰真实 UserDefaults：这个纯函数只看传进来的值。
    func testRefinedWindowDefaultsOnUntilExplicitlyDisabled() {
        XCTAssertTrue(RefinedNoteWindowSettings.resolveEnabled(stored: nil), "没表态 → 新版")
        XCTAssertTrue(RefinedNoteWindowSettings.resolveEnabled(stored: true))
        XCTAssertFalse(RefinedNoteWindowSettings.resolveEnabled(stored: false), "显式关掉要记住")
        XCTAssertTrue(
            RefinedNoteWindowSettings.resolveEnabled(stored: "not a bool"),
            "读不出来当没写过，不能把用户锁在旧窗口里"
        )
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
