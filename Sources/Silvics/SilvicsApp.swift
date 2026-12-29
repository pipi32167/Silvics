import Foundation
import SwiftUI

@main
struct SilvicsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var app = AppState()
    /// 新版主窗口的开关。与 `RootView` 同一个键：没写过就是开（issue #108），显式关掉过就记住。
    @AppStorage(RefinedNoteWindowSettings.defaultsKey) private var refinedNoteWindowEnabled = true

    init() {
        // 更新安装：新版本从暂存目录被启动，只做替换，不建窗口、不碰笔记库。
        if let planPath = AppUpdateInstaller.applyPlanPath(from: CommandLine.arguments) {
            exit(AppUpdateInstaller.applyFromCommandLine(planPath: planPath))
        }
        #if DEBUG
        // 仅 DEBUG：`SILVICS_INVERT_DRILL=<dir>` 跑保存链路倒转的两次启动演练，跑完就退出。
        InvertDrill.runIfRequested()
        // 仅 DEBUG：`SILVICS_VAULT_SWITCH_DRILL=<dir>` 跑「换 vault 目录 + 删库重建」的三次启动演练。
        VaultSwitchDrill.runIfRequested()
        // 仅 DEBUG：`SILVICS_JOURNAL_DRILL=<dir>` 跑「模板 + 待办融合 + journal/ 落盘」的命令行演练。
        JournalDrill.runIfRequested()
        // 仅 DEBUG：`SILVICS_TEMPLATE_SYNC_DRILL=<dir>` 跑「两台设备同步日记模板」的命令行演练。
        TemplateSyncDrill.runIfRequested()
        // 离屏截图：`@NSApplicationDelegateAdaptor` 的 `applicationDidFinishLaunching`
        // 在「一个可见窗口都没有」的会话里实测不触发，所以入口放在 init，投一次主队列。
        if OffscreenCapture.isRequested {
            DispatchQueue.main.async {
                MainActor.assumeIsolated { OffscreenCapture.startIfRequested() }
            }
        }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .frame(minWidth: 900, minHeight: 560)
                .onAppear { appDelegate.app = app }
        }
        .windowToolbarStyle(.unifiedCompact)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("设置…") {
                    SettingsWindowController.show(app: app)
                }
                .keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(replacing: .newItem) {
                Button(app.newInActiveModuleTitle) {
                    app.newInActiveModule()
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("新建剪藏…") {
                    app.isShowingNewClip = true
                }
                .keyboardShortcut("v", modifiers: [.command, .shift])
            }

            CommandMenu("视图") {
                // 笔记的返回 / 前进。与编辑区头部两个按钮同一个动作。
                Button("后退") { app.goBack() }
                    .keyboardShortcut("[", modifiers: .command)
                    .disabled(!app.canGoBack)

                Button("前进") { app.goForward() }
                    .keyboardShortcut("]", modifiers: .command)
                    .disabled(!app.canGoForward)

                Divider()

                // 键位来自 `AppModule.shortcutKey`，与模块栏显示同一份，不各写一份。
                ForEach(AppModule.allCases) { module in
                    Button(module.title) { app.selectModule(module) }
                        .keyboardShortcut(KeyEquivalent(module.shortcutKey), modifiers: .command)
                }

                Divider()

                Button("今天的日记") { app.goToToday() }
                    .keyboardShortcut("j", modifiers: [.command, .shift])

                Button("补记日记…") { app.openBackdateSheet() }
                    .keyboardShortcut("d", modifiers: [.command, .shift])

                Button("待办（未完成）") { app.openTaskBoard() }
                    .keyboardShortcut("t", modifiers: [.command, .shift])

                Button("剪藏（未读）") {
                    app.selectModule(.clips)
                    app.applyScope(.clip(.unread))
                }
                .keyboardShortcut("l", modifiers: [.command, .shift])

                Button("孤儿笔记") {
                    app.selectModule(.notes)
                    app.applyScope(.note(.orphans))
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])

                Button("日记模板") {
                    app.selectModule(.journal)
                    app.applyScope(.journal(.templates))
                }

                Divider()

                Button(app.isNavCollapsed ? "展开模块栏" : "收起模块栏") {
                    app.toggleNavPane()
                }
                .keyboardShortcut("s", modifiers: [.command, .option])

                Button(app.isListPaneVisible ? "隐藏列表栏" : "显示列表栏") {
                    app.toggleListPane()
                }
                .keyboardShortcut("l", modifiers: [.command, .option])

                Divider()

                // 新版主窗口（issue #108）：笔记、日记、待办、剪藏共用一套外壳。
                // 没关过就是开；关掉记住，旧四栏窗口仍在。换根视图会换掉编辑器视图，
                // 先 `flushPendingSave()` 把还没落库的正文写进去。
                Toggle("试用新版笔记界面", isOn: Binding(
                    get: { refinedNoteWindowEnabled },
                    set: { enabled in
                        app.flushPendingSave()
                        refinedNoteWindowEnabled = enabled
                    }
                ))
            }
            CommandGroup(after: .saveItem) {
                Button("打开笔记…") {
                    app.isShowingQuickOpen = true
                }
                .keyboardShortcut("p", modifiers: .command)

                Button("融合上次未完成（按模块）") {
                    app.mergePreviousTodos()
                }
                .disabled(app.current?.type != NoteTypes.journalID)

                // 「转为待办」要读插入点所在行，只能沿响应链交给编辑器（⌘ 命令项与右键菜单同一个动作）。
                Button("转为待办") {
                    NSApp.sendAction(#selector(EditorTextView.convertTodoToTask(_:)), to: nil, from: nil)
                }
                .disabled(app.current?.type != NoteTypes.journalID)

                Button("把本篇的行内待办全部转为待办") {
                    app.convertAllTodosToTasks()
                }
                .disabled(app.current?.type != NoteTypes.journalID)

                Divider()

                Button("立即保存") {
                    app.flushPendingSave()
                }
                .keyboardShortcut("s", modifiers: .command)

                Divider()

                Button("重命名笔记…") {
                    app.isShowingRenameSheet = true
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(app.current == nil)

                Button("编辑别名…") {
                    app.isShowingAliasSheet = true
                }
                .keyboardShortcut("a", modifiers: [.command, .shift])
                .disabled(app.current == nil)

                // 「笔记」与「其他」互移：只改类型，文件路径与内容都不动（issue #116）。
                Button(app.currentMoveTitle) {
                    app.moveCurrentNote()
                }
                .disabled(app.currentMoveTarget == nil)

                Divider()

                Button("向 AI 提问") {
                    app.requestReferencePanel(.ai)
                    SettingsNavigation.shared.selectedTab = .ai
                }
                .keyboardShortcut("a", modifiers: [.command, .option])

                Button("引用选中内容提问") {
                    app.captureQuoteFromEditor()
                }
                .keyboardShortcut("q", modifiers: [.command, .shift])
                .disabled(app.current == nil)

                // 批注（issue #120 / #121）：沿响应链交给编辑器取选区，就地写批注；
                // 右键菜单与这里同一个动作。仅高亮是独立操作，不打开输入框。
                // 键位选 ⌥⌘B：⌘⇧A 已是「编辑别名…」，⌘⇧M 已是「整理未链接提及…」。
                Button("添加批注…") {
                    NSApp.sendAction(#selector(EditorTextView.addAnnotation(_:)), to: nil, from: nil)
                }
                .keyboardShortcut("b", modifiers: [.command, .option])
                .disabled(app.current == nil)

                Button("高亮所选") {
                    NSApp.sendAction(#selector(EditorTextView.highlightSelection(_:)), to: nil, from: nil)
                }
                .disabled(app.current == nil)

                Divider()

                Button("整理未链接提及…") {
                    app.refreshMentionGroups()
                    app.isShowingMentionsSheet = true
                }
                .keyboardShortcut("m", modifiers: [.command, .shift])

                Button("处理同步冲突…") {
                    app.isShowingConflicts = true
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(app.syncConflicts.isEmpty)

                Button("撤销上次批量转换") {
                    app.undoLastConversion()
                }
                .disabled(!app.canUndoConversion)

                Divider()

                Button("重建全部索引") {
                    app.rebuildIndexes()
                }

                Divider()

                Button("备份与同步…") {
                    SettingsWindowController.show(app: app, tab: .sync)
                }
                .keyboardShortcut("b", modifiers: [.command, .shift])

                Button("字体安装…") {
                    SettingsWindowController.show(app: app, tab: .appearance)
                }

                Button("立即同步") {
                    app.syncNow()
                }
                .keyboardShortcut("y", modifiers: [.command, .shift])
                .disabled(app.isSyncing)
            }
        }
    }
}

/// 负责在失焦与退出时把未落库的正文刷进数据库。
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var app: AppState?

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        // 离屏通道：App 起来但一个可见窗口都没有时，窗口截图与 `onAppear` 钩子全都失效。
        // 入口放在这里，因为它不依赖任何窗口被创建。
        MainActor.assumeIsolated { OffscreenCapture.startIfRequested() }
        #endif
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            guard let app else { return }
            // 先保存再决定装不装。保存失败就不替换 App，旧进程照常退出。
            let saved = app.flushPendingSave()
            app.updates.installAutomaticUpdateOnQuit(saved: saved)
        }
    }

    func applicationDidResignActive(_ notification: Notification) {
        MainActor.assumeIsolated {
            app?.flushPendingSave()
            app?.syncOnResignActiveIfDue()
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        // 字体装完或卸载后不重启也要能反映出来：窗口每次变活跃重查一次（3 秒内不重复）。
        MainActor.assumeIsolated {
            guard let app else { return }
            Task { await app.refreshFontAvailability() }
        }
    }
}
