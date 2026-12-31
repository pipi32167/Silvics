import AppKit
import Foundation

/// 折行后的一个单元格：显示文本（已去掉源码里的首尾空格与渲染态隐藏的反斜杠转义）、
/// 每行的字符区间与宽度，以及回落到源码 UTF-16 偏移的映射。
struct WrappedCell {
    /// 显示文本：单元格源码去掉首尾空白，再去掉渲染态隐藏的反斜杠。
    var text: String
    /// 单元格在源码里（去首尾空白后）的 UTF-16 长度，含被隐藏的字符。
    var sourceLength: Int = 0
    /// `text` 里每个 UTF-16 单元相对 `sourceStart` 的源码偏移。
    /// nil = 没有隐藏字符，显示偏移与源码偏移恒等（不为普通表格分配映射表）。
    var visibleSourceIndices: [Int]?
    /// `text` 在整篇正文里的起始 UTF-16 偏移。
    var sourceStart: Int
    var lines: [CellLine]

    var isEmpty: Bool { text.isEmpty }

    /// 该格源码在整篇正文里的末尾偏移（含被隐藏的字符）。
    var sourceEnd: Int { sourceStart + sourceLength }

    /// 显示边界偏移（0...text.length）→ 相对 `sourceStart` 的源码偏移。
    /// 隐藏字符归到它前面的显示段。
    func sourceOffset(forDisplayBoundary offset: Int) -> Int {
        guard let visible = visibleSourceIndices else {
            return min(max(offset, 0), sourceLength)
        }
        let length = (text as NSString).length
        if offset <= 0 { return 0 }
        if offset >= length { return sourceLength }
        return visible[offset]
    }

    /// 相对 `sourceStart` 的源码偏移 → 显示边界偏移；落在隐藏字符上时归到前一个显示边界。
    func displayOffset(forSourceOffset offset: Int) -> Int {
        guard let visible = visibleSourceIndices else {
            return min(max(offset, 0), sourceLength)
        }
        guard offset > 0 else { return 0 }
        var low = 0
        var high = visible.count
        while low < high {
            let mid = (low + high) / 2
            if visible[mid] < offset { low = mid + 1 } else { high = mid }
        }
        return low
    }
}

/// 单元格里的一视觉行。
///
/// `range` 相对 `WrappedCell.text`（显示文本）；`sourceRange` 是整篇正文的 UTF-16 源码区间。
struct CellLine {
    /// 相对 `WrappedCell.text` 的区间（不含换行）。
    var range: NSRange
    /// 整篇正文里的绝对源码区间（含这一行对应的隐藏反斜杠）。
    var sourceRange: NSRange
    /// 这一行实测宽度（按显示文本整形）。
    var width: CGFloat
}

/// 表格的一列：相对表格左上角的 x 与宽度。
struct WrappedColumn {
    var x: CGFloat
    var width: CGFloat
}

/// 表格的一行：相对表格顶部的 y、行高与各列单元格。
struct WrappedRow {
    /// 相对表格顶部。
    var top: CGFloat
    /// = max(单元格行数) × 行高 + 上下内边距。
    ///
    /// 表头与数据行之间的 6 pt 空气不算在这里，它加在下一条数据行的 `top` 上
    /// （`TableWrap.headerGap`），这样「行高只由内容决定」这条判据才成立。
    var height: CGFloat
    var isHeader: Bool
    var cells: [WrappedCell]
    /// 这一行在整篇正文里的源码区间（不含行尾换行）。三击选整行靠它。
    var sourceRange: NSRange = NSRange(location: 0, length: 0)
}

/// 一张自绘表格的完整几何：列、行、总尺寸，以及坐标与源码偏移的双向映射。
///
/// 坐标一律相对**表格左上角**（P2 再加 `textContainerOrigin` 与块顶的 y）。
/// 不碰 `NSTextView`，全部可单测。
struct WrappedTable {
    var columns: [WrappedColumn]
    var rows: [WrappedRow]
    /// 整表尺寸（含边框）：宽 = 各列宽之和，高 = 最后一行底。
    var size: NSSize
    /// 一视觉行的高度（`TableWrap.lineHeight(font:)`）。命中与反查都要拿它切行。
    var lineHeight: CGFloat = 0
    /// 量宽用的字体。命中给字找 x 时必须与折行用同一个字号，不能每次重取默认值。
    var font: NSFont = Theme.tableFont

