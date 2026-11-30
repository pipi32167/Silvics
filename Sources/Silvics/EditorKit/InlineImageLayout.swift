import Foundation

/// 正文里「独占一段的本地图片」。
///
/// **不用 `NSTextAttachment`**：附件会改写正文（实测 197 → 177 字），而「正文是唯一真相」是硬约束。
/// 这里只算几何，正文一个字符都不动：
/// - 段落样式按 `reservedLineHeight` 预留行高（`minimumLineHeight`）；
/// - `![`、`](路径)` 与 alt 一起压到 ≈ 0 宽（`Theme.zeroWidthAttributes`）；
/// - 图片由 `EditorTextView.drawBackground(in:)` 画进 `imageRect(in:displaySize:)` 算出来的矩形。
///
/// 三项几何（预留行高、绘制矩形、点击命中矩形）都出自本文件的同一组函数，不各写一套。
struct InlineImageParagraph: Equatable {
    /// 整段区间（含行尾换行，与 `NSString.paragraphRange(for:)` 一致）。
    var paragraphRange: NSRange
    /// 段内 `![alt](路径)` 的区间。
    var imageRange: NSRange
    /// 解析后的本地文件（一定在 vault 目录内）。
    var fileURL: URL
    /// 图片文件的原始尺寸（点）。
    var naturalSize: NSSize
    /// 等比缩放后的显示尺寸：宽不超列宽、高不超 `maxHeight`、小图不放大。
    var displaySize: NSSize
    /// 要预留的行高：显示高 + 上下内缩，至少一行正文高。
    var reservedLineHeight: CGFloat
}

/// 独占一段的本地图片的识别与几何。
enum InlineImageLayout {

    /// 单张图的高度上限。正文里不该出现一整屏的图。
    static let maxHeight: CGFloat = 480

    /// 图片左右各缩进的量（列宽上限与绘制矩形都按它扣）。
    static let contentInset: CGFloat = 8

    /// 图片上下各留的呼吸（进预留行高）。
    static let verticalPadding: CGFloat = 8

    /// 圆角半径。
    static let cornerRadius: CGFloat = 6

    /// 不解码的大图上限。超过就维持 alt 文字：正文里放一张 20 MB 的原图会把滚动卡住。
    static let maxFileBytes = 8 * 1024 * 1024

