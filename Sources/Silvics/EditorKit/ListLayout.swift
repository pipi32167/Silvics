import AppKit

/// 行首列表的识别结果（S28–S38）。
///
/// 只描述「这一行的前缀长什么样」。层级按缩进算（issue #50），有序列表保留原文序号（S38）。
struct ListMarker: Equatable {
    enum Kind: Equatable {
        case unordered
        case ordered(Int)
        case todo(checked: Bool)

        var isTodo: Bool {
            if case .todo = self { return true }
            return false
        }
    }

    var kind: Kind
    /// 行首缩进量（视觉宽度：空格记 1，制表符记 4）。只记录，不参与缩进布局。
    var indent: Int
    /// 行首缩进的字符数。区间计算只能用它：一个 tab 是 1 个字符、4 个宽度（issue #41）。
    var indentChars: Int
    /// 整段前缀区间：缩进 + 项目符号 / 序号 / 勾选框 + 后随空格。
    /// 隐藏（非光标段落）时整段压到宽度 ≈ 0，正文因此从 `ListLayout.offset(level:)` 处开始。
    var markerRange: NSRange
    /// 嵌套层级，从 1 起。2 空格或 1 个 tab 算一级，最多 `ListLayout.maxLevel` 级（issue #50）。
    var level: Int = 1

    /// 去掉缩进后的前缀区间。语法标记（`-`、`1.`、`- [ ] `）用这个。
    var visibleRange: NSRange {
        let drop = min(indentChars, markerRange.length)
        return NSRange(location: markerRange.location + drop, length: markerRange.length - drop)
    }

    var orderedNumber: Int? {
        if case .ordered(let number) = kind { return number }
        return nil
    }

    var isTodo: Bool { kind.isTodo }
}

/// 列表与引用的固定布局量。
///
/// 项目符号与复选框都是自绘的：`NSTextList` 在 TextKit 2 下只加缩进、不画标记
/// （实测见 `docs/日记编辑器边界用例.md` S28–S41 的说明与验收报告）。
enum ListLayout {

    /// 一层列表的额外缩进。
    ///
    /// 0 表示与标题、正文同一条左缘（issue #50）。第 1 版是 22，导致列表 / 待办 / 引用的正文
    /// 比标题和段落右移一截，用户看到的就是「前置空白」。
    static let indent: CGFloat = 0

    /// 每深一级增加的缩进。第 2 级 18、第 3 级 36，到第 5 级 72。
    static let levelStep: CGFloat = 18

    /// 支持的最大层级。更深的缩进按第 5 级排（不做无限缩进）。
    ///
    /// 5 级 = 8 个前导空格（issue #66 追加需求）。列表行的层级只由行首缩进决定，
    /// 不受 CommonMark「4 个空格是缩进代码块」的限制：`swift-markdown` 确实会把无列表祖先的
    /// 这种行报进 `codeBlocks`，但 `MarkdownStyler.analyze` 会把列表行从那里挖掉，
    /// 以逐行扫描为唯一真相（`excludingListLines`）。
    static let maxLevel = 5

    /// 紧凑排版（AI 气泡）留出的左边距：装饰物挂在正文左缘左侧，边距给 0 会被裁掉。
    /// 正常排版靠 `textContainerInset`（28）留白，不读这个值。
    static let gutter: CGFloat = 22

    /// 待办复选框边长。比正文略小一号，简体与宋体下都看得清（issue #50 要求再大一点）。
    static let checkboxSize: CGFloat = 17

    /// 无序列表符号（实心圆）直径。
    static let bulletDiameter: CGFloat = 5

    // MARK: - 标记列

    /// 标记右缘到正文左缘的间距。「新建待办」与行内文字的间距也用它：同一份距离只写一处。
    static let markerGap: CGFloat = 6

    /// 标记列的右缘（相对该行正文左缘的偏移，负数表示在左）。
    ///
    /// 三种列表共用这条竖线：项目符号的右缘、有序序号的右缘、待办复选框的右缘都落在它上面，
    /// 所以同一层级下三种列表的标记看起来在一列（issue #58 E2）。
    /// 为什么按右缘对齐：有序序号可能是多位（`10.`），按左缘对齐会让「序号越宽、正文越远」；
    /// 按右缘对齐后位数变化只让序号往左长，正文左缘不动。
    static var markerRight: CGFloat { -markerGap }

    /// 待办复选框左缘相对正文左缘的偏移。
    private static var checkboxLeft: CGFloat { markerRight - checkboxSize }

    /// 项目符号的圆。`bodyLeft` 是该行正文左缘，`lineMidY` 是该视觉行的中线。
    static func bulletFrame(bodyLeft: CGFloat, lineMidY: CGFloat) -> NSRect {
        NSRect(
            x: bodyLeft + markerRight - bulletDiameter,
            y: lineMidY - bulletDiameter / 2,
            width: bulletDiameter,
            height: bulletDiameter
        )
    }

    /// 有序序号的字号（比正文略小一号）。
    static func orderedNumberFont() -> NSFont {
        Theme.font(ofSize: Theme.bodySize * 0.92, weight: .regular)
    }

    /// 有序序号的文案与占位宽。**用原文序号，不重排**（S38）。
    static func orderedNumberLabel(_ number: Int) -> (text: NSString, size: NSSize) {
        let label = "\(number)." as NSString
        return (label, label.size(withAttributes: [.font: orderedNumberFont()]))
    }

    /// 有序序号的文字矩形：按**右缘**对齐标记列，位数变化只让序号往左长。
    static func orderedNumberFrame(
        textWidth: CGFloat, textHeight: CGFloat, bodyLeft: CGFloat, lineMidY: CGFloat
    ) -> NSRect {
        NSRect(
            x: bodyLeft + markerRight - textWidth,
            y: lineMidY - textHeight / 2,
            width: textWidth,
            height: textHeight
        )
    }

