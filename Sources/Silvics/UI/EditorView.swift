import AppKit
import SwiftUI

/// 补全里选「新建」之后，面板确认 / 取消时对正文要做的两件事（issue #90）。
///
/// 拆成两个动作是因为面板可能改了标题（`insert` 用最终标题），
/// 也可能被取消（`close` 把 `[[查询` 补成 `[[查询]]`，留一条悬空引用）。
struct NewNoteLinkActions {
    var insert: (String) -> Void
    var close: () -> Void
}

// MARK: - 文本视图

/// 待办行左侧的行首图形。只负责外观与点击，位置由 `EditorTextView` 排。
///
/// 不用 `NSTextAttachment`：附件会改写正文（实测 197 → 177 字），
/// 而这里只让浮层动，正文一个字符不动（S39 / S40）。
///
/// 也不用 `setButtonType(.switch)` + `isBordered = false`：本机实测它只画出
/// 一块淡灰圆角矩形，没有边框，勾选态也只是一根对钩，难认。
/// 改用 SF Symbols：未完成 `square`，已完成 `checkmark.square.fill`。
///
/// issue #97：正文里的任务引用行（`- [ ] [[X]]` / `- [[X]]` / `[[X]]`）只画**一个**图形，
/// 占原来复选框那一格（`ListLayout.checkboxSize`）。`todo` 是空框、`done` 是勾选，其余四个
/// 状态画 `TaskStatus.emoji`。不画两个（框 + emoji）：最窄窗口下正文左缘到列左缘只有 33 pt
/// （`textContainerInset` 28 + `lineFragmentPadding` 5），一个 17 pt 框再加一个图形就压到正文了。
final class TodoCheckbox: NSButton {

    /// 该行行首的字符偏移。点击时按它定位待办。
    var lineLocation: Int = 0

    /// 勾选状态。只换图与色，不改正文。
    var isChecked: Bool = false {
        didSet {
            guard oldValue != isChecked else { return }
            applyAppearance()
        }
    }

    /// 任务行的状态（issue #97）。`nil` 表示行内待办：只看 `isChecked`。
    ///
    /// 有值时仍然只有 `todo` / `done` 用方框与勾选，其余四个状态画 emoji。
    var status: TaskStatus? {
        didSet {
            guard oldValue != status else { return }
            applyAppearance()
        }
    }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: ListLayout.checkboxSize, height: ListLayout.checkboxSize))
        setButtonType(.momentaryChange)
        title = ""
        isBordered = false
        imagePosition = .imageOnly
        imageScaling = .scaleProportionallyDown
        focusRingType = .none
        setAccessibilityLabel("勾选待办")
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    private func applyAppearance() {
        // 方框 = `square` / `checkmark.square.fill`；emoji 态把图换成文字，其他都一样。
        let symbol: String?
        let emojiText: String?
        let checked: Bool
        let value: String
        switch status {
        case .none:
            checked = isChecked
            symbol = checked ? "checkmark.square.fill" : "square"
            emojiText = nil
            value = checked ? "已完成" : "未完成"
        case .todo?:
            checked = false
            symbol = "square"
            emojiText = nil
            value = "未完成"
        case .done?:
            checked = true
            symbol = "checkmark.square.fill"
            emojiText = nil
            value = "已完成"
        case let some?:
            checked = false
            symbol = nil
            emojiText = some.emoji
            value = some.label
        }

        if let emojiText {
            image = nil
            alignment = .center
            attributedTitle = NSAttributedString(string: emojiText, attributes: [
                .font: NSFont.systemFont(ofSize: Self.emojiFontSize),
            ])
        } else {
            attributedTitle = NSAttributedString(string: "")
            image = NSImage(systemSymbolName: symbol ?? "square", accessibilityDescription: nil)
        }
        contentTintColor = checked ? Theme.linkText : Theme.secondaryText
        state = checked ? .on : .off
        setAccessibilityValue(value)
    }

    /// 状态 emoji 的字号。
    ///
    /// 取 10.5 pt，是因为量出来的**视觉高度**要跟方框对齐：12.5 pt 的 emoji 实占 18 pt 高、
    /// 33 px 宽（@2x），比 14 pt 的 `square` 大一圈，四行混排时那几行明显更重；10.5 pt 落在
    /// 15 pt 高，比方框略重一点也不再抢眼。槽还是 17 pt，垂直居中，emoji 与方框的中心差 < 1 pt。
    private static let emojiFontSize: CGFloat = 10.5

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }
}

/// 悬空任务行行尾的「新建待办」入口（§6.3、T28）。
///
/// 与 `TodoCheckbox` 一样是浮层：正文一个字符不改，只在渲染态挂一个可点的文字按钮。
/// 位置由 `EditorTextView` 按 `[[ ]]` 的文字末段算；字阶取 `Tokens.TypeScale.label`，
/// 颜色取现有的 `Theme.secondaryText`，不新增语义色。字阶与颜色都与正文小字接近，
/// 所以再给一条下划线当「能点」的线索。
final class NewTaskButton: NSButton {

    /// 按钮文案。宽度也按它量（`measuredSize`），两处只能有一份。
    static let title = "新建待办"

    /// 该行行首的字符偏移。点击时按它定位这一行。
    var lineLocation: Int = 0

    /// 这一行 `[[ ]]` 里的标题。建待办把它当标题。
    var targetTitle: String = ""

    /// 按钮尺寸。`NSButton.sizeToFit` 要实例，排位置时要先知道尺寸再决定建不建控件。
    /// 只跟字阶走，与行内容无关，量一次就够。
    static let measuredSize = NSSize(
        width: ceil(attributedTitle(size: Tokens.TypeScale.label.size).size().width) + 2,
        height: ceil(attributedTitle(size: Tokens.TypeScale.label.size).size().height) + 2
    )

    private static func attributedTitle(size: CGFloat) -> NSAttributedString {
        // 下划线是「这里能点」的线索：字阶与颜色跟正文小字一样，不加下划线看不出是控件。
        NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .medium),
            .foregroundColor: Theme.secondaryText,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
        ])
    }

    init() {
        super.init(frame: NSRect(origin: .zero, size: Self.measuredSize))
        setButtonType(.momentaryChange)
        isBordered = false
        imagePosition = .noImage
        focusRingType = .none
        alignment = .left
        attributedTitle = Self.attributedTitle(size: Tokens.TypeScale.label.size)
        toolTip = "用这一行的标题新建待办"
        setAccessibilityLabel(Self.title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }
}

/// 批注悬停提示的 owner：动态返回当前位置命中的批注摘要。
final class AnnotationToolTipOwner: NSObject, NSViewToolTipOwner {
    weak var textView: EditorTextView?

    func view(
        _ view: NSView,
        stringForToolTip tag: NSView.ToolTipTag,
        point: NSPoint,
        userData data: UnsafeMutableRawPointer?
    ) -> String {
        textView?.annotationTooltip(at: point) ?? ""
    }
}

/// 编辑用的 NSTextView，处理 Markdown 链接、编辑快捷键与渲染装饰。
final class EditorTextView: NSTextView {

    /// 点击的引用目标标题。由 Coordinator 提供解析。
    var onOpenWikiLink: ((String) -> Void)?
    /// 已解析的引用区间与目标。用于点击命中判定。
    var wikiHitRects: [(NSRange, String)] = [] {
        didSet {
            if !Self.sameWikiRects(oldValue, wikiHitRects) {
                window?.invalidateCursorRects(for: self)
            }
        }
    }
    var externalLinks: [ExternalMarkdownLink] = [] {
        didSet {
            if oldValue != externalLinks { window?.invalidateCursorRects(for: self) }
        }
    }
    var onOpenExternalLink: (URL) -> Void = { NSWorkspace.shared.open($0) }

    /// 当前笔记的未链接提及区间。`⌘⇧K` 按光标命中判定。
    var mentionRanges: [NSRange] = []
    /// 当前笔记的批注锚点（issue #120）。组字期间 `refreshDecorationsDuringComposition`
    /// 按它重算高亮（返回空 = 隐藏，组字结束后补排恢复）。
    var annotationAnchors: [AnnotationAnchor] = []
    /// 当前要画的批注高亮区间（UTF-16）。失锚的批注不在里面；组字期间为空。
    var annotationRanges: [NSRange] = [] {
        didSet {
            if oldValue != annotationRanges { needsDisplay = true }
        }
    }
    /// 当前原文已定位的批注（含 ID、正文、纯高亮/批注区分）。组字期间为空。
    var annotationMarks: [EditorAnnotationMark] = [] {
        didSet {
            if oldValue != annotationMarks {
                needsDisplay = true
                refreshAnnotationToolTips()
            }
        }
    }
    /// 原文里待重新定位的批注（右键「重新关联批注」入口用）。
    var annotationPendingItems: [AnnotationEditorItem] = []
    /// 当前正文对应的笔记 id（批注交互绑定的来源）。未接批注的面为 nil。
    var annotationSourceId: String?
    /// 这一面是否启用选区批注交互（AI 气泡与 HTML 不启用）。
    var annotationInteractionEnabled = false
    /// 仅高亮（独立操作，不产草稿）。
    var onHighlightSelection: (() -> Void)?
    /// 点击批注标记或只读高亮：查看命中的全部批注。
    var onOpenAnnotationMarks: (([EditorAnnotationMark]) -> Void)?
    /// 右键「编辑批注…」。
    var onEditAnnotation: ((EditorAnnotationMark) -> Void)?
    /// 独立打开批注。
    var onOpenAnnotation: ((String) -> Void)?
    /// 把选中的新文本重新关联到某条待重新定位的批注。
    var onRelinkAnnotation: ((String) -> Void)?
    /// 右键菜单「查看批注」时命中的批注。
    fileprivate var contextAnnotationMarks: [EditorAnnotationMark] = []
    /// 上一次鼠标按下的视图坐标（用来区分单击与拖选）。
    var lastMouseDownPoint: NSPoint?
    /// 编辑器按下前的通知（收起浮层 / 暂存草稿）。
    var onEditorMouseDown: (() -> Void)?
    /// 松开鼠标、选区稳定后通知（显示选区工具栏）。
    var onSelectionFinished: (() -> Void)?
    private var pendingAnnotationClick: (marks: [EditorAnnotationMark], point: NSPoint, swallowed: Bool)?
    private let annotationToolTipOwner = AnnotationToolTipOwner()

    /// 批注标记的可点矩形（左缘加宽容差）：可编辑区只有点到它才查看，不抢正文光标。
    func annotationMarkerRects(for mark: EditorAnnotationMark) -> [NSRect] {
        annotationSegmentRects(for: mark.range).map { box in
            let fill = NSRect(
                x: box.minX - 1,
                y: box.minY + 1,
                width: box.width + 2,
                height: max(1, box.height - 2)
            )
            // 左缘竖线 2 pt：向左 3 pt、向右约 1 pt 的容差，尽量不挡住正文第一字的点击。
            return NSRect(x: fill.minX - 3, y: fill.minY - 1, width: 7, height: fill.height + 2)
        }
    }

    /// 视图坐标命中的全部批注标记（同一位置有多条重叠批注时全部返回）。
    func annotationMarks(atMarker point: NSPoint) -> [EditorAnnotationMark] {
        guard annotationInteractionEnabled, !annotationMarks.isEmpty else { return [] }
        return annotationMarks.filter { mark in
            annotationMarkerRects(for: mark).contains { $0.contains(point) }
        }
    }

    /// 视图坐标命中的全部批注正文区间（只读区单击查看用）。
    func annotationMarks(atContent point: NSPoint) -> [EditorAnnotationMark] {
        guard annotationInteractionEnabled, !annotationMarks.isEmpty else { return [] }
        return annotationMarks.filter { mark in
            annotationSegmentRects(for: mark.range).contains { box in
                let fill = NSRect(
                    x: box.minX - 1,
                    y: box.minY + 1,
                    width: box.width + 2,
                    height: max(1, box.height - 2)
                )
                return fill.contains(point)
            }
        }
    }

    /// 悬停提示文案：区分纯高亮 / 批注，重叠时全部列出。
    func annotationTooltip(at point: NSPoint) -> String? {
        guard annotationInteractionEnabled else { return nil }
        var marks = annotationMarks(atContent: point)
        if marks.isEmpty { marks = annotationMarks(atMarker: point) }
        guard !marks.isEmpty else { return nil }
        if marks.count == 1 {
            let mark = marks[0]
            let summary: String
            if mark.isPureHighlight {
                summary = "「\(Self.flatSnippet(mark.anchor.quote))」"
            } else {
                let title = mark.title.isEmpty ? "批注" : mark.title
                let snippet = mark.snippet.isEmpty ? "" : "：\(mark.snippet)"
                summary = "\(title)\(snippet)"
            }
            return "\(mark.kindLabel) \(summary) · 点击查看"
        }
        let lines = marks.map { mark -> String in
            if mark.isPureHighlight {
                return "纯高亮：「\(Self.flatSnippet(mark.anchor.quote))」"
            }
            return "批注：\(mark.title.isEmpty ? Self.flatSnippet(mark.body) : mark.title)"
        }
        return "\(marks.count) 条重叠批注\n" + lines.joined(separator: "\n") + "\n点击查看全部"
    }

    private static func flatSnippet(_ text: String) -> String {
        let flat = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return flat.count > 42 ? String(flat.prefix(42)) + "…" : flat
    }

    /// 一段源码区间在视图坐标里的视觉行矩形（含居中/滚动原点）。
    private func annotationSegmentRects(for range: NSRange) -> [NSRect] {
        guard range.length > 0, let manager = textLayoutManager, let storage = textStorage,
              range.location >= 0, NSMaxRange(range) <= storage.length else { return [] }
        let document = manager.documentRange
        guard let start = manager.location(document.location, offsetBy: range.location),
              let end = manager.location(start, offsetBy: range.length),
              let textRange = NSTextRange(location: start, end: end) else { return [] }
        manager.ensureLayout(for: textRange)
        let origin = textContainerOrigin
        var out: [NSRect] = []
        manager.enumerateTextSegments(in: textRange, type: .standard, options: []) { _, frame, _, _ in
            let box = frame.offsetBy(dx: origin.x, dy: origin.y)
            guard box.width > 0, box.height > 0 else { return true }
            out.append(box)
            return true
        }
        return out
    }

    /// 选区在视图坐标里的外包矩形（浮层就近定位用）。
    func annotationSelectionRect(for range: NSRange) -> NSRect? {
        guard range.length > 0 else { return nil }
        let table = tableSelectionRects(for: range)
        var rects = table
        for piece in rangesOutsideWrappedTables(range) {
            for box in annotationSegmentRects(for: piece) {
                rects.append(box)
            }
        }
        guard var union = rects.first else { return nil }
        for rect in rects.dropFirst() { union = union.union(rect) }
        return union
    }

    private func refreshAnnotationToolTips() {
        removeAllToolTips()
        guard annotationInteractionEnabled, !annotationMarks.isEmpty else { return }
        annotationToolTipOwner.textView = self
        addToolTip(bounds, owner: annotationToolTipOwner, userData: nil)
    }

    /// 选区有效（非空、非纯空白）才能高亮 / 批注。
    private var hasAnnotatableSelection: Bool {
        guard isSelectable, selectedRange().length > 0 else { return false }
        let ns = string as NSString
        let range = selectedRange()
        guard NSMaxRange(range) <= ns.length else { return false }
        return !ns.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var canHighlightSelection: Bool {
        annotationInteractionEnabled && onHighlightSelection != nil && hasAnnotatableSelection
    }

    @objc func highlightSelection(_ sender: Any?) {
        guard canHighlightSelection else { return }
        onHighlightSelection?()
    }

    @discardableResult
    func performAnnotationRelink(annotationId: String) -> Bool {
        guard annotationInteractionEnabled, onRelinkAnnotation != nil,
              isEditable || isSelectable, hasAnnotatableSelection else { return false }
        onRelinkAnnotation?(annotationId)
        return true
    }

    /// 测试用：当前自绘表格的视图坐标矩形。
    var wrappedTableFramesForTests: [NSRect] {
        activeWrappedTables.compactMap { wrappedTableFrame($0) }
    }
    /// 右键「添加批注…」。只读视图（剪藏阅读版）也要能用。
    var onAddAnnotation: (() -> Void)?
    /// Esc 时先通知补全面板。
    var onEscape: (() -> Bool)?
    /// `⌘⇧K`：把光标所在提及转成引用。返回 true 表示已处理。
    var onConvertMention: (() -> Bool)?
    /// `⌘K`：把选区包成 Markdown 链接。返回 true 表示已处理。
    var onInsertMarkdownLink: (() -> Bool)?

    /// `⌘V` / 菜单「粘贴」：剪贴板是单条地址时先试转 Markdown 链接（issue #102 第 8 条）。
    /// 返回 true 表示已处理；false 交回 `super.paste`（代码、地址档、整段文本都走原生粘贴）。
    var onPasteLink: (() -> Bool)?

    /// Tab / Shift+Tab：行级缩进 / 反缩进（issue #66）。返回 false 表示没处理，交回 AppKit。
    var onIndentLine: ((IndentCommand.Action) -> Bool)?

    /// 撤销/重做交给 `Coordinator` 的自管撤销栈（issue #35）。
    ///
    /// `NSTextView` 自己不实现 `undo:`，不接管就会沿响应链落到窗口那个共享的
    /// `undoManager` 上 —— 那个栈换笔记也不换，会把上一篇的动作执行到这一篇。
    var onUndo: (() -> Bool)?
    var onRedo: (() -> Bool)?
    /// 菜单项可用状态：撤销栈里有没有东西。
    var canUndoAction: (() -> Bool)?
    var canRedoAction: (() -> Bool)?

    @objc func undo(_ sender: Any?) {
        _ = onUndo?()
    }

    @objc func redo(_ sender: Any?) {
        _ = onRedo?()
    }

    /// 菜单项的可用状态由本篇笔记的栈决定。
    ///
    /// 两个方法都要：`NSMenu` 走 `validateMenuItem:`，工具栏与快捷键走
    /// `validateUserInterfaceItem(_:)`。少一个就会出现「能点但点了没反应」。
    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(undo(_:)):
            return canUndoAction?() ?? false
        case #selector(redo(_:)):
            return canRedoAction?() ?? false
        case #selector(convertTodoToTask(_:)):
            return isEditable && canConvertTodoAtCaret
        case #selector(convertTodoToTaskAtLine(_:)):
            // 右键菜单的项按命中的那一行判，不是插入点。
            guard let line = menuItem.representedObject as? Int else { return false }
            return isEditable && isConvertibleTodoLine(line)
        case #selector(addAnnotation(_:)):
            return canAddAnnotationFromSelection
        case #selector(highlightSelection(_:)):
            return canHighlightSelection
        case #selector(openAnnotationFromMenu(_:)):
            return !contextAnnotationMarks.isEmpty
        case #selector(editAnnotationFromMenu(_:)):
            return contextAnnotationMarks.count == 1 && onEditAnnotation != nil
        case #selector(openAnnotationFromMenuAction(_:)):
            return contextAnnotationMarks.count == 1 && onOpenAnnotation != nil
        case #selector(relinkAnnotationFromMenu(_:)):
            return onRelinkAnnotation != nil && hasAnnotatableSelection
        default:
            return super.validateMenuItem(menuItem)
        }
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case #selector(undo(_:)):
            return canUndoAction?() ?? false
        case #selector(redo(_:)):
            return canRedoAction?() ?? false
        case #selector(convertTodoToTask(_:)):
            return isEditable && canConvertTodoAtCaret
        case #selector(addAnnotation(_:)):
            return canAddAnnotationFromSelection
        case #selector(highlightSelection(_:)):
            return canHighlightSelection
        default:
            return super.validateUserInterfaceItem(item)
        }
    }

    /// 任何一次正文改动开始前通知：记下「改之前的光标位置」与这次插入的文字。
    ///
    /// 插入文字要看 `replacementString`，不能靠「改完比改前长多少」——
    /// 在段落中间插入时，正文末尾那几个字跟这次插入无关。
    var onWillChange: ((NSRange, String?) -> Void)?

    override func shouldChangeText(
        in affectedCharRange: NSRange,
        replacementString: String?
    ) -> Bool {
        let allowed = super.shouldChangeText(in: affectedCharRange, replacementString: replacementString)
        if allowed { onWillChange?(selectedRange(), replacementString) }
        return allowed
    }

    /// 代码块区间（含首尾围栏行）。块底色由 `drawBackground(in:)` 整块画。
    var codeBlockRanges: [NSRange] = [] {
        didSet {
            if oldValue != codeBlockRanges { needsDisplay = true }
        }
    }

    /// 渲染态折殁成一条细线的分隔符行（`---` / `***` / `___`，issue #71）。
    ///
    /// 区间是**已折殁**的那些整行：符号被设成透明、行高 16 pt，屏幕上只剩细线自己画的那条。
    /// 光标进入这一行、或切到源码模式时，它不在这份名单里。
    var thematicBreakRanges: [NSRange] = [] {
        didSet {
            if oldValue != thematicBreakRanges { needsDisplay = true }
        }
    }

    /// 渲染态要自己画底色的行内代码区间（含两侧反引号）。
    ///
    /// 颜色不写 `.backgroundColor`：属性只能按字形游程上色，软换行处会断开、也没有内边距。
    /// 底色由 `drawInlineCodeBackgrounds` 按视觉行自绘（issue #60 D18）。
    var inlineCodeRanges: [NSRange] = [] {
        didSet {
            if oldValue != inlineCodeRanges { needsDisplay = true }
        }
    }

    /// 全文的行尾空白标记（issue #80）。由 `Coordinator.restyle` 按正文算好写进来。
    ///
    /// 只画插入点所在那一行：全文都画会让整篇看起来在闪雪花，而用户只关心光标附近。
    var trailingWhitespaceMarks: [TrailingWhitespace.Mark] = [] {
        didSet { needsDisplay = true }
    }

    /// 当前要画的标记（只在插入点那一行）。绘制与测试读同一份，测试不用去截图像素。
    ///
    /// - `rect`：视图坐标。圆点是字符位置 + 半个字宽、视觉行中线为中心的正方形；
    ///   硬换行是整个运行的中点处的 `↵` 方框。
    /// - `strong`：制表符 / 全角空格用深一档的颜色。
    var trailingWhitespaceDotFrames: [(rect: NSRect, kind: TrailingWhitespace.Mark.Kind, strong: Bool)] {
        trailingWhitespaceDots()
    }

    /// 算插入点那一行的标记几何。
    ///
    /// 纵向取视觉行片段的中线，不自己猜行高：字号、行距、软换行都会改它，
    /// 按段落顶 + 行高算会在软换行与压扁的围栏行上画偏。
    private func trailingWhitespaceDots() -> [(rect: NSRect, kind: TrailingWhitespace.Mark.Kind, strong: Bool)] {
        guard !trailingWhitespaceMarks.isEmpty, let storage = textStorage, storage.length > 0 else { return [] }
        let ns = string as NSString
        let caret = selectedRange()
        let location = min(max(0, caret.location), ns.length)
        let lineRange = ns.paragraphRange(for: NSRange(location: location, length: 0))
        let onLine = TrailingWhitespace.marks(in: trailingWhitespaceMarks, lineRange: lineRange)
        guard !onLine.isEmpty else { return [] }

        let origin = textContainerOrigin
        let radius: CGFloat = 1.5
        var out: [(rect: NSRect, kind: TrailingWhitespace.Mark.Kind, strong: Bool)] = []
        for mark in onLine {
            guard let line = visualLineFrame(containingCharacter: mark.range.location) else { continue }
            let midY = origin.y + line.midY
            switch mark.kind {
            case .hardBreak:
                // 两个空格画一个 ↵，不画两个圆点：它表示「这里换行了」，不是「这里有脏数据」。
                guard let firstX = xPosition(ofCharacterAt: mark.range.location) else { continue }
                let lastIndex = mark.range.location + mark.range.length - 1
                let lastX = xPosition(ofCharacterAt: lastIndex) ?? firstX
                let centerX = (firstX + lastX + characterAdvance(at: lastIndex)) / 2
                let side: CGFloat = 12
                out.append((
                    NSRect(x: centerX - side / 2, y: midY - side / 2, width: side, height: side),
                    .hardBreak, false
                ))
            case .redundant:
                for offset in 0..<mark.range.length {
                    let index = mark.range.location + offset
                    guard let x = xPosition(ofCharacterAt: index) else { continue }
                    let unit = ns.character(at: index)
                    let strong = unit == 0x09 || unit == 0x3000
                    let centerX = x + characterAdvance(at: index) / 2
                    out.append((
                        NSRect(x: centerX - radius, y: midY - radius, width: radius * 2, height: radius * 2),
                        .redundant, strong
                    ))
                }
            }
        }
        return out
    }

    /// 某个字符在容器坐标里的视觉行 frame（软换行也分开算）。
    private func visualLineFrame(containingCharacter index: Int) -> NSRect? {
        guard let manager = textLayoutManager, let storage = textStorage,
              storage.length > 0, index >= 0, index < storage.length else { return nil }
        let ns = string as NSString
        let paragraph = ns.paragraphRange(for: NSRange(location: index, length: 0))
        let document = manager.documentRange
        guard let start = manager.location(document.location, offsetBy: paragraph.location),
              let end = manager.location(start, offsetBy: paragraph.length),
              let range = NSTextRange(location: start, end: end) else { return nil }
        manager.ensureLayout(for: range)
        var found: NSRect?
        manager.enumerateTextSegments(in: range, type: .standard, options: []) { segmentRange, frame, _, _ in
            guard let segmentRange else { return true }
            let segmentStart = manager.offset(from: document.location, to: segmentRange.location)
            let segmentLength = manager.offset(from: segmentRange.location, to: segmentRange.endLocation)
            if index >= segmentStart, index < segmentStart + segmentLength {
                found = frame
                return false
            }
            return true
        }
        return found
    }

    /// 一个字符占的宽度：优先用相邻两字符的 x 差（制表符、全角空格都准），量不到就用空格宽。
    private func characterAdvance(at index: Int) -> CGFloat {
        if let x = xPosition(ofCharacterAt: index),
           let next = xPosition(ofCharacterAt: index + 1), next > x + 0.01 {
            return next - x
        }
        return spaceAdvance(at: index)
    }

    /// 空格宽：按该位置字符自己的字体量（正文、行内代码、表格字号都不同）。
    private func spaceAdvance(at index: Int) -> CGFloat {
        guard let storage = textStorage, storage.length > 0 else { return Theme.bodySize * 0.25 }
        let clamped = min(max(0, index), storage.length - 1)
        let font = storage.attributes(at: clamped, effectiveRange: nil)[.font] as? NSFont ?? Theme.bodyFont
        return (" " as NSString).size(withAttributes: [.font: font]).width
    }

    /// 当前正文的列表行。项目符号 / 序号 / 待办复选框都按它画。
    ///
    /// 与 `listMarkersLength` 一起构成不变量：这份标记必须是从当前正文解析出来的。
    /// 组字期间正文变了而标记没重算时，按旧偏移摆浮层会把复选框摆到别的行上（issue #49）。
    var listMarkers: [ListMarker] = [] {
        didSet {
            if oldValue != listMarkers { needsDisplay = true }
            relayoutTodoCheckboxes()
        }
    }

    /// `listMarkers` 是解析自多长的正文。`relayoutTodoCheckboxes` 用它挡住过期偏移。
    private(set) var listMarkersLength: Int = 0

    /// 换一份标记，同时记下它是从哪份正文解析出来的。
    func setListMarkers(_ markers: [ListMarker], parsedFrom text: String) {
        listMarkersLength = (text as NSString).length
        listMarkers = markers
    }

    /// 正文里的任务行（`- [ ] [[任务]]`）。勾选态取任务状态，点击不改正文，见
    /// `docs/计划-待办任务双链.md` §6.3 / §6.4。
    ///
    /// 与 `listMarkers` 同一条管线：判定（`TaskRefs`）用的是外部一次读好的两张表，
    /// 这里只拿结果，不查库。区间必须来自当前正文，否则宁可退回方括号的旧口径。
    var taskRows: [TaskRowRef] = [] {
        didSet {
            if oldValue != taskRows { relayoutTodoCheckboxes() }
        }
    }

    /// `taskRows` 是解析自多长的正文。按过期偏移把复选框接到错的任务上比画错还糟。
    private(set) var taskRowsLength: Int = 0

    /// 换一批任务行，同时记下它是从哪份正文解析出来的。
    func setTaskRows(_ rows: [TaskRowRef], parsedFrom text: String) {
        taskRowsLength = (text as NSString).length
        // 真解析换了来源：组字期间那份对齐结果作废。
        composingTaskRows = nil
        taskRows = rows
    }

    /// 组字期间的任务行：`taskRows` 按当前正文对齐之后的那一批。
    ///
    /// `taskRowByLocation` 不只被 `relayoutTodoCheckboxes` 用，`draw` 里也拿它的键跳项目符号：
    /// 组字期间每次都现算，就是每帧全文重扫一遍（`TaskRowScanner` → `WikiScanner.scan`），
    /// 大文档掉帧。所以一次组字刷新只算一次 —— `refreshDecorationsDuringComposition` 填，
    /// `setTaskRows` 与组字结束清空。
    private(set) var composingTaskRows: [TaskRowRef]?

    #if DEBUG
    /// 组字期间算了几次对齐。只用于测试：缓存生效时反复访问不会让它涨。
    var debugComposingRealignCount = 0
    #endif

    /// 按当前正文对齐一次任务行，带计数（仅 DEBUG）。
    private func realignedTaskRows() -> [TaskRowRef] {
        #if DEBUG
        debugComposingRealignCount += 1
        #endif
        return TaskRowRealign.realigned(taskRows, in: string)
    }

    /// 缓存版本：正常链路是 `refreshDecorationsDuringComposition` 先填好；
    /// 这里兜住「没走刷新就来到 draw」的情形（直接改 `textStorage`、`setMarkedText` 之外的路径），
    /// 填一次之后同一份正文不再重算。
    private var currentComposingTaskRows: [TaskRowRef] {
        if let cached = composingTaskRows { return cached }
        let rows = realignedTaskRows()
        composingTaskRows = rows
        return rows
    }

    /// 这一批任务行还能不能用来判断：长度一致，且每条的行首确实落在段落起始位置。
    /// 组字期间只刷了区间类装饰（`refreshDecorationsDuringComposition`），任务行会停在上一份正文上；
    /// 那一段由 `taskRowByLocation` 的 realign 兜住，不在这里放宽。
    private var taskRowsMatchCurrentText: Bool {
        let ns = string as NSString
        guard taskRowsLength == ns.length else { return false }
        for row in taskRows {
            let location = row.markerRange.location
            guard location >= 0, location < ns.length else { return false }
            guard ns.paragraphRange(for: NSRange(location: location, length: 0)).location == location else {
                return false
            }
        }
        return true
    }

    /// 行首偏移 → 任务行。点击与勾选态都按它查。
    ///
    /// 组字期间正文在长（`setMarkedText` 把组合串写进正文），`taskRows` 停在组字前的正文上，
    /// 长度一对不上就整批作废。复选框写法还有 `listMarkers` 兜着，`- [[X]]` / `[[X]]` 只认
    /// 这一批 —— 组字一开始它们的行首图形就整片消失（issue #97 第 4 项）。
    /// 这时按当前正文重新对齐偏移（快取在 `composingTaskRows`，本次组字只算一次），
    /// 任务归属不变；组字结束后照旧由 `setTaskRows` 换回真解析。
    private var taskRowByLocation: [Int: TaskRowRef] {
        let rows = taskRowsMatchCurrentText
            ? taskRows
            : (isComposingText ? currentComposingTaskRows : [])
        var out: [Int: TaskRowRef] = [:]
        for row in rows where out[row.markerRange.location] == nil {
            out[row.markerRange.location] = row
        }
        return out
    }

    /// 任务行复选框被点：回调任务 id 与要写入的新状态。由 `Coordinator` 接到 `AppState`。
    var onTaskToggle: ((String, TaskStatus) -> Void)?

    /// 悬空任务行的「新建待办」被点：用 `[[ ]]` 里的标题建待办（§6.3）。
    var onNewTask: ((String) -> Void)?

    /// 「转为待办」：转换正文里这一行的行内待办（§6.5）。参数是行号。
    var onConvertTodoToTask: ((Int) -> Void)?

    /// 标记与当前正文是否还能对上：长度一致，且每行首偏移确实落在段落起始位置。
    ///
    /// 只比长度也够挡住组字这种情况，但同长度改写（选中后重打一个词）不会变长度，
    /// 多查一次「行首是不是段落起点」就能把这类错位一起挡掉。
    private var listMarkersMatchCurrentText: Bool {
        let ns = string as NSString
        guard listMarkersLength == ns.length else { return false }
        for marker in listMarkers {
            let location = marker.markerRange.location
            guard location >= 0, location < ns.length else { return false }
            let paragraph = ns.paragraphRange(for: NSRange(location: location, length: 0))
            guard paragraph.location == location else { return false }
        }
        return true
    }

    /// 压宽但字符仍在正文里的行首前缀：缩进 / 列表 / 引用 / 标题（issue #61）。
    ///
    /// 插入点不得落在里面：一落进去打字就是在标记中间插字（`- [ ]乙 甲`），语法立刻失配。
    /// 与 `listMarkers` 同一个不变量 —— 区间必须是从当前正文解析出来的。
    private(set) var collapsedPrefixes: [NSRange] = []

    /// `collapsedPrefixes` 是解析自多长的正文。
    private(set) var collapsedPrefixesLength: Int = 0

    /// 换一批前缀，同时记下它是从哪份正文解析出来的。
    func setCollapsedPrefixes(_ prefixes: [NSRange], parsedFrom text: String) {
        collapsedPrefixesLength = (text as NSString).length
        collapsedPrefixes = prefixes
    }

    /// 可参与吸附与整段删除的前缀。
    ///
    /// 三种情况一律返回空（宁可不判断，也不能按过期偏移挪光标）：
    /// 只读视图、源码模式（标记是可见的，插入点本来就该能落在里面）、
    /// 前缀与当前正文对不上（正组字、外部改写）。
    var insertionPrefixes: [NSRange] {
        guard isEditable, !showsSource, collapsedPrefixesMatchCurrentText else { return [] }
        return collapsedPrefixes
    }

    /// 前缀与当前正文是否还能对上：长度一致，且每段起点确实落在段落起始位置。
    private var collapsedPrefixesMatchCurrentText: Bool {
        let ns = string as NSString
        guard collapsedPrefixesLength == ns.length else { return false }
        for prefix in collapsedPrefixes {
            guard prefix.location >= 0, prefix.location < ns.length else { return false }
            let paragraph = ns.paragraphRange(for: NSRange(location: prefix.location, length: 0))
            guard paragraph.location == prefix.location else { return false }
        }
        return true
    }

    /// 光标所在段落。这一段露源码：标记不压宽，也不画符号与复选框（S37 / S40）。
    var caretParagraph: NSRange? {
        didSet {
            if oldValue != caretParagraph {
                needsDisplay = true
                relayoutTodoCheckboxes()
            }
        }
    }

    /// 引用行前缀与层级（画左侧竖线）。
    var quoteMarks: [QuoteMark] = [] {
        didSet {
            if oldValue != quoteMarks { needsDisplay = true }
        }
    }

    /// 源码模式：整篇露源码（对齐 Typora 的 ⌘/）。
    ///
    /// 块级标记改成「永不露」之后，必须留一个能看见、能直接改标记的出口：
    /// 换标题级别、改列表符号、动表格分隔行都走这里，而不是靠光标进出行。
    var showsSource: Bool = false {
        didSet {
            guard oldValue != showsSource else { return }
            needsDisplay = true
            // 复选框在源码模式下不画、切回来要补上（不能只靠 needsDisplay 等下一次布局）。
            relayoutTodoCheckboxes()
            // 源码模式下表格走旧渲染，自绘插入点 / 选区全部退出。
            refreshTableCaretState()
        }
    }

    /// 标题级别上限（issue #115）：剪藏 6 级，概念笔记 / 日记 3 级（S03）。
    /// 编辑器内部几处直接查 `EditorStylePlan` 的地方（宽表、组字补排）都读它，与 `restyle` 同口径。
    var maxHeadingLevel: Int = MarkdownStyler.maxHeadingLevel

    /// 剪藏三档只读翻页开关（issue #115）。默认关：概念笔记 / 日记 / AI 气泡不接管 Space。
    var readOnlyPagingEnabled: Bool = false

    /// 表格块（画网格线，对齐 Typora 的「真表格」观感）。
    var tableBlocks: [TableBlock] = [] {
        didSet {
            needsDisplay = true
            // 表格增删可能改变「最宽表格」（issue #78）：列宽要跟着重算，否则得等一次窗口 resize。
            if oldValue != tableBlocks { updateColumnLayout() }
        }
    }

    /// 渲染态要画成图片的段落（独占一段、能解析到 vault 内的本地图片）。
    ///
    /// 正文一个字符都不动：行高由 `Theme.inlineImageParagraph` 预留，图片在这里自绘
    /// （与复选框、项目符号同一条路）。光标落进某一段时那一段不进这个表，整段回到源码。
    var imageParagraphs: [InlineImageParagraph] = [] {
        didSet {
            if oldValue != imageParagraphs { needsDisplay = true }
        }
    }

    /// 列宽变了：图片的等比缩放结果跟着变，要重排这几段的行高。
    ///
    /// 由 `Coordinator` 接上做局部重排；在 `layout()` / `setFrameSize` 里触发，
    /// 所以回调里不能直接改属性存储（下一轮 runloop 再做）。
    var onImageWidthChanged: ((CGFloat) -> Void)?

    /// 渲染态自绘的换行表：源码块区间 + 一次算好的几何（issue #79 P2a）。
    ///
    /// 与 `codeBlockRanges` 同一套：`restyle` 里算一次就存下，绘制时不再现算。
    var wrappedTables: [(range: NSRange, table: WrappedTable)] = [] {
        didSet {
            if oldValue.map(\.range) != wrappedTables.map(\.range) { needsDisplay = true }
            refreshTableCaretState()
        }
    }

    /// 表格渲染态折殁成自绘换行表（issue #79）。
    ///
    /// 关掉时整条路径回到改动前：kern 对齐 + 撑开列宽 + 横向滚动。
    /// 默认值读 `SILVICS_TABLE_WRAP=0`（仅 DEBUG）；测试直接设这个属性做前后对照。
    var tableWrapEnabled: Bool = EditorTextView.defaultTableWrapEnabled {
        didSet {
            guard oldValue != tableWrapEnabled else { return }
            needsDisplay = true
            // 换行表接管了「宽表撑开列宽」（issue #78）：来回切一次，列宽要跟着回去。
            updateColumnLayout()
            refreshTableCaretState()
        }
    }

    /// 默认是否把表格画成换行后的样子。`SILVICS_TABLE_WRAP=0` 关掉：
    /// 同一份二进制能拍「改动前 / 改动后」两张对照图（与 `SILVICS_NO_WIDE_TABLE` 同一手法）。
    static let defaultTableWrapEnabled: Bool = {
        #if DEBUG
        return ProcessInfo.processInfo.environment["SILVICS_TABLE_WRAP"] != "0"
        #else
        return true
        #endif
    }()

    /// 这一块表格是否走旧渲染（露源码、kern 对齐）。
    ///
    /// P2b 起只剩两种情况，其余（光标在格子里、跨格选区、拖选）一律自绘：
    /// 1. 源码模式（⌘/）；
    /// 2. 该块里有输入法组字（`markedText` 为真且选区落在块内）。
    ///
    /// 组字例外是硬性要求，不是偷懒：组字标记（拼音串、候选窗锚点）必须落在真实字符位置上。
    /// 整块被折殁成 0.1 pt 之后，用户看不到自己在打什么，输入法候选框也没处可锚。
    /// 判据抽成纯函数，单测里造不出真的 `hasMarkedText()`（见 `Issue79TableCaretTests`）。
    static func shouldRenderTableSource(block: NSRange, caret: NSRange?, markedText: Bool) -> Bool {
        guard markedText, let caret else { return false }
        return contains(block, caret)
    }

    /// `range` 是否整段落在 `block` 里（空区间按点判）。
    static func contains(_ block: NSRange, _ range: NSRange) -> Bool {
        guard block.length > 0, range.location >= block.location else { return false }
        return range.location + max(range.length, 0) <= block.location + block.length
    }

    /// 两个区间是否相交；`other` 为空区间时按「点是否落在里面」判（插入点也要算命中）。
    static func intersects(_ range: NSRange, _ other: NSRange) -> Bool {
        guard range.length > 0, other.location >= 0 else { return false }
        let otherEnd = other.location + max(other.length, 1)
        return other.location < range.location + range.length && range.location < otherEnd
    }

    func rendersWrappedTable(_ block: NSRange, expanded: Bool, selection: NSRange?, markedText: Bool = false) -> Bool {
        guard tableWrapEnabled, !expanded else { return false }
        return !Self.shouldRenderTableSource(block: block, caret: selection, markedText: markedText)
    }

    // MARK: - 自绘插入点与选区（issue #79 P2b）

    /// 组字结束（上屏或取消）后要重排一次：把组字期间临时露出的表格源码折回去，
    /// 并把组字期间改过的源码档位（issue #119）落地。
    ///
    /// `restyle` 在组字期间一律让路（I01–I04），所以「取消组字」这条路（`unmarkText`）
    /// 不会带来任何正文变化，也就没人把这一块重新折殁。
    var onCompositionEnded: (() -> Void)?

    /// 组字结束后要补一次重排。`restyle` 在组字期间走不了，档位切换（`showsSource`）
    /// 已经改了却没落地时由 Coordinator 记上，`unmarkText` 消费。
    var wantsRestyleAfterComposition = false

    /// 组字期间临时露出源码的那一块（表格块区间）。非 nil 时说明属性被改成旧渲染了。
    private var compositionRevealedBlock: NSRange?

    /// 自绘插入点：当前要画的矩形（视图坐标）。nil = 不接管，交回系统。
    private var caretBlinkRect: NSRect?
    /// 闪烁相位：true = 亮。
    private var caretBlinkOn = true
    private var caretBlinkTimer: Timer?
    /// 藏系统插入点之前它的颜色，恢复时写回（不要写死 `.labelColor`）。
    private var tableCaretColor: NSColor = .labelColor

    /// 清掉系统选区底色之前，`selectedTextAttributes` 的原值。nil = 现在没被改过。
    private var savedSelectionAttributes: [NSAttributedString.Key: Any]?
    /// 自绘选区用的颜色（就是被清掉之前那个 `.backgroundColor` 的原值）。
    private var tableSelectionColor: NSColor?
    /// 上一次画出的自绘选区矩形，用于只刷这些块。
    private var lastSelectionRects: [NSRect] = []

    private var caretWindowObservers: [NSObjectProtocol] = []
    private var caretScrollObserver: NSObjectProtocol?

    /// 当前这一帧真正走自绘的表格块：源码模式、以及块内有输入法组字的那一块都不算。
    ///
    /// 插入点、选区、绘制、命中全部只认这一份，免得出现「属性已回到旧渲染，
    /// 自绘层还在按折行表画插入点 / 清选区底色」这种两套渲染叠在一起的状态。
    var activeWrappedTables: [(range: NSRange, table: WrappedTable)] {
        guard tableWrapEnabled, !showsSource, !wrappedTables.isEmpty else { return [] }
        let selection = selectedRange()
        let marked = hasMarkedText()
        return wrappedTables.filter {
            rendersWrappedTable($0.range, expanded: showsSource, selection: selection, markedText: marked)
        }
    }

    /// 一张自绘表格在视图坐标里的框架。绘制、命中、插入点、选区都从这里取同一份坐标。
    ///
    /// 纵向取整块源码区间的 `verticalExtent`（块高由最后一段撑到表格高，见 `applyWrappedTables`），
    /// 横向从正文列左缘起。取不到排版结果时返回 nil（视口外且还没排版的块）。
    func wrappedTableFrame(_ entry: (range: NSRange, table: WrappedTable)) -> NSRect? {
        guard !entry.table.rows.isEmpty, !entry.table.columns.isEmpty,
              entry.table.size.height > 0 else { return nil }
        guard let extent = verticalExtent(of: entry.range) else { return nil }
        let origin = textContainerOrigin
        let padding = textContainer?.lineFragmentPadding ?? 5
        return NSRect(
            x: origin.x + padding,
            y: origin.y + extent.top,
            width: entry.table.size.width,
            height: entry.table.size.height
        )
    }

    /// 渲染态表格块里、光标偏移所在的那张表。
    func wrappedTableEntry(containing index: Int) -> (range: NSRange, table: WrappedTable)? {
        guard index >= 0 else { return nil }
        for entry in activeWrappedTables {
            let end = entry.range.location + entry.range.length
            guard index >= entry.range.location, index <= end else { continue }
            return entry
        }
        return nil
    }

    /// 源码偏移 → 自绘插入点的视图坐标矩形。偏移不在渲染态表格块里时返回 nil。
    ///
    /// 单元格首尾空白（pipe 两侧的空格）不参与排版，`caretRect(for:)` 对它们返回 nil：
    /// 这里前后各找一个能画的位置。宁可差一个字，也不能「藏了系统插入点却没画自己的」。
    func tableCaretRect(at index: Int) -> NSRect? {
        guard let entry = wrappedTableEntry(containing: index) else { return nil }
        guard let frame = wrappedTableFrame(entry) else { return nil }
        for candidate in caretCandidates(index: index, in: entry.range) {
            guard let local = entry.table.caretRect(for: candidate) else { continue }
            return NSRect(
                x: frame.minX + local.minX,
                y: frame.minY + local.minY,
                width: local.width,
                height: local.height
            )
        }
        return nil
    }

    /// 插入点的候选偏移：自己 → 往前逐字 → 往后逐字。空白区间只有靠前后邻字才量得到 x。
    private func caretCandidates(index: Int, in block: NSRange) -> [Int] {
        var out = [index]
        var back = index - 1
        while back >= block.location, out.count < 40 {
            out.append(back)
            back -= 1
        }
        var forward = index + 1
        let end = block.location + block.length
        while forward <= end, out.count < 80 {
            out.append(forward)
            forward += 1
        }
        return out
    }

    /// 源码区间 → 自绘选区矩形（视图坐标）。只给落在渲染态表格块里的部分。
    func tableSelectionRects(for range: NSRange) -> [NSRect] {
        guard range.length > 0 else { return [] }
        var out: [NSRect] = []
        for entry in activeWrappedTables {
            guard Self.intersects(entry.range, range) else { continue }
            guard let frame = wrappedTableFrame(entry) else { continue }
            for rect in entry.table.selectionRects(for: range) {
                out.append(rect.offsetBy(dx: frame.minX, dy: frame.minY))
            }
        }
        return out
    }

    /// 选区是否与任一渲染态表格块相交：相交时系统那份被清掉，由本视图整条自绘。
    var tableSelectionActive: Bool {
        let active = activeWrappedTables
        guard !active.isEmpty else { return false }
        for value in selectedRanges where value.rangeValue.length > 0 {
            for entry in active where Self.intersects(entry.range, value.rangeValue) {
                return true
            }
        }
        return false
    }

    /// 整条选区的自绘矩形：表格块内用 `WrappedTable.selectionRects`，块外用 TextKit 的视觉行。
    func tableSelectionDrawRects() -> [NSRect] {
        guard tableSelectionActive else { return [] }
        let origin = textContainerOrigin
        var out: [NSRect] = []
        for value in selectedRanges {
            let range = value.rangeValue
            guard range.length > 0 else { continue }
            out.append(contentsOf: tableSelectionRects(for: range))
            for piece in rangesOutsideWrappedTables(range) {
                for rect in selectionSegmentRects(piece) {
                    out.append(rect.offsetBy(dx: origin.x, dy: origin.y))
                }
            }
        }
        return out
    }

    /// 区间里不属于任何渲染态表格块的那几段（交给 TextKit 量视觉行）。
    private func rangesOutsideWrappedTables(_ range: NSRange) -> [NSRange] {
        var pieces: [NSRange] = []
        var cursor = range.location
        let end = range.location + range.length
        let blocks = activeWrappedTables.map(\.range)
            .filter { $0.length > 0 && $0.location < end && cursor < $0.location + $0.length }
            .sorted { $0.location < $1.location }
        for block in blocks {
            if block.location > cursor {
                pieces.append(NSRange(location: cursor, length: min(block.location, end) - cursor))
            }
            cursor = max(cursor, block.location + block.length)
            if cursor >= end { break }
        }
        if cursor < end { pieces.append(NSRange(location: cursor, length: end - cursor)) }
        return pieces.filter { $0.length > 0 }
    }

    /// TextKit 2 的选区矩形（容器坐标，每视觉行一块）。纯查询，行不用自己算。
    private func selectionSegmentRects(_ range: NSRange) -> [NSRect] {
        guard let manager = textLayoutManager, let storage = textStorage,
              range.length > 0, range.location >= 0,
              range.location + range.length <= storage.length else { return [] }
        let document = manager.documentRange
        guard let start = manager.location(document.location, offsetBy: range.location),
              let end = manager.location(start, offsetBy: range.length),
              let textRange = NSTextRange(location: start, end: end) else { return [] }
        manager.ensureLayout(for: textRange)
        var out: [NSRect] = []
        manager.enumerateTextSegments(in: textRange, type: .selection, options: []) { _, frame, _, _ in
            out.append(frame)
            return true
        }
        return out
    }

    /// 重算「插入点与选区要不要自己画」，并同步系统那份的可见性。
    ///
    /// 幂等，可以重复调。三处调用：选区变化、重排结束、源码模式 / 换行开关切换。
    func refreshTableCaretState() {
        updateTableSelectionAttributes()
        let caret = selectedRange()
        let rect = caret.length == 0 ? tableCaretRect(at: caret.location) : nil
        if let rect {
            // 只有在真的能画出自己的插入点时才藏系统那个：宁可两个都露，也不能一个都没有。
            if insertionPointColor != .clear {
                tableCaretColor = insertionPointColor
                insertionPointColor = .clear
            }
            if rect != caretBlinkRect {
                invalidateCaretArea(caretBlinkRect)
                caretBlinkRect = rect
                caretBlinkOn = true
                invalidateCaretArea(rect)
            }
            startCaretBlinkTimer()
        } else {
            if insertionPointColor == .clear { insertionPointColor = tableCaretColor }
            invalidateCaretArea(caretBlinkRect)
            caretBlinkRect = nil
            stopCaretBlinkTimer()
        }
        let rects = tableSelectionDrawRects()
        if rects != lastSelectionRects {
            for rect in lastSelectionRects { setNeedsDisplay(rect.insetBy(dx: -2, dy: -2)) }
            for rect in rects { setNeedsDisplay(rect.insetBy(dx: -2, dy: -2)) }
            lastSelectionRects = rects
        }
    }

    /// 选区与渲染态表格相交时清掉系统选区底色，恢复时把原值原样写回。
    ///
    /// 只清 `.backgroundColor`，`.foregroundColor` 保留：系统选区本来就只改底色，
    /// 顺手把字色也抹掉就变成「选中之后看不见字」。
    private func updateTableSelectionAttributes() {
        if tableSelectionActive {
            guard savedSelectionAttributes == nil else { return }
            let saved = selectedTextAttributes
            savedSelectionAttributes = saved
            tableSelectionColor = saved[.backgroundColor] as? NSColor ?? .selectedTextBackgroundColor
            var cleared = saved
            cleared[.backgroundColor] = NSColor.clear
            selectedTextAttributes = cleared
        } else if let saved = savedSelectionAttributes {
            selectedTextAttributes = saved
            savedSelectionAttributes = nil
            tableSelectionColor = nil
        }
    }

    /// 选区变了、滚动、切换笔记、窗口得失焦点：闪烁相位重置到「亮」，并重算接管状态。
    func resetTableCaretBlink() {
        caretBlinkOn = true
        invalidateCaretArea(caretBlinkRect)
        refreshTableCaretState()
    }

    private func invalidateCaretArea(_ rect: NSRect?) {
        guard let rect else { return }
        setNeedsDisplay(rect.insetBy(dx: -3, dy: -3))
    }

    private func startCaretBlinkTimer() {
        guard caretBlinkTimer == nil else { return }
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.toggleCaretBlink() }
        }
        // 滚轮、拖选都在 tracking / eventTracking 模式下跑：只挂 `.default` 的话一闪就停。
        RunLoop.main.add(timer, forMode: .common)
        caretBlinkTimer = timer
    }

    private func stopCaretBlinkTimer() {
        caretBlinkTimer?.invalidate()
        caretBlinkTimer = nil
    }

    /// 只重绘插入点那一小块，不整块刷新。
    private func toggleCaretBlink() {
        guard caretBlinkRect != nil else { return }
        caretBlinkOn.toggle()
        invalidateCaretArea(caretBlinkRect)
    }

