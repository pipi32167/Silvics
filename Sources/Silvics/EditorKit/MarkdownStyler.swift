import Foundation
import Markdown

struct OutlineHeading: Identifiable {
    let level: Int
    let title: String
    let range: NSRange

    var id: Int { range.location }
}

struct ExternalMarkdownLink: Equatable {
    let range: NSRange
    let url: URL
}

/// 编辑区需要的全部样式区间。单位一律是 UTF-16 的 `NSRange`。
struct EditorSpans {
    /// 标题的**正文**区间（不含 ATX 的 `## `，也不含 Setext 的下划线行）。
    var headings: [(level: Int, range: NSRange)] = []
    /// Setext 标题的下划线行（`甲\n---` 的第二行）。渲染态折殱，与围栏行同一套。
    var setextUnderlines: [NSRange] = []
    var outline: [OutlineHeading] = []
    var strongs: [NSRange] = []
    var emphases: [NSRange] = []
    var inlineCodes: [NSRange] = []
    var codeBlocks: [NSRange] = []
    var blockQuotes: [NSRange] = []
    var listItems: [NSRange] = []
    var markdownLinks: [NSRange] = []
    var externalLinks: [ExternalMarkdownLink] = []
    /// 图片 `![alt](url)` 的整段区间（含 `![` 与 `](url)`）。
    ///
    /// 图片与链接分开收：链接的头部是 `[`，图片是 `![`，压宽时要呑掉两个字符；
    /// 分成两个数组比在同一个数组里猜“这一条是链接还是图片”干净，
    /// 调用方（染色 / 压宽）各取所需。
    var images: [NSRange] = []
    /// 标题行首的 `#` 前缀，单独淡化。
    var headingMarkers: [NSRange] = []
    /// Markdown 反斜杠转义的 `\` 区间（issue #115）。
    ///
    /// 只收「反斜杠 + 可转义 ASCII 标点」里的那个反斜杠，且跳过代码块 / 行内代码 /
    /// 链接与图片的定界符（`](url)`）：那几处的反斜杠是内容或已由定界符压宽。
    /// 渲染态把它压到 ≈ 0 宽（字符还在，偏移不变），源码态原样显示。
    var escapeMarkers: [NSRange] = []
}

/// 一段引用：每行前缀 `> `（压宽用）+ 整块区间（画竖线用）+ 嵌套层级。
struct QuoteMark: Equatable {
    /// 第一行的 `>` 加其后空格（允许前导缩进）的区间。
    /// 保留它是为了让「整块第一行」有一个稳定的代表区间（竖线定位、测试断言都用它）。
    var range: NSRange
    /// 块内**每一行**的前缀区间。压宽要逐行做：只压第一行会让第 2 行起正文右移一截。
    var prefixes: [NSRange] = []
    /// 连续同级引用行的整块区间（首行行首到末行行尾，不含换行）。竖线按它算高度。
    var blockRange: NSRange
    /// 缩进层级，从 1 起。2 空格或 1 个 tab 算一级。
    var level: Int

    /// 该压宽的区间（有 `prefixes` 用它，老调用点退回 `range`）。
    var allPrefixes: [NSRange] { prefixes.isEmpty ? [range] : prefixes }
}

/// 一次逐行扫描的全部结果（issue #50：性能与多级缩进）。
///
/// 原来 `restyle` 为了拿到列表、缩进、引用、标题、围栏五种区间，各调一次
/// `scanLineMarkers`，同一篇正文扫五遍。长文（剪藏）切换时这是主要开销之一，
/// 所以把逐行扫描收敛成一次，五个视图都从同一份结果里取。
struct LineScan {
    var listMarkers: [ListMarker]
    var indents: [NSRange]
    var quotes: [QuoteMark]
    var headings: [NSRange]
    var todos: [NSRange]
    var fences: [NSRange]
    /// 分隔符行（issue #71）。
    var thematicBreaks: [MarkdownStyler.ThematicBreak]
    /// 每行的原始标记，供「语法标记」再拼一遍。
    var lines: [MarkdownStyler.LineMarkers]
}

/// 语法标记（`##`、`- [ ]`、`[[`、反引号）在「光标行露源码」模式下的两组区间。
///
/// 两组都只是**颜色**差异，字符一个不动：宽度不变，行内位置不变。
/// 之所以分成两组而不是返回一个布尔，是为了让调用方一次改完属性，不用自己再分桶。
struct SyntaxMarkVisibility: Equatable {
    /// 全部标记区间，按位置升序、互不重叠。
    var all: [NSRange] = []
    /// 光标所在段落内：用可读的语法色，用户能看见、能改。
    var show: [NSRange] = []
    /// 其他段落：设为 `.clear`（看不见，但字符还在）。
    var hide: [NSRange] = []
}

/// 行内语法标记 + 它属于哪一段（对齐 Typora 的「行内露源码」）。
///
/// 与 `SyntaxMarkVisibility` 的区别是**粒度**：块级标记按段分（而且永不露），
/// 行内标记按自己那一段分——光标落在粗体里就只露这一处 `**`，同行的其他标记继续藏着。
struct InlineSyntaxMark: Equatable {
    /// 要压宽 / 露出的标记区间（`**`、反引号、`[[`、`](url)`）。
    var range: NSRange
    /// 所属的那一段。光标落在它里面才把这处标记露出来。
    var owner: NSRange
}

/// 一个代码块里「该上色」的那段：内容行，不含围栏行。
struct CodeBlockRegion: Equatable {
    /// 内容行区间（不含首尾围栏，末尾不含换行）。
    var contentRange: NSRange
    /// 围栏上的语言标记原文（` ```swift linenums ` → `swift`）；空表示未标注或缩进代码块。
    var language: String
}

/// 一条围栏行在渲染态的角色。
///
/// 围栏行折殁成 1 pt 行高（S65），但块外侧的段间距要由它撑着：折殁只是把这一行压矮，
/// 不该把代码块的段前距 / 段后距一起吐掉（issue #60 R1）。
struct CodeFenceLine: Equatable {
    /// 整行区间（含容器前缀，不含换行）。
    var range: NSRange
    /// 块首：上方要留出块的段前距。
    var startsBlock: Bool
    /// 块尾：下方要留出块的段后距。
    var endsBlock: Bool
    /// 块里没有内容行（```` ``` ```` 紧跟 ```` ``` ````）：两条围栏之间要顶起一行代码的高度。
    var emptyBlock: Bool

    init(range: NSRange, startsBlock: Bool = false, endsBlock: Bool = false, emptyBlock: Bool = false) {
        self.range = range
        self.startsBlock = startsBlock
        self.endsBlock = endsBlock
        self.emptyBlock = emptyBlock
    }
}

/// 把 `swift-markdown` 的 AST 区间翻译成 `NSRange`。
///
/// 关键坑（见设计文档 7.4）：`SourceLocation.column` 的单位是 **UTF-8 字节**，
/// 不是字符，也不是 UTF-16。按字符映射会让整篇中文笔记的样式全部错位。
enum MarkdownStyler {

