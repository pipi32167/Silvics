import AppKit
import XCTest
@testable import Silvics

/// issue #78：宽表格被截断 → 该篇正文列按最宽的表格撑开，装不下就允许横向滚动。
///
/// 两层判据：
/// - 纯函数：自然宽度必须与 `TableLayout.pipeStarts` 同一口径（末 pipe 的 x + 一个 pipe 宽）。
/// - 真 `EditorTextView` + 真 `NSScrollView`（TextKit 2）：列宽、`hasHorizontalScroller`、
///   `frame.width` 三件事要一起对上，不看属性表猜。
///
/// 表格一个字符都不动（kern / 列宽 / 字号都不改），这里改的只有容器宽度与滚动。
final class Issue78WideTableTests: XCTestCase {

    /// `lineFragmentPadding` 默认值。量位置前先钉死，否则对不上账。
    private let padding: CGFloat = 5
    /// 基础留白（`EditorTextView.baseTextInset.width` 的默认值）。
    private let baseInset: CGFloat = 28

    private var savedAppearance: AppearanceSettings!

    override func setUp() {
        super.setUp()
        savedAppearance = Theme.appearance
        var settings = AppearanceSettings()
        settings.bodySize = 16.5
        Theme.apply(settings)
        EditorStylePlan.reset()
    }

    override func tearDown() {
        // 外观是全局的，用完还回去（同 AGENTS「测试不得碰真实状态」）。
        Theme.apply(savedAppearance)
        savedAppearance = nil
        EditorStylePlan.reset()
        super.tearDown()
    }

    // MARK: - 工具

    /// 34 em 的列宽上限。16.5 pt 正文 = 561 pt。
    private var cap: CGFloat { AppearanceSettings.columnCap(bodySize: Double(Theme.bodySize)) }

    /// 宽表撑开的硬上限：`cap × 2.5`。
    private var tableCap: CGFloat { cap * 2.5 }

    /// 一篇正文里最宽的表格自然宽度。
    private func widest(_ text: String) -> CGFloat {
        TableLayout.widestTableWidth(in: text)
    }

