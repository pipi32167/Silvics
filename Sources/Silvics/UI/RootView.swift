import AppKit
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var app: AppState
    /// 新版主窗口的开关（`视图 → 试用新版笔记界面`）。与菜单同一个键：没写过就是开（issue #108），
    /// 显式关掉过就记住，旧的四栏骨架仍然可回。
    @AppStorage(RefinedNoteWindowSettings.defaultsKey) private var refinedNoteWindowEnabled = true

    var body: some View {
        GeometryReader { geo in
            content
                .onAppear {
                    app.setWindowWidth(geo.size.width)
                    #if DEBUG
                    runDebugHooks()
                    #endif
                }
                .onChange(of: geo.size.width) { _, width in
                    app.setWindowWidth(width)
                }
        }
        .sheet(isPresented: $app.isShowingNewNote) {
            NewNoteSheet()
                .environmentObject(app)
        }
        .sheet(isPresented: $app.isShowingNewClip) {
            NewClipSheet()
                .environmentObject(app)
        }
        .sheet(isPresented: $app.isShowingMentionsSheet) {
            MentionSheet()
                .environmentObject(app)
        }
        .sheet(isPresented: $app.isShowingAliasSheet) {
            AliasSheet()
                .environmentObject(app)
        }
        .sheet(isPresented: $app.isShowingRenameSheet) {
            RenameSheet()
                .environmentObject(app)
        }
        .sheet(isPresented: $app.isShowingBackdateSheet) {
            BackdateJournalSheet()
                .environmentObject(app)
        }
        .sheet(isPresented: $app.isShowingConflicts) {
            ConflictSheet()
                .environmentObject(app)
        }
        .sheet(isPresented: $app.isShowingQuickOpen) {
            QuickOpenSheet()
                .environmentObject(app)
        }
        .overlay(alignment: .bottom) {
            StatusBanner()
        }
    }

    /// 主界面。开关打开（或 DEBUG 取证强制开）时四个模块都走 `RefinedNoteWindow`；
    /// 显式关掉开关仍回到下面这套四栏骨架，旧路径一直都在。
    private var usesRefinedNoteWindow: Bool {
        refinedNoteWindowEnabled || RefinedUI.isForcedByEnvironment
    }

    @ViewBuilder
    private var content: some View {
        if usesRefinedNoteWindow {
            RefinedNoteWindow()
        } else {
            split
        }
    }

    /// 四栏骨架：模块导航 | 列表 | 内容 | 右栏。
    ///
    /// 系统分栏承载模块导航，内容侧包含笔记列表及原生可拖动的编辑区和右栏。
    private var split: some View {
        NavigationSplitView(columnVisibility: $app.navColumnVisibility) {
            ModuleNavView()
                .navigationSplitViewColumnWidth(
                    min: navColumnWidth.min,
                    ideal: navColumnWidth.ideal,
                    max: navColumnWidth.max
                )
        } detail: {
            GeometryReader { geometry in
                detailPanes(availableWidth: geometry.size.width)
            }
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    app.toggleNavPane()
                } label: {
                    Image(systemName: app.isNavCollapsed ? "sidebar.right" : "sidebar.left")
                }
                .accessibilityLabel(app.isNavCollapsed ? "展开模块栏" : "收起模块栏")
                .help(app.isNavCollapsed ? "展开模块栏 ⌘⌥S" : "收成图标栏 ⌘⌥S")
            }
            ToolbarItem(placement: .navigation) {
                Button {
                    app.toggleListPane()
                } label: {
                    Image(systemName: "list.bullet.rectangle")
                }
                .accessibilityLabel(app.isListPaneVisible ? "隐藏列表栏" : "显示列表栏")
                .accessibilityIdentifier("toggle-list-pane")
                .help(app.isListPaneVisible ? "隐藏列表栏 ⌘⌥L" : "显示列表栏 ⌘⌥L")
            }
        }
        // 系统自带的侧栏按钮只管分栏可见性，应用的按钮只管图标态，两个并存在一起就是
        // 「点了没反应」的来源（issue #71）。只留应用自己那个语义更清楚的按钮。
        .toolbar(removing: .sidebarToggle)
    }

    private func detailPanes(availableWidth: CGFloat) -> some View {
        let editorMinimum: CGFloat = 320
        let contextMinimum: CGFloat = 200
        let listDivider: CGFloat = app.isListPaneVisible ? 1 : 0
        let splitDivider: CGFloat = 1
        let paneBudget = availableWidth - listDivider - splitDivider - editorMinimum
        // 只限制当前显示宽度，拉宽窗口或收起模块栏后恢复列表栏偏好。
        let maximumListWidth = max(0, paneBudget - contextMinimum)
        let listWidth = app.isListPaneVisible ? min(app.listPaneWidth, maximumListWidth) : 0
        let contextWidth = contextPanelWidth(minimum: contextMinimum, availableWidth: paneBudget - listWidth)

        return HStack(spacing: 0) {
            if app.isListPaneVisible {
                ListPaneView()
                    .frame(width: listWidth)
                ListPaneResizeHandle(displayedWidth: listWidth, maximumWidth: maximumListWidth)
            }
            HSplitView {
                ContentPane()
                    .frame(minWidth: editorMinimum, idealWidth: 680, maxWidth: .infinity)
                    .layoutPriority(app.isNarrowWindow ? 1 : 0)
                ContextPanelView()
                    .background(Tokens.paper)
                    .frame(minWidth: contextWidth.min, idealWidth: contextWidth.ideal, maxWidth: contextWidth.max)
            }
        }
    }

    /// 模块栏宽度。展开态 140–200 pt，收起态固定一列图标。
    ///
    /// DEBUG 下 `SILVICS_NAV_WIDTH=140` 把三档钉在同一个值，只用于取证：
    /// 复现「拖到最窄」时的排版，不参与真实布局。
    private var navColumnWidth: (min: CGFloat, ideal: CGFloat, max: CGFloat) {
        #if DEBUG
        if let raw = ProcessInfo.processInfo.environment["SILVICS_NAV_WIDTH"],
           let width = Double(raw), width > 0 {
            let pinned = CGFloat(width)
            return (pinned, pinned, pinned)
        }
        #endif
        if app.isNavCollapsed { return (46, 46, 46) }
        return (140, 156, 200)
    }

    /// 右栏优先采用适合窗口的初始宽度，有空间时仍可拖宽。
    private func contextPanelWidth(minimum: CGFloat, availableWidth: CGFloat) -> (min: CGFloat, ideal: CGFloat, max: CGFloat) {
        #if DEBUG
        if let raw = ProcessInfo.processInfo.environment["SILVICS_CONTEXT_WIDTH"],
           let width = Double(raw), width > 0 {
            return (width, width, width)
        }
        #endif
        let maximum = min(380, max(minimum, availableWidth))
        let ideal = min(292, max(minimum, app.windowWidth * 0.26), maximum)
        // 窄窗的分栏优先满足编辑区，右栏从下限起排。列表隐藏时留出约四分之一窗宽给右栏。
        let floor = app.isNarrowWindow && !app.isListPaneVisible ? ideal : minimum
        return (floor, ideal, maximum)
    }

    #if DEBUG
    /// 仅 DEBUG：演示数据与取证钩子。放在 onAppear 里跑，顺序保持不变。
    private func runDebugHooks() {
        // `SILVICS_VAULT` 要先落进同步设置：笔记一保存就写文件到 `repo.vaultURL`，
        // 播种要是比它早，演示笔记会写进真实 vault（issue #70）。
        DebugCapture.applyVaultOverride(app)
        if DemoSeeder.isRequested {
            let n = DemoSeeder.seedIfEmpty(app)
            if n > 0 { print("[Silvics] seeded \(n) notes") }
        }
        DebugCapture.selectPinyinInputSourceIfRequested()
        DebugCapture.applyShowFlag(app)
        DebugCapture.runSelfTest(app)
        DebugCapture.runConflictDrill(app)
        DebugCapture.seedConflictDemo(app)
        DebugCapture.applyCaretProbe()
        DebugCapture.applyScrollProbe()
        DebugCapture.typeIfRequested(app)
        DebugCapture.startCursorProbe()
        DebugCapture.schedule()
    }
    #endif
}

