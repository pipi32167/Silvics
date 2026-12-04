import AppKit
import XCTest
@testable import Silvics

/// issue #79 P1：表格换行的纯函数层（列宽 / 折行 / 几何 / 命中 / 反查）。
///
/// 只测纯函数：不建文本视图、不写属性、不发事件。
/// 坐标全部相对表格左上角（P2 再加 `textContainerOrigin` 与块顶 y）。
///
/// 用例里一律用 `XCTUnwrap` 取行 / 列 / 单元格：空实现（红阶段）要干净失败，
/// 不能靠数组越界把测试进程崩掉，否则后面的用例跑不到。
final class Issue79TableWrapTests: XCTestCase {

    private var font: NSFont { Theme.tableFont }
    private var unit: CGFloat { TableLayout.unitWidth(font: font) }
    private var lineHeight: CGFloat { TableWrap.lineHeight(font: font) }

    /// 三列、两行数据、短文本：列宽够宽时每格都是一行。
    private let simple = """
    | 项目 | 状态 | 备注 |
    | --- | :---: | --- |
    | 排版 | 未实现 | 三列 |
    | 对齐 | 待验证 | 等宽 |
    """

    /// 第一格 19 个 CJK 字，可用宽给窄了就会折成两行。
    private let long = """
    | 列 | 值 |
    | --- | --- |
    | 一段很长很长很长很长很长很长的中文文本 | 短 |
    | 甲 | 乙 |
    """

    // MARK: - 工具

    private func wrap(_ text: String, available: CGFloat) throws -> WrappedTable {
        let block = try XCTUnwrap(TableLayout.blocks(in: text).first, "没有识别出表格")
        return TableWrap.layout(block: block, in: text, availableWidth: available, font: font)
    }

