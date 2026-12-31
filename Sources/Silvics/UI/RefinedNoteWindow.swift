import AppKit
import SwiftUI

/// issue #100 的「新版主窗口」，issue #108 起统一承载笔记、日记、待办与剪藏。
///
/// 开关是 `视图 → 试用新版笔记界面`，值落 `UserDefaults`（`RefinedNoteWindowSettings`）。
/// 从没关过的一律走新版；显式关掉过就记住，旧的四栏骨架（`RootView.split`）仍在，随时可回。
///
/// 结构：深松绿侧栏（模块菜单、范围、搜索、模块列表）｜正文列（大标题、模块元数据、现有编辑器）
/// ｜右栏（默认收起，宽窗固定 302 pt，窄窗同一份面板改浮层）。
/// 900×560 这类窄窗默认收起侧栏，面板改开原生 popover：编辑器不重建，正文不重排。

/// 新版窗口的落盘键。菜单（`SilvicsApp`）与 `RootView` 订阅同一个键。
enum RefinedNoteWindowSettings {
    static let defaultsKey = "silvics.editor.refinedNoteWindow"

    /// 已存的值 → 要不要用新版。没写过（新装、从没关过）按开处理（issue #108）。
    static func resolveEnabled(stored: Any?) -> Bool {
        (stored as? Bool) ?? true
    }

    /// 当前开关。读失败或没写过都算开；显式关掉过的返回 false。
    static var isEnabled: Bool {
        resolveEnabled(stored: UserDefaults.standard.object(forKey: defaultsKey))
    }
}

/// 新版界面的启动期开关。正式开关见 `RefinedNoteWindowSettings`；这里只剩取证的强制入口。
enum RefinedUI {
    /// 仅 DEBUG：`SILVICS_REFINED_UI=1` 强制打开同一个界面，供截图取证复现。
    ///
    /// 它盖过「用户开关」那一路，不盖任何别的东西：深浅外观都走这一版。
    static var isForcedByEnvironment: Bool {
        #if DEBUG
        return flag("SILVICS_REFINED_UI")
        #else
        return false
        #endif
    }