    // MARK: - 网格线

    /// 横线（相对表格顶部）：外框上边 + 每行底边，共 `行数 + 1` 条。
    ///
    /// 表头分隔线就是**表头这一行的底边**，已经含在里面：表头与第一条数据行之间那 6 pt
    /// 空气（`TableWrap.headerGap`）里只画这一条，再给数据行顶边补一条就成了两条相距 6 pt
    /// 的错位框。绘制与断言都读这一份，别各算一套。
    var horizontalRuleYs: [CGFloat] {
        [0] + rows.map { $0.top + $0.height }
    }

    /// 表头与数据行之间的分隔线（= 表头底边）。没有表头、或只有表头一行时返回 nil。
    var headerSeparatorY: CGFloat? {
        guard rows.count > 1, let header = rows.first, header.isHeader else { return nil }
        return header.top + header.height
    }

    /// 竖线（相对表格左缘）：每列左缘 + 右外框，共 `列数 + 1` 条。
    var verticalRuleXs: [CGFloat] {
        columns.map(\.x) + [size.width]
    }

    // MARK: - 双击 / 三击（issue #79 P3）

    /// 源码偏移落在哪一格。
    func cell(at index: Int) -> (row: WrappedRow, columnIndex: Int, cell: WrappedCell)? {
        for row in rows {
            for (columnIndex, cell) in row.cells.enumerated() where columnIndex < columns.count {
                let start = cell.sourceStart
                let end = cell.sourceEnd
                if index >= start, index <= end { return (row, columnIndex, cell) }
            }
        }
        return nil
    }

    /// 双击选词：`index` 处那一个「词」在源码里的区间。
    ///
    /// 判据：按 `CharacterSet.alphanumerics` + 下划线切词（汉字算词，能与标点分开），
    /// 落在标点 / 空格上时选那一段连成一串的非词字符；落在格尾时按最后一个字算。
    /// 返回的是**源码**区间（= `cell.sourceStart + 格内偏移`），系统可以直接 `setSelectedRange`。
    func wordRange(at index: Int) -> NSRange? {
        guard let hit = cell(at: index) else { return nil }
        let cell = hit.cell
        let ns = cell.text as NSString
        let length = ns.length
        guard length > 0 else { return NSRange(location: cell.sourceStart, length: 0) }
        let localSource = min(max(index - cell.sourceStart, 0), cell.sourceLength)
        let display = cell.displayOffset(forSourceOffset: localSource)
        var local = min(max(display, 0), length)
        if local == length { local -= 1 }
        let anchorIsWord = Self.isWordUnit(ns.character(at: local))
        var start = local
        while start > 0, Self.isWordUnit(ns.character(at: start - 1)) == anchorIsWord { start -= 1 }
        var end = local + 1
        while end < length, Self.isWordUnit(ns.character(at: end)) == anchorIsWord { end += 1 }
        let sourceStart = cell.sourceStart + cell.sourceOffset(forDisplayBoundary: start)
        let sourceEnd = cell.sourceStart + cell.sourceOffset(forDisplayBoundary: end)
        return NSRange(location: sourceStart, length: max(0, sourceEnd - sourceStart))
    }

    /// 三击选一整行：`index` 所在那一行的源码区间（不含行尾换行）。
    func sourceRowRange(at index: Int) -> NSRange? {
        for row in rows {
            let start = row.sourceRange.location
            let end = start + row.sourceRange.length
            if index >= start, index <= end { return row.sourceRange }
        }
        return nil
    }

    /// 一个 UTF-16 单元算不算「词」的一部分。
    ///
    /// 代理对（emoji 等）两半都算词，选出来的区间才不会切开一个字符。
    private static func isWordUnit(_ unit: unichar) -> Bool {
        guard let scalar = Unicode.Scalar(unit) else { return true }
        return CharacterSet.alphanumerics.contains(scalar) || scalar == "_"
    }

    // MARK: - 反查

