import AppKit
import SwiftUI

/// 精修稿（issue #100）的右栏：连接 / 大纲 / AI 三个页签。
///
/// 宽窗的固定栏与窄窗的浮层用的是这一份视图 —— 精修稿 `02-查看连接.png` 与
/// `04-窄窗查看连接.png` 是同一个组件，只换外壳。与旧右栏（`ContextPanelView`）的区别只在壳：
/// 这里是贴着窗口右边的一层暖灰分栏（`#F4F3ED`），没有卡片圆角、描边与内外留白；
/// 页签用字重 + 1.5 pt 主题色下划线标出选中。
///
/// 数据与动作全部走 `AppState`，与旧右栏同一套：来源跳转 `select`、提及整理 / `dismissMention`、
/// 出链 `openTitle`、悬空 `requestNewNote`、AI 会话与命令。这里只重排，不重算索引。
struct RefinedReferencePanel: View {
    @EnvironmentObject private var app: AppState
    /// 点了大纲里的一条标题。宽窗保持页签，窄窗由调用方顺手收起浮层。
    var onJumpHeading: (OutlineHeading) -> Void = { _ in }

    var body: some View {
        VStack(spacing: 0) {
            tabBar
            Rectangle()
                .fill(RefinedStyle.panelHair)
                .frame(height: 1)
            page
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(RefinedStyle.referencePanel)
    }

    // MARK: - 页签

    /// 三个等宽页签。选中态：主题色文字 + 同色下划线（下划线压在页签条底边的那条细线上）。
    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(RefinedPanelTab.allCases, id: \.rawValue) { tab in
                let selected = RefinedPanelTab.tab(for: app.aiPanel) == tab
                Button {
                    app.setAIPanel(tab.panel)
                    // 写作要能接着进行：点在页签上不是写作动作，焦点交回正文。
                    // AI 页签例外 —— 那里用户要输入的是提问，焦点留给输入框自己。
                    if tab != .ai { RefinedEditorFocus.restoreSoon(to: app.current?.body) }
                } label: {
                    VStack(spacing: 0) {
                        HStack(spacing: 6) {
                            Image(systemName: tab.symbolName(for: app.nav.active))
                                .font(.system(size: RefinedPanelFont.tabIconSize, weight: selected ? .semibold : .regular))
                            Text(tab.title(for: app.nav.active))
                                .font(RefinedPanelFont.tab(selected ? .semibold : .regular))
                        }
                        .foregroundStyle(selected ? RefinedStyle.panelAccent : RefinedStyle.panelInk2)
                        .padding(.top, 16)
                        Spacer(minLength: 0)
                        Rectangle()
                            .fill(selected ? RefinedStyle.panelAccent : Color.clear)
                            .frame(height: 2)
                            .padding(.horizontal, 20)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(tab.help(for: app.nav.active))
                .accessibilityLabel(tab.title(for: app.nav.active))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("refined-panel-tab-\(tab.rawValue)")
            }
        }
        .frame(height: RefinedStyle.panelTabBarHeight)
    }

    @ViewBuilder
    private var page: some View {
        switch RefinedPanelTab.tab(for: app.aiPanel) {
        case .links:
            if app.nav.active == .clips {
                RefinedClipMaterialsPage()
            } else if let hint = journalAuxiliaryHint {
                RefinedPanelHint(text: hint)
            } else {
                RefinedConnectionPage(onJumpHeading: onJumpHeading)
            }
        case .outline:
            if let hint = journalAuxiliaryHint {
                RefinedPanelHint(text: hint)
            } else {
                RefinedOutlinePage(
                    source: app.current?.body ?? "",
                    maxHeadingLevel: app.current?.type == NoteTypes.clipID
                        ? MarkdownStyler.clipMaxHeadingLevel : MarkdownStyler.maxHeadingLevel,
                    onJump: onJumpHeading
                )
            }
        case .annotations:
            RefinedAnnotationsPage()
        case .ai:
            AIChatPanelView()
        }
    }

    /// 日记的模板占满中栏：详情与大纲没有可讲的对象，给一句说明。
    private var journalAuxiliaryHint: String? {
        guard app.nav.active == .journal else { return nil }
        switch app.nav.journalScope {
        case .templates: return "模板是配置页，右栏留空。"
        case .today, .all: return nil
        }
    }
}

// MARK: - 连接

/// 连接页：反向链接、未链接提及、引用的笔记、悬空引用。
///
/// 只显示有内容的分组；一条连接都没有时给一句提示（说清下一步），不留四个空标题。
private struct RefinedConnectionPage: View {
    @EnvironmentObject private var app: AppState
    var onJumpHeading: (OutlineHeading) -> Void = { _ in }

    /// 悬空引用有自己的分组（带「新建」），不再重复出现在「引用的笔记」里。
    private var resolvedOutgoing: [NoteLink] { app.outgoing.filter { $0.status == .resolved } }

    /// 这一条正文里还没建出来的引用（规则见 `RefinedPanelFormat.danglingLinks`）。
    private var danglingLinks: [NoteLink] { RefinedPanelFormat.danglingLinks(in: app.outgoing) }

    private var hasConnections: Bool {
        !app.backlinks.isEmpty || !app.mentions.isEmpty
            || !resolvedOutgoing.isEmpty || !danglingLinks.isEmpty
    }

