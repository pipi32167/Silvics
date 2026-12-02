import Foundation

/// 选中即引用：选区停下来之后该报什么（issue #58 R4 / #66）。
///
/// 纯判定，不碰 AppKit。编辑器只管按 `debounce` 排一次定时器，报什么由这里答。
enum QuoteSelection {

    /// 防抖窗口。
    ///
    /// 拖选时选区每一帧都在变，不等这一下就是每帧刷一次 AI 面板：
    /// 引用卡片会闪，`@Published` 也会把整个右栏重画几十次。
    static let debounce: TimeInterval = 0.15

    /// 防抖窗口过去后，这一拍要报什么。
    enum Change: Equatable {
        /// 选区停在一段可引用的文字上。
        case quote(String)
        /// 选区没了：点别处、方向键让选区塌陷、拖选归零。
        ///
        /// 自动引用跟着清掉（issue #66）；显式引用不动，见 `AIQuote.Source`。
        case cleared
        /// 这一拍什么都不报。
        case ignore
    }

    /// 判定这一拍该报什么。
    ///
    /// - 组字期间不报：配合词每敲一个字母都在动选区，报了等于疯狂刷新；
    /// - 空选区报 `.cleared`：issue #66 之前这里直接不报，于是「取消选中」之后
    ///   引用卡片还留在右栏。用户要的是取消选中就取消引用；
    /// - 纯空白选区不报：选中一段空格既不是要引用，也谈不上「取消选中」；
    /// - 区间越界不报：正文刚被整体换掉的那一拍，选区还指着旧位置。
    static func change(selection: NSRange, text: String, composing: Bool) -> Change {
        guard !composing, selection.location >= 0, selection.length >= 0 else { return .ignore }
        let ns = text as NSString
        guard selection.location + selection.length <= ns.length else { return .ignore }
        guard selection.length > 0 else { return .cleared }
        let picked = ns.substring(with: selection)
        guard !picked.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .ignore }
        return .quote(picked)
    }
}