    /// - Parameter lineScan: 已经算好的逐行扫描结果。传了就复用，不传就自己扫。
    ///   `EditorStylePlan` 已经扫过一遍，传进来可以省掉一次全篇逐行匹配。
    static func analyze(
        _ text: String,
        lineScan: LineScan? = nil,
        maxHeadingLevel: Int = maxHeadingLevel
    ) -> EditorSpans {
        guard !text.isEmpty else { return EditorSpans() }
        let ns = text as NSString
        let headingLimit = clampedHeadingLevel(maxHeadingLevel)

        let byteToUTF16 = buildByteToUTF16Map(text)
        let lineStarts = buildUTF8LineStarts(text)
        let document = Document(parsing: text, options: [.parseBlockDirectives])
        // 块引用懒惰续行的列偏移修正，见 `columnShifts(in:text:)`。
        let shifts = columnShifts(in: document, text: text)
        let byteCount = text.utf8.count
        let uint16Count = text.utf16.count

        /// 块级区间：column 就是原始行的字节列，不用修正。
        func nsRange(_ range: SourceRange?) -> NSRange? {
            convert(range, shifts: [:])
        }

        /// 行内区间（粗体 / 斜体 / 行内代码 / 链接）：块引用里可能整行偏移，按行修正。
        func inlineRange(_ range: SourceRange?) -> NSRange? {
            convert(range, shifts: shifts)
        }

        func convert(_ range: SourceRange?, shifts: [Int: Int]) -> NSRange? {
            guard let range else { return nil }
            let lo = range.lowerBound
            let hi = range.upperBound
            guard lo.line >= 1, lo.line <= lineStarts.count,
                  hi.line >= 1, hi.line <= lineStarts.count else { return nil }
            let loByte = lineStarts[lo.line - 1] + lo.column - 1 + (shifts[lo.line] ?? 0)
            let hiByte = lineStarts[hi.line - 1] + hi.column - 1 + (shifts[hi.line] ?? 0)
            guard loByte >= 0, hiByte >= 0,
                  loByte <= byteCount, hiByte <= byteCount,
                  loByte <= hiByte else { return nil }
            let start = Int(byteToUTF16[loByte])
            let end = Int(byteToUTF16[hiByte])
            guard start <= uint16Count, end <= uint16Count else { return nil }
            return NSRange(location: start, length: max(0, end - start))
        }

        var collector = Collector()
        collector.visit(document)

        // 列表行只在出现 Setext 下划线时才用得上：真需要时才算，不让每次重排都多扫一遍。
        var lazyListLineStarts: Set<Int>?
        func listLineStarts() -> Set<Int> {
            if let cached = lazyListLineStarts { return cached }
            let resolved = lineScan ?? scan(text, maxLevel: headingLimit)
            let starts = Set(resolved.listMarkers.map(\.markerRange.location))
            lazyListLineStarts = starts
            return starts
        }

        var spans = EditorSpans()
        for heading in collector.headings {
            // S03：概念笔记与日记只认 1–3 级，四个及以上 `#` 当段落。`swift-markdown` 会报
            // 4–6 级，与逐行扫描的 `maxLevel` 口径对齐 —— 两边共用 `headingLimit`。
            // 剪藏阅读版 / 大纲传 6（issue #115），其余保持默认 3。
            guard heading.level <= headingLimit else { continue }
            guard let range = nsRange(heading.range) else { continue }
            let content = headingContentRange(heading, inlineRange: inlineRange) ?? range
            let underline = setextUnderlineRange(heading: range, content: content, in: ns)
            // issue #71 / #91 / #102：列表行 + 纯短划线的下划线不是标题。整条丢掉 —— 标题、
            // 下划线、大纲三样一起，否则上一行照旧按 H2 排字、下划线行照旧折殱并露成可见色。
            // 两条判据并列，都能单独判定，短的先试（不必扫全文的列表行）。
            if let underline, isEmptyListMarkerLine(underline: underline, in: ns)
                || isIndentedEmptyListItem(
                    content: content, underline: underline, in: ns, listLineStarts: listLineStarts()
                ) {
                continue
            }
            spans.headings.append((heading.level, content))
            if let underline {
                spans.setextUnderlines.append(underline)
            }
            let title = heading.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty {
                spans.outline.append(OutlineHeading(level: heading.level, title: title, range: content))
            }
        }
        spans.strongs = collector.strongs.compactMap(inlineRange)
        spans.emphases = collector.emphases.compactMap(inlineRange)
        spans.inlineCodes = collector.inlineCodes.compactMap(inlineRange)
        spans.codeBlocks = excludingListLines(collector.codeBlocks.compactMap(nsRange), in: text)
        spans.blockQuotes = collector.blockQuotes.compactMap(nsRange)
        spans.listItems = collector.listItems.compactMap(nsRange)
        for link in collector.links {
            guard let range = inlineRange(link.range) else { continue }
            spans.markdownLinks.append(range)
            // HTTP(S) 链接交给默认浏览器。以标签范围命中，保留地址与标记的普通编辑行为。
            guard let destination = link.destination, let url = URL(string: destination),
                  let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  let host = url.host, !host.isEmpty,
                  let first = inlineRange(link.child(at: 0)?.range),
                  let last = inlineRange(link.child(at: link.childCount - 1)?.range) else { continue }
            let label = NSUnionRange(first, last)
            guard label.length > 0, NSIntersectionRange(range, label) == label else { continue }
            spans.externalLinks.append(ExternalMarkdownLink(range: label, url: url))
        }
        spans.images = collector.images.compactMap(inlineRange)
        // 链接 / 图片的定界符（`[` 头、`](url)` 尾）已经由行内标记压宽；里面的反斜杠
        // （如粘贴链接里的 `\)`）属于定界符，不按转义再藏一次。
        var linkDelimiters: [NSRange] = []
        for span in spans.markdownLinks {
            linkDelimiters += linkDelimiterRanges(in: ns, span: span)
        }
        for span in spans.images {
            linkDelimiters += linkDelimiterRanges(in: ns, span: span, leadingLength: 2)
        }
        spans.escapeMarkers = escapeMarkerRanges(
            in: text,
            codeBlocks: spans.codeBlocks,
            inlineCodes: spans.inlineCodes,
            linkDelimiters: linkDelimiters
        )
        spans.headingMarkers = headingMarkerRanges(in: text, maxLevel: headingLimit)
        return spans
    }

    /// 标题的正文区间：全部子节点的并集。
    ///
    /// ATX 的 `## ` 前缀与 Setext 的下划线行都不是标题正文，不能跟着吃标题字号：
    /// 前者由 `headingMarkerRanges` 压宽，后者单独折殱（issue #60 R6）。
    private static func headingContentRange(
        _ heading: Heading,
        inlineRange: (SourceRange?) -> NSRange?
    ) -> NSRange? {
        var union: NSRange?
        for child in heading.children {
            guard let range = inlineRange(child.range) else { continue }
            union = union.map { NSUnionRange($0, range) } ?? range
        }
        return union
    }

    /// Setext 标题的下划线行：`甲\n---` 的第二行。
    ///
    /// `swift-markdown` 的 Heading 区间从文字行行首盖到下划线行行尾（含换行），
    /// 标题样式落在下划线上就是一个 23 pt 的 `---`、再加上 22 pt 空白（D13）。
    /// 判据：**正文最后一行的下一行**，去掉容器前缀（`> ` / 缩进）后只剩 `-` 或 `=`。
    /// ATX 标题的正文区间后面只剩空白，拿不出下划线，返回 nil。
    ///
    /// 取「正文的下一行」而不是「标题区间的最后一行」（issue #91）：标题区间不一定停在下划线行上。
    /// `- 白天\n  - \n  - 继续优化` 的 Heading 区间盖到第 3 行（cmark 把下划线后面的嵌套列表
    /// 一起算进标题），取最后一行就永远匹配不到纯短划线 → 下划线找不到 → 上一行按 H2 排字。
    /// 只有「下划线是标题区间最后一行的最后一段」时才去取最后一行，是旧实现的边界漏洞。
    static func setextUnderlineRange(heading: NSRange, content: NSRange, in text: NSString) -> NSRange? {
        guard content.length > 0, heading.length > 0 else { return nil }
        let contentEnd = content.location + content.length
        let end = heading.location + heading.length
        guard contentEnd <= text.length, end <= text.length, contentEnd < end else { return nil }

        // 正文最后一行的行尾 → 下划线从它的下一行开始。
        let contentLine = text.lineRange(for: NSRange(location: contentEnd - 1, length: 0))
        let lineStart = NSMaxRange(contentLine)
        guard lineStart < end, lineStart < text.length else { return nil }

        // 下划线行的右端：下一个换行，或标题区间末尾，谁先到算谁。
        var lineEnd = lineStart
        while lineEnd < end, lineEnd < text.length {
            let ch = text.character(at: lineEnd)
            if ch == 0x0A || ch == 0x0D { break }
            lineEnd += 1
        }

        // 行内找那一段 `-` / `=`：前面只允许容器前缀（缩进、`> `）。
        var runStart = lineStart
        while runStart < lineEnd {
            let ch = text.character(at: runStart)
            if ch == 0x20 || ch == 0x09 || ch == UInt16(UInt8(ascii: ">")) {
                runStart += 1
                continue
            }
            break
        }
        var runEnd = lineEnd
        while runEnd > runStart {
            let ch = text.character(at: runEnd - 1)
            if ch == 0x20 || ch == 0x09 { runEnd -= 1 } else { break }
        }
        let dash = UInt16(UInt8(ascii: "-"))
        let equals = UInt16(UInt8(ascii: "="))
        guard runEnd > runStart else { return nil }
        for position in runStart..<runEnd where text.character(at: position) != dash && text.character(at: position) != equals {
            return nil
        }
        return NSRange(location: runStart, length: runEnd - runStart)
    }

