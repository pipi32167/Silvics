import SwiftUI

/// 表单共用的字阶与结构。
///
/// 面板之间只改内容，不改排版：标题、字段标签、说明、反馈与底栏动作都从这里取。
/// 图标、字体与间距沿用 `Tokens`，控件仍是原生 `TextField` / `Picker` / `Toggle`。
enum FormTypography {
    static let title = Font.system(size: Tokens.TypeScale.title.size, weight: Tokens.TypeScale.title.weight)
    static let field = Font.system(size: Tokens.TypeScale.listTitle.size)
    /// 小节标题：表单里「主题」「正文」这类分组名。
    static let section = Font.system(size: Tokens.TypeScale.body.size, weight: .semibold)
    /// 字段标签。与控件同属一组，比正文小一档但仍可读。
    static let label = Font.system(size: Tokens.TypeScale.body.size, weight: .medium)
    static let detail = Font.system(size: Tokens.TypeScale.label.size)
}

/// 面板标题。一句标题，必要时跟一句说明；保存与取消留给底栏。
struct FormHeader: View {
    let title: String
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.xs) {
            Text(title)
                .font(FormTypography.title)
                .foregroundStyle(Tokens.ink)
                .accessibilityAddTraits(.isHeader)
            if let detail {
                Text(detail)
                    .font(FormTypography.detail)
                    .foregroundStyle(Tokens.ink2)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(detail)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 字段标签。控件自己带 `accessibilityLabel`，这一行只给看得见的人。
struct FormFieldLabel: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(FormTypography.label)
            .foregroundStyle(Tokens.ink2)
            .accessibilityHidden(true)
    }
}

/// 标签 + 控件 + 反馈。错误与预览紧跟在所属字段下面，不落到面板底栏。
struct FormField<Content: View>: View {
    private let label: String
    private let content: Content

    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.sm) {
            FormFieldLabel(label)
            content
        }
    }
}

/// 次要说明：解释规则或后果，不抢主操作的注意力。
struct FormNote: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(FormTypography.detail)
            .foregroundStyle(Tokens.ink2)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension View {
    /// 表单的主操作：实心底色。一个面板只标一个，取消与次要动作保持 `bordered`。
    func formPrimaryAction() -> some View {
        buttonStyle(.borderedProminent)
            .tint(Tokens.accent)
    }
}

struct FormFeedback: View {
    enum Kind {
        case information, warning, success

        var symbol: String {
            switch self {
            case .information: return "info.circle"
            case .warning: return "exclamationmark.triangle"
            case .success: return "checkmark.circle"
            }
        }
    }

    let text: String
    var kind: Kind = .information

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.Space.sm) {
            Image(systemName: kind.symbol)
                .accessibilityHidden(true)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(kind == .warning ? "注意：\(text)" : text)
        }
        .font(FormTypography.detail)
        .foregroundStyle(kind == .warning ? Tokens.ink : Tokens.ink2)
    }
}

/// 底栏动作：靠右排，次要动作在左、主操作在最右。
///
/// 样式只给 `bordered`，主操作由调用方再加 `.formPrimaryAction()`：
/// 一个是实心、一个是描边，扫一眼就知道回车会做什么。
struct SheetActions<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: Tokens.Space.md) {
            Spacer(minLength: 0)
            content
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
    }
}