    /// 点 → 源码偏移。点在表格外返回 nil。
    ///
    /// 「表格外」按 `size` 判：表格内的空隙（表头后 6 pt、单元格右/下内边距）都算表内，
    /// 就近归到上一行 / 行尾，不返回 nil —— 落在空隙上的点击也要有个确定结果。
    func characterIndex(at point: CGPoint) -> Int? {
        guard !rows.isEmpty, !columns.isEmpty else { return nil }
        guard point.x >= 0, point.x <= size.width, point.y >= 0, point.y <= size.height else {
            return nil
        }
        guard let rowIndex = rowIndex(at: point.y),
              let columnIndex = columnIndex(at: point.x),
              columnIndex < rows[rowIndex].cells.count else { return nil }
        let row = rows[rowIndex]
        let cell = row.cells[columnIndex]
        guard let lineIndex = self.lineIndex(in: cell, rowTop: row.top, at: point.y) else {
            // 空单元格没有可量的行：落在格首。
            return cell.sourceStart
        }
        let line = cell.lines[lineIndex]
        let localX = point.x - columns[columnIndex].x - TableWrap.cellPaddingX
        // 右侧留白 → 该视觉行的行尾（源码里这一行的实际末尾）。
        if localX >= line.width { return line.sourceRange.location + line.sourceRange.length }
        if localX <= 0 { return line.sourceRange.location }

        // 行内找最近的字符边界。区间是 UTF-16，`CTLineGetStringIndexForPosition` 给的也是。
        let slice = (cell.text as NSString).substring(with: line.range)
        let ctLine = CTLineCreateWithAttributedString(
            NSAttributedString(string: slice, attributes: [.font: font])
        )
        let indexInLine = CTLineGetStringIndexForPosition(ctLine, CGPoint(x: localX, y: 0))
        guard indexInLine != kCFNotFound, indexInLine >= 0 else {
            return line.sourceRange.location
        }
        let clamped = min(max(Int(indexInLine), 0), line.range.length)
        return cell.sourceStart + cell.sourceOffset(forDisplayBoundary: line.range.location + clamped)
    }

    /// 源码偏移 → 插入点矩形（高度取该视觉行行高，宽度 1 供画竖线）。
    ///
    /// 偏移落在单元格首尾空白里时夹到该格的文本末尾（空白不参与排版，没有自己的 x）。
    func caretRect(for index: Int) -> NSRect? {
        guard index >= 0, !rows.isEmpty else { return nil }
        for row in rows {
            for (columnIndex, cell) in row.cells.enumerated() where columnIndex < columns.count {
                let start = cell.sourceStart
                let end = cell.sourceEnd
                guard index >= start, index <= end else { continue }
                guard let lineIndex = self.lineIndex(in: cell, at: index) else { return nil }
                let line = cell.lines[lineIndex]
                let offset = xOffset(in: cell, line: line, offset: index)
                return NSRect(
                    x: columns[columnIndex].x + TableWrap.cellPaddingX + offset,
                    y: row.top + TableWrap.cellPaddingY + CGFloat(lineIndex) * lineHeight,
                    width: 1,
                    height: lineHeight
                )
            }
        }
        return nil
    }

    /// 源码区间 → 选区矩形（按视觉行切块，可能多块；跨单元格、跨行都各给一块）。
    func selectionRects(for range: NSRange) -> [NSRect] {
        guard range.length > 0, range.location >= 0 else { return [] }
        let rangeEnd = range.location + range.length
        var out: [NSRect] = []
        for row in rows {
            for (columnIndex, cell) in row.cells.enumerated() where columnIndex < columns.count {
                let column = columns[columnIndex]
                let interior = max(column.width - 2 * TableWrap.cellPaddingX, 0)
                for (lineIndex, line) in cell.lines.enumerated() {
                    let lineStart = line.sourceRange.location
                    let lineEnd = lineStart + line.sourceRange.length
                    let from = max(lineStart, range.location)
                    let to = min(lineEnd, rangeEnd)
                    guard from < to else { continue }
                    let startX = xOffset(in: cell, line: line, offset: from)
                    let endX = xOffset(in: cell, line: line, offset: to)
                    // 选区不画进单元格内边距。
                    let width = min(max(endX - startX, 0), max(interior - startX, 0))
                    out.append(NSRect(
                        x: column.x + TableWrap.cellPaddingX + startX,
                        y: row.top + TableWrap.cellPaddingY + CGFloat(lineIndex) * lineHeight,
                        width: width,
                        height: lineHeight
                    ))
                }
            }
        }
        return out
    }

    // MARK: - 定位