    var body: some View {
        if app.current == nil {
            RefinedPanelHint(text: "选一条笔记查看连接。")
        } else if !hasConnections {
            RefinedPanelHint(
                text: "这一条还没有连接。\n在正文里用 [[标题]] 引用别的笔记；别的笔记写到这个标题时，会出现在这里。"
            )
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    backlinkSection
                    mentionSection
                    outgoingSection
                    danglingSection
                }
                .padding(.horizontal, 20)
                .padding(.top, 22)
                .padding(.bottom, 24)
            }
        }
    }

    // MARK: 反向链接

    @ViewBuilder
    private var backlinkSection: some View {
        if !app.backlinks.isEmpty {
            RefinedConnectionSection(title: "反向链接") {
                ForEach(Array(app.backlinks.enumerated()), id: \.element.id) { index, backlink in
                    backlinkRow(backlink)
                    if index < app.backlinks.count - 1 { RefinedRowDivider() }
                }
            }
        }
    }

    private func backlinkRow(_ backlink: Backlink) -> some View {
        Button {
            app.select(backlink.sourceId)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(backlink.sourceTitle)
                        .font(RefinedPanelFont.itemTitle)
                        .foregroundStyle(RefinedStyle.panelInk)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: RefinedPanelFont.iconSize))
                        .foregroundStyle(RefinedStyle.panelInk2)
                }
                let snippet = RefinedPanelFormat.snippet(backlink.snippet)
                if !snippet.isEmpty {
                    RefinedQuoteText(text: snippet)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("打开来源：\(backlink.sourceTitle)")
        .accessibilityLabel("打开来源 \(backlink.sourceTitle)")
    }

    // MARK: 未链接提及

    @ViewBuilder
    private var mentionSection: some View {
        if !app.mentions.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("未链接提及")
                        .font(RefinedPanelFont.sectionTitle)
                        .foregroundStyle(RefinedStyle.panelInk)
                    Spacer(minLength: 8)
                    Button("整理") {
                        app.refreshMentionGroups()
                        app.isShowingMentionsSheet = true
                    }
                    .buttonStyle(.plain)
                    .font(RefinedPanelFont.meta)
                    .foregroundStyle(RefinedStyle.panelAccent)
                    .help("批量整理未链接提及，把选中的转成引用")
                }
                .padding(.bottom, 16)

                ForEach(Array(app.mentions.enumerated()), id: \.element.id) { index, mention in
                    mentionRow(mention)
                    if index < app.mentions.count - 1 { RefinedRowDivider() }
                }
            }
            .padding(.top, 26)
        }
    }

    private func mentionRow(_ mention: MentionOccurrence) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(mention.targetTitle)
                    .font(RefinedPanelFont.itemTitle)
                    .foregroundStyle(RefinedStyle.panelInk)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Button {
                    app.select(mention.noteId)
                } label: {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: RefinedPanelFont.iconSize))
                        .foregroundStyle(RefinedStyle.panelInk2)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("回到这篇笔记")
                .help("回到这篇笔记")

                Button {
                    app.dismissMention(id: mention.id)
                } label: {
                    Image(systemName: "eye.slash")
                        .font(.system(size: RefinedPanelFont.iconSize))
                        .foregroundStyle(RefinedStyle.panelInk2)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("忽略这条提及")
                .help("忽略这条提及")
            }
            let snippet = RefinedPanelFormat.snippet(mention.snippet)
            if !snippet.isEmpty {
                RefinedQuoteText(text: snippet)
            }
        }
    }

    // MARK: 引用的笔记

    @ViewBuilder
    private var outgoingSection: some View {
        let links = resolvedOutgoing
        return Group {
            if !links.isEmpty {
                RefinedConnectionSection(title: "引用的笔记") {
                    ForEach(Array(links.enumerated()), id: \.offset) { index, link in
                        outgoingRow(link)
                        if index < links.count - 1 { RefinedRowDivider() }
                    }
                }
            }
        }
    }

    private func outgoingRow(_ link: NoteLink) -> some View {
        Button {
            app.openTitle(link.rawTarget)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "link")
                    .font(.system(size: RefinedPanelFont.iconSize))
                    .foregroundStyle(RefinedStyle.panelAccent)
                Text(link.displayText)
                    .font(RefinedPanelFont.body)
                    .foregroundStyle(RefinedStyle.panelAccent)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: RefinedPanelFont.iconSize))
                    .foregroundStyle(RefinedStyle.panelInk2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("打开 \(link.rawTarget)")
        .accessibilityLabel("打开引用的笔记 \(link.displayText)")
    }

    // MARK: 悬空引用

    @ViewBuilder
    private var danglingSection: some View {
        let links = danglingLinks
        if !links.isEmpty {
            RefinedConnectionSection(title: "悬空引用") {
                ForEach(Array(links.enumerated()), id: \.offset) { index, link in
                    danglingRow(link)
                    if index < links.count - 1 { RefinedRowDivider() }
                }
            }
        }
    }

    private func danglingRow(_ link: NoteLink) -> some View {
        let target = link.rawTarget
        return Button {
            app.requestNewNote(title: target, hint: "这条引用还不存在，确认后新建笔记。")
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "plus.circle.dashed")
                    .font(.system(size: RefinedPanelFont.iconSize))
                    .foregroundStyle(RefinedStyle.panelInk2)
                Text(target)
                    .font(RefinedPanelFont.body)
                    .foregroundStyle(RefinedStyle.panelInk2)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Text("新建")
                    .font(RefinedPanelFont.meta)
                    .foregroundStyle(RefinedStyle.panelAccent)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("按这个标题新建一条笔记")
        .accessibilityLabel("新建笔记 \(target)")
    }
}

/// 连接页的一个分组：标题 + 若干行。空分组由调用方整段跳过。
private struct RefinedConnectionSection<Rows: View>: View {
    let title: String
    @ViewBuilder var rows: Rows

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(RefinedPanelFont.sectionTitle)
                .foregroundStyle(RefinedStyle.panelInk)
                .padding(.bottom, 16)
            rows
        }
        .padding(.top, 26)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 行与行之间的细线。上下各留 16 pt，与精修稿的行距相当。
private struct RefinedRowDivider: View {
    var body: some View {
        Rectangle()
            .fill(RefinedStyle.panelHair)
            .frame(height: 1)
            .padding(.vertical, 16)
    }
}

