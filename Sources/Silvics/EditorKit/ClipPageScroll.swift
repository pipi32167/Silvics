import Foundation

/// 剪藏只读翻页的纯算术（issue #115）。
///
/// 三档只读（阅读版 / 原版 / Markdown）都按同一份规则翻页：
/// - Space 向下、Shift+Space 向上；
/// - 每次移动可见视口的 85%，保留上一页尾部约 15%，不整页翻；
/// - 夹在 `[0, contentHeight - viewport]`，到顶 / 到底停住。
///
/// 只做算术，不碰 `NSScrollView` / `WKWebView`：界面层拿它算目标偏移，测试直接验数。
enum ClipPageScroll {

    /// 一次翻页占可见视口的比例。留 15% 尾部，读长文不丢上一页最后几行。
    static let fraction: CGFloat = 0.85

    enum Direction: Equatable {
        case down
        case up
    }

    /// 当前滚动偏移 `current` 往 `direction` 翻一页后的目标偏移。
    ///
    /// - Parameters:
    ///   - current: 当前纵向偏移（clip view 的 `bounds.origin.y`）。
    ///   - viewport: 可见视口高度（clip view 的 `bounds.height`）。
    ///   - contentHeight: 文档总高（正文或快照）。
    ///   - direction: 向下 / 向上。
    /// - Returns: 夹在 `[0, max(0, contentHeight - viewport)]` 的偏移；已到边界时等于当前边界值。
    static func target(
        current: CGFloat,
        viewport: CGFloat,
        contentHeight: CGFloat,
        direction: Direction
    ) -> CGFloat {
        let view = max(0, viewport)
        let maxOffset = max(0, contentHeight - view)
        let step = view * fraction
        let raw = direction == .down ? current + step : current - step
        return min(max(0, raw), maxOffset)
    }
}