    /// 把演示正文里的表格行去掉，其余原样 —— 用来验「同一篇正文没有表格时列宽回到 34 em」。
    private func withoutTables(_ text: String) -> String {
        text
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.hasPrefix("|") }
            .joined(separator: "\n")
    }

    /// 造一个真的 TextKit 2 文本视图，装进真的滚动视图与窗口（仿 `ListRenderingTests.makeTextView`）。
    ///
    /// 必须有滚动视图：横向滚动与「可见宽」都只有进了滚动视图才成立。
    private func makeEditor(
        _ text: String,
        width: CGFloat,
        height: CGFloat = 620
    ) -> (textView: EditorTextView, scrollView: NSScrollView, window: NSWindow) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true

        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = true
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.frame = NSRect(x: 0, y: 0, width: width, height: height)
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.lineFragmentPadding = padding
        textView.baseTextInset = NSSize(width: baseInset, height: 24)
        textView.textContainerInset = textView.baseTextInset
        textView.font = Theme.bodyFont
        textView.managesColumnWidth = true
        textView.limitsLineWidth = true
        // issue #79 P2a 起，普通 4–6 列表默认改成「折行 + 自绘」（正文回到 34 em，不再撑开）。
        // 这个文件验的是旧路径（撑开 + 横滚），它仍在 `tableWrapEnabled = false` 时生效，
        // 也是 `SILVICS_TABLE_WRAP=0` 时用户得到的渲染。
        textView.tableWrapEnabled = false

        scrollView.documentView = textView
        window.contentView = scrollView
        textView.string = text
        window.layoutIfNeeded()
        textView.updateColumnLayout()
        return (textView, scrollView, window)
    }

    /// 模拟窗口变宽：滚动视图跟着窗口变，`NSScrollView` 按 `autoresizingMask` 把 documentView
    /// 压回可见宽（这一步会走 `EditorTextView.setFrameSize`）。
    private func resize(
        _ editor: (textView: EditorTextView, scrollView: NSScrollView, window: NSWindow),
        to width: CGFloat
    ) {
        let height = editor.scrollView.frame.height
        editor.window.setContentSize(NSSize(width: width, height: height))
        editor.scrollView.frame = NSRect(x: 0, y: 0, width: width, height: height)
        editor.textView.superview?.layoutSubtreeIfNeeded()
        editor.textView.setFrameSize(NSSize(width: width, height: height))
        editor.textView.updateColumnLayout()
    }

    // MARK: - 纯函数：自然宽度

    /// 4 列表的自然宽 = 末 pipe 的 x + 一个 pipe 宽（与 `pipeStarts` 同一口径）。
    func testNaturalWidthMatchesPipeStarts() throws {
        let text = DebugCapture.wideTableDemoBody
        let blocks = TableLayout.blocks(in: text)
        let block = try XCTUnwrap(blocks.first { $0.columnCount == 4 }, "前置条件：演示正文里有 4 列表")

        let unit = TableLayout.unitWidth()
        let ns = text as NSString
        let targets = TableLayout.columnTargets(
            block.rows.map { row in row.cells.map { ns.substring(with: $0) } },
            unit: unit
        )
        XCTAssertEqual(targets.count, 4)
        let starts = TableLayout.pipeStarts(cellTargets: targets, unit: unit)
        XCTAssertEqual(starts.count, 5, "4 列有 5 条 pipe")

        let width = TableLayout.naturalWidth(block, in: text)
        XCTAssertEqual(
            width, (starts.last ?? 0) + unit, accuracy: 0.01,
            "自然宽 = 末 pipe 的 x + 一个 pipe 宽（= Σ columnTargets + unit × 5）"
        )
        XCTAssertEqual(
            width, targets.reduce(0, +) + unit * 5, accuracy: 0.01,
            "与公式本身也要对上"
        )
        XCTAssertGreaterThan(width, cap, "前置条件：这张表比 34 em 的正文列宽")
    }

    /// 没有表格返回 0（调用方据此保持原列宽）。
    func testNoTableMeansZeroWidth() {
        XCTAssertEqual(TableLayout.widestTableWidth(in: ""), 0)
        XCTAssertEqual(TableLayout.widestTableWidth(in: "只有正文，没有表格。\n\n- 也没有 pipe。"), 0)
    }

    /// `widestTableWidth` 取所有块的最大值，不是第一个。
    func testWidestTableWidthTakesTheWidest() throws {
        let text = DebugCapture.wideTableDemoBody
        let widths = TableLayout.blocks(in: text).map { TableLayout.naturalWidth($0, in: text) }
        XCTAssertEqual(widths.count, 2, "前置条件：宽表 + 窄表")
        XCTAssertEqual(
            TableLayout.widestTableWidth(in: text), try XCTUnwrap(widths.max()), accuracy: 0.01
        )
        XCTAssertGreaterThan(try XCTUnwrap(widths.max()), try XCTUnwrap(widths.min()), "两张表宽度必须不同")
    }

    // MARK: - 947 窗口：撑开 + 横滚

    /// issue 里那张表放在 947 宽的窗口里：列宽被撑到表格自然宽，横滚打开，frame 跟着撑开。
    func testWideTableExpandsColumnAndEnablesHorizontalScrolling() {
        let text = DebugCapture.wideTableDemoBody
        let natural = widest(text)
        XCTAssertLessThan(natural, tableCap, "前置条件：这张表还没撞到硬上限")

        let editor = makeEditor(text, width: 947)
        let textView = editor.textView

        XCTAssertEqual(textView.columnTextWidth, min(natural, tableCap), accuracy: 1,
                       "列宽要按表格自然宽撑开")
        XCTAssertGreaterThan(textView.columnTextWidth, cap + 1, "34 em 装不下这张表")
        XCTAssertTrue(editor.scrollView.hasHorizontalScroller, "装不下就要能横向滚")
        XCTAssertTrue(textView.isHorizontallyResizable)
        XCTAssertGreaterThanOrEqual(textView.frame.width, textView.columnTextWidth,
                                    "frame 要装得下撑开的容器，否则右侧内容还是被裁")
        XCTAssertGreaterThan(
            textView.frame.width, editor.scrollView.contentView.bounds.width - 1,
            "撑开的 frame 必须比可见宽更宽，横滚才有东西可滚"
        )
        XCTAssertTrue(textView.sideVeilRects.isEmpty, "容器比可见宽宽时不画蒙板")
        XCTAssertGreaterThan(textView.horizontalOverflowRect?.width ?? 0, 10,
                             "右边还有内容时要有贴视口右缘的渐隐阴影，否则用户不知道能横滚")
    }

    /// 横滚阴影只在「右边确实还有内容」时出现：没有宽表、或已经滚到最右，都不画。
    func testOverflowHintOnlyWhenThereIsMoreToTheRight() {
        let text = DebugCapture.wideTableDemoBody
        let editor = makeEditor(text, width: 947)
        let textView = editor.textView
        let hint = textView.horizontalOverflowRect
        XCTAssertNotNil(hint)
        XCTAssertEqual(hint?.maxX ?? -1, textView.visibleRect.maxX, accuracy: 1,
                       "阴影要钉在视口右缘，不是文档右缘")

        // 滚到最右边：没有更多内容了。
        let clip = editor.scrollView.contentView
        let maxX = max(0, textView.frame.width - clip.bounds.width)
        clip.scroll(to: NSPoint(x: maxX, y: clip.bounds.origin.y))
        editor.scrollView.reflectScrolledClipView(clip)
        textView.layoutSubtreeIfNeeded()
        XCTAssertNil(textView.horizontalOverflowRect, "滚到最右不该再提示")

        // 没有表格的同一篇正文：一列铺满，不需要提示。
        clip.scroll(to: NSPoint(x: 0, y: 0))
        editor.scrollView.reflectScrolledClipView(clip)
        let plain = makeEditor(withoutTables(text), width: 947)
        XCTAssertNil(plain.textView.horizontalOverflowRect)
    }

    /// 同一篇正文去掉表格：列宽回到 34 em，横滚关掉，frame 回到可见宽。
    func testSameBodyWithoutTableKeepsThirtyFourEm() {
        let text = withoutTables(DebugCapture.wideTableDemoBody)
        XCTAssertEqual(widest(text), 0, "前置条件：去干净了")

        let editor = makeEditor(text, width: 947)
        XCTAssertEqual(editor.textView.columnTextWidth, cap, accuracy: 1, "没有表格就等于 34 em")
        XCTAssertFalse(editor.scrollView.hasHorizontalScroller)
        XCTAssertFalse(editor.textView.isHorizontallyResizable)
        XCTAssertEqual(editor.textView.frame.width, editor.scrollView.contentView.bounds.width, accuracy: 1,
                       "frame 回到可见宽")
    }

    /// 超长单元格（2000 字）：宽度被硬上限夹住，不把整篇撑到几千点。
    func testExtremelyLongCellIsClampedByTableCap() throws {
        let cell = String(repeating: "很长", count: 1000)   // 2000 字
        let text = """
        | 甲 | 乙 |
        | --- | --- |
        | 短 | \(cell) |
        """
        let natural = widest(text)
        XCTAssertGreaterThan(natural, tableCap, "前置条件：撞上限")

        let editor = makeEditor(text, width: 947)
        XCTAssertEqual(editor.textView.columnTextWidth, tableCap, accuracy: 1,
                       "列宽被 cap × 2.5 夹住，实测 \(editor.textView.columnTextWidth)")
        XCTAssertLessThan(editor.textView.columnTextWidth, natural - 100, "上限确实生效了")
        XCTAssertTrue(editor.scrollView.hasHorizontalScroller)
        XCTAssertEqual(
            editor.textView.frame.width,
            tableCap + padding * 2 + 0.5 + baseInset * 2,
            accuracy: 2,
            "frame = 容器宽 + 两侧基础留白"
        )
    }

    // MARK: - 窗口变宽：横滚关掉

    /// 947 → 1400：表格装得下了，横滚关掉、frame 回到可见宽。
    ///
    /// 列宽**不回到 34 em**：这一篇的正文列本来就该等于表格宽度（方案 B 的取舍就是
    /// 「该篇正文一起变宽」）。真正回到 34 em 的是下面那条窄表用例。
    func testResizingWiderTurnsScrollingOff() {
        let text = DebugCapture.wideTableDemoBody
        let natural = widest(text)
        let editor = makeEditor(text, width: 947)
        XCTAssertTrue(editor.scrollView.hasHorizontalScroller, "前置条件：947 时在滚")
        // 先往右滚一段：撑开后的偏移要能在收回横滚时清零，否则正文会从中间开始。
        let clip = editor.scrollView.contentView
        clip.scroll(to: NSPoint(x: 150, y: clip.bounds.origin.y))
        editor.scrollView.reflectScrolledClipView(clip)
        XCTAssertGreaterThan(editor.scrollView.contentView.bounds.origin.x, 100, "前置条件：滚得动")

        resize(editor, to: 1400)

        XCTAssertFalse(editor.scrollView.hasHorizontalScroller, "1400 装得下，横滚要关")
        XCTAssertEqual(editor.scrollView.contentView.bounds.origin.x, 0, accuracy: 0.5,
                       "横滚关掉后横向偏移要收回左缘")
        XCTAssertFalse(editor.textView.isHorizontallyResizable)
        XCTAssertEqual(editor.textView.frame.width, editor.scrollView.contentView.bounds.width, accuracy: 1)
        XCTAssertEqual(editor.textView.columnTextWidth, min(natural, tableCap), accuracy: 1,
                       "列宽仍按表格自然宽（正文一起变宽）")
        XCTAssertGreaterThan(editor.textView.textContainerInset.width, baseInset,
                             "容器比可见宽窄时要居中")
    }

    /// 窄表 + 宽窗口：列宽就是 34 em，不多撑一点。
    func testNarrowTableDoesNotWidenTheColumn() {
        let text = """
        | 项 | 值 |
        | --- | --- |
        | 列宽上限 | 34 em |

        一段普通正文。
        """
        XCTAssertLessThan(widest(text), cap, "前置条件：窄表装得下 34 em")

        let editor = makeEditor(text, width: 1400)
        XCTAssertEqual(editor.textView.columnTextWidth, cap, accuracy: 1, "窄表不该撑开列宽")
        XCTAssertFalse(editor.scrollView.hasHorizontalScroller)
        XCTAssertEqual(editor.textView.frame.width, editor.scrollView.contentView.bounds.width, accuracy: 1)
    }

    /// 更窄的窗口（900）：一样撑到表格宽度并开横滚，不因为窗口窄就更裁。
    func testNarrowerWindowStillShowsTheWholeTable() {
        let text = DebugCapture.wideTableDemoBody
        let editor = makeEditor(text, width: 900)
        XCTAssertEqual(editor.textView.columnTextWidth, min(widest(text), tableCap), accuracy: 1)
        XCTAssertTrue(editor.scrollView.hasHorizontalScroller)
    }

    // MARK: - 图片宽度不跟着宽表变大

    /// 图片可用宽度取 `min(列宽, 34 em)`：宽表撑开的是文字列，不是图片。
    func testImageWidthDoesNotFollowWideTable() {
        let editor = makeEditor(DebugCapture.wideTableDemoBody, width: 947)
        let textView = editor.textView
        XCTAssertGreaterThan(textView.currentLineWidth, cap + 100, "前置条件：列宽被撑开了")

        XCTAssertEqual(textView.imageColumnWidth, cap, accuracy: 0.01, "图片宽度夹在 34 em")
        XCTAssertLessThan(
            InlineImageLayout.maxImageWidth(columnWidth: textView.imageColumnWidth),
            InlineImageLayout.maxImageWidth(columnWidth: textView.currentLineWidth) - 100,
            "不许拿撑开后的列宽去放图"
        )
    }

    /// 窄窗口下图片仍按实际列宽缩放（不因为 34 em 的夹子变宽）。
    func testImageWidthFollowsNarrowColumn() {
        let editor = makeEditor("一段普通正文。", width: 437)
        let textView = editor.textView
        XCTAssertEqual(textView.columnTextWidth, 371, accuracy: 1)
        XCTAssertEqual(textView.imageColumnWidth, textView.currentLineWidth, accuracy: 0.01,
                       "列宽比 34 em 窄时，图片跟列宽走")
    }
}
