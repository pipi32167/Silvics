import AppKit
import SwiftUI

/// issue #100 的「精修稿」笔记主窗口（试做）。
///
/// 开关是 `视图 → 试用新版笔记界面`，值落 `UserDefaults`（`RefinedNoteWindowSettings`），默认关。
/// 只有停在笔记模块、系统外观是浅色时才换成这一套；其余模块、深色外观与正常发行路径
/// 仍走 `RootView.split`。设计稿见 issue #100 的 `精修稿/`。
///
/// 结构：深松绿侧栏（模块菜单、范围与标签、搜索、笔记列表）｜淡色正文（可换行的大标题、
/// 常用元数据、引用入口、现有编辑器）｜右栏（默认收起，复用 `ContextPanelView`）。
/// 900×560 这类窄窗默认收起侧栏，引用入口改开原生 popover：编辑器不重建，正文不重排。

/// 试做开关的落盘键。菜单（`SilvicsApp`）与 `RootView` 订阅同一个键：默认关，改了记住。
enum RefinedNoteWindowSettings {
    static let defaultsKey = "silvics.editor.refinedNoteWindow"
}

/// 试做界面的启动期开关。正式开关见 `RefinedNoteWindowSettings`；这里只剩取证的强制入口。
enum RefinedUI {
    /// 仅 DEBUG：`SILVICS_REFINED_UI=1` 强制打开同一个界面，供截图取证复现。
    ///
    /// 它盖过「用户开关」那一路，但不盖「只在浅色下启用」那一路：深色取证要能拍到回落。
    static var isForcedByEnvironment: Bool {
        #if DEBUG
        return flag("SILVICS_REFINED_UI")
        #else
        return false
        #endif
    }

    /// 仅 DEBUG：`SILVICS_REFINED_PANEL=open` 让右栏一开始就展开（离屏通道点不了按钮）。
    static var startsWithReferencePanel: Bool {
        #if DEBUG
        return flag("SILVICS_REFINED_PANEL")
        #else
        return false
        #endif
    }

    private static func flag(_ name: String) -> Bool {
        let raw = ProcessInfo.processInfo.environment[name]?
            .trimmingCharacters(in: .whitespaces).lowercased() ?? ""
        return raw == "1" || raw == "open"
    }
}

/// 侧栏列表的上下键选中移动。纯函数：进出都是 id，越界夹住。
enum RefinedSelection {
    /// - Parameters:
    ///   - current: 当前选中的 id。不在 `ids` 里（被搜索或范围排除）时按第一次按方向处理。
    ///   - ids: 屏幕上从上到下的行 id。
    ///   - delta: `1` 向下，`-1` 向上。
    /// - Returns: 新的选中 id；列表为空时 `nil`。
    static func step(current: String?, ids: [String], delta: Int) -> String? {
        guard !ids.isEmpty else { return nil }
        guard let current, let index = ids.firstIndex(of: current) else {
            return delta < 0 ? ids.last : ids.first
        }
        let next = min(max(index + delta, 0), ids.count - 1)
        return ids[next]
    }
}

/// 精修稿的视觉取值。只在本文件用，不进 `Tokens`：公共主题不跟着换色。
///
/// 数值与设计说明一一对应：侧栏 254 pt `#202D28`、右栏 302 pt `#F4F3ED`、
/// 正文纸面 `#FFFDF8`、标题 33 pt 宋体。只做了浅色；深色需另行配色。
private enum RefinedStyle {

    // MARK: - 尺寸

    static let sidebarWidth: CGFloat = 254
    static let referencePanelWidth: CGFloat = 302
    /// 大标题字号（设计说明：33 pt 宋体）。
    static let titleSize: CGFloat = 33
    /// 正文列左缘：`textContainerInset` 28 + `lineFragmentPadding` 5。
    /// 与 `EditorTextView.updateColumnLayout` 同一口径，标题块靠它对齐正文左缘。
    static let textInset: CGFloat = 33
    /// 编辑器两侧的固定留白（见上一条，两侧各一份）。正文列宽 = 上限 + 这一份。
    static let editorSideChrome: CGFloat = 66
    /// 右栏 popover 的内容尺寸（窄窗的引用浮层）。
    static let popoverSize = CGSize(width: 302, height: 400)