#if DEBUG
    /// 仅 DEBUG 取证：终端里直接启动时窗口拿不到 key（`NSApp.isActive` 恒 false），
    /// 自绘插入点会按设计不出现。自检用它补一张「插入点长什么样」的图，
    /// 并在日志里写明原因 —— 不拿它冒充「窗口是 key」。
    var debugForceTableCaretVisible = false
#endif

    /// 自绘插入点：2 pt 竖线，高度取该视觉行行高。
    ///
    /// 只在窗口是 key、自己是第一响应者、选区为空时露：否则两个插入点（系统那个被藏了）
    /// 会在失焦窗口里留下一条不会闪的竖线。
    private func drawTableCaret() {
        guard let rect = caretBlinkRect, caretBlinkOn, isEditable,
              window?.firstResponder === self, selectedRange().length == 0 else { return }
        var windowIsActive = window?.isKeyWindow == true
        #if DEBUG
        windowIsActive = windowIsActive || debugForceTableCaretVisible
        #endif
        guard windowIsActive else { return }
        let bar = NSRect(x: rect.minX, y: rect.minY + 1, width: 2, height: max(rect.height - 2, 2))
        tableCaretColor.setFill()
        bar.fill()
    }

    /// 自绘选区：画在表格文字下面、底色上面，圆角 2 pt。
    private func drawTableSelection() {
        guard let color = tableSelectionColor, tableSelectionActive else { return }
        let rects = tableSelectionDrawRects()
        guard !rects.isEmpty else { return }
        color.setFill()
        for rect in rects {
            NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2).fill()
        }
    }

    /// 点 → 源码偏移：命中渲染态表格就用自绘几何反查，其余交给 TextKit。
    ///
    /// 不接管的话，点在格子里拿到的是那条 1 pt 折殁行的行首（整块源码的起点），
    /// 光标就永远落在表格第一行的第一个字符上。
    override func characterIndexForInsertion(at point: NSPoint) -> Int {
        if let index = wrappedTableCharacterIndex(at: point) { return index }
        return super.characterIndexForInsertion(at: point)
    }

    /// 点 → 源码偏移（只查渲染态表格）。点不在任何表里返回 nil。
    func wrappedTableCharacterIndex(at point: NSPoint) -> Int? {
        for entry in activeWrappedTables {
            guard let frame = wrappedTableFrame(entry), frame.contains(point) else { continue }
            let local = CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)
            if let index = entry.table.characterIndex(at: local) { return index }
        }
        return nil
    }

    // MARK: - 表格里的双击 / 三击 / 拖选（issue #79 P3）

    /// 双击 / 三击落在渲染态表格里：返回源码选区（双击选词、三击选整行）。
    ///
    /// 不走 TextKit：那一块源码被折成 1 pt、字符全压到 0 宽，系统按 TextKit 算出来的选区
    /// 落在整块源码的起止两端（双击会选中半张表），跟屏幕上看到的格子对不上。
    /// 判据抽在这里，测试直接调，不必造鼠标跟踪循环。
    func wrappedTableSelectionRange(at point: NSPoint, clickCount: Int) -> NSRange? {
        guard clickCount >= 2, isEditable else { return nil }
        for entry in activeWrappedTables {
            guard let frame = wrappedTableFrame(entry), frame.contains(point) else { continue }
            let local = CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)
            guard let index = entry.table.characterIndex(at: local) else { continue }
            if clickCount >= 3 { return entry.table.sourceRowRange(at: index) }
            return entry.table.wordRange(at: index)
        }
        return nil
    }

    /// 这一次按下是不是落在渲染态表格里（拖选的起点）。
    ///
    /// - 双击 / 三击：直接落选区，不进拖选（三击之后不再向外扩）；
    /// - 单击：放插入点，记下拖选起点，交给 `mouseDragged` 逐事件重算。
    ///
    /// 返回 true 时**不调 `super`**：一调就进 NSTextView 自己的跟踪循环，而它按折殁后的
    /// 1 pt 行算命中，拖选跨格会选中整张表。
    private func handleWrappedTableMouseDown(_ event: NSEvent, at point: NSPoint) -> Bool {
        guard isEditable, let index = wrappedTableCharacterIndex(at: point) else { return false }
        window?.makeFirstResponder(self)
        if event.clickCount >= 2, let range = wrappedTableSelectionRange(at: point, clickCount: event.clickCount) {
            tableDragAnchor = nil
            setSelectedRange(range)
            return true
        }
        tableDragAnchor = index
        setSelectedRange(NSRange(location: index, length: 0))
        return true
    }

    /// 从表格里起手的拖选：每个拖动事件按落点重算一次，跨格 / 跨行 / 拖出表格都成立。
    ///
    /// 落点用 `characterIndexForInsertion`：表格内走自绘几何，表格外交回 TextKit，
    /// 所以从第 1 格拉到表格下面的正文也能正常选出中间那一段。
    override func mouseDragged(with event: NSEvent) {
        guard let anchor = tableDragAnchor else {
            super.mouseDragged(with: event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        let length = (string as NSString).length
        let current = min(max(characterIndexForInsertion(at: point), 0), length)
        let range = current >= anchor
            ? NSRange(location: anchor, length: current - anchor)
            : NSRange(location: current, length: anchor - current)
        setSelectedRange(range)
        // 拖到视口边缘要跟着滚，否则长表拖不到头。
        scrollRangeToVisible(range)
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if tableDragAnchor != nil {
            tableDragAnchor = nil
            onSelectionFinished?()
            return
        }
        let pending = pendingAnnotationClick
        pendingAnnotationClick = nil
        let downPoint = lastMouseDownPoint
        lastMouseDownPoint = nil
        if let pending, pending.swallowed {
            let moved = hypot(point.x - pending.point.x, point.y - pending.point.y) > 3
            if !moved { onOpenAnnotationMarks?(pending.marks) }
            return
        }
        super.mouseUp(with: event)

        let moved = downPoint.map { hypot(point.x - $0.x, point.y - $0.y) > 3 } ?? false
        if let pending, !pending.swallowed, !moved, selectedRange().length == 0 {
            onOpenAnnotationMarks?(pending.marks)
            return
        }
        if !isEditable, annotationInteractionEnabled, event.clickCount == 1, !moved,
           selectedRange().length == 0 {
            let marks = annotationMarks(atContent: point)
            if !marks.isEmpty {
                onOpenAnnotationMarks?(marks)
                return
            }
        }
        onSelectionFinished?()
    }

    /// 上一次在渲染态表格里按下的源码偏移（拖选的锚点）。nil = 这次拖选不是表格起的头。
    private var tableDragAnchor: Int?

    /// 光标 / 选区落在渲染态表格块里时，把自绘几何滚进可视区，别让 TextKit 去滚那条 1 pt 折殁行。
    ///
    /// TextKit 眼里这一块只有 1 pt 高：它按折殁行算滚动，结果是把整张表的上沿（或下沿）
    /// 顶出视口，看起来就是「点一下表格页面跳到别处」。
    override func scrollRangeToVisible(_ range: NSRange) {
        if let rect = wrappedTableScrollRect(for: range) {
            scrollToVisible(rect)
            return
        }
        super.scrollRangeToVisible(range)
    }

    /// 需要滚进可视区的自绘矩形。空区间（插入点）取插入点那一格，非空取选区各块的并集。
    private func wrappedTableScrollRect(for range: NSRange) -> NSRect? {
        guard !activeWrappedTables.isEmpty else { return nil }
        if range.length == 0 { return tableCaretRect(at: range.location) }
        var union: NSRect?
        for rect in tableSelectionRects(for: range) {
            union = union.map { $0.union(rect) } ?? rect
        }
        return union
    }

    // MARK: 组字例外

    /// 组字开始：这一块临时退回旧渲染（源码可见）。
    ///
    /// 不能走 `restyle`：它在组字期间一律让路（I01–I04）。这里只把这一块的属性
    /// 换成旧渲染那一套（`TableLayout.attributes(expanded: true)`），不重排全篇。
    private func revealTableSourceForComposition() {
        guard tableWrapEnabled, !showsSource, !wrappedTables.isEmpty,
              let storage = textStorage else { return }
        let text = string
        let selection = selectedRange()
        guard let block = TableLayout.blocks(in: text)
            .first(where: { Self.contains($0.range, selection) }) else { return }
        guard wrappedTables.contains(where: { $0.range == block.range }) else { return }
        storage.beginEditing()
        for item in TableLayout.attributes(for: block, in: text, caretParagraph: nil, expanded: true) {
            let length = storage.length
            guard item.range.location >= 0, item.range.location + item.range.length <= length else { continue }
            storage.addAttributes(item.attributes, range: item.range)
        }
        storage.endEditing()
        compositionRevealedBlock = block.range
        needsDisplay = true
        // 这一块已经回到旧渲染：插入点与选区交还系统，否则组字标记里的光标是隐藏的。
        refreshTableCaretState()
    }

    /// 组字结束后把那一块折回去（取消组字时没有正文变化，没人会替我们重排）。
    ///
    /// 除了表格块，组字期间切过档位（`wantsRestyleAfterComposition`）也要叫一次：
    /// 取消组字不走 `textDidChange`，没人补这一拍的话属性会停在旧档。
    private func scheduleRestoreAfterComposition() {
        let revealed = compositionRevealedBlock != nil
        compositionRevealedBlock = nil
        guard revealed || wantsRestyleAfterComposition else { return }
        wantsRestyleAfterComposition = false
        DispatchQueue.main.async { [weak self] in self?.onCompositionEnded?() }
    }

    /// 窗口得失焦点、换窗口、滚动都要跟着调插入点：观察者挂在当前窗口与 clipView 上。
    private func observeTableCaretEnvironment() {
        let center = NotificationCenter.default
        for token in caretWindowObservers { center.removeObserver(token) }
        caretWindowObservers.removeAll()
        if let token = caretScrollObserver {
            center.removeObserver(token)
            caretScrollObserver = nil
        }
        guard let window else {
            stopCaretBlinkTimer()
            return
        }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            caretWindowObservers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                self?.resetTableCaretBlink()
            })
        }
        if let clip = enclosingScrollView?.contentView {
            clip.postsBoundsChangedNotifications = true
            caretScrollObserver = center.addObserver(
                forName: NSView.boundsDidChangeNotification, object: clip, queue: .main
            ) { [weak self] _ in
                self?.resetTableCaretBlink()
            }
        }
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { resetTableCaretBlink() }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted { resetTableCaretBlink() }
        return accepted
    }

    /// 插入点观察者 / 闪烁定时器的收尾（`deinit` 在下一个重写里）。
    fileprivate func tearDownTableCaret() {
        caretBlinkTimer?.invalidate()
        caretBlinkTimer = nil
        let center = NotificationCenter.default
        for token in caretWindowObservers { center.removeObserver(token) }
        caretWindowObservers.removeAll()
        if let token = caretScrollObserver { center.removeObserver(token) }
        caretScrollObserver = nil
    }

    /// 正文列宽变了：换行表的折行宽度跟着变，块高已烧进段落属性，得重排一次。
    ///
    /// 与 `onImageWidthChanged` 同一套：可能从 `layout()` 的调用链里触发，
    /// 所以回调只能排到下一轮 runloop 去做（不在重排途中改属性存储）。
    var onColumnWidthChanged: ((CGFloat) -> Void)?

    /// 可见宽变了（issue #100）。
    ///
    /// 精修稿的标题块不在 AppKit 里，却要按同一份列几何对齐：它必须知道正文真正拿到的可见宽，
    /// 而不是外层 SwiftUI 容器的宽（系统设置「一直显示滚动条」时两者差一条滚动条）。
    /// 与 `onColumnWidthChanged` 一样，可能从 `layout()` 里触发，调用方自己排到下一轮 runloop。
    var onViewportWidthChanged: ((CGFloat) -> Void)?

    /// 上一次报出去的可见宽。只在真变了才报：拖动窗口时 `layout()` 会跑很多轮。
    private var lastReportedViewportWidth: CGFloat = 0

    /// 可见宽报给界面层（`NoteEditorView.onViewportWidthChange`）。
    private func reportViewportWidth(_ viewport: CGFloat) {
        guard abs(viewport - lastReportedViewportWidth) > 0.5 else { return }
        lastReportedViewportWidth = viewport
        onViewportWidthChanged?(viewport)
    }

    // MARK: 正文列宽（issue #57）

    /// 建立视图时用的基础留白。正文是 28，紧凑模式（AI 气泡）是 `ListLayout.gutter`。
    var baseTextInset = NSSize(width: 28, height: 24)

    /// 正文列宽上限是否生效。由 `NoteEditorView` 按外观开关与模式设定；紧凑 / 自动高度恒为 false。
    var limitsLineWidth = false {
        didSet {
            guard oldValue != limitsLineWidth else { return }
            updateColumnLayout()
        }
    }

    /// 是否由本视图自己管列宽。只有主编辑区接管；紧凑模式与自动高度由外部给定宽度，不动。
    var managesColumnWidth = false {
        didSet {
            guard oldValue != managesColumnWidth else { return }
            updateColumnLayout()
        }
    }

    /// 当前正文列宽：一列文字真正能排字的宽度（容器宽减两侧 `lineFragmentPadding`）。
    ///
    /// 对外只报这个数，不报容器宽 —— 34 em 的承诺是「一行排得下 34 个汉字」的排版宽度，
    /// 拿容器宽去比会多算两侧各 5 pt。关掉上限时等于可用宽 = 视图宽 − 两侧基础留白 − 两侧 padding。
    private(set) var columnTextWidth: CGFloat = 0

    /// 正在改容器尺寸：改尺寸会回调 `layout()`，挡住重入。
    private var isUpdatingColumn = false

    /// 一套文字能排字的宽度。
    ///
    /// `columnTextWidth` 只在本视图管列宽时才有值（主编辑区）；紧凑模式（AI 气泡）由外部给宽度，
    /// 那时按容器现算。图片的可用宽度靠它算，两种模式走同一条公式。
    var currentLineWidth: CGFloat {
        guard let container = textContainer else { return 0 }
        let padding = container.lineFragmentPadding
        if columnTextWidth > 1 { return columnTextWidth }
        return max(1, container.size.width - padding * 2)
    }

    /// 图片可用宽度（issue #78）：宽表撑开的是文字列，图片不能跟着放大。
    ///
    /// 上界是 34 em 的列宽上限。宽表把这一篇的列撑到两千点时，拿列宽去放图会把一张图铺满屏幕，
    /// 读者要横向滚才能看完一张图；图片按 34 em 缩放就够了。
    var imageColumnWidth: CGFloat {
        min(currentLineWidth, AppearanceSettings.columnCap(bodySize: Double(Theme.bodySize)))
    }

    /// 当前可见视口宽度：有滚动视图时取 clip view 的宽，没有就退回自身 frame。
    ///
    /// 不能直接用 `bounds.width`：宽表把这一篇的 frame 撑开之后，`bounds.width` 就是撑开后的值，
    /// 再拿它判「装不装得下」会永远认为装得下，横滚也就再也关不掉（issue #78）。
    var viewportWidth: CGFloat {
        if let clip = enclosingScrollView?.contentView, clip.bounds.width > 1 {
            return clip.bounds.width
        }
        return bounds.width
    }

    /// 可用宽度变了就叫一声。只在真变了才叫：窗口拖动时 `layout()` 会跑很多轮。
    private var lastImageWidth: CGFloat = 0

    private func notifyImageWidthIfNeeded() {
        let width = InlineImageLayout.maxImageWidth(columnWidth: imageColumnWidth)
        guard abs(width - lastImageWidth) > 1 else { return }
        lastImageWidth = width
        onImageWidthChanged?(width)
    }

    /// 宽表把正文列撑开的硬上限倍数：`34 em × 2.5`（issue #78）。
    ///
    /// 取舍：不给上限时，一个几千字的单元格会把整篇正文撑到几千点 —— 横滚条拖不到头，
    /// 正文行也长到读不下去。超上限的部分仍旧被 `byClipping` 裁掉，与修复前一样「看不见」，
    /// 但只有极端单元格会撞上限，4–6 列的调研表整表都装得下。
    ///
    /// 定义在 `EditorColumnLayout`：精修稿的标题块也按同一份结果算自己的宽度（issue #100）。
    static var wideTableCapFactor: CGFloat { EditorColumnLayout.wideTableCapFactor }

    /// 这一篇里最宽的表格要多宽（issue #78 / #79 P3）。不撑开的三种情形一律返回 0：
    /// 紧凑模式（AI 气泡）、自动高度、用户关掉列宽上限。
    ///
    /// 两种口径：
    /// - 换行表（默认）：列数 × 最小列宽仍超过 `available`（正文列文字宽）时，折行也塞不进去，
    ///   撑开到 `TableWrap.fittingWidth`（上限 34 em × 2.5）并开横滚；4–6 列返回 0，不撑开。
    /// - 旧渲染（`tableWrapEnabled = false`）：按表格自然宽撑开，与改动前一致。
    ///
    /// 表格块走 `EditorStylePlan` 的缓存（按正文原文全等命中），不为量宽度再扫一遍全篇。
    /// 算术在 `EditorColumnLayout`（纯函数，可单测），这里只补「本视图管不管列宽」这一层前提。
    private func wideTableWidth(cap: CGFloat, available: CGFloat) -> CGFloat {
        guard managesColumnWidth, limitsLineWidth else { return 0 }
        let text = textStorage?.string ?? string
        let plan = EditorStylePlan.plan(for: text, maxHeadingLevel: maxHeadingLevel)
        return EditorColumnLayout.wideTableWidth(
            blocks: plan.tables,
            text: text,
            cap: cap,
            availableWidth: available,
            wrapEnabled: tableWrapEnabled,
            escapeMarkers: showsSource ? [] : plan.spans.escapeMarkers
        )
    }

    /// 撑开 / 收回横向滚动与 frame 宽度（issue #78）。
    ///
    /// `autoresizingMask` 是 `.width`：窗口一变（哪怕只是纵向滚动条出现），滚动视图就会把
    /// documentView 的宽度压回可见宽。所以这里每次都自己再算一遍，不能只设一次。
    private func applyHorizontalScroll(
        needsScroll: Bool,
        viewport: CGFloat,
        containerWidth: CGFloat,
        base: CGFloat
    ) {
        if let scroll = enclosingScrollView {
            if scroll.hasHorizontalScroller != needsScroll {
                scroll.hasHorizontalScroller = needsScroll
            }
            // 横滚开着时**不让滚动条自动隐藏**：自动隐藏等于「右边还有内容」没人看得见，
            // 用户就停在半张表上（issue #78 报的就是「内容静默丢失」这件事）。
            let autohide = !needsScroll
            if scroll.autohidesScrollers != autohide {
                scroll.autohidesScrollers = autohide
            }
        }
        if isHorizontallyResizable != needsScroll {
            isHorizontallyResizable = needsScroll
        }
        // 横滚关掉时把偏移收回左缘：切到一篇没有宽表的笔记、或把表格删了之后，
        // 残留的 x 偏移会让正文从中间开始（issue #78）。
        if !needsScroll, let scroll = enclosingScrollView, scroll.contentView.bounds.origin.x != 0 {
            let clip = scroll.contentView
            clip.scroll(to: NSPoint(x: 0, y: clip.bounds.origin.y))
            scroll.reflectScrolledClipView(clip)
        }
        let target = max(1, needsScroll ? containerWidth + base * 2 : viewport)
        if abs(frame.width - target) > 0.5 {
            // 直接改 frame 会再回调 `setFrameSize` → `updateColumnLayout`，靠 `isUpdatingColumn` 挡住重入。
            setFrameSize(NSSize(width: target, height: frame.height))
        }
    }

    /// 重算列宽并横向居中（issue #57），宽表撑开列宽 + 横向滚动（issue #78）。
    ///
    /// 四个量（`padding` = `lineFragmentPadding`，默认 5 pt，容器两侧各吃掉一次）：
    /// - 可见宽 = 滚动视图 clip view 的宽（没有滚动视图时退回自身 frame）
    /// - 文字宽 = max(min(34 em, 可见宽 − 2 × 基础留白 − 2 × padding), 宽表需要宽)
    /// - 容器宽 = 文字宽 + 2 × padding（开启上限时另补 0.5 pt，见下）
    /// - 两侧留白 = max(基础留白, (可见宽 − 容器宽)/2)
    ///
    /// 所以窗口窄到装不下 34 em 时，文字宽退化成可用宽，与关掉上限的行为完全一致。
    /// 宽表需要宽 = min(最宽表格自然宽, 34 em × 2.5)：表格行不能软换行，装不下就只能裁，
    /// 撑开列宽 + 开横向滚动是「一个字符都不丢」的唯一办法。容器比可见宽宽时不再居中
    /// （`side` 封底在基础留白），并把自己的 frame 撑到「容器宽 + 两侧基础留白」。
    /// 0.5 pt 的余量只在上限生效时加：34 个汉字正好 561 pt，浮点相等会让第 34 个字被挤下去
    /// （实测一行只排下 33 个）。关掉上限时不留余量，保证与改动前逐像素一致。
    /// 居中靠左右对称的 `textContainerInset`，容器自身不铺满视图 —— 后面所有拿
    /// `textContainerOrigin` 摆位置的装饰（项目符号、复选框、引用竖线、代码块底色、表格竖线）
    /// 就自动跟着列左缘走。
    func updateColumnLayout() {
        guard managesColumnWidth, !isUpdatingColumn, let container = textContainer, bounds.width > 1 else {
            return
        }
        isUpdatingColumn = true
        defer { isUpdatingColumn = false }
        let previousHeight = frame.height
        let previousOrigin = enclosingScrollView?.contentView.bounds.origin

        let base = baseTextInset.width
        let padding = container.lineFragmentPadding
        let viewport = viewportWidth
        let cap = AppearanceSettings.columnCap(bodySize: Double(Theme.bodySize))
        // 列几何只有一份（issue #100）：精修稿的标题块读同一份算术，标题才压在正文左缘上。
        // 宽表需要宽（issue #78 / #79 P3）：只有主编辑区 + 列宽上限生效时才算，其余三种情形恒为 0。
        // 判据拿正常列宽比：那才是这张表真的能用的文字宽（窗口很宽时可用宽比 34 em 大，
        // 拿可用宽比会把「12 列塞不进 561 pt」漏掉）。
        let normalWidth = EditorColumnLayout.normalTextWidth(
            viewport: viewport,
            baseInset: base,
            lineFragmentPadding: padding,
            cap: cap,
            limitsLineWidth: limitsLineWidth
        )
        let tableWidth = wideTableWidth(cap: cap, available: normalWidth)
        let geometry = EditorColumnLayout.geometry(
            viewport: viewport,
            baseInset: base,
            lineFragmentPadding: padding,
            cap: cap,
            limitsLineWidth: limitsLineWidth,
            wideTableWidth: tableWidth
        )
        let textWidth = geometry.textWidth
        let containerWidth = geometry.containerWidth
        let side = geometry.sideInset
        let inset = NSSize(width: side, height: baseTextInset.height)
        let needsScroll = geometry.needsHorizontalScroll
        reportViewportWidth(viewport)

        let widthChanged = abs(containerWidth - container.containerSize.width) > 0.5
        let insetChanged = abs(textContainerInset.width - side) > 0.5
            || abs(textContainerInset.height - inset.height) > 0.5
        // 文字宽是无条件算出来的真值，即使容器已经是这个宽（`NSTextView` 自己跟随时也可能恰好相等）。
        let textWidthChanged = abs(textWidth - columnTextWidth) > 0.5
        if textWidthChanged { onColumnWidthChanged?(textWidth) }
        columnTextWidth = textWidth

        #if DEBUG
        if ProcessInfo.processInfo.environment["SILVICS_COLUMN_TRACE"] != nil {
            DebugLog.write("[editor] 列宽=\(Int(textWidth)) 容器宽=\(Int(containerWidth)) 两侧留白=\(Int(side))"
                + " 可见宽=\(Int(viewport)) 宽表=\(Int(tableWidth)) 横滚=\(needsScroll ? "开" : "关")"
                + " 上限=\(limitsLineWidth ? "开" : "关")"
                + " 字号=\(Theme.bodySize) 首行字数=\(firstLineCharacterCount(containerWidth: containerWidth))"
                + " 改=\(widthChanged || insetChanged ? "是" : "否")"
                + " 在窗口=\(window == nil ? "否" : "是")")
        }
        #endif

        // 横滚与 frame 宽不受「容器宽变没变」影响：窗口一变宽，`autoresizingMask` 就把 frame
        // 压回可见宽，必须自己再撑开一次，所以放在早退之前（issue #78）。
        applyHorizontalScroll(
            needsScroll: needsScroll, viewport: viewport, containerWidth: containerWidth, base: base
        )

        guard widthChanged || insetChanged || container.widthTracksTextView else { return }

        // 容器宽自己管，不让它跟随视图：否则下一次 resize 会把列宽重新铺满。
        container.widthTracksTextView = false
        guard widthChanged || insetChanged else { return }
        container.containerSize = NSSize(width: containerWidth, height: .greatestFiniteMagnitude)
        textContainerInset = inset
        if let manager = textLayoutManager {
            manager.invalidateLayout(for: manager.documentRange)
        }
        // 自绘装饰（列表符号、代码块底色、行尾空白标记）都读 `textContainerOrigin` /
        // `columnTextWidth` / `bounds`，三者变了必然落在这里的 `widthChanged || insetChanged` 上，
        // 所以这一个失效点就够。
        needsDisplay = true
        relayoutTodoCheckboxes()
        notifyImageWidthIfNeeded()
        restoreLayoutAfterFullInvalidation(
            previousHeight: previousHeight,
            previousOrigin: previousOrigin,
            evenAtTop: true
        )
    }

    /// 全篇布局失效后重新排完整篇，并把文档高度与滚动位置放回去（issue #122）。
    ///
    /// 为什么需要：TextKit 2 的 `usageBoundsForTextContainer` 在整篇布局失效后先报一个
    /// 偏小很多的估算高度（实测长文 11822 → 4787），`NSTextView` 跟着把 frame 拍小，
    /// `NSClipView` 立刻把滚动位置夹回上方；高亮自绘坐标也按失效布局算到别处。
    /// `ensureLayout` 拿到真实高度后再恢复 `frame` 与 clip 偏移，长文滚动中保存高亮 /
    /// 改窗宽 / 外观重排都不再跳页，装饰仍落在正文对应行。
    ///
    /// 只在原本已经滚出视口（或确实有超出视口的长文）时做，短文本与顶部的普通键入
    /// 不额外触发整篇排版。
    func restoreLayoutAfterFullInvalidation(
        previousHeight: CGFloat,
        previousOrigin: NSPoint?,
        evenAtTop: Bool
    ) {
        guard let manager = textLayoutManager, let scrollView = enclosingScrollView else { return }
        let scrolled = (previousOrigin?.y ?? 0) > 0.5
        let viewportHeight = scrollView.contentView.bounds.height
        guard scrolled || (evenAtTop && previousHeight > viewportHeight + 1) else { return }
        manager.ensureLayout(for: manager.documentRange)
        let contentHeight = manager.usageBoundsForTextContainer.height + textContainerInset.height * 2
        let targetHeight = max(contentHeight, textContainerInset.height * 2 + 1)
        if abs(frame.height - targetHeight) > 0.5 {
            setFrameSize(NSSize(width: frame.width, height: targetHeight))
        }
        guard let origin = previousOrigin else { return }
        let clip = scrollView.contentView
        let maxY = max(0, frame.height - clip.bounds.height)
        let targetY = max(0, min(origin.y, maxY))
        if abs(clip.bounds.origin.y - targetY) > 0.5 {
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: targetY))
            scrollView.reflectScrolledClipView(clip)
        }
    }

    #if DEBUG
    /// 第一段第一个视觉行能排下几个字符。
    ///
    /// 用一套独立的 `NSLayoutManager` 按给定容器宽量，而不是读视图里现成的行片段：
    /// 列宽刚改完时视图的排版还是旧的，读出来是上一个宽度的结果（取证脚本踩过，
    /// 561 pt 的列宽量出 22 字）。这里的量法与「关掉上限后能排多少字」同源，可对账。
    ///
    /// 参数是容器宽（含两侧 `lineFragmentPadding`），省略时用当前容器的实际宽度。
    func firstLineCharacterCount(containerWidth: CGFloat? = nil) -> Int {
        guard let container = textContainer, let storage = textStorage, storage.length > 0 else { return 0 }
        let width = containerWidth ?? container.containerSize.width
        guard width > 1 else { return 0 }
        let ns = storage.string as NSString
        let paragraph = ns.paragraphRange(for: NSRange(location: 0, length: 0))
        let text = ns.substring(with: paragraph)
        guard !text.isEmpty else { return 0 }

        let measured = NSTextStorage(string: text, attributes: [.font: Theme.bodyFont])
        let manager = NSLayoutManager()
        let probe = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        probe.lineFragmentPadding = container.lineFragmentPadding
        manager.addTextContainer(probe)
        measured.addLayoutManager(manager)
        manager.ensureLayout(for: probe)

        var glyphs = NSRange()
        _ = manager.lineFragmentRect(forGlyphAt: 0, effectiveRange: &glyphs)
        return manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil).length
    }
    #endif

    /// 已画出的复选框数量（测试与自检用）。
    var todoCheckboxCount: Int { todoCheckboxes.count }

    /// 已画出的复选框位置，按行首升序。
    var todoCheckboxFrames: [NSRect] {
        todoCheckboxes.keys.sorted().map { todoCheckboxes[$0]!.frame }
    }

    /// 已画出的复选框：行首偏移、勾选态、位置。测试按它对账（issue #49）。
    var todoCheckboxItems: [(location: Int, checked: Bool, frame: NSRect)] {
        todoCheckboxes.keys.sorted().map { key in
            let box = todoCheckboxes[key]!
            return (key, box.isChecked, box.frame)
        }
    }

    // MARK: 待办复选框浮层

    /// 待办行左侧的可点方框。键是行首偏移，位置每次重排。
    private var todoCheckboxes: [Int: TodoCheckbox] = [:]

    /// 悬空任务行行尾的「新建待办」。键也是行首偏移。
    private var newTaskButtons: [Int: NewTaskButton] = [:]

    /// 已画出的「新建待办」数量（测试与取证用）。
    var newTaskButtonCount: Int { newTaskButtons.count }

    private var isLayingOutCheckboxes = false
    private var scrollObserver: NSObjectProtocol?
    /// ⌘ 变化的监听。挂在本进程的事件流上，不依赖第一响应者（issue #8）。
    private var modifierMonitor: Any?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        installScrollObserver()
        installModifierMonitor()
        // 新视图进窗口时按当前 ⌘ 状态把 cursor rect 注册一次。
        window?.invalidateCursorRects(for: self)
        // 自绘插入点（issue #79 P2b）：换窗口要重挂 key / 滚动的观察者。
        observeTableCaretEnvironment()
        refreshTableCaretState()
    }

    deinit {
        if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
        if let modifierMonitor { NSEvent.removeMonitor(modifierMonitor) }
        tearDownTableCaret()
    }

    /// 监听 ⌘ 的按下与松开。
    ///
    /// 为什么不用 `flagsChanged`：它只投给第一响应者。换笔记时
    /// `NoteEditorView(...).id(note.id)` 会把整块视图换新，新视图不一定拿到焦点，
    /// 于是「悬停在引用上按 ⌘」就没有反应。窗口级监听不受焦点影响。
    private func installModifierMonitor() {
        if let modifierMonitor {
            NSEvent.removeMonitor(modifierMonitor)
            self.modifierMonitor = nil
        }
        guard window != nil else { return }
        modifierMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.refreshCursorForModifiers(event.modifierFlags)
            return event
        }
    }

    /// 滚动时重新定位方框。`NSTextView` 是滚动视图的 documentView，
    /// 自己不动，是 clipView 的 bounds 在变，所以监听 clipView。
    private func installScrollObserver() {
        if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
        scrollObserver = nil
        guard let clip = enclosingScrollView?.contentView else { return }
        clip.postsBoundsChangedNotifications = true
        scrollObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: clip,
            queue: .main
        ) { [weak self] _ in
            self?.relayoutTodoCheckboxes()
        }
    }

    override func layout() {
        super.layout()
        updateColumnLayout()
        relayoutTodoCheckboxes()
        notifyImageWidthIfNeeded()
    }

    /// 宽度一变就重算列宽（issue #57）。
    ///
    /// 靠这个而不是只靠 `layout()`：`NSTextView` 是滚动视图的 documentView，宽度由滚动视图的
    /// autoresizing 直接设 frame 得来，不保证每次都走一轮 `layout()`。
    override func setFrameSize(_ newSize: NSSize) {
        let oldSize = frame.size
        super.setFrameSize(newSize)
        updateColumnLayout()
        // 紧凑模式（AI 气泡）不动列宽，宽度由外部 frame 直接给，也要跟得上。
        notifyImageWidthIfNeeded()
        if oldSize != newSize, annotationInteractionEnabled, !annotationMarks.isEmpty {
            refreshAnnotationToolTips()
        }
    }

    /// 按第一视觉行的位置重排复选框：可见范围内才建控件。
    ///
    /// 前置条件：`listMarkers` 必须来自当前正文。组字期间正文一变、偏移就作废，
    /// 此时按偏移量位置会把别的行的复选框画到组字这一行，勾选态也跟着取错（issue #49）。
    private func relayoutTodoCheckboxes() {
        guard !isLayingOutCheckboxes else { return }
        guard listMarkersMatchCurrentText else { return }
        isLayingOutCheckboxes = true
        defer { isLayingOutCheckboxes = false }

        let wanted = showsSource ? [] : ListLayout.checkboxTodos(listMarkers, caretParagraph: caretParagraph)
        let taskRowAt = taskRowByLocation
        let visible = visibleRect.insetBy(dx: 0, dy: -60)
        var keep: Set<Int> = []

        for marker in wanted {
            guard let frame = firstLineFrame(forCharacterAt: marker.markerRange.location) else { continue }
            let box = ListLayout.checkboxFrame(
                bodyLeft: textContainerOrigin.x + frame.minX,
                lineMinY: textContainerOrigin.y + frame.minY,
                lineHeight: frame.height
            )
            guard box.intersects(visible) else { continue }
            keep.insert(marker.markerRange.location)

            let checkbox = todoCheckboxes[marker.markerRange.location]
                ?? makeTodoCheckbox(at: marker.markerRange.location)
            checkbox.lineLocation = marker.markerRange.location
            // 任务行的图形取任务状态，不取正文方括号（§6.3）；行内待办仍看方括号。
            if let row = taskRowAt[marker.markerRange.location] {
                applyTaskAppearance(row, to: checkbox)
            } else {
                checkbox.status = nil
                checkbox.isChecked = marker.kind == .todo(checked: true)
                checkbox.toolTip = nil
            }
            if checkbox.frame != box { checkbox.frame = box }
        }

        // issue #97：没有复选框前缀的任务引用行（`- [[X]]` / `[[X]]`）也要行首图形。
        // 它们不在 `listMarkers` 里，所以单独排一遍；位置与列表复选框同一套算法。
        if !showsSource {
            for (location, row) in taskRowAt where row.form != .checkbox {
                guard !keep.contains(location),
                      let frame = firstLineFrame(forCharacterAt: location) else { continue }
                let box = ListLayout.checkboxFrame(
                    bodyLeft: textContainerOrigin.x + frame.minX,
                    lineMinY: textContainerOrigin.y + frame.minY,
                    lineHeight: frame.height
                )
                guard box.intersects(visible) else { continue }
                keep.insert(location)

                let checkbox = todoCheckboxes[location] ?? makeTodoCheckbox(at: location)
                checkbox.lineLocation = location
                applyTaskAppearance(row, to: checkbox)
                if checkbox.frame != box { checkbox.frame = box }
            }
        }

        for (key, checkbox) in todoCheckboxes where !keep.contains(key) {
            checkbox.removeFromSuperview()
            todoCheckboxes.removeValue(forKey: key)
        }

        relayoutNewTaskButtons(rows: taskRowAt, wanted: wanted, visible: visible)
    }

    /// 任务行的行首图形：只有 `todo` / `done` 画方框，其余四个状态画 emoji（`TodoCheckbox.status`）。
    private func applyTaskAppearance(_ row: TaskRowRef, to checkbox: TodoCheckbox) {
        checkbox.status = row.status
        checkbox.isChecked = row.status == .done
        checkbox.toolTip = row.status == .cancel ? "已取消，先在详情里改状态" : nil
    }

    /// 悬空任务行行尾的「新建待办」：位置跟链接文字的末段走，可见范围内才建控件。
    ///
    /// 与复选框同一批行（`wanted`）：光标段落与源码态都不挂——光标一进这一行就露源码，
    /// 那时按钮会压在原文上。
    private func relayoutNewTaskButtons(
        rows: [Int: TaskRowRef],
        wanted: [ListMarker],
        visible: NSRect
    ) {
        let size = NewTaskButton.measuredSize
        var keep: Set<Int> = []
        for marker in wanted {
            let location = marker.markerRange.location
            // 已解析到待办的行不挂：这一行已经有复选框。
            guard let row = rows[location], row.isDangling else { continue }
            guard let text = lastSegmentFrame(for: row.linkRange) else { continue }
            // 长标题会把入口顶出正文区：宁可贴到右缘，也不要让它看不见。
            let x = min(text.maxX + ListLayout.markerGap, max(text.minX, bounds.width - size.width - 4))
            let box = NSRect(x: x, y: text.midY - size.height / 2, width: size.width, height: size.height)
            guard box.intersects(visible) else { continue }
            keep.insert(location)

            let button = newTaskButtons[location] ?? makeNewTaskButton(at: location)
            button.targetTitle = row.target
            button.setAccessibilityLabel("\(NewTaskButton.title)《\(row.target)》")
            if button.frame != box { button.frame = box }
        }

        for (key, button) in newTaskButtons where !keep.contains(key) {
            button.removeFromSuperview()
            newTaskButtons.removeValue(forKey: key)
        }
    }

    private func makeNewTaskButton(at lineLocation: Int) -> NewTaskButton {
        let button = NewTaskButton()
        button.lineLocation = lineLocation
        button.target = self
        button.action = #selector(newTaskButtonClicked(_:))
        addSubview(button)
        newTaskButtons[lineLocation] = button
        return button
    }

    @objc private func newTaskButtonClicked(_ sender: NewTaskButton) {
        guard isEditable, let row = taskRowByLocation[sender.lineLocation], row.isDangling else { return }
        onNewTask?(row.target)
    }

    /// 一个区间最后一个视觉片段的矩形（视图坐标，已含 `textContainerOrigin`）。
    /// 行尾的「新建待办」与状态文字按它定位：软换行时挂在最后一个片段后面。
    func lastSegmentFrame(for range: NSRange) -> NSRect? {
        guard let manager = textLayoutManager,
              let storage = textStorage, storage.length > 0,
              range.length > 0, range.location >= 0,
              NSMaxRange(range) <= storage.length else { return nil }
        let document = manager.documentRange
        guard let start = manager.location(document.location, offsetBy: range.location),
              let end = manager.location(start, offsetBy: range.length),
              let textRange = NSTextRange(location: start, end: end) else { return nil }
        manager.ensureLayout(for: textRange)
        var last: NSRect?
        manager.enumerateTextSegments(in: textRange, type: .standard, options: []) { _, frame, _, _ in
            if last == nil || frame.maxY > last!.maxY { last = frame }
            return true
        }
        guard let frame = last else { return nil }
        return frame.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
    }

    private func makeTodoCheckbox(at lineLocation: Int) -> TodoCheckbox {
        let checkbox = TodoCheckbox()
        checkbox.lineLocation = lineLocation
        checkbox.target = self
        checkbox.action = #selector(todoCheckboxClicked(_:))
        addSubview(checkbox)
        todoCheckboxes[lineLocation] = checkbox
        return checkbox
    }

    @objc private func todoCheckboxClicked(_ sender: TodoCheckbox) {
        toggleTodo(at: sender.lineLocation)
    }

    /// 勾选 / 取消勾选。两种行为，先看这一行是不是任务行（§6.4）：
    ///
    /// - 任务行：正文一个字节不改，也不调 `shouldChangeText`，只回一个状态动作。
    /// - 行内待办：改正文的 `[ ]` ↔ `[x]`，走 `shouldChangeText` + `didChangeText`，可撤销（S39）。
    @discardableResult
    func toggleTodo(at location: Int) -> Bool {
        guard isEditable else { return false }
        guard let storage = textStorage else { return false }
        if let row = taskRowByLocation[location] {
            // 悬空行没任务可写，`cancel` 要先在详情里改状态：两种都是「这次不写」。
            guard let next = row.checkboxToggleStatus, let taskId = row.taskId else { return false }
            onTaskToggle?(taskId, next)
            return true
        }
        guard let range = MarkdownStyler.todoCheckRange(in: string, at: location) else { return false }
        let current = (string as NSString).substring(with: range)
        let next = (current == "x" || current == "X") ? " " : "x"
        guard shouldChangeText(in: range, replacementString: next) else { return false }
        storage.replaceCharacters(in: range, with: next)
        didChangeText()
        // 自己先把标记表刷新一遍：勾完立刻换勾选外观，不依赖外部是否重排。
        // `didChangeText` 之后 Coordinator 还会整体 restyle 一次，这次只是让浮层不等它。
        setListMarkers(MarkdownStyler.listMarkers(in: string), parsedFrom: string)
        return true
    }

    // MARK: 转为待办（§6.5）

    /// 插入点所在的行号（从 0 开始）。与 `JournalTodos.Item.lineIndex` 同一口径：
    /// 按 `\n` 分行，不认软换行。
    var caretLineIndex: Int { lineIndex(atCharacter: selectedRange().location) }

    /// 行号 → 行内待办的文字。
    ///
    /// 口径就是 `JournalTodos.items`（与融合、侧栏计数同一份行解析），扣掉两类不算的：
    /// 围栏代码块里的、已经是任务行的（含悬空行）——后者再转一次就会变 `[[[[]] ]]`。
    private var inlineTodoLines: [Int: String] {
        let taskLines = taskRowsMatchCurrentText ? Set(taskRows.map(\.lineIndex)) : []
        var out: [Int: String] = [:]
        for item in JournalTodos.items(in: string, skippingLines: taskLines) {
            out[item.lineIndex] = item.text
        }
        return out
    }

    /// 这一行能不能「转为待办」。
    func isConvertibleTodoLine(_ lineIndex: Int) -> Bool {
        inlineTodoLines[lineIndex] != nil
    }

    /// 光标所在行能不能「转为待办」。菜单项可用状态与动作都看它。
    var canConvertTodoAtCaret: Bool { isConvertibleTodoLine(caretLineIndex) }

    /// 「转为待办」：把插入点所在行的行内待办转成待办。菜单与右键菜单共用这一条。
    ///
    /// 正文不改写：只报行号，建待办与换正文都在上层（`AppState` → `repo.convertInlineTodos`），
    /// 换完的正文走 `applyExternalText`（§6.5）。
    @objc func convertTodoToTask(_ sender: Any?) {
        guard isEditable, canConvertTodoAtCaret else { return }
        onConvertTodoToTask?(caretLineIndex)
    }

    /// 右键菜单的「转为待办」：右键不动插入点，行号在 `representedObject` 里。
    @objc private func convertTodoToTaskAtLine(_ sender: NSMenuItem) {
        guard isEditable, let line = sender.representedObject as? Int,
              isConvertibleTodoLine(line) else { return }
        onConvertTodoToTask?(line)
    }

    /// 右键菜单（issue #121）：批注查看/编辑、仅高亮、添加批注（就地写）、重新关联、转为待办。
    ///
    /// 链接与表格在 `mouseDown` 里先处理，这里只补菜单项；只读视图也能查看/批注。
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event)
        guard let menu else { return menu }
        let point = convert(event.locationInWindow, from: nil)
        var insertAt = 0

        if annotationInteractionEnabled {
            var marks = annotationMarks(atContent: point)
            if marks.isEmpty { marks = annotationMarks(atMarker: point) }
            contextAnnotationMarks = marks
            if !marks.isEmpty {
                let viewTitle = marks.count > 1 ? "查看 \(marks.count) 条批注" : "查看批注"
                let viewItem = NSMenuItem(
                    title: viewTitle,
                    action: #selector(openAnnotationFromMenu(_:)),
                    keyEquivalent: ""
                )
                viewItem.target = self
                menu.insertItem(viewItem, at: insertAt)
                insertAt += 1
                if marks.count == 1 {
                    let mark = marks[0]
                    let edit = NSMenuItem(
                        title: mark.isPureHighlight ? "编辑高亮…" : "编辑批注…",
                        action: #selector(editAnnotationFromMenu(_:)),
                        keyEquivalent: ""
                    )
                    edit.target = self
                    edit.isEnabled = onEditAnnotation != nil
                    menu.insertItem(edit, at: insertAt)
                    insertAt += 1
                    let open = NSMenuItem(
                        title: "独立打开\(mark.isPureHighlight ? "高亮" : "批注")",
                        action: #selector(openAnnotationFromMenuAction(_:)),
                        keyEquivalent: ""
                    )
                    open.target = self
                    open.isEnabled = onOpenAnnotation != nil
                    menu.insertItem(open, at: insertAt)
                    insertAt += 1
                }
                menu.insertItem(.separator(), at: insertAt)
                insertAt += 1
            }
        }

        if isSelectable, canHighlightSelection || canAddAnnotationFromSelection {
            if canHighlightSelection {
                let highlight = NSMenuItem(
                    title: "高亮所选",
                    action: #selector(highlightSelection(_:)),
                    keyEquivalent: ""
                )
                highlight.target = self
                menu.insertItem(highlight, at: insertAt)
                insertAt += 1
            }
            if canAddAnnotationFromSelection {
                let annotation = NSMenuItem(
                    title: "添加批注…",
                    action: #selector(addAnnotation(_:)),
                    keyEquivalent: ""
                )
                annotation.target = self
                menu.insertItem(annotation, at: insertAt)
                insertAt += 1
            }
            menu.insertItem(.separator(), at: insertAt)
            insertAt += 1
        }

        if annotationInteractionEnabled, hasAnnotatableSelection, !annotationPendingItems.isEmpty {
            let parent = NSMenuItem(title: "重新关联批注", action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: "重新关联批注")
            for item in annotationPendingItems {
                let child = NSMenuItem(
                    title: "重新关联到「\(item.title.isEmpty ? "批注" : item.title)」",
                    action: #selector(relinkAnnotationFromMenu(_:)),
                    keyEquivalent: ""
                )
                child.target = self
                child.representedObject = item.id
                child.isEnabled = onRelinkAnnotation != nil
                submenu.addItem(child)
            }
            parent.submenu = submenu
            menu.insertItem(parent, at: insertAt)
            insertAt += 1
            menu.insertItem(.separator(), at: insertAt)
            insertAt += 1
        }

        guard isEditable else { return menu }
        let index = characterIndexForInsertion(at: point)
        let item = NSMenuItem(
            title: "转为待办",
            action: #selector(convertTodoToTaskAtLine(_:)),
            keyEquivalent: ""
        )
        item.target = self
        item.representedObject = index == NSNotFound ? nil : lineIndex(atCharacter: index)
        menu.insertItem(item, at: insertAt)
        menu.insertItem(.separator(), at: insertAt + 1)
        return menu
    }

    @objc private func openAnnotationFromMenu(_ sender: Any?) {
        guard !contextAnnotationMarks.isEmpty else { return }
        onOpenAnnotationMarks?(contextAnnotationMarks)
    }

    @objc private func editAnnotationFromMenu(_ sender: Any?) {
        guard let mark = contextAnnotationMarks.first else { return }
        onEditAnnotation?(mark)
    }

    @objc private func openAnnotationFromMenuAction(_ sender: Any?) {
        guard let mark = contextAnnotationMarks.first else { return }
        onOpenAnnotation?(mark.id)
    }

    @objc private func relinkAnnotationFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        _ = performAnnotationRelink(annotationId: id)
    }

    /// 选区非空就能加批注（纯空白也不行）。
    var canAddAnnotationFromSelection: Bool {
        guard onAddAnnotation != nil, isSelectable else { return false }
        let range = selectedRange()
        guard range.length > 0 else { return false }
        let ns = string as NSString
        guard NSMaxRange(range) <= ns.length else { return false }
        return !ns.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 「添加批注…」菜单项（主菜单与右键菜单同一个动作）。
    ///
    /// 菜单项可用时只检查有选区；真点下去（主菜单不经过右键菜单那套校验）也交给
    /// `AppState` 统一提示「先在正文里选中一段文字」，不静默失败。
    @objc func addAnnotation(_ sender: Any?) {
        guard isSelectable else { return }
        onAddAnnotation?()
    }

    /// 字符偏移 → 行号。右键命中的那一行可能不是插入点所在行。
    private func lineIndex(atCharacter location: Int) -> Int {
        let ns = string as NSString
        let clamped = min(max(0, location), ns.length)
        var line = 0
        var index = 0
        while index < clamped {
            if ns.character(at: index) == 0x0A { line += 1 }
            index += 1
        }
        return line
    }

    // MARK: 列表与引用的自绘

    /// 一个段落第一视觉行在容器坐标里的 frame。
    private func firstLineFrame(forCharacterAt index: Int) -> NSRect? {
        guard let manager = textLayoutManager,
              let storage = textStorage, storage.length > 0 else { return nil }
        let ns = string as NSString
        let clamped = min(max(0, index), ns.length - 1)
        let paragraph = ns.paragraphRange(for: NSRange(location: clamped, length: 0))
        let document = manager.documentRange
        guard let start = manager.location(document.location, offsetBy: paragraph.location),
              let end = manager.location(start, offsetBy: paragraph.length),
              let range = NSTextRange(location: start, end: end) else { return nil }
        manager.ensureLayout(for: range)
        var top: NSRect?
        manager.enumerateTextSegments(in: range, type: .standard, options: []) { _, frame, _, _ in
            if top == nil || frame.minY < top!.minY { top = frame }
            return true
        }
        return top
    }

    /// 全部视觉行在容器坐标里的纵向范围（引用竖线用）。
    private func verticalExtent(of range: NSRange) -> (top: CGFloat, bottom: CGFloat)? {
        guard let manager = textLayoutManager, let storage = textStorage,
              storage.length > 0, range.length > 0 else { return nil }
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

    /// 项目符号、有序序号、引用竖线。
    private func drawListDecorations() {
        guard !showsSource, textStorage?.length ?? 0 > 0 else { return }
        let origin = textContainerOrigin
        let visible = visibleRect

        for mark in quoteMarks {
            guard let extent = verticalExtent(of: mark.blockRange) else { continue }
            // 竖线挂在正文左缘左侧：第 1 级与标题同左缘，深一级跟着缩进走（issue #50）。
            let textLeft = origin.x + 5 + ListLayout.offset(level: mark.level)
            let bar = NSRect(
                x: textLeft - QuoteLayout.barInset,
                y: origin.y + extent.top + 1,
                width: QuoteLayout.barWidth,
                height: max(0, extent.bottom - extent.top - 2)
            )
            guard bar.intersects(visible) else { continue }
            Theme.quoteBar.setFill()
            NSBezierPath(roundedRect: bar, xRadius: 1, yRadius: 1).fill()
        }

        // 任务引用行的行首图形占的是同一格：`- [[X]]` 的项目符号不再画，否则两个标记叠在一起（issue #97）。
        for marker in ListLayout.markersToDraw(listMarkers, taskRowLocations: Set(taskRowByLocation.keys)) {
            guard let frame = firstLineFrame(forCharacterAt: marker.markerRange.location) else { continue }
            let box = frame.offsetBy(dx: origin.x, dy: origin.y)
            guard box.intersects(visible) else { continue }
            switch marker.kind {
            case .unordered:
                drawBullet(level: marker.level, box: box)
            case .ordered(let number):
                drawOrderedNumber(number, box: box)
            case .todo:
                break // 复选框是 NSButton 浮层
            }
        }
    }

    /// 项目符号。按层级换形状：一级实心圆、二级空心圆、三级小方块（issue #50）。
    ///
    /// 位置由 `ListLayout.bulletFrame` 算：右缘与序号、复选框共线（issue #58 E2）。
    private func drawBullet(level: Int, box: NSRect) {
        let frame = ListLayout.bulletFrame(bodyLeft: box.minX, lineMidY: box.midY)
        let x = frame.midX
        let y = frame.midY
        Theme.secondaryText.setFill()
        switch level {
        case 1:
            NSBezierPath(ovalIn: frame).fill()
        case 2:
            let ring = NSBezierPath(ovalIn: frame)
            ring.lineWidth = 1
            ring.stroke()
        default:
            let side: CGFloat = 4
            NSBezierPath(rect: NSRect(
                x: x - side / 2, y: y - side / 2, width: side, height: side
            )).fill()
        }
    }

    /// 有序列表的序号。**用原文序号，不重排**（S38）。
    ///
    /// 序号按**右缘**对齐到标记列：`1.` 与 `10.` 位数不同也不会把正文推走（issue #58 E2）。
    private func drawOrderedNumber(_ number: Int, box: NSRect) {
        let label = ListLayout.orderedNumberLabel(number)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: ListLayout.orderedNumberFont(),
            .foregroundColor: Theme.secondaryText,
        ]
        let rect = ListLayout.orderedNumberFrame(
            textWidth: label.size.width,
            textHeight: label.size.height,
            bodyLeft: box.minX,
            lineMidY: box.midY
        )
        label.text.draw(in: rect, withAttributes: attributes)
    }

    /// 批注高亮（issue #120）：按锚点区间在正文背后画一条淡底色，左缘压 2 pt 主题色标记。
    ///
    /// 底色是主题色混纸面的实色（`Tokens.annotationHighlightNSColor`），左缘标记用主题色本身
    /// （对纸面 ≥ 3∶1）。失锚的批注不在 `annotationRanges` 里，不画；组字期间该区间为空，也不画。
    private func drawAnnotationHighlights(in rect: NSRect) {
        guard !annotationMarks.isEmpty, let storage = textStorage, storage.length > 0 else { return }
        let visible = visibleRect
        let fill = Tokens.annotationHighlightNSColor
        let barColor = Tokens.annotationAccentBarNSColor
        var fills: [NSRect] = []
        var bars: [NSRect] = []
        for mark in annotationMarks {
            for box in annotationSegmentRects(for: mark.range) {
                let fillRect = NSRect(
                    x: box.minX - 1,
                    y: box.minY + 1,
                    width: box.width + 2,
                    height: max(1, box.height - 2)
                )
                guard fillRect.intersects(visible) else { continue }
                fills.append(fillRect)
                // 纯高亮只有底色，有文字的批注另加左缘 2 pt 标记：两者可区分且不新增语义色。
                if !mark.isPureHighlight {
                    bars.append(NSRect(x: fillRect.minX, y: fillRect.minY, width: 2, height: fillRect.height))
                }
            }
        }
        guard !fills.isEmpty else { return }
        fill.setFill()
        for rect in fills {
            NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3).fill()
        }
        barColor.setFill()
        for rect in bars {
            NSBezierPath(rect: rect).fill()
        }
    }

    /// 代码块整块底色。
    ///
    /// 为什么不用 `.backgroundColor`：本视图是 TextKit 2（`usingTextLayoutManager: true`），
    /// 段落属性里的背景只按字形游程上色，于是每行只得到一条与文字等宽的浅灰条，
    /// 行首缩进与不可见的反引号变成一个个短灰块，行与行之间断开（H01 视觉判据不通过）。
    /// 这里按块自绘：横向铺满整个文本列，纵向从首行顶到最后一行底，中间不留缝。
    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        drawHorizontalOverflowHint(in: rect)
        drawAnnotationHighlights(in: rect)
        drawCodeBlockBackgrounds()
        drawThematicBreakRules()
        drawInlineCodeBackgrounds()
        drawTableGrid()
        drawWrappedTables()
        drawInlineImages()
        drawListDecorations()
        drawTrailingWhitespace(in: rect)
    }

    /// 行尾空白标记（issue #80）：插入点那一行的行尾空格 / 制表符 / 全角空格。
    ///
    /// 几何全在 `trailingWhitespaceDotFrames` 里算，这里只负责上色与画形状：
    /// 普通空白画半径 1.5 pt 的实心圆（直径 3 pt，小于空格推进宽，相邻圆点之间留缝），
    /// 制表符与全角空格同形状但用深一档的颜色，
    /// 硬换行（行尾正好 2 个空格）画一个 `↵`。
    private func drawTrailingWhitespace(in rect: NSRect) {
        let dots = trailingWhitespaceDotFrames
        guard !dots.isEmpty else { return }
        for dot in dots {
            guard dot.rect.intersects(rect) else { continue }
            let color = dot.strong ? Theme.trailingSpaceMarkStrong : Theme.trailingSpaceMark
            switch dot.kind {
            case .hardBreak:
                let symbol = NSAttributedString(string: "\u{21B5}", attributes: [
                    .font: NSFont.systemFont(ofSize: 11),
                    .foregroundColor: color,
                ])
                let size = symbol.size()
                symbol.draw(at: NSPoint(
                    x: dot.rect.midX - size.width / 2,
                    y: dot.rect.midY - size.height / 2
                ))
            case .redundant:
                color.setFill()
                NSBezierPath(ovalIn: dot.rect).fill()
            }
        }
    }

    /// 横向还有内容没露出来时，在**视口**右缘画的渐隐阴影（issue #78）。
    ///
    /// 为什么不靠系统的横向滚动条：macOS 默认「滚动时才显示滚动条」，宽表撑开正文列之后
    /// 首屏看不出右边还有一整列——这正是 issue 报的「内容静默丢失」那种感觉。
    /// 这里自绘一条贴视口右缘的阴影，不依赖用户的滚动条偏好，也不需要改系统滚动条样式。
    ///
    /// 坐标取 `visibleRect`（document view 坐标）：横向滚动时它跟着变，阴影才会钉在视口右缘，
    /// 而不是跟着正文一起滑走。滚到最右边（没有更多内容）时不画。
    var horizontalOverflowRect: NSRect? {
        guard isHorizontallyResizable, bounds.width > 1 else { return nil }
        let visible = visibleRect
        guard visible.maxX < bounds.width - 1 else { return nil }
        let width: CGFloat = 18
        return NSRect(x: visible.maxX - width, y: visible.minY, width: width, height: visible.height)
    }

    private func drawHorizontalOverflowHint(in rect: NSRect) {
        guard let hint = horizontalOverflowRect?.intersection(rect), !hint.isEmpty else { return }
        let clear = Theme.tableBorder.withAlphaComponent(0)
        NSGradient(starting: clear, ending: Theme.tableBorder.withAlphaComponent(0.55))?
            .draw(in: hint, angle: 0)
    }

    /// 行内代码的底色。
    ///
    /// 为什么不写 `.backgroundColor`：与代码块同理（见 `drawCodeBlockBackgrounds`），
    /// 属性只能按字形游程上色 —— 软换行时行尾 / 行首各画一条，中间断开，
    /// 而且紧贴字形没有内边距，中文看起来像被括进框里（issue #60 D18）。
    /// 这里按 `inlineCodeRanges` 自绘：一段文字每个视觉行一个矩形，左右上下各加 `inlineCodePadding`，
    /// 软换行处两个矩形会相接，看起来仍是一整块。
    private func drawInlineCodeBackgrounds() {
        guard !showsSource, !inlineCodeRanges.isEmpty else { return }
        let boxes = inlineCodeBackgroundBoxes()
        guard !boxes.isEmpty else { return }
        Theme.codeBackground.setFill()
        for box in boxes {
            NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3).fill()
        }
    }

    /// 行内代码的底色矩形（文本容器坐标，已含 `textContainerOrigin`）。
    ///
    /// 一个区间按**视觉行**拆成多条：`enumerateTextSegments` 一次给一行。
    /// 上下各膨胀 `inlineCodePadding`，相邻两行才能接上（容器里的行距是 3 pt）。
    func inlineCodeBackgroundBoxes() -> [NSRect] {
        guard !inlineCodeRanges.isEmpty,
              let manager = textLayoutManager,
              let storage = textStorage, storage.length > 0 else { return [] }
        let origin = textContainerOrigin
        let visible = visibleRect.insetBy(dx: 0, dy: -40)
        let document = manager.documentRange
        let padding = Theme.inlineCodePadding
        var boxes: [NSRect] = []
        for range in inlineCodeRanges {
            guard range.length > 0, range.location + range.length <= storage.length,
                  let start = manager.location(document.location, offsetBy: range.location),
                  let end = manager.location(start, offsetBy: range.length),
                  let textRange = NSTextRange(location: start, end: end) else { continue }
            manager.ensureLayout(for: textRange)
            // 一个区间按**视觉行**拆：`enumerateTextSegments` 一次给一行。
            var lines: [(top: CGFloat, bottom: CGFloat, left: CGFloat, right: CGFloat)] = []
            manager.enumerateTextSegments(in: textRange, type: .standard, options: []) { _, frame, _, _ in
                lines.append((frame.minY, frame.maxY, frame.minX, frame.maxX))
                return true
            }
            lines.sort { $0.top < $1.top }
            for (index, line) in lines.enumerated() {
                // 纵向：单行上下各 `padding`；软换行时相邻两条在行间中线相接，
                // 既不断开，也不会把底色盖到邻行上（行距会随外观变，不能写死膨胀量）。
                var top = line.top - padding
                var bottom = line.bottom + padding
                if index > 0 {
                    top = (lines[index - 1].bottom + line.top) / 2
                }
                if index + 1 < lines.count {
                    bottom = (line.bottom + lines[index + 1].top) / 2
                }
                let box = NSRect(
                    x: origin.x + line.left - padding,
                    y: origin.y + top,
                    width: (line.right - line.left) + 2 * padding,
                    height: bottom - top
                )
                if box.intersects(visible) { boxes.append(box) }
            }
        }
        return boxes
    }

    /// 独占一段的本地图片：等比缩放画进该段的矩形，圆角裁一下。
    ///
    /// 为什么在 `drawBackground` 里画：这一行的字符全被压到 ≈ 0 宽（标记与 alt 都压了），
    /// 文字层没什么可画的，图片画在它下面就行。位置与行高出自同一个
    /// `InlineImageLayout.imageRect(in:displaySize:)`，不考虑另算一套。
    private func drawInlineImages() {
        guard !showsSource, !imageParagraphs.isEmpty else { return }
        let origin = textContainerOrigin
        let visible = visibleRect.insetBy(dx: 0, dy: -80)
        let scale = window?.backingScaleFactor ?? 2
        for paragraph in imageParagraphs {
            guard let line = firstLineFrame(forCharacterAt: paragraph.paragraphRange.location) else { continue }
            let box = InlineImageLayout.imageRect(
                in: line.offsetBy(dx: origin.x, dy: origin.y),
                displaySize: paragraph.displaySize
            )
            guard box.intersects(visible) else { continue }
            guard let image = InlineImageStore.shared.image(for: paragraph, scale: scale) else {
                // 文件在、解码不成（损坏 / 不是真图片）：画一块淡底占位，不闪、不弹错。
                Theme.codeBackground.setFill()
                NSBezierPath(
                    roundedRect: box, xRadius: InlineImageLayout.cornerRadius, yRadius: InlineImageLayout.cornerRadius
                ).fill()
                continue
            }
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(
                roundedRect: box, xRadius: InlineImageLayout.cornerRadius, yRadius: InlineImageLayout.cornerRadius
            ).addClip()
            // `respectFlipped: true`：文本视图是 flipped 的坐标（原点左上），不显式声明的话
            // 图片会上下颠倒（实测第一版截图里尺寸标注全是倒的）。
            image.draw(
                in: box,
                from: .zero,
                operation: .sourceOver,
                fraction: 1,
                respectFlipped: true,
                hints: nil
            )
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    /// 分隔符行的通栏细线（issue #71）。
    ///
    /// 为什么不画 `.strikethroughStyle` 或 `.underline`：那两个只贴字形跑，
    /// `---` 三个符号被透明后什么都不剩；这里按行自绘 —— 从正文列左缘画到
    /// 「左缘 + `currentLineWidth`」，与正文列等宽，不铺满整块视图（视图两侧还有留白）。
    /// y 取行的纵向中点：行高 16 pt 是给这条线 + 上下呼吸用的。
    private func drawThematicBreakRules() {
        let rects = thematicBreakRuleRects()
        guard !rects.isEmpty else { return }
        let visible = visibleRect
        Theme.divider.setStroke()
        for line in rects {
            guard line.intersects(visible) else { continue }
            // 整数 y + 1 pt 线宽：2x 屏上正好落在像素行上，不模糊。
            let y = line.midY.rounded()
            let path = NSBezierPath()
            path.move(to: NSPoint(x: line.minX, y: y))
            path.line(to: NSPoint(x: line.maxX, y: y))
            path.lineWidth = 1
            path.stroke()
        }
    }

    /// 每条分隔线细线的矩形（文本容器坐标，已含 `textContainerOrigin`）。
    ///
    /// 自绘与测试共用同一份几何：左缘对齐正文列、宽度等于正文列宽、y 取整行的纵向中点。
    /// 与 `codeBlockBackgroundBoxes` 同一套写法。
    func thematicBreakRuleRects() -> [NSRect] {
        guard !showsSource, !thematicBreakRanges.isEmpty else { return [] }
        let origin = textContainerOrigin
        let padding = textContainer?.lineFragmentPadding ?? 5
        let left = origin.x + padding
        let width = currentLineWidth
        guard width > 0 else { return [] }
        var out: [NSRect] = []
        for range in thematicBreakRanges {
            guard let extent = verticalExtent(of: range) else { continue }
            out.append(NSRect(x: left, y: origin.y + (extent.top + extent.bottom) / 2 - 0.5, width: width, height: 1))
        }
        return out
    }

    private func drawCodeBlockBackgrounds() {
        debugCodeBlockLayoutCount = 0
        let boxes = codeBlockBackgroundBoxes(within: laidOutCharacterRange)
        guard !boxes.isEmpty else { return }
        Theme.codeBackground.setFill()
        for box in boxes {
            NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6).fill()
        }
    }

    /// 每个代码块的底色矩形（文本容器坐标，已含 `textContainerOrigin`）。
    ///
    /// 上下各想要 `Theme.codeBlockBackgroundInset` 的呼吸，但**不能吃掉相邻行的位置**：
    /// 块本身的段间距归 `applyFenceLines` 管，这里只把膨胀夹到实际可用的间隙里，
    /// 相邻两块才会留出 `codeBlockMinimumClearance` 的空隙、不再叠在一起（issue #60 D01–D03）。
    func codeBlockBackgroundBoxes(within laidOut: NSRange? = nil) -> [NSRect] {
        guard !codeBlockRanges.isEmpty,
              let manager = textLayoutManager,
              let container = textContainer,
              let storage = textStorage, storage.length > 0 else { return [] }

        let origin = textContainerOrigin
        let left = origin.x
        let width = container.size.width
        guard width > 0 else { return [] }

        let document = manager.documentRange
        var boxes: [NSRect] = []
        for range in codeBlockRanges {
            // 只给已排版的（视口内的）块排版：整篇每块都 `ensureLayout` 一遍，
            // 每次重绘都是白花的时间，而且看不到的块完全不必算（issue #60 D19）。
            guard range.length > 0,
                  laidOut.map({ NSIntersectionRange($0, range).length > 0 }) ?? true,
                  let start = manager.location(document.location, offsetBy: range.location),
                  let end = manager.location(start, offsetBy: range.length),
                  let textRange = NSTextRange(location: start, end: end) else { continue }
            debugCodeBlockLayoutCount += 1
            manager.ensureLayout(for: textRange)

            var top = CGFloat.greatestFiniteMagnitude
            var bottom = -CGFloat.greatestFiniteMagnitude
            manager.enumerateTextSegments(in: textRange, type: .standard, options: []) { _, frame, _, _ in
                top = min(top, frame.minY)
                bottom = max(bottom, frame.maxY)
                return true
            }
            guard bottom > top else { continue }

            let above = backgroundInset(
                Theme.codeBlockBackgroundInset,
                available: gapAbove(blockTop: top, start: range.location)
            )
            let below = backgroundInset(
                Theme.codeBlockBackgroundInset,
                available: gapBelow(blockBottom: bottom, end: range.location + range.length)
            )
            boxes.append(NSRect(
                x: left,
                y: top + origin.y - above,
                width: width,
                height: (bottom - top) + above + below
            ))
        }
        return boxes
    }

    /// 底色膨胀量：想要 `desired`，但只允许占相邻间隙的一半（另一半归对面那一块）。
    ///
    /// 留出 `Theme.codeBlockMinimumClearance`：两块各自去抢同一个间隙时，中间不会粘在一起。
    private func backgroundInset(_ desired: CGFloat, available: CGFloat?) -> CGFloat {
        guard let available else { return desired }
        return min(desired, max(0, (available - Theme.codeBlockMinimumClearance) / 2))
    }

    /// 这段文字上方最近的另一行的下缘到 `blockTop` 的距离（含中间的段间距）。没有上一行时 nil。
    private func gapAbove(blockTop: CGFloat, start: Int) -> CGFloat? {
        guard start > 0 else { return nil }
        let ns = string as NSString
        guard ns.length > 0 else { return nil }
        let previous = ns.paragraphRange(for: NSRange(location: min(start - 1, ns.length - 1), length: 0))
        guard let extent = verticalExtent(of: previous), extent.bottom <= blockTop + 0.5 else { return nil }
        return blockTop - extent.bottom
    }

    /// 这段文字下方最近的另一行的上缘到 `blockBottom` 的距离。没有下一行时 nil。
    private func gapBelow(blockBottom: CGFloat, end: Int) -> CGFloat? {
        let ns = string as NSString
        var next = end
        while next < ns.length {
            let ch = ns.character(at: next)
            if ch == 0x0A || ch == 0x0D { next += 1 } else { break }
        }
        guard next < ns.length else { return nil }
        let paragraph = ns.paragraphRange(for: NSRange(location: next, length: 0))
        guard let extent = verticalExtent(of: paragraph), extent.top >= blockBottom - 0.5 else { return nil }
        return extent.top - blockBottom
    }

    /// 已排版的文字范围（TextKit 2 的视口）。`nil` = 拿不到，那就只好全算。
    ///
    /// 重绘只需要给看得见（以及视口边缘）的块算几何：视口外的块现在没有
    /// text layout fragment，`ensureLayout` 会把整篇重新排一遍（issue #60 D19）。
    private var laidOutCharacterRange: NSRange? {
        guard let manager = textLayoutManager,
              let viewport = manager.textViewportLayoutController.viewportRange else { return nil }
        let document = manager.documentRange
        let start = manager.offset(from: document.location, to: viewport.location)
        let end = manager.offset(from: document.location, to: viewport.endLocation)
        guard end >= start else { return nil }
        return NSRange(location: start, length: end - start)
    }

    /// 一次重绘里真正跑了 `ensureLayout` 的代码块数。取证用（D19 的前后对比）。
    private(set) var debugCodeBlockLayoutCount = 0

    /// 表格网格线。
    ///
    /// 只画线，不改正文：pipe 字符仍在（横向对齐靠它算 kern），渲染态被染成透明，
    /// 线条由这里补上。竖线位置取第一行（表头）的 pipe 位置，各行的 pipe 已被 kern 对齐到同一列。
    /// 横线位置由 `TableLayout.horizontalRuleYs` 算：折殁的分隔行只贡献一条线（issue #60 R4）。
    private func drawTableGrid() {
        guard !showsSource, !tableBlocks.isEmpty,
              let manager = textLayoutManager,
              let storage = textStorage, storage.length > 0 else { return }
        let origin = textContainerOrigin
        var segments: [(CGFloat, CGFloat, CGFloat, CGFloat)] = []  // x1, y1, x2, y2

        for block in tableBlocks {
            // 自绘换行表由 `drawWrappedTables()` 负责：它的源码行已被压成 1 pt，
            // 再按 pipe 位置画旧网格线毫无意义（issue #79 P2a）。
            // 反过来，换成旧渲染（`tableWrapEnabled = false` / `SILVICS_TABLE_WRAP=0`）时
            // 这里必须照旧画网格线，否则回退路径上整张表没有框线。
            guard !rendersWrappedTable(
                block.range, expanded: showsSource, selection: selectedRange(), markedText: hasMarkedText()
            ) else { continue }
            guard block.rows.count >= 2 else { continue }
            var rowTops: [CGFloat] = []
            var rowBottoms: [CGFloat] = []
            for row in block.rows {
                guard let extent = verticalExtent(of: row.contentRange) else { break }
                rowTops.append(origin.y + extent.top)
                rowBottoms.append(origin.y + extent.bottom)
            }
            guard rowTops.count == block.rows.count else { continue }

            // 竖线：取第一行的 pipe。
            guard let firstRow = block.rows.first, !firstRow.pipes.isEmpty else { continue }
            let xs = firstRow.pipes.compactMap { xPosition(ofCharacterAt: $0.location) }
            guard let left = xs.first, let right = xs.last, right > left else { continue }
            for x in xs {
                segments.append((x, rowTops.min() ?? rowTops[0], x, rowBottoms.max() ?? rowBottoms[0]))
            }
            // 横线：块顶 + 每条逻辑行的底线。
            let ys = TableLayout.horizontalRuleYs(
                rowCount: block.rows.count, tops: rowTops, bottoms: rowBottoms
            ) { index in
                TableLayout.isCollapsedDelimiter(
                    block.rows[index], caretParagraph: caretParagraph, expanded: showsSource
                )
            }
            for y in ys {
                segments.append((left, y, right, y))
            }
        }
        guard !segments.isEmpty else { return }
        Theme.tableBorder.setStroke()
        let path = NSBezierPath()
        path.lineWidth = 1
        for segment in segments {
            path.move(to: NSPoint(x: segment.0, y: segment.1))
            path.line(to: NSPoint(x: segment.2, y: segment.3))
        }
        path.stroke()
    }

    // MARK: - 自绘换行表（issue #79 P2a）

    /// 把渲染态的表格画成「折行后」的样子。
    ///
    /// 分四步走，中间给自绘选区留一层（issue #79 P2b）：
    /// 表头底色 + 网格线 → 自绘选区 → 表格文字 → 自绘插入点。
    /// 几何由 `restyle` 算好存在 `wrappedTables` 里，这里不现算（一次重绘要扫很多张表）。
    private func drawWrappedTables() {
        drawWrappedTableBackgrounds()
        drawTableSelection()
        drawWrappedTableTexts()
        drawTableCaret()
    }

    /// 渲染态表格的底色与网格线。
    private func drawWrappedTableBackgrounds() {
        guard !wrappedTables.isEmpty else { return }
        // 上下各放宽一屏外的余量：表格跨半个视口时不该被裁掉。
        let visible = visibleRect.insetBy(dx: 0, dy: -40)
        for entry in visibleWrappedTables(in: visible) {
            guard let frame = wrappedTableFrame(entry) else { continue }
            drawWrappedTableHeader(entry.table, in: frame)
            drawWrappedTableGrid(entry.table, in: frame)
        }
    }

    /// 渲染态表格的每格每行文字。
    private func drawWrappedTableTexts() {
        guard !wrappedTables.isEmpty else { return }
        let visible = visibleRect.insetBy(dx: 0, dy: -40)
        for entry in visibleWrappedTables(in: visible) {
            guard let frame = wrappedTableFrame(entry) else { continue }
            drawWrappedTableText(entry.table, in: frame)
        }
    }

    /// 这一帧真的要画的表格（与 `visible` 相交、且这一块走自绘）。
    private func visibleWrappedTables(
        in visible: NSRect
    ) -> [(range: NSRange, table: WrappedTable)] {
        return activeWrappedTables.filter { entry in
            guard !entry.table.rows.isEmpty, !entry.table.columns.isEmpty,
                  entry.table.size.height > 0 else { return false }
            guard let frame = wrappedTableFrame(entry) else { return false }
            return frame.intersects(visible)
        }
    }

    /// 表头行底色：与代码块同一档（`Theme.codeBackground`），让表头看得出是表头。
    private func drawWrappedTableHeader(_ table: WrappedTable, in frame: NSRect) {
        guard let header = table.rows.first, header.isHeader else { return }
        Theme.codeBackground.setFill()
        NSRect(
            x: frame.minX,
            y: frame.minY + header.top,
            width: frame.width,
            height: header.height
        ).fill()
    }

    /// 网格线：外框 + 每列竖线 + 每行横线。
    ///
    /// 线位全取 `WrappedTable.horizontalRuleYs` / `verticalRuleXs`（纯函数，与断言同一份）：
    /// 横线 = 外框上边 + 每行底边（`行数 + 1` 条），竖线 = 每列左缘 + 右外框（`列数 + 1` 条）。
    /// 表头底线就是表头那一行的底边：它在表头与数据行之间那 6 pt 空档里，只画这一条，
    /// 不再给数据行单独露一条（两条相距 6 pt 的线会被读成一条错位框）。
    private func drawWrappedTableGrid(_ table: WrappedTable, in frame: NSRect) {
        let path = NSBezierPath()
        path.lineWidth = 1
        let top = frame.minY
        let bottom = frame.minY + table.size.height
        let right = frame.minX + table.size.width
        for x in table.verticalRuleXs {
            path.move(to: NSPoint(x: frame.minX + x, y: top))
            path.line(to: NSPoint(x: frame.minX + x, y: bottom))
        }
        for y in table.horizontalRuleYs {
            path.move(to: NSPoint(x: frame.minX, y: frame.minY + y))
            path.line(to: NSPoint(x: right, y: frame.minY + y))
        }
        Theme.tableBorder.setStroke()
        path.stroke()
    }

    /// 表格文字：每格每行一个属性串，基线落在「行 top + `cellPaddingY` + ascender」。
    ///
    /// 本视图是 flipped，`draw(at:)` 把文字**顶部**放在给定 y，基线于是落在 y + ascender，
    /// 与 `cellPaddingY` 的口径一致。宽度不裁：`TableWrap` 已保证每行不超过列宽。
    private func drawWrappedTableText(_ table: WrappedTable, in frame: NSRect) {
        for row in table.rows {
            let font = row.isHeader ? Theme.tableHeaderFont : table.font
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: Theme.text]
            for (columnIndex, cell) in row.cells.enumerated() where columnIndex < table.columns.count {
                guard !cell.isEmpty else { continue }
                let x = frame.minX + table.columns[columnIndex].x + TableWrap.cellPaddingX
                let ns = cell.text as NSString
                for (lineIndex, line) in cell.lines.enumerated() where line.range.length > 0 {
                    let y = frame.minY + row.top + TableWrap.cellPaddingY
                        + CGFloat(lineIndex) * table.lineHeight
                    NSAttributedString(string: ns.substring(with: line.range), attributes: attributes)
                        .draw(at: NSPoint(x: x, y: y))
                }
            }
        }
    }

    /// 某个字符在容器坐标里的 x（表格竖线定位用）。
    ///
    /// 不公开 API，但 `SILVICS_SELFTEST=wide-table` 要拿它证明「末一根 pipe 落在哪」，
    /// 所以去掉 `private`。
    func xPosition(ofCharacterAt index: Int) -> CGFloat? {
        guard let manager = textLayoutManager, let storage = textStorage,
              index >= 0, index < storage.length else { return nil }
        guard let location = manager.location(manager.documentRange.location, offsetBy: index),
              let fragment = manager.textLayoutFragment(for: location) else { return nil }
        let ns = string as NSString
        let paragraphStart = ns.paragraphRange(for: NSRange(location: index, length: 0)).location
        var base = 0
        for lineFragment in fragment.textLineFragments {
            let length = lineFragment.characterRange.length
            if index >= paragraphStart + base, index < paragraphStart + base + length {
                let point = lineFragment.locationForCharacter(at: index - paragraphStart - base)
                return textContainerOrigin.x + fragment.layoutFragmentFrame.minX + point.x
            }
            base += length
        }
        return nil
    }

    override func mouseDown(with event: NSEvent) {
        // 可编辑视图要按住 ⌘ 才跳转：普通点击得先给拖选与插入点让路。
        // 只读视图（AI 会话气泡）没有插入点要保，引用按普通点击就是链接。
        onEditorMouseDown?()
        let point = convert(event.locationInWindow, from: nil)
        let commandHeld = event.modifierFlags.contains(.command)
        if (commandHeld || !isEditable), let target = wikiTarget(at: point) {
            onOpenWikiLink?(target)
            return
        }
        if commandHeld, let url = externalURL(at: point) {
            onOpenExternalLink(url)
            return
        }
        // 点图片：把插入点放到该段开头。
        //
        // 那一段的字符全被压到 ≈ 0 宽（标记与 alt），照着点根本点不到它们，
        // 不给这一步的话点图片只会落到上面或下面那一行。
        if isEditable, let paragraph = imageParagraph(at: point) {
            window?.makeFirstResponder(self)
            setSelectedRange(NSRange(location: paragraph.paragraphRange.location, length: 0))
            return
        }
        // 渲染态表格：单击放插入点、双击选词、三击选整行，拖选交给 `mouseDragged`（issue #79 P3）。
        if handleWrappedTableMouseDown(event, at: point) { return }
        tableDragAnchor = nil

        if annotationInteractionEnabled {
            let markerMarks = annotationMarks(atMarker: point)
            if !markerMarks.isEmpty {
                lastMouseDownPoint = point
                if isEditable {
                    // 可编辑区点标记：不抢正文光标，松开时查看。
                    pendingAnnotationClick = (markerMarks, point, true)
                    return
                }
                pendingAnnotationClick = (markerMarks, point, false)
                super.mouseDown(with: event)
                finishAfterTrackingMouseDown(at: point)
                return
            }
            if !isEditable {
                let contentMarks = annotationMarks(atContent: point)
                if !contentMarks.isEmpty {
                    lastMouseDownPoint = point
                    pendingAnnotationClick = (contentMarks, point, false)
                    super.mouseDown(with: event)
                    finishAfterTrackingMouseDown(at: point)
                    return
                }
            }
        }
        lastMouseDownPoint = point
        pendingAnnotationClick = nil
        super.mouseDown(with: event)
        finishAfterTrackingMouseDown(at: point)
    }

    /// `super.mouseDown` 自己会跑进 NSTextView 的跟踪循环、吃掉 mouseUp；
    /// 真实拖选结束后不一定还有一次 `mouseUp(with:)` 回调。看 `lastMouseDownPoint`
    /// 是否还在就能判断：还在 = mouseUp 没走 override，由这里补上松手后的处理。
    private func finishAfterTrackingMouseDown(at point: NSPoint) {
        guard let down = lastMouseDownPoint else { return }
        let current: NSPoint
        if let window {
            current = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        } else {
            current = point
        }
        let moved = hypot(current.x - down.x, current.y - down.y) > 3
        let pending = pendingAnnotationClick
        pendingAnnotationClick = nil
        lastMouseDownPoint = nil
        if let pending, !pending.swallowed, annotationInteractionEnabled,
           !moved, selectedRange().length == 0 {
            onOpenAnnotationMarks?(pending.marks)
            return
        }
        if !isEditable, annotationInteractionEnabled, !moved, selectedRange().length == 0 {
            let marks = annotationMarks(atContent: pending?.point ?? point)
            if !marks.isEmpty {
                onOpenAnnotationMarks?(marks)
                return
            }
        }
        onSelectionFinished?()
    }

    /// 视图坐标命中的图片段落（按绘制矩形判定，与 `drawInlineImages` 同一套几何）。
    private func imageParagraph(at point: NSPoint) -> InlineImageParagraph? {
        guard !showsSource else { return nil }
        let origin = textContainerOrigin
        for paragraph in imageParagraphs {
            guard let line = firstLineFrame(forCharacterAt: paragraph.paragraphRange.location) else { continue }
            let box = InlineImageLayout.imageRect(
                in: line.offsetBy(dx: origin.x, dy: origin.y),
                displaySize: paragraph.displaySize
            )
            if box.contains(point) { return paragraph }
        }
        return nil
    }

    // MARK: 指针形状（issue #8）

    /// 按住 ⌘ 时，落在引用上的指针变成手型，提示「可跳转」。
    override func resetCursorRects() {
        super.resetCursorRects()
        let commandHeld = (debugModifierOverride ?? NSEvent.modifierFlags).contains(.command)
        if commandHeld || !isEditable {
            for rect in wikiLinkCursorRects() { addCursorRect(rect, cursor: .pointingHand) }
        }
        if commandHeld {
            for rect in linkCursorRects(for: externalLinks.map(\.range)) { addCursorRect(rect, cursor: .pointingHand) }
        }
    }

    /// 有焦点时 `flagsChanged` 也会到（监听之外的兜底）。
    override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        #if DEBUG
        debugFlagsChangedCount += 1
        #endif
        refreshCursorForModifiers(event.modifierFlags)
    }

    /// ⌘ 只是按下 / 松开、鼠标不动时，AppKit 不会重算光标矩形，这里手动推一次。
    ///
    /// 每次都按当前状态算，不看历史，因此视图重建、刚进窗口、焦点在别处都不会漏。
    func refreshCursorForModifiers(_ modifierFlags: NSEvent.ModifierFlags? = nil) {
        guard let window else { return }
        let state = currentCursorState(modifierFlags: modifierFlags)
        if ProcessInfo.processInfo.environment["SILVICS_CURSOR_TRACE"] != nil {
            DebugLog.write("[cursor-refresh] cmd=\(state.commandHeld) over=\(state.overLink)"
                + " 指针=\(state.cursor === NSCursor.pointingHand ? "hand" : (state.cursor === NSCursor.iBeam ? "ibeam" : "nil"))"
                + " 系统修饰键=\(NSEvent.modifierFlags.contains(.command))")
        }
        window.invalidateCursorRects(for: self)
        if let cursor = state.cursor { cursor.set() }
    }

    /// 当前指针形状的两个输入：⌘ 状态与指针位置。
    ///
    /// 两个输入都能被测试与取证钩子替换（`debugModifierOverride` / `debugPointerOverride`），
    /// 这样不必真的按住键盘也能验证判定。
    func currentCursorState(modifierFlags: NSEvent.ModifierFlags? = nil) -> WikiCursorState {
        let flags = debugModifierOverride ?? modifierFlags ?? NSEvent.modifierFlags
        let point = debugPointerOverride ?? pointerLocation()
        let overWiki = visibleRect.contains(point) && wikiTarget(at: point) != nil
        let overExternal = !overWiki && externalURL(at: point) != nil
        // 只读视图中的 Wiki 引用支持普通点击。网页链接始终由 ⌘ 点击打开。
        return WikiCursorState(
            commandHeld: flags.contains(.command),
            overLink: overWiki || overExternal,
            opensOnPlainClick: !isEditable && !overExternal
        )
    }

    private func pointerLocation() -> NSPoint {
        guard let window else { return NSPoint(x: -1, y: -1) }
        return convert(window.mouseLocationOutsideOfEventStream, from: nil)
    }

    /// 每个引用区间按视觉行切开的矩形（视图坐标）。
    ///
    /// `resetCursorRects` 用它注册手型指针；测试直接量这些矩形。
    func wikiLinkCursorRects() -> [NSRect] {
        linkCursorRects(for: wikiHitRects.map(\.0))
    }

    private func linkCursorRects(for ranges: [NSRange]) -> [NSRect] {
        guard let manager = textLayoutManager,
              let storage = textStorage, storage.length > 0 else { return [] }
        let document = manager.documentRange
        let origin = textContainerOrigin
        var out: [NSRect] = []
        for range in ranges {
            guard range.length > 0,
                  range.location >= 0,
                  range.location + range.length <= storage.length,
                  let start = manager.location(document.location, offsetBy: range.location),
                  let end = manager.location(start, offsetBy: range.length),
                  let textRange = NSTextRange(location: start, end: end) else { continue }
            manager.ensureLayout(for: textRange)
            manager.enumerateTextSegments(in: textRange, type: .standard, options: []) { _, frame, _, _ in
                // 空片段不加矩形，否则鼠标落在行尾也会变手型。
                guard frame.width > 1 else { return true }
                out.append(frame.offsetBy(dx: origin.x, dy: origin.y))
                return true
            }
        }
        return out
    }

    /// 是否已挂上 ⌘ 监听。换笔记重建视图后必须重新挂上。
    var isObservingModifierChanges: Bool { modifierMonitor != nil }

    /// 取证 / 测试用：替换系统 ⌘ 状态，不必真的按键。
    ///
    /// 平时是 `nil`，判定走 `NSEvent.modifierFlags`。测试要断言的正是「判定只看当前输入」。
    var debugModifierOverride: NSEvent.ModifierFlags?
    /// 取证 / 测试用：替换指针位置。
    var debugPointerOverride: NSPoint?

    #if DEBUG
    /// 收到了多少次 `flagsChanged`。只用于取证。
    var debugFlagsChangedCount = 0

    /// 仅取证：报告「鼠标是否停在引用上、当前指针是不是手型」。
    ///
    /// 指针形状截不进图（`screencapture -C` 在本机不画光标），只能读运行时的真值。
    func debugCursorReport() -> String {
        guard let window else { return "no-window" }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        let overLink = currentCursorState().overLink
        let cursor: String
        if NSCursor.current === NSCursor.pointingHand {
            cursor = "hand"
        } else if NSCursor.current === NSCursor.iBeam {
            cursor = "ibeam"
        } else {
            cursor = "other"
        }
        let hits = wikiHitRects.map { "\($0.0.location)+\($0.0.length)" }.joined(separator: ",")
        let isFirstResponder = window.firstResponder === self
        return "cmd=\(NSEvent.modifierFlags.contains(.command)) overLink=\(overLink)"
            + " fr=\(isFirstResponder) flags=\(debugFlagsChangedCount)"
            + " cursor=\(cursor) rects=\(wikiLinkCursorRects().count)"
            + " point=\(Int(point.x)),\(Int(point.y)) bounds=\(Int(bounds.width))x\(Int(bounds.height))"
            + " hits=\(hits)"
    }
    #endif

    private static func sameWikiRects(_ a: [(NSRange, String)], _ b: [(NSRange, String)]) -> Bool {
        guard a.count == b.count else { return false }
        for (lhs, rhs) in zip(a, b) where lhs.0 != rhs.0 || lhs.1 != rhs.1 { return false }
        return true
    }

    /// 插入点所在段落的区间。行尾空白标记只画这一段（issue #80）。
    private var caretLineRange: NSRange {
        let ns = string as NSString
        let caret = selectedRange()
        let location = min(max(0, caret.location), ns.length)
        return ns.paragraphRange(for: NSRange(location: location, length: 0))
    }

    /// 插入点换行时重画行尾空白标记（issue #80）。
    ///
    /// 现在换行内移动插入点不会让 `drawBackground` 重跑：标记会停在上一行。
    /// 这里只比较「新旧插入点行」，同一行内移动不触发重画（打字时靠 `trailingWhitespaceMarks`
    /// 的 `didSet` 已经会重画）。组字期间同样生效 —— 插入法提交前后插入点会跳，不重画就错一行。
    override func setSelectedRanges(
        _ ranges: [NSValue],
        affinity: NSSelectionAffinity,
        stillSelecting stillSelectingFlag: Bool
    ) {
        let before = caretLineRange
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelectingFlag)
        if caretLineRange != before { needsDisplay = true }
    }

    /// 光标停在自动补出的空 `[]` 中间时退格，两个一起删。
    override func deleteBackward(_ sender: Any?) {
        let selection = selectedRange()
        // 行尾退格：把这一行行尾那一整段空白一次删掉（issue #80）。
        //
        // 行尾空白在屏幕上不可见，逐字符删等于让用户盲删：删几次才看到文字动。
        // 放在折叠前缀之前判，但要**让开**前缀删除：空列表项 `- [ ] ` 的插入点正好停在
        // 前缀末尾，那一格既算「行尾空白之前」也算「前缀之后」—— 由前缀那条整段删掉整行，
        // 否则先删掉末尾一个空格，前缀就再也匹配不上，留下一行 `- [ ]`。
        if isEditable, selection.length == 0,
           CollapsedPrefix.backwardDeletion(at: selection.location, in: insertionPrefixes) == nil,
           let run = trailingWhitespaceRun(before: selection.location) {
            deleteCollapsedPrefix(run)
            return
        }
        // 正文起点退格：整段折叠前缀（含缩进）一起删（issue #61）。
        // 逐字符删只会剩下 `[ ]甲` 这种半截标记，那一行的复选框、项目符号随即消失。
        if selection.length == 0,
           let prefix = CollapsedPrefix.backwardDeletion(at: selection.location, in: insertionPrefixes) {
            deleteCollapsedPrefix(prefix)
            return
        }
        let ns = string as NSString
        if isEditable, selection.length == 0, selection.location >= 1, selection.location < ns.length,
           ns.character(at: selection.location - 1) == 0x5B,   // [
           ns.character(at: selection.location) == 0x5D {      // ]
            let pair = NSRange(location: selection.location - 1, length: 2)
            guard shouldChangeText(in: pair, replacementString: "") else { return }
            textStorage?.replaceCharacters(in: pair, with: "")
            didChangeText()
            setSelectedRange(NSRange(location: pair.location, length: 0))
            return
        }
        super.deleteBackward(sender)
    }

    /// 前向删除（Fn+Delete）在前缀起点：整段前缀删掉，正文留在原地。
    ///
    /// 吸附之后插入点不会停在前缀起点，这条兜住任何程序化写入选区的路径。
    override func deleteForward(_ sender: Any?) {
        let selection = selectedRange()
        if selection.length == 0,
           let prefix = CollapsedPrefix.forwardDeletion(at: selection.location, in: insertionPrefixes) {
            deleteCollapsedPrefix(prefix)
            return
        }
        super.deleteForward(sender)
    }

    /// 整段删掉一段折叠前缀，光标停在删除处（即新的正文起点）。走 `shouldChangeText`，可撤销。
    private func deleteCollapsedPrefix(_ prefix: NSRange) {
        guard shouldChangeText(in: prefix, replacementString: "") else { return }
        textStorage?.replaceCharacters(in: prefix, with: "")
        didChangeText()
        setSelectedRange(NSRange(location: prefix.location, length: 0))
    }

    /// 插入点正好在行尾时，它前面那一整段行尾空白（issue #80）。
    ///
    /// 条件逐条：
    /// - 插入点 `>= 1`，且前面的字符是空白（空格 / 制表符 / 全角空格）。
    /// - 插入点处在**行尾**：文末，或者它所在位置的字符是 `\n` / `\r`。
    /// - 这一行行首之前还有非空白字符：**整行都是空白时不接管**，留给原有逻辑
    ///   （纯空白行退格走 AppKit，不然会和折叠前缀删除、与「按一次退格缩进一级」打架）。
    ///
    /// 行中退格（插入点后面还有字符）一律返回 `nil`，只删一个字符。
    private func trailingWhitespaceRun(before index: Int) -> NSRange? {
        guard index >= 1 else { return nil }
        let ns = string as NSString
        guard index <= ns.length else { return nil }
        if index < ns.length {
            let unit = ns.character(at: index)
            guard unit == 0x0A || unit == 0x0D else { return nil }
        }
        var start = index
        while start > 0 {
            let unit = ns.character(at: start - 1)
            guard unit == 0x20 || unit == 0x09 || unit == 0x3000 else { break }
            start -= 1
        }
        guard start < index, start > 0 else { return nil }
        let before = ns.character(at: start - 1)
        guard before != 0x0A, before != 0x0D else { return nil }
        return NSRange(location: start, length: index - start)
    }

    // MARK: 括号配对（issue #8）

    /// 输入法正在组字。
    ///
    /// 从第一次 `setMarkedText` 起为真，到 `unmarkText` / 上屏落回 false。
    /// 不能只看 `hasMarkedText()`：AppKit 在替换组合串的那一瞬间会短暂清掉 marked range，
    /// 那一瞬读到的是 false，于是组字被当成普通输入重排一遍（issue #49）。
    private(set) var isComposingText = false

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        isComposingText = true
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        // 组字标记必须落在真实字符位置上：表格块被折殁成 0.1 pt 时这一块先退回旧渲染（issue #79 P2b）。
        revealTableSourceForComposition()
        // 组合串本身就是正文的一部分：浮层位置要跟着它走，属性一律不动（issue #49）。
        // 不能等 `textDidChange`：组字是「进行中的编辑」，实测它不改正文通知（同 I01）。
        refreshDecorationsDuringComposition()
    }

    override func unmarkText() {
        super.unmarkText()
        isComposingText = false
        // 取消组字不改正文，`textDidChange` 不会来：这一块得自己折回去。
        composingTaskRows = nil
        scheduleRestoreAfterComposition()
    }

    /// 组字期间只重算「装饰画在哪里」，不碰字符属性、不改光标段落。
    ///
    /// `restyle` 在组字期间让路（I01–I04），按字符偏移自绘的装饰于是停在组字前的位置：
    /// 复选框会摆到别的行、勾选态跟着串行（issue #49），引用竖线与代码块底色会画到上一段。
    /// 这里只补区间，字体、字色、kern、「哪一段露源码」一律不动：组字期间画面不动，位置对。
    func refreshDecorationsDuringComposition() {
        let text = string
        // 任务行要查库，组字期间不能重跑 `TaskRefs.rows`；按当前正文对齐一次就够整次组字用：
        // 后面 `setListMarkers` 会触发 `relayoutTodoCheckboxes`，那里的 `taskRowByLocation`
        // 与 `draw` 都读这份缓存（issue #97 第 4 项）。
        composingTaskRows = realignedTaskRows()
        let plan = EditorStylePlan.plan(for: text, maxHeadingLevel: maxHeadingLevel)
        setListMarkers(plan.scan.listMarkers, parsedFrom: text)
        setCollapsedPrefixes(CollapsedPrefix.ranges(in: plan.scan), parsedFrom: text)
        codeBlockRanges = plan.spans.codeBlocks
        quoteMarks = plan.scan.quotes
        // 行尾空白标记同样按字符偏移画：组字期间不重算，圆点会停在组字前的位置（issue #80）。
        trailingWhitespaceMarks = TrailingWhitespace.marks(in: text, skipping: plan.spans.codeBlocks)
        // 批注高亮同样按字符偏移画（issue #120 / 经验教训 13）：组字期间隐藏，
        // 组字结束后的补排按新正文重算恢复（见 `AnnotationMarks`）。
        annotationMarks = []
        annotationRanges = []
    }

    /// 组合结束的兜底出口。`unmarkText` 与 `insertText` 都会走到，
    /// 个别输入法两者都不回调，只好在 `textDidChange` 里看 marked range 收尾。
    func endComposition() {
        isComposingText = false
        // 组字结束后回到 `TaskRefs` 的真解析，不留 realign 的残留偏移。
        composingTaskRows = nil
    }

    /// 输入 `[` 自动补 `]`；再输入 `]` 时跳已补的那个。
    ///
    /// 只处理单字符输入，粘贴与输入法提交都走 `super`。
    /// 中文输入法组合期间（`hasMarkedText`）不介入，避免打乱候选。
    override func insertText(_ string: Any, replacementRange: NSRange) {
        // 上屏＝组合结束。先落标记，好让 `textDidChange` 里的重排照常跑（I02）。
        isComposingText = false
        guard isEditable, !hasMarkedText(),
              let typed = string as? String, typed.count == 1 else {
            super.insertText(string, replacementRange: replacementRange)
            return
        }

        let selection = selectedRange()
        let ns = self.string as NSString

        if typed == "[" {
            // 有选区：包住选区，选区留在里面
            if selection.length > 0 {
                let inner = ns.substring(with: selection)
                let replacement = "[\(inner)]"
                guard shouldChangeText(in: selection, replacementString: replacement) else { return }
                textStorage?.replaceCharacters(in: selection, with: replacement)
                didChangeText()
                setSelectedRange(NSRange(location: selection.location + 1, length: selection.length))
                return
            }
            let insert = NSRange(location: selection.location, length: 0)
            guard shouldChangeText(in: insert, replacementString: "[]") else { return }
            textStorage?.replaceCharacters(in: insert, with: "[]")
            didChangeText()
            setSelectedRange(NSRange(location: selection.location + 1, length: 0))
            return
        }

        // 空的一对 `[]` 退格：两个一起删，不留孤零零的 `]`
        if typed == "]", selection.length == 0,
           selection.location < ns.length,
           ns.character(at: selection.location) == 0x5D {
            setSelectedRange(NSRange(location: selection.location + 1, length: 0))
            return
        }

        super.insertText(string, replacementRange: replacementRange)
    }

    // MARK: 回车续行（issue #50）

    /// 回车时接着上一行的列表 / 待办 / 有序列表写下一项。
    ///
    /// 三条规则：
    /// - 待办：新条目一律未勾选（`- [x] ` 回车得到 `- [ ] `）。
    /// - 有序：序号 +1，`.` / `)` 与后随空格照搬，不重排全文（S38 的延续）。
    /// - 空条目回车：把前缀删掉、停在空行，等于退出列表。
    ///
    /// 代码块里不续（否则把代码行当成列表项）。缩进照搬，多级缩进因此能一直写下去。
    /// `⌘V` 与菜单「粘贴」都落到 `paste:`：剪贴板是单条 http(s) 地址时先试转 Markdown 链接。
    ///
    /// 转不了（代码里、已有链接的地址档里、整段粘的正文、只读……）就原样交给 `super.paste`，
    /// 不吞掉任何一次正常粘贴。
    override func paste(_ sender: Any?) {
        if !hasMarkedText(), !isComposingText, onPasteLink?() == true { return }
        super.paste(sender)
    }

    override func insertNewline(_ sender: Any?) {
        if continueListOnNewline() { return }
        super.insertNewline(sender)
    }

    /// 成功续行返回 true；返回 false 时交给 AppKit 的默认换行。
    private func continueListOnNewline() -> Bool {
        guard isEditable, !hasMarkedText() else { return false }
        let selection = selectedRange()
        guard selection.length == 0 else { return false }
        let ns = string as NSString
        guard ns.length > 0 else { return false }
        let caret = min(max(0, selection.location), ns.length)

        // 代码块内回车走原文：围栏里的 `- 甲` 不是列表（S33）。
        if codeBlockRanges.contains(where: { caret > $0.location && caret <= $0.location + $0.length }) {
            return false
        }

        let paragraph = ns.paragraphRange(for: NSRange(location: min(caret, ns.length - 1), length: 0))
        guard let marker = listMarkers.first(where: { $0.markerRange.location == paragraph.location }) else {
            return false
        }
        let prefixEnd = marker.markerRange.location + marker.markerRange.length
        guard caret >= prefixEnd else { return false }

        let paragraphEnd = paragraph.location + paragraph.length
        var contentEnd = paragraphEnd
        if contentEnd > paragraph.location, ns.character(at: contentEnd - 1) == 0x0A { contentEnd -= 1 }
        guard contentEnd >= prefixEnd else { return false }
        let content = ns.substring(with: NSRange(location: prefixEnd, length: contentEnd - prefixEnd))

        // 空条目：回车退出列表，前缀整段删掉。
        if content.trimmingCharacters(in: .whitespaces).isEmpty {
            let whole = NSRange(location: paragraph.location, length: contentEnd - paragraph.location)
            guard shouldChangeText(in: whole, replacementString: "") else { return false }
            textStorage?.replaceCharacters(in: whole, with: "")
            didChangeText()
            setSelectedRange(NSRange(location: paragraph.location, length: 0))
            return true
        }

        let indentText = ns.substring(with: NSRange(location: paragraph.location, length: marker.indentChars))
        let original = ns.substring(with: marker.visibleRange)
        let next = ListLayout.nextMarkerText(for: marker, original: original)
        let replacement = "\n" + indentText + next
        let insert = NSRange(location: caret, length: 0)
        guard shouldChangeText(in: insert, replacementString: replacement) else { return false }
        textStorage?.replaceCharacters(in: insert, with: replacement)
        didChangeText()
        setSelectedRange(NSRange(location: caret + (replacement as NSString).length, length: 0))
        return true
    }

    /// ⌘/ 切源码模式（Typora 同款快捷键）。
    var onToggleSourceMode: (() -> Void)?

    // MARK: Tab 缩进（issue #66）

    /// Tab：行首加一级（2 个空格），列表 / 待办 / 有序最多 5 级。
    ///
    /// 默认的 `insertTab` 只往**插入点**塞一个字面制表符：插入点停在正文起点时得到
    /// `- [ ] \t甲`，前缀照旧、层级不变；有选区时更是把整段选中文字换成一个 tab。
    /// 行级缩进交给 `Coordinator`（要写撤销栈），没处理时才落回 AppKit 的默认行为。
    override func insertTab(_ sender: Any?) {
        if !hasMarkedText(), !isComposingText, onIndentLine?(.indent) == true { return }
        super.insertTab(sender)
    }

    /// Shift+Tab：行首减一级；围栏代码块里删掉插入点前最多 2 个空格。
    override func insertBacktab(_ sender: Any?) {
        if !hasMarkedText(), !isComposingText, onIndentLine?(.outdent) == true { return }
        super.insertBacktab(sender)
    }

    /// 剪藏三档只读翻页（issue #115）：Space 下翻、Shift+Space 上翻，每次 85% 视口。
    ///
    /// 只在三档只读且本视图被配置为剪藏阅读（`readOnlyPagingEnabled`）时接管；
    /// 编辑中、组字中、非剪藏视图一概不动，交回默认按键行为。
    /// 到顶 / 到底也返回 `true`：事件要被吃掉，不能漏给外层去滚列表或响一声。
    @discardableResult
    func pageScroll(_ direction: ClipPageScroll.Direction) -> Bool {
        guard readOnlyPagingEnabled, !isEditable, !hasMarkedText(), !isComposingText,
              let scrollView = enclosingScrollView else { return false }
        let clip = scrollView.contentView
        let viewport = clip.bounds.height
        let contentHeight = max(frame.height, scrollView.documentView?.frame.height ?? 0)
        let current = clip.bounds.origin.y
        let target = ClipPageScroll.target(
            current: current, viewport: viewport, contentHeight: contentHeight, direction: direction
        )
        if abs(target - current) > 0.5 {
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: target))
            scrollView.reflectScrolledClipView(clip)
        }
        return true
    }

    override func keyDown(with event: NSEvent) {
        // 剪藏只读翻页（issue #115）：只读态吃 Space / Shift+Space；编辑态与组字期间不拦。
        if !isEditable, !hasMarkedText(), !isComposingText,
           let direction = ClipPageKeyEvent.direction(for: event), pageScroll(direction) {
            return
        }
        if event.modifierFlags.contains([.command, .shift]),
           event.charactersIgnoringModifiers?.lowercased() == "k",
           onConvertMention?() == true {
            return
        }
        // ⌘K 只在编辑区里拦：搜索框、AI 输入框都是普通 NSTextField，走它们自己的行为。
        if event.modifierFlags.contains(.command),
           !event.modifierFlags.contains(.shift),
           event.charactersIgnoringModifiers?.lowercased() == "k",
           onInsertMarkdownLink?() == true {
            return
        }
        if event.modifierFlags.contains(.command),
           !event.modifierFlags.contains(.shift),
           event.charactersIgnoringModifiers == "/" {
            onToggleSourceMode?()
            return
        }
        super.keyDown(with: event)
    }

    override func doCommand(by selector: Selector) {
        if selector == #selector(NSResponder.cancelOperation(_:)), onEscape?() == true {
            return
        }
        if stepBackwardFromCollapsedPrefix(selector) { return }
        if stepForwardFromCollapsedPrefix(selector) { return }
        // 这一位只在键盘「往左」命令期间为真，供折叠前缀吸附判断方向（issue #61）。
        isMovingLeftward = Self.leftwardCommands.contains(selector)
        super.doCommand(by: selector)
        isMovingLeftward = false
    }

    /// 插入点停在前缀末尾两格时，`←` / `⇧←` 自己走一格（issue #66）。
    ///
    /// AppKit 按几何取左邻：前缀的 x 与实际位置不单调，从正文第一格之后按 `←` 会跳过
    /// 正文起点直接落进前缀内部，吸附再把插入点送到上一行行尾（用户看到的「跳到上一行」）；
    /// 深缩进前缀上 `⇧←` 在正文起点干脆原地不动。落点规则见
    /// `CollapsedPrefix.backwardCaret(from:in:extending:)`。
    ///
    /// 有选区时不拦：`←` 收缩到选区左端、`⇧←` 收放选区，都不该把这个端点再往左挪一格。
    /// 返回 true 表示已经处理，不再交给 AppKit。
    private func stepBackwardFromCollapsedPrefix(_ selector: Selector) -> Bool {
        let extendsSelection: Bool
        switch selector {
        case #selector(NSResponder.moveLeft(_:)), #selector(NSResponder.moveBackward(_:)):
            extendsSelection = false
        case #selector(NSResponder.moveLeftAndModifySelection(_:)),
             #selector(NSResponder.moveBackwardAndModifySelection(_:)):
            extendsSelection = true
        default:
            return false
        }
        guard !hasMarkedText(), !isComposingText else { return false }
        let selection = selectedRange()
        guard selection.length == 0,
              let target = CollapsedPrefix.backwardCaret(
                  from: selection.location, in: insertionPrefixes, extending: extendsSelection
              ) else { return false }
        // ⇧←：锚点留在原处，活动端往左一格；前缀整段进选区，不留半个标记。
        setSelectedRange(extendsSelection
            ? NSRange(location: target, length: selection.location - target)
            : NSRange(location: target, length: 0))
        return true
    }

    /// 插入点停在前缀末尾（正文起点）时，`→` / `⇧→` 自己走一格（issue #66）。
    ///
    /// AppKit 的 `moveRight` 在这个位置上原地不动：前缀被压到 ≈ 0 宽，TextKit 2 把
    /// 「前缀末尾」与「正文第一格」当成同一个落点，按键只发一条 `didChangeSelection`、
    /// 位置不变（不是吸附回弹）。`⌘→`（行尾）/ `⌥→`（词）实测本来就能走，所以只补这两条。
    ///
    /// 返回 true 表示已经处理，不再交给 AppKit。
    private func stepForwardFromCollapsedPrefix(_ selector: Selector) -> Bool {
        let extendsSelection: Bool
        switch selector {
        case #selector(NSResponder.moveRight(_:)), #selector(NSResponder.moveForward(_:)):
            extendsSelection = false
        case #selector(NSResponder.moveRightAndModifySelection(_:)),
             #selector(NSResponder.moveForwardAndModifySelection(_:)):
            extendsSelection = true
        default:
            return false
        }
        guard !hasMarkedText(), !isComposingText else { return false }
        let selection = selectedRange()
        guard selection.length == 0,
              let target = CollapsedPrefix.forwardCaret(
                  after: selection.location,
                  in: insertionPrefixes,
                  limit: (string as NSString).length
              ) else { return false }
        // 扩选（⇧→）：从正文起点选中第一个字，不能把锚点挪到字后面去。
        setSelectedRange(extendsSelection
            ? NSRange(location: selection.location, length: target - selection.location)
            : NSRange(location: target, length: 0))
        return true
    }

    /// 这次选区变化是不是来自「往左」的键盘命令。
    ///
    /// 只有键盘命令置这一位。鼠标点按可能从文末一下跳到行首，那不是「往左挪一格」：
    /// 按往左处理会把插入点送到上一行行尾，用户看到的是「点在行首，光标跑到上一行」。
    private(set) var isMovingLeftward = false

    /// 往左的键盘命令：`←`（moveLeft / moveBackward）、`⌘←`（行首）、`⌥←`（词首）、`⌘↑`（段首）及其 Shift 变体。
    private static let leftwardCommands: Set<Selector> = [
        #selector(NSResponder.moveLeft(_:)),
        #selector(NSResponder.moveBackward(_:)),
        #selector(NSResponder.moveLeftAndModifySelection(_:)),
        #selector(NSResponder.moveBackwardAndModifySelection(_:)),
        #selector(NSResponder.moveWordLeft(_:)),
        #selector(NSResponder.moveWordBackward(_:)),
        #selector(NSResponder.moveWordLeftAndModifySelection(_:)),
        #selector(NSResponder.moveWordBackwardAndModifySelection(_:)),
        #selector(NSResponder.moveToBeginningOfLine(_:)),
        #selector(NSResponder.moveToLeftEndOfLine(_:)),
        #selector(NSResponder.moveToBeginningOfLineAndModifySelection(_:)),
        #selector(NSResponder.moveToLeftEndOfLineAndModifySelection(_:)),
        #selector(NSResponder.moveToBeginningOfParagraph(_:)),
        #selector(NSResponder.moveToBeginningOfParagraphAndModifySelection(_:)),
    ]

    /// 光标所在的提及区间。光标在区间左闭右开范围内算命中。
    func mentionRangeAtCaret() -> NSRange? {
        let index = selectedRange().location
        return mentionRanges.first { index >= $0.location && index < $0.location + $0.length }
    }

    private func externalURL(at point: NSPoint) -> URL? {
        guard !externalLinks.isEmpty, visibleRect.contains(point), !hasMarkedText(), !isComposingText else { return nil }
        let index = characterIndexForInsertion(at: point)
        return externalLinks.first { link in
            // 插入点会落在字的左边或右边。用排版矩形区分末字与链接两侧的空白。
            index >= link.range.location && index <= NSMaxRange(link.range)
                && linkCursorRects(for: [link.range]).contains { $0.contains(point) }
        }?.url
    }

    /// 视图坐标命中的引用目标。
    private func wikiTarget(at point: NSPoint) -> String? {
        let index = characterIndexForInsertion(at: point)
        guard index != NSNotFound else { return nil }
        for (range, target) in wikiHitRects {
            if index >= range.location && index < range.location + range.length {
                return target
            }
        }
        return nil
    }
}

