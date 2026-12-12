import AppKit
import Foundation

// MARK: - AI 提问

/// `AppState` 的 AI 提问部分：会话、选区引用、发送与取消、网页证据。
///
/// 会话落 `<vault>/ai/<note-id>.jsonl`，跟着 vault 同步。
/// 所有网络请求都在 `aiTask` 里跑，点「停止」直接取消。
@MainActor
extension AppState {

    /// 当前会话的 id。没有选中笔记时用全局会话。
    var aiSessionID: String { current?.id ?? AIConversation.globalID }

    /// 会话文件读写。
    var aiStore: AIConversationStore { AIConversationStore(vaultURL: repo.vaultURL) }

    /// 界面要显示的消息（去掉清空标记）。
    var aiVisibleMessages: [AIMessage] { AIConversation.visible(aiMessages) }

    /// 当前可用的对话模型。没配就是 nil。单测走 `aiProviderOverride`，不碰 Keychain。
    var aiProvider: (config: ProviderConfig, key: String)? {
        aiProviderOverride ?? providerService.effective(.chat)
    }

    var aiUnavailableReason: String? {
        aiProvider == nil ? (providerService.unavailableReason(.chat) ?? "没有可用的对话模型") : nil
    }

    private var aiQuestionText: String { aiInput.trimmingCharacters(in: .whitespacesAndNewlines) }

    // MARK: - 这一轮的状态（issue #102 第 3 条）

    /// 有没有请求在跑（任何会话）。发送互斥、清空会话的判定读它。
    var aiIsSending: Bool { aiStream != nil }

    /// 在跑的请求是不是当前这篇发起的。
    ///
    /// 界面按它决定显示「正在生成」与「停止」：切到别的笔记时，那些控件不属于当前会话，
    /// 显示出来会让人以为这篇在生成（也不能从别的笔记把别人的请求停掉）。
    var aiIsSendingHere: Bool { aiStream?.sessionID == aiSessionID }

    /// 当前会话的流式草稿。别的会话的草稿不拿出来。
    var aiStreamDraft: AIStreamDraft? { aiIsSendingHere ? aiStream : nil }

    /// 当前会话上次失败的原因。别的会话的失败不显示。
    var aiError: String? { aiErrors[aiSessionID] }

    /// 记 / 清一条失败原因。默认记在当前会话上；请求收尾时按发起它的会话记。
    func setAIError(_ message: String?, sessionID: String? = nil) {
        let id = sessionID ?? aiSessionID
        aiErrors[id] = message
    }

    var aiCanSend: Bool { !aiIsSending && !aiQuestionText.isEmpty && aiProvider != nil }

    /// 右栏当前页签。
    var aiPanel: AISettings.PanelTab { aiSettings.panel }

    // MARK: - 读取会话

    /// 从 vault 读当前会话。切换笔记时调用。
    func loadAIConversation() {
        let loaded = aiStore.load(noteID: aiSessionID)
        aiMessages = loaded.messages
        aiBadLineCount = loaded.badLines
        aiQuote = nil
        aiEvidences = []
        pruneAIExpansions()
    }

    /// 展开 / 收起一条 AI 回答（issue #102 第 4 条）。按消息 id 切换，一条不影响另一条。
    func toggleAIExpansion(_ messageID: String) {
        if aiExpandedMessages.contains(messageID) {
            aiExpandedMessages.remove(messageID)
        } else {
            aiExpandedMessages.insert(messageID)
        }
    }

    /// 会话换掉后丢掉对不上的展开记录，避免切笔记或清空后凭空展开别的消息。
    private func pruneAIExpansions() {
        let live = Set(aiMessages.map(\.id))
        guard aiExpandedMessages != aiExpandedMessages.intersection(live) else { return }
        aiExpandedMessages.formIntersection(live)
    }

    /// 手动刷新（同步完成后、换 vault 后）。
    func reloadAIConversation() {
        guard !aiIsSending else { return }
        loadAIConversation()
    }