    // MARK: - 颜色

    /// 侧栏底色，深松绿。
    static let sidebar = Color(srgb: 0x202D28)
    /// 搜索框底色，比侧栏亮一档。
    static let sidebarField = Color(srgb: 0x2B3A33)
    /// 侧栏行间细线。
    static let sidebarHair = Color(srgb: 0x2C3A34)
    /// 选中行底色。
    static let sidebarRowSelected = Color(srgb: 0x2E4038)
    /// 选中行的竖线与勾。
    static let sidebarBar = Color(srgb: 0xA8C6A0)
    /// 侧栏主要文字。对侧栏底色 11.9∶1。
    static let sidebarInk = Color(srgb: 0xE8EDE6)
    /// 侧栏次要文字。对侧栏底色 5.8∶1。
    static let sidebarInk2 = Color(srgb: 0x9BA8A0)

    /// 正文纸面，暖白。
    static let paper = Color(srgb: 0xFFFDF8)
    static let paperNSColor = NSColor(srgbHex: 0xFFFDF8)
    /// 右栏底色，浅灰暖色。
    static let referencePanel = Color(srgb: 0xF4F3ED)
    /// 标题下的薄分割线。
    static let hair = Color(srgb: 0xE7E4DA)
    /// 正文区主要文字（标题、元数据）。
    static let ink = Color(srgb: 0x1F221D)
    static let ink2 = Color(srgb: 0x6B7063)
}

private extension Color {
    init(srgb value: Int) {
        self.init(
            .sRGB,
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255,
            opacity: 1
        )
    }
}

private extension NSColor {
    convenience init(srgbHex value: Int) {
        self.init(
            srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1
        )
    }
}

// MARK: - 窗口

/// 精修版笔记主窗口：侧栏 | 正文 | 右栏。
struct RefinedNoteWindow: View {
    @EnvironmentObject private var app: AppState
    @AppStorage("silvics.editor.outlineVisible") private var isOutlineVisible = false

    /// 宽窗的右栏。默认收起（设计说明）。窄窗不看它，走 popover。
    @State private var showsReferencePanel = RefinedUI.startsWithReferencePanel
    /// 窄窗的引用浮层。锚在标题下方的引用入口上。
    @State private var showsReferencePopover = false

    private var showsSidebar: Bool { app.isListPaneVisible }
    private var showsPanel: Bool { showsReferencePanel && !app.isNarrowWindow }
    private var isReferenceOpen: Bool { showsReferencePopover || (showsReferencePanel && !app.isNarrowWindow) }

    var body: some View {
        HStack(spacing: 0) {
            if showsSidebar {
                RefinedSidebar()
                    .frame(width: RefinedStyle.sidebarWidth)
            }
            RefinedNoteColumn(
                showsReferencePanel: $showsReferencePanel,
                showsReferencePopover: $showsReferencePopover
            )
            if showsPanel {
                Rectangle()
                    .fill(RefinedStyle.hair)
                    .frame(width: 1)
                ContextPanelView()
                    .background(RefinedStyle.referencePanel)
                    .frame(width: RefinedStyle.referencePanelWidth)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RefinedStyle.paper)
        // 这一版只有浅色配色（`RefinedStyle` 写死浅色），所以视图环境钉浅色。
        // 侧栏自己再翻成深色环境（系统 `labelColor` 要做深底上的浅字）。
        // 不动 `NSApp.appearance`：那是全局的，切走或退出时最容易漏还。不进这一版的外观由
        // `RootView.usesRefinedNoteWindow` 挡住 —— 深色下根本不换根视图。
        .environment(\.colorScheme, .light)
        // 右栏默认收起。菜单命令（⌘⌥A、⌘⇧Q）只改页签，不开面板；到这里收一次「打开」请求。
        .onChange(of: app.referencePanelRequests) { _, _ in
            openReferencePanel()
        }
        .onChange(of: app.isNarrowWindow) { _, isNarrow in
            if !isNarrow { showsReferencePopover = false }
        }
        .toolbar { toolbar }
    }

    /// 打开右栏：宽窗用固定栏，窄窗用浮层（同一份 `ContextPanelView`）。
    private func openReferencePanel() {
        if app.isNarrowWindow {
            showsReferencePopover = true
        } else {
            showsReferencePanel = true
        }
    }

    // MARK: - 工具栏

    /// 工具栏沿用窗口的原生工具条（`.unifiedCompact`）：侧栏与前进后退在左，
    /// 打开笔记居中，新建 / 更多 / 引用在右。每个按钮都走应用已有的动作。
    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button {
                app.toggleListPane()
            } label: {
                Image(systemName: showsSidebar ? "sidebar.left" : "sidebar.right")
            }
            .help(showsSidebar ? "收起列表栏 ⌘⌥L" : "显示列表栏 ⌘⌥L")
            .accessibilityLabel(showsSidebar ? "收起列表栏" : "显示列表栏")
            .accessibilityIdentifier("refined-toggle-list")

            Button {
                app.goBack()
            } label: {
                Image(systemName: "chevron.backward")
            }
            .disabled(!app.canGoBack)
            .help("后退 ⌘[")
            .accessibilityLabel("后退")

            Button {
                app.goForward()
            } label: {
                Image(systemName: "chevron.forward")
            }
            .disabled(!app.canGoForward)
            .help("前进 ⌘]")
            .accessibilityLabel("前进")
        }