    /// 点 → 行：取 `top` 不晚于该 y 的最后一行（落在表头后的 6 pt 空气里归表头）。
    private func rowIndex(at y: CGFloat) -> Int? {
        guard !rows.isEmpty else { return nil }
        for index in rows.indices.reversed() where y >= rows[index].top {
            return index
        }
        return 0
    }

    /// 点 → 列：取 `x` 不晚于该点的最后一列。
    private func columnIndex(at x: CGFloat) -> Int? {
        guard !columns.isEmpty else { return nil }
        for index in columns.indices.reversed() where x >= columns[index].x {
            return index
        }
        return 0
    }

    /// 点 → 单元格里的视觉行：按 y 落在第几个行高区间（超出最后一行算最后一行）。
    private func lineIndex(in cell: WrappedCell, rowTop: CGFloat, at y: CGFloat) -> Int? {
        guard !cell.lines.isEmpty, lineHeight > 0 else { return nil }
        let localY = y - rowTop - TableWrap.cellPaddingY
        let raw = Int(floor(localY / lineHeight))
        guard raw >= 0 else { return nil }
        return min(raw, cell.lines.count - 1)
    }

    /// 偏移 → 视觉行：取起始不晚于该偏移的最后一行（行尾与下一行之间归上一行）。
    private func lineIndex(in cell: WrappedCell, at index: Int) -> Int? {
        guard !cell.lines.isEmpty else { return nil }
        var chosen = 0
        for (lineIndex, line) in cell.lines.enumerated() {
            if index >= line.sourceRange.location { chosen = lineIndex } else { break }
        }
        return chosen
    }

    /// 源码偏移相对该视觉行左端的 x。
    ///
    /// 隐藏转义不占宽：先换算成显示偏移，再按显示文本量前缀。
    private func xOffset(in cell: WrappedCell, line: CellLine, offset: Int) -> CGFloat {
        let lineStart = line.sourceRange.location
        let lineEnd = lineStart + line.sourceRange.length
        if offset >= lineEnd { return line.width }
        if offset <= lineStart { return 0 }
        let localSource = offset - cell.sourceStart
        let display = cell.displayOffset(forSourceOffset: localSource)
        let local = min(max(display - line.range.location, 0), line.range.length)
        guard local > 0 else { return 0 }
        let prefix = (cell.text as NSString).substring(
            with: NSRange(location: line.range.location, length: local)
        )
        return TableWrap.measure(prefix, font: font)
    }
}

/// 表格换行：列宽分配、单元格折行、整表几何、命中与反查。
///
/// 全部是纯函数（只碰字符串、字体与数字），不碰 `NSTextView`，可以单测。
/// 与 `TableLayout` 的分工：
/// - `TableLayout` 管「识别 + 靠 kern 对齐 pipe」的老渲染（表格与正文同源，露源码）；
/// - `TableWrap` 管「按可用宽折行 + 自绘整张表」的新渲染（P2 接入，始终不露源码）。
enum TableWrap {
    /// 单列下限：6 个 ASCII 宽。
    static let minColumnWidth: CGFloat = 6 * TableLayout.unitWidth()
    /// 单列上限：24 个 ASCII 宽。
    static let maxColumnWidth: CGFloat = 24 * TableLayout.unitWidth()
    /// 单元格左右内边距。
    static let cellPaddingX: CGFloat = 6
    /// 单元格上下内边距。
    static let cellPaddingY: CGFloat = 3
    /// 表头行与第一条数据行之间的空气（`Theme.tableHeaderGap` 的观感）。
    static let headerGap: CGFloat = 6

    /// 一视觉行的高度：`ceil(ascender − descender + leading)`（等宽 13 pt ≈ 16）。
    static func lineHeight(font: NSFont) -> CGFloat {
        ceil(font.ascender - font.descender + font.leading)
    }

    /// 单个 ASCII 字宽。
    static func unitWidth(font: NSFont) -> CGFloat {
        TableLayout.unitWidth(font: font)
    }

    static func minColumnWidth(unit: CGFloat) -> CGFloat { 6 * unit }
    static func maxColumnWidth(unit: CGFloat) -> CGFloat { 24 * unit }

    // MARK: - 列宽

