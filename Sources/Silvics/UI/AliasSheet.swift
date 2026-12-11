import SwiftUI

/// 别名管理。别名是标题的第二个入口：正文写别名也算提到这条笔记。
struct AliasSheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var input: String = ""
    @State private var errorMessage: String?
    @FocusState private var inputFocused: Bool

    private var title: String { app.current?.title ?? "" }
    private var trimmed: String { input.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.lg) {
            FormHeader(title: "别名", detail: title.isEmpty ? "还没有选中笔记" : "《\(title)》")

            Divider()

            if app.aliases.isEmpty {
                FormNote("还没有别名。加上同义说法，正文写到它时也会提示建立引用。")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Tokens.Space.xs) {
                        ForEach(app.aliases, id: \.self) { alias in
                            row(alias)
                        }
                    }
                }
            }

            FormField("加一个别名") {
                HStack(spacing: Tokens.Space.sm) {
                    TextField("加一个别名", text: $input, prompt: Text("例如「遗忘规律」"))
                        .textFieldStyle(.roundedBorder)
                        .font(FormTypography.field)
                        .accessibilityLabel("加一个别名")
                        .focused($inputFocused)
                        .onSubmit { add() }
                    Button("添加") { add() }
                        .disabled(trimmed.isEmpty)
                        .accessibilityIdentifier("alias-add")
                }
                if let errorMessage {
                    FormFeedback(text: errorMessage, kind: .warning)
                }
            }

            Spacer(minLength: 0)

            Divider()

            SheetActions {
                Button("完成") { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .formPrimaryAction()
            }
        }
        .padding(Tokens.Space.xl)
        .frame(width: 420, height: 380)
        .background(Tokens.panel)
        .onAppear { inputFocused = true }
    }

    private func row(_ alias: String) -> some View {
        HStack(spacing: Tokens.Space.sm) {
            Image(systemName: "tag")
                .font(FormTypography.detail)
                .foregroundStyle(Tokens.ink2)
                .accessibilityHidden(true)
            Text(alias)
                .font(FormTypography.field)
                .foregroundStyle(Tokens.ink)
                .lineLimit(1)
                .help(alias)
            Spacer(minLength: 0)
            Button {
                app.removeAlias(alias)
            } label: {
                Image(systemName: "minus.circle")
                    .font(FormTypography.detail)
                    .foregroundStyle(Tokens.ink2)
            }
            .buttonStyle(.plain)
            .help("删除这个别名")
            .accessibilityLabel("删除别名 \(alias)")
        }
        .padding(.vertical, Tokens.Space.xs)
        .padding(.horizontal, Tokens.Space.md)
        .background(Tokens.rail, in: RoundedRectangle(cornerRadius: Tokens.Radius.row, style: .continuous))
    }

    private func add() {
        guard !trimmed.isEmpty else { return }
        errorMessage = app.addAlias(trimmed)
        if errorMessage == nil { input = "" }
    }
}
