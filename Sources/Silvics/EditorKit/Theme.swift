import AppKit

/// 编辑区与侧栏的视觉常量。
///
/// 语义色固定，自动跟随系统深浅色。字体与段落来自 `AppearanceSettings`：
/// 先 `Theme.apply(settings)`，再取 `bodyFont` / `codeFont` / `headingFont(level:)`。
/// 样式只在渲染期生效，不写进正文。
enum Theme {

    private(set) static var appearance = AppearanceSettings()

    /// 应用外观设置。只在主线程调用。
    static func apply(_ settings: AppearanceSettings) {
        appearance = settings.clamped
        // 行高缓存跟着外观走：换了字号 / 字体族要重新量。
        cachedBodyLineHeight = nil
    }

    // MARK: - 字体

    static var bodySize: CGFloat { CGFloat(appearance.bodySize) }
    static var bodyFont: NSFont { font(ofSize: bodySize, weight: .regular) }
    static var codeFont: NSFont { monoFont(size: CGFloat(appearance.codeSize)) }

    /// 正文字体族。`mono` 用于代码，正文与标题只取 system / serif。
    static func font(ofSize size: CGFloat, weight: NSFont.Weight) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        switch appearance.fontFamily {
        case .system:
            return base
        case .mono:
            return NSFont.monospacedSystemFont(ofSize: size, weight: weight)
        case .serif:
            guard let descriptor = base.fontDescriptor.withDesign(.serif),
                  let serif = NSFont(descriptor: descriptor, size: size) else { return base }
            return serif
        }
    }

    static func monoFont(size: CGFloat) -> NSFont {
        NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    static func headingSize(level: Int) -> CGFloat {
        CGFloat(appearance.headingSize(level: level))
    }

    static func headingFont(level: Int) -> NSFont {
        let size = headingSize(level: level)
        let weight: NSFont.Weight = level <= 2 ? .bold : .semibold
        return font(ofSize: size, weight: weight)
    }

    // MARK: - 颜色

    static let text = NSColor.labelColor
    static let secondaryText = NSColor.secondaryLabelColor
    static let tertiaryText = NSColor.tertiaryLabelColor
    /// 语法符号（`#`、`**`、`[[`）的淡色。现在只剩「光标行露源码」之外的地方用。
    static let syntaxMark = NSColor.quaternaryLabelColor

    /// 光标所在段落的语法符号：比正文（`labelColor`）淡一档，仍可读、可改。
    static let syntaxMarkActive = NSColor.secondaryLabelColor

    /// 非光标段落的语法符号：完全不可见。字符还在，宽度不变。
    static let syntaxMarkHidden = NSColor.clear

    /// 有效引用。
    static let linkText = NSColor(name: "linkText") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.48, green: 0.78, blue: 0.62, alpha: 1)
            : NSColor(red: 0.10, green: 0.42, blue: 0.28, alpha: 1)
    }

    /// 悬空引用（指向还不存在的笔记）。
    static let danglingText = NSColor(name: "danglingText") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.62, green: 0.62, blue: 0.66, alpha: 1)
            : NSColor(red: 0.48, green: 0.48, blue: 0.52, alpha: 1)
    }

    /// 未链接提及的淡下划线色。
    static let mentionUnderline = NSColor(name: "mentionUnderline") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.85, green: 0.72, blue: 0.35, alpha: 1)
            : NSColor(red: 0.62, green: 0.48, blue: 0.08, alpha: 1)
    }

    static let codeBackground = NSColor(name: "codeBackground") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1, alpha: 0.07)
            : NSColor(white: 0, alpha: 0.045)
    }

    static let quoteBar = NSColor(name: "quoteBar") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1, alpha: 0.18)
            : NSColor(white: 0, alpha: 0.12)
    }

    // MARK: - 表格

    /// 表格字号固定 13pt：列宽与 kern 都按这个字号的字宽度量，跟正文 / 代码字号脱钩。
    static let tableFontSize: CGFloat = 13

    static var tableFont: NSFont { NSFont.monospacedSystemFont(ofSize: tableFontSize, weight: .regular) }
    static var tableHeaderFont: NSFont { NSFont.monospacedSystemFont(ofSize: tableFontSize, weight: .bold) }

    /// pipe 的淡色。渲染态 pipe 本身不画（网格线代替它），
    /// 只有光标进到那一行时才用这个色把源码露出来。
    static let tablePipe = NSColor(name: "tablePipe") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1, alpha: 0.38)
            : NSColor(white: 0, alpha: 0.32)
    }

    /// 分隔行 `| --- |`：淡化到 40%，光标行恢复 `labelColor`。
    static let tableDelimiter = NSColor(name: "tableDelimiter") { appearance in
        NSColor.labelColor.withAlphaComponent(0.4)
    }

    /// 表格网格线（竖线 + 行线）。与表头分隔线同色，合成一个「真表格」的观感（对齐 Typora）。
    static let tableBorder = NSColor(name: "tableBorder") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1, alpha: 0.22)
            : NSColor(white: 0, alpha: 0.16)
    }

    /// 表头行下方的淡分隔线（下划线）。
    static let tableHeaderRule = NSColor(name: "tableHeaderRule") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1, alpha: 0.30)
            : NSColor(white: 0, alpha: 0.22)
    }

    /// 表格行的段落样式。
    ///
    /// `lineBreakMode = .byClipping`：表格行一旦软换行，后面半行会掉到下一视觉行，
    /// pipe 就永远对不齐。宁可横向裁掉，也不让列错位。
    static func tableParagraph(first: Bool, last: Bool) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 1
        p.paragraphSpacingBefore = first ? 8 : 0
        p.paragraphSpacing = last ? 8 : 0
        p.lineBreakMode = .byClipping
        return p
    }

    // MARK: - 代码高亮
    //
    // 只改字色，不改字符。深色模式下一律抬高亮度、降饱和，避免浅底配色在暗底上刺眼。

    /// 关键字（`let`、`func`、`return`、`\frac`）。
    static let tokenKeyword = NSColor(name: "tokenKeyword") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.83, green: 0.58, blue: 0.98, alpha: 1)
            : NSColor(red: 0.52, green: 0.13, blue: 0.62, alpha: 1)
    }

    /// 字符串（含三引号、模板字符串）。
    static let tokenString = NSColor(name: "tokenString") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.94, green: 0.62, blue: 0.46, alpha: 1)
            : NSColor(red: 0.66, green: 0.20, blue: 0.10, alpha: 1)
    }

    /// 注释（`//`、`#`、`%`、`/* */`）。压亮度，不与正文抢注意力。
    static let tokenComment = NSColor(name: "tokenComment") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.56, green: 0.66, blue: 0.58, alpha: 1)
            : NSColor(red: 0.38, green: 0.47, blue: 0.40, alpha: 1)
    }

    /// 数字（`42`、`0x1F`、`1e-3`）。
    static let tokenNumber = NSColor(name: "tokenNumber") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.56, green: 0.73, blue: 0.99, alpha: 1)
            : NSColor(red: 0.10, green: 0.30, blue: 0.72, alpha: 1)
    }

    /// 函数名（标识符后紧跟 `(`）。
    static let tokenFunction = NSColor(name: "tokenFunction") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.47, green: 0.83, blue: 0.86, alpha: 1)
            : NSColor(red: 0.06, green: 0.40, blue: 0.44, alpha: 1)
    }

    /// token 类别 → 字色。`plain` 返回 `nil`：调用方跳过，保留正文色。
    static func tokenColor(_ kind: CodeTokenKind) -> NSColor? {
        switch kind {
        case .keyword: return tokenKeyword
        case .string: return tokenString
        case .comment: return tokenComment
        case .number: return tokenNumber
        case .function: return tokenFunction
        case .plain: return nil
        }
    }

    // MARK: - 段落

    static func bodyParagraph() -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = CGFloat(appearance.lineSpacing)
        p.paragraphSpacing = 9
        p.lineBreakMode = .byWordWrapping
        return p
    }

    static func headingParagraph(level: Int) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 2
        p.paragraphSpacingBefore = level <= 2 ? 16 : 12
        p.paragraphSpacing = 6
        return p
    }

    static func codeParagraph() -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 2
        p.paragraphSpacingBefore = 6
        p.paragraphSpacing = 10
        p.firstLineHeadIndent = 10
        p.headIndent = 10
        return p
    }

    static func quoteParagraph(level: Int = 1) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 4
        p.paragraphSpacing = 8
        // 与列表同一套缩进：标记压缩后正文从 `ListLayout.offset(level:)` 开始，换行也对齐。
        let indent = ListLayout.offset(level: level)
        p.firstLineHeadIndent = indent
        p.headIndent = indent
        collapseTabStops(in: p)
        return p
    }

    /// 列表行（无序 / 有序 / 待办）的段落样式。
    ///
    /// `firstLineHeadIndent` 与 `headIndent` 相同：首行与软换行后的行左缘一致。
    /// 标记字符由 `compressedMarkerAttributes(for:)` 压到宽度 ≈ 0，空出来的位置交给自绘符号。
    ///
    /// `minimumLineHeight` 是给「空列表行」的：那一行只剩压宽后的标记（0.1 pt 字号），
    /// 不给下限时整行按 0.1 pt 算 —— 实测行高与插入点高度都是 **0.0001 pt**，
    /// 于是回车后新行矮一大截、光标几乎看不见，一敲正文（正文字体）就恢复（issue #58 E1）。
    /// 插入点高度跟的是行片段高度，不是插入点处字体的字号，所以行高下限一并解决光标。
    static func listParagraph(level: Int = 1) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = CGFloat(appearance.lineSpacing)
        p.paragraphSpacing = 9
        p.lineBreakMode = .byWordWrapping
        p.minimumLineHeight = bodyLineHeight
        // 每深一级右移 `ListLayout.levelStep`，第 1 级与标题、正文同左缘（issue #50）。
        let indent = ListLayout.offset(level: level)
        p.firstLineHeadIndent = indent
        p.headIndent = indent
        collapseTabStops(in: p)
        return p
    }

    /// 正文一行的实际排版高度。列表段落拿它当行高下限。
    ///
    /// 只能手算：实测（serif 16.5；`EditorView` 的 TextKit 2 真排版下正文行高 = 20.00）
    /// - `ascender - descender` = 19.69，再 `ceil` = **20.00** ✔
    /// - `NSLayoutManager.lineFragmentUsedRect` = 23.00
    /// - 单独搭一套 `NSTextLayoutManager` 量的 `typographicBounds` 也是 23.00
    ///
    /// 后两者把行间空隙也算进去了（文本视图里不用），拿它们等于把列表行抬高三 pt。
    private static var cachedBodyLineHeight: CGFloat?

    static var bodyLineHeight: CGFloat {
        if let cached = cachedBodyLineHeight { return cached }
        let height = ceil(bodyFont.ascender - bodyFont.descender)
        cachedBodyLineHeight = height
        return height
    }

    /// 把列表 / 引用段落里的制表位压到最小。
    ///
    /// tab 缩进（`\t- 甲`）按制表位跳格走，跟字号、kern 都无关，压宽压不住它：
    /// 默认制表位每隔 28 pt 一格，行首那个 tab 白白占 6 pt（5 + 缩进 22 → 下一个格 28）。
    /// 这里清空自定义制表位、把默认间隔压到 0.1 pt，行首 tab 只剩 0.1 pt。
    ///
    /// 不能写 0：实测制表位间隔为 0 时 TextKit 2 不再为这一段产出 `textLineFragments`，
    /// 整段量不到位置（`EditorIndentTests` 的 tab 用例会直接量不到 x）。
    /// 代价：这两类段落里行中间的 tab 不再对到制表位——列表正文里几乎不会用到。
    static func collapseTabStops(in paragraph: NSMutableParagraphStyle) {
        paragraph.tabStops = []
        paragraph.defaultTabInterval = 0.1
    }

    // MARK: - 行首标记的两种宽度

    /// 压宽后标记的字号。小到几乎只剩字形原点，配负 kern 把总宽压到 0。
    ///
    /// 字号不能再退回去改成正文字号再用大负 kern：实测（`- [ ] ` / bodyFont）
    /// 每字约 −4.74 pt，TextKit 2 仍会留下 3.9–4.3 pt 的净宽度，
    /// 三种列表的标记宽度因此各不相同，正文左缘对不齐（issue #58 E1 / E2 实测）。
    /// 小字号真正的副作用是「空列表行行高塌陷」，那个在 `listParagraph` 里用行高下限解决。
    static let hiddenMarkerFont = NSFont.systemFont(ofSize: 0.1)

    private static var markerKernCache: [String: CGFloat] = [:]

    /// 让一段标记的总宽 ≈ 0 的 kern 值：`-总宽 / 字符数`。
    ///
    /// kern 在 AppKit 里是每个字形之后都加一次，所以除以字符数即可。
    /// 结果按「字体 + 标记原文」缓存：正文重排时不会重新测量（按键不重测全篇），
    /// 但字号一变必须重算 —— 只拿原文当 key 会命中旧字号的旧值。
    static func compressedMarkerKern(for marker: String, font: NSFont = hiddenMarkerFont) -> CGFloat {
        guard !marker.isEmpty else { return 0 }
        let key = "\(font.fontName)@\(font.pointSize)|\(marker)"
        if let cached = markerKernCache[key] { return cached }
        let width = (marker as NSString).size(withAttributes: [.font: font]).width
        let kern = -width / CGFloat(marker.utf16.count)
        if markerKernCache.count > 512 { markerKernCache.removeAll(keepingCapacity: true) }
        markerKernCache[key] = kern
        return kern
    }

    /// 隐藏态标记属性：字号 0.1 + 负 kern + 无色。字符一个不动。
    static func compressedMarkerAttributes(for marker: String) -> [NSAttributedString.Key: Any] {
        [
            .font: hiddenMarkerFont,
            .kern: compressedMarkerKern(for: marker),
            .foregroundColor: syntaxMarkHidden,
        ]
    }

    /// 可见态标记的排版宽度。光标段落露源码时，正文就右移这么多（S37）。
    static func visibleMarkerWidth(_ marker: String) -> CGFloat {
        (marker as NSString).size(withAttributes: visibleMarkerAttributes()).width
    }

    /// 光标段落里的标记属性：正常字号、没有 kern（S37）。
    static func visibleMarkerAttributes() -> [NSAttributedString.Key: Any] {
        [
            .font: bodyFont,
            .foregroundColor: syntaxMarkActive,
        ]
    }

    /// 整行折叠（围栏行、表格分隔行）。
    ///
    /// 这两类行在渲染态没有阅读价值，还会把块顶与表格内部顶出一条空行：
    /// 整行字号压到 0.1 + 负 kern → 宽 ≈ 0，再把行高压到 1 pt。
    /// 光标落在这一行时改回原文（否则那一行没法直接改）。
    /// 这类行**要**矮，与行首标记不是一回事（标记的行高由 `listParagraph` 的下限兜住）。
    static func collapsedLineAttributes(for line: String) -> [NSAttributedString.Key: Any] {
        [
            .font: hiddenMarkerFont,
            .kern: compressedMarkerKern(for: line),
            .foregroundColor: syntaxMarkHidden,
            .paragraphStyle: collapsedParagraph(),
        ]
    }

    /// 折叠行的段落样式：行高与段间距都压到最小。
    static func collapsedParagraph() -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.minimumLineHeight = 1
        p.maximumLineHeight = 1
        p.lineSpacing = 0
        p.paragraphSpacing = 0
        p.paragraphSpacingBefore = 0
        p.firstLineHeadIndent = 0
        p.headIndent = 0
        return p
    }

    // MARK: - 基础属性

    static func baseAttributes() -> [NSAttributedString.Key: Any] {
        [
            .font: bodyFont,
            .foregroundColor: text,
            .paragraphStyle: bodyParagraph(),
        ]
    }

    /// 光标处新输入字符的默认属性。避免继承上一段的粗体或标题样式。
    static func typingAttributes() -> [NSAttributedString.Key: Any] {
        [
            .font: bodyFont,
            .foregroundColor: text,
            .paragraphStyle: bodyParagraph(),
        ]
    }
}
