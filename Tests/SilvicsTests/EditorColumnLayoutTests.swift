import AppKit
import XCTest
@testable import Silvics

/// 正文列几何（issue #100）：精修稿的标题、标题下的分隔线与编辑器正文列共用
/// `EditorColumnLayout` 这一份算术。这里两头都验：
///
/// - 纯函数：紧凑 / 宽窗 / 长标题、列宽上限开关、宽表撑开与横滚的判据。
/// - 真编辑器：`NSTextView` 排版出来的 `columnTextWidth` 与 `textContainerInset` 必须与同一份
///   算术相等（这正是「标题压在正文左缘」的保证；两边各算一遍就会错开）。
final class EditorColumnLayoutTests: XCTestCase {

    private let padding: CGFloat = EditorColumnLayout.linePadding
    private let baseInset: CGFloat = EditorColumnLayout.textBaseInset

    override func setUp() {
        super.setUp()
        EditorStylePlan.reset()
    }

    override func tearDown() {
        EditorStylePlan.reset()
        super.tearDown()
    }

    private var cap: CGFloat { AppearanceSettings.columnCap(bodySize: Double(Theme.bodySize)) }

    // MARK: - 纯函数：正常列宽

    func testCapAppliesOnWideWindow() {
        // 1400 pt 的窗口里，34 em 的列居中：两侧留白比基础留白大得多。
        let geometry = EditorColumnLayout.geometry(viewport: 1400, cap: cap, limitsLineWidth: true)

        XCTAssertEqual(geometry.textWidth, cap, accuracy: 0.01)
        XCTAssertEqual(geometry.sideInset, (1400 - geometry.containerWidth) / 2, accuracy: 0.01)
        XCTAssertGreaterThan(geometry.sideInset, baseInset)
        XCTAssertFalse(geometry.needsHorizontalScroll)
    }

    func testNarrowWindowFallsBackToBaseInset() {
        // 窗口比 34 em 窄：列铺满可用宽，留白就是 28 pt。
        let viewport = cap / 2
        let geometry = EditorColumnLayout.geometry(viewport: viewport, cap: cap, limitsLineWidth: true)

        XCTAssertEqual(geometry.textWidth, viewport - baseInset * 2 - padding * 2, accuracy: 0.01)
        XCTAssertEqual(geometry.sideInset, baseInset, accuracy: 0.01)
        XCTAssertEqual(geometry.contentInset, baseInset + padding, accuracy: 0.01)
        XCTAssertFalse(geometry.needsHorizontalScroll)
    }

    func testTurningTheCapOffUsesTheWholeViewport() {
        let geometry = EditorColumnLayout.geometry(viewport: 1400, cap: cap, limitsLineWidth: false)

        XCTAssertEqual(geometry.textWidth, 1400 - baseInset * 2 - padding * 2, accuracy: 0.01)
        XCTAssertEqual(geometry.sideInset, baseInset, accuracy: 0.01)
        XCTAssertEqual(geometry.containerWidth, 1400 - baseInset * 2, accuracy: 0.01)
    }

    /// 标题与分隔线的左缘 = 正文左缘。3 个宽度覆盖紧凑 / 常规 / 宽窗。
    func testContentInsetMatchesTheTextColumnAtEveryWidth() {
        for viewport in [CGFloat(600), 900, 1400] {
            let geometry = EditorColumnLayout.geometry(viewport: viewport, cap: cap, limitsLineWidth: true)
            XCTAssertEqual(
                geometry.contentInset + geometry.contentWidth + geometry.contentInset,
                viewport,
                accuracy: 0.01,
                "标题块两侧内缩之后应当正好铺满可见宽（viewport=\(viewport)）"
            )
            // 居中时容器两侧的 lineFragmentPadding 都落在可见区里，标题可用宽比文字宽多出
            // 半像素余量；窗口窄到贴着基础留白时两者相等。差一律不超过半个余量。
            XCTAssertEqual(
                geometry.contentWidth, geometry.textWidth, accuracy: 0.51,
                "标题可用宽必须等于文字宽（宽到居中时才多出半像素余量）"
            )
        }
    }

    // MARK: - 纯函数：宽表

    /// 12 列起才撑开（13 pt 等宽下一列最小 48.2 pt，34 em = 561 pt 只放得下 11 列）。
    func testWideTableStretchesTheColumnAndScrollsHorizontally() throws {
        let text = tableBody(columns: 12)
        let blocks = TableLayout.blocks(in: text)
        XCTAssertFalse(blocks.isEmpty)

        let tableWidth = EditorColumnLayout.wideTableWidth(
            blocks: blocks, text: text, cap: cap, availableWidth: cap, wrapEnabled: true
        )
        XCTAssertGreaterThan(tableWidth, cap, "12 列折行也塞不进 34 em，应当撑开")

        // 可见宽要比撑开后的列窄：只有这时才需要横向滚动。
        let geometry = EditorColumnLayout.geometry(
            viewport: 600, cap: cap, limitsLineWidth: true, wideTableWidth: tableWidth
        )
        XCTAssertEqual(geometry.textWidth, tableWidth, accuracy: 0.01)
        XCTAssertTrue(geometry.needsHorizontalScroll)
        XCTAssertEqual(geometry.sideInset, baseInset, accuracy: 0.01, "撑开之后不再居中：正文回到基础留白")
        XCTAssertLessThan(
            geometry.contentWidth, geometry.textWidth,
            "标题只在可见区里排，不跟着表格长到屏幕外"
        )
    }

