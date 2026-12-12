import SwiftUI

/// 一条消息的正文：复用编辑器的只读渲染（issue #50）。
///
/// 直接用 `NoteEditorView` 的只读模式，而不是另写一套 Markdown 渲染：
/// 语法标记压宽、列表符号、待办复选框、代码块底色、表格对齐都在同一处，
/// 聊天记录与正文才不会出现两种排版。
private struct MarkdownMessageText: View {
    @EnvironmentObject private var app: AppState
    let text: String
    /// 正文被外部改写的次数。流式草稿每来一段就 +1，只读编辑器才肯把新文字写进去
    /// （`NoteEditorView.textRevision`，issue #34）。已落库的消息正文不会变，默认 0。
    var textRevision: Int = 0
    /// 折叠预览最多露几行（issue #102 第 4 条）。nil = 不折叠。
    var previewLineLimit: Int? = nil
    /// 用户已经把预览展开了：完整高度显示，但仍继续量「溢不溢出」。
    var previewExpanded: Bool = false
    /// 排完之后回报完整高度与预览高度。
    var onMeasuredContent: ((EditorContentMeasurement) -> Void)? = nil

    var body: some View {
        // 首尾空行只在渲染这一侧去掉：消息正文与会话文件不动（issue #60）。
        let display = ChatBubbleLayout.displayText(text)
        return NoteEditorView(
            initialText: display,
            text: display,
            textRevision: textRevision,
            resolvedKeys: app.resolvedKeys,
            mentions: [],
            // 气泡按面板字号排，不跟正文 16.5 pt：见 `ChatBubbleLayout`（issue #60）。
            appearance: ChatBubbleLayout.appearance(from: app.appearance),
            fontRevision: app.fontRevision,
            editable: false,
            rendersWikiLinks: true,
            // 会话气泡不画内联图片：宽度只有一栏面板那么窄，而正文是模型输出，不解码图片。
            vaultURL: nil,
            onChange: { _ in },
            completionProvider: { _, _ in [] },
            onRequestNewNote: nil,
            onOpenLink: { title in app.openWikiLinkFromConversation(title) },
            onCompletionVisibilityChange: { _ in },
            compact: true,
            autoHeight: true,
            previewLineLimit: previewLineLimit,
            previewExpanded: previewExpanded,
            onMeasuredContent: onMeasuredContent
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("ai-message-body")
    }
}

/// 一条落库的 AI 回答：超过预览行数就收起，给「展开 / 收起」（issue #102 第 4 条）。
///
/// 折的是视图高度，不是字符串：正文完整交给编辑器渲染（块级、链接、代码、表格都在），
/// 只是 SwiftUI 拿到的高度被截到第 8 个行片段的底边。是否溢出按这一次排完的真实高度判，
/// 所以改面板宽度或字号后会重新算，宽栏里能放下就不再出「展开」。
private struct CollapsibleAssistantMessage: View {
    let messageID: String
    let text: String
    let isExpanded: Bool
    let onToggle: () -> Void

    @State private var measurement: EditorContentMeasurement?

    private var overflows: Bool {
        guard let measurement else { return false }
        return ChatBubbleLayout.exceedsPreview(
            fullHeight: measurement.fullHeight,
            previewHeight: measurement.previewHeight
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            MarkdownMessageText(
                text: text,
                previewLineLimit: ChatBubbleLayout.previewLineLimit,
                previewExpanded: isExpanded,
                onMeasuredContent: { next in
                    if next != measurement { measurement = next }
                }
            )
            // 裁在第 8 行的底边，正文与字符都不动；多出来的部分靠「展开」露出来。
            // 不做淡出遮罩：遮罩会把第 7、8 行的字也吃掉，等于另一种字符截断。
            .clipped()

            if overflows {
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    Button(action: onToggle) {
                        HStack(spacing: 2) {
                            Text(isExpanded ? "收起" : "展开")
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        }
                        .font(PanelFont.meta(.semibold))
                        .foregroundStyle(Tokens.selectedInk)
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(isExpanded ? "只显示前 \(ChatBubbleLayout.previewLineLimit) 行" : "显示完整回答")
                    .accessibilityLabel(isExpanded ? "收起这条回答" : "展开这条回答")
                    .accessibilityIdentifier("ai-message-toggle-\(messageID)")
                }
            }
        }
        // 正文换了（例如视图被复用）就从新量，不拿上一条的溢出去决定出不出按钮。
        .onChange(of: text) { _, _ in measurement = nil }
    }
}

/// 右栏「AI」页：会话、引用卡片、网页证据、输入框。
///
/// 布局按 200 px 宽设计。窄窗口下右栏最小就是这个宽度，
/// 所以所有控件都是纵向堆叠，不靠固定宽度对齐。
struct AIChatPanelView: View {
    @EnvironmentObject private var app: AppState

