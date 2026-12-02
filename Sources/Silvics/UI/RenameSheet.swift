import SwiftUI

/// 改名。这一步会改全库正文，所以先给影响范围，再让用户确认。
struct RenameSheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var title: String = ""
    @State private var errorMessage: String?
    @FocusState private var fieldFocused: Bool

    private var trimmed: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        let impact = canSubmit ? app.renameImpact(newTitle: trimmed) : []
        let occurrenceCount = impact.reduce(0) { $0 + $1.occurrences }

        return VStack(alignment: .leading, spacing: Tokens.Space.lg) {
            Text("重命名")
                .font(FormTypography.title)
                .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: Tokens.Space.sm) {
                Text("新标题").font(FormTypography.label).accessibilityHidden(true)
                TextField("新标题", text: $title)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("新标题")
                    .font(FormTypography.field)
                    .focused($fieldFocused)
                    .onSubmit { commit() }
                    .onChange(of: title) { _, _ in errorMessage = nil }
                messageLine
            }

            if !impact.isEmpty {
                VStack(alignment: .leading, spacing: Tokens.Space.sm) {
                    Text("正文会跟着改：\(occurrenceCount) 处引用，\(impact.count) 篇笔记")
                        .font(FormTypography.label)

                    ScrollView {
                        VStack(alignment: .leading, spacing: Tokens.Space.xs) {
                            ForEach(impact) { row in
                                HStack(spacing: Tokens.Space.sm) {
                                    Text(row.noteTitle)
                                        .font(PanelFont.text())
                                        .lineLimit(1)
                                        .help(row.noteTitle)
                                    Spacer()
                                    Text("\(row.occurrences) 处")
                                        .font(FormTypography.detail.monospacedDigit())
                                        .foregroundStyle(Tokens.ink2)
                                }
                                .padding(.vertical, Tokens.Space.xs)
                                .padding(.horizontal, Tokens.Space.md)
                                .background(
                                    RoundedRectangle(cornerRadius: Tokens.Radius.row, style: .continuous)
                                        .fill(Color.primary.opacity(0.04))
                                )
                            }
                        }
                    }
                    .frame(maxHeight: 180)
                }
            }

            Text("旧标题会自动成为别名，别处写旧标题仍然能连到这条笔记。")
                .font(FormTypography.detail)
                .foregroundStyle(Tokens.ink2)
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            SheetActions {
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("重命名") { commit() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSubmit)
            }
        }
        .padding(Tokens.Space.xl)
        .frame(width: 520)
        .background(Tokens.panel)
        .onAppear {
            title = app.current?.title ?? ""
            #if DEBUG
            if let preset = ProcessInfo.processInfo.environment["SILVICS_RENAME_TO"] { title = preset }
            #endif
            fieldFocused = true
        }
    }

    /// 概念笔记套断言校验；剪藏按剪藏的规则（4–60 字，允许日期式标题）。
    private var titleProblem: String? {
        guard !trimmed.isEmpty else { return "标题不能为空" }
        if app.current?.noteType.validatesTitle == false {
            if trimmed.count < 4 { return "标题至少 4 个字" }
            if trimmed.count > ClipTitle.maxLength { return "标题不超过 \(ClipTitle.maxLength) 个字" }
            return nil
        }
        return TextNormalizer.validateTitle(trimmed)
    }

    private var canSubmit: Bool {
        titleProblem == nil
            && trimmed != (app.current?.title ?? "")
            && !app.duplicateTitleExists(trimmed)
    }

    @ViewBuilder
    private var messageLine: some View {
        if app.duplicateTitleExists(trimmed), trimmed != (app.current?.title ?? "") {
            FormFeedback(text: "已有同名笔记，不能改成这个标题。", kind: .warning)
        } else if let problem = titleProblem ?? errorMessage {
            FormFeedback(text: problem, kind: .warning)
        } else if trimmed == app.current?.title {
            FormFeedback(text: "输入不同的标题后即可重命名。")
        }
    }

    private func commit() {
        guard canSubmit else { return }
        let target = app.current?.type == NoteTypes.clipID ? ClipTitle.clean(trimmed) : trimmed
        errorMessage = app.rename(newTitle: target)
        if errorMessage == nil { dismiss() }
    }
}