// MARK: - 状态条

private struct StatusBanner: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        Group {
            if let message = app.statusMessage {
                HStack(spacing: 8) {
                    Image(systemName: app.statusLevel.iconName)
                        .font(.system(size: 11))
                        .foregroundStyle(app.statusLevel.tint)
                    Text(message)
                        .font(.system(size: 12))
                        .lineLimit(3)
                    Spacer(minLength: 8)
                    Button {
                        app.clearStatus()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
                )
                .padding(16)
                .frame(maxWidth: 560)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.easeOut(duration: 0.18), value: app.statusMessage)
    }
}

/// 提示级别 → 图标与颜色。颜色只用既有 token 与系统橙，不新增 token。
private extension StatusLevel {
    var iconName: String {
        switch self {
        case .success: return "checkmark.circle"
        case .info: return "info.circle"
        case .warning: return "exclamationmark.triangle"
        case .error: return "exclamationmark.triangle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .success, .info: return Tokens.ink2
        case .warning, .error: return .orange
        }
    }
}

// MARK: - 列表栏分隔条

/// 拖动更新列表栏宽度偏好，范围见 `ListPaneSettings`。
private struct ListPaneResizeHandle: View {
    @EnvironmentObject private var app: AppState
    @State private var dragStart: CGFloat?
    let displayedWidth: CGFloat
    let maximumWidth: CGFloat

    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.10))
            .frame(width: 1)
            .overlay(
                Color.clear
                    .frame(width: 9)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        if inside {
                            NSCursor.resizeLeftRight.set()
                        } else {
                            NSCursor.arrow.set()
                        }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { value in
                                let start = dragStart ?? displayedWidth
                                if dragStart == nil { dragStart = start }
                                let width = min(start + value.translation.width, maximumWidth)
                                guard abs(width - displayedWidth) > 0.5 else { return }
                                app.setListPaneWidth(width)
                            }
                            .onEnded { _ in dragStart = nil }
                    )
                    // 窄窗如果连列表首选的最小宽度都放不下，分隔线暂时不能拖动。
                    .allowsHitTesting(maximumWidth > 200)
            )
    }
}