    /// 列宽分配（纯数字，返回各列 pt 宽）。
    ///
    /// - 每列先拿到 `minColumnWidth`；
    /// - 余量按「自然宽 − 最小宽」的比例分（自然宽窄于最小宽的列权重记 0，不白占）；
    /// - 单列封顶 `maxColumnWidth`，被顶回来的余量再按当前宽度比例分给还没到上限的列；
    /// - 所有列都到上限还有余量 → 表格比可用宽窄，余量丢弃（不撑宽，交给 `size.width` 说话）；
    /// - 列数 × 最小宽 > 可用宽 → 一律取最小宽，整表超宽由 P3 的「撑开 + 横滚」兜底。
    static func columnWidths(natural: [Int], available: CGFloat, unit: CGFloat) -> [CGFloat] {
        let count = natural.count
        guard count > 0 else { return [] }
        let minWidth = minColumnWidth(unit: unit)
        let maxWidth = maxColumnWidth(unit: unit)
        let room = max(available, 0)
        guard unit > 0 else { return Array(repeating: minWidth, count: count) }

        if CGFloat(count) * minWidth > room { return Array(repeating: minWidth, count: count) }

        var widths = Array(repeating: minWidth, count: count)
        var remaining = room - CGFloat(count) * minWidth
        var weights = natural.map { max(0, CGFloat($0) * unit - minWidth) }
        var rounds = 0
        // 每轮至少填满一列或分完余量，`count + 4` 轮足够收敛；留上界只为防浮点空转。
        while remaining > 0.01, rounds < count + 4 {
            rounds += 1
            let active = widths.indices.filter { widths[$0] < maxWidth - 0.01 }
            if active.isEmpty { break }
            let weightSum = active.reduce(CGFloat(0)) { $0 + weights[$1] }
            // 权重全为 0（自然宽都很窄）：余量平分。
            let useEqual = weightSum <= 0.0001
            var distributed: CGFloat = 0
            for index in active {
                let share = useEqual
                    ? remaining / CGFloat(active.count)
                    : remaining * weights[index] / weightSum
                let headroom = maxWidth - widths[index]
                let add = min(max(share, 0), headroom)
                widths[index] += add
                distributed += add
            }
            remaining -= distributed
            if distributed <= 0.0001 { break }
            // 权重已经用完还有余量：下一轮按当前宽度比例继续分。
            weights = widths
        }
        return widths
    }

    // MARK: - 兜底：多列撑开 + 横滚（issue #79 P3）

    /// 一张表按最小列宽排开需要多宽：`列数 × minColumnWidth`。
    static func minimumTableWidth(
        for block: TableBlock,
        unit: CGFloat = unitWidth(font: Theme.tableFont)
    ) -> CGFloat {
        CGFloat(max(block.columnCount, 0)) * minColumnWidth(unit: unit)
    }

    /// 正文列该有的文字宽（issue #79 P3 的兜底判据，纯函数）。
    ///
    /// **4–6 列靠换行塞进 34 em**：最小列宽压得下去，一律返回 `availableWidth`，不撑开。
    /// **列太多时**（`列数 × minColumnWidth > availableWidth`，13 pt 等宽下约 12 列起）
    /// 最小列宽也压不下去，折行塞不进正文列，这时才退回 issue #78 的兜底：
    /// 正文列撑开到 `min(需要的最小宽, cap)`，再靠横向滚动读完。
    ///
    /// - `availableWidth`：现在这一列的**文字宽**（不是容器宽，也不含两侧 padding）。
    /// - `cap`：撑开的硬上限，调用方传 `34 em × 2.5`。撞上上限的部分仍旧看不全。
    static func fittingWidth(
        for blocks: [TableBlock],
        availableWidth: CGFloat,
        cap: CGFloat,
        unit: CGFloat = unitWidth(font: Theme.tableFont)
    ) -> CGFloat {
        guard !blocks.isEmpty, availableWidth > 0 else { return availableWidth }
        let needed = blocks.reduce(CGFloat(0)) { max($0, minimumTableWidth(for: $1, unit: unit)) }
        guard needed > availableWidth else { return availableWidth }
        return max(availableWidth, min(needed, cap))
    }

    // MARK: - 折行