/// 原文片段：左侧 2 pt 竖线 + 主题色正文。竖线是分隔装饰（与 hairline 同类），
/// 靠它认出「这是引用的原文，不是新的标题」；文字本身对底色 6.95∶1。
private struct RefinedQuoteText: View {
    let text: String

    var body: some View {
        Text(text)
            .font(RefinedPanelFont.snippet)
            .foregroundStyle(RefinedStyle.panelAccent)
            .lineLimit(3)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 12)
            .background(alignment: .leading) {
                Rectangle()
                    .fill(RefinedStyle.panelQuoteBar)
                    .frame(width: 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - 剪藏资料

/// 剪藏的「资料」页签：来源、阅读状态、摘要、标签与被引用。
///
/// 复用旧详情栏的业务动作：`updateClipSummary` / `updateClipTags` / `setClipStatus` /
/// `retryClipSummary` / `exportClip` / `deleteClip`。这里只换排版（右栏底色、分组与字阶），
/// 写入链路与旧窗口一致。
private struct RefinedClipMaterialsPage: View {
    @EnvironmentObject private var app: AppState

    @State private var summaryDraft: String = ""
    @State private var tagInput: String = ""
    @State private var summarySaveTask: Task<Void, Never>?
    @State private var isSummarizing = false
    @State private var isConfirmingDelete = false

    private var clip: Note? {
        guard let note = app.current, note.type == NoteTypes.clipID else { return nil }
        return note
    }

    var body: some View {
        Group {
            if let clip {
                content(clip)
            } else {
                RefinedPanelHint(text: "选一篇剪藏查看来源、摘要与被引用。")
            }
        }
        .onAppear { syncDraft() }
        .onChange(of: app.current?.id) { _, _ in syncDraft() }
        .alert("删除这篇剪藏？", isPresented: $isConfirmingDelete) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                if let clip { app.deleteClip(id: clip.id) }
            }
        } message: {
            let refs = clip.map { app.clipReferenceCount(id: $0.id) } ?? 0
            Text(refs > 0
                 ? "有 \(refs) 篇笔记引用它，删除后这些引用会变成悬空。"
                 : "这个操作不能撤销。")
        }
    }

    private func syncDraft() {
        summaryDraft = clip?.metaFields[ClipFields.summary] ?? ""
        tagInput = ""
    }

    private func content(_ clip: Note) -> some View {
        let meta = clip.metaFields
        let status = ClipStatus(rawValue: meta[ClipFields.status] ?? "") ?? .unread
        let aiState = ClipAIState(rawValue: meta[ClipFields.aiState] ?? "") ?? .pending
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                sourceSection(clip, status: status)
                RefinedRowDivider()
                summarySection(clip, aiState: aiState)
                RefinedRowDivider()
                tagsSection(clip)
                RefinedRowDivider()
                referencedSection(clip)
                RefinedRowDivider()
                actionsSection(clip, status: status)
            }
            .padding(.horizontal, 20)
            .padding(.top, 22)
            .padding(.bottom, 24)
        }
    }

    // MARK: 来源与阅读状态

    private func sourceSection(_ clip: Note, status: ClipStatus) -> some View {
        let meta = clip.metaFields
        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle("来源")
            sourceRow("站点", meta[ClipFields.site])
            sourceRow("作者", meta[ClipFields.author])
            sourceRow("发布时间", meta[ClipFields.published])
            sourceRow("抓取时间", Self.dateText(clip.createdAt))
            sourceRow("字数", "\(clip.body.count)")
            if let model = meta[ClipFields.aiModel], !model.isEmpty {
                sourceRow("整理模型", model)
            }
            HStack(spacing: 8) {
                Text("阅读状态")
                    .font(RefinedPanelFont.meta)
                    .foregroundStyle(RefinedStyle.panelInk2)
                Menu {
                    ForEach(ClipStatus.allCases, id: \.self) { value in
                        Button(value.label) { app.setClipStatus(id: clip.id, status: value) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(status.label)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .semibold))
                    }
                    .font(RefinedPanelFont.body)
                    .foregroundStyle(RefinedStyle.panelInk)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("改阅读状态")
                .accessibilityLabel("阅读状态：\(status.label)")
                Spacer(minLength: 8)
                if let raw = meta[ClipFields.url], !raw.isEmpty, let url = URL(string: raw) {
                    Link(destination: url) {
                        Label("原文", systemImage: "arrow.up.right.square")
                            .font(RefinedPanelFont.body)
                            .foregroundStyle(RefinedStyle.panelAccent)
                    }
                    .buttonStyle(.plain)
                    .help("在浏览器里打开原文")
                }
            }
            .padding(.top, 2)
            // 补抓原版：只针对有 http(s) 网址、不是 PDF 的剪藏（无网址 / PDF 不显示按钮）。
            ClipSnapshotRefreshControl(note: clip, refined: true)
                .padding(.top, 2)
        }
    }

    // MARK: 摘要

    private func summarySection(_ clip: Note, aiState: ClipAIState) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                sectionTitle("摘要")
                if aiState != .done {
                    Text(aiState.label)
                        .font(RefinedPanelFont.meta)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.orange.opacity(0.15)))
                        .foregroundStyle(RefinedStyle.panelInk)
                }
                Spacer(minLength: 8)
                Button {
                    isSummarizing = true
                    Task {
                        let message = await app.retryClipSummary(id: clip.id)
                        isSummarizing = false
                        if let message { app.notify("重新整理失败：\(message)", level: .error) }
                        summaryDraft = app.current?.metaFields[ClipFields.summary] ?? ""
                    }
                } label: {
                    if isSummarizing {
                        ProgressView().controlSize(.mini)
                    } else {
                        Text("重新整理")
                            .font(RefinedPanelFont.meta)
                            .foregroundStyle(RefinedStyle.panelAccent)
                    }
                }
                .buttonStyle(.plain)
                .disabled(isSummarizing || app.clipProvider() == nil)
                .help(app.clipProvider() == nil ? "先在设置里配置对话模型" : "用当前模型重新生成摘要与标签")
            }
            TextEditor(text: $summaryDraft)
                .font(RefinedPanelFont.body)
                .foregroundStyle(RefinedStyle.panelInk)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 90)
                .padding(6)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(RefinedStyle.panelHover)
                )
                .accessibilityLabel("摘要")
                .onChange(of: summaryDraft) { _, value in
                    guard app.current?.id == clip.id else { return }
                    summarySaveTask?.cancel()
                    summarySaveTask = Task {
                        try? await Task.sleep(nanoseconds: 600_000_000)
                        guard !Task.isCancelled else { return }
                        await MainActor.run {
                            if value != clip.metaFields[ClipFields.summary] {
                                app.updateClipSummary(id: clip.id, summary: value)
                            }
                        }
                    }
                }
        }
    }

    // MARK: 标签

    private func tagsSection(_ clip: Note) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("标签 \(clip.tagNames.count)")
            if clip.tagNames.isEmpty {
                Text("还没有标签。模型未配置时可以手动加。")
                    .font(RefinedPanelFont.meta)
                    .foregroundStyle(RefinedStyle.panelInk2)
            } else {
                ForEach(clip.tagNames, id: \.self) { tag in
                    HStack(spacing: 5) {
                        Text("#\(tag)")
                            .font(RefinedPanelFont.body)
                            .foregroundStyle(RefinedStyle.panelInk2)
                        Button {
                            app.updateClipTags(id: clip.id, tags: clip.tagNames.filter { $0 != tag })
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(RefinedStyle.panelInk2)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("移除标签 \(tag)")
                        .help("移除标签")
                        Spacer(minLength: 0)
                    }
                }
            }
            HStack(spacing: 6) {
                TextField("加标签，回车确认", text: $tagInput)
                    .textFieldStyle(.plain)
                    .font(RefinedPanelFont.body)
                    .foregroundStyle(RefinedStyle.panelInk)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(RefinedStyle.panelHover)
                    )
                    .onSubmit { addTag(to: clip) }
                Button("添加") { addTag(to: clip) }
                    .buttonStyle(.plain)
                    .font(RefinedPanelFont.meta)
                    .foregroundStyle(RefinedStyle.panelAccent)
                    .disabled(ClipTagPolicy.sanitize(tagInput) == nil)
            }
        }
    }

    private func addTag(to clip: Note) {
        guard let clean = ClipTagPolicy.sanitize(tagInput) else { return }
        app.updateClipTags(id: clip.id, tags: clip.tagNames + [clean])
        tagInput = ""
    }

    // MARK: 被引用

    private func referencedSection(_ clip: Note) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("被引用 \(app.backlinks.count)")
            if app.backlinks.isEmpty {
                Text("还没有笔记引用它。在概念笔记或日记里写 [[\(clip.title)]] 即可。")
                    .font(RefinedPanelFont.meta)
                    .foregroundStyle(RefinedStyle.panelInk2)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(Array(app.backlinks.enumerated()), id: \.element.id) { index, backlink in
                    Button {
                        app.select(backlink.sourceId)
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(backlink.sourceTitle)
                                    .font(RefinedPanelFont.itemTitle)
                                    .foregroundStyle(RefinedStyle.panelInk)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 8)
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: RefinedPanelFont.iconSize))
                                    .foregroundStyle(RefinedStyle.panelInk2)
                            }
                            let snippet = RefinedPanelFormat.snippet(backlink.snippet)
                            if !snippet.isEmpty { RefinedQuoteText(text: snippet) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("打开来源：\(backlink.sourceTitle)")
                    if index < app.backlinks.count - 1 { RefinedRowDivider() }
                }
            }
        }
    }

    // MARK: 操作

    private func actionsSection(_ clip: Note, status: ClipStatus) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("操作")
            HStack(spacing: 12) {
                Button(status == .unread ? "标记已读" : "标记未读") {
                    app.setClipStatus(id: clip.id, status: status == .unread ? .read : .unread)
                }
                Button(status == .archived ? "取消归档" : "归档") {
                    app.setClipStatus(id: clip.id, status: status == .archived ? .read : .archived)
                }
                Button("导出") { export(clip) }
                Button("删除") { isConfirmingDelete = true }
            }
            .buttonStyle(.plain)
            .font(RefinedPanelFont.meta)
            .foregroundStyle(RefinedStyle.panelAccent)
        }
    }

    private func export(_ clip: Note) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = ClipExport.fileName(for: clip)
        panel.allowedContentTypes = [.init(filenameExtension: "md") ?? .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try app.exportClip(id: clip.id, to: url)
            app.notify("已导出到 \(url.lastPathComponent)", level: .success)
        } catch {
            app.notify("导出失败：\(error.localizedDescription)", level: .error)
        }
    }

    // MARK: 行

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(RefinedPanelFont.sectionTitle)
            .foregroundStyle(RefinedStyle.panelInk)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func sourceRow(_ label: String, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(label)
                    .font(RefinedPanelFont.meta)
                    .foregroundStyle(RefinedStyle.panelInk2)
                    .frame(width: 62, alignment: .leading)
                Text(value)
                    .font(RefinedPanelFont.body)
                    .foregroundStyle(RefinedStyle.panelInk)
                    .textSelection(.enabled)
                    .lineLimit(2)
            }
        }
    }

    private static func dateText(_ ms: Int64) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: Date(timeIntervalSince1970: Double(ms) / 1000))
    }
}