    /// 下划线行本身就是一个空列表行时，它不是 Setext 下划线（issue #102）。
    ///
    /// 场景：正文是 `技术细节包含但不限于\n- `。CommonMark 规定「首行为空的列表项不能打断段落」，
    /// 于是那一行没被读成列表，cmark 退一步把它当成上一段的 Setext 下划线 → 上一行按 H2 排字
    /// （16.5 → 23.1 pt）、大纲里多一个二级标题、那行的 `- ` 又被当成下划线折殱。
    /// 用户在 `- ` 后面敲一个字（`- 12`），列表立刻能打断段落，上一行掉回正文 —— 同一份正文
    /// 只差一个字，字号就跳。
    ///
    /// 判据（与 `setextUnderlineRange` 同口径）：容器前缀（缩进 / `> `）之后整行只剩
    /// **一个 `-` 加至少一个空白**，也就是逐行扫描认得的空列表项（S28：`-` 后必须有空白才是列表）。
    /// 挖得很窄：
    /// - 只认**一个**短划线：`甲\n--`、`甲\n---` 仍是真 Setext；
    /// - `-` 后面必须有空白：`甲\n-` 的裸短划线（S29 说它不是列表）仍是真 Setext；
    /// - 只认 `-`：`*` / `+` / `1.` 不是 Setext 下划线字符，cmark 本来就不会读成标题。
    private static func isEmptyListMarkerLine(underline: NSRange, in ns: NSString) -> Bool {
        guard underline.length == 1, NSMaxRange(underline) <= ns.length else { return false }
        guard ns.character(at: underline.location) == UInt16(UInt8(ascii: "-")) else { return false }

        let line = ns.lineRange(for: underline)
        var lineEnd = line.location + line.length
        // 行尾的换行（LF / CRLF）不算行内内容。
        while lineEnd > underline.location {
            let ch = ns.character(at: lineEnd - 1)
            guard ch == 0x0A || ch == 0x0D else { break }
            lineEnd -= 1
        }

        // 短划线之后：至少一个空白，整行其余什么都没有。
        guard lineEnd > NSMaxRange(underline) else { return false }
        for position in NSMaxRange(underline)..<lineEnd {
            let ch = ns.character(at: position)
            guard ch == 0x20 || ch == 0x09 else { return false }
        }

        // 短划线之前：只有容器前缀（缩进、`> `）。
        for position in line.location..<underline.location {
            let ch = ns.character(at: position)
            guard ch == 0x20 || ch == 0x09 || ch == UInt16(UInt8(ascii: ">")) else { return false }
        }
        return true
    }

    /// 列表行的下一行只有 1–3 个短划线时，那是一个缩进后的空列表项，不是 Setext 下划线（issue #71）。
    ///
    /// 场景：正文是 `- 甲\n- 乙\n` 时在空条目末尾按 Tab，`IndentCommand` 正确产出 `- 甲\n- 乙\n  - `。
    /// 缩进没问题，但 `swift-markdown` 按 CommonMark 判：`-` 后跟 1–3 个空格缩进的一行短划线，
    /// 就是上面那段的 Setext 二级标题下划线。于是两套判断打架 —— 上一行的 `乙` 按 H2 排字
    /// （16.5 → 23.1 pt），下划线行被折殱、光标进去又露成可见色（看起来多了一个 `-`），
    /// 大纲里还凭空多一个二级标题。逐行扫描说第 3 行是第 2 级列表项，那就它说了算：
    /// **列表行下面的短划线优先读成空列表项**。
    ///
    /// 挖得很窄，只挖「正文行是列表行」+「下划线只有 1-3 个 `-`」这一种：
    /// `甲\n---`、`甲\n===`、`- 甲\n  ===` 这些真 Setext 不受影响。
    private static func isIndentedEmptyListItem(
        content: NSRange,
        underline: NSRange,
        in ns: NSString,
        listLineStarts: Set<Int>
    ) -> Bool {
        guard content.length > 0, content.location < ns.length else { return false }
        guard underline.length >= 1, underline.length <= 3,
              NSMaxRange(underline) <= ns.length else { return false }
        let dashes = ns.substring(with: underline)
        guard dashes.allSatisfy({ $0 == "-" }) else { return false }
        let lineStart = ns.lineRange(for: NSRange(location: content.location, length: 0)).location
        return listLineStarts.contains(lineStart)
    }

    /// 只认 1–3 级标题（S03）：两条路径（`swift-markdown` 解析与逐行扫描）共用这一个上限。
    static let maxHeadingLevel = 3

    /// 剪藏阅读版与大纲的标题级别上限：1–6 级（issue #115）。
    /// 概念笔记与日记不传它，继续按 `maxHeadingLevel = 3`（S03）。
    static let clipMaxHeadingLevel = 6

    /// 把标题级别上限夹进 1...6。
    static func clampedHeadingLevel(_ raw: Int) -> Int {
        min(max(1, raw), clipMaxHeadingLevel)
    }

    /// Markdown 可被反斜杠转义的 ASCII 标点（CommonMark：`!"#$%&'()*+,-./:;<=>?@[\]^_`{|}~`）。
    private static let escapableASCII: Set<UInt16> = {
        let chars = "!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~"
        return Set(chars.utf16)
    }()

    /// 反斜杠转义里的 `\` 区间（升序、不重叠）。
    ///
    /// 只收反斜杠本身；被转义的标点保持在原位可见。`\\`（转义的反斜杠）只藏第一个，
    /// 第二个照常显示成一个反斜杠。代码块 / 行内代码 / 链接图片定界符里的反斜杠跳过。
    static func escapeMarkerRanges(
        in text: String,
        codeBlocks: [NSRange],
        inlineCodes: [NSRange],
        linkDelimiters: [NSRange]
    ) -> [NSRange] {
        guard !text.isEmpty else { return [] }
        let ns = text as NSString
        let excluded = codeBlocks + inlineCodes + linkDelimiters
        func isExcluded(_ index: Int) -> Bool {
            excluded.contains { index >= $0.location && index < $0.location + $0.length }
        }
        var out: [NSRange] = []
        var index = 0
        while index + 1 < ns.length {
            if ns.character(at: index) == UInt16(UInt8(ascii: "\\")), !isExcluded(index),
               escapableASCII.contains(ns.character(at: index + 1)) {
                out.append(NSRange(location: index, length: 1))
                index += 2
                continue
            }
            index += 1
        }
        return out
    }

    /// 表格块识别（表头行 + 分隔行 + 数据行，列数一致才算）。
    ///
    /// 实现在 `TableLayout`：识别、显示宽度、kern 与渲染属性放在同一层，只此一处。
    static func tableBlocks(in text: String) -> [TableBlock] {
        TableLayout.blocks(in: text)
    }

    // MARK: - 偏移映射

    /// 每行的**行内**列偏移修正（单位：UTF-8 字节），只对「column 与原始行对不上」的行有值。
    ///
    /// 触发场景：块引用的**懒惰续行**。上一行写 `> 引用`，下一行不写 `>` 直接接着写，
    /// CommonMark 仍把它算在引用块里，而 cmark 给行内节点报的 column 把 `> ` 的宽度算进去了，
    /// 于是整行右移两位：`**粗**` 的区间取成 `粗**`，星号留在屏幕上，粗体也错位。
    /// 反过来，`  > 甲` 这种带前导空格的引用行，行内 column 又把缩进吃掉了。
    ///
    /// 只修行内：块级节点（引用 / 列表 / 代码块）的 column 本来就是原始列，
    /// 一起修会把整块区间推出正文范围。
    ///
    /// 校准办法：拿行内 `Text` 节点的原文，在原始行里找回它的真实字节位置，差值就是偏移。
    /// 找不回来（转义、实体这类改写过的内容）就跳过这一行，保持原样。
    private static func columnShifts(in document: Document, text: String) -> [Int: Int] {
        let lines = text.utf8.split(separator: 0x0A, omittingEmptySubsequences: false).map { Array($0) }
        var shifts: [Int: Int] = [:]
        var stack: [Markup] = [document]
        while let node = stack.popLast() {
            for child in node.children { stack.append(child) }
            guard let textNode = node as? Text, let range = textNode.range else { continue }
            let line = range.lowerBound.line
            guard line >= 1, line <= lines.count, shifts[line] == nil else { continue }
            let haystack = lines[line - 1]
            let needle = Array(textNode.string.utf8)
            guard !needle.isEmpty, needle.count <= haystack.count else { continue }
            let column = range.lowerBound.column - 1
            var found: Int?
            // 先试原位置，再向两侧慢慢搜：偏移就是块引用标记的宽度，最多十几个字节。
            for delta in 0...12 {
                for candidate in delta == 0 ? [column] : [column - delta, column + delta] {
                    guard candidate >= 0, candidate + needle.count <= haystack.count else { continue }
                    if Array(haystack[candidate..<(candidate + needle.count)]) == needle {
                        found = candidate
                        break
                    }
                }
                if found != nil { break }
            }
            guard let start = found, start != column else { continue }
            shifts[line] = start - column
        }
        return shifts
    }

