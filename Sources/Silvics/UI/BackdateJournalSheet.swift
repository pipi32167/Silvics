import SwiftUI

/// 补记日记：选一个「今天及以前」的日子，看预演结论，再交给 `backfillJournal(on:)`。
///
/// 面板不建笔记、也不自己读库：预演结论从 `app.backdatePreview(day:)` 取，
/// 创建仍走 `⌘⇧J` 那条链路（模板 + 上一篇未完成待办 + 落盘 + 索引）。
struct BackdateJournalSheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss

    /// 绑定值必须是**本机时区的当天零点**。
    /// 不能用 `JournalDate.date(from:)`：那是 UTC 零点，UTC 负偏移的时区会显示成前一天（B09）。
    @State private var selection = Date()
    @State private var preview: AppState.BackdatePreview?

    private var day: String { JournalDate.dayString(selection) }

    private var confirmTitle: String { (preview?.exists ?? false) ? "打开" : "补记" }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.lg) {
            Text("补记日记")
                .font(FormTypography.title)
                .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: Tokens.Space.sm) {
                Text("日期").font(FormTypography.label).accessibilityHidden(true)
                HStack(spacing: Tokens.Space.md) {
                    DatePicker("日期", selection: $selection, in: ...Date(), displayedComponents: .date)
                        .labelsHidden()
                        .fixedSize()
                        .accessibilityIdentifier("backdate-date")
                    Text(JournalDate.weekday(day))
                        .font(FormTypography.detail)
                        .foregroundStyle(Tokens.ink2)
                }
                if let error = app.backdateError {
                    FormFeedback(text: error, kind: .warning)
                }
            }

            conclusion
            Divider()

            SheetActions {
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(confirmTitle) { commit() }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("backdate-confirm")
            }
        }
        .padding(Tokens.Space.xl)
        .frame(width: 420)
        .background(Tokens.panel)
        .onAppear { start() }
        .onChange(of: selection) { _, _ in refresh() }
    }

    // MARK: - 预演结论

    @ViewBuilder
    private var conclusion: some View {
        if let preview {
            VStack(alignment: .leading, spacing: Tokens.Space.sm) {
                Text(conclusionText(preview))
                    .font(PanelFont.text())
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                // 已有日记时只说「打开」：这时提「下一篇存在」「就是今天」都是噪声。
                if !preview.exists {
                    if let next = preview.nextDay {
                        FormFeedback(text: "\(JournalTodo.short(next)) 的日记已存在，不会改动它。")
                    }
                    if preview.isToday {
                        FormFeedback(text: "所选日期是今天，也可以用 ⌘⇧J 打开。")
                    }
                }
            }
        }
    }

    /// 模板句 + 带入句拼起来的结论。只写系统会做什么，不评价用户。
    ///
    /// 两句必须各自独立：模板为空时也会把上一篇未完成项并进正文，
    /// 提前返回就漏掉了「会带入 N 条」这句话。
    private func conclusionText(_ preview: AppState.BackdatePreview) -> String {
        if preview.exists {
            return "这一天已有日记，点「打开」直接进去。"
        }
        return templateSentence(preview) + carrySentence(preview)
    }

    /// 模板句：有模板就点名，没模板就直说空日记。
    private func templateSentence(_ preview: AppState.BackdatePreview) -> String {
        let templates = preview.templateNames.joined(separator: "、")
        guard !templates.isEmpty else {
            return "这一天还没有日记。会新建一篇空日记（没有模板）。"
        }
        return "这一天还没有日记。会新建一篇，模板：\(templates)。"
    }

    /// 带入句。三种情况互斥，且不依赖模板句。
    ///
    /// 条数是两类相加：行内待办 + 未完成的任务引用行（issue #97），所以写「未完成项」不写「待办」。
    private func carrySentence(_ preview: AppState.BackdatePreview) -> String {
        if preview.carryCount > 0, let from = preview.carryFrom {
            return "会从 \(JournalTodo.short(from)) 带入 \(preview.carryCount) 条未完成项。"
        }
        if preview.sourceOpenCount > 0 {
            return "上一篇的未完成项已经在骨架里了。"
        }
        return "没有更早的日记可带入。"
    }

    // MARK: - 动作

    /// 初始日期：取证预置值优先，否则走「最近缺失日」。
    /// 预置值取走就清掉，下次打开面板仍从默认值开始。
    private func start() {
        let raw = app.pendingBackdateDay ?? app.defaultBackdateDay()
        app.pendingBackdateDay = nil
        selection = JournalDate.localStartOfDay(raw)
            ?? JournalDate.localStartOfDay(JournalDate.today())
            ?? Date()
        refresh()
    }

    /// 日期一改就重算结论，并清掉上一次的错误：错误只对提交时那一天成立。
    private func refresh() {
        app.backdateError = nil
        preview = app.backdatePreview(day: day)
    }

    /// 成功时 `backfillJournal` 自己关面板（`backdate-result` 钩子没有面板也一样走它）；
    /// 失败时面板留在原地，只把结论重算一次。
    private func commit() {
        guard app.backfillJournal(on: day) == nil else { return }
        preview = app.backdatePreview(day: day)
    }
}
