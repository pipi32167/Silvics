import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 新建剪藏。三态：输入 → 抓取/抽取/整理 → 预览。
///
/// URL、粘贴正文、文件三个入口。整理失败不阻塞保存：正文先落库，标「待整理」。
struct NewClipSheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss

    private enum Phase: Equatable {
        case input
        case working(String)
        case preview
    }

    private enum Field: Hashable { case address, pastedTitle, pastedBody, previewTitle, summary }

    @FocusState private var focusedField: Field?
    @State private var phase: Phase = .input
    @State private var urlText: String = ""
    @State private var isPasteMode = false
    @State private var pastedBody: String = ""
    @State private var pastedTitle: String = ""
    @State private var pickedFile: URL?
    @State private var draft: ClipDraft?
    @State private var warnings: [String] = []
    @State private var errorText: String?
    @State private var duplicateHint: String?
    @State private var previewTitle: String = ""
    @State private var previewSummary: String = ""
    @State private var previewTags: [String] = []
    @State private var tagInput: String = ""
    @State private var isSaving = false
    /// 扫描件、加密件改成粘贴后显示的提示。
    @State private var fallbackNote: String?
    /// 正在往上拖东西。
    @State private var isDropTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, Tokens.Space.xl)
                .padding(.vertical, Tokens.Space.lg)
            Divider()
            // 只有中间这块滚：footer 挂在底边，内容再多、面板再矮也不会把它挤出去。
            // 反过来（整块 VStack 一起排）不行：
            // 内容超出固定高度时 VStack 不压缩，只是居中溢出，最后一行（footer）被窗口裁掉。
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 14) {
                    content
                }
                .disabled(isSaving)
                .padding(Tokens.Space.xl)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            footer
                .padding(.horizontal, Tokens.Space.xl)
                .padding(.vertical, Tokens.Space.md)
        }
        .frame(width: 620)
        .background(Tokens.panel)
        // 高度可以缩到 260，但不超过 `panelHeight`：内容多了在 ScrollView 里滚，
        // 窗口变矮则跟着缩，footer 始终在可视区内。
        .frame(minHeight: 260, idealHeight: panelHeight, maxHeight: panelHeight)
        .overlay(
            RoundedRectangle(cornerRadius: Tokens.Radius.panel, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(isDropTargeted ? 0.8 : 0), lineWidth: 2)
        )
        // 拖拽落点覆盖整个面板：提示写的是「拖到这里」，落在任何位置都该生效。
        .onDrop(of: [.fileURL, .url, .plainText], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers)
        }
        .interactiveDismissDisabled(phase == .preview)
        .onExitCommand {
            if phase == .preview {
                if !isSaving { returnToInput() }
            } else {
                dismiss()
            }
        }
        .onAppear {
            #if DEBUG
            applyDebugStateIfRequested()
            #endif
            if let text = NSPasteboard.general.string(forType: .string),
               ClipURL.normalized(text) != nil, urlText.isEmpty {
                urlText = text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
    }

    /// 面板的目标高度。内容再多也不会把它撑高（超出部分在内容区里滚）。
    private var panelHeight: CGFloat { phase == .input ? 420 : 560 }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .input: inputForm
        case .working(let step): workingView(step)
        case .preview: previewForm
        }
    }

    #if DEBUG
    /// `SILVICS_CLIP_PASTE` 的值：是存在的文件就读它，否则当纯文本。
    private func pasteSource(_ raw: String) -> String {
        let path = (raw as NSString).expandingTildeInPath
        if let text = try? String(contentsOfFile: path, encoding: .utf8) { return text }
        return raw
    }

    /// 仅取证：把面板直接放在预览、错误或 PDF 流程里，用来截稳定图。
    /// 走的是和真实流程一样的 `presentPreview` / `ingestFile` / 错误文案，不伪造界面。
    private func applyDebugStateIfRequested() {
        let env = ProcessInfo.processInfo.environment
        // `SILVICS_CLIP_FILE=<路径>`：直接跑真实的文件导入，PDF 取证都走这条。
        if let path = env["SILVICS_CLIP_FILE"], !path.isEmpty {
            let url = URL(fileURLWithPath: path)
            pickedFile = url
            isPasteMode = false
            Task { await ingestFile() }
            return
        }
        // `SILVICS_CLIP_URL=<地址>`：走真实抓取，用来验证「网址直连 PDF」。
        if let raw = env["SILVICS_CLIP_URL"], !raw.isEmpty {
            urlText = raw
            isPasteMode = false
            Task { await ingestURL() }
            return
        }
        // `SILVICS_CLIP_PASTE=<文件路径或纯文本>`：填进「粘贴正文」，用来截长正文与图片落盘。
        // 配 `SILVICS_CLIP_AUTOSAVE=1` 时再走一遍真实的 `ingestPaste` → `save`，
        // 截图里看到的就是真实保存的结果，不是伪造的界面状态。
        if let raw = env["SILVICS_CLIP_PASTE"], !raw.isEmpty {
            isPasteMode = true
            pastedBody = pasteSource(raw)
            if env["SILVICS_CLIP_AUTOSAVE"] == "1" {
                Task {
                    await ingestPaste()
                    await save(useAI: false)
                }
            }
            return
        }
        if let mode = env["SILVICS_CLIP_STATE"] {
            switch mode {
            case "preview":
                var value = ClipDraft(
                    url: "https://sspai.com/post/example",
                    title: "写作工具如何影响写作频率",
                    sourceTitle: "写作工具如何影响写作频率",
                    site: "少数派",
                    author: "张三",
                    published: "2026-11-20",
                    body: String(repeating: "工具的手感决定写作频率。启动慢、光标跳、预览延迟，都会让人少写一段。\n\n", count: 4)
                )
                value.summary = "工具的手感直接决定写作频率。启动慢、光标跳、预览延迟都会让人少写一段；输入即渲染、没有保存按钮的工具更让人愿意随手记。这不是审美问题，是摩擦成本问题。"
                value.tags = ["学习方法", "笔记方法"]
                presentPreview(value)
            case "error":
                errorText = ClipFetchError.http(403).errorDescription
            case "pdf-scanned":
                errorText = ClipPDFImport.PDFError.scanned(0).errorDescription
            case "pdf-encrypted":
                errorText = ClipPDFImport.PDFError.encrypted.errorDescription
            default:
                break
            }
        }
    }
    #endif

    // MARK: - 顶部

    private var header: some View {
        Text(phase == .preview ? "检查剪藏" : "新建剪藏")
            .font(FormTypography.title)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: - 输入

    private var inputForm: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.lg) {
            Picker("导入方式", selection: Binding(get: { isPasteMode }, set: selectPasteMode)) {
                Text("网址").tag(false)
                Text("粘贴正文").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if isPasteMode {
                VStack(alignment: .leading, spacing: Tokens.Space.sm) {
                    Text("标题（可选）").font(FormTypography.label).accessibilityHidden(true)
                    TextField("标题（可选）", text: $pastedTitle, prompt: Text("留空时从正文拟定"))
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("标题（可选）")
                        .font(FormTypography.field)
                        .focused($focusedField, equals: .pastedTitle)
                        .task { await focusMountedField(.pastedTitle) }
                }
                VStack(alignment: .leading, spacing: Tokens.Space.sm) {
                    Text("正文").font(FormTypography.label).accessibilityHidden(true)
                    contentEditor("正文", text: $pastedBody, field: .pastedBody, height: 170)
                    if let fallbackNote { FormFeedback(text: fallbackNote) }
                    if let errorText { FormFeedback(text: errorText, kind: .warning) }
                }
            } else {
                VStack(alignment: .leading, spacing: Tokens.Space.sm) {
                    Text("网页地址").font(FormTypography.label).accessibilityHidden(true)
                    TextField("网页地址", text: $urlText, prompt: Text("https://…"))
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("网页地址")
                        .font(FormTypography.field)
                        .focused($focusedField, equals: .address)
                        .task { await focusMountedField(.address) }
                        .onSubmit { startImport() }
                        .onChange(of: urlText) { _, _ in
                            errorText = nil
                            duplicateHint = nil
                        }
                    if let errorText {
                        FormFeedback(text: errorText, kind: .warning)
                    } else if let duplicateHint {
                        FormFeedback(text: duplicateHint)
                    } else if !urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !canIngest {
                        FormFeedback(text: "输入有效的网页地址，例如 https://example.com。", kind: .warning)
                    }
                }

                HStack(spacing: Tokens.Space.md) {
                    Button("从剪贴板读取") {
                        if let text = NSPasteboard.general.string(forType: .string) {
                            urlText = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                    }
                    Button("选择文件…") { pickFile() }
                    if let pickedFile {
                        Text(pickedFile.lastPathComponent)
                            .font(FormTypography.detail)
                            .foregroundStyle(Tokens.ink2)
                            .lineLimit(1)
                            .help(pickedFile.lastPathComponent)
                    }
                }

                Text("可拖入网址或 Markdown、TXT、HTML、PDF 文件。")
                    .font(FormTypography.detail)
                    .foregroundStyle(Tokens.ink2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 进行中

    private func workingView(_ step: String) -> some View {
        ProgressView(step)
            .font(FormTypography.label)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 60)
    }

    // MARK: - 预览

    private var previewForm: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.lg) {
            if let draft {
                let source = [optional(draft.site), optional(draft.author), "\(draft.body.count) 字"]
                    .compactMap { $0 }.joined(separator: " · ")
                Text(source)
                    .font(PanelFont.meta())
                    .foregroundStyle(Tokens.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: Tokens.Space.sm) {
                Text("标题").font(FormTypography.label).accessibilityHidden(true)
                TextField("标题", text: $previewTitle)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("标题")
                    .font(FormTypography.field)
                    .focused($focusedField, equals: .previewTitle)
                    .task { await focusMountedField(.previewTitle) }
                    .onChange(of: previewTitle) { _, _ in errorText = nil }
                if !hasPreviewTitle {
                    FormFeedback(text: "填写标题后即可保存。", kind: .warning)
                }
                if let errorText { FormFeedback(text: errorText, kind: .warning) }
            }

            if !warnings.isEmpty {
                VStack(alignment: .leading, spacing: Tokens.Space.xs) {
                    ForEach(warnings, id: \.self) { warning in
                        FormFeedback(text: warning)
                    }
                }
            }

            VStack(alignment: .leading, spacing: Tokens.Space.sm) {
                Text("摘要").font(FormTypography.label).accessibilityHidden(true)
                contentEditor("摘要", text: $previewSummary, field: .summary, height: 145)
            }

            VStack(alignment: .leading, spacing: Tokens.Space.sm) {
                Text("标签").font(FormTypography.label).accessibilityHidden(true)
                if !previewTags.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), alignment: .leading)], alignment: .leading) {
                        ForEach(previewTags, id: \.self) { tag in
                            HStack(spacing: Tokens.Space.xs) {
                                Text("#\(tag)")
                                    .font(PanelFont.label())
                                    .fixedSize(horizontal: false, vertical: true)
                                Button {
                                    previewTags.removeAll { $0 == tag }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(FormTypography.detail)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("移除标签 \(tag)")
                            }
                            .padding(.horizontal, Tokens.Space.sm)
                            .padding(.vertical, Tokens.Space.xs)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: Tokens.Radius.row))
                        }
                    }
                }
                HStack(spacing: Tokens.Space.sm) {
                    TextField("标签", text: $tagInput, prompt: Text("输入标签，按回车添加"))
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("标签")
                        .font(FormTypography.field)
                        .onSubmit { addTag() }
                    Button("添加") { addTag() }
                        .disabled(ClipTagPolicy.sanitize(tagInput) == nil)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func contentEditor(_ label: String, text: Binding<String>, field: Field, height: CGFloat) -> some View {
        let isFocused = focusedField == field
        return TextEditor(text: text)
            .font(PanelFont.text())
            .frame(height: height)
            .border(isFocused ? Tokens.accent : Tokens.ink2.opacity(0.82), width: isFocused ? 2 : 1)
            .accessibilityLabel(label)
            .focused($focusedField, equals: field)
    }

    // MARK: - 底部

    private var footer: some View {
        SheetActions {
            switch phase {
            case .input:
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isPasteMode ? "整理正文" : "抓取并整理") { startImport() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canIngest)
            case .working:
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            case .preview:
                if isSaving { ProgressView("正在保存…").controlSize(.small) }
                Button("返回") { returnToInput() }
                    .disabled(isSaving)
                Button("仅保存正文") { Task { await save(useAI: false) } }
                    .disabled(!hasPreviewTitle || isSaving)
                Button("保存") { Task { await save(useAI: true) } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!hasPreviewTitle || isSaving)
            }
        }
    }

    private var hasPreviewTitle: Bool {
        !previewTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var canIngest: Bool {
        if isPasteMode {
            return !pastedBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return ClipURL.normalized(urlText) != nil
    }

    private func focusMountedField(_ field: Field) async {
        await Task.yield()
        guard !Task.isCancelled else { return }
        focusedField = field
    }

    private func selectPasteMode(_ isPasteMode: Bool) {
        self.isPasteMode = isPasteMode
        errorText = nil
        fallbackNote = nil
    }

    private func startImport() {
        guard phase == .input, canIngest else { return }
        Task {
            if isPasteMode { await ingestPaste() } else { await ingestURL() }
        }
    }

    private func returnToInput() {
        errorText = nil
        phase = .input
    }

    // MARK: - 流程

    private func ingestURL() async {
        let raw = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard phase == .input, ClipURL.normalized(raw) != nil else { return }
        duplicateHint = nil
        if let existing = app.existingClip(forURL: raw) {
            duplicateHint = "这个地址已经剪藏过：《\(existing.title)》"
        }
        phase = .working("正在抓取网页…")
        errorText = nil
        fallbackNote = nil
        warnings = []
        let settings = app.clipSettings
        switch await ClipFetchService.fetch(raw: raw, timeout: settings.fetchTimeout) {
        case .failure(let error):
            errorText = error.errorDescription
            phase = .input
        case .success(let page):
            do {
                phase = .working(page.isPDF ? "正在抽取 PDF 文字…" : "正在抽取正文…")
                let outcome = try ClipIngest.outcome(fromPage: page)
                var value = outcome.draft
                warnings += outcome.warnings
                if let warning = ClipIngest.shortBodyWarning(value.body) {
                    warnings.append(warning)
                }
                value = await polish(value, settings: settings)
                presentPreview(value)
            } catch {
                handleImportFailure(error, fallbackTitle: ClipIngest.pdfFileName(for: page.url))
            }
        }
    }

    private func ingestPaste() async {
        guard phase == .input, canIngest else { return }
        errorText = nil
        warnings = []
        do {
            var value = try ClipIngest.draft(fromText: pastedBody, title: pastedTitle)
            if let existing = app.existingClip(forBody: value.body) {
                warnings.append("内容与已剪藏的《\(existing.title)》相同，仍然可以再存一份。")
            }
            phase = .working("正在整理…")
            value = await polish(value, settings: app.clipSettings)
            presentPreview(value)
        } catch {
            errorText = error.localizedDescription
            phase = .input
        }
    }

    private func ingestFile() async {
        guard phase == .input, let pickedFile else { return }
        do {
            errorText = nil
            fallbackNote = nil
            warnings = []
            phase = .working(pickedFile.pathExtension.lowercased() == "pdf"
                ? "正在抽取 PDF 文字…"
                : "正在整理…")
            let outcome = try ClipIngest.outcome(fromFile: pickedFile)
            var value = outcome.draft
            warnings += outcome.warnings
            if let existing = app.existingClip(forBody: value.body) {
                warnings.append("内容与已剪藏的《\(existing.title)》相同，仍然可以再存一份。")
            }
            value = await polish(value, settings: app.clipSettings)
            presentPreview(value)
        } catch {
            handleImportFailure(
                error,
                fallbackTitle: pickedFile.deletingPathExtension().lastPathComponent
            )
        }
    }

    /// PDF 打不开、扫描件、加密件统一处理：能粘贴的就把人送到粘贴框。
    private func handleImportFailure(_ error: Error, fallbackTitle: String) {
        errorText = error.localizedDescription
        phase = .input
        guard let pdfError = error as? ClipPDFImport.PDFError else { return }
        switch pdfError {
        case .scanned, .encrypted:
            isPasteMode = true
            if pastedTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                pastedTitle = fallbackTitle
            }
            fallbackNote = "已切到粘贴框。把 PDF 里的正文粘进来，后面的整理和保存不变。"
        case .unreadable, .tooLarge, .tooLargeDownload, .empty:
            break
        }
    }

    /// 调模型并落到最终草稿。模型不可用或失败时保留正文，标待整理。
    private func polish(_ draft: ClipDraft, settings: ClipSettings) async -> ClipDraft {
        var value = draft
        var suggestion: ClipSuggestion?
        var aiWarnings: [String] = []

        if settings.autoSummarize, let provider = app.clipProvider() {
            phase = .working("正在整理标题、摘要与标签…")
            let request = ClipAIRequest(
                sourceTitle: draft.sourceTitle,
                site: draft.site,
                body: draft.body,
                existingTags: app.clipTagCandidates(),
                summaryLimit: settings.summaryLimit,
                tagCount: settings.targetTagCount,
                titleStrategy: settings.titleStrategy
            )
            switch await ClipAIService.run(config: provider.config, key: provider.key, request: request) {
            case .success(let result):
                suggestion = result
            case .failure(let error):
                aiWarnings.append("整理失败：\(error.message)。正文仍可保存。")
            }
        } else if settings.autoSummarize {
            aiWarnings.append("未配置模型，正文先保存，摘要可稍后补。")
        }

        let finalized = ClipAIService.finalize(
            draft: value,
            suggestion: suggestion,
            settings: settings,
            existingTags: app.clipTagCandidates(),
            providerAvailable: app.clipProvider() != nil,
            isTaken: { app.clipTitleTaken($0) }
        )
        value = finalized.draft
        warnings += aiWarnings + finalized.warnings
        return value
    }

    private func presentPreview(_ draft: ClipDraft) {
        self.draft = draft
        previewTitle = draft.title
        previewSummary = draft.summary
        previewTags = draft.tags
        phase = .preview
    }

    /// 保存。`saveClip` 会先把正文里的远程图片落到本地 vault，所以是异步的。
    private func save(useAI: Bool) async {
        guard phase == .preview, !isSaving, hasPreviewTitle, var draft else { return }
        isSaving = true
        errorText = nil
        defer { isSaving = false }
        draft.title = previewTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.summary = useAI ? previewSummary : ""
        draft.tags = useAI ? previewTags : []
        if !useAI { draft.aiState = .pending }
        do {
            _ = try await app.saveClip(draft)
            dismiss()
        } catch let error as ClipError {
            if case .duplicateURL(let noteId, _) = error {
                errorText = "已经剪藏过这一篇。"
                app.selectModule(.clips)
                app.applyScope(.clip(.all))
                app.openClip(id: noteId)
                dismiss()
            } else {
                errorText = error.errorDescription
            }
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func addTag() {
        guard let clean = ClipTagPolicy.sanitize(tagInput) else { return }
        if !previewTags.contains(where: { ClipTagPolicy.key($0) == ClipTagPolicy.key(clean) }) {
            previewTags.append(clean)
        }
        tagInput = ""
    }

    private func pickFile() {
        guard phase == .input else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf, .plainText, .html, .init(filenameExtension: "md") ?? .plainText]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        pickedFile = url
        isPasteMode = false
        Task { await ingestFile() }
    }

    /// 拖进来：文件走文件流程，网址走网址流程，长文本直接进粘贴框。
    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard phase == .input else { return false }
        #if DEBUG
        print("[drop] \(providers.count) 个：\(providers.map { $0.registeredTypeIdentifiers.first ?? "?" }.joined(separator: ", "))")
        #endif
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, !url.hasDirectoryPath else { return }
                    Task { @MainActor in
                        guard phase == .input else { return }
                        pickedFile = url
                        isPasteMode = false
                        await ingestFile()
                    }
                }
                return true
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in
                        guard phase == .input else { return }
                        urlText = url.absoluteString
                        isPasteMode = false
                        await ingestURL()
                    }
                }
                return true
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                _ = provider.loadObject(ofClass: NSString.self) { value, _ in
                    guard let text = value as? String else { return }
                    Task { @MainActor in
                        guard phase == .input else { return }
                        if ClipURL.normalized(text) != nil {
                            urlText = text.trimmingCharacters(in: .whitespacesAndNewlines)
                            isPasteMode = false
                            await ingestURL()
                        } else {
                            pastedBody = text
                            isPasteMode = true
                        }
                    }
                }
                return true
            }
        }
        return false
    }

    private func optional(_ value: String) -> String? {
        value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : value
    }
}