/// 样式耗时的取证开关（issue #50）。
///
/// `SILVICS_STYLE_TRACE=1` 时每次 `restyle` 打一行到 stdout：字数、是否命中样式缓存、总耗时。
/// 长文切换的性能证据靠这条日志，不靠肉眼判断「卡不卡」。
enum StyleTrace {
    static let enabled = ProcessInfo.processInfo.environment["SILVICS_STYLE_TRACE"] == "1"
    nonisolated(unsafe) static var lastCached = false

    static func log(ms: Double, chars: Int) {
        print(String(format: "[style] chars=%d cache=%@ total=%.1f ms",
                     chars, lastCached ? "hit" : "miss", ms))
        // 重定向到文件时 stdout 是块缓冲，不冲就会被下一次 SIGTERM 吞掉（取证脚本踩过）。
        fflush(stdout)
    }
}

// MARK: - 视图位置的恢复指令

/// 一条「把编辑区挪回去」的指令（issue #71 返回 / 前进）。
///
/// `id` 自增：编辑器记下已经应用过的那个 id，同一条不重复应用（恢复本身会改动滚动位置，
/// 再应用一次就会把用户的滚动拍回去）。
struct EditorViewportRestore: Equatable {
    var id: Int
    /// 要滚到的纵向偏移（会按正文高度夹住）。
    var scrollY: CGFloat
    /// 要落的插入点（UTF-16 偏移，会按正文长度夹住）。
    var caret: Int
}

