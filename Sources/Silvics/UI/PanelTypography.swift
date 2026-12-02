import SwiftUI

/// 右栏（详情页 / AI 页）与弹窗预览的字号。
///
/// 字号来自外观设置的「面板字号」（`AppearanceSettings.panelSize`），
/// 正文、内容标签及注脚跟随所选字体族，控件保留系统字形。
enum PanelFont {

    /// 面板字号。改设置后 `AppState` 会 `Theme.apply` 并重发通知，视图随之重算。
    private static var base: CGFloat { CGFloat(Theme.appearance.panelSize) }

    /// 正文：AI 消息、摘要编辑框、提示词输入。
    static func text(_ weight: Font.Weight = .regular) -> Font {
        font(base, weight)
    }

    /// 标签：与正文共享所选字体族的小节标签。
    static func label(_ weight: Font.Weight = .regular) -> Font {
        font(labelSize, weight)
    }

    /// 控件与辅助文案用系统字形，字号仍跟随面板设置。
    static func control(_ weight: Font.Weight = .regular) -> Font {
        .system(size: labelSize, weight: weight)
    }

    private static var labelSize: CGFloat { max(base - 1.5, 10) }

    /// 注脚：模型名、网址、条数这类元信息。
    static func meta(_ weight: Font.Weight = .regular) -> Font {
        font(max(base - 3, 9), weight)
    }

    static func font(
        _ size: CGFloat,
        _ weight: Font.Weight = .regular,
        family: AppearanceSettings.FontFamily = Theme.appearance.fontFamily
    ) -> Font {
        switch family {
        case .system: return .system(size: size, weight: weight)
        case .serif: return .system(size: size, weight: weight, design: .serif)
        case .mono: return .system(size: size, weight: weight, design: .monospaced)
        case .wenKai, .kongshanKai:
            let font = Theme.installedFont(for: family, size: size, weight: weight == .regular ? .regular : .semibold)
            if let font { return Font(font) }
            return .system(size: size, weight: weight, design: .serif)
        }
    }
}