    /// 每个 UTF-8 字节边界对应的 UTF-16 偏移。数组长度 = utf8.count + 1。
    static func buildByteToUTF16Map(_ text: String) -> [Int32] {
        var map = [Int32](repeating: 0, count: text.utf8.count + 1)
        var byte = 0
        var utf16 = 0
        for ch in text {
            let bytes = ch.utf8.count
            let units = ch.utf16.count
            for k in 0..<bytes {
                map[byte + k] = Int32(utf16)
            }
            byte += bytes
            utf16 += units
        }
        map[text.utf8.count] = Int32(utf16)
        return map
    }

    /// 每行起始处的 UTF-8 字节偏移，下标 0 对应第 1 行。
    static func buildUTF8LineStarts(_ text: String) -> [Int] {
        var starts: [Int] = [0]
        var offset = 0
        for byte in text.utf8 {
            offset += 1
            if byte == 0x0A { starts.append(offset) }
        }
        return starts
    }

    /// 行首 `#` 加其后空格的前缀区间。
    ///
    /// `maxLevel` 默认 `maxHeadingLevel`：日记只认 1–3 级标题（S03），`####` 当段落，标记也不淡化。
    /// 多空格（S04）整段算标记，避免隐藏后留下一个空档。
    static func headingMarkerRanges(in text: String, maxLevel: Int = maxHeadingLevel) -> [NSRange] {
        scan(text, maxLevel: maxLevel).headings
    }

    // MARK: - 语法标记可见性（光标行露源码）

    /// 全部语法标记 + 按光标段落分好组的可见性。
    ///
    /// `caretParagraph` 传光标所在段落的 `NSRange`（`NSString.paragraphRange(for:)`）。
    /// 传 `nil` 表示「没有光标」，全部隐藏。
    /// 一次线性扫描 + 一次 AST 解析，不额外遍历文本。
    static func syntaxMarkerRanges(
        in text: String,
        caretParagraph: NSRange?,
        spans: EditorSpans? = nil,
        links: [WikiLink]? = nil,
        scan: LineScan? = nil
    ) -> SyntaxMarkVisibility {
        split(
            syntaxMarkers(
                in: text,
                spans: spans ?? analyze(text),
                links: links,
                scan: scan ?? Self.scan(text)
            ),
            caretParagraph: caretParagraph
        )
    }

    /// 只按新的光标段落重新分桶，不重解析 Markdown。
    /// 光标移动走这条路径，避免每次方向键都重建属性表。
    static func split(_ markers: [NSRange], caretParagraph: NSRange?) -> SyntaxMarkVisibility {
        var out = SyntaxMarkVisibility(all: markers)
        guard let paragraph = caretParagraph, paragraph.length > 0 else {
            out.hide = markers
            return out
        }
        let paragraphEnd = paragraph.location + paragraph.length
        for marker in markers {
            let inside = marker.length > 0
                && marker.location >= paragraph.location
                && marker.location + marker.length <= paragraphEnd
            if inside { out.show.append(marker) } else { out.hide.append(marker) }
        }
        return out
    }

    /// 收集全部语法标记区间（与光标无关）。
    ///
    /// 覆盖：标题 `#`、待办 `- [ ] `、`[[` / `]]`、行内代码反引号、围栏行反引号、
    /// 强调 `**` / `*`。代码块与行内代码里的内容不算标记（S16 / S22 / S25）。
    static func syntaxMarkers(
        in text: String,
        spans: EditorSpans,
        links: [WikiLink]? = nil,
        scan: LineScan? = nil
    ) -> [NSRange] {
        guard !text.isEmpty else { return [] }
        let ns = text as NSString
        var out: [NSRange] = []

        for markers in (scan ?? Self.scan(text)).lines {
            if let heading = markers.heading { out.append(heading) }
            if let todo = markers.todo {
                out.append(todo)
            } else if let list = markers.list {
                // 待办标记整段包含项目符号，此时不再单独出一条（S34）。
                out.append(list.visibleRange)
            }
            if let quote = markers.quote { out.append(quote) }
            if let fence = markers.fence { out.append(fence) }
        }

        for span in spans.inlineCodes {
            out += delimiterRanges(in: ns, span: span, allowed: [backtick])
        }
        for span in spans.strongs {
            out += delimiterRanges(in: ns, span: span, allowed: [asterisk, underscore])
        }
        for span in spans.emphases {
            out += delimiterRanges(in: ns, span: span, allowed: [asterisk, underscore])
        }
        for link in links ?? WikiScanner.scan(text) {
            let range = link.nsRange(in: text)
            guard range.length >= 4 else { continue }
            out.append(NSRange(location: range.location, length: 2))
            out.append(NSRange(location: range.location + range.length - 2, length: 2))
        }

        return normalize(out, length: ns.length)
    }

    /// 行内标记：收集全部行内标记与它们的归属区间。
    ///
    /// 覆盖粗体 `**` / 斜体 `*` 的定界符、行内代码反引号、`[[ ]]`、链接的 `[` 与 `](url)`。
    /// 渲染层按 `splitInline` 分两桶：光标在段内就露出原宽，否则压到 ≈ 0 宽。
    static func inlineSyntaxMarks(
        in text: String,
        spans: EditorSpans,
        links: [WikiLink]? = nil
    ) -> [InlineSyntaxMark] {
        guard !text.isEmpty else { return [] }
        let ns = text as NSString
        var out: [InlineSyntaxMark] = []

        for span in spans.inlineCodes {
            out += delimiterRanges(in: ns, span: span, allowed: [backtick]).map {
                InlineSyntaxMark(range: $0, owner: span)
            }
        }
        for span in spans.strongs {
            out += delimiterRanges(in: ns, span: span, allowed: [asterisk, underscore]).map {
                InlineSyntaxMark(range: $0, owner: span)
            }
        }
        for span in spans.emphases {
            out += delimiterRanges(in: ns, span: span, allowed: [asterisk, underscore]).map {
                InlineSyntaxMark(range: $0, owner: span)
            }
        }
        for span in spans.markdownLinks {
            out += linkDelimiterRanges(in: ns, span: span).map {
                InlineSyntaxMark(range: $0, owner: span)
            }
        }
        // 图片：头是 `![`（两个字符）、尾是 `](url)`，压完只留 alt 文字。
        for span in spans.images {
            out += linkDelimiterRanges(in: ns, span: span, leadingLength: 2).map {
                InlineSyntaxMark(range: $0, owner: span)
            }
        }
        for link in links ?? WikiScanner.scan(text) {
            let range = link.nsRange(in: text)
            guard range.length >= 4, range.location + range.length <= ns.length else { continue }
            out.append(InlineSyntaxMark(
                range: NSRange(location: range.location, length: 2), owner: range
            ))
            out.append(InlineSyntaxMark(
                range: NSRange(location: range.location + range.length - 2, length: 2), owner: range
            ))
        }

        // 同一段可能被 strong / emph 同时命中（`***甲***`），按位置去重。
        var seen = Set<String>()
        var unique: [InlineSyntaxMark] = []
        for mark in out where mark.range.length > 0 {
            let key = "\(mark.range.location):\(mark.range.length)"
            guard seen.insert(key).inserted else { continue }
            unique.append(mark)
        }
        unique.sort { $0.range.location < $1.range.location }
        return unique
    }

    /// 按光标位置分行内标记：光标落在哪一段里，那一段的标记就露出。
    static func splitInline(
        _ marks: [InlineSyntaxMark],
        caret: NSRange?
    ) -> (show: [NSRange], hide: [NSRange]) {
        var show: [NSRange] = []
        var hide: [NSRange] = []
        let caretEnd = caret.map { $0.location + $0.length }
        for mark in marks {
            let ownerEnd = mark.owner.location + mark.owner.length
            let inside: Bool
            if let caret, let caretEnd {
                inside = caret.location >= mark.owner.location
                    && caret.location <= ownerEnd
                    && caretEnd >= mark.owner.location
            } else {
                inside = false
            }
            if inside { show.append(mark.range) } else { hide.append(mark.range) }
        }
        return (show, hide)
    }

