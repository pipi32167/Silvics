#if DEBUG
import AppKit
import Carbon
import SwiftUI

/// 仅 DEBUG：把窗口自己画成 PNG，用于验收取证。
///
/// 为什么不用 `screencapture`：它要「屏幕录制」授权，而授权只能人工在系统设置里给。
/// `cacheDisplay` 是 App 画自己的视图，不需要任何授权，也不受窗口遮挡影响。
///
/// 两个环境变量：
/// - `SILVICS_CAPTURE=/tmp/reports/x.png`：图片路径前缀。有多个可见窗口时追加 `-1`、`-2`。
/// - `SILVICS_SHOW=quickopen|mentions|alias|rename|templates|templates-result|backdate|backdate-result|inline-images|inline-images-note|keys-demo|websearch-demo|status-notice`：启动后直接打开对应面板，便于截取。
/// - `SILVICS_WEBSEARCH_PROBE=1`：启动后真跑一次设置页的「试一次检索」，结果落地再截图。
/// - `SILVICS_UPDATE_STATE=idle|checking|current|available|downloading|verifying|preparing|ready|error`：关于页更新区的状态。
/// - `SILVICS_UPDATE_AUTO=1`：取证时把自动更新开关摆成开启。
/// - `SILVICS_UPDATE_VERSION=0.18.0`：取证时发现的版本号（默认当前版本 patch + 1）。
/// - `SILVICS_NOTICE_LEVEL=success|info|warning|error`：`SILVICS_SHOW=status-notice` 时摆哪一级的提示（这一场景不自动消失）。
/// - `SILVICS_BACKDATE=<YYYY-MM-DD>`：补记面板打开时选中的日期；`backdate-result` 则直接补记这一天。
/// - `SILVICS_CARET=<文本>`：把光标放到含该文本的段落（验收「光标行露源码」必须能指定光标）。
/// - `SILVICS_CLIP_EDIT=1`：选中剪藏后进入正文编辑会话（与用户点「编辑正文」同一入口），
///   配 `SILVICS_CARET` 取证编辑态光标段落的转义露源（issue #115）。
/// - `SILVICS_STREAM_STATE=begin|mid|final|stop|fail|switch`：`SILVICS_SHOW=issue102-stream` 摆哪一态（issue #102 第 3 条）。
/// - `SILVICS_LONG_REPLY_STATE=short|collapsed|expanded`：`SILVICS_SHOW=issue102-long` 摆哪一态（issue #102 第 4 条）。
/// - `SILVICS_SKILL_STATE=opened|filtered|selected|inserted|nomatch|send`：`SILVICS_SHOW=issue102-skills` 摆哪一态（issue #102 第 5 条）。
/// - `SILVICS_PASTE_STATE=initial|titled|missing|selected|override|undo|code`：`SILVICS_SHOW=issue102-paste-link` 摆哪一态（issue #102 第 8 条）。
///   补标题走进程内的标题桩，不真实抓网页。
/// - `SILVICS_SKILL_LOG=<路径>`：第 5 条 `send` 态把实际发出去的请求写到哪（默认 /tmp/reports/issue102-skills/request.log）。
/// - `SILVICS_AI_PANEL_SCROLL=bottom`：截图前把右栏会话列表滚到底（展开态要看到「收起」）。
/// - `SILVICS_TASK_TEMPLATE=<名字>`：新建待办面板默认选中的任务模板（`NewNoteSheet` 里读，截图用）。
/// - `SILVICS_TASK_STRESS=<条数>`：造 N 条状态轮转的压力数据（`SILVICS_SHOW=tasks` 时生效）。
/// - `SILVICS_TASK_LONG=1`：压力数据的第一条换成 60 个汉字的超长标题。
/// - `SILVICS_WINDOW_SIZE=900x600`：把主窗口定到指定尺寸（最小窗口用例）。
/// - `SILVICS_CAPTURE_FRAME=1`：连标题栏与工具栏一起拍（工具栏不在 `contentView` 里）。
/// - `SILVICS_LIST_PANE=1`：窄窗口下把列表栏显出来（最小窗口的「三栏不重叠」用例）。
enum DebugCapture {

    static var path: String? {
        ProcessInfo.processInfo.environment["SILVICS_CAPTURE"]
    }

    static var showPanel: String? {
        ProcessInfo.processInfo.environment["SILVICS_SHOW"]
    }

    /// `SILVICS_CAPTURE_FRAME=1`：连标题栏与工具栏一起拍。
    ///
    /// 工具栏不在 `contentView` 里，默认的窗口截图拍不到它；精修版主窗口（issue #100 试做）
    /// 的工具栏是设计的一部分，取证时把整块 window frame 拍下来。
    static var capturesWindowFrame: Bool {
        ProcessInfo.processInfo.environment["SILVICS_CAPTURE_FRAME"] == "1"
    }

    /// 需要真实窗口才能挂 sheet 的面板开关。离屏通道（`SILVICS_OFFSCREEN`）跳过这些。
    static let sheetPanels: Set<String> = [
        "quickopen", "mentions", "mentions-preview", "todos", "todo-overview", "todo-jump",
        "settings", "settings-providers", "settings-providers-demo", "settings-about",
        "sync", "journal-templates", "journal-template", "templates", "templates-result",
        "alias", "rename", "backdate", "backdate-result", "task-template",
        "new-note-panel", "new-task-panel", "new-task-from-row",
    ]

    /// `SILVICS_SHOW` 里会建演示笔记或写 vault 的场景。沙箱判定不放行时这些整块跳过；
    /// 其余场景只改界面状态（开面板、切模块、选中），取证要看它们，不拦。
    static let writingPanels: Set<String> = [
        "clips-demo", "clips-reading-demo", "journal-task-row", "clip-pdf", "lists", "lists-demo", "link-demo",
        "clip-images", "image-demo", "fence-demo", "keys-demo", "lv5-demo", "issue115-images",
        "inline-images", "inline-images-note", "ai-link-demo", "indent", "indent-demo",
        "tables", "tables-demo", "journal-templates", "journal-template", "templates",
        "templates-result", "backdate-result", "journal-today", "ai-chat", "ai-sending", "ai-error",
        "tasks", "tasks-detail", "tasks-detail-done", "task-template", "task-template-result",
        "new-task-panel", "new-task-from-row", "new-task-from-row-result",
        "tasks-inline", "issue71-demo", "wide-table-demo", "space-demo",
        "wrapped-table-demo", "issue91-demo", "issue94-demo", "issue97-demo",
        "issue102-demo", "issue102-stream", "issue102-long", "issue102-skills", "issue102-paste-link",
        "ai-agent-demo", "ai-agent-settings",
        "other-demo", "other-untagged", "other-tag",
        "annotation-demo", "annotation-by-source", "annotation-pending", "annotation-tag",
        "annotation-open", "annotation-search", "module-annotation",
        "annotation-flow-demo",
        // 这个场景本身不写 vault 与库（只开设置窗、只读网络），但验收取证一律在沙箱里跑：
        // 把它也登记进同一道闸，白名单才不用逐行判「写不写」——issue #70 就是漏了这次判断。
        "websearch-demo",
    ]

    // MARK: - 演示正文

    /// issue #78 的宽表格演示正文：一段普通正文 + issue 里那张 4 列表 + 一段普通正文 + 一张 2 列窄表。
    ///
    /// 表头照 issue（`任务 / 典型问题 / 最佳工具 / 原因`），原因列那几句话也按截图里能看到的
    /// 开头（物理量可…／无唯一…／依赖业务…／需要自然…）补齐。
    /// `TableLayout.widestTableWidth` 量出来比 947 的窗口还宽：修复前第 4 列整列被裁掉，
    /// 修复后这篇正文列被撑开、横向滚一下能看全。
    ///
    /// 测试（`Issue78WideTableTests`）与取证（`SILVICS_SHOW=wide-table-demo`）共用这一份，
    /// 否则报告上的图与用例验的不是同一张表。
    static let wideTableDemoBody = """
    调研笔记：这几种任务该交给哪个工具

    | 任务 | 典型问题 | 最佳工具 | 原因 |
    | --- | --- | --- | --- |
    | 单位换算 | 物理量可换算但缩写不唯一 | pint | 物理量可换算，但单位缩写没有唯一写法，混用会算出另一种量纲，必须人工确认口径 |
    | 日期解析 | 时区与夏令时让结果差一天 | dateutil | 无唯一标准答案，时区、夏令时与解析器默认值三处都能改结果，需要业务口径拍一个 |
    | 金额计算 | 浮点累加在小数第三位就偏 | Decimal | 依赖业务规则，会计口径要求四舍五入到分，浮点累加在小数第三位就出现偏差 |
    | 文本归类 | 关键词召回高但准确率低 | 嵌入向量 | 需要自然语言理解，模板与正则都拼不出来，只能靠语义近邻兜底再人工校 |

    上面那张表比 34 em 的正文列宽得多。这一篇的正文列会按表格自然宽撑开，
    装不下就允许横向滚动；下面这张窄表也跟着这一篇的列宽走，不单独撑。

    | 项 | 值 |
    | --- | --- |
    | 列宽上限 | 34 em |
    | 表格字号 | 13 pt |

    最后一段普通正文。
    """

    // MARK: - 演示数据沙箱

    /// 演示数据写入前的沙箱输入：库、vault、`SILVICS_NO_SYNC` 三样。
    ///
    /// 单独成值是为了让测试直接传参判规则，不碰进程环境（环境变量只在启动时读一次）。
    struct Sandbox {
        var databasePath: String
        var vaultPath: String
        var noSync: Bool
    }

    /// 本次启动的沙箱输入。环境变量只在这里读。
    @MainActor
    static func launchSandbox(_ app: AppState) -> Sandbox {
        let env = ProcessInfo.processInfo.environment
        return Sandbox(
            databasePath: app.databasePath ?? "",
            // vault 按写入真用的目录算（笔记一保存就写文件到 `repo.vaultURL`），
            // 不看环境变量：`SILVICS_VAULT` 已经由 `applyVaultOverride` 落进同步设置。
            vaultPath: app.vaultURL.path,
            noSync: env["SILVICS_NO_SYNC"] == "1"
        )
    }

    /// 沙箱判定：返回拒绝原因，允许时 `nil`。纯函数，参数全由调用方传。
    ///
    /// 生产库 `~/Library/Application Support/Silvics/silvics.sqlite` 与生产 vault
    /// `~/Documents/Silvics Vault` 都不在临时目录里，所以「不在临时目录」这一条同时挡掉两处默认位置。
    /// `SILVICS_NO_SYNC` 单独判：它挡的是后台同步把演示数据推到真实远端。
    static func sandboxCheck(databasePath: String, vaultPath: String, noSync: Bool) -> String? {
        guard isTemporaryLocation(databasePath) else { return "库不在沙箱（\(databasePath)）" }
        guard isTemporaryLocation(vaultPath) else { return "vault 不在沙箱（\(vaultPath)）" }
        guard noSync else { return "没设 SILVICS_NO_SYNC=1，后台同步会写真实 vault" }
        return nil
    }

    /// 临时目录白名单：`/tmp`、`/private/tmp`、`NSTemporaryDirectory()`。
    /// 路径按真身比（`/tmp` 是 `/private/tmp` 的符号链接），前缀要落在目录分隔符上。
    static func isTemporaryLocation(_ path: String, temporaryDirectory: String = NSTemporaryDirectory()) -> Bool {
        let expanded = (path as NSString).expandingTildeInPath
        guard !expanded.isEmpty else { return false }
        let target = canonicalPath(expanded)
        for root in ["/tmp", "/private/tmp", temporaryDirectory] where !root.isEmpty {
            let trimmed = root.count > 1 && root.hasSuffix("/") ? String(root.dropLast()) : root
            let base = canonicalPath(trimmed)
            if target == base || target.hasPrefix(base + "/") { return true }
        }
        return false
    }

    /// 符号链接解到底、`..` 归一化，再去掉开头的 `/private`。
    ///
    /// `standardizedFileURL` 只把 `/private/tmp` 本身收成 `/tmp`，不收它下面的路径，
    /// 所以 `/private/tmp/x` 与 `/tmp/x` 要靠去掉 `/private` 才比得上。
    private static func canonicalPath(_ path: String) -> String {
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
        return resolved.hasPrefix("/private/")
            ? String(resolved.dropFirst("/private".count))
            : resolved
    }

    /// 写演示数据前的闸口。允许返回 `true`；被拒时打印一行原因就返回 `false`。
    ///
    /// 拒绝不改任何状态：不弹窗、不改设置，启动照常，只是不写演示数据。
    @MainActor
    static func demoWritesAllowed(_ app: AppState) -> Bool {
        let sandbox = launchSandbox(app)
        guard let reason = sandboxCheck(
            databasePath: sandbox.databasePath,
            vaultPath: sandbox.vaultPath,
            noSync: sandbox.noSync
        ) else { return true }
        if printedSandboxRejection != reason {
            printedSandboxRejection = reason
            print("[Silvics] 演示数据已跳过：\(reason)")
        }
        return false
    }

    /// 已打印过的拒绝原因。同一进程只打印一次，免得每个演示入口各刷一行。
    private static var printedSandboxRejection: String?

    /// 启动时按环境变量打开面板。
    ///
    /// `offscreen` 为 true 时走离屏通道：sheet 类面板没有窗口挂不住，跳过并写日志。
    @MainActor
    static func applyShowFlag(_ app: AppState, offscreen: Bool = false) {
        // `SILVICS_DARK=1`：取证时切深色外观，用于「同一篇的深浅色对比」。
        if ProcessInfo.processInfo.environment["SILVICS_DARK"] == "1" {
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }
        // `SILVICS_WINDOW=1360x1560`：取证时把窗口撑到足够装下整篇（内容更高也不截断）。
        // `SILVICS_WINDOW_SIZE=900x600`：取证时把主窗口定到指定尺寸，最小窗口用例用它。
        // 延迟再设一次：SwiftUI 在 onAppear 之后还会按初始尺寸重新布局一遍。
        let environment = ProcessInfo.processInfo.environment
        if let size = windowSize(from: environment["SILVICS_WINDOW"])
            ?? windowSize(from: environment["SILVICS_WINDOW_SIZE"]) {
            func resize() {
                guard let window = NSApp.windows.first(where: { $0.contentView != nil }) else { return }
                window.setContentSize(size)
            }
            resize()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: resize)
        }
        // SILVICS_APPEARANCE="body=18,code=14,spacing=7,panel=16,family=serif,width=off"：取证时预置外观。
        // `width` 是「限制正文行宽」开关（issue #57），`on` 以外的值都当关闭。
        if let raw = ProcessInfo.processInfo.environment["SILVICS_APPEARANCE"] {
            var settings = app.appearance
            for pair in raw.split(separator: ",") {
                let parts = pair.split(separator: "=").map(String.init)
                guard parts.count == 2 else { continue }
                switch parts[0] {
                case "body": settings.bodySize = Double(parts[1]) ?? settings.bodySize
                case "code": settings.codeSize = Double(parts[1]) ?? settings.codeSize
                case "spacing": settings.lineSpacing = Double(parts[1]) ?? settings.lineSpacing
                case "panel": settings.panelSize = Double(parts[1]) ?? settings.panelSize
                case "family": settings.fontFamily = AppearanceSettings.FontFamily(rawValue: parts[1]) ?? settings.fontFamily
                case "width": settings.lineWidthEnabled = parts[1] != "off"
                default: break
                }
            }
            app.updateAppearance(settings)
        }

        // `SILVICS_SOURCE=1`：取证时切到源码模式（⌘/），用来出「源码 / 渲染」对照图。
        if ProcessInfo.processInfo.environment["SILVICS_SOURCE"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                guard let root = NSApp.windows.first(where: { $0.isVisible })?.contentView,
                      let textView = findEditorTextView(in: root) else { return }
                textView.onToggleSourceMode?()
            }
        }

        // `SILVICS_JOURNAL_MENTIONS=1|0`：取证时切换日记提及开关（对比图用）。
        if let raw = ProcessInfo.processInfo.environment["SILVICS_JOURNAL_MENTIONS"] {
            app.setJournalScanMentions(raw == "1")
        }
        if let keyword = ProcessInfo.processInfo.environment["SILVICS_SELECT"],
           let match = app.summaries.first(where: { $0.title.contains(keyword) }) {
            // 演示数据最后停在日记上，先切回笔记模块的「全部」，否则选中的笔记不在列表里。
            app.selectModule(.notes)
            app.applyScope(.note(.all))
            app.select(match.id)
        }
        // `SILVICS_CLIP_LONG=<段数>`：先造一篇长剪藏（issue #50 的性能取证）。
        // 会写库的开关都把沙箱判定放在条件最后一项：只有真要用时才判，纯截图不刷日志。
        if let raw = ProcessInfo.processInfo.environment["SILVICS_CLIP_LONG"], let count = Int(raw), count > 0,
           demoWritesAllowed(app) {
            seedLongClip(app, paragraphs: count)
        }
        // `SILVICS_EDGE_NOTE=1`：造一篇「行宽边界」笔记（issue #57 的验收用例 4）。
        if ProcessInfo.processInfo.environment["SILVICS_EDGE_NOTE"] == "1", demoWritesAllowed(app) {
            seedLineWidthEdgeNote(app)
        }
        // `SILVICS_SELECT_CLIP=<关键字>`：取证时选中某篇剪藏（剪藏不在 `summaries` 里，故单独一个开关）。
        if let keyword = ProcessInfo.processInfo.environment["SILVICS_SELECT_CLIP"], !keyword.isEmpty {
            app.selectModule(.clips)
            if let match = app.clipSummaries.first(where: { $0.title.contains(keyword) }) {
                app.select(match.id)
            }
        }
        // 切 vault + 落远端：`SILVICS_VAULT` 换目录后，后面的写入要落到新目录。
        // （播种比这里早，`RootView` 已经先调过一次 `applyVaultOverride`。）
        applySyncFlags(app)

        // `SILVICS_AI_PROVIDER=1`：预置一个假的对话服务商并绑到「对话」用途。
        // 只影响界面状态（输入框可发送），不会真的发请求。
        if ProcessInfo.processInfo.environment["SILVICS_AI_PROVIDER"] == "1" {
            seedDemoProvider(app)
        }

        // `SILVICS_JOURNAL_MERGE=1`：取证「未完成待办按标题路径并进同名段」。
        // 先备好上一篇日记与今天的骨架（同步），再走 `mergePreviousTodos` 的真实链路。
        // 截图里要能看出昨天那两条分别落在今天的「工作」「生活」下，顶上没有承接段。
        if ProcessInfo.processInfo.environment["SILVICS_JOURNAL_MERGE"] == "1", demoWritesAllowed(app) {
            seedMergeDemo(app)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                print("[merge-demo] 结果：\(app.mergePreviousTodos())")
            }
        }

        // `SILVICS_UPDATE_STATE=…`：仅摆状态，不联网、不下载、不写设置。
        // 必须放在开设置窗之前：macOS 的 Toggle 用自定义 Binding 时不会在窗外状态变化后
        // 重画开关位置，先摆状态才能让截图里的「自动更新」开关与 coordinator 一致。
        seedUpdateDemoState(app)

        // 离屏通道没有窗口可挂 sheet：面板类钩子跳过，其余（日记、列表、表格演示）照旧。
        if offscreen, let showPanel, sheetPanels.contains(showPanel) {
            OffscreenCapture.log("SILVICS_SHOW=\(showPanel) 需要窗口挂 sheet，离屏通道跳过（只渲染主界面）")
        } else {
            applyPanelFlag(app, panel: showPanel)
        }
        // `SILVICS_CLIP_MODE=reader|original|markdown`：取证时把当前这一篇的阅读档位切到目标
        // （issue #119）。放在 `applyPanelFlag` 之后、`SILVICS_SELECT_CLIP` 之后：
        // 先选好目标剪藏再切档。只改界面状态、不写偏好，与用户点三档控件走同一个接口。
        if let mode = ClipReadingMode.envValue(ProcessInfo.processInfo.environment["SILVICS_CLIP_MODE"]),
           app.current?.type == NoteTypes.clipID {
            app.enterClipReadingMode(mode)
        }
        // `SILVICS_CLIP_EDIT=1`：取证时进入剪藏正文编辑会话，与用户点「编辑正文」同一入口
        // （issue #115 的「光标段露源码」只在编辑态生效）。只改界面会话状态，不自动保存。
        if ProcessInfo.processInfo.environment["SILVICS_CLIP_EDIT"] == "1",
           app.current?.type == NoteTypes.clipID {
            app.beginClipBodyEdit()
        }
        // `SILVICS_WEBSEARCH_PROBE=1`：真打一次网络，结果落地后再截图。
        // 放在 `applyPanelFlag` 之后：设置窗得先开出来，探测结果才有地方显示。
        runWebSearchProbe(app)

        // `SILVICS_NAV_COLLAPSED=1`：取证时把模块栏收成一列图标（应用自己那套开关）。
        if ProcessInfo.processInfo.environment["SILVICS_NAV_COLLAPSED"] == "1", !app.isNavCollapsed {
            app.toggleNavPane()
        }

        // `SILVICS_NAV_HIDDEN=1`：取证时把整栏藏掉，复现「窄窗自动收起 / 用户按了系统侧栏按钮」
        // 之后的初始状态（系统分栏可见性那一套开关）。放在 `NAV_COLLAPSED` 之后，藏起来的态优先级更高。
        if ProcessInfo.processInfo.environment["SILVICS_NAV_HIDDEN"] == "1" {
            app.navColumnVisibility = .detailOnly
        }

        // `SILVICS_LIST_WIDTH=300`：取证时把列表栏拉到指定宽度。
        if let raw = ProcessInfo.processInfo.environment["SILVICS_LIST_WIDTH"], let width = Double(raw) {
            app.setListPaneWidth(CGFloat(width))
        }

        // `SILVICS_LIST_PANE=1`：取证时把列表栏显出来。窄窗口（< 1000 pt）默认收起，
        // 900×600 的「三栏不重叠」用例要它同时出现。只改界面状态，不写库。
        if ProcessInfo.processInfo.environment["SILVICS_LIST_PANE"] == "1", !app.isListPaneVisible {
            app.toggleListPane()
        }

        // `SILVICS_SEARCH=<词>`：取证时在当前模块里预置搜索。
        // 必须放在范围切换之后：换范围会清空搜索词。
        if let q = ProcessInfo.processInfo.environment["SILVICS_SEARCH"], !q.isEmpty {
            app.searchQuery = q
        }

        // 取证时先把状态条清掉，截图里不出现「已从 vault 重建…」这类启动提示。
        // 补记结果那张例外：它的证据就是状态栏里「已建…带入 N 条」那句。
        // 提示条取证同理：那张图的证据就是提示条本身。
        if path != nil, showPanel != "backdate-result", showPanel != "status-notice" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { app.clearStatus() }
        }

        // `SILVICS_AI_PANEL_SCROLL=bottom`：右栏的会话列表滚到底。
        // 展开态的回答比一屏高，「收起」在最底下；不滚过去截图里就只剩半截正文。
        if environment["SILVICS_AI_PANEL_SCROLL"] == "bottom" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                scrollAIConversationListToBottom()
            }
        }

        applySettingsScrollProbe()
    }

    /// 仅取证：把右栏那块会话列表滚到底。按「在最右侧且文档比视口高」找，
    /// 不点具体视图层级（SwiftUI 的 ScrollView 在 AppKit 里没有稳定类名）。
    @MainActor
    private static func scrollAIConversationListToBottom() {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
              let content = window.contentView else { return }
        var scrollViews: [NSScrollView] = []
        func walk(_ view: NSView) {
            if let scroll = view as? NSScrollView { scrollViews.append(scroll) }
            view.subviews.forEach(walk)
        }
        walk(content)
        for scroll in scrollViews {
            let inWindow = scroll.convert(scroll.bounds, to: nil)
            guard inWindow.maxX > window.frame.width - 360 else { continue }
            let documentHeight = scroll.documentView?.bounds.height ?? 0
            let viewportHeight = scroll.contentView.bounds.height
            guard documentHeight > viewportHeight + 1 else { continue }
            scroll.contentView.scroll(to: NSPoint(x: 0, y: documentHeight - viewportHeight))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }

    /// `SILVICS_SHOW` 的实际动作。抽出来是为了让离屏通道能整块跳过 sheet 类面板。
    @MainActor
    private static func applyPanelFlag(_ app: AppState, panel: String?) {
        // 演示场景里 `SILVICS_SHOW` 一半会建笔记或写 vault，沙箱判定不放行就整块跳过。
        if let panel, writingPanels.contains(panel), !demoWritesAllowed(app) { return }
        switch panel {
            case "quickopen": app.isShowingQuickOpen = true
            case "mentions", "mentions-preview":
                app.refreshMentionGroups()
                app.isShowingMentionsSheet = true
            // 待办模块（issue #70 第 5a 步）。
            case "tasks":
                // 压力数据与基础演示数据二选一：两套都播会让首屏落在基础演示的组里，
                // 超长标题与压力行都排不到第一屏。
                if !seedTaskStressDemo(app) { seedTaskBoardDemo(app) }
                app.openTaskBoard()
                applyTaskCaptureFlags(app)
            // 行内待办范围（计划 §10.2 第三个页签）：只有日记里的 `- [ ] 文字`，任务行不进来（T19）。
            case "tasks-inline":
                seedInlineTodoDemo(app)
                app.openTaskBoard()
                app.applyScope(.task(.inline))
            case "tasks-empty": app.openTaskBoard()
            // 待办详情页（issue #70 第 5b 步、计划 §10.4）。两张：一条带到期的未完成、
            // 一条已完成（详情顶部要出现「完成于 …」）。
            case "tasks-detail":
                seedTaskDetailDemo(app)
                selectTask(app, title: "确认 PG 版本", scope: .open)
            case "tasks-detail-done":
                seedTaskDetailDemo(app)
                selectTask(app, title: "核对迁移后的行数与校验和", scope: .all)
            // 任务模板与新建待办面板（issue #70 第 6 步、计划 §9）。
            // issue #90：新建面板。一个从笔记侧打开、一个从待办侧打开（顺序与默认类型不同）。
            case "new-note-panel":
                app.selectModule(.notes)
                app.requestNewNote(title: "稀疏重复优于集中突击")
            case "new-task-panel":
                seedTaskTemplateDemo(app)
                app.selectModule(.tasks)
                app.requestNewNote(
                    title: "确认 PG 版本",
                    isTask: true,
                    hint: "建好后这一行会显示成复选框，状态存在待办笔记里。"
                )
            // issue #90：从日记里的悬空待办行打开面板，以及确认后的行内效果。
            case "new-task-from-row":
                seedJournalTaskRowDemo(app)
                app.createTaskForTodoTitle("给迁移写回归用例")
            case "new-task-from-row-result":
                seedJournalTaskRowDemo(app)
                app.createTaskForTodoTitle("给迁移写回归用例")
                _ = app.createNote(title: "给迁移写回归用例", isTask: true)
            case "task-template":
                seedTaskTemplateDemo(app)
                app.selectModule(.tasks)
                app.requestNewNote(isTask: true)
            case "task-template-result":
                seedTaskTemplateDemo(app)
                app.selectModule(.tasks)
                if let task = app.createNote(title: "周三周会", isTask: true, template: "周会准备") {
                    print("[Silvics] 任务模板演示：待办《\(task.title)》正文 \(task.body.count) 字")
                } else {
                    print("[Silvics] 任务模板演示：待办没建出来")
                }
            // 旧入口名（issue #102 第 6 条）：日记的「待办总览」那一栏已下线，
            // 它看的就是日记里的行内待办，所以这两个名字改拍待办模块。
            case "todos", "todo-overview": app.openTaskBoard()
            case "todo-jump":
                // 取证用：打开行内待办范围并按文本跳转，走的是列表里点击的同一路径。
                app.openTaskBoard()
                app.applyScope(.task(.inline))
                if let text = ProcessInfo.processInfo.environment["SILVICS_TODO_TEXT"],
                   let todo = app.todoOverview.first(where: { $0.text.contains(text) }) {
                    app.jumpToTodo(todo)
                }
            case "list-collapsed": if app.isListPaneVisible { app.toggleListPane() }
            case "list-expanded": if !app.isListPaneVisible { app.toggleListPane() }
            case "module-notes": app.selectModule(.notes)
            case "module-journal": app.selectModule(.journal)
            case "module-clips": app.selectModule(.clips)
            case "module-other":
                app.selectModule(.other)
                app.applyScope(.other(.all))
            // issue #116：「其他」模块的演示数据与两个范围（全部 / 无标签）。
            case "other-demo":
                seedOtherDemo(app)
                app.selectModule(.other)
                app.applyScope(.other(.all))
                if let target = app.otherSummaries.first(where: { $0.title.contains("灵感") }) {
                    app.select(target.id)
                }
            case "other-untagged":
                seedOtherDemo(app)
                app.selectModule(.other)
                app.applyScope(.other(.untagged))
                if let first = app.visibleSummaries().first { app.select(first.id) }
            case "other-tag":
                seedOtherDemo(app)
                app.selectModule(.other)
                app.applyScope(.other(.tag("灵感")))
                if let first = app.visibleSummaries().first { app.select(first.id) }
            // issue #120：批注演示数据与三个范围。`annotation-demo` 停在原文并打开右栏批注页签，
            // 直接能看到正文高亮与右栏批注列表；其余三个停在批注模块的对应范围。
            case "module-annotation":
                seedAnnotationDemo(app)
                app.selectModule(.annotation)
                app.applyScope(.annotation(.all))
                if let first = app.visibleSummaries().first { app.select(first.id) }
            case "annotation-demo":
                seedAnnotationDemo(app)
                if let source = app.summaries.first(where: { $0.title == "间隔重复与长期记忆" }) {
                    app.select(source.id)
                }
                app.requestReferencePanel(.annotations)
            case "annotation-by-source":
                seedAnnotationDemo(app)
                app.selectModule(.annotation)
                app.applyScope(.annotation(.bySource))
                if let first = app.visibleSummaries().first { app.select(first.id) }
            case "annotation-pending":
                seedAnnotationDemo(app)
                app.selectModule(.annotation)
                app.applyScope(.annotation(.pending))
                if let first = app.visibleSummaries().first { app.select(first.id) }
            case "annotation-tag":
                seedAnnotationDemo(app)
                app.selectModule(.annotation)
                app.applyScope(.annotation(.tag("学习方法")))
                if let first = app.visibleSummaries().first { app.select(first.id) }
            // issue #120：独立批注页与批注搜索。（AN15 顶部来源条；AN07 / AN08 命中字段文案）
            // `annotation-open` 打开一条锚点正常的批注（引文 + 来源 + 回到原文）；
            // `annotation-search` 在批注模块搜「笔记」，同时命中引文（含「合上笔记」）与来源（来源标题带「笔记」）。
            case "annotation-open":
                seedAnnotationDemo(app)
                if let target = app.annotationNotes.first(where: { $0.body.contains("主动回忆") }) {
                    app.openAnnotation(id: target.id)
                }
            case "annotation-search":
                seedAnnotationDemo(app)
                app.selectModule(.annotation)
                app.applyScope(.annotation(.all))
                app.searchQuery = "笔记"
                if let first = app.visibleSummaries().first { app.select(first.id) }
            // issue #121 交互自测场景：只有一篇干净原文与一篇切换用笔记，批注/高亮全部由
            // `SILVICS_SELFTEST=annotation` 用真实 EditorTextView + 菜单/键盘事件做出来。
            case "annotation-flow-demo":
                seedAnnotationFlowDemo(app)
                app.selectModule(.notes)
                app.applyScope(.note(.all))
                if let source = app.summaries.first(where: { $0.title == annotationFlowTitle }) {
                    app.select(source.id)
                }
            case "journal": app.selectModule(.journal); app.applyScope(.journal(.all))
            case "clips", "clip-unread": app.selectModule(.clips); app.applyScope(.clip(.unread))
            case "clips-demo":
                seedClipsDemo(app)
                app.selectModule(.clips)
                app.applyScope(.clip(.unread))
            // issue #119：三档阅读的取证场景。一篇剪藏带离线快照（原版能直接开），
            // 另一篇没有（原版给提示卡）。两篇的正文都是可读的 Markdown。
            case "clips-reading-demo": seedClipReadingDemo(app)
            case "clips-all": app.selectModule(.clips); app.applyScope(.clip(.all))
            case "clips-archived": app.selectModule(.clips); app.applyScope(.clip(.archived))
            case "clips-pending": app.selectModule(.clips); app.applyScope(.clip(.pending))
            case "journal-todos", "journal-todo":
                // 旧入口名（issue #102 第 6 条）：落到待办模块的行内待办，不再回日记模块。
                app.openTaskBoard()
                app.applyScope(.task(.inline))
            // issue #70 §6.3：日记里的七种行（行内待办 ×2 / 已完成 / 进行中 / 测试中 / 未完成带备注 / 悬空）。
            case "journal-task-row": seedJournalTaskRowDemo(app)
            case "journal-templates-nav": app.selectModule(.journal); app.applyScope(.journal(.templates))
            case "note-tag":
                if let tag = ProcessInfo.processInfo.environment["SILVICS_NOTE_TAG"], !tag.isEmpty {
                    app.selectModule(.notes); app.applyScope(.note(.tag(tag)))
                }
            case "clip-tag":
                if let tag = ProcessInfo.processInfo.environment["SILVICS_CLIP_TAG"], !tag.isEmpty {
                    app.selectModule(.clips); app.applyScope(.clip(.tag(tag)))
                }
            case "clip-pdf": importPDFClips(app)
            case "new-clip": app.selectModule(.clips); app.applyScope(.clip(.unread)); app.isShowingNewClip = true
            case "settings-clips": SettingsWindowController.show(app: app, tab: .clips)
            case "lists", "lists-demo": seedListsDemo(app)
            case "issue71-demo": seedIssue71Demo(app)
            case "space-demo": seedSpaceDemo(app)
            case "issue91-demo": seedIssue91Demo(app)
            case "issue102-demo": seedIssue102Demo(app)
            case "issue102-stream": seedIssue102StreamDemo(app)
            case "issue102-long": seedIssue102LongReplyDemo(app)
            case "issue102-skills": seedIssue102SkillCommandDemo(app)
            case "issue102-paste-link": seedIssue102PasteLinkDemo(app)
            case "issue94-demo": seedIssue94Demo(app)
            case "issue97-demo": seedIssue97Demo(app)
            case "link-demo": seedLinkDemo(app)
            case "clip-images": seedClipImageDemo(app)
            case "issue115-images": ClipImageBackfillFixture.seedForCapture(app)
            case "image-demo": seedImageNoteDemo(app)
            case "fence-demo": seedFenceDemo(app)
            case "keys-demo": seedKeyDemo(app)
            case "lv5-demo": seedLevelFiveDemo(app)
            case "inline-images": seedInlineImagesDemo(app, editable: false)
            case "inline-images-note": seedInlineImagesDemo(app, editable: true)
            case "ai-link-demo": seedAIWikiLinkDemo(app)
            case "indent", "indent-demo": seedIndentDemo(app)
            case "tables", "tables-demo": seedTablesDemo(app)
            case "wide-table-demo": seedWideTableDemo(app)
            case "wrapped-table-demo": seedWrappedTableDemo(app)
            case "journal-today": app.goToToday()
            case "backdate":
                // 取证：`SILVICS_BACKDATE=<YYYY-MM-DD>` 指定面板打开时选中的那天。
                // 面板 `onAppear` 优先用它，取走一次就清掉。
                app.pendingBackdateDay = ProcessInfo.processInfo.environment["SILVICS_BACKDATE"]
                app.openBackdateSheet()
            case "backdate-result":
                // 取证：不开面板，直接走提交的同一个入口，截「补记完成」的那一刻。
                if let day = ProcessInfo.processInfo.environment["SILVICS_BACKDATE"], !day.isEmpty {
                    app.backfillJournal(on: day)
                }
            case "settings":
                SettingsWindowController.show(app: app, tab: .appearance)
            case "settings-providers-demo":
                seedDemoProvider(app)
                SettingsWindowController.show(app: app, tab: .providers)
            case "settings-providers":
                SettingsWindowController.show(app: app, tab: .providers)
            case "settings-about":
                SettingsWindowController.show(app: app, tab: .about)
            case "journal-templates", "journal-template", "templates":
                seedDemoTemplates(app)
                app.selectModule(.journal)
                app.applyScope(.journal(.templates))
            case "templates-result":
                // 取证：先落盘 3 份演示模板，再用面板保存时的同一个 `saveJournalTemplate` 新建一份，
                // 然后走 `⌘⇧J` 的同一条链路建今天这篇，截的是真实保存 + 真实新建的结果。
                seedDemoTemplates(app)
                _ = try? app.saveJournalTemplate(
                    nil,
                    name: "早间",
                    order: "4",
                    body: "- [ ] 写今天的三件事\n- [ ] 读 15 分钟"
                )
                app.setJournalTemplateNames(["工作", "生活"])
                app.goToToday()
            case "alias": app.isShowingAliasSheet = true        case "rename": app.isShowingRenameSheet = true
            case "sync": SettingsWindowController.show(app: app, tab: .sync)
            case "ai", "ai-empty":
                app.setAIPanel(.ai)
            case "ai-details", "details":
                app.setAIPanel(.details)
            case "ai-chat":
                seedAIConversation(app)
                app.setAIPanel(.ai)
            case "ai-quote":
                app.setAIPanel(.ai)
                app.aiQuote = AIQuote(
                    noteID: app.current?.id ?? "n-demo",
                    noteTitle: app.current?.title ?? "剪藏标题",
                    text: "稀疏重复优于集中突击：同样的总时长拆成多次，每次之间留出遗忘，回忆本身就在加固记忆。",
                    // 这张图摆的是「选中就自动带上」那张卡片（issue #58 R4），
                    // 显式引用（⌘⇧Q）在卡片头上多一个快捷键标记（issue #66）。
                    source: .selection
                )
            case "ai-sending":
                seedAIConversation(app)
                app.setAIPanel(.ai)
                // 空草稿 + 发送中的那一行 = 「刚开始等第一个字」的样子。
                app.aiStream = AIStreamDraft(sessionID: app.aiSessionID)
            case "ai-error":
                seedAIConversation(app)
                app.setAIPanel(.ai)
                app.setAIError("模型响应超时")
            case "ai-evidence":
                app.setAIPanel(.ai)
                app.aiEvidences = [
                    AIEvidence(
                        url: "https://example.com/spaced-repetition",
                        title: "间隔重复的实验证据",
                        text: "实验组把 60 分钟拆成 6 次，每次 10 分钟，一周后测试回忆率显著高于一次学完的对照组。"
                    )
                ]
            case "ai-no-provider":
                app.setAIPanel(.ai)
                app.setAIError("还没有可用的对话模型：未选择服务商")
            case "settings-ai":
                SettingsWindowController.show(app: app, tab: .ai)
            // 网页检索那一节在 AI 页的中段，靠 `SILVICS_SETTINGS_SIZE` 撑高窗口、
            // `SILVICS_SETTINGS_SCROLL` 定到该 Section（issue #99）。
            case "websearch-demo":
                SettingsWindowController.show(app: app, tab: .ai)
            case "ai-agent-demo":
                seedAIAgentDemo(app)
                app.setAIPanel(.ai)
            case "ai-agent-settings":
                seedAIAgentDemo(app)
                SettingsWindowController.show(app: app, tab: .ai)
            // issue #97 第 3 项：底部提示条按级别取图标与颜色。这一场只摆提示，不建笔记、不写库。
            case "status-notice": seedStatusNotice(app)
            default: break
            }
    }

    /// 仅取证：`SILVICS_SHOW=status-notice` 摆一条提示，`SILVICS_NOTICE_LEVEL` 选哪一级。
    ///
    /// 四条文案都是真实入口里的话（新建待办 / 打开日记 / AI 缺选区 / 保存失败）。
    /// 这一场把自动消失关掉（`statusNoticeLifetime` 恒 `nil`）：否则截到的是空屏。
    @MainActor
    private static func seedStatusNotice(_ app: AppState) {
        let samples: [StatusLevel: String] = [
            .success: "已新建待办《买咖啡豆》。",
            .info: "打开 2025-12-06 的日记。",
            .warning: "先选一条笔记，再在正文里选中一段。",
            .error: "保存失败：磁盘已满。",
        ]
        let raw = ProcessInfo.processInfo.environment["SILVICS_NOTICE_LEVEL"] ?? ""
        let level = StatusLevel(rawValue: raw) ?? .success
        app.statusNoticeLifetime = { _ in nil }
        guard let text = samples[level] else { return }
        app.notify(text, level: level)
    }

    /// 仅取证：`SILVICS_SELFTEST=enter-continue`。
    ///
    /// 在真编辑器上按三次回车：待办、无序、有序各续一行。截图里看得到新条目，
    /// 正文里也能看到「前缀照搬、有序 +1、待办未勾选」三件事。
    @MainActor
    static func runEnterContinueProbe(_ app: AppState) {
        let title = "回车续行演示"
        let body = """
        - [ ] 待办一：回车后应自动出现新的未勾选待办
        - 无序一：回车后应自动出现下一个项目符号
        1. 有序一：回车后序号应变成 2
        """
        if let existing = app.summaries.first(where: { $0.title == title }) {
            app.select(existing.id)
        } else if let note = app.createNote(title: title) {
            app.select(note.id)
        }
        app.bodyDidChange(body)
        app.flushPendingSave()

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            guard let textView = findEditorTextView() else {
                print("[enter-continue] 找不到编辑器，跳过")
                fflush(stdout)
                return
            }
            textView.window?.makeFirstResponder(textView)
            // 逐行按内容定位（正文每回车一次都会变长，行号会漂）。
            let anchors = [
                "待办一：回车后应自动出现新的未勾选待办",
                "无序一：回车后应自动出现下一个项目符号",
                "有序一：回车后序号应变成 2",
            ]
            for anchor in anchors {
                let now = textView.string as NSString
                let found = now.range(of: anchor)
                guard found.location != NSNotFound else { continue }
                var end = found.location + found.length
                let newline = now.range(
                    of: "\n",
                    range: NSRange(location: end, length: now.length - end)
                )
                if newline.location != NSNotFound { end = newline.location }
                textView.setSelectedRange(NSRange(location: end, length: 0))
                textView.insertNewline(nil)
            }
            print("[enter-continue] 结果正文：\(textView.string.replacingOccurrences(of: "\n", with: " ⏎ "))")
            fflush(stdout)
        }
    }

    /// 在所有窗口里找第一个 `EditorTextView`（取证脚本不依赖第一响应者是谁）。
    @MainActor
    private static func findEditorTextView() -> EditorTextView? {
        func search(_ view: NSView) -> EditorTextView? {
            if let editor = view as? EditorTextView { return editor }
            for sub in view.subviews {
                if let found = search(sub) { return found }
            }
            return nil
        }
        for window in NSApp.windows {
            guard let content = window.contentView else { continue }
            if let found = search(content) { return found }
        }
        return nil
    }

    /// 仅取证：`SILVICS_CLIP_LONG=<段数>` 造一篇长剪藏，用于量「长文切换」的耗时（issue #50）。
    ///
    /// 正文由七种块轮流拼：标题、无序、待办、引用、代码、表格、段落。
    /// 和真实剪藏一样是「块多、行多」，不是纯大段落，因此解析与扫描的开销都在。
    @MainActor
    static func seedLongClip(_ app: AppState, paragraphs: Int) {
        let title = "长文压测剪藏"
        guard !app.clipSummaries.contains(where: { $0.title == title }) else { return }
        var parts: [String] = []
        for index in 0..<paragraphs {
            switch index % 7 {
            case 0: parts.append("## 第 \(index) 节：记忆与检索")
            case 1: parts.append("- 列表项 \(index)：这是一段比较长的中文说明，模拟剪藏正文里的列表，含中英混排 mixed text。")
            case 2: parts.append("- [ ] 待办 \(index)：把这件事做完，再看看下一步。")
            case 3: parts.append("> 引用 \(index)：引用里也会有一段话，用来测引用竖线的布局与换行。")
            case 4: parts.append("```swift\nlet gap = [1, 3, 7]\n// 注释：间隔三档\n```")
            case 5: parts.append("| 列一 | 列二 |\n| --- | --- |\n| 甲 \(index) | 乙 \(index) |")
            default: parts.append("正文段落 \(index)：The quick brown fox jumps over the lazy dog. 中英混排，测字距与换行。稀疏重复优于集中突击，同样的总时长拆成多次，每次之间留出遗忘。")
            }
        }
        let draft = ClipDraft(
            url: "https://example.com/long-article",
            title: title,
            site: "压测",
            body: parts.joined(separator: "\n\n"),
            summary: "长文压测：\(parts.count) 块",
            tags: ["压测"],
            status: .read,
            aiState: .done
        )
        // 压测正文里没有远程图片，直接落库：异步的 `saveClip` 会让同一次启动里
        // 紧接着跑的 `clip-switch` 探针读不到这篇。
        _ = try? app.repo.createClip(draft)
        app.refreshClips()
    }

    /// 仅取证：`SILVICS_EDGE_NOTE=1` 造一篇「行宽边界」笔记（issue #57）。
    ///
    /// 正文专挑「按词换行会顶出列外」的东西：长 URL、长英文单词、中英混排、五列表格、
    /// 一行放不下的代码。列宽上限生效时它们必须留在列内，且不能出现横向滚动条。
    @MainActor
    static func seedLineWidthEdgeNote(_ app: AppState) {
        let title = "行宽边界"
        guard !app.summaries.contains(where: { $0.title == title }) else {
            if let existing = app.summaries.first(where: { $0.title == title }) { app.select(existing.id) }
            return
        }
        let body = #"""
        长链接：https://example.com/a-very-long-path-without-spaces/segment-one/segment-two/segment-three/segment-four?id=1234567890&token=abcdefghijklmnopqrstuvwxyz

        长英文单词：Pneumonoultramicroscopicsilicovolcanoconiosis_and_then_some_more_suffix_characters

        中英混排：稀疏重复优于集中突击（spaced repetition）。The quick brown fox jumps over the lazy dog，仍然要在列内换行。

        | 列一 | 列二 | 第三列 | 第四列 | 第五列 |
        | --- | --- | --- | --- | --- |
        | 甲甲甲 | 乙乙乙乙 | 丙丙丙丙丙 | 丁丁丁 | 戊戊戊戊 |
        | a longer cell | b | c | d | e |

        ```swift
        let veryLongIdentifierThatShouldNotPushTheColumnWiderThanTheCap = [1, 3, 7, 14, 28, 56, 112]
        ```
        """#
        if let note = app.createNote(title: title) {
            app.bodyDidChange(body)
            app.flushPendingSave()
            app.loadAll()
            app.select(note.id)
        }
    }

    /// 仅取证：`SILVICS_SELFTEST=clip-switch`。
    ///
    /// 按字数从大到小依次打开剪藏，每次之间留 1.5 秒。真正的耗时看同一份日志里的
    /// `[style] chars=… cache=… total=… ms`：每篇第一次打开必然是 `cache=miss`。
    @MainActor
    static func runClipSwitchProbe(_ app: AppState) {
        let clips = app.clipSummaries.sorted { $0.charCount > $1.charCount }
        guard !clips.isEmpty else {
            print("[clip-switch] 没有剪藏可切")
            fflush(stdout)
            return
        }
        let targets = Array(clips.prefix(3))
        // 两轮：第一轮每篇都是冷启动（cache=miss），第二轮走样式缓存（cache=hit）。
        for round in 0..<2 {
            for (index, clip) in targets.enumerated() {
                let delay = 1.0 + Double(round * targets.count + index) * 1.5
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    print("[clip-switch] round=\(round + 1) -> \(clip.title)（\(clip.charCount) 字）")
                    fflush(stdout)
                    app.select(clip.id)
                }
            }
        }
    }

    /// 仅取证：`SILVICS_SELFTEST=issue115-images-backfill`（issue #115）。
    ///
    /// 配 `SILVICS_SHOW=issue115-images` 用：先摆旧剪藏（正文远程图 + 旧占位快照），
    /// 再走一次真实的 `refreshClipSnapshot`（夹具的渲染 / 图片下载是桩，不联网），
    /// 拍补抓后的界面并打印正文、快照、批注定位结果。
    @MainActor
    static func runClipImageBackfillSelfTest(_ app: AppState, after delay: TimeInterval = 2.5) {
        @MainActor func log(_ line: String) { DebugLog.write("[issue115-images] \(line)") }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let clip = app.clipSummaries.first(where: { $0.title == ClipImageBackfillFixture.title }) else {
                log("找不到夹具剪藏：\(ClipImageBackfillFixture.title)")
                return
            }
            let started = await ClipImageBackfillFixture.backfill(app)
            try? await Task.sleep(nanoseconds: 600_000_000)
            let stored = (try? app.repo.clip(id: clip.id))?.body ?? "nil"
            let remoteGone = !stored.contains(ClipImageBackfillFixture.imageURL)
            let textKept = stored.contains("图片下方正文与批注锚点保持不变。")
            let state = app.clipSnapshotRefresh(for: clip.id)
            let snapshot = (try? ClipSnapshotStore.load(noteID: clip.id, vaultURL: app.repo.vaultURL)) ?? ""
            let snapshotHasPNG = snapshot.contains("data:image/png;base64,")
            log("started=\(started) remoteGone=\(remoteGone) textKept=\(textKept)"
                + " localized=\(state.localizedImages) warning=\(state.warning ?? "nil")"
                + " snapshotPNG=\(snapshotHasPNG)")
            NSApp.activate(ignoringOtherApps: true)
            capture("issue115-images-after")
            if ProcessInfo.processInfo.environment["SILVICS_QUIT_AFTER_SELFTEST"] == "1" {
                try? await Task.sleep(nanoseconds: 500_000_000)
                NSApp.terminate(nil)
            }
        }
    }

    /// 仅取证：`SILVICS_SELFTEST=clip-edit`（issue #62）。
    ///
    /// 走真链路：打开剪藏 → `beginClipBodyEdit` → 在真编辑器上 `insertText` →
    /// `endClipBodyEdit` → 读库复核。日志一行够判：`before=` / `after=` / `db=` / `saved=`。
    /// 三张图：`out.png`（编辑前，由 `schedule()` 抓）、`out-clip-edit-typing.png`
    /// （编辑中）、`out-clip-edit.png`（完成编辑后的只读态）。
    @MainActor
    static func runClipBodyEditSelfTest(_ app: AppState, after delay: TimeInterval = 2.5) {
        @MainActor func log(_ line: String) { DebugLog.write("[clip-edit] \(line)") }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let clip = app.current, clip.type == NoteTypes.clipID else {
                log("当前不是剪藏：\(app.current?.title ?? "nil")，用 SILVICS_SELECT_CLIP 选一篇")
                return
            }
            let before = clip.body
            let mark = "\n【#62 编辑生效】"

            app.beginClipBodyEdit()
            // 切到编辑态是换一个编辑器（`.id` 带编辑态），等它建好再找视图。
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let editor = findEditorTextView(in: window.contentView!) else {
                log("找不到编辑区")
                return
            }
            window.makeFirstResponder(editor)
            editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
            editor.insertText(mark, replacementRange: NSRange(location: NSNotFound, length: 0))
            try? await Task.sleep(nanoseconds: 500_000_000)
            log("编辑中 可编辑=\(editor.isEditable) 视图尾=\(tail(editor.string, 14))"
                + " 草稿尾=\(tail(app.clipDraftBody, 14))")
            // 编辑中这一张：正文末尾已有标记，右上按钮是「完成编辑」。
            NSApp.activate(ignoringOtherApps: true)
            capture("clip-edit-typing")

            app.endClipBodyEdit()
            try? await Task.sleep(nanoseconds: 800_000_000)

            let stored = (try? app.repo.clip(id: clip.id))?.body ?? "nil"
            let saved = stored.hasSuffix(mark)
            log("before=\(tail(before, 14)) after=\(tail(app.current?.body ?? "nil", 14))"
                + " db=\(tail(stored, 14)) saved=\(saved)")
            NSApp.activate(ignoringOtherApps: true)
            capture("clip-edit")

            if ProcessInfo.processInfo.environment["SILVICS_QUIT_AFTER_SELFTEST"] == "1" {
                try? await Task.sleep(nanoseconds: 500_000_000)
                NSApp.terminate(nil)
            }
        }
    }

    @MainActor
    private static func seedAIConversation(_ app: AppState) {
        let noteID = app.aiSessionID
        let store = app.aiStore
        let base = AIMessage.now() - 60_000
        let quote = AIQuote(
            noteID: app.current?.id ?? "n-demo",
            noteTitle: app.current?.title ?? "剪藏标题",
            text: "稀疏重复优于集中突击：同样的总时长拆成多次，每次之间留出遗忘。"
        )
        let messages: [AIMessage] = [
            AIMessage(
                id: "demo-1", at: base, role: AIMessage.roleUser,
                content: "这篇说的「间隔」到底该多长？", quote: quote
            ),
            AIMessage(
                id: "demo-2", at: base + 3_000, role: AIMessage.roleAssistant,
                content: "文中给的是「刚好开始遗忘时」而不是固定天数。实践上先用 1 天、3 天、7 天三档，之后按回忆难度拉开。关键不是日历，是每次回忆都得有点费力。",
                model: "deepseek-chat"
            ),
            AIMessage(
                id: "demo-3", at: base + 8_000, role: AIMessage.roleUser,
                content: "那和集中复习比，总时长一样的话哪个更好？"
            ),
            AIMessage(
                id: "demo-4", at: base + 12_000, role: AIMessage.roleAssistant,
                content: "总时长相同时间隔更好。原因有两条：一是每次回忆都是一次检索练习，二是间隔让遗忘发生，重新提取的难度更高，留下的痕迹更深。集中复习的收益主要停在当时的熟悉感上。",
                model: "deepseek-chat"
            ),
            // 带 Markdown 的回答：标题、列表、待办、引用、代码块、粗体、`[[ ]]` 都要按编辑器渲染。
            AIMessage(
                id: "demo-5", at: base + 18_000, role: AIMessage.roleAssistant,
                content: """
                ## 三档间隔怎么排
                - **第 1 档**：学完当天睡前回忆一次
                - 第 2 档：第 3 天
                  1. 先不看笔记复述
                  2. 再对照原文补漏
                - [ ] 第 3 档排到第 7 天
                > 判据是「有点费力但仍能想起来」，太轻松说明间隔偏短。

                ```swift
                let gap = [1, 3, 7]  // 天数
                ```
                这套排法与 [[稀疏重复优于集中突击]] 一致。
                """,
                model: "deepseek-chat"
            ),
        ]
        _ = try? store.save(messages, noteID: noteID)
        app.reloadAIConversation()
    }

    /// 仅取证：`SILVICS_SHOW=ai-agent-demo` / `ai-agent-settings` 共用的演示数据（issue #98）。
    ///
    /// 右栏一屏要看到三样：一段会话、折叠着的工具调用条、「已更新记忆 · 撤销」轻提示。
    /// 设置页一屏要看到 Agent 开关、长期记忆编辑器、技能库（一条启用一条禁用）、最近变更与撤销。
    ///
    /// 记忆与技能走真实的 `AgentKnowledgeStore` 落进沙箱 vault，截图里的「撤销」点下去真生效。
    /// 变更记录只留两条：先新建技能，再更新记忆；轻提示取最新那条，所以显示的是「已更新记忆」。
    @MainActor
    private static func seedAIAgentDemo(_ app: AppState) {
        let title = "间隔重复与检索练习"
        let body = """
        间隔不是日历上的固定天数，而是「想起来有点费力」的那个时刻。

        先按 1 天、3 天、7 天三档排，之后按回忆难度拉开：
        - 太轻松说明间隔偏短
        - 完全想不起来说明间隔太长，退回上一档重来

        集中复习的收益停在当时的熟悉感上；间隔的收益来自每一次重新检索。
        """
        if let existing = app.summaries.first(where: { $0.title == title }) {
            app.select(existing.id)
            app.bodyDidChange(body)
            app.flushPendingSave()
        } else if let note = app.createNote(title: title) {
            app.select(note.id)
            app.bodyDidChange(body)
            app.flushPendingSave()
        } else {
            print("[Silvics] AI Agent 演示笔记没有建出来")
            return
        }
        // 模块栏停在「日记」时右边有正文、左边列表空着，截图会被读成缺陷。
        // 切回笔记模块的「全部」再选一次，与 `SILVICS_SELECT` 走同一条路径。
        guard let demoID = app.summaries.first(where: { $0.title == title })?.id ?? app.current?.id else {
            return
        }
        app.selectModule(.notes)
        app.applyScope(.note(.all))
        app.select(demoID)

        let base = AIMessage.now() - 60_000
        let store = app.agentKnowledgeStore

        // 禁用那条直接落文件：它当作从另一台设备同步过来的技能，本地没有它的变更记录。
        // 走 `upsertSkill` 会多出一条快照，而画面要的是「两条变更」。
        let dormant = AgentSkill(
            slug: "journal-weekly-review",
            name: "每周复盘",
            description: "把一周日记里的未完成待办整理成下周计划",
            enabled: false,
            updatedAt: base - 2_000,
            usageCount: 2,
            body: """
            ## 触发条件
            用户问「这周做得怎么样」或「下周排什么」时用。

            ## 做法
            1. 读最近 7 天日记
            2. 把未打勾的待办按段落归类
            3. 输出下周 5 条以内的计划
            """
        )
        try? VaultFormat.writeAtomic(Data(dormant.encode().utf8), to: store.skillURL(slug: dormant.slug))

        try? store.upsertSkill(
            slug: "concept-note-summary",
            name: "概念笔记总结",
            description: "把一篇概念笔记压成三行摘要，保留双链",
            body: """
            ## 触发条件
            用户问「这篇讲什么」或要求总结概念笔记时用。

            ## 做法
            1. 先读全文，找出主张、证据、边界三块
            2. 一条一行，不超过三行
            3. 原文里的双链原样保留，不改成纯文本
            """,
            reason: "用户连着两次要求「先说结论」",
            at: base - 1_000
        )
        try? store.updateMemory(
            """
            用户在写 macOS 笔记应用 Silvics，日常记概念笔记与日记。

            - 回答先给结论，再给一两句原因，不要写长段落。
            - 引用原文时保留双链，不要改成纯文本。
            - 不确定就直说不知道，不要编来源。
            """,
            reason: "两轮对话都要求先说结论",
            at: base
        )

        app.reloadAgentKnowledge()
        // 变更记录新的在前，取第一条就是最新那次写入。
        app.agentLastAutoChange = app.agentChanges.first

        let conversation: [AIMessage] = [
            AIMessage(
                id: "agent-demo-1", at: base + 1_000, role: AIMessage.roleUser,
                content: "我这几篇讲间隔重复的笔记能合成一条结论吗？"
            ),
            AIMessage(
                id: "agent-demo-2", at: base + 4_000, role: AIMessage.roleAssistant,
                content: """
                能，三篇说的是同一件事：**间隔的收益来自每次重新检索，而不是复习次数**。

                - 排法：先按 1 / 3 / 7 天三档，再按回忆难度拉开
                - 判据：想起来有点费力但仍想得起，太轻松说明间隔偏短
                """,
                model: "deepseek-chat"
            ),
        ]
        _ = try? app.aiStore.save(conversation, noteID: demoID)
        app.reloadAIConversation()

        // 这一轮提问（`agent-demo-1`）的三步：两次读成功，一次按猜测的技能名去读、没读到。
        // 卡片挂在提问与回答之间，取证才看得到顺序（issue #102 第 2 项）。
        app.aiToolStepsRound = AIToolStepsRound(anchorID: "agent-demo-1", steps: [
            AgentToolResult(
                toolCallID: "call-1", name: AgentToolName.searchNotes,
                content: "命中 3 篇：间隔重复与检索练习 / 遗忘曲线 / 稀疏重复优于集中突击"
            ),
            AgentToolResult(
                toolCallID: "call-2", name: AgentToolName.readNote,
                content: "《间隔重复与检索练习》1320 字，第 2 段给了 1 / 3 / 7 三档"
            ),
            AgentToolResult(
                toolCallID: "call-3", name: AgentToolName.readSkill,
                content: "没有技能 weekly-review", isError: true
            ),
        ])
    }

    /// 仅取证：备好「上一篇日记 + 今天日记」，供 `SILVICS_JOURNAL_MERGE` 演示按段融合。
    ///
    /// 今天的正文只有模块骨架，跑完融合后每条未完成项落在同名段末尾。
    @MainActor
    private static func seedMergeDemo(_ app: AppState) {
        let today = JournalDate.today()
        let previous = JournalDate.offset(today, by: -1)
        app.debugSeedJournal(on: previous, body: """
        ## 工作
        - [ ] 把保存链路倒过来
        - [x] 补类型注册表
        ## 生活
        - [ ] 跑步 20 分钟
        """)
        app.debugSeedJournal(on: today, body: """
        ## 工作
        - [ ] 写批次 6 的测试
        ## 生活
        - [ ] 买咖啡豆
        """)
        _ = app.openJournal(on: today, using: [])
    }

    /// 仅取证：`SILVICS_SHOW=clip-pdf` + `SILVICS_CLIP_FILE=<pdf>[:<pdf>…]`。
    /// 走真实的 `ClipIngest` 与 `saveClip`，用来截「PDF 剪藏存进去后读起来什么样」。
    /// 两个入口（`RootView.onAppear` 与离屏通道）都会调 `applyShowFlag`，导入只能跑一次，
    /// 否则同一份 PDF 会落两份。
    nonisolated(unsafe) private static var didImportPDF = false

    @MainActor
    private static func importPDFClips(_ app: AppState) {
        guard !didImportPDF else { return }
        didImportPDF = true
        let raw = ProcessInfo.processInfo.environment["SILVICS_CLIP_FILE"] ?? ""
        for path in raw.split(separator: ":").map(String.init) where !path.isEmpty {
            let url = URL(fileURLWithPath: path)
            do {
                let outcome = try ClipIngest.outcome(fromFile: url)
                if app.existingClip(forBody: outcome.draft.body) != nil {
                    print("[clip-pdf] 跳过重复：\(url.lastPathComponent)")
                    continue
                }
                // PDF 抽出来的是纯文本，没有远程图片；直接落库，后面按范围选中的是这篇。
                _ = try app.repo.createClip(outcome.draft)
                app.refreshClips()
                print("[clip-pdf] 已导入 \(url.lastPathComponent)：\(outcome.draft.body.count) 字\(outcome.warnings.joined(separator: " / "))")
            } catch {
                print("[clip-pdf] 导入失败 \(url.lastPathComponent)：\(error.localizedDescription)")
            }
        }
        app.selectModule(.clips)
        app.applyScope(.clip(.all))
    }

    /// 仅取证：三篇剪藏，覆盖未读 / 已读 / 待整理三种状态。
    ///
    /// 剪藏的列表、右栏摘要、底部新建行都要有真实条目才看得出版式。
    @MainActor
    private static func seedClipsDemo(_ app: AppState) {
        guard app.clipTotalCount == 0 else { return }
        let demos: [(title: String, site: String, summary: String, tags: [String], status: ClipStatus, aiState: ClipAIState)] = [
            (
                "稀疏重复优于集中突击",
                "少数派",
                "同样的总时长拆成多次，每次之间留出遗忘，回忆本身就在加固记忆。集中突击只在短周期里占优。",
                ["记忆", "学习方法"],
                .unread,
                .done
            ),
            (
                "为什么清单比目标更管用",
                "Matrix",
                "目标描述终态，清单描述下一个动作。终态无法直接执行，动作可以。",
                ["行动"],
                .read,
                .done
            ),
            (
                "笔记的维护成本决定它会不会死",
                "个人博客",
                "整理成本高于写作收益时，笔记系统会在三个月内停摆。降低维护成本比提升容量更重要。",
                ["笔记方法"],
                .unread,
                .pending
            ),
        ]
        for demo in demos {
            let draft = ClipDraft(
                url: "https://example.com/\(demo.title)",
                title: demo.title,
                site: demo.site,
                body: demo.summary + "\n\n" + String(repeating: "这是正文段落，用来撑出剪藏阅读视图的高度。\n\n", count: 6),
                summary: demo.summary,
                tags: demo.tags,
                status: demo.status,
                aiState: demo.aiState
            )
            _ = try? app.repo.createClip(draft)
            app.refreshClips()
        }
        app.selectModule(.notes)
    }

    /// 仅取证：`SILVICS_SHOW=clips-reading-demo`（issue #119）。
    ///
    /// 两篇剪藏，专门给三档阅读取证：
    /// - 「三档阅读演示」：带一份自包含的离线快照（`attachments/<id>/original.html`），
    ///   「原版」档能直接渲染；正文是带标题 / 列表 / 引用 / 加粗的 Markdown，「Markdown」档能看到标记。
    /// - 「没有原版快照的剪藏」：不存快照，「原版」档走提示卡（先补抓原版 / 切到阅读版）。
    ///
    /// 快照直接走 `ClipSnapshotStore.save` 落盘（与真实链路同一个入口），不联网。
    /// 写完切到剪藏模块的「全部」并选中第一篇，再交给 `SILVICS_CLIP_MODE` 切档。
    @MainActor
    private static func seedClipReadingDemo(_ app: AppState) {
        let title = "三档阅读演示"
        let withSnapshot = "没有原版快照的剪藏"
        let body = """
        ## 一、阅读版与 Markdown

        - 阅读版是裁好的正文：标题、列表、引用都按渲染态显示
        - Markdown 档露出源文：`##`、`- ` 与 `**加粗**` 都在
        - 两个档共用同一份正文与同一个编辑会话

        > 引用一段：正文是唯一真相，模式只是怎么看。

        正文段落，带**加粗**与 `行内代码`，用来验 Markdown 档能把标记都露出来。

        ### 二、原版

        原版是离线快照：不连网、不跑脚本，保留原站排版。

        | 档位 | 看什么 |
        | --- | --- |
        | 阅读版 | 裁好的正文 |
        | 原版 | 离线网页快照 |
        | Markdown | 正文源文 |
        """
        let plainBody = "这篇剪藏没有原版快照，原版档会给出可操作的提示卡：先补抓原版 / 切到阅读版。\n\n正文仍然在阅读版与 Markdown 档里。"

        if !app.clipSummaries.contains(where: { $0.title == title }) {
            let draft = ClipDraft(
                url: "https://example.com/reading-demo",
                title: title,
                sourceTitle: title,
                site: "少数派",
                author: "示例作者",
                published: "2026-11-20",
                body: body,
                summary: "三档阅读的演示：阅读版 / 原版 / Markdown。",
                tags: ["记忆", "阅读"],
                status: .unread,
                aiState: .done
            )
            if let clip = try? app.repo.createClip(draft) {
                let html = """
                <!DOCTYPE html><html lang="zh"><head><meta charset="utf-8"><title>三档阅读演示 · 原版</title>
                <style>
                body{margin:0;padding:28px 34px;font-family:-apple-system,"PingFang SC",sans-serif;
                background:#fffdf6;color:#20241f;line-height:1.75}
                h1{font-size:26px;margin:0 0 8px}
                .meta{color:#6b7063;font-size:13px;margin-bottom:20px}
                h2{font-size:19px;margin:24px 0 8px;border-bottom:1px solid #e7e4da;padding-bottom:4px}
                blockquote{margin:14px 0;padding:8px 14px;border-left:3px solid #7c9184;color:#3b4238}
                li{margin:4px 0}
                </style></head>
                <body><article>
                <h1>稀疏重复优于集中突击</h1>
                <div class="meta">少数派 · 2026-11-20 · 离线原版快照</div>
                <p>这是从网页上存下来的原版排版：保留原站的标题、段落、列表与引用样式，断网也能打开。</p>
                <h2>为什么原版有用</h2>
                <p>正文被抽取成 Markdown 之后会丢掉原站的视觉层次；原版快照保留这些信息，也方便对照抽取是否漏了东西。</p>
                <blockquote>快照不跑脚本、不发请求，链接点击也不会跳转。</blockquote>
                <h2>三档怎么选</h2>
                <ul><li>阅读版：日常阅读与检索，正文可搜索</li><li>原版：想看原站排版、核对原文</li><li>Markdown：想改正文或看原始标记</li></ul>
                </article></body></html>
                """
                try? ClipSnapshotStore.save(html: html, noteID: clip.id, vaultURL: app.repo.vaultURL)
            }
            app.refreshClips()
        }

        if !app.clipSummaries.contains(where: { $0.title == withSnapshot }) {
            let draft = ClipDraft(
                url: "https://example.com/reading-demo-no-snapshot",
                title: withSnapshot,
                sourceTitle: withSnapshot,
                site: "个人博客",
                body: plainBody,
                summary: "没存快照时原版档的提示卡。",
                tags: ["阅读"],
                status: .read,
                aiState: .done
            )
            _ = try? app.repo.createClip(draft)
            app.refreshClips()
        }

        app.selectModule(.clips)
        app.applyScope(.clip(.all))
        // `SILVICS_SELECT_CLIP` 在播种之前已经跑过一次（那时库里还没有这两篇）；
        // 场景播种完再按它选一次，同一个关键字才能选到第二篇（没快照的那篇）。
        let keyword = ProcessInfo.processInfo.environment["SILVICS_SELECT_CLIP"] ?? ""
        if !keyword.isEmpty,
           let match = app.clipSummaries.first(where: { $0.title.contains(keyword) }) {
            app.select(match.id)
        } else if let first = app.clipSummaries.first(where: { $0.title == title }) {
            app.select(first.id)
        }
    }

    /// 仅取证：`SILVICS_SHOW=lists` 建两篇列表演示笔记并选中其中一篇。
    ///
    /// - 「列表渲染演示」：无序 / 有序 / 引用同一篇，用来验符号、序号、软换行对齐（截图 1、3）。
    /// - 「待办渲染演示」：只有待办行，一条已完成一条未完成，用来验复选框浮层（截图 2）。
    ///
    /// `SILVICS_SELECT` 在这一步之后才跑（顺序见 `applyShowFlag`），所以选哪篇由它决定。
    @MainActor
    private static func seedListsDemo(_ app: AppState) {
        let demos: [(title: String, body: String)] = [
            ("列表渲染演示", """
            ## 无序
            - 列表标记压宽到 ≈ 0，正文从缩进处开始
            - 软换行之后第二行的左缘要与首行正文对齐，所以这一条故意写得很长，长到一定会换行，用来检查对齐
            - 第三条

            ## 有序
            1. 先跑 XCTest
            2. 再跑截图
            10. 序号用原文，不重排

            > 引用里的 `>` 也压宽，左侧留一条竖线
            结束行，光标停在这里看其他行的渲染态。
            """),
            ("待办渲染演示", """
            ## 待办
            - [x] 列表标记压宽到 ≈ 0
            - [ ] 待办复选框改成浮层
            - [ ] 光标行露源码，其余行渲染

            光标停在最后一行，三条待办都保持渲染态。
            """),
            ("列表列对齐演示", """
            ## 无序
            - 一级
              - 二级
                - 三级

            ## 有序
            1. 一级
              1. 二级
                10. 三级

            ## 待办
            - [ ] 一级
              - [ ] 二级
                - [ ] 三级

            ## 同层级三种列表
            - 圆点
            1. 序号
            - [ ] 方框

            光标停在这里。
            """),
            ("多级列表演示", """
            ## 两级
            - 一级：正文与标题同左缘
              - 二级：右移一格
                - 三级：再右移一格
              - 二级有序
                1. 第一项
                2. 第二项

            ## 待办层级
            - [ ] 一级待办
              - [ ] 二级待办
                - [x] 三级待办（已完成）

            ## 引用
            > 一级引用
              > 二级引用

            光标停在这里，上面都保持渲染态。
            """),
        ]

        var createdCount = 0
        for demo in demos {
            if let existing = app.summaries.first(where: { $0.title == demo.title }) {
                app.select(existing.id)
                app.bodyDidChange(demo.body)
                app.flushPendingSave()
                createdCount += 1
                continue
            }
            guard let note = app.createNote(title: demo.title) else { continue }
            app.bodyDidChange(demo.body)
            app.flushPendingSave()
            app.select(note.id)
            createdCount += 1
        }
        if createdCount == 0 { print("[Silvics] 列表演示笔记没有建出来") }

        // `SILVICS_SELECT` 在 `applyShowFlag` 里跑得比这里早（那时笔记还不存在），
        // 所以这里再按同一个关键字选一次，截图才能指定截哪篇。
        if let keyword = ProcessInfo.processInfo.environment["SILVICS_SELECT"],
           let match = app.summaries.first(where: { $0.title.contains(keyword) }) {
            app.selectModule(.notes)
            app.applyScope(.note(.all))
            app.select(match.id)
        }
    }

    /// 「空列表 Tab 演示」正文：三行，末行是空列表项（`- ` 后面带一个空格）。
    ///
    /// 显式拼换行，不写多行字面量：末行结尾那个空格写进 `"""` 里肉眼看不见，
    /// 而且容易被编辑器的「去行尾空白」抹掉，走到这里就变成 `-` 与 `- ` 两种完全不同的用例。
    ///
    /// 不在末尾多留一个换行：多留一层空段落，插入点会落到下一行的空段落上，
    /// 截图里就看不出「插入点正停在这个空列表项里」。
    private static let issue71EmptyListItemBody = "- 早上 6 点叫九九起床补英语作业。\n- 晚上回家\n- "

    /// 「分隔线演示」正文：六种分隔符写法（`---` / `* * *` / `___` / `- - -`），
    /// 加两段负例 —— 紧跟文字的三个短划线是 Setext 下划线（二级标题），围栏里的短划线不是分隔线。
    private static let issue71ThematicBreakBody = #"""
    上面是一段普通正文。

    ---

    第二种写法：

    * * *

    第三种：

    ___

    带空格的短划：

    - - -

    这一段后面跟三个短划线，是二级标题（Setext），不画分隔线：

    甲标题
    ---

    围栏里的短划线不是分隔线：

    ```
    ---
    ```
    """#

    /// issue #91 的演示正文：父列表项下面紧跟一行只有标记的空子列表行。
    ///
    /// 父子两行之间**没有空行**。空行会让 `swift-markdown` 把两行拆成两个块，
    /// 复现不出来 —— 复现的关键正是「`- 白天` + `  - `」相邻，被读成 Setext 标题。
    private static let issue91EmptyChildBody = "## 日记\n- 白天\n  - \n  - 继续优化 DreamRealm，主要\n- 晚上回去出租屋重启了网络，又好了，网络时好时坏的。"

    /// issue #102 第 1 条的演示正文：普通段落 + 一行空的无序列表标记，后面跟一段真 Setext 标题做对照。
    ///
    /// 两行之间**没有空行**。有空行就是两个块，`- ` 不会成为上一段的下划线，复现不出来。
    /// 末尾的 `真标题\n---` 是同一屏里的对照：真 Setext 仍要按 H2 排字，改动不能把它带走。
    private static let issue102DemoBody = "技术细节包含但不限于\n- \n\n真标题\n---\n"

    /// issue #94 的演示笔记与目标标题。
    ///
    /// 正文照 issue 截图：几行已经存在的引用（绿色实线）+ 最后一行还没建的引用（灰色虚线）。
    /// 正文一个字都不改，只新建最后一篇 —— 这正是出 bug 的条件：
    /// 外部正文没变（`bodyRevision` 加了、文本一样），但 `resolvedKeys` 换了。
    private static let issue94DemoTitle = "工作"
    private static let issue94ResolvedTitles = [
        "pathpal: 修复 Activity 页面的 UI",
        "Silvics: 优化体验",
        "DreamRealm: 优化判星逻辑",
    ]
    private static let issue94Target = "test"

    /// 仅取证：`SILVICS_SHOW=issue94-demo` 复现 issue #94 第 1 条
    /// 「新建笔记 / 待办后当前编辑区的链接样式不刷新，切一篇再切回来才对」。
    ///
    /// 做法：先把演示笔记选进编辑区（此时最后一行 `[[test]]` 是灰色虚线），
    /// 等编辑器挂好，再按补全面板「新建笔记」那条路建一篇同名笔记（`opensAfterCreate=false`，
    /// 正文不动、不跳转）。旧代码上「建完这一轮」的重排被漏掉，引用停在悬空样式 —— 本机
    /// 5/5 次都停在悬空，只有偶发的一次多余渲染会顺手把它救回来；新代码上这一轮就重排。
    ///
    /// - `SILVICS_94_STEP=before`：不建，截「建之前」的悬空态。
    /// - `SILVICS_94_STEP=panel`：走真的新建面板（sheet），确认后截 —— issue 报的就是这条路。
    /// - `SILVICS_94_STEP=panel-switch`：面板建完再切走切回，复现「切一下就好了」。
    /// - `SILVICS_94_STEP=create`：不开面板直接建。对照用：这条路后面常跟一次多余的渲染，
    ///   旧代码上也能被救回来，说明症状是「少排一次」而不是「永远不排」。
    @MainActor
    private static func seedIssue94Demo(_ app: AppState) {
        let target = issue94Target
        // 前三行要能渲染成已解析：那三篇先建出来（沙箱内，不进真实库）。
        for linkTitle in issue94ResolvedTitles
        where !app.summaries.contains(where: { $0.title == linkTitle }) {
            _ = app.createNote(title: linkTitle)
        }
        let body = (issue94ResolvedTitles.map { "[[\($0)]]" } + ["[[\(target)]]"]).joined(separator: "\n")
        let demo: Note?
        if let existing = app.summaries.first(where: { $0.title == issue94DemoTitle }) {
            app.select(existing.id)
            app.bodyDidChange(body)
            app.flushPendingSave()
            demo = app.current
        } else if let note = app.createNote(title: issue94DemoTitle) {
            app.bodyDidChange(body)
            app.flushPendingSave()
            app.select(note.id)
            demo = app.current
        } else {
            print("[Silvics] issue #94 演示笔记没有建出来")
            return
        }
        guard let demo else { return }

        let step = ProcessInfo.processInfo.environment["SILVICS_94_STEP"] ?? "panel"
        guard step != "before" else { return }

        /// 切走再切回来：旧代码上这一步才让引用变成已解析。
        func switchAwayAndBack(created: Note, awayAfter: Double, backAfter: Double) {
            guard let elsewhere = app.summaries.first(where: { $0.id != demo.id && $0.id != created.id }) else {
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + awayAfter) { app.select(elsewhere.id) }
            DispatchQueue.main.asyncAfter(deadline: .now() + backAfter) { app.select(demo.id) }
        }

        // 编辑器已经挂上、也按当时的 `resolvedKeys`（还没有这篇）排过样式后再动手。
        // 默认截图在 2.2 s，`panel-switch` 要再切两个来回，所以整体提前。
        let switching = step.hasSuffix("switch")
        DispatchQueue.main.asyncAfter(deadline: .now() + (switching ? 0.75 : 1.0)) {
            if step.hasPrefix("panel") {
                // 补全 / 新建面板那条路：先开真的 sheet，再按面板确认那一下建。
                app.requestNewNote(title: target, opensAfterCreate: false)
                DispatchQueue.main.asyncAfter(deadline: .now() + (switching ? 0.35 : 0.6)) {
                    guard let created = app.createNote(title: target) else {
                        print("[Silvics] issue #94 目标笔记没有建出来")
                        return
                    }
                    if switching { switchAwayAndBack(created: created, awayAfter: 0.25, backAfter: 0.55) }
                }
                return
            }
            // 不开面板直接建（`opensAfterCreate=false`，正文不动）。
            app.newNoteRequest = NewNoteRequest(title: target, opensAfterCreate: false)
            guard let created = app.createNote(title: target) else {
                print("[Silvics] issue #94 目标笔记没有建出来")
                return
            }
            if switching { switchAwayAndBack(created: created, awayAfter: 0.4, backAfter: 0.7) }
        }
    }

    /// 仅取证：`SILVICS_SHOW=issue102-demo` 建 issue #102 第 1 条的演示笔记。
    ///
    /// 配 `SILVICS_SELFTEST=issue102` 用：插入点先落在空列表行末尾（用户报的原样状态），
    /// 再真按键敲 `12`，两次都拍图。
    @MainActor
    private static func seedIssue102Demo(_ app: AppState) {
        let title = "空列表行演示"
        if let existing = app.summaries.first(where: { $0.title == title }) {
            app.select(existing.id)
            app.bodyDidChange(issue102DemoBody)
            app.flushPendingSave()
        } else if let note = app.createNote(title: title) {
            app.bodyDidChange(issue102DemoBody)
            app.flushPendingSave()
            app.select(note.id)
        } else {
            print("[Silvics] issue #102 演示笔记没有建出来")
            return
        }

        // `SILVICS_SELECT` 跑得比建笔记早，建完再选一次（同 `seedIssue91Demo`）。
        if let keyword = ProcessInfo.processInfo.environment["SILVICS_SELECT"],
           let match = app.summaries.first(where: { $0.title.contains(keyword) }) {
            app.selectModule(.notes)
            app.applyScope(.note(.all))
            app.select(match.id)
        }
    }

    /// 仅取证：`SILVICS_SHOW=issue102-stream` 摆 issue #102 第 3 条（动态输出）的各态。
    ///
    /// 一份会话、一条提问，按 `SILVICS_STREAM_STATE` 停在其中一拍：
    /// - `begin`：刚开始等第一个字（空草稿 + 「正在生成」）；
    /// - `mid`：已经流出半段，三步工具排在文字上面；
    /// - `final`：收尾落库，工具在上、回答在下；
    /// - `stop`：点过停止（问题与工具都还在，没有半截回答、没有失败条）；
    /// - `fail`：失败 + 「重试」；
    /// - `switch`：这一篇在生成，人已经切到《跑步记录》——那一篇什么都不该露出来。
    ///
    /// 全部直接摆状态，不联网：图上的每一个字都是这份 fixture 里写死的。
    @MainActor
    private static func seedIssue102StreamDemo(_ app: AppState) {
        let state = ProcessInfo.processInfo.environment["SILVICS_STREAM_STATE"] ?? "mid"
        let title = "间隔重复与检索练习"
        let body = """
        间隔不是日历上的固定天数，而是「想起来有点费力」的那个时刻。

        先按 1 天、3 天、7 天三档排，之后按回忆难度拉开：
        - 太轻松说明间隔偏短
        - 完全想不起来说明间隔太长，退回上一档重来
        """
        if let existing = app.summaries.first(where: { $0.title == title }) {
            app.select(existing.id)
            app.bodyDidChange(body)
            app.flushPendingSave()
        } else if let note = app.createNote(title: title) {
            app.select(note.id)
            app.bodyDidChange(body)
            app.flushPendingSave()
        } else {
            print("[Silvics] issue #102 动态输出演示笔记没有建出来")
            return
        }
        app.selectModule(.notes)
        app.applyScope(.note(.all))
        guard let demoID = app.summaries.first(where: { $0.title == title })?.id ?? app.current?.id else {
            return
        }
        app.select(demoID)

        let base = AIMessage.now() - 20_000
        var conversation: [AIMessage] = [
            AIMessage(
                id: "stream-q", at: base, role: AIMessage.roleUser,
                content: "我这几篇讲间隔重复的笔记能合成一条结论吗？"
            ),
        ]
        if state == "final" {
            conversation.append(
                AIMessage(
                    id: "stream-a", at: base + 9_000, role: AIMessage.roleAssistant,
                    content: """
                    能，三篇说的是同一件事：**间隔的收益来自每次重新检索，而不是复习次数**。

                    - 排法：先按 1 / 3 / 7 天三档，再按回忆难度拉开
                    - 判据：想起来有点费力但仍想得起，太轻松说明间隔偏短
                    - 集中复习的收益停在当时的熟悉感上
                    """,
                    model: "deepseek-chat"
                )
            )
        }
        _ = try? app.aiStore.save(conversation, noteID: demoID)
        app.reloadAIConversation()

        // 这一轮的步骤挂在提问后面：截图里要能看到「工具在文字上面」（第 2 项 + 第 3 项）。
        let steps: [AgentToolResult] = state == "begin" || state == "stop" ? [] : [
            AgentToolResult(
                toolCallID: "call-1", name: AgentToolName.searchNotes,
                content: "命中 3 篇：间隔重复与检索练习 / 遗忘曲线 / 稀疏重复优于集中突击"
            ),
            AgentToolResult(
                toolCallID: "call-2", name: AgentToolName.readNote,
                content: "《间隔重复与检索练习》1320 字，第 2 段给了 1 / 3 / 7 三档"
            ),
            AgentToolResult(
                toolCallID: "call-3", name: AgentToolName.listSkills,
                content: "2 个技能：概念笔记总结、每周复盘"
            ),
        ]
        app.aiToolStepsRound = AIToolStepsRound(anchorID: "stream-q", steps: steps)

        // 流到一半的正文：故意停在半句上，一眼能看出「还在写」。
        let midway = """
        能，三篇说的是同一件事：**间隔的收益来自每次重新检索，而不是复习次数**。

        - 排法：先按 1 / 3 / 7 天三档，再按回忆
        """
        // 拍照前把窗口叫到前台。窗口不是 key 时左侧导航栏的材质渲染成一片黑，
        // 截图会被读成「界面坏了」，而这不是这条要验的事。
        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows.first(where: { $0.contentView != nil })?.makeKeyAndOrderFront(nil)

        switch state {
        case "begin":
            app.aiStream = AIStreamDraft(sessionID: demoID)
        case "mid":
            app.aiStream = AIStreamDraft(sessionID: demoID, text: midway)
        case "fail":
            app.setAIError("模型响应超时", sessionID: demoID)
        case "switch":
            seedIssue102StreamOtherNote(app)
            // 切走之后这一篇仍在生成：草稿与步骤都还在，只是不显示在《跑步记录》那一页。
            app.aiStream = AIStreamDraft(sessionID: demoID, text: midway)
        default:
            break
        }
        app.setAIPanel(.ai)
    }

    /// `SILVICS_STREAM_STATE=switch` 的另一篇：人已经在这里，右栏只该有这一篇的会话。
    @MainActor
    private static func seedIssue102StreamOtherNote(_ app: AppState) {
        let title = "跑步记录"
        let body = "内道 2k × 4，组休 2 分钟。最后一组跑完心率还在 170。"
        let noteID: String
        if let existing = app.summaries.first(where: { $0.title == title }) {
            app.select(existing.id)
            app.bodyDidChange(body)
            app.flushPendingSave()
            noteID = existing.id
        } else if let created = app.createNote(title: title) {
            noteID = created.id
            app.bodyDidChange(body)
            app.flushPendingSave()
            app.select(created.id)
        } else {
            return
        }
        app.selectModule(.notes)
        app.applyScope(.note(.all))
        app.select(noteID)

        let base = AIMessage.now() - 90_000
        _ = try? app.aiStore.save([
            AIMessage(id: "run-q", at: base, role: AIMessage.roleUser, content: "帮我按周整理这份跑步记录。"),
            AIMessage(
                id: "run-a", at: base + 2_000, role: AIMessage.roleAssistant,
                content: "这周 4 组内道 2k，组休都在 2 分钟。最后一组结束心率 170，比上周高 5 次，先别加量。",
                model: "deepseek-chat"
            ),
        ], noteID: noteID)
        app.reloadAIConversation()
    }

    /// 仅取证：`SILVICS_SHOW=issue102-long` 摆 issue #102 第 4 条（长输出收起 / 展开）。
    ///
    /// 长回答里同时放长段落、小标题、列表、引用、代码块、表格与 `[[ ]]`：折叠只裁高度，
    /// 这些块要照常渲染。`SILVICS_LONG_REPLY_STATE`：
    /// - `short`：两行回答，一个「展开」都不该出；
    /// - `collapsed`（默认）：收起，露出前 8 行与「展开」；
    /// - `expanded`：手动展开后的完整正文与「收起」。
    /// 窄栏用同一个场景，启动时再加 `SILVICS_WINDOW_SIZE=900x600`。
    @MainActor
    private static func seedIssue102LongReplyDemo(_ app: AppState) {
        let state = ProcessInfo.processInfo.environment["SILVICS_LONG_REPLY_STATE"] ?? "collapsed"
        let title = "长回答演示"
        let body = "这一篇只用来放一条长回答，正文不参与布局判断。"
        if let existing = app.summaries.first(where: { $0.title == title }) {
            app.select(existing.id)
            app.bodyDidChange(body)
            app.flushPendingSave()
        } else if let created = app.createNote(title: title) {
            app.select(created.id)
            app.bodyDidChange(body)
            app.flushPendingSave()
        } else {
            print("[Silvics] issue #102 长回答演示笔记没有建出来")
            return
        }
        app.selectModule(.notes)
        app.applyScope(.note(.all))
        guard let demoID = app.summaries.first(where: { $0.title == title })?.id ?? app.current?.id else {
            return
        }

        let longAnswer = """
        结论：**先把「检索」当成复习，再把间隔当成日程**。三篇笔记说的是同一件事，只是各自从不同角度切入。

        ### 为什么关键是检索
        间隔的收益不来自「又看了一遍」，而来自每次都要把它从记忆里拉出来。只要拉得动，间隔就可以继续拉长；拉不动就退回上一档。这条判断比固定日历可靠，因为它量的是你当下的记忆强度，不是一个平均值。

        具体排法可以照下面这三步走：

        1. 先按 1 天、3 天、7 天排三档，不急着加更多档位
        2. 每次复习时问自己：想起来有点费力，但还是想得起来吗
        3. 太轻松就跳一档，完全想不起来就退回上一档，并在当天补一次

        > 把「复习次数」换成「成功检索次数」，记录表的大部分列都可以删掉。

        排期函数只做一件事：根据上次的结果给下一次定日期。

        ```swift
        func nextInterval(previous: Int, recalled: Bool) -> Int {
            recalled ? min(previous * 2, 30) : max(previous / 2, 1)
        }
        ```

        | 情况 | 下一次 | 记录什么 |
        | --- | --- | --- |
        | 轻松想起 | 往后跳一档 | 只记日期 |
        | 有点费力 | 保持当前档位 | 记下犹豫的地方 |
        | 完全想不起 | 退回上一档 | 记下缺的那条线索 |

        最后一条来自 [[间隔重复与检索练习]]：不要把「今天复习完了」当成完成，
        只有真的把它从记忆里拉出来了，这一次才算数。
        """

        let shortAnswer = """
        可以合成一条结论：**间隔的收益来自每次重新检索，而不是复习次数**。
        先把 1 / 3 / 7 天三档跑顺，再按回忆难度拉开。
        """

        let base = AIMessage.now() - 30_000
        var conversation: [AIMessage] = [
            AIMessage(
                id: "long-q", at: base, role: AIMessage.roleUser,
                content: "这几篇能合成一条结论吗？"
            ),
        ]
        conversation.append(
            AIMessage(
                id: "long-a", at: base + 9_000, role: AIMessage.roleAssistant,
                content: state == "short" ? shortAnswer : longAnswer,
                model: "deepseek-chat"
            )
        )
        _ = try? app.aiStore.save(conversation, noteID: demoID)
        // 展开态要在第一次读会话前摆好：视图一出现就是完整正文，列表的「滚到最新一条」
        // 才会把末尾的「收起」也带进画面（`loadAIConversation` 只丢掉对不上的 id）。
        if state == "expanded" {
            app.aiExpandedMessages = ["long-a"]
        }
        app.reloadAIConversation()

        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows.first(where: { $0.contentView != nil })?.makeKeyAndOrderFront(nil)
        app.setAIPanel(.ai)
    }

    /// 仅取证：`SILVICS_SHOW=issue102-skills` 摆 issue #102 第 5 条（输入框 `/` 选技能）。
    ///
    /// 四篇已启用技能 + 一篇停用（不能进候选）+ 一条超长名字/说明（行内截断取证）。
    /// `SILVICS_SKILL_STATE`：
    /// - `opened`（默认）：只打了 `/`，四篇都列出来；
    /// - `filtered`：`/skill:复盘`，按显示名筛到一篇；
    /// - `selected`：`/skill:` 后按两次↓，第三条高亮；
    /// - `inserted`：同上，但按 Return 选中——草稿里只剩规范写法，候选收起；
    /// - `nomatch`：`/skill:量子`，没有命中，提示 Return 换行；
    /// - `send`：草稿里已经写好规范命令词，走真发送链路（假模型通道），
    ///   把实际请求写到 `SILVICS_SKILL_LOG`，证明技能全文真的进了系统消息。
    ///
    /// 只碰沙箱 vault；`send` 态关掉后台复盘，免得假通道之后又去真调模型。
    @MainActor
    private static func seedIssue102SkillCommandDemo(_ app: AppState) {
        let state = ProcessInfo.processInfo.environment["SILVICS_SKILL_STATE"] ?? "opened"
        let title = "间隔重复与检索练习"
        let body = """
        间隔不是日历上的固定天数，而是「想起来有点费力」的那个时刻。

        先按 1 天、3 天、7 天三档排，之后按回忆难度拉开。
        """
        if let existing = app.summaries.first(where: { $0.title == title }) {
            app.select(existing.id)
            app.bodyDidChange(body)
            app.flushPendingSave()
        } else if let note = app.createNote(title: title) {
            app.select(note.id)
            app.bodyDidChange(body)
            app.flushPendingSave()
        } else {
            print("[Silvics] issue #102 skill 演示笔记没有建出来")
            return
        }
        app.selectModule(.notes)
        app.applyScope(.note(.all))
        guard let demoID = app.summaries.first(where: { $0.title == title })?.id ?? app.current?.id else {
            return
        }
        app.select(demoID)
        seedIssue102SkillCommandSkills(app)

        app.aiSettings.agentEnabled = true
        app.aiSettings.agentAutoReview = false
        app.aiProviderOverride = (
            config: ProviderConfig(
                name: "magpie", kind: .openAICompatible,
                baseURL: "http://127.0.0.1:3425/v1",
                chatModel: "auto/deepseek-v4.1-flash", requiresKey: false
            ),
            key: ""
        )

        let draft: String
        switch state {
        case "filtered": draft = "/skill:复盘"
        case "selected", "inserted": draft = "/skill:"
        case "nomatch": draft = "/skill:量子"
        case "send": draft = "/skill:concept-note-summary 把这篇笔记压成三行摘要，保留双链。"
        default: draft = "/"
        }
        app.aiInput = draft
        app.refreshAICommandCandidates(caret: (draft as NSString).length)
        if state == "selected" {
            app.moveAICommandSelection(2)
        }
        if state == "inserted" {
            app.moveAICommandSelection(2)
            _ = app.commitAICommand()
        }
        print("[skills-demo] state=\(state) draft=\(draft) 候选=\(app.aiCommandCandidates.map(\.id)) canSend=\(app.aiCanSend) provider=\(app.aiProvider != nil)")
        fflush(stdout)

        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows.first(where: { $0.contentView != nil })?.makeKeyAndOrderFront(nil)
        // 再晚一拍：窗口刚建出来时激活会被别的 App 抢回去，非 key 窗口里的发送键
        // 会画成灰的（禁用色），截图容易被读成「不能发」。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.first(where: { $0.contentView != nil })?.makeKeyAndOrderFront(nil)
        }
        app.setAIPanel(.ai)

        guard state == "send" else { return }
        let logPath = ProcessInfo.processInfo.environment["SILVICS_SKILL_LOG"]
            ?? "/tmp/reports/issue102-skills/request.log"
        let answer = "已按《概念笔记总结》的三条做法压成三行，双链保留在第三行。"
        let stream = ChatStreamTransport { built in
            writeSkillCommandRequestLog(built.body, question: draft, to: logPath)
            let (chunks, continuation) = AsyncThrowingStream<Data, Error>.makeStream()
            let frame = "data: " + #"{"choices":[{"index":0,"delta":{"content":"\#(answer)"},"finish_reason":null}]}"# + "\n\n"
            continuation.yield(Data(frame.utf8))
            continuation.yield(Data("data: [DONE]\n\n".utf8))
            continuation.finish()
            return (200, chunks)
        }
        app.aiStreamTransport = stream
        app.sendAIQuestion()
    }

    /// issue #102 第 5 条的演示技能。最后一条超长：名字一行放不下，行里截断、悬停看全文。
    /// 停用那条落文件但不进候选（`enabled: false`）。
    @MainActor
    private static func seedIssue102SkillCommandSkills(_ app: AppState) {
        let store = app.agentKnowledgeStore
        let now = AIMessage.now()
        let skills: [(slug: String, name: String, description: String, body: String, enabled: Bool)] = [
            (
                "concept-note-summary", "概念笔记总结",
                "把一篇概念笔记压成三行摘要，保留双链",
                """
                ## 触发条件
                用户问「这篇讲什么」或要求总结概念笔记时用。

                ## 做法
                1. 先读全文，找出主张、证据、边界三块
                2. 一条一行，不超过三行
                3. 原文里的双链原样保留，不改成纯文本
                """,
                true
            ),
            (
                "weekly-review", "每周复盘",
                "把一周日记里的未完成待办整理成下周计划",
                """
                ## 做法
                1. 读最近 7 天日记
                2. 未打勾的待办按段落归类
                3. 输出下周 5 条以内的计划
                """,
                true
            ),
            (
                "spaced-repetition-plan", "间隔复习排期",
                "按回忆难度把下一篇复习排到 1 / 3 / 7 天档位上",
                """
                ## 做法
                1. 先按 1 / 3 / 7 天三档排
                2. 太轻松就跳一档，完全想不起来就退回上一档
                """,
                true
            ),
            (
                "reading-notes-to-concept-cards-with-evidence",
                "把读书笔记压成概念卡片并标出可复用的论证结构",
                "读一篇读书笔记，抽出概念卡片与它们之间的论证关系，标出哪些论证能直接搬到别的主题上",
                """
                ## 做法
                1. 一篇读书笔记只抽 3–5 张卡片
                2. 每张卡片写一句主张与一条证据
                3. 论证结构单独列在最后
                """,
                true
            ),
            (
                "journal-weekly-review-dormant", "每周复盘（旧）",
                "停用的旧版本，不能出现在候选里",
                "这一条只用来确认停用技能不进候选。",
                false
            ),
        ]
        for (index, skill) in skills.enumerated() {
            _ = try? store.upsertSkill(
                slug: skill.slug,
                name: skill.name,
                description: skill.description,
                body: skill.body,
                enabled: skill.enabled,
                reason: "issue #102 第 5 条取证",
                at: now - Int64(index * 1_000)
            )
        }
        app.reloadAgentKnowledge()
    }

    /// `send` 态把真实请求落到日志：只留系统消息与本轮提问，够判「技能全文进去了」。
    private static func writeSkillCommandRequestLog(_ body: Data, question: String, to path: String) {
        var text = "# issue #102 第 5 条 · 实际发出去的请求\n\n"
        text += "本轮提问（用户草稿）：\(question)\n\n"
        if let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
           let messages = json["messages"] as? [[String: Any]] {
            for message in messages {
                let role = message["role"] as? String ?? "?"
                let content = message["content"] as? String ?? ""
                text += "## role=\(role)\n\(content)\n\n"
            }
        } else {
            text += "请求正文不是 JSON（\(body.count) 字节）\n"
        }
        let url = URL(fileURLWithPath: path)
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try? Data(text.utf8).write(to: url)
        print("[skills-demo] 请求已写入 \(path)")
        fflush(stdout)
    }

    /// 仅取证：`SILVICS_SHOW=issue91-demo` 建 issue #91 的演示笔记。
    ///
    /// 配 `SILVICS_CARET=<关键字>` 决定插入点在哪一行；修好之后父项「白天」必须与
    /// 其它列表项同字号，空子行只剩压宽后的 `-`。
    @MainActor
    private static func seedIssue91Demo(_ app: AppState) {
        let title = "空子列表演示"
        if let existing = app.summaries.first(where: { $0.title == title }) {
            app.select(existing.id)
            app.bodyDidChange(issue91EmptyChildBody)
            app.flushPendingSave()
        } else if let note = app.createNote(title: title) {
            app.bodyDidChange(issue91EmptyChildBody)
            app.flushPendingSave()
            app.select(note.id)
        } else {
            print("[Silvics] issue #91 演示笔记没有建出来")
            return
        }

        // `SILVICS_SELECT` 跑得比建笔记早，建完再选一次（同 `seedIssue71Demo`）。
        if let keyword = ProcessInfo.processInfo.environment["SILVICS_SELECT"],
           let match = app.summaries.first(where: { $0.title.contains(keyword) }) {
            app.selectModule(.notes)
            app.applyScope(.note(.all))
            app.select(match.id)
        }
    }

    /// 仅取证：`SILVICS_SHOW=issue71-demo` 建两篇 issue #71 的演示笔记。
    ///
    /// - 「空列表 Tab 演示」：末行是空列表项。按一次 Tab（issue #66 的行级缩进）之后，
    ///   末行成了二级列表项，前一行必须还是普通正文：它下面那行 `- ` 不能再被当成
    ///   Setext 下划线把这一行变成标题。配 `SILVICS_SELFTEST=issue71-tab` 用。
    /// 「行尾空白演示」正文（issue #80）：四行，行尾分别是 1 个空格、2 个空格、3 个空格、1 个全角空格。
    ///
    /// 显式拼换行与空白，不写多行字面量：行尾空白在源码里肉眼看不见，
    /// 也容易被编辑器的「去行尾空白」抹掉，抹掉之后四行就变成一模一样的普通行。
    private static let spaceDemoBody = "一个空格 \n两个空格  \n三个空格   \n全角空格\u{3000}"

    /// `SILVICS_SHOW=space-demo`：建一篇行尾空白演示笔记，配合 `SILVICS_CARET=<关键字>`
    /// 把插入点放进其中一行，截「插入点那一行的行尾标记」。
    @MainActor
    private static func seedSpaceDemo(_ app: AppState) {
        let title = "行尾空白演示"
        if let existing = app.summaries.first(where: { $0.title == title }) {
            app.select(existing.id)
            app.bodyDidChange(spaceDemoBody)
            app.flushPendingSave()
        } else if let note = app.createNote(title: title) {
            app.bodyDidChange(spaceDemoBody)
            app.flushPendingSave()
            app.select(note.id)
        } else {
            print("[Silvics] issue #80 演示笔记没有建出来")
            return
        }

        // 与 `seedIssue71Demo` 同一个原因：`SILVICS_SELECT` 跑得比建笔记早，建完再选一次。
        if let keyword = ProcessInfo.processInfo.environment["SILVICS_SELECT"],
           let match = app.summaries.first(where: { $0.title.contains(keyword) }) {
            app.selectModule(.notes)
            app.applyScope(.note(.all))
            app.select(match.id)
        }
    }

    /// - 「分隔线演示」：渲染色 / 通栏细线 / Setext 下划线的分界，同一篇里一次看完。
    ///
    /// `SILVICS_SELECT` 在 `applyShowFlag` 里跑得比这里早（那时笔记还不存在），
    /// 所以建完照 `seedListsDemo` 的做法再按同一个关键字选一次，截图才能指定截哪篇。
    @MainActor
    private static func seedIssue71Demo(_ app: AppState) {
        let demos: [(title: String, body: String)] = [
            ("空列表 Tab 演示", issue71EmptyListItemBody),
            ("分隔线演示", issue71ThematicBreakBody),
        ]
        var createdCount = 0
        for demo in demos {
            if let existing = app.summaries.first(where: { $0.title == demo.title }) {
                app.select(existing.id)
                app.bodyDidChange(demo.body)
                app.flushPendingSave()
                createdCount += 1
                continue
            }
            guard let note = app.createNote(title: demo.title) else { continue }
            app.bodyDidChange(demo.body)
            app.flushPendingSave()
            app.select(note.id)
            createdCount += 1
        }
        if createdCount == 0 { print("[Silvics] issue #71 演示笔记没有建出来") }

        if let keyword = ProcessInfo.processInfo.environment["SILVICS_SELECT"],
           let match = app.summaries.first(where: { $0.title.contains(keyword) }) {
            app.selectModule(.notes)
            app.applyScope(.note(.all))
            app.select(match.id)
        }
    }

    /// 仅取证：`SILVICS_SHOW=link-demo` 建一篇「⌘K 链接演示」，供 `SILVICS_SELFTEST=link` 用。
    ///
    /// 三行各对应一条分支，每行都留了一个字面标记（间隔 / 括号 / 结尾），
    /// 自检脚本靠它定选区，不靠写死偏移。
    @MainActor
    private static func seedLinkDemo(_ app: AppState) {
        let title = "⌘K 链接演示"
        let body = """
        甲：把「间隔」选中再按 ⌘K，剪贴板里是地址时会包成链接。
        乙：把「括号」选中再按 ⌘K，剪贴板不是地址时留一对空括号，光标停在里面。
        丙：不选中任何东西按 ⌘K，插入空方括号，光标停在方括号里。
        """
        if let existing = app.summaries.first(where: { $0.title == title }) {
            app.select(existing.id)
        } else if let note = app.createNote(title: title) {
            app.select(note.id)
        }
        app.bodyDidChange(body)
        app.flushPendingSave()
    }

    /// 仅取证：`SILVICS_SHOW=issue102-paste-link` 建一篇「粘贴链接演示」（issue #102 第 8 条）。
    ///
    /// 三行各对一个落点：选中文字 / 空插入点 / 围栏代码块。自检按内容找锚点，
    /// 不写死偏移（改一个字不用改脚本）。标题补全由 `runPasteLinkSelfTest` 里换成进程内桩，
    /// 取证进程不发真实网络请求。
    @MainActor
    private static func seedIssue102PasteLinkDemo(_ app: AppState) {
        let title = "粘贴链接演示"
        let body = """
        甲：把「间隔」选中再粘贴地址，选中文字变成链接标题。
        乙：不选中任何东西粘贴地址，先得到一对空方括号，标题随后补。
        丙：围栏代码块里的粘贴原样落进去：
        ```swift
        let url = ""
        ```
        """
        if let existing = app.summaries.first(where: { $0.title == title }) {
            app.select(existing.id)
        } else if let note = app.createNote(title: title) {
            app.select(note.id)
        }
        app.bodyDidChange(body)
        app.flushPendingSave()
        app.selectModule(.notes)
        app.applyScope(.note(.all))
        // `SILVICS_SELECT` 跑得比建笔记早（同 `seedLinkDemo`），建完再选一次。
        if let keyword = ProcessInfo.processInfo.environment["SILVICS_SELECT"],
           let match = app.summaries.first(where: { $0.title.contains(keyword) }) {
            app.select(match.id)
        }
    }

    /// 图片演示正文：远程 URL 与本地路径（C2 落盘后的形态）并排放。
    private static let imageDemoBody = """
    正文首行：下面两行是图片，渲染态都只留说明文字。
    ![远程图片](https://example.com/photo.png)
    ![本地图片](attachments/n-demo/9f8c1a.png)
    光标落在图片那一行时才会露出源码。
    """

    /// 仅取证：`SILVICS_SHOW=image-demo` 建一篇可编辑的「图片渲染演示」笔记。
    ///
    /// 剪藏阅读视图是只读的，`caretParagraph` 恒为 nil（整篇渲染态），露不出源码；
    /// 「光标落在图片行露源码」要在可编辑视图里截，所以另建一篇笔记。
    @MainActor
    private static func seedImageNoteDemo(_ app: AppState) {
        // 标题不能与剪藏演示重名：建笔记会因重名失败，视图就还停在上一次选中的笔记上。
        let title = "图片渲染演示笔记"
        if let existing = app.summaries.first(where: { $0.title == title }) {
            app.select(existing.id)
        } else if let note = app.createNote(title: title) {
            app.select(note.id)
        }
        app.bodyDidChange(imageDemoBody)
        app.flushPendingSave()
        app.selectModule(.notes)
        app.applyScope(.note(.all))
    }

    /// 仅取证：`SILVICS_SHOW=fence-demo` 建一篇「围栏行取证」笔记（S65 / S83）。
    ///
    /// 首段是正文，所以默认插入点不在围栏行上：截「折殁」那张时不用先挪光标。
    /// 围栏行本身不上色、渲染态整行折殁，`SILVICS_SELFTEST=fence-caret` 靠它出两张对照图。
    @MainActor
    private static func seedFenceDemo(_ app: AppState) {
        let title = "围栏行取证"
        if let existing = app.summaries.first(where: { $0.title == title }) {
            app.select(existing.id)
        } else if let note = app.createNote(title: title) {
            app.select(note.id)
        }
        app.bodyDidChange(fenceDemoBody)
        app.flushPendingSave()
        app.selectModule(.notes)
        app.applyScope(.note(.all))
    }

    /// 围栏行演示正文：两块代码，四行围栏。
    /// 围栏行 / 代码块间距演示正文（issue #60 验收用）。
    ///
    /// 每段一个小标题，对应一条验收用例：相邻两块不空行、块夹在段落之间不空行、
    /// 标题紧接代码块、空代码块、引用里的围栏、列表项里的围栏、六块相邻。
    private static let fenceDemoBody = #"""
    围栏行取证：围栏行在渲染态折殁，光标进段才露原文。每小段对应一条间距用例。

    ## 相邻两块（不空行）
    ```swift
    let a = 1
    ```
    ```bash
    echo 乙
    ```

    ## 块与段落（不空行）
    段前文字
    ```swift
    let b = 2
    ```
    段后文字

    ## 标题紧接代码块
    ### 三级标题
    ```js
    const c = 3
    ```

    ## 空代码块
    上段
    ```swift
    ```
    下段

    ## 引用里的围栏
    > ```swift
    > let d = 4
    > ```
    > 引用正文行

    ## 列表项里的围栏
    - ```bash
      echo 戊
      ```

    ## 六块相邻
    ```swift
    let v0 = 0
    ```

    ```swift
    let v1 = 1
    ```

    ```swift
    let v2 = 2
    ```

    ```swift
    let v3 = 3
    ```

    ```swift
    let v4 = 4
    ```

    ```swift
    let v5 = 5
    ```
    """#

    /// 仅取证：`SILVICS_SHOW=clip-images` 建一篇带图片的剪藏（issue #58 R2）。
    ///
    /// 远程 URL 与本地路径（C2 落盘后的形态）并排放，截的是同一条渲染路径。
    /// 首行是正文，所以默认光标（位置 0）不在图片行，图片应是渲染态。
    @MainActor
    private static func seedClipImageDemo(_ app: AppState) {
        let body = imageDemoBody
        let existing = app.clipSummaries.first { $0.title == "图片渲染演示" }
        if existing == nil {
            let draft = ClipDraft(
                url: "https://example.com/clip-image-demo",
                title: "图片渲染演示",
                site: "少数派",
                body: body,
                summary: "图片渲染演示",
                tags: ["截图"],
                status: .read,
                aiState: .done
            )
            _ = try? app.repo.createClip(draft)
        }
        app.refreshClips()
        app.selectModule(.clips)
        app.applyScope(.clip(.all))
        if let match = app.clipSummaries.first(where: { $0.title == "图片渲染演示" }) {
            app.select(match.id)
        }
    }

    /// 仅取证：`SILVICS_SHOW=inline-images` 造一篇带本地图片的内联图片演示剪藏。
    ///
    /// 正文里三张本地图片尺寸不同（宽、方、竖），另有远程与缺失各一张：
    /// 截图要能看出「本地渲染 / 宽高比 / 远程与缺失维持 alt」三件事。
    /// 剪藏阅读是只读的（`caretParagraph` 恒为 nil，整篇渲染态），
    /// 「光标进图片段落露源码」另用 `SILVICS_SHOW=inline-images-note` 的可编辑同文笔记截。
    @MainActor
    private static func seedInlineImagesDemo(_ app: AppState, editable: Bool) {
        writeInlineImageFixtures(app: app)
        let body = inlineImagesDemoBody

        if editable {
            let title = "内联图片演示（可编辑）"
            if let existing = app.summaries.first(where: { $0.title == title }) {
                app.select(existing.id)
            } else if let note = app.createNote(title: title) {
                app.select(note.id)
            }
            app.bodyDidChange(body)
            app.flushPendingSave()
            app.selectModule(.notes)
            app.applyScope(.note(.all))
            return
        }

        let title = "内联图片演示"
        if app.clipSummaries.first(where: { $0.title == title }) == nil {
            let draft = ClipDraft(
                url: "https://example.com/clip-inline-images",
                title: title,
                site: "少数派",
                body: body,
                summary: "内联图片演示",
                tags: ["截图"],
                status: .read,
                aiState: .done
            )
            _ = try? app.repo.createClip(draft)
        }
        app.refreshClips()
        app.selectModule(.clips)
        app.applyScope(.clip(.all))
        if let match = app.clipSummaries.first(where: { $0.title == title }) {
            app.select(match.id)
        }
    }

    /// 内联图片演示的正文：三张本地（宽 / 方 / 竖）+ 远程 + 缺失。
    private static let inlineImagesDemoBody = """
    正文首行：下面三张是本地图片，渲染态按原比例显示，宽度各不相同。

    ![宽图 1600×400](attachments/n-inline-img/wide.png)

    ![方图 300×150](attachments/n-inline-img/square.png)

    ![竖图 200×300](attachments/n-inline-img/tall.png)

    正文末尾：这一行文字的位置与改动前一致。

    ![超高 600×1600](attachments/n-inline-img/very-tall.png)

    ![远程图片](https://example.com/photo.png)

    ![缺失图片](attachments/n-inline-img/missing.png)

    上面两张不是本地文件，应显示 alt 文字，不联网、不报错。
    """

    /// 把三张演示图写进 vault 的附件目录（只写不存在的，重复跑不覆盖）。
    @MainActor
    private static func writeInlineImageFixtures(app: AppState) {
        let dir = ClipAttachments.directory(noteID: "n-inline-img", vaultURL: app.vaultURL)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fixtures: [(name: String, size: NSSize, color: NSColor)] = [
            // 三张挑成一张窗口截图装得下的一列，宽度各不相同：1600 宽那张盖到宽度上限，
            // 另两张按原尺寸（不放大）。`very-tall` 盖到高度上限（1600 高压到 480），
            // 出现在「远程 / 缺失」那张滚动截图里。
            ("wide.png", NSSize(width: 1600, height: 400), .systemBlue),
            ("square.png", NSSize(width: 300, height: 150), .systemGreen),
            ("tall.png", NSSize(width: 200, height: 300), .systemOrange),
            ("very-tall.png", NSSize(width: 600, height: 1600), .systemPurple),
        ]
        for fixture in fixtures {
            let url = dir.appendingPathComponent(fixture.name)
            guard !FileManager.default.fileExists(atPath: url.path) else { continue }
            guard let data = inlineImagePNG(
                size: fixture.size,
                color: fixture.color,
                label: "\(Int(fixture.size.width))×\(Int(fixture.size.height))"
            ) else { continue }
            try? data.write(to: url)
        }
    }

    /// 一张带尺寸标注的纯色 PNG。标注是为了截图里一眼看出哪张图是哪个尺寸。
    private static func inlineImagePNG(size: NSSize, color: NSColor, label: String) -> Data? {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width),
            pixelsHigh: Int(size.height),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        color.setFill()
        NSBezierPath(rect: NSRect(origin: .zero, size: size)).fill()
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 48, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let text = label as NSString
        let textSize = text.size(withAttributes: attributes)
        text.draw(
            at: NSPoint(x: (size.width - textSize.width) / 2, y: (size.height - textSize.height) / 2),
            withAttributes: attributes
        )
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    /// 仅取证：`SILVICS_SHOW=ai-link-demo` 塞一段含 `[[ ]]` 的 AI 会话，供 `SILVICS_SELFTEST=ai-link` 用。
    ///
    /// 只放两条消息：面板窄，消息多了目标是需要滚动的，LazyVStack 可能还不创建它。
    @MainActor
    private static func seedAIWikiLinkDemo(_ app: AppState) {
        // `SILVICS_AI_LINK_TARGET` 换掉引用目标：默认指向演示库里存在的笔记，
        // 给一个不存在的标题就能截到「悬空只提示、不建笔记」。
        let target = ProcessInfo.processInfo.environment["SILVICS_AI_LINK_TARGET"] ?? "稀疏重复优于集中突击"
        let base = AIMessage.now() - 5_000
        // id 带上目标：面板的 `ForEach` 按 id 认视图，同 id 换了正文时只读渲染视图会留着
        // 上一轮的文字（换目标重跑取证就会截到上一次的引用，而不是这一次的目标）。
        let messages: [AIMessage] = [
            AIMessage(id: "wiki-1-\(target)", at: base, role: AIMessage.roleUser, content: "这套间隔怎么排？"),
            AIMessage(
                id: "wiki-2-\(target)", at: base + 1_000, role: AIMessage.roleAssistant,
                content: "按 [[\(target)]] 里的判据排：先用 1 天、3 天、7 天三档，再按回忆难度拉开。",
                model: "deepseek-chat"
            ),
        ]
        _ = try? app.aiStore.save(messages, noteID: app.aiSessionID)
        // 不用 `reloadAIConversation()`：它给发送中的会话让路，取证时该直接以文件为准。
        app.loadAIConversation()
        app.setAIPanel(.ai)
    }

    /// 仅取证：`SILVICS_SHOW=indent` 建一篇「行首缩进」演示笔记（issue #41）。
    ///
    /// 一篇里放齐五类带行首空白的块级标记：无序 / 有序 / 待办 / 引用 / 标题，另加一个 tab 缩进项。
    /// 配合 `SILVICS_CARET=<关键字>` 把光标放进其中一行，截「编辑态是否还留着行首空白」；
    /// 光标放在收尾行就是渲染态对照。
    @MainActor
    private static func seedIndentDemo(_ app: AppState) {
        let title = "缩进行编辑态演示"
        let body = """
        ## 锻炼
        - [x] 跑步：3.2k × 2 + 1.2k + 2k 组休 2min

        ## 日记
        - 开始做自用的常青笔记 Silvics
          - 晚上去内道跑步，最后一组跟了 C 组，2k 跑得累死。
          1. 有序缩进两格
        \t- tab 缩进一项

        ## 待办
        - [ ] 顶层待办
          - [ ] 缩进两格待办

        ## 引用
        > 顶层引用
          > 缩进两格引用

        ## 标题
          ## 缩进两格标题

        ## 收尾
        光标停在这一行，上面都保持渲染态。
        """

        if let existing = app.summaries.first(where: { $0.title == title }) {
            app.select(existing.id)
        } else if let note = app.createNote(title: title) {
            app.select(note.id)
        } else {
            print("[Silvics] 缩进演示笔记没有建出来")
            return
        }
        app.bodyDidChange(body)
        app.flushPendingSave()

        if let keyword = ProcessInfo.processInfo.environment["SILVICS_SELECT"],
           let match = app.summaries.first(where: { $0.title.contains(keyword) }) {
            app.selectModule(.notes)
            app.applyScope(.note(.all))
            app.select(match.id)
        }
    }

    /// 窗口尺寸字符串解析：`900x600` → `NSSize`。纯函数，测试直接传参。
    ///
    /// 只认 `宽x高` 两个正数：大小写与首尾空格都容，单位、多余字符一律返回 nil，不猜。
    static func windowSize(from raw: String?) -> NSSize? {
        guard let raw else { return nil }
        let parts = raw.lowercased().split(separator: "x")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .compactMap { Double($0) }
        guard parts.count == 2, parts[0] > 0, parts[1] > 0 else { return nil }
        return NSSize(width: parts[0], height: parts[1])
    }

    /// 仅取证：`SILVICS_TASK_SCOPE=all|open|inline` 选待办的页签（默认「未完成」），
    /// `SILVICS_TASK_EXPAND=1` 展开默认折叠的完成与已取消两组，用来拍「完成于」列。
    ///
    /// 两个动作都写成「对目标态收敛」而不是直接切换：离屏通道会跑两次（离屏入口一次、
    /// `RootView.onAppear` 一次），切换两次就抵消回默认态了。
    @MainActor
    private static func applyTaskCaptureFlags(_ app: AppState) {
        switch ProcessInfo.processInfo.environment["SILVICS_TASK_SCOPE"] {
        case "all": app.applyScope(.task(.all))
        case "open": app.applyScope(.task(.open))
        case "inline": app.applyScope(.task(.inline))
        default: break
        }
        if ProcessInfo.processInfo.environment["SILVICS_TASK_EXPAND"] == "1" {
            for status in [TaskStatus.done, TaskStatus.cancel] where app.isTaskGroupCollapsed(status) {
                app.toggleTaskGroup(status)
            }
        }
    }

    // MARK: - issue #121 选区批注交互自测

    static let annotationFlowTitle = "选区批注交互自测原文"
    static let annotationFlowOtherTitle = "切换用另一篇笔记"
    static let annotationFlowQuote = "被选中的文字在这里"
    static let annotationFlowOtherQuote = "另一段可高亮的文字"
    static let annotationFlowToken = "集成唯一词121"
    static let annotationFlowClipTitle = "选区批注自测只读剪藏"
    static let annotationFlowClipQuote = "只读剪藏里可拖选的文字"
    static let annotationFlowClipBody = """
    第一段：只读剪藏正文不写回。

    第二段：只读剪藏里可拖选的文字，用来拍选区工具栏。

    第三段：结束。
    """
    static let annotationFlowBody = """
    第一段：这段用来确认浮层不改变阅读位置。

    第二段：被选中的文字在这里，用来走完选区、浮层与保存。

    第三段：另一段可高亮的文字，在里面。

    最后一段。
    """

    /// 仅取证：批注交互自测的干净原文。**不预置任何批注或高亮**，所有记录由自测真实操作产生。
    /// 另备一篇只读剪藏，用来补拍只读区选区工具栏。
    @MainActor
    private static func seedAnnotationFlowDemo(_ app: AppState) {
        if !app.summaries.contains(where: { $0.title == annotationFlowTitle }) {
            var source = Note.draft(title: annotationFlowTitle)
            source.body = annotationFlowBody
            _ = try? app.repo.save(source)
        }
        if !app.summaries.contains(where: { $0.title == annotationFlowOtherTitle }) {
            var other = Note.draft(title: annotationFlowOtherTitle)
            other.body = "切到这篇再切回去，验证重新打开后批注与高亮还在。"
            _ = try? app.repo.save(other)
        }
        if !app.clipSummaries.contains(where: { $0.title.hasPrefix(annotationFlowClipTitle) }) {
            let draft = ClipDraft(
                url: "https://example.com/annotation-flow-readonly-clip",
                title: annotationFlowClipTitle,
                sourceTitle: annotationFlowClipTitle,
                site: "自测",
                body: annotationFlowClipBody,
                summary: "只读剪藏选区工具栏自测。",
                status: .unread,
                aiState: .done
            )
            _ = try? app.repo.createClip(draft)
            app.refreshClips()
        }
        app.loadAll()
    }

    /// 仅取证：`SILVICS_SHOW=annotation-*` 的批注演示数据（issue #120）。
    ///
    /// 一篇原文 + 三条批注（正文带标签、纯高亮、重复段落按上下文定位），
    /// 另备一条待重新定位、一条原文已删除，用来拍范围与状态标记。
    @MainActor
    private static func seedAnnotationDemo(_ app: AppState) {
        let existing = (try? app.repo.annotations().count) ?? 0
        guard existing == 0 else {
            app.loadAll()
            return
        }
        let sourceTitle = "间隔重复与长期记忆"
        let sourceBody = """
        间隔重复的核心，是在快要遗忘的时刻重新回忆。

        主动回忆比重读更有效：合上笔记，先试着自己讲一遍。

        合上笔记，先试着自己讲一遍。

        把难记的内容拆小，再按自己的节奏安排复习。
        """
        var source = Note.draft(title: sourceTitle)
        source.body = sourceBody
        guard let savedSource = try? app.repo.save(source) else { return }

        let seeds: [(quote: String, body: String, backwards: Bool)] = [
            ("主动回忆比重读更有效：合上笔记，先试着自己讲一遍", "主动回忆才是复习的主体；重读只是热身。 #学习方法", false),
            ("把难记的内容拆小，再按自己的节奏安排复习", "", false),
            ("合上笔记，先试着自己讲一遍", "重复段落在原文里出现两次，锚点按上下文落在原来那一处。 #锚点", true),
        ]
        for seed in seeds {
            let ns = savedSource.body as NSString
            let range = ns.range(of: seed.quote, options: seed.backwards ? .backwards : [])
            guard range.location != NSNotFound,
                  let anchor = AnnotationAnchor.capture(
                      in: savedSource.body, range: range,
                      sourceId: savedSource.id, sourceTitle: savedSource.title
                  ) else { continue }
            _ = try? app.repo.createAnnotation(anchor: anchor, body: seed.body)
        }

        // 待重新定位：原文还在，引文被改掉。
        var pivot = Note.draft(title: "会被改写的原文笔记")
        pivot.body = "第一段。\n\n会被改掉的引文。\n\n尾段。"
        if let savedPivot = try? app.repo.save(pivot) {
            let ns = savedPivot.body as NSString
            let range = ns.range(of: "会被改掉的引文")
            if range.location != NSNotFound,
               let anchor = AnnotationAnchor.capture(
                   in: savedPivot.body, range: range,
                   sourceId: savedPivot.id, sourceTitle: savedPivot.title
               ) {
                _ = try? app.repo.createAnnotation(anchor: anchor, body: "原文改掉这句之后应该标成待重新定位。")
            }
            pivot = savedPivot
            pivot.body = "第一段。\n\n这句已经被改写。\n\n尾段。"
            _ = try? app.repo.save(pivot)
        }

        // 原文已删除：批注独立保留，标题用缓存的 sourceTitle。
        var gone = Note.draft(title: "已被删除的原文笔记")
        gone.body = "原文删掉后批注独立保留。"
        if let savedGone = try? app.repo.save(gone) {
            let ns = savedGone.body as NSString
            let range = ns.range(of: "原文删掉后批注独立保留")
            if range.location != NSNotFound,
               let anchor = AnnotationAnchor.capture(
                   in: savedGone.body, range: range,
                   sourceId: savedGone.id, sourceTitle: savedGone.title
               ) {
                _ = try? app.repo.createAnnotation(anchor: anchor, body: "原文已删除，批注还在。 #批注")
            }
            try? app.repo.delete(id: savedGone.id)
        }

        app.loadAll()
    }

    /// 仅取证：`SILVICS_SHOW=other-demo` / `other-untagged` / `other-tag` 的演示数据（issue #116）。
    ///
    /// 三篇带标签的其他条目 + 一篇无标签的，再放一篇普通笔记做对照：
    /// 「笔记」模块只列普通笔记，「其他」只列自己的条目，标签按类型隔离。
    @MainActor
    private static func seedOtherDemo(_ app: AppState) {
        let items: [(title: String, body: String)] = [
            ("灵感：周末去海边看日出", "#灵感 #旅行\n\n周六早点出发，避开人群。带上相机和防风外套。"),
            ("书单：今年想重读的三本", "#书单\n\n《人类简史》《围城》《写作这回事》。"),
            ("食谱：番茄牛腩", "#食谱 #家常\n\n牛腩焯水后与番茄同炖，小火九十分钟。"),
            ("旅行清单：护照与充电器", "还没想好归到哪一类，先放这里。\n\n- 护照\n- 充电器"),
        ]
        for item in items where !app.summaries.contains(where: { $0.title == item.title }) {
            guard var note = try? app.repo.create(title: item.title, type: NoteTypes.otherID) else { continue }
            note.body = item.body
            _ = try? app.repo.save(note)
        }
        if !app.summaries.contains(where: { $0.title == "写作是最有效的思考方式" }) {
            _ = try? app.repo.create(title: "写作是最有效的思考方式")
        }
        app.loadAll()
    }

    /// 仅取证：`SILVICS_SHOW=tasks` 拍待办模块的分组列表（issue #70 §10.2、§10.3）。
    ///
    /// 六个状态各来一条：有到期的两条排在同组前面，完成与已取消各一条用来验「完成于」与
    /// 默认折叠的组标题。另加一条 60 字长标题验两行截断。全部走 `repo.createTask` 真落 `tasks/`。
    @MainActor
    private static func seedTaskBoardDemo(_ app: AppState) {
        let items: [(title: String, status: TaskStatus, due: String?)] = [
            ("确认 PG 版本", .todo, "2026-12-04"),
            (longTaskTitle, .todo, nil),
            ("排查导出超时", .workInProgress, "2026-12-06"),
            ("重跑回归用例", .test, nil),
            ("补一个回滚脚本", .backlog, nil),
            ("核对迁移后的行数与校验和", .done, nil),
            ("旧迁移脚本归档", .cancel, nil),
        ]
        for item in items {
            guard var note = try? app.repo.createTask(title: item.title, status: item.status) else { continue }
            if let due = item.due {
                note.mergeMetaFields([TaskFields.due: due])
                _ = try? app.repo.save(note)
            }
            // `task.done` 只有状态写入链路会写：完成与已取消各走一次真实写入。
            if item.status.isFinished {
                _ = try? app.repo.setTaskStatus(id: note.id, status: item.status)
            }
        }
        app.loadAll()
    }

    /// 超长标题用例的标题：正好 60 个汉字（计划 §10.7「超长标题（60 字）」）。
    /// 列表两行截断带省略号、详情标题不撑破工具栏都拿它量。
    static let longTaskTitle =
        "把迁移计划里的导出字段命名与编码回退策略逐条对齐并补上回滚脚本的验证步骤以及上线前需要反复确认的负责人名单与演练时间安排"

    /// 压力用例的一行：标题、状态、到期日。
    struct TaskStressRow: Equatable {
        var title: String
        var status: TaskStatus
        var due: String?
    }

    /// 压力数据的生成规格（计划 §10.7「500 条任务」）。纯函数，不碰库。
    ///
    /// - 标题：`压力用例 001`…，三位补零按序号可排；`longTitle` 为真时第 1 条换成
    ///   `longTaskTitle`，它是「待整理」组里到期最早的一条，落在列表第一行，截断看得出来。
    /// - 状态：六个轮转，一个不缺，六种图形的对比度都能在同一张图里看到。
    /// - 到期日：按「六条一块」摊，每 36 条里前 6 条带到期日（六种状态各一条），约 1/6；
    ///   日期从 2026-12-01 起每块加一天。若直接按 `index % 6` 判，到期日会全挤在同一个状态上。
    static func taskStressRows(count: Int, longTitle: Bool) -> [TaskStressRow] {
        let statuses = TaskBoard.statusOrder
        return (0..<count).map { index in
            let block = index / statuses.count
            let due: String? = block % statuses.count == 0
                ? String(format: "2026-12-%02d", 1 + block / statuses.count)
                : nil
            return TaskStressRow(
                title: index == 0 && longTitle
                    ? longTaskTitle
                    : String(format: "压力用例 %03d", index + 1),
                status: statuses[index % statuses.count],
                due: due
            )
        }
    }

    /// 仅取证：`SILVICS_TASK_STRESS=<条数>` 造压力数据（配 `SILVICS_SHOW=tasks`）。
    ///
    /// 两条用途：500 条验首屏与滚动（T30 的界面侧）；`SILVICS_TASK_LONG=1` 时第一条是 60 字标题。
    /// 走 `repo.createTask` + `setTaskStatus` 真落 `tasks/`，与手工建待办同一条写入路径。
    /// 返回是否真播了：配了条数就不播基础演示数据，两套一起播会让首屏落到基础演示的组里。
    @MainActor
    private static func seedTaskStressDemo(_ app: AppState) -> Bool {
        guard let raw = ProcessInfo.processInfo.environment["SILVICS_TASK_STRESS"],
              let count = Int(raw), count > 0 else { return false }
        let longTitle = ProcessInfo.processInfo.environment["SILVICS_TASK_LONG"] == "1"
        var created = 0
        for row in taskStressRows(count: count, longTitle: longTitle) {
            guard var note = try? app.repo.createTask(title: row.title, status: row.status) else { continue }
            created += 1
            if let due = row.due {
                note.mergeMetaFields([TaskFields.due: due])
                _ = try? app.repo.save(note)
            }
            // 完成与已取消的 `task.done` 只有状态写入链路写，这里跟着走一遍。
            if row.status.isFinished {
                _ = try? app.repo.setTaskStatus(id: note.id, status: row.status)
            }
        }
        print("[Silvics] 待办压力数据：建出 \(created) 条")
        app.loadAll()
        return true
    }

    /// 仅取证：`SILVICS_SHOW=tasks-inline` 拍「行内待办」范围（计划 §10.2、T19）。
    ///
    /// 两天的日记里写行内待办，其中两条跨两天重复，副信息才能显示出「共 2 天」。
    /// 一条已完成的不进列表（最近一天是 `[x]`），一条任务行作对照：它属于任务列表，不进来。
    @MainActor
    private static func seedInlineTodoDemo(_ app: AppState) {
        let today = JournalDate.today()
        let yesterday = JournalDate.offset(today, by: -1)
        if app.openJournal(on: yesterday) != nil {
            app.bodyDidChange("""
            ## 迁移
            - [ ] 补一个回滚脚本
            - [ ] 核对导出的行数
            - [x] 把迁移计划发给运维
            """)
            app.flushPendingSave()
        }
        if app.openJournal(on: today) != nil {
            app.bodyDidChange("""
            ## 迁移
            - [ ] 补一个回滚脚本
            - [ ] 核对导出的行数
            - [ ] 晚上跑 5k
            - [ ] [[重跑回归用例]]

            ## 生活
            - [ ] 把书架第二层清出来
            """)
            app.flushPendingSave()
        }
        _ = try? app.repo.createTask(title: "重跑回归用例", status: .test)
        app.loadAll()
    }

    /// 仅取证：`SILVICS_SHOW=task-template` 的两张图（issue #70 第 6 步、计划 §9）。
    ///
    /// 写两份模板：一份日记模板（工作，不写 `for`）与一份 `template.for: task` 的周会准备。
    /// 新建待办面板的下拉里只该出现后者；`task-template-result` 用同一份模板建一条待办并选中它，
    /// 正文里能看到 `## 议程` 与 `- [ ]` 行。只在这个场景里播种，不碰正常启动。
    @MainActor
    private static func seedTaskTemplateDemo(_ app: AppState) {
        _ = try? JournalTemplates.create(
            name: "工作",
            order: "1",
            body: "- [ ] 写批次 7 的测试",
            in: app.vaultURL
        )
        _ = try? JournalTemplates.create(
            name: "周会准备",
            order: "2",
            purpose: .task,
            body: """
            ## 议程
            - [ ] 收集上周数据
            - [ ] 列出阻塞项
            """,
            in: app.vaultURL
        )
        app.loadAll()
    }

    /// 仅取证：`SILVICS_SHOW=tasks-detail` / `tasks-detail-done` 的演示数据（计划 §10.4）。
    ///
    /// 一条带到期与正文的未完成待办（正文里有行内待办与双链，能看出与笔记同一个编辑器），
    /// 一条已完成的；另在今天的日记里写一行指向第一条，右栏「被引用」才有内容。
    /// 第一条的状态默认是「待办」，`SILVICS_TASK_STATUS=work_in_progress` 之类可换。
    @MainActor
    private static func seedTaskDetailDemo(_ app: AppState) {
        // 详情顶部状态控件要拍哪个状态由 `SILVICS_TASK_STATUS` 指定（跑默认值 `.todo`）：
        // 「完成于」只在终态出现，其余四个状态要拍它们的图形与菜单时也走这一份夹具。
        let status = ProcessInfo.processInfo.environment["SILVICS_TASK_STATUS"]
            .flatMap(TaskStatus.init(rawValue:)) ?? .todo
        guard var note = try? app.repo.createTask(title: "确认 PG 版本", status: status) else { return }
        note.mergeMetaFields([TaskFields.due: "2026-12-06"])
        note.body = """
        ## 背景
        迁移脚本卡在导出的 JSON 编码上。

        - [ ] 补一个回滚脚本
        - [ ] 核对迁移后的行数
        """
        _ = try? app.repo.save(note)

        if let done = try? app.repo.createTask(
            title: "核对迁移后的行数与校验和",
            body: """
            ## 结论
            行数与校验和对上了，迁移可以收尾。

            - [x] 导出前先备份
            - [x] 核对行数
            """,
            status: .todo
        ) {
            _ = try? app.repo.setTaskStatus(id: done.id, status: .done)
        }

        if app.openJournal(on: JournalDate.today()) != nil {
            app.bodyDidChange("## 迁移\n- [ ] [[确认 PG 版本]]\n- [ ] 补一个回滚脚本\n")
            app.flushPendingSave()
        }
        app.loadAll()
    }

    /// 仅取证：打开待办模块的指定范围，并选中标题匹配的那一条。
    ///
    /// 按标题找，不按行号或组序：演示数据的排序会随到期日与 `updated` 变（同审计里的做法）。
    @MainActor
    private static func selectTask(_ app: AppState, title: String, scope: TaskScope) {
        app.openTaskBoard()
        app.applyScope(.task(scope))
        guard let row = app.taskBoardRows.first(where: { $0.title == title }) else {
            print("[Silvics] 待办详情演示：没找到「\(title)」")
            return
        }
        app.select(row.id)
    }

    /// 仅取证：`SILVICS_SHOW=issue97-demo` 拍「任务引用行的行首图形」与「新建日记带入未完成任务引用」。
    ///
    /// 夹具就是用户报的场景：昨天的日记在 `## 工作` 段里用 `[[` 补全建过待办，正文留下的是裸链接。
    /// 六种状态各一条（待整理 / 待办 / 进行中 / 测试中 / 完成 / 已取消），三种写法都有
    /// （裸链接 / 有项目符号没复选框 / 完整复选框），再加一条行内待办；
    /// 另一段一条普通笔记链接做对照（它不是任务引用行，也不该被带过来）。
    /// 今天的日记走**新建链路**（`openJournal` → `journalNote`），未完成的由「带入」写进来，
    /// `done` / `cancel` 两条不带。末尾再补一条普通笔记链接，证明它没有行首图形。
    @MainActor
    private static func seedIssue97Demo(_ app: AppState) {
        let yesterday = JournalDate.offset(JournalDate.today(), by: -1)
        _ = try? app.repo.createTask(title: "确认导出格式", status: .todo)
        _ = try? app.repo.createTask(title: "排查导出超时", status: .workInProgress)
        _ = try? app.repo.createTask(title: "重跑回归用例", status: .test)
        _ = try? app.repo.createTask(title: "对齐 PG 版本", status: .done)
        _ = try? app.repo.createTask(title: "给迁移写回归用例", status: .todo)
        _ = try? app.repo.createTask(title: "补一版发布说明", status: .todo)
        _ = try? app.repo.createTask(title: "整理遗留问题", status: .backlog)
        _ = try? app.repo.createTask(title: "取消掉的方案", status: .cancel)
        if !app.summaries.contains(where: { $0.title == "迁移笔记" }) {
            _ = app.createNote(title: "迁移笔记")
        }

        // 三种写法各来一遍，`done` 那条只留在昨天做「不带走」的对照：
        // 裸链接（`[[X]]`）、有项目符号没复选框（`- [[X]]`）、完整复选框（`- [ ] [[X]]`）。
        let previousBody = """
        ## 工作
        [[补一版发布说明]]
        [[对齐 PG 版本]]
        - [[确认导出格式]]
        - [[排查导出超时]]
        [[重跑回归用例]]
        - [ ] [[给迁移写回归用例]]
        [[整理遗留问题]]
        [[取消掉的方案]]
        - [ ] 补一个回滚脚本

        ## 其他
        [[迁移笔记]]
        """
        if var previous = try? app.repo.journalNote(on: yesterday, using: []) {
            previous.body = previousBody
            _ = try? app.repo.save(previous)
        }

        guard let today = app.openJournal(on: JournalDate.today()) else {
            print("[Silvics] issue #97 演示：今天的日记没打开")
            return
        }

        // 带入的结果已在今天的正文里；再补一条普通笔记链接做对照，光标停在末尾空行。
        app.bodyDidChange(today.body + "\n[[迁移笔记]]\n\n")
        app.flushPendingSave()

        // 光标停到末尾（只有这一段露源码），再把第一行滚进可见区。截图在 2.2 s 后拍。
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            guard let textView = findEditorTextView() else {
                print("[Silvics] issue #97 演示：找不到编辑器")
                return
            }
            textView.window?.makeFirstResponder(textView)
            textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))
            textView.scrollRangeToVisible(NSRange(location: 0, length: 0))
            print("[Silvics] issue #97 演示：行首图形 \(textView.todoCheckboxCount) 个")
        }
    }

    /// 仅取证：`SILVICS_SHOW=journal-task-row` 拍日记里的任务行与行首状态图形（issue #70 §6.3）。
    ///
    /// 一篇日记里放齐七行：行内待办、已完成任务行（`done`）、进行中（`work_in_progress`）、
    /// 测试中（`test`）、未完成任务行（`todo`，带行内备注）、悬空任务行，
    /// 另一段再加一条行内待办做对照。四条任务行走 `repo.createTask` 真落 `tasks/`，
    /// 悬空那一条故意不建（它行尾挂的是「新建待办」）。
    /// 未完成数 = 2 条行内待办 + 3 条未完成任务行 = 5：`done` 与悬空行不计入（计划 §7）。
    /// 只在这个场景里播种，不碰正常启动。
    @MainActor
    private static func seedJournalTaskRowDemo(_ app: AppState) {
        _ = try? app.repo.createTask(title: "对齐 PG 版本", status: .done)
        _ = try? app.repo.createTask(title: "排查导出超时", status: .workInProgress)
        _ = try? app.repo.createTask(title: "重跑回归用例", status: .test)
        _ = try? app.repo.createTask(title: "确认导出格式", status: .todo)

        guard app.openJournal(on: JournalDate.today()) != nil else {
            print("[Silvics] 日记待办行演示：日记没打开")
            return
        }
        let body = """
        ## 迁移
        - [ ] 补一个回滚脚本
        - [x] [[对齐 PG 版本]]
        - [ ] [[排查导出超时]]
        - [ ] [[重跑回归用例]]
        - [ ] [[确认导出格式]] 等运维确认
        - [ ] [[给迁移写回归用例]]

        ## 生活
        - [ ] 晚上跑 5k
        """
        app.bodyDidChange(body)
        app.flushPendingSave()

        // 光标停在末行（光标段落会露源码，前六行待办才能保持渲染态），
        // 再把第一处任务行滚进可见区。截图在 2.2 s 后拍，这里提前 1.2 s 做完。
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            guard let textView = findEditorTextView() else {
                print("[Silvics] 日记待办行演示：找不到编辑器")
                return
            }
            textView.window?.makeFirstResponder(textView)
            textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))
            let range = (textView.string as NSString).range(of: "[[对齐 PG 版本]]")
            if range.location != NSNotFound { textView.scrollRangeToVisible(range) }
            print("[Silvics] 日记待办行演示：行首图形 \(textView.todoCheckboxCount) 个，"
                + "新建待办 \(textView.newTaskButtonCount) 个")
        }
    }

    /// 仅取证：`SILVICS_SHOW=tables` 建表格演示笔记。
    ///
    /// 第一篇里放两个一模一样的表：上面一块是渲染态，下面一块在围栏代码块里（不识别），
    /// 并排就能看出「渲染」与「原始 pipe」的差别。第二篇是 4 列表格，用来验多列。
    /// 其余几篇是 issue #60 最后一批的边界用例（R4 / R5 / R6 / D08 / D18），
    /// 一篇一个场景：截图时顶部对齐，修改前后能用同一个裁切框。
    @MainActor
    private static func seedTablesDemo(_ app: AppState) {
        let demos: [(title: String, body: String)] = [
            ("表格渲染演示", """
            ## 三列表格

            | 项目 | 状态 | 备注 |
            | --- | :---: | --- |
            | 排版 | 未实现 | 三列 |
            | 对齐 | 待验证 | 等宽 |

            上面这块是渲染态：表头加粗、下面一条淡线、pipe 按显示宽度对齐。
            光标停在下面这些普通段落时，上面四行保持对齐。

            ## 原始 pipe（代码块里不识别）

            ```text
            | 项目 | 状态 | 备注 |
            | --- | --- | --- |
            | 排版 | 未实现 | 三列 |
            | 对齐 | 待验证 | 等宽 |
            ```
            """),
            ("表格四列演示", """
            | 类型 | 数据 | 位置 | 备注 |
            | --- | --- | --- | --- |
            | 笔记 | 纯文本 | vault/notes | 唯一真相 |
            | 索引 | sqlite | 可重建 | 从正文重算 |
            | 引用 | 双链 | 悬空可恢复 | 后建目标能接上 |

            光标停在这一行时，上面五行仍然保持渲染态。
            """),
            // issue #60 最后一批的边界用例：一篇一个场景，截图时顶部对齐、修改前后能同一裁切框。
            ("表格表头空隙演示", """
            带表头的表格

            | 项目 | 状态 | 备注 |
            | --- | :---: | --- |
            | 排版 | 未实现 | 三列 |
            | 对齐 | 待验证 | 等宽 |

            尾注：光标停在这里。
            """),
            ("相邻两表同宽演示", """
            相邻两表（同宽，中间不空行）

            | 甲 | 乙 |
            | --- | --- |
            | 1 | 2 |
            | 丙 | 丁 |
            | --- | --- |
            | 3 | 4 |

            尾注：光标停在这里。
            """),
            ("相邻两表不同宽演示", """
            相邻两表（不同宽，中间不空行）

            | 甲 | 乙 | 丙 |
            | --- | --- | --- |
            | 1 | 2 | 3 |
            | 丁 | 戊 |
            | --- | --- |
            | 4 | 5 |

            尾注：光标停在这里。
            """),
            ("Setext 标题演示", """
            下面这一行是 Setext 标题
            ----

            上面那行 `----` 是 Setext 下划线，渲染态折殁、看不见。

            尾注：光标停在这里。
            """),
            ("四级井号段落演示", """
            #### 四个 # 按段落排

            上面那行是按段落排的：正文字号，`####` 照常可见。

            尾注：光标停在这里。
            """),
            ("列表里的代码块演示", """
            列表项里的代码块

            - 列表项正文
              ```swift
              let a = 1
              ```

            尾注：光标停在这里。
            """),
            ("行内代码软换行演示", """
            行内代码软换行：前文 `软换行软换行软换行软换行软换行软换行软换行软换行软换行软换行软换行` 后文。

            尾注：光标停在这里。
            """),
        ]

        for demo in demos {
            if let existing = app.summaries.first(where: { $0.title == demo.title }) {
                app.select(existing.id)
                app.bodyDidChange(demo.body)
                app.flushPendingSave()
                continue
            }
            guard let note = app.createNote(title: demo.title) else { continue }
            app.bodyDidChange(demo.body)
            app.flushPendingSave()
            app.select(note.id)
        }

        if let keyword = ProcessInfo.processInfo.environment["SILVICS_SELECT"],
           let match = app.summaries.first(where: { $0.title.contains(keyword) }) {
            app.selectModule(.notes)
            app.applyScope(.note(.all))
            app.select(match.id)
        }
    }

    /// issue #79 P2a / P3 的换行表演示正文：4 列 CJK/英文混排 + 6 列 + 超长单元格 + 8 列 + 12 列，上下各有普通正文。
    ///
    /// 几张表的形状各不相同，一次截全几种情形：
    /// - 4 列表（issue #78 那张）：每格折成两三行，验列宽按自然宽分配；
    /// - 6 列表：`6 × 最小列宽` 仍装得进 34 em，验列数不撑开正文列；
    /// - 超长单元格：一格折成很多行，块高跟着长（旧实现会把整篇正文撑开）；
    /// - 8 列表：`8 × 48.2 = 386 pt`，换行仍塞得进 34 em（561 pt），**不做兜底**；
    /// - 12 列表：`12 × 48.2 = 579 pt > 561 pt`，最小列宽也压不下去，走 P3 兜底 ——
    ///   正文列撑到 579 pt；窗口再窄就开横向滚动（1440 宽时不需要滚）。
    static let wrappedTableDemoBody = """
    换行表格演示：表格按正文列宽折行，不再露源码。

    | 任务 | 典型问题 | 最佳工具 | 原因 |
    | --- | --- | --- | --- |
    | 单位换算 | 物理量可换算但缩写不唯一 | pint | 物理量可换算，但单位缩写没有唯一写法，混用会算出另一种量纲，必须人工确认口径 |
    | 日期解析 | 时区与夏令时让结果差一天 | dateutil | 无唯一标准答案，时区、夏令时与解析器默认值三处都能改结果，需要业务口径拍一个 |
    | 金额计算 | 浮点累加在小数第三位就偏 | Decimal | 依赖业务规则，会计口径要求四舍五入到分，浮点累加在小数第三位就出现偏差 |
    | 文本归类 | 关键词召回高但准确率低 | 嵌入向量 | 需要自然语言理解，模板与正则都拼不出来，只能靠语义近邻兜底再人工校 |

    上面那张 4 列表里每一格都折成了多行，网格线跟着折行后的行高走。

    | 日期 | 项目 | 状态 | 负责人 | 风险 | 备注 |
    | --- | --- | --- | --- | --- | --- |
    | 12-01 | 表格折行 | 进行中 | 甲 | 低 | wrapped table 已接入 |
    | 12-02 | 自绘插入点 | 待开始 | 乙 | 中 | P2b 处理 |
    | 12-03 | 宽表兜底 | 待开始 | 丙 | 中 | P3 重新引入 |

    6 列表也一样：每列至少 6 个 ASCII 宽，整表仍装得进 34 em 的正文列。

    | 场景 | 内容 |
    | --- | --- |
    | 超长单元格 | 这一段是同一个单元格，故意写得很长，让它在列宽里折成好几行：换行表必须按可用宽度重排，而不是像旧实现那样把整篇正文撑开；撑开之后正文行会变得很长，读者得横向滚动才能读完一句话，这在长文档里非常难受。 |
    | 短 | 一行 |

    | a1 | a2 | a3 | a4 | a5 | a6 | a7 | a8 |
    | --- | --- | --- | --- | --- | --- | --- | --- |
    | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 |
    | 甲 | 乙 | 丙 | 丁 | 戊 | 己 | 庚 | 辛 |

    上面这张 8 列表：8 × 最小列宽 = 386 pt，换行仍塞得进 34 em，正文列不撑开。

    | b1 | b2 | b3 | b4 | b5 | b6 | b7 | b8 | b9 | b10 | b11 | b12 |
    | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
    | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | 10 | 11 | 12 |
    | 甲 | 乙 | 丙 | 丁 | 戊 | 己 | 庚 | 辛 | 壬 | 癸 | 子 | 丑 |

    这张 12 列表 12 × 48.2 = 579 pt > 561 pt：最小列宽也压不下去，正文列撑到 579 pt；
    窗口再窄一点就来横向滚动。

    最后一段普通正文，用来对照表格与正文之间的间距。
    """

    /// 仅取证：`SILVICS_SHOW=wrapped-table-demo` 建一篇「换行表格演示」（issue #79 P2a）。
    ///
    /// 配 `SILVICS_SELFTEST=wrapped-table` 用：打印每张表的列数 / 源段落数 / 块高 / 自绘表高 /
    /// 正文列宽 / 横滚，并拍一张图。窗口尺寸走 `SILVICS_WINDOW_SIZE=947x760|1440x760`。
    @MainActor
    private static func seedWrappedTableDemo(_ app: AppState) {
        let title = "换行表格演示"
        if let existing = app.summaries.first(where: { $0.title == title }) {
            app.select(existing.id)
            app.bodyDidChange(wrappedTableDemoBody)
            app.flushPendingSave()
            return
        }
        guard let note = app.createNote(title: title) else { return }
        app.bodyDidChange(wrappedTableDemoBody)
        app.flushPendingSave()
        app.select(note.id)
    }

    /// 仅取证：`SILVICS_SHOW=wide-table-demo` 建一篇「宽表格演示」（issue #78）。
    ///
    /// 正文就是 `wideTableDemoBody`（与 `Issue78WideTableTests` 共用同一份）：
    /// 普通段 + issue 里那张 4 列表 + 普通段 + 2 列窄表。
    /// 配 `SILVICS_SELFTEST=wide-table` 用：打印列宽 / 横滚 / 末 pipe 的 x，并拍两张图。
    @MainActor
    private static func seedWideTableDemo(_ app: AppState) {
        let title = "宽表格演示"
        if let existing = app.summaries.first(where: { $0.title == title }) {
            app.select(existing.id)
            app.bodyDidChange(wideTableDemoBody)
            app.flushPendingSave()
            return
        }
        guard let note = app.createNote(title: title) else { return }
        app.bodyDidChange(wideTableDemoBody)
        app.flushPendingSave()
        app.select(note.id)
    }

    /// 仅取证：`SILVICS_TEMPLATES=1` 往 vault 的 `templates/` 写三份演示模板（order 1/2/3）。
    /// `SILVICS_TEMPLATE_MEMORY=工作,复盘` 再预置记忆，便于截到「部分勾选」的状态。
    ///
    /// 走的是面板保存时的同一个 `JournalTemplates.create`，所以截出来的文件格式就是 App 写出来的格式。
    @MainActor
    private static func seedDemoTemplates(_ app: AppState) {
        let env = ProcessInfo.processInfo.environment
        if env["SILVICS_TEMPLATES"] == "1" {
            let demo: [(name: String, order: String, body: String)] = [
                ("工作", "1", "- [ ] 写批次 7 的模板测试\n- [ ] 更新 docs/笔记类型与元数据.md"),
                ("生活", "2", "- [ ] 跑步 20 分钟\n- [ ] 买咖啡豆"),
                ("复盘", "3", "今天做完的三件事；明天只留一件。"),
            ]
            for item in demo {
                do {
                    try JournalTemplates.create(
                        name: item.name,
                        order: item.order,
                        body: item.body,
                        in: app.vaultURL
                    )
                } catch {
                    // 重跑取证时文件已存在：留着已有的那份，不用报错。
                    print("[Silvics] seed template \(item.name) skipped: \(error.localizedDescription)")
                }
            }
        }
        if let raw = env["SILVICS_TEMPLATE_MEMORY"] {
            let names = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            if !names.isEmpty { app.setJournalTemplateNames(names) }
        }
    }

    /// `SILVICS_VAULT` / `SILVICS_REMOTE` 预置同步配置，`SILVICS_SYNC=1` 启动即同步一次。
    /// 只用于取证：不预置的话，面板里的路径和远端要人手动填。
    /// `SILVICS_NO_SYNC=1` 时只落配置，不同步。
    @MainActor
    private static func applySyncFlags(_ app: AppState) {
        applyVaultOverride(app)
        let env = ProcessInfo.processInfo.environment

        guard env["SILVICS_SYNC"] == "1" else { return }
        // 演示模式（`SILVICS_NO_SYNC=1`）下这一次性同步也不跑，否则演示数据会被推到真实远端。
        if SyncScheduler.isSuppressed {
            print("[Silvics] SILVICS_NO_SYNC=1：跳过 SILVICS_SYNC 的一次性同步")
            return
        }
        app.performSyncWork({ sync in
            let report = try sync.sync()
            DebugLog.write(
                "sync: imported=\(report.importedNotes) removed=\(report.removedNotes) "
                + "exported=\(report.exportedFiles) pushed=\(report.pushed) "
                + "conflicts=\(report.conflicts.count)"
            )
            return [report.summary] + report.conflicts
        }, done: { lines in
            DebugLog.write("sync-done: " + lines.joined(separator: " | "))
        })
    }

    /// 仅 DEBUG：`SILVICS_VAULT` / `SILVICS_REMOTE` 的启动期覆盖。改传入的设置，返回是否动过。
    ///
    /// 纯参数进、参数出，单测能直接判；真正落盘与改 `repo.vaultURL` 在 `AppState.init` 里做。
    /// **时机是重点**：它要比「库空就从 vault 重建」早一步，否则重建读的是设置里上一次
    /// 留下的目录，沙箱启动会把生产 vault 的笔记导进沙箱库。
    static func applyLaunchVaultOverride(
        _ settings: inout SyncSettings,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        var touched = false
        if let vault = environment["SILVICS_VAULT"], !vault.isEmpty {
            settings.vaultPath = vault
            touched = true
        }
        if let remote = environment["SILVICS_REMOTE"], !remote.isEmpty {
            settings.remoteURL = remote
            touched = true
        }
        return touched
    }

    /// 启动期最终要用的同步设置：环境变量覆盖 + 测试进程的临时 vault。
    ///
    /// `AppState.init` 在 `healFromVault` 之前调一次。纯参数进、参数出，单测能直接判；
    /// 改 `repo.vaultURL` 与落盘由 `AppState.init` 按 `persist` 做。
    ///
    /// 测试进程里 `persist` 为 false：`UserDefaults` 里的设置读出来什么样就保持什么样，
    /// 临时 vault 只在本进程内存里生效（issue #70）。
    struct LaunchSync: Equatable {
        var settings: SyncSettings
        /// 动过设置。没动就什么都不用做。
        var touched: Bool
        /// 要不要写进 UserDefaults。
        var persist: Bool
    }

    static func launchSyncSettings(
        _ current: SyncSettings,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        testRoot: URL = TestEnvironment.defaultRoot
    ) -> LaunchSync {
        var settings = current
        var touched = applyLaunchVaultOverride(&settings, environment: environment)
        // 测试进程的临时 vault 只在内存里生效；取证启动（不是测试进程）的覆盖照旧落盘。
        let isRunningTests = TestEnvironment.isRunningTests(environment: environment)
        if isRunningTests,
           let testVault = TestEnvironment.vaultURL(environment: environment, root: testRoot) {
            settings.vaultPath = testVault.path
            touched = true
        }
        return LaunchSync(settings: settings, touched: touched, persist: touched && !isRunningTests)
    }

    /// `SILVICS_VAULT` / `SILVICS_REMOTE` 写进同步设置。
    ///
    /// `SILVICS_VAULT` 正常已经在 `AppState.init` 里生效（见 `applyLaunchVaultOverride`），
    /// 这里兼管视图建好之后再改设置的场景，并保证播种前目录已经对（笔记一保存就写
    /// `repo.vaultURL`，晚一步演示笔记就落进真实 vault，issue #70 事故）。
    /// `RootView` 在建演示数据前先调一次，`applySyncFlags` 里再调一次（幂等）。
    @MainActor
    static func applyVaultOverride(_ app: AppState) {
        let env = ProcessInfo.processInfo.environment
        var settings = app.syncSettings
        var touched = false
        if let vault = env["SILVICS_VAULT"], !vault.isEmpty {
            settings.vaultPath = vault
            touched = true
        }
        if let remote = env["SILVICS_REMOTE"], !remote.isEmpty {
            settings.remoteURL = remote
            touched = true
        }
        if touched { app.saveSyncSettings(settings) }
    }

    /// 把 `NSVisualEffectView` 临时改成不透明背景色。
    ///
    /// 选中行的材质由 WindowServer 合成，离屏栅格化会画成黑块。
    /// 捕获前改成普通材质，事后原样恢复。
    @MainActor
    static func neutraliseEffectViews(in root: NSView) -> [NSVisualEffectView: (NSVisualEffectView.Material, NSVisualEffectView.BlendingMode, NSVisualEffectView.State)] {
        var saved: [NSVisualEffectView: (NSVisualEffectView.Material, NSVisualEffectView.BlendingMode, NSVisualEffectView.State)] = [:]
        func walk(_ view: NSView) {
            if let effect = view as? NSVisualEffectView {
                saved[effect] = (effect.material, effect.blendingMode, effect.state)
                effect.blendingMode = .withinWindow
                effect.material = .contentBackground
                effect.state = .inactive
            }
            for sub in view.subviews { walk(sub) }
        }
        walk(root)
        return saved
    }

    @MainActor
    static func restore(_ saved: [NSVisualEffectView: (NSVisualEffectView.Material, NSVisualEffectView.BlendingMode, NSVisualEffectView.State)]) {
        for (view, state) in saved {
            view.material = state.0
            view.blendingMode = state.1
            view.state = state.2
        }
    }

    /// 优先走 PDF 再栅格化。
    ///
    /// `cacheDisplay` 在侧栏的 `NSVisualEffectView`（选中行的材质）上会画成黑块，
    /// PDF 路径把材质当透明处理，观感与真机一致。
    private static func pngData(of view: NSView, bounds: NSRect) -> Data? {
        if ProcessInfo.processInfo.environment["SILVICS_CAPTURE_RASTER"] != "1" {
            let pdf = view.dataWithPDF(inside: bounds)
            if let rep = NSBitmapImageRep(data: pdf),
               let data = rep.representation(using: .png, properties: [:]) {
                return data
            }
        }
        guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
        view.cacheDisplay(in: bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }

    /// `SILVICS_SELFTEST=convert|tables`：走真实链路跑一次自检。
    ///
    /// - `convert`：把光标放进第一条提及，合成一次 `⌘⇧K`。
    /// - `tables`：量出每个表格每行 pipe 的 x，打印列偏差（验收需要具体数字）。
    @MainActor
    static func runSelfTest(_ app: AppState) {
        let raw = ProcessInfo.processInfo.environment["SILVICS_SELFTEST"] ?? ""
        guard !raw.isEmpty else { return }
        // 只在真的跑自检时打印：测试宿主也会走 onAppear，否则每个测试日志里都多一行噪声。
        print("[Silvics] selftest=\(raw) seed=\(DemoSeeder.isRequested) window=\(NSApp.windows.count)")
        // 自检都会改正文（键入、转换、改名），沙箱判定不放行时不跑。
        guard demoWritesAllowed(app) else { return }
        switch raw {
        case "convert": runConvertSelfTest(app)
        case "wiki-create": runWikiCreateSelfTest(app)
        case "tables": runTableSelfTest()
        case "wide-table": runWideTableSelfTest()
        case "wrapped-table": runWrappedTableSelfTest()
        case "wrapped-table-caret": runWrappedTableCaretSelfTest()
        case "wrapped-table-edge": runWrappedTableEdgeSelfTest()
        case "link-jump": runLinkJumpSelfTest(app)
        case "cursor-unfocused": runUnfocusedCursorSelfTest(app)
        case "ime": runIMESelfTest(app)
        case "ime-render": runIMERenderSelfTest(app)
        case "watch": startIMEWatch(app)
        case "undo": runUndoSelfTest(app)
        case "undo-same": runUndoSameNoteSelfTest(app)
        case "undo-switch": runUndoSwitchSelfTest(app)
        case "clip-switch": runClipSwitchProbe(app)
        case "clip-edit": runClipBodyEditSelfTest(app)
        case "issue115-images-backfill": runClipImageBackfillSelfTest(app)
        case "enter-continue": runEnterContinueProbe(app)
        case "undo-rename": runUndoRenameSelfTest(app)
        case "undo-spaced": runUndoSpacedSelfTest(app)
        case "link": runLinkInsertSelfTest(app)
        case "quote": runSelectionQuoteSelfTest(app)
        case "quote-deselect": runQuoteDeselectSelfTest(app)
        case "ai-link": runAIConversationLinkSelfTest(app)
        case "image-source": runImageSourceSelfTest(app)
        case "prefix-edit": runPrefixEditSelfTest(app)
        case "keys", "indent": runKeySelfTest(app)
        case "lv5": runLevelFiveTabSelfTest(app)
        case "fence-caret": runFenceCaretSelfTest(app)
        case "nav-toggle": runNavToggleSelfTest(app)
        case "refined": runRefinedWindowSelfTest(app)
        case "refined-on": runRefinedToggleSelfTest(app)
        case "refined-panel": runRefinedPanelSelfTest(app)
        case "annotation": runAnnotationFlowSelfTest(app)
        case "issue71-tab": runIssue71TabSelfTest(app)
        case "issue71-history": runIssue71HistorySelfTest(app)
        case "issue91": runIssue91SelfTest(app)
        case "issue102": runIssue102SelfTest(app)
        case "issue102-paste-link": runPasteLinkSelfTest(app)
        case "space-delete": runSpaceDeleteSelfTest(app)
        case "issue97-ime": runIssue97IMESelfTest(app)
        case "other-menu": runOtherMenuProbe(app)
        default: return
        }
    }

    /// `SILVICS_SELFTEST=other-menu`：把主菜单里含「移到其他」/「移到笔记」的那一级弹出来（issue #116）。
    ///
    /// 应用自己画的截图拍不到 NSMenu：这条只负责把真实菜单摆出来并打印日志，
    /// 外部用 `screencapture` 抓「菜单可见」。菜单开着会阻塞主线程，截完直接结束进程。
    @MainActor
    private static func runOtherMenuProbe(_ app: AppState, after delay: TimeInterval = 2.0) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            // 启动可能还原了上一次停的页面：先把当前模块的范围与选中落定，
            // 否则「当前笔记」是上一轮的，菜单里显示哪一项跟着漂。
            switch app.nav.active {
            case .notes:
                app.applyScope(.note(.all))
                app.restoreSelectionForActiveModule()
            case .other:
                app.applyScope(.other(.all))
                app.restoreSelectionForActiveModule()
            case .annotation:
                app.applyScope(.annotation(.all))
                app.restoreSelectionForActiveModule()
            default:
                break
            }
            let intended = app.currentMoveTitle
            print("[other-menu] current=\(app.current?.type ?? "nil") intended=\(intended)")
            NSApp.activate(ignoringOtherApps: true)
            guard let mainMenu = NSApp.mainMenu else {
                print("[other-menu] 没有主菜单")
                fflush(stdout)
                return
            }
            for item in mainMenu.items {
                guard let submenu = item.submenu else { continue }
                let titles = submenu.items.filter { !$0.isSeparatorItem }.map(\.title)
                guard titles.contains(intended) else { continue }
                if let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }) {
                    print("[other-menu] window=\(window.frame)")
                }
                print("[other-menu] 菜单「\(item.title)」含「\(intended)」：\(titles)")
                fflush(stdout)
                let screen = NSScreen.main?.frame ?? .zero
                submenu.popUp(positioning: nil, at: NSPoint(x: 160, y: screen.height - 120), in: nil)
                return
            }
            print("[other-menu] 找不到「\(intended)」")
            fflush(stdout)
        }
    }

    /// `SILVICS_SELFTEST=nav-toggle`：查「侧边栏被系统藏起来之后，点应用按钮还能不能叫回来」（issue #71）。
    ///
    /// 配 `SILVICS_NAV_HIDDEN=1` 启动，初始态就是整栏不可见。打印一次两套开关的值，
    /// 点一次应用按钮，等 0.5 s 再打印一次，并存一张图。
    /// 判据：`column` 从 false 变 true，`collapsed` 在宽窗里保持原值、窄窗里变 true。
    @MainActor
    private static func runNavToggleSelfTest(_ app: AppState, after delay: TimeInterval = 2.5) {
        @MainActor func log(_ label: String) {
            // 走 stdout 不走 `DebugLog`：那个文件多份临时 App 共用，日志会与别人的 run 交错。
            print("[nav-toggle] \(label) column=\(app.isNavColumnVisible) collapsed=\(app.isNavCollapsed) narrow=\(app.isNarrowWindow)")
            fflush(stdout)
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            DispatchQueue.main.async {
                log("点击前")
                app.toggleNavPane()
                log("点击后-立即")
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
            DispatchQueue.main.async {
                log("点击后-0.5s")
                capture("nav-toggle")
            }
            // 再等一拍：分栏出现有动画，0.5 s 那张可能还在过渡，补一张落定后的对照图。
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            DispatchQueue.main.async {
                log("点击后-2s")
                capture("nav-toggle-settled")
            }
        }
    }

    /// `SILVICS_SELFTEST=refined-panel`：右栏三页签的实测日志（issue #100）。
    ///
    /// 与 `SILVICS_REFINED_PANEL` / `SILVICS_REFINED_OUTLINE_JUMP` 配合：页签与跳转关键字由那两个
    /// 开关摆好（跳转走页签自己的 `onJump` 闭包，与点击同一条路），这里只负责「等落定后读真值、
    /// 按 Esc、再读一次」。判据：
    /// - 大纲跳转后插入点落在标题区间起点、第一响应者是正文（`movesCaret` 的落点）。
    /// - 窄窗浮层按 Esc 后浮层窗口消失，第一响应者回到正文（收起浮层不丢键盘）。
    @MainActor
    private static func runRefinedPanelSelfTest(_ app: AppState, after delay: TimeInterval = 4.2) {
        @MainActor func log(_ line: String) {
            print("[refined-panel] \(line)")
            fflush(stdout)
        }
        @MainActor func mainWindow() -> NSWindow? {
            NSApp.windows.first { $0.isVisible && $0.contentView != nil && $0.level == .normal }
        }
        @MainActor func editor() -> EditorTextView? {
            mainWindow().flatMap { $0.contentView.flatMap { findEditorTextView(in: $0) } }
        }
        /// 浮层是 `NSPopover` 自己的窗口（`_NSPopoverWindow`），与主窗口同为 level 0。
        @MainActor func popoverWindows() -> [NSWindow] {
            NSApp.windows.filter { $0.isVisible && $0.className.contains("Popover") }
        }
        @MainActor func firstResponderName() -> String {
            guard let responder = mainWindow()?.firstResponder else { return "nil" }
            if responder is EditorTextView { return "EditorTextView" }
            return String(describing: type(of: responder))
        }

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            let body = app.current?.body ?? ""
            let headings = EditorStylePlan.plan(for: body).spans.outline
            guard let editor = editor(), let window = mainWindow() else {
                log("找不到正文")
                return
            }
            log("页签=\(app.aiPanel.rawValue) 窄窗=\(app.isNarrowWindow ? 1 : 0)"
                + " 连接=反向\(app.backlinks.count)/提及\(app.mentions.count)"
                + "/出链\(app.outgoing.count)/悬空\(app.danglingTargets.count)"
                + " 浮层窗口=\(popoverWindows().count)"
                + " 第一响应者=\(firstResponderName())")
            log("大纲=\(headings.map { "\($0.title)@\($0.range.location)" })")
            log("窗口=\(NSApp.windows.filter(\.isVisible).map { "\($0.className)/level\($0.level.rawValue)" })")

            // issue #108：切右栏页签不能重建正文。`makeCount` 是 `makeNSView` 的计数，
            // 编辑器地址要跨页签保持不变（宽窗固定栏与窄窗浮层都是同一份面板）。
            let madeBefore = NoteEditorView.makeCount
            let addressBefore = "\(Unmanaged.passUnretained(editor).toOpaque())"
            app.setAIPanel(.outline)
            try? await Task.sleep(nanoseconds: 500_000_000)
            app.setAIPanel(.details)
            try? await Task.sleep(nanoseconds: 500_000_000)
            let madeAfter = NoteEditorView.makeCount
            let addressAfter = mainWindow()
                .flatMap { $0.contentView.flatMap { findEditorTextView(in: $0) } }
                .map { "\(Unmanaged.passUnretained($0).toOpaque())" } ?? "nil"
            log("页签往返 新建编辑器=\(madeAfter - madeBefore) 编辑器不变=\(addressAfter == addressBefore ? "是" : "否")")

            if let keyword = RefinedUI.outlineJumpKeyword,
               let heading = headings.first(where: { $0.title.contains(keyword) }) {
                let caret = editor.selectedRange().location
                let ok = caret == heading.range.location && firstResponderName() == "EditorTextView"
                log("大纲跳转 目标=\(heading.title)@\(heading.range.location) 插入点=\(caret)"
                    + " 第一响应者=\(firstResponderName()) 判定=\(ok ? "通过" : "不通过")")
                capture("outline-jump-after")
            }

            let popovers = popoverWindows()
            if !popovers.isEmpty {
                log("浮层类名=\(popovers.map(\.className))")
                // Esc 送给浮层自己：`NSPopover` 的窗口在响应链上处理 `cancelOperation:`。
                let target = popovers[0]
                target.makeKey()
                if let event = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: target.windowNumber, context: nil,
                    characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                    isARepeat: false, keyCode: 53
                ) {
                    target.sendEvent(event)
                }
                try? await Task.sleep(nanoseconds: 900_000_000)
                let left = popoverWindows().count
                let addressAfterEsc = mainWindow()
                    .flatMap { $0.contentView.flatMap { findEditorTextView(in: $0) } }
                    .map { "\(Unmanaged.passUnretained($0).toOpaque())" } ?? "nil"
                log("按 Esc 后 浮层窗口=\(left) 第一响应者=\(firstResponderName())"
                    + " 编辑器不变=\(addressAfterEsc == addressBefore ? "是" : "否")"
                    + " 判定=\(left == 0 ? "通过" : "不通过")")
                capture("escape-after")
            } else {
                log("宽窗无浮层：Esc 不适用")
                capture("panel-state")
            }
        }
    }

    /// `SILVICS_SELFTEST=refined-on`：只跑一次菜单项「试用新版笔记界面」，供外部真截屏。
    ///
    /// 与 `refined` 分开是因为那个序列会把状态变来变去；截图要的是一张静态的「菜单打开之后」。
    @MainActor
    private static func runRefinedToggleSelfTest(_ app: AppState, after delay: TimeInterval = 2.8) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            let done = performRefinedMenuToggle()
            let enabled = RefinedNoteWindowSettings.isEnabled
            print("[refined] 菜单项\(done ? "已点" : "没找到") 开关=\(enabled ? 1 : 0) 窄窗=\(app.isNarrowWindow ? 1 : 0)")
            fflush(stdout)
        }
    }

    /// 跑菜单里某一项的 action。快捷键、菜单与 `@AppStorage` 是同一条链。
    @MainActor
    private static func performMenuItem(_ title: String) -> Bool {
        guard let menu = NSApp.mainMenu,
              let item = findMenuItem(menu, title: title),
              let action = item.action
        else { return false }
        return NSApp.sendAction(action, to: item.target, from: item)
    }

    /// 跑一次「试用新版笔记界面」。与快捷键打到的是同一个 action。
    @MainActor
    private static func performRefinedMenuToggle() -> Bool {
        performMenuItem("试用新版笔记界面")
    }

    /// `SILVICS_SELFTEST=refined`：新版笔记界面（issue #100）的开关与交互取证。
    ///
    /// 全程走真实链路：菜单项「试用新版笔记界面」→ `@AppStorage` → `RootView` 换根视图；
    /// 窗口 resize 跨窄窗门槛（1000 pt）；`⌘⌥A` 走菜单项 action（与快捷键同一个目标）。
    /// 每步打印一行状态并存一张图（`<SILVICS_CAPTURE 前缀>-<名字>.png`）。
    ///
    /// 判据：
    /// - 菜单把开关切到另一条路由（新版 ↔ 旧版），窗口跟着换；
    /// - 同一条路由内改窗口宽度不让编辑器重建（换路由本身会换实例，按路由内前后比）；
    /// - `⌘⌥A` 之后 `referencePanelRequests` +1；
    /// - 每一步正文标题与字数不变（换根视图不丢草稿）。
    @MainActor
    private static func runRefinedWindowSelfTest(_ app: AppState, after delay: TimeInterval = 2.8) {
        @MainActor func log(_ label: String) {
            // 走 stdout：DebugLog 是共用文件，多份临时 App 的日志会交错。
            let editor = NSApp.windows.first { $0.isVisible && $0.contentView != nil }
                .flatMap { $0.contentView.flatMap { findEditorTextView(in: $0) } }
            let address = editor.map { "\(Unmanaged.passUnretained($0).toOpaque())" } ?? "nil"
            let enabled = RefinedNoteWindowSettings.isEnabled
            print("[refined] \(label) 开关=\(enabled ? 1 : 0) 窄窗=\(app.isNarrowWindow ? 1 : 0)"
                  + " 列表=\(app.isListPaneVisible ? 1 : 0) 请求=\(app.referencePanelRequests)"
                  + " 页签=\(app.aiPanel.rawValue) 编辑器=\(address)"
                  + " 标题=\(app.current?.title ?? "nil") 字数=\(app.current?.body.count ?? -1)")
            fflush(stdout)
        }

        @MainActor func resize(_ width: CGFloat, _ height: CGFloat) {
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }) else { return }
            window.setContentSize(NSSize(width: width, height: height))
        }

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))

            // 一、默认路由：新装/没关过是新版，显式关过的是旧版。
            log("初始")
            capture("01-default")

            // 二、走真实菜单项切到另一条路由：换根视图。
            log("点菜单\(performRefinedMenuToggle() ? "成功" : "失败")")
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            log("打开后")
            capture("02-toggled")

            // 三、窄窗：同一编辑器实例，侧栏收起。
            resize(900, 560)
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            log("窄窗")
            capture("03-narrow")

            // 四、`⌘⌥A`（菜单项「向 AI 提问」）：右栏收着也要叫出来。
            log("点「向 AI 提问」\(performMenuItem("向 AI 提问") ? "成功" : "失败")")
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            log("⌘⌥A 后")
            capture("04-narrow-ai")

            // 五、引用入口的效果：浮层已开，页签切回「详情」。
            app.setAIPanel(.details)
            try? await Task.sleep(nanoseconds: 700_000_000)
            log("切到详情")
            capture("05-narrow-details")

            // 六、拉回宽窗：右栏是 `@State`，从没展过，这一拍是收起的。
            resize(1280, 800)
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            log("拉回宽窗")
            capture("06-wide")

            // 七、`⌘⇧Q`（菜单项「引用选中内容提问」）：先选一段正文，再走菜单。
            // 右栏收着，命令要既带进来这段引用，又把它叫出来。
            if let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
               let editor = window.contentView.flatMap({ findEditorTextView(in: $0) }) {
                editor.setSelectedRange(NSRange(location: 0, length: 12))
            }
            try? await Task.sleep(nanoseconds: 400_000_000)
            log("点「引用选中内容提问」\(performMenuItem("引用选中内容提问") ? "成功" : "失败")")
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            log("⌘⇧Q 后")
            capture("07-wide-quote")

            // 八、再切回来：回到另一条路由，正文与选中都还在。
            log("点菜单\(performRefinedMenuToggle() ? "成功" : "失败")")
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            log("关掉后")
            capture("08-toggled-back")
        }
    }

    /// `SILVICS_SELFTEST=issue71-tab`：复现 issue #71 第 1 条「空列表项被当成 Setext 下划线」。
    ///
    /// 配 `SILVICS_SHOW=issue71-demo` + `SILVICS_SELECT=空列表` 启动。三步：
    /// 插入点放正文末尾拍一张 → 走真 `keyDown` 按一次 Tab → 等通知链跑完再拍一张。
    /// 然后打印五样真值：标题区间 / 大纲 / 列表层级 / 第二行字号 / 第三行前缀。
    ///
    /// 判据（三条同时成立才算通过）：标题区间为空、列表层级 = `[1, 1, 2]`、第二行字号等于正文字号。
    @MainActor
    private static func runIssue71TabSelfTest(_ app: AppState, after delay: TimeInterval = 2.5) {
        @MainActor func log(_ line: String) {
            // 走 stdout 不走 `DebugLog`：那个文件多份临时 App 共用，日志会与别人的 run 交错。
            print("[issue71-tab] \(line)")
            fflush(stdout)
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let editor = findEditorTextView(in: window.contentView!) else {
                log("找不到编辑区")
                return
            }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(editor)
            log("笔记=\(app.current?.title ?? "nil")")

            let end = (editor.string as NSString).length
            editor.setSelectedRange(NSRange(location: end, length: 0))
            await settleCaret(in: editor, at: end)
            capture("before")

            press(keyTab, in: editor)
            await settle(editor)
            capture("after")

            let text = editor.string
            let ns = text as NSString
            let spans = MarkdownStyler.analyze(text)
            let levels = MarkdownStyler.listMarkers(in: text).map(\.level)
            log("正文=\(text.debugDescription)")
            log("标题区间=\(spans.headings.map { "(\($0.level), \(NSStringFromRange($0.range)))" })")
            log("大纲=\(spans.outline.map { "(\($0.level), \($0.title))" })")
            log("列表层级=\(levels)")

            // 第二行取最后一个可见字符：那一定是正文，不会是压宽到 0.1 pt 的行首标记。
            let secondLine = paragraph(1, in: ns)
            let secondIndex = lastVisibleIndex(of: secondLine, in: ns)
            let secondSize = secondIndex.flatMap {
                editor.textStorage?.attribute(.font, at: $0, effectiveRange: nil) as? NSFont
            }?.pointSize ?? -1
            log("第二行字号=\(String(format: "%.2f", secondSize)) 正文字号=\(String(format: "%.2f", Theme.bodySize))")

            let thirdLine = paragraph(2, in: ns)
            let thirdPrefix = ns.substring(with: NSRange(
                location: thirdLine.location,
                length: min(6, thirdLine.length)
            ))
            log("第三行前缀=\(thirdPrefix.debugDescription)")

            let ok = spans.headings.isEmpty
                && levels == [1, 1, 2]
                && abs(secondSize - Theme.bodySize) < 0.01
            log("判定=\(ok ? "通过" : "不通过")")
        }
    }

    /// issue #91：空子列表行让父项变成 Setext 二级标题的取证 + 判定。
    ///
    /// 配 `SILVICS_SHOW=issue91-demo` 启动。两张图：
    /// 1. `-before`：插入点停在只有标记的空子列表行行尾（用户报的原样状态）；
    /// 2. `-after`：在那一行键入 `1`，子行不再是纯短划线。
    ///
    /// 两次都打父项「白天」的字号与段高。修好之后两张图的父项必须一样：字号 = 正文字号，
    /// 段高 = 正文段高。修之前 `-before` 是 23.1 pt（H2）。
    @MainActor
    private static func runIssue91SelfTest(_ app: AppState, after delay: TimeInterval = 2.5) {
        @MainActor func log(_ line: String) {
            print("[issue91] \(line)")
            fflush(stdout)
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let editor = findEditorTextView(in: window.contentView!) else {
                log("找不到编辑区")
                return
            }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(editor)
            log("笔记=\(app.current?.title ?? "nil") 正文=\(editor.string.debugDescription)")

            /// 段落起点那一行的行高与「白天」的字号。行高走 TextKit 2 的线段，不是字体度量。
            @MainActor func probe(_ label: String) -> (size: CGFloat, height: CGFloat, levels: [Int]) {
                let ns = editor.string as NSString
                let spans = MarkdownStyler.analyze(editor.string)
                let parentLine = paragraph(1, in: ns)
                var size: CGFloat = -1
                if let index = lastVisibleIndex(of: parentLine, in: ns) {
                    size = (editor.textStorage?.attribute(.font, at: index, effectiveRange: nil) as? NSFont)?
                        .pointSize ?? -1
                }
                var height: CGFloat = -1
                if let manager = editor.textLayoutManager,
                   let start = manager.location(manager.documentRange.location, offsetBy: parentLine.location),
                   let end = manager.location(start, offsetBy: parentLine.length),
                   let range = NSTextRange(location: start, end: end) {
                    manager.ensureLayout(for: range)
                    _ = manager.enumerateTextSegments(in: range, type: .standard, options: []) { _, frame, _, _ in
                        height = frame.height
                        return false
                    }
                }
                let headingList = spans.headings
                    .map { "\($0.level)@\($0.range.location)" }
                    .joined(separator: ",")
                let levelList = MarkdownStyler.listMarkers(in: editor.string)
                    .map(\.level)
                    .map(String.init)
                    .joined(separator: ",")
                log("\(label) 标题=[\(headingList)]"
                    + " 下划线=\(spans.setextUnderlines.count)"
                    + " 层级=[\(levelList)]"
                    + " 父项字号=\(String(format: "%.2f", size))"
                    + " 父项段高=\(String(format: "%.2f", height))")
                return (size, height, MarkdownStyler.listMarkers(in: editor.string).map(\.level))
            }

            // 插入点落到只有标记的空子列表行行尾（第 2 段，0 基）。
            let ns = editor.string as NSString
            let emptyLine = paragraph(2, in: ns)
            var caret = emptyLine.location + emptyLine.length
            while caret > emptyLine.location {
                let ch = ns.character(at: caret - 1)
                guard ch == 0x0A || ch == 0x0D else { break }
                caret -= 1
            }
            await placeCaret(in: editor, at: caret, then: window)
            editor.setSelectedRange(NSRange(location: caret, length: 0))
            await settleCaret(in: editor, at: caret)
            let before = probe("键入前")
            capture("before")

            // 真按键：走 `keyDown` → `insertText`，与用户敲一个字符同一条链路。
            press(SyntheticKey(keyCode: 18, characters: "1"), in: editor)
            await settle(editor)
            let after = probe("键入后")
            capture("after")

            let bodySize = Theme.bodySize
            let ok = abs(before.size - bodySize) < 0.01
                && abs(after.size - bodySize) < 0.01
                && abs(before.height - after.height) < 0.5
                && before.levels == [1, 2, 2, 1]
            log("判定=\(ok ? "通过" : "不通过")（正文字号 \(String(format: "%.2f", bodySize))）")
            app.bodyDidChange(editor.string)
            app.flushPendingSave()
        }
    }

    /// `SILVICS_SELFTEST=issue102`：复现 issue #102 第 1 条「普通段落 + 空列表行，上一行按 H2 排字」。
    ///
    /// 配 `SILVICS_SHOW=issue102-demo` 启动（正文：`技术细节包含但不限于` + 一行 `- `，
    /// 后面跟一段真 Setext `真标题` 做对照）。三步：
    /// 1. 插入点落到空列表行末尾（用户报的原样状态）→ 拍 `-before`；
    /// 2. 真按键敲 `1` `2`（走 `keyDown` → `insertText`，与用户敲字同一条链路）→ 拍 `-after`；
    /// 3. 两次都打第一行的字号 / 段高 / 标题区间 / 大纲。
    ///
    /// 判据：两次第一行都是正文字号且段高不变；标题区间里只有后面那段真 Setext。
    @MainActor
    private static func runIssue102SelfTest(_ app: AppState, after delay: TimeInterval = 2.5) {
        @MainActor func log(_ line: String) {
            print("[issue102] \(line)")
            fflush(stdout)
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let editor = findEditorTextView(in: window.contentView!) else {
                log("找不到编辑区")
                return
            }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(editor)
            log("笔记=\(app.current?.title ?? "nil") 正文=\(editor.string.debugDescription)")

            /// 第一行的字号 / 段高，加整篇的标题区间、下划线、大纲。段高走 TextKit 2 的线段。
            @MainActor func probe(_ label: String) -> (size: CGFloat, height: CGFloat) {
                let ns = editor.string as NSString
                let spans = MarkdownStyler.analyze(editor.string, lineScan: MarkdownStyler.scan(editor.string))
                let firstLine = paragraph(0, in: ns)
                var size: CGFloat = -1
                if let index = lastVisibleIndex(of: firstLine, in: ns) {
                    size = (editor.textStorage?.attribute(.font, at: index, effectiveRange: nil) as? NSFont)?
                        .pointSize ?? -1
                }
                var height: CGFloat = -1
                if let manager = editor.textLayoutManager,
                   let start = manager.location(manager.documentRange.location, offsetBy: firstLine.location),
                   let end = manager.location(start, offsetBy: firstLine.length),
                   let range = NSTextRange(location: start, end: end) {
                    manager.ensureLayout(for: range)
                    _ = manager.enumerateTextSegments(in: range, type: .standard, options: []) { _, frame, _, _ in
                        height = frame.height
                        return false
                    }
                }
                let headingList = spans.headings
                    .map { "\($0.level)@\($0.range.location)" }
                    .joined(separator: ",")
                log("\(label) 标题=[\(headingList)] 下划线=\(spans.setextUnderlines.count)"
                    + " 大纲=[\(spans.outline.map(\.title).joined(separator: ","))]"
                    + " 第一行字号=\(String(format: "%.2f", size))"
                    + " 第一行段高=\(String(format: "%.2f", height))")
                return (size, height)
            }

            // 插入点：空列表行（第 2 段）的正文起点，也就是 `- ` 之后。
            let ns = editor.string as NSString
            let emptyRow = paragraph(1, in: ns)
            let caret = bodyStart(ofLineAt: emptyRow.location, in: editor.string)
            await placeCaret(in: editor, at: caret, then: window)
            let before = probe("键入前")
            capture("before")

            press(SyntheticKey(keyCode: 18, characters: "1"), in: editor)
            await settle(editor)
            press(SyntheticKey(keyCode: 19, characters: "2"), in: editor)
            await settle(editor)
            let after = probe("键入后")
            capture("after")

            let bodySize = Theme.bodySize
            let ok = abs(before.size - bodySize) < 0.01
                && abs(after.size - bodySize) < 0.01
                && abs(before.height - after.height) < 0.5
            log("判定=\(ok ? "通过" : "不通过")（正文字号 \(String(format: "%.2f", bodySize))）")
            app.bodyDidChange(editor.string)
            app.flushPendingSave()
            if ProcessInfo.processInfo.environment["SILVICS_QUIT_AFTER_SELFTEST"] == "1" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApp.terminate(nil) }
            }
        }
    }

    /// `SILVICS_SELFTEST=space-delete`：行尾退格一次删掉整段行尾空白（issue #80）。
    ///
    /// 配 `SILVICS_SHOW=space-demo` 启动：那篇正文四行，行尾分别是 1 个空格、2 个空格、
    /// 3 个空格、1 个全角空格。两段都走真 `keyDown` 链路：
    /// 1. 插入点放到「三个空格」那一行的行尾 → 拍一张 → 按一次 `⌫` → 等通知链跑完再拍一张。
    /// 2. 插入点放到「两个空格」那一行的行尾，只拍一张：看是不是一个 `↵` 而不是两个圆点。
    ///
    /// 判据（三条同时成立才算通过）：删除前该行行尾空白长度 = 3、删除后 = 0、全文长度正好少 3。
    @MainActor
    private static func runSpaceDeleteSelfTest(_ app: AppState, after delay: TimeInterval = 2.5) {
        @MainActor func log(_ line: String) {
            // 走 stdout 不走 `DebugLog`：那个文件多份临时 App 共用，日志会与别人的 run 交错。
            print("[space-delete] \(line)")
            fflush(stdout)
        }
        @MainActor func kindName(_ kind: TrailingWhitespace.Mark.Kind) -> String {
            kind == .hardBreak ? "hardBreak" : "redundant"
        }
        @MainActor func caretLineRange(_ editor: EditorTextView) -> NSRange {
            let ns = editor.string as NSString
            guard ns.length > 0 else { return NSRange(location: 0, length: 0) }
            let location = min(max(0, editor.selectedRange().location), ns.length)
            return ns.paragraphRange(for: NSRange(location: location, length: 0))
        }
        /// 插入点那一行的行尾空白（真值取自正文，不取 UI 缓存：缓存落后时要能从日志里看出来）。
        @MainActor func lineMarks(_ editor: EditorTextView, _ lineRange: NSRange) -> [TrailingWhitespace.Mark] {
            TrailingWhitespace.marks(in: TrailingWhitespace.marks(in: editor.string), lineRange: lineRange)
        }
        @MainActor func ranges(_ marks: [TrailingWhitespace.Mark]) -> String {
            guard !marks.isEmpty else { return "无" }
            return marks.map { "\(NSStringFromRange($0.range))/\(kindName($0.kind))" }.joined(separator: " ")
        }
        @MainActor func frames(_ editor: EditorTextView) -> String {
            let dots = editor.trailingWhitespaceDotFrames
            guard !dots.isEmpty else { return "无" }
            return dots.map { "\(kindName($0.kind))\($0.strong ? "(strong)" : "")" }.joined(separator: ",")
        }

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let editor = findEditorTextView(in: window.contentView!) else {
                log("找不到编辑区")
                return
            }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(editor)
            log("笔记=\(app.current?.title ?? "nil") 正文=\(editor.string.debugDescription)")

            // 第一步：三个空格那一行的行尾，按一次退格。
            guard let three = lineEndPosition(anchoredOn: "三个空格", in: editor.string) else {
                log("找不到「三个空格」那一行，跳过")
                return
            }
            editor.setSelectedRange(NSRange(location: three, length: 0))
            await settleCaret(in: editor, at: three)
            let beforeLength = (editor.string as NSString).length
            let beforeLine = caretLineRange(editor)
            let beforeMarks = lineMarks(editor, beforeLine)
            let beforeRunLength = beforeMarks.reduce(0) { $0 + $1.range.length }
            log("删除前 插入点=\(three) 行区间=\(NSStringFromRange(beforeLine))"
                + " 圆点=\(editor.trailingWhitespaceDotFrames.count) 标记=\(frames(editor))"
                + " 该行行尾空白=\(ranges(beforeMarks)) 长度=\(beforeRunLength)"
                + " UI标记库=\(editor.trailingWhitespaceMarks.count)条")
            capture("space-delete-before")

            press(keyDelete, in: editor)
            await settle(editor)
            capture("space-delete-after")

            let afterLength = (editor.string as NSString).length
            let afterLine = caretLineRange(editor)
            let afterMarks = lineMarks(editor, afterLine)
            let afterRunLength = afterMarks.reduce(0) { $0 + $1.range.length }
            let afterLineText = (editor.string as NSString).substring(with: afterLine)
            log("删除后 该行原文=\(afterLineText.debugDescription)"
                + " 圆点=\(editor.trailingWhitespaceDotFrames.count)"
                + " 该行行尾空白=\(ranges(afterMarks)) 长度=\(afterRunLength)"
                + " 全文长度 \(beforeLength)→\(afterLength) 差=\(beforeLength - afterLength)")
            let ok = beforeRunLength == 3 && afterRunLength == 0 && beforeLength - afterLength == 3
            log("判定=\(ok ? "通过" : "不通过")（行尾空白长度 3→0，全文正好少 3 个字符）")

            // 第二步：两个空格那一行的行尾，应当是一个 `↵` 而不是两个圆点。这一张不按删除。
            guard let two = lineEndPosition(anchoredOn: "两个空格", in: editor.string) else {
                log("找不到「两个空格」那一行，跳过硬换行那一步")
                app.flushPendingSave()
                return
            }
            editor.setSelectedRange(NSRange(location: two, length: 0))
            await settleCaret(in: editor, at: two)
            let twoLine = caretLineRange(editor)
            let twoMarks = lineMarks(editor, twoLine)
            let dots = editor.trailingWhitespaceDotFrames
            log("硬换行 插入点=\(two) 圆点=\(dots.count) 标记=\(frames(editor))"
                + " 该行行尾空白=\(ranges(twoMarks)) 长度=\(twoMarks.reduce(0) { $0 + $1.range.length })")
            let hardBreakOK = dots.count == 1 && dots.first?.kind == .hardBreak
            log("判定=\(hardBreakOK ? "通过" : "不通过")（两个空格应画一个 ↵，不是两个圆点）")
            capture("space-delete-hardbreak")

            app.flushPendingSave()
            log("结束 当前=\(app.current?.title ?? "nil")")
        }
    }

    /// 锚点文字所在段落的行尾位置（不含换行符）：插入点放到这里就是「这一行的行尾」。
    private static func lineEndPosition(anchoredOn anchor: String, in text: String) -> Int? {
        let ns = text as NSString
        let found = ns.range(of: anchor)
        guard found.location != NSNotFound else { return nil }
        let paragraph = ns.paragraphRange(for: NSRange(location: found.location, length: 0))
        var end = paragraph.location + paragraph.length
        while end > paragraph.location {
            let last = ns.character(at: end - 1)
            guard last == 0x0A || last == 0x0D else { break }
            end -= 1
        }
        return end
    }

    /// 第 `index` 段（0 基）的整段区间（含行尾换行）。
    private static func paragraph(_ index: Int, in ns: NSString) -> NSRange {
        guard ns.length > 0 else { return NSRange(location: 0, length: 0) }
        let start = min(lineStart(ns, index), ns.length - 1)
        return ns.paragraphRange(for: NSRange(location: start, length: 0))
    }

    /// 一段里最后一个可见字符的位置（跳行尾换行）。空段返回 nil。
    private static func lastVisibleIndex(of paragraph: NSRange, in ns: NSString) -> Int? {
        var end = paragraph.location + paragraph.length
        while end > paragraph.location {
            let last = ns.character(at: end - 1)
            guard last == 0x0A || last == 0x0D else { break }
            end -= 1
        }
        return end > paragraph.location ? end - 1 : nil
    }

    /// `SILVICS_SELFTEST=issue71-history`：返回 / 前进与滚动位置恢复的取证（issue #71 第 4 条）。
    ///
    /// 造四篇：`A`（正文带 `[[B]]`）、`B`（带 `[[C]]`）、`C`，以及 120 段的长笔记 `D`（用来量滚动位置）。
    /// 演示笔记直接用 `repo` 写入、不走 `app.createNote`：那个入口每次都会 `select`，
    /// 而每次 `select` 都会往访问历史里记一条 —— 建完四篇历史里已经四条，第 2 步就不可能是「不能后退」。
    ///
    /// 步骤：`select(A)` 打印两个开关 → 连开 B、C → 后退两次、前进一次 →
    /// `select(D)` 滚到 y=1200 → 开 A 再后退，看回到 D 时是不是那个位置。
    @MainActor
    private static func runIssue71HistorySelfTest(_ app: AppState, after delay: TimeInterval = 3.0) {
        @MainActor func log(_ line: String) {
            print("[issue71-history] \(line)")
            fflush(stdout)
        }
        @MainActor func flags() -> String {
            "canGoBack=\(app.canGoBack) canGoForward=\(app.canGoForward)"
        }
        @MainActor func seed(_ title: String, body: String) -> String? {
            if let existing = app.summaries.first(where: { $0.title == title }) { return existing.id }
            guard var note = try? app.repo.create(title: title) else { return nil }
            note.body = body
            return (try? app.repo.save(note))?.id ?? note.id
        }
        let longBody = (1...120)
            .map { "第 \($0) 段：这一段用来量滚动位置，每段文字长度相近，上下滚动时好对比。" }
            .joined(separator: "\n\n")

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            _ = seed("C", body: "C 的正文，这一篇没有出链。")
            guard let a = seed("A", body: "A 的正文，末尾指向 [[B]]。"),
                  let b = seed("B", body: "B 的正文，末尾指向 [[C]]。"),
                  let d = seed("D", body: longBody) else {
                log("演示笔记没建出来，跳过")
                return
            }
            app.loadAll()
            try? await Task.sleep(nanoseconds: 300_000_000)

            app.select(a)
            try? await Task.sleep(nanoseconds: 500_000_000)
            log("步骤2 select(A) 当前=\(app.current?.title ?? "nil") \(flags())")
            capture("0")

            app.openTitle("B")
            try? await Task.sleep(nanoseconds: 400_000_000)
            log("步骤3 openTitle(B) 当前=\(app.current?.title ?? "nil") \(flags())")
            app.openTitle("C")
            try? await Task.sleep(nanoseconds: 400_000_000)
            log("步骤3 openTitle(C) 当前=\(app.current?.title ?? "nil") \(flags())")
            capture("c")

            app.goBack()
            try? await Task.sleep(nanoseconds: 500_000_000)
            log("步骤4 goBack 当前=\(app.current?.title ?? "nil")（期望 B）\(flags())")
            capture("back")

            app.goBack()
            try? await Task.sleep(nanoseconds: 400_000_000)
            log("步骤5 goBack 当前=\(app.current?.title ?? "nil")（期望 A）\(flags())")
            app.goForward()
            try? await Task.sleep(nanoseconds: 400_000_000)
            log("步骤5 goForward 当前=\(app.current?.title ?? "nil")（期望 B）\(flags())")

            app.select(d)
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let scrollView = findEditorTextView(in: window.contentView!)?.enclosingScrollView else {
                log("步骤6 找不到编辑区或滚动视图，跳过")
                app.flushPendingSave()
                return
            }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            let clip = scrollView.contentView
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: 1200))
            scrollView.reflectScrolledClipView(clip)
            log("步骤6 当前=\(app.current?.title ?? "nil") 滚到 y=\(String(format: "%.1f", clip.bounds.origin.y))")
            // 回报是节流的（0.25 s）：等它把这次位置写进历史条目再走。
            try? await Task.sleep(nanoseconds: 400_000_000)

            app.openTitle("A")
            try? await Task.sleep(nanoseconds: 400_000_000)
            app.goBack()
            try? await Task.sleep(nanoseconds: 600_000_000)
            let restored = findEditorTextView(in: window.contentView!)
                .flatMap { $0.enclosingScrollView }?.contentView.bounds.origin.y ?? -1
            let restoredOK = abs(restored - 1200) <= 80
            log("步骤6 回到=\(app.current?.title ?? "nil")（期望 D）scrollY=\(String(format: "%.1f", restored))"
                + " 期望≈1200（±80）判定=\(restoredOK ? "通过" : "不通过")")
            capture("scroll")

            app.flushPendingSave()
            log("结束 当前=\(app.current?.title ?? "nil") \(flags())")
        }
    }

    /// `SILVICS_SELFTEST=undo|undo-same|undo-switch|undo-rename`：查 ⌘Z 的三类症状（issue #35）。
    ///
    /// 每一步都读三处真值：可见正文、`app.current.body`、vault 文件里的正文。
    ///
    /// - `undo` / `undo-same`：键入 → ⌘Z（只退这一段）→ 再 ⌘Z（栈空，正文不动）
    ///   → 重做 → 落库。配 `SILVICS_UNDO_SHOTS=<dir>` 会存「键入后 / 撤销后 / 重做后」三张图。
    /// - `undo-switch`：A 篇键入 → 换到 B 篇 → 连按十次 ⌘Z，看 B 会不会被改成 A 的内容。
    /// - `undo-rename`：A 篇键入 → 改名（正文被整体重写）→ 按 ⌘Z，看会不会改坏。
    @MainActor
    private static func runUndoSelfTest(_ app: AppState, after delay: TimeInterval = 2.5) {
        runUndoDrill(app, mode: "same", after: delay)
    }

    @MainActor
    private static func runUndoSameNoteSelfTest(_ app: AppState, after delay: TimeInterval = 2.5) {
        runUndoDrill(app, mode: "same", after: delay)
    }

    @MainActor
    private static func runUndoSwitchSelfTest(_ app: AppState, after delay: TimeInterval = 2.5) {
        runUndoDrill(app, mode: "switch", after: delay)
    }

    @MainActor
    private static func runUndoRenameSelfTest(_ app: AppState, after delay: TimeInterval = 2.5) {
        runUndoDrill(app, mode: "rename", after: delay)
    }

    /// `undo-spaced`：停笔超过一个空闲间隔后继续打字，确认 ⌘Z 只退最后一段，不退整篇。
    @MainActor
    private static func runUndoSpacedSelfTest(_ app: AppState, after delay: TimeInterval = 2.5) {
        func log(_ line: String) {
            DebugLog.write("[undo:spaced] \(line)")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let textView = findTextView(in: window.contentView!) as? EditorTextView else {
                log("找不到编辑区")
                return
            }
            window.makeFirstResponder(textView)
            textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))
            log("起长=\(textView.string.count) canUndo=\(textView.canUndoAction?().description ?? "nil")")
            func type(_ chars: [Character], at offset: Int, then next: @escaping () -> Void) {
                guard offset < chars.count else { next(); return }
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(offset + 1) * 0.4) {
                    MainActor.assumeIsolated {
                        textView.insertText(String(chars[offset]), replacementRange: textView.selectedRange())
                        log("键入 \(chars[offset]) 后 canUndo=\(textView.canUndoAction?().description ?? "nil")")
                        type(chars, at: offset + 1, then: next)
                    }
                }
            }
            type(Array("甲乙"), at: 0) {
                // 停笔超过 `UndoPolicy.idleInterval`（1.5 s），让撤销栈断开。
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                    MainActor.assumeIsolated {
                        log("停笔后=\(textView.string.count) 尾=\(String(textView.string.suffix(4)).debugDescription)")
                        type(Array("丙丁戊"), at: 0) {
                            log("再键入后=\(textView.string.count) 尾=\(String(textView.string.suffix(8)).debugDescription)")
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                                MainActor.assumeIsolated {
                                    _ = NSApp.mainMenu?.performKeyEquivalent(with: NSEvent.keyEvent(
                                        with: .keyDown, location: .zero, modifierFlags: [.command],
                                        timestamp: ProcessInfo.processInfo.systemUptime,
                                        windowNumber: window.windowNumber, context: nil,
                                        characters: "z", charactersIgnoringModifiers: "z",
                                        isARepeat: false, keyCode: 6
                                    )!)
                                    log("⌘Z后=\(textView.string.count) 尾=\(String(textView.string.suffix(8)).debugDescription)")
                                    var round = 0
                                    while textView.canUndoAction?() == true, round < 8 {
                                        round += 1
                                        _ = textView.onUndo?()
                                        log("  再撤#\(round)=\(textView.string.count) 尾=\(String(textView.string.suffix(6)).debugDescription)")
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    @MainActor
    private static func runUndoDrill(_ app: AppState, mode: String, after delay: TimeInterval) {
        func log(_ line: String) {
            DebugLog.write("[undo:\(mode)] \(line)")
        }
        func vaultBody(_ id: String) -> String {
            let url = app.repo.vaultURL
                .appendingPathComponent(VaultFormat.notesDir, isDirectory: true)
                .appendingPathComponent(VaultFormat.fileName(for: id))
            return (try? String(contentsOf: url, encoding: .utf8)) ?? "<读不到>"
        }
        @MainActor func dump(_ tag: String, window: NSWindow?, textView: NSTextView?) {
            let visible = textView?.string ?? "<无>"
            let title = app.current?.title ?? "<无>"
            let files = app.summaries.prefix(3).map { s in
                "\(s.title):\(vaultBody(s.id).count)"
            }.joined(separator: " ")
            let editor = textView as? EditorTextView
            let canUndo = editor?.canUndoAction?().description ?? "nil"
            let canRedo = editor?.canRedoAction?().description ?? "nil"
            let tail = String(visible.suffix(8)).debugDescription
            let bodyCount = app.current?.body.count ?? -1
            let status = app.statusMessage ?? "-"
            log("\(tag) 当前=\(title) 可见=\(visible.count) 尾=\(tail) current=\(bodyCount)"
                + " canUndo=\(canUndo) canRedo=\(canRedo) 状态=\(status) 文件=\(files)")
        }
        /// 截图前清掉状态提示条：它浮在正文上，会挡住要看的字。
        @MainActor func shot(_ tag: String, window: NSWindow?) {
            guard let shots = ProcessInfo.processInfo.environment["SILVICS_UNDO_SHOTS"] else { return }
            app.clearStatus()
            // 窗口不激活时侧栏会变暗，截图之间会多出整块差异。截前先激活。
            NSApp.activate(ignoringOtherApps: true)
            window?.makeKeyAndOrderFront(nil)
            captureNow(prefix: shots, tag: tag)
        }
        @MainActor func menuProbe(_ title: String) -> String {
            let item = NSApp.mainMenu?.items
                .compactMap { $0.submenu?.items }
                .flatMap { $0 }
                .first { $0.title == title }
            guard let item else { return "\(title)=缺" }
            let action = item.action.map { NSStringFromSelector($0) } ?? "nil"
            let target = item.target.map { String(describing: type(of: $0)) } ?? "nil"
            let routed = item.action.flatMap { NSApp.target(forAction: $0, to: nil, from: item) }
                .map { String(describing: type(of: $0)) } ?? "nil"
            return "\(title): action=\(action) target=\(target) 路由=\(routed) enabled=\(item.isEnabled ? "on" : "off")"
        }
        @MainActor func pressUndo(_ window: NSWindow) -> Bool {
            guard let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.command],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil,
                characters: "z", charactersIgnoringModifiers: "z",
                isARepeat: false, keyCode: 6
            ) else { return false }
            return NSApp.mainMenu?.performKeyEquivalent(with: event) ?? false
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let textView = findTextView(in: window.contentView!) as? EditorTextView,
                  let startNote = app.current else {
                log("找不到编辑区")
                return
            }
            log("A=\(startNote.title) (\(startNote.id)) 原长=\(textView.string.count)")
            window.makeFirstResponder(textView)
            textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))
            for ch in "【撤销测试】" {
                textView.insertText(String(ch), replacementRange: textView.selectedRange())
            }
            // 截图要能看见刚键入的那一段：滚到正文末尾（撤销前后都以末尾为锚，便于逐像素对比）。
            scrollToEnd(textView)
            dump("键入后", window: window, textView: textView)
            log("菜单 \(menuProbe("Undo")) | \(menuProbe("Redo"))")
            shot("01-键入后", window: window)

            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                MainActor.assumeIsolated {
                    app.flushPendingSave()
                    dump("落库后", window: window, textView: textView)
                    switch mode {
                    case "rename":
                        let old = startNote.title
                        app.rename(newTitle: old + "改")
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                            MainActor.assumeIsolated {
                                let fresh = findTextView(in: window.contentView!) as? EditorTextView
                                dump("改名后", window: window, textView: fresh)
                                _ = pressUndo(window)
                                dump("⌘Z后", window: window,
                                     textView: findTextView(in: window.contentView!) as? EditorTextView)
                            }
                        }
                    case "switch":
                        guard let other = app.summaries.first(where: { $0.id != startNote.id }) else {
                            log("只有一篇笔记，无法换")
                            return
                        }
                        app.select(other.id)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                            MainActor.assumeIsolated {
                                var currentText: EditorTextView? = findTextView(in: window.contentView!) as? EditorTextView
                                dump("换到B", window: window, textView: currentText)
                                shot("04-换到B", window: window)
                                for i in 1...10 {
                                    DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.3) {
                                        MainActor.assumeIsolated {
                                            _ = pressUndo(window)
                                            currentText = findTextView(in: window.contentView!) as? EditorTextView
                                            dump("⌘Z#\(i)", window: window, textView: currentText)
                                            if i == 1 { shot("05-B上撤销", window: window) }
                                        }
                                    }
                                }
                            }
                        }
                    default:
                        func editorNow() -> EditorTextView? {
                            findTextView(in: window.contentView!) as? EditorTextView
                        }
                        func step(_ delay: TimeInterval, _ body: @escaping @MainActor () -> Void) {
                            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                                MainActor.assumeIsolated(body)
                            }
                        }
                        step(0.3) {
                            _ = pressUndo(window)
                            dump("⌘Z#1", window: window, textView: editorNow())
                        }
                        step(0.8) {
                            if let editor = editorNow() { scrollToEnd(editor) }
                            shot("02-撤销后", window: window)
                        }
                        step(1.4) {
                            _ = pressUndo(window)
                            dump("⌘Z#2（栈已空）", window: window, textView: editorNow())
                        }
                        step(1.9) {
                            let redone = NSApp.sendAction(
                                #selector(EditorTextView.redo(_:)), to: editorNow(), from: nil
                            )
                            log("重做 处理=\(redone)")
                            dump("⌘⇧Z", window: window, textView: editorNow())
                        }
                        step(2.4) {
                            if let editor = editorNow() { scrollToEnd(editor) }
                            shot("03-重做后", window: window)
                            log("菜单 \(menuProbe("Undo")) | \(menuProbe("Redo"))")
                        }
                        step(2.9) {
                            app.flushPendingSave()
                            dump("落库后", window: window, textView: editorNow())
                        }
                        step(3.4) {
                            // 撤销后的正文必须真的落库，否则下次启动又回来。
                            _ = pressUndo(window)
                            app.flushPendingSave()
                            dump("再撤并落库", window: window, textView: editorNow())
                        }
                    }
                }
            }
        }
    }

    /// `SILVICS_SELFTEST=link-jump`：查「换笔记之后指针还认不认 ⌘」。
    @MainActor
    private static func runLinkJumpSelfTest(_ app: AppState, after delay: TimeInterval = 2.5) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let content = window.contentView,
                  let old = findTextView(in: content) as? EditorTextView else {
                DebugLog.write("[link-jump] 找不到编辑区")
                return
            }
            let links = WikiScanner.scan(old.string)
            DebugLog.write("[link-jump] 跳转前：第一响应者=\(window.firstResponder === old) 引用数=\(links.count)")
            measureCursor(tag: "跳转前", editor: old, window: window)
            guard let link = links.first else {
                DebugLog.write("[link-jump] 这篇没有引用，换一篇测")
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                app.openTitle(link.target)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    guard let fresh = findTextView(in: content) as? EditorTextView else {
                        DebugLog.write("[link-jump] 跳转后找不到编辑区")
                        return
                    }
                    DebugLog.write("[link-jump] 跳转后：同一视图=\(fresh === old) 第一响应者=\(window.firstResponder === fresh)")
                    measureCursor(tag: "跳转后", editor: fresh, window: window)
                }
            }
        }
    }

    /// `SILVICS_SELFTEST=cursor-unfocused`：编辑视图没有焦点时，按 ⌘ 指针还变不变手型。
    ///
    /// 等价于「⌘ 点击链接跳转到新笔记，新编辑视图还没拿到焦点」。
    /// 事件走 `NSApp.postEvent`，会被 App 的事件循环取出，窗口级监听能收到；
    /// 旧实现只靠第一响应者收 `flagsChanged`，这里应当完全没反应。
    @MainActor
    private static func runUnfocusedCursorSelfTest(_ app: AppState, after delay: TimeInterval = 2.5) {
        // 先切到一篇确定含 [[ ]] 的笔记，避免「当前这篇没有引用」导致空跑。
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay - 1.5)) {
            app.openTitle("稀疏重复优于集中突击")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let content = window.contentView,
                  let editor = findTextView(in: content) as? EditorTextView else {
                DebugLog.write("[cursor-unfocused] 找不到编辑区")
                return
            }
            window.makeFirstResponder(nil)
            DebugLog.write("[cursor-unfocused] 编辑视图第一响应者=\(window.firstResponder === editor)"
                + " 手型矩形=\(editor.wikiLinkCursorRects().count) 装监听=\(editor.isObservingModifierChanges)")

            guard let rect = editor.wikiLinkCursorRects().first else {
                DebugLog.write("[cursor-unfocused] 没有手型矩形，跳过")
                return
            }
            let inWindow = editor.convert(rect, to: nil)
            let onScreen = window.convertToScreen(inWindow)
            let screenHeight = NSScreen.screens.first?.frame.height ?? 0
            CGWarpMouseCursorPosition(CGPoint(x: onScreen.midX, y: screenHeight - onScreen.midY))

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                // 系统修饰键状态在锁屏下无法稳定保持，这里用产品代码里同一个注入点把 ⌘ 置为按住；
                // 投递路径仍然是「App 事件队列 → 窗口级监听」，不是直接调函数。
                editor.debugModifierOverride = [.command]
                let flags = NSEvent.modifierFlags
                if let event = NSEvent.keyEvent(
                    with: .flagsChanged, location: .zero, modifierFlags: flags,
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil,
                    characters: "", charactersIgnoringModifiers: "",
                    isARepeat: false, keyCode: 55
                ) {
                    NSApp.postEvent(event, atStart: false)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    DebugLog.write("[cursor-unfocused] 注入的 ⌘=\(editor.debugModifierOverride?.contains(.command) == true)"
                        + " \(editor.debugCursorReport())")
                    editor.debugModifierOverride = nil
                }
            }
        }
    }

    @MainActor
    private static func measureCursor(tag: String, editor: EditorTextView, window: NSWindow) {
        let rects = editor.wikiLinkCursorRects()
        guard let rect = rects.first else {
            DebugLog.write("[link-jump] \(tag)：没有手型矩形，跳过")
            return
        }
        let inWindow = editor.convert(rect, to: nil)
        let onScreen = window.convertToScreen(inWindow)
        let screenHeight = NSScreen.screens.first?.frame.height ?? 0
        CGWarpMouseCursorPosition(CGPoint(x: onScreen.midX, y: screenHeight - onScreen.midY))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            let flags = NSEvent.modifierFlags
            if let event = NSEvent.keyEvent(
                with: .flagsChanged, location: .zero, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil,
                characters: "", charactersIgnoringModifiers: "",
                isARepeat: false, keyCode: 55
            ) {
                window.sendEvent(event)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                DebugLog.write("[link-jump] \(tag)：系统修饰键=\(flags.contains(.command)) \(editor.debugCursorReport())")
            }
        }
    }

    /// `SILVICS_SELFTEST=tables`：把每行 pipe 的 x 量出来，打印列偏差。
    ///
    /// 用 `firstRect(forCharacterRange:)` 量真实排版结果，不看属性表推算。
    @MainActor
    private static func runTableSelfTest(after delay: TimeInterval = 2.8) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let textView = findTextView(in: window.contentView!) else {
                print("[tables] 找不到编辑区")
                return
            }
            let text = textView.string
            let blocks = TableLayout.blocks(in: text)
            print("[tables] 识别到表格块 \(blocks.count) 个")
            if let manager = textView.textLayoutManager {
                manager.ensureLayout(for: manager.documentRange)
            }
            window.layoutIfNeeded()
            textView.layoutSubtreeIfNeeded()
            let origin = textView.textContainerOrigin

            func x(_ location: Int) -> CGFloat {
                var actual = NSRange()
                let rect = textView.firstRect(
                    forCharacterRange: NSRange(location: location, length: 1),
                    actualRange: &actual
                )
                let inView = textView.convert(window.convertFromScreen(rect), from: nil)
                return inView.minX - origin.x
            }

            for (index, block) in blocks.enumerated() {
                print("[tables] 块 \(index + 1)：\(block.columnCount) 列 / \(block.rows.count) 行")
                let rows = block.rows.map { row in row.pipes.map { x($0.location) } }
                for (r, row) in rows.enumerated() {
                    print("[tables]   第 \(r + 1) 行："
                        + row.map { String(format: "%.2f", $0) }.joined(separator: " / "))
                }
                var worst: CGFloat = 0
                for column in 1...block.columnCount {
                    let xs = rows.compactMap { $0.count > column ? $0[column] : nil }
                    guard let lo = xs.min(), let hi = xs.max() else { continue }
                    worst = max(worst, hi - lo)
                    print(String(
                        format: "[tables]   第 %d 个 | 偏差 %.2f pt（x∈[%.2f, %.2f]）",
                        column + 1, hi - lo, lo, hi
                    ))
                }
                print(String(format: "[tables]   最大列偏差 %.2f pt", worst))
            }
        }
    }

    /// `SILVICS_SELFTEST=wrapped-table`：量换行表的块高与自绘几何（issue #79 P2a）。
    ///
    /// 配 `SILVICS_SHOW=wrapped-table-demo` 启动。每张表打印：列数 / 源段落数 / 块高 /
    /// 自绘表高 / 两者之差；另打印一次正文列宽、横滚、窗口尺寸。最后 `capture("wrapped-table")`。
    ///
    /// 判据：块高 = 自绘表高（±2 pt）、列宽 = 561（34 em）、`hasHorizontalScroller = false`。
    @MainActor
    private static func runWrappedTableSelfTest(after delay: TimeInterval = 2.8) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let textView = findEditorTextView(in: window.contentView!),
                  let storage = textView.textStorage else {
                print("[wrapped-table] 找不到编辑区")
                fflush(stdout)
                return
            }
            window.layoutIfNeeded()
            textView.layoutSubtreeIfNeeded()
            guard let manager = textView.textLayoutManager else { return }
            manager.ensureLayout(for: manager.documentRange)

            let text = storage.string
            let blocks = TableLayout.blocks(in: text)
            let scroll = textView.enclosingScrollView
            // 走 stdout 不走 `DebugLog`：那个文件多份临时 App 共用，日志会与别人的 run 交错。
            print("[wrapped-table] 表格块=\(blocks.count) 自绘=\(textView.wrappedTables.count)"
                + " 正文列宽=\(Int(textView.columnTextWidth))"
                + " hasHorizontalScroller=\(scroll?.hasHorizontalScroller ?? false)"
                + " 窗口=\(Int(window.frame.width))x\(Int(window.frame.height))"
                + " 换行开关=\(textView.tableWrapEnabled)")
            fflush(stdout)

            for (index, entry) in textView.wrappedTables.enumerated() {
                let sourceParagraphs = blocks.first { $0.range == entry.range }?.rows.count ?? 0
                let blockHeight = blockExtent(entry.range, manager: manager) ?? 0
                let tableHeight = entry.table.size.height
                print(String(
                    format: "[wrapped-table] 表 %d：列数=%d 源段落数=%d 块高=%.1f 自绘表高=%.1f 差=%.1f 宽=%.1f",
                    index + 1, entry.table.columns.count, sourceParagraphs,
                    blockHeight, tableHeight, blockHeight - tableHeight, entry.table.size.width
                ))
                fflush(stdout)
            }
            capture("wrapped-table")
        }
    }

    /// `SILVICS_SELFTEST=wrapped-table-caret`：量自绘插入点与选区的落点（issue #79 P2b）。
    ///
    /// 配 `SILVICS_SHOW=wrapped-table-demo` 启动。三步各拍一张：
    /// 1. 光标放进第 2 行第 3 格中间 → `wrapped-table-caret`；
    /// 2. 选区跨第 2 行的第 2–3 格 → `wrapped-table-selection`；
    /// 3. 选区移到表格外的普通段落 → `wrapped-table-plain`。
    ///
    /// 打印：源码偏移 / caretRect / 该格源码区间与列范围 / 选区矩形块数 / 插入点与选区颜色。
    @MainActor
    private static func runWrappedTableCaretSelfTest(after delay: TimeInterval = 2.8) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let textView = findEditorTextView(in: window.contentView!) else {
                print("[wrapped-table-caret] 找不到编辑区")
                fflush(stdout)
                return
            }
            // 激活要等一拍才落到 `isKeyWindow`：自绘插入点只在 key 窗口里露（与真人看到的一致）。
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(textView)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                runWrappedTableCaretProbe(window: window, textView: textView)
            }
        }
    }

    /// `runWrappedTableCaretSelfTest` 的第二拍：窗口已是 key，再放插入点 / 选区并拍照。
    @MainActor
    private static func runWrappedTableCaretProbe(window: NSWindow, textView: EditorTextView) {
        window.layoutIfNeeded()
        textView.layoutSubtreeIfNeeded()
        if !window.isKeyWindow {
            // 终端里直接启动拿不到 key（`NSApp.isActive` 恒 false）：真人看到的是 key 窗口，
            // 这里用 DEBUG 专用开关补一张「插入点长什么样」的图，并在日志里写明原因。
            textView.debugForceTableCaretVisible = true
            print("[wrapped-table-caret] 窗口不是 key（isActive=\(NSApp.isActive)）："
                + "已开 debugForceTableCaretVisible 补图，真机不受影响")
            fflush(stdout)
        }

            func log(_ line: String) {
                // 走 stdout 不走 `DebugLog`：那个文件多份临时 App 共用，日志会与别人的 run 交错。
                print("[wrapped-table-caret] \(line)")
                fflush(stdout)
            }
            func fmt(_ value: CGFloat) -> String { String(format: "%.1f", value) }
            func background() -> String {
                guard let color = textView.selectedTextAttributes[.backgroundColor] as? NSColor else { return "nil" }
                return color == .clear ? "clear（自绘接管）" : "\(color)"
            }

            guard let entry = textView.wrappedTables.first,
                  let frame = textView.wrappedTableFrame(entry),
                  entry.table.rows.count > 1,
                  entry.table.columns.count > 2 else {
                log("没有可用的自绘表格（自绘=\(textView.wrappedTables.count)）")
                return
            }
            let table = entry.table
            let row = table.rows[1]
            let cell = row.cells[2]
            let column = table.columns[2]
            let cellLength = (cell.text as NSString).length
            let caret = cell.sourceStart + max(cellLength / 2, 0)

            textView.setSelectedRange(NSRange(location: caret, length: 0))
            textView.resetTableCaretBlink()
            log("表格块=\(NSStringFromRange(entry.range)) 框架=(x=\(fmt(frame.minX)) y=\(fmt(frame.minY))"
                + " w=\(fmt(frame.width)) h=\(fmt(frame.height)))")
            log("第2行第3格：源码偏移=\(caret) 该格范围=\(NSStringFromRange(NSRange(location: cell.sourceStart, length: cellLength)))"
                + " 文本=《\(cell.text)》")
            if let rect = textView.tableCaretRect(at: caret) {
                log("caretRect=(x=\(fmt(rect.minX)) y=\(fmt(rect.minY)) w=\(fmt(rect.width)) h=\(fmt(rect.height)))")
            } else {
                log("caretRect=nil")
            }
            log("该列范围=[\(fmt(frame.minX + column.x)), \(fmt(frame.minX + column.x + column.width))]"
                + " 列宽=\(fmt(column.width))"
                + " 该行范围=[\(fmt(frame.minY + row.top)), \(fmt(frame.minY + row.top + row.height))]")
            log("insertionPointColor=\(textView.insertionPointColor == .clear ? "clear（自绘接管）" : "系统")"
                + " keyWindow=\(window.isKeyWindow)"
                + " 第一响应者=\(window.firstResponder === textView)"
                + " 自绘插入点=\(textView.tableCaretRect(at: caret) == nil ? "nil" : "有")")
            capture("wrapped-table-caret")

            // 选区跨两格。
            let second = row.cells[1]
            let selection = NSRange(
                location: second.sourceStart,
                length: cell.sourceStart + cellLength - second.sourceStart
            )
            textView.setSelectedRange(selection)
            textView.refreshTableCaretState()
            let rects = textView.tableSelectionRects(for: selection)
            log("跨格选区=\(NSStringFromRange(selection)) 矩形块数=\(rects.count) 底色=\(background())")
            for (index, rect) in rects.enumerated() {
                log("  选区块 \(index + 1)：x=\(fmt(rect.minX)) y=\(fmt(rect.minY))"
                    + " w=\(fmt(rect.width)) h=\(fmt(rect.height))")
            }
            capture("wrapped-table-selection")

            // 表格外的普通段落：证明普通段落没被影响。
            let text = textView.string as NSString
            let found = text.range(of: "上面那张")
            let plain = found.location == NSNotFound ? max(0, text.length - 2) : found.location
            let plainRange = NSRange(location: plain, length: min(8, text.length - plain))
            textView.setSelectedRange(plainRange)
            textView.refreshTableCaretState()
            log("表格外选区=\(NSStringFromRange(plainRange))"
                + " 自绘矩形=\(textView.tableSelectionDrawRects().count)"
                + " 底色=\(background())"
                + " insertionPointColor=\(textView.insertionPointColor == .clear ? "clear" : "系统")")
            capture("wrapped-table-plain")
    }

    /// 一段区间在容器坐标里的纵向高度（自检打印块高用）。    @MainActor
    private static func blockExtent(_ range: NSRange, manager: NSTextLayoutManager) -> CGFloat? {
        let document = manager.documentRange
        guard let start = manager.location(document.location, offsetBy: range.location),
              let end = manager.location(start, offsetBy: range.length),
              let textRange = NSTextRange(location: start, end: end) else { return nil }
        manager.ensureLayout(for: textRange)
        var top = CGFloat.greatestFiniteMagnitude
        var bottom = -CGFloat.greatestFiniteMagnitude
        manager.enumerateTextSegments(in: textRange, type: .standard, options: []) { _, frame, _, _ in
            top = min(top, frame.minY)
            bottom = max(bottom, frame.maxY)
            return true
        }
        guard bottom > top else { return nil }
        return bottom - top
    }

    /// `SILVICS_SELFTEST=wrapped-table-edge`：表格里的交互边缘（issue #79 P3）。
    ///
    /// 配 `SILVICS_SHOW=wrapped-table-demo` 启动。四步各拍一张，并把真值打到 stdout：
    /// 1. 双击网格里的英文词 → 打印选区区间与高亮块数 → `wrapped-table-double-click`；
    /// 2. 从第 1 格拖到第 3 格 → 打印选区与高亮块数 → `wrapped-table-drag`；
    /// 3. 复制跨格选区 → 打印剪贴板长度与前 60 字；
    /// 4. 在格子里按回车 / Tab → 打印正文长度与前 80 字（证明不崩）。
    ///
    /// 另先打一行组字判据的真值：`shouldRenderTableSource` 在「组字中」为 true、不在组字为 false。
    /// 真实组字（拼音串上屏前的标记）没法自动造，所以只打判据，不拿它冒充「真输入法跑过」。
    @MainActor
    private static func runWrappedTableEdgeSelfTest(after delay: TimeInterval = 2.8) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let textView = findEditorTextView(in: window.contentView!) else {
                print("[wrapped-table-edge] 找不到编辑区")
                fflush(stdout)
                return
            }
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(textView)
            textView.layoutSubtreeIfNeeded()

            // 走 stdout 不走 `DebugLog`：那个文件多份临时 App 共用，日志会与别人的 run 交错。
            func log(_ line: String) {
                print("[wrapped-table-edge] \(line)")
                fflush(stdout)
            }
            func fmt(_ value: CGFloat) -> String { String(format: "%.1f", value) }

            let scroll = textView.enclosingScrollView
            log("表格块=\(TableLayout.blocks(in: textView.string).count)"
                + " 自绘=\(textView.wrappedTables.count)"
                + " 正文列宽=\(Int(textView.columnTextWidth))"
                + " hasHorizontalScroller=\(scroll?.hasHorizontalScroller ?? false)"
                + " 窗口=\(Int(window.frame.width))x\(Int(window.frame.height))")

            // 组字判据的真值：不靠输入法本身。
            if let entry = textView.wrappedTables.first(where: { $0.table.columns.count >= 3 }),
               let row = entry.table.rows.dropFirst().first {
                let inside = NSRange(location: row.cells[0].sourceStart, length: 0)
                let marked = EditorTextView.shouldRenderTableSource(
                    block: entry.range, caret: inside, markedText: true
                )
                let idle = EditorTextView.shouldRenderTableSource(
                    block: entry.range, caret: inside, markedText: false
                )
                log("组字判据：组字中露源码=\(marked) 没组字=\(idle)"
                    + " （真组字没法自动造，这里只打纯函数真值）")
            }

            // ⓪ 先把多列表滚出来：8 列不撑开、12 列撑开（有横滚时再往右滚一下）。
            if let wide = textView.wrappedTables.first(where: { $0.table.columns.count >= 12 }),
               let wideFrame = textView.wrappedTableFrame(wide) {
                let narrow = textView.wrappedTables.first(where: { $0.table.columns.count == 8 })
                log("⓪ 多列兜底：8 列列宽=\(fmt(narrow?.table.columns.first?.width ?? -1))"
                    + "（> 最小 \(fmt(TableWrap.minColumnWidth))，没被压到下限）"
                    + " 12 列列宽=\(fmt(wide.table.columns.first?.width ?? -1))（= 最小列宽）"
                    + " 12 列总宽=\(fmt(wide.table.size.width))"
                    + " 正文列宽=\(Int(textView.columnTextWidth))"
                    + " 12 列表框架=(x=\(fmt(wideFrame.minX)) y=\(fmt(wideFrame.minY))"
                    + " w=\(fmt(wideFrame.width)))")
                if let clip = scroll?.contentView {
                    clip.scroll(to: NSPoint(x: 0, y: max(0, wideFrame.minY - 40)))
                    scroll?.reflectScrolledClipView(clip)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    capture("wrapped-table-12col")
                    let clip = scroll?.contentView
                    if let clip, let scroll, scroll.hasHorizontalScroller {
                        clip.scroll(to: NSPoint(x: clip.bounds.origin.x + 80, y: clip.bounds.origin.y))
                        scroll.reflectScrolledClipView(clip)
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        log("⓪ 横滚：hasHorizontalScroller=\(scroll?.hasHorizontalScroller ?? false)"
                            + " 滚到x=\(Int(scroll?.contentView.bounds.origin.x ?? 0))"
                            + " 右缘渐隐=\(textView.horizontalOverflowRect == nil ? "无" : "有")")
                        capture("wrapped-table-hscroll")
                        // 回到顶部，后续步骤的坐标与截图才跟单测一致。
                        if let clip = scroll?.contentView, let scroll {
                            clip.scroll(to: NSPoint(x: 0, y: 0))
                            scroll.reflectScrolledClipView(clip)
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { runEdgeSteps() }
                    }
                }
                return
            }
            runEdgeSteps()

            /// ①–④ 四条交互（双击 / 拖选 / 复制 / 回车 Tab）。
            @MainActor func runEdgeSteps() {
            func point(in cell: WrappedCell, table: WrappedTable, frame: NSRect,
                       row: WrappedRow, columnIndex: Int, offsetInCell: Int) -> NSPoint {
                let column = table.columns[columnIndex]
                let prefix = (cell.text as NSString).substring(
                    with: NSRange(location: 0, length: min(offsetInCell, (cell.text as NSString).length))
                )
                return NSPoint(
                    x: frame.minX + column.x + TableWrap.cellPaddingX
                        + TableWrap.measure(prefix, font: table.font),
                    y: frame.minY + row.top + TableWrap.cellPaddingY + table.lineHeight * 0.5
                )
            }

            func mouse(_ type: NSEvent.EventType, at point: NSPoint, clicks: Int = 1) -> NSEvent? {
                NSEvent.mouseEvent(
                    with: type, location: textView.convert(point, to: nil),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil,
                    eventNumber: 1, clickCount: clicks, pressure: 1
                )
            }

            // ① 双击网格里的英文词：找一格含 "wrapped table" 的单元格。
            guard let target = textView.wrappedTables.first(where: { entry in
                entry.table.rows.contains { row in row.cells.contains { $0.text.contains("wrapped table") } }
            }), let frame = textView.wrappedTableFrame(target) else {
                log("演示正文里没有含「wrapped table」的格子（先跑 SILVICS_SHOW=wrapped-table-demo）")
                return
            }
            let table = target.table
            guard let rowIndex = table.rows.firstIndex(where: { $0.cells.contains { $0.text.contains("wrapped table") } }),
                  let columnIndex = table.rows[rowIndex].cells.firstIndex(where: { $0.text.contains("wrapped table") }
                  ) else {
                log("找不到那一格")
                return
            }
            let cell = table.rows[rowIndex].cells[columnIndex]
            let wordOffset = (cell.text as NSString).range(of: "table").location
            guard wordOffset != NSNotFound else {
                log("那一格里没有「table」")
                return
            }
            let wordPoint = point(in: cell, table: table, frame: frame,
                                  row: table.rows[rowIndex], columnIndex: columnIndex,
                                  offsetInCell: wordOffset + 2)
            if let event = mouse(.leftMouseDown, at: wordPoint, clicks: 2) {
                textView.mouseDown(with: event)
            }
            let doubleSelection = textView.selectedRange()
            log("① 双击选词：选区=\(NSStringFromRange(doubleSelection))"
                + " 文本=《\((textView.string as NSString).substring(with: doubleSelection))》"
                + " 高亮块数=\(textView.tableSelectionRects(for: doubleSelection).count)"
                + " 该格源码=\(NSStringFromRange(NSRange(location: cell.sourceStart, length: (cell.text as NSString).length)))")
            capture("wrapped-table-double-click")

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                // ② 从第 1 格拖到第 3 格（同一行）。
                guard let row = table.rows.dropFirst().first, table.columns.count >= 3,
                      row.cells.count >= 3 else {
                    log("没有可拖的表行")
                    return
                }
                let start = point(in: row.cells[0], table: table, frame: frame,
                                  row: row, columnIndex: 0, offsetInCell: 0)
                let endPoint = point(in: row.cells[2], table: table, frame: frame,
                                     row: row, columnIndex: 2, offsetInCell: 2)
                if let down = mouse(.leftMouseDown, at: start),
                   let drag = mouse(.leftMouseDragged, at: endPoint) {
                    textView.mouseDown(with: down)
                    textView.mouseDragged(with: drag)
                }
                let dragged = textView.selectedRange()
                let dragRects = textView.tableSelectionRects(for: dragged)
                log("② 拖选跨格：选区=\(NSStringFromRange(dragged)) 长度=\(dragged.length)"
                    + " 高亮块数=\(dragRects.count)"
                    + " 首块=(x=\(fmt(dragRects.first?.minX ?? -1)) y=\(fmt(dragRects.first?.minY ?? -1)))"
                    + " 选区含换行=\((textView.string as NSString).substring(with: dragged).contains("\n"))"
                    + " 选区文本=《\((textView.string as NSString).substring(with: dragged))》")

                // ③ 复制：剪贴板里应是源码。
                textView.copy(nil)
                let copied = NSPasteboard.general.string(forType: .string) ?? ""
                log("③ 复制：剪贴板长度=\((copied as NSString).length)"
                    + " 含 pipe=\(copied.contains("|"))"
                    + " 前60字=《\((copied as NSString).substring(to: min(60, (copied as NSString).length)))》")
                capture("wrapped-table-drag")

                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    // ④ 在格子里按回车 / Tab：走真实 keyDown → 命令链路。
                    let before = (textView.string as NSString).length
                    var caretRow = table.rows.dropFirst().first
                    if let entry = textView.wrappedTables.first(where: { $0.range == target.range }),
                       let alive = entry.table.rows.dropFirst().first {
                        caretRow = alive
                    }
                    let caret = (caretRow?.cells.first?.sourceStart ?? 0) + 1
                    textView.setSelectedRange(NSRange(location: min(caret, max(before - 1, 0)), length: 0))
                    for (name, characters, keyCode) in [("回车", "\r", UInt16(36)), ("Tab", "\t", UInt16(48))] {
                        guard let event = NSEvent.keyEvent(
                            with: .keyDown, location: .zero, modifierFlags: [],
                            timestamp: ProcessInfo.processInfo.systemUptime,
                            windowNumber: window.windowNumber, context: nil,
                            characters: characters, charactersIgnoringModifiers: characters,
                            isARepeat: false, keyCode: keyCode
                        ) else { continue }
                        textView.keyDown(with: event)
                        let text = textView.string as NSString
                        let head = text.substring(to: min(80, text.length))
                        log("④ 按\(name)：正文长度=\(text.length)（按前 \(before)）"
                            + " 选区=\(NSStringFromRange(textView.selectedRange()))"
                            + " 前80字=《\(head.replacingOccurrences(of: "\\n", with: "⏎"))》")
                    }
                    fflush(stdout)
                }
            }
            }
        }
    }

    /// `SILVICS_SELFTEST=wide-table`：量宽表格撑开的列宽与横向滚动（issue #78）。
    ///
    /// 配 `SILVICS_SHOW=wide-table-demo` 启动。打印七样真值：文字宽 / 表格自然宽 / 容器宽 /
    /// textView frame 宽 / hasHorizontalScroller / 第一行最后一根 pipe 的 x / 窗口宽。
    /// 然后拍两张：初始态，以及把 clipView 往右滚 200 pt 之后 —— 后者用来证明右侧内容
    /// 真的看得到，不是被裁掉了。
    ///
    /// 判据：文字宽 = min(表格自然宽, 34 em × 2.5)、横滚开、末 pipe 的 x 落在 frame 内、
    /// 且大于可见宽（不滚就看不到，才有横滚的意义）。
    @MainActor
    private static func runWideTableSelfTest(after delay: TimeInterval = 2.8) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let textView = findEditorTextView(in: window.contentView!),
                  let scrollView = textView.enclosingScrollView else {
                print("[wide-table] 找不到编辑区或滚动视图")
                fflush(stdout)
                return
            }

            @MainActor func report(_ label: String) {
                let text = textView.string
                let natural = TableLayout.widestTableWidth(in: text)
                let containerWidth = textView.textContainer?.containerSize.width ?? 0
                let clip = scrollView.contentView.bounds.width
                var pipeX: CGFloat = -1
                if let pipe = TableLayout.blocks(in: text).first?.rows.first?.pipes.last,
                   let x = textView.xPosition(ofCharacterAt: pipe.location) {
                    pipeX = x
                }
                // 走 stdout 不走 `DebugLog`：那个文件多份临时 App 共用，日志会与别人的 run 交错。
                print("[wide-table] \(label) 文字宽=\(Int(textView.columnTextWidth))"
                    + " 表格自然宽=\(Int(natural)) 容器宽=\(Int(containerWidth))"
                    + " frame宽=\(Int(textView.frame.width)) 可见宽=\(Int(clip))"
                    + " hasHorizontalScroller=\(scrollView.hasHorizontalScroller)"
                    + " 末pipe_x=\(String(format: "%.1f", pipeX))"
                    + " 滚到x=\(Int(scrollView.contentView.bounds.origin.x))"
                    + " 窗口宽=\(Int(window.frame.width)) 窗口高=\(Int(window.frame.height))")
                fflush(stdout)
            }

            report("初始")
            capture("wide-table")

            // 横向滚 200 pt：右侧内容真能看见，不靠“内容本来就在可见区内”蒙过去。
            let clip = scrollView.contentView
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x + 200, y: clip.bounds.origin.y))
            scrollView.reflectScrolledClipView(clip)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                report("横滚200pt")
                capture("wide-table-scrolled")
                // `SILVICS_SCROLL_TO_END=1`：再滚到最右拍一张。
                // 极端单元格取证用：列宽被硬上限夹住时，滚到头也还有内容看不全。
                guard ProcessInfo.processInfo.environment["SILVICS_SCROLL_TO_END"] == "1" else { return }
                let maxX = max(0, textView.frame.width - clip.bounds.width)
                clip.scroll(to: NSPoint(x: maxX, y: clip.bounds.origin.y))
                scrollView.reflectScrolledClipView(clip)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    report("滚到最右")
                    capture("wide-table-end")
                }
            }
        }
    }

    /// `SILVICS_SELFTEST=convert`：把光标放进第一条提及，合成一次 `⌘⇧K`。
    ///
    /// 走的是真实的 `keyDown` → `shouldChangeText` → 正文改写 → 防抖保存链路，
    /// 只是绕开系统键盘事件（自动化按键要「辅助功能」授权）。
    @MainActor
    private static func runConvertSelfTest(_ app: AppState) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let textView = findTextView(in: window.contentView!) else {
                print("[selftest] 找不到编辑区")
                return
            }
            guard let mention = app.mentions.first else {
                print("[selftest] 当前笔记没有提及")
                return
            }
            let caret = mention.location + 1
            window.makeFirstResponder(textView)
            textView.setSelectedRange(NSRange(location: caret, length: 0))
            guard let event = NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: [.command, .shift],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                characters: "K",
                charactersIgnoringModifiers: "k",
                isARepeat: false,
                keyCode: 40
            ) else { return }
            textView.keyDown(with: event)
            print("[selftest] 已在 caret=\(caret) 发送 ⌘⇧K，目标《\(mention.targetTitle)》")
        }
    }

    /// `SILVICS_SELFTEST=wiki-create`：输入 `[[123`，拍补全浮层（issue #90 / #92）。
    ///
    /// 走真链路：`insertText` → `textDidChange` → `refreshCompletionIfNeeded`。
    /// 图存成 `<SILVICS_CAPTURE 前缀>-<tag>.png`。
    /// - `SILVICS_WIKI_CREATE_ROW=task|note`：插入点放待办行（`- [ ] `）还是普通段落。默认 `task`。
    /// - `SILVICS_WIKI_CREATE_QUERY` 换查询文字（默认 `123`）。
    /// - `SILVICS_WIKI_CREATE_ACTION=show|confirm|cancel`：只拍浮层（默认）/ 回车选中第 0 条
    ///   再在面板里回车建出来 / 回车选中第 0 条再按 Esc 取消。
    @MainActor
    private static func runWikiCreateSelfTest(_ app: AppState) {
        guard demoWritesAllowed(app) else { return }
        let env = ProcessInfo.processInfo.environment
        let query = env["SILVICS_WIKI_CREATE_QUERY"] ?? "123"
        let row = (env["SILVICS_WIKI_CREATE_ROW"] ?? "task").lowercased() == "note" ? "note" : "task"
        let action = (env["SILVICS_WIKI_CREATE_ACTION"] ?? "show").lowercased()
        let tag = action == "show" ? "wiki-create-\(row)" : "wiki-create-\(row)-\(action)"
        guard let note = app.createNote(title: "补全浮层演示") else {
            print("[\(tag)] 演示笔记没建出来")
            return
        }
        app.select(note.id)
        app.bodyDidChange(row == "task" ? "- [ ] " : "今天读 ")
        app.flushPendingSave()

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let editor = findEditorTextView(in: window.contentView!) else {
                print("[\(tag)] 找不到编辑区")
                return
            }
            /// 真按键：投进窗口事件链，不直接调 `insertNewline`。
            func press(_ characters: String, keyCode: UInt16, in target: NSWindow) {
                guard let event = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: target.windowNumber, context: nil,
                    characters: characters, charactersIgnoringModifiers: characters,
                    isARepeat: false, keyCode: keyCode
                ) else { return }
                target.sendEvent(event)
            }

            window.makeFirstResponder(editor)
            let end = (editor.string as NSString).length
            editor.setSelectedRange(NSRange(location: end, length: 0))
            editor.insertText("[[\(query)", replacementRange: editor.selectedRange())
            print("[\(tag)] 已输入 [[\(query)，正文=\(tail(editor.string, 20))")
            try? await Task.sleep(nanoseconds: 1_500_000_000)

            if action != "show" {
                press("\r", keyCode: 36, in: window)   // 补全：选中第 0 条 → 新建面板
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if let sheet = window.attachedSheet {
                    if action == "confirm" {
                        press("\r", keyCode: 36, in: sheet)    // 面板里回车 → 建出来并写回正文
                    } else {
                        press("\u{1b}", keyCode: 53, in: sheet) // 面板里 Esc → 只补成悬空引用
                    }
                } else {
                    print("[\(tag)] 没等到新建面板")
                }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                print("[\(tag)] 正文=\(tail(editor.string, 24))")
            }

            capture(tag)
        }
    }

    /// `SILVICS_SELFTEST=link`：⌘K 一条分支走一次真链路，走完存一张图（issue #58 R1）。
    ///
    /// 链路是 `keyDown` → `shouldChangeText` → `replaceCharacters` → `didChangeText`，
    /// 剪贴板用真的 `NSPasteboard`（真人也是先复制再按 ⌘K）。
    ///
    /// `SILVICS_LINK_CASE=a|b|c` 选分支；一次进程只跑一条，三张图互不干扰：
    /// - `a`：有选区 + 剪贴板是地址；
    /// - `b`：有选区 + 剪贴板不是地址；
    /// - `c`：没选区 + 地址。
    ///
    /// 图存成 `<SILVICS_CAPTURE 前缀>-link-a/-link-b/-link-c.png`。`SILVICS_LINK_URL` 可换地址。
    @MainActor
    private static func runLinkInsertSelfTest(_ app: AppState, after delay: TimeInterval = 2.5) {
        @MainActor func log(_ line: String) { DebugLog.write("[link] \(line)") }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let editor = findEditorTextView(in: window.contentView!) else {
                log("找不到编辑区")
                return
            }
            let env = ProcessInfo.processInfo.environment
            let tag = (env["SILVICS_LINK_CASE"] ?? "a").lowercased()
            let url = env["SILVICS_LINK_URL"] ?? "https://example.com/spaced-repetition"
            window.makeFirstResponder(editor)

            let board = NSPasteboard.general
            board.clearContents()
            board.setString(tag == "b" ? "随手复制的正文，不是地址" : url, forType: .string)

            let ns = editor.string as NSString
            if tag == "c" {
                // 没选区：光标停在末行行尾。
                let tail = ns.range(of: "光标停在方括号里。")
                let caret = tail.location == NSNotFound ? ns.length : tail.location + tail.length
                editor.setSelectedRange(NSRange(location: caret, length: 0))
            } else {
                let needle = tag == "b" ? "括号" : "间隔"
                let range = ns.range(of: needle)
                guard range.location != NSNotFound else {
                    log("找不到「\(needle)」")
                    return
                }
                editor.setSelectedRange(range)
            }

            guard let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.command],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil,
                characters: "k", charactersIgnoringModifiers: "k",
                isARepeat: false, keyCode: 40
            ) else {
                log("合成 ⌘K 失败")
                return
            }
            editor.keyDown(with: event)

            let after = editor.string as NSString
            let selection = editor.selectedRange()
            let from = max(0, selection.location - 10)
            let context = after.substring(with: NSRange(location: from, length: min(50, after.length - from)))
            log("\(tag) 选区=\(NSStringFromRange(selection)) 字数=\(after.length)"
                + " 下一字=\(selection.location < after.length ? after.substring(with: NSRange(location: selection.location, length: 1)) : "文末")"
                + " 上下文=\(context.debugDescription)")

            // 等一拍：让重排把「光标段落露源码」画完再截。
            try? await Task.sleep(nanoseconds: 400_000_000)
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(editor)
            // 插入点有闪烁相位，截图可能正好碰上「灭」。挪开一格再挪回来会让它从「亮」重新开始。
            if selection.length == 0, selection.location > 0 {
                editor.setSelectedRange(NSRange(location: selection.location - 1, length: 0))
                editor.setSelectedRange(selection)
            }
            try? await Task.sleep(nanoseconds: 120_000_000)
            capture("link-\(tag)")
        }
    }

    /// `SILVICS_SELFTEST=issue102-paste-link`：粘贴单条网址 → Markdown 链接（issue #102 第 8 条）。
    ///
    /// 七态各出一张图（`<SILVICS_CAPTURE 前缀>-<状态>.png`）：
    /// - `initial`：刚粘贴完，空方括号 + 光标在括号之间；标题桩故意慢，截「还没补」；
    /// - `titled`：标题回来，方括号填上；
    /// - `missing`：网页没有标题 / 抓取失败，方括号留空；
    /// - `selected`：有选区，选中文字当标题，光标在整条链接末尾；
    /// - `override`：粘贴后先手打标题，晚到的标题不许盖；
    /// - `undo`：标题补完按一次 ⌘Z，正文回到粘贴之前；
    /// - `code`：围栏代码块里粘贴原样落进去（转换让路给原生粘贴）。
    ///
    /// 标题一律走进程内桩（`coordinator.pageTitle`），取证进程不发真实网络请求。
    @MainActor
    private static func runPasteLinkSelfTest(_ app: AppState, after delay: TimeInterval = 2.5) {
        @MainActor func log(_ line: String) {
            print("[paste-link] \(line)")
            fflush(stdout)
        }
        @MainActor func clip(_ text: String, around selection: NSRange) -> String {
            let ns = text as NSString
            let from = max(0, selection.location - 14)
            let length = max(0, min(64, ns.length - from))
            guard length > 0 else { return "" }
            return ns.substring(with: NSRange(location: from, length: length))
                .replacingOccurrences(of: "\n", with: "⏎")
        }
        let state = (ProcessInfo.processInfo.environment["SILVICS_PASTE_STATE"] ?? "initial").lowercased()
        let url = ProcessInfo.processInfo.environment["SILVICS_PASTE_URL"]
            ?? "https://example.com/spaced-repetition"

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let editor = findEditorTextView(in: window.contentView!),
                  let coordinator = editor.delegate as? NoteEditorView.Coordinator else {
                log("找不到编辑区")
                return
            }
            let before = editor.string
            let ns = before as NSString
            window.makeFirstResponder(editor)

            let board = NSPasteboard.general
            board.clearContents()
            board.setString(url, forType: .string)

            switch state {
            case "initial", "code":
                // 慢桩：截「还没补」这一刻。
                coordinator.pageTitle = { _ in
                    try? await Task.sleep(nanoseconds: 6_000_000_000)
                    return "不该出现的标题"
                }
            case "missing":
                coordinator.pageTitle = { _ in nil }
            case "override":
                coordinator.pageTitle = { _ in
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    return "自动补的标题"
                }
            default:
                coordinator.pageTitle = { _ in "间隔重复：为什么分散练习更有效" }
            }

            // 落点：按内容找锚点，不写死偏移。
            if state == "selected" {
                let range = ns.range(of: "间隔")
                guard range.location != NSNotFound else { log("找不到「间隔」"); return }
                editor.setSelectedRange(range)
                coordinator.pageTitle = nil   // 有选区不抓标题
            } else if state == "code" {
                let line = ns.range(of: "let url = ")
                guard line.location != NSNotFound else { log("找不到代码行"); return }
                // 光标落在引号之间：粘贴后是不带方括号的原样地址。
                editor.setSelectedRange(NSRange(location: line.location + line.length + 1, length: 0))
            } else {
                let line = ns.range(of: "一对空方括号")
                guard line.location != NSNotFound else { log("找不到乙行"); return }
                editor.setSelectedRange(NSRange(location: line.location + line.length, length: 0))
            }
            log("\(state) 粘贴前选区=\(NSStringFromRange(editor.selectedRange())) 字数=\(ns.length)")

            NSApp.sendAction(Selector(("paste:")), to: editor, from: nil)
            log("\(state) 粘贴后选区=\(NSStringFromRange(editor.selectedRange()))"
                + " 片段=\(clip(editor.string, around: editor.selectedRange()))")

            if state == "override" {
                // 真键入：与用户自己在方括号里打标题同一条链路。
                editor.insertText("手写标题", replacementRange: editor.selectedRange())
                log("\(state) 手打标题后 片段=\(clip(editor.string, around: editor.selectedRange()))")
            }

            let wait: UInt64 = state == "initial" ? 600_000_000 : 900_000_000
            try? await Task.sleep(nanoseconds: wait)

            if state == "undo" {
                NSApp.sendAction(#selector(EditorTextView.undo(_:)), to: editor, from: nil)
                log("\(state) ⌘Z 后 正文恢复=\(editor.string == before)"
                    + " canUndo=\(editor.canUndoAction?() ?? false)")
            }
            log("\(state) 收尾 片段=\(clip(editor.string, around: editor.selectedRange()))"
                + " canUndo=\(editor.canUndoAction?() ?? false)")

            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(editor)
            // 「标题补上」「手改标题」两态把光标挪到文末：那一行按渲染态显示，图上看到的是真的链接。
            // 其余状态留着粘贴后的光标：光标所在段落露源码，图上能直接看到 `[](地址)` / `[文字](地址)`。
            if state == "titled" || state == "override" {
                let end = (editor.string as NSString).length
                editor.setSelectedRange(NSRange(location: end, length: 0))
                editor.scrollRangeToVisible(NSRange(location: end, length: 0))
            }
            let selection = editor.selectedRange()
            if selection.length == 0, selection.location > 0 {
                // 插入点闪烁相位：挪开一格再挪回来，截图里光标是亮的。
                editor.setSelectedRange(NSRange(location: selection.location - 1, length: 0))
                editor.setSelectedRange(selection)
            }
            try? await Task.sleep(nanoseconds: 150_000_000)
            capture("paste-link-\(state)")
            if ProcessInfo.processInfo.environment["SILVICS_QUIT_AFTER_SELFTEST"] == "1" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApp.terminate(nil) }
            }
        }
    }

    /// `SILVICS_SELFTEST=prefix-edit`：折叠前缀（`- [ ] ` / `## ` / `> `）的插入点吸附与整段删除（issue #61）。
    ///
    /// 三条一次跑完，每条存一张图（`<SILVICS_CAPTURE 前缀>-<名字>.png`）：
    /// 1. `-click`：按落点算法点在 `- [ ] ` 内部，插入点应归到正文起点（`待` 字前）；
    /// 2. `-type`：接着敲一个字，待办复选框必须还在，字加在正文里；
    /// 3. `-backspace`：回到正文起点按退格，整段前缀消失、正文留下。
    ///
    /// 配 `SILVICS_SHOW=lists`（有 `- [ ] ` 演示行）；`SILVICS_PREFIX_ANCHOR` 换目标行，按内容找、不写死偏移。
    ///
    /// 点按不走 `mouseDown(with:)`：它进去的是「等 mouseUp」的跟踪循环，
    /// 这里没有真的抬起事件，会把主线程卡住。落点（`characterIndexForInsertion`）与
    /// 写选区（`setSelectedRange`）两段都是真实代码，缺的只有跟踪循环本身。
    @MainActor
    private static func runPrefixEditSelfTest(_ app: AppState, after delay: TimeInterval = 2.5) {
        @MainActor func log(_ line: String) { DebugLog.write("[prefix] \(line)") }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let editor = findEditorTextView(in: window.contentView!) else {
                log("找不到编辑区")
                return
            }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(editor)

            let anchor = ProcessInfo.processInfo.environment["SILVICS_PREFIX_ANCHOR"] ?? "- [ ] 待办复选框"
            guard let marker = prefixMarker(anchoredOn: anchor, in: editor.string) else {
                log("正文里没有「\(anchor)」这一行，先跑 SILVICS_SHOW=lists")
                return
            }
            let bodyStart = marker.markerRange.location + marker.markerRange.length

            // ① 点在标记内部：插入点应归到正文起点，正文一个字不改。
            let rawIndex = clickInsidePrefix(marker, in: editor, window: window)
            let landed = editor.selectedRange().location
            log("① 落点算法给的 index=\(rawIndex) 吸附后 caret=\(landed) 正文起点=\(bodyStart)"
                + " 前缀=\(NSStringFromRange(marker.markerRange))")
            await settleCaret(in: editor, at: landed)
            capture("prefix-edit-click")

            // ② 敲一个字：字要加在正文起点，待办复选框还在。
            // 判据按「段落起点还认不认得出列表」写，不按锚点文字：字就插在锚点前面，文字已经变了。
            editor.insertText("乙", replacementRange: NSRange(location: NSNotFound, length: 0))
            try? await Task.sleep(nanoseconds: 400_000_000)
            let typed = editor.string
            let stillTodo = MarkdownStyler.listMarkers(in: typed).contains {
                $0.markerRange.location == marker.markerRange.location && $0.isTodo
            }
            log("② 敲字后 caret=\(editor.selectedRange().location) 仍是待办=\(stillTodo)"
                + " 行=\(lineText(at: marker.markerRange.location, in: typed).debugDescription)")
            capture("prefix-edit-type")

            // ③ 回正文起点退格：整段前缀消失，正文留在原地。
            _ = clickInsidePrefix(marker, in: editor, window: window)
            let beforeBackspace = editor.selectedRange().location
            editor.deleteBackward(nil)
            try? await Task.sleep(nanoseconds: 400_000_000)
            let trimmed = editor.string
            let stillList = MarkdownStyler.listMarkers(in: trimmed).contains {
                $0.markerRange.location == marker.markerRange.location
            }
            log("③ 退格前 caret=\(beforeBackspace) 退格后 caret=\(editor.selectedRange().location)"
                + " 还认这一行为列表=\(stillList)"
                + " 行=\(lineText(at: marker.markerRange.location, in: trimmed).debugDescription)")
            capture("prefix-edit-backspace")

            // 演示笔记被改过：落库，别把编辑中的状态留成未保存。
            app.bodyDidChange(editor.string)
            app.flushPendingSave()
        }
    }

    /// 找锚点所在行的列表标记。锚点按内容找，不写死偏移。
    @MainActor
    private static func prefixMarker(anchoredOn anchor: String, in text: String) -> ListMarker? {
        let ns = text as NSString
        let found = ns.range(of: anchor)
        guard found.location != NSNotFound else { return nil }
        let paragraph = ns.paragraphRange(for: NSRange(location: found.location, length: 0))
        return MarkdownStyler.listMarkers(in: text).first { $0.markerRange.location == paragraph.location }
    }

    /// 照着前缀中段落一次点：落点用 `characterIndexForInsertion`，写选区用 `setSelectedRange`。
    ///
    /// 返回落点算法给出的原始 index（吸附前），用来在报告里对照「改了没改」。
    ///
    /// y 用**正文起点**那个字符量：前缀字符被压到 0.1 pt，量出来的字框落不到行中线上，
    /// 会把点按算到上一行去。x 取正文左缘以左 1 pt，那正是被压宽的标记所占的位置。
    @MainActor
    @discardableResult
    private static func clickInsidePrefix(
        _ marker: ListMarker, in editor: EditorTextView, window: NSWindow
    ) -> Int {
        let ns = editor.string as NSString
        let bodyStart = marker.markerRange.location + marker.markerRange.length
        let probe = min(max(0, bodyStart), max(0, ns.length - 1))
        let screen = editor.firstRect(forCharacterRange: NSRange(location: probe, length: 1), actualRange: nil)
        let inWindow = window.convertPoint(fromScreen: NSPoint(x: screen.midX, y: screen.midY))
        let inView = editor.convert(inWindow, from: nil)
        let point = NSPoint(x: editor.textContainerOrigin.x + 1, y: inView.y)
        let index = editor.characterIndexForInsertion(at: point)
        let clamped = min(index, ns.length)
        editor.setSelectedRange(NSRange(location: clamped, length: 0))
        return index
    }

    /// 插入点有闪烁相位，截图可能正好碰上「灭」：挪一格再挪回来，让它重新从「亮」开始。
    @MainActor
    private static func settleCaret(in editor: EditorTextView, at location: Int) async {
        let length = (editor.string as NSString).length
        if location < length {
            editor.setSelectedRange(NSRange(location: location + 1, length: 0))
        }
        editor.setSelectedRange(NSRange(location: min(location, length), length: 0))
        try? await Task.sleep(nanoseconds: 150_000_000)
    }

    // MARK: - issue #66：Tab 缩进与折叠前缀后的方向键

    /// `SILVICS_SELFTEST=keys`：Tab / Shift+Tab 的行级缩进，以及插入点停在前缀末尾时的方向键
    /// （issue #66 第 2 条：「按 tab 没有缩进」「前缀后的光标按右键不动」）。
    ///
    /// 配 `SILVICS_SHOW=lists`（列表 / 待办 / 有序 / 引用 / 标题 / 普通段落）或
    /// `SILVICS_SHOW=fence-demo`（围栏代码块）。**行按内容锚点找，不写死偏移**；
    /// 找不到锚点的那一步就跳过，所以同一段 drill 能跑不同的演示笔记。
    ///
    /// 两段都走真 `keyDown`（自动化按键要「辅助功能」授权，这里只绕开系统键盘）：
    /// 1. `tab`：每种行把插入点放到正文起点 → Tab → 打印行文本 / 插入点 / 长度差，
    ///    再 Shift+Tab 打回原样；多行选区一遍。
    /// 2. `arrow`：正文起点按 → / ⇧→ / ⌘→ / ⌥→ / ← / Home / End / ↑ / ↓，打印插入点与选区。
    ///
    /// 破坏性的两步（正文起点退格、前向删除）放最后：它们改掉那一行，放前面会把后续步骤的锚点弄没。
    @MainActor
    private static func runKeySelfTest(_ app: AppState, after delay: TimeInterval = 2.5) {
        @MainActor func log(_ line: String) {
            // 走 stdout 不走 `DebugLog`：那个文件是多份临时 App 共用，日志会与别人的 run 交错。
            print("[keys] \(line)")
            fflush(stdout)
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let editor = findEditorTextView(in: window.contentView!) else {
                log("找不到编辑区")
                return
            }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(editor)
            let original = editor.string
            log("起点 长度=\((original as NSString).length) 行数=\(original.split(separator: "\n").count)")

            // ①–⑦ 单行缩进：每种块一行，缩进后立刻 Shift+Tab 打回。
            let indents: [(name: String, anchor: String, expected: String)] = [
                ("待办", "- [ ] 待办列表项", "  - [ ] 待办列表项"),
                ("无序", "- 无序列表项", "  - 无序列表项"),
                ("有序", "1. 有序列表项", "  1. 有序列表项"),
                ("标题", "## 标题行", "  ## 标题行"),
                ("引用", "> 引用行", "  > 引用行"),
                ("普通段落", "普通段落行", "  普通段落行"),
            ]
            for (index, step) in indents.enumerated() {
                let tag = "\(index + 1)-\(step.name)"
                // 每一步都从同一份正文起步：上一步没复原（Tab 打进去的字退不掉）也不会连累后面的锚点。
                await resetBody(original, in: editor)
                guard let line = lineStart(anchoredOn: step.anchor, in: editor.string) else { continue }
                let before = editor.string
                let start = bodyStart(ofLineAt: line, in: before)
                await placeCaret(in: editor, at: start, then: window)
                await settleCaret(in: editor, at: start)
                capture("keys-tab-\(index + 1)-before")
                press(keyTab, in: editor)
                await settle(editor)
                let afterIndent = editor.string
                let nowLine = lineText(at: line, in: afterIndent)
                log("\(tag) Tab 前 行=\(lineText(at: line, in: before).debugDescription) caret=\(bodyStart(ofLineAt: line, in: before))")
                log("\(tag) Tab 后 行=\(nowLine.debugDescription) caret=\(editor.selectedRange().location)"
                    + " 长度差=\(signed((afterIndent as NSString).length - (before as NSString).length))"
                    + " 判定=\(verdict(nowLine.hasPrefix(step.expected)))")
                await settleCaret(in: editor, at: editor.selectedRange().location)
                capture("keys-tab-\(index + 1)-after")
                // 再按一次 Tab：第 3 级 / 每种块的上限。
                press(keyTab, in: editor)
                await settle(editor)
                let twice = editor.string
                log("\(tag) 再 Tab 行=\(lineText(at: line, in: twice).debugDescription)"
                    + " 长度差=\(signed((twice as NSString).length - (afterIndent as NSString).length))")
                // Shift+Tab 打回原样：按了几次 Tab 就按几次。
                press(keyBackTab, in: editor)
                await settle(editor)
                press(keyBackTab, in: editor)
                await settle(editor)
                let restored = editor.string
                log("\(tag) 两次 ⇧Tab 行=\(lineText(at: line, in: restored).debugDescription)"
                    + " 复原=\(verdict(restored == before))")
            }

            // ⑥ 多行选区：两行一起缩进，选区范围保持。
            await resetBody(original, in: editor)
            log("多行 当前正文长度=\((editor.string as NSString).length) 行1锚点=\(String(describing: lineStart(anchoredOn: "- 无序列表项", in: editor.string))) 行2锚点=\(String(describing: lineStart(anchoredOn: "1. 有序列表项", in: editor.string)))")
            if let first = lineStart(anchoredOn: "- 无序列表项", in: editor.string),
               let second = lineStart(anchoredOn: "1. 有序列表项", in: editor.string) {
                let before = editor.string
                let ns = before as NSString
                let secondEnd = ns.paragraphRange(for: NSRange(location: second, length: 0))
                var selection = NSRange(location: first, length: secondEnd.location + secondEnd.length - first)
                while selection.length > 0, ns.character(at: selection.location + selection.length - 1) == 0x0A {
                    selection.length -= 1
                }
                editor.setSelectedRange(selection)
                await settle(editor)
                let selectionBefore = editor.selectedRange()
                press(keyTab, in: editor)
                await settle(editor)
                let after = editor.string
                let selectionAfter = editor.selectedRange()
                log("多行 Tab 前 选区=\(NSStringFromRange(selectionBefore))"
                    + " 行1=\(lineText(at: first, in: before).debugDescription)"
                    + " 行2=\(lineText(at: second, in: before).debugDescription)")
                log("多行 Tab 后 选区=\(NSStringFromRange(selectionAfter))"
                    + " 长度差=\(signed((after as NSString).length - (before as NSString).length))"
                    + " 行1=\(lineText(at: first, in: after).debugDescription)"
                    + " 行2=\(lineText(at: second + 2, in: after).debugDescription)")
                capture("keys-tab-multiline")
                press(keyBackTab, in: editor)
                await settle(editor)
                log("多行 ⇧Tab 复原=\(verdict(editor.string == before))")
            }

            // ⑧ 围栏代码块内：不缩行进（会改代码层级），只在插入点补 2 个空格。
            await resetBody(original, in: editor)
            if let code = lineStart(anchoredOn: "let a = 1", in: editor.string) {
                let before = editor.string
                let ns = before as NSString
                let paragraph = ns.paragraphRange(for: NSRange(location: code, length: 0))
                var end = paragraph.location + paragraph.length
                while end > paragraph.location, ns.character(at: end - 1) == 0x0A { end -= 1 }
                await placeCaret(in: editor, at: end, then: window)
                press(keyTab, in: editor)
                await settle(editor)
                let after = editor.string
                log("围栏内 Tab 前 行=\(lineText(at: code, in: before).debugDescription) caret=\(end)")
                log("围栏内 Tab 后 行=\(lineText(at: code, in: after).debugDescription)"
                    + " caret=\(editor.selectedRange().location)"
                    + " 长度差=\(signed((after as NSString).length - (before as NSString).length))")
                capture("keys-tab-code")
                press(keyBackTab, in: editor)
                await settle(editor)
                log("围栏内 ⇧Tab 复原=\(verdict(editor.string == before))")
            }

            // ⑨ 方向键：插入点停在前缀末尾（正文起点）时能不能进正文。
            await resetBody(original, in: editor)
            let arrowAnchor = ProcessInfo.processInfo.environment["SILVICS_KEY_ANCHOR"] ?? "- [ ] 待办列表项"
            if let line = lineStart(anchoredOn: arrowAnchor, in: editor.string) {
                let text = editor.string
                let start = bodyStart(ofLineAt: line, in: text)
                let ns = text as NSString
                let paragraph = ns.paragraphRange(for: NSRange(location: line, length: 0))
                var lineEnd = paragraph.location + paragraph.length
                while lineEnd > paragraph.location, ns.character(at: lineEnd - 1) == 0x0A { lineEnd -= 1 }
                let arrows: [(name: String, key: SyntheticKey, expected: String)] = [
                    ("→", keyRight, "caret=\(start + 1)"),
                    ("⇧→", keyShiftRight, "选区=\(NSStringFromRange(NSRange(location: start, length: 1)))"),
                    ("⌘→", keyCommandRight, "caret=\(lineEnd)"),
                    ("⌥→", keyOptionRight, "caret>\(start)"),
                    ("⇧⌘→", keyCommandShiftRight, "选区=\(NSStringFromRange(NSRange(location: start, length: lineEnd - start)))"),
                    ("⇧⌥→", keyOptionShiftRight, "扩选到词尾（AppKit 自带）"),
                    ("←", keyLeft, "停在上一行行尾（S73）"),
                    ("⌘←", keyCommandLeft, "停在上一行行尾（S73）"),
                    ("End", keyEnd, "不移动插入点（AppKit 把 End 绑到 scrollToEndOfDocument:）"),
                    ("Home", keyHome, "不移动插入点（同上，scrollToBeginningOfDocument:）"),
                ]
                log("方向键锚点行=\(lineText(at: line, in: text).debugDescription) 正文起点=\(start) 行尾=\(lineEnd)")
                // 几何：前缀末尾那几格的插入点 x。用来区分「没有下一格」与「有下一格却不走」。
                let probe = stride(from: max(0, start - 2), through: min((text as NSString).length, start + 2), by: 1)
                let xs = probe.map { index -> String in
                    let rect = editor.firstRect(forCharacterRange: NSRange(location: index, length: 0), actualRange: nil)
                    return "\(index)=\(String(format: "%.2f", rect.minX))"
                }
                log("插入点 x：\(xs.joined(separator: " "))")
                for step in arrows {
                    await placeCaret(in: editor, at: start, then: window)
                    press(step.key, in: editor)
                    await settle(editor)
                    let selection = editor.selectedRange()
                    log("起始 \(start) 按 \(step.name) → 选区=\(NSStringFromRange(selection))"
                        + " 期望 \(step.expected)")
                    await settleCaret(in: editor, at: selection.location + selection.length)
                    capture("keys-arrow-\(arrowTag(step.name))")
                }
                // ↑ / ↓：同列上下移动，插入点必须能离开正文起点。
                for (name, key) in [("↑", keyUp), ("↓", keyDownArrow)] {
                    await placeCaret(in: editor, at: start, then: window)
                    press(key, in: editor)
                    await settle(editor)
                    let moved = editor.selectedRange().location
                    log("起始 \(start) 按 \(name) → caret=\(moved) 行=\(lineText(at: moved, in: editor.string).debugDescription)")
                }
            }

            // ⑩ 一次缩进 = 一步撤销：Tab 之后按一次 ⌘Z 就回到缩进前，不会只退一半。
            await resetBody(original, in: editor)
            if let line = lineStart(anchoredOn: "- [ ] 待办列表项", in: editor.string) {
                await placeCaret(in: editor, at: bodyStart(ofLineAt: line, in: editor.string), then: window)
                press(keyTab, in: editor)
                await settle(editor)
                let indented = editor.string
                // ⌘Z 在 AppKit 里走菜单/响应链的 `undo:`，不是 `interpretKeyEvents`：
                // 这里直接调同一个入口（`EditorTextView.undo(_:)` → `Coordinator.performUndo`）。
                editor.undo(nil)
                await settle(editor)
                let undone = editor.string
                log("一次缩进 行=\(lineText(at: line, in: indented).debugDescription)"
                    + " 长度=\((indented as NSString).length)")
                log("一次 ⌘Z 行=\(lineText(at: line, in: undone).debugDescription)"
                    + " 长度=\((undone as NSString).length) 回到缩进前=\(verdict(undone == original))")
                editor.undo(nil)
                await settle(editor)
                log("再按 ⌘Z 长度=\((editor.string as NSString).length) 仍是缩进前=\(verdict(editor.string == original))")
            }

            // ⑪ 正文起点退格：整段前缀删掉、正文留下（S71，本来就有，别改坏）。
            if let line = lineStart(anchoredOn: "- [ ] 待办列表项", in: editor.string) {
                await placeCaret(in: editor, at: bodyStart(ofLineAt: line, in: editor.string), then: window)
                press(keyDelete, in: editor)
                await settle(editor)
                log("正文起点退格 行=\(lineText(at: line, in: editor.string).debugDescription)"
                    + " caret=\(editor.selectedRange().location)")
            }

            // 演示笔记被改过：落库，别留成未保存状态。
            app.bodyDidChange(editor.string)
            app.flushPendingSave()
            log("结束 长度=\((editor.string as NSString).length)（起点 \((original as NSString).length)）")
        }
    }

    /// 一次合成按键。`charactersIgnoringModifiers` 就是 `characters`：方向键与 tab 都不看修饰键取字符。
    private struct SyntheticKey {
        var keyCode: UInt16
        var characters: String
        var modifiers: NSEvent.ModifierFlags = []
    }

    private static let keyTab = SyntheticKey(keyCode: 48, characters: "\t")
    /// Shift+Tab 由 AppKit 的键绑定映射到 `insertBacktab:`，字符是 NSBackTabCharacter（0x19）。
    private static let keyBackTab = SyntheticKey(keyCode: 48, characters: "\u{19}", modifiers: [.shift])
    private static let keyDelete = SyntheticKey(keyCode: 51, characters: "\u{7F}")
    private static let keyLeft = SyntheticKey(keyCode: 123, characters: "\u{F702}")
    private static let keyRight = SyntheticKey(keyCode: 124, characters: "\u{F703}")
    private static let keyDownArrow = SyntheticKey(keyCode: 125, characters: "\u{F701}")
    private static let keyUp = SyntheticKey(keyCode: 126, characters: "\u{F700}")
    private static let keyHome = SyntheticKey(keyCode: 115, characters: "\u{F729}")
    private static let keyEnd = SyntheticKey(keyCode: 119, characters: "\u{F72B}")
    private static let keyShiftRight = SyntheticKey(
        keyCode: 124, characters: "\u{F703}", modifiers: [.shift]
    )
    private static let keyCommandRight = SyntheticKey(
        keyCode: 124, characters: "\u{F703}", modifiers: [.command]
    )
    private static let keyOptionRight = SyntheticKey(
        keyCode: 124, characters: "\u{F703}", modifiers: [.option]
    )
    private static let keyCommandShiftRight = SyntheticKey(
        keyCode: 124, characters: "\u{F703}", modifiers: [.command, .shift]
    )
    private static let keyOptionShiftRight = SyntheticKey(
        keyCode: 124, characters: "\u{F703}", modifiers: [.option, .shift]
    )
    private static let keyCommandZ = SyntheticKey(
        keyCode: 6, characters: "z", modifiers: [.command]
    )
    private static let keyCommandLeft = SyntheticKey(
        keyCode: 123, characters: "\u{F702}", modifiers: [.command]
    )

    /// 跑一次合成按键。走 `EditorTextView.keyDown` → `interpretKeyEvents` → `doCommand`，与真人同一条链路。
    @MainActor
    private static func press(_ key: SyntheticKey, in editor: EditorTextView) {
        guard let window = editor.window, let event = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: key.modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: key.characters,
            charactersIgnoringModifiers: key.characters,
            isARepeat: false,
            keyCode: key.keyCode
        ) else { return }
        editor.keyDown(with: event)
    }

    /// 把正文整体换回 drill 起点那一份。
    ///
    /// 改前的 Tab 会往正文里打一个退不掉的 `\t`，不重置的话下一步的锚点就找不到了。
    /// 走 `insertText` 的真实替换路径（与粘贴同一套 `shouldChangeText` / `didChangeText`）。
    @MainActor
    private static func resetBody(_ text: String, in editor: EditorTextView) async {
        guard editor.string != text else { return }
        editor.setSelectedRange(NSRange(location: 0, length: (editor.string as NSString).length))
        editor.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        await settle(editor)
    }

    /// 按键之后让通知链跑完（`didChangeText` → restyle → 吸附），再读正文与插入点。
    @MainActor
    private static func settle(_ editor: EditorTextView) async {
        try? await Task.sleep(nanoseconds: 120_000_000)
        editor.layoutSubtreeIfNeeded()
    }

    /// 放插入点并让它落在正确位置（不夹带上一轮的方向键状态）。
    @MainActor
    private static func placeCaret(in editor: EditorTextView, at index: Int, then window: NSWindow) async {
        window.makeFirstResponder(editor)
        let length = (editor.string as NSString).length
        editor.setSelectedRange(NSRange(location: min(max(0, index), length), length: 0))
        await settle(editor)
    }

    /// 锚点文字所在段落的起点。找不到时返回 nil（那一步跳过）。
    private static func lineStart(anchoredOn anchor: String, in text: String) -> Int? {
        let ns = text as NSString
        let found = ns.range(of: anchor)
        guard found.location != NSNotFound else { return nil }
        return ns.paragraphRange(for: NSRange(location: found.location, length: 0)).location
    }

    /// 这一行正文的起点：有折叠前缀（缩进 / 列表 / 待办 / 引用 / 标题）时是前缀末尾，否则是行首。
    private static func bodyStart(ofLineAt lineStart: Int, in text: String) -> Int {
        let prefixes = CollapsedPrefix.ranges(in: MarkdownStyler.scan(text))
        let ns = text as NSString
        let paragraph = ns.paragraphRange(for: NSRange(location: min(lineStart, max(0, ns.length - 1)), length: 0))
        if let prefix = prefixes.first(where: {
            $0.location >= paragraph.location && $0.location < paragraph.location + paragraph.length
        }) {
            return prefix.location + prefix.length
        }
        return paragraph.location
    }

    private static func signed(_ delta: Int) -> String {
        delta >= 0 ? "+\(delta)" : "\(delta)"
    }

    private static func verdict(_ ok: Bool) -> String { ok ? "✓" : "✗" }

    private static func arrowTag(_ name: String) -> String {
        switch name {
        case "→": return "right"
        case "⇧→": return "shift-right"
        case "⌘→": return "command-right"
        case "⌥→": return "option-right"
        case "←": return "left"
        case "⌘←": return "command-left"
        case "End": return "end"
        case "Home": return "home"
        case "⇧⌘→": return "command-shift-right"
        case "⇧⌥→": return "option-shift-right"
        default: return "other"
        }
    }

    /// 仅取证：`SILVICS_SHOW=keys-demo` 建一篇「键盘缩进演示」（issue #66 第 2 条）。
    ///
    /// 六类块各一行，锚点都是稳定的正文文字，`SILVICS_SELFTEST=keys` 按它找行，不写死偏移。
    /// 围栏块单独一段：块里按 Tab 只补空格、不做行级缩进。
    @MainActor
    private static func seedKeyDemo(_ app: AppState) {
        let title = "键盘缩进演示"
        if let existing = app.summaries.first(where: { $0.title == title }) {
            app.select(existing.id)
        } else if let note = app.createNote(title: title) {
            app.select(note.id)
        }
        app.bodyDidChange(keyDemoBody)
        app.flushPendingSave()
        app.selectModule(.notes)
        app.applyScope(.note(.all))
    }

    private static let keyDemoBody = #"""
    ## 标题行
    - 无序列表项
    1. 有序列表项
    - [ ] 待办列表项

    > 引用行

    普通段落行

    ```swift
    let a = 1
    ```

    光标停在这里。
    """#

    /// 仅取证：`SILVICS_SHOW=lv5-demo` 建两篇笔记，验证列表行缩进到第 5 级（issue #66 追加需求）。
    ///
    /// - 「五级嵌套演示」：一行一级、缩进 0/2/4/6/8 个空格，看标记与左缘是不是逐级 18 pt。
    /// - 「五级缩进演示」：两行一级列表，`SILVICS_SELFTEST=lv5` 在这上面逐次按 Tab。
    @MainActor
    private static func seedLevelFiveDemo(_ app: AppState) {
        let demos: [(title: String, body: String)] = [
            ("五级嵌套演示", """
            ## 五级嵌套
            - 一级：与标题同左缘
              - 二级：右移一格
                - 三级：再右移一格
                  - 四级：6 个空格
                    - 五级：8 个空格
            收尾段落：光标停在这里。

            """),

            ("五级缩进演示", """
            - 一级甲
            - 一级乙

            光标停在这里。

            """),
        ]
        for demo in demos {
            if let existing = app.summaries.first(where: { $0.title == demo.title }) {
                app.select(existing.id)
            } else if let note = app.createNote(title: demo.title) {
                app.select(note.id)
            } else {
                continue
            }
            app.bodyDidChange(demo.body)
            app.flushPendingSave()
        }
        app.selectModule(.notes)
        app.applyScope(.note(.all))
        // `SILVICS_SELECT` 在 `applyShowFlag` 之前就跑了，这里要再给一次（同 `seedIndentDemo`）。
        if let keyword = ProcessInfo.processInfo.environment["SILVICS_SELECT"],
           let match = app.summaries.first(where: { $0.title.contains(keyword) }) {
            app.select(match.id)
        } else if let target = app.summaries.first(where: { $0.title == "五级缩进演示" }) {
            app.select(target.id)
        }
    }

    /// `SILVICS_SELFTEST=lv5`：在「五级缩进演示」的第二行上连按 6 次 Tab。
    ///
    /// 每一步都打三处真值：行首缩进字符数 / `ListMarker.level` / 正文左缘 px，
    /// 外加「这一行在不在 `codeBlockRanges` 里」与正文字号 —— 4 个以上前导空格在 CommonMark 里
    /// 是缩进代码块，这里要证明第 4 / 5 级没有掉进那条分支（不是代码字体、没有代码底色、Tab 也照常缩进）。
    ///
    /// 配 `SILVICS_SHOW=lv5-demo`；`SILVICS_CAPTURE=<前缀>.png` 出 7 张图（`-lv5-tab-0` … `-tab-6`），
    /// 第 0 张是起点，第 5 张是第 5 级，第 6 张是「到顶后再按一次，正文一个字不改」。
    @MainActor
    private static func runLevelFiveTabSelfTest(_ app: AppState, after delay: TimeInterval = 2.5) {
        @MainActor func log(_ line: String) {
            print("[lv5] \(line)")
            fflush(stdout)
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let editor = findEditorTextView(in: window.contentView!) else {
                log("找不到编辑区")
                return
            }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(editor)

            let anchor = "一级乙"
            guard let line = lineStart(anchoredOn: anchor, in: editor.string) else {
                log("正文里没有「\(anchor)」这一行，先跑 SILVICS_SHOW=lv5-demo")
                return
            }
            let startCaret = bodyStart(ofLineAt: line, in: editor.string)
            await placeCaret(in: editor, at: startCaret, then: window)
            let startFont = editor.textStorage?.attribute(.font, at: startCaret, effectiveRange: nil) as? NSFont
            log("起点 级=1 正文x=\(String(format: "%.1f", bodyX(in: editor, at: startCaret)))"
                + " 字号=\(startFont?.pointSize ?? -1) 行=\(lineText(at: line, in: editor.string).debugDescription)")
            capture("lv5-tab-0")

            for step in 1...6 {
                let before = editor.string
                press(keyTab, in: editor)
                await settle(editor)
                let text = editor.string
                let start = lineStart(anchoredOn: anchor, in: text) ?? line
                let marker = MarkdownStyler.listMarkers(in: text).first { $0.markerRange.location == start }
                let bodyIndex = start + (marker?.markerRange.length ?? 0)
                let ns = text as NSString
                let paragraph = ns.paragraphRange(for: NSRange(location: min(start, max(0, ns.length - 1)), length: 0))
                let inCode = editor.codeBlockRanges.contains {
                    paragraph.location < $0.location + $0.length && $0.location < paragraph.location + paragraph.length
                }
                let font = editor.textStorage?.attribute(.font, at: bodyIndex, effectiveRange: nil) as? NSFont
                log(
                    "第\(step)次 Tab 缩进=\(marker?.indentChars ?? -1) 空格 级=\(marker?.level ?? -1)"
                    + " 正文x=\(String(format: "%.1f", bodyX(in: editor, at: bodyIndex)))"
                    + " 在代码块=\(inCode) 字号=\(font?.pointSize ?? -1)"
                    + " 长度差=\(signed((text as NSString).length - (before as NSString).length))"
                    + " 行=\(lineText(at: start, in: text).debugDescription)"
                )
                capture("lv5-tab-\(step)")
            }
            app.bodyDidChange(editor.string)
            app.flushPendingSave()
            log("结束 正文=\(editor.string.debugDescription)")
        }
    }

    /// 某个字符在编辑区坐标里的 x（px）。绝对位置含容器留白，报告里只用它算级差。
    @MainActor
    private static func bodyX(in editor: EditorTextView, at index: Int) -> CGFloat {
        let ns = editor.string as NSString
        guard ns.length > 0, let window = editor.window else { return -1 }
        let clamped = min(max(0, index), ns.length - 1)
        let screen = editor.firstRect(
            forCharacterRange: NSRange(location: clamped, length: 1), actualRange: nil
        )
        let inWindow = window.convertPoint(fromScreen: NSPoint(x: screen.minX, y: screen.midY))
        return editor.convert(inWindow, from: nil).x
    }

    /// `SILVICS_SELFTEST=fence-caret`：围栏行在渲染态折殁，光标进去才露出原文（S65 / S83）。
    ///
    /// 两张图（`<SILVICS_CAPTURE 前缀>-<名字>.png`）：
    /// 1. `-before`：插入点在首段，围栏行应是 0.1 pt 字号 / 1 pt 行高的折殁态；
    /// 2. `-after`：用落点算法（`characterIndexForInsertion`）把插入点放进开围栏那一行，
    ///    行要恢复代码字号与正文行高，插入点框也回正文高度。
    ///
    /// 判据是日志里的属性值（字号 / 行高 / 插入点框高），像素只用来对照「那一行在不在」。
    /// 配 `SILVICS_SHOW=fence-demo`（首段是正文，默认插入点不在围栏行上）。
    ///
    /// 落点量与 `prefix-edit` 同一套（不走 `mouseDown` 的跟踪循环）。字框只有 1 pt 高时
    /// 落点可能算到行尾，所以日志把落点与吸附后 caret 都打出来，对照着看。
    @MainActor
    private static func runFenceCaretSelfTest(_ app: AppState, after delay: TimeInterval = 2.5) {
        @MainActor func log(_ line: String) { DebugLog.write("[fence] \(line)") }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let editor = findEditorTextView(in: window.contentView!) else {
                log("找不到编辑区")
                return
            }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(editor)

            guard let fence = EditorStylePlan.plan(for: editor.string).fenceLines.first?.range else {
                log("正文里没有围栏行，先跑 SILVICS_SHOW=fence-demo")
                return
            }
            // ① 插入点在首段：围栏行折殁。
            editor.setSelectedRange(NSRange(location: 0, length: 0))
            await settleCaret(in: editor, at: 0)
            log("① 光标不在围栏行 caret=\(editor.selectedRange().location) 围栏行=\(NSStringFromRange(fence)) "
                + fenceMetrics(at: fence.location, in: editor))
            capture("fence-caret-before")

            // ② 落点进围栏行：整行露原文（字号、行高、插入点框一起回来）。
            let raw = clickOnFenceLine(fence, in: editor, window: window)
            await settleCaret(in: editor, at: editor.selectedRange().location)
            log("② 落点 index=\(raw) caret=\(editor.selectedRange().location) "
                + fenceMetrics(at: fence.location, in: editor))
            capture("fence-caret-after")
            _ = app
        }
    }

    /// 照着围栏行点一次：落点用 `characterIndexForInsertion`，写选区用 `setSelectedRange`。
    ///
    /// 返回落点算法给出的原始 index（吸附前），用来在日志里对照「落到了哪一行」。
    @MainActor
    private static func clickOnFenceLine(
        _ fence: NSRange, in editor: EditorTextView, window: NSWindow
    ) -> Int {
        let ns = editor.string as NSString
        let probe = min(max(0, fence.location), max(0, ns.length - 1))
        let screen = editor.firstRect(forCharacterRange: NSRange(location: probe, length: 1), actualRange: nil)
        let inWindow = window.convertPoint(fromScreen: NSPoint(x: screen.midX, y: screen.midY))
        let inView = editor.convert(inWindow, from: nil)
        let index = editor.characterIndexForInsertion(at: inView)
        editor.setSelectedRange(NSRange(location: min(index, ns.length), length: 0))
        return index
    }

    /// 某个偏移处的实测属性：字号 / kern / 字色不透明度 / 段落行高上下限 / 插入点框高。
    @MainActor
    private static func fenceMetrics(at index: Int, in editor: EditorTextView) -> String {
        guard let storage = editor.textStorage, index >= 0, index < storage.length else {
            return "属性读不到"
        }
        var font: CGFloat = -1
        var kern: CGFloat = 0
        var alpha: CGFloat = -1
        var height: (CGFloat, CGFloat) = (-1, -1)
        storage.enumerateAttributes(in: NSRange(location: index, length: 1)) { attrs, _, _ in
            font = (attrs[.font] as? NSFont)?.pointSize ?? -1
            kern = attrs[.kern] as? CGFloat ?? 0
            alpha = (attrs[.foregroundColor] as? NSColor)?.alphaComponent ?? -1
            if let style = attrs[.paragraphStyle] as? NSParagraphStyle {
                height = (style.minimumLineHeight, style.maximumLineHeight)
            }
        }
        let caret = editor.firstRect(
            forCharacterRange: NSRange(location: index, length: 0), actualRange: nil
        ).height
        return String(
            format: "font=%.2f kern=%.2f alpha=%.2f lineH=%.1f/%.1f caretRectH=%.1f",
            font, kern, alpha, height.0, height.1, caret
        )
    }

    /// 某个偏移所在的那一行原文（日志按内容定位，不按偏移）。
    private static func lineText(at index: Int, in text: String) -> String {
        let ns = text as NSString
        guard ns.length > 0 else { return "" }
        let clamped = min(max(0, index), ns.length - 1)
        return ns.substring(with: ns.paragraphRange(for: NSRange(location: clamped, length: 0)))
            .trimmingCharacters(in: .newlines)
    }

    /// `SILVICS_SELFTEST=image-source`：把光标放进图片那一行，截「光标行露源码」（issue #58 R2）。
    ///
    /// 配 `SILVICS_SHOW=image-demo` 用。只读视图里 `caretParagraph` 恒为 nil（整篇渲染态），
    /// 所以这张图必须用可编辑的笔记，不能用剪藏阅读视图。
    @MainActor
    private static func runImageSourceSelfTest(_ app: AppState, after delay: TimeInterval = 2.5) {
        @MainActor func log(_ line: String) { DebugLog.write("[image] \(line)") }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let editor = findEditorTextView(in: window.contentView!) else {
                log("找不到编辑区")
                return
            }
            let ns = editor.string as NSString
            let anchor = ProcessInfo.processInfo.environment["SILVICS_IMAGE_ANCHOR"] ?? "本地图片"
            let found = ns.range(of: anchor)
            guard found.location != NSNotFound else {
                log("正文里没有「\(anchor)」")
                return
            }
            let paragraph = ns.paragraphRange(for: NSRange(location: found.location, length: 0))
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(editor)
            editor.setSelectedRange(NSRange(location: paragraph.location, length: 0))
            log("光标段落=\(NSStringFromRange(paragraph)) 起点=\(paragraph.location)"
                + " 正文=\(ns.substring(with: paragraph).debugDescription)")
            // 插入点闪烁相位不可控：挪一格再挪回来，让它在截图时是「亮」的。
            try? await Task.sleep(nanoseconds: 200_000_000)
            editor.setSelectedRange(NSRange(location: paragraph.location + 1, length: 0))
            editor.setSelectedRange(NSRange(location: paragraph.location, length: 0))
            try? await Task.sleep(nanoseconds: 150_000_000)
            NSApp.activate(ignoringOtherApps: true)
            capture("image-source")
            _ = app
        }
    }

    /// `SILVICS_SELFTEST=quote`：在正文里选中一段，等防抖过后截图（issue #58 R4）。
    ///
    /// 走的是真 `setSelectedRange` → `textViewDidChangeSelection` → 防抖 → `aiQuote` 链路，
    /// 不直接写 `app.aiQuote`，否则截不到「选中就自动带上」这件事。
    /// 配 `SILVICS_SHOW=ai` 把右栏切到 AI 页。
    @MainActor
    private static func runSelectionQuoteSelfTest(_ app: AppState, after delay: TimeInterval = 2.5) {
        @MainActor func log(_ line: String) { DebugLog.write("[quote] \(line)") }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let editor = findEditorTextView(in: window.contentView!) else {
                log("找不到编辑区")
                return
            }
            let env = ProcessInfo.processInfo.environment
            let needle = env["SILVICS_QUOTE_TEXT"] ?? "同样的总时长"
            let ns = editor.string as NSString
            // `SILVICS_QUOTE_CHARS=<字数>`：从正文开头起选这么长一段。取证「超长选区被截断」
            // 要用超过会话证据上限（6000 字）的选区，得配 `SILVICS_CLIP_LONG` 造一篇长文。
            let chars = Int(env["SILVICS_QUOTE_CHARS"] ?? "") ?? 0
            var range: NSRange
            if chars > 0 {
                range = NSRange(location: 0, length: min(chars, ns.length))
            } else {
                range = ns.range(of: needle)
                if range.location == NSNotFound {
                    // 退一步：选第一段的整行，总比什么都不选强。
                    range = ns.paragraphRange(for: NSRange(location: 0, length: 0))
                    log("找不到「\(needle)」，改选第一段")
                }
            }
            window.makeFirstResponder(editor)
            editor.setSelectedRange(range)
            log("选中 \(NSStringFromRange(range)) 共 \(range.length) 字，等防抖")
            try? await Task.sleep(nanoseconds: UInt64((QuoteSelection.debounce + 0.5) * 1_000_000_000))
            let quote = app.aiQuote.map { "《\($0.noteTitle)》\($0.text.count) 字 截断=\($0.wasTruncated)" }
            log("aiQuote=\(quote ?? "nil") 面板=\(app.aiPanel)")
            NSApp.activate(ignoringOtherApps: true)
            capture("quote")
        }
    }

    /// `SILVICS_SELFTEST=quote-deselect`：选中 → 引用出现 → 取消选中 → 引用消失（issue #66）。
    ///
    /// 每一步都走真链路，不直接写 `app.aiQuote`：
    /// - 选中：`setSelectedRange` → `textViewDidChangeSelection` → 防抖 → `captureAutoQuote`；
    /// - 取消选中：合成一次真 `→` 的 `keyDown`，让 AppKit 自己把选区塌陷。真人按方向键、
    ///   点别处取消选中，走的都是同一个 `textViewDidChangeSelection`；
    /// - 显式引用：再把选区选回来，走菜单里 `⌘⇧Q` 的按键等值（`performKeyEquivalent`），
    ///   然后再按一次 `→`，这次引用必须还在。
    ///
    /// 三张图：`-before`（有引用）、`-after`（取消选中后无引用）、`-explicit`（显式引用仍在）。
    @MainActor
    private static func runQuoteDeselectSelfTest(_ app: AppState, after delay: TimeInterval = 2.5) {
        @MainActor func log(_ line: String) { DebugLog.write("[quote-deselect] \(line)") }
        @MainActor func describe() -> String {
            guard let quote = app.aiQuote else { return "nil" }
            return "《\(quote.noteTitle)》\(quote.text.count) 字 来源=\(quote.source.rawValue)"
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let editor = findEditorTextView(in: window.contentView!) else {
                log("找不到编辑区")
                return
            }
            let settle = UInt64((QuoteSelection.debounce + 0.45) * 1_000_000_000)
            let env = ProcessInfo.processInfo.environment
            let needle = env["SILVICS_QUOTE_TEXT"] ?? "同样的总时长"
            let ns = editor.string as NSString
            var range = ns.range(of: needle)
            if range.location == NSNotFound {
                range = ns.paragraphRange(for: NSRange(location: 0, length: 0))
                log("找不到「\(needle)」，改选第一段")
            }
            window.makeFirstResponder(editor)

            // 一、选中一段：自动引用出现。
            editor.setSelectedRange(range)
            try? await Task.sleep(nanoseconds: settle)
            log("选中 \(NSStringFromRange(range)) 后 aiQuote=\(describe())")
            NSApp.activate(ignoringOtherApps: true)
            capture("quote-deselect-before")
            try? await Task.sleep(nanoseconds: 400_000_000)

            // 二、`→` 让选区塌陷：自动引用跟着消失。
            log(sendArrowRight(editor, window: window) ? "已发送 →" : "合成 → 失败")
            try? await Task.sleep(nanoseconds: settle)
            log("按 → 取消选中后 aiQuote=\(describe())")
            capture("quote-deselect-after")
            try? await Task.sleep(nanoseconds: 400_000_000)

            // 三、`⌘⇧Q` 显式引用 → 再按 `→`：引用必须还在。
            editor.setSelectedRange(range)
            try? await Task.sleep(nanoseconds: settle)
            log("重新选中后 aiQuote=\(describe())")
            if await performQuoteMenuAction() {
                log("已跑菜单项「引用选中内容提问」")
            } else {
                log("找不到菜单项，改调 captureQuoteFromEditor")
                _ = app.captureQuoteFromEditor()
            }
            log("⌘⇧Q 后 aiQuote=\(describe())")
            _ = sendArrowRight(editor, window: window)
            try? await Task.sleep(nanoseconds: settle)
            log("显式引用取消选中后 aiQuote=\(describe())")
            capture("quote-deselect-explicit")
        }
    }

    /// 合成一次真 `→`（keyCode 124）。AppKit 自己把选区塌陷，走的是真人按方向键同一条路。
    @MainActor
    private static func sendArrowRight(_ editor: EditorTextView, window: NSWindow) -> Bool {
        let characters = String(utf16CodeUnits: [unichar(NSRightArrowFunctionKey)], count: 1)
        return sendKey(to: editor, window: window, characters: characters, keyCode: 124, flags: [])
    }

    /// 跑一次菜单里「引用选中内容提问」（`⌘⇧Q`）的 action。
    ///
    /// 不走按键匹配：合成出来的 `⌘⇧Q` 会在 `NSMenu.performKeyEquivalent` 里被 `⌘Q` 抢走
    /// （真键盘不会，因为按键等价走的是窗口事件而不是菜单直搜）。这里找到菜单项跑它的 action，
    /// 按快捷键打到的就是这一段。
    ///
    /// 菜单是 SwiftUI 在启动后建的，偶发还没挂上：重试 1 秒再放弃，免得同一条演练时而走菜单、
    /// 时而走兜底。
    @MainActor
    private static func performQuoteMenuAction() async -> Bool {
        for _ in 0..<10 {
            if let menu = NSApp.mainMenu,
               let item = findMenuItem(menu, title: "引用选中内容提问"),
               let action = item.action {
                return NSApp.sendAction(action, to: item.target, from: item)
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return false
    }

    private static func findMenuItem(_ menu: NSMenu, title: String) -> NSMenuItem? {
        for item in menu.items {
            if item.title == title { return item }
            if let submenu = item.submenu, let found = findMenuItem(submenu, title: title) { return found }
        }
        return nil
    }

    @MainActor
    private static func sendKey(
        to editor: EditorTextView,
        window: NSWindow,
        characters: String,
        keyCode: UInt16,
        flags: NSEvent.ModifierFlags
    ) -> Bool {
        guard let event = keyEvent(
            window: window, characters: characters, keyCode: keyCode, flags: flags
        ) else { return false }
        editor.keyDown(with: event)
        return true
    }

    @MainActor
    private static func keyEvent(
        window: NSWindow,
        characters: String,
        keyCode: UInt16,
        flags: NSEvent.ModifierFlags
    ) -> NSEvent? {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: flags,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters.lowercased(),
            isARepeat: false,
            keyCode: keyCode
        )
    }

    /// `SILVICS_SELFTEST=ai-link`：在 AI 气泡里点一下 `[[ ]]`，看主区域是否换到目标笔记（issue #58 R3）。
    ///
    /// 合成一次真的 `mouseDown`（窗口坐标），走 `wikiTarget(at:)` → `onOpenWikiLink` → `openWikiLinkFromConversation`。
    /// 两张图：点之前（`ai-link-before`）、点之后（`ai-link-after`）。
    @MainActor
    private static func runAIConversationLinkSelfTest(_ app: AppState, after delay: TimeInterval = 2.5) {
        @MainActor func log(_ line: String) { DebugLog.write("[ai-link] \(line)") }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let content = window.contentView else {
                log("找不到窗口")
                return
            }
            var candidates: [EditorTextView] = []
            collectEditorTextViews(in: content, into: &candidates)
            guard let bubble = candidates.first(where: { !$0.wikiHitRects.isEmpty }),
                  let rect = bubble.wikiLinkCursorRects().first,
                  let target = bubble.wikiHitRects.first?.1 else {
                log("AI 气泡里没有可点的引用（气泡数=\(candidates.count)）")
                return
            }
            log("点之前 当前=\(app.current?.title ?? "nil") 目标=\(target) 矩形=\(NSStringFromRect(rect))")
            NSApp.activate(ignoringOtherApps: true)
            capture("ai-link-before")

            let point = bubble.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
            guard let event = NSEvent.mouseEvent(
                with: .leftMouseDown, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1
            ) else {
                log("合成鼠标事件失败")
                return
            }
            bubble.mouseDown(with: event)

            try? await Task.sleep(nanoseconds: 1_000_000_000)
            log("点之后 当前=\(app.current?.title ?? "nil") 状态=\(app.statusMessage ?? "-")")
            capture("ai-link-after")
        }
    }

    /// `SILVICS_SELFTEST=annotation`：真实交互自测（issue #121）。
    ///
    /// 配 `SILVICS_SHOW=annotation-flow-demo` 在全新沙箱里运行：原文里**没有预置批注**。
    /// 自测用真实 `EditorTextView` 的选区与鼠标松开事件打开选区浮层，用主菜单「添加批注…」
    /// 与输入框真实 `keyDown`（Enter 换行、Esc 暂存、⌘↩ 保存）走完草稿、保存、重新打开同一选区、
    /// 高亮、切换笔记再回来看持久化，最后在批注模块检索刚写的唯一词。只有沙箱闸放行时才会跑。
    @MainActor
    private static func runAnnotationFlowSelfTest(_ app: AppState, after delay: TimeInterval = 3.2) {
        @MainActor func log(_ line: String) { DebugLog.write("[annotation] \(line)") }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            var failures: [String] = []
            @MainActor func check(_ ok: Bool, _ name: String, _ detail: String = "") {
                if ok {
                    log("\(name)=通过\(detail.isEmpty ? "" : " \(detail)")")
                } else {
                    failures.append(name)
                    log("\(name)=不通过\(detail.isEmpty ? "" : " \(detail)")")
                }
            }
            @MainActor func mainWindow() -> NSWindow? {
                NSApp.windows.first {
                    $0.isVisible && $0.contentView != nil && $0.level == .normal
                        && !($0 is AnnotationFloatingPanel)
                }
            }
            @MainActor func editors(in window: NSWindow) -> [EditorTextView] {
                var all: [EditorTextView] = []
                if let root = window.contentView { collectEditorTextViews(in: root, into: &all) }
                return all
            }
            @MainActor func findSourceEditor(in window: NSWindow) -> EditorTextView? {
                editors(in: window).first { $0.string == annotationFlowBody && $0.isEditable }
                    ?? editors(in: window).first { $0.string.contains(annotationFlowQuote) && $0.isEditable }
            }
            @MainActor func activePanel() -> AnnotationFloatingPanel? {
                NSApp.windows.compactMap { $0 as? AnnotationFloatingPanel }.first { $0.isVisible }
            }
            @MainActor func findComposer(_ view: NSView?) -> AnnotationComposerTextView? {
                guard let view else { return nil }
                if let text = view as? AnnotationComposerTextView { return text }
                for sub in view.subviews {
                    if let found = findComposer(sub) { return found }
                }
                return nil
            }
            @MainActor func popover(for editor: EditorTextView) -> AnnotationPopoverController? {
                (editor.delegate as? NoteEditorView.Coordinator)?.annotationPopover
            }
            @MainActor func mouseDown(_ editor: EditorTextView, in window: NSWindow, at point: NSPoint) -> Bool {
                guard let event = NSEvent.mouseEvent(
                    with: .leftMouseDown,
                    location: editor.convert(point, to: nil),
                    modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber,
                    context: nil,
                    eventNumber: 1,
                    clickCount: 1,
                    pressure: 1
                ) else { return false }
                editor.mouseDown(with: event)
                return true
            }
            @MainActor func mouseUp(_ editor: EditorTextView, in window: NSWindow, at point: NSPoint) -> Bool {
                guard let event = NSEvent.mouseEvent(
                    with: .leftMouseUp,
                    location: editor.convert(point, to: nil),
                    modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber,
                    context: nil,
                    eventNumber: 1,
                    clickCount: 1,
                    pressure: 1
                ) else { return false }
                editor.mouseUp(with: event)
                return true
            }
            func wait(_ seconds: TimeInterval) async {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            }
            @MainActor func waitUntil(_ timeout: TimeInterval = 2.0, _ condition: () -> Bool) async -> Bool {
                let deadline = Date().addingTimeInterval(timeout)
                while Date() < deadline {
                    if condition() { return true }
                    try? await Task.sleep(nanoseconds: 30_000_000)
                }
                return condition()
            }
            @MainActor func selectionHitPoint(_ editor: EditorTextView, range: NSRange) -> NSPoint? {
                guard range.length > 0 else { return nil }
                let midChar = NSRange(location: range.location + range.length / 2, length: 1)
                guard let rect = editor.annotationSelectionRect(for: midChar)
                    ?? editor.annotationSelectionRect(for: range)
                else { return nil }
                let candidates = [
                    NSPoint(x: rect.midX, y: rect.midY),
                    NSPoint(x: rect.minX + rect.width * 0.35, y: rect.midY),
                    NSPoint(x: rect.minX + rect.width * 0.65, y: rect.midY),
                    NSPoint(x: rect.midX, y: rect.minY + rect.height * 0.35),
                    NSPoint(x: rect.midX, y: rect.minY + rect.height * 0.65),
                ]
                for point in candidates {
                    let index = editor.characterIndexForInsertion(at: point)
                    if index >= range.location && index < NSMaxRange(range) { return point }
                }
                // 自测里重建/重排后 TextKit 片段矩形可能还没跟当前命中测试对齐：
                // 在选区矩形周围扫一遍，找真正命中选中文字范围内的点（真实点击仍由 AppKit 命中）。
                let dxs = [0, -12, 12, -24, 24, -40, 40]
                let dys = [0, -14, 14, -28, 28, -42, 42]
                for dy in dys {
                    for dx in dxs {
                        let point = NSPoint(x: rect.midX + CGFloat(dx), y: rect.midY + CGFloat(dy))
                        let index = editor.characterIndexForInsertion(at: point)
                        if index >= range.location && index < NSMaxRange(range) {
                            log("选区命中点回退：range=\(NSStringFromRange(range)) rect=\(NSStringFromRect(rect)) 点=\(Int(point.x)),\(Int(point.y)) 命中=\(index)")
                            return point
                        }
                    }
                }
                let hits = candidates.map { "\(Int($0.x)),\(Int($0.y))->\(editor.characterIndexForInsertion(at: $0))" }
                log("选区命中点为空：range=\(NSStringFromRange(range)) rect=\(NSStringFromRect(rect)) 候选=\(hits) 选区=\(NSStringFromRange(editor.selectedRange()))")
                return nil
            }
            @MainActor func contextMenuAction(
                _ title: String,
                editor: EditorTextView,
                in window: NSWindow,
                range: NSRange
            ) async -> Bool {
                guard let point = selectionHitPoint(editor, range: range) else {
                    log("右键菜单取不到选区内的命中点：\(NSStringFromRange(range))")
                    return false
                }
                guard let event = NSEvent.mouseEvent(
                    with: .rightMouseDown,
                    location: editor.convert(point, to: nil),
                    modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber,
                    context: nil,
                    eventNumber: 1,
                    clickCount: 1,
                    pressure: 1
                ) else { return false }
                var lastTitles: [String] = []
                for attempt in 0..<8 {
                    if editor.selectedRange() != range { editor.setSelectedRange(range) }
                    if let menu = editor.menu(for: event) {
                        lastTitles = menu.items.map(\.title)
                        if let item = menu.items.first(where: { $0.title == title }),
                           let action = item.action {
                            let ok = NSApp.sendAction(action, to: item.target ?? editor, from: item)
                            log("菜单动作=\(title) 方式=右键菜单 action=\(NSStringFromSelector(action))")
                            return ok
                        }
                    }
                    if attempt == 7 {
                        let viewPoint = editor.convert(event.locationInWindow, from: nil)
                        let hitIndex = editor.characterIndexForInsertion(at: viewPoint)
                        log("右键菜单缺少「\(title)」：选区=\(NSStringFromRange(editor.selectedRange())) 期望=\(NSStringFromRange(range)) 命中=\(hitIndex) 可交互=\(editor.annotationInteractionEnabled) 可批注=\(editor.canAddAnnotationFromSelection) 可高亮=\(editor.canHighlightSelection) 项=\(lastTitles)")
                    }
                    try? await Task.sleep(nanoseconds: 50_000_000)
                }
                return false
            }
            @MainActor func mouseUp(_ editor: EditorTextView, in window: NSWindow, range: NSRange) -> Bool {
                guard let rect = editor.annotationSelectionRect(for: range) else { return false }
                let point = NSPoint(x: rect.midX, y: rect.midY)
                guard let event = NSEvent.mouseEvent(
                    with: .leftMouseUp,
                    location: editor.convert(point, to: nil),
                    modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber,
                    context: nil,
                    eventNumber: 1,
                    clickCount: 1,
                    pressure: 1
                ) else { return false }
                editor.mouseUp(with: event)
                return true
            }
            @MainActor func key(_ chars: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags, window: NSWindow?) -> NSEvent? {
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: flags,
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window?.windowNumber ?? 0, context: nil,
                    characters: chars, charactersIgnoringModifiers: chars,
                    isARepeat: false, keyCode: code
                )
            }

            // 一、环境与初始状态：必须在沙箱里、干净原文、没有预置批注。
            log("场景=annotation-flow-demo 沙箱=\(demoWritesAllowed(app) ? "通过" : "未通过")")
            NSApp.activate(ignoringOtherApps: true)
            guard let source = app.summaries.first(where: { $0.title == annotationFlowTitle }),
                  let other = app.summaries.first(where: { $0.title == annotationFlowOtherTitle })
            else {
                log("判定=不通过 缺少演示原文（先设 SILVICS_SHOW=annotation-flow-demo）")
                fflush(stdout)
                return
            }
            app.selectModule(.notes)
            app.applyScope(.note(.all))
            app.select(source.id)
            await wait(0.8)
            guard let window = mainWindow(), let editor = findSourceEditor(in: window) else {
                log("判定=不通过 找不到原文 EditorTextView")
                fflush(stdout)
                return
            }
            let initialNotes = (try? app.repo.annotations().count) ?? -1
            check(initialNotes == 0, "初始无预置批注", "条数=\(initialNotes)")
            // 批注模块下 ⌘N 的菜单标题也叫「添加批注…」（AppState.newInActiveModuleTitle），
            // 与选区命令同名；按 ⌥⌘B 键等价区分，不拿同名的新建项误判。
            @MainActor func findMenuCommand(title: String, keyEquivalent: String?, in menu: NSMenu) -> NSMenuItem? {
                for item in menu.items {
                    if item.title == title, keyEquivalent == nil || item.keyEquivalent == keyEquivalent {
                        return item
                    }
                    if let submenu = item.submenu,
                       let found = findMenuCommand(title: title, keyEquivalent: keyEquivalent, in: submenu) {
                        return found
                    }
                }
                return nil
            }
            let menuReady = await waitUntil(3.0) {
                guard let main = NSApp.mainMenu,
                      let item = findMenuCommand(title: "添加批注…", keyEquivalent: "b", in: main)
                else { return false }
                return item.keyEquivalentModifierMask.contains([.command, .option])
            }
            let annotateItem = NSApp.mainMenu.flatMap {
                findMenuCommand(title: "添加批注…", keyEquivalent: "b", in: $0)
            }
            let highlightItem = NSApp.mainMenu.flatMap {
                findMenuCommand(title: "高亮所选", keyEquivalent: nil, in: $0)
            }
            let menuHasAnnotate = annotateItem != nil
            let menuHasHighlight = highlightItem != nil
            let shortcutOK = annotateItem?.keyEquivalent == "b"
                && annotateItem?.keyEquivalentModifierMask.contains([.command, .option]) == true
            check(menuReady && menuHasAnnotate && menuHasHighlight && shortcutOK, "主菜单入口",
                  "添加批注=\(menuHasAnnotate) 高亮所选=\(menuHasHighlight) ⌥⌘B=\(shortcutOK) 键等价=\(annotateItem?.keyEquivalent ?? "nil") 修饰键=\(annotateItem?.keyEquivalentModifierMask.rawValue ?? 0)")

            // 二、真实 EditorTextView 选区 + 真实松开鼠标事件 → 选区浮层出现，不抢焦点、不动位置。
            let body = annotationFlowBody
            let quoteRange = (body as NSString).range(of: annotationFlowQuote)
            guard quoteRange.location != NSNotFound,
                  let selection = AnnotationSelection.capture(
                      text: body, range: quoteRange, sourceId: source.id, sourceTitle: source.title
                  )
            else {
                log("判定=不通过 原文里找不到选区夹具")
                fflush(stdout)
                return
            }
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(editor)
            let scrollBefore = editor.enclosingScrollView?.contentView.bounds.origin ?? .zero
            editor.setSelectedRange(quoteRange)
            let sentMouseUp = mouseUp(editor, in: window, range: quoteRange)
            let toolbarShown = await waitUntil {
                activePanel() != nil && (activePanel()?.frame.height ?? 0) <= AnnotationPopoverLayout.toolbarSize.height + 2
            }
            check(sentMouseUp && toolbarShown, "选区浮层出现",
                  "选区=\(NSStringFromRange(editor.selectedRange())) 面板高=\(activePanel()?.frame.height ?? -1)")
            check(window.firstResponder === editor, "浮层不抢焦点", "第一响应者=\(String(describing: window.firstResponder.map { type(of: $0) }))")
            let scrollAfter = editor.enclosingScrollView?.contentView.bounds.origin ?? .zero
            check(scrollAfter == scrollBefore, "显示浮层不改阅读位置", "滚动=\(scrollAfter)")
            if path != nil { capture("annotation-01-toolbar") }

            // 三、主菜单「添加批注…」→ 就地输入框自动聚焦；输入草稿后 Esc 收起，storage 保留草稿。
            let annotateMenu = await contextMenuAction("添加批注…", editor: editor, in: window, range: quoteRange)
            let openedComposer = await waitUntil {
                activePanel().flatMap { findComposer($0.contentView) } != nil
            }
            guard annotateMenu, openedComposer,
                  let panel = activePanel(),
                  let composer = findComposer(panel.contentView)
            else {
                log("判定=不通过 右键菜单「添加批注…」没打开就地输入框")
                fflush(stdout)
                return
            }
            let focused = await waitUntil { composer.window?.firstResponder === composer }
            check(focused, "输入框自动聚焦", "第一响应者=\(String(describing: composer.window?.firstResponder.map { type(of: $0) }))")
            // 输入前：空态占位 + 保存禁用；独立浮层与主窗各拍一张（captureAll 自动编号）。
            await wait(0.35)
            activePanel()?.contentView?.layoutSubtreeIfNeeded()
            let firstPopover = popover(for: editor)
            check(firstPopover?.mode == .composer && composer.string.isEmpty, "输入框空态", "内容=\(composer.string.debugDescription)")
            check(firstPopover?.canSaveCurrentDraft == false, "空态禁用保存", "可保存=\(firstPopover?.canSaveCurrentDraft ?? true)")
            let emptyPanelSize = activePanel()?.frame.size ?? .zero
            check(abs(emptyPanelSize.width - AnnotationPopoverLayout.composerWidth) < 2
                    && abs(emptyPanelSize.height - AnnotationPopoverLayout.composerCompactHeight) < 2,
                  "输入框紧凑尺寸", "尺寸=\(Int(emptyPanelSize.width))x\(Int(emptyPanelSize.height))")
            if path != nil { capture("annotation-02-composer-empty") }
            composer.insertText("临时草稿", replacementRange: composer.selectedRange())
            await wait(0.15)
            if let esc = key("\u{1b}", 53, [], window: composer.window) {
                composer.keyDown(with: esc)
            }
            await wait(0.25)
            let draftRestored = app.restoreAnnotationDraft(for: selection.anchor)?.body
            let countAfterEsc = (try? app.repo.annotations().count) ?? -1
            check(activePanel() == nil, "Esc 收起输入框")
            check(draftRestored == "临时草稿", "Esc 保留本地草稿", "草稿=\(draftRestored ?? "nil")")
            check(countAfterEsc == 0, "打开/取消/暂存不建记录", "条数=\(countAfterEsc)")

            // 四、重新打开同一选区 → 恢复草稿 → Enter 换行 → ⌘↩ 保存到真实存储。
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(editor)
            editor.setSelectedRange(quoteRange)
            let reopenMenu = await contextMenuAction("添加批注…", editor: editor, in: window, range: quoteRange)
            let reopened = await waitUntil {
                activePanel().flatMap { findComposer($0.contentView) } != nil
            }
            guard reopenMenu, reopened, let composer2 = activePanel().flatMap({ findComposer($0.contentView) }) else {
                log("判定=不通过 重新打开输入框失败")
                fflush(stdout)
                return
            }
            await wait(0.25)
            check(composer2.string == "临时草稿", "重新打开恢复草稿", "内容=\(composer2.string.debugDescription)")
            let titleLine = "第一句自测标题。正文\(annotationFlowToken)"
            composer2.setSelectedRange(NSRange(location: 0, length: (composer2.string as NSString).length))
            composer2.insertText(titleLine, replacementRange: composer2.selectedRange())
            await wait(0.15)
            check(composer2.string == titleLine, "真实输入落到输入框",
                  "输入=\(composer2.string.debugDescription)")
            if let ret = key("\r", 36, [], window: composer2.window) {
                composer2.keyDown(with: ret)
            }
            await wait(0.15)
            let afterReturn = composer2.string
            let expectedAfterReturn = titleLine + "\n"
            check(afterReturn == expectedAfterReturn, "Enter 只在原文本末尾新增换行",
                  "换行前长度=\(titleLine.count) 换行后=\(afterReturn.debugDescription)")
            let secondLine = "第二行 [[自测目标]] #自测标签"
            composer2.insertText(secondLine, replacementRange: composer2.selectedRange())
            await wait(0.18)
            let expectedBody = expectedAfterReturn + secondLine
            check(composer2.string == expectedBody, "第二行接在换行之后",
                  "输入框内容=\(composer2.string.debugDescription)")
            // 正式保存前：两行含双链/标签、保存可用；再拍展开态与收起。
            let secondPopover = popover(for: editor)
            check(secondPopover?.canSaveCurrentDraft == true,
                  "输入两行后保存可用", "可保存=\(secondPopover?.canSaveCurrentDraft ?? false) 内容=\(composer2.string.debugDescription)")
            await wait(0.3)
            activePanel()?.contentView?.layoutSubtreeIfNeeded()
            if path != nil { capture("annotation-03-composer-filled") }
            secondPopover?.toggleExpanded()
            await wait(0.35)
            activePanel()?.contentView?.layoutSubtreeIfNeeded()
            let expandedSize = activePanel()?.frame.size ?? .zero
            check(secondPopover?.isExpanded == true
                    && expandedSize.height > emptyPanelSize.height + 20,
                  "输入框可展开", "尺寸=\(Int(expandedSize.width))x\(Int(expandedSize.height))")
            if path != nil { capture("annotation-04-composer-expanded") }
            secondPopover?.toggleExpanded()
            await wait(0.3)
            let collapsedSize = activePanel()?.frame.size ?? .zero
            check(secondPopover?.isExpanded == false
                    && abs(collapsedSize.height - AnnotationPopoverLayout.composerCompactHeight) < 2,
                  "输入框收起回紧凑高度", "尺寸=\(Int(collapsedSize.width))x\(Int(collapsedSize.height)) 内容=\(composer2.string.debugDescription)")
            if let save = key("\r", 36, [.command], window: composer2.window) {
                composer2.keyDown(with: save)
            }
            let savedOnce = await waitUntil { (try? app.repo.annotations().count) == 1 && activePanel() == nil }
            let savedNotes = (try? app.repo.annotations()) ?? []
            let first = savedNotes.first
            check(savedOnce && first != nil, "⌘↩ 保存成功并收起", "条数=\(savedNotes.count)")
            check(first?.title == "第一句自测标题", "首句定标题", "标题=\(first?.title ?? "nil")")
            check(first?.body == expectedBody, "保存正文保留 Markdown/双链/标签",
                  "正文=\(first?.body.debugDescription ?? "nil")")
            check(first?.annotationAnchor?.quote == annotationFlowQuote, "锚点取当前选区",
                  "引文=\(first?.annotationAnchor?.quote ?? "nil") 位置=\(first?.annotationAnchor?.location ?? -1)")
            check((try? app.repo.note(id: source.id))?.body == body, "批注不改原文")
            let draftAfterSave = app.restoreAnnotationDraft(for: selection.anchor)
            check(draftAfterSave == nil, "保存成功清掉可恢复草稿")
            if let id = first?.id {
                let file = app.repo.vaultURL.appendingPathComponent("annotations/\(id).md")
                check(FileManager.default.fileExists(atPath: file.path), "批注落 vault", "路径=\(file.lastPathComponent)")
            }
            let marksShown = await waitUntil { findSourceEditor(in: window)?.annotationMarks.count == 1 }
            check(marksShown, "原文立即画高亮", "marks=\(findSourceEditor(in: window)?.annotationMarks.count ?? -1)")
            if path != nil { capture("annotation-05-saved") }

            // 五、重新打开同一选区写新批注：新输入会话不能命中上次提交标记。
            guard let editor2 = findSourceEditor(in: window) else {
                log("判定=不通过 保存后找不到正文编辑器")
                fflush(stdout)
                return
            }
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(editor2)
            editor2.setSelectedRange(quoteRange)
            let secondMenu = await contextMenuAction("添加批注…", editor: editor2, in: window, range: quoteRange)
            let secondOpened = await waitUntil {
                activePanel().flatMap { findComposer($0.contentView) } != nil
            }
            guard secondMenu, secondOpened, let composer3 = activePanel().flatMap({ findComposer($0.contentView) }) else {
                log("判定=不通过 重新打开同一选区失败")
                fflush(stdout)
                return
            }
            await wait(0.25)
            check(composer3.string.isEmpty, "重新打开同一选区是空输入", "内容=\(composer3.string.debugDescription)")
            composer3.insertText("第二条自测批注。另写一条。", replacementRange: composer3.selectedRange())
            await wait(0.15)
            if let save = key("\r", 36, [.command], window: composer3.window) {
                composer3.keyDown(with: save)
            }
            let savedTwice = await waitUntil { (try? app.repo.annotations().count) == 2 && activePanel() == nil }
            let notesAfterSecond = (try? app.repo.annotations()) ?? []
            check(savedTwice, "重新打开后可写第二条", "条数=\(notesAfterSecond.count)")
            check(Set(notesAfterSecond.map(\.id)).count == 2, "两条批注 ID 不同")

            // 六、另一选区 → 菜单「高亮所选」立即保存纯高亮。
            guard let editor3 = findSourceEditor(in: window) else {
                log("判定=不通过 高亮前找不到正文编辑器")
                fflush(stdout)
                return
            }
            let otherRange = (body as NSString).range(of: annotationFlowOtherQuote)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(editor3)
            editor3.setSelectedRange(otherRange)
            _ = mouseUp(editor3, in: window, range: otherRange)
            await wait(0.25)
            let highlightMenu = await contextMenuAction("高亮所选", editor: editor3, in: window, range: otherRange)
            let highlighted = await waitUntil {
                ((try? app.repo.annotations().count) ?? 0) == 3 && activePanel() == nil
            }
            let notesAfterHighlight = (try? app.repo.annotations()) ?? []
            let pure = notesAfterHighlight.filter(\.isPureHighlight)
            check(highlightMenu && highlighted, "高亮所选立即保存", "条数=\(notesAfterHighlight.count)")
            check(pure.count == 1 && pure.first?.annotationAnchor?.quote == annotationFlowOtherQuote,
                  "纯高亮正文为空并区分", "纯高亮=\(pure.count) 引文=\(pure.first?.annotationAnchor?.quote ?? "nil")")
            check((try? app.repo.note(id: source.id))?.body == body, "高亮不改原文")

            // 七、切换笔记再打开：批注/高亮仍在，真实编辑器重新画出 3 条标记。
            app.select(other.id)
            await wait(0.7)
            if path != nil { capture("annotation-06-switched") }
            app.select(source.id)
            await wait(0.9)
            guard let reopenedWindow = mainWindow() ?? Optional(window),
                  let reopenedEditor = findSourceEditor(in: reopenedWindow)
            else {
                log("判定=不通过 切换回来找不到正文编辑器")
                fflush(stdout)
                return
            }
            let reopenedBody = reopenedEditor.string
            let marksRestored = await waitUntil { reopenedEditor.annotationMarks.count == 3 }
            check(reopenedBody == body, "切换回来原文不变")
            check(marksRestored, "重新打开画出 3 条标记",
                  "marks=\(reopenedEditor.annotationMarks.count) 纯高亮=\(reopenedEditor.annotationMarks.filter(\.isPureHighlight).count)")
            if path != nil { capture("annotation-07-reopened") }

            // 七之二、点批注左缘 2 pt 标记（真实 mouseDown + mouseUp）：重叠两条全部列出。
            let overlapping = Dictionary(grouping: reopenedEditor.annotationMarks, by: { $0.anchor.quote })
                .values.first(where: { $0.count > 1 })
            if let mark = overlapping?.first,
               let marker = reopenedEditor.annotationMarkerRects(for: mark).first {
                reopenedWindow.makeKeyAndOrderFront(nil)
                reopenedWindow.makeFirstResponder(reopenedEditor)
                reopenedEditor.setSelectedRange(NSRange(location: 0, length: 0))
                let markerPoint = NSPoint(x: marker.midX, y: marker.midY)
                let sentDown = mouseDown(reopenedEditor, in: reopenedWindow, at: markerPoint)
                let sentUp = mouseUp(reopenedEditor, in: reopenedWindow, at: markerPoint)
                let viewerShown = await waitUntil {
                    activePanel() != nil && popover(for: reopenedEditor)?.mode == .viewer
                }
                let viewerCount = popover(for: reopenedEditor)?.viewerMarks.count ?? -1
                check(sentDown && sentUp && viewerShown && viewerCount == (overlapping?.count ?? -1) && viewerCount >= 2,
                      "点左缘标记查看重叠批注", "浮层=\(viewerShown ? "显示" : "未显示") 条数=\(viewerCount) 标记=\(NSStringFromRect(marker))")
                await wait(0.3)
                activePanel()?.contentView?.layoutSubtreeIfNeeded()
                if path != nil { capture("annotation-08-viewer") }
                popover(for: reopenedEditor)?.hide()
                await wait(0.2)
            } else {
                check(false, "点左缘标记查看重叠批注", "找不到重叠标记")
            }

            // 七之三、只读剪藏阅读版：拖选仍弹选区工具栏，不写正文。
            if let clip = app.clipSummaries.first(where: { $0.title.hasPrefix(annotationFlowClipTitle) }) {
                app.selectModule(.clips)
                app.applyScope(.clip(.all))
                app.select(clip.id)
                await wait(0.9)
                if let clipWindow = mainWindow(),
                   let clipEditor = editors(in: clipWindow).first(where: {
                       !$0.isEditable && $0.string.contains(annotationFlowClipQuote)
                   }) {
                    let clipRange = (clipEditor.string as NSString).range(of: annotationFlowClipQuote)
                    clipWindow.makeKeyAndOrderFront(nil)
                    clipEditor.setSelectedRange(clipRange)
                    let sentClipUp = mouseUp(clipEditor, in: clipWindow, range: clipRange)
                    let clipToolbarShown = await waitUntil {
                        activePanel() != nil && popover(for: clipEditor)?.mode == .toolbar
                    }
                    let clipQuote = popover(for: clipEditor)?.selection?.anchor.quote
                    check(sentClipUp && clipToolbarShown && clipQuote == annotationFlowClipQuote,
                          "只读剪藏选区弹工具栏", "选区=\(NSStringFromRange(clipRange)) 引文=\(clipQuote ?? "nil")")
                    check((try? app.repo.note(id: clip.id))?.body == annotationFlowClipBody, "只读剪藏正文未被改写")
                    await wait(0.3)
                    activePanel()?.contentView?.layoutSubtreeIfNeeded()
                    if path != nil { capture("annotation-09-clip-toolbar") }
                    popover(for: clipEditor)?.hide()
                    await wait(0.2)
                } else {
                    check(false, "只读剪藏选区弹工具栏", "找不到只读剪藏编辑器")
                }
            } else {
                check(false, "只读剪藏选区弹工具栏", "缺少只读剪藏夹具")
            }

            // 八、批注模块检索刚写的唯一词：搜索不自动切走正在读的笔记；之后走正常结果选择路径
            // （侧栏命中行 / 上下键同一 `app.select`）打开实际命中项，左栏与主区一致再截图。
            app.selectModule(.annotation)
            app.applyScope(.annotation(.all))
            await wait(0.5)
            if let pureID = pure.first?.id { app.select(pureID) }
            await wait(0.5)
            let readingBeforeSearch = app.selection
            let readingTitle = app.current?.title ?? "nil"
            app.searchQuery = annotationFlowToken
            await wait(0.5)
            let rows = app.annotationRows()
            let hit = rows.first { $0.id == first?.id }
            let context = hit?.searchContexts.first { $0.field == .body }?.context ?? ""
            let summaryIds = app.visibleSummaries().map(\.id)
            check(app.selection == readingBeforeSearch && app.current?.id == readingBeforeSearch,
                  "搜索不自动切走正在读的笔记",
                  "搜索前=\(readingTitle) 搜索后=\(app.current?.title ?? "nil") 选中=\(app.selection ?? "nil")")
            check(rows.count == 1 && hit != nil && rows.first?.id == hit?.id, "检索命中刚写的批注", "行数=\(rows.count)")
            check(context.contains(annotationFlowToken), "搜索命中带关键词上下文", "上下文=\(context)")
            check(hit?.matchedLabels.contains("命中正文") == true, "命中字段标注", "字段=\(hit?.matchedLabels ?? [])")
            check(!rows.contains(where: { $0.id == pure.first?.id }), "纯高亮不混入搜索")
            check(summaryIds == rows.map(\.id), "键盘/可见摘要与搜索行一致", "可见=\(summaryIds)")
            let keyboardTarget = RefinedSelection.step(current: app.selection, ids: rows.map(\.id), delta: 1)
            check(keyboardTarget == hit?.id, "上下键按命中列表选择", "上下键目标=\(keyboardTarget ?? "nil") 命中=\(hit?.id ?? "nil")")
            if let target = keyboardTarget ?? hit?.id {
                app.select(target)
                await wait(0.8)
            }
            let mainText = mainWindow().map { main in
                editors(in: main).map(\.string).joined(separator: "\n")
            } ?? ""
            check(app.selection == hit?.id && app.current?.id == hit?.id && app.annotationRows().first?.id == hit?.id,
                  "结果选择后左栏与主区一致",
                  "选中=\(app.selection ?? "nil") 主区=\(app.current?.title ?? "nil") 左栏=\(app.annotationRows().first?.title ?? "nil")")
            check(mainText.contains(annotationFlowToken), "主区打开实际命中项正文", "正文含唯一词=\(mainText.contains(annotationFlowToken))")
            if path != nil { capture("annotation-10-search") }

            if failures.isEmpty {
                log("判定=通过 全部检查通过")
            } else {
                log("判定=不通过 失败项=\(failures.joined(separator: ","))")
            }
            fflush(stdout)
        }
    }

    /// 窗口里的全部 `EditorTextView`（AI 气泡、编辑区、剪藏阅读都算）。
    @MainActor
    private static func collectEditorTextViews(in view: NSView, into out: inout [EditorTextView]) {
        if let editor = view as? EditorTextView { out.append(editor) }
        for sub in view.subviews { collectEditorTextViews(in: sub, into: &out) }
    }

    /// 仅用于取证：`SILVICS_CONFLICT_DEMO=1` 塞一组冲突并打开冲突面板，
    /// 值为 `merge` 时再自动跑一次 LLM 合并，便于截图「合并结果 + diff」。
    @MainActor
    static func seedConflictDemo(_ app: AppState) {
        guard let mode = ProcessInfo.processInfo.environment["SILVICS_CONFLICT_DEMO"] else { return }
        let base = """
        第一段：写作工具的核心指标是每次开口的摩擦。
        第二段：间隔重复优于集中突击。
        第三段：结论先写下来，再补理由。
        """
        let ours = base.replacingOccurrences(of: "第二段：间隔重复优于集中突击。",
                                             with: "第二段：间隔重复优于集中突击，但每天只能练 20 分钟。")
        let theirs = base.replacingOccurrences(of: "第二段：间隔重复优于集中突击。",
                                               with: "第二段：间隔重复优于集中突击，前提是总时长相同。")
        app.refreshProviders()
        if app.providerSettings.providers.isEmpty, let preset = ProviderPresets.named("magpie（本地）") {
            let config = preset.config()
            _ = app.saveProvider(config, secret: nil)
            app.bindProvider(.chat, to: config.id)
        }
        app.debugSetConflicts([
            VaultConflict(noteId: "demo-1", title: "间隔重复优于集中突击", base: base, ours: ours, theirs: theirs)
        ])
        app.isShowingConflicts = true

        guard mode == "merge" else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            let conflict = VaultConflict(noteId: "demo-1", title: "间隔重复优于集中突击",
                                         base: base, ours: ours, theirs: theirs)
            Task {
                if case .success = await app.resolveConflictWithLLM(conflict) {
                    print("[Silvics] conflict demo merged")
                }
            }
        }
    }

    /// 仅用于取证：模拟两台设备改同一个笔记文件造成冲突，再用 magpie 的对话模型合并。
    ///
    /// `SILVICS_CONFLICT_DRILL=1`。流程：建裸仓 → 两个 clone → 同样两行改成不同内容 →
    /// 一个 push、另一个 fetch → 用 `LineMerge` 复现冲突 → 交给 `ConflictResolver`。
    @MainActor
    static func runConflictDrill(_ app: AppState) {
        guard ProcessInfo.processInfo.environment["SILVICS_CONFLICT_DRILL"] == "1" else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("silvics-drill")
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            var logText = ""
            func log(_ line: String) {
                logText += line + "\n"
                print(line)
            }
            func flushLog() {
                try? logText.write(to: root.appendingPathComponent("drill.log"), atomically: true, encoding: .utf8)
            }

            func git(_ cwd: URL, _ args: [String]) -> String {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
                p.arguments = args
                p.currentDirectoryURL = cwd
                let pipe = Pipe()
                p.standardOutput = pipe
                p.standardError = pipe
                try? p.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                return String(decoding: data, as: UTF8.self)
            }

            let bare = root.appendingPathComponent("remote.git")
            _ = git(root, ["init", "--bare", "-q", bare.path])

            let base = """
            第一段：这是共同基线。
            第二段：间隔重复优于集中突击。
            第三段：结尾。
            """

            let deviceA = root.appendingPathComponent("deviceA")
            _ = git(root, ["clone", "-q", bare.path, deviceA.path])
            _ = git(deviceA, ["config", "user.email", "a@local"])
            _ = git(deviceA, ["config", "user.name", "A"])
            _ = git(deviceA, ["checkout", "-q", "-b", "main"])
            let noteFile = deviceA.appendingPathComponent("notes/n1.md")
            try? FileManager.default.createDirectory(at: noteFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? base.write(to: noteFile, atomically: true, encoding: .utf8)
            _ = git(deviceA, ["add", "-A"])
            _ = git(deviceA, ["commit", "-q", "-m", "base"])
            _ = git(deviceA, ["push", "-q", "origin", "main"])

            let deviceB = root.appendingPathComponent("deviceB")
            _ = git(root, ["clone", "-q", "-b", "main", bare.path, deviceB.path])
            _ = git(deviceB, ["config", "user.email", "b@local"])
            _ = git(deviceB, ["config", "user.name", "B"])

            // A 改第二段
            let oursA = base.replacingOccurrences(of: "第二段：间隔重复优于集中突击。",
                                                  with: "第二段：间隔重复优于集中突击，但每天只能练 20 分钟。")
            try? oursA.write(to: noteFile, atomically: true, encoding: .utf8)
            _ = git(deviceA, ["commit", "-q", "-am", "A 改"])
            _ = git(deviceA, ["push", "-q"])

            // B 改同一段，内容不同
            let theirsB = base.replacingOccurrences(of: "第二段：间隔重复优于集中突击。",
                                                    with: "第二段：间隔重复优于集中突击，前提是总时长相同。")
            let noteFileB = deviceB.appendingPathComponent("notes/n1.md")
            try? theirsB.write(to: noteFileB, atomically: true, encoding: .utf8)
            _ = git(deviceB, ["commit", "-q", "-am", "B 改"])
            _ = git(deviceB, ["fetch", "-q"])

            let conflictOurs = theirsB
            let conflictTheirs = oursA
            let merge = LineMerge.merge(base: base, ours: conflictOurs, theirs: conflictTheirs)
            log("[drill] 两台设备改了同一段")
            log("[drill] LineMerge 干净合并: \(merge?.isClean ?? false) 冲突数: \(merge?.conflictCount ?? -1)")

            let conflict = VaultConflict(noteId: "n1", title: "设备 A / B 同改一段",
                                         base: base, ours: conflictOurs, theirs: conflictTheirs)
            let provider = ProviderPresets.named("magpie（本地）")!.config()

            let semaphore = DispatchSemaphore(value: 0)
            Task {
                let started = CFAbsoluteTimeGetCurrent()
                let result = await ConflictResolver.resolve(conflict, provider: provider, key: "")
                let ms = Int((CFAbsoluteTimeGetCurrent() - started) * 1000)
                switch result {
                case .success(let text):
                    log("[drill] LLM 合并成功 (\(ms) ms)：")
                    log(text)
                case .failure(let error):
                    log("[drill] LLM 合并失败 (\(ms) ms)：\(error.message)")
                }
                semaphore.signal()
            }
            semaphore.wait()
            flushLog()
        }
    }

    /// 仅用于取证：加一个假的 OpenAI 配置，验证 Keychain 写入与「已配置密钥」状态。
    @MainActor
    static func seedDemoProvider(_ app: AppState) {
        app.refreshProviders()
        guard app.providerSettings.providers.isEmpty,
              let preset = ProviderPresets.named("OpenAI") else { return }
        let config = preset.config()
        let errors = app.saveProvider(config, secret: "sk-demo-invalid-0000")
        if errors.isEmpty {
            app.bindProvider(.chat, to: config.id)
            print("[Silvics] seeded demo provider")
        } else {
            print("[Silvics] seed provider failed: \(errors)")
        }
    }

    private static func findTextView(in view: NSView) -> NSTextView? {
        if let textView = view as? NSTextView { return textView }
        for sub in view.subviews {
            if let found = findTextView(in: sub) { return found }
        }
        return nil
    }

    /// 所有 NSTextView（含编辑区与搜索框的 field editor）。
    private static func textViews(in view: NSView, into out: inout [NSTextView]) {
        if let textView = view as? NSTextView { out.append(textView) }
        for sub in view.subviews { textViews(in: sub, into: &out) }
    }

    /// 仅用于取证：`SILVICS_WEBSEARCH_PROBE=1` 真跑一次设置页的「试一次检索」，拍结果落地的样子。
    ///
    /// 走真实网络（Exa 免 key 公共 MCP → DuckDuckGo → degoog），耗时几秒到几十秒不定，
    /// 因此不能按 `schedule()` 那个固定延迟拍：图里必须是结果已落地的那一瞬。
    /// 命中哪条通道、几条、哪些失败都打印出来，报告直接引这份输出。
    static var webSearchProbeRequested: Bool {
        ProcessInfo.processInfo.environment["SILVICS_WEBSEARCH_PROBE"] == "1"
    }

    @MainActor
    static func runWebSearchProbe(_ app: AppState, renderDelay: TimeInterval = 1.0) {
        guard webSearchProbeRequested else { return }
        Task { @MainActor in
            await app.probeWebSearch()
            switch app.webSearchProbe {
            case .success(let provider, let results):
                print("[websearch-probe] 命中 \(provider.displayName) 通道，返回 \(results.count) 条")
                for (index, result) in results.enumerated() {
                    print("[websearch-probe]   \(index + 1). \(result.title) — \(result.url)")
                }
            case .failure(let failures):
                print("[websearch-probe] 全部通道失败："
                    + failures.map { "\($0.provider.displayName)：\($0.reason)" }.joined(separator: "；"))
            case .idle, .running:
                print("[websearch-probe] 没拿到结果")
            }
            fflush(stdout)
            guard let path else { return }
            // 结果落地后 SwiftUI 还要再排一轮，等它排完再拍。
            try? await Task.sleep(nanoseconds: UInt64(renderDelay * 1_000_000_000))
            captureAll(to: path)
        }
    }

    /// 仅用于取证：摆出关于页更新区的各个状态。
    ///
    /// 只看 `SILVICS_UPDATE_STATE`，其余取值不动。`AUTO` 只改内存里的开关，
    /// 不调用 `setAutoUpdateEnabled`，避免把取证偏好写进真实 UserDefaults。
    @MainActor
    private static func seedUpdateDemoState(_ app: AppState) {
        guard let raw = ProcessInfo.processInfo.environment["SILVICS_UPDATE_STATE"] else { return }
        let auto = ProcessInfo.processInfo.environment["SILVICS_UPDATE_AUTO"] == "1"
        let current = app.updates.currentVersion
        let preview = ProcessInfo.processInfo.environment["SILVICS_UPDATE_VERSION"]
            .flatMap(AppUpdateVersion.init) ?? AppUpdateVersion(
                major: current.major,
                minor: current.minor,
                patch: current.patch + 1
            )!
        let release = AppUpdateRelease.debugPreview(version: preview)
        let phase: AppUpdatePhase
        switch raw {
        case "checking": phase = .checking
        case "current": phase = .upToDate(current)
        case "available": phase = .available(release)
        case "downloading": phase = .downloading(release)
        case "verifying": phase = .verifying(release)
        case "preparing": phase = .preparing(release)
        case "ready": phase = .ready(release, automatic: auto)
        case "error":
            phase = .failed(AppUpdateFailure(
                message: "下载失败：网络请求失败（已超时）。当前版本仍可使用。",
                release: release
            ))
        default: phase = .idle
        }
        app.updates.seedDebugPhase(phase, autoEnabled: auto, downloadProgress: raw == "downloading" ? 0.42 : nil)
    }

    /// 仅用于取证：`SILVICS_SETTINGS_SCROLL=<0…1>` 把设置窗详页滚到给定比例。
    ///
    /// 设置窗最高只能撑到屏幕高度，而 AI 页的长表单（提示词、上下文、Agent、记忆、技能库、
    /// 最近变更）一屏装不下：同一份状态按比例滚两次，各拍一张再拼。
    /// 只在设了 `SILVICS_SETTINGS_SCROLL` 时动手，其余取证场景不受影响。
    @MainActor
    static func applySettingsScrollProbe(after delay: TimeInterval = 1.6) {
        guard let raw = ProcessInfo.processInfo.environment["SILVICS_SETTINGS_SCROLL"],
              let fraction = Double(raw) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard let window = NSApp.windows.first(where: { $0.windowController is SettingsWindowController }),
                  let content = window.contentView,
                  let scroll = widestDocumentScrollView(in: content)
            else {
                print("[settings-scroll] 找不到设置窗或它的滚动视图，跳过")
                return
            }
            let clip = scroll.contentView
            let span = (scroll.documentView?.bounds.height ?? 0) - clip.bounds.height
            let offset = min(max(fraction, 0), 1) * max(span, 0)
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: offset))
            scroll.reflectScrolledClipView(clip)
            print("[settings-scroll] y=\(Int(offset)) 文档高=\(Int(scroll.documentView?.bounds.height ?? 0))"
                + " 可视高=\(Int(clip.bounds.height))")
            fflush(stdout)
        }
    }

    /// 文档最高的那个滚动视图。设置窗里还有侧栏与几个 `TextEditor`，它们的文档都短得多。
    private static func widestDocumentScrollView(in view: NSView) -> NSScrollView? {
        var found: [NSScrollView] = []
        var queue = [view]
        while let next = queue.popLast() {
            if let scroll = next as? NSScrollView { found.append(scroll) }
            queue.append(contentsOf: next.subviews)
        }
        return found.max { ($0.documentView?.bounds.height ?? 0) < ($1.documentView?.bounds.height ?? 0) }
    }

    /// 仅用于取证：`SILVICS_SCROLL=<文本>` 把含该文本的位置滚进可见区。
    ///
    /// 内联图片演示的一篇里上半是本地图、下半是远程 / 缺失对照，一张窗口截图装不下，
    /// 靠它把要拍的那一段滚进屏幕（不拖动滚动条，也不能靠鼠标）。
    @MainActor
    static func applyScrollProbe(after delay: TimeInterval = 1.6) {
        guard let keyword = ProcessInfo.processInfo.environment["SILVICS_SCROLL"],
              !keyword.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard let textView = findEditorTextView() else {
                print("[scroll] 找不到编辑器，跳过")
                return
            }
            let ns = textView.string as NSString
            let range = ns.range(of: keyword)
            guard range.location != NSNotFound else {
                print("[scroll] 正文里找不到「\(keyword)」")
                return
            }
            textView.scrollRangeToVisible(range)
            print("[scroll] \(keyword) -> location=\(range.location)")
            fflush(stdout)
        }
    }

    /// 仅用于取证：`SILVICS_CARET=<文本>` 把光标放到含该文本的段落。
    ///
    /// 「光标行露源码」只能靠截图验收，而截图需要能指定光标位置。
    /// 走真实 `setSelectedRange` → `textViewDidChangeSelection` → 重刷标记可见性这条链路。
    @MainActor
    static func applyCaretProbe(after delay: TimeInterval = 1.4) {
        guard let keyword = ProcessInfo.processInfo.environment["SILVICS_CARET"], !keyword.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            var candidates: [NSTextView] = []
            for window in NSApp.windows where window.isVisible {
                if let content = window.contentView { textViews(in: content, into: &candidates) }
            }
            for textView in candidates {
                let range = (textView.string as NSString).range(of: keyword)
                guard range.location != NSNotFound else { continue }
                textView.window?.makeFirstResponder(textView)
                // `SILVICS_CARET_SELECT=1` 时选中关键字：截图里能看出是哪一行「露源码」。
                let length = ProcessInfo.processInfo.environment["SILVICS_CARET_SELECT"] == "1"
                    ? range.length : 0
                textView.setSelectedRange(NSRange(location: range.location, length: length))
                print("[caret] \"\(keyword)\" -> location=\(range.location) length=\(length)")
                return
            }
            print("[caret] 可见文本视图里找不到「\(keyword)」")
        }
    }

    /// 仅取证：`SILVICS_TYPE=<文本>` 在真编辑器里逐字键入，走真实 `insertText` / `insertNewline` 链路。
    ///
    /// 为什么需要：回车续行、`[[]]` 这类问题只在「光标 + 键入」之后才出现，
    /// 光把成品正文写进库（`SILVICS_SHOW=lists`）拍不到。
    ///
    /// - 文本里的 `\n` 当回车处理（环境变量写 `\\n`）。
    /// - `SILVICS_TYPE_AT=<关键字>`：先把光标挪到含该关键字的**行尾**，再开始键入。
    @MainActor
    static func typeIfRequested(_ app: AppState, after delay: TimeInterval = 1.2) {
        guard ProcessInfo.processInfo.environment["SILVICS_TYPE"] != nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard let textView = findEditorTextView() else {
                print("[type] 找不到编辑器，跳过")
                return
            }
            typeIntoEditor(textView, app: app)
        }
    }

    /// 把 `SILVICS_TYPE` 的文本键入给定编辑区。离屏通道直接调这个（那边没有窗口可查）。
    ///
    /// 键入会改正文，沙箱判定不放行就不敲。
    @MainActor
    static func typeIntoEditor(_ textView: EditorTextView, app: AppState) {
        guard let escaped = ProcessInfo.processInfo.environment["SILVICS_TYPE"], !escaped.isEmpty else { return }
        guard demoWritesAllowed(app) else { return }
        // 环境变量里写不了真换行，`\n` 两个字符当回车。
        let raw = escaped.replacingOccurrences(of: "\\n", with: "\n")
        // 插入点只在 key 窗口里画，而取证进程是后台启动的：先激活再键入，
        // 否则截出来的「光标可见」全是假阴性。
        NSApp.activate(ignoringOtherApps: true)
        textView.window?.makeKeyAndOrderFront(nil)
        textView.window?.makeFirstResponder(textView)
        if let anchor = ProcessInfo.processInfo.environment["SILVICS_TYPE_AT"], !anchor.isEmpty {
            let ns = textView.string as NSString
            let found = ns.range(of: anchor)
            if found.location != NSNotFound {
                let line = ns.paragraphRange(for: NSRange(location: found.location, length: 0))
                var end = line.location + line.length
                if end > line.location, ns.character(at: end - 1) == 0x0A { end -= 1 }
                textView.setSelectedRange(NSRange(location: end, length: 0))
            } else {
                print("[type] 找不到锚点「\(anchor)」，改从当前光标位置键入")
            }
        }
        for character in raw {
            if character == "\n" {
                textView.insertNewline(nil)
            } else {
                textView.insertText(String(character), replacementRange: textView.selectedRange())
            }
        }
        textView.layoutSubtreeIfNeeded()
        print("[type] 键入完成，正文尾部=\(String(textView.string.suffix(40)).debugDescription)")
        dumpEditorState(textView)
        fflush(stdout)
    }

    /// `SILVICS_TYPE_DUMP=1`：把键入后每段的字体、kern、缩进与列表/代码块区间写进日志。
    ///
    /// 只看截图分不清「行高不对」到底是不是字体变了，这里把属性值一并留成证据。
    @MainActor
    static func dumpEditorState(_ textView: EditorTextView) {
        guard ProcessInfo.processInfo.environment["SILVICS_TYPE_DUMP"] == "1" else { return }
        let ns = textView.string as NSString
        print("[dump] 列表标记 \(textView.listMarkers.count) 代码块 \(textView.codeBlockRanges.count) 源码态=\(textView.showsSource) 复选框 \(textView.todoCheckboxCount)")
        let manager = textView.textLayoutManager
        print("[dump] TextKit2=\(manager == nil ? "已退回 TextKit 1（textLayoutManager=nil）" : "ok") 文档区间=\(String(describing: manager?.documentRange)) 容器=\(String(describing: textView.textContainer.map { $0.size })) 视图=\(textView.bounds) 第一响应=\(textView.window?.firstResponder === textView)")
        if let manager {
            var fragments = 0
            manager.enumerateTextLayoutFragments(from: nil, options: [.ensuresLayout]) { _ in
                fragments += 1
                return true
            }
            print("[dump] 排版片段 \(fragments) 个")
        }
        for line in 0..<ns.components(separatedBy: "\n").count {
            let paragraph = ns.paragraphRange(for: NSRange(location: min(lineStart(ns, line), max(0, ns.length - 1)), length: 0))
            guard paragraph.location < ns.length else { continue }
            let font = textView.textStorage?.attribute(.font, at: paragraph.location, effectiveRange: nil) as? NSFont
            let kern = textView.textStorage?.attribute(.kern, at: paragraph.location, effectiveRange: nil)
            let style = textView.textStorage?.attribute(.paragraphStyle, at: paragraph.location, effectiveRange: nil) as? NSParagraphStyle
            let text = ns.substring(with: NSRange(location: paragraph.location, length: min(paragraph.length, 20)))
            print("[dump] 行\(line) 字体=\(font?.fontName ?? "nil")@\(font?.pointSize ?? 0) kern=\(String(describing: kern)) 缩进=\(style?.firstLineHeadIndent ?? -1) 首行高=\(String(describing: lineHeight(textView, at: paragraph.location))) 正文=\(text.debugDescription)")
        }
    }

    private static func lineStart(_ ns: NSString, _ line: Int) -> Int {
        var offset = 0
        var current = 0
        while current < line {
            let newline = ns.range(of: "\n", range: NSRange(location: offset, length: ns.length - offset))
            guard newline.location != NSNotFound else { break }
            offset = newline.location + 1
            current += 1
        }
        return offset
    }

    /// 某段第一视觉行的高度（pt）。
    @MainActor
    private static func lineHeight(_ textView: NSTextView, at location: Int) -> String {
        guard let manager = textView.textLayoutManager else { return "nil" }
        let ns = textView.string as NSString
        guard ns.length > 0 else { return "nil" }
        let clamped = min(max(0, location), ns.length - 1)
        let paragraph = ns.paragraphRange(for: NSRange(location: clamped, length: 0))
        guard let start = manager.location(manager.documentRange.location, offsetBy: paragraph.location),
              let end = manager.location(start, offsetBy: paragraph.length),
              let range = NSTextRange(location: start, end: end) else { return "nil" }
        manager.ensureLayout(for: range)
        var top = CGFloat.greatestFiniteMagnitude
        var bottom = -CGFloat.greatestFiniteMagnitude
        manager.enumerateTextSegments(in: range, type: .standard, options: []) { _, frame, _, _ in
            top = min(top, frame.minY)
            bottom = max(bottom, frame.maxY)
            return true
        }
        guard bottom > top else { return "nil" }
        return String(format: "%.2f", bottom - top)
    }

    /// 仅取证：`SILVICS_CURSOR_PROBE=1` 时每 0.5 秒打印一次指针状态。
    ///
    /// 指针形状截不进图（`screencapture -C` 在本机不画光标），
    /// 只能把「⌘ 按下 / 松开时指针是不是手型」写成日志当证据。
    @MainActor
    static func startCursorProbe(interval: TimeInterval = 0.5, ticks: Int = 600) {
        guard ProcessInfo.processInfo.environment["SILVICS_CURSOR_PROBE"] != nil else { return }
        var remaining = ticks
        Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { timer in
            remaining -= 1
            if remaining <= 0 { timer.invalidate() }
            Task { @MainActor in
                var reports: [String] = []
                for window in NSApp.windows where window.isVisible {
                    guard let content = window.contentView else { continue }
                    var views: [NSTextView] = []
                    textViews(in: content, into: &views)
                    for case let editor as EditorTextView in views {
                        reports.append(editor.debugCursorReport())
                    }
                }
                // 写文件不用 print：stdout 重定向到文件是块缓冲，探针会看不到。
                DebugLog.write("[cursor-probe] " + reports.joined(separator: " | "))
            }
        }
    }

    /// 把编辑区滚到正文末尾。撤销前后都用同一个锚点，截图才能逐像素对比。
    @MainActor
    static func scrollToEnd(_ textView: NSTextView) {
        let end = (textView.string as NSString).length
        textView.scrollRangeToVisible(NSRange(location: end, length: 0))
    }

    /// 立刻把主窗口写成 PNG。撤销演练用它取「键入后 / 撤销后 / 重做后」三张图。
    @MainActor
    static func captureNow(prefix: String, tag: String) {
        let path = "\(prefix)/\(tag).png"
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            captureAll(to: path)
        }
    }

    /// 延迟后把所有可见窗口写成 PNG。
    ///
    /// `SILVICS_CAPTURE_DELAY=<秒>` 改默认的 2.2 s：验「提示条会自己消失」这类要等一会儿的
    /// 场景，得把快门放到消失之后（issue #97 第 3 项）。
    @MainActor
    static func schedule(after delay: TimeInterval = 2.2) {
        guard let path else { return }
        // 真网络探测的图由 `runWebSearchProbe` 在结果落地后自己拍：
        // 固定 2.2 s 那时通道还没回，拍到的会是「正在检索…」。
        if webSearchProbeRequested { return }
        let wait = Double(ProcessInfo.processInfo.environment["SILVICS_CAPTURE_DELAY"] ?? "") ?? delay
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            captureAll(to: path)
        }
    }

    @MainActor
    private static func captureAll(to path: String) {
        // 仅取证：`SILVICS_CAPTURE_WEBSNAP=1` 时用 `WKWebView.takeSnapshot` 把隔离快照
        // 的内容画回窗口图里（离屏 `cacheDisplay` / `dataWithPDF` 拍不到 WebKit 的远程层）。
        if ProcessInfo.processInfo.environment["SILVICS_CAPTURE_WEBSNAP"] == "1" {
            Task { @MainActor in await captureAllWithWebSnapshots(to: path) }
            return
        }
        captureAllSync(to: path)
    }

    @MainActor
    private static func captureAllSync(to path: String) {
        let windows = visibleCaptureWindows()
        guard !windows.isEmpty else {
            print("[Silvics] capture: 没有可见窗口")
            return
        }
        for (index, window) in windows.enumerated() {
            guard let content = window.contentView else { continue }
            let view = capturesWindowFrame ? (content.superview ?? content) : content
            let bounds = view.bounds
            let restored = Self.neutraliseEffectViews(in: view)
            let data = Self.pngData(of: view, bounds: bounds)
            Self.restore(restored)
            guard let data else { continue }
            let target = windows.count == 1 ? path : path.replacingOccurrences(of: ".png", with: "-\(index).png")
            writeCapture(data, to: target, bounds: bounds)
        }
    }

    @MainActor
    private static func visibleCaptureWindows() -> [NSWindow] {
        NSApp.windows.filter { $0.isVisible && $0.contentView != nil && ($0.contentView?.bounds.width ?? 0) > 80 }
    }

    @MainActor
    private static func writeCapture(_ data: Data, to target: String, bounds: NSRect) {
        let url = URL(fileURLWithPath: target)
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        do {
            try data.write(to: url)
            print("[Silvics] captured \(target) (\(Int(bounds.width))x\(Int(bounds.height)))")
        } catch {
            print("[Silvics] capture failed: \(error)")
        }
    }

    /// 窗口图 + `ClipSnapshotWebView` 自己的 `takeSnapshot`。坐标按窗口内容视图的缩放换算，
    /// 只替换隔离快照那块区域，其余像素来自同一张窗口图。
    @MainActor
    private static func captureAllWithWebSnapshots(to path: String) async {
        let windows = visibleCaptureWindows()
        guard !windows.isEmpty else {
            print("[Silvics] capture: 没有可见窗口")
            return
        }
        for (index, window) in windows.enumerated() {
            guard let content = window.contentView else { continue }
            let view = capturesWindowFrame ? (content.superview ?? content) : content
            let bounds = view.bounds
            let restored = Self.neutraliseEffectViews(in: view)
            let data = Self.pngData(of: view, bounds: bounds)
            Self.restore(restored)
            guard let data else { continue }
            var output = data
            let snapshots = snapshotWebViews(in: view)
            if !snapshots.isEmpty, let baseImage = NSImage(data: data),
               let baseCG = baseImage.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                let width = baseCG.width
                let height = baseCG.height
                if let ctx = CGContext(
                    data: nil,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) {
                    ctx.interpolationQuality = .high
                    ctx.draw(baseCG, in: CGRect(x: 0, y: 0, width: width, height: height))
                    let scaleX = CGFloat(width) / max(bounds.width, 1)
                    let scaleY = CGFloat(height) / max(bounds.height, 1)
                    for snapshot in snapshots {
                        guard let image = await webSnapshotImage(of: snapshot),
                              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
                        var rect = snapshot.convert(snapshot.bounds, to: view)
                        // SwiftUI 宿主视图多为 flipped：NSView 坐标从顶往下，CGContext 从底往上。
                        if view.isFlipped {
                            rect.origin.y = bounds.height - rect.origin.y - rect.height
                        }
                        ctx.draw(cg, in: CGRect(
                            x: rect.minX * scaleX, y: rect.minY * scaleY,
                            width: rect.width * scaleX, height: rect.height * scaleY
                        ))
                    }
                    if let composed = ctx.makeImage(),
                       let encoded = NSBitmapImageRep(cgImage: composed).representation(using: .png, properties: [:]) {
                        output = encoded
                    }
                }
            }
            let target = windows.count == 1 ? path : path.replacingOccurrences(of: ".png", with: "-\(index).png")
            writeCapture(output, to: target, bounds: bounds)
        }
    }

    @MainActor
    private static func snapshotWebViews(in view: NSView) -> [ClipSnapshotWebView] {
        guard !view.isHiddenOrHasHiddenAncestor else { return [] }
        var out: [ClipSnapshotWebView] = []
        if let snapshot = view as? ClipSnapshotWebView { out.append(snapshot) }
        for sub in view.subviews { out += snapshotWebViews(in: sub) }
        return out
    }

    @MainActor
    private static func webSnapshotImage(of view: ClipSnapshotWebView) async -> NSImage? {
        await withCheckedContinuation { continuation in
            view.takeSnapshot(with: nil) { image, _ in
                continuation.resume(returning: image)
            }
        }
    }

    /// `SILVICS_SELFTEST=ime`：模拟系统中文输入法连敲几个词，逐步打印各层正文。
    ///
    /// 输入法在 AppKit 层只做两件事：`setMarkedText`（组合态）与 `insertText`（上屏）。
    /// 按这个接口驱动真实的 `EditorTextView`，就会走 `textDidChange` → 重排样式 →
    /// 防抖保存 → SwiftUI 回灌这一整条链路，和真人敲拼音同路。
    ///
    /// 步间隔默认 0.8 s，比 500 ms 的防抖保存宽，好让保存与回灌落在两步之间。
    /// `SILVICS_IME_GAP` 可改间隔（秒）。
    @MainActor
    private static func runIMESelfTest(_ app: AppState, after delay: TimeInterval? = nil) {
        let env = ProcessInfo.processInfo.environment
        let delay = delay ?? Double(env["SILVICS_IME_DELAY"] ?? "") ?? 2.5
        let gap = Double(env["SILVICS_IME_GAP"] ?? "") ?? 0.8
        let words = ["你好", "世界", "输入法", "吞字", "复现"]
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            app.openTitle("中文输入是笔记应用的关键路径")
            var waited = 0
            while (app.current == nil || app.current?.type == NoteTypes.clipID) && waited < 40 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                waited += 1
            }
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let textView = findEditorTextView(in: window.contentView!) else {
                print("[ime] 找不到编辑区 标题=\(app.current?.title ?? "nil") 笔记数=\(app.summaries.count)")
                return
            }
            window.makeFirstResponder(textView)
            let base = textView.string
            textView.setSelectedRange(NSRange(location: (base as NSString).length, length: 0))
            print("[ime] 起始 长度=\((base as NSString).length) 尾部=\(tail(base))"
                + " 标题=\(app.current?.title ?? "nil") 建视图次数=\(NoteEditorView.makeCount)")

            var expectation = base
            var checks: [(String, Bool)] = []

            for (index, word) in words.enumerated() {
                // 每步取当前树上的编辑区，别拿到已被替换掉的旧视图。
                let live = findEditorTextView(in: window.contentView!) ?? textView
                if live.window?.firstResponder !== live { window.makeFirstResponder(live) }
                let pinyin = "nihao"
                live.setMarkedText(
                    pinyin,
                    selectedRange: NSRange(location: (pinyin as NSString).length, length: 0),
                    replacementRange: NSRange(location: NSNotFound, length: 0)
                )
                let markedTail = tail(live.string)
                let marked = live.hasMarkedText()
                live.insertText(word, replacementRange: NSRange(location: NSNotFound, length: 0))

                expectation += word
                let viewNow = live.string
                let appBody = app.current?.body ?? ""
                let ok = viewNow == expectation && appBody == expectation
                checks.append(("第 \(index + 1) 步 上屏「\(word)」", ok))
                print("[ime] 第 \(index + 1) 步 组合态 marked=\(marked) 尾部=\(markedTail)")
                print("[ime] 第 \(index + 1) 步 上屏「\(word)」 视图长度=\((viewNow as NSString).length)"
                    + " 视图一致=\(viewNow == expectation) 应用长度=\((appBody as NSString).length)"
                    + " 应用一致=\(appBody == expectation) 光标=\(live.selectedRange().location)"
                    + " 尾部=\(tail(viewNow))")
                try? await Task.sleep(nanoseconds: UInt64(gap * 1_000_000_000))
            }

            // 第 6 步：保存触发的重渲染与新输入落在同一轮 runloop。
            //
            // `flushPendingSave` 会发布一批状态（列表、引用、提及），SwiftUI 因此排一轮渲染；
            // 那轮渲染手里的正文是「敲字之前」的快照。用户恰在这时又敲了一个词，
            // 旧实现等渲染落地就把新词按快照写回，于是吞字。
            do {
                let live = findEditorTextView(in: window.contentView!) ?? textView
                app.flushPendingSave()
                live.insertText("吞字", replacementRange: NSRange(location: NSNotFound, length: 0))
                expectation += "吞字"
                try? await Task.sleep(nanoseconds: UInt64(max(gap, 0.8) * 1_000_000_000))
                let after = (findEditorTextView(in: window.contentView!) ?? live).string
                checks.append(("第 6 步 保存后同一轮敲字", after == expectation))
                print("[ime] 第 6 步 保存后同一轮敲字 长度=\((after as NSString).length)"
                    + " 保住=\(after == expectation) 尾部=\(tail(after))")
            }

            // 第 7 步：组合态里连按两键，中间夹着 SwiftUI 的一轮渲染。
            //
            // 输入法每次按键都 `setMarkedText` → `textDidChange` → 发布；
            // 上一轮渲染手里的正文比视图少一个字母，若按它重设整篇，
            // 组合就被截断（`hasMarkedText` 变 false，候选窗消失），随后上屏少字。
            do {
                let live = findEditorTextView(in: window.contentView!) ?? textView
                live.setMarkedText(
                    "nihao",
                    selectedRange: NSRange(location: 5, length: 0),
                    replacementRange: NSRange(location: NSNotFound, length: 0)
                )
                live.setMarkedText(
                    "nihaoa",
                    selectedRange: NSRange(location: 6, length: 0),
                    replacementRange: NSRange(location: NSNotFound, length: 0)
                )
                print("[ime] 第 7 步 连按两键后立刻 marked=\(live.hasMarkedText()) 尾部=\(tail(live.string))")
                try? await Task.sleep(nanoseconds: 300_000_000)
                let settled = findEditorTextView(in: window.contentView!) ?? live
                let marked = settled.hasMarkedText()
                checks.append(("第 7 步 组合串不被截断", marked))
                print("[ime] 第 7 步 渲染落地后 marked=\(marked)"
                    + " 尾部=\(tail(settled.string)) 组合串=\(marked ? "在" : "被截断")")
                settled.unmarkText()
                expectation += "nihaoa"
                try? await Task.sleep(nanoseconds: UInt64(max(gap, 0.5) * 1_000_000_000))
            }

            // 第 8 步：组合态里正文被外部改写（同步导入、改名、批量转换都会这样）。
            //
            // 旧实现在这一下把整篇重设成库里的正文：拼音消失、`hasMarkedText` 变 false，
            // 输入法候选窗被顶掉，后续上屏就少字。新实现把外部正文排在组合结束之后。
            do {
                let live = findEditorTextView(in: window.contentView!) ?? textView
                live.setMarkedText(
                    "nihao",
                    selectedRange: NSRange(location: 5, length: 0),
                    replacementRange: NSRange(location: NSNotFound, length: 0)
                )
                let composing = live.hasMarkedText()
                if let id = app.current?.id { app.loadNote(id: id) }
                try? await Task.sleep(nanoseconds: 400_000_000)
                let settled = findEditorTextView(in: window.contentView!) ?? live
                let marked = settled.hasMarkedText()
                checks.append(("第 8 步 组合期外部改写不打断组合", composing && marked))
                print("[ime] 第 8 步 组合期外部改写 改写前组合=\(composing)"
                    + " 改写后组合=\(marked) 尾部=\(tail(settled.string))")
                settled.unmarkText()
                expectation += "nihao"
                try? await Task.sleep(nanoseconds: UInt64(max(gap, 0.5) * 1_000_000_000))
            }

            // 等最后一轮防抖保存与回灌走完，再判最终结果。
            try? await Task.sleep(nanoseconds: UInt64(max(gap, 0.8) * 1_000_000_000))
            let live = findEditorTextView(in: window.contentView!) ?? textView
            let viewNow = live.string
            let appBody = app.current?.body ?? ""
            let failed = checks.filter { !$0.1 }.map(\.0)
            print("[ime] 判据 " + checks.map { "\($0.0)=\($0.1 ? "通过" : "失败")" }.joined(separator: " / "))
            print("[ime] 结论 \(failed.isEmpty ? "全部通过" : "有失败")"
                + " 期望长度=\((expectation as NSString).length)"
                + " 视图长度=\((viewNow as NSString).length)"
                + " 应用长度=\((appBody as NSString).length)"
                + " 文本一致=\(viewNow == expectation && appBody == expectation)"
                + " 建视图次数=\(NoteEditorView.makeCount)")
            if let diff = firstDiff(expectation, viewNow) {
                print("[ime] 视图首个差异 期望=\(tailDiff(expectation, diff)) 实际=\(tailDiff(viewNow, diff))")
            }
            if let diff = firstDiff(expectation, appBody) {
                print("[ime] 应用首个差异 期望=\(tailDiff(expectation, diff)) 实际=\(tailDiff(appBody, diff))")
            }
            print("[ime] 末段 视图=\(tail(viewNow)) 应用=\(tail(appBody))")
            // 取证：滚到末尾再截图，图上是「最后敲的字在不在」的直接证据。
            let caretEnd = NSRange(location: (live.string as NSString).length, length: 0)
            live.setSelectedRange(caretEnd)
            live.scrollRangeToVisible(caretEnd)
            window.layoutIfNeeded()
            try? await Task.sleep(nanoseconds: 400_000_000)
            if let path {
                let stem = path.hasSuffix(".png") ? String(path.dropLast(4)) : path
                captureAll(to: stem + "-ime.png")
            }
            // 取证脚本跑完自己退出，外部不用去 kill（kill 掉会丢标准输出）。
            if ProcessInfo.processInfo.environment["SILVICS_QUIT_AFTER_SELFTEST"] == "1" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApp.terminate(nil) }
            }
        }
    }

    /// `SILVICS_SELFTEST=watch`：只盯不清，每 0.4 s 打印一次正文尾部。
    ///
    /// 配合外部工具往进程里投递真实键盘事件，用来验证系统输入法下的行为。
    @MainActor
    static func startIMEWatch(_ app: AppState) {
        Task { @MainActor in
            var last = ""
            for _ in 0..<300 {
                try? await Task.sleep(nanoseconds: 400_000_000)
                let body = app.current?.body ?? ""
                if body != last {
                    print("[watch] 长度=\((body as NSString).length) 尾部=\(tail(body, 18))"
                        + " 组合态=\(findEditorTextView(in: NSApp.windows.first?.contentView ?? NSView())?.hasMarkedText() ?? false)"
                        + " 输入源=\(currentInputSource())")
                    last = body
                }
            }
        }
    }

    /// `SILVICS_IME_SOURCE=1`：从进程内部切到简体拼音输入源。
    ///
    /// 从外部进程调 `TISSelectInputSource` 在本机不生效（App 仍报 ABC），
    /// 只有 App 自己切才会真的换过去。
    @MainActor
    static func selectPinyinInputSourceIfRequested() {
        guard ProcessInfo.processInfo.environment["SILVICS_IME_SOURCE"] == "1" else { return }
        let list = TISCreateInputSourceList(nil, true)?.takeRetainedValue() as? [TISInputSource] ?? []
        for source in list {
            guard let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { continue }
            let id = Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
            if id.contains("SCIM.ITABC") {
                let status = TISSelectInputSource(source)
                print("[ime-source] 选中 \(id) status=\(status) 现在=\(currentInputSource())")
                return
            }
        }
        print("[ime-source] 没找到简体拼音输入源")
    }

    /// 当前输入源名字，用来确认真的在拼音输入法下打字。
    @MainActor
    static func currentInputSource() -> String {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyLocalizedName) else {
            return "unknown"
        }
        return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
    }

    /// 只找编辑区的 `EditorTextView`，不要拿列表栏搜索框的 field editor 充数。
    /// `SILVICS_SELFTEST=ime-render`：issue #49 取证。
    ///
    /// 把一篇含各类 markdown 的正文装进编辑区，光标停在第一条待办末尾，
    /// 再按 `NSTextInputClient` 协议走「组合 → 上屏」。每步存一张图，
    /// 同时打印「正文解析出的待办」与「屏幕上真实画出来的复选框」的账，
    /// 错位、串态一眼能看出来。
    @MainActor
    private static func runIMERenderSelfTest(_ app: AppState, after delay: TimeInterval? = nil) {
        let env = ProcessInfo.processInfo.environment
        let delay = delay ?? Double(env["SILVICS_IME_DELAY"] ?? "") ?? 2.5
        let gap = Double(env["SILVICS_IME_GAP"] ?? "") ?? 0.6
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            app.openTitle("渲染回归-issue49")
            print("[ime-render] 打开标题完 current=\(app.current?.title ?? "nil") 笔记数=\(app.summaries.count)")
            var waited = 0
            while app.current == nil && waited < 40 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                waited += 1
            }
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let textView = findEditorTextView(in: window.contentView!) else {
                print("[ime-render] 找不到编辑区 笔记数=\(app.summaries.count)")
                return
            }
            print("[ime-render] 找到编辑区")
            // 走应用自己的「外部改写」路径装正文：直接 `textView.string =` 会跟 SwiftUI 回灌打架。
            let body = sampleBody()
            if let note = app.current {
                app.bodyDidChange(body)
                app.flushPendingSave()
                app.loadNote(id: note.id)
            }
            try? await Task.sleep(nanoseconds: UInt64(gap * 1_000_000_000))

            window.makeFirstResponder(textView)
            let live = findEditorTextView(in: window.contentView!) ?? textView
            print("[ime-render] 视图正文尾=\(tail(live.string, 8))")
            let caretLine = "- [ ] qiayaoj"
            let caret = (body as NSString).range(of: caretLine).location + (caretLine as NSString).length
            live.setSelectedRange(NSRange(location: caret, length: 0))
            live.needsLayout = true
            live.layoutSubtreeIfNeeded()
            print("[ime-render] 光标段落=\(live.caretParagraph.map(NSStringFromRange) ?? "nil")"
                + " 建视图次数=\(NoteEditorView.makeCount)")
            report(live, "01 渲染态")
            capture("01-rendered")

            // 组合分两步：先短拼音，再整串。每步都过一遍布局。
            live.setMarkedText("qia", selectedRange: NSRange(location: 3, length: 0),
                               replacementRange: NSRange(location: NSNotFound, length: 0))
            live.needsLayout = true
            live.layoutSubtreeIfNeeded()
            report(live, "02 组字中 qia")
            capture("02-composing-short")

            live.setMarkedText("qia'yao'j", selectedRange: NSRange(location: 9, length: 0),
                               replacementRange: NSRange(location: NSNotFound, length: 0))
            live.needsLayout = true
            live.layoutSubtreeIfNeeded()
            print("[ime-render] 组字中 marked=\(live.hasMarkedText()) 光标段落=\(live.caretParagraph.map(NSStringFromRange) ?? "nil")")
            report(live, "03 组字中 qia'yao'j")
            capture("03-composing")

            live.insertText("髂腰肌", replacementRange: NSRange(location: NSNotFound, length: 0))
            live.needsLayout = true
            live.layoutSubtreeIfNeeded()
            print("[ime-render] 上屏后 marked=\(live.hasMarkedText()) 正文尾=\(tail(live.string))")
            report(live, "04 上屏后")
            capture("04-committed")

            // 05：组字长到换行，下面的行整体下移。块级装饰（引用竖线、代码块底色）
            // 与复选框都必须跟着走，不能停在组字前的位置。
            live.setSelectedRange(NSRange(
                location: caret + ("髂腰肌" as NSString).length, length: 0
            ))
            let long = String(repeating: "zhongguoren", count: 6)
            live.setMarkedText(long, selectedRange: NSRange(location: (long as NSString).length, length: 0),
                               replacementRange: NSRange(location: NSNotFound, length: 0))
            live.needsLayout = true
            live.layoutSubtreeIfNeeded()
            report(live, "05 组字换行")
            capture("05-composing-wrap")
            live.unmarkText()
            live.needsLayout = true
            live.layoutSubtreeIfNeeded()

            if env["SILVICS_QUIT_AFTER_SELFTEST"] == "1" {
                try? await Task.sleep(nanoseconds: 300_000_000)
                NSApp.terminate(nil)
            }
        }
    }

    /// 取证用的正文：待办（未完成 / 已完成 / 嵌套）+ 其他 markdown 组件。
    private static func sampleBody() -> String {
        """
        # 锻炼
        - [ ] qiayaoj
        - [x] 已完成的一组
        - [ ] 未完成的另一组

        ## 生活
        - [x] 拿口罩
        - [ ] 买牛奶

        ## 工作
        - [x] 迁移 gitlab runner & pg 到上海机器上
          - [ ] 修改测试服务器的配置
        - [ ] 补周报

        ## 阅读
        > 引用一行，看竖线与底色
        行内的 `code`、**粗**、*斜* 与 [[甲]]、[[乙|别名]]。

        | 列一 | 列二 |
        | --- | --- |
        | 甲 | 乙 |

        ```swift
        let a = 1
        ```

        # 日记
        """
    }

    /// 仅取证：`SILVICS_SELFTEST=issue97-ime`，拍「组字期间任务引用行的行首图形还在」（issue #97 第 4 项）。
    ///
    /// 夹具与 `SILVICS_SHOW=issue97-demo` 是同一份（`seedIssue97Demo`）：昨天 6 条未完成的任务行
    /// 带进今天的日记。等播种把插入点摆到正文末尾之后，只调 `setMarkedText` 停在组合态 ——
    /// 不上屏，一上屏组字就结束，要拍的那个状态就没了。快门由 `SILVICS_CAPTURE` 到点自己拍。
    @MainActor
    private static func runIssue97IMESelfTest(_ app: AppState) {
        // 计时从调播种这一刻开始：`Task` 体内的 `Task.sleep` 是「Task 真跑起来之后」才开始计时的，
        // 启动期主线程一忙，它就会晚到快门之后（实测默认 2.2 s 那张图里没有组合串）。
        let started = Date()
        seedIssue97Demo(app)
        Task { @MainActor in
            // 播种内部 1.2 s 之后才把插入点移到正文末尾：先让它落定，否则那一次
            // `setSelectedRange` 会打断刚开始的组合。
            let settle = 1.3 - Date().timeIntervalSince(started)
            if settle > 0 {
                try? await Task.sleep(nanoseconds: UInt64(settle * 1_000_000_000))
            }
            var waited = 0
            while app.current == nil && waited < 40 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                waited += 1
            }
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let textView = findEditorTextView(in: window.contentView!) else {
                print("[ime97] 找不到编辑区 标题=\(app.current?.title ?? "nil") 笔记数=\(app.summaries.count)")
                fflush(stdout)
                return
            }
            window.makeFirstResponder(textView)
            textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))
            textView.setMarkedText(
                "nihao",
                selectedRange: NSRange(location: 5, length: 0),
                replacementRange: NSRange(location: NSNotFound, length: 0)
            )
            // `setMarkedText` 里同步重算了组字期间的装饰，所以这一行读到的就是组字态下的数量。
            print("[ime97] 组字中 hasMarkedText=\(textView.hasMarkedText())"
                + " taskRows=\(textView.todoCheckboxCount)")
            fflush(stdout)
        }
    }

    /// 浮层对账：正文里的待办 vs 屏幕上画出来的方框。
    @MainActor
    private static func report(_ textView: EditorTextView, _ label: String) {
        let parsed = MarkdownStyler.listMarkers(in: textView.string)
        let lineOf: (Int) -> Int = { offset in
            let prefix = (textView.string as NSString).substring(to: min(offset, (textView.string as NSString).length))
            return prefix.components(separatedBy: "\n").count
        }
        print("[ime-render] \(label) 待办= " + parsed.filter(\.isTodo).map {
            "行\(lineOf($0.markerRange.location))\($0.kind == .todo(checked: true) ? "☑" : "☐")"
        }.joined(separator: " "))
        print("[ime-render] \(label) 方框= " + textView.todoCheckboxItems.map {
            "行\(lineOf($0.location))\($0.checked ? "☑" : "☐")@y\(Int($0.frame.minY))"
        }.joined(separator: " "))
        print("[ime-render] \(label) 视图标记= " + textView.listMarkers.map {
            "\(NSStringFromRange($0.markerRange))" + ($0.kind == .todo(checked: true) ? "☑" : ($0.isTodo ? "☐" : "·"))
        }.joined(separator: " "))
        print("[ime-render] \(label) 解析标记= " + parsed.map {
            "\(NSStringFromRange($0.markerRange))" + ($0.kind == .todo(checked: true) ? "☑" : ($0.isTodo ? "☐" : "·"))
        }.joined(separator: " "))
        if let caret = textView.caretParagraph {
            print("[ime-render] \(label) 光标段落=\(NSStringFromRange(caret))")
        }
        print("[ime-render] \(label) 引用区间=\(textView.quoteMarks.map { NSStringFromRange($0.range) }.joined(separator: ","))"
            + " 代码块区间=\(textView.codeBlockRanges.map(NSStringFromRange).joined(separator: ","))")
        // 第一条待办的行首标记：字号 0.1 表示压宽（渲染态），16.5 表示露源码。
        if let first = parsed.first(where: { $0.isTodo }) {
            let font = textView.textStorage?.attribute(.font, at: first.markerRange.location, effectiveRange: nil) as? NSFont
            print("[ime-render] \(label) 待办行首标记字号=\(font?.pointSize ?? -1)")
        }
    }

    /// 存一张图：`<SILVICS_CAPTURE 前缀>-<name>.png`。
    @MainActor
    private static func capture(_ name: String) {
        guard let path, let ext = path.split(separator: ".").last, ext == "png" else { return }
        let base = String(path.dropLast(4))
        captureAll(to: "\(base)-\(name).png")
    }

    private static func findEditorTextView(in view: NSView) -> EditorTextView? {        if let textView = view as? EditorTextView { return textView }
        for sub in view.subviews {
            if let found = findEditorTextView(in: sub) { return found }
        }
        return nil
    }

    private static func tail(_ text: String, _ count: Int = 12) -> String {
        let ns = text as NSString
        let start = max(0, ns.length - count)
        return ns.substring(with: NSRange(location: start, length: ns.length - start))
            .replacingOccurrences(of: "\n", with: "⏎")
    }

    private static func firstDiff(_ a: String, _ b: String) -> Int? {
        let lhs = Array(a.utf16)
        let rhs = Array(b.utf16)
        for index in 0..<min(lhs.count, rhs.count) where lhs[index] != rhs[index] { return index }
        return lhs.count == rhs.count ? nil : min(lhs.count, rhs.count)
    }

    private static func tailDiff(_ text: String, _ offset: Int) -> String {
        let ns = text as NSString
        let start = max(0, min(offset, ns.length) - 4)
        return ns.substring(with: NSRange(location: start, length: min(12, ns.length - start)))
    }

}
#endif