    /// 复选框里**看得见的方框**边长。
    ///
    /// 复选框是 SF Symbol `square`，符号自带留白：17 pt 的按钮框里画出来只有 12 pt。
    /// 实测：按钮离屏渲染后量墨迹，`checkboxSize = 17` 得 12×12，四周各留 2.5 pt
    /// （勾选态 `checkmark.square.fill` 同样是 12×12）。
    static let checkboxInkSize: CGFloat = 12

    /// 方框墨迹到按钮框边缘的留白。
    static let checkboxInkInset: CGFloat = (checkboxSize - checkboxInkSize) / 2

    /// 待办复选框：**看得见的方框**右缘与项目符号、序号共线。
    ///
    /// 按钮框比墨迹大一圈留白，框按 `checkboxLeft` 对齐时方框看起来比圆点、序号偏左 2.5 pt
    /// （issue #58 E2 的首版就是按 frame 对齐，实测截图里仍看得出偏）。这里把留白补掉，
    /// 让墨迹右缘落在标记列上。
    static func checkboxFrame(bodyLeft: CGFloat, lineMinY: CGFloat, lineHeight: CGFloat) -> NSRect {
        NSRect(
            x: bodyLeft + checkboxLeft + checkboxInkInset,
            y: lineMinY + (lineHeight - checkboxSize) / 2,
            width: checkboxSize,
            height: checkboxSize
        )
    }

    /// 某一级的额外缩进量。
    static func offset(level: Int) -> CGFloat {
        let clamped = min(max(level, 1), maxLevel)
        return indent + CGFloat(clamped - 1) * levelStep
    }

    /// 由行首缩进原文算层级：2 个空格或 1 个 tab 算一级。
    ///
    /// 层级只影响左缘位置与符号形状，不改正文、不改语义（S35 的延续）。
    static func level(forIndent chars: Substring) -> Int {
        var units = 0
        for ch in chars {
            units += ch == "\t" ? 2 : 1
        }
        return min(max(1 + units / 2, 1), maxLevel)
    }

    /// 回车续行时要写的下一段前缀（不含行首缩进）。
    ///
    /// - 无序：原文照搬。
    /// - 有序：序号 +1，`.` / `)` 与后随空格照搬。
    /// - 待办：无论当前是否勾选，新条目一律未勾选。
    static func nextMarkerText(for marker: ListMarker, original: String) -> String {
        switch marker.kind {
        case .unordered:
            return original
        case .ordered(let number):
            let digits = String(number)
            if let range = original.range(of: digits) {
                return original.replacingCharacters(in: range, with: String(number + 1))
            }
            return original
        case .todo:
            // `- [x] ` → `- [ ] `：只换方括号里那一个字符。
            guard let open = original.firstIndex(of: "["),
                  let close = original.firstIndex(of: "]"),
                  original.distance(from: open, to: close) == 2 else { return original }
            var out = original
            let boxIndex = original.index(after: open)
            out.replaceSubrange(boxIndex...boxIndex, with: " ")
            return out
        }
    }

    /// 要画项目符号 / 序号的列表行（待办另画复选框）。
    ///
    /// 与光标无关：标记永远不露源码（对齐 Typora）。
    /// 早先光标进这一行会改成一个字面 `- `，行内文字立刻右移 10 pt，续行不动，段内错位。
    static func markersToRender(_ markers: [ListMarker], caretParagraph: NSRange?) -> [ListMarker] {
        _ = caretParagraph
        return markers.filter { !$0.isTodo }
    }

    /// 真正要画项目符号 / 序号的行。
    ///
    /// 任务引用行（`- [ ] [[X]]` / `- [[X]]` / `[[X]]`）的行首由状态图形表达（issue #97）：
    /// 那个图形占的就是复选框那一格，与项目符号同一列。所以 `- [[X]]` 不只是列表行，
    /// 它还有任务图形，再画一个项目符号就是两个标记叠在一起。
    ///
    /// - Parameter taskRowLocations: 任务引用行的行首偏移（与 `ListMarker.markerRange.location`
    ///   同一口径：行的起点，含行首缩进）。
    static func markersToDraw(_ markers: [ListMarker], taskRowLocations: Set<Int>) -> [ListMarker] {
        markersToRender(markers, caretParagraph: nil).filter { marker in
            !(marker.kind == .unordered && taskRowLocations.contains(marker.markerRange.location))
        }
    }

    /// 要画待办复选框的列表行。
    ///
    /// 与光标无关：光标进待办行时复选框仍要在（否则那一下既丢了可点区域，又把正文推右 28 pt）。
    static func checkboxTodos(_ markers: [ListMarker], caretParagraph: NSRange?) -> [ListMarker] {
        _ = caretParagraph
        return markers.filter(\.isTodo)
    }

    /// 光标段落内的标记不隐藏、不画符号、不画复选框：那一段露源码。
    static func isInCaretParagraph(_ marker: ListMarker, _ caretParagraph: NSRange?) -> Bool {
        guard let caret = caretParagraph, caret.length > 0 else { return false }
        let start = marker.markerRange.location
        let end = start + marker.markerRange.length
        let caretEnd = caret.location + caret.length
        return start < caretEnd && caret.location < end
    }
}

/// 引用（`> `）块的竖向装饰线布局量。
enum QuoteLayout {
    /// 左侧竖线宽度。
    static let barWidth: CGFloat = 2

    /// 竖线到正文左缘的距离（往左）。挂在正文左缘左侧，正文因此与标题同左缘。
    static let barInset: CGFloat = 9
}