        ToolbarItem(placement: .principal) {
            quickOpenEntry
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                app.newInActiveModule()
            } label: {
                Image(systemName: "square.and.pencil")
            }
            .help("新建笔记 ⌘N")
            .accessibilityLabel("新建笔记")

            Menu {
                Toggle("大纲", isOn: $isOutlineVisible)
                Divider()
                Button("重命名笔记…") { app.isShowingRenameSheet = true }
                    .disabled(app.current == nil)
                Button("编辑别名…") { app.isShowingAliasSheet = true }
                    .disabled(app.current == nil)
                Button("整理未链接提及…") {
                    app.refreshMentionGroups()
                    app.isShowingMentionsSheet = true
                }
                Divider()
                Button("立即保存") { app.flushPendingSave() }
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuIndicator(.hidden)
            .help("更多")
            .accessibilityLabel("更多")

            Button {
                toggleReferencePanel(app: app, showsPanel: $showsReferencePanel, showsPopover: $showsReferencePopover)
            } label: {
                Label("引用", systemImage: isReferenceOpen ? "sidebar.trailing" : "sidebar.leading")
            }
            .help(isReferenceOpen ? "收起引用面板" : "查看引用与连接")
            .accessibilityLabel(isReferenceOpen ? "收起引用面板" : "查看引用与连接")
            .accessibilityIdentifier("refined-toggle-references")
        }
    }

    private var quickOpenEntry: some View {
        Button {
            app.isShowingQuickOpen = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .medium))
                Text("打开笔记")
                    .font(.system(size: 12))
                Text("⌘P")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .frame(minWidth: 190)
            .background(
                RoundedRectangle(cornerRadius: Tokens.Radius.row, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("打开笔记 ⌘P")
        .accessibilityLabel("打开笔记")
    }
}

/// 引用入口的开关规则：工具栏按钮与标题下的引用入口共用这一份。
///
/// 收起时打开；打开在别的页签时切回「详情」；已经在「详情」时收起。
/// 少了切页签这一步，用户上次开过 AI 时点「N 处引用」会看到 AI 面板，看不到引用。
enum RefinedReferenceEntry {
    /// 点一次之后两个开关的状态，以及要不要把右栏页签切到「详情」。
    struct State: Equatable {
        var showsPanel: Bool
        var showsPopover: Bool
        /// `false` 表示页签已经是详情，不用再写设置。
        var switchesToDetails: Bool
    }