    func testNarrowTableDoesNotStretch() {
        let text = tableBody(columns: 3)
        let blocks = TableLayout.blocks(in: text)

        XCTAssertEqual(
            EditorColumnLayout.wideTableWidth(
                blocks: blocks, text: text, cap: cap, availableWidth: cap, wrapEnabled: true
            ),
            0,
            "3 列装得下就不撑开"
        )
    }

    func testNoTablesMeansNoStretch() {
        XCTAssertEqual(
            EditorColumnLayout.wideTableWidth(
                blocks: [], text: "只有正文", cap: cap, availableWidth: cap, wrapEnabled: true
            ),
            0
        )
        XCTAssertEqual(
            EditorColumnLayout.wideTableWidth(
                blocks: [], text: "", cap: cap, availableWidth: cap, wrapEnabled: true
            ),
            0
        )
    }

    /// 上限关掉时表格不撑开（与编辑器一致）：列宽本来就铺满可见宽。
    func testCapOffIgnoresWideTable() {
        let text = tableBody(columns: 12)
        let blocks = TableLayout.blocks(in: text)
        let tableWidth = EditorColumnLayout.wideTableWidth(
            blocks: blocks, text: text, cap: cap, availableWidth: 1000, wrapEnabled: true
        )

        let geometry = EditorColumnLayout.geometry(
            viewport: 1000, cap: cap, limitsLineWidth: false, wideTableWidth: tableWidth
        )
        XCTAssertEqual(geometry.textWidth, 1000 - baseInset * 2 - padding * 2, accuracy: 0.01)
        XCTAssertFalse(geometry.needsHorizontalScroll)
    }

    // MARK: - 真编辑器：两边算术必须对得上

    func testEditorColumnMatchesTheSharedGeometry() throws {
        for width in [CGFloat(760), 1000, 1280] {
            let textView = try makeTextView(text: "一段正文。\n\n## 标题\n\n再一段。", width: width)
            textView.updateColumnLayout()

            let geometry = EditorColumnLayout.geometry(
                viewport: textView.viewportWidth, cap: cap, limitsLineWidth: true
            )
            XCTAssertEqual(
                textView.columnTextWidth, geometry.textWidth, accuracy: 0.5,
                "编辑器排版出来的文字宽必须等于共享算术（width=\(width)）"
            )
            XCTAssertEqual(
                textView.textContainerInset.width, geometry.sideInset, accuracy: 0.5,
                "正文左缘必须等于共享算术的 sideInset（width=\(width)）"
            )
        }
    }

    func testEditorWideTableScrollMatchesTheSharedGeometry() throws {
        let textView = try makeTextView(text: tableBody(columns: 12), width: 600)
        textView.updateColumnLayout()

        let geometry = EditorColumnLayout.geometry(
            viewport: textView.viewportWidth,
            cap: cap,
            limitsLineWidth: true,
            wideTableWidth: textView.columnTextWidth
        )
        XCTAssertTrue(geometry.needsHorizontalScroll, "12 列的表格应当撑开正文列")
        XCTAssertEqual(textView.columnTextWidth, geometry.textWidth, accuracy: 0.5)
    }

    // MARK: - 脚手架

    /// 与 `EditorTextView` 在真窗口里的接线一致的最小组合：滚动视图 + 文本视图 + 列宽算术。
    private func makeTextView(text: String, width: CGFloat) throws -> EditorTextView {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 600),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: 600))
        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = true
        textView.frame = NSRect(x: 0, y: 0, width: width, height: 600)
        textView.textContainer?.lineFragmentPadding = padding
        textView.baseTextInset = NSSize(width: baseInset, height: 24)
        textView.textContainerInset = textView.baseTextInset
        textView.managesColumnWidth = true
        textView.limitsLineWidth = true

        scrollView.documentView = textView
        window.contentView = scrollView
        textView.string = text
        window.layoutIfNeeded()
        textView.layoutSubtreeIfNeeded()
        return textView
    }

    private func tableBody(columns: Int) -> String {
        let header = "| " + (1...columns).map { "列\($0)" }.joined(separator: " | ") + " |"
        let delimiter = "| " + (1...columns).map { _ in "---" }.joined(separator: " | ") + " |"
        return """
        开头一段普通正文。

        \(header)
        \(delimiter)
        \(header)

        结尾一段普通正文。
        """
    }
}
