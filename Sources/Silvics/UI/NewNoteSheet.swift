import SwiftUI

/// 新建笔记。这一步是产品最重要的守门：
/// 标题必须是一句可读的断言，且不能与已有笔记重复。
///
/// 待办模块的 `⌘N` 复用这个面板：只换文案与落库类型（`type=task`、`task.status=todo`），
/// 见 `docs/计划-待办任务双链.md` §10.6。
struct NewNoteSheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var title: String = ""
    @State private var creationError: String?
    @FocusState private var titleFocused: Bool

    private var trimmed: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var similar: [(summary: NoteSummary, score: Double)] {
        app.similarNotes(for: trimmed)
    }

    private var duplicate: Bool { !trimmed.isEmpty && app.duplicateTitleExists(trimmed) }

    private var titleProblem: String? {
        trimmed.isEmpty ? nil : TextNormalizer.validateTitle(trimmed)
    }

    private var canCreate: Bool { !trimmed.isEmpty && titleProblem == nil && !duplicate }

    /// 待办模块新建的是任务，不是笔记。
    private var isTask: Bool { app.nav.active == .tasks }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.lg) {
            Text(isTask ? "新待办" : "新笔记")
                .font(FormTypography.title)
                .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: Tokens.Space.sm) {
                Text("标题").font(FormTypography.label).accessibilityHidden(true)
                TextField("标题", text: $title, prompt: Text(isTask ? "确认 PG 版本" : "稀疏重复优于集中突击"))
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("标题")
                    .font(FormTypography.field)
                    .focused($titleFocused)
                    .onSubmit { commit() }
                    .onChange(of: title) { _, _ in creationError = nil }

                messageLine
            }

            if !similar.isEmpty {
                VStack(alignment: .leading, spacing: Tokens.Space.sm) {
                    Text("相似笔记（避免重复）")
                        .font(FormTypography.label)

                    ForEach(similar, id: \.summary.id) { item in
                        Button {
                            app.select(item.summary.id)
                            dismiss()
                        } label: {
                            HStack(spacing: Tokens.Space.sm) {
                                Image(systemName: item.summary.status.symbolName)
                                    .font(FormTypography.detail)
                                    .foregroundStyle(.secondary)
                                Text(item.summary.title)
                                    .font(PanelFont.text())
                                    .lineLimit(1)
                                Spacer()
                                Text(String(format: "%.2f", item.score))
                                    .font(FormTypography.detail.monospacedDigit())
                                    .foregroundStyle(Tokens.ink2)
                            }
                            .padding(.vertical, Tokens.Space.xs)
                            .padding(.horizontal, Tokens.Space.md)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: Tokens.Radius.row, style: .continuous)
                                    .fill(Color.primary.opacity(0.045))
                            )
                        }
                        .buttonStyle(.plain)
                        .help(item.summary.title)
                    }
                }
            }

            Divider()

            SheetActions {
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isTask ? "创建待办" : "创建笔记") { commit() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canCreate)
            }
        }
        .padding(Tokens.Space.xl)
        .frame(width: 480)
        .background(Tokens.panel)
        .onAppear { titleFocused = true }
    }

    @ViewBuilder
    private var messageLine: some View {
        if duplicate {
            FormFeedback(text: "已有同名\(isTask ? "待办" : "笔记")。可以从下方打开它。", kind: .warning)
        } else if let problem = titleProblem ?? creationError {
            FormFeedback(text: problem, kind: .warning)
        } else if !trimmed.isEmpty {
            FormFeedback(text: "正文可用 [[\(trimmed)]] 引用。")
        } else {
            FormFeedback(text: "写成一句能被别处引用的断言。避免日期和「读书笔记 3」这类标题。")
        }
    }

    private func commit() {
        guard canCreate else { return }
        let created = isTask ? app.createTask(title: trimmed) : app.createNote(title: trimmed)
        if created == nil {
            creationError = app.statusMessage
        } else {
            dismiss()
        }
    }
}