// MARK: - 气泡折叠预览

/// 一次正文排完后的两个高度（issue #102 第 4 条）。
///
/// 单位是 pt，含正文容器的上下 inset。`previewHeight` 是前 `previewLineLimit`
/// 个行片段的底边，不是「8 × 行高」：标题更大、段距更松时，露出来的仍然正好是
/// 8 个渲染行，不会把第 8 行切掉半截。
struct EditorContentMeasurement: Equatable {
    var width: CGFloat
    var fullHeight: CGFloat
    var previewHeight: CGFloat
}

/// 气泡折叠预览用的滚动视图：高度被裁到前几行时，滚轮不能被内层滚动吃掉。
///
/// 气泡处在外层面板滚动视图里；内层还有一段看不见的正文（完整排版，只是被裁掉）。
/// 不拦的话，鼠标停在气泡上滚，滚的是气泡里的隐藏正文，面板反而不动，像卡住了。
/// 拦下来交给下一层响应者，滚轮照常滚面板。
final class EditorPreviewScrollView: NSScrollView {
    var blocksVerticalWheel = false

    override func scrollWheel(with event: NSEvent) {
        guard blocksVerticalWheel else { return super.scrollWheel(with: event) }
        nextResponder?.scrollWheel(with: event)
    }
}

// MARK: - 剪藏只读翻页的按键

