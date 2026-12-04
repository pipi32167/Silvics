import AppKit
import XCTest
@testable import Silvics

/// issue #79 P2a：表格渲染态折殁源码 + 视图自绘换行表。
///
/// 全部用真 `EditorTextView` + 真 `Coordinator.restyle`，断言落在**实际排版量**上
/// （text segment 的行高、`columnTextWidth`、属性表），不看截图猜。
///
/// 本阶段只验渲染：插入点与选区仍走旧渲染（P2b）。所以「活动态」用例只验
/// `rendersWrappedTable` 的判据，不验自绘插入点。
final class Issue79WrappedTableRenderTests: XCTestCase {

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

    // MARK: - 用例正文

    /// 4 列 CJK / 英文混排表，上下各有普通正文。表本身用 issue #78 那张：
    /// 它的自然宽超过 947 宽的窗口，旧实现会撑开正文列并开横向滚动，正好做前后对照。
    ///
    /// 表头 + 分隔行 + 4 条数据行 = 6 个源码段落（分隔行也是一个段落）。
    private let fourColumn = """
    调研笔记：这几种任务该交给哪个工具。

    | 任务 | 典型问题 | 最佳工具 | 原因 |
    | --- | --- | --- | --- |
    | 单位换算 | 物理量可换算但缩写不唯一 | pint | 物理量可换算，但单位缩写没有唯一写法，混用会算出另一种量纲 |
    | 日期解析 | 时区与夏令时让结果差一天 | dateutil | 无唯一标准答案，时区、夏令时与解析器默认值三处都能改结果 |
    | 金额计算 | 浮点累加在小数第三位就偏 | Decimal | 依赖业务规则，会计口径要求四舍五入到分，浮点累加会偏 |
    | 文本归类 | 关键词召回高但准确率低 | 嵌入向量 | 需要自然语言理解，模板与正则都拼不出来，只能靠语义近邻 |

    最后一段普通正文。
    """

    /// 4 列表的自然宽比 34 em（561 pt）宽得多，旧渲染会撑开正文列。
    private var cap: CGFloat { AppearanceSettings.columnCap(bodySize: Double(Theme.bodySize)) }

    // MARK: - 工具