    /// 单元格折行：返回相对 `text` 的每行区间。
    ///
    /// 断点交给 CoreText（`CTTypesetterCreateWithAttributedString` +
    /// `CTTypesetterSuggestLineBreak`）：CJK 逐字断、英文按空格断、
    /// 超长无空格 token 硬断。宽度用 `CTLineGetTypographicBounds` 量。
    ///
    /// 注意 `CTTypesetterSuggestLineBreak` 允许尾随空格越界（`"hello "` 在 40 pt 里也占 48 pt），
    /// 所以「每行实测宽 ≤ 可用宽」不是它保证的；判据要放宽一个 ASCII 字宽。
    static func cellLines(_ text: String, width: CGFloat, font: NSFont) -> [NSRange] {
        let attributed = NSAttributedString(string: text, attributes: [.font: font])
        let length = attributed.length
        // 空单元格也要占一行（空行），否则几何里那一格没有高度。
        guard length > 0 else { return [NSRange(location: 0, length: 0)] }
        let typesetter = CTTypesetterCreateWithAttributedString(attributed)
        let limit = Double(max(width, 1))
        var out: [NSRange] = []
        var start = 0
        while start < length {
            var count = CTTypesetterSuggestLineBreak(typesetter, start, limit)
            // 放不下一个字时 CoreText 可能给 0；逐字前进，绝不空转死循环。
            if count <= 0 { count = 1 }
            out.append(NSRange(location: start, length: count))
            start += count
        }
        return out
    }