/// 剪藏三档只读的翻页按键：Space 向下、Shift+Space 向上（issue #115）。
///
/// 只看按键与修饰键；不改事件、不判断焦点（焦点闸门在 `ClipReaderPaging` 与视图层）。
/// 带 ⌘ / ⌥ / ⌃ 的 Space 不拦（那是别的快捷键或菜单）。
///
/// 单独成值是为了纯函数单测：与 `EditorTextView.keyDown` / `ClipSnapshotWebView.keyDown` /
/// 窗口级监听器共用同一份按键口径。
enum ClipPageKeyEvent {

    /// 空格键的 `keyCode`（AppKit 固定 49）。
    static let spaceKeyCode: UInt16 = 49

    /// 这一次事件是翻页吗：不是空格键、或带 ⌘ / ⌥ / ⌃ 一律返回 nil。
    static func direction(for event: NSEvent) -> ClipPageScroll.Direction? {
        guard event.type == .keyDown, event.keyCode == spaceKeyCode else { return nil }
        let mods = event.modifierFlags.intersection([.shift, .option, .control, .command])
        if mods.isEmpty { return .down }
        if mods == .shift { return .up }
        return nil
    }
}

// MARK: - SwiftUI 桥

struct NoteEditorView: NSViewRepresentable {

    /// 正文初值。只在创建时读一次，之后由编辑器自己持有。
    let initialText: String
    /// 当前正文。外部改写（批量转换、改名、撤销）后要同步进来。
    let text: String
    /// 正文被外部改写的次数。只有它变了才把 `text` 同步进视图（issue #34）。
    var textRevision: Int = 0
    /// 取正文的实时读值。SwiftUI 传进来的 `text` 可能是上一轮渲染的快照，
    /// 真正要写进视图时以这个为准。不传则退回 `text`。
    var liveText: (() -> String)?
    /// 已解析的引用目标键集合。决定引用是实线还是虚线。
    let resolvedKeys: Set<String>
    /// 任务行判定用的两张表（标题 → 目标笔记、任务 id → 状态），由 `AppState` 一次读好。
    ///
    /// nil 表示这一面不认任务行（剪藏阅读、AI 气泡）：那一面没有任务语境，
    /// `- [ ] [[标题]]` 照旧按行内待办处理，也不会把未解析的标题当成悬空任务行。
    var taskTable: TaskRowTable? = nil
    /// 当前笔记的未链接提及。画点状下划线，`⌘⇧K` 转换。
    let mentions: [MentionDecoration]
    /// 当前笔记的批注锚点（issue #120）。画背景高亮；失锚不画；组字期间隐藏。
    var annotationAnchors: [AnnotationAnchor] = []
    /// 当前原文的批注条目（含 ID、正文与定位状态）。由 `AppState` 组装。
    var annotationItems: [AnnotationEditorItem] = []
    /// 正文编辑器当前 noteID（锚点与动作都以它为准，不遍历窗口猜选区）。
    var annotationSourceId: String? = nil
    /// 正文编辑器当前标题（锚点里缓存的 sourceTitle）。
    var annotationSourceTitle: String = ""
    /// 选区批注动作接线；nil = 这一面不支持（AI 气泡 / HTML 快照）。
    var annotationActions: AnnotationEditorActions? = nil
    /// 外观设置。变化时重排样式（字号、行距、字体族）。
    let appearance: AppearanceSettings
    /// 字体装完后的重排计数（issue #60 字体安装）。字体文件不在外观设置里，
    /// 只比 `appearance` 会漏掉「装完字体」这一次重排。
    var fontRevision: Int = 0
    /// 只读：整篇按渲染态显示，不接 onChange、不弹补全、待办框不给点。
    var editable: Bool = true
    /// 是否把 `[[ ]]` 画成链接并可点。剪藏是单向引用，正文里的 `[[ ]]` 只是文本。
    var rendersWikiLinks: Bool = true
    /// 图片相对路径的基准目录（vault 根），也是「只画目录内文件」的边界。
    ///
    /// nil 表示不画图片（正文里的 `![alt](路径)` 维持 alt 文字）。
    var vaultURL: URL? = nil
    /// 用户每改一个字就回报一次。
    var onChange: (String) -> Void
    /// 任务行复选框被点：任务 id 与要写入的新状态。正文不动，写的是任务笔记（§6.4）。
    var onTaskStatusChange: (String, TaskStatus) -> Void = { _, _ in }
    /// 悬空任务行行尾的「新建待办」被点：标题就是这一行 `[[ ]]` 里的文字（§6.3）。
    var onNewTask: (String) -> Void = { _ in }
    /// 「转为待办」：把这一行的行内待办转成待办（§6.5）。参数是正文行号。
    var onConvertTodoToTask: (Int) -> Void = { _ in }
    /// 补全查询。
    var completionProvider: (String, Int) -> [CompletionItem]
    /// 采纳补全里的「新建《X》」：打开新建面板（issue #90）。
    ///
    /// 三个参数：标题、要建待办还是笔记（取所选条目的 `createKind`）、
    /// 面板确认与取消时要做什么。**不在这一步建笔记**：面板里还能改标题、选模板、
    /// 选状态与到期。
    var onRequestNewNote: ((String, Bool, NewNoteLinkActions) -> Void)?
    /// ⌘ 点击引用。
    var onOpenLink: (String) -> Void
    /// 补全是否展开。交给外部观察，用于状态栏提示。
    var onCompletionVisibilityChange: ((Bool) -> Void)?
    /// 紧凑排版：去掉正文四周的大留白、不要滚动条、纸面透明。AI 会话的气泡用它（issue #50）。
    var compact: Bool = false
    /// 纸面底色。nil 用系统的 `textBackgroundColor`（所有现有调用都是这个）。
    ///
    /// 只有精修版笔记主窗口（issue #100 试做）传暖白：那一版把正文当纸面，
    /// 标题区与正文要同一块颜色。改这里不影响任何现有调用。
    var paperColor: NSColor? = nil
    /// 源码模式：整篇露源码（issue #119 剪藏的 Markdown 档）。
    ///
    /// 只改「怎么画」（块级 / 行内标记全部按原宽显示、装饰不画），**不动正文、不动撤销栈**。
    /// `nil`（默认）= 不接管：笔记 / 日记 / 待办照旧用 `⌘/` 在本地来回切；
    /// 非 nil = 由外层按阅读档位驱动（剪藏），`⌘/` 走 `onToggleSourceModeRequest`，不直接改视图。
    var showsSource: Bool? = nil
    /// 标题级别上限。剪藏阅读版与大纲传 6（issue #115）；概念笔记 / 日记保持默认 3（S03）。
    var maxHeadingLevel: Int = MarkdownStyler.maxHeadingLevel
    /// 剪藏三档只读的 Space / Shift+Space 翻页（issue #115）。
    /// 只在只读态接管：编辑中、组字中被 `EditorTextView` 让回原行为。
    var readOnlyPagingEnabled: Bool = false
    /// `⌘/` 的接线。nil = 旧行为（本地切 `showsSource`，不动外层状态）。
    /// 剪藏传它把 `⌘/` 接回三档档位（阅读版 ↔ Markdown）：档位是唯一真相，下一次 update 不会翻回。
    var onToggleSourceModeRequest: (() -> Void)? = nil
    /// 高度跟着正文走。给 SwiftUI 的 `sizeThatFits` 用，气泡里不需要内层滚动（issue #50）。
    var autoHeight: Bool = false
    /// 折叠预览最多露几行（issue #102 第 4 条）。nil = 不折叠，按完整正文返回高度。
    ///
    /// 正文始终完整排、完整传给渲染器；这里只决定 SwiftUI 拿到的高度，不截字符串。
    var previewLineLimit: Int? = nil
    /// 用户把预览展开了：仍按 `previewLineLimit` 量两个高度（宽度/字号变了要重算
    /// 「还溢不溢出」），但返回完整高度。
    var previewExpanded: Bool = false
    /// 量完正文后的高度回报。只在 `previewLineLimit` 有值时叫，供界面决定要不要出
    /// 「展开」；同一帧里多次布局只报最后一次。
    var onMeasuredContent: ((EditorContentMeasurement) -> Void)? = nil
    /// 选区停下来后回报选中的文字（防抖见 `QuoteSelection`）。
    ///
    /// 参数是 `nil` 就是「选区没了」：点别处、按方向键让选区塌陷都算（issue #66）。
    /// 不接这个回调的视图（AI 气泡）不报。
    var onTextSelection: ((String?) -> Void)?
    var outlineJump: EditorOutlineJump?
    /// 要恢复的滚动位置与插入点（返回 / 前进时由 `AppState` 下发）。同一 `id` 只应用一次。
    var viewportRestore: EditorViewportRestore?
    /// 滚动条位置或插入点变了（节流 0.25 s）。参数是 `(clipView 纵向偏移, 插入点)`。
    var onViewportChange: ((CGFloat, Int) -> Void)?
    /// 正文可见宽变了（issue #100）。精修稿的标题块按它与正文共用列几何。
    /// 只在真正变化时叫一次，并且排到下一轮 runloop（见 `EditorTextView.onViewportWidthChanged`）。
    var onViewportWidthChange: ((CGFloat) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    /// 当前要写进视图的正文。`liveText` 优先，避免陈旧快照。
    var currentText: String { liveText?() ?? text }

    /// 决定样式的那些外部输入（issue #94）。编辑器拿它与上一轮比，变了就重排。
    var styleSnapshot: EditorStyleSnapshot {
        EditorStyleSnapshot(
            resolvedKeys: resolvedKeys,
            mentions: mentions,
            appearance: appearance,
            fontRevision: fontRevision,
            taskTable: taskTable,
            maxHeadingLevel: maxHeadingLevel
        )
    }

    /// 列宽上限是否生效：只有主编辑区（非紧凑、非自动高度）才跟随外观开关。
    var clampsLineWidth: Bool { !compact && !autoHeight && appearance.lineWidthEnabled }

    #if DEBUG
    /// 仅 DEBUG：这一段建过几个视图。取证脚本用它证明「敲字不再重建视图」。
    nonisolated(unsafe) static var makeCount = 0
    #endif

    func makeNSView(context: Context) -> NSScrollView {
        #if DEBUG
        Self.makeCount += 1
        #endif
        let scrollView = EditorPreviewScrollView()
        scrollView.hasVerticalScroller = !compact && !autoHeight
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.verticalScrollElasticity = autoHeight ? .none : .automatic
        let paper = paperColor ?? .textBackgroundColor
        scrollView.drawsBackground = !compact
        scrollView.backgroundColor = paper
        scrollView.borderType = .noBorder

        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.containerSize = NSSize(
            width: 0,
            height: CGFloat.greatestFiniteMagnitude
        )
        // 紧凑模式仍留出 `ListLayout.gutter` 的左边距：项目符号 / 复选框是挂在正文左缘左侧的，
        // 边距给 0 会被气泡裁掉（issue #50 踩过）。
        textView.baseTextInset = compact
            ? NSSize(width: ListLayout.gutter, height: 1)
            : NSSize(width: 28, height: 24)
        textView.textContainerInset = textView.baseTextInset
        // 列宽上限只管主编辑区（issue #57）：气泡与自动高度按外部给的宽度排。
        textView.managesColumnWidth = !compact && !autoHeight
        textView.limitsLineWidth = clampsLineWidth

        // 富文本：需要区间属性。但粘贴一律降级为纯文本。
        textView.isRichText = true
        textView.importsGraphics = false
        textView.allowsImageEditing = false
        textView.isEditable = editable
        textView.isSelectable = true
        // 撤销由 Coordinator 自管（issue #35）：系统的分组在真实事件循环里不闭合，
        // 整篇输入会合成一步。这里关掉它，避免两套栈互相打架。
        textView.allowsUndo = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.usesRuler = false
        textView.drawsBackground = !compact
        textView.backgroundColor = paper
        textView.insertionPointColor = .labelColor
        textView.font = Theme.bodyFont
        textView.typingAttributes = Theme.typingAttributes()
        textView.string = currentText
        // 剪藏的 Markdown 档：一建视图就是源码态（issue #119）。
        textView.showsSource = showsSource ?? false
        textView.maxHeadingLevel = maxHeadingLevel
        textView.readOnlyPagingEnabled = readOnlyPagingEnabled
        context.coordinator.wire(textView: textView)
        textView.onOpenWikiLink = { [weak coordinator = context.coordinator] title in
            coordinator?.handleOpenLink(title)
        }
        textView.onEscape = { [weak coordinator = context.coordinator] in
            guard let coordinator else { return false }
            return coordinator.dismissCompletion()
        }
        textView.onConvertMention = { [weak coordinator = context.coordinator] in
            guard let coordinator else { return false }
            return coordinator.convertMentionAtCaret()
        }
        textView.onIndentLine = { [weak coordinator = context.coordinator] action in
            guard let coordinator else { return false }
            return coordinator.indentLine(action)
        }
        scrollView.documentView = textView
        context.coordinator.attach(textView: textView, scrollView: scrollView)
        context.coordinator.restyle(force: true)

        // 只读视图（剪藏阅读、AI 气泡）不抢焦点：气泡一多，焦点会被最后一条消息抢走。
        if editable {
            DispatchQueue.main.async {
                textView.window?.makeFirstResponder(textView)
            }
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? EditorTextView else { return }
        textView.annotationSourceId = annotationSourceId

        // 批注条目变了（新建 / 补写 / 改正文）：即使正文与锚点都没变也要重画与更新查看数据。
        context.coordinator.syncAnnotationItems()
        // 外部正文与样式：外部改过正文才同步（issue #34），其余情况比快照决定要不要重排。
        // 两条路都收在 `syncEditorState` 里：正文没变、解析结果变了那一条最容易被漏掉（issue #94）。
        context.coordinator.syncEditorState()

        // 外观开关或字号变了，列宽跟着变（issue #57）：不重算会留着旧行宽。
        textView.managesColumnWidth = !compact && !autoHeight
        textView.limitsLineWidth = clampsLineWidth
        textView.updateColumnLayout()
        // 主题 / 深浅外观切了之后纸面要跟着变（issue #108）。重建视图会丢掉未落库的键入，
        // 所以只改底色；不传 `paperColor` 的调用仍跟着系统 `textBackgroundColor`。
        // 剪藏的 Markdown 档 / 阅读版切换（issue #119）：只改画法，不碰正文与撤销栈。
        // 重排走 `restyle` 那一套（它自己处理组字期间让路），这里不直接改属性。
        // `showsSource == nil` = 不接管（笔记 / 日记 / 待办），不碰视图的源码开关。
        if let showsSource { context.coordinator.syncSourceMode(showsSource) }
        if textView.maxHeadingLevel != maxHeadingLevel { textView.maxHeadingLevel = maxHeadingLevel }
        textView.readOnlyPagingEnabled = readOnlyPagingEnabled
        if let paperColor {
            if scrollView.backgroundColor != paperColor { scrollView.backgroundColor = paperColor }
            if textView.backgroundColor != paperColor { textView.backgroundColor = paperColor }
        }
        context.coordinator.scrollToOutlineHeading(outlineJump)
        // 返回 / 前进：把滚动位置与插入点挪回去。同一个 id 只应用一次。
        context.coordinator.applyViewportRestore(viewportRestore)
    }

    /// 气泡高度：按给定宽度把正文排完，返回实际高度（issue #50）。
    ///
    /// 只在 `autoHeight` 时生效；编辑器本体不走这条路（它是滚动视图，自己撑满）。
    /// 有 `previewLineLimit` 时完整正文照样排完（要量两个高度、判断溢不溢出），
    /// 只是没展开就只把前 N 行的高度交给 SwiftUI（issue #102 第 4 条）。
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        guard autoHeight, let textView = nsView.documentView as? NSTextView else { return nil }
        let width = proposal.width ?? nsView.bounds.width
        guard width > 1 else { return nil }
        context.coordinator.parent = self
        let heights = context.coordinator.measuredHeights(
            of: textView, width: width, previewLineLimit: previewLineLimit
        )
        let clamped = previewLineLimit != nil && !previewExpanded
            && ChatBubbleLayout.exceedsPreview(
                fullHeight: heights.full, previewHeight: heights.preview
            )
        if let previewLineLimit {
            context.coordinator.publishMeasurement(
                EditorContentMeasurement(
                    width: width,
                    fullHeight: heights.full,
                    previewHeight: heights.preview
                ),
                previewLineLimit: previewLineLimit,
                collapsed: clamped,
                scrollView: nsView as? EditorPreviewScrollView
            )
        }
        let height = clamped ? heights.preview : heights.full
        return CGSize(width: width, height: max(1, height))
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    // MARK: - Coordinator

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NoteEditorView
        private(set) weak var textView: EditorTextView?
        private weak var scrollView: NSScrollView?
        private let completion = CompletionPanelController()
        /// 选区批注浮层（工具栏 / 就地输入 / 查看）。未接线的面为 nil。
        private(set) var annotationPopover: AnnotationPopoverController?
        /// 上一次传入的批注条目与锚点。批注变化只更新自绘区间，不做全篇 restyle：
        /// 全篇属性重写会让 TextKit 2 作废整篇布局，滚动中保存高亮会把文档高度估算拍回去、
        /// 滚动位置被夹走，高亮坐标也跟着错（issue #122）。
        private var lastAnnotationItems: [AnnotationEditorItem] = []
        private var lastAnnotationAnchors: [AnnotationAnchor] = []
        /// 当前浮层对应的原文区间（滚动时用来重算位置 / 判断是否滚出视口）。
        private var annotationAnchorRange: NSRange?

        /// 这篇笔记专用的撤销栈（issue #35）。换笔记即随视图一起丢弃。
        private var undoStack = EditorUndoStack()

        private var isApplyingStyles = false
        private var lastOutlineJumpID: UUID?

        // MARK: 视图位置回报与恢复（issue #71）

        /// 滚动位置回报的节流间隔。滚动与选区变化共用这一道。
        static let viewportThrottle: TimeInterval = 0.25
        private var viewportObserver: NSObjectProtocol?
        private var viewportWork: DispatchWorkItem?
        private var lastViewportReportAt: Date?
        /// 正在按 `viewportRestore` 挪位置：期间不回报，免得自己把自己的位置覆盖掉。
        private var isApplyingViewport = false
        private var lastAppliedViewportRestoreID: Int?

        func scrollToOutlineHeading(_ jump: EditorOutlineJump?) {
            guard let jump, jump.id != lastOutlineJumpID, let textView else { return }
            lastOutlineJumpID = jump.id
            let length = textView.string.utf16.count
            guard !textView.hasMarkedText(), !textView.isComposingText,
                  jump.source.utf16.elementsEqual(textView.string.utf16),
                  jump.location >= 0, jump.location < length,
                  jump.length >= 0, jump.location + jump.length <= length else { return }
            let range = NSRange(location: jump.location, length: jump.length)
            textView.scrollRangeToVisible(NSRange(location: jump.location, length: max(1, jump.length)))
            // 批注引文跳转带长度：只读的剪藏阅读版也要能选中那段引文。
            guard jump.movesCaret, textView.isEditable || jump.length > 0 else { return }
            // 精修稿（issue #100）：大纲在右栏页签里，点一条要「落到那一段接着写」。
            // 点在右栏按钮上，焦点不在编辑器，所以插入点与键盘焦点一起交回去。
            // 排到下一轮：这里从 `updateNSView` 进来，正在布局途中。
            DispatchQueue.main.async { [weak self, weak textView] in
                guard let self, let textView, textView.window != nil,
                      jump.source.utf16.elementsEqual(textView.string.utf16)
                else { return }
                textView.setSelectedRange(range)
                if textView.isEditable { textView.window?.makeFirstResponder(textView) }
                self.parent.onViewportChange?(textView.enclosingScrollView?.contentView.bounds.origin.y ?? 0, jump.location)
            }
        }
        /// 整篇重排跑过的次数。用例用它证明「光标在普通段落之间移动不重排整篇」（S68）。
        private(set) var restyleCount = 0
        /// 正在执行撤销/重做：此时正文变化不再记成新操作。
        private var isApplyingUndo = false

        /// 本次正文变化是不是用户键入。
        ///
        /// 命令链路（手改任务行的方括号 = 一次状态命令，§6.4 第 5 条）只解释用户编辑：
        /// 外部整体替换正文（`applyExternalText`：改名、导入、同步合并）与撤销 / 重做重放
        /// 都直接写 `textView.string`，不经 `shouldChangeText`，这里因此是 false。
        /// 没有这条边界，远端旧日记正文就能把任务状态改回去（§6.1）。
        private var isUserTypedEdit = false
        /// 上一次看到的任务行方括号：任务 id → `[x]` 为 true。命令链路拿它当「改之前」。
        ///
        /// 按任务 id 比，不按行号：回车续行、插一行、改一行标题都会挪行号。
        private var lastTaskCheckboxCharacters: [String: Bool] = [:]
        /// 上一次改动后的正文。新操作的第一步拿它当 before。
        private var lastChangeLength = 0
        /// 自本次操作开始以来改动过的字符数（取绝对值）。
        private var charactersSinceBreak = 0
        /// 停笔后提交本次操作的定时器。
        private var idleCommitWork: DispatchWorkItem?
        /// 选区引用的防抖定时器（issue #58 R4）。
        private var quoteWork: DispatchWorkItem?
        /// 最后一次键入所在的段落。光标换段落时提交本次操作。
        private var lastEditParagraph: NSRange?
        /// 正在进行中的一次修改操作。
        private struct PendingEdit {
            var before: String
            var caretBefore: Int
            var name: String
        }
        private var pendingEdit: PendingEdit?
        /// 上一次改完的正文，用于下一次的 before。
        private var lastKnownText: String = ""
        /// 改动前记录的光标位置（`shouldChangeText` 里取）。
        private var caretBeforeChange: Int = 0
        /// 本次改动插入的文字（删除时为空）。步长判定用它。
        private var insertedTail: String = ""

        var canUndo: Bool { undoStack.canUndo || pendingEdit != nil }
        var canRedo: Bool { pendingEdit == nil && undoStack.canRedo }
        private var completionRange: NSRange?
        private var currentQuery: String = ""
        /// 上一次算出来的行内语法标记（带归属区间）。光标在段内进出时要它。
        private var lastInlineMarks: [InlineSyntaxMark] = []
        /// 上一次算出来的围栏行（整行 + 它在块里的角色）。渲染态整行折殁，光标进去才恢复。
        private var lastFenceLines: [CodeFenceLine] = []
        /// 上一次算出来的 Setext 下划线行（`甲\n---` 的第二行）。与围栏行同一套折殁规则。
        private var lastSetextUnderlines: [NSRange] = []
        /// 上一次算出来的分隔符行（`---` / `***` / `___`，issue #71）。
        private var lastThematicBreaks: [MarkdownStyler.ThematicBreak] = []
        /// 上一次算出来的「带标记行的行首缩进」。光标移动不走它，但它必须一直压着（issue #41）。
        private var lastLineIndents: [NSRange] = []
        /// 上一次算出来的列表行（含缩进与标记区间），光标移动时重算压宽。
        private var lastListMarkers: [ListMarker] = []
        /// 上一次算出来的引用前缀与层级。
        private var lastQuoteMarks: [QuoteMark] = []
        /// 上一次算出来的表格块。光标换行时要在「露源码 / 渲染」之间切换。
        private var lastTableBlocks: [TableBlock] = []
        /// 上一次走自绘换行表的块区间（issue #79 P2a）。光标进出表格块时它变了，要整篇重排：
        /// 旧渲染与折殁态的块高差一整张表，只补字色会把表格叠成一团。
        private var lastWrappedTableRanges: [NSRange] = []
        /// 上一次算出来的标题前缀区间（`#` 加其后空格）。光标换行时重算压宽。
        private var lastHeadingMarkers: [NSRange] = []
        /// 上一次算出来的反斜杠转义区间（issue #115）。
        private var lastEscapeMarkers: [NSRange] = []
        /// 上一次落进光标段落的那一组反斜杠转义标记（决定要不要整篇重排露 / 藏）。
        ///
        /// 记区间而不是布尔：从含转义的段落 A 直接移到同样含转义的相邻段落 B 时，
        /// 「有没有转义」两边都是 true，布尔值不变会漏掉重排，A 的反斜杠就露着、B 的还藏着。
        private var lastCaretEscapeMarkers: [NSRange] = []
        /// 上一次的分桶依据，避免同段落内的每次光标移动都重设属性。
        private var lastCaretParagraph: NSRange?
        /// 行内标记按「光标是否落在这一处」切，同一段内挪光标也要重刷，所以要记选区。
        private var lastCaretKey: String = "none"
        /// 上一次光标落在哪条折殁行（围栏行 / Setext 下划线）上（不相交为 nil）。
        /// 换了一条就要整篇重排一次（S65 / S83）。记区间而不是布尔：从一条折殁行直接移到
        /// 另一条时布尔值不变，会漏掉新进的那条的几何还原。
        private var lastCollapsedCaretRange: NSRange?

        /// 吸附自己也在改选区，回调会重入一次，用它挡住。
        private var isSnappingSelection = false
        /// 上一次算出来的图片段落（含文件地址与原始尺寸）。列宽变了只重排这几段。
        private var lastImageParagraphs: [InlineImageParagraph] = []
        /// 算上面那份几何时用的 vault 根。换了就要清解码缓存并重排。
        private var imageVaultRoot: URL?

        /// 上一次回报给外部的正文，用于避免回环。
        fileprivate var lastPublishedText: String = ""
        /// 折叠预览的测量代次（issue #102 第 4 条）。同一帧多次布局只报最后一次。
        private var measurementGeneration = 0
        /// 上一次重排时记下的外部输入（issue #94）。与 `parent.styleSnapshot` 比，变了就重排。
        private var lastStyle = EditorStyleSnapshot()

        /// 已经接受过的外部正文版本号。只增不减。
        private(set) var appliedRevision: Int = 0
        /// 组合态里拒不掉的正文，等组合结束再写。
        private var pendingExternal: (text: String, revision: Int)?
        private var pendingRetries = 0

        init(_ parent: NoteEditorView) {
            self.parent = parent
            self.lastPublishedText = parent.initialText
            self.lastStyle = parent.styleSnapshot
            self.appliedRevision = parent.textRevision
            self.lastAnnotationItems = parent.annotationItems
            self.lastAnnotationAnchors = parent.annotationAnchors
        }

        /// 给定宽度把正文排完，量出需要的高度（`autoHeight` 用）。
        ///
        /// 用 TextKit 2 的 `enumerateTextSegments` 取所有行片段的底边，
        /// 而不是 `usedRect`（TextKit 2 下那个值不可靠）。
        func measuredHeight(of textView: NSTextView, width: CGFloat) -> CGFloat {
            measuredHeights(of: textView, width: width, previewLineLimit: nil).full
        }

        /// 完整正文高度，以及只露前 N 行时的高度（issue #102 第 4 条）。
        ///
        /// `preview` 取第 N 个行片段的底边：8 行就正好在第 8 行结尾裁，不会把第 8 行
        /// 切成半截。行片段少于 N 时两值相等；空正文只算上下 inset。
        func measuredHeights(
            of textView: NSTextView,
            width: CGFloat,
            previewLineLimit: Int?
        ) -> (full: CGFloat, preview: CGFloat) {
            guard let manager = textView.textLayoutManager,
                  let container = textView.textContainer,
                  let storage = textView.textStorage else { return (0, 0) }
            let inset = textView.textContainerInset
            let padding = container.lineFragmentPadding
            let usable = max(1, width - inset.width * 2 - padding * 2)
            container.containerSize = NSSize(width: usable, height: .greatestFiniteMagnitude)
            container.widthTracksTextView = false
            manager.ensureLayout(for: manager.documentRange)
            guard storage.length > 0 else {
                let height = inset.height * 2
                return (height, height)
            }
            // 同一行可能报多个片段（表格、附加属性）；按底边去重，免得把一行数成两行。
            var lineBottoms: [CGFloat] = []
            manager.enumerateTextSegments(in: manager.documentRange, type: .standard, options: []) { _, frame, _, _ in
                if let last = lineBottoms.last, abs(last - frame.maxY) <= 0.5 { return true }
                lineBottoms.append(frame.maxY)
                return true
            }
            let full = (lineBottoms.last ?? 0) + inset.height * 2 + 1
            guard let limit = previewLineLimit, limit > 0, lineBottoms.count > limit else {
                return (full, full)
            }
            let preview = lineBottoms[limit - 1] + inset.height * 2 + 1
            return (full, preview)
        }

        /// 把这一帧量到的高度与「是否裁着」报给 SwiftUI，并锁上内层滚轮。
        ///
        /// 回报排到下一轮，避免在布局途中改 `@State`；代次保证只报最新一份，
        /// 宽度或字号在同一帧又变过一次时，旧的那份不会把「要不要展开」带偏。
        func publishMeasurement(
            _ measurement: EditorContentMeasurement,
            previewLineLimit: Int,
            collapsed: Bool,
            scrollView: EditorPreviewScrollView?
        ) {
            scrollView?.blocksVerticalWheel = collapsed
            measurementGeneration += 1
            let generation = measurementGeneration
            DispatchQueue.main.async { [weak self] in
                guard let self, generation == self.measurementGeneration,
                      self.parent.previewLineLimit == previewLineLimit,
                      let report = self.parent.onMeasuredContent else { return }
                report(measurement)
            }
        }

        /// 外部改了正文（DB 侧改写），同步记录避免被当成用户输入再存一次。
        func didReceiveExternalText(_ text: String) {
            lastPublishedText = text
        }

        /// 正文里的任务行。判定表由外部一次读好传进来，这里不查库（§6.4 第 1 条）。
        private func taskRows(in text: String) -> [TaskRowRef] {
            guard let table = parent.taskTable else { return [] }
            return TaskRefs.rows(in: text, table: table)
        }

        /// 任务 id → 方括号字符。只收有任务 id 的行：悬空行没有可写的任务。
        private func taskCheckboxCharacters(_ rows: [TaskRowRef]) -> [String: Bool] {
            var out: [String: Bool] = [:]
            for row in rows {
                guard let taskId = row.taskId else { continue }
                out[taskId] = row.checked
            }
            return out
        }

        /// 外部写入（外部替换 / 撤销重放）之后把命令链路的「改之前」快照对齐到这份正文。
        ///
        /// 外部写入不解释成状态命令（§6.1），但下一枚用户键入要跟这里比，
        /// 否则一笔外部写入会被误判成「方括号变了」，把远端旧状态又写回去。
        private func resetTaskCommandSnapshot(to text: String) {
            lastTaskCheckboxCharacters = taskCheckboxCharacters(taskRows(in: text))
        }

        /// 用户在源码里手改任务行的方括号 = 一次状态命令：`[x]` → `done`，`[ ]` → `todo`。
        ///
        /// 两道闸：
        /// ① 只解释用户键入（`isUserTypedEdit`，由 `shouldChangeText` 那条路置位）。
        ///    外部整体替换与撤销重放直接写 `textView.string`，不走那条路。
        /// ② 只比「同一个任务」的前后值：按任务 id，不按行号（回车、插行都会挪行号）。
        /// 字符已经改了才对，正文一个字节不回写；状态已经是目标值也不写（§6.1）。
        private func interpretTaskStatusCommands(in text: String, textView: EditorTextView) {
            guard !textView.hasMarkedText() else { return }
            let previous = lastTaskCheckboxCharacters
            let rows = taskRows(in: text)
            lastTaskCheckboxCharacters = taskCheckboxCharacters(rows)
            guard isUserTypedEdit, parent.editable else { return }
            for row in rows {
                guard let taskId = row.taskId,
                      let before = previous[taskId], before != row.checked else { continue }
                let target = TaskStatus.checkboxCommand(checked: row.checked)
                guard row.status != target else { continue }
                parent.onTaskStatusChange(taskId, target)
            }
        }

        /// 外部整体替换正文（改名、别名、批量转换、冲突合并）。
        ///
        /// 替换前必须清空撤销栈（issue #35）：旧栈里的键入动作带着旧正文的 range，
        /// 替换后接着 ⌘Z 会删到别的位置（实测旧代码抛 `NSRangeException`）。
        /// 清完以新正文作为新的起点，与「从磁盘重新载入文档」的语义一致。
        func applyExternalText(_ text: String, to textView: EditorTextView) {
            #if DEBUG
            DebugLog.write("[editor] 外部正文覆盖：旧=\(textView.string.count) 新=\(text.count)"
                + " 有撤销=\(undoStack.canUndo.description)")
            #endif
            resetUndoState(text: text)
            let caret = min(textView.selectedRange().location, (text as NSString).length)
            // `textView.string =` 会走一次 `textDidChange`，别把它记成一步（issue #35）。
            // 同一次写入对外也是「不是用户键入」：方括号不当命令解释（§6.1）。
            isApplyingUndo = true
            isUserTypedEdit = false
            textView.string = text
            textView.setSelectedRange(NSRange(location: caret, length: 0))
            isApplyingUndo = false
            resetTaskCommandSnapshot(to: text)
            didReceiveExternalText(text)
            restyle(force: true)
        }

        // MARK: 外部正文同步（issue #34）

        /// 一次 `updateNSView` 要做的两件事：把外部正文写进视图，必要时重排样式。
        ///
        /// 拆成一个方法是为了能单测（SwiftUI 的 `Context` 造不出来）：
        /// 用例换来 `parent`（新的 `resolvedKeys` / 任务表）再调它，断言引用从虚线变实线。
        ///
        /// 为什么两件事不能合成一件：`syncExternalText` 会因为「正文一样」早退（issue #35，
        /// 早退就是保住 ⌘Z 的那一条），而正文一样的时候外部输入照样会变 —— 新建笔记 / 待办后
        /// `resolvedKeys` 换了，跳过重排的后果是引用停在灰色虚线，切一篇再切回来才好（issue #94）。
        func syncEditorState() {
            let textSync = syncExternalText(parent.currentText, revision: parent.textRevision)
            guard EditorStyleRefresh.needsRestyle(
                textSync: textSync, applied: lastStyle, incoming: parent.styleSnapshot
            ) else { return }
            // 任务表变了（建 / 改名 / 改状态）：任务行的勾选态跟着重算（§6.3）。
            restyle(force: true)
        }

        /// 源码模式（issue #119 剪藏的 Markdown 档）：只改「怎么画」，**不动正文、不动撤销栈**。
        ///
        /// 拆成单独一个方法是为了能单测（SwiftUI 的 `Context` 造不出来）：用例改 `parent.showsSource`
        /// 再调它（`updateNSView` 同一条路）。组字期间 `restyle` 自己会让路，这里不另写一套。
        ///
        /// 组字期间属性不能动（I01–I04），但档位得记下：让 `EditorTextView` 在组字结束后
        /// （`unmarkText` 取消组字不走 `textDidChange`）补一次重排，否则会停在旧档属性。
        /// 源 → 渲染后还要把插入点吸附出刚压宽的前缀（渲染态前缀不得成为插入点落点）。
        ///
        /// - Returns: 这一次真的改了开关（属性可能因组字而稍后才重排）。
        @discardableResult
        func syncSourceMode(_ showsSource: Bool) -> Bool {
            guard let textView, textView.showsSource != showsSource else { return false }
            textView.showsSource = showsSource
            let before = restyleCount
            restyle(force: true)
            guard restyleCount != before else {
                // 组字中，属性未动：记一笔，等组字结束补排。
                textView.wantsRestyleAfterComposition = true
                return true
            }
            // 源 → 渲染：前缀刚被压宽。restyle 期间 `isApplyingStyles` 让选区吸附让了路，
            // 且选区没变、不会自己触发吸附：这里补一次（只动选区，不改正文 / 撤销栈）。
            if !showsSource { snapSelectionToCollapsedPrefix() }
            return true
        }

        /// 只在「外部改写版本号」变化时把正文写进视图。
        ///
        /// 不能用「视图 != 传入值」判：SwiftUI 会把上一轮渲染算出的旧快照再跑一次
        /// `updateNSView`，那时视图里已是用户刚上屏的字，按旧快照重设就把它冲掉。
        ///
        /// 返回值只说「正文有没有真写进视图」，不说「这一轮完了」：
        /// 正文一样时也要让调用方继续比快照（issue #94）。
        @discardableResult
        func syncExternalText(_ text: String, revision: Int) -> EditorTextSync {
            guard revision != appliedRevision else { return .none }
            guard let textView else { return .none }

            // 组合态：先记下，等输入法上屏后再写。组合期重设正文会清掉 marked range，
            // 候选窗被顶掉，正在敲的拼音和后续上屏一起丢。
            if textView.hasMarkedText() {
                pendingExternal = (text, revision)
                pendingRetries = 0
                schedulePendingExternal()
                return .deferred
            }

            appliedRevision = revision
            pendingExternal = nil
            // 内容一样就别动：`applyExternalText` 会清撤销栈，白白丢掉 ⌘Z（issue #35）。
            guard textView.string != text else {
                didReceiveExternalText(text)
                return .unchanged
            }
            applyExternalText(text, to: textView)
            return .replaced
        }

        /// 组合结束后把排队的外部正文落下。
        ///
        /// 只在用户没有继续敲字时落：组合上屏会先过一次 `textDidChange`，
        /// 那里发现正文已经变了，就把这次外部写入作废（用户输入优先）。
        private func commitPendingExternal(_ pending: (text: String, revision: Int)) {
            guard let textView else { return }
            appliedRevision = pending.revision
            pendingExternal = nil
            guard textView.string != pending.text else {
                didReceiveExternalText(pending.text)
                return
            }
            applyExternalText(pending.text, to: textView)
        }

        /// 20 ms 一轮，最多试 5 秒；组合一直不结束就丢掉，宁可不刷新也不打断输入。
        private func schedulePendingExternal() {
            guard pendingExternal != nil else { return }
            guard pendingRetries < 250 else {
                pendingExternal = nil
                return
            }
            pendingRetries += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in
                guard let self, let pending = self.pendingExternal else { return }
                guard let textView = self.textView else { return }
                if textView.hasMarkedText() {
                    self.schedulePendingExternal()
                    return
                }
                self.commitPendingExternal(pending)
            }
        }

        /// 视图被销毁（切换笔记、窗口关闭）时收掉浮层，断开代理。
        func teardown() {
            cancelPasteTitle()
            completion.hide()
            annotationPopover?.teardown()
            annotationPopover = nil
            annotationAnchorRange = nil
            idleCommitWork?.cancel()
            idleCommitWork = nil
            quoteWork?.cancel()
            quoteWork = nil
            viewportWork?.cancel()
            viewportWork = nil
            if let viewportObserver { NotificationCenter.default.removeObserver(viewportObserver) }
            viewportObserver = nil
            pendingEdit = nil
            undoStack.removeAll()
            textView?.onUndo = nil
            textView?.onRedo = nil
            textView?.onWillChange = nil
            textView?.onTaskToggle = nil
            textView?.onAddAnnotation = nil
            textView?.onHighlightSelection = nil
            textView?.onOpenAnnotationMarks = nil
            textView?.onEditAnnotation = nil
            textView?.onOpenAnnotation = nil
            textView?.onRelinkAnnotation = nil
            textView?.onEditorMouseDown = nil
            textView?.onSelectionFinished = nil
            textView?.delegate = nil
            textView = nil
            scrollView = nil
        }

        /// 接线：代理与撤销/重做四个回调。测试也走这里，避免测试另写一份。
        func wire(textView: EditorTextView) {
            textView.delegate = self
            textView.annotationSourceId = parent.annotationSourceId
            textView.onWillChange = { [weak self] caret, inserted in
                self?.willChangeText(caret: caret, inserted: inserted)
            }
            textView.onUndo = { [weak self] in self?.performUndo() ?? false }
            textView.onRedo = { [weak self] in self?.performRedo() ?? false }
            textView.onInsertMarkdownLink = { [weak self] in self?.insertMarkdownLink() ?? false }
            textView.onPasteLink = { [weak self] in self?.pasteWebLink() ?? false }
            textView.canUndoAction = { [weak self] in self?.canUndo ?? false }
            textView.canRedoAction = { [weak self] in self?.canRedo ?? false }
            textView.onToggleSourceMode = { [weak self, weak textView] in
                guard let self, let textView else { return }
                if let request = self.parent.onToggleSourceModeRequest {
                    // 剪藏：三档档位是唯一真相，`⌘/` 只提交切档请求，不改本地视图。
                    // 下一次 `updateNSView` 会把 `showsSource` 同步成新档位，不会翻回去。
                    request()
                    return
                }
                // 外层接管了源码显示（`showsSource != nil`）却没接 `⌘/`：宁可不动作，也不把两处状态写岔。
                guard self.parent.showsSource == nil else { return }
                textView.showsSource.toggle()
                self.restyle(force: true)
            }
            textView.onImageWidthChanged = { [weak self] maxWidth in
                self?.refitInlineImages(maxWidth: maxWidth)
            }
            textView.onColumnWidthChanged = { [weak self] _ in
                self?.refitWrappedTables()
            }
            textView.onViewportWidthChanged = { [weak self] width in
                // 这是从布局链路里报上来的：界面层要改 SwiftUI 状态，只能排到下一轮。
                guard let report = self?.parent.onViewportWidthChange else { return }
                DispatchQueue.main.async { report(width) }
            }
            textView.onCompositionEnded = { [weak self] in
                // 组字结束（尤其是取消）：把组字期间临时露出的表格源码折回去，
                // 并把组字期间挂起的档位切换（issue #119）落地。
                guard let self, let textView = self.textView else { return }
                let before = self.restyleCount
                self.restyle(force: true)
                guard self.restyleCount != before else { return }
                // 源 → 渲染：前缀刚重新压宽，插入点可能还在里面；补一次吸附（与光标移动同一规则）。
                if !textView.showsSource { self.snapSelectionToCollapsedPrefix() }
            }
            // 任务行复选框：正文不动，回调交给上层写任务笔记（§6.4）。
            textView.onTaskToggle = { [weak self] taskId, status in
                self?.parent.onTaskStatusChange(taskId, status)
            }
            // 悬空任务行的「新建待办」：用这一行的标题建待办（§6.3）。
            textView.onNewTask = { [weak self] title in
                self?.parent.onNewTask(title)
            }
            // 「转为待办」：只报行号，建待办与换正文在上层（§6.5）。
            textView.onConvertTodoToTask = { [weak self] line in
                self?.parent.onConvertTodoToTask(line)
            }
            // 引用跳转（只读剪藏 / AI 链接与 ⌘ 点击走同一条）。
            textView.onOpenWikiLink = { [weak self] title in
                self?.handleOpenLink(title)
            }
            textView.onEscape = { [weak self] in
                self?.dismissCompletion() ?? false
            }

            // 选区批注（issue #121）：只有显式接了动作与 noteID 的正文面启用；
            // 剪藏 HTML / AI 气泡（compact / autoHeight）不启用。
            let annotationEnabled = parent.annotationActions != nil
                && parent.annotationSourceId?.isEmpty == false
                && !parent.compact && !parent.autoHeight
            if annotationEnabled, let actions = parent.annotationActions {
                let popover = AnnotationPopoverController(actions: actions)
                annotationPopover = popover
                textView.annotationInteractionEnabled = true
                textView.onAddAnnotation = { [weak self] in self?.beginAnnotationComposer() }
                textView.onHighlightSelection = { [weak self] in self?.highlightCurrentSelection() }
                textView.onOpenAnnotationMarks = { [weak self] marks in self?.openAnnotationViewer(marks: marks) }
                textView.onEditAnnotation = { [weak self] mark in self?.editAnnotationMark(mark) }
                textView.onOpenAnnotation = { [weak self] id in
                    self?.annotationPopover?.actions.openAnnotation?(id)
                    self?.annotationPopover?.hide()
                }
                if actions.relinkAnnotation != nil {
                    textView.onRelinkAnnotation = { [weak self] id in self?.relinkPendingAnnotation(id: id) }
                } else {
                    textView.onRelinkAnnotation = nil
                }
                textView.onEditorMouseDown = { [weak self] in self?.dismissAnnotationPopoverOnEditorMouseDown() }
                textView.onSelectionFinished = { [weak self] in self?.annotationSelectionFinished() }
            } else {
                annotationPopover = nil
                textView.annotationInteractionEnabled = false
                textView.onAddAnnotation = nil
                textView.onHighlightSelection = nil
                textView.onOpenAnnotationMarks = nil
                textView.onEditAnnotation = nil
                textView.onOpenAnnotation = nil
                textView.onRelinkAnnotation = nil
                textView.onEditorMouseDown = nil
                textView.onSelectionFinished = nil
            }
        }

        func attach(textView: EditorTextView, scrollView: NSScrollView) {
            self.textView = textView
            self.scrollView = scrollView
            resetUndoState(text: textView.string, clearStack: false)
            resetTaskCommandSnapshot(to: textView.string)
            observeViewport(scrollView: scrollView)
        }

        // MARK: - 选区批注（issue #121）

        /// 批注条目（ID / 正文 / 定位状态）或锚点变了：只重算批注高亮区间与自绘数据。
        ///
        /// 不走 `restyle`：那会重写全篇属性，TextKit 2 作废整篇布局，长文滚动中保存高亮时
        /// 文档高度估算骤降、滚动位置被夹走，高亮还会按失效布局算到别处（issue #122）。
        func syncAnnotationItems() {
            let interactionEnabled = parent.annotationActions != nil
                && parent.annotationSourceId?.isEmpty == false
                && !parent.compact && !parent.autoHeight
            guard lastAnnotationItems != parent.annotationItems
                    || lastAnnotationAnchors != parent.annotationAnchors
                    || textView?.annotationInteractionEnabled != interactionEnabled else { return }
            lastAnnotationItems = parent.annotationItems
            lastAnnotationAnchors = parent.annotationAnchors
            guard let textView else { return }
            applyAnnotationDecorations(
                to: textView,
                text: textView.string,
                interactionEnabled: interactionEnabled,
                isComposing: textView.hasMarkedText() || textView.isComposingText
            )
        }

        /// 把当前批注输入落到编辑器的自绘数据上（不碰正文属性，不触发布局）。
        private func applyAnnotationDecorations(
            to textView: EditorTextView,
            text: String,
            interactionEnabled: Bool,
            isComposing: Bool
        ) {
            textView.annotationAnchors = parent.annotationAnchors
            textView.annotationInteractionEnabled = interactionEnabled
            guard !isComposing else {
                textView.annotationMarks = []
                textView.annotationRanges = []
                return
            }
            let annotationItems = parent.annotationItems
            if annotationItems.isEmpty {
                textView.annotationPendingItems = []
                textView.annotationMarks = AnnotationMarks.marks(
                    anchors: parent.annotationAnchors, in: text, isComposing: false
                )
            } else {
                textView.annotationPendingItems = annotationItems.filter {
                    !$0.placement.isSourceDeleted && $0.anchor.resolvedRange(in: text) == nil
                }
                textView.annotationMarks = AnnotationMarks.marks(
                    items: annotationItems, in: text, isComposing: false
                )
            }
            textView.annotationRanges = textView.annotationMarks.map(\.range)
        }

        /// 以编辑器当前 noteID、真实选区和当前正文快照采锚点；不遍历窗口猜选区。
        private func captureAnnotationSelection() -> AnnotationSelection? {
            guard let textView, let sourceId = parent.annotationSourceId, !sourceId.isEmpty,
                  !textView.hasMarkedText(), !textView.isComposingText else { return nil }
            return AnnotationSelection.capture(
                text: textView.string,
                range: textView.selectedRange(),
                sourceId: sourceId,
                sourceTitle: parent.annotationSourceTitle
            )
        }

        private func annotationGeometry(
            for range: NSRange
        ) -> (anchor: NSRect, viewport: CGFloat, visible: NSRect) {
            let fallbackVisible = NSScreen.main?.visibleFrame
                ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
            guard let textView else {
                return (.zero, 320, fallbackVisible)
            }
            let viewRect = textView.annotationSelectionRect(for: range)
                ?? textView.visibleRect
            let windowRect = textView.convert(viewRect, to: nil)
            let screenRect = textView.window?.convertToScreen(windowRect) ?? windowRect
            let visible = textView.window?.screen?.visibleFrame ?? fallbackVisible
            let viewport = textView.enclosingScrollView?.contentView.bounds.width ?? textView.viewportWidth
            return (screenRect, max(1, viewport), visible)
        }

        private func annotationSelectionFinished() {
            guard let popover = annotationPopover else { return }
            guard let selection = captureAnnotationSelection() else {
                if popover.mode == .toolbar { popover.hide() }
                return
            }
            let geometry = annotationGeometry(for: selection.range)
            annotationAnchorRange = selection.range
            popover.showToolbar(
                selection: selection,
                anchorRect: geometry.anchor,
                viewportWidth: geometry.viewport,
                visibleFrame: geometry.visible,
                returnFocus: textView
            )
        }

        private func beginAnnotationComposer() {
            guard let popover = annotationPopover, let selection = captureAnnotationSelection() else { return }
            let geometry = annotationGeometry(for: selection.range)
            annotationAnchorRange = selection.range
            popover.beginComposer(
                target: .new(selection.anchor),
                initialText: "",
                anchorRect: geometry.anchor,
                viewportWidth: geometry.viewport,
                visibleFrame: geometry.visible,
                returnFocus: textView
            )
        }

        private func highlightCurrentSelection() {
            guard let popover = annotationPopover, let selection = captureAnnotationSelection() else { return }
            let geometry = annotationGeometry(for: selection.range)
            annotationAnchorRange = selection.range
            popover.showToolbar(
                selection: selection,
                anchorRect: geometry.anchor,
                viewportWidth: geometry.viewport,
                visibleFrame: geometry.visible,
                returnFocus: textView
            )
            _ = popover.performHighlight()
        }

        private func openAnnotationViewer(marks: [EditorAnnotationMark]) {
            guard let popover = annotationPopover, let first = marks.first else { return }
            let geometry = annotationGeometry(for: first.range)
            annotationAnchorRange = first.range
            popover.showViewer(
                marks: marks,
                anchorRect: geometry.anchor,
                viewportWidth: geometry.viewport,
                visibleFrame: geometry.visible,
                returnFocus: textView
            )
        }

        private func editAnnotationMark(_ mark: EditorAnnotationMark) {
            guard let popover = annotationPopover else { return }
            let geometry = annotationGeometry(for: mark.range)
            annotationAnchorRange = mark.range
            popover.editExisting(
                mark,
                anchorRect: geometry.anchor,
                viewportWidth: geometry.viewport,
                visibleFrame: geometry.visible,
                returnFocus: textView
            )
        }

        private func relinkPendingAnnotation(id: String) {
            guard let popover = annotationPopover,
                  let selection = captureAnnotationSelection() else { return }
            _ = popover.relink(annotationId: id, to: selection.anchor)
        }

        private func dismissAnnotationPopoverOnEditorMouseDown() {
            guard let popover = annotationPopover, popover.mode != .hidden else { return }
            if popover.mode == .composer {
                popover.stashAndHide()
            } else {
                popover.hide()
            }
            annotationAnchorRange = nil
        }

        private func annotationEditorDidScroll() {
            guard let popover = annotationPopover, popover.mode != .hidden else { return }
            guard let textView, let range = annotationAnchorRange,
                  let viewRect = textView.annotationSelectionRect(for: range),
                  viewRect.intersects(textView.visibleRect) else {
                popover.editorDidScroll(anchorRect: nil)
                return
            }
            let geometry = annotationGeometry(for: range)
            popover.editorDidScroll(anchorRect: geometry.anchor)
        }

        private func annotationSelectionDidChange() {
            guard let popover = annotationPopover else { return }
            switch popover.mode {
            case .toolbar:
                guard let current = captureAnnotationSelection(),
                      let shown = popover.selection,
                      current.sourceId == shown.sourceId,
                      current.range == shown.range else {
                    popover.hide()
                    return
                }
            case .viewer:
                popover.hide()
            case .composer, .hidden:
                break
            }
        }

        // MARK: 视图位置（issue #71 返回 / 前进）

        /// 监听 clipView 的 bounds：`NSTextView` 是 documentView，自己不动，滚动是 clipView 在变。
        private func observeViewport(scrollView: NSScrollView) {
            if let viewportObserver { NotificationCenter.default.removeObserver(viewportObserver) }
            viewportObserver = nil
            guard parent.onViewportChange != nil || annotationPopover != nil else { return }
            let clip = scrollView.contentView
            clip.postsBoundsChangedNotifications = true
            viewportObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: clip,
                queue: .main
            ) { [weak self] _ in
                self?.scheduleViewportReport()
                self?.annotationEditorDidScroll()
            }
        }