// MARK: - 批注

/// 批注页（issue #120 / AN15，issue #121 补保存失败与失锚重新关联）：当前笔记的批注，按原文位置升序。
///
/// 每条：引文（点它跳回正文并选中那段）、批注正文（就地编辑，Enter 换行，⌘↩ 或失焦保存）、
/// 状态（待重新定位 / 原文已删除）、独立打开、回到原文、转为笔记与删除。
/// 纯高亮（正文为空）同样列出，点输入框就能补写。
///
/// 显式定位请求先滚到目标行再交焦点；普通打开这一页不抢焦点。
private struct RefinedAnnotationsPage: View {
    @EnvironmentObject private var app: AppState
    @State private var readyFocus: AnnotationFocusRequest?

    private var annotations: [Note] {
        guard let id = app.current?.id else { return [] }
        return app.annotations(forSource: id)
    }

    var body: some View {
        Group {
            if app.current == nil {
                RefinedPanelHint(text: "选一条笔记查看它的批注。")
            } else if annotations.isEmpty {
                RefinedPanelHint(
                    text: "这一条还没有批注。\n在正文里选中一段文字，用选区旁的「批注」或「高亮」添加。"
                )
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(annotations.enumerated()), id: \.element.id) { index, note in
                                AnnotationPanelRow(
                                    annotation: note,
                                    focusToken: focusToken(for: note)
                                )
                                .id(note.id)
                                if index < annotations.count - 1 { RefinedRowDivider() }
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 22)
                        .padding(.bottom, 24)
                    }
                    .onAppear {
                        discardStaleFocusRequest()
                        scheduleFocus(app.annotationFocusRequest, proxy: proxy)
                    }
                    .onChange(of: app.annotationFocusRequest) { _, request in
                        if request == nil { readyFocus = nil }
                        scheduleFocus(request, proxy: proxy)
                    }
                    .onChange(of: app.current?.id) { _, _ in
                        readyFocus = nil
                        discardStaleFocusRequest()
                    }
                }
            }
        }
        .onAppear { discardStaleFocusRequest() }
        .onChange(of: app.current?.id) { _, _ in
            discardStaleFocusRequest()
        }
    }

    private func focusToken(for note: Note) -> Int {
        guard let ready = readyFocus, ready.id == note.id,
              let request = app.annotationFocusRequest, request == ready
        else { return 0 }
        return ready.token
    }

    /// 先把目标行滚进视野（懒加载行滚到才会实例化），再交焦点；
    /// 请求在等待期间被消费/换掉就放弃，不抢焦点。
    private func scheduleFocus(_ request: AnnotationFocusRequest?, proxy: ScrollViewProxy) {
        guard let request, annotations.contains(where: { $0.id == request.id }) else { return }
        DispatchQueue.main.async {
            guard app.annotationFocusRequest == request else { return }
            withAnimation(.none) { proxy.scrollTo(request.id, anchor: .center) }
            DispatchQueue.main.async {
                guard app.annotationFocusRequest == request else { return }
                readyFocus = request
            }
        }
    }

    /// 当前笔记换掉后，不把上一条指向别的笔记的定位请求留到下次打开再抢焦点。
    private func discardStaleFocusRequest() {
        guard let request = app.annotationFocusRequest else { return }
        guard !annotations.contains(where: { $0.id == request.id }) else { return }
        app.consumeAnnotationFocus(id: request.id, token: request.token)
    }
}