    /// 用 AppKit 独立量一遍宽度（不借 `TableWrap` 的实现）。
    private func measured(_ text: String) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font]).width
    }

    private func substring(_ range: NSRange, in text: String) -> String {
        (text as NSString).substring(with: range)
    }

    private func joined(_ ranges: [NSRange], in text: String) -> String {
        ranges.map { substring($0, in: text) }.joined()
    }

    // MARK: - 1. 列宽分配

    func testColumnWidthsShareByNaturalWidth() {
        let natural = [10, 20, 30, 40]
        let available: CGFloat = 400
        let widths = TableWrap.columnWidths(natural: natural, available: available, unit: unit)

        let minWidth = 6 * unit
        let maxWidth = 24 * unit
        XCTAssertEqual(widths.count, 4)
        // 空实现（红阶段）返回空数组：先守住索引，别让「索引越界」把测试进程崩掉。
        guard widths.count == natural.count else {
            return XCTFail("列数不对：\(widths.count) != \(natural.count)")
        }
        // 余量必须分完。
        XCTAssertEqual(widths.reduce(0, +), available, accuracy: 0.5)
        for (index, width) in widths.enumerated() {
            XCTAssertGreaterThanOrEqual(width, minWidth - 0.5, "第 \(index) 列低于最小列宽")
            XCTAssertLessThanOrEqual(width, maxWidth + 0.5, "第 \(index) 列超过单列上限")
        }
        // 按比例：期望 = 最小宽 + 余量 × want / Σwant。
        let wants = natural.map { max(0, CGFloat($0) * unit - minWidth) }
        let totalWant = wants.reduce(0, +)
        let remaining = available - 4 * minWidth
        XCTAssertGreaterThan(totalWant, 0)
        for index in natural.indices {
            let expected = minWidth + remaining * wants[index] / totalWant
            XCTAssertEqual(widths[index], expected, accuracy: 0.5, "第 \(index) 列分配比例不对")
        }
        // 自然宽更宽的列不得更窄。
        XCTAssertEqual(widths, widths.sorted())
    }

    func testColumnWidthsRespectMaxColumnWidth() throws {
        // 一列极宽 + 两列极窄，可用宽远远够：宽的那列必须停在单列上限。
        let widths = TableWrap.columnWidths(natural: [200, 1, 1], available: 5000, unit: unit)
        let maxWidth = 24 * unit
        XCTAssertEqual(widths.count, 3)
        XCTAssertEqual(try XCTUnwrap(widths.first), maxWidth, accuracy: 0.5)
        for width in widths {
            XCTAssertLessThanOrEqual(width, maxWidth + 0.5)
            XCTAssertGreaterThanOrEqual(width, 6 * unit - 0.5)
        }
        XCTAssertLessThan(widths.reduce(0, +), 5000)
    }

    func testColumnWidthsFillAvailableWidth() {
        let available: CGFloat = 500
        let widths = TableWrap.columnWidths(natural: [10, 10, 10], available: available, unit: unit)
        XCTAssertEqual(widths.count, 3)
        XCTAssertEqual(widths.reduce(0, +), available, accuracy: 0.5)
        XCTAssertTrue(widths.allSatisfy { $0 > 6 * unit })
    }

    func testColumnWidthsFallBackToMinimumWhenTooNarrow() {
        let natural = [Int](repeating: 10, count: 10)
        let widths = TableWrap.columnWidths(natural: natural, available: 100, unit: unit)
        XCTAssertEqual(widths.count, 10)
        for width in widths {
            XCTAssertEqual(width, 6 * unit, accuracy: 0.01)
        }
    }

    func testSingleColumnTakesAvailableWidthUpToMax() throws {
        let wide = TableWrap.columnWidths(natural: [10], available: 300, unit: unit)
        XCTAssertEqual(wide.count, 1)
        XCTAssertEqual(try XCTUnwrap(wide.first), 24 * unit, accuracy: 0.5)

        let narrow = TableWrap.columnWidths(natural: [10], available: 100, unit: unit)
        XCTAssertEqual(try XCTUnwrap(narrow.first), 100, accuracy: 0.5)
    }

    func testNoColumnsAsksForNoWidths() {
        XCTAssertEqual(TableWrap.columnWidths(natural: [], available: 400, unit: unit), [])
    }

    // MARK: - 2. 折行

    func testASCIIBreaksAtSpaces() throws {
        let text = "hello world foo bar"
        let lines = TableWrap.cellLines(text, width: 100, font: font)
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(substring(try XCTUnwrap(lines.first), in: text), "hello world ")
        XCTAssertEqual(joined(lines, in: text), text, "折行不许丢字")
    }

    func testCJKBreaksPerCharacter() throws {
        let text = "表格换行的纯函数层"
        let lines = TableWrap.cellLines(text, width: 80, font: font)
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(substring(try XCTUnwrap(lines.first), in: text), "表格换行的纯")
        XCTAssertEqual(joined(lines, in: text), text)
    }

    func testMixedCJKAndASCIIWraps() {
        let text = "表格 wraps fine 混排 ok"
        let lines = TableWrap.cellLines(text, width: 100, font: font)
        XCTAssertEqual(joined(lines, in: text), text)
        XCTAssertEqual(lines.count, 2)
        for line in lines {
            XCTAssertLessThanOrEqual(measured(substring(line, in: text)), 100 + unit,
                                     "行宽超过给定宽度")
        }
    }

    func testLongTokenHardBreaks() {
        let text = String(repeating: "a", count: 36)
        let lines = TableWrap.cellLines(text, width: 40, font: font)
        XCTAssertEqual(joined(lines, in: text), text)
        XCTAssertGreaterThan(lines.count, 1)
        for line in lines {
            XCTAssertGreaterThan(line.length, 0, "出现了空行")
            XCTAssertLessThanOrEqual(measured(substring(line, in: text)), 40 + 0.01, "硬断后仍超宽")
        }
    }

    func testEmptyCellIsOneEmptyLine() throws {
        let lines = TableWrap.cellLines("", width: 40, font: font)
        XCTAssertEqual(lines.count, 1)
        let line = try XCTUnwrap(lines.first)
        XCTAssertEqual(line.location, 0)
        XCTAssertEqual(line.length, 0)
    }

    func testCellTextIsTrimmedAndSourceStartIsAbsolute() throws {
        let text = "| 甲 | 乙 |\n| --- | --- |\n|    排版  | 对齐 |\n"
        let wrapped = try wrap(text, available: 400)
        XCTAssertEqual(wrapped.rows.count, 2, "分隔行不该参与自绘")
        let row = try XCTUnwrap(wrapped.rows.last)
        XCTAssertFalse(row.isHeader)
        let cell = try XCTUnwrap(row.cells.first)
        XCTAssertEqual(cell.text, "排版")
        XCTAssertEqual(substring(NSRange(location: cell.sourceStart, length: 2), in: text), "排版")
        XCTAssertEqual(cell.lines.count, 1)
        let line = try XCTUnwrap(cell.lines.first)
        XCTAssertEqual(line.sourceRange, NSRange(location: cell.sourceStart, length: 2))
        XCTAssertEqual(line.range, NSRange(location: 0, length: 2))
    }

    func testColumnWrappingNamesTheLongCell() throws {
        // 19 个 CJK 字、列宽 151.8 → 内宽 139.8 → 10 + 9 两行。
        let wrapped = try wrap(long, available: 200)
        let row = try XCTUnwrap(wrapped.rows.first { !$0.isHeader })
        let cell = try XCTUnwrap(row.cells.first)
        XCTAssertEqual(cell.lines.count, 2)
        XCTAssertEqual(cell.lines.map(\.sourceRange.length), [10, 9])
        XCTAssertEqual(cell.lines[1].range.location, 10)
        // 每行实测宽度不超过单元格内宽（允许尾随空格越界一个字宽）。
        let column = try XCTUnwrap(wrapped.columns.first)
        let innerWidth = column.width - 2 * TableWrap.cellPaddingX
        for line in cell.lines {
            XCTAssertLessThanOrEqual(line.width, innerWidth + unit)
            XCTAssertGreaterThan(line.width, 0)
        }
    }

    // MARK: - 3. 几何

    func testRowHeightsHeaderGapAndTableSize() throws {
        let wrapped = try wrap(long, available: 200)
        XCTAssertEqual(wrapped.columns.count, 2)
        XCTAssertEqual(wrapped.rows.count, 3, "表头 + 两条数据行（分隔行被跳过）")
        guard wrapped.columns.count == 2, wrapped.rows.count == 3 else {
            return XCTFail("行/列数不对：rows=\(wrapped.rows.count) columns=\(wrapped.columns.count)")
        }
        XCTAssertEqual(wrapped.rows[0].isHeader, true)
        XCTAssertEqual(wrapped.rows[1].isHeader, false)

        // 行高 = 该行最多的单元格行数 × 行高 + 上下内边距。
        for row in wrapped.rows {
            let maxLines = row.cells.map { max($0.lines.count, 1) }.max() ?? 1
            XCTAssertEqual(row.height, CGFloat(maxLines) * lineHeight + 2 * TableWrap.cellPaddingY,
                           accuracy: 0.01)
            XCTAssertGreaterThanOrEqual(row.height, lineHeight)
        }
        XCTAssertEqual(wrapped.rows[1].cells.first?.lines.count, 2, "第一格应折成两行")
        XCTAssertEqual(wrapped.rows[0].height, lineHeight + 2 * TableWrap.cellPaddingY, accuracy: 0.01)

        // 表头与第一条数据行之间多 6 pt。
        XCTAssertEqual(wrapped.rows[1].top - (wrapped.rows[0].top + wrapped.rows[0].height),
                       TableWrap.headerGap, accuracy: 0.01)
        // 其余相邻行紧贴。
        XCTAssertEqual(wrapped.rows[2].top, wrapped.rows[1].top + wrapped.rows[1].height, accuracy: 0.01)

        // 整表宽 = 各列宽之和；高 = 最后一行底。
        XCTAssertEqual(wrapped.columns[0].x, 0, accuracy: 0.01)
        XCTAssertEqual(wrapped.columns[1].x, wrapped.columns[0].width, accuracy: 0.01)
        XCTAssertEqual(wrapped.size.width, wrapped.columns.map(\.width).reduce(0, +), accuracy: 0.01)
        XCTAssertEqual(wrapped.size.height,
                       wrapped.rows[2].top + wrapped.rows[2].height, accuracy: 0.01)
        // 表格顶部从 0 起。
        XCTAssertEqual(wrapped.rows[0].top, 0, accuracy: 0.01)
    }

    func testDelimiterRowIsNotDrawn() throws {
        let wrapped = try wrap(simple, available: 400)
        XCTAssertEqual(TableLayout.blocks(in: simple).first?.rows.count, 4)
        XCTAssertEqual(wrapped.rows.count, 3)
        XCTAssertEqual(wrapped.rows.map(\.cells.count), [3, 3, 3])
    }

    func testCellsMatchBlockCellsInOrder() throws {
        let wrapped = try wrap(simple, available: 400)
        let block = try XCTUnwrap(TableLayout.blocks(in: simple).first)
        let drawn = block.rows.filter { !$0.isDelimiter }
        XCTAssertEqual(wrapped.rows.count, drawn.count)
        for (index, row) in wrapped.rows.enumerated() {
            let expected = drawn[index].cells.map {
                substring($0, in: simple).trimmingCharacters(in: .whitespaces)
            }
            XCTAssertEqual(row.cells.map(\.text), expected)
            XCTAssertEqual(row.cells.count, block.columnCount)
        }
    }

    // MARK: - 4. 命中

    func testCharacterIndexAtEveryCharCenter() throws {
        let wrapped = try wrap(simple, available: 400)
        var checked = 0
        for (rowIndex, row) in wrapped.rows.enumerated() {
            for cell in row.cells {
                for line in cell.lines where line.sourceRange.length > 0 {
                    let start = line.sourceRange.location
                    let end = start + line.sourceRange.length
                    for offset in [start, start + line.sourceRange.length / 2, end - 1] {
                        let caret = try XCTUnwrap(wrapped.caretRect(for: offset),
                                                  "行 \(rowIndex) 偏移 \(offset) 没有插入点矩形")
                        // 该字符的推进宽度取自相邻插入点，避免把命中实现借进构造里。
                        var advance: CGFloat = 1
                        if let next = wrapped.caretRect(for: offset + 1), next.minY == caret.minY,
                           next.minX > caret.minX {
                            advance = next.minX - caret.minX
                        }
                        let point = CGPoint(x: caret.minX + advance / 2, y: caret.midY)
                        let hit = try XCTUnwrap(wrapped.characterIndex(at: point),
                                                "点 \(point) 没命中任何偏移")
                        XCTAssertLessThanOrEqual(abs(hit - offset), 1,
                                                 "点 \(offset) 的字符中心回落到了 \(hit)")
                        checked += 1
                    }
                }
            }
        }
        XCTAssertGreaterThanOrEqual(checked, 9, "用例应当覆盖每一格的三个位置")
    }

    func testPointOutsideTableIsNil() throws {
        let wrapped = try wrap(simple, available: 400)
        let size = wrapped.size
        XCTAssertGreaterThan(size.width, 0)
        XCTAssertGreaterThan(size.height, 0)
        XCTAssertNil(wrapped.characterIndex(at: CGPoint(x: -1, y: 5)))
        XCTAssertNil(wrapped.characterIndex(at: CGPoint(x: size.width + 1, y: 5)))
        XCTAssertNil(wrapped.characterIndex(at: CGPoint(x: 5, y: -1)))
        XCTAssertNil(wrapped.characterIndex(at: CGPoint(x: 5, y: size.height + 1)))
        XCTAssertNil(wrapped.caretRect(for: -1))
        XCTAssertNil(wrapped.caretRect(for: 1_000_000))
    }

    func testClickRightOfCellTextReturnsLineEnd() throws {
        let wrapped = try wrap(simple, available: 400)
        let row = try XCTUnwrap(wrapped.rows.first { !$0.isHeader })
        let cell = try XCTUnwrap(row.cells.first)
        let line = try XCTUnwrap(cell.lines.first)
        let column = try XCTUnwrap(wrapped.columns.first)
        // 该格文本很短，右侧一定有空白。
        let textRight = TableWrap.cellPaddingX + line.width
        XCTAssertLessThan(textRight, column.width - 2, "这一格没有右侧空白，用例前提不成立")
        let point = CGPoint(x: column.width - 1, y: row.top + TableWrap.cellPaddingY + lineHeight / 2)
        XCTAssertEqual(wrapped.characterIndex(at: point),
                       line.sourceRange.location + line.sourceRange.length)
    }

    func testClickInEachColumnHitsThatColumn() throws {
        let wrapped = try wrap(simple, available: 400)
        let row = try XCTUnwrap(wrapped.rows.first { !$0.isHeader })
        for (index, column) in wrapped.columns.enumerated() {
            let cell = try XCTUnwrap(row.cells.indices.contains(index) ? row.cells[index] : nil)
            let firstLine = try XCTUnwrap(cell.lines.first)
            XCTAssertGreaterThan(firstLine.sourceRange.length, 0)
            let point = CGPoint(x: column.x + TableWrap.cellPaddingX + 1,
                                y: row.top + TableWrap.cellPaddingY + lineHeight / 2)
            XCTAssertEqual(wrapped.characterIndex(at: point), firstLine.sourceRange.location,
                           "第 \(index) 列命中了别的格")
        }
    }

    func testClickBelowLastRowStillHitsLastRow() throws {
        let wrapped = try wrap(simple, available: 400)
        let last = try XCTUnwrap(wrapped.rows.last)
        let cell = try XCTUnwrap(last.cells.first)
        let lastLine = try XCTUnwrap(cell.lines.last)
        // 点最后一行底部、第一格左内边距里 → 仍归最后一行第一格的行首。
        let point = CGPoint(x: TableWrap.cellPaddingX + 1, y: last.top + last.height - 1)
        XCTAssertEqual(wrapped.characterIndex(at: point), lastLine.sourceRange.location)
    }

    // MARK: - 5. 反函数

    func testCaretRectInvertsThroughCharacterIndex() throws {
        let wrapped = try wrap(long, available: 200)
        var checked = 0
        for row in wrapped.rows {
            for cell in row.cells {
                for line in cell.lines where line.sourceRange.length > 0 {
                    let start = line.sourceRange.location
                    let end = start + line.sourceRange.length
                    for offset in start...end {
                        let caret = try XCTUnwrap(wrapped.caretRect(for: offset),
                                                  "偏移 \(offset) 没有插入点矩形")
                        XCTAssertEqual(caret.height, lineHeight, accuracy: 0.01)
                        let point = CGPoint(x: caret.minX + 0.5, y: caret.midY)
                        let hit = try XCTUnwrap(wrapped.characterIndex(at: point))
                        XCTAssertLessThanOrEqual(abs(hit - offset), 1, "偏移 \(offset) → 点 → \(hit)")
                        checked += 1
                    }
                }
            }
        }
        XCTAssertGreaterThanOrEqual(checked, 25, "用例应当覆盖整篇文章的偏移")
    }

    func testSelectionRectsSpanVisualLines() throws {
        let wrapped = try wrap(long, available: 200)
        let row = try XCTUnwrap(wrapped.rows.first { !$0.isHeader })
        let cell = try XCTUnwrap(row.cells.first)
        XCTAssertEqual(cell.lines.count, 2)
        let first = cell.lines[0].sourceRange
        let second = cell.lines[1].sourceRange
        let start = first.location + 2
        let end = second.location + 2
        let rects = wrapped.selectionRects(for: NSRange(location: start, length: end - start))

        XCTAssertEqual(rects.count, 2, "跨视觉行应切成两块")
        let column = try XCTUnwrap(wrapped.columns.first)
        for rect in rects {
            XCTAssertEqual(rect.height, lineHeight, accuracy: 0.01)
            XCTAssertGreaterThanOrEqual(rect.minY, row.top - 0.01)
            XCTAssertLessThanOrEqual(rect.maxY, row.top + row.height + 0.01)
            XCTAssertGreaterThanOrEqual(rect.minX, TableWrap.cellPaddingX - 0.01)
            XCTAssertLessThanOrEqual(rect.maxX, column.width - TableWrap.cellPaddingX + 0.01)
        }
        XCTAssertEqual(rects[1].minY - rects[0].minY, lineHeight, accuracy: 0.01)
        XCTAssertGreaterThan(rects[0].width, 0)
        XCTAssertGreaterThan(rects[1].width, 0)
    }

    func testSelectionRectsCrossCells() throws {
        let wrapped = try wrap(simple, available: 400)
        let row = try XCTUnwrap(wrapped.rows.first { !$0.isHeader })
        let firstCell = try XCTUnwrap(row.cells.first)
        let lastCell = try XCTUnwrap(row.cells.last)
        let firstLine = try XCTUnwrap(firstCell.lines.first)
        let lastLine = try XCTUnwrap(lastCell.lines.last)
        let start = firstLine.sourceRange.location
        let end = lastLine.sourceRange.location + lastLine.sourceRange.length
        let rects = wrapped.selectionRects(for: NSRange(location: start, length: end - start))
        XCTAssertEqual(rects.count, 3, "三个单元格应各给一块")
        for (index, rect) in rects.enumerated() {
            XCTAssertEqual(rect.height, lineHeight, accuracy: 0.01)
            XCTAssertEqual(rect.minY, row.top + TableWrap.cellPaddingY, accuracy: 0.01)
            XCTAssertEqual(rect.minX, wrapped.columns[index].x + TableWrap.cellPaddingX, accuracy: 0.01)
        }
    }

    func testEmptySelectionYieldsNoRects() throws {
        let wrapped = try wrap(simple, available: 400)
        XCTAssertGreaterThan(wrapped.size.width, 0)
        XCTAssertEqual(wrapped.selectionRects(for: NSRange(location: 0, length: 0)), [])
    }
}