    /// 仅 DEBUG：`SILVICS_REFINED_PANEL=open|outline|ai` 让右栏一开始就展开到指定页签
    /// （离屏通道点不到工具栏按钮）。`open` 与 `1` 都是「连接」（剪藏为「资料」）。
    static var startingPanel: AISettings.PanelTab? {
        #if DEBUG
        let raw = value("SILVICS_REFINED_PANEL")
        switch raw {
        case "1", "open", "links", "details": return .details
        case "outline": return .outline
        case "annotations": return .annotations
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

/// 新版窗口的视觉取值：侧栏、纸面、右栏三块底色与各自的文字色。
///
/// 苔绿（默认主题）用概念稿的取色：浅色沿用 issue #100 的精修稿，深色按概念稿第 9 页。
/// 其余四套主题按 `Tokens` 的主题色板派生（导航、正文、右栏、描边、选中态都由主题色与
/// 墨色混合而来），不新增公共 token，也不改旧窗口。
///
/// 侧栏在浅色与深色外观下都是深的：系统菜单标签走 `labelColor`，所以侧栏自己翻成
/// 深色外观（见 `RefinedSidebar`），文字色由这里显式给。
enum RefinedStyle {

    // MARK: - 尺寸

    static let sidebarWidth: CGFloat = 254
    static let referencePanelWidth: CGFloat = 302
    /// 右栏页签条的高度：文字与 2 pt 下划线都在其中。
    static let panelTabBarHeight: CGFloat = 54
    /// 大标题字号（设计说明：33 pt 宋体）。
    static let titleSize: CGFloat = 33
    /// 右栏浮层（窄窗的详情浮层）的内容尺寸。
    static let popoverSize = CGSize(width: 302, height: 400)

    // MARK: - 调色板

    struct Palette {
        let sidebar: NSColor
        let sidebarField: NSColor
        let sidebarHair: NSColor
        let sidebarRowSelected: NSColor
        let sidebarBar: NSColor
        let sidebarInk: NSColor
        let sidebarInk2: NSColor

        let paper: NSColor
        let panel: NSColor
        let hair: NSColor
        let panelHair: NSColor
        let ink: NSColor
        let ink2: NSColor

        let panelInk: NSColor
        let panelInk2: NSColor
        let panelAccent: NSColor
        let panelQuoteBar: NSColor
        let panelHover: NSColor
    }

    /// 当前主题 + 当前深浅外观解析出的颜色。
    static var palette: Palette {
        palette(theme: Tokens.theme, dark: Tokens.isDark)
    }

    /// 指定主题与深浅外观的颜色。纯函数：单测按主题逐一核对对比度，不碰全局外观。
    static func palette(theme: AppearanceSettings.ThemeColor, dark: Bool) -> Palette {
        theme == .moss ? moss(dark: dark) : derived(theme: theme, dark: dark)
    }

    // MARK: - 颜色

    static var sidebar: Color { Color(nsColor: palette.sidebar) }
    static var sidebarField: Color { Color(nsColor: palette.sidebarField) }
    static var sidebarHair: Color { Color(nsColor: palette.sidebarHair) }
    static var sidebarRowSelected: Color { Color(nsColor: palette.sidebarRowSelected) }
    static var sidebarBar: Color { Color(nsColor: palette.sidebarBar) }
    static var sidebarInk: Color { Color(nsColor: palette.sidebarInk) }
    static var sidebarInk2: Color { Color(nsColor: palette.sidebarInk2) }

    static var paper: Color { Color(nsColor: palette.paper) }
    static var paperNSColor: NSColor { palette.paper }
    static var referencePanel: Color { Color(nsColor: palette.panel) }
    static var hair: Color { Color(nsColor: palette.hair) }
    static var panelHair: Color { Color(nsColor: palette.panelHair) }
    static var ink: Color { Color(nsColor: palette.ink) }
    static var ink2: Color { Color(nsColor: palette.ink2) }

    static var panelInk: Color { Color(nsColor: palette.panelInk) }
    static var panelInk2: Color { Color(nsColor: palette.panelInk2) }
    static var panelAccent: Color { Color(nsColor: palette.panelAccent) }
    static var panelQuoteBar: Color { Color(nsColor: palette.panelQuoteBar) }
    static var panelHover: Color { Color(nsColor: palette.panelHover) }

    // MARK: - 苔绿

    /// 苔绿浅色：issue #100 精修稿的实测取色。
    private static func moss(dark: Bool) -> Palette {
        if dark {
            // 概念稿第 9 页（深色窄窗）：纸面 #222720、右栏 #2D342B、强调 #A9D4B8。
            return Palette(
                sidebar: NSColor(srgbHex: 0x161D18),
                sidebarField: NSColor(srgbHex: 0x212A23),
                sidebarHair: NSColor(srgbHex: 0x27302A),
                sidebarRowSelected: NSColor(srgbHex: 0x2A3A31),
                sidebarBar: NSColor(srgbHex: 0xA9D4B8),
                sidebarInk: NSColor(srgbHex: 0xE8EDE6),
                sidebarInk2: NSColor(srgbHex: 0x9BA8A0),
                paper: NSColor(srgbHex: 0x222720),
                panel: NSColor(srgbHex: 0x2D342B),
                hair: NSColor(srgbHex: 0x333B32),
                panelHair: NSColor(srgbHex: 0x3A4238),
                ink: NSColor(srgbHex: 0xE7E6DC),
                ink2: NSColor(srgbHex: 0xA9AFA4),
                panelInk: NSColor(srgbHex: 0xE7E6DC),
                panelInk2: NSColor(srgbHex: 0xA9AFA4),
                panelAccent: NSColor(srgbHex: 0xA9D4B8),
                panelQuoteBar: NSColor(srgbHex: 0x8CA695),
                panelHover: NSColor(srgbHex: 0x363E35)
            )
        }
        return Palette(
            sidebar: NSColor(srgbHex: 0x202D28),
            sidebarField: NSColor(srgbHex: 0x2B3A33),
            sidebarHair: NSColor(srgbHex: 0x2C3A34),
            sidebarRowSelected: NSColor(srgbHex: 0x2E4038),
            sidebarBar: NSColor(srgbHex: 0xA8C6A0),
            sidebarInk: NSColor(srgbHex: 0xE8EDE6),
            sidebarInk2: NSColor(srgbHex: 0x9BA8A0),
            paper: NSColor(srgbHex: 0xFFFDF8),
            panel: NSColor(srgbHex: 0xF4F3ED),
            hair: NSColor(srgbHex: 0xE7E4DA),
            panelHair: NSColor(srgbHex: 0xE1E0D7),
            ink: NSColor(srgbHex: 0x1F221D),
            ink2: NSColor(srgbHex: 0x6B7063),
            panelInk: NSColor(srgbHex: 0x252C29),
            panelInk2: NSColor(srgbHex: 0x555D56),
            panelAccent: NSColor(srgbHex: 0x325B45),
            panelQuoteBar: NSColor(srgbHex: 0x7C9184),
            panelHover: NSColor(srgbHex: 0xEBEAE3)
        )
    }

    // MARK: - 其余主题

    /// 非苔绿主题从 `Tokens` 的色板派生：导航取主题色压深，纸面与右栏取主题的纸 / 面板色，
    /// 文字与描边取主题墨色与 hair。深浅两套都按所在底色重新混，不直接套苔绿的绿。
    private static func derived(theme: AppearanceSettings.ThemeColor, dark: Bool) -> Palette {
        let palette = theme.palette
        let paper = palette.paper(dark)
        let ink = palette.ink(dark)
        let ink2 = palette.ink2(dark)
        let ink3 = palette.ink3(dark)
        let accent = palette.accent(dark)
        let hair = palette.hair(dark)
        let panel = dark ? palette.panel(dark) : palette.rail(dark)

        // 导航：浅色把主题色压深，深色把主题的面板色再压深一档。两者都保证是深底。
        let sidebar = dark
            ? blended(palette.rail(dark), with: .black, fraction: 0.45)
            : blended(accent, with: .black, fraction: 0.72)
        let sidebarInk = dark ? ink : blended(.white, with: accent, fraction: 0.05)
        return Palette(
            sidebar: sidebar,
            sidebarField: blended(sidebar, with: sidebarInk, fraction: 0.10),
            sidebarHair: blended(sidebar, with: sidebarInk, fraction: 0.12),
            sidebarRowSelected: blended(sidebar, with: accent, fraction: 0.30),
            sidebarBar: dark ? accent : blended(accent, with: .white, fraction: 0.55),
            sidebarInk: sidebarInk,
            sidebarInk2: blended(sidebar, with: sidebarInk, fraction: 0.62),
            paper: paper,
            panel: panel,
            hair: hair,
            panelHair: blended(panel, with: ink, fraction: dark ? 0.10 : 0.07),
            ink: ink,
            ink2: ink2,
            panelInk: ink,
            panelInk2: ink2,
            panelAccent: accent,
            panelQuoteBar: ink3,
            panelHover: blended(panel, with: ink, fraction: dark ? 0.08 : 0.05)
        )
    }

    private static func blended(_ base: NSColor, with other: NSColor, fraction: CGFloat) -> NSColor {
        base.blended(withFraction: fraction, of: other) ?? base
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

/// 新版主窗口：侧栏 | 正文列 | 右栏。四个模块共用这一套外壳。
struct RefinedNoteWindow: View {
    @EnvironmentObject private var app: AppState

    /// 宽窗的右栏。默认收起（设计说明）。窄窗不看它，走 popover。
    @State private var showsReferencePanel = RefinedUI.startingPanel != nil
    /// 窄窗的详情浮层。锚在标题元数据行的右端。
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
            RefinedModuleColumn(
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
        // 右栏默认收起。菜单命令（⌘⌥A、⌘⇧Q）只改页签，不开面板；到这里收一次「打开」请求。
        .onChange(of: app.referencePanelRequests) { _, _ in
            openReferencePanel()
        }
        .onChange(of: app.isNarrowWindow) { _, isNarrow in
            if !isNarrow { showsReferencePopover = false }
        }
        // 换笔记 / 换模块：上一条的大纲跳转参数不能带到下一条。
        .onChange(of: app.current?.id) { _, _ in
            resetOutlineJump()
        }
        // 右栏点了批注引文 / 「回到原文」：批注跳转优先，清掉上一条大纲跳转。
        .onChange(of: app.annotationJump?.id) { _, _ in
            if app.annotationJump != nil { outlineJump = nil }
        }
        .onChange(of: app.nav.active) { _, _ in
            showsReferencePopover = false
            resetOutlineJump()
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
            // `SILVICS_WINDOW_SIZE` 的第二次 resize 在 0.6 s 之后；等 1.1 s 让它落定再决定固定栏还是浮层，
            // 不然窄窗会在宽窗的快照上开固定栏，然后两者都看不见。
            try? await Task.sleep(nanoseconds: 1_100_000_000)
            openReferencePanel()
        }
        .toolbar { toolbar }
    }

    private func resetOutlineJump() {
        outlineJump = nil
        #if DEBUG
        RefinedDebugHooks.resetOutlineJump()
        #endif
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
        app.clearAnnotationJump()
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
    /// 打开笔记居中，新建 / 更多 / 详情在右。每个按钮都走应用已有的动作。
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
            .help("\(app.newInActiveModuleTitle)（⌘N）")
            .accessibilityLabel(app.newInActiveModuleTitle)

            Menu {
                // 大纲从编辑区搬进右栏「大纲」页签。旧窗口编辑区内的大纲仍由它自己的开关
                // 控制，两套互不影响。
                Button("大纲") { openOutlineTab() }
                    .disabled(app.current == nil)
                Divider()
                Button("重命名笔记…") { app.isShowingRenameSheet = true }
                    .disabled(app.current?.noteType.titleEditable != true)
                Button("编辑别名…") { app.isShowingAliasSheet = true }
                    .disabled(app.current == nil)
                Button(app.currentMoveTitle) { app.moveCurrentNote() }
                    .disabled(app.currentMoveTarget == nil)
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
                Label("详情", systemImage: isReferenceOpen ? "sidebar.trailing" : "sidebar.leading")
            }
            .help(isReferenceOpen ? "收起详情面板" : "查看详情与连接（剪藏为资料）")
            .accessibilityLabel(isReferenceOpen ? "收起详情面板" : "查看详情与连接")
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

/// 详情入口的开关规则：工具栏按钮与标题下的引用入口共用这一份。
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

/// 深松绿侧栏：模块菜单、范围、搜索、模块列表、新建。
///
/// 全部动作走 `AppState`：`selectModule` / `applyScope` / `select` / `newInActiveModule`，
/// 与模块栏、列表栏同一套入口。列表按键、分组折叠与行内待办跳转也沿用既有数据
/// （`taskBoardGroups`、`todoOverview`、`journalEntries`、`visibleClips`）。
private struct RefinedSidebar: View {
    @EnvironmentObject private var app: AppState
    @State private var annotationConvertError: String?

    private var module: AppModule { app.nav.active }
    private var isSearching: Bool {
        !app.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            moduleMenu
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 14)
            searchField
                .padding(.horizontal, 14)
            if module == .tasks {
                taskScopeTabs
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 8)
            } else {
                scopeRow(searchHits: searchHitCount)
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 6)
            }
            moduleList
            if module == .annotation {
                annotationExportRow
            } else if showsNewRow {
                newRow
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RefinedStyle.sidebar)
        // 侧栏是深底，而窗口其余部分跟随系统外观。`Menu` 的标签不走 `foregroundStyle`，
        // 用的是系统 `labelColor`：浅色外观下就是近黑，深绿底上读不出来。这一层只把
        // 系统色翻成深色外观；侧栏自己的文字色由 `RefinedStyle` 显式给。
        .environment(\.colorScheme, .dark)
        .alert("不能转为笔记", isPresented: Binding(
            get: { annotationConvertError != nil },
            set: { if !$0 { annotationConvertError = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(annotationConvertError ?? "")
        }
    }

    // MARK: 模块

    /// 模块切换收进这一条菜单（设计说明）。换模块只换范围与列表，外壳不动。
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
            Text(module.title)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(RefinedStyle.sidebarInk)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("切换模块（当前\(module.title)）")
        .accessibilityLabel("切换模块，当前 \(module.title)")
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
                    Text("搜索\(module.title)")
                        .font(.system(size: 12.5))
                        .foregroundStyle(RefinedStyle.sidebarInk2)
                        .allowsHitTesting(false)
                }
            }
            .accessibilityLabel("搜索\(module.title)")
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
        let scope: ModuleScope
    }

    private var scopeEntries: [ScopeEntry] {
        switch module {
        case .notes:
            return [
                ScopeEntry(title: NoteScope.all.title, count: app.noteCount, scope: .note(.all)),
                ScopeEntry(title: NoteScope.orphans.title, count: app.orphanCount, scope: .note(.orphans)),
            ]
        case .journal:
            let today = JournalDate.today()
            return [
                ScopeEntry(
                    title: JournalScope.today.title,
                    count: app.journalEntries.contains { $0.date == today } ? 1 : 0,
                    scope: .journal(.today)
                ),
                ScopeEntry(title: JournalScope.all.title, count: app.journalEntries.count, scope: .journal(.all)),
                ScopeEntry(
                    title: JournalScope.templates.title,
                    count: app.journalTemplateCount,
                    scope: .journal(.templates)
                ),
            ]
        case .clips:
            return [
                ScopeEntry(title: ClipScope.unread.title, count: app.clipUnreadCount, scope: .clip(.unread)),
                ScopeEntry(title: ClipScope.all.title, count: app.clipTotalCount, scope: .clip(.all)),
                ScopeEntry(title: ClipScope.archived.title, count: app.clipArchivedCount, scope: .clip(.archived)),
                ScopeEntry(title: ClipScope.pending.title, count: app.clipPendingCount, scope: .clip(.pending)),
            ]
        case .tasks:
            // 待办的范围是列表栏顶部的三个页签（计划 §10.2），这里不再重复一遍。
            return []
        case .other:
            return [
                ScopeEntry(title: OtherScope.all.title, count: app.otherCount, scope: .other(.all)),
                ScopeEntry(title: OtherScope.untagged.title, count: app.otherUntaggedCount, scope: .other(.untagged)),
            ]
        case .annotation:
            return [
                ScopeEntry(title: AnnotationScope.all.title, count: app.annotationCount, scope: .annotation(.all)),
                ScopeEntry(title: AnnotationScope.bySource.title, count: app.annotationCount, scope: .annotation(.bySource)),
                ScopeEntry(title: AnnotationScope.pending.title, count: app.annotationPendingCount, scope: .annotation(.pending)),
            ]
        }
    }

    /// 当前范围的总量。标签范围不在 `scopeEntries` 里，单独从标签计数取；
    /// 范围不属于当前模块（旧记忆）时按 0 显示，不编数字。
    private var scopeTotal: Int {
        switch app.nav.scope {
        case .note(.tag(let name)):
            return app.tags.first { $0.name == name }?.count ?? 0
        case .clip(.tag(let name)):
            return app.clipTags.first { $0.name == name }?.count ?? 0
        case .other(.tag(let name)):
            return app.otherTags.first { $0.name == name }?.count ?? 0
        case .annotation(.tag(let name)):
            return app.annotationTags.first { $0.name == name }?.count ?? 0
        default:
            return scopeEntries.first { $0.scope == app.nav.scope }?.count ?? 0
        }
    }

    private var tagEntries: [(name: String, count: Int)] {
        switch module {
        case .notes: return app.tags.map { ($0.name, $0.count) }
        case .clips: return app.clipTags.map { ($0.name, $0.count) }
        case .other: return app.otherTags.map { ($0.name, $0.count) }
        case .annotation: return app.annotationTags.map { ($0.name, $0.count) }
        case .journal, .tasks: return []
        }
    }

    private var searchHitCount: Int {
        switch module {
        case .notes, .journal, .tasks, .other, .annotation: return app.visibleSummaries().count
        case .clips: return app.visibleClips.count
        }
    }

    /// 范围菜单。标签允许省略（标签名可以很长），全文靠 `.help` 与旁白读全。
    private func scopeMenu(_ count: RefinedPanelFormat.ScopeCount) -> some View {
        Menu {
            ForEach(scopeEntries, id: \.title) { entry in
                Button {
                    app.applyScope(entry.scope)
                } label: {
                    Text("\(entry.title)  \(entry.count)")
                }
            }
            if !tagEntries.isEmpty {
                Divider()
                ForEach(tagEntries, id: \.name) { tag in
                    Button {
                        app.applyScope(tagScope(tag.name))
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
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .help(RefinedPanelFormat.scopeDescription(title: app.nav.scope.title, count: count))
        .accessibilityLabel(RefinedPanelFormat.scopeDescription(title: app.nav.scope.title, count: count))
    }

    /// 标签范围按当前模块落到对应的范围类型。
    private func tagScope(_ name: String) -> ModuleScope {
        switch module {
        case .clips: return .clip(.tag(name))
        case .other: return .other(.tag(name))
        case .annotation: return .annotation(.tag(name))
        default: return .note(.tag(name))
        }
    }

    /// 范围行：菜单 + 右侧固定一格的计数（搜索时换成命中数）。
    private func scopeRow(searchHits: Int) -> some View {
        let count = RefinedPanelFormat.scopeCount(
            scopeTotal: scopeTotal,
            searchHits: searchHits,
            isSearching: isSearching
        )
        return HStack(spacing: 8) {
            scopeMenu(count)
            Text(count.text)
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(RefinedStyle.sidebarInk2)
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 44, alignment: .trailing)
        }
    }

    // MARK: 列表

    private struct SidebarRowItem: Identifiable {
        let id: String
        let title: String
        let detail: String
    }

    /// 待办之外的三个模块：当前搜索 / 范围下要显示的行。
    private var rowItems: [SidebarRowItem] {
        switch module {
        case .notes, .other:
            return app.visibleSummaries().map {
                SidebarRowItem(id: $0.id, title: $0.title, detail: $0.snippet)
            }
        case .annotation:
            return app.annotationRows().map {
                SidebarRowItem(id: $0.id, title: $0.title, detail: $0.detail)
            }
        case .journal:
            if isSearching {
                return app.visibleSummaries().map {
                    SidebarRowItem(
                        id: $0.id,
                        title: RefinedPanelFormat.journalSidebarTitle(day: $0.title),
                        detail: $0.snippet.isEmpty ? "命中正文" : $0.snippet
                    )
                }
            }
            switch app.nav.journalScope {
            case .today, .all:
                let today = JournalDate.today()
                let entries = app.nav.journalScope == .today
                    ? app.journalEntries.filter { $0.date == today }
                    : app.journalEntries
                return entries.map {
                    SidebarRowItem(
                        id: $0.id,
                        title: RefinedPanelFormat.journalSidebarTitle(day: $0.date),
                        detail: RefinedPanelFormat.journalDetail(
                            weekday: $0.weekday,
                            openTodoCount: $0.openTodoCount
                        )
                    )
                }
            case .templates:
                return []
            }
        case .clips:
            return app.visibleClips.map {
                SidebarRowItem(id: $0.id, title: $0.title, detail: ClipListFormat.detail(for: $0))
            }
        case .tasks:
            return []
        }
    }

    /// 上下键要走的 id：与屏幕上从上到下的行一致。
    private var selectableIDs: [String] {
        if module == .tasks {
            if isSearching { return app.visibleSummaries().map(\.id) }
            if app.nav.taskScope == .inline { return [] }
            return app.taskBoardGroups.flatMap { $0.rows.map(\.id) }
        }
        if module == .annotation {
            // 「按来源」列表按来源标题分组显示，上下键必须按屏幕顺序走，不能按后端的更新时间序。
            if !isSearching, app.nav.annotationScope == .bySource {
                return app.annotationSourceGroups().flatMap { $0.rows.map(\.id) }
            }
            return app.annotationRows().map(\.id)
        }
        return rowItems.map(\.id)
    }

    private func revealID() -> String? {
        guard let id = app.selection, selectableIDs.contains(id) else { return nil }
        return id
    }

    private var moduleList: some View {
        // 行只算一次：`rowItems` 会按模块查库，body 里连叫几次就是几遍。
        let rows = rowItems
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if module == .tasks {
                        taskRows
                    } else if module == .annotation {
                        annotationRowsView
                    } else if rows.isEmpty {
                        hintRow(emptyListText)
                    } else {
                        ForEach(rows) { row in
                            itemRow(row)
                            if row.id != rows.last?.id {
                                rowDivider
                            }
                        }
                    }
                }
                .padding(.bottom, 10)
            }
            .frame(maxHeight: .infinity)
            // ↑↓ 在列表里挪选中（原生列表的键盘路径）。只有这一栏拿到键盘焦点时生效，
            // 正文输入不受影响：这里只登记两个方向键与待办的 ↩，其余按键原样交下去。
            .focusable()
            .onKeyPress(.upArrow) {
                moveSelection(-1)
                return .handled
            }
            .onKeyPress(.downArrow) {
                moveSelection(1)
                return .handled
            }
            .onKeyPress(.return) {
                guard module == .tasks, app.nav.taskScope != .inline else { return .ignored }
                app.openSelectedTask()
                return .handled
            }
            .accessibilityLabel("\(module.title)列表")
            // 启动、快速打开、外部选择、切范围/搜索之后都要把选中行带到视口里，
            // 否则选中行停在列表底外，右栏在讲一条看不见的笔记。
            .onAppear { revealSelection(proxy) }
            .onChange(of: app.selection) { _, _ in revealSelection(proxy) }
            .onChange(of: selectableIDs) { _, _ in revealSelection(proxy) }
        }
    }

    // MARK: 批注列表

    @ViewBuilder
    private var annotationRowsView: some View {
        if !isSearching, app.nav.annotationScope == .bySource {
            let groups = app.annotationSourceGroups()
            if groups.isEmpty {
                hintRow(emptyListText)
            } else {
                ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                    annotationGroupHeader(group.title, count: group.rows.count)
                    ForEach(group.rows) { row in
                        annotationRow(row)
                        if row.id != group.rows.last?.id { rowDivider }
                    }
                    if index < groups.count - 1 {
                        Rectangle()
                            .fill(RefinedStyle.sidebarHair)
                            .frame(height: 1)
                    }
                }
            }
        } else {
            let rows = app.annotationRows()
            if rows.isEmpty {
                hintRow(emptyListText)
            } else {
                ForEach(rows) { row in
                    annotationRow(row)
                    if row.id != rows.last?.id { rowDivider }
                }
            }
        }
    }

    private func annotationGroupHeader(_ title: String, count: Int) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(title)
            Spacer(minLength: 6)
            Text("\(count)")
                .monospacedDigit()
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(RefinedStyle.sidebarInk2)
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func annotationRow(_ row: AnnotationListRow) -> some View {
        Button {
            app.select(row.id)
        } label: {
            RefinedListRow(
                title: row.title,
                detail: row.detail,
                isSelected: row.id == app.selection,
                contexts: row.searchContexts
            )
        }
        .buttonStyle(.plain)
        .help(([row.title, row.detail] + row.searchContexts.map(\.display))
            .filter { !$0.isEmpty }
            .joined(separator: "\n"))
        .id(row.id)
        .contextMenu { annotationMenu(row.id) }
    }

    @ViewBuilder
    private func annotationMenu(_ id: String) -> some View {
        Button("独立打开") { app.openAnnotation(id: id) }
        Button("回到原文") { _ = app.openAnnotationSource(id: id) }
        Button("转为笔记") {
            if let error = app.convertAnnotationToNoteWithError(id: id).error {
                annotationConvertError = error
            }
        }
        Divider()
        Button("删除批注", role: .destructive) { app.deleteAnnotation(id: id) }
    }

    /// ↑↓ 移动选中。规则在 `RefinedSelection.step`（纯函数，有单测）。
    private func moveSelection(_ delta: Int) {
        guard let id = RefinedSelection.step(current: app.selection, ids: selectableIDs, delta: delta),
              id != app.selection
        else { return }
        app.select(id)
    }

    /// 把选中行滚到视口中部。目标不在列表里时不滚（保持用户当前的位置）。
    private func revealSelection(_ proxy: ScrollViewProxy) {
        guard let id = revealID() else { return }
        // 行是懒建的：刚启动/刚切范围这一拍还没铺开，`scrollTo` 会落空。
        // 先投一帧，再补几次晚一点的。
        for delay in [0.0, 0.15, 0.45, 0.9] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                proxy.scrollTo(id, anchor: .center)
            }
        }
    }

    private func itemRow(_ row: SidebarRowItem) -> some View {
        Button {
            app.select(row.id)
        } label: {
            RefinedListRow(title: row.title, detail: row.detail, isSelected: row.id == app.selection)
        }
        .buttonStyle(.plain)
        .help(row.title)
        .id(row.id)
        .contextMenu {
            switch module {
            case .notes:
                Button("移到其他") { app.moveNote(id: row.id, to: .other) }
                Button("删除笔记", role: .destructive) { app.deleteNote(id: row.id) }
            case .journal:
                Button("删除日记", role: .destructive) { app.deleteNote(id: row.id) }
            case .clips:
                clipMenu(row.id)
            case .tasks:
                Button("删除待办", role: .destructive) { app.deleteNote(id: row.id) }
            case .other:
                Button("移到笔记") { app.moveNote(id: row.id, to: .notes) }
                Button("删除条目", role: .destructive) { app.deleteNote(id: row.id) }
            case .annotation:
                annotationMenu(row.id)
            }
        }
    }

    @ViewBuilder
    private func clipMenu(_ id: String) -> some View {
        if let clip = app.clipSummaries.first(where: { $0.id == id }) {
            Button(clip.status == .archived ? "取消归档" : "归档") {
                app.setClipStatus(id: id, status: clip.status == .archived ? .read : .archived)
            }
        }
        Button("删除剪藏", role: .destructive) { app.deleteClip(id: id) }
    }

    // MARK: 待办列表

    /// 待办列表：按状态分组；「行内待办」范围用日记待办行。
    ///
    /// 完成与已取消默认折叠（计划 §10.2），折叠后只留组标题与条数。
    /// 搜索时回到逐条命中，分组不再出现（与旧列表栏同一套规则）。
    @ViewBuilder
    private var taskRows: some View {
        if isSearching {
            let hits = app.visibleSummaries()
            if hits.isEmpty {
                hintRow(emptyListText)
            } else {
                ForEach(hits) { hit in
                    taskSearchRow(hit)
                    if hit.id != hits.last?.id { rowDivider }
                }
            }
        } else if app.nav.taskScope == .inline {
            if app.todoOverview.isEmpty {
                hintRow(emptyListText)
            } else {
                ForEach(app.todoOverview) { todo in
                    inlineTodoRow(todo)
                    if todo.id != app.todoOverview.last?.id { rowDivider }
                }
            }
        } else if app.taskBoardGroups.isEmpty {
            hintRow(emptyListText)
        } else {
            ForEach(app.taskBoardGroups) { group in
                taskGroupHeader(group)
                if !app.isTaskGroupCollapsed(group.status) {
                    ForEach(group.rows) { row in
                        taskRow(row)
                        if row.id != group.rows.last?.id { rowDivider }
                    }
                }
            }
        }
    }

    private func taskSearchRow(_ hit: NoteSummary) -> some View {
        Button {
            app.select(hit.id)
        } label: {
            RefinedListRow(title: hit.title, detail: hit.snippet, isSelected: hit.id == app.selection)
        }
        .buttonStyle(.plain)
        .help(hit.title)
        .id(hit.id)
        .contextMenu {
            Button("删除待办", role: .destructive) { app.deleteNote(id: hit.id) }
        }
    }

    private func taskRow(_ row: TaskBoardRow) -> some View {
        Button {
            app.select(row.id)
        } label: {
            RefinedListRow(
                title: row.title,
                detail: TaskBoard.detail(for: row),
                isSelected: row.id == app.selection
            )
        }
        .buttonStyle(.plain)
        .help(row.title)
        .id(row.id)
        .contextMenu {
            Button("删除待办", role: .destructive) { app.deleteNote(id: row.id) }
        }
    }

    /// 行内待办行：点击仍跳到最近出现的那天（与旧列表栏同一条路径）。
    private func inlineTodoRow(_ todo: JournalTodo) -> some View {
        Button {
            app.jumpToTodo(todo)
        } label: {
            RefinedListRow(title: todo.text, detail: todo.detail, isSelected: false)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(todo.text)
        .accessibilityValue(todo.detail)
        .help("跳到 \(todo.lastDate) 的日记")
    }

    private func taskGroupHeader(_ group: TaskBoard.Group) -> some View {
        let collapsed = app.isTaskGroupCollapsed(group.status)
        return Group {
            if group.status.isFinished {
                // 只有完成与已取消可折叠（计划 §10.2）：按钮，键盘与旁白都能识别。
                Button {
                    app.toggleTaskGroup(group.status)
                } label: {
                    groupHeaderContent(group, collapsed: collapsed)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(group.title) \(group.rows.count) 条")
                .accessibilityHint(collapsed ? "展开这一组" : "收起这一组")
                .help("\(collapsed ? "展开" : "收起")「\(group.title)」")
            } else {
                groupHeaderContent(group, collapsed: false)
            }
        }
    }

    private func groupHeaderContent(_ group: TaskBoard.Group, collapsed: Bool) -> some View {
        HStack(spacing: 5) {
            if group.status.isFinished {
                Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .frame(width: 8)
                    .accessibilityHidden(true)
            }
            Text(group.title)
            Spacer(minLength: 6)
            Text("\(group.rows.count)")
                .monospacedDigit()
                .font(.system(size: 10))
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(RefinedStyle.sidebarInk2)
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(RefinedStyle.sidebarHair)
            .frame(height: 1)
            .padding(.leading, 16)
    }

    private func hintRow(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(RefinedStyle.sidebarInk2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
    }

    private var emptyListText: String {
        if isSearching { return "没有命中" }
        switch module {
        case .notes:
            if case .tag = app.nav.noteScope, app.noteCount > 0 { return "这个标签下没有笔记" }
            return app.noteCount == 0 ? "还没有笔记。按 ⌘N 开始。" : "这个范围里没有笔记"
        case .journal:
            switch app.nav.journalScope {
            case .templates: return "模板在中栏显示"
            case .today, .all:
                return app.journalEntries.isEmpty
                    ? "还没有日记。按 ⌘⇧J 打开今天，或按 ⇧⌘D 补记某天。"
                    : "今天还没有日记。⌘⇧J 建一篇，⇧⌘D 补记别的日子。"
            }
        case .clips:
            if app.clipTotalCount == 0 { return "还没有剪藏。按 ⌘⇧V 收一篇。" }
            if case .pending = app.nav.clipScope { return "没有待整理的剪藏。" }
            return "这个范围里没有剪藏"
        case .tasks:
            return app.nav.taskScope == .inline
                ? "日记里还没有行内待办。写 `- [ ] 条目` 就会出现在这里。"
                : "没有待办"
        case .other:
            if case .tag = app.nav.otherScope, app.otherCount > 0 { return "这个标签下没有条目" }
            if case .untagged = app.nav.otherScope, app.otherCount > 0 { return "没有无标签的条目" }
            return app.otherCount == 0 ? "还没有其他条目。按 ⌘N 新建。" : "这个范围里没有条目"
        case .annotation:
            switch app.nav.annotationScope {
            case .pending:
                return app.annotationPendingCount == 0
                    ? "没有待重新定位的批注。原文已删除的批注在「全部」里带标记显示。"
                    : "这个范围里没有批注"
            case .tag:
                return "这个标签下没有批注"
            case .all, .bySource:
                return app.annotationCount == 0
                    ? "还没有批注。在原文里选中文字右键「添加批注…」。"
                    : "这个范围里没有批注"
            }
        }
    }

    // MARK: 范围页签（待办）

    /// 待办的范围页签（计划 §10.2）：未完成、全部、行内待办。
    ///
    /// 选中态用底色 + 字重 + 旁白选中语义，不只靠颜色。
    private var taskScopeTabs: some View {
        HStack(spacing: 3) {
            ForEach([TaskScope.open, .all, .inline], id: \.self) { scope in
                let selected = app.nav.taskScope == scope
                Button {
                    app.applyScope(.task(scope))
                } label: {
                    Text(scope.title)
                        .font(.system(size: 11, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? RefinedStyle.sidebarInk : RefinedStyle.sidebarInk2)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: Tokens.Radius.row, style: .continuous)
                                .fill(selected ? RefinedStyle.sidebarRowSelected : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help(scope.title)
                .accessibilityIdentifier("refined-task-scope-\(scope.title)")
            }
        }
    }

    // MARK: 新建

    /// 日记的模板占满中栏，底层没有列表，不摆新建行（与旧列表栏同一条规则）。
    private var showsNewRow: Bool {
        if module == .annotation { return false }
        if module == .journal {
            switch app.nav.journalScope {
            case .templates: return false
            case .today, .all: return true
            }
        }
        return true
    }

    private var newItemTitle: String {
        switch module {
        case .notes: return "新建笔记"
        case .journal: return "今天的日记"
        case .clips: return "新建剪藏"
        case .tasks: return "新建待办"
        case .other: return "新建其他条目"
        case .annotation: return "添加批注…"
        }
    }

    /// 批注模块底部的导出入口：明确由用户点击，打开系统保存面板写 Markdown 汇总。
    private var annotationExportRow: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(RefinedStyle.sidebarHair)
                .frame(height: 1)
            Button {
                AnnotationExportAction.exportUsingPanel(app: app)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 11, weight: .medium))
                    Text("导出批注 Markdown…")
                        .font(.system(size: 12))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(RefinedStyle.sidebarInk2)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("把全部批注按来源分组导出为 Markdown 汇总")
            .accessibilityLabel("导出批注 Markdown")
            .accessibilityIdentifier("annotation-export-markdown")
        }
    }

    /// 列表底部的固定新建入口。与 `⌘N` 走同一个入口，按模块分流。
    ///
    /// 日记模块在右端多一个日历按钮（补记）：它只负责打开面板，不碰新建那条路径。
    private var newRow: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(RefinedStyle.sidebarHair)
                .frame(height: 1)
            HStack(spacing: 0) {
                Button {
                    app.newInActiveModule()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .semibold))
                        Text(newItemTitle)
                            .font(.system(size: 12))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(RefinedStyle.sidebarInk2)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(newItemTitle)（⌘N）")
                .accessibilityIdentifier("refined-new-item")

                if module == .journal {
                    Button {
                        app.openBackdateSheet()
                    } label: {
                        Image(systemName: "calendar.badge.clock")
                            .font(.system(size: 11))
                            .foregroundStyle(RefinedStyle.sidebarInk2)
                            .padding(.leading, 2)
                            .padding(.trailing, 14)
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("补记日记")
                    .help("补记日记（⇧⌘D）")
                    .accessibilityIdentifier("refined-backdate")
                }
            }
        }
    }
}

/// 侧栏的一行：标题最多两行、副信息一行；选中行有底色、左缘竖线与勾。
///
/// 三处留白互相牵制，改一个要看另两个：竖线右缘 `6 + 3`、文字左缘 `16`（与其余行同一份
/// 内缩，切换选中时标题不左右跳）、勾选位恒占宽（不占宽的勾会把正文宽度挤窄，长标题在
/// 点中/取消的那一刻换行）。底色内缩 6 让竖线贴住底色左缘，上下各留 2 与行间细线分开。
private struct RefinedListRow: View {
    let title: String
    let detail: String
    let isSelected: Bool
    /// 搜索结果里每个命中字段的上下文（引文 / 来源 / 正文），逐行放在副信息下。
    var contexts: [AnnotationSearchContext] = []

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(Tokens.serif(14, isSelected ? .semibold : .regular))
                    .foregroundStyle(RefinedStyle.sidebarInk)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(RefinedStyle.sidebarInk2)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                ForEach(Array(contexts.enumerated()), id: \.offset) { _, context in
                    // 命中字段上下文最多两行：长关键词在 254 pt 里可以折行，不丢掉关键词。
                    Text(context.display)
                        .font(.system(size: 11))
                        .foregroundStyle(RefinedStyle.sidebarInk2)
                        .lineLimit(2)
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

/// 正文列：大标题 + 模块元数据，下面接现有编辑器（或日记的辅助页）。
///
/// 标题块与正文同宽同位：两边都读 `EditorColumnLayout` 这一份列几何（列宽上限、居中后的
/// 两侧留白、宽表撑开都在里面）。切右栏 / 开浮层只改可用宽，列宽仍取外观设置的上限，正文不重排。
private struct RefinedModuleColumn: View {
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

    private var module: AppModule { app.nav.active }

    var body: some View {
        VStack(spacing: 0) {
            if module == .journal, app.nav.journalScope == .templates {
                JournalTemplateView()
            } else if let note = app.current {
                GeometryReader { proxy in
                    let viewport = editorViewport > 1 ? editorViewport : proxy.size.width
                    VStack(spacing: 0) {
                        titleBlock(note, viewport: viewport)
                        columnRule(note, viewport: viewport)
                        if note.type == NoteTypes.annotationID {
                            AnnotationSourceBar(note: note, refined: true)
                        }
                        editor(for: note)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            } else {
                emptyState
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(usesAuxiliaryPage ? Tokens.paper : RefinedStyle.paper)
    }

    /// 日记的模板是既有页面，底色取 `Tokens`；其余情况用这一版的纸色。
    private var usesAuxiliaryPage: Bool {
        guard module == .journal else { return false }
        switch app.nav.journalScope {
        case .templates: return true
        case .today, .all: return false
        }
    }

    // MARK: 标题与元数据

    /// 标题与分隔线用的列几何。与 `EditorTextView.updateColumnLayout` 同一份算术。
    private func columnGeometry(_ note: Note, viewport: CGFloat) -> EditorColumnLayout.Geometry {
        let width = max(1, viewport)
        let appearance = app.appearance
        let cap = appearance.columnCap
        // 宽表撑开：只有列宽上限生效时才算（与编辑器一致）；正文同一份 `EditorStylePlan` 缓存。
        let plan = EditorStylePlan.plan(for: note.body)
        let tableWidth: CGFloat = appearance.lineWidthEnabled
            ? EditorColumnLayout.wideTableWidth(
                blocks: plan.tables,
                text: note.body,
                cap: cap,
                availableWidth: EditorColumnLayout.normalTextWidth(
                    viewport: width,
                    cap: cap,
                    limitsLineWidth: true
                ),
                wrapEnabled: EditorTextView.defaultTableWrapEnabled,
                escapeMarkers: plan.spans.escapeMarkers
            )
            : 0
        return EditorColumnLayout.geometry(
            viewport: width,
            cap: cap,
            limitsLineWidth: appearance.lineWidthEnabled,
            wideTableWidth: tableWidth
        )
    }

    /// 大标题：日记按日期排版，其余用笔记标题。
    private func displayTitle(_ note: Note) -> String {
        note.type == NoteTypes.journalID ? RefinedPanelFormat.journalTitle(day: note.title) : note.title
    }

    private func titleText(_ note: Note) -> some View {
        Text(displayTitle(note))
            .font(Tokens.serif(RefinedStyle.titleSize, .semibold))
            .foregroundStyle(RefinedStyle.ink)
            .multilineTextAlignment(.leading)
            .lineSpacing(5)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func titleBlock(_ note: Note, viewport: CGFloat) -> some View {
        let inset = columnGeometry(note, viewport: viewport).contentInset
        return VStack(alignment: .leading, spacing: 10) {
            if note.noteType.titleEditable {
                Button {
                    app.isShowingRenameSheet = true
                } label: {
                    titleText(note).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("重命名…")
                .accessibilityLabel("标题：\(displayTitle(note))")
                .accessibilityHint("重命名")
            } else {
                titleText(note).accessibilityAddTraits(.isHeader)
            }

            metadataRow(note)
        }
        .padding(.leading, inset)
        .padding(.trailing, inset)
        .padding(.top, 26)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 元数据行按模块选：笔记看成熟度与标签，日记看星期与未完成，待办看状态与到期，
    /// 剪藏看来源、三档阅读（issue #119）与原文 / 编辑正文。右侧统一放这一模块的常用动作。
    private func metadataRow(_ note: Note) -> some View {
        Group {
            if note.type == NoteTypes.clipID {
                clipMetadataRow(note)
            } else {
                HStack(spacing: 8) {
                    switch note.type {
                    case NoteTypes.journalID:
                        journalMeta(note)
                    case NoteTypes.taskID:
                        taskMeta(note)
                    default:
                        noteMeta(note)
                    }
                    Spacer(minLength: 8)
                    trailingActions(note)
                }
            }
        }
        .font(.system(size: 12.5))
        // 窄窗浮层锚在元数据行右端：四个模块的标题块都有这一行，浮层不必各挂一次。
        .overlay(alignment: .trailing) {
            Color.clear
                .frame(width: 1, height: 16)
                .popover(isPresented: $showsReferencePopover, arrowEdge: .bottom) {
                    // 窄窗浮层与宽窗固定栏是同一个面板（概念稿第 9 页）。
                    // 大纲在这里点完要关掉浮层：不关的话落点在浮层背后，看不见跳到了哪里。
                    RefinedReferencePanel(onJumpHeading: { heading in onOutlineJump(heading) })
                        .frame(width: RefinedStyle.popoverSize.width, height: RefinedStyle.popoverSize.height)
                }
        }
    }

    // MARK: 各模块的元数据

    @ViewBuilder
    private func noteMeta(_ note: Note) -> some View {
        statusMenu(note)
        if let tag = firstTag(of: note) {
            Text("·")
                .foregroundStyle(RefinedStyle.ink2)
            Text("#\(tag)")
                .foregroundStyle(RefinedStyle.ink2)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private func journalMeta(_ note: Note) -> some View {
        if let entry = journalEntry(note) {
            Text(entry.weekday)
                .foregroundStyle(RefinedStyle.ink2)
            if entry.openTodoCount > 0 {
                Text("\(entry.openTodoCount) 项未完成")
                    .foregroundStyle(RefinedStyle.ink2)
                    .monospacedDigit()
            }
        }
    }

    @ViewBuilder
    private func taskMeta(_ note: Note) -> some View {
        TaskStatusMenu(note: note)
        TaskDueControl(note: note)
        if let finished = TaskDate.finishedLabel(status: note.taskStatus, done: note.taskDone) {
            Text(finished)
                .foregroundStyle(RefinedStyle.ink2)
                .accessibilityIdentifier("task-finished-at")
        }
    }

    @ViewBuilder
    private func clipMeta(_ note: Note) -> some View {
        let meta = note.metaFields
        let source = RefinedPanelFormat.clipSource(
            site: meta[ClipFields.site] ?? "",
            author: meta[ClipFields.author] ?? "",
            published: meta[ClipFields.published] ?? ""
        )
        if !source.isEmpty {
            Text(source)
                .foregroundStyle(RefinedStyle.ink2)
                .lineLimit(1)
                .help(source)
        }
    }

    /// 剪藏的元数据行：来源 + 三档阅读 + 原文 / 编辑正文。
    ///
    /// 宽窗一行摆完；窄窗（< 1000 pt）拆成两行：来源一行，三档与动作一行，
    /// 否则来源被挤成很短的一截，三档也容易和「原文」「编辑正文」贴太近。
    @ViewBuilder
    private func clipMetadataRow(_ note: Note) -> some View {
        if app.isNarrowWindow {
            VStack(alignment: .leading, spacing: 6) {
                clipMeta(note)
                HStack(spacing: 8) {
                    ClipReadingModeControl(refined: true)
                    Spacer(minLength: 8)
                    clipActions(note)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(spacing: 8) {
                clipMeta(note)
                ClipReadingModeControl(refined: true)
                Spacer(minLength: 8)
                clipActions(note)
            }
        }
    }

    /// 笔记本 / 待办共用：查看引用与连接。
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
                    .fill(isReferenceOpen ? RefinedStyle.panelHover : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("查看引用与连接")
        .accessibilityLabel("\(app.backlinks.count) 处引用")
        .accessibilityIdentifier("refined-reference-entry")
    }

    /// 剪藏的常用动作：打开原文、切换正文编辑态（沿用 `ClipReaderView` 的同一套会话）。
    @ViewBuilder
    private func clipActions(_ note: Note) -> some View {
        let url = note.metaFields[ClipFields.url] ?? ""
        if !url.isEmpty, let link = URL(string: url) {
            Link(destination: link) {
                Label("原文", systemImage: "arrow.up.right.square")
                    .foregroundStyle(RefinedStyle.ink2)
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help("在浏览器里打开原文（联网）。离线排版看「原版」。")
            .accessibilityIdentifier("refined-clip-open-url")
        }
        Button {
            if app.isEditingClipBody {
                app.endClipBodyEdit()
            } else {
                app.beginClipBodyEdit()
            }
        } label: {
            Label(
                app.isEditingClipBody ? "完成编辑" : "编辑正文",
                systemImage: app.isEditingClipBody ? "checkmark" : "pencil"
            )
            .foregroundStyle(RefinedStyle.ink2)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .disabled(app.clipReadingMode == .original)
        .help(app.clipReadingMode == .original
              ? "原版是离线只读快照。切到阅读版或 Markdown 再编辑正文。"
              : "剪藏正文默认只读。修正抽取错误时才需要打开编辑。")
        .accessibilityIdentifier("refined-clip-edit")
    }

    @ViewBuilder
    private func trailingActions(_ note: Note) -> some View {
        switch note.type {
        case NoteTypes.clipID:
            // 剪藏的动作在 `clipMetadataRow` 里与三档控件同一行，不在这里再放一遍。
            EmptyView()
        case NoteTypes.journalID:
            JournalTitleActions()
        default:
            referenceEntry
        }
    }

    /// 成熟度。与旧窗口头部的状态菜单同一个动作。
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
            // 剪藏正文按三档读（issue #119）：阅读版 / 原版 / Markdown。编辑态仍由
            // `AppState` 的会话控制（issue #62）。来源行、三档控件与原文动作在标题块。
            ClipReaderView(
                note: note,
                showsSourceBar: false,
                paperColor: RefinedStyle.paperNSColor,
                onViewportWidthChange: { width in editorViewport = width },
                refined: true
            )
            .id(note.id)
        } else {
            noteEditor(for: note)
                .id(note.id)
        }
    }

    /// 不用 `OutlinedEditorView`：这一版的大纲在右栏页签里，编辑区内不再留 156 pt 的侧栏。
    private func noteEditor(for note: Note) -> NoteEditorView {
        var editor = EditorPaneFactory.noteEditor(app: app, note: note, paperColor: RefinedStyle.paperNSColor)
        editor.outlineJump = app.annotationJump ?? outlineJump
        editor.onViewportWidthChange = { width in editorViewport = width }
        return editor
    }

    private func journalEntry(_ note: Note) -> JournalEntry? {
        app.journalEntries.first { $0.id == note.id }
    }

    // MARK: 空态

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: emptySymbol)
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(RefinedStyle.ink2.opacity(0.5))
            Text(emptyText)
                .font(.system(size: 13))
                .foregroundStyle(RefinedStyle.ink2)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptySymbol: String {
        switch module {
        case .notes: return "note.text"
        case .journal: return "calendar"
        case .clips: return "bookmark"
        case .tasks: return "checklist"
        case .other: return "tray"
        case .annotation: return "text.bubble"
        }
    }

    /// 与旧窗口中栏同一套说法：按模块说清楚下一个动作。
    private var emptyText: String {
        switch module {
        case .notes:
            return app.noteCount == 0 ? "还没有笔记。按 ⌘N 开始。" : "选一条笔记"
        case .journal:
            return "选一篇日记，⌘⇧J 打开今天，⇧⌘D 补记某天"
        case .clips:
            return "选一篇剪藏，或按 ⌘⇧V 收一篇"
        case .tasks:
            return "选一条待办，或按 ⌘N 新建"
        case .other:
            return app.otherCount == 0 ? "还没有其他条目。按 ⌘N 新建。" : "选一条其他条目"
        case .annotation:
            return app.annotationCount == 0
                ? "还没有批注。在原文里选中文字右键「添加批注…」。"
                : "选一条批注"
        }
    }
}