/// 右栏批注草稿的停笔落盘。
///
/// 键入只记下最新待写内容并重置停笔计时，停笔后只落一次盘；失焦 / 切笔记 / 关闭 /
/// 保存失败走 `flush` 立即写。延迟任务带代次，取消或保存成功后旧任务失效，不会把已删
/// 草稿复活，也不会覆盖外部正文。
final class AnnotationDraftAutoSave {
    struct Pending: Equatable {
        var text: String
        var baseBody: String
    }

    let delay: TimeInterval
    private let scheduler: (TimeInterval, @escaping () -> Void) -> Void
    private var pending: Pending?
    private var lastStored: Pending?
    private var generation = 0

    init(
        delay: TimeInterval = 0.45,
        scheduler: @escaping (TimeInterval, @escaping () -> Void) -> Void = { delay, work in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    ) {
        self.delay = delay
        self.scheduler = scheduler
    }

    var hasPending: Bool { pending != nil }

    /// 记下最新待写草稿并重置停笔计时；停笔后只写最后一次。
    func schedule(_ item: Pending, store: @escaping (Pending) -> Void) {
        pending = item
        generation += 1
        let token = generation
        scheduler(delay) { [weak self] in
            guard let self, self.generation == token, let item = self.pending else { return }
            self.pending = nil
            self.lastStored = item
            store(item)
        }
    }

    /// 已经从 storage 读到 / 刚写完同一份草稿：不重复排写。
    func adoptStored(_ item: Pending?) {
        cancelPending()
        lastStored = item
    }

    func isStored(_ item: Pending) -> Bool { lastStored == item }

    /// 取消待写（清空 / 保存成功 / 载入最新）；旧延迟任务因代次失效。
    func cancelPending() {
        generation += 1
        pending = nil
    }

    /// 立即写出待写草稿（失焦 / 切笔记 / 关闭 / 保存失败）。没有待写返回 false。
    @discardableResult
    func flush(store: (Pending) -> Void) -> Bool {
        guard let item = pending else { return false }
        generation += 1
        pending = nil
        lastStored = item
        store(item)
        return true
    }
}

/// 右栏一条批注的正文草稿状态（issue #121 修复每键写盘与整窗刷新）。
@MainActor
final class AnnotationPanelDraftModel: ObservableObject {
    @Published private(set) var draft: String = ""
    @Published private(set) var baseBody: String = ""
    @Published private(set) var saveError: String?
    @Published private(set) var isConflict = false

    private let autoSave: AnnotationDraftAutoSave
    private weak var app: AppState?
    private var annotationID = ""
    private var currentBody = ""

