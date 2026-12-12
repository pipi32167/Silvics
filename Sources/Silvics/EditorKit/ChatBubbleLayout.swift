import CoreGraphics

/// AI 会话气泡的排版（issue #60）。
///
/// 气泡复用编辑器的只读渲染，但**字号取面板字号**（`panelSize`）而不是正文字号：
/// 右栏只有 200 px 上下，正文 16.5 pt 在这里一行放不下几个字。
/// 行距与段距按同一比例缩，段距再按「段与段之间空不到一行」定 ——
/// 正文那套（段距 9 + 行距 7）是给 16.5 pt 正文用的，直接搬进气泡，
/// 模型输出里随便一个空行就空出将近一整行。
enum ChatBubbleLayout {

    /// 气泡内边距。四边同值：上下比左右窄时，气泡看起来像被压扁的横条。
    static let padding: CGFloat = 12

    /// 长回答折叠预览最多露几行（issue #102 第 4 条）。
    ///
    /// 用户定的默认值是 8 行。这里只有「几行」，高度不按字号算：真实高度由
    /// `NoteEditorView` 排完正文后按第 8 个行片段量出来（`EditorContentMeasurement`），
    /// 这样标题、段距、代码块与长段落的折行都算在同一个「可见行」里。
    static let previewLineLimit = 8

    /// 完整正文是否真的高出预览。
    ///
    /// 按量出来的高度比，不按字符数：同一段 200 字在宽栏里 6 行、窄栏里 12 行。
    /// 留 0.5 pt 余量吸收抗锯齿与取整误差；正好 8 行不算溢出，也就不出「展开」。
    static func exceedsPreview(fullHeight: CGFloat, previewHeight: CGFloat) -> Bool {
        fullHeight > previewHeight + 0.5
    }

    /// 气泡里真正交给渲染器的正文：去掉首尾的空行。
    ///
    /// 模型输出常在开头、结尾多留空行，在只读气泡里这些空行只换来上下各一段空白。
    /// **只动渲染用的副本**：`AIMessage.content` 与会话文件一个字不改（`applyExternalText` 那种
    /// 「整体替换正文」不适用于这里）。段中间的空行原样留着 —— 那是模型的分段意图，
    /// 高度由 `Coordinator.applyCompactBlankLines` 压到 1 pt。
    static func displayText(_ text: String) -> String {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        while let first = lines.first, first.allSatisfy({ $0.isWhitespace }) { lines.removeFirst() }
        while let last = lines.last, last.allSatisfy({ $0.isWhitespace }) { lines.removeLast() }
        return lines.joined(separator: "\n")
    }

    /// 气泡派生出的外观。只改字号与竖向间距，字体族与配色跟随正文设置。
    ///
    /// 返回值**不夹进正文外观的区间**（`clamped`）：面板字号 11 pt 低于正文字号下限 13，
    /// 夹一次气泡就按 13 pt 排了。字号在这里是面板自己的量。
    static func appearance(from settings: AppearanceSettings) -> AppearanceSettings {
        var copy = settings
        let scale = settings.panelSize / settings.bodySize
        copy.bodySize = settings.panelSize
        copy.codeSize = max(settings.codeSize * scale, 9)
        copy.lineSpacing = max(settings.lineSpacing * scale, 1)
        // 段落之间看起来的空隙 = 上一段的段后距 + 下一段首行上方的行距（正文也是这样算的）。
        // 以正文的段后距为上限：气泡只会比正文紧，不会更松。
        copy.paragraphSpacing = max(settings.paragraphSpacing - copy.lineSpacing, 0)
        return copy
    }
}
