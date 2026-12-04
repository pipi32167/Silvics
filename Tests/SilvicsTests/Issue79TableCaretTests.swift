import AppKit
import XCTest
@testable import Silvics

/// issue #79 P2b：表格里的自绘插入点与选区，以及点击落点。
///
/// 全部用真 `EditorTextView` + 真 `Coordinator.restyle`，断言落在**实际排版量**上
/// （`WrappedTable` 的几何、`selectedTextAttributes`、`insertionPointColor`），不看截图猜。
///
/// 判据一句话：表格始终按折行后的样子显示，插入点与选区由我们画并落在正确的格子里；
/// 只有「源码模式」与「块内有输入法组字」两种例外退回旧渲染。
final class Issue79TableCaretTests: XCTestCase {

    /// `lineFragmentPadding` 默认值。
    private let padding: CGFloat = 5
    /// 基础留白。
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
        Theme.apply(savedAppearance)
        savedAppearance = nil
        EditorStylePlan.reset()
        super.tearDown()
    }

    /// 3 列表：上下各一段普通正文。第 2 条数据行的第 3 格写长，让它折成多行。
    private let body = """
    开头一段普通正文，用来放一个表格外的选区。

    | 项目 | 状态 | 备注 |
    | --- | --- | --- |
    | 甲 | 进行中 | 短 |
    | 乙 | 待开始 | 这一格故意写得很长，让它在列宽里折成两行以上，方便验折行之后的命中与选区 |
    | 丙 | 完成 | 短 |

    结尾一段普通正文，也是表格外的段落。
    """

    // MARK: - 工具

    private func makeEditor(
        width: CGFloat = 947,
        height: CGFloat = 700,
        caret: Int = 0
    ) -> (textView: EditorTextView, scrollView: NSScrollView, window: NSWindow, coordinator: NoteEditorView.Coordinator) {
        let text = body
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false

        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = false
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.frame = NSRect(x: 0, y: 0, width: width, height: height)
        textView.textContainer?.lineFragmentPadding = padding
        textView.baseTextInset = NSSize(width: baseInset, height: 24)
        textView.textContainerInset = textView.baseTextInset
        textView.managesColumnWidth = true
        textView.limitsLineWidth = true
        textView.insertionPointColor = .labelColor

        let parent = NoteEditorView(
            initialText: text,
            text: text,
            resolvedKeys: [],
            mentions: [],
            appearance: Theme.appearance,
            editable: true,
            rendersWikiLinks: true,
            onChange: { _ in },
            completionProvider: { _, _ in [] },
            onCreateNote: { _ in nil },
            onOpenLink: { _ in },
            compact: false
        )
        let coordinator = parent.makeCoordinator()

        scrollView.documentView = textView
        window.contentView = scrollView
        textView.string = text
        window.layoutIfNeeded()
        textView.updateColumnLayout()

        coordinator.wire(textView: textView)
        coordinator.attach(textView: textView, scrollView: scrollView)
        textView.setSelectedRange(NSRange(location: min(max(0, caret), (text as NSString).length), length: 0))
        coordinator.restyle(force: true)
        textView.updateColumnLayout()
        textView.layoutSubtreeIfNeeded()
        return (textView, scrollView, window, coordinator)
    }

    /// 正文里那张表（3 列）。
    private func tableBlock() throws -> TableBlock {
        try XCTUnwrap(TableLayout.blocks(in: body).first { $0.columnCount == 3 }, "前置条件：正文里要有 3 列表")
    }

    /// 视图里那张表的自绘几何与坐标框架。
    private func table(
        in textView: EditorTextView
    ) throws -> (entry: (range: NSRange, table: WrappedTable), frame: NSRect) {
        let block = try tableBlock()
        let entry = try XCTUnwrap(
            textView.wrappedTables.first { $0.range == block.range },
            "没有为这张表算出自绘几何（表格应始终自绘）"
        )
        let frame = try XCTUnwrap(textView.wrappedTableFrame(entry), "拿不到表格的坐标框架")
        return (entry, frame)
    }

    /// 某格首行的某个 x 比例处的点（视图坐标）。`fraction` 按这一行的实测宽算。
    private func point(
        in cell: WrappedCell,
        lineIndex: Int,
        fraction: CGFloat,
        column: WrappedColumn,
        row: WrappedRow,
        table: WrappedTable,
        frame: NSRect
    ) -> NSPoint {
        let line = cell.lines[min(lineIndex, max(cell.lines.count - 1, 0))]
        return NSPoint(
            x: frame.minX + column.x + TableWrap.cellPaddingX + line.width * fraction,
            y: frame.minY + row.top + TableWrap.cellPaddingY + table.lineHeight * 0.5
        )
    }

    private func cellRange(_ cell: WrappedCell) -> NSRange {
        NSRange(location: cell.sourceStart, length: (cell.text as NSString).length)
    }

    /// 选区底色（TextKit 那份）现在是不是被清掉了。
    private func selectionBackgroundIsClear(_ textView: EditorTextView) -> Bool {
        guard let color = textView.selectedTextAttributes[.backgroundColor] as? NSColor else { return false }
        return color == NSColor.clear
    }

    // MARK: - 1. 插入点：藏系统的、画自己的

    /// 光标放进某格中间：`insertionPointColor` 变 clear，自绘矩形落在该格里。
    func testCaretInsideCellHidesSystemCaretAndDrawsInsideCell() throws {
        let editor = makeEditor()
        let textView = editor.textView
        let (entry, frame) = try table(in: textView)
        let table = entry.table
        let row = table.rows[1]
        let column = table.columns[1]
        let cell = row.cells[1]

        let middle = cell.sourceStart + (cell.text as NSString).length / 2
        textView.setSelectedRange(NSRange(location: middle, length: 0))
        textView.refreshTableCaretState()

        XCTAssertEqual(textView.insertionPointColor, .clear, "光标在表格块里时系统的插入点必须让位")
        let rect = try XCTUnwrap(textView.tableCaretRect(at: middle), "表格块里应该能画出插入点")

        let cellLeft = frame.minX + column.x + TableWrap.cellPaddingX
        let cellRight = frame.minX + column.x + column.width - TableWrap.cellPaddingX
        XCTAssertGreaterThanOrEqual(rect.minX, cellLeft - 1, "插入点 x 落到了该列左边界之外")
        XCTAssertLessThanOrEqual(rect.maxX, cellRight + 1, "插入点 x 落到了该列右边界之外")
        let rowTop = frame.minY + row.top
        let rowBottom = frame.minY + row.top + row.height
        XCTAssertGreaterThanOrEqual(rect.minY, rowTop, "插入点 y 落到了该行上边界之外")
        XCTAssertLessThanOrEqual(rect.maxY, rowBottom, "插入点 y 落到了该行下边界之外")
        // 竖线要贴着字，不是贴着格子左缘：中间那个字的 x 必须明显大于格首。
        XCTAssertGreaterThan(rect.minX, cellLeft + 4, "插入点还停在格首，没跟着字走")
    }

    /// 光标在表格外：系统的插入点要还回来（否则普通段落没有插入点）。
    func testCaretOutsideTableRestoresSystemCaret() throws {
        let editor = makeEditor()
        let textView = editor.textView
        _ = try table(in: textView)

        let plain = (body as NSString).range(of: "结尾一段普通正文").location
        textView.setSelectedRange(NSRange(location: plain, length: 0))
        textView.refreshTableCaretState()

        XCTAssertEqual(textView.insertionPointColor, .labelColor, "普通段落的插入点必须还给系统")
        XCTAssertNil(textView.tableCaretRect(at: plain), "表格外的偏移不该有自绘插入点")
    }

    // MARK: - 2. 选区：跨两格

    /// 选区跨两格：系统底色清掉，自绘出两块以上，且每块落在对应的行 / 列范围里。
    func testSelectionAcrossTwoCellsClearsSystemBackgroundAndDrawsBoth() throws {
        let editor = makeEditor()
        let textView = editor.textView
        let (entry, frame) = try table(in: textView)
        let table = entry.table
        let row = table.rows[1]
        let first = row.cells[0]
        let second = row.cells[1]
        let start = first.sourceStart
        let end = second.sourceStart + (second.text as NSString).length

        textView.setSelectedRange(NSRange(location: start, length: end - start))
        textView.refreshTableCaretState()

        XCTAssertTrue(textView.tableSelectionActive, "选区跨表格时应该接管")
        XCTAssertTrue(selectionBackgroundIsClear(textView), "系统选区底色没被清掉，会和自绘的叠成两层")
        // 字色要原样保留：只清底色，不能连字一起抹掉。
        XCTAssertEqual(
            textView.selectedTextAttributes[.foregroundColor] as? NSColor,
            NSColor.selectedTextColor,
            "只该清底色，不该改字色"
        )

        let rects = textView.tableSelectionRects(for: NSRange(location: start, length: end - start))
        XCTAssertGreaterThanOrEqual(rects.count, 2, "跨两格的选区至少要有两块矩形")

        // 每块都得落在某一行某一列里，而且覆盖到的列必须包含前两列。
        var columnsHit = Set<Int>()
        for rect in rects {
            let columnIndex = table.columns.firstIndex { column in
                let left = frame.minX + column.x
                return rect.midX >= left - 1 && rect.midX <= left + column.width + 1
            }
            let rowIndex = table.rows.firstIndex { candidate in
                let top = frame.minY + candidate.top
                return rect.midY >= top - 1 && rect.midY <= top + candidate.height + 1
            }
            let column = try XCTUnwrap(columnIndex, "选区矩形 \(rect) 不在任何列里")
            XCTAssertNotNil(rowIndex, "选区矩形 \(rect) 不在任何行里")
            columnsHit.insert(column)
        }
        XCTAssertTrue(columnsHit.contains(0) && columnsHit.contains(1), "跨两格的选区应同时命中前两列")
    }

    // MARK: - 3. 选区在表格外

    /// 选区完全在表格外：`selectedTextAttributes` 与原始值相等，插入点颜色是 `.labelColor`。
    func testSelectionOutsideTableRestoresSystemAttributes() throws {
        let editor = makeEditor()
        let textView = editor.textView
        _ = try table(in: textView)
        let original = textView.selectedTextAttributes

        let plain = (body as NSString).range(of: "结尾一段普通正文")
        textView.setSelectedRange(plain)
        textView.refreshTableCaretState()

        XCTAssertFalse(textView.tableSelectionActive, "表格外的选区不该接管")
        XCTAssertEqual(textView.selectedTextAttributes as NSDictionary, original as NSDictionary,
                       "表格外的选区把系统属性改坏了")
        XCTAssertEqual(textView.insertionPointColor, .labelColor, "表格外的插入点颜色不该被动过")
        XCTAssertTrue(textView.tableSelectionDrawRects().isEmpty, "表格外不该自绘选区")
    }

    /// 从表格内选区切到表格外：属性要原样还回去（清一次再恢复）。
    func testSelectionLeavingTableRestoresAttributesExactly() throws {
        let editor = makeEditor()
        let textView = editor.textView
        let (entry, _) = try table(in: textView)
        let original = textView.selectedTextAttributes
        let row = entry.table.rows[1]
        let inside = NSRange(
            location: row.cells[0].sourceStart,
            length: (row.cells[0].text as NSString).length
        )

        textView.setSelectedRange(inside)
        textView.refreshTableCaretState()
        XCTAssertTrue(selectionBackgroundIsClear(textView), "前置条件：进表格后底色应被清掉")

        let plain = (body as NSString).range(of: "结尾一段普通正文")
        textView.setSelectedRange(plain)
        textView.refreshTableCaretState()
        XCTAssertEqual(textView.selectedTextAttributes as NSDictionary, original as NSDictionary,
                       "离开表格后没有把系统选区属性还原")
    }

    // MARK: - 4. 点击落点

    /// 点每格首 / 中 / 尾：返回的偏移落在该格源码区间里（±1）。
    func testCharacterIndexForInsertionHitsEachCell() throws {
        let editor = makeEditor()
        let textView = editor.textView
        let (entry, frame) = try table(in: textView)
        let table = entry.table

        for (rowIndex, row) in table.rows.enumerated() {
            for (columnIndex, cell) in row.cells.enumerated() where columnIndex < table.columns.count {
                guard !cell.isEmpty, let line = cell.lines.first, line.width > 0 else { continue }
                let column = table.columns[columnIndex]
                let range = cellRange(cell)
                for fraction in [CGFloat(0.05), 0.5, 0.95] {
                    let point = self.point(
                        in: cell, lineIndex: 0, fraction: fraction,
                        column: column, row: row, table: table, frame: frame
                    )
                    let index = textView.characterIndexForInsertion(at: point)
                    let lower = range.location - 1
                    let upper = range.location + range.length + 1
                    XCTAssertTrue(
                        index >= lower && index <= upper,
                        "第 \(rowIndex + 1) 行第 \(columnIndex + 1) 格 \(fraction) 处点出来的偏移 \(index)"
                            + " 不在该格源码区间 \(range) 里"
                    )
                }
                // 「中间」这一下必须真的走到格中间，不能返回行首。
                // 单字格没有「中间」：点在哪都只能落到 0 或 1，所以只对 2 字以上的格子验。
                guard range.length >= 2 else { continue }
                let middle = self.point(
                    in: cell, lineIndex: 0, fraction: 0.9,
                    column: column, row: row, table: table, frame: frame
                )
                let middleIndex = textView.characterIndexForInsertion(at: middle)
                XCTAssertGreaterThan(
                    middleIndex, range.location,
                    "点格子中间却返回了格首（\(middleIndex)），插入点会永远落在格首"
                )
            }
        }
    }

    /// 点表格外面：不该被表格命中，落点由 TextKit 给。
    func testCharacterIndexForInsertionOutsideTableFallsThrough() throws {
        let editor = makeEditor()
        let textView = editor.textView
        let (entry, frame) = try table(in: textView)
        let below = NSPoint(x: frame.midX, y: frame.maxY + 24)
        XCTAssertNil(textView.wrappedTableCharacterIndex(at: below), "表格外的点不该命中表格")
        let index = textView.characterIndexForInsertion(at: below)
        XCTAssertFalse(
            entry.range.contains(index),
            "表格外点出来的偏移落进了表格块（\(index) ∈ \(entry.range)）"
        )
    }

    // MARK: - 5. 组字例外（纯函数）

    /// 只有「组字中且选区落在块内」才退回旧渲染。
    func testShouldRenderTableSourceOnlyForMarkedTextInsideBlock() {
        let block = NSRange(location: 100, length: 50)

        XCTAssertTrue(
            EditorTextView.shouldRenderTableSource(
                block: block, caret: NSRange(location: 120, length: 3), markedText: true
            ),
            "组字中的选区落在块内时必须露源码：否则看不到在打什么"
        )
        XCTAssertTrue(
            EditorTextView.shouldRenderTableSource(
                block: block, caret: NSRange(location: 120, length: 0), markedText: true
            ),
            "空选区（光标）在块内也要露源码"
        )
        XCTAssertFalse(
            EditorTextView.shouldRenderTableSource(
                block: block, caret: NSRange(location: 120, length: 3), markedText: false
            ),
            "没在组字就不该退回旧渲染"
        )
        XCTAssertFalse(
            EditorTextView.shouldRenderTableSource(
                block: block, caret: NSRange(location: 200, length: 3), markedText: true
            ),
            "组字在块外，不该影响这一块"
        )
        XCTAssertFalse(
            EditorTextView.shouldRenderTableSource(block: block, caret: nil, markedText: true),
            "拿不到选区时不接管"
        )
    }

    // MARK: - 6. 源码模式

    /// `showsSource = true`：整篇走旧渲染，插入点颜色与选区属性都不被动过。
    func testSourceModeUsesLegacyRenderingAndLeavesCaretStateAlone() throws {
        let editor = makeEditor()
        let textView = editor.textView
        let block = try tableBlock()
        let original = textView.selectedTextAttributes
        let row = try XCTUnwrap(block.rows[1])
        let caret = row.contentRange.location + 3

        textView.showsSource = true
        textView.setSelectedRange(NSRange(location: caret, length: 0))
        editor.coordinator.restyle(force: true)
        textView.layoutSubtreeIfNeeded()

        XCTAssertFalse(
            textView.rendersWrappedTable(
                block.range, expanded: true, selection: textView.selectedRange(), markedText: false
            ),
            "源码模式必须走旧渲染"
        )
        XCTAssertTrue(textView.wrappedTables.isEmpty, "源码模式下不该再算自绘几何")
        XCTAssertEqual(textView.insertionPointColor, .labelColor, "源码模式的插入点要还给系统")
        XCTAssertEqual(textView.selectedTextAttributes as NSDictionary, original as NSDictionary,
                       "源码模式不该动系统选区属性")
        XCTAssertFalse(textView.tableSelectionActive)

        // 切回来：块重新自绘，光标在块内时插入点又变成自绘。
        textView.showsSource = false
        editor.coordinator.restyle(force: true)
        textView.layoutSubtreeIfNeeded()
        textView.setSelectedRange(NSRange(location: caret, length: 0))
        textView.refreshTableCaretState()
        XCTAssertFalse(textView.wrappedTables.isEmpty, "切回渲染态后表格要重新自绘")
        XCTAssertEqual(textView.insertionPointColor, .clear, "切回渲染态后插入点又该由我们画")
    }
}
