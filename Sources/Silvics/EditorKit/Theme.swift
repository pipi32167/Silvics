import AppKit
import CoreText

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
    /// 标记字符由 `compressedLinePrefix(_:)` 压到宽度 ≈ 0（实测 0.02 pt），空出来的位置交给自绘符号。
    ///
    /// 这里**不**设行高下限：空列表行的行高由标记自己的字号兜住（标记用正文字号）。
    /// 早先用 0.1 pt 字号压宽，空行整行按 0.1 pt 算，行高与插入点高度都是 0.0001 pt
    /// （issue #58 E1）。
    static func listParagraph(level: Int = 1) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = CGFloat(appearance.lineSpacing)
        p.paragraphSpacing = 9
        p.lineBreakMode = .byWordWrapping
        // 每深一级右移 `ListLayout.levelStep`，第 1 级与标题、正文同左缘（issue #50）。
        let indent = ListLayout.offset(level: level)
        p.firstLineHeadIndent = indent
        p.headIndent = indent
        collapseTabStops(in: p)
        return p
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

    /// 0.1 pt 的字号：小到几乎只剩字形原点，配负 kern 把总宽压到真 0。
    ///
    /// 只给「不需要撑行高」的地方用：行内语法标记、行首前缀的末尾空白、整行折叠。
    /// 行首标记的正文部分不能用它：那一行可能只剩标记（空列表行），按 0.1 pt 算行高与
    /// 插入点就一起塌到 0.0001 pt（issue #58 E1）。
    static let hiddenMarkerFont = NSFont.systemFont(ofSize: 0.1)

    private static var markerKernCache: [String: CGFloat] = [:]

    /// 让一段文字整形后的总宽 ≈ 0 的 kern 值：`-整形宽度 × 3 / 字符数`。
    ///
    /// kern 在 AppKit 里是每个字形之后都加一次，所以除以字符数。
    /// 乘 3 是为了越过 TextKit 2 的饱和下限：实测（NewYork / SF，14 / 16.5 / 20 pt）
    /// 按 ×1 算还差 1–3 pt，×2 起就到底，×3 留余量。
    ///
    /// 宽度只能用 CoreText 整形量（`CTLineCreateWithAttributedString` +
    /// `CTLineGetTypographicBounds`）。`NSString.size(withAttributes:)` 不走整形，
    /// 对 `- [ ] ` 这类混合字宽的文字量出来偏小，压不干净。
    ///
    /// 结果按「字体 + 原文」缓存：正文重排时不重复测量，但字号变了必须重算。
    static func compressedMarkerKern(for marker: String, font: NSFont = bodyFont) -> CGFloat {
        guard !marker.isEmpty else { return 0 }
        let key = "\(font.fontName)@\(font.pointSize)|\(marker)"
        if let cached = markerKernCache[key] { return cached }
        let shaped = CTLineCreateWithAttributedString(
            NSAttributedString(string: marker, attributes: [.font: font])
        )
        let width = CGFloat(CTLineGetTypographicBounds(shaped, nil, nil, nil))
        let kern = -width * 3 / CGFloat(marker.utf16.count)
        if markerKernCache.count > 512 { markerKernCache.removeAll(keepingCapacity: true) }
        markerKernCache[key] = kern
        return kern
    }

    /// 行首前缀（列表标记 / 标题前缀 / 引用前缀 / 缩进）压宽后的分段属性，范围相对前缀起点。
    ///
    /// 分两段：
    /// - **其余字符**用正文字号 + 饱和负 kern。空列表行只剩它们，行高与插入点高度靠它撑。
    /// - **末尾空白**单独用 0.1 pt。负 kern 压到底的残差出在行尾那个字符上：实测正文字号下
    ///   `- ` / `- [ ] ` 的残差是 1.98 / 2.14 pt（≈ 空格 advance 的一半，与 kern 大小无关，
    ///   −8 到 −60 都不变）。把末尾空白换成 0.1 pt 后残差降到 **0.02 pt**，
    ///   而行高仍由前面的正文字号字符撑着（空行 20.00 = 正文行高）。
    ///   不这么分就只能接受列表正文比段落右移两 pt，issue #50 的第 1 级同左缘会破。
    ///
    /// 实测（六种标记 `- ` / `- [ ] ` / `1. ` / `10. ` / `> ` / `# ` × 14 / 16.5 / 20 pt ×
    /// 衬线 / 无衬线）：标记后正文起点 0.01–0.02 pt，行高 = 正文行高。
    static func compressedLinePrefix(
        _ prefix: String
    ) -> [(range: NSRange, attributes: [NSAttributedString.Key: Any])] {
        guard !prefix.isEmpty else { return [] }
        let ns = prefix as NSString
        var trailing = 0
        while trailing < ns.length {
            let last = ns.substring(with: NSRange(location: ns.length - 1 - trailing, length: 1))
            guard last == " " || last == "\t" else { break }
            trailing += 1
        }
        let headLength = ns.length - trailing
        var pieces: [(NSRange, [NSAttributedString.Key: Any])] = []
        if headLength > 0 {
            pieces.append((
                NSRange(location: 0, length: headLength),
                compressedMarkerAttributes(for: ns.substring(to: headLength))
            ))
        }
        if trailing > 0 {
            pieces.append((
                NSRange(location: headLength, length: trailing),
                zeroWidthAttributes(for: ns.substring(from: headLength))
            ))
        }
        return pieces
    }

    /// 行首标记正文部分的属性：**正文字号** + 饱和负 kern + 无色。字符一个不动。
    ///
    /// 字号必须与正文一致：行高与插入点高度取自这一行里最大的字体，而空列表行只剩标记。
    /// 只经 `compressedLinePrefix(_:)` 使用 —— 它会把末尾空白换成 0.1 pt，
    /// 否则行尾那个字符会留下两 pt 残差。
    static func compressedMarkerAttributes(for marker: String) -> [NSAttributedString.Key: Any] {
        [
            .font: bodyFont,
            .kern: compressedMarkerKern(for: marker),
            .foregroundColor: syntaxMarkHidden,
        ]
    }

    /// 真 0 宽的隐藏属性，0.1 pt 字号。两处用：
    ///
    /// 1. 行内语法标记（`**`、`[[`、`` ` ``）：它们永远和正文同处一行，撑行高没意义，
    ///    而正文字号压宽后每个标记会留 2.6–3.6 pt 横向空洞，`**加粗**` 一多正文就散了。
    /// 2. 行首前缀的末尾空白：那是负 kern 残差的来源（见 `compressedLinePrefix(_:)`）。
    static func zeroWidthAttributes(for marker: String) -> [NSAttributedString.Key: Any] {
        [
            .font: hiddenMarkerFont,
            .kern: compressedMarkerKern(for: marker, font: hiddenMarkerFont),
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
    /// 这类行**要**矮，与行首标记不是一回事（标记用正文字号，靠负 kern 压宽）。
    static func collapsedLineAttributes(for line: String) -> [NSAttributedString.Key: Any] {
        [
            .font: hiddenMarkerFont,
            .kern: compressedMarkerKern(for: line, font: hiddenMarkerFont),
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

    /// 独占一段的图片：按图片显示高度预留行高，图片本身由 `EditorTextView` 自绘。
    ///
    /// 上下限设成同一个值：这一行的高度就是图片高度加两份内缩，与
    /// `InlineImageLayout.imageRect(in:displaySize:)` 的纵向居中一致。
    /// 段后距与正文一致（9），图片与下一段之间才不会贴在一起。
    static func inlineImageParagraph(lineHeight: CGFloat) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.minimumLineHeight = lineHeight
        p.maximumLineHeight = lineHeight
        p.lineSpacing = 0
        p.paragraphSpacing = 9
        p.lineBreakMode = .byClipping
        collapseTabStops(in: p)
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
