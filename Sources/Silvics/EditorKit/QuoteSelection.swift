import Foundation

/// 选中即引用：什么时候把选区报出去（issue #58 R4）。
///
/// 纯判定，不碰 AppKit。编辑器只管按 `debounce` 排一次定时器，判不判由这里答。
enum QuoteSelection {

    /// 防抖窗口。
    ///
    /// 拖选时选区每一帧都在变，不等这一下就是每帧刷一次 AI 面板：
    /// 引用卡片会闪，`@Published` 也会把整个右栏重画几十次。
    static let debounce: TimeInterval = 0.15

    /// 这次选区该不该报出去。
    ///
    /// 三条规则：
    /// - 空选区不报：点一下取消选择不是「要引用新的一段」，报了就会把已有的引用清掉；
    /// - trim 后为空不报：选中纯空白没有可引用的内容；
    /// - 输入法组字期间不报：配合词每敲一个字母都会动选区，报出去等于疯狂刷新。
    static func shouldReport(selection: NSRange, text: String, composing: Bool) -> Bool {
        guard !composing, selection.length > 0, selection.location >= 0 else { return false }
        let ns = text as NSString
        guard selection.location + selection.length <= ns.length else { return false }
        return !ns.substring(with: selection)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty
    }
}
