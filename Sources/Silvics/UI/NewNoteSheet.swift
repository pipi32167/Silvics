import SwiftUI

/// 新建笔记。这一步是产品最重要的守门：
/// 标题必须是一句可读的断言，且不能与已有笔记重复。
///
/// 待办模块的 `⌘N` 复用这个面板：只换文案、落库类型（`type=task`、`task.status=todo`）
/// 并加一个模板下拉（只列 `template.for: task` 的），见 `docs/计划-待办任务双链.md` §9、§10.6。
struct NewNoteSheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var title: String = ""
    /// 选中的任务模板名。空字符串就是下拉里的「空白」：正文为空，只写 frontmatter。
    @State private var templateName: String = ""
    /// 新建待办时的模板候选，进面板时读一次磁盘。
    @State private var templates: [JournalTemplate] = []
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

            if isTask && !templates.isEmpty {
                templatePicker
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
        .onAppear {
            titleFocused = true
            guard isTask else { return }
            templates = app.taskTemplateChoices()
            #if DEBUG
            // 取证：`SILVICS_TASK_TEMPLATE=<名字>` 让下拉停在这份模板上，
            // 截得到「演示的任务模板就在列表里」（关着的下拉截不出选项）。
            if let preset = ProcessInfo.processInfo.environment["SILVICS_TASK_TEMPLATE"],
               templates.contains(where: { $0.name == preset }) {
                templateName = preset
            }
            #endif
        }
    }

    /// 任务模板下拉。默认「空白」：没有任务模板时正文为空，只写 frontmatter。
    private var templatePicker: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.sm) {
            Text("模板")
                .font(FormTypography.label)
                .accessibilityHidden(true)
            Picker("模板", selection: $templateName) {
                Text("空白").tag("")
                ForEach(templates) { template in
                    Text(template.name).tag(template.name)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .accessibilityLabel("模板")
            .accessibilityIdentifier("new-task-template")

            Text("模板正文原样进正文，里面的 `- [ ]` 是这条待办自己的行内待办。")
                .font(FormTypography.label)
                .foregroundStyle(Tokens.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var messageLine: some View {
        if duplicate {
            FormFeedback(text: "已有同名\(isTask ? "待办" : "笔记")。可以从下方打开它。", kind: .warning)
        } else if let problem = titleProblem ?? creationError {
            FormFeedback(text: problem, kind: .warning)
        } else if !trimmed.isEmpty {
            FormFeedback(text: "正文可用 [[\(trimmed)]] 引用。")
        } else if isTask {
            FormFeedback(text: "写清要做什么。建好后在日记或别的待办里写 [[标题]] 就能引用它。")
        } else {
            FormFeedback(text: "写成一句能被别处引用的断言。避免日期和「读书笔记 3」这类标题。")
        }
    }

    private func commit() {
        guard canCreate else { return }
        let created = isTask
            ? app.createTask(title: trimmed, template: templateName.isEmpty ? nil : templateName)
            : app.createNote(title: trimmed)
        if created == nil {
            creationError = app.statusMessage
        } else {
            dismiss()
        }
    }
}
