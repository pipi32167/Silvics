import CoreGraphics
import Foundation

/// 正文列的几何：可见宽 → 文字宽、容器宽、两侧留白。
///
/// 为什么要单独一层（issue #100）：编辑器的正文列由 `EditorTextView.updateColumnLayout` 算，
/// 精修稿的大标题与标题下的分隔线在 SwiftUI 里画。两处各算一遍必然错开：列宽上限开着、
/// 窗口又宽时，正文列居中，标题却按固定 33 pt 内缩；宽表把列撑开到可见宽之外时，正文靠到
/// 基础留白上，标题还停在居中位置，相差两百多点。这里只放一份算术，两边都读它。
enum EditorColumnLayout {

    /// 正文容器两侧的基础留白。编辑器默认 28；紧凑模式（AI 气泡）用 `ListLayout.gutter`。
    static let textBaseInset: CGFloat = 28
    /// `NSTextContainer.lineFragmentPadding` 的默认值。改排版时两处一起看。
    static let linePadding: CGFloat = 5
    /// 容器宽的半像素余量。与改动前 `updateColumnLayout` 的取值一致，不参与排版决策。
    static let containerSlack: CGFloat = 0.5
    /// 宽表把正文列撑开的硬上限倍数：`34 em × 2.5`（issue #78）。
    ///
    /// 取值理由见 `EditorTextView.wideTableCapFactor` 的注释；定义搬到这里，是为了让
    /// 「宽表要占多宽」也只有一份来源。
    static let wideTableCapFactor: CGFloat = 2.5

    struct Geometry: Equatable {
        /// 可见宽：滚动视图 clip view 的宽，没有滚动视图时退回视图自身的宽。
        var viewport: CGFloat
        /// 一列真能排字的宽，不含两侧 `lineFragmentPadding`。
        var textWidth: CGFloat
        /// 文本容器宽（= 文字宽 + 两侧 padding + 半像素余量；关掉列宽上限时等于可见宽 − 两侧基础留白）。
        var containerWidth: CGFloat
        /// 文本容器外侧留白。列宽小于可见宽时它把列居中，所以它不小于基础留白。
        var sideInset: CGFloat
        /// 宽表把列撑开、且撑开后仍比可见宽宽 → 需要横向滚动。
        var needsHorizontalScroll: Bool

        /// 正文左缘的内缩：`sideInset + linePadding`。标题与分隔线按它对齐。
        var contentInset: CGFloat { sideInset + linePadding }
        /// 标题与分隔线可用的宽：可见宽两侧去掉内缩。
        ///
        /// 宽表横向溢出时这里比文字宽窄 —— 溢出的那部分本来就在可见区外，
        /// 标题不该跟着长到屏幕外。
        var contentWidth: CGFloat { max(1, viewport - 2 * contentInset) }
    }

    /// 正常列宽（不含宽表撑开）。列表与标题都先要这个数，再决定宽表要不要加宽。
    static func normalTextWidth(
        viewport: CGFloat,
        baseInset: CGFloat = textBaseInset,
        lineFragmentPadding: CGFloat = linePadding,
        cap: CGFloat,
        limitsLineWidth: Bool
    ) -> CGFloat {
        let available = max(1, viewport - baseInset * 2 - lineFragmentPadding * 2)
        return limitsLineWidth ? min(cap, available) : available
    }

    /// 一列正文的几何。算术与 `EditorTextView.updateColumnLayout` 逐项相同。
    ///
    /// - Parameters:
    ///   - viewport: 可见宽。
    ///   - baseInset: 文本容器外侧的基础留白。
    ///   - lineFragmentPadding: 文本容器的两侧 padding。
    ///   - cap: 列宽上限（34 em）。
    ///   - limitsLineWidth: 「限制正文行宽」开关。
    ///   - wideTableWidth: 宽表要占的宽，没有宽表传 0。上限开关关掉时它不生效（与编辑器一致）。
    static func geometry(
        viewport: CGFloat,
        baseInset: CGFloat = textBaseInset,
        lineFragmentPadding: CGFloat = linePadding,
        cap: CGFloat,
        limitsLineWidth: Bool,
        wideTableWidth: CGFloat = 0
    ) -> Geometry {
        let normalWidth = normalTextWidth(
            viewport: viewport,
            baseInset: baseInset,
            lineFragmentPadding: lineFragmentPadding,
            cap: cap,
            limitsLineWidth: limitsLineWidth
        )
        let textWidth = max(normalWidth, limitsLineWidth ? wideTableWidth : 0)
        let containerWidth = limitsLineWidth
            ? textWidth + lineFragmentPadding * 2 + containerSlack
            : viewport - baseInset * 2
        let sideInset = max(baseInset, (viewport - containerWidth) / 2)
        // 只有「表格真把列撑开了」且「撑开后还是比可见宽宽」才需要横滚。
        // 两个条件都要：只按宽度判，窄窗里那 0.5 pt 的余量会把普通正文也判成溢出。
        let needsScroll = textWidth > normalWidth + 1 && containerWidth + baseInset * 2 > viewport + 1
        return Geometry(
            viewport: viewport,
            textWidth: textWidth,
            containerWidth: containerWidth,
            sideInset: sideInset,
            needsHorizontalScroll: needsScroll
        )
    }

    /// 宽表要占的宽（issue #78）。判断与 `EditorTextView.wideTableWidth` 同一份。
    ///
    /// - 旧渲染（`wrapEnabled = false`）：按表格自然宽撑开，与改动前一致。
    /// - 折行渲染：`TableWrap.fittingWidth` 给出「排得下这张表的最小宽」；装得下就返回 0，
    ///   交回调用方与正常列宽取 max（不撑开时不要假装自己需要宽）。
    static func wideTableWidth(
        blocks: [TableBlock],
        text: String,
        cap: CGFloat,
        availableWidth: CGFloat,
        wrapEnabled: Bool,
        escapeMarkers: [NSRange] = []
    ) -> CGFloat {
        #if DEBUG
        // 取证开关：同一份二进制拍「修复前 / 修复后」两张对照图（issue #78）。
        // 只影响列宽撑开，不改正文、不改表格渲染，不影响正常启动。
        // 放这里而不是编辑器：标题块读同一份结果，开关一开两边一起回到「不撑开」。
        if ProcessInfo.processInfo.environment["SILVICS_NO_WIDE_TABLE"] == "1" { return 0 }
        #endif
        guard !text.isEmpty, !blocks.isEmpty else { return 0 }
        let capped = cap * wideTableCapFactor
        guard !wrapEnabled else {
            let fitting = TableWrap.fittingWidth(for: blocks, availableWidth: availableWidth, cap: capped)
            return fitting > availableWidth + 0.5 ? fitting : 0
        }
        return min(TableLayout.widestTableWidth(blocks, in: text, escapeMarkers: escapeMarkers), capped)
    }
}