    @State private var evidenceURL = ""
    @State private var isShowingEvidenceField = false
    @FocusState private var isComposerFocused: Bool

    /// 失败提示的滚动锚点。
    private static let errorAnchor = "ai-error"
    /// 流式草稿的滚动锚点。草稿每次更新都换成同一条，`LazyVStack` 不会重建视图。
    private static let streamAnchor = "ai-stream"

    var body: some View {
        VStack(spacing: 0) {
            if !app.aiVisibleMessages.isEmpty || app.aiBadLineCount > 0 {
                sessionHeader
                Divider()
            }
            messageList
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if app.agentLastAutoChange != nil {
                Divider()
                agentChangeHint
            }
            Divider()
            composer.fixedSize(horizontal: false, vertical: true)
        }
    }

    /// 在当前输入框处理快捷键，让普通 Return 与输入法组字继续走系统文本输入。
    static func handleSendShortcut(_ event: NSEvent, composerFocused: Bool, send: () -> Void) -> NSEvent? {
        guard composerFocused, event.keyCode == 36 || event.keyCode == 76,
              event.modifierFlags.intersection([.command, .option, .shift, .control]) == .command,
              let input = event.window?.firstResponder as? NSTextInputClient,
              !input.hasMarkedText() else { return event }
        if !event.isARepeat { send() }
        return nil
    }

    /// 输入框里的命令候选键盘（issue #102 第 5 条）。
    ///
    /// 有候选时 ↑↓ 选、Return 插入、Esc 收起；没候选时 Return 原样交给文本输入换行。
    /// ⌘↩ 仍然是发送，候选在不在都一样。组字期间（`hasMarkedText`）一个键都不拦，
    /// 否则拼音的候选窗会跟这个列表抢方向键与 Return。
    static func handleComposerKey(
        _ event: NSEvent,
        composerFocused: Bool,
        candidateCount: Int,
        isCommandActive: Bool,
        move: (Int) -> Void = { _ in },
        commit: () -> Void = {},
        dismiss: () -> Void = {},
        send: () -> Void = {}
    ) -> NSEvent? {
        guard composerFocused else { return event }
        // Cmd+Return 发送优先：候选开着也要能直接发出去。
        if event.keyCode == 36 || event.keyCode == 76,
           event.modifierFlags.intersection([.command, .option, .shift, .control]) == .command {
            return handleSendShortcut(event, composerFocused: true, send: send)
        }
        guard let input = event.window?.firstResponder as? NSTextInputClient,
              !input.hasMarkedText(),
              event.modifierFlags.intersection([.command, .option, .shift, .control]).isEmpty
        else { return event }

        if event.keyCode == 126, candidateCount > 0 {      // ↑
            move(-1)
            return nil
        }
        if event.keyCode == 125, candidateCount > 0 {      // ↓
            move(1)
            return nil
        }
        if event.keyCode == 53, isCommandActive {          // Esc
            dismiss()
            return nil
        }
        if event.keyCode == 36 || event.keyCode == 76, candidateCount > 0 {  // ↩ / 小键盘 Enter
            commit()
            return nil
        }
        // 没候选（包括「没有匹配的技能」）时 Return 走换行：草稿原样留着。
        return event
    }

    // MARK: - 标题

