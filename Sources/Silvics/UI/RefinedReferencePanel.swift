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
                            Image(systemName: tab.symbolName)
                                .font(.system(size: RefinedPanelFont.tabIconSize, weight: selected ? .semibold : .regular))
                            Text(tab.title)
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
                .help(tab.help)
                .accessibilityLabel(tab.title)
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
            RefinedConnectionPage(onJumpHeading: onJumpHeading)
        case .outline:
            RefinedOutlinePage(source: app.current?.body ?? "", onJump: onJumpHeading)
        case .ai:
            AIChatPanelView()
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

// MARK: - 大纲

/// 大纲页：这篇笔记的 Markdown 标题，缩进表示层级，点一条跳到那一段。
///
/// 解析与编辑区同一份：`EditorStylePlan`（按正文原文缓存），不另写一套标题识别。
private struct RefinedOutlinePage: View {
    let source: String
    let onJump: (OutlineHeading) -> Void

    @State private var hovered: Int?

    var body: some View {
        let headings = EditorStylePlan.plan(for: source).spans.outline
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