    /// 一段文本的排版宽度（`CTLineGetTypographicBounds`，带缓存）。
    ///
    /// 折行、插入点 x、选区 x 三处必须用同一个量法，否则命中与反查差半个字。
    static func measure(_ text: String, font: NSFont) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        let key = "\(font.fontName)|\(font.pointSize)|\(text)"
        if let hit = measureCache[key] { return hit }
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: text, attributes: [.font: font])
        )
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        if measureCache.count > 4096 { measureCache.removeAll(keepingCapacity: true) }
        measureCache[key] = width
        return width
    }

    private nonisolated(unsafe) static var measureCache: [String: CGFloat] = [:]

    // MARK: - 布局

    /// 整表布局。分隔行（`isDelimiter`）不参与自绘，直接跳过。
    ///
    /// `availableWidth` 是正文列能给的宽度（P2 传 `textContainer` 的宽）。
    /// 表格比它宽时按 `columnWidths` 的兜底取最小列宽，`size.width` 如实报告超宽。
    ///
    /// - Parameter escapeMarkers: 渲染态要隐藏的反斜杠转义区间（整篇正文的绝对偏移）。
    ///   隐藏的 `\` 不参与显示文本、量宽与折行；`CellLine.sourceRange` / `sourceStart`
    ///   仍按源码 UTF-16 偏移映射，插入点、选区与点选命中都能回落到源码。
    static func layout(
        block: TableBlock,
        in text: String,
        availableWidth: CGFloat,
        font: NSFont = Theme.tableFont,
        escapeMarkers: [NSRange] = []
    ) -> WrappedTable {
        let ns = text as NSString
        let unit = unitWidth(font: font)
        let rowLineHeight = lineHeight(font: font)
        let drawnRows = block.rows.filter { !$0.isDelimiter }
        guard !drawnRows.isEmpty, block.columnCount > 0 else {
            return WrappedTable(columns: [], rows: [], size: .zero,
                                lineHeight: rowLineHeight, font: font)
        }

        let hidden: Set<Int> = escapeMarkers.isEmpty ? [] : Set(escapeMarkers.map(\.location))
        // 每格的去空白文本、显示文本与它在正文里的起点（还没折行）。
        let cellsOfRows: [[WrappedCell]] = drawnRows.map { row in
            row.cells.map { displayCell(ns, $0, hidden: hidden) }
        }

        // 每列自然宽（显示宽度单位）：该列各格显示文本的最大 `displayWidth`。
        var natural = [Int](repeating: 0, count: block.columnCount)
        for cells in cellsOfRows {
            for (column, cell) in cells.enumerated() where column < natural.count {
                natural[column] = max(natural[column], TableLayout.displayWidth(cell.text))
            }
        }

        let widths = columnWidths(natural: natural, available: availableWidth, unit: unit)
        var columns: [WrappedColumn] = []
        columns.reserveCapacity(widths.count)
        var x: CGFloat = 0
        for width in widths {
            columns.append(WrappedColumn(x: x, width: width))
            x += width
        }

        var rows: [WrappedRow] = []
        rows.reserveCapacity(drawnRows.count)
        var top: CGFloat = 0
        for (index, blockRow) in drawnRows.enumerated() {
            // 表头与第一条数据行之间留 6 pt（加在数据行的 top 上，不改行高）。
            if index == 1 { top += headerGap }
            var cells: [WrappedCell] = []
            cells.reserveCapacity(cellsOfRows[index].count)
            var maxLines = 1
            for (column, source) in cellsOfRows[index].enumerated() {
                let columnWidth = column < widths.count ? widths[column] : minColumnWidth(unit: unit)
                let interior = max(columnWidth - 2 * cellPaddingX, 1)
                let ranges = cellLines(source.text, width: interior, font: font)
                let nsText = source.text as NSString
                let displayLength = nsText.length
                let lines: [CellLine] = ranges.map { range in
                    let slice = nsText.substring(with: range)
                    let displayEnd = range.location + range.length
                    let sourceStart = range.location == 0
                        ? 0
                        : source.sourceOffset(forDisplayBoundary: range.location)
                    let sourceEnd = displayEnd >= displayLength
                        ? source.sourceLength
                        : source.sourceOffset(forDisplayBoundary: displayEnd)
                    return CellLine(
                        range: range,
                        sourceRange: NSRange(
                            location: source.sourceStart + sourceStart,
                            length: max(0, sourceEnd - sourceStart)
                        ),
                        width: measure(slice, font: font)
                    )
                }
                maxLines = max(maxLines, lines.count)
                var cell = source
                cell.lines = lines
                cells.append(cell)
            }
            let height = CGFloat(maxLines) * rowLineHeight + 2 * cellPaddingY
            rows.append(WrappedRow(top: top, height: height,
                                   isHeader: blockRow.isHeader, cells: cells,
                                   sourceRange: blockRow.contentRange))
            top += height
        }

        return WrappedTable(columns: columns, rows: rows,
                            size: NSSize(width: x, height: top),
                            lineHeight: rowLineHeight, font: font)
    }

    /// 单元格区间 → 尚未折行的 `WrappedCell`（显示文本跳过 `hidden` 里的反斜杠）。
    private static func displayCell(
        _ ns: NSString,
        _ range: NSRange,
        hidden: Set<Int>
    ) -> WrappedCell {
        let trimmed = trimCell(ns, range)
        let raw = trimmed.text as NSString
        let length = raw.length
        guard !hidden.isEmpty, length > 0 else {
            return WrappedCell(
                text: trimmed.text, sourceLength: length, visibleSourceIndices: nil,
                sourceStart: trimmed.start, lines: []
            )
        }
        var hasHidden = false
        for index in 0..<length where hidden.contains(trimmed.start + index) {
            hasHidden = true
            break
        }
        guard hasHidden else {
            return WrappedCell(
                text: trimmed.text, sourceLength: length, visibleSourceIndices: nil,
                sourceStart: trimmed.start, lines: []
            )
        }
        var visible: [Int] = []
        var units: [UInt16] = []
        visible.reserveCapacity(length)
        units.reserveCapacity(length)
        for index in 0..<length where !hidden.contains(trimmed.start + index) {
            visible.append(index)
            units.append(raw.character(at: index))
        }
        return WrappedCell(
            text: String(utf16CodeUnits: units, count: units.count),
            sourceLength: length,
            visibleSourceIndices: visible,
            sourceStart: trimmed.start,
            lines: []
        )
    }

    // MARK: - 去空白

    /// 单元格区间 → 去首尾空白的文本 + 它在整篇正文里的绝对起点。
    ///
    /// 单元格区间本身含源码里 pipe 两侧的空格（`| 项目 |` → `" 项目 "`），
    /// 自绘时不要那些空格，但 `sourceStart` 必须跳过它们，否则选区会错位一个字。
    static func trimCell(_ ns: NSString, _ range: NSRange) -> (text: String, start: Int) {
        guard range.location >= 0, range.length >= 0,
              range.location + range.length <= ns.length else {
            return ("", max(range.location, 0))
        }
        let raw = ns.substring(with: range) as NSString
        let blank = CharacterSet.whitespacesAndNewlines
        var start = 0
        var end = raw.length
        while start < end {
            guard let scalar = Unicode.Scalar(raw.character(at: start)), blank.contains(scalar) else {
                break
            }
            start += 1
        }
        while end > start {
            guard let scalar = Unicode.Scalar(raw.character(at: end - 1)), blank.contains(scalar) else {
                break
            }
            end -= 1
        }
        return (raw.substring(with: NSRange(location: start, length: end - start)),
                range.location + start)
    }
}