    /// 真 TextKit 2 视图 + 真滚动视图 + 真窗口（仿 `Issue78WideTableTests.makeEditor`）。
    private func makeEditor(
        _ text: String,
        width: CGFloat = 947,
        height: CGFloat = 700,
        caret: Int = 0
    ) -> (textView: EditorTextView, scrollView: NSScrollView, window: NSWindow, coordinator: NoteEditorView.Coordinator) {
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

    /// 区间在容器坐标里的纵向范围。
    private func extent(of range: NSRange, in textView: EditorTextView) -> (top: CGFloat, bottom: CGFloat)? {
        guard let manager = textView.textLayoutManager, let storage = textView.textStorage,
              range.length > 0, range.location + range.length <= storage.length else { return nil }
        let document = manager.documentRange
        guard let start = manager.location(document.location, offsetBy: range.location),
              let end = manager.location(start, offsetBy: range.length),
              let textRange = NSTextRange(location: start, end: end) else { return nil }
        manager.ensureLayout(for: textRange)
        var top = CGFloat.greatestFiniteMagnitude
        var bottom = -CGFloat.greatestFiniteMagnitude
        manager.enumerateTextSegments(in: textRange, type: .standard, options: []) { _, frame, _, _ in
            top = min(top, frame.minY)
            bottom = max(bottom, frame.maxY)
            return true
        }
        guard bottom > top else { return nil }
        return (top, bottom)
    }

    private func tableBlock(in text: String, columnCount: Int = 4) throws -> TableBlock {
        try XCTUnwrap(
            TableLayout.blocks(in: text).first { $0.columnCount == columnCount },
            "前置条件：正文里要有 \(columnCount) 列表"
        )
    }

    /// 某一行源码所在段落的属性。
    ///
    /// 取值点落在**第一个单元格里**（`|` 之后一格），不是行首那个 `|`：
    /// 旧渲染会把 pipe 染成 clear，行首读出来的颜色说明不了文字可不可见。
    private func paragraphAttributes(
        of row: TableBlock.Row, in text: String, textView: EditorTextView
    ) -> [NSAttributedString.Key: Any] {
        let paragraph = (text as NSString).paragraphRange(
            for: NSRange(location: row.contentRange.location, length: 0)
        )
        let cell = row.cells.first.map { $0.location + 1 } ?? paragraph.location
        return textView.textStorage?.attributes(at: min(cell, paragraph.location + paragraph.length - 1),
                                                effectiveRange: nil) ?? [:]
    }

    // MARK: - 1. 源码折殁

    /// 每个源码段落：行高 1 pt（最后一段除外）、字号 0.1 pt、前景色 clear。
    func testSourceLinesCollapseToOnePointAndVanish() throws {
        let text = fourColumn
        let editor = makeEditor(text)
        let textView = editor.textView
        let block = try tableBlock(in: text)
        XCTAssertEqual(block.rows.count, 6, "前置条件：表头 + 分隔行 + 4 条数据行")

        for (index, row) in block.rows.enumerated() {
            let attributes = paragraphAttributes(of: row, in: text, textView: textView)
            let font = try XCTUnwrap(attributes[.font] as? NSFont, "第 \(index + 1) 段没有字体")
            XCTAssertEqual(font.pointSize, 0.1, accuracy: 0.001, "第 \(index + 1) 段字号没有压到 0.1 pt")
            let color = try XCTUnwrap(attributes[.foregroundColor] as? NSColor, "第 \(index + 1) 段没有颜色")
            XCTAssertEqual(color, NSColor.clear, "第 \(index + 1) 段前景色不是 clear")

            let style = try XCTUnwrap(attributes[.paragraphStyle] as? NSParagraphStyle, "第 \(index + 1) 段没有段落样式")
            XCTAssertEqual(style.lineSpacing, 0, accuracy: 0.001)
            XCTAssertEqual(style.paragraphSpacing, 0, accuracy: 0.001)
            XCTAssertEqual(style.paragraphSpacingBefore, 0, accuracy: 0.001)
            if index < block.rows.count - 1 {
                XCTAssertEqual(style.minimumLineHeight, 1, accuracy: 0.001, "第 \(index + 1) 段行高下限不是 1 pt")
                XCTAssertEqual(style.maximumLineHeight, 1, accuracy: 0.001, "第 \(index + 1) 段行高上限不是 1 pt")
                // 真实排版量：这一点靠属性表猜不出来。
                let height = try XCTUnwrap(extent(of: row.contentRange, in: textView)).bottom
                    - (try XCTUnwrap(extent(of: row.contentRange, in: textView)).top)
                XCTAssertEqual(height, 1, accuracy: 1.5, "第 \(index + 1) 段实际行高 \(height) pt，不是折殁后的 1 pt")
            }
        }

        // 普通正文段落一个属性都不该被折殁碰到。
        let firstParagraph = (text as NSString).paragraphRange(for: NSRange(location: 0, length: 0))
        let attributes = try XCTUnwrap(textView.textStorage?.attributes(at: firstParagraph.location, effectiveRange: nil))
        let font = try XCTUnwrap(attributes[.font] as? NSFont)
        XCTAssertEqual(font.pointSize, Theme.bodySize, accuracy: 0.001, "正文段落被折殁属性误伤")
        let color = try XCTUnwrap(attributes[.foregroundColor] as? NSColor)
        XCTAssertNotEqual(color, NSColor.clear, "正文段落的字色被折殁成 clear 了")
    }

    // MARK: - 2. 块高 = 自绘表高

    /// 块总高 ≈ 自绘表格高（±2 pt）：最后一段把整块撑到表格高度。
    func testBlockHeightMatchesWrappedTableHeight() throws {
        let text = fourColumn
        let editor = makeEditor(text)
        let textView = editor.textView
        let block = try tableBlock(in: text)

        let entry = try XCTUnwrap(
            textView.wrappedTables.first { $0.range == block.range },
            "没有为这张表算出自绘几何"
        )
        let tableHeight = entry.table.size.height
        XCTAssertGreaterThan(tableHeight, 40, "前置条件：表格要有点高度")

        let extent = try XCTUnwrap(extent(of: block.range, in: textView))
        let blockHeight = extent.bottom - extent.top
        XCTAssertEqual(blockHeight, tableHeight, accuracy: 2,
                       "块高 \(blockHeight) pt 与自绘表高 \(tableHeight) pt 不一致")

        // 最后一段自己撑起剩余高度。
        let last = try XCTUnwrap(block.rows.last)
        let lastStyles = paragraphAttributes(of: last, in: text, textView: textView)
        let style = try XCTUnwrap(lastStyles[.paragraphStyle] as? NSParagraphStyle)
        XCTAssertEqual(
            style.minimumLineHeight,
            max(1, tableHeight - CGFloat(block.rows.count - 1)),
            accuracy: 0.5,
            "最后一段的行高应是 自绘表高 −（行数 − 1）"
        )
    }

    // MARK: - 3. 正文列宽回到 34 em

    /// 4–6 列表不再撑开正文列：列宽 34 em，没有横滚。
    func testBodyColumnStaysAtThirtyFourEm() {
        let text = fourColumn
        XCTAssertGreaterThan(
            TableLayout.widestTableWidth(in: text), cap,
            "前置条件：这张表的自然宽超过 34 em，旧实现会撑开正文列"
        )
        let editor = makeEditor(text)
        XCTAssertEqual(editor.textView.columnTextWidth, 561, accuracy: 1,
                       "正文列宽应是 34 em = 561 pt，实测 \(editor.textView.columnTextWidth)")
        XCTAssertFalse(editor.scrollView.hasHorizontalScroller, "换行表不该再要横向滚动")
        XCTAssertFalse(editor.textView.isHorizontallyResizable)
        XCTAssertEqual(editor.textView.frame.width, editor.scrollView.contentView.bounds.width, accuracy: 1,
                       "frame 应回到可见宽")
    }

    // MARK: - 4. 关掉开关回到旧行为

    /// `tableWrapEnabled = false`：列宽被撑开、行高正常、kern 存在（同一份二进制的前后对照）。
    func testDisablingTableWrapRestoresLegacyRendering() throws {
        let text = fourColumn
        let editor = makeEditor(text)
        let textView = editor.textView
        let block = try tableBlock(in: text)

        // 先确认换行态：没有 kern、没有自绘块。
        XCTAssertTrue(textView.wrappedTables.contains { $0.range == block.range })
        let collapsed = paragraphAttributes(of: try XCTUnwrap(block.rows.first), in: text, textView: textView)
        XCTAssertEqual((try XCTUnwrap(collapsed[.font] as? NSFont)).pointSize, 0.1, accuracy: 0.001)

        // 关掉换行表：列宽要按表格自然宽撑开。
        textView.tableWrapEnabled = false
        editor.coordinator.restyle(force: true)
        textView.updateColumnLayout()
        textView.layoutSubtreeIfNeeded()

        let natural = TableLayout.widestTableWidth(in: text)
        XCTAssertEqual(textView.columnTextWidth, min(natural, cap * EditorTextView.wideTableCapFactor), accuracy: 2,
                       "关掉换行表后列宽要按表格自然宽撑开，实测 \(textView.columnTextWidth)")
        XCTAssertGreaterThan(textView.columnTextWidth, cap + 1, "旧行为：34 em 装不下这张表")
        XCTAssertTrue(editor.scrollView.hasHorizontalScroller, "旧行为：装不下就能横向滚")
        XCTAssertTrue(textView.wrappedTables.isEmpty, "关掉后不该再算自绘几何")

        // 行高回到正常（表头至少一个正文行高），且 kern 重新出现。
        let header = paragraphAttributes(of: try XCTUnwrap(block.rows.first), in: text, textView: textView)
        let font = try XCTUnwrap(header[.font] as? NSFont)
        XCTAssertEqual(font.pointSize, Theme.tableFontSize, accuracy: 0.001, "旧行为：表格字号 13 pt")
        let color = try XCTUnwrap(header[.foregroundColor] as? NSColor)
        XCTAssertNotEqual(color, NSColor.clear, "旧行为：表格文字可见")

        let headerExtent = try XCTUnwrap(extent(of: try XCTUnwrap(block.rows.first).contentRange, in: textView))
        XCTAssertGreaterThan(headerExtent.bottom - headerExtent.top, 8, "旧行为：行高不是 1 pt")

        var kernCount = 0
        let storage = try XCTUnwrap(textView.textStorage)
        storage.enumerateAttribute(.kern, in: block.range, options: []) { value, _, _ in
            if let kern = value as? CGFloat, abs(kern) > 0.01 { kernCount += 1 }
        }
        XCTAssertGreaterThan(kernCount, block.columnCount, "旧行为：靠 kern 对齐 pipe")
    }

    // MARK: - 5. 自绘几何与识别结果对得上

    /// `wrappedTables` 的范围、列数、行数与 `TableLayout.blocks` 一致（分隔行不参与自绘）。
    func testWrappedTablesMatchRecognizedBlocks() throws {
        let text = fourColumn
        let editor = makeEditor(text)
        let textView = editor.textView
        let blocks = TableLayout.blocks(in: text)
        XCTAssertFalse(blocks.isEmpty, "前置条件：正文里有表格")

        XCTAssertEqual(textView.wrappedTables.count, blocks.count)
        for block in blocks {
            let entry = try XCTUnwrap(textView.wrappedTables.first { $0.range == block.range })
            XCTAssertEqual(entry.table.columns.count, block.columnCount, "列数对不上")
            XCTAssertEqual(
                entry.table.rows.count, block.rows.filter { !$0.isDelimiter }.count,
                "自绘行数应等于源码行数减掉分隔行"
            )
            XCTAssertEqual(entry.table.rows.first?.isHeader, true, "第一行要是表头")
            XCTAssertGreaterThan(entry.table.size.width, 0)
            XCTAssertGreaterThan(entry.table.size.height, 0)
            // 一视觉行的高度必须是量化后的整数，块高才跟段落行高对得上。
            XCTAssertEqual(entry.table.lineHeight, TableWrap.lineHeight(font: Theme.tableFont), accuracy: 0.001)
        }
    }

    // MARK: - 6. 活动态判据（P2b 后只剩两种例外）

    /// 光标 / 选区落在表格块里也照样自绘；只有源码模式与「块内组字」退回旧渲染。
    func testCaretAndSelectionInsideTableStayWrapped() throws {
        let text = fourColumn
        let block = try tableBlock(in: text)
        let firstRowStart = try XCTUnwrap(block.rows.first).contentRange.location
        let editor = makeEditor(text, caret: firstRowStart + 2)
        let textView = editor.textView

        XCTAssertTrue(
            textView.rendersWrappedTable(block.range, expanded: false, selection: textView.selectedRange()),
            "光标在表格块里时也要自绘（插入点由 P2b 自己画）"
        )
        XCTAssertFalse(
            textView.rendersWrappedTable(block.range, expanded: true, selection: nil),
            "源码模式应走旧渲染"
        )
        XCTAssertTrue(
            textView.rendersWrappedTable(block.range, expanded: false, selection: nil),
            "光标不在块里时同样自绘"
        )
        XCTAssertTrue(textView.wrappedTables.contains { $0.range == block.range },
                      "光标在块里时也要算自绘几何")
        XCTAssertEqual(textView.insertionPointColor, .clear, "光标在块里时系统的插入点要让位")

        let inside = NSRange(location: block.rows[1].contentRange.location, length: 3)
        XCTAssertTrue(
            textView.rendersWrappedTable(block.range, expanded: false, selection: inside),
            "选区在表格块里时也要自绘（选区由 P2b 自己画）"
        )
    }

    /// 块内有输入法组字：只有那一块退回旧渲染。
    func testMarkedTextInsideTableFallsBackForThatBlockOnly() throws {
        let text = fourColumn
        let block = try tableBlock(in: text)
        let editor = makeEditor(text)
        let textView = editor.textView
        let inside = NSRange(location: block.rows[1].contentRange.location, length: 2)

        XCTAssertFalse(
            textView.rendersWrappedTable(block.range, expanded: false, selection: inside, markedText: true),
            "组字落在块内时必须露源码，否则看不到在打什么"
        )
        XCTAssertTrue(
            textView.rendersWrappedTable(block.range, expanded: false, selection: inside, markedText: false),
            "没在组字时不该退回旧渲染"
        )
    }
}