    /// 认得的图片扩展名。列表之外一律当「不是图片」，维持 alt 文字。
    static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "tiff", "tif", "bmp",
    ]

    // MARK: - 识别

    /// 找出「独占一段、能解析到 vault 内本地文件」的图片段落。
    ///
    /// 判定「独占一段」：图片 span 的区间正好等于该段去掉两侧空白与行尾换行后的内容。
    /// 一行里还夹着别的文字（`文字 ![图](路径) 文字`）时两者不相等，因此**本批不渲染**，
    /// 仍显示 alt 文字 —— 那种情况要按行内对象排版，是另一件事。
    ///
    /// - Parameters:
    ///   - text: 当前正文。
    ///   - imageSpans: `MarkdownStyler` 收集的 `![alt](路径)` 区间（与压宽共用同一份解析）。
    ///   - vaultRoot: 相对路径的基准目录，也是「只认目录内文件」的边界。nil 表示不渲染图片。
    ///   - maxWidth: 图片可用宽度（列宽扣掉两侧 `contentInset`）。
    ///   - naturalSize: 取图片原始尺寸。解不出来（损坏、不是图片）返回 nil，该段落维持 alt。
    static func paragraphs(
        in text: String,
        imageSpans: [NSRange],
        vaultRoot: URL?,
        maxWidth: CGFloat,
        naturalSize: (URL) -> NSSize?
    ) -> [InlineImageParagraph] {
        guard vaultRoot != nil, !text.isEmpty, !imageSpans.isEmpty, maxWidth > 1 else { return [] }
        let ns = text as NSString
        var out: [InlineImageParagraph] = []
        for span in imageSpans {
            guard span.location >= 0, span.length > 0, span.location + span.length <= ns.length else { continue }
            let paragraph = ns.paragraphRange(for: NSRange(location: span.location, length: 0))
            guard let content = trimmedContent(ns, paragraph: paragraph),
                  content.location == span.location, content.length == span.length else { continue }
            guard let destination = destination(in: ns.substring(with: span)),
                  let fileURL = localFileURL(for: destination, vaultRoot: vaultRoot),
                  let natural = naturalSize(fileURL),
                  natural.width > 0, natural.height > 0 else { continue }
            let display = fittedSize(naturalSize: natural, maxWidth: maxWidth)
            out.append(InlineImageParagraph(
                paragraphRange: paragraph,
                imageRange: span,
                fileURL: fileURL,
                naturalSize: natural,
                displaySize: display,
                reservedLineHeight: reservedLineHeight(displayHeight: display.height)
            ))
        }
        return out
    }

    /// 段落里真正是「内容」的区间：去掉行尾换行与两侧的空格 / 制表符。
    ///
    /// 两个循环的不变量：第一个每轮 `end -= 1`（`end > start` 才继续），
    /// 第二个每轮 `start += 1`（`start < end` 才继续），两边都在缩短区间，必然终止。
    static func trimmedContent(_ ns: NSString, paragraph: NSRange) -> NSRange? {
        var start = paragraph.location
        var end = paragraph.location + paragraph.length
        guard start >= 0, end <= ns.length else { return nil }
        while end > start {
            let ch = ns.character(at: end - 1)
            guard ch == 0x0A || ch == 0x0D || ch == 0x20 || ch == 0x09 else { break }
            end -= 1
        }
        while start < end {
            let ch = ns.character(at: start)
            guard ch == 0x20 || ch == 0x09 else { break }
            start += 1
        }
        guard end > start else { return nil }
        return NSRange(location: start, length: end - start)
    }

    /// 从 `![alt](路径 "标题")` 原文里取路径。
    ///
    /// 认三种写法：裸路径、`<带 空格.png>`、带 `"标题"` 后缀。
    static func destination(in image: String) -> String? {
        guard image.hasPrefix("!["), image.hasSuffix(")"),
              let delimiter = image.range(of: "](", options: .backwards) else { return nil }
        var inner = Substring(image[delimiter.upperBound...])
        inner = inner.dropLast()
        var text = inner.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("<") {
            guard let close = text.firstIndex(of: ">") else { return nil }
            text = String(text[text.index(after: text.startIndex)..<close])
        } else if let quote = text.firstIndex(of: "\"") {
            text = String(text[..<quote]).trimmingCharacters(in: .whitespaces)
        }
        guard !text.isEmpty else { return nil }
        return text.removingPercentEncoding ?? text
    }

    /// 把图片地址解析成 vault 内的本地文件。任一条件不满足都返回 nil（维持 alt 文字、不联网、不报错）：
    /// 不是本地路径、在 vault 目录外、文件不存在、不是图片扩展名、超过 `maxFileBytes`。
    ///
    /// 先归一化再判前缀：绝对路径与 `file://` 只做标准化的 symlink 还原，**不**再拼一次 vault 根；
    /// 只有相对路径才拼 vault 根。这个分支是唯一的分叉，两条路都会终止（没有循环）。
    static func localFileURL(for destination: String, vaultRoot: URL?) -> URL? {
        guard let vaultRoot else { return nil }
        let text = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let lower = text.lowercased()
        // 远程地址与内联 data: 一律不碰：本批不联网。
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("data:") {
            return nil
        }

        // 1. 已是绝对地址（`/…` 或 `file://…`）：只归一化，不再拼根。
        // 2. 相对地址：才拼到 vault 根上。
        let candidate: URL
        if lower.hasPrefix("file://") {
            guard let url = URL(string: text), url.isFileURL else { return nil }
            candidate = url
        } else if text.hasPrefix("/") {
            candidate = URL(fileURLWithPath: text)
        } else {
            candidate = vaultRoot.appendingPathComponent(text)
        }
        guard imageExtensions.contains(candidate.pathExtension.lowercased()) else { return nil }

        let resolved = candidate.standardizedFileURL.resolvingSymlinksInPath()
        let root = vaultRoot.standardizedFileURL.resolvingSymlinksInPath()
        // 只在 vault 目录内认：`../` 与绝对路径都可能指到库外，一律不画。
        guard resolved.path == root.path || resolved.path.hasPrefix(root.path + "/") else { return nil }
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: resolved.path),
              let type = attributes[.type] as? FileAttributeType, type == .typeRegular,
              let bytes = attributes[.size] as? Int,
              bytes > 0, bytes <= maxFileBytes else { return nil }
        return resolved
    }

    // MARK: - 几何

    /// 图片可用宽度：一列文字能排字的宽度，两侧各留 `contentInset`。
    static func maxImageWidth(columnWidth: CGFloat) -> CGFloat {
        max(40, columnWidth - contentInset * 2)
    }

    /// 等比缩放到可用宽度里：宽不超列宽、高不超 `maxHeight`、**小图不放大**。
    static func fittedSize(naturalSize: NSSize, maxWidth: CGFloat) -> NSSize {
        guard naturalSize.width > 0, naturalSize.height > 0, maxWidth > 0 else { return .zero }
        var scale = maxWidth / naturalSize.width
        scale = min(scale, maxHeight / naturalSize.height)
        scale = min(scale, 1)
        return NSSize(width: naturalSize.width * scale, height: naturalSize.height * scale)
    }

    /// 正文一行的高度。预留行高的下限，也是光标落进图片段落时回到的高度。
    static var bodyLineHeight: CGFloat {
        let font = Theme.bodyFont
        return max(1, font.ascender - font.descender + font.leading)
    }

    /// 图片段落要预留的行高。
    static func reservedLineHeight(displayHeight: CGFloat) -> CGFloat {
        max(bodyLineHeight, displayHeight + verticalPadding * 2)
    }

    /// 图片的绘制矩形（视图坐标）。传进来的是该段第一视觉行的 frame。
    ///
    /// 纵向居中：预留行高 = 显示高 + 上下各一份 `verticalPadding`。
    static func imageRect(in lineFrame: NSRect, displaySize: NSSize) -> NSRect {
        NSRect(
            x: lineFrame.minX + contentInset,
            y: lineFrame.minY + (lineFrame.height - displaySize.height) / 2,
            width: displaySize.width,
            height: displaySize.height
        )
    }

    /// 列宽变了以后重算显示尺寸与预留行高（原始尺寸与文件地址不变）。
    static func refit(_ paragraphs: [InlineImageParagraph], maxWidth: CGFloat) -> [InlineImageParagraph] {
        paragraphs.map { paragraph in
            var next = paragraph
            next.displaySize = fittedSize(naturalSize: paragraph.naturalSize, maxWidth: maxWidth)
            next.reservedLineHeight = reservedLineHeight(displayHeight: next.displaySize.height)
            return next
        }
    }

    /// 光标是否落在这一段里。落在里面时这一段露源码：不预留行高、不压 alt（与标题、列表标记一致）。
    static func caretIsInside(_ caretParagraph: NSRange?, _ paragraph: NSRange) -> Bool {
        guard let caret = caretParagraph, caret.length > 0, paragraph.length > 0 else { return false }
        return caret.location < paragraph.location + paragraph.length
            && paragraph.location < caret.location + caret.length
    }

    /// `![alt](路径)` 里 alt 的区间。渲染态这一整行只剩自绘的图片，alt 也要压掉。
    static func altRange(in ns: NSString, imageRange: NSRange) -> NSRange? {
        guard imageRange.length > 4, imageRange.location >= 0,
              imageRange.location + imageRange.length <= ns.length else { return nil }
        let whole = ns.substring(with: imageRange) as NSString
        let delimiter = whole.range(of: "](", options: .backwards)
        guard delimiter.location != NSNotFound, delimiter.location > 2 else { return nil }
        return NSRange(location: imageRange.location + 2, length: delimiter.location - 2)
    }
}
