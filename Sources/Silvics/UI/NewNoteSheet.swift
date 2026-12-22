import SwiftUI

/// 新建笔记 / 新建待办的同一个面板（issue #90）。
///
/// 入口只有一个：`AppState.requestNewNote`。`⌘N`、`[[` 补全的「新建」、
/// 悬空任务行的「新建待办」、行内待办的「转为待办」都先填一份 `NewNoteRequest`
/// 再开这个面板，面板负责标题、类型、模板、状态、到期，所以四条入口能选的东西一样。
/// 规则见 `docs/计划-待办任务双链.md` §9、§10.6。
struct NewNoteSheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss

    /// 新建面板的类型。落库时分别写 `type: note` / `type: task` / `type: other`。
    private enum Kind: Hashable {
        case note
        case task
        case other
    }

    @State private var title: String = ""
    /// 类型。默认由入口决定（「其他」模块的 ⌘N 预选「其他」）。
    @State private var kind: Kind = .note
    /// 待办才有的参数（模板、状态、到期）只在 `kind == .task` 时读写。
    private var isTask: Bool { kind == .task }
    /// 选中的任务模板名。空字符串就是下拉里的「空白」：正文为空，只写 frontmatter。
    @State private var templateName: String = ""
    /// 待办初始状态。只列四个未完成状态：新建一条「已完成」没有意义。
    @State private var status: TaskStatus = .todo
    /// 到期日。`false` 就是不写 `task.due`。
    @State private var dueEnabled: Bool = false
    @State private var dueDate: Date = Date()
    @State private var isShowingDuePopover = false
    /// 新建待办时的模板候选，进面板时读一次磁盘。
    @State private var templates: [JournalTemplate] = []
    /// 入口给的上下文提示（例如「这一行会显示成复选框」）。
    @State private var hint: String?
    @State private var creationError: String?
    @FocusState private var titleFocused: Bool

    private var trimmed: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var kindLabel: String {
        switch kind {
        case .note: return "笔记"
        case .task: return "待办"
        case .other: return "条目"
        }
    }

    private var similar: [(summary: NoteSummary, score: Double)] {
        app.similarNotes(for: trimmed)
    }

    private var duplicate: Bool { !trimmed.isEmpty && app.duplicateTitleExists(trimmed) }

    private var titleProblem: String? {
        trimmed.isEmpty ? nil : TextNormalizer.validateTitle(trimmed)
    }

    private var canCreate: Bool { !trimmed.isEmpty && titleProblem == nil && !duplicate }

    /// 新建时的状态候选：四个未完成状态。`done` / `cancel` 要建完再改，不在这一步选。
    private var openStatuses: [TaskStatus] {
        TaskStatus.allCases.filter(\.isOpen)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.lg) {
            FormHeader(title: headerTitle)

            kindPicker

            FormField("标题") {
                TextField("标题", text: $title, prompt: Text(fieldPrompt))
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("标题")
                    .accessibilityIdentifier("new-note-title")
                    .font(FormTypography.field)
                    .focused($titleFocused)
                    .onSubmit { commit() }
                    .onChange(of: title) { _, _ in creationError = nil }

                messageLine
            }

            if isTask {
                taskOptions
            }

            if let hint {
                FormFeedback(text: hint)
            }

            if !similar.isEmpty {
                similarList
            }

            Divider()

            SheetActions {
                Button("取消") { cancel() }
                    .keyboardShortcut(.cancelAction)
                Button(commitTitle) { commit() }
                    .keyboardShortcut(.defaultAction)
                    .formPrimaryAction()
                    .disabled(!canCreate)
                    .accessibilityIdentifier("new-note-commit")
            }
        }
        .padding(Tokens.Space.xl)
        .frame(width: 480)
        .background(Tokens.panel)
        .onAppear(perform: loadRequest)
    }

    private var headerTitle: String {
        switch kind {
        case .note: return "新笔记"
        case .task: return "新待办"
        case .other: return "新条目"
        }
    }

    private var fieldPrompt: String {
        switch kind {
        case .note: return "稀疏重复优于集中突击"
        case .task: return "确认 PG 版本"
        case .other: return "灵感、引用或书单"
        }
    }

    private var commitTitle: String {
        "创建\(kindLabel)"
    }

    /// 类型分段控件。切换只改落库类型，标题与提示都不动。
    private var kindPicker: some View {
        Picker("类型", selection: $kind) {
            Text("笔记").tag(Kind.note)
            Text("待办").tag(Kind.task)
            Text("其他").tag(Kind.other)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityLabel("类型")
        .accessibilityIdentifier("new-note-kind")
    }

    /// 待办才有的三项：模板、状态、到期。三项都在这一个面板里写完，
    /// 建完不用再进详情补一遍。
    private var taskOptions: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.md) {
            if !templates.isEmpty {
                templatePicker
            }

            HStack(spacing: Tokens.Space.md) {
                FormFieldLabel("状态")
                Picker("状态", selection: $status) {
                    ForEach(openStatuses, id: \.self) { value in
                        Text(value.label).tag(value)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .accessibilityLabel("状态")
                .accessibilityIdentifier("new-task-status")

                Spacer(minLength: Tokens.Space.sm)

                dueControl
            }
        }
    }

    /// 到期日。写法和详情页一致：没设置时只是一个「设置到期日」按钮，
    /// 不用复选框。面板里出现一个空方框会被看成「这条待办已完成」。
    @ViewBuilder
    private var dueControl: some View {
        if dueEnabled {
            Button(TaskDate.due(from: dueDate)) {
                isShowingDuePopover = true
            }
            .buttonStyle(.plain)
            .font(FormTypography.detail.monospacedDigit())
            .foregroundStyle(Tokens.ink)
            .padding(.horizontal, Tokens.Space.sm)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: Tokens.Radius.row, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            )
            .help("改到期日。写进 frontmatter 的是 \(TaskDate.due(from: dueDate))。")
            .accessibilityLabel("到期日 \(TaskDate.due(from: dueDate))")
            .accessibilityIdentifier("new-task-due-picker")
            .popover(isPresented: $isShowingDuePopover) {
                DatePicker("到期日", selection: $dueDate, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                    .padding()
            }
            Button("清除") {
                dueEnabled = false
            }
            .buttonStyle(.plain)
            .font(FormTypography.label)
            .foregroundStyle(Tokens.ink2)
            .help("不设到期日")
            .accessibilityIdentifier("new-task-due-clear")
        } else {
            Button("设置到期日") {
                dueEnabled = true
            }
            .buttonStyle(.plain)
            .font(FormTypography.label)
            .foregroundStyle(Tokens.ink2)
            .accessibilityIdentifier("new-task-due-set")
        }
    }

    /// 任务模板下拉。默认「空白」：没有任务模板时正文为空，只写 frontmatter。
    private var templatePicker: some View {
        FormField("模板") {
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

            FormNote("模板正文原样进正文，里面的待办行属于这条待办自己。")
        }
    }

    @ViewBuilder
    private var similarList: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.sm) {
            Text("相似笔记（避免重复）")
                .font(FormTypography.label)

            ForEach(similar, id: \.summary.id) { item in
                Button {
                    app.select(item.summary.id)
                    cancel()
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

    @ViewBuilder
    private var messageLine: some View {
        if duplicate {
            FormFeedback(text: "已有同名\(kindLabel)。可以从下方打开它。", kind: .warning)
        } else if let problem = titleProblem ?? creationError {
            FormFeedback(text: problem, kind: .warning)
        } else if !trimmed.isEmpty {
            FormFeedback(text: "正文可用 [[\(trimmed)]] 引用。")
        } else if kind == .task {
            FormFeedback(text: "写清要做什么。建好后在日记或别的待办里写 [[标题]] 就能引用它。")
        } else if kind == .other {
            FormFeedback(text: "写成一句可读的标题，正文里用 #标签 分类。")
        } else {
            FormFeedback(text: "写成一句能被别处引用的断言。避免日期和「读书笔记 3」这类标题。")
        }
    }

    /// 面板每次出现时读一次请求。标题、类型、提示由入口决定，其余回到默认值。
    private func loadRequest() {
        let request = app.newNoteRequest
        title = request.title
        kind = request.isTask ? .task : (request.isOther ? .other : .note)
        hint = request.hint
        templates = app.taskTemplateChoices()
        #if DEBUG
        // 取证：`SILVICS_TASK_TEMPLATE=<名字>` 让下拉停在这份模板上，
        // 截得到「演示的任务模板就在列表里」（关着的下拉截不出选项）。
        if let preset = ProcessInfo.processInfo.environment["SILVICS_TASK_TEMPLATE"],
           templates.contains(where: { $0.name == preset }) {
            templateName = preset
        }
        // 取证：状态与到期也各给一个入口，否则下拉关着、开关没开，截不出「这些选项真的能用」。
        if let raw = ProcessInfo.processInfo.environment["SILVICS_TASK_STATUS"],
           let preset = TaskStatus(rawValue: raw) {
            status = preset
        }
        if let raw = ProcessInfo.processInfo.environment["SILVICS_TASK_DUE"],
           let preset = TaskDate.date(fromDue: raw) {
            dueEnabled = true
            dueDate = preset
        }
        if ProcessInfo.processInfo.environment["SILVICS_TASK_DUE_POPOVER"] == "1" {
            isShowingDuePopover = true
        }
        #endif
        titleFocused = true
    }

    /// 取消：先让上层收尾（补全链路要把 `[[查询` 补成 `[[查询]]`），再关面板。
    private func cancel() {
        app.cancelNewNote()
        dismiss()
    }

    private func commit() {
        guard canCreate else { return }
        let created = app.createNote(
            title: trimmed,
            isTask: kind == .task,
            isOther: kind == .other,
            template: kind == .task && !templateName.isEmpty ? templateName : nil,
            status: status,
            due: kind == .task && dueEnabled ? TaskDate.due(from: dueDate) : nil
        )
        if created == nil {
            creationError = app.statusMessage
        } else {
            dismiss()
        }
    }
}