    init(autoSave: AnnotationDraftAutoSave = AnnotationDraftAutoSave()) {
        self.autoSave = autoSave
    }

    /// 行首次出现：读 storage 里的可恢复草稿；与库里正文一致就清掉陈旧草稿。
    func attach(app: AppState, annotation: Note) {
        guard annotationID != annotation.id || self.app !== app else { return }
        self.app = app
        annotationID = annotation.id
        currentBody = annotation.body
        autoSave.adoptStored(nil)
        loadDraft()
    }

    private func loadDraft() {
        guard let app else { return }
        guard let saved = app.restoreAnnotationDraft(forAnnotationID: annotationID) else {
            baseBody = currentBody
            draft = currentBody
            saveError = nil
            isConflict = false
            autoSave.adoptStored(nil)
            return
        }
        if saved.body == currentBody {
            baseBody = currentBody
            draft = currentBody
            saveError = nil
            isConflict = false
            autoSave.adoptStored(nil)
            app.clearAnnotationDraft(forAnnotationID: annotationID)
            return
        }
        baseBody = saved.baseBody ?? currentBody
        draft = saved.body
        autoSave.adoptStored(.init(text: saved.body, baseBody: baseBody))
        if baseBody != currentBody {
            isConflict = true
            saveError = "正文已在外部修改，草稿保留。载入最新后再保存。"
        } else {
            isConflict = false
            saveError = nil
        }
    }

    /// 输入框每次改字都走这里：只在停笔后或明确收起时才落盘。
    func setDraft(_ value: String) {
        guard draft != value else { return }
        draft = value
        if value == currentBody || (saveError == nil && !isConflict && value == baseBody) {
            autoSave.adoptStored(nil)
            clearDraft()
            return
        }
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            autoSave.adoptStored(nil)
            clearDraft()
            return
        }
        let item = AnnotationDraftAutoSave.Pending(text: value, baseBody: baseBody)
        if autoSave.isStored(item) {
            autoSave.cancelPending()
            return
        }
        autoSave.schedule(item) { [weak self] item in self?.storeDraft(item) }
    }

    /// 失焦 / 切笔记 / 关闭：待写草稿立即落盘。
    func flushPendingDraft() {
        autoSave.flush { [weak self] item in self?.storeDraft(item) }
    }

    /// 失焦或保存失败后立刻保留草稿，让同文本可直接重试。
    private func rememberDraft(_ value: String) {
        autoSave.cancelPending()
        guard let app else { return }
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            autoSave.adoptStored(nil)
            app.clearAnnotationDraft(forAnnotationID: annotationID)
            return
        }
        _ = app.stashAnnotationDraft(value, forAnnotationID: annotationID, baseBody: baseBody)
        autoSave.adoptStored(.init(text: value, baseBody: baseBody))
    }

    private func storeDraft(_ item: AnnotationDraftAutoSave.Pending) {
        guard let app else { return }
        guard !item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            app.clearAnnotationDraft(forAnnotationID: annotationID)
            return
        }
        _ = app.stashAnnotationDraft(item.text, forAnnotationID: annotationID, baseBody: item.baseBody)
    }

    private func clearDraft() {
        app?.clearAnnotationDraft(forAnnotationID: annotationID)
    }

    /// 失焦或 `⌘↩` 保存；成功才推进基线，失败/冲突立刻留草稿。
    func saveCurrent(_ value: String) -> Bool {
        guard let app else { return false }
        let result = app.saveAnnotationBody(
            id: annotationID,
            body: value,
            expectedBaseBody: baseBody
        )
        switch result {
        case .saved(let saved):
            autoSave.adoptStored(nil)
            baseBody = saved.body
            if draft != saved.body { draft = saved.body }
            saveError = nil
            isConflict = false
            app.clearAnnotationDraft(forAnnotationID: annotationID)
            return true
        case .conflict(let message):
            isConflict = true
            saveError = message
            rememberDraft(value)
            return false
        case .rejected(let message), .failed(let message), .notFound(let message):
            isConflict = false
            saveError = message
            rememberDraft(value)
            return false
        }
    }

    /// 外部（同步 / 另一窗口 / 载入）改了正文：没改过草稿就跟上；改过就留住草稿等用户决定。
    func externalBodyChanged(_ newBody: String) {
        currentBody = newBody
        if draft == newBody {
            baseBody = newBody
            saveError = nil
            isConflict = false
            autoSave.adoptStored(nil)
            clearDraft()
            return
        }
        if draft == baseBody {
            baseBody = newBody
            draft = newBody
            saveError = nil
            isConflict = false
            autoSave.adoptStored(nil)
            clearDraft()
            return
        }
        guard baseBody != newBody else { return }
        flushPendingDraft()
        let item = AnnotationDraftAutoSave.Pending(text: draft, baseBody: baseBody)
        if !autoSave.isStored(item), !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            storeDraft(item)
            autoSave.adoptStored(item)
        }
        isConflict = true
        saveError = "正文已在外部修改，草稿保留。载入最新后再保存。"
    }

    /// 载入最新：丢掉草稿，以外部最新正文为新基线。
    func reloadLatest() {
        guard let app else { return }
        let latest = app.annotationNotes.first(where: { $0.id == annotationID })?.body ?? currentBody
        autoSave.adoptStored(nil)
        currentBody = latest
        baseBody = latest
        draft = latest
        saveError = nil
        isConflict = false
        app.clearAnnotationDraft(forAnnotationID: annotationID)
    }
}

/// 右栏里的一条批注。正文就地编辑，失焦或 `⌘↩` 保存。
///
/// 保存失败不丢稿：草稿按批注 id 暂存在 AppState；编辑器只在成功后推进已保存基线，
/// 「重试」用同一段文字再走一次；外部改过正文时拒绝覆盖并提供「载入最新」。
private struct AnnotationPanelRow: View {
    @EnvironmentObject private var app: AppState
    let annotation: Note
    let focusToken: Int