    /// - Parameters:
    ///   - isNarrow: 窄窗走浮层，宽窗走固定栏。
    ///   - showsPanel: 宽窗右栏现在是否展开。
    ///   - showsPopover: 窄窗浮层现在是否展开。
    ///   - tab: 右栏当前页签。
    static func afterToggle(
        isNarrow: Bool,
        showsPanel: Bool,
        showsPopover: Bool,
        tab: AISettings.PanelTab
    ) -> State {
        let isOpen = isNarrow ? showsPopover : showsPanel
        if isOpen && tab == .details {
            return State(
                showsPanel: isNarrow ? showsPanel : false,
                showsPopover: isNarrow ? false : showsPopover,
                switchesToDetails: false
            )
        }
        return State(
            showsPanel: isNarrow ? showsPanel : true,
            showsPopover: isNarrow ? true : showsPopover,
            switchesToDetails: tab != .details
        )
    }
}

@MainActor
private func toggleReferencePanel(
    app: AppState,
    showsPanel: Binding<Bool>,
    showsPopover: Binding<Bool>
) {
    let next = RefinedReferenceEntry.afterToggle(
        isNarrow: app.isNarrowWindow,
        showsPanel: showsPanel.wrappedValue,
        showsPopover: showsPopover.wrappedValue,
        tab: app.aiPanel
    )
    if next.switchesToDetails { app.setAIPanel(.details) }
    showsPanel.wrappedValue = next.showsPanel
    showsPopover.wrappedValue = next.showsPopover
}

// MARK: - 侧栏