    // MARK: - 设置

    func updateAISettings(_ settings: AISettings) {
        aiSettings = settings.repaired()
        aiSettings.save()
    }

    func setAIPanel(_ tab: AISettings.PanelTab) {
        guard aiSettings.panel != tab else { return }
        var settings = aiSettings
        settings.panelTab = tab.rawValue
        updateAISettings(settings)
    }

    /// 恢复默认提示词：内置项还原，自定义项清空。
    func resetAIPrompts() {
        updateAISettings(AISettings.resetPrompts(aiSettings))
        notify("提示词已恢复默认。", level: .success)
    }

    /// 选中一条常用提示词：追加到输入框末尾，不清掉已经写的内容。
    func applyAIPrompt(_ template: AIPromptTemplate) {
        let body = template.body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        let existing = aiInput.trimmingCharacters(in: .whitespacesAndNewlines)
        aiInput = existing.isEmpty ? body : existing + "\n" + body
    }

    // MARK: - 输入框里的 `/` 命令（issue #102 第 5 条）

    /// 光标处重新算候选。
    ///
    /// `caret` 是 UTF-16 插入点（`NSTextView.selectedRange().location`），nil 按草稿末尾算。
    /// 候选直接读 `agent/skills/`，与设置页那份镜像无关：文件才是真相，
    /// 在设置页之外新建/停用的技能也不该落后一拍。
    func refreshAICommandCandidates(caret: Int? = nil) {
        // 刚插入或刚按过 Esc：草稿没再变过就不再弹。改一个字就对不上，下一次筛选照常。
        if let suppressed = aiCommandSuppressedText {
            if suppressed == aiInput {
                resetAICommandCandidates()
                return
            }
            aiCommandSuppressedText = nil
        }
        let text = aiInput as NSString
        let at = min(max(caret ?? text.length, 0), text.length)
        guard let query = AIComposerCommands.activeQuery(in: aiInput, caret: at) else {
            resetAICommandCandidates()
            return
        }
        let list = AIComposerCommands.candidates(
            skills: agentKnowledgeStore.enabledSkills(),
            needle: query.needle
        )
        aiCommandQuery = query
        aiCommandCandidates = list
        aiCommandSelection = list.isEmpty ? 0 : min(aiCommandSelection, list.count - 1)
    }

    /// 上下键在候选里循环。没有候选时不动，键留给文本输入。
    func moveAICommandSelection(_ delta: Int) {
        guard !aiCommandCandidates.isEmpty else { return }
        let count = aiCommandCandidates.count
        aiCommandSelection = ((aiCommandSelection + delta) % count + count) % count
    }

    /// 把选中的候选换成规范写法 `/skill:<slug>` 插进草稿，返回插入后的光标位置。
    ///
    /// 只改草稿，不发请求：用户还得自己按 ⌘↩。`id` 给鼠标点选那一条用，
    /// 键盘 Return 不传，就用当前高亮项。
    @discardableResult
    func commitAICommand(id: String? = nil) -> Int? {
        guard let query = aiCommandQuery else { return nil }
        let index = id.flatMap { wanted in aiCommandCandidates.firstIndex { $0.id == wanted } }
            ?? aiCommandSelection
        guard aiCommandCandidates.indices.contains(index) else { return nil }
        let ns = aiInput as NSString
        guard query.range.location != NSNotFound, NSMaxRange(query.range) <= ns.length else { return nil }
        let candidate = aiCommandCandidates[index]
        aiInput = ns.replacingCharacters(in: query.range, with: candidate.insertion)
        aiCommandSuppressedText = aiInput
        let caret = query.range.location + (candidate.insertion as NSString).length
        resetAICommandCandidates()
        return caret
    }

    /// Esc：收起候选，直到草稿再改一个字。
    func dismissAICommandCandidates() {
        aiCommandSuppressedText = aiInput
        resetAICommandCandidates()
    }

