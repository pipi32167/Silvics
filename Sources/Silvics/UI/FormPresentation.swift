import SwiftUI

enum FormTypography {
    static let title = Font.system(size: Tokens.TypeScale.title.size, weight: Tokens.TypeScale.title.weight)
    static let field = Font.system(size: Tokens.TypeScale.listTitle.size)
    static let label = Font.system(size: Tokens.TypeScale.body.size, weight: .medium)
    static let detail = Font.system(size: Tokens.TypeScale.label.size)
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