        /// 节流回报：距上次满 0.25 s 就立刻报，否则排一次尾随回报。
        ///
        /// 不用防抖：滚动停下来的那一刻才报，会漏掉「一边滚一边点链接」的那一次。
        private func scheduleViewportReport() {
            guard !isApplyingViewport, parent.onViewportChange != nil else { return }
            let elapsed = Date().timeIntervalSince(lastViewportReportAt ?? .distantPast)
            if elapsed >= Self.viewportThrottle {
                reportViewport()
                return
            }
            guard viewportWork == nil else { return }
            let work = DispatchWorkItem { [weak self] in self?.reportViewport() }
            viewportWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + (Self.viewportThrottle - elapsed), execute: work)
        }

        private func reportViewport() {
            viewportWork?.cancel()
            viewportWork = nil
            lastViewportReportAt = Date()
            guard !isApplyingViewport,
                  let textView,
                  let scrollView,
                  let report = parent.onViewportChange else { return }
            report(scrollView.contentView.bounds.origin.y, textView.selectedRange().location)
        }

        /// 应用一次恢复指令。同一个 `id` 只应用一次。
        func applyViewportRestore(_ restore: EditorViewportRestore?) {
            guard let restore, restore.id != lastAppliedViewportRestoreID else { return }
            guard textView != nil, scrollView != nil else { return }
            lastAppliedViewportRestoreID = restore.id
            isApplyingViewport = true
            // 等这一轮 SwiftUI 提交与排版走完再动滚动：此刻 documentView 的高度还是旧的，
            // 拿它夹取会把目标位置算成 0。
            DispatchQueue.main.async { [weak self] in
                self?.applyScroll(restore, attempt: 0)
            }
        }

        private func applyScroll(_ restore: EditorViewportRestore, attempt: Int) {
            guard let textView, let scrollView else {
                isApplyingViewport = false
                return
            }
            scrollView.layoutSubtreeIfNeeded()
            let clip = scrollView.contentView
            // 目标 y 夹在「0 … 正文底部」之间。
            let maxY = max(0, textView.frame.height - clip.bounds.height)
            let targetY = max(0, min(restore.scrollY, maxY))
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: targetY))
            scrollView.reflectScrolledClipView(clip)

            // 正文还没有完全排完时，documentView 高度不够，位置会被夹小。再补一次。
            if attempt == 0, abs(clip.bounds.origin.y - restore.scrollY) > 1 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                    self?.applyScroll(restore, attempt: 1)
                }
                return
            }

            let length = (textView.string as NSString).length
            textView.setSelectedRange(NSRange(location: max(0, min(restore.caret, length)), length: 0))
            // 设选区会让编辑器自己滚到光标处：最后再夹一次，以恢复的滚动位置为准。
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: targetY))
            scrollView.reflectScrolledClipView(clip)
            isApplyingViewport = false
            // 刚恢复完不该马上回报一次：那会把用户的滚动当成新位置记下来。
            lastViewportReportAt = Date()
        }

        // MARK: 撤销（issue #35）

        /// 重置撤销状态。外部整体替换正文时连栈一起清。
        private func resetUndoState(text: String, clearStack: Bool = true) {
            // 外部整体替换 / 换笔记：晚到的粘贴标题不许写到新正文上（issue #102 第 8 条）。
            cancelPasteTitle()
            if clearStack { undoStack.removeAll() }
            pendingEdit = nil
            lastKnownText = text
            lastChangeLength = (text as NSString).length
            charactersSinceBreak = 0
            lastEditParagraph = nil
            idleCommitWork?.cancel()
            idleCommitWork = nil
        }

        /// `shouldChangeText` 回调：记下改动前光标与这次插入的文字。
        func willChangeText(caret: NSRange, inserted: String?) {
            guard !isApplyingUndo, parent.editable else { return }
            // 用户动过正文（在任何位置）：那次粘贴的标题不再补（「没有中间编辑」才算同一步）。
            if !isApplyingPasteTitle { cancelPasteTitle() }
            // 粘贴转换与它自己的补标题各自收尾，不参与「打字」的撤销切分。
            if isApplyingPasteEdit || isApplyingPasteTitle { return }
            isUserTypedEdit = true
            caretBeforeChange = caret.location
            insertedTail = String((inserted ?? "").suffix(4))
            if pendingEdit == nil {
                pendingEdit = PendingEdit(
                    before: lastKnownText,
                    caretBefore: caret.location,
                    name: "打字"
                )
            }
        }

        /// 一次正文改动之后：更新本次操作、按规则决定是否收尾。由 `textDidChange` 调。
        private func noteEdit(text: String) {
            guard !isApplyingUndo, !isApplyingPasteEdit, !isApplyingPasteTitle, parent.editable else { return }
            if pendingEdit == nil {
                pendingEdit = PendingEdit(
                    before: lastKnownText,
                    caretBefore: caretBeforeChange,
                    name: "打字"
                )
            }
            let newLength = (text as NSString).length
            charactersSinceBreak += abs(newLength - lastChangeLength)
            lastChangeLength = newLength
            lastKnownText = text
            if UndoPolicy.shouldBreak(tail: insertedTail, charactersSinceBreak: charactersSinceBreak) {
                commitPendingEdit()
            } else {
                scheduleIdleCommit()
            }
            if let textView {
                lastEditParagraph = paragraphRange(at: textView.selectedRange().location)
            }
        }

        /// 给正在进行的操作换个名字（勾选待办、转换提及……），并立刻收尾。
        private func commitPendingEdit(named name: String? = nil) {
            if let name { pendingEdit?.name = name }
            commitPendingEdit()
        }

        /// 把进行中的一次操作压进撤销栈。
        func commitPendingEdit() {
            idleCommitWork?.cancel()
            idleCommitWork = nil
            charactersSinceBreak = 0
            guard let pending = pendingEdit, let textView else { return }
            pendingEdit = nil
            let after = textView.string
            undoStack.record(EditorUndoStep(
                before: pending.before,
                after: after,
                caretBefore: pending.caretBefore,
                caretAfter: textView.selectedRange().location,
                name: pending.name
            ))
            lastKnownText = after
            lastChangeLength = (after as NSString).length
        }

        /// 停笔一会儿也算一步：长句中间没有标点时，不该把整段合成一步。
        private func scheduleIdleCommit() {
            idleCommitWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.commitPendingEdit()
            }
            idleCommitWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + UndoPolicy.idleInterval, execute: work)
        }

        /// `⌘Z`。先收掉正在打的这一段，再退一步。
        func performUndo() -> Bool {
            // 撤销过就不再追晚到的标题（用户已经回到粘贴之前的正文）。
            cancelPasteTitle()
            commitPendingEdit()
            guard let textView, let step = undoStack.takeUndo() else { return false }
            apply(text: step.before, caret: step.caretBefore, to: textView)
            return true
        }

        /// `⌘⇧Z`。
        func performRedo() -> Bool {
            cancelPasteTitle()
            commitPendingEdit()
            guard let textView, let step = undoStack.takeRedo() else { return false }
            apply(text: step.after, caret: step.caretAfter, to: textView)
            return true
        }

        /// 把一步撤销/重做写回编辑器。
        ///
        /// 整体替换正文，不走 `NSTextView` 的撤销栈：快照不会失效，
        /// 外部改过正文也不会删错位置。
        private func apply(text: String, caret: Int, to textView: EditorTextView) {
            isApplyingUndo = true
            // 撤销 / 重做重放的方括号不是命令：状态不跟着回退（§11「撤销不覆盖状态变化」）。
            isUserTypedEdit = false
            let location = min(max(0, caret), (text as NSString).length)
            textView.string = text
            textView.setSelectedRange(NSRange(location: location, length: 0))
            isApplyingUndo = false
            lastKnownText = text
            lastChangeLength = (text as NSString).length
            charactersSinceBreak = 0
            pendingEdit = nil
            lastEditParagraph = paragraphRange(at: location)
            resetTaskCommandSnapshot(to: text)
            didReceiveExternalText(text)
            restyle(force: true)
            parent.onChange(text)
        }

        /// ⌘K 取地址用的剪贴板。测试里替换掉，不碰真实剪贴板。
        var clipboardText: () -> String? = { NSPasteboard.general.string(forType: .string) }

        /// `⌘K`：把选区包成 Markdown 链接。走 `shouldChangeText`，可撤销。
        ///
        /// 三条分支（见 `MarkdownLinkInserter.edit`）：有选区则有地址时选区停在文字上、
        /// 没地址时光标进括号；没选区时插入 `[](地址)`，光标停在方括号里等标题。
        func insertMarkdownLink() -> Bool {
            guard let textView,
                  let edit = MarkdownLinkInserter.edit(
                      selection: textView.selectedRange(),
                      text: textView.string,
                      clipboard: clipboardText()
                  ) else { return false }
            guard textView.shouldChangeText(in: edit.range, replacementString: edit.replacement) else {
                return false
            }
            textView.textStorage?.replaceCharacters(in: edit.range, with: edit.replacement)
            textView.didChangeText()
            textView.setSelectedRange(edit.selection)
            // 一次插入 = 一步撤销（issue #35）。
            commitPendingEdit(named: "插入链接")
            return true
        }

        // MARK: 粘贴链接（issue #102 第 8 条）

        /// 抓网页标题的入口。`nil` 表示不抓（单测直接调 `applyPastedPageTitle` 验状态机）。
        var pageTitle: ((String) async -> String?)? = { url in
            await ClipFetchService.fetchPageTitle(raw: url)
        }

        /// 等标题回来时认哪些东西：那一次粘贴的撤销步、改完的正文、空标题槽。
        /// 任何一项对不上就不写（手改 / 撤销 / 换笔记 / 外部替换都算）。
        private struct PendingPasteTitle {
            /// 每一次粘贴的编号。连粘两次时，前一次晚到的标题不许写进后一次的空槽。
            var id: UUID
            var textAfter: String
            var step: EditorUndoStep
            var titleSlot: NSRange
            var expectedLink: String
            /// 粘贴时这一篇的正文版本号。换笔记 / 外部改写后版本号会变，晚到的标题就不写了。
            var documentRevision: Int
        }
        private var pendingPasteTitle: PendingPasteTitle?
        private var pasteTitleTask: Task<Void, Never>?
        /// 正在写「粘贴链接」这一次整体替换：不参与「打字」的撤销切分。
        private var isApplyingPasteEdit = false
        /// 正在异步补标题：不取消自己那次粘贴的 token，也不记成新操作。
        private var isApplyingPasteTitle = false

        /// `⌘V` / 菜单「粘贴」：剪贴板是一条 http(s) 地址时转成 Markdown 链接。
        ///
        /// 返回 false 时调用方走 `super.paste`：代码里、已有链接的任何位置（标签 / 地址档 /
        /// 图片说明 / 自动链接）、整段复制的正文 / 多行 / 已经是 Markdown 链接的文本都退回原生粘贴。
        @discardableResult
        func pasteWebLink() -> Bool {
            guard parent.editable, let textView,
                  !textView.hasMarkedText(), !textView.isComposingText else { return false }
            let text = textView.string
            // 已有链接的区间要解析器给：标签里、`]` 与 `(` 之间粘贴会套出坏链接。
            let spans = MarkdownStyler.analyze(text, maxHeadingLevel: textView.maxHeadingLevel)
            guard let conversion = PasteLinkConverter.conversion(
                      clipboard: clipboardText(),
                      text: text,
                      selection: textView.selectedRange(),
                      codeBlocks: textView.codeBlockRanges,
                      inlineCodes: textView.inlineCodeRanges,
                      linkRanges: spans.markdownLinks + spans.images
                  ) else { return false }
            return applyPasteConversion(conversion)
        }

        /// 写回一次粘贴转换，并把它记成单独一步撤销。
        ///
        /// 「打字」那一段先收尾：粘贴不跟前面的键入合成一步（与 ⌘K 一致）。
        private func applyPasteConversion(_ conversion: PasteLinkConverter.Conversion) -> Bool {
            guard let textView else { return false }
            commitPendingEdit()
            let edit = conversion.edit
            let before = textView.string
            let caretBefore = textView.selectedRange().location
            isApplyingPasteEdit = true
            guard textView.shouldChangeText(in: edit.range, replacementString: edit.replacement) else {
                isApplyingPasteEdit = false
                return false
            }
            textView.textStorage?.replaceCharacters(in: edit.range, with: edit.replacement)
            textView.didChangeText()
            textView.setSelectedRange(edit.selection)
            isApplyingPasteEdit = false
            recordPasteEdit(name: "粘贴链接", before: before, caretBefore: caretBefore, caretAfter: edit.selection.location)
            if let empty = conversion.emptyTitle {
                startPasteTitleFetch(
                    url: conversion.url,
                    titleSlot: empty.titleSlot,
                    expectedLink: edit.replacement
                )
            }
            return true
        }

        /// 整体替换自己记一步，不走 `UndoPolicy` 的「打字」切分。
        private func recordPasteEdit(name: String, before: String, caretBefore: Int, caretAfter: Int) {
            idleCommitWork?.cancel()
            idleCommitWork = nil
            pendingEdit = nil
            charactersSinceBreak = 0
            guard let textView else { return }
            let after = textView.string
            lastKnownText = after
            lastChangeLength = (after as NSString).length
            lastEditParagraph = paragraphRange(at: caretAfter)
            undoStack.record(EditorUndoStep(
                before: before, after: after, caretBefore: caretBefore, caretAfter: caretAfter, name: name
            ))
        }

        /// 空标题时抓一次网页标题。抓不到就留着空方括号，不改正文。
        private func startPasteTitleFetch(url: String, titleSlot: NSRange, expectedLink: String) {
            cancelPasteTitle()
            guard let textView, let step = undoStack.lastUndoStep else { return }
            let id = UUID()
            pendingPasteTitle = PendingPasteTitle(
                id: id,
                textAfter: textView.string,
                step: step,
                titleSlot: titleSlot,
                expectedLink: expectedLink,
                documentRevision: parent.textRevision
            )
            // 没有抓取入口（单测）时 token 照样立好，由 `applyPastedPageTitle` 直接驱动状态机。
            guard let pageTitle else { return }
            pasteTitleTask = Task { [weak self] in
                guard let self else { return }
                let title = await pageTitle(url)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    _ = self.applyPastedPageTitle(title ?? "", id: id)
                }
            }
        }

        /// 标题回来之后能不能写。不能写就丢掉，绝不改别的笔记 / 别的位置。
        ///
        /// 六道闸：
        /// 1. 那次粘贴的 token 还在（没被手改 / 撤销 / 外部替换取消）；
        /// 2. 正文还是粘贴完那一份（没被别处改过、没撤销）；
        /// 3. 粘贴那一步还是撤销栈顶（没被后面的编辑盖住）；
        /// 4. `[]` 还是空的（用户没自己填）；
        /// 5. 整条 `[](地址)` 一字未动（没被删 / 改 / 换链接）；
        /// 6. 不在组字、不是只读。
        ///
        /// 写进去并进粘贴那一步：一次 ⌘Z 连标题一起退（见 `EditorUndoStack.amendLast`）。
        func applyPastedPageTitle(_ title: String) -> Bool {
            guard let id = pendingPasteTitle?.id else { return false }
            return applyPastedPageTitle(title, id: id)
        }

        private func applyPastedPageTitle(_ title: String, id: UUID) -> Bool {
            guard let pending = pendingPasteTitle, pending.id == id else { return false }
            cancelPasteTitle()
            guard parent.editable, let textView,
                  !textView.hasMarkedText(), !textView.isComposingText,
                  parent.textRevision == pending.documentRevision,
                  textView.string == pending.textAfter,
                  undoStack.lastUndoStep == pending.step else { return false }
            let label = PasteLinkConverter.titleLabel(from: title)
            guard !label.isEmpty else { return false }
            let ns = textView.string as NSString
            let slot = pending.titleSlot
            let linkRange = NSRange(
                location: slot.location - 1, length: (pending.expectedLink as NSString).length
            )
            guard slot.location >= 1, slot.location + slot.length <= ns.length,
                  linkRange.location + linkRange.length <= ns.length,
                  ns.substring(with: slot).isEmpty,
                  ns.substring(with: linkRange) == pending.expectedLink else { return false }

            let caretBefore = textView.selectedRange().location
            isApplyingPasteTitle = true
            guard textView.shouldChangeText(in: slot, replacementString: label) else {
                isApplyingPasteTitle = false
                return false
            }
            textView.textStorage?.replaceCharacters(in: slot, with: label)
            textView.didChangeText()
            let inserted = (label as NSString).length
            var caret = caretBefore
            if caretBefore > slot.location {
                caret += inserted
            } else if caretBefore == slot.location {
                caret = slot.location + inserted
            }
            caret = min(max(0, caret), (textView.string as NSString).length)
            textView.setSelectedRange(NSRange(location: caret, length: 0))
            isApplyingPasteTitle = false
            undoStack.amendLast(after: textView.string, caretAfter: caret)
            lastKnownText = textView.string
            lastChangeLength = (textView.string as NSString).length
            lastEditParagraph = paragraphRange(at: caret)
            return true
        }

        /// 晚到的标题不再等、也不再生效。手改、撤销、换笔记、外部替换都走这里。
        private func cancelPasteTitle() {
            pasteTitleTask?.cancel()
            pasteTitleTask = nil
            pendingPasteTitle = nil
        }

        /// Tab / Shift+Tab：行级缩进 / 反缩进（issue #66）。
        ///
        /// 规则全在 `IndentCommand`（纯函数，不碰视图）：一级 = 2 个空格，列表 / 待办 / 有序
        /// 最多 5 级；围栏代码块里只补空格。这里只负责写回正文、放选区、记撤销。
        ///
        /// 返回 false 时交回 `NSTextView` 的默认行为（只读、组字中、AI 气泡）。
        /// 返回 true 但什么都没改（已经到顶）—— 不能退回去插一个字面 tab。
        func indentLine(_ action: IndentCommand.Action) -> Bool {
            guard parent.editable, let textView,
                  !textView.hasMarkedText(), !textView.isComposingText else { return false }
            guard let edit = IndentCommand.edit(
                in: textView.string,
                selection: textView.selectedRange(),
                action: action,
                codeBlocks: textView.codeBlockRanges,
                listMarkers: textView.listMarkers
            ) else { return true }
            guard textView.shouldChangeText(in: edit.range, replacementString: edit.replacement) else {
                return true
            }
            textView.textStorage?.replaceCharacters(in: edit.range, with: edit.replacement)
            textView.didChangeText()
            textView.setSelectedRange(edit.selection)
            // 一次缩进 = 一步撤销（issue #35）：多行也是一处替换，不拆成每行一步。
            commitPendingEdit(named: action == .indent ? "缩进" : "取消缩进")
            return true
        }

        /// 选区停下来后把选中的文字交给外部（AI 面板自动引用，issue #58 R4）。
        ///
        /// 每次选区变化都重排一次定时器，只有最后一次真的报出去，这就是防抖。
        /// 判什么由 `QuoteSelection.change` 答：选中一段报文字，选区没了报 `nil`
        /// （issue #66：取消选中要连自动引用一起取消），组字与纯空白一律不报。
        private func scheduleQuoteReport() {
            quoteWork?.cancel()
            quoteWork = nil
            guard let textView, let report = parent.onTextSelection else { return }
            guard !textView.isComposingText, !textView.hasMarkedText() else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self, let textView = self.textView else { return }
                let composing = textView.isComposingText || textView.hasMarkedText()
                switch QuoteSelection.change(
                    selection: textView.selectedRange(), text: textView.string, composing: composing
                ) {
                case .ignore: return
                case .quote(let text): report(text)
                case .cleared: report(nil)
                }
            }
            quoteWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + QuoteSelection.debounce, execute: work)
        }

        /// `⌘⇧K`：把光标所在提及转成 `[[引用]]`。走 `shouldChangeText`，可撤销。
        func convertMentionAtCaret() -> Bool {
            guard let textView,
                  let range = textView.mentionRangeAtCaret(),
                  let decoration = parent.mentions.first(where: { $0.range == range }) else {
                return false
            }
            let replacement = "[[\(decoration.title)]]"
            guard textView.shouldChangeText(in: range, replacementString: replacement) else { return false }
            textView.textStorage?.replaceCharacters(in: range, with: replacement)
            textView.didChangeText()
            textView.setSelectedRange(NSRange(
                location: range.location + (replacement as NSString).length,
                length: 0
            ))
            // 一次转换 = 一步撤销（issue #35）。
            commitPendingEdit(named: "转换提及")
            return true
        }

        func handleOpenLink(_ title: String) {
            parent.onOpenLink(title)
        }

        func dismissCompletion() -> Bool {
            var handled = false
            if let popover = annotationPopover, popover.mode != .hidden {
                if popover.mode == .composer {
                    popover.escape()
                } else {
                    popover.hide()
                }
                handled = true
            }
            if completion.isVisible {
                completion.hide()
                parent.onCompletionVisibilityChange?(false)
                handled = true
            }
            return handled
        }

        // MARK: 样式

        /// 重排全篇属性。
        ///
        /// 语法标记按光标段落分两组：光标所在段落用可读色，其余段落 `.clear`
        /// （字符宽度不变，文本一个不动）。光标移动不走这里，走 `refreshSyntaxMarksForCaret`。
        func restyle(force: Bool) {
            let traceStart = StyleTrace.enabled ? CFAbsoluteTimeGetCurrent() : 0
            defer {
                if StyleTrace.enabled, let storage = textView?.textStorage {
                    StyleTrace.log(
                        ms: (CFAbsoluteTimeGetCurrent() - traceStart) * 1000,
                        chars: storage.length
                    )
                }
            }
            guard let textView, let storage = textView.textStorage else { return }
            guard !isApplyingStyles else { return }
            // 中文输入法组合期间不改属性、不重设 typingAttributes（I01–I04）。
            guard !textView.hasMarkedText(), !textView.isComposingText else { return }
            isApplyingStyles = true
            defer { isApplyingStyles = false }
            let previousHeight = textView.frame.height
            let previousOrigin = textView.enclosingScrollView?.contentView.bounds.origin
            restyleCount += 1
            // 这一轮已经把挂起的档位重排落地（含组字结束后的补排）。
            textView.wantsRestyleAfterComposition = false

            let text = storage.string
            lastPublishedText = text
            lastStyle = parent.styleSnapshot

            // 解析 + 逐行扫描 + 表格识别收在一次，并按正文缓存（issue #50）：
            // 长文切换、只读 ↔ 编辑来回切时不再重算整篇。
            let plan = EditorStylePlan.plan(for: text, maxHeadingLevel: parent.maxHeadingLevel)
            let scan = plan.scan
            let spans = plan.spans
            let wikis = parent.rendersWikiLinks ? WikiScanner.scan(text) : []
            let listMarkers = scan.listMarkers
            let lineIndents = scan.indents
            let quoteMarks = scan.quotes
            let tableBlocks = plan.tables
            let thematicBreaks = scan.thematicBreaks
            let fullRange = NSRange(location: 0, length: storage.length)
            let caretParagraph = parent.editable ? paragraphRange(at: textView.selectedRange().location) : nil
            let caret = parent.editable ? textView.selectedRange() : nil
            // 行内标记：渲染态压宽，光标落进那一段才露出（对齐 Typora）。
            let inlineMarks = MarkdownStyler.inlineSyntaxMarks(in: text, spans: spans, links: wikis)
            // 源码模式（⌘/）：所有标记恢复原宽，装饰一律不画。
            let expanded = textView.showsSource
            // 分隔符行的「已折殁区间」：光标行与源码模式不算（判据与 `applyThematicBreaks` 一致）。
            let collapsedThematicBreaks: [NSRange] = expanded ? [] : thematicBreaks.map(\.lineRange).filter { range in
                !(caretParagraph.map { overlaps(range, $0) } ?? false)
            }
            // 独占一段的本地图片：几何（预留行高与绘制矩形）由 `InlineImageLayout` 算。
            let imageParagraphs = inlineImageParagraphs(in: text, spans: spans, textView: textView)
            // 渲染态自绘换行表（issue #79 P2a）：几何先算好，块高要靠它撑。
            // P2b 起只剩源码模式与「块内有输入法组字」两种例外（`shouldRenderTableSource`），
            // 光标 / 选区落在块里一律自绘。
            let markedText = textView.hasMarkedText()
            let wrappedTables: [(range: NSRange, table: WrappedTable)] = textView.tableWrapEnabled
                ? tableBlocks.compactMap { block -> (range: NSRange, table: WrappedTable)? in
                    guard textView.rendersWrappedTable(
                        block.range, expanded: expanded, selection: caret, markedText: markedText
                    ) else { return nil }
                    return (block.range, TableWrap.layout(
                        block: block,
                        in: text,
                        availableWidth: textView.currentLineWidth,
                        font: Theme.tableFont,
                        escapeMarkers: expanded ? [] : spans.escapeMarkers
                    ))
                }
                : []
            var wrappedByRange: [NSRange: WrappedTable] = [:]
            for entry in wrappedTables { wrappedByRange[entry.range] = entry.table }

            // 面板派生的排版（AI 气泡）用面板字号 / 段距排自己那一块：属性在这一段里就烧进存储，
            // 退出时外观原样还回去。主编辑区传进来的就是全局那份，这一步等于没做。
            let selection = textView.selectedRanges
            Theme.withAppearance(parent.appearance) {
                storage.beginEditing()

                storage.setAttributes(Theme.baseAttributes(), range: fullRange)

                applyHeadings(spans, storage, fullRange)
                // 标题前缀与列表标记同一套：隐藏态压到 0 宽（issue #8）。
                applyHeadingMarkers(spans.headingMarkers, expanded: expanded, storage: storage)
                // 表格先写等宽 + kern，`applyInline` 的加粗 / 斜体再叠在它上面。
                // 自绘换行表的块在这里不写：它要等所有字体 / 颜色都写完之后整块折殁。
                applyTables(
                    tableBlocks, in: text, skip: wrappedTables.map(\.range),
                    caretParagraph: caretParagraph, expanded: expanded,
                    escapeMarkers: spans.escapeMarkers, storage: storage
                )
                applyInline(spans, storage, fullRange)
                applyBlocks(
                    spans, in: text, fenceLines: plan.fenceLines.map(\.range),
                    listMarkers: listMarkers, storage, fullRange
                )
                applyLists(
                    listMarkers, quotes: quoteMarks, codeBlocks: spans.codeBlocks, headings: spans.headings.map(\.range),
                    caretParagraph: caretParagraph, expanded: expanded, storage: storage
                )
                applyWikiLinks(wikis, in: text, storage, fullRange)
                applyMentions(storage)
                applyInlineMarks(inlineMarks, caret: caret, expanded: expanded, storage: storage)
                // 反斜杠转义：渲染态只藏 `\`（宽度 ≈ 0），字还在；源码态 / 光标段落原样显示（issue #115）。
                applyEscapeMarkers(
                    spans.escapeMarkers, caretParagraph: caretParagraph, expanded: expanded, storage: storage
                )
                // 放在这里：`applyLists` 在光标段落会把整段前缀恢复原宽，缩进要再压回去。
                applyLineIndents(lineIndents, storage: storage)
                // 围栏行折殁排在列表 / 引用 / 缩进之后：那几步写的段落样式会把 1 pt 行高与
                // 块外侧段间距一起盖回去，围栏行就重新露出来（issue #60 R1 / R2 / R3）。
                applyFenceLines(
                    plan.fenceLines, caretParagraph: caretParagraph, expanded: expanded, storage: storage
                )
                // Setext 下划线行：与围栏行同一套「渲染态折殁、光标进来露原文」（issue #60 R6）。
                applySetextUnderlines(
                    spans.setextUnderlines, caretParagraph: caretParagraph, expanded: expanded, storage: storage
                )
                // 分隔符行：渲染态藏符号 + 16 pt 行高（细线由视图自绘），光标进来 / 源码模式露原文。
                applyThematicBreaks(
                    thematicBreaks, caretParagraph: caretParagraph, expanded: expanded, storage: storage
                )
                // 图片段落改行高与 alt 宽度，必须排在所有设段落样式、字号的步骤之后。
                applyInlineImages(
                    imageParagraphs, caretParagraph: caretParagraph, expanded: expanded, storage: storage
                )
                // 表格源码折殁也排最后（issue #79 P2a）：加粗 / 斜体 / 链接 / 行内标记都会往格子里
                // 写字体与颜色，先写就会被后面覆盖，格子里又冒出一份看得见的源码。
                applyWrappedTables(tableBlocks, wrapped: wrappedByRange, in: text, storage: storage)
                // 紧凑排版（AI 气泡）：空行只当一个段间距，不给整行高度。
                if parent.compact { applyCompactBlankLines(storage, codeBlocks: spans.codeBlocks) }

                storage.endEditing()
            }

            lastInlineMarks = inlineMarks
            lastFenceLines = plan.fenceLines
            lastSetextUnderlines = spans.setextUnderlines
            lastThematicBreaks = thematicBreaks
            lastListMarkers = listMarkers
            lastLineIndents = lineIndents
            lastQuoteMarks = quoteMarks
            lastTableBlocks = tableBlocks
            lastWrappedTableRanges = wrappedTables.map(\.range)
            lastHeadingMarkers = spans.headingMarkers
            lastEscapeMarkers = spans.escapeMarkers
            lastCaretParagraph = caretParagraph
            lastCaretEscapeMarkers = caretEscapeMarkers(caretParagraph, markers: spans.escapeMarkers)
            lastCaretKey = caret.map { "\($0.location)-\($0.length)" } ?? "none"
            lastCollapsedCaretRange = collapsedCaretRange(for: caretParagraph)
            // 块底色由视图自绘，区间变了要重画。
            textView.codeBlockRanges = spans.codeBlocks
            // 分隔符行只在「真折殁」时交给视图画线：光标行与源码模式不画。
            textView.thematicBreakRanges = collapsedThematicBreaks
            textView.inlineCodeRanges = spans.inlineCodes
            // 行尾空白标记：整篇一次算完，画的时候只取插入点那一行（issue #80）。
            // 围栏代码块里的空白是对齐用的内容，不算脏数据。
            textView.trailingWhitespaceMarks = TrailingWhitespace.marks(in: text, skipping: spans.codeBlocks)
            textView.setListMarkers(listMarkers, parsedFrom: text)
            // 任务行：勾选态取任务状态，点击只发状态命令（§6.3 / §6.4）。
            // 判定表由外部一次读好传进来，这里不查库；同一份判定也供命令链路用。
            textView.setTaskRows(taskRows(in: text), parsedFrom: text)
            // 折叠前缀：插入点吸附与整段删除的区间来源（issue #61）。
            textView.setCollapsedPrefixes(CollapsedPrefix.ranges(in: scan), parsedFrom: text)
            textView.quoteMarks = quoteMarks
            textView.tableBlocks = tableBlocks
            // 自绘几何：绘制时直接用，不现算。
            textView.wrappedTables = wrappedTables
            textView.caretParagraph = caretParagraph
            textView.imageParagraphs = renderedImageParagraphs(
                imageParagraphs, caretParagraph: caretParagraph, expanded: expanded
            )
            lastImageParagraphs = imageParagraphs

            textView.typingAttributes = Theme.typingAttributes()
            textView.selectedRanges = selection

            StyleTrace.lastCached = plan.fromCache
            // 记录引用命中区间，供 ⌘ 点击使用
            textView.wikiHitRects = parent.rendersWikiLinks ? wikis.map { link in
                (link.nsRange(in: text), link.target)
            } : []
            textView.externalLinks = spans.externalLinks
            textView.mentionRanges = parent.mentions.map(\.range)
            // 批注高亮（issue #120 / #121）：按当前正文定位锚点；失锚不画；组字期间由
            // `refreshDecorationsDuringComposition` 清空，组字结束的补排在这里恢复。
            let annotationInteractionEnabled = parent.annotationActions != nil
                && parent.annotationSourceId?.isEmpty == false
                && !parent.compact && !parent.autoHeight
            applyAnnotationDecorations(
                to: textView,
                text: text,
                interactionEnabled: annotationInteractionEnabled,
                isComposing: false
            )
            lastAnnotationItems = parent.annotationItems
            lastAnnotationAnchors = parent.annotationAnchors
            // 自绘插入点与选区（issue #79 P2b）：重排后几何变了，接管状态要重算。
            textView.refreshTableCaretState()
            // 长文已滚出视口时，全篇属性重写会作废 TextKit 2 布局并让文档高度估算骤降；
            // 重新排完并把滚动位置放回去，避免跳页与高亮坐标错位（issue #122）。
            if let previousOrigin, previousOrigin.y > 0.5 {
                textView.restoreLayoutAfterFullInvalidation(
                    previousHeight: previousHeight,
                    previousOrigin: previousOrigin,
                    evenAtTop: false
                )
            }
        }

        /// 未链接提及：淡色点状下划线（设计文档 5.4）。
        private func applyMentions(_ storage: NSTextStorage) {
            for decoration in parent.mentions {
                guard let r = clamp(decoration.range, storage.length) else { continue }
                storage.addAttributes([
                    .underlineStyle: NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDot.rawValue,
                    .underlineColor: Theme.mentionUnderline,
                ], range: r)
            }
        }

        /// 行内语法标记：渲染态压到 ≈ 0 宽，光标落进它那一段才恢复原宽、染色。
        ///
        /// 为何要压宽（对齐 Typora）：只把字符染色成透明的话，`**加粗**` 里那两个星号
        /// 仍然占 14 pt，渲染态正文里到处是空洞（issue #50 审计 01）。
        private func applyInlineMarks(
            _ marks: [InlineSyntaxMark],
            caret: NSRange?,
            expanded: Bool,
            storage: NSTextStorage
        ) {
            guard !marks.isEmpty else { return }
            let split = expanded
                ? (show: marks.map(\.range), hide: [NSRange]())
                : MarkdownStyler.splitInline(marks, caret: caret)
            let ns = storage.string as NSString
            for range in split.hide {
                guard let r = clamp(range, storage.length) else { continue }
                let marker = ns.substring(with: r)
                // 行内标记用 0.1 pt 的压宽（宽度真为 0）：行首标记那套正文字号会在
                // 行中间留 2.6–3.6 pt 空洞，`**加粗**` 一多正文就散了。
                storage.addAttributes(Theme.zeroWidthAttributes(for: marker), range: r)
            }
            // 标记自己的区间 → 所属那一段。`splitInline` 只回区间，恢复字号要知道它属于谁。
            var ownerByRange: [String: NSRange] = [:]
            for mark in marks { ownerByRange[inlineMarkKey(mark.range)] = mark.owner }
            for range in split.show {
                guard let r = clamp(range, storage.length) else { continue }
                // 撤 kern 只还原来宽度，字号得按所属那一段补回去：压宽时那是 0.1 pt，
                // 光撤 kern 的话标记仍是 0.1 pt，光标进来照样看不见（issue #58 R2）。
                storage.removeAttribute(.kern, range: r)
                storage.addAttribute(
                    .font,
                    value: revealFont(
                        owner: ownerByRange[inlineMarkKey(range)], marks: marks, storage: storage
                    ),
                    range: r
                )
                storage.addAttribute(.foregroundColor, value: Theme.syntaxMarkActive, range: r)
            }
        }

        private func inlineMarkKey(_ range: NSRange) -> String {
            "\(range.location):\(range.length)"
        }

        /// 反斜杠转义（issue #115）：渲染态压到 ≈ 0 宽，只藏 `\`；被转义的标点照常显示。
        ///
        /// - 源码模式（`expanded`）：一律不动，转义原样可见。
        /// - 编辑态：光标所在段落保留源码（能看能改），其余段落藏起来。
        /// - 只读态（`caretParagraph == nil`）：全部藏起来。
        private func applyEscapeMarkers(
            _ ranges: [NSRange],
            caretParagraph: NSRange?,
            expanded: Bool,
            storage: NSTextStorage
        ) {
            guard !expanded, !ranges.isEmpty else { return }
            for range in ranges {
                if let caretParagraph, overlaps(range, caretParagraph) { continue }
                guard let r = clamp(range, storage.length) else { continue }
                storage.addAttributes(Theme.zeroWidthAttributes(for: "\\"), range: r)
            }
        }

        /// 光标段落里相交的那一组反斜杠转义标记；进出这种段落或换到另一段要整篇重排
        /// （把 `\` 露出来 / 再藏回去）。
        private func caretEscapeMarkers(_ caretParagraph: NSRange?, markers: [NSRange]) -> [NSRange] {
            guard let caretParagraph else { return [] }
            return markers.filter { overlaps($0, caretParagraph) }
        }

        /// 标记露出来时该用的字体：所属那一段里第一个**非标记**字符的字体。
        ///
        /// 不能写死 `Theme.bodyFont`：标记可能落在标题（28.6 pt）、行内代码（13.5 pt 等宽）
        /// 或加粗段（同字号、更重的字重）里，露出来的字要与那一行的正文一致。
        /// 整段都是标记（如 `***`）时退回正文字体。
        private func revealFont(
            owner: NSRange?,
            marks: [InlineSyntaxMark],
            storage: NSTextStorage
        ) -> NSFont {
            guard let owner, owner.length > 0 else { return Theme.bodyFont }
            let end = min(owner.location + owner.length, storage.length)
            var index = max(0, owner.location)
            while index < end {
                if let covering = marks.first(where: {
                    index >= $0.range.location && index < $0.range.location + $0.range.length
                }) {
                    // 整段跳过这一处标记，取它后面那个可见字符。
                    index = covering.range.location + covering.range.length
                    continue
                }
                if let font = storage.attribute(.font, at: index, effectiveRange: nil) as? NSFont {
                    return font
                }
                index += 1
            }
            return Theme.bodyFont
        }

        /// 围栏行（` ```swift ` / ` ``` `）：渲染态整行折殁，光标进入才恢复。
        ///
        /// 不折的话围栏行里的语言名（`swift`）会孤零零留在块顶，而且那块白高出一整行。
        ///
        /// 这里只切字色：折殁态的 0.1 pt 字号、1 pt 行高不是本函数设的，光标的进出由
        /// `refreshSyntaxMarksForCaret` 走一次整篇重排还原（S83），别指望只改颜色就能露出插入点。
        private func applyFenceLines(
            _ lines: [CodeFenceLine],
            caretParagraph: NSRange?,
            expanded: Bool,
            storage: NSTextStorage
        ) {
            guard !lines.isEmpty else { return }
            let ns = storage.string as NSString
            for fence in lines {
                guard let r = clamp(fence.range, storage.length) else { continue }
                if expanded || (caretParagraph.map { overlaps(fence.range, $0) } ?? false) {
                    storage.addAttribute(.foregroundColor, value: Theme.secondaryText, range: r)
                } else {
                    let line = ns.substring(with: r)
                    storage.addAttributes(
                        Theme.collapsedLineAttributes(
                            for: line,
                            spacingBefore: fenceSpacingBefore(fence),
                            spacingAfter: fence.startsBlock && !fence.emptyBlock ? 0 : fenceSpacingAfter(fence)
                        ),
                        range: r
                    )
                }
            }
        }

        /// Setext 标题的下划线行：渲染态整行折殁（透明 + 1 pt 行高），光标进来才露原文。
        ///
        /// 为何用折殁行而不是像 ATX 前缀那样只压宽：`---` 独占一行，只压宽的话
        /// 这一行仍占一个正文行高，标题与下文之间就多出一条空白（issue #60 R6 / D13）。
        /// 光标进来就恢复成 `secondaryLabelColor` 的普通一行（与围栏行、表格分隔行同一套）。
        private func applySetextUnderlines(
            _ lines: [NSRange],
            caretParagraph: NSRange?,
            expanded: Bool,
            storage: NSTextStorage
        ) {
            guard !lines.isEmpty else { return }
            let ns = storage.string as NSString
            for range in lines {
                guard let r = clamp(range, storage.length) else { continue }
                if expanded || (caretParagraph.map { overlaps(range, $0) } ?? false) {
                    storage.addAttribute(.foregroundColor, value: Theme.secondaryText, range: r)
                } else {
                    storage.addAttributes(
                        Theme.collapsedLineAttributes(for: ns.substring(with: r)), range: r
                    )
                }
            }
        }

        /// 分隔符行（`---` / `***` / `___`，issue #71）：渲染态整行 16 pt 行高、符号透明，
        /// 屏幕上只剩 `EditorTextView` 自绘的一条通栏细线；光标进这一行或源码模式才露原文。
        ///
        /// 为何不用折殁行那一套（0.1 pt 字号 + 1 pt 行高）：这一行要占一个正经的行高，
        /// 细线画在行中间、上下各留 10 pt 呼吸。符号用「透明」而不是「压宽」：
        /// 字符宽度仍在，插入点能照常落在字符之间（不新增交互）。
        private func applyThematicBreaks(
            _ lines: [MarkdownStyler.ThematicBreak],
            caretParagraph: NSRange?,
            expanded: Bool,
            storage: NSTextStorage
        ) {
            guard !lines.isEmpty else { return }
            for line in lines {
                guard let whole = clamp(line.lineRange, storage.length),
                      let symbol = clamp(line.symbolRange, storage.length) else { continue }
                if expanded || (caretParagraph.map { overlaps(line.lineRange, $0) } ?? false) {
                    // 光标行 / 源码模式：段落样式与字号保持原状，只把符号露出来。
                    storage.addAttribute(.foregroundColor, value: Theme.syntaxMarkActive, range: symbol)
                } else {
                    storage.addAttribute(.paragraphStyle, value: Theme.thematicBreakParagraph(), range: whole)
                    storage.addAttribute(.foregroundColor, value: Theme.syntaxMarkHidden, range: symbol)
                }
            }
        }

        /// 折殁的围栏行上方留多少：块首留代码块的段前距；空块的两条围栏之间顶起一行代码的高度。
        ///
        /// 这两条间距本来由 `Theme.codeParagraph` 给整块，被折殁行自己的段落样式盖掉了（issue #60 D03）。
        private func fenceSpacingBefore(_ fence: CodeFenceLine) -> CGFloat {
            if fence.emptyBlock, !fence.startsBlock { return Theme.emptyCodeBlockInnerGap }
            return fence.startsBlock ? Theme.codeBlockSpacingBefore : 0
        }

        /// 折殁的围栏行下方留多少：块尾留代码块的段后距（块 ↔ 段落的间距全靠它，issue #60 D02）。
        private func fenceSpacingAfter(_ fence: CodeFenceLine) -> CGFloat {
            fence.endsBlock ? Theme.codeBlockSpacingAfter : 0
        }

        private func overlaps(_ range: NSRange, _ other: NSRange) -> Bool {
            guard other.length > 0, range.length > 0 else { return false }
            return range.location < other.location + other.length
                && other.location < range.location + range.length
        }

        /// 语法标记可见性（旧通道）：只改字色。已由 `applyInlineMarks` 接管行内标记。
        private func applySyntaxMarks(_ marks: SyntaxMarkVisibility, _ storage: NSTextStorage) {
            for range in marks.hide {
                guard let r = clamp(range, storage.length) else { continue }
                storage.addAttribute(.foregroundColor, value: Theme.syntaxMarkHidden, range: r)
            }
            for range in marks.show {
                guard let r = clamp(range, storage.length) else { continue }
                storage.addAttribute(.foregroundColor, value: Theme.syntaxMarkActive, range: r)
            }
        }

        /// 光标换了段落才重刷标记可见性。不重解析 Markdown，不碰选区，不碰 typingAttributes。
        private func refreshSyntaxMarksForCaret() {
            guard let textView, let storage = textView.textStorage else { return }
            guard !isApplyingStyles, !textView.hasMarkedText(), !textView.isComposingText else { return }
            guard !lastInlineMarks.isEmpty || !lastListMarkers.isEmpty || !lastQuoteMarks.isEmpty
                    || !lastTableBlocks.isEmpty || !lastHeadingMarkers.isEmpty
                    || !lastEscapeMarkers.isEmpty
                    || !lastLineIndents.isEmpty || !lastFenceLines.isEmpty
                    || !lastSetextUnderlines.isEmpty || !lastThematicBreaks.isEmpty
                    || !lastImageParagraphs.isEmpty else {
                return
            }
            let caret = parent.editable ? textView.selectedRange() : nil
            let caretParagraph = parent.editable ? paragraphRange(at: textView.selectedRange().location) : nil
            // 行内标记按「光标是否在这一段里」切，光标在同一段内逐个字符挪也要跟着变。
            let caretKey = caret.map { "\($0.location)-\($0.length)" } ?? "none"
            guard caretParagraph != lastCaretParagraph || caretKey != lastCaretKey else { return }

            // 光标进出图片段落：行高与 alt 宽度都要回退 / 压下去，走一次整篇重排。
            // （回车后重排一次本来就发生；这里只是把「只动光标」这条路补齐。）
            if isImageCaretParagraph(caretParagraph) != isImageCaretParagraph(lastCaretParagraph) {
                restyle(force: true)
                return
            }

            // 光标落进的反斜杠转义组变了（进出这种段落，或在两段都含转义的相邻段落间移动）：
            // 露出 / 藏回 `\` 要整篇重排（issue #115）。
            if caretEscapeMarkers(caretParagraph, markers: lastEscapeMarkers) != lastCaretEscapeMarkers {
                restyle(force: true)
                return
            }

            // 光标进出折殁行（围栏行 / Setext 下划线）、或在两条折殁行之间直接移动：
            // 折殁态（0.1 pt 字号、1 pt 行高）与露出态（正文字号、正文行高）差一整行，
            // 只补字色会留下 1 pt 高的插入点框，光标看不见、打字直接改标记。
            // 所以跟图片段落一样走一次整篇重排（进、出、换一条都要）。比的是「哪一条」而不是「在不在」。
            if collapsedCaretRange(for: caretParagraph) != lastCollapsedCaretRange {
                restyle(force: true)
                return
            }

            // 光标进出表格块（issue #79 P2a）：自绘换行表与旧渲染的块高差一整张表，
            // 只改字色会让两种态叠在一起，所以走一次整篇重排。
            // P2b 起这一条只在「组字开始 / 结束」时触发（其余情况表格块始终自绘）。
            let wrappedNow = textView.tableWrapEnabled
                ? lastTableBlocks.filter {
                    textView.rendersWrappedTable(
                        $0.range, expanded: textView.showsSource, selection: caret,
                        markedText: textView.hasMarkedText()
                    )
                }.map(\.range)
                : []
            if wrappedNow != lastWrappedTableRanges {
                restyle(force: true)
                return
            }

            storage.beginEditing()
            let expanded = textView.showsSource
            applyInlineMarks(lastInlineMarks, caret: caret, expanded: expanded, storage: storage)
            // 围栏行 / 表格分隔行：渲染态折殁，光标进去才恢复（其余块级标记已不再随光标变化）。
            applyFenceLines(lastFenceLines, caretParagraph: caretParagraph, expanded: expanded, storage: storage)
            applySetextUnderlines(
                lastSetextUnderlines, caretParagraph: caretParagraph, expanded: expanded, storage: storage
            )
            applyTables(
                lastTableBlocks, in: storage.string, skip: lastWrappedTableRanges,
                caretParagraph: caretParagraph, expanded: expanded,
                escapeMarkers: lastEscapeMarkers, storage: storage
            )
            storage.endEditing()
            lastCaretParagraph = caretParagraph
            lastCaretKey = caretKey
            textView.caretParagraph = caretParagraph
        }

        /// 光标段落相交的那条折殁行（围栏行 / Setext 下划线 / 分隔符行）；不在折殁行上则 nil。
        private func collapsedCaretRange(for caretParagraph: NSRange?) -> NSRange? {
            guard let caretParagraph else { return nil }
            return (lastFenceLines.map(\.range) + lastSetextUnderlines + lastThematicBreaks.map(\.lineRange))
                .first { overlaps($0, caretParagraph) }
        }

        /// 光标段落是不是某个图片段落。
        private func isImageCaretParagraph(_ range: NSRange?) -> Bool {
            guard let range else { return false }
            return lastImageParagraphs.contains {
                InlineImageLayout.caretIsInside(range, $0.paragraphRange)
            }
        }

        /// 列表行：段落缩进按层级算，行首标记**永远**压到 ≈ 0 宽。
        ///
        /// 第 1 级与标题、正文同左缘（issue #50）；每深一级右移 `ListLayout.levelStep`。
        /// 为什么不再随光标露出（对齐 Typora）：一露就是 10–28 pt 的横向位移，
        /// 写列表时每行都在跳（审计 03 / 04）。改标记靠快捷键与源码模式。
        private func applyLists(
            _ markers: [ListMarker],
            quotes: [QuoteMark],
            codeBlocks: [NSRange],
            headings: [NSRange],
            caretParagraph: NSRange?,
            expanded: Bool,
            storage: NSTextStorage
        ) {
            let ns = storage.string as NSString
            for marker in markers {
                // 段落样式覆盖整段：软换行后的行也要落在同一缩进。
                guard ns.length > 0 else { continue }
                let paragraph = ns.paragraphRange(for: NSRange(
                    location: min(max(0, marker.markerRange.location), ns.length - 1),
                    length: 0
                ))
                guard let whole = clamp(paragraph, storage.length) else { continue }
                storage.addAttribute(
                    .paragraphStyle,
                    value: Theme.listParagraph(level: marker.level),
                    range: whole
                )

                setMarkerWidth(marker.markerRange, compressed: !expanded, storage: storage)
            }
            // 引用：**每一行**的前缀都压宽。只压第一行会让第 2 行起右移一个 `> ` 的宽度（审计 05）。
            for mark in quotes {
                for range in mark.allPrefixes {
                    setMarkerWidth(range, compressed: !expanded, storage: storage)
                }
                // 段落缩进逐行给，而且**只给正文行**（issue #60 R3）：
                // 代码块与标题的段落样式先写好（行距 2 / 左缩进 10 / 段前距 16），
                // 这里整块再写一遍 `quoteParagraph` 会把它们压平 —— 代码行丢掉左缩进、
                // 行距被撑到 4，引用里的标题丢掉段前距。引用只负责它自己的缩进。
                guard ns.length > 0 else { continue }
                for paragraph in paragraphs(in: mark.blockRange, ns: ns) {
                    guard let whole = clamp(paragraph, storage.length),
                          !isProtectedParagraph(paragraph, codeBlocks: codeBlocks, headings: headings) else { continue }
                    storage.addAttribute(
                        .paragraphStyle,
                        value: Theme.quoteParagraph(level: mark.level),
                        range: whole
                    )
                }
            }
        }

        /// 一个区间覆盖到的所有段落（含行尾换行）。
        private func paragraphs(in range: NSRange, ns: NSString) -> [NSRange] {
            guard ns.length > 0, range.length > 0 else { return [] }
            var out: [NSRange] = []
            var index = min(max(0, range.location), ns.length - 1)
            let end = min(range.location + range.length, ns.length)
            while index < end {
                let paragraph = ns.paragraphRange(for: NSRange(location: index, length: 0))
                guard paragraph.length > 0 else { break }
                out.append(paragraph)
                index = paragraph.location + paragraph.length
            }
            return out
        }

        /// 这一段是不是代码块 / 标题：它们自己的段落样式中标，引用与列表的缩进不许盖上去。
        private func isProtectedParagraph(
            _ paragraph: NSRange,
            codeBlocks: [NSRange],
            headings: [NSRange]
        ) -> Bool {
            func contains(_ range: NSRange) -> Bool {
                paragraph.location >= range.location
                    && paragraph.location + paragraph.length <= range.location + range.length
                    || (paragraph.location < range.location + range.length
                        && range.location < paragraph.location + paragraph.length)
            }
            return codeBlocks.contains(where: contains) || headings.contains(where: contains)
        }

        /// 紧凑排版（AI 气泡）的空行：只当一个段间距，不给整行高度（issue #60）。
        ///
        /// 模型输出的段与段之间就是空行；按正文行高算，一条空行是 20–30 pt，一屏看下去全是空白。
        /// 只改 paragraph style，不动正文（会话文件一个字节不碰）。
        private func applyCompactBlankLines(_ storage: NSTextStorage, codeBlocks: [NSRange]) {
            let ns = storage.string as NSString
            guard ns.length > 0 else { return }
            var index = 0
            while index < ns.length {
                let paragraph = ns.paragraphRange(for: NSRange(location: index, length: 0))
                guard paragraph.length > 0 else { break }
                let text = ns.substring(with: paragraph).trimmingCharacters(in: .whitespacesAndNewlines)
                // 代码块里的空行是内容：缩成 1 pt 等于把这块代码的留白删掉。
                let inCode = codeBlocks.contains {
                    paragraph.location < $0.location + $0.length && $0.location < paragraph.location + paragraph.length
                }
                if text.isEmpty && !inCode {
                    storage.addAttribute(
                        .paragraphStyle, value: Theme.compactBlankLineParagraph(), range: paragraph
                    )
                }
                index = paragraph.location + paragraph.length
            }
        }

        /// 表格：整块等宽 13pt，按显示宽度给每格末字符补 kern，pipe 与分隔行淡化。
        ///
        /// 光标所在行不补 kern，pipe 回到等宽字体的自然位置 —— 那一行就是源码。
        /// 属性全部由 `TableLayout.attributes` 算（纯函数，有单测），这里只负责写进存储。
        private func applyTables(
            _ blocks: [TableBlock],
            in text: String,
            skip: [NSRange],
            caretParagraph: NSRange?,
            expanded: Bool,
            escapeMarkers: [NSRange],
            storage: NSTextStorage
        ) {
            guard !blocks.isEmpty else { return }
            for block in blocks {
                // 自绘换行表：整块源码由 `applyWrappedTables` 在最后一步折殁，这里不写 kern、
                // 也不给表格段落样式 —— 旧渲染的列宽对齐对它没有意义。
                guard !skip.contains(block.range) else { continue }
                for item in TableLayout.attributes(
                    for: block, in: text, caretParagraph: caretParagraph, expanded: expanded,
                    escapeMarkers: escapeMarkers
                ) {
                    guard let r = clamp(item.range, storage.length) else { continue }
                    storage.addAttributes(item.attributes, range: r)
                }
            }
        }

        /// 渲染态把整块表格源码折殁（issue #79 P2a）：字符透明 + 0.1 pt + 负 kern。
        ///
        /// 块高由**最后一段**撑起：前 n−1 段各 1 pt，剩下全给最后一段，
        /// 于是整块高 = 自绘表格高，表内文字与源码行一一对齐（插入点是 P2b 的事）。
        /// 正文一个字符不动，只是拍不到它了。
        private func applyWrappedTables(
            _ blocks: [TableBlock],
            wrapped: [NSRange: WrappedTable],
            in text: String,
            storage: NSTextStorage
        ) {
            guard !wrapped.isEmpty else { return }
            let ns = text as NSString
            for block in blocks {
                guard let table = wrapped[block.range] else { continue }
                let rows = block.rows
                guard !rows.isEmpty, table.size.height > 0 else { continue }
                let lastHeight = max(1, table.size.height - CGFloat(rows.count - 1))
                for (index, row) in rows.enumerated() {
                    // 段落样式得盖到整段（含行尾换行），否则行高会退回正文。
                    let paragraph = ns.paragraphRange(
                        for: NSRange(location: row.contentRange.location, length: 0)
                    )
                    guard let range = clamp(paragraph, storage.length) else { continue }
                    let style = Theme.collapsedParagraph().mutableCopy() as! NSMutableParagraphStyle
                    style.lineBreakMode = .byClipping
                    Theme.collapseTabStops(in: style)
                    if index == rows.count - 1 {
                        style.minimumLineHeight = lastHeight
                        style.maximumLineHeight = lastHeight
                    }
                    // kern 按行内源码算（不含行尾换行），否则宽度会多算一个换行字宽。
                    let source = ns.substring(with: row.contentRange)
                    var attributes = Theme.zeroWidthAttributes(for: source)
                    attributes[.paragraphStyle] = style
                    // 行内链接 / 提及会留下下划线，这里一并清掉：文字都不见了，
                    // 残留的点状下划线会浮在自绘表格上面。
                    attributes[.underlineStyle] = 0
                    attributes[.underlineColor] = NSColor.clear
                    storage.addAttributes(attributes, range: range)
                }
            }
        }

        /// 行首缩进：**永远**不占宽，光标在不在这一段都一样（issue #41）。
        ///
        /// 原来光标段落会把整段前缀（含缩进）恢复原宽，`  - 甲` 一进编辑态正文就右移 8 pt。
        /// 缩进对流式排版没有意义，藏起来；光标段落只露语法标记本身。
        private func applyLineIndents(_ ranges: [NSRange], storage: NSTextStorage) {
            guard !ranges.isEmpty else { return }
            let ns = storage.string as NSString
            for range in ranges {
                guard let r = clamp(range, storage.length) else { continue }
                compressPrefix(ns.substring(with: r), at: r.location, storage: storage)
            }
        }

        /// 把一段行首前缀（列表标记 / 引用标记 / 标题前缀 / 缩进）压到 ≈ 0 宽。
        ///
        /// 分段属性由 `Theme.compressedLinePrefix` 给：正文部分用正文字号（空行行高与插入点
        /// 靠它撑着），末尾空白用 0.1 pt（负 kern 的残差出在行尾那个字符上）。
        private func compressPrefix(_ prefix: String, at location: Int, storage: NSTextStorage) {
            for piece in Theme.compressedLinePrefix(prefix) {
                let range = NSRange(location: location + piece.range.location, length: piece.range.length)
                guard let r = clamp(range, storage.length) else { continue }
                storage.addAttributes(piece.attributes, range: r)
            }
        }

        // MARK: 内联图片

        /// 算图片段落的几何。换 vault 时先清解码缓存：路径没变，但内容已经是另一份库的了。
        private func inlineImageParagraphs(
            in text: String,
            spans: EditorSpans,
            textView: EditorTextView
        ) -> [InlineImageParagraph] {
            if imageVaultRoot != parent.vaultURL {
                imageVaultRoot = parent.vaultURL
                InlineImageStore.shared.clear()
            }
            guard parent.vaultURL != nil else {
                return []
            }
            return InlineImageLayout.paragraphs(
                in: text,
                imageSpans: spans.images,
                vaultRoot: parent.vaultURL,
                maxWidth: InlineImageLayout.maxImageWidth(columnWidth: textView.imageColumnWidth),
                naturalSize: { InlineImageStore.shared.naturalSize(for: $0) }
            )
        }

        /// 渲染态的图片段落：源码模式与光标所在那一段排除（那一段露源码）。
        private func renderedImageParagraphs(
            _ paragraphs: [InlineImageParagraph],
            caretParagraph: NSRange?,
            expanded: Bool
        ) -> [InlineImageParagraph] {
            guard !expanded else { return [] }
            return paragraphs.filter {
                !InlineImageLayout.caretIsInside(caretParagraph, $0.paragraphRange)
            }
        }

        /// 图片段落：按显示高度预留行高，并把 alt 一起压宽。
        ///
        /// 光标落在这一段时什么都不做：整段回到源码（与标题、列表标记一致），
        /// 行高也回到正文行高。正文一个字符不动。
        private func applyInlineImages(
            _ paragraphs: [InlineImageParagraph],
            caretParagraph: NSRange?,
            expanded: Bool,
            storage: NSTextStorage
        ) {
            guard !paragraphs.isEmpty, !expanded else { return }
            let ns = storage.string as NSString
            for paragraph in paragraphs {
                guard !InlineImageLayout.caretIsInside(caretParagraph, paragraph.paragraphRange),
                      let whole = clamp(paragraph.paragraphRange, storage.length) else { continue }
                storage.addAttribute(
                    .paragraphStyle,
                    value: Theme.inlineImageParagraph(lineHeight: paragraph.reservedLineHeight),
                    range: whole
                )
                // `![` 与 `](路径)` 由行内标记那套压，alt 还没人管：这里补上，
                // 这一行就只剩自绘的图片。
                guard let alt = InlineImageLayout.altRange(in: ns, imageRange: paragraph.imageRange),
                      let r = clamp(alt, storage.length) else { continue }
                storage.addAttributes(Theme.zeroWidthAttributes(for: ns.substring(with: r)), range: r)
            }
        }

        /// 列宽变了：换行表要按新宽度重折一次（块高是按旧宽度撑的）。
        ///
        /// 不在重排途中改属性存储：`updateColumnLayout` 可能在 `layout()` 里被叫到，
        /// 与 `refitInlineImages` 同一套写法，排到下一轮 runloop 再做。
        private func refitWrappedTables() {
            guard let textView, textView.tableWrapEnabled, !textView.tableBlocks.isEmpty else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, let textView = self.textView,
                      !self.isApplyingStyles, !textView.hasMarkedText() else { return }
                self.restyle(force: true)
            }
        }

        /// 列宽变了：图片的等比缩放结果跟着变，只重排这几段的段落样式与绘制尺寸。
        ///
        /// 从 `layout()` / `setFrameSize` 的调用链里进来，不在重排途中改属性存储
        /// （下一次 runloop 再做）。
        private func refitInlineImages(maxWidth: CGFloat) {
            guard !lastImageParagraphs.isEmpty else { return }
            let refitted = InlineImageLayout.refit(lastImageParagraphs, maxWidth: maxWidth)
            guard refitted != lastImageParagraphs else { return }
            lastImageParagraphs = refitted
            DispatchQueue.main.async { [weak self] in
                guard let self, let textView = self.textView, let storage = textView.textStorage,
                      !self.isApplyingStyles else { return }
                self.isApplyingStyles = true
                defer { self.isApplyingStyles = false }
                let expanded = textView.showsSource
                storage.beginEditing()
                self.applyInlineImages(
                    self.lastImageParagraphs,
                    caretParagraph: textView.caretParagraph,
                    expanded: expanded,
                    storage: storage
                )
                storage.endEditing()
                textView.imageParagraphs = self.renderedImageParagraphs(
                    self.lastImageParagraphs,
                    caretParagraph: textView.caretParagraph,
                    expanded: expanded
                )
            }
        }

        private func setMarkerWidth(_ range: NSRange, compressed: Bool, storage: NSTextStorage) {
            guard let r = clamp(range, storage.length) else { return }
            let marker = (storage.string as NSString).substring(with: r)
            if compressed {
                compressPrefix(marker, at: r.location, storage: storage)
            } else {
                storage.removeAttribute(.kern, range: r)
                storage.addAttributes(Theme.visibleMarkerAttributes(), range: r)
            }
        }

        /// 光标位置所在段落的区间（含行尾换行，与 `NSString.paragraphRange(for:)` 一致）。
        private func paragraphRange(at location: Int) -> NSRange? {
            guard let textView else { return nil }
            let ns = textView.string as NSString
            guard ns.length > 0 else { return NSRange(location: 0, length: 0) }
            let clamped = min(max(0, location), ns.length)
            return ns.paragraphRange(for: NSRange(location: clamped, length: 0))
        }

        private func applyHeadings(_ spans: EditorSpans, _ storage: NSTextStorage, _ full: NSRange) {
            let ns = storage.string as NSString
            for (level, range) in spans.headings {
                guard let r = clamp(range, storage.length) else { continue }
                storage.addAttribute(.font, value: Theme.headingFont(level: level), range: r)
                // 段落样式要盖在**整段**上：容器里的标题（`> ## 甲`）的 span 从 `##` 起算，
                // 段首那个 `> ` 还带着正文样式，而段落排版取段首字符那一份 —— 写在中段不起作用，
                // 段前距 / 段后距整段丢失（issue #60 R3）。
                let paragraph = ns.length > 0
                    ? ns.paragraphRange(for: NSRange(location: min(r.location, ns.length - 1), length: 0))
                    : r
                guard let whole = clamp(paragraph, storage.length) else { continue }
                storage.addAttribute(
                    .paragraphStyle, value: Theme.headingParagraph(level: level), range: whole
                )
            }
            // 前缀宽度与颜色由 `applyHeadingMarkers` 与 `applySyntaxMarks` 按光标段落处理。
        }

        /// 标题前缀（`#` 加其后空格）：隐藏态压到 0 宽，源码模式恢复原标题字号。
        ///
        /// 只改属性不改字符。压宽之前正文被 `#` 顶出一个缩进（issue #8）。
        /// 与列表标记同一套压宽（`compressPrefix`）。
        private func applyHeadingMarkers(
            _ ranges: [NSRange],
            expanded: Bool,
            storage: NSTextStorage
        ) {
            guard !ranges.isEmpty else { return }
            let ns = storage.string as NSString
            guard ns.length > 0 else { return }
            for range in ranges {
                guard let r = clamp(range, storage.length) else { continue }
                let marker = ns.substring(with: r)
                storage.removeAttribute(.kern, range: r)
                if expanded {
                    storage.addAttributes(
                        HeadingLayout.visibleAttributes(forMarker: marker), range: r
                    )
                } else {
                    // 前缀永远压到 ≈ 0 宽（对齐 Typora）：光标进标题行也不露源码。
                    compressPrefix(marker, at: r.location, storage: storage)
                }
            }
        }

        private func applyInline(_ spans: EditorSpans, _ storage: NSTextStorage, _ full: NSRange) {
            // 粗体：保留现有字号，只加粗
            for range in spans.strongs {
                guard let r = clamp(range, storage.length) else { continue }
                storage.enumerateAttribute(.font, in: r) { value, subRange, _ in
                    guard let font = value as? NSFont else { return }
                    let bold = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
                    storage.addAttribute(.font, value: bold, range: subRange)
                }
            }
            // 斜体：同样保留字号
            for range in spans.emphases {
                guard let r = clamp(range, storage.length) else { continue }
                storage.enumerateAttribute(.font, in: r) { value, subRange, _ in
                    guard let font = value as? NSFont else { return }
                    let italic = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
                    storage.addAttribute(.font, value: italic, range: subRange)
                }
            }
            // 行内代码：只给字号与字色，底色由 `drawInlineCodeBackgrounds` 自绘
            //（`.backgroundColor` 在软换行处会断开，也没有内边距，issue #60 D18）。
            for range in spans.inlineCodes {
                guard let r = clamp(range, storage.length) else { continue }
                storage.addAttributes([
                    .font: Theme.codeFont,
                    .foregroundColor: Theme.secondaryText,
                ], range: r)
            }
            // 普通 Markdown 链接：`[...](url)` 的定界符已被压宽，只剩链接文字，
            // 所以这里要给「像链接」的色，而不是次级灰（否则渲染态看着像删除线文本）。
            for range in spans.markdownLinks {
                guard let r = clamp(range, storage.length) else { continue }
                storage.addAttribute(.foregroundColor, value: Theme.linkText, range: r)
            }
            // 图片：`![alt](路径)` 的 `![` 与 `](路径)` 同样被压宽，剩下的 alt 文字
            // 按链接色画（本地路径与远程 URL 一个待遇）。
            for range in spans.images {
                guard let r = clamp(range, storage.length) else { continue }
                storage.addAttribute(.foregroundColor, value: Theme.linkText, range: r)
            }
        }

        private func applyBlocks(
            _ spans: EditorSpans,
            in text: String,
            fenceLines: [NSRange],
            listMarkers: [ListMarker],
            _ storage: NSTextStorage,
            _ full: NSRange
        ) {
            let ns = storage.string as NSString
            for range in spans.codeBlocks {
                guard let r = clamp(range, storage.length) else { continue }
                // 列表项里的代码块与列表正文同左缘（issue #60 D08）：
                // 不特殊处理的话，段落缩进 10 pt 再加上围栏那几格结构缩进，
                // 代码行比列表正文右移 26 pt（实测围栏缩进 2 格时）。
                let listLevel = enclosingListLevel(of: r, markers: listMarkers, ns: ns)
                // 只给字体与段落样式；底色交给 `EditorTextView.drawBackground(in:)`
                // （`.backgroundColor` 在 TextKit 2 下只按字形游程上色，会写成一条条短灰块）。
                storage.addAttributes([
                    .font: Theme.codeFont,
                    .paragraphStyle: Theme.codeParagraph(listLevel: listLevel),
                ], range: r)
                // 块内换行不是新段落：行与行之间不该吃 `paragraphSpacing`。
                // 不压的话 10pt 段后距会把每行推开，13pt 的代码排成 36pt 行距（审计 07）。
                applyCodeLineSpacing(in: r, listLevel: listLevel, storage: storage)
                if listLevel != nil {
                    compressCodeStructIndent(in: r, ns: ns, storage: storage)
                }
            }
            // 围栏行只淡化：整行次级色，不加底色、不改字重。
            for range in fenceLines {
                guard let r = clamp(range, storage.length) else { continue }
                storage.addAttribute(.foregroundColor, value: Theme.secondaryText, range: r)
            }
            // 引用只改**文字颜色**，段落样式交给 `applyLists` 逐行给（issue #60 R3）：
            // 整块写一遍 `quoteParagraph` 会把代码块的行距 / 左缩进与标题的段前距一起压平。
            for range in spans.blockQuotes {
                guard let r = clamp(range, storage.length) else { continue }
                for piece in excluding(spans.codeBlocks, from: r) {
                    storage.addAttribute(.foregroundColor, value: Theme.secondaryText, range: piece)
                }
            }
            // 上色放最后：引用 / 围栏的次级色写在前面，块里的 token 颜色才不会被盖掉（issue #60 R2）。
            applyCodeTokens(spans, in: text, storage)
        }

        /// 从 `range` 里挖掉若干区间（引用染色要避开代码块）。返回的区间都已落在 `range` 内。
        private func excluding(_ holes: [NSRange], from range: NSRange) -> [NSRange] {
            let end = range.location + range.length
            var out: [NSRange] = []
            var cursor = range.location
            for hole in holes.sorted(by: { $0.location < $1.location }) {
                let holeEnd = hole.location + hole.length
                guard holeEnd > cursor, hole.location < end else { continue }
                if hole.location > cursor {
                    out.append(NSRange(location: cursor, length: hole.location - cursor))
                }
                cursor = max(cursor, holeEnd)
            }
            if cursor < end { out.append(NSRange(location: cursor, length: end - cursor)) }
            return out
        }

        /// 代码块内逐行压掉段间距：首行留 `paragraphSpacingBefore`，末行留 `paragraphSpacing`，
        /// 中间行两头都归零。行距只由 `lineSpacing` 决定。
        private func applyCodeLineSpacing(in block: NSRange, listLevel: Int?, storage: NSTextStorage) {
            let ns = storage.string as NSString
            guard block.length > 0, block.location + block.length <= ns.length else { return }
            var lines: [NSRange] = []
            var index = block.location
            let end = block.location + block.length
            while index < end {
                let line = ns.lineRange(for: NSRange(location: index, length: 0))
                guard line.length > 0 else { break }
                lines.append(line)
                index = line.location + line.length
            }
            guard lines.count > 2 else { return }
            for (offset, line) in lines.enumerated() {
                guard let r = clamp(line, storage.length) else { continue }
                let style = Theme.codeParagraph(listLevel: listLevel).mutableCopy() as! NSMutableParagraphStyle
                if offset > 0 { style.paragraphSpacingBefore = 0 }
                if offset < lines.count - 1 { style.paragraphSpacing = 0 }
                storage.addAttribute(.paragraphStyle, value: style, range: r)
            }
        }

        /// 代码块所在的列表项层级：上面的最近一个非空行是列表行时为该级，否则 nil。
        ///
        /// 中间隔空行仍算（CommonMark 里列表项可以再起一块），但隔了正文段落就不算。
        private func enclosingListLevel(of block: NSRange, markers: [ListMarker], ns: NSString) -> Int? {
            guard block.location > 0, ns.length > 0 else { return nil }
            // 从代码块所在行的**行首**往上找：块区间可能从围栏字符开始（容器里的 code span 不带前缀）。
            let blockLine = ns.lineRange(for: NSRange(
                location: min(max(0, block.location), ns.length - 1), length: 0
            ))
            var cursor = blockLine.location
            while cursor > 0 {
                let previous = ns.lineRange(for: NSRange(location: cursor - 1, length: 0))
                guard previous.length > 0 else { return nil }
                if ns.substring(with: previous).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    cursor = previous.location
                    continue
                }
                return markers.first { $0.markerRange.location == previous.location }?.level
            }
            return nil
        }

        /// 列表项里代码块的结构缩进：围栏缩进几格，块内每行同样宽度的前导空格就压到 ≈0。
        ///
        /// 字符不删（正文是唯一真相），代码自己的相对缩进保留：只压 `min(围栏缩进, 行首空格)`。
        private func compressCodeStructIndent(in block: NSRange, ns: NSString, storage: NSTextStorage) {
            guard block.length > 0 else { return }
            let first = ns.lineRange(for: NSRange(location: block.location, length: 0))
            let indent = ns.substring(with: first).prefix { $0 == " " }.count
            guard indent > 0 else { return }
            var index = block.location
            let end = block.location + block.length
            while index < end {
                let line = ns.lineRange(for: NSRange(location: index, length: 0))
                guard line.length > 0 else { break }
                let count = min(indent, ns.substring(with: line).prefix { $0 == " " }.count)
                if count > 0 {
                    compressPrefix(String(repeating: " ", count: count), at: line.location, storage: storage)
                }
                index = line.location + line.length
            }
        }

        /// 代码块上色。围栏行不碰，只给内容行按 `CodeLexer` 的 token 改字色。
        /// `plain` 不上色，保留正文色。
        private func applyCodeTokens(_ spans: EditorSpans, in text: String, _ storage: NSTextStorage) {
            let ns = text as NSString
            for region in MarkdownStyler.codeBlockRegions(in: text, spans: spans) {
                guard region.contentRange.location >= 0,
                      region.contentRange.location + region.contentRange.length <= ns.length else { continue }
                let code = ns.substring(with: region.contentRange)
                let base = region.contentRange.location
                for token in CodeLexer.lex(code, language: region.language) {
                    guard let color = Theme.tokenColor(token.kind) else { continue }
                    let range = NSRange(location: base + token.range.location, length: token.range.length)
                    guard let r = clamp(range, storage.length) else { continue }
                    storage.addAttribute(.foregroundColor, value: color, range: r)
                }
            }
        }

        /// 引用样式：方括号淡化，标题着色加下划线。悬空用虚线。
        private func applyWikiLinks(
            _ links: [WikiLink],
            in text: String,
            _ storage: NSTextStorage,
            _ full: NSRange
        ) {
            for link in links {
                let whole = link.nsRange(in: text)
                guard let r = clamp(whole, storage.length), r.length >= 4 else { continue }
                let inner = NSRange(location: r.location + 2, length: r.length - 4)

                let resolved = parent.resolvedKeys.contains(TextNormalizer.key(link.target))
                let color = resolved ? Theme.linkText : Theme.danglingText
                let underline: NSUnderlineStyle = resolved ? .single : [.single, .patternDash]

                // 整段先给链接色
                storage.addAttributes([
                    .foregroundColor: color,
                    .underlineStyle: underline.rawValue,
                    .underlineColor: color,
                ], range: r)

                // 内部文字稍重，方括号退到语法色
                storage.addAttribute(
                    .foregroundColor,
                    value: color,
                    range: inner
                )
                // 方括号的颜色交给 `applySyntaxMarks` 统一处理（按光标段落显示或隐藏）
                storage.addAttributes([
                    .underlineStyle: 0,
                ], range: NSRange(location: r.location, length: 2))
                storage.addAttributes([
                    .underlineStyle: 0,
                ], range: NSRange(location: r.location + r.length - 2, length: 2))

                // 显示名与锚点淡化
                if link.display != nil || link.anchor != nil {
                    storage.addAttribute(.foregroundColor, value: Theme.secondaryText, range: inner)
                }
            }
        }

        private func clamp(_ range: NSRange, _ length: Int) -> NSRange? {
            guard range.location >= 0, range.location <= length else { return nil }
            let maxLen = length - range.location
            guard maxLen > 0 else { return nil }
            return NSRange(location: range.location, length: min(range.length, maxLen))
        }

        // MARK: 折叠前缀吸附

        /// 插入点与选区端点都不许落在压宽的标记里（issue #61）。
        ///
        /// 只改选区，不碰属性、不重排全篇：S68「光标进出任意一行截图不变」仍然成立。
        /// 区间过期（正组字、外部改写、源码模式、只读）时 `insertionPrefixes` 是空的，一律不动。
        private func snapSelectionToCollapsedPrefix() {
            guard parent.editable, !isSnappingSelection, !isApplyingUndo, !isApplyingStyles,
                  let textView, !textView.hasMarkedText(), !textView.isComposingText else { return }
            let prefixes = textView.insertionPrefixes
            guard !prefixes.isEmpty else { return }
            let current = textView.selectedRange()
            let snapped = CollapsedPrefix.snapSelection(
                current, in: prefixes, movingBackward: textView.isMovingLeftward
            )
            guard snapped != current else { return }
            isSnappingSelection = true
            textView.setSelectedRange(snapped)
            isSnappingSelection = false
        }

        // MARK: 文本变化

        func textDidChange(_ notification: Notification) {
            guard parent.editable else { return }
            guard let textView = notification.object as? EditorTextView else { return }
            let text = textView.string
            // 兜底：marked range 已经没了就说明组合结束（个别输入法不回调 unmarkText）。
            if textView.isComposingText, !textView.hasMarkedText() { textView.endComposition() }
            // 用户在排队的外部正文落下之前就自己敲了字：以视图为准，丢掉那次外部写入。
            if let pending = pendingExternal, text != pending.text {
                pendingExternal = nil
                appliedRevision = pending.revision
            }
            if textView.isComposingText {
                // 组字中属性不动，但浮层位置要跟得上正文：只补标记，不重排样式（issue #49）。
                textView.refreshDecorationsDuringComposition()
            }
            restyle(force: false)
            parent.onChange(text)
            // 手改任务行方括号 = 一次状态命令（§6.1、§6.4 第 5 条）。放在 `onChange` 之后：
            // 上层写入前会先把当前正文交掉，再改任务笔记。
            interpretTaskStatusCommands(in: text, textView: textView)
            // 本次变化已经消费掉「用户键入」这个判断，不要留给下一笔外部写入。
            isUserTypedEdit = false
            refreshCompletionIfNeeded()
            // 输入法组合期间不记：组合完成后一次记成一步，撤销才不会退到半截拼音。
            if !textView.hasMarkedText() {
                noteEdit(text: text)
            }
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            // 插入点不许停在压宽的标记里：先吸附，再按吸附后的段落决定「哪一段露源码」（issue #61）。
            snapSelectionToCollapsedPrefix()
            annotationSelectionDidChange()
            // 光标移动要重算「哪一段露源码」，但不能重排全篇（否则滚动会跳）。
            refreshSyntaxMarksForCaret()
            // 自绘插入点与选区（issue #79 P2b）：几何不变，但要重算接管状态并重置闪烁相位。
            textView?.resetTableCaretBlink()
            // 选中一段：防抖后把文字交出去（AI 面板自动引用，issue #58 R4）。
            scheduleQuoteReport()
            // 插入点变了也回报一次位置（与滚动共用同一道节流，不是每条按键都报）。
            scheduleViewportReport()
            // 光标移动时刷新补全的候选（在同一条引用内左右移动）
            if completion.isVisible {
                refreshCompletionIfNeeded()
            }
            // 光标跳到别的段落：一次撤销不该跨段落（issue #35）。
            guard parent.editable, !isApplyingStyles, !isApplyingUndo, let textView else { return }
            let caret = paragraphRange(at: textView.selectedRange().location)
            if let last = lastEditParagraph, caret?.location != last.location {
                commitPendingEdit()
                lastEditParagraph = caret
            }
        }

        // MARK: 补全

        /// 光标前若是一段未闭合的 `[[`，返回它的起点与查询串。
        private func activeWikiContext() -> (range: NSRange, query: String)? {
            guard let textView else { return nil }
            let selection = textView.selectedRange()
            guard selection.length == 0, selection.location > 0 else { return nil }
            let ns = textView.string as NSString
            let lookback = min(selection.location, 80)
            let start = selection.location - lookback
            let window = ns.substring(with: NSRange(location: start, length: lookback))
            guard let found = window.range(of: "[[", options: .backwards) else { return nil }

            let offsetInWindow = window.distance(from: window.startIndex, to: found.lowerBound)
            let afterOpen = String(window[found.upperBound...])
            if afterOpen.contains("]]") || afterOpen.contains("\n") { return nil }

            let absoluteOpen = start + offsetInWindow
            let queryLength = selection.location - absoluteOpen - 2
            guard queryLength >= 0 else { return nil }
            let query = ns.substring(with: NSRange(location: absoluteOpen + 2, length: queryLength))
            return (NSRange(location: absoluteOpen, length: selection.location - absoluteOpen), query)
        }

        private func refreshCompletionIfNeeded() {
            guard parent.editable else { return }
            guard let textView else { DebugLog.write("refresh: no textView"); return }
            guard let context = activeWikiContext() else {
                DebugLog.write("refresh: no active context, caret=\(textView.selectedRange())")
                if completion.isVisible {
                    completion.hide()
                    parent.onCompletionVisibilityChange?(false)
                }
                completionRange = nil
                return
            }

            completionRange = context.range
            currentQuery = context.query
            // 笔记与待办两条新建并列（issue #92）：待办行里把待办那条提到第 0 条，
            // 默认选中的就是它；其他位置笔记在前（由 `completionItems` 给）。
            var items = parent.completionProvider(context.query, 8)
            if Self.isTodoRow(at: context.range.location, in: textView.string),
               let taskIndex = items.firstIndex(where: { $0.createKind == .task }), taskIndex > 0 {
                items.insert(items.remove(at: taskIndex), at: 0)
            }
            DebugLog.write("refresh: query=\(context.query) items=\(items.count) range=\(context.range)")
            guard !items.isEmpty else {
                completion.hide()
                parent.onCompletionVisibilityChange?(false)
                return
            }
            let anchor = caretAnchorRect(in: textView)
            completion.show(items: items, anchor: anchor, in: textView) { [weak self] item in
                self?.commit(item)
            }
            if !completion.isVisible {
                parent.onCompletionVisibilityChange?(true)
            }
        }

        /// 光标位置在**编辑器视图坐标**里的矩形。补全浮层贴在它下面。
        ///
        /// 只能用 TextKit 2 的 `firstRect(forCharacterRange:actualRange:)`。
        /// **不能读 `NSTextView.layoutManager`**：在 TextKit 2 的视图上碰这个属性，
        /// AppKit 会把整篇退回 TextKit 1（`textLayoutManager` 变 nil）。
        /// 退回之后所有走 `firstLineFrame` 的装饰全部不再绘制 —— 项目符号、序号、待办复选框、
        /// 引用竖线、代码块底色整篇消失，正文也按 TextKit 1 重排（issue #58 E3：
        /// 输入 `[[` 弹出补全面板就触发，因为浮层位置就是在这里算的）。
        func caretAnchorRect(in textView: NSTextView) -> NSRect {
            guard let window = textView.window else { return .zero }
            let caret = NSRange(location: max(0, textView.selectedRange().location), length: 0)
            let screenRect = textView.firstRect(forCharacterRange: caret, actualRange: nil)
            guard screenRect.width.isFinite, screenRect.height.isFinite, screenRect.origin.y.isFinite else {
                return .zero
            }
            var rect = textView.convert(window.convertFromScreen(screenRect), from: nil)
            if rect.height <= 0 { rect.size.height = 18 }
            return rect
        }

        private func commit(_ item: CompletionItem) {
            guard let textView, let range = completionRange else { return }
            completion.hide()
            parent.onCompletionVisibilityChange?(false)
            completionRange = nil

            if let kind = item.createKind {
                // 新建走面板（issue #90）：建笔记还是建待办只看所选条目（issue #92）。
                // 面板里可能改标题，所以替换等回调拿到最终标题再做。
                let insertRange = WikiScanner.commitReplacementRange(range, in: textView.string)
                let wantsTask = kind == .task
                parent.onRequestNewNote?(item.title, wantsTask, NewNoteLinkActions(
                    insert: { [weak self] title in self?.insertLink(title, replacing: insertRange) },
                    close: { [weak self] in self?.closePendingLink(replacing: range) }
                ))
                return
            }

            let replacement = "[[\(item.title)]]"
            // 自动补的 `]]` 还在光标后面时一起替换掉，否则写成 `[[标题]]]]`。
            let full = WikiScanner.commitReplacementRange(range, in: textView.string)
            insertLink(item.title, replacing: full)
        }

        /// 新建面板取消：把 `[[查询` 补成 `[[查询]]`，留一条悬空引用。
        ///
        /// 半截的 `[[` 既不是链接也不是普通文字，比悬空引用更容易让人以为写坏了。
        /// 光标后面已经有 `]]`（`commitReplacementRange` 认得的那种）就不动。
        ///
        /// - Parameter range: 补全区间，**不含**自动闭合的 `]]`。
        func closePendingLink(replacing range: NSRange) {
            guard let textView else { return }
            let ns = textView.string as NSString
            let end = NSMaxRange(range)
            guard range.location >= 0, end <= ns.length else { return }
            if end + 2 <= ns.length, ns.substring(with: NSRange(location: end, length: 2)) == "]]" { return }
            let insertion = NSRange(location: end, length: 0)
            if textView.shouldChangeText(in: insertion, replacementString: "]]") {
                textView.textStorage?.replaceCharacters(in: insertion, with: "]]")
                textView.didChangeText()
                textView.setSelectedRange(NSRange(location: end + 2, length: 0))
                commitPendingEdit(named: "插入引用")
            }
        }

        /// 把一段 `[[查询` 换成 `[[标题]]`。补全与新建面板共用。
        func insertLink(_ title: String, replacing full: NSRange) {
            guard let textView else { return }
            let ns = textView.string as NSString
            guard NSMaxRange(full) <= ns.length else { return }
            let replacement = "[[\(title)]]"
            if textView.shouldChangeText(in: full, replacementString: replacement) {
                textView.textStorage?.replaceCharacters(in: full, with: replacement)
                textView.didChangeText()
                textView.setSelectedRange(NSRange(location: full.location + (replacement as NSString).length, length: 0))
                // 一次补全 = 一步撤销（issue #35）。
                commitPendingEdit(named: "插入引用")
            }
        }

        /// 插入点这一行是不是待办行：`- [ ] [[…`。
        ///
        /// 只判语法不查库（`TodoLineSyntax`）：悬空行也算，建完目标就能接上。
        /// 有序列表不算（§6.2），`TodoLineSyntax` 默认就不认。
        private static func isTodoRow(at location: Int, in text: String) -> Bool {
            let ns = text as NSString
            guard location >= 0, location <= ns.length else { return false }
            let lineRange = ns.lineRange(for: NSRange(location: location, length: 0))
            let line = ns.substring(with: lineRange).trimmingCharacters(in: .newlines)
            return TodoLineSyntax.isTodoRow(line, caretOffset: location - lineRange.location)
        }

        // MARK: 按键拦截

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard completion.isVisible else { return false }
            switch commandSelector {
            case #selector(NSResponder.moveUp(_:)):
                completion.move(-1)
                return true
            case #selector(NSResponder.moveDown(_:)):
                completion.move(1)
                return true
            case #selector(NSResponder.insertNewline(_:)),
                 #selector(NSResponder.insertTab(_:)):
                if let item = completion.selectedItem { commit(item) }
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                completion.hide()
                parent.onCompletionVisibilityChange?(false)
                return true
            default:
                return false
            }
        }
    }
}
