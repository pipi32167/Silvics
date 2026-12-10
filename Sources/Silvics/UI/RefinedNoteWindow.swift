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

    /// 仅 DEBUG：`SILVICS_REFINED_PANEL=open|outline|ai` 让右栏一开始就展开到指定页签
    /// （离屏通道点不到工具栏按钮）。`open` 与 `1` 都是「连接」。
    static var startingPanel: AISettings.PanelTab? {
        #if DEBUG
        let raw = value("SILVICS_REFINED_PANEL")
        switch raw {
        case "1", "open", "links", "details": return .details
        case "outline": return .outline
        case "ai": return .ai
        default: return nil
        }
        #else
        return nil
        #endif
    }

    /// 仅 DEBUG：`SILVICS_REFINED_OUTLINE_JUMP=<标题关键字>` 打开「大纲」页签后自动跳一次。
    /// 离屏通道点不到大纲行，这条走与点击相同的闭包。
    static var outlineJumpKeyword: String? {
        #if DEBUG
        let raw = value("SILVICS_REFINED_OUTLINE_JUMP")
        return raw.isEmpty ? nil : raw
        #else
        return nil
        #endif
    }

    private static func value(_ name: String) -> String {
        ProcessInfo.processInfo.environment[name]?
            .trimmingCharacters(in: .whitespaces).lowercased() ?? ""
    }

    private static func flag(_ name: String) -> Bool {
        let raw = value(name)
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

/// 精修稿的视觉取值。只给这一版笔记窗口与它的右栏（`RefinedReferencePanel`）用，不进 `Tokens`：
/// 公共主题不跟着换色。
///
/// 数值与设计说明一一对应：侧栏 254 pt `#202D28`、右栏 302 pt `#F4F3ED`、
/// 正文纸面 `#FFFDF8`、标题 33 pt 宋体。只做了浅色；深色需另行配色。
enum RefinedStyle {

    // MARK: - 尺寸

    static let sidebarWidth: CGFloat = 254
    static let referencePanelWidth: CGFloat = 302
    /// 右栏页签条的高度：文字与 2 pt 下划线都在其中（精修稿 `#F4F3ED` 右栏的页签条约 54 pt）。
    static let panelTabBarHeight: CGFloat = 54
    /// 大标题字号（设计说明：33 pt 宋体）。
    static let titleSize: CGFloat = 33
    /// 编辑器两侧的固定留白（见上一条，两侧各一份）。正文列宽 = 上限 + 这一份。
    ///
    /// 注意：标题块不再按这个常数内缩，而是按 `EditorColumnLayout` 算出的真实正文左缘
    /// （见 `RefinedNoteColumn.columnGeometry`）。宽表把列撑开或窗口很宽时，两者会差出一大截。
    static let editorSideChrome: CGFloat = 66
    /// 右栏浮层（窄窗的引用浮层）的内容尺寸。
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
    /// 标题下的薄分割线、右栏的分隔线。精修稿取色 `#E1E0D7`。
    static let hair = Color(srgb: 0xE7E4DA)
    static let panelHair = Color(srgb: 0xE1E0D7)
    /// 正文区主要文字（标题、元数据）。
    static let ink = Color(srgb: 0x1F221D)
    static let ink2 = Color(srgb: 0x6B7063)

    // MARK: - 右栏（精修稿 `02-查看连接.png` 取色）

    /// 右栏条目与分组标题。对右栏底色 12.8∶1。
    static let panelInk = Color(srgb: 0x252C29)
    /// 右栏的次要文字：未选中页签、计数、提示、图标。对右栏底色 6.1∶1。
    static let panelInk2 = Color(srgb: 0x555D56)
    /// 右栏的强调色：选中页签、下划线、原文片段、引用的笔记。对右栏底色 6.95∶1。
    static let panelAccent = Color(srgb: 0x325B45)
    /// 原文片段左侧的竖线。对右栏底色 3.03∶1（识别「这是引用的原文」所需的图形，按 3∶1 取）。
    static let panelQuoteBar = Color(srgb: 0x7C9184)
    /// 大纲行的悬停底色。
    static let panelHover = Color(srgb: 0xEBEAE3)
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

    /// 宽窗的右栏。默认收起（设计说明）。窄窗不看它，走 popover。
    @State private var showsReferencePanel = RefinedUI.startingPanel != nil
    /// 窄窗的引用浮层。锚在标题下方的引用入口上。
    @State private var showsReferencePopover = false
    /// 大纲页签的跳转参数。宽窗固定栏与窄窗浮层共用一样东西：它们跳到同一个编辑器。
    @State private var outlineJump: EditorOutlineJump?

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
                showsReferencePopover: $showsReferencePopover,
                outlineJump: $outlineJump,
                onOutlineJump: { heading in jump(to: heading, closesPopover: true) }
            )
            if showsPanel {
                Rectangle()
                    .fill(RefinedStyle.panelHair)
                    .frame(width: 1)
                RefinedReferencePanel(onJumpHeading: { heading in jump(to: heading, closesPopover: false) })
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
        // 换笔记：上一条的大纲跳转参数不能带到下一条（两条正文一模一样时会误用旧偏移）。
        .onChange(of: app.current?.id) { _, _ in
            outlineJump = nil
            #if DEBUG
            RefinedDebugHooks.resetOutlineJump()
            #endif
        }
        // 收起右栏 / 关掉浮层之后要能接着写：把键盘焦点交回正文（见 `RefinedEditorFocus`）。
        .onChange(of: isReferenceOpen) { _, open in
            if !open { RefinedEditorFocus.restoreSoon(to: app.current?.body) }
        }
        .task {
            // `SILVICS_REFINED_PANEL=open|outline|ai`：取证时直接把右栏摆在目标页签。
            // 窗口宽度要等 `SILVICS_WINDOW_SIZE` 真应用完才知道，所以延后一拍再决定开固定栏还是浮层。
            guard let tab = RefinedUI.startingPanel else { return }
            app.setAIPanel(tab)
            try? await Task.sleep(nanoseconds: 600_000_000)
            openReferencePanel()
        }
        .toolbar { toolbar }
    }

    /// 打开右栏：宽窗用固定栏，窄窗用浮层（同一份 `RefinedReferencePanel`）。
    private func openReferencePanel() {
        if app.isNarrowWindow {
            showsReferencePopover = true
        } else {
            showsReferencePanel = true
        }
    }

    /// 大纲页签里点了一条标题：构造跳转参数交给编辑器。
    ///
    /// - Parameter closesPopover: 窄窗传 true（跳完收起浮层，看得见落点）；宽窗保持页签打开。
    private func jump(to heading: OutlineHeading, closesPopover: Bool) {
        guard let note = app.current else { return }
        outlineJump = RefinedPanelFormat.outlineJump(to: heading, in: note.body)
        if closesPopover, app.isNarrowWindow { showsReferencePopover = false }
    }

    /// 「大纲」菜单动作：把右栏切到「大纲」页签，并把右栏叫出来。
    private func openOutlineTab() {
        app.setAIPanel(.outline)
        openReferencePanel()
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
                // 大纲从这个菜单搬到右栏的「大纲」页签（精修稿）。原窗口编辑区内的大纲
                // 仍由它自己的开关控制，两套互不影响。
                Button("大纲") { openOutlineTab() }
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

/// 把键盘焦点交回正文编辑器。
///
/// 右栏的页签、出链、关闭按钮都不是写作动作：点完要么继续写，要么在 AI 输入框里写。
/// 交回去的只能是「正文那个 `NSTextView`」——按正文原文找（`AppState.editorTextView`），
/// 不会把侧栏搜索框的 field editor 当成编辑区。
@MainActor
enum RefinedEditorFocus {
    static func restore(to body: String, in window: NSWindow?) {
        guard let window, let root = window.contentView,
              let textView = AppState.editorTextView(in: root, matching: body)
        else { return }
        window.makeFirstResponder(textView)
    }

    /// 下一轮 runloop 再交：浮层关闭、页签重建这些都在当前更新里，现在就抢焦点会被盖回去。
    static func restoreSoon(to body: String?) {
        guard let body else { return }
        DispatchQueue.main.async {
            restore(to: body, in: NSApp.keyWindow ?? NSApp.mainWindow)
        }
    }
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
            scopeRow(searchHits: rows.count)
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

    /// 范围菜单。标签允许省略（标签名可以很长），全文靠`.help`与旁白读全。
    private func scopeMenu(_ count: RefinedPanelFormat.ScopeCount) -> some View {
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
            // 这里不给 `.fixedSize()`：标签名可以很长，定宽会把计数顶出侧栏；
            // 让它拿剩余宽并省略，悬停/旁白读全文（`RefinedPanelFormat.scopeDescription`）。
            Text(app.nav.scope.title)
                .font(.system(size: 12.5, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(RefinedStyle.sidebarInk2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .help(RefinedPanelFormat.scopeDescription(title: app.nav.scope.title, count: count))
        .accessibilityLabel(RefinedPanelFormat.scopeDescription(title: app.nav.scope.title, count: count))
    }

    /// 范围行：菜单 + 右侧计数。计数不进菜单标签（见 `scopeMenu`）。
    ///
    /// 计数占最右一格且位置固定：标签变长、搜索词变长都不会把它挤走。
    /// 搜索时数字换成命中数（`RefinedPanelFormat.scopeCount`）——
    /// 范围总量这时和列表对不上，读起来像「搜索没生效」。
    private func scopeRow(searchHits: Int) -> some View {
        let isSearching = !app.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let count = RefinedPanelFormat.scopeCount(
            scopeTotal: scopeCount,
            searchHits: searchHits,
            isSearching: isSearching
        )
        return HStack(spacing: 8) {
            scopeMenu(count)
                .layoutPriority(0)
            Text(count.text)
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(RefinedStyle.sidebarInk2)
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 44, alignment: .trailing)
                .layoutPriority(1)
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
///
/// 三处留白互相牵制，改一个要看另两个：竖线右缘 `6 + 3`、文字左缘 `16`（与其余行同一份
/// 内缩，切换选中时标题不左右跳）、勾选位恒占宽（不占宽的勾会把正文宽度挤窄，长标题在
/// 点中/取消的那一刻换行）。底色内缩 6 让竖线贴住底色左缘，上下各留 2 与行间细线分开。
private struct RefinedNoteRow: View {
    let note: NoteSummary
    let isSelected: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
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
            // 勾始终在位，只切透明度：它一变宽，选中/取消选中时标题的可用宽度跟着变，
            // 长标题会在切换那一刻重排。未选中时也要对旁白隐藏，否则每行都被读成「勾」。
            Image(systemName: "checkmark")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(RefinedStyle.sidebarBar)
                .padding(.top, 2)
                .opacity(isSelected ? 1 : 0)
                .accessibilityHidden(!isSelected)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: Tokens.Radius.row, style: .continuous)
                    .fill(RefinedStyle.sidebarRowSelected)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
            }
        }
        .overlay(alignment: .leading) {
            if isSelected {
                Capsule()
                    .fill(RefinedStyle.sidebarBar)
                    .frame(width: 3, height: 26)
                    .padding(.leading, 6)
            }
        }
        .contentShape(Rectangle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - 正文列

/// 正文列：大标题 + 常用元数据 + 引用入口，下面接现有编辑器。
///
/// 标题块与正文同宽同位：两边都读 `EditorColumnLayout` 这一份列几何（列宽上限、居中后的
/// 两侧留白、宽表撑开都在里面）。切右栏 / 开浮层只改可用宽，列宽仍取 34 em 上限，正文不重排。
private struct RefinedNoteColumn: View {
    @EnvironmentObject private var app: AppState
    @Binding var showsReferencePanel: Bool
    @Binding var showsReferencePopover: Bool
    /// 大纲页签的跳转参数（由 `RefinedNoteWindow` 持有：宽窗固定栏与窄窗浮层是同一个面板）。
    @Binding var outlineJump: EditorOutlineJump?
    /// 浮层里点大纲：先跳转，再收起浮层。
    var onOutlineJump: (OutlineHeading) -> Void

    /// 编辑器报上来的可见宽。与正文列几何同一份真值（外层容器宽在「一直显示滚动条」时会差一条）。
    /// 还没报上来之前先用容器宽，首帧差不出一个像素。
    @State private var editorViewport: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            if let note = app.current {
                GeometryReader { proxy in
                    let viewport = editorViewport > 1 ? editorViewport : proxy.size.width
                    VStack(spacing: 0) {
                        titleBlock(note, viewport: viewport)
                        columnRule(note, viewport: viewport)
                        editor(for: note)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            } else {
                emptyState
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RefinedStyle.paper)
    }

    // MARK: 标题与元数据

    /// 标题与分隔线用的列几何。与 `EditorTextView.updateColumnLayout` 同一份算术。
    private func columnGeometry(_ note: Note, viewport: CGFloat) -> EditorColumnLayout.Geometry {
        let width = max(1, viewport)
        let appearance = app.appearance
        let cap = appearance.columnCap
        // 宽表撑开：只有列宽上限生效时才算（与编辑器一致）；正文同一份 `EditorStylePlan` 缓存。
        let tableWidth: CGFloat = appearance.lineWidthEnabled
            ? EditorColumnLayout.wideTableWidth(
                blocks: EditorStylePlan.plan(for: note.body).tables,
                text: note.body,
                cap: cap,
                availableWidth: EditorColumnLayout.normalTextWidth(
                    viewport: width,
                    cap: cap,
                    limitsLineWidth: true
                ),
                wrapEnabled: EditorTextView.defaultTableWrapEnabled
            )
            : 0
        return EditorColumnLayout.geometry(
            viewport: width,
            cap: cap,
            limitsLineWidth: appearance.lineWidthEnabled,
            wideTableWidth: tableWidth
        )
    }

    private func titleBlock(_ note: Note, viewport: CGFloat) -> some View {
        let inset = columnGeometry(note, viewport: viewport).contentInset
        return VStack(alignment: .leading, spacing: 10) {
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
        .padding(.leading, inset)
        .padding(.trailing, inset)
        .padding(.top, 26)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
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
            // 窄窗浮层与宽窗固定栏是同一个面板（精修稿 `04-窄窗查看连接.png`）。
            // 大纲在这里点完要关掉浮层：不关的话落点在浮层背后，看不见跳到了哪里。
            RefinedReferencePanel(onJumpHeading: { heading in onOutlineJump(heading) })
                .frame(width: RefinedStyle.popoverSize.width, height: RefinedStyle.popoverSize.height)
        }
    }

    private var isReferenceOpen: Bool {
        showsReferencePopover || (showsReferencePanel && !app.isNarrowWindow)
    }

    /// 标题与正文之间的薄分割线，宽度与正文列一致（同一份 `EditorColumnLayout` 几何）。
    private func columnRule(_ note: Note, viewport: CGFloat) -> some View {
        let inset = columnGeometry(note, viewport: viewport).contentInset
        return Rectangle()
            .fill(RefinedStyle.hair)
            .frame(height: 1)
            .padding(.horizontal, inset)
            .frame(maxWidth: .infinity)
    }

    // MARK: 编辑区

    /// 现有编辑器。`id(note.id)` 与四栏骨架一致：换笔记才重建，切右栏 / 开浮层 / 切页签都不重建。
    @ViewBuilder
    private func editor(for note: Note) -> some View {
        if note.type == NoteTypes.clipID {
            // 剪藏阅读页自带大纲栏；精修稿只用于笔记模块，剪藏不进这一条（列表 `inMainList = false`）。
            ClipReaderView(note: note, isOutlineVisible: false)
                .id(note.id)
        } else {
            noteEditor(for: note)
                .id(note.id)
        }
    }

    /// 不用 `OutlinedEditorView`：精修稿的大纲在右栏页签里，编辑区内不再留 156 pt 的侧栏
    /// （精修稿 `02-查看连接.png` 的正文列宽就靠这一点保持）。
    private func noteEditor(for note: Note) -> NoteEditorView {
        var editor = EditorPaneFactory.noteEditor(app: app, note: note, paperColor: RefinedStyle.paperNSColor)
        editor.outlineJump = outlineJump
        editor.onViewportWidthChange = { width in editorViewport = width }
        return editor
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