    /// 链接 / 图片的定界符：头 `[`（图片是 `![`）、尾 `](url)`。
    ///
    /// 渲染态只留链接文字 / 图片说明（Typora 同），光标进这一段才把原文露出来。
    /// - Parameter leadingLength: 头部标记的长度：链接 1（`[`），图片 2（`![`）。
    static func linkDelimiterRanges(
        in ns: NSString,
        span: NSRange,
        leadingLength: Int = 1
    ) -> [NSRange] {
        guard leadingLength >= 1,
              span.length > leadingLength + 1, span.location >= 0,
              span.location + span.length <= ns.length else { return [] }
        let start = span.location
        let end = span.location + span.length
        var out: [NSRange] = []
        // 头部标记的最后一个字符必须是 `[`，否则这一条不是链接 / 图片。
        if ns.character(at: start + leadingLength - 1) == UInt16(UInt8(ascii: "[")) {
            out.append(NSRange(location: start, length: leadingLength))
        }
        // `](url)` 在段尾：从后往前找 `](`。
        var index = end - 1
        while index > start {
            if ns.character(at: index) == UInt16(UInt8(ascii: "(")),
               ns.character(at: index - 1) == UInt16(UInt8(ascii: "]")) {
                out.append(NSRange(location: index - 1, length: end - index + 1))
                break
            }
            index -= 1
        }
        return out
    }

    /// 待办标记：`- [ ] ` / `* [x] `，从缩进后的项目符号到 `]` 后的空格（S06–S10）。
    static func todoMarkerRanges(in text: String) -> [NSRange] {
        scan(text).todos
    }

    /// 全部列表行（无序 / 有序 / 待办），按位置升序（S28–S38）。
    ///
    /// 代码块内的 `- 甲` 不算列表（S33）：围栏状态在 `scanLineMarkers` 里维护。
    /// 待办优先于无序列表（S34）：`- [ ] 甲` 只产出 `.todo`，不产出 `.unordered`。
    static func listMarkers(in text: String) -> [ListMarker] {
        scan(text).listMarkers
    }

    /// 引用行前缀（`>` 加其后空格），S20 的渲染用。
    static func quoteMarkerRanges(in text: String) -> [NSRange] {
        scan(text).quotes.map(\.range)
    }

    /// 引用行前缀 + 层级。
    static func quoteMarks(in text: String) -> [QuoteMark] {
        scan(text).quotes
    }

    /// 全部「带块级标记的行」的行首缩进区间，按位置升序（issue #41）。
    ///
    /// 覆盖标题 / 三种列表 / 引用。这些缩进只影响 Markdown 的层级语义，
    /// 编辑器里没有任何排版价值：露出来只会让正文在进出编辑态时左右跳。
    /// 普通段落前面的空格不在内——那是正文的一部分。
    static func lineIndentRanges(in text: String) -> [NSRange] {
        guard !text.isEmpty else { return [] }
        return scan(text).indents
    }

    /// 某处所在行里 `[ ]` / `[x]` 中间那个字符的区间（勾选切换用，S39）。
    ///
    /// 只认行首待办：先找到该行，再用同一条 `todoRegex` 匹配。`]` 后无空格不算（S09）。
    static func todoCheckRange(in text: String, at location: Int) -> NSRange? {
        let ns = text as NSString
        guard ns.length > 0 else { return nil }
        let clamped = min(max(0, location), ns.length - 1)
        let paragraph = ns.paragraphRange(for: NSRange(location: clamped, length: 0))
        let line = ns.substring(with: paragraph)
        guard let match = todoRegex.firstMatch(
            in: line,
            range: NSRange(location: 0, length: (line as NSString).length)
        ) else { return nil }
        let box = match.range(at: 4)
        guard box.location != NSNotFound else { return nil }
        return NSRange(location: paragraph.location + box.location, length: 1)
    }

