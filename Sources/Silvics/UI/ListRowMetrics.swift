import AppKit
import SwiftUI

/// 列表行（`TaskListRow` / `BrowsingRow`）共用的一份排版尺寸：标题折几行、副信息占多高。
///
/// 为什么自己算行高：`List` 报出来的行高是按**窗口宽度**量的一次。列表栏只有 200–360 pt，
/// 标题在窄栏里折成两行后行高不跟着变，副信息被挤成一条细线（issue #70 验收实测：
/// 「核对迁移后的行数与校验和」两行标题，「完成于 12-03」被裁掉；同一张图里一行标题的行正常）。
/// 所以行高按「实际可用宽度 → 标题行数 → 标题 + 副信息」算足，再用 `frame(height:)` 定死。
enum ListRowMetrics {
    /// 标题行高：13.5 pt 衬线经 SwiftUI `Text` 排出来是 20 pt（`NSFont` 行高 18.9，
    /// SwiftUI 自己按 20 排；`ListRowMetricsTests` 拿 `Text` 的 fittingSize 对了这条）。
    static let titleLineHeight: CGFloat = 20
    /// 副信息行高：11 pt 系统字形排出来 14 pt。
    static let detailLineHeight: CGFloat = 14
    /// 行高下限，与列表的 `defaultMinListRowHeight` 同一个数。
    static let minimumHeight: CGFloat = 34
    /// 标题与副信息的行距，取 `Tokens.Space.xxs`。
    static var titleToDetailSpacing: CGFloat { Tokens.Space.xxs }
    /// 行上下内边距各 `Tokens.Space.xs`。
    static var verticalPadding: CGFloat { Tokens.Space.xs }

    /// 量标题宽度用的字体，与 `Text` 上的 `Tokens.serif(TypeScale.listTitle.size)` 同一套。
    static var titleFont: NSFont {
        if let name = Tokens.serifFontName, let font = NSFont(name: name, size: Tokens.TypeScale.listTitle.size) {
            return font
        }
        return .systemFont(ofSize: Tokens.TypeScale.listTitle.size)
    }

    /// `NSString.size(withAttributes:)` 量出来的宽度比 SwiftUI `Text` 实际占的窄约 4%
    /// （实测同一串 162 vs 168 pt）。留 5% 余量：宁可多折一行留白，也不把副信息裁掉。
    static let measuredWidthSafetyFactor: CGFloat = 1.05

    /// 标题在给定宽度下要折几行。
    ///
    /// - `availableWidth <= 0`：宽度还没量到，按上限算（先给足高度，量到再收）。
    /// - `limit`：`Text` 的 `lineLimit`，行数不会超过它。
    static func titleLines(for title: String, availableWidth: CGFloat, limit: Int) -> Int {
        guard limit > 1 else { return 1 }
        guard availableWidth > 0 else { return limit }
        let width = (title as NSString).size(withAttributes: [.font: titleFont]).width
        let wrapped = (width * measuredWidthSafetyFactor / availableWidth).rounded(.up)
        return min(limit, max(1, Int(wrapped)))
    }

    /// 行高：标题行 + （有副信息时）行距 + 副信息行 + 上下内边距。
    static func height(
        title: String,
        detail: String,
        limit: Int,
        availableWidth: CGFloat
    ) -> CGFloat {
        let lines = titleLines(for: title, availableWidth: availableWidth, limit: limit)
        var height = CGFloat(lines) * titleLineHeight + 2 * verticalPadding
        if !detail.isEmpty { height += titleToDetailSpacing + detailLineHeight }
        return max(minimumHeight, height)
    }
}

// MARK: - 宽度

/// 列表行里标题实际拿到的宽度（`ListRowBody` 里那一列量出来的，`ListPaneView` 收下再发回来）。
///
/// 行不能自己记这个宽度：`List` 问行高的那一趟会把行按 0 宽摆一遍，量到的是 0。
struct ListRowTitleWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

extension EnvironmentValues {
    /// 列表标题可用宽度。`List` 里的行必须按它算行高（见 `ListRowMetrics`）；
    /// 不在 `List` 里的地方不设，行按内容自然排。
    var listTitleWidth: CGFloat? {
        get { self[ListTitleWidthEnvironmentKey.self] }
        set { self[ListTitleWidthEnvironmentKey.self] = newValue }
    }
}

private struct ListTitleWidthEnvironmentKey: EnvironmentKey {
    static let defaultValue: CGFloat? = nil
}

// MARK: - 行正文

/// 列表行图标槽里放什么：一个 SF Symbol 名字，或一个 emoji。
///
/// emoji 走同一条通道，调用方就不用为了换图标复制整份行排版（待办行换 emoji，
/// 笔记 / 日记 / 剪藏行仍是 SF Symbol）。两者共用 16 pt 图标槽与
/// `Tokens.TypeScale.label.size` 字号，行高仍由 `ListRowMetrics` 算，不因图标种类变。
enum ListRowGlyph: Equatable {
    case symbol(String)
    case emoji(String)
}

/// 列表行正文：图标 + 标题 + 副信息 + 选中勾。
///
/// 模块列表、待办列表共用。行高按 `listTitleWidth` 算足；没有这个宽度（快速打开、
/// 日记模板页这类不在 `List` 里的地方）就按内容自然排，只保一个最小行高。
struct ListRowBody: View {
    let glyph: ListRowGlyph
    /// 图标颜色。emoji 自带颜色，只对 `.symbol` 生效。
    let iconTint: Color
    let title: String
    let detail: String
    let titleLines: Int
    let isSelected: Bool

    @Environment(\.listTitleWidth) private var titleWidth

    private var height: CGFloat? {
        titleWidth.map {
            ListRowMetrics.height(title: title, detail: detail, limit: titleLines, availableWidth: $0)
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.Space.sm) {
            icon
                .frame(width: 16)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                Text(title)
                    .font(Tokens.serif(Tokens.TypeScale.listTitle.size, isSelected ? .semibold : .regular))
                    .foregroundStyle(foreground(Tokens.ink))
                    .lineLimit(titleLines)
                    .multilineTextAlignment(.leading)
                    .layoutPriority(1)
                if !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: Tokens.TypeScale.label.size))
                        .foregroundStyle(foreground(Tokens.ink2))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(key: ListRowTitleWidthKey.self, value: proxy.size.width)
                }
            )
            Image(systemName: "checkmark")
                .font(.system(size: Tokens.TypeScale.label.size, weight: .semibold))
                .foregroundStyle(.primary)
                .opacity(isSelected ? 1 : 0)
                .accessibilityHidden(true)
        }
        .padding(.vertical, ListRowMetrics.verticalPadding)
        .frame(height: height)
        .frame(minHeight: ListRowMetrics.minimumHeight)
        .contentShape(Rectangle())
    }

    private func foreground(_ color: Color) -> AnyShapeStyle {
        // 选中项用系统主要文字色，原生列表高亮时随背景反转。
        isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(color)
    }

    @ViewBuilder
    private var icon: some View {
        switch glyph {
        case .symbol(let name):
            Image(systemName: name)
                .font(.system(size: Tokens.TypeScale.label.size))
                .foregroundStyle(foreground(iconTint))
        case .emoji(let text):
            // 字号跟图标槽同一号；`fixedSize` 免得 emoji 在 16 pt 槽里被压成省略号。
            Text(text)
                .font(.system(size: Tokens.TypeScale.label.size))
                .fixedSize()
        }
    }
}