    private var sessionHeader: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(app.current?.title ?? "全局提问")
                    .font(PanelFont.control(.semibold))
                    .foregroundStyle(Tokens.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(app.current?.title ?? "全局提问")
                Spacer(minLength: 0)
                if !app.aiVisibleMessages.isEmpty {
                    Button {
                        app.clearAIConversation()
                    } label: {
                        Image(systemName: "trash")
                            .font(PanelFont.control())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清空当前会话")
                    .help("清空当前会话的上下文。写一条清空标记，随同步带走。")
                    .accessibilityIdentifier("ai-clear")
                }
            }
            HStack(spacing: 4) {
                Text(app.current == nil ? "没有选中笔记，正文上下文为空" : "\(app.aiVisibleMessages.count) 条消息")
                    .font(PanelFont.meta())
                    .foregroundStyle(Tokens.ink2)
                Spacer(minLength: 0)
                if app.aiBadLineCount > 0 {
                    Label("\(app.aiBadLineCount) 行无法解析", systemImage: "exclamationmark.triangle")
                        .font(PanelFont.meta())
                        .foregroundStyle(Tokens.ink)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    // MARK: - 消息

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if app.aiVisibleMessages.isEmpty {
                        emptyHint
                    }
                    ForEach(app.aiVisibleMessages) { message in
                        bubble(message) { id in
                            app.toggleAIExpansion(id)
                            // 展开/收起会改这一条的高度；把它的开头重新叫回视野，
                            // 收起后停在预览上、展开后从第 1 行读起（issue #102 第 4 条）。
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                                withAnimation(.easeOut(duration: 0.15)) {
                                    proxy.scrollTo(id, anchor: .top)
                                }
                            }
                        }
                        .id(message.id)
                        // 本轮工具调用排在提问后面、回答前面（issue #102 第 2 项）。
                        toolSteps(after: message.id)
                    }
                    if let error = app.aiError {
                        errorBanner(error).id(Self.errorAnchor)
                    }
                    // 正在流出来的回答：工具卡片在上，草稿在下（issue #102 第 3 条）。
                    // 只有发起这一轮的会话才显示，别的笔记看不到这篇的半截回答。
                    if let draft = app.aiStreamDraft, !draft.text.isEmpty {
                        streamDraft(draft).id(Self.streamAnchor)
                    }
                    if app.aiIsSendingHere {
                        sendingRow.id("ai-sending")
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
            }
            .onChange(of: app.aiVisibleMessages.count) { _, _ in
                scrollToBottom(proxy)
            }
            .onChange(of: app.aiIsSendingHere) { _, sending in
                if sending { scrollToBottom(proxy) }
            }
            // 每来一段就把最新的字露出来。不带动画：一段一次动画会一直抖。
            .onChange(of: app.aiStream) { _, _ in
                scrollToBottom(proxy, animated: false)
            }
            // 失败提示接在会话末尾：跳到底部，「重试」才看得到。
            .onChange(of: app.aiError) { _, error in
                guard error != nil else { return }
                withAnimation(.easeOut(duration: 0.15)) {
                    proxy.scrollTo(Self.errorAnchor, anchor: .bottom)
                }
            }
            .onAppear {
                guard app.aiError != nil else { return }
                proxy.scrollTo(Self.errorAnchor, anchor: .bottom)
            }
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool = true) {
        guard let last = app.aiVisibleMessages.last else { return }
        let anchor = app.aiIsSendingHere ? "ai-sending" : last.id
        guard animated else {
            proxy.scrollTo(anchor, anchor: .bottom)
            return
        }
        withAnimation(.easeOut(duration: 0.15)) {
            proxy.scrollTo(anchor, anchor: .bottom)
        }
    }

    /// 正在流出来的回答气泡。样式与落库后的回答一样（同一个只读渲染、同一个底色），
    /// 收尾时它被真正那条消息替换掉，观众看不出接缝。
    private func streamDraft(_ draft: AIStreamDraft) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Text("AI")
                    .font(PanelFont.meta(.semibold))
                    .foregroundStyle(Tokens.selectedInk)
                Spacer(minLength: 0)
            }
            MarkdownMessageText(text: draft.text, textRevision: draft.revision)
        }
        .padding(ChatBubbleLayout.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Tokens.selectedFill)
        )
        .accessibilityIdentifier("ai-stream-draft")
    }

    /// 本轮的「工具调用 N 步」卡片：只挂在锚点那条提问后面。
    ///
    /// 锚点对不上（换了会话、上一轮迟到的步骤）时返回空视图，不会落到别的回答上。
    @ViewBuilder
    private func toolSteps(after messageID: String) -> some View {
        let steps = app.aiToolStepsRound.steps(after: messageID)
        if !steps.isEmpty {
            AgentToolStepsView(steps: steps)
        }
    }

    private var emptyHint: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let note = app.current {
                Label(bodyContextHint(for: note), systemImage: "doc.text")
                    .font(PanelFont.control(.semibold))
                    .foregroundStyle(Tokens.ink)
                Text("选中文字可引用该段，快捷键 ⌘⇧Q。")
                    .font(PanelFont.control())
                    .foregroundStyle(Tokens.ink2)
            } else {
                Label("全局提问", systemImage: "bubble.left")
                    .font(PanelFont.control(.semibold))
                    .foregroundStyle(Tokens.ink)
                Text("当前没有选中笔记。")
                    .font(PanelFont.control())
                    .foregroundStyle(Tokens.ink2)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, Tokens.Space.xs)
        .padding(.top, Tokens.Space.xs)
    }

    private func bodyContextHint(for note: Note) -> String {
        if app.aiSettings.bodyLimit == 0 { return "正文上下文已关闭" }
        if note.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "这篇笔记没有正文" }
        return "提问时会附上正文"
    }

    @ViewBuilder
    private func bubble(_ message: AIMessage, onToggleExpansion: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Text(message.isUser ? "你" : "AI")
                    .font(PanelFont.meta(.semibold))
                    .foregroundStyle(message.isUser ? Tokens.ink2 : Tokens.selectedInk)
                Spacer(minLength: 0)
                if let model = message.model, !model.isEmpty {
                    Text(model)
                        .font(PanelFont.meta())
                        .foregroundStyle(message.isUser ? Tokens.ink2 : Tokens.ink)
                        .lineLimit(1)
                }
            }
            if message.isUser {
                // 用户提问不折：那里是自己的原话，只有一句也不该被收起。
                MarkdownMessageText(text: message.content)
            } else {
                // 落库的 AI 回答可以折；流式草稿走 `streamDraft`，永远完整显示（第 3 条）。
                CollapsibleAssistantMessage(
                    messageID: message.id,
                    text: message.content,
                    isExpanded: app.aiExpandedMessages.contains(message.id),
                    onToggle: { onToggleExpansion(message.id) }
                )
            }

            if let quote = message.quote, !quote.text.isEmpty {
                quoteRow(quote)
            }
            ForEach(Array(message.evidences.enumerated()), id: \.offset) { _, evidence in
                evidenceRow(evidence)
            }
        }
        .padding(ChatBubbleLayout.padding)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(message.isUser ? Tokens.rail : Tokens.selectedFill)
        )
    }

    private func quoteRow(_ quote: AIQuote) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            quoteHeader(quote)
            Text(quote.text)
                .font(PanelFont.label())
                .foregroundStyle(Tokens.ink2)
                .lineLimit(4)
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Tokens.rail)
        )
    }

    private func evidenceRow(_ evidence: AIEvidence) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(evidence.title.isEmpty ? evidence.url : evidence.title)
                .font(PanelFont.meta())
                .foregroundStyle(Tokens.ink)
                .lineLimit(1)
            Text(evidence.url)
                .font(PanelFont.meta())
                .foregroundStyle(Tokens.ink)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color.orange.opacity(0.09))
        )
    }

    private func errorBanner(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(PanelFont.control())
                .foregroundStyle(Tokens.ink)
                .accessibilityHidden(true)
            Text(text)
                .font(PanelFont.control())
                .foregroundStyle(Tokens.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if app.aiVisibleMessages.last?.isUser == true {
                Button("重试") { app.retryAILastQuestion() }
                    .buttonStyle(.borderless)
                    .font(PanelFont.control())
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.orange.opacity(0.12))
        )
    }

    private var sendingRow: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.mini)
            Text("正在生成…")
                .font(PanelFont.control())
                .foregroundStyle(Tokens.ink2)
            Spacer(minLength: 0)
            Button("停止") { app.cancelAIRequest() }
                .buttonStyle(.borderless)
                .font(PanelFont.control())
        }
        .padding(.vertical, 4)
    }

    // MARK: - 后台自动更新

    /// 复盘轻提示：只说改了记忆还是哪个技能，带「撤销」与关闭。
    /// 不展开内容：右栏只有 200 pt，细节在设置页的「最近变更」里看。
    private var agentChangeHint: some View {
        HStack(spacing: 5) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(PanelFont.control())
                .foregroundStyle(Tokens.ink2)
                .accessibilityHidden(true)
            Text(app.agentLastAutoChange?.noticeTitle ?? "")
                .font(PanelFont.control())
                .foregroundStyle(Tokens.ink)
                .lineLimit(2)
                .truncationMode(.middle)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let change = app.agentLastAutoChange {
                Button("撤销") { app.undoAgentChange(id: change.id) }
                    .buttonStyle(.borderless)
                    .font(PanelFont.control())
                    .help("把记忆或技能改回这次变更之前")
                    .accessibilityIdentifier("agent-change-undo")
            }
            Button {
                app.dismissAgentLastAutoChange()
            } label: {
                Image(systemName: "xmark")
                    .font(PanelFont.control())
                    .foregroundStyle(Tokens.ink2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭提示")
            .accessibilityIdentifier("agent-change-dismiss")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Tokens.selectedFill)
    }

    // MARK: - 输入区

    /// 输入区：引用与材料在上，输入框居中，动作行在框内，框外只剩一行状态与快捷键。
    ///
    /// 动作行跟输入框放进同一个描边框：矮面板里底部提示条压住框外那一行时，
    /// 「提示词 / 网页材料 / 发送」仍在框内可点，不会与提示条叠在一起。
    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let quote = app.aiQuote {
                activeQuoteCard(quote)
            }
            if !app.aiEvidences.isEmpty {
                activeEvidenceCards
            }
            if app.aiProvider == nil {
                providerHint
            }

            // 命令候选贴在最上面：列表在输入框上方，人的视线不用在框内外来回找（第 5 条）。
            if app.aiCommandQuery != nil {
                AICommandCandidateList(
                    kind: app.aiCommandQuery?.kind,
                    needle: app.aiCommandQuery?.needle ?? "",
                    candidates: app.aiCommandCandidates,
                    selected: app.aiCommandSelection,
                    onPick: { commitAICommand(id: $0.id) }
                )
            }

            composerBox
            composerFooter

            if isShowingEvidenceField {
                evidenceField
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 7)
        .padding(.bottom, 8)
    }

    /// 输入框背后的 `NSTextView`。只在输入框有焦点时取：右栏里还有只读的消息视图，
    /// 不能把它们当成输入框。
    private var composerTextView: NSTextView? {
        guard isComposerFocused else { return nil }
        return (NSApp.keyWindow ?? NSApp.mainWindow)?.firstResponder as? NSTextView
    }

    private var composerCaret: Int? { composerTextView.map { $0.selectedRange().location } }

    /// 输入法正在组字（拼音未上屏）。这时不刷候选、不拦键。
    private var isComposing: Bool {
        (composerTextView as? NSTextInputClient)?.hasMarkedText() == true
    }

    /// 选中一条候选：把规范命令词插进草稿，光标放到它后面，不发送。
    private func commitAICommand(id: String? = nil) {
        guard let caret = app.commitAICommand(id: id) else { return }
        isComposerFocused = true
        // SwiftUI 先把新草稿写回编辑框，再设光标；同步设会被这次回灌盖掉。
        DispatchQueue.main.async {
            guard let view = composerTextView,
                  (view.string as NSString).length == (app.aiInput as NSString).length
            else { return }
            view.setSelectedRange(NSRange(location: caret, length: 0))
        }
    }

    private var composerBox: some View {
        VStack(alignment: .leading, spacing: 5) {
            TextEditor(text: $app.aiInput)
                .focused($isComposerFocused)
                .background(
                    AIComposerKeyMonitor(
                        isFocused: isComposerFocused,
                        candidateCount: app.aiCommandCandidates.count,
                        isCommandActive: app.aiCommandQuery != nil,
                        move: { app.moveAICommandSelection($0) },
                        commit: { commitAICommand() },
                        dismiss: { app.dismissAICommandCandidates() },
                        send: app.sendAIQuestion
                    )
                )
                .font(PanelFont.text())
                .scrollContentBackground(.hidden)
                .frame(height: 64)
                .accessibilityIdentifier("ai-input")
                // 草稿变了、光标挪了都重算候选。组字期间不碰：拼音还没上屏。
                .onChange(of: app.aiInput) { _, _ in
                    // 没焦点时只可能被代码改草稿（常用提示词追加）：不拦也不重算，
                    // 候选在失焦那一刻已经清掉了。
                    guard isComposerFocused else { return }
                    guard !isComposing else { return app.clearAICommandCandidates() }
                    app.refreshAICommandCandidates(caret: composerCaret)
                }
                .onReceive(
                    NotificationCenter.default.publisher(for: NSTextView.didChangeSelectionNotification)
                ) { note in
                    guard let view = note.object as? NSTextView, view === composerTextView else { return }
                    guard !isComposing else { return }
                    app.refreshAICommandCandidates(caret: view.selectedRange().location)
                }
                .onChange(of: isComposerFocused) { _, focused in
                    guard focused else { return app.clearAICommandCandidates() }
                    app.refreshAICommandCandidates(caret: composerCaret)
                }

            HStack(spacing: 6) {
                promptMenu

                Button {
                    isShowingEvidenceField.toggle()
                } label: {
                    Image(systemName: "globe")
                        .font(PanelFont.control())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("网页材料")
                .help("抓一个网页作为本轮材料")
                .accessibilityIdentifier("ai-evidence-toggle")

                if app.aiEvidenceLoading {
                    ProgressView().controlSize(.mini)
                }

                Spacer(minLength: 0)

                // 只有发起这一轮的会话才给「停止」：从别的笔记点停止会停掉别人的请求。
                if app.aiIsSendingHere {
                    Button("停止") { app.cancelAIRequest() }
                        .font(PanelFont.control())
                        .controlSize(.small)
                } else {
                    Button("发送") { app.sendAIQuestion() }
                        .font(PanelFont.control(.semibold))
                        .controlSize(.small)
                        .formPrimaryAction()
                        .help("发送 ⌘↩")
                        .disabled(!app.aiCanSend)
                        .accessibilityIdentifier("ai-send")
                }
            }
        }
        .padding(6)
        .background(Tokens.rail, in: RoundedRectangle(cornerRadius: Tokens.Radius.row))
        .overlay {
            RoundedRectangle(cornerRadius: Tokens.Radius.row)
                .strokeBorder(isComposerFocused ? Tokens.accent : Tokens.hair, lineWidth: isComposerFocused ? 2 : 1)
                .allowsHitTesting(false)
        }
    }

    /// 框外一行：这一轮会带上的正文与联网状态，加发送键提示。文字可换行，不会挤掉动作。
    private var composerFooter: some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.Space.sm) {
            Text(contextSummary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Text("⌘↩ 发送")
                .fixedSize()
        }
        .font(PanelFont.meta())
        .foregroundStyle(Tokens.ink2)
    }

    /// 这一轮会带什么。读的都是现有设置，只用于说明，不参与请求。
    private var contextSummary: String {
        var parts: [String] = []
        if app.aiQuote != nil { parts.append("引用 1 段") }
        if !app.aiEvidences.isEmpty { parts.append("网页材料 \(app.aiEvidences.count) 份") }
        if app.aiSettings.bodyLimit == 0 {
            parts.append("正文未纳入")
        } else if app.current == nil {
            parts.append("全局提问")
        } else if app.current?.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true {
            parts.append("正文为空")
        } else {
            parts.append("正文已纳入")
        }
        parts.append(app.webSearchSettings.enabled ? "联网开启" : "联网关闭")
        return parts.joined(separator: " · ")
    }

    /// 引用卡片的标题行：`引用 · 标题`，长选区再跟一句「已截断到 N 字」。
    ///
    /// 为什么「已截断」要单独占一段并且 `fixedSize()`：长选区在采集时被截到证据上限，
    /// 截断标记在正文中间、卡片只看得到头几行，所以这条提示是唯一的信号；
    /// 而笔记标题往往比面板还宽，把它塞进同一串文字会被 `lineLimit(1)` 从尾巴截掉 ——
    /// 越长的选区越看不到它（issue #58 R4）。
    ///
    /// `showsSource` 只给正在用的那张卡片开（issue #66）：显式引用标 `⌘⇧Q`，
    /// 因为两种引用的存活规则不同 —— 点回正文时显式那张还在、自动那张会没。
    /// 历史气泡不开：旧会话里的引用读回来一律是显式来源，标出来只会误导读者的当时操作。
    private func quoteHeader(_ quote: AIQuote, showsSource: Bool = false) -> some View {
        HStack(spacing: 4) {
            Text("引用 · \(quote.noteTitle)")
                .lineLimit(1)
                .truncationMode(.tail)
            if showsSource, quote.source == .explicit {
                Text("· ⌘⇧Q")
                    .fixedSize()
                    .foregroundStyle(Tokens.ink2)
                    .help("⌘⇧Q 显式引用：点到正文里也不会去掉，只能点 ✕")
            }
            if quote.wasTruncated {
                Text("· 已截断到 \(AISettings.evidenceLimit) 字")
                    .fixedSize()
            }
        }
        .font(PanelFont.meta())
        .foregroundStyle(Tokens.ink)
    }

    private func activeQuoteCard(_ quote: AIQuote) -> some View {
        HStack(alignment: .top, spacing: 5) {
            Image(systemName: "text.quote")
                .font(PanelFont.control())
                .foregroundStyle(Tokens.ink)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                quoteHeader(quote, showsSource: true)
                Text(quote.text)
                    .font(PanelFont.label())
                    .foregroundStyle(Tokens.ink)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            Button {
                app.removeAIQuote()
            } label: {
                Image(systemName: "xmark")
                    .font(PanelFont.control())
                    .foregroundStyle(Tokens.ink)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("去掉引用")
            .help("去掉引用")
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Tokens.selectedFill)
        )
    }

    private var activeEvidenceCards: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(app.aiEvidences.enumerated()), id: \.offset) { index, evidence in
                HStack(alignment: .top, spacing: 5) {
                    Image(systemName: "globe")
                        .font(PanelFont.control())
                        .foregroundStyle(Tokens.ink)
                        .accessibilityHidden(true)
                    Text(evidence.title.isEmpty ? evidence.url : evidence.title)
                        .font(PanelFont.label())
                        .foregroundStyle(Tokens.ink)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Button {
                        app.removeAIEvidence(at: index)
                    } label: {
                        Image(systemName: "xmark")
                            .font(PanelFont.control())
                            .foregroundStyle(Tokens.ink)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("去掉网页材料")
                }
            }
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.orange.opacity(0.10))
        )
    }

    private var providerHint: some View {
        HStack(alignment: .top, spacing: 5) {
            Image(systemName: "sparkles")
                .font(PanelFont.control())
                .foregroundStyle(Tokens.ink2)
                .accessibilityHidden(true)
            Text("还没有可用的对话模型：\(app.aiUnavailableReason ?? "未配置")")
                .font(PanelFont.control())
                .foregroundStyle(Tokens.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Tokens.rail)
        )
    }

    private var promptMenu: some View {
        Menu {
            ForEach(app.aiSettings.prompts) { template in
                Button(template.title) { app.applyAIPrompt(template) }
            }
            Divider()
            Button("编辑常用提示词…") {
                SettingsWindowController.show(app: app, tab: .ai)
            }
        } label: {
            Label("提示词", systemImage: "text.badge.plus")
                .font(PanelFont.control())
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("选一条常用提示词，追加到输入框")
        .accessibilityIdentifier("ai-prompt-menu")
    }

    private var evidenceField: some View {
        HStack(spacing: 5) {
            TextField("https://…", text: $evidenceURL)
                .textFieldStyle(.roundedBorder)
                .font(PanelFont.label())
                .onSubmit { loadEvidence() }
            Button("抓取") { loadEvidence() }
                .font(PanelFont.control())
                .disabled(evidenceURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          || app.aiEvidenceLoading)
        }
    }

    private func loadEvidence() {
        let raw = evidenceURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        evidenceURL = ""
        isShowingEvidenceField = false
        Task { await app.addAIEvidence(url: raw) }
    }
}