/// 深松绿侧栏：模块菜单、范围与标签、搜索、笔记列表、新建。
///
/// 全部动作走 `AppState`：`selectModule` / `applyScope` / `select` / `newInActiveModule`，
/// 与模块栏、列表栏同一套入口。
private struct RefinedSidebar: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        // 行只算一次：`visibleSummaries()` 每次调用都会查库，body 里连叫三次就是三遍。
        let rows = app.visibleSummaries()
        VStack(alignment: .leading, spacing: 0) {
            moduleMenu
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 14)
            searchField
                .padding(.horizontal, 14)
            scopeRow
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 6)
            noteList(rows)
            newNoteRow
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RefinedStyle.sidebar)
        // 侧栏是深底，而主窗口整体钉在浅色（见 `RefinedNoteWindow`）。`Menu` 的标签
        // 不走 `foregroundStyle`，用的是系统 `labelColor`：浅色外观下就是近黑，
        // 深绿底上读不出来，范围计数也一样被藏掉。这一层只把系统色翻成深色外观。
        .environment(\.colorScheme, .dark)
    }

    // MARK: 模块

    /// 模块切换收进这一条菜单（设计说明）。选中别的模块后主窗口回到现有四栏骨架。
    private var moduleMenu: some View {
        Menu {
            ForEach(AppModule.allCases) { module in
                Button {
                    app.selectModule(module)
                } label: {
                    if module == app.nav.active {
                        Label(module.title, systemImage: "checkmark")
                    } else {
                        Text(module.title)
                    }
                }
            }
        } label: {
            // 箭头由 `.borderlessButton` 自带的指示器画（在文字左侧，颜色跟随系统色），
            // 不再自画一个：两套箭头会并排出现。
            Text(app.nav.active.title)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(RefinedStyle.sidebarInk)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("切换模块（当前\(app.nav.active.title)）")
        .accessibilityLabel("切换模块，当前 \(app.nav.active.title)")
    }

    // MARK: 搜索

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(RefinedStyle.sidebarInk2)
                .accessibilityHidden(true)
            TextField("", text: Binding(
                get: { app.searchQuery },
                set: { app.searchQuery = $0 }
            ))
            .textFieldStyle(.plain)
            .font(.system(size: 12.5))
            .foregroundStyle(RefinedStyle.sidebarInk)
            .overlay(alignment: .leading) {
                if app.searchQuery.isEmpty {
                    Text("搜索笔记")
                        .font(.system(size: 12.5))
                        .foregroundStyle(RefinedStyle.sidebarInk2)
                        .allowsHitTesting(false)
                }
            }
            .accessibilityIdentifier("refined-search")

            if !app.searchQuery.isEmpty {
                Button {
                    app.searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(RefinedStyle.sidebarInk2)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(RefinedStyle.sidebarField)
        )
    }

    // MARK: 范围与标签

    private struct ScopeEntry {
        let title: String
        let count: Int
        let scope: NoteScope
    }

    private var scopeEntries: [ScopeEntry] {
        [
            ScopeEntry(title: "全部", count: app.noteCount, scope: .all),
            ScopeEntry(title: "孤儿笔记", count: app.orphanCount, scope: .orphans),
        ]
    }

    private var scopeCount: Int {
        switch app.nav.noteScope {
        case .all: return app.noteCount
        case .orphans: return app.orphanCount
        case .tag(let name): return app.tags.first { $0.name == name }?.count ?? 0
        }
    }

    private var scopeMenu: some View {
        Menu {
            ForEach(scopeEntries, id: \.title) { entry in
                Button {
                    app.applyScope(.note(entry.scope))
                } label: {
                    Text("\(entry.title)  \(entry.count)")
                }
            }
            if !app.tags.isEmpty {
                Divider()
                ForEach(app.tags, id: \.name) { tag in
                    Button {
                        app.applyScope(.note(.tag(tag.name)))
                    } label: {
                        Text("#\(tag.name)  \(tag.count)")
                    }
                }
            }
        } label: {
            // 标签里的第二段文字（计数）在 `.borderlessButton` 的菜单标签里会被丢掉：
            // 计数放到菜单外，作为同一行的普通文字。
            Text(app.nav.scope.title)
                .font(.system(size: 12.5, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(RefinedStyle.sidebarInk2)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("筛选范围与标签（当前\(app.nav.scope.title)，\(scopeCount) 篇）")
        .accessibilityLabel("筛选范围，当前 \(app.nav.scope.title) \(scopeCount) 篇")
    }

    /// 范围行：菜单 + 右侧计数。计数不进菜单标签（见 `scopeMenu`）。
    private var scopeRow: some View {
        HStack(spacing: 8) {
            scopeMenu
            Spacer(minLength: 8)
            Text("\(scopeCount) 篇")
                .font(.system(size: 11))
                .foregroundStyle(RefinedStyle.sidebarInk2)
                .fixedSize()
        }
    }

    // MARK: 列表

    private func noteList(_ rows: [NoteSummary]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if rows.isEmpty {
                        emptyRow
                    } else {
                        ForEach(rows) { note in
                            Button {
                                app.select(note.id)
                            } label: {
                                RefinedNoteRow(note: note, isSelected: note.id == app.selection)
                            }
                            .buttonStyle(.plain)
                            .help(note.title)
                            // 稳定 id：`ScrollViewReader` 按它把选中行滚进视口。
                            .id(note.id)
                            .contextMenu {
                                Button("删除笔记", role: .destructive) {
                                    app.deleteNote(id: note.id)
                                }
                            }
                            if note.id != rows.last?.id {
                                Rectangle()
                                    .fill(RefinedStyle.sidebarHair)
                                    .frame(height: 1)
                                    .padding(.leading, 16)
                            }
                        }
                    }
                }
                .padding(.bottom, 10)
            }
            .frame(maxHeight: .infinity)
            // ↑↓ 在列表里挪选中（原生列表的键盘路径）。只有这一栏拿到键盘焦点时生效，
            // 正文输入不受影响：这里只登记两个方向键，其余按键原样交下去。
            .focusable()
            .onKeyPress(.upArrow) {
                moveSelection(-1, rows: rows)
                return .handled
            }
            .onKeyPress(.downArrow) {
                moveSelection(1, rows: rows)
                return .handled
            }
            .accessibilityLabel("笔记列表")
            // 启动、快速打开、外部选择、切范围/搜索之后都要把选中行带到视口里，
            // 否则选中行停在列表底外，右栏在讲一篇看不见的笔记。
            .onAppear { revealSelection(rows, proxy: proxy) }
            .onChange(of: app.selection) { _, _ in revealSelection(rows, proxy: proxy) }
            .onChange(of: rows.map(\.id)) { _, _ in revealSelection(rows, proxy: proxy) }
        }
    }

    /// ↑↓ 移动选中。规则在 `RefinedSelection.step`（纯函数，有单测）。
    private func moveSelection(_ delta: Int, rows: [NoteSummary]) {
        guard let id = RefinedSelection.step(current: app.selection, ids: rows.map(\.id), delta: delta),
              id != app.selection
        else { return }
        app.select(id)
    }

    /// 把选中行滚到视口中部。目标被范围或搜索排除时不滚（保持用户当前的位置）。
    private func revealSelection(_ rows: [NoteSummary], proxy: ScrollViewProxy) {
        guard let id = app.selection, rows.contains(where: { $0.id == id }) else { return }
        // 行是懒建的：刚启动/刚切范围这一拍还没铺开，`scrollTo` 会落空。
        // 先投一帧，再补几次晚一点的（列表异步刷新时的兵底）。
        for delay in [0.0, 0.15, 0.45, 0.9] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                proxy.scrollTo(id, anchor: .center)
            }
        }
    }

    private var emptyRow: some View {
        Text(emptyListText)
            .font(.system(size: 12))
            .foregroundStyle(RefinedStyle.sidebarInk2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
    }

    private var emptyListText: String {
        if !app.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "没有命中"
        }
        if case .tag = app.nav.noteScope, app.noteCount > 0 {
            return "这个标签下没有笔记"
        }
        return app.noteCount == 0 ? "还没有笔记。按 ⌘N 开始。" : "这个范围里没有笔记"
    }

    // MARK: 新建

    private var newNoteRow: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(RefinedStyle.sidebarHair)
                .frame(height: 1)
            Button {
                app.newInActiveModule()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .semibold))
                    Text("新建笔记")
                        .font(.system(size: 12))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(RefinedStyle.sidebarInk2)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("新建笔记 ⌘N")
            .accessibilityIdentifier("refined-new-note")
        }
    }
}