    /// 离开输入框、正在组字、或已经发送：清干净，连“抑制”一起清。
    func clearAICommandCandidates() {
        aiCommandSuppressedText = nil
        resetAICommandCandidates()
    }

    private func resetAICommandCandidates() {
        aiCommandQuery = nil
        aiCommandCandidates = []
        aiCommandSelection = 0
    }

    // MARK: - 网页检索

    /// 设置页那条探测用的固定查询词。固定才能对比「是通道变了，还是词变了」。
    static let webSearchProbeQuery = "macOS 笔记应用"

    /// 保存网页检索设置。与其它设置页一样：先 `repaired()`，再立即写 UserDefaults。
    func updateWebSearchSettings(_ settings: WebSearchSettings) {
        webSearchSettings = settings.repaired()
        webSearchSettings.save()
    }

    /// 按当前设置造一个检索通道。超时取设置值；`webSearchTransport` 有值就用它（单测零网络）。
    func makeWebSearchClient() -> WebSearchClient {
        var client = WebSearchClient(timeout: TimeInterval(webSearchSettings.timeoutSeconds))
        if let webSearchTransport { client.transport = webSearchTransport }
        return client
    }

    /// 这一轮的对话工具表。网页检索关掉就完全没有 `search_web`（模型看不到这条通道）。
    func conversationToolbox() -> AgentToolbox {
        let settings = webSearchSettings
        return AgentTools(
            knowledge: agentKnowledgeStore,
            notes: AgentNoteSource(repo: repo, conversations: aiStore),
            webSearch: settings.enabled ? makeWebSearchClient() : nil,
            webSearchResults: settings.maxResults
        ).conversationToolbox()
    }

    /// 用固定查询词真检索一次，结果就地显示在设置页。
    ///
    /// 不看总开关：通道通不通与「让不让模型用」是两件事，先试再开也是正常次序。
    func probeWebSearch() async {
        guard webSearchProbe != .running else { return }
        webSearchProbe = .running
        switch await makeWebSearchClient().search(
            query: Self.webSearchProbeQuery,
            numResults: webSearchSettings.maxResults
        ) {
        case .success(let response):
            webSearchProbe = .success(provider: response.provider, results: response.results)
        case .failure(.allProvidersFailed(let failures)):
            webSearchProbe = .failure(failures)
        case .failure:
            // 固定查询词不为空，剩下的只有取消：回空闲，不留半截结果。
            webSearchProbe = .idle
        }
    }

    // MARK: - 引用