    @StateObject private var draftModel = AnnotationPanelDraftModel()
    @State private var retryToken = 0
    @State private var relocateError: String?
    @State private var isConfirmingDelete = false
    @State private var convertError: String?

    private var anchor: AnnotationAnchor? { annotation.annotationAnchor }
    private var placement: AnnotationPlacement { app.annotationPlacement(for: annotation) }
    private var quote: String {
        let raw = anchor?.quote ?? annotation.metaFields[AnnotationFields.quote] ?? ""
        return raw.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
    private var tags: [String] {
        var seen = Set<String>()
        return TagScanner.scan(annotation.body).map(\.name).filter { seen.insert($0).inserted }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            quoteButton
            if placement.isPending { relocationRow }
            bodyEditor
            if let message = draftModel.saveError { saveErrorBanner(message) }
            metaLine
            actions
        }
        .padding(.vertical, 4)
        .onAppear { draftModel.attach(app: app, annotation: annotation) }
        .onChange(of: annotation.body) { _, newBody in
            draftModel.externalBodyChanged(newBody)
        }
        .onChange(of: annotation.annotationAnchor) { _, _ in
            relocateError = nil
        }
        .onChange(of: app.current?.id) { _, _ in
            draftModel.flushPendingDraft()
        }
        .onDisappear {
            draftModel.flushPendingDraft()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSText.didEndEditingNotification)) { _ in
            draftModel.flushPendingDraft()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            draftModel.flushPendingDraft()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { _ in
            draftModel.flushPendingDraft()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            draftModel.flushPendingDraft()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            draftModel.flushPendingDraft()
        }
        .alert("删除这条批注？", isPresented: $isConfirmingDelete) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { app.deleteAnnotation(id: annotation.id) }
        } message: {
            Text("只删批注，不改原文。")
        }
        .alert("不能转为笔记", isPresented: Binding(
            get: { convertError != nil },
            set: { if !$0 { convertError = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(convertError ?? "")
        }
    }

    // MARK: - 失锚重新关联

    private func relocateUsingSelection() {
        switch app.relocateAnnotationFromSelection(id: annotation.id) {
        case .saved:
            relocateError = nil
        case .rejected(let message), .failed(let message), .conflict(let message), .notFound(let message):
            relocateError = message
        }
    }

    // MARK: - 子视图

    private var quoteButton: some View {
        Button {
            _ = app.jumpToAnnotation(id: annotation.id)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                RefinedQuoteText(text: quote)
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: RefinedPanelFont.iconSize))
                    .foregroundStyle(RefinedStyle.panelInk2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(quote.isEmpty)
        .help(placement.isPending ? "引文在原文里找不到，待重新定位" : "在正文里选中这段引文")
        .accessibilityLabel("定位引文：\(quote)")
    }

    private var relocationRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(relocateError ?? "引文失锚：在原文选中新文字后可重新关联")
                .font(RefinedPanelFont.meta)
                .foregroundStyle(RefinedStyle.panelInk)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            Button("重新关联") { relocateUsingSelection() }
                .buttonStyle(.plain)
                .font(RefinedPanelFont.meta)
                .foregroundStyle(RefinedStyle.panelAccent)
                .fixedSize()
                .help("把这条批注关联到原文里当前选中的文字，保留批注 ID")
                .accessibilityIdentifier("annotation-relocate-\(annotation.id)")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.orange.opacity(0.12))
        )
        .accessibilityElement(children: .contain)
    }

    private var bodyEditor: some View {
        AnnotationBodyEditor(
            text: Binding(
                get: { draftModel.draft },
                set: { draftModel.setDraft($0) }
            ),
            focusToken: focusToken,
            retryToken: retryToken,
            onSave: { value in draftModel.saveCurrent(value) },
            onFocus: {
                if focusToken > 0 { app.consumeAnnotationFocus(id: annotation.id, token: focusToken) }
            }
        )
        .overlay(alignment: .topLeading) {
            if draftModel.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("写批注…（留空即纯高亮）")
                    .font(RefinedPanelFont.body)
                    .foregroundStyle(RefinedStyle.panelInk2.opacity(0.75))
                    .padding(.leading, 12)
                    .padding(.top, 10)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(RefinedStyle.panelHover)
        )
        .accessibilityLabel("批注正文")
        .accessibilityIdentifier("annotation-body-\(annotation.id)")
    }

    private func saveErrorBanner(_ message: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: RefinedPanelFont.iconSize))
                .foregroundStyle(RefinedStyle.panelInk)
            Text(message)
                .font(RefinedPanelFont.meta)
                .foregroundStyle(RefinedStyle.panelInk)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            if draftModel.isConflict {
                Button("载入最新") { draftModel.reloadLatest() }
                    .buttonStyle(.plain)
                    .font(RefinedPanelFont.meta)
                    .foregroundStyle(RefinedStyle.panelAccent)
                    .fixedSize()
                    .accessibilityIdentifier("annotation-reload-latest-\(annotation.id)")
            } else {
                Button("重试") { retryToken += 1 }
                    .buttonStyle(.plain)
                    .font(RefinedPanelFont.meta)
                    .foregroundStyle(RefinedStyle.panelAccent)
                    .fixedSize()
                    .accessibilityIdentifier("annotation-save-retry-\(annotation.id)")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.orange.opacity(0.12))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("annotation-save-error-\(annotation.id)")
    }

    private var metaLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let label = placement.label {
                Text(label)
                    .font(RefinedPanelFont.meta)
                    .foregroundStyle(RefinedStyle.panelInk)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.orange.opacity(0.18)))
            }
            if !tags.isEmpty {
                Text(tags.map { "#\($0)" }.joined(separator: " "))
                    .font(RefinedPanelFont.meta)
                    .foregroundStyle(RefinedStyle.panelInk2)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(RefinedPanelFormat.annotationTime(annotation.updatedAt))
                .font(RefinedPanelFont.meta)
                .foregroundStyle(RefinedStyle.panelInk2)
                .monospacedDigit()
        }
    }

    private var actions: some View {
        HStack(spacing: 12) {
            Button("独立打开") { app.openAnnotation(id: annotation.id) }
            Button("回到原文") { _ = app.openAnnotationSource(id: annotation.id) }
            Button("转为笔记") {
                let result = app.convertAnnotationToNoteWithError(id: annotation.id)
                if let error = result.error { convertError = error }
            }
            Spacer(minLength: 6)
            Button("删除") { isConfirmingDelete = true }
        }
        .buttonStyle(.plain)
        .font(RefinedPanelFont.meta)
        .foregroundStyle(RefinedStyle.panelAccent)
        .accessibilityIdentifier("annotation-actions-\(annotation.id)")
    }
}