/// 侧栏的一行：标题最多两行、正文片段一行；选中行有底色、左缘竖线与勾。
private struct RefinedNoteRow: View {
    let note: NoteSummary
    let isSelected: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(note.title)
                    .font(Tokens.serif(14, isSelected ? .semibold : .regular))
                    .foregroundStyle(RefinedStyle.sidebarInk)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if !note.snippet.isEmpty {
                    Text(note.snippet)
                        .font(.system(size: 11))
                        .foregroundStyle(RefinedStyle.sidebarInk2)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            Spacer(minLength: 0)
            if isSelected {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(RefinedStyle.sidebarBar)
                    .padding(.top, 2)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: Tokens.Radius.row, style: .continuous)
                    .fill(RefinedStyle.sidebarRowSelected)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
            }
        }
        .overlay(alignment: .leading) {
            if isSelected {
                Capsule()
                    .fill(RefinedStyle.sidebarBar)
                    .frame(width: 3, height: 26)
                    .padding(.leading, 11)
            }
        }
        .contentShape(Rectangle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - 正文列

/// 正文列：大标题 + 常用元数据 + 引用入口，下面接现有编辑器。
///
/// 标题块与编辑器同宽同位：编辑器把正文列居中排（`updateColumnLayout`），这里按同一口径
/// 算出列宽与左缘，标题因此正好压在正文左缘上。切右栏 / 开浮层都只改可用宽，
/// 列宽仍取 34 em 上限，正文不会重新换行。
private struct RefinedNoteColumn: View {
    @EnvironmentObject private var app: AppState
    @Binding var showsReferencePanel: Bool
    @Binding var showsReferencePopover: Bool
    @AppStorage("silvics.editor.outlineVisible") private var isOutlineVisible = false

    var body: some View {
        VStack(spacing: 0) {
            if let note = app.current {
                titleBlock(note)
                columnRule
                editor(for: note)
            } else {
                emptyState
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RefinedStyle.paper)
    }

    // MARK: 标题与元数据

    private var columnWidth: CGFloat? {
        // 列宽上限关掉时正文铺满可用宽，标题块也铺满，左缘仍然对得上。
        app.appearance.lineWidthEnabled ? app.appearance.columnCap + RefinedStyle.editorSideChrome : nil
    }

    private func titleBlock(_ note: Note) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                app.isShowingRenameSheet = true
            } label: {
                Text(note.title)
                    .font(Tokens.serif(RefinedStyle.titleSize, .semibold))
                    .foregroundStyle(RefinedStyle.ink)
                    .multilineTextAlignment(.leading)
                    .lineSpacing(5)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!note.noteType.titleEditable)
            .help(note.noteType.titleEditable ? "重命名笔记…" : "日记的标题就是日期，不能改。")
            .accessibilityLabel("标题：\(note.title)")
            .accessibilityHint("重命名")

            metadataRow(note)
        }
        .padding(.horizontal, RefinedStyle.textInset)
        .padding(.top, 26)
        .padding(.bottom, 12)
        .frame(maxWidth: columnWidth ?? .infinity, alignment: .leading)
    }

    private func metadataRow(_ note: Note) -> some View {
        HStack(spacing: 8) {
            statusMenu(note)
            if let tag = firstTag(of: note) {
                Text("·")
                    .foregroundStyle(RefinedStyle.ink2)
                Text("#\(tag)")
                    .foregroundStyle(RefinedStyle.ink2)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            referenceEntry
        }
        .font(.system(size: 12.5))
    }

    /// 成熟度。与 `EditorPane` 头部的状态菜单同一个动作。
    private func statusMenu(_ note: Note) -> some View {
        Menu {
            ForEach(NoteStatus.allCases, id: \.self) { status in
                Button {
                    app.updateStatus(status)
                } label: {
                    Label(status.label, systemImage: status.symbolName)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: note.status.symbolName)
                    .font(.system(size: 11))
                Text(note.status.label)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
            }
            .foregroundStyle(RefinedStyle.ink2)
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("成熟度")
        .accessibilityLabel("成熟度：\(note.status.label)")
    }

    /// 正文里的第一个标签。概念笔记的标签在正文里（`tagsInBody`），剪藏读 `note.tags`。
    private func firstTag(of note: Note) -> String? {
        let names = note.noteType.tagsInBody
            ? TagScanner.scan(note.body).map(\.name)
            : note.tagNames
        return names.first
    }

    /// 引用入口。宽窗开右栏，窄窗开原生 popover（`Esc` 与焦点由 NSPopover 自己处理）。
    private var referenceEntry: some View {
        Button {
            toggleReferencePanel(app: app, showsPanel: $showsReferencePanel, showsPopover: $showsReferencePopover)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "link")
                    .font(.system(size: 11))
                Text("\(app.backlinks.count) 处引用")
                    .monospacedDigit()
            }
            .foregroundStyle(RefinedStyle.ink2)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: Tokens.Radius.row, style: .continuous)
                    .fill(isReferenceOpen ? Tokens.selectedFill : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("查看引用与连接")
        .accessibilityLabel("\(app.backlinks.count) 处引用")
        .accessibilityIdentifier("refined-reference-entry")
        .popover(isPresented: $showsReferencePopover, arrowEdge: .bottom) {
            ContextPanelView()
                .frame(width: RefinedStyle.popoverSize.width, height: RefinedStyle.popoverSize.height)
        }
    }

    private var isReferenceOpen: Bool {
        showsReferencePopover || (showsReferencePanel && !app.isNarrowWindow)
    }

    /// 标题与正文之间的薄分割线，宽度与正文列一致。
    private var columnRule: some View {
        Rectangle()
            .fill(RefinedStyle.hair)
            .frame(height: 1)
            .padding(.horizontal, RefinedStyle.textInset)
            .frame(maxWidth: columnWidth ?? .infinity)
    }

    // MARK: 编辑区

    /// 现有编辑器。`id(note.id)` 与四栏骨架一致：换笔记才重建，切右栏 / 开浮层都不重建。
    @ViewBuilder
    private func editor(for note: Note) -> some View {
        if note.type == NoteTypes.clipID {
            ClipReaderView(note: note, isOutlineVisible: isOutlineVisible)
                .id(note.id)
        } else {
            OutlinedEditorView(
                editor: EditorPaneFactory.noteEditor(
                    app: app,
                    note: note,
                    paperColor: RefinedStyle.paperNSColor
                ),
                isOutlineVisible: isOutlineVisible
            )
            .id(note.id)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "note.text")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(RefinedStyle.ink2.opacity(0.5))
            Text(app.noteCount == 0 ? "还没有笔记。按 ⌘N 开始。" : "选一条笔记")
                .font(.system(size: 13))
                .foregroundStyle(RefinedStyle.ink2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