    /// 行首是列表标记的行不算代码块（issue #66）。
    ///
    /// `swift-markdown` 按 CommonMark 判：没有列表祖先、前导 ≥4 个空格、行首是 `- ` 的行是
    /// **缩进代码块**（实测 `## 甲\n\n    - 乙` → `codeBlocks = [{10, 3}]`）。
    /// 而编辑器的列表是另一个真相 —— 逐行扫描（`^([ \t]*)([-*+])([ \t]+)`）不看前导空格数，
    /// 同一行认成第 3 级列表。两边打架的结果是「列表符号照画、正文却是等宽字 + 灰底」，半个代码块。
    ///
    /// 这里让逐行扫描当唯一真相：把列表行从 `codeBlocks` 里挖掉。挖得很窄——
    /// 只挖行首确实带列表标记的那些行，同一个缩进块里的其余行仍是代码，
    /// 「段落 + 空行 + 4 个空格」这类真正的缩进代码块不受影响。
    static func excludingListLines(_ codeBlocks: [NSRange], in text: String) -> [NSRange] {
        guard !codeBlocks.isEmpty else { return [] }
        let ns = text as NSString
        // 只有「行首带缩进」的块才可能装着一个被误报的列表行（缩进代码块的区间从内容起，
        // 围栏块从反引号起）。没有这种块就不做逐行扫描：`analyze` 每次重排都要跑一遍。
        let mayHoldListLine = codeBlocks.contains { block in
            guard block.location >= 0, block.location < ns.length else { return false }
            let lineStart = ns.paragraphRange(for: NSRange(location: block.location, length: 0)).location
            return lineStart < block.location
        }
        guard mayHoldListLine else { return codeBlocks }

        let listLines = scan(text).lines.filter { $0.list != nil }.map(\.lineRange)
        guard !listLines.isEmpty else { return codeBlocks }
        return codeBlocks.flatMap { subtracting(listLines, from: $0) }
            // 挖剩的残片可能只剩换行 / 空格：cmark 的块区间会吃到块后的空行，
            // 挖掉列表行之后剩下的就是那个空行。它没有可上色的字符，
            // 留着只会按 `Theme.codeBackground` 画一条空灰条（issue #66 截图复核发现）。
            .filter { !ns.substring(with: $0).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// 从 `range` 里挖掉 `holes`，剩下的片段按位置升序（可能 0 段，也可能被挖成两段）。
    private static func subtracting(_ holes: [NSRange], from range: NSRange) -> [NSRange] {
        var pieces = [range]
        for hole in holes {
            var next: [NSRange] = []
            for piece in pieces {
                let hit = NSIntersectionRange(piece, hole)
                guard hit.length > 0 else {
                    next.append(piece)
                    continue
                }
                if hit.location > piece.location {
                    next.append(NSRange(location: piece.location, length: hit.location - piece.location))
                }
                let tail = NSMaxRange(hit)
                if tail < NSMaxRange(piece) {
                    next.append(NSRange(location: tail, length: NSMaxRange(piece) - tail))
                }
            }
            pieces = next
            if pieces.isEmpty { break }
        }
        return pieces
    }

    /// 围栏行的反引号（` ``` ` / ` ```swift ` / `~~~`），S17 / S23 / S24 / S26 / S27。
    ///
    /// 只标反引号本身，语言标记留着可见——它是判断块语言的唯一线索。
    static func codeFenceMarkerRanges(in text: String) -> [NSRange] {
        scan(text).fences
    }

    /// 每个代码块里「该上色」的内容行 + 语言标记。
    ///
    /// 区间来自 `swift-markdown` 的 `codeBlocks`（围栏块与缩进块都算），
    /// 再在块内自己找围栏行：围栏行本身不上色，只把中间的内容行交给 `CodeLexer`（H11）。
    static func codeBlockRegions(in text: String, spans: EditorSpans) -> [CodeBlockRegion] {
        guard !text.isEmpty, !spans.codeBlocks.isEmpty else { return [] }
        let ns = text as NSString
        var out: [CodeBlockRegion] = []
        for span in spans.codeBlocks {
            guard span.length > 0, span.location >= 0,
                  span.location + span.length <= ns.length else { continue }
            out += regions(in: ns, span: span)
        }
        return out
    }

    /// 围栏行整行区间（开围栏一行 + 闭围栏一行），末尾不含换行。
    ///
    /// 给渲染层「围栏行只淡化、不加色块」用（H11）。缩进代码块没有围栏，不产生区间。
    static func codeFenceLineRanges(in text: String, spans: EditorSpans) -> [NSRange] {
        codeFenceLines(in: text, spans: spans).map(\.range)
    }

    /// 围栏行 + 它在代码块里的位置（块首 / 块尾 / 空块）。
    ///
    /// 与 `codeFenceLineRanges` 同一份计算：渲染层要按位置决定这条围栏行还留多少段间距，
    /// 只拿区间就把「块首还是块尾」丢了，段前距 / 段后距无处可放。
    static func codeFenceLines(in text: String, spans: EditorSpans) -> [CodeFenceLine] {
        guard !text.isEmpty, !spans.codeBlocks.isEmpty else { return [] }
        let ns = text as NSString
        var out: [CodeFenceLine] = []
        for span in spans.codeBlocks {
            guard span.length > 0, span.location >= 0,
                  span.location + span.length <= ns.length else { continue }
            out += block(in: ns, span: span).fences
        }
        return out
    }

    /// 行首容器前缀（缩进、`> ` 引用、`- ` / `1. ` 列表标记）之后的位置。
    ///
    /// 围栏可以写在容器里（`> ```swift`、`- ```swift`、`  1. ```swift`）。围栏识别只看行首的话，
    /// `>` / `-` 就把围栏挡住了：整行原文外露、块语言丢失，H10 / H14 的高亮跟着全没（issue #60 R2）。
    /// 前缀只跳「容器」那一层：列表标记后面必须跟空白，`---` 与 `-甲` 不是列表。
    static func fenceContentStart(_ line: Substring) -> Substring.Index {
        func isSpace(_ ch: Character) -> Bool { ch == " " || ch == "\t" }
        func skipSpaces(_ index: Substring.Index) -> Substring.Index {
            var index = index
            while index < line.endIndex, isSpace(line[index]) { index = line.index(after: index) }
            return index
        }
        /// `-` / `*` / `+` 或 `1.` / `1)` 加至少一个空白；返回正文起点。
        func skipListMarker(_ index: Substring.Index) -> Substring.Index? {
            guard index < line.endIndex else { return nil }
            let rest = line[index...]
            var cursor = index
            if let first = rest.first, first == "-" || first == "*" || first == "+" {
                cursor = line.index(after: cursor)
            } else {
                let digits = rest.prefix(while: { $0.isASCII && $0.isNumber })
                guard !digits.isEmpty else { return nil }
                cursor = line.index(cursor, offsetBy: digits.count)
                guard cursor < line.endIndex, line[cursor] == "." || line[cursor] == ")" else { return nil }
                cursor = line.index(after: cursor)
            }
            guard cursor < line.endIndex, isSpace(line[cursor]) else { return nil }
            return skipSpaces(cursor)
        }

        var index = skipSpaces(line.startIndex)
        while index < line.endIndex {
            if line[index] == ">" {
                while index < line.endIndex, line[index] == ">" { index = line.index(after: index) }
                if index < line.endIndex, isSpace(line[index]) { index = line.index(after: index) }
                index = skipSpaces(index)
                continue
            }
            guard let next = skipListMarker(index) else { break }
            index = next
        }
        return index
    }

    /// 围栏行识别：容器前缀之后（允许缩进）连缀 ≥3 个反引号或波浪号。
    /// 返回围栏字符、长度、以及围栏后面的语言标记。
    private static func fenceLine(_ line: Substring) -> (character: Character, count: Int, language: String)? {
        let rest = line[fenceContentStart(line)...]
        guard let first = rest.first, first == "`" || first == "~" else { return nil }
        let count = rest.prefix(while: { $0 == first }).count
        guard count >= 3 else { return nil }
        let info = rest.dropFirst(count).drop(while: { $0 == " " || $0 == "\t" })
        let language = String(info.prefix(while: { $0 != " " && $0 != "\t" && $0 != "`" && $0 != "~" }))
        return (first, count, language)
    }

    /// 一个代码块：内容行区间 + 首尾围栏行（带块首 / 块尾 / 空块角色）。
    ///
    /// 首行用 `span.location` 而不是行首：`swift-markdown` 给容器里的代码块报的起点就在围栏字符上
    /// （`> ```swift` 的 span 从 ` ` 后算起），而后面几行带完整前缀。两种都得能认出围栏（issue #60 R2）。
    private static func block(
        in ns: NSString,
        span: NSRange
    ) -> (regions: [CodeBlockRegion], fences: [CodeFenceLine]) {
        let end = span.location + span.length
        var lines: [NSRange] = []
        var index = span.location
        while index < end {
            let lineRange = ns.lineRange(for: NSRange(location: index, length: 0))
            guard lineRange.length > 0 else { break }
            lines.append(lineRange)
            index = lineRange.location + lineRange.length
        }
        guard let first = lines.first else { return ([], []) }

        /// 行文本，去掉行尾换行（`\n` / `\r\n`）。
        func lineText(_ range: NSRange) -> String {
            var r = range
            while r.length > 0 {
                let last = ns.character(at: r.location + r.length - 1)
                if last == 0x0A || last == 0x0D { r.length -= 1 } else { break }
            }
            return ns.substring(with: r)
        }

        /// 围栏行的整行区间（不含行尾换行）。
        func trimmed(_ range: NSRange) -> NSRange {
            var r = range
            while r.length > 0 {
                let last = ns.character(at: r.location + r.length - 1)
                if last == 0x0A || last == 0x0D { r.length -= 1 } else { break }
            }
            return r
        }

        /// 从 `start` 到 `lines[to]` 末尾（去掉尾部换行）的区间。
        func contentRange(from start: Int, to lastLine: NSRange) -> NSRange? {
            let stop = trimmed(lastLine).location + trimmed(lastLine).length
            guard stop > start else { return nil }
            return NSRange(location: start, length: stop - start)
        }

        // 首行从 span 的起点算（可能在容器前缀之后），后面几行用整行。
        let firstStart = max(span.location, trimmed(first).location)
        guard let open = fenceLine(lineText(NSRange(
            location: firstStart, length: trimmed(first).location + trimmed(first).length - firstStart
        ))[...]) else {
            // 缩进代码块（四个空格）：没有围栏，整段按通用词法上色
            guard let range = contentRange(from: span.location, to: lines[lines.count - 1]) else {
                return ([], [])
            }
            return ([CodeBlockRegion(contentRange: range, language: "")], [])
        }

        var closeIndex: Int?
        for k in 1..<lines.count {
            guard let close = fenceLine(lineText(lines[k])[...]),
                  close.character == open.character, close.count >= open.count else { continue }
            closeIndex = k
            break
        }

        let openFence = trimmed(first)
        var regions: [CodeBlockRegion] = []
        if let closeIndex, closeIndex > 1,
           let range = contentRange(from: lines[1].location, to: lines[closeIndex - 1]) {
            regions = [CodeBlockRegion(contentRange: range, language: open.language)]
        } else if closeIndex == nil, lines.count > 1,
                  let range = contentRange(from: lines[1].location, to: lines[lines.count - 1]) {
            regions = [CodeBlockRegion(contentRange: range, language: open.language)]
        }

        let isEmptyBlock = regions.isEmpty
        var fences = [CodeFenceLine(range: openFence, startsBlock: true, emptyBlock: isEmptyBlock)]
        if let closeIndex {
            fences.append(CodeFenceLine(
                range: trimmed(lines[closeIndex]), endsBlock: true, emptyBlock: isEmptyBlock
            ))
        } else if isEmptyBlock {
            // 只有一条围栏行（文件在块里结束）：它既是块首也是块尾。
            fences[0].endsBlock = true
        }
        return (regions, fences)
    }

    /// 只取内容行区间。
    private static func regions(in ns: NSString, span: NSRange) -> [CodeBlockRegion] {
        block(in: ns, span: span).regions
    }

    /// 一行分隔符（thematic break）：`---` / `***` / `___`（issue #71）。
    ///
    /// 渲染态折殁成一条通栏细线，符号藏起来；光标进这一行才露原文。
    /// 识别在 `scanLineMarkers` 里做，规则比 CommonMark 窄，只认「不歧义」的那几种：
    /// 列表标记 / Setext 下划线的歧义全部排除，免得把用户正在写的正文改坏。
    struct ThematicBreak: Equatable {
        /// 整行区间（行首到行尾，不含换行）。
        var lineRange: NSRange
        /// 符号串本身（含中间的空格，不含行首缩进与行尾空白）。渲染态这一段设为透明。
        var symbolRange: NSRange
    }

    /// 一行上可能出现的行首标记。
    struct LineMarkers {
        /// 整行区间（行首到行尾，不含换行）。合并连续引用块时要用。
        var lineRange: NSRange = NSRange(location: 0, length: 0)
        var heading: NSRange?
        var todo: NSRange?
        var fence: NSRange?
        /// 分隔符行（issue #71）。命中时不再生成列表 / 待办 / 标题标记。
        var thematicBreak: ThematicBreak?
        var list: ListMarker?
        var quote: NSRange?
        /// 引用行的嵌套层级（issue #50）。不是引用行时无意义。
        var quoteLevel: Int = 1
        /// 行首缩进（只在这行确实带块级标记时才有）。编辑器里永远不占宽（issue #41）。
        var indent: NSRange?
    }

    /// 逐行一次扫描，同时维护围栏状态。
    ///
    /// 围栏状态的作用：块内的 `## x` 不变标题、`- [ ]` 不算待办（S17 / S24 / S25）。
    /// 围栏判定与 `WikiScanner` 一致：容器前缀（缩进 / `> ` / 列表标记）之后连续 ≥3 个反引号或波浪号，
    /// 关闭要求同字符且长度不小于开启（S27 的四个反引号因此按长度 4 处理，不嵌套）。
    /// 引用前缀在围栏判定之前算：块内每一行的 `> ` 仍要压宽、竖线仍要连起来（S64，issue #60 R2）。
    /// 一次逐行扫描，五个派生视图都从这一份结果里取（issue #50）。
    static func scan(_ text: String, maxLevel: Int = maxHeadingLevel) -> LineScan {
        let lines = scanLineMarkers(in: text, maxLevel: maxLevel)
        return LineScan(
            listMarkers: lines.compactMap(\.list),
            indents: lines.compactMap(\.indent).filter { $0.length > 0 },
            quotes: quoteMarks(from: lines),
            headings: lines.compactMap(\.heading),
            todos: lines.compactMap(\.todo),
            fences: lines.compactMap(\.fence),
            thematicBreaks: lines.compactMap(\.thematicBreak),
            lines: lines
        )
    }

    /// 把逐行的引用标记合并成块：连续、同层级、中间不隔空行的一组算一段。
    ///
    /// 竖线按整块画，长引用才不会在行与行之间断开；压宽仍按每行的前缀做。
    static func quoteMarks(from lines: [LineMarkers]) -> [QuoteMark] {
        var out: [QuoteMark] = []
        var index = 0
        while index < lines.count {
            guard let prefix = lines[index].quote else {
                index += 1
                continue
            }
            let level = lines[index].quoteLevel
            let firstLine = lines[index].lineRange
            var lastLine = firstLine
            var prefixes = [prefix]
            var next = index + 1
            while next < lines.count,
                  let candidate = lines[next].quote,
                  candidate.length > 0,
                  lines[next].quoteLevel == level,
                  lines[next].lineRange.location == lastLine.location + lastLine.length + 1 {
                prefixes.append(candidate)
                lastLine = lines[next].lineRange
                next += 1
            }
            let block = NSRange(
                location: firstLine.location,
                length: lastLine.location + lastLine.length - firstLine.location
            )
            out.append(QuoteMark(range: prefix, prefixes: prefixes, blockRange: block, level: level))
            index = next
        }
        return out
    }

    private static func scanLineMarkers(in text: String, maxLevel: Int = maxHeadingLevel) -> [LineMarkers] {
        var out: [LineMarkers] = []
        var fence: (ch: Character, count: Int)? = nil
        /// 上一行是不是空行（文档第一行按空行算）。`-` 型分隔线的额外条件（issue #71）。
        /// 必须在**任何** return 之前更新：围栏行、分隔线行都会提前返回。
        var previousLineBlank = true

        forEachLine(in: text) { line, offset in
            let startsAfterBlankLine = previousLineBlank
            previousLineBlank = line.allSatisfy { $0 == " " || $0 == "\t" }
            var markers = LineMarkers()
            markers.lineRange = NSRange(location: offset, length: line.utf16.count)

            // 1. 引用前缀：块内每一行的 `> ` 都要压宽（S64），竖线也要连起来；
            //    围栏写在引用里（`> ```swift`）时这些前缀照样存在，所以先算。
            let indentChars = line.prefix { $0 == " " || $0 == "\t" }
            let indentWidth = indentChars.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            let afterIndent = line.dropFirst(indentChars.count)
            if afterIndent.first == ">" {
                let quotes = afterIndent.prefix { $0 == ">" }.count
                var length = indentChars.count + quotes
                let rest = Array(afterIndent.dropFirst(quotes))
                if rest.first == " " { length += 1 }
                markers.quote = NSRange(location: offset, length: length)
                markers.quoteLevel = ListLayout.level(forIndent: indentChars)
                if !indentChars.isEmpty {
                    markers.indent = NSRange(location: offset, length: indentChars.count)
                }
            }

            // 2. 围栏行（允许容器前缀：`> ```swift`、`- ```swift`、`  1. ```` ``` ````）
            let contentStart = fenceContentStart(line)
            let content = line[contentStart...]
            var fenceLine = false
            if let first = content.first, first == "`" || first == "~" {
                let run = content.prefix(while: { $0 == first }).count
                if run >= 3 {
                    if let open = fence {
                        if first == open.ch, run >= open.count {
                            fence = nil
                            fenceLine = true
                        }
                    } else {
                        fence = (first, run)
                        fenceLine = true
                    }
                    if fenceLine {
                        let prefixLength = line[line.startIndex..<contentStart].utf16.count
                        markers.fence = NSRange(location: offset + prefixLength, length: run)
                    }
                }
            }

            // 块内（含围栏行本身）：标题、列表、待办都不成立（S17 / S24 / S25 / S33）。
            // 围栏行本身不画项目符号，也不参与前缀吸附：它整行折殁，插入点照常能落进来（S77）。
            if fenceLine || fence != nil {
                out.append(markers)
                return
            }

            // 3. 分隔符（issue #71）：`---` / `***` / `___`。
            //    排在列表标记之前：`- - -` 命中后不能再生成一个列表标记与项目符号。
            if let hit = thematicBreak(in: line, offset: offset, startsAfterBlankLine: startsAfterBlankLine) {
                markers.thematicBreak = hit.break
                if hit.indentCount > 0 {
                    markers.indent = NSRange(location: offset, length: hit.indentCount)
                }
                out.append(markers)
                return
            }

            // 4. 标题前缀：≤3 个前导空格 + 1–maxLevel 个 `#` + 空格（S02 / S03 / S21 / S53）
            //
            // 前导空格按 CommonMark 最多 3 个：4 个空格是缩进代码块，`    ## 甲` 仍是原文。
            // 前缀区间从 `#` 起算，缩进单独记在 `markers.indent`，交给「永不占宽」那一组。
            let leadingSpaces = line.prefix { $0 == " " }.count
            let afterSpaces = line.dropFirst(leadingSpaces)
            var hashes = 0
            for ch in afterSpaces {
                if ch == "#" { hashes += 1 } else { break }
            }
            if leadingSpaces <= 3, hashes >= 1, hashes <= maxLevel {
                var spaces = 0
                for ch in afterSpaces.dropFirst(hashes) {
                    if ch == " " { spaces += 1 } else { break }
                }
                if spaces >= 1 {
                    markers.heading = NSRange(location: offset + leadingSpaces, length: hashes + spaces)
                    if leadingSpaces > 0 {
                        markers.indent = NSRange(location: offset, length: leadingSpaces)
                    }
                }
            }

            // 5. 行首前缀：待办 > 无序列表 > 有序列表（引用已在第 1 步算过）
            let raw = String(line)
            let ns = raw as NSString
            let whole = NSRange(location: 0, length: ns.length)

            if let match = todoRegex.firstMatch(in: raw, range: whole) {
                let bullet = match.range(at: 2)
                let end = match.range.location + match.range.length
                if bullet.location != NSNotFound, end > bullet.location {
                    markers.todo = NSRange(location: offset + bullet.location, length: end - bullet.location)
                    let box = match.range(at: 4)
                    let mark = box.location == NSNotFound ? " " : ns.substring(with: box)
                    markers.list = ListMarker(
                        kind: .todo(checked: mark == "x" || mark == "X"),
                        indent: indentWidth,
                        indentChars: indentChars.count,
                        markerRange: NSRange(location: offset, length: end),
                        level: ListLayout.level(forIndent: indentChars)
                    )
                }
            } else if let match = unorderedListRegex.firstMatch(in: raw, range: whole),
                      !startsWithBrokenTodo(raw, from: match.range.location + match.range.length) {
                let end = match.range.location + match.range.length
                markers.list = ListMarker(
                    kind: .unordered,
                    indent: indentWidth,
                    indentChars: indentChars.count,
                    markerRange: NSRange(location: offset, length: end),
                    level: ListLayout.level(forIndent: indentChars)
                )
            } else if let match = orderedListRegex.firstMatch(in: raw, range: whole),
                      !startsWithBrokenTodo(raw, from: match.range.location + match.range.length) {
                let end = match.range.location + match.range.length
                let digits = match.range(at: 2)
                let number = digits.location == NSNotFound
                    ? 1
                    : (Int(ns.substring(with: digits)) ?? 1)
                markers.list = ListMarker(
                    kind: .ordered(number),
                    indent: indentWidth,
                    indentChars: indentChars.count,
                    markerRange: NSRange(location: offset, length: end),
                    level: ListLayout.level(forIndent: indentChars)
                )
            }

            // 列表行：行首缩进单独记一条，交给「永不占宽」那一组（issue #41）。
            if markers.list != nil, !indentChars.isEmpty {
                markers.indent = NSRange(location: offset, length: indentChars.count)
            }

            out.append(markers)
        }
        return out
    }

    /// 分隔符行识别（issue #71）：容器前缀之后整行只剩同一种 `-` / `*` / `_`，
    /// 同类字符之间允许空格，个数 ≥ 3，行尾允许空白。
    ///
    /// 刻意窄于 CommonMark 的三条：
    /// - **缩进最多 3 个**：4 个空格是缩进代码块，`    ---` 仍是原文；
    /// - **围栏内与围栏行不算**（调用方在围栏状态之后才调用这里）；
    /// - **只有 `-` 型要求上一行是空行（或文档第一行）**：否则那一行更可能是 Setext 下划线
    ///   （`甲\n---` 是二级标题）或缩进后的空列表项（`- 乙\n  - `），交给 `analyze` 与列表扫描处理。
    ///   `*` / `_` 型在 CommonMark 里永远不是 Setext 下划线，不受这条限制。
    ///
    /// 列表标记不跳到后面去：`- - -` 在 CommonMark 里是分隔线而不是列表项。
    private static func thematicBreak(
        in line: Substring,
        offset: Int,
        startsAfterBlankLine: Bool
    ) -> (break: ThematicBreak, indentCount: Int)? {
        // 行首缩进：只有 ≤3 列才算（tab 按 4 列）。
        var index = line.startIndex
        var indentWidth = 0
        while index < line.endIndex {
            let ch = line[index]
            if ch == " " {
                indentWidth += 1
            } else if ch == "\t" {
                indentWidth += 4
            } else {
                break
            }
            index = line.index(after: index)
        }
        let indentCount = line[line.startIndex..<index].utf16.count
        guard indentWidth <= 3 else { return nil }

        // 引用前缀（`> `）：引用里的分隔线照样是分隔线。
        while index < line.endIndex, line[index] == ">" {
            index = line.index(after: index)
            if index < line.endIndex, line[index] == " " || line[index] == "\t" { index = line.index(after: index) }
            while index < line.endIndex, line[index] == " " || line[index] == "\t" {
                index = line.index(after: index)
            }
        }

        let contentStart = index
        guard contentStart < line.endIndex else { return nil }
        let symbol = line[contentStart]
        guard symbol == "-" || symbol == "*" || symbol == "_" else { return nil }

        var count = 0
        var lastSymbol = contentStart
        var cursor = contentStart
        while cursor < line.endIndex {
            let ch = line[cursor]
            if ch == symbol {
                count += 1
                lastSymbol = cursor
            } else if ch != " " && ch != "\t" {
                return nil
            }
            cursor = line.index(after: cursor)
        }
        guard count >= 3 else { return nil }
        if symbol == "-", !startsAfterBlankLine { return nil }

        let symbolStart = offset + line[line.startIndex..<contentStart].utf16.count
        let symbolEnd = offset + line[line.startIndex..<lastSymbol].utf16.count + 1
        return (
            ThematicBreak(
                lineRange: NSRange(location: offset, length: line.utf16.count),
                symbolRange: NSRange(location: symbolStart, length: symbolEnd - symbolStart)
            ),
            indentCount
        )
    }

    // MARK: - 标记的小工具

    private static let backtick = UInt16(UInt8(ascii: "`"))
    private static let asterisk = UInt16(UInt8(ascii: "*"))
    private static let underscore = UInt16(UInt8(ascii: "_"))

    /// 待办：`^\s*[-*+]\s+\[[ xX]\](\s+|$)`。`]` 后必须跟空格或行尾（S09）。
    private static let todoRegex = try! NSRegularExpression(
        pattern: "^([ \\t]*)([-*+])([ \\t]+)\\[([ xX])\\]([ \\t]+|$)"
    )

    /// 无序列表：`-` / `*` / `+` 后必须有空格（S28 / S29）。
    private static let unorderedListRegex = try! NSRegularExpression(
        pattern: "^([ \\t]*)([-*+])([ \\t]+)"
    )

    /// 有序列表：任意位数数字 + `.` 或 `)` + 空格（S30 / S31 / S32）。
    private static let orderedListRegex = try! NSRegularExpression(
        pattern: "^([ \\t]*)([0-9]{1,9})([.)])([ \\t]+)"
    )

    /// 无序 / 有序列表后面紧跟一个写坏的勾选框（`- [ ]a`、`- []`）时，不降级成列表。
    ///
    /// 理由：S09 规定 `]` 后无空格不算待办。若此时还按列表渲染，
    /// 用户会看到一个项目符号加上一串原文 `[ ]a`，比直接露原文更难读。
    private static func startsWithBrokenTodo(_ line: String, from index: Int) -> Bool {
        guard index < line.count else { return false }
        let rest = String(line.dropFirst(index))
        guard rest.hasPrefix("[") else { return false }
        let ns = rest as NSString
        return brokenTodoRegex.firstMatch(
            in: rest,
            range: NSRange(location: 0, length: ns.length)
        ) != nil
    }

    /// `[` + 可选空白或 x/X + `]`：写坏的勾选框形状。
    private static let brokenTodoRegex = try! NSRegularExpression(pattern: "^\\[[ xX]?\\]")

    /// 区间首尾的定界符串（`**`、`` ` ``、`*`）。
    private static func delimiterRanges(
        in ns: NSString,
        span: NSRange,
        allowed: [UInt16]
    ) -> [NSRange] {
        guard span.length > 0, span.location >= 0, span.location + span.length <= ns.length else { return [] }
        let start = span.location
        let end = span.location + span.length
        func isDelimiter(_ i: Int) -> Bool {
            i >= 0 && i < ns.length && allowed.contains(ns.character(at: i))
        }
        var out: [NSRange] = []
        if isDelimiter(start) {
            var i = start
            while i < end, isDelimiter(i) { i += 1 }
            out.append(NSRange(location: start, length: i - start))
        }
        if isDelimiter(end - 1) {
            var i = end - 1
            while i >= start, isDelimiter(i) { i -= 1 }
            out.append(NSRange(location: i + 1, length: end - 1 - i))
        }
        return out
    }

    /// 裁到文本范围内、排序、去掉重叠与空区间。
    private static func normalize(_ ranges: [NSRange], length: Int) -> [NSRange] {
        var cleaned: [NSRange] = []
        for range in ranges where range.length > 0 {
            guard range.location >= 0, range.location < length else { continue }
            let clamped = min(range.length, length - range.location)
            guard clamped > 0 else { continue }
            cleaned.append(NSRange(location: range.location, length: clamped))
        }
        cleaned.sort { $0.location != $1.location ? $0.location < $1.location : $0.length < $1.length }
        var out: [NSRange] = []
        var cursor = 0
        for range in cleaned where range.location >= cursor {
            out.append(range)
            cursor = range.location + range.length
        }
        return out
    }

    /// 逐行回调：`line` 不含换行符，`offset` 是该行首的 UTF-16 偏移。
    private static func forEachLine(in text: String, _ body: (Substring, Int) -> Void) {
        var offset = 0
        for line in WikiScanner.lineRanges(of: text) {
            body(text[line], offset)
            offset += text[line].utf16.count + 1
        }
    }

    // MARK: - 收集器

    private struct Collector: MarkupWalker {
        var headings: [Heading] = []
        var strongs: [SourceRange?] = []
        var emphases: [SourceRange?] = []
        var inlineCodes: [SourceRange?] = []
        var codeBlocks: [SourceRange?] = []
        var blockQuotes: [SourceRange?] = []
        var listItems: [SourceRange?] = []
        var links: [Link] = []
        var images: [SourceRange?] = []

        mutating func visitHeading(_ heading: Heading) {
            headings.append(heading)
            descendInto(heading)
        }
        mutating func visitStrong(_ strong: Strong) {
            strongs.append(strong.range)
            descendInto(strong)
        }
        mutating func visitEmphasis(_ emphasis: Emphasis) {
            emphases.append(emphasis.range)
            descendInto(emphasis)
        }
        mutating func visitInlineCode(_ inlineCode: InlineCode) {
            inlineCodes.append(inlineCode.range)
        }
        mutating func visitCodeBlock(_ codeBlock: CodeBlock) {
            codeBlocks.append(codeBlock.range)
        }
        mutating func visitBlockQuote(_ blockQuote: BlockQuote) {
            blockQuotes.append(blockQuote.range)
            descendInto(blockQuote)
        }
        mutating func visitListItem(_ listItem: ListItem) {
            listItems.append(listItem.range)
            descendInto(listItem)
        }
        mutating func visitLink(_ link: Link) {
            links.append(link)
            descendInto(link)
        }
        /// 图片也得收：不收的话 `![alt](路径)` 的 `![` 与 `](路径)` 不在 spans 里，
        /// 渲染态压不掉，整段原始 Markdown 就显在屏幕上。
        mutating func visitImage(_ image: Image) {
            images.append(image.range)
        }
    }
}