// MARK: - 大纲

/// 大纲页：这篇笔记的 Markdown 标题，缩进表示层级，点一条跳到那一段。
///
/// 解析与编辑区同一份：`EditorStylePlan`（按正文原文缓存），不另写一套标题识别。
private struct RefinedOutlinePage: View {
    let source: String
    /// 标题级别上限：剪藏 1–6 级（issue #115），其余类型保持 1–3 级（S03）。
    var maxHeadingLevel: Int = MarkdownStyler.maxHeadingLevel
    let onJump: (OutlineHeading) -> Void

    @State private var hovered: Int?

    var body: some View {
        let headings = EditorStylePlan.plan(for: source, maxHeadingLevel: maxHeadingLevel).spans.outline
        Group {
            if headings.isEmpty {
                RefinedPanelHint(text: source.isEmpty
                                 ? "选一条笔记查看大纲。"
                                 : "还没有 Markdown 标题。用 ## 起一行小标题，这里会列出来。")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(headings) { heading in
                            row(heading)
                        }
                    }
                    .padding(.vertical, 14)
                }
            }
        }
        .onAppear {
            #if DEBUG
            RefinedDebugHooks.jumpFirstOutlineHeading(headings, onJump: onJump)
            #endif
        }
    }

    private func row(_ heading: OutlineHeading) -> some View {
        let indent = CGFloat(max(0, min(heading.level, 6) - 1)) * 14
        return Button {
            onJump(heading)
        } label: {
            Text(heading.title)
                .font(heading.level == 1 ? RefinedPanelFont.itemTitle : RefinedPanelFont.body)
                .foregroundStyle(heading.level == 1 ? RefinedStyle.panelInk : RefinedStyle.panelInk2)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .padding(.leading, 20 + indent)
                .padding(.trailing, 16)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(hovered == heading.id ? RefinedStyle.panelHover : Color.clear)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in hovered = inside ? heading.id : nil }
        .help(heading.title)
        .accessibilityLabel("\(heading.level) 级标题：\(heading.title)")
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - 提示

/// 面板里的空态与说明。一行到两行，说清下一步。
private struct RefinedPanelHint: View {
    let text: String

    var body: some View {
        Text(text)
            .font(RefinedPanelFont.body)
            .foregroundStyle(RefinedStyle.panelInk2)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 24)
    }
}

// MARK: - 字号

/// 精修稿右栏的字阶。
///
/// 基准取「面板字号 + 1.5」：默认 13.5 → 15 pt，与精修稿的 15–16 pt 相当；用户在设置里
/// 把面板字号调到 17 时会到 18.5，仍然跟设置走（`PanelFont` 同一份外观）。
/// 内容跟随所选字体族，页签、图标与计数用系统字形。
private enum RefinedPanelFont {
    static var base: CGFloat { CGFloat(Theme.appearance.panelSize) + 1.5 }

    /// 分组标题与条目标题。
    static var sectionTitle: Font { PanelFont.font(base, .semibold) }
    static var itemTitle: Font { PanelFont.font(base, .semibold) }
    /// 条目的正文（出链、悬空目标）。
    static var body: Font { PanelFont.font(base - 0.5) }
    /// 原文片段。比正文小半档，三行封顶。
    static var snippet: Font { PanelFont.font(base - 0.5) }
    static var meta: Font { PanelFont.font(max(base - 3, 10)) }
    /// 页签文字用系统无衬线（与模块、菜单一致）。
    static func tab(_ weight: Font.Weight) -> Font { .system(size: max(base - 1, 11), weight: weight) }
    static var tabIconSize: CGFloat { max(base - 2.5, 10) }
    static var iconSize: CGFloat { max(base - 3, 10) }
}

// MARK: - 仅 DEBUG 的取证入口

/// 离屏截图通道点不到 SwiftUI 按钮：大纲跳转要拍「跳转前 / 跳转后」，用这个环境变量由页签自己
/// 触发一次，走的是与点击完全相同的 `onJump` 闭包（跳转参数构造在 `RefinedPanelFormat.outlineJump`）。
enum RefinedDebugHooks {
    #if DEBUG
    private static var didJump = false

    @MainActor
    static func jumpFirstOutlineHeading(_ headings: [OutlineHeading], onJump: @escaping (OutlineHeading) -> Void) {
        guard !didJump, let keyword = RefinedUI.outlineJumpKeyword, !keyword.isEmpty,
              let heading = headings.first(where: { $0.title.contains(keyword) })
        else { return }
        didJump = true
        let location = heading.range.location
        let title = heading.title
        print("[refined] 大纲跳转触发：\(title) @\(location)")
        fflush(stdout)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { onJump(heading) }
    }

    /// 换笔记后允许再跳一次（同一个进程里要拍多条笔记的跳转）。
    static func resetOutlineJump() { didJump = false }
    #endif
}