    /// 把编辑器里选中的一段存成引用。剪藏阅读器、笔记、日记都走这里。
    @discardableResult
    func captureQuoteFromEditor() -> Bool {
        guard let note = current else {
            notify("先选一条笔记，再在正文里选中一段。", level: .warning)
            return false
        }
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
              let textView = Self.editorTextView(in: window.contentView!, matching: note.body)
        else {
            notify("没找到编辑区。", level: .warning)
            return false
        }
        let range = textView.selectedRange()
        guard range.length > 0 else {
            notify("先在正文里选中一段文字。", level: .warning)
            return false
        }
        let full = textView.string as NSString
        guard NSMaxRange(range) <= full.length else { return false }
        let text = full.substring(with: range)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            notify("选中的是空白。", level: .warning)
            return false
        }
        aiQuote = AIQuote(noteID: note.id, noteTitle: note.title, text: text, source: .explicit)
        requestReferencePanel(.ai)
        notify("已把选中的 \(text.count) 字带到提问里。", level: .success)
        return true
    }

    func removeAIQuote() {
        aiQuote = nil
    }

    /// 编辑器里选中一段就自动带上，不用再按 `⌘⇧Q`（issue #58 R4）。
    ///
    /// 三条规则：
    /// - 只覆盖自动引用：报上来的文字非空就换成这一段（来源记 `.selection`）。
    /// - 选区没了就清掉：`selection` 为 `nil`（或只有空白）就是「取消选中」——
    ///   点别处、按方向键让选区塌陷都走这里（`QuoteSelection.Change.cleared`，issue #66）。
    ///   清的前提是当前这条是自动引用：显式引用（`⌘⇧Q`、从历史会话恢复）留着，
    ///   在正文里点一下不是「不要这段引用了」，见 `clearAutoQuote`。
    /// - 长度按会话证据上限（`AISettings.evidenceLimit`）截断：会话要随 vault 同步，
    ///   一条引用把整个选区塞进去会把 `ai/*.jsonl` 撞到 200 KB 的闸上。
    ///   截断用的就是发请求时同一个 `truncateEvidence`，不另造数字。
    /// - 同一个选区重复报（拖选回来）不再发一次 `@Published`，右栏不重画。
    @discardableResult
    func captureAutoQuote(_ selection: String?) -> Bool {
        let trimmed = (selection ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return clearAutoQuote() }
        guard let note = current else { return false }
        let quote = AIQuote(
            noteID: note.id,
            noteTitle: note.title,
            text: AIContextBuilder.truncateEvidence(trimmed),
            source: .selection
        )
        guard aiQuote != quote else { return false }
        aiQuote = quote
        return true
    }

    /// 选区消失：只清自动引用（issue #66）。
    ///
    /// 显式引用不动：用户按过 `⌘⇧Q`，或者这条是从历史会话里读回来的，
    /// 在正文里点一下、按个方向键都不是「不要这段引用了」，只能手动移除。
    @discardableResult
    func clearAutoQuote() -> Bool {
        guard aiQuote?.source == .selection else { return false }
        aiQuote = nil
        return true
    }

    /// AI 会话里点 `[[标题]]`（issue #58 R3）。
    ///
    /// 已存在的目标直接走编辑器里同一条跳转链路（`openTitle` → `select` → `loadNote`）。
    /// 悬空目标不建笔记：在这里点一下就把一篇笔记创建出来太突然，只给状态条提示。
    /// （渲染态已经用悬空配色区分了，所以「不跳转 + 提示」不会让人误以为是应用卡了。）
    func openWikiLinkFromConversation(_ title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard resolvedKeys.contains(TextNormalizer.key(trimmed)) else {
            notify("还没有《\(trimmed)》这篇笔记。", level: .warning)
            return
        }
        openTitle(trimmed)
    }

    // MARK: - 网页证据

    /// 抓一个网页作为本轮材料。只支持 http / https，上限 5 MB。
    func addAIEvidence(url raw: String) async {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        aiEvidenceLoading = true
        setAIError(nil)
        defer { aiEvidenceLoading = false }

        switch await ClipFetchService.fetch(raw: trimmed, timeout: clipSettings.fetchTimeout) {
        case .failure(let error):
            setAIError("抓取失败：\(error.localizedDescription)")
        case .success(let page):
            do {
                let draft = try ClipIngest.draft(fromPage: page)
                let evidence = AIEvidence(
                    url: draft.url.isEmpty ? trimmed : draft.url,
                    title: draft.sourceTitle,
                    text: draft.body
                )
                guard !evidence.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    setAIError("这个网页没有可用的正文。")
                    return
                }
                aiEvidences.append(evidence)
                setAIPanel(.ai)
            } catch {
                setAIError("正文抽取失败：\(error.localizedDescription)")
            }
        }
    }

    func removeAIEvidence(at index: Int) {
        guard aiEvidences.indices.contains(index) else { return }
        aiEvidences.remove(at: index)
    }

    // MARK: - 发送

    /// 发送当前输入框里的提问。
    func sendAIQuestion() {
        guard aiCanSend else { return }
        let text = aiQuestionText
        // 先把本轮材料取出来，再清输入框与证据卡片。
        let evidences = aiEvidences
        let quote = aiQuote
        aiInput = ""
        aiEvidences = []
        clearAICommandCandidates()
        startAIRequest(text: text, quote: quote, evidences: evidences, appendUser: true)
    }

    /// 重发上一条提问：不再追加一条新的用户消息。
    func retryAILastQuestion() {
        guard !aiIsSending, aiProvider != nil else { return }
        guard let last = aiVisibleMessages.last, last.isUser else { return }
        startAIRequest(
            text: last.content,
            quote: last.quote,
            evidences: last.evidences,
            appendUser: false
        )
    }

    /// 点「停止」：取消在跑的请求。已经存进会话的用户提问保留，写了一半的回答丢弃。
    func cancelAIRequest() {
        aiTask?.cancel()
        aiTask = nil
        // 草稿整体扔掉：半截回答不进会话，也不留在气泡里。轮次标识一起清掉，
        // 已经排到主线程的迟到增量认不出这一轮，自然被丢掉。
        aiStream = nil
        notify("已停止生成。", level: .success)
    }

    /// 起一个请求任务。取消就走 `aiTask.cancel()`。
    ///
    /// 会话、上下文与轮次都**在这一刻**定下来：请求跑起来之后切到别的笔记，
    /// 它仍然写回发起它的那条会话，用的也是那篇的正文。
    private func startAIRequest(
        text: String,
        quote: AIQuote?,
        evidences: [AIEvidence],
        appendUser: Bool
    ) {
        // 上下文必须取已保存的正文，否则会漏掉刚敲的字。放在这里（同步）取，
        // 而不是等任务起来再取：那时用户可能已经切到别的笔记了。
        flushPendingSave()
        let sessionID = aiSessionID
        let noteTitle = current?.title ?? ""
        let noteBody = current?.body ?? ""

        // 工具步骤只属于这一轮：不清掉的话上一轮的「搜了 3 次」会接着显示。
        // 重试没有新提问，步骤仍挂在原来那条后面；新提问的锚点等写进会话再补。
        aiToolStepsRound.begin(anchorID: appendUser ? nil : aiVisibleMessages.last(where: \.isUser)?.id)
        let round = aiToolStepsRound.id
        aiTask?.cancel()
        aiStream = AIStreamDraft(sessionID: sessionID, round: round)
        setAIError(nil, sessionID: sessionID)
        aiTask = Task { [weak self] in
            await self?.executeAIRequest(
                text: text, quote: quote, evidences: evidences, appendUser: appendUser,
                sessionID: sessionID, noteTitle: noteTitle, noteBody: noteBody, round: round
            )
        }
    }

    /// 真正发请求。先用已有历史拼上下文，成功后把回答追加进会话。
    ///
    /// 开了 Agent 就走带工具的多轮循环（`AgentLoop`）；关掉就走原来的一问一答：
    /// 只带系统提示词、正文与本轮提问，不注入记忆与技能。两条路都走流式，
    /// 增量写进 `aiStream`，界面才看得到「一个字一个字出来」（issue #102 第 3 条）。
    private func executeAIRequest(
        text: String,
        quote: AIQuote?,
        evidences: [AIEvidence],
        appendUser: Bool,
        sessionID: String,
        noteTitle: String,
        noteBody: String,
        round: UUID
    ) async {
        guard let provider = aiProvider else {
            setAIError(aiUnavailableReason, sessionID: sessionID)
            clearStream(round: round)
            return
        }

        var history = aiVisibleMessages
        if sessionID != aiSessionID {
            // 切走之后才轮到这个任务起来：历史要从发起它的那条会话读。
            history = AIConversation.visible(aiStore.load(noteID: sessionID).messages)
        }
        if appendUser {
            let message = AIMessage(
                id: UUID().uuidString, at: AIMessage.now(),
                role: AIMessage.roleUser, content: text, quote: quote, evidences: evidences
            )
            _ = try? aiStore.append(message, noteID: sessionID)
            history = AIConversation.visible(aiStore.load(noteID: sessionID).messages)
                .filter { $0.id != message.id }
            // 本轮的步骤就挂在这条提问后面（issue #102 第 2 项）。
            aiToolStepsRound.anchor(message.id, round: round)
            loadConversationFromDisk(sessionID: sessionID)
        }

        let agentEnabled = aiSettings.agentEnabled
        var request = AIContextRequest(
            systemPrompt: aiSettings.systemPrompt,
            noteTitle: noteTitle,
            noteBody: noteBody,
            quote: quote,
            evidences: evidences,
            history: history,
            question: text,
            bodyLimit: aiSettings.bodyLimit,
            historyRounds: aiSettings.historyRounds
        )
        // 输入框里的 `/skill:<slug>`：应用自己把技能全文读出来带进这一轮，
        // 不靠模型再决定要不要 `read_skill`。重试走同一条路：正文里还留着命令词。
        // 停用或删掉的技能解不出来，命令词原样留在正文里，不阻断发送。
        request.agentCommandSkills = AIComposerCommands.resolvedSkills(
            in: text,
            skills: agentKnowledgeStore.enabledSkills()
        )
        if agentEnabled {
            // 记忆与技能索引进系统提示词；技能全文靠 `read_skill` 按需取，不占提示词。
            let store = agentKnowledgeStore
            request.agentMemory = store.loadMemory()
            request.agentSkillsSummary = store.skillsSummary()
        }

        let result: Result<String, LLMError>
        if agentEnabled {
            result = await runAgentTurn(
                request: request, config: provider.config, key: provider.key,
                sessionID: sessionID, round: round
            )
        } else {
            result = await ChatClient.completeStreaming(
                config: provider.config,
                key: provider.key,
                messages: AIContextBuilder.build(request),
                maxTokens: 1600,
                temperature: 0.3,
                transport: aiStreamTransport ?? .urlSession,
                onText: { [weak self] piece in
                    Task { @MainActor in
                        self?.receiveStream(.text(piece), sessionID: sessionID, round: round)
                    }
                }
            )
        }

        // 被取消时不写盘，但把已经存进去的用户提问重新读回来。
        if Task.isCancelled {
            clearStream(round: round)
            loadConversationFromDisk(sessionID: sessionID)
            return
        }
        finishAIRequest(result, sessionID: sessionID, round: round, config: provider.config, question: text)
    }

    /// 带工具的一轮对话。每步工具结果实时刷到 `aiToolStepsRound`，右栏才看得到用了什么；
    /// 模型每流出一段正文就刷进草稿，正文与工具卡片才按先后出现。
    private func runAgentTurn(
        request: AIContextRequest,
        config: ProviderConfig,
        key: String,
        sessionID: String,
        round: UUID
    ) async -> Result<String, LLMError> {
        let toolbox = conversationToolbox()
        // 系统提示、上下文、历史与本轮提问都已由 `build` 拼好，这里只换消息类型。
        let messages = AIContextBuilder.build(request).map(AgentChatMessage.init)
        let transport = aiStreamTransport ?? .urlSession
        let loop = AgentLoop(
            messages: messages,
            toolbox: toolbox,
            onStep: { [weak self] step in
                // 步骤要回到主线程上发 `@Published`；一句回合里的几步按顺序入队。
                // 已经点停止 / 换了新一轮就不记：那是上一轮的事了。
                Task { @MainActor in
                    guard let self, self.aiIsSending else { return }
                    self.aiToolStepsRound.append(step, round: round)
                }
            },
            call: { messages, tools in
                await ChatClient.completeAgentStreaming(
                    config: config, key: key, messages: messages, tools: tools,
                    maxTokens: 1600, temperature: 0.3,
                    transport: transport,
                    onEvent: { [weak self] event in
                        Task { @MainActor in
                            self?.receiveStream(event, sessionID: sessionID, round: round)
                        }
                    }
                )
            }
        )
        switch await loop.run() {
        case .failure(let error): return .failure(error)
        case .success(let outcome): return .success(outcome.content)
        }
    }

    /// 收一段流式增量。会话或轮次对不上就丢掉：上一轮迟到的增量不能改到新一轮的文字。
    private func receiveStream(_ event: ChatStreamEvent, sessionID: String, round: UUID) {
        guard var draft = aiStream, draft.sessionID == sessionID else { return }
        guard draft.apply(event, round: round) else { return }
        aiStream = draft
    }

    /// 只清这一轮的草稿。新一轮已经开始时不动它。
    private func clearStream(round: UUID) {
        guard aiStream?.round == round else { return }
        aiStream = nil
    }

    /// 收尾。成功才写会话，而且写进发起这一轮的会话——用户已经切走也照写。
    /// 界面状态只在「当前看的就是这条会话」时改：别的笔记不显示这篇的回答、失败与引用清理。
    private func finishAIRequest(
        _ result: Result<String, LLMError>,
        sessionID: String,
        round: UUID,
        config: ProviderConfig,
        question: String
    ) {
        clearStream(round: round)
        aiTask = nil
        let isCurrent = sessionID == aiSessionID

        switch result {
        case .failure(let error):
            setAIError(error.message, sessionID: sessionID)
            loadConversationFromDisk(sessionID: sessionID)
        case .success(let text):
            let answer = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !answer.isEmpty else {
                setAIError("模型没有返回正文。", sessionID: sessionID)
                loadConversationFromDisk(sessionID: sessionID)
                return
            }
            let message = AIMessage(
                id: UUID().uuidString, at: AIMessage.now(), role: AIMessage.roleAssistant,
                content: answer, model: config.chatModel
            )
            // 只写一次：草稿从不落盘，这里落的就是这一轮唯一的回答。
            _ = try? aiStore.append(message, noteID: sessionID)
            setAIError(nil, sessionID: sessionID)
            loadConversationFromDisk(sessionID: sessionID)
            if isCurrent { aiQuote = nil }
            scheduleAgentReview(question: question, answer: answer)
        }
    }

    /// 只刷新从磁盘读到的东西，不动本轮引用。
    private func loadConversationFromDisk(sessionID: String) {
        guard sessionID == aiSessionID else { return }
        let loaded = aiStore.load(noteID: sessionID)
        aiMessages = loaded.messages
        aiBadLineCount = loaded.badLines
        pruneAIExpansions()
    }

    // MARK: - 记忆与技能（Agent）

    /// 记忆与技能的读写入口。真相是 `<vault>/agent/` 下的文件，这里的发布状态只是它的镜像。
    var agentKnowledgeStore: AgentKnowledgeStore { AgentKnowledgeStore(vaultURL: repo.vaultURL) }

    /// 设置页列多少条变更。历史本身不设上限，界面只读一屏。
    static let agentChangeListLimit = 30

    /// 从磁盘重新读记忆、技能与最近变更。
    func reloadAgentKnowledge() {
        let store = agentKnowledgeStore
        // 只去掉首尾空白：编辑器里多一屏空行没有用，而中间的空行是用户自己排的。
        agentMemoryText = store.loadMemory().trimmingCharacters(in: .whitespacesAndNewlines)
        agentSkills = store.skills()
        agentChanges = store.listChanges(limit: Self.agentChangeListLimit)
    }

    /// 手动保存记忆。整篇覆盖；超上限时报错不截断（截掉的是用户画像）。
    func saveAgentMemory(_ text: String) {
        do {
            try agentKnowledgeStore.updateMemory(text, reason: "手动编辑记忆")
            reloadAgentKnowledge()
            notify("记忆已保存。", level: .success)
        } catch {
            notify("记忆没保存：\(error.localizedDescription)", level: .error)
        }
    }

    /// 启用 / 禁用技能。禁用只是不进提示词与技能索引，文件与服务频次都留着。
    func toggleAgentSkill(slug: String) {
        let store = agentKnowledgeStore
        guard let skill = store.skill(slug: slug) else {
            notify("没有技能 \(slug)", level: .warning)
            return
        }
        do {
            try store.upsertSkill(
                slug: skill.slug,
                name: skill.name,
                description: skill.description,
                body: skill.body,
                enabled: !skill.enabled,
                reason: skill.enabled ? "手动禁用技能" : "手动启用技能"
            )
            reloadAgentKnowledge()
            notify(skill.enabled ? "已禁用技能 \(slug)。" : "已启用技能 \(slug)。", level: .success)
        } catch {
            notify("技能没改：\(error.localizedDescription)", level: .error)
        }
    }

    /// 删除技能。文件删掉，快照还在，撤销能原样写回。
    func deleteAgentSkill(slug: String) {
        do {
            try agentKnowledgeStore.deleteSkill(slug: slug, reason: "手动删除技能")
            reloadAgentKnowledge()
            notify("已删除技能 \(slug)。", level: .success)
        } catch {
            notify("技能没删：\(error.localizedDescription)", level: .error)
        }
    }

    /// 撤销一条变更：记忆或技能文件回到那次之前。撤销本身不删那条记录。
    func undoAgentChange(id: String) {
        do {
            try agentKnowledgeStore.undoChange(id: id)
            reloadAgentKnowledge()
            if agentLastAutoChange?.id == id { agentLastAutoChange = nil }
            notify("已撤销那次变更。", level: .success)
        } catch {
            notify("撤销失败：\(error.localizedDescription)", level: .error)
        }
    }

    // MARK: - 后台复盘

    /// 本轮对话成功后安排一次后台复盘。
    ///
    /// 测试进程不跑：复盘要真调模型，单测走 `runBackgroundReview(summary:caller:)` 注入假实现。
    private func scheduleAgentReview(question: String, answer: String) {
        guard aiSettings.agentEnabled, aiSettings.agentAutoReview else { return }
        #if DEBUG
        if TestEnvironment.isRunningTests() { return }
        #endif
        let summary = "用户问：\(question)\n\n你的回答：\(answer)"
        aiReviewTask?.cancel()
        aiReviewTask = Task { [weak self] in
            await self?.runBackgroundReview(summary: summary)
        }
    }

    /// 跑一次复盘。有新写入就刷新记忆 / 技能，并把最后一条变更挂到右栏轻提示上。
    ///
    /// `caller` 缺省走真实模型；单测注入假实现，零网络。
    func runBackgroundReview(summary: String, caller: AgentLoop.LLMCaller? = nil) async {
        let store = agentKnowledgeStore
        let call: AgentLoop.LLMCaller
        if let caller {
            call = caller
        } else {
            guard let provider = aiProvider else { return }
            call = { messages, tools in
                await ChatClient.completeAgent(
                    config: provider.config, key: provider.key, messages: messages,
                    tools: tools, maxTokens: 800, temperature: 0.2
                )
            }
        }

        let review = AgentBackgroundReview(knowledge: store, call: call)
        guard case .success(let outcome) = await review.run(summary: summary) else { return }
        guard !outcome.changes.isEmpty else { return }
        reloadAgentKnowledge()
        // 历史按时间倒序；取 `at` 最大的一条，即这次真正最后落盘的那一条。
        agentLastAutoChange = outcome.changes.max { $0.at < $1.at }
    }

    /// 关掉右栏的「已自动更新」轻提示。不影响文件，也不影响变更记录。
    func dismissAgentLastAutoChange() {
        agentLastAutoChange = nil
    }

    // MARK: - 清空

    /// 清空当前会话：写一条清空标记，不删文件。
    func clearAIConversation() {
        guard !aiIsSending else {
            notify("先生成结束或点停止，再清空。", level: .warning)
            return
        }
        do {
            aiMessages = try aiStore.clear(noteID: aiSessionID)
            aiQuote = nil
            aiEvidences = []
            pruneAIExpansions()
            setAIError(nil)
            notify("已清空当前会话的上下文。", level: .success)
        } catch {
            notify("清空失败：\(error.localizedDescription)", level: .error)
        }
    }
}