// MARK: - 中栏

/// 中栏按模块切换：笔记与日记用编辑器，剪藏用只读阅读视图，
/// 日记的「模板」占满中栏，不再弹 sheet。
private struct ContentPane: View {
    @EnvironmentObject private var app: AppState

    @ViewBuilder
    var body: some View {
        switch app.nav.active {
        case .notes, .clips, .tasks, .other, .annotation:
            // 待办的详情页下一步做，这一步选中任务就用编辑器打开任务笔记本身（计划 §10.4）。
            EditorPane()
        case .journal:
            switch app.nav.journalScope {
            case .templates:
                JournalTemplateView()
            case .today, .all:
                EditorPane()
            }
        }
    }
}

// MARK: - 编辑区外壳

private struct EditorPane: View {
    @EnvironmentObject private var app: AppState
    @AppStorage("silvics.editor.outlineVisible") private var isOutlineVisible = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let note = app.current, note.type == NoteTypes.taskID {
                TaskDetailBar(note: note)
                Divider()
            }
            if let note = app.current, note.type == NoteTypes.annotationID {
                AnnotationSourceBar(note: note)
                Divider()
            }
            if let note = app.current {
                if note.type == NoteTypes.clipID {
                    ClipReaderView(note: note, isOutlineVisible: isOutlineVisible)
                        .id(note.id)
                } else {
                    OutlinedEditorView(
                        editor: EditorPaneFactory.noteEditor(app: app, note: note),
                        isOutlineVisible: isOutlineVisible,
                        externalJump: app.annotationJump
                    )
                    .id(note.id)
                }
            } else {
                emptyState
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Tokens.paper)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            navButtons
            if let note = app.current {
                Button {
                    app.isShowingRenameSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Text(note.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Image(systemName: "pencil")
                            .font(.system(size: 9))
                            .foregroundStyle(Tokens.ink2)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!note.noteType.titleEditable)
                .help(note.noteType.titleEditable
                      ? "重命名。正文里的旧引用会跟着改。"
                      : "日记的标题就是日期，不能改。")

                // 工具栏中段的控件按类型选：任务看任务状态，剪藏看阅读状态，其余看成熟度。
                switch DetailStatusControl.forType(note.type) {
                case .clipReading: clipStatusLabel(note)
                case .taskStatus: TaskStatusMenu(note: note)
                case .maturity: statusPicker
                }

                if note.type == NoteTypes.journalID {
                    JournalTitleActions()
                }

                if !app.aliases.isEmpty {
                    Label("\(app.aliases.count)", systemImage: "tag")
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .help("别名：" + app.aliases.joined(separator: "、"))
                }

                Spacer()

                Text("\(note.body.count) 字")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Tokens.ink2)
                    .fixedSize()

                Toggle("大纲", systemImage: "list.bullet.indent", isOn: $isOutlineVisible)
                    .toggleStyle(.button)
                    .controlSize(.small)
                    .fixedSize()
                    .help(isOutlineVisible ? "隐藏大纲" : "显示大纲")
                    .accessibilityIdentifier("editor-outline-toggle")
            } else {
                Text(app.contentPaneEmptyTitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(height: 34)
    }

    /// 返回 / 前进。放在标题左侧，与浏览器和设置页的 ‹ › 语义一致。
    private var navButtons: some View {
        HStack(spacing: 4) {
            Button {
                app.goBack()
            } label: {
                Image(systemName: "chevron.backward")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .disabled(!app.canGoBack)
            .help("后退 ⌘[")
            .accessibilityLabel("后退")
            .accessibilityIdentifier("editor-back")

            Button {
                app.goForward()
            } label: {
                Image(systemName: "chevron.forward")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .disabled(!app.canGoForward)
            .help("前进 ⌘]")
            .accessibilityLabel("前进")
            .accessibilityIdentifier("editor-forward")
        }
        // 两个按钮之间留 4 pt，各自 20×20 的可点区：只给字形的话点起来太窄。
        .padding(.trailing, 4)
        // 头部这一行按首行基线对齐，图标要压在文字的垂直中线上。
        // 不给统一的 `foregroundStyle`：渲染态禁用时系统会自己压淡，写死颜色就分不出启没启。
        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
    }

    /// 剪藏用阅读状态，不用成熟度。
    private func clipStatusLabel(_ note: Note) -> some View {
        let status = ClipStatus(rawValue: note.metaFields[ClipFields.status] ?? "") ?? .unread
        return Menu {
            ForEach(ClipStatus.allCases, id: \.self) { value in
                Button {
                    app.setClipStatus(id: note.id, status: value)
                } label: {
                    Text(value.label)
                }
            }
        } label: {
            Label(status.label, systemImage: status == .archived ? "archivebox" : "bookmark")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private var statusPicker: some View {
        Menu {
            ForEach(NoteStatus.allCases, id: \.self) { status in
                Button {
                    app.updateStatus(status)
                } label: {
                    Label(status.label, systemImage: status.symbolName)
                }
            }
        } label: {
            if let note = app.current {
                Label(note.status.label, systemImage: note.status.symbolName)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: emptyIcon)
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.quaternary)
            Text(emptyText)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyIcon: String {
        switch app.nav.active {
        case .notes: return "tree"
        case .journal: return "calendar"
        case .clips: return "bookmark"
        case .tasks: return "checklist"
        case .other: return "tray"
        case .annotation: return "text.bubble"
        }
    }

    private var emptyText: String {
        switch app.nav.active {
        case .notes:
            return "选一条笔记，或按 ⌘N 新建"
        case .journal:
            return "选一篇日记，⌘⇧J 打开今天，⇧⌘D 补记某天"
        case .clips:
            return "选一篇剪藏，或按 ⌘⇧V 收一篇"
        case .tasks:
            return "选一条待办，或按 ⌘N 新建"
        case .other:
            return "选一条其他条目，或按 ⌘N 新建"
        case .annotation:
            return "选一条批注查看；在原文里选中文字右键「添加批注…」"
        }
    }
}

/// 日记标题旁的常用动作：把上一篇的未完成项并进同名段、选下次新建的模板。
///
/// 旧窗口的编辑区头部与新版窗口的标题块共用这一份：两处各写一遍，文案与落点早晚会对不上。
struct JournalTitleActions: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        HStack(spacing: 2) {
            Button {
                app.mergePreviousTodos()
            } label: {
                Label("融合", systemImage: "arrow.down.to.line")
                    .font(.system(size: 11))
            }
            .buttonStyle(.borderless)
            .help("把上一个有日记的日子的未完成待办并进同名段。")
            .accessibilityIdentifier("journal-merge")

            Button {
                app.applyScope(.journal(.templates))
            } label: {
                Label("模板", systemImage: "square.grid.2x2")
                    .font(.system(size: 11))
            }
            .buttonStyle(.borderless)
            .help("勾选下一次新建日记要用的模板。已有日记正文不受影响。")
            .accessibilityIdentifier("journal-templates")
        }
        .foregroundStyle(.secondary)
        .labelStyle(.titleAndIcon)
        .controlSize(.small)
    }
}

// MARK: - 编辑区构造

/// 主编辑区的 `NoteEditorView` 构造。
///
/// 抽成一处是因为精修版笔记主窗口（`RefinedNoteWindow`，issue #100 试做）用的是同一个编辑器：
/// 两处各写一份参数表，早晚会漏掉一条回调。参数只在 `EditorPane` 与精修版之间共用。
enum EditorPaneFactory {
    /// - Parameter paperColor: 纸面底色，nil 用系统的 `textBackgroundColor`。
    @MainActor
    static func noteEditor(app: AppState, note: Note, paperColor: NSColor? = nil) -> NoteEditorView {
        NoteEditorView(
            initialText: note.body,
            text: note.body,
            textRevision: app.bodyRevision,
            liveText: { app.current?.body ?? note.body },
            resolvedKeys: app.resolvedKeys,
            taskTable: app.taskRowTable,
            mentions: app.mentionDecorations(),
            annotationAnchors: app.annotationAnchors(forSource: note.id),
            annotationItems: AnnotationEditorBridge.items(app: app, sourceId: note.id),
            annotationSourceId: note.id,
            annotationSourceTitle: note.title,
            annotationActions: AnnotationEditorBridge.actions(app: app),
            appearance: app.appearance,
            fontRevision: app.fontRevision,
            vaultURL: app.vaultURL,
            onChange: { text in app.bodyDidChange(text) },
            onTaskStatusChange: { id, status in app.setTaskStatus(id: id, status: status) },
            onNewTask: { title in app.createTaskForTodoTitle(title) },
            onConvertTodoToTask: { line in app.convertTodoToTask(lineIndex: line) },
            completionProvider: { query, limit in app.completionItems(query: query, limit: limit) },
            onRequestNewNote: { title, isTask, actions in
                app.requestNewNote(
                    title: title,
                    isTask: isTask,
                    opensAfterCreate: false,
                    hint: isTask ? "建好后这一行会显示成复选框，状态存在待办笔记里。" : nil,
                    onCreated: { note in actions.insert(note.title) },
                    onCancelled: { actions.close() }
                )
            },
            onOpenLink: { title in app.openTitle(title) },
            onCompletionVisibilityChange: { visible in app.setCompletionVisible(visible) },
            paperColor: paperColor,
            onTextSelection: { text in app.captureAutoQuote(text) },
            viewportRestore: app.viewportRestore,
            onViewportChange: { scrollY, caret in
                app.updateViewport(scrollY: scrollY, caret: caret)
            }
        )
    }
}