/// 本轮工具调用的紧凑摘要。
///
/// 默认一行：`工具调用 3 步 · 1 步出错`；展开后一步一块，给工具名与结果开头。
/// 窄栏里不横向铺开：每步纵向堆叠，正文最多两行。
private struct AgentToolStepsView: View {
    let steps: [AgentToolResult]
    @State private var isExpanded = false

    private var errorCount: Int { steps.filter(\.isError).count }

    private var headline: String {
        let base = "工具调用 \(steps.count) 步"
        return errorCount > 0 ? base + " · \(errorCount) 步出错" : base
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(.easeOut(duration: 0.12)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "wrench.and.screwdriver")
                    Text(headline)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                }
                .font(PanelFont.meta())
                .foregroundStyle(errorCount > 0 ? Tokens.ink : Tokens.ink2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isExpanded ? "收起工具调用" : "展开工具调用")
            .accessibilityIdentifier("ai-tool-steps-toggle")

            if isExpanded {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                        stepRow(step)
                    }
                }
            }
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Tokens.rail)
        )
        .accessibilityIdentifier("ai-tool-steps")
    }

    private func stepRow(_ step: AgentToolResult) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 3) {
                if step.isError {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(PanelFont.meta())
                        .foregroundStyle(Tokens.ink)
                        .accessibilityHidden(true)
                }
                Text(Self.toolTitle(step.name))
                    .font(PanelFont.meta(.semibold))
                    .foregroundStyle(Tokens.ink)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            Text(step.summary)
                .font(PanelFont.meta())
                .foregroundStyle(Tokens.ink2)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// 工具名的中文说明。名字只存一份在 `AgentToolName`，这里只做展示映射。
    static func toolTitle(_ name: String) -> String {
        switch name {
        case AgentToolName.searchNotes: return "搜索笔记"
        case AgentToolName.readNote: return "读笔记"
        case AgentToolName.searchConversations: return "搜历史对话"
        case AgentToolName.searchWeb: return "网页检索"
        case AgentToolName.listSkills: return "列技能"
        case AgentToolName.readSkill: return "读技能"
        case AgentToolName.updateMemory: return "更新记忆"
        case AgentToolName.upsertSkill: return "写技能"
        default: return name
        }
    }
}

/// 输入框上方的 `/` 候选（issue #102 第 5 条）。
///
/// 行里给显示名、种类徽标、slug 与说明；长名字、长说明各自截断，悬停看全文。
/// 没有命中时给一行说明，不把列表整个藏起来：用户要知道「Return 是换行」。
private struct AICommandCandidateList: View {
    /// 命令词里已经打出来的种类。nil = 只打了 `/`，没有指定种类。
    let kind: AICommandCandidate.Kind?
    let needle: String
    let candidates: [AICommandCandidate]
    let selected: Int
    let onPick: (AICommandCandidate) -> Void

    /// 四条标准行的高度：再多就在列表里滚，右栏只有 302 pt 宽，不能把消息区挤没。
    /// 行高最多 3 行（名字 / 说明 2 行 / 规范写法），四条刚好不被拦腰截断。
    private static let maxHeight: CGFloat = 300

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if candidates.isEmpty {
                emptyRow
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(candidates.enumerated()), id: \.element.id) { index, candidate in
                                row(candidate, isSelected: index == selected)
                                    .id(candidate.id)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .frame(maxHeight: Self.maxHeight)
                    .onChange(of: selected) { _, next in
                        guard candidates.indices.contains(next) else { return }
                        withAnimation(.none) { proxy.scrollTo(candidates[next].id, anchor: .center) }
                    }
                }
            }
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
                .fill(Tokens.rail)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
                .strokeBorder(Tokens.hair, lineWidth: 1)
        )
        .accessibilityIdentifier("ai-command-list")
    }

    /// 列表头上写的种类。已经打出种类就写那一种；只打了 `/` 时，候选全同一种就写那一种，
    /// 混在一起或空列表就叫「命令」：加第二种候选时这里不用改。
    private var headerTitle: String {
        if let kind { return kind.badge }
        guard let first = candidates.first else { return "命令" }
        return candidates.allSatisfy { $0.kind == first.kind } ? first.kind.badge : "命令"
    }

    private var header: some View {
        HStack(spacing: 4) {
            Image(systemName: "sparkles")
                .font(PanelFont.meta())
                .foregroundStyle(Tokens.ink3)
                .accessibilityHidden(true)
            Text(headerTitle)
                .font(PanelFont.meta(.semibold))
                .foregroundStyle(Tokens.ink2)
            Spacer(minLength: 0)
            Text(candidates.isEmpty ? "↩ 换行" : "↑↓ 选择 · ↩ 插入 · Esc 收起")
                .font(PanelFont.meta())
                .foregroundStyle(Tokens.ink3)
                .lineLimit(1)
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 4)
    }

    private var emptyRow: some View {
        HStack(spacing: 4) {
            Image(systemName: "magnifyingglass")
                .font(PanelFont.meta())
                .foregroundStyle(Tokens.ink3)
                .accessibilityHidden(true)
            Text(needle.isEmpty ? "还没有已启用的技能" : "没有匹配“\(needle)”的技能")
                .font(PanelFont.control())
                .foregroundStyle(Tokens.ink2)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(needle.isEmpty
                      ? "在设置 → AI 里启用技能后，这里就能选。Return 换行。"
                      : "没有技能命中“\(needle)”。Return 换行，草稿原样留着。")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 5)
        .accessibilityIdentifier("ai-command-empty")
    }

    private func row(_ candidate: AICommandCandidate, isSelected: Bool) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: symbolName(candidate.kind))
                .font(PanelFont.control())
                .foregroundStyle(isSelected ? Tokens.selectedInk : Tokens.ink2)
                .frame(width: 14)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(candidate.title)
                        .font(PanelFont.control(.semibold))
                        .foregroundStyle(Tokens.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(candidate.kind.badge)
                        .font(PanelFont.meta())
                        .foregroundStyle(Tokens.selectedInk)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Tokens.selectedFill))
                }
                if !candidate.detail.isEmpty {
                    Text(candidate.detail)
                        .font(PanelFont.meta())
                        .foregroundStyle(Tokens.ink2)
                        .lineLimit(2)
                        .truncationMode(.tail)
                }
                Text(candidate.insertion)
                    .font(PanelFont.meta())
                    .foregroundStyle(Tokens.ink3)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isSelected ? Tokens.selectedFill : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture { onPick(candidate) }
        .help("\(candidate.title) · \(candidate.insertion)\n\(candidate.detail)")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(candidate.title)，\(candidate.insertion)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("ai-command-candidate-\(candidate.id)")
    }

    private func symbolName(_ kind: AICommandCandidate.Kind) -> String {
        switch kind {
        case .skill: return "sparkles"
        }
    }
}

private struct AIComposerKeyMonitor: NSViewRepresentable {
    let isFocused: Bool
    let candidateCount: Int
    let isCommandActive: Bool
    let move: (Int) -> Void
    let commit: () -> Void
    let dismiss: () -> Void
    let send: () -> Void

    func makeNSView(context: Context) -> MonitorView { MonitorView() }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.handle = { event in
            AIChatPanelView.handleComposerKey(
                event,
                composerFocused: isFocused,
                candidateCount: candidateCount,
                isCommandActive: isCommandActive,
                move: move,
                commit: commit,
                dismiss: dismiss,
                send: send
            )
        }
    }

    final class MonitorView: NSView {
        private var monitor: Any?
        var handle: ((NSEvent) -> NSEvent?)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            // 先于 NSTextView 处理快捷键，并只处理这个编辑框所属窗口的事件。
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window, event.window === window, let handle else { return event }
                return handle(event)
            }
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
    }
}
