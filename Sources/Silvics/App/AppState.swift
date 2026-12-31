import AppKit
import Foundation
import SwiftUI

/// 新建面板的一次请求（issue #90）。
///
/// 所有建笔记 / 建待办的入口都先填一份请求，再开同一个面板：
/// 入口只决定预填值，面板负责标题、类型、模板、状态、到期。
/// 这样 `⌘N`、`[[` 补全的「新建」、悬空行的「新建待办」、行内待办「转为待办」
/// 走的是同一条落库路径，不会有的能选模板、有的是直接建。
struct NewNoteRequest {
    /// 标题预填。
    var title: String = ""
    /// 默认类型。`true` = 待办（`type=task`）。
    var isTask: Bool = false
    /// 默认类型。`true` = 其他（`type=other`）。与 `isTask` 互斥，`isTask` 优先。
    var isOther: Bool = false
    /// 建完是否跳到新笔记。
    ///
    /// 补全插入链接与悬空行新建都不跳：跳走以后原来那一篇就看不见了，
    /// 用户会以为「点一下什么都没发生」。
    var opensAfterCreate: Bool = true
    /// 面板里的上下文提示，例如「这一行会显示成复选框」。
    var hint: String?
    /// 建出笔记之后的回调。补全链路在这里把 `[[标题]]` 写回正文。
    var onCreated: ((Note) -> Void)?
    /// 面板被取消时的回调。补全链路用它把 `[[查询` 补成 `[[查询]]`：
    /// 取消之后正文里留一个半截的 `[[` 比留一条悬空引用糟。
    var onCancelled: (() -> Void)?
    /// 「转为待办」要改写的行号（`TodoConversion` 口径）。
    var convertLineIndex: Int?
}

/// 单一状态源。界面只与它对话。
@MainActor
final class AppState: ObservableObject {

    // MARK: - 发布状态

    @Published private(set) var summaries: [NoteSummary] = []
    /// 导航状态：当前模块、每模块的范围、选中与搜索词。
    @Published private(set) var nav = NavigationState()
    /// 当前模块选中的条目 id。读写都落到 `nav`，只留一个真相。
    ///
    /// 写入顺带记一次本机偏好：选中变了就记一次（issue #94 第 3 条）。
    var selection: String? {
        get { nav.selection }
        set {
            nav.setSelection(newValue)
            persistNavigation()
        }
    }
    @Published var current: Note? {
        didSet {
            // 会话跟着笔记走：换成另一篇（包括换成「没有选中笔记」的全局提问）就重读那一份。
            // 只换显示，**不碰在跑的请求**：它仍在为发起它的那条会话跑，切回来草稿还在
            // （issue #102 第 3 条：切笔记不取消请求）。
            guard oldValue?.id != current?.id else { return }
            loadAIConversation()
            // 阅读档位跟着当前这一篇走：换成另一篇（或换回没有剪藏）就按设置重新初始化。
            syncClipReadingMode(for: current)
        }
    }
    @Published private(set) var backlinks: [Backlink] = []
    @Published private(set) var outgoing: [NoteLink] = []
    @Published private(set) var danglingTargets: [String] = []
    @Published private(set) var orphanCount: Int = 0
    /// 普通笔记数。「全部」的条数，不含日记。
    @Published private(set) var noteCount: Int = 0
    /// 侧栏「日记」列表，按日期倒序。
    @Published private(set) var journalEntries: [JournalEntry] = []
    /// 行内待办：跨全部日记聚合的 `- [ ]` 行。待办模块的「行内待办」范围用它。
    @Published private(set) var todoOverview: [JournalTodo] = []
    /// 模板个数。模块导航的「模板」用。
    @Published private(set) var journalTemplateCount: Int = 0
    /// 任务行判定表：标题 → 目标笔记、任务 id → `task.status` 原值。
    ///
    /// 编辑器随每次 restyle 拿它判任务行（不查库）；它一变，编辑器就重排一次，
    /// 勾选态跟着任务状态走（issue #70 §6.3）。`loadAll` 与状态写入后刷新。
    @Published private(set) var taskRowTable: TaskRowTable = .empty
    /// 待办模块的全部任务行。整表读一次，分组与排序在内存里做（计划 §12）。
    ///
    /// `loadAll`、改任务状态、新建与删除之后刷新。
    @Published private(set) var taskBoardRows: [TaskBoardRow] = []
    /// 待办列表里折叠的分组。只在内存里，不写 UserDefaults（计划 §10.2）：
    /// 重启后回到「完成」「已取消」折叠。
    @Published private(set) var collapsedTaskGroups: Set<TaskStatus> = [.done, .cancel]
    /// 当前模块的搜索词。各模块各存各的，切走不丢。
    var searchQuery: String {
        get { nav.query }
        set { nav.setQuery(newValue) }
    }
    /// 日记是否参与未链接提及扫描。设置入口在右侧面板，值落 UserDefaults。
    @Published private(set) var journalScanMentions: Bool = JournalMentionSettings.scanMentions
    /// 外观设置。改动即时生效并落 UserDefaults。
    @Published private(set) var appearance: AppearanceSettings = .init()
    /// 本机已装的自装字体。判定来自脚本 `--check` 的输出，Swift 不另存一份字体名清单。
    @Published private(set) var installedFonts: [AppearanceSettings.FontFamily: InstalledFontNames] = [:]
    /// 字体装完后的重排计数（issue #60 字体安装）。字体不在设置里，只能靠它触发重排。
    @Published private(set) var fontRevision = 0
    /// 字体检查的跑批器。设置页也用同一个对象，装完由这里统一切换可用性。
    let fontInstaller = FontInstaller()
    /// 上次检查的时间。窗口反复激活时不必每次都起进程。
    private var lastFontCheck: Date?
    /// 两次自动检查之间的最短间隔（秒）。
    static let fontCheckInterval: TimeInterval = 3
    /// 模型服务设置。密钥在 Keychain，这里只有非敏感部分。
    @Published private(set) var providerSettings = ProviderSettings()
    /// 剪藏设置。改动即时生效并落 UserDefaults。
    @Published var clipSettings = ClipSettings.load()
    /// 保存剪藏时下载正文图片的通道。单测换成假 HTTP，不联网。
    var clipImageFetcher: any ClipImageFetching = URLSessionClipImageFetcher()
    /// 更新协调者。设置页读它，退出时由 AppDelegate 问它要不要安装。
    let updates = AppUpdateCoordinator()

    // MARK: - AI 提问

    /// AI 提问设置。改动即时生效并落 UserDefaults。
    @Published var aiSettings = AISettings.load()
    /// 当前会话的消息（含清空标记）。显示时用 `AIConversation.visible`。
    @Published var aiMessages: [AIMessage] = []
    /// 本轮引用。提问时带进上下文，发完清掉。
    @Published var aiQuote: AIQuote?
    /// 本轮网页证据。只进本轮请求，不回灌历史。
    @Published var aiEvidences: [AIEvidence] = []
    /// 提问输入框。
    @Published var aiInput: String = ""
    /// 输入框里正在输入的命令词（issue #102 第 5 条）。nil = 光标不在命令词里。
    ///
    /// 只有 `agent/skills/` 下已启用的技能会进候选；这只是界面状态，
    /// 不落盘、不随同步走。
    @Published var aiCommandQuery: AICommandQuery?
    /// 命令词的候选。查询有词但没有命中时是空数组（界面给「没有匹配」一行）。
    @Published var aiCommandCandidates: [AICommandCandidate] = []
    /// 候选里高亮的那一条。上下键在列表里循环，范围永远收敛在候选数以内。
    @Published var aiCommandSelection: Int = 0
    /// 刚插入的规范命令词、或刚按过 Esc 时的草稿原文。
    ///
    /// 草稿还是这一份就不再弹候选：插入后列表不能立刻又弹回来，Esc 也不该在光标
    /// 动一下就重新打开。任一字符改动草稿就对不上，下一次筛选自动恢复。
    var aiCommandSuppressedText: String?
    /// 这一轮请求的流式草稿（issue #102 第 3 条）。nil = 没有请求在跑。
    ///
    /// 草稿自带会话 id：切到别的笔记看不到这一份，切走再回来它还在（切笔记不取消请求）。
    @Published var aiStream: AIStreamDraft?
    /// 用户手动展开的 AI 回答（issue #102 第 4 条）。
    ///
    /// 只在内存里、按消息 id 记：展开一条不影响别的，也不落盘、不随 vault 同步。
    /// 换会话时由 `AppStateAI.pruneAIExpansions()` 收掉已经不在这一份会话里的 id。
    @Published var aiExpandedMessages: Set<String> = []
    /// 每个会话最近一次的失败原因（issue #102 第 3 条）。
    ///
    /// 按会话记：切到别的笔记不显示这一篇的失败，切走再回来还能看到那条失败与「重试」。
    /// 读当前会话的一条走 `aiError`；写只走 `setAIError`（`AppStateAI.swift`）。
    @Published var aiErrors: [String: String] = [:]
    /// 正在抓网页。
    @Published var aiEvidenceLoading = false
    /// 会话文件里有几行解析不了。界面提示用。
    @Published var aiBadLineCount = 0
    /// 右栏被请求打开的次数。菜单命令每按一次就 +1。
    ///
    /// 新版笔记窗口的右栏默认收起，而 `setAIPanel` 在页签没变时提前返回：光改页签，
    /// 「已经是 AI 页、右栏却收着」时按 ⌘⌥A 一点反应都没有。视图按这个计数把面板叫出来。
    @Published private(set) var referencePanelRequests = 0

    /// 切到指定页签，并让右栏把收起的自己叫出来。
    ///
    /// ⌘⌥A（向 AI 提问）与 ⌘⇧Q（引用选中内容提问）走这里：两个命令都可能落在
    /// 「页签没变、但右栏被收起来了」的场合，只切页签等于什么都没发生。
    func requestReferencePanel(_ tab: AISettings.PanelTab) {
        setAIPanel(tab)
        referencePanelRequests &+= 1
    }
    /// 正在跑的请求。点「停止」时取消。
    var aiTask: Task<Void, Never>?
    /// 单测注入：不走 Keychain / UserDefaults 的模型配置。nil 读真实设置。
    var aiProviderOverride: (config: ProviderConfig, key: String)?
    /// 流式通道。nil 走 `URLSession`；单测塞按块喂的实现，零网络。
    var aiStreamTransport: ChatStreamTransport?
    /// 本轮工具调用步骤。挂在提问气泡后面，发新问题时清空（issue #102 第 2 项）。
    @Published var aiToolStepsRound = AIToolStepsRound()
    /// `agent/memory.md` 的当前内容。设置页直接编辑这一份，保存时才落盘。
    @Published var agentMemoryText: String = ""
    /// `agent/skills/` 下的全部技能（含已禁用的）。
    @Published var agentSkills: [AgentSkill] = []
    /// 最近的变更记录，带撤销入口。
    @Published var agentChanges: [AgentChangeRecord] = []
    /// 最近一次后台自动写入的记录。右栏拿它显示「已更新记忆 · 撤销」轻提示。
    @Published var agentLastAutoChange: AgentChangeRecord?
    /// 正在跑的后台复盘。换 vault 或开始下一次复盘时取消。
    var aiReviewTask: Task<Void, Never>?

    // MARK: - 网页检索

    /// 网页检索设置。改动即时生效并落 UserDefaults。
    @Published var webSearchSettings = WebSearchSettings.load()
    /// 设置页「试一次检索」的状态。结果就地显示，不弹窗。
    @Published var webSearchProbe: WebSearchProbeState = .idle
    /// 检索的网络通道。nil 走 `URLSession.shared`；单测塞假实现，零网络。
    var webSearchTransport: WebSearchClient.Transport?
    /// 全部剪藏（列表模型，不含正文）。
    @Published var clipSummaries: [ClipSummary] = []
    /// 剪藏标签，只出现在剪藏范围。
    @Published var clipTags: [TagCount] = []
    @Published var clipUnreadCount: Int = 0
    @Published var clipTotalCount: Int = 0
    @Published var clipArchivedCount: Int = 0

    /// 正在编辑正文的剪藏 id。nil 表示不在编辑。
    ///
    /// 编辑会话放这里，不放剪藏阅读视图的 `@State`：视图重建、切笔记都会把本地状态
    /// 连同「正在改哪一篇」一起丢掉，保存就没法发生（issue #62）。
    /// 只由 `beginClipBodyEdit` / `endClipBodyEdit` 改（见 `ClipState.swift`）。
    @Published var clipEditingNoteID: String?
    /// 编辑中的草稿。键入由编辑器的 `onChange` 回填，落库只发生在退出编辑态。
    @Published var clipDraftBody: String = ""
    /// 每篇剪藏尚未确认落库的正文保存（在途或写盘失败待重试），按剪藏 id 记。
    ///
    /// 编辑会话只有一条，保存是异步的：切篇后结果还要按原 id 归属；同一篇重开编辑
    /// 时从这里继承最新待保存 / 可恢复的草稿（issue #121）。只由 `ClipState.swift` 改。
    var clipBodySaves: [String: ClipBodySave] = [:]
    var clipBodySaveCounter: Int = 0

    /// 剪藏阅读档位（issue #119）：阅读版 / 原版 / Markdown。
    ///
    /// 只由 `setClipReadingMode(_:)`（用户切换）与 `syncClipReadingMode(for:)`（换篇按设置初始化）改。
    /// 下一子任务的视图按它切三种模式。
    @Published var clipReadingMode: ClipReadingMode = .reader
    /// `clipReadingMode` 属于哪一篇。换一篇时按 `clipSettings.defaultReadingMode` 重新初始化。
    var clipReadingModeNoteID: String?

    /// 每篇剪藏「补抓原版」的状态（`ClipSnapshotRefresh`）。按 note.id 记：切换剪藏不影响结果归属。
    @Published var clipSnapshotRefreshes: [String: ClipSnapshotRefresh] = [:]
    /// 补抓原版的代次：删笔记时作废，在跑的任务回来也不许写快照。
    var clipSnapshotRefreshTokens: [String: Int] = [:]
    var clipSnapshotRefreshCounter: Int = 0
    /// 网页渲染通道（新剪藏抓取与补抓原版共用）。单测换成桩：不建 `WKWebView`、不联网。
    var clipWebRender: ClipPageFetch.Render = ClipPageFetch.webRender
    /// 静态抓取通道（渲染失败时的回退）。单测换成桩。
    var clipStaticFetch: ClipPageFetch.StaticFetch = ClipPageFetch.staticFetch

    /// 是否正在编辑剪藏正文。阅读视图按它决定可编辑与按钮文案。
    var isEditingClipBody: Bool { clipEditingNoteID != nil }

    /// 待整理：正文已存、模型还没整理完。
    var clipPendingCount: Int { clipSummaries.filter { $0.aiState != .done }.count }
    @Published var isShowingNewClip: Bool = false
    /// 哪些 provider 已经存了密钥。列表里显示「已配置」用。
    @Published private(set) var providersWithKey: Set<UUID> = []
    /// 最近一次同步里阻断同步的全部冲突。
    ///
    /// 笔记正文冲突能在冲突面板里「采用结果」；模板 / 附件 / 原页快照 / 删除 / 元数据 / 标题
    /// 没有一键采用的入口，只展示原因与安全指引。唯一真相，`syncConflicts` 从它派生。
    @Published private(set) var syncBlockers: [SyncBlocker] = []
    /// 能在冲突面板里点「采用结果」的笔记正文冲突。
    var syncConflicts: [VaultConflict] { syncBlockers.compactMap(\.conflict) }
    /// 同步是否因冲突暂停：不推进成功时间、不自动重试，等用户采用结果或手动复核。
    var isSyncPaused: Bool { !syncBlockers.isEmpty }
    /// 暂停原因，逐条显示。
    var syncPauseReasons: [String] { syncBlockers.map(\.reason) }
    /// 有没有没有「采用结果」按钮的阻断（模板 / 附件 / 原页快照 / 删除 / 元数据 / 标题）。
    var hasManualOnlyBlockers: Bool { syncBlockers.contains { !$0.isAdoptable } }
    @Published var isShowingConflicts: Bool = false
    /// 同步状态一行字：已同步 15:02 / 同步已暂停：… / 同步失败：…
    @Published private(set) var syncStatusLine: String = ""
    /// 全部标签与使用次数。
    @Published private(set) var tags: [TagCount] = []
    /// 「其他」的标签与无标签条目 id。只按 `type = other` 统计，与笔记、剪藏隔离。
    @Published private(set) var otherTags: [TagCount] = []
    @Published private(set) var otherUntaggedIds: Set<String> = []
    /// 批注（issue #120）：全部批注笔记（含类型段锚点）、批注标签与按原文算出的定位状态。
    @Published var annotationNotes: [Note] = []
    @Published var annotationTags: [TagCount] = []
    @Published var annotationPlacements: [String: AnnotationPlacement] = [:]
    /// 「添加批注…」之后要求右栏聚焦某条批注的输入框。token 递增，同一 id 也能再触发一次。
    @Published var annotationFocusRequest: AnnotationFocusRequest?
    /// 跳到原文锚点的编辑器指令（点击右栏引文 / 「回到原文」）。编辑器按 source 比对，过期指令自动丢弃。
    @Published var annotationJump: EditorOutlineJump?
    /// 批注原文正文缓存（sourceId → body；缺键或 nil 表示原文已删除）。刷新时重算。
    var annotationSourceBodies: [String: String?] = [:]
    var annotationFocusSeq = 0
    /// 本地批注草稿（issue #121）：按库、来源、选区/已有批注分键，只在库目录旁边落盘，不进 vault。
    ///
    /// 不做 `@Published`：草稿读写不是界面数据源（右栏行有自己的草稿状态，选区浮层只在收起时
    /// 看它）；标成发布属性会让每次草稿落盘都触发整窗重算，正是 issue #121 要修掉的无关刷新。
    var annotationDrafts = AnnotationDraftStore()
    @Published var isShowingQuickOpen: Bool = false
    /// 底部提示条的一行字。写入口只有 `notify(_:level:)`，清入口只有 `clearStatus()`。
    @Published private(set) var statusMessage: String?
    /// 最新一条提示的级别，决定图标、颜色与自动消失时长。
    @Published private(set) var statusLevel: StatusLevel = .info
    @Published var isShowingNewNote: Bool = false
    /// 新建面板的预填请求（issue #90）。面板每次出现时读它一次。
    @Published var newNoteRequest = NewNoteRequest()
    @Published var isShowingMentionsSheet: Bool = false
    @Published var isShowingAliasSheet: Bool = false
    @Published var isShowingRenameSheet: Bool = false
    /// 补记日记面板（issue #59）。
    @Published var isShowingBackdateSheet: Bool = false
    /// 当前笔记的未链接提及（L2）。
    @Published private(set) var mentions: [MentionOccurrence] = []
    /// 全库提及，按目标聚合。批量面板用。
    @Published private(set) var mentionGroups: [MentionGroup] = []
    /// 当前笔记的别名。
    @Published private(set) var aliases: [String] = []
    @Published private(set) var isCompletionVisible: Bool = false
    /// 上次批量转换的撤销信息。`nil` 表示没有可撤销的转换。
    @Published private(set) var lastConversionSummary: String?
    /// 已解析的标题键集合。驱动引用是实线还是虚线。
    @Published private(set) var resolvedKeys: Set<String> = []

    // MARK: - 备份与同步

    @Published private(set) var syncSettings: SyncSettings = .load()
    @Published private(set) var isSyncing: Bool = false
    /// 同一 vault 的后台改动（同步、采用冲突后的导出与提交）共用这一条串行队列：
    /// 立即同步或连续采用时，Git 索引与工作区不会被两个后台块同时改。
    private let vaultWorkQueue = DispatchQueue(label: "com.silvics.vault-work", qos: .userInitiated)

    // MARK: - 访问历史（返回 / 前进）

    /// 能不能回退 / 前进。菜单项与编辑区头部的两个按钮都读它。
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    /// 编辑区要应用的「挪回去」指令。id 自增，编辑器按 id 判这条是否已应用。
    @Published private(set) var viewportRestore: EditorViewportRestore?
    private var viewportRestoreSeq = 0
    /// 访问历史。只活在本进程：重启即清空，不落库、不进 vault。
    private var history = NavigationHistory()
    /// 每篇笔记最近一次的滚动位置与插入点（编辑器回报，`updateViewport` 写入）。
    private var viewports: [String: NavigationEntry] = [:]
    /// 正在按历史跳转：此时 `select` 不记历史。
    private var isRestoringHistory = false

    // MARK: - 内部

    var repo: GRDBNoteRepository
    private let database: AppDatabase

    /// 导航状态要不要读写本机偏好（`NavigationSettings`）。
    ///
    /// 生产启动恒为开。仅 DEBUG 的测试初始化默认关掉，测试进程里改用独立 suite 的用例
    /// 自己把它打开：`UserDefaults.standard` 就是用户的真实 plist，一路 `select`
    /// 会把「停在哪一页」写进去（与 issue #70 同一条理由）。
    private var persistsNavigation = true

    /// 库文件位置。内存库（测试）没有路径。演示数据播种前按它判沙箱。
    var databasePath: String? { database.fileURL?.path }

    /// 草稿归属的库标识：磁盘库按路径，内存库按进程内实例区分。
    var annotationLibraryKey: String {
        if let path = databasePath { return "db:\(path)" }
        return "memory:\(UInt(bitPattern: ObjectIdentifier(database)))"
    }

    /// 草稿本地文件：与库文件同目录，随 `SILVICS_DB` 沙箱隔离，不进 vault。
    static func annotationDraftFileURL(for databaseURL: URL?) -> URL? {
        databaseURL?.deletingLastPathComponent().appendingPathComponent("annotation-drafts.json")
    }

    /// 模型服务的读写与校验。密钥走 Keychain。
    let providerService = ProviderService()
    private var saveTask: Task<Void, Never>?
    /// 最近一次落库的正文，用于跳过无变化的保存。
    var lastSavedBody: String = ""

    /// 正文被**外部**改写的次数（改名、批量转换、撤销转换、日记融合、冲突合并、重载）。
    ///
    /// 编辑器只在它变化时接受外部正文。用户自己敲的字走 `bodyDidChange`，不动这个值。
    /// 不用它的话，`updateNSView` 拿到一次旧快照就会把刚敲的字整段冲掉（issue #34）。
    @Published private(set) var bodyRevision: Int = 0
    /// 上次批量转换前的正文。按笔记 id 存。
    private var conversionUndo: [String: String]?
    // 定时同步
    private var syncTimer: Timer?
    private var syncStartedAt = Date()
    private var lastSyncAttempt: Date?
    private var consecutiveSyncFailures = 0

    // MARK: - 备份与同步

    // MARK: - 启动

    init() {
        do {
            let db = try AppDatabase.makeOnDisk()
            self.database = db
            self.repo = GRDBNoteRepository(db: db)
            self.annotationDrafts = AnnotationDraftStore(fileURL: Self.annotationDraftFileURL(for: db.fileURL))
        } catch {
            // 磁盘失败时退回内存库，至少让界面能起来。
            let db = try! AppDatabase.makeInMemory()
            self.database = db
            self.repo = GRDBNoteRepository(db: db)
            self.annotationDrafts = AnnotationDraftStore()
            notify("磁盘数据库打开失败，已改用临时内存库：\(error.localizedDescription)", level: .error)
        }
        // 设置里的日记提及开关要进仓库：保存链路靠它决定扫不扫日记。
        repo.journalScanMentions = JournalMentionSettings.scanMentions
        journalScanMentions = repo.journalScanMentions
        appearance = AppearanceSettings.load()
        Theme.apply(appearance)
        Tokens.apply(theme: appearance.themeColor)
        providerSettings = providerService.settings
        #if DEBUG
        // 仅 DEBUG：`SILVICS_VAULT` / `SILVICS_REMOTE` 必须比 `healFromVault` 早一步生效。
        // 自愈里的「库空就从 vault 重建」读的是 repo 当前的 vault 目录：晚一步就是拿设置里
        // 上一次留下的目录建库，沙箱取证会把生产 vault 的笔记导进沙箱库（issue #70 验收实测）。
        //
        // 测试进程在这一步换成临时 vault，且不写 UserDefaults（`persist` 为 false）：
        // 去数真实的 `~/Documents/Silvics Vault` 会挂住整个测试进程（issue #70）。
        let launch = DebugCapture.launchSyncSettings(syncSettings)
        if launch.touched {
            syncSettings = launch.settings
            if launch.persist { launch.settings.save() }
            repo.vaultURL = launch.settings.vaultURL
        }
        #endif
        healFromVault()
        // 开关开着时，启动先补齐日记的提及：否则上次关着的历史日记一直没扫过。
        if journalScanMentions { try? repo.reindexJournalMentions() }
        #if DEBUG
        // 测试进程不读也不写导航偏好：`UserDefaults.standard` 就是用户的真实 plist。
        if TestEnvironment.isRunningTests() { persistsNavigation = false }
        #endif
        // 还原上次停的那一页（issue #94 第 3 条）。放在第一次 `loadAll` 之前：
        // `loadAll` 里那两段「选中不在库里就落第一条」「标签没笔记用了退回全部」
        // 正好是还原要过的校验，不另写一份。
        let restoredNavigation = restoreNavigation()
        loadAll(selectFirst: true)
        // `loadAll` 校的是全库列表；还原到日记 / 剪藏 / 待办模块时，选中还要按
        // 那个模块自己的列表再校一次，否则会出现「选中是 A、正文是 B」。
        if restoredNavigation { restoreSelectionForActiveModule() }
        startSyncTimers()
        fontInstaller.onAvailabilityChange = { [weak self] in
            self?.adoptInstalledFonts()
        }
        // 启动就查一次：不缓存「未安装」的结论，装完字体重启也能立刻用上。
        Task { await refreshFontAvailability(force: true) }
        updates.savePendingEdits = { [weak self] in self?.flushPendingSave() ?? false }
        updates.requestTermination = { NSApp.terminate(nil) }
        updates.start()
        // 这份 App 能起来，就说明上一次安装的重启验收过了：删掉留在它旁边的恢复备份。
        // 安装那一刻不删，因为那时还没有任何证据证明新版本能启动。
        Task.detached(priority: .utility) {
            AppUpdateInstaller.removeSettledRecoveryBackups()
        }
    }

    /// 启动自愈：先把库里已有内容补写一份到当前 vault（当前目录空了才写），再从 vault 重建缺失的东西。
    private func healFromVault() {
        do {
            var messages: [String] = []
            if let seeded = try repo.seedVaultIfNeeded() { messages.append(seeded) }
            if let repaired = try repo.repairFromVaultIfNeeded() { messages.append(repaired) }
            guard !messages.isEmpty else { return }
            let line = messages.joined(separator: "；")
            // 自愈是完成反馈。启动时已有更严重的提示（例如磁盘库失败）就保留那条的级别。
            let existing = statusMessage
            notify(
                [existing, line].compactMap { $0 }.joined(separator: "；"),
                level: existing == nil ? .success : statusLevel
            )
            DebugLog.write("heal: \(line)")
        } catch {
            notify("vault 自愈失败：\(error.localizedDescription)", level: .error)
        }
    }

    #if DEBUG
    /// 仅测试：注入内存库与临时 vault，跳过磁盘库、vault 自愈与定时同步。
    ///
    /// `persistsNavigation` 默认关闭：测试进程的 `UserDefaults.standard` 就是用户的真实偏好，
    /// 一路 `select` 会把「停在哪一页」写进真实 plist。要验落盘与还原的用例自己打开它，
    /// 并把 `NavigationSettings.store` 换成独立 suite。
    init(
        repo: GRDBNoteRepository,
        clipSettings: ClipSettings = ClipSettings(),
        persistsNavigation: Bool = false,
        appearance: AppearanceSettings? = nil
    ) {
        self.database = repo.db
        self.repo = repo
        self.clipSettings = clipSettings
        self.persistsNavigation = persistsNavigation
        self.annotationDrafts = AnnotationDraftStore(
            fileURL: Self.annotationDraftFileURL(for: repo.db.fileURL)
        )
        self.appearance = appearance ?? AppearanceSettings.load()
        Tokens.apply(theme: self.appearance.themeColor)
        self.providerSettings = providerService.settings
        let restoredNavigation = restoreNavigation()
        loadAll(selectFirst: restoredNavigation)
        if restoredNavigation { restoreSelectionForActiveModule() }
        refreshClips()
        fontInstaller.onAvailabilityChange = { [weak self] in
            self?.adoptInstalledFonts()
        }
    }
    #endif

    // MARK: - 同步时机

    /// 定时同步 + 启动后一次。判定在 `SyncScheduler`，这里只负责触发。
    private func startSyncTimers() {
        syncStartedAt = Date()
        // 演示模式（`SILVICS_NO_SYNC=1`）：后台同步整个不起，免得演示数据被推到真实 vault。
        // 状态栏留一行说明，让人知道同步是被关掉的，而不是坏了。
        guard !SyncScheduler.isSuppressed else {
            syncStatusLine = "演示模式：同步已关闭"
            return
        }
        syncTimer?.invalidate()
        syncTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.runScheduledSyncIfDue() }
        }
        // 启动后 10 秒拉一次：先把别的设备写的东西拿进来。
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(SyncScheduler.startupDelay * 1_000_000_000))
            self.runStartupSyncIfNeeded()
        }
    }

    /// 自动同步（启动一次、定时间格、失焦节流）的唯一判定。
    ///
    /// 演示模式由 `SyncScheduler.shouldRun` 的 `suppressed` 一票否决（issue #70 事故：
    /// 沙箱库挡不住 UserDefaults 里的后台同步开关，演示日记被推进了真实 vault）。
    /// 有冲突（含没有采用按钮的阻断）就暂停后台自动重试；手动「立即同步」不受它拦。
    func shouldRunBackgroundSync(
        lastAttempt: Date?,
        enabled: Bool,
        intervalMinutes: Int,
        suppressed: Bool = SyncScheduler.isSuppressed
    ) -> Bool {
        SyncScheduler.shouldRun(
            now: Date(),
            startedAt: syncStartedAt,
            lastAttempt: lastAttempt,
            consecutiveFailures: consecutiveSyncFailures,
            enabled: enabled,
            intervalMinutes: intervalMinutes,
            isSyncing: isSyncing,
            hasConflicts: !syncBlockers.isEmpty,
            suppressed: suppressed
        )
    }

    private func runStartupSyncIfNeeded() {
        guard syncSettings.isReadyToSync, !isSyncing else { return }
        // 启动一次：过了启动延迟就跑，不等满一个间隔；也不受「后台同步」开关约束（原行为）。
        guard shouldRunBackgroundSync(
            lastAttempt: nil,
            enabled: true,
            intervalMinutes: syncSettings.syncIntervalMinutes
        ) else { return }
        performSyncWork({ sync in [try sync.sync().summary] }, done: { _ in })
    }

    private func runScheduledSyncIfDue() {
        let settings = syncSettings
        guard settings.isReadyToSync else { return }
        guard shouldRunBackgroundSync(
            lastAttempt: lastSyncAttempt,
            enabled: settings.backgroundSync,
            intervalMinutes: settings.syncIntervalMinutes
        ) else { return }
        performSyncWork({ sync in [try sync.sync().summary] }, done: { _ in })
    }

    /// 立即同步一次。菜单、设置页、失焦节流都走这里。
    func syncNow() {
        performSyncWork({ sync in [try sync.sync().summary] }, done: { _ in })
    }

    /// 失焦后再同步一次的节流：距上次至少 5 分钟，避免每次切窗口都拉一遍。
    /// 有冲突（含没有采用按钮的阻断）时不跑，等用户手动复核。
    func syncOnResignActiveIfDue() {
        guard syncSettings.isReadyToSync, !isSyncing, syncBlockers.isEmpty else { return }
        guard shouldRunBackgroundSync(
            lastAttempt: lastSyncAttempt,
            enabled: true,
            intervalMinutes: SyncScheduler.resignActiveIntervalMinutes
        ) else { return }
        performSyncWork({ sync in [try sync.sync().summary] }, done: { _ in })
    }

    /// 设置页改完开关或间隔后调用，避免刚开就要等满一个周期。
    func rescheduleSync() {
        lastSyncAttempt = nil
        syncStartedAt = Date()
    }

    private func recordSyncOutcome(failure: String?, pausedReasons: [String] = [], evaluated: Bool = true) {
        lastSyncAttempt = Date()
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        if let failure {
            consecutiveSyncFailures += 1
            syncStatusLine = "同步失败：" + failure
        } else if !pausedReasons.isEmpty {
            // 有冲突不是成功：不推进「上次同步」，不进失败退避，只报暂停与原因。
            consecutiveSyncFailures = 0
            let more = pausedReasons.count > 1 ? "（共 \(pausedReasons.count) 处）" : ""
            syncStatusLine = "同步已暂停：" + pausedReasons[0] + more
        } else if evaluated {
            consecutiveSyncFailures = 0
            syncStatusLine = "已同步 " + formatter.string(from: Date())
        }
    }

    // MARK: - 布局

    /// 窗口内容宽度。窄于 `narrowWidth` 时列表栏自动收起。
    @Published private(set) var windowWidth: CGFloat = 1400
    /// 列表栏是否展开。用户手动改，落 UserDefaults。
    @Published private(set) var listPaneExpanded = ListPaneSettings.isVisible
    /// 窄窗口下手动展开过列表栏。拉宽后清掉，回到手动状态。
    @Published private(set) var narrowListOverride: Bool?

    /// 窄窗口门槛。低于这个宽度让列表栏让位给内容区。
    static let narrowWidth: CGFloat = 1000
    /// 列表栏宽度，可拖可记。范围见 `ListPaneSettings.width`。
    @Published private(set) var listPaneWidth = ListPaneSettings.width
    /// 模块导航是否收成一列图标。
    @Published private(set) var isNavCollapsed = ListPaneSettings.navCollapsed
    /// 系统分栏（模块导航那一栏）的可见性。窄窗时 macOS 会自动把它折成 `.detailOnly`。
    @Published var navColumnVisibility: NavigationSplitViewVisibility = .all

    /// 模块导航那一栏现在是否真的在屏幕上。
    var isNavColumnVisible: Bool {
        navColumnVisibility == .all || navColumnVisibility == .doubleColumn
    }

    /// 收起或展开模块导航。收起后只留一列图标，范围与标签藏起来。
    ///
    /// 这一栏受两套互不相干的开关控制：系统分栏的可见性（`navColumnVisibility`，窄窗时
    /// macOS 会自动折成 `.detailOnly`，系统侧栏按钮与快捷键也能改）与应用自己的「收成一列图标」
    /// （`isNavCollapsed`）。两套开关必须由这一个动作接管，否则会出现「在一个看不见的栏里切图标态」：
    /// 整栏被系统藏了以后，按钮怎么点都只改图标态，屏幕上一动不动（issue #71）。
    ///
    /// 所以栏不可见时，第一次点击只负责把它叫回来，不动用户原来的图标态；窄窗里同时收成
    /// 46 pt 图标栏 —— 直接展开 140 pt 会被系统再折一次，又回到「点了没反应」。
    func toggleNavPane() {
        guard isNavColumnVisible else {
            navColumnVisibility = .all
            if isNarrowWindow {
                isNavCollapsed = true
                ListPaneSettings.navCollapsed = isNavCollapsed
            }
            return
        }
        isNavCollapsed.toggle()
        ListPaneSettings.navCollapsed = isNavCollapsed
    }

    var isNarrowWindow: Bool { windowWidth < Self.narrowWidth }

    /// 列表栏现在是否可见。窄窗口默认收起，手动展开后按手动值。
    var isListPaneVisible: Bool {
        isNarrowWindow ? (narrowListOverride ?? false) : listPaneExpanded
    }

    func setWindowWidth(_ width: CGFloat) {
        guard abs(width - windowWidth) > 0.5 else { return }
        let wasNarrow = isNarrowWindow
        windowWidth = width
        // 从窄拉宽：丢掉窄窗口下的临时展开，回到上次手动状态。
        if wasNarrow && !isNarrowWindow {
            narrowListOverride = nil
        }
    }

    /// 拖动列表栏分隔条。夹在 200–360，改完立刻落盘。
    func setListPaneWidth(_ width: CGFloat) {
        let clamped = min(max(width, 200), 360)
        guard abs(clamped - listPaneWidth) > 0.5 else { return }
        listPaneWidth = clamped
        ListPaneSettings.width = clamped
    }

    /// 收起或展开列表栏。宽窗口记进 UserDefaults，窄窗口只记临时展开。
    func toggleListPane() {
        if isNarrowWindow {
            narrowListOverride = !(narrowListOverride ?? false)
        } else {
            listPaneExpanded.toggle()
            ListPaneSettings.isVisible = listPaneExpanded
        }
    }

    /// 换范围：清搜索词，选中落到新范围的第一条。
    func applyScope(_ scope: ModuleScope) {
        guard scope.module == nav.active else { return }
        flushPendingSave()
        nav.setScope(scope)
        searchQuery = ""
        // 行内待办的数据只在打开时算，切到这个范围就刷新一次。
        if case .task(.inline) = nav.scope {
            todoOverview = (try? repo.todoOverview()) ?? []
        }
        restoreSelectionForActiveModule()
        persistNavigation()
    }

    /// 切模块。记住的目标模块范围与选中都还原，不清搜索词。
    func selectModule(_ module: AppModule) {
        guard nav.active != module else { return }
        flushPendingSave()
        nav.enter(module)
        restoreSelectionForActiveModule()
        persistNavigation()
    }

    /// 切到模块后把选中落到它记住的那条；没有就选当前范围的第一条。
    func restoreSelectionForActiveModule() {
        switch nav.active {
        case .notes:
            let ids = visibleSummaries().map(\.id)
            restoreSelection(from: ids)
        case .journal:
            // 模板没有列表，选中保持不动。
            if case .templates = nav.journalScope { return }
            var ids = journalEntries.map(\.id)
            if case .today = nav.journalScope {
                let today = JournalDate.today()
                ids = journalEntries.filter { $0.date == today }.map(\.id)
            }
            restoreSelection(from: ids)
        case .clips:
            refreshClips()
            let ids = visibleClips.map(\.id)
            if let id = nav.selection, ids.contains(id) {
                loadNote(id: id)
                return
            }
            if let first = ids.first {
                select(first)
            } else {
                selection = nil
                current = nil
            }
        case .tasks:
            // 行内待办是日记里的行，选中它等于跳去那天，不预先选中。
            if nav.taskScope == .inline { return }
            restoreSelection(from: taskBoardGroups.flatMap { $0.rows.map(\.id) })
        case .other:
            restoreSelection(from: visibleSummaries().map(\.id))
        case .annotation:
            restoreSelection(from: visibleSummaries().map(\.id))
        }
    }

    private func restoreSelection(from ids: [String]) {
        if let id = nav.selection, ids.contains(id) {
            loadNote(id: id)
            return
        }
        if let first = ids.first {
            selection = first
            loadNote(id: first)
        } else {
            selection = nil
            current = nil
        }
    }

    // MARK: - 载入

    /// 日记列表与未完成数。整表加载、每次保存、改任务状态之后都从这里刷新。
    ///
    /// 未完成数要跟着正文走（计划 §7）：编辑完还是旧数字，看上去就像功能坏了。
    /// 侧栏日记行与右栏「当天·未完成」读的都是 `journalEntries`，一处刷两处就一齐变。
    private func refreshJournalLists() {
        journalEntries = (try? repo.journalEntries()) ?? journalEntries
        todoOverview = (try? repo.todoOverview()) ?? todoOverview
    }

    /// 待办模块的全部任务行。整表读一次，分组与排序交给 `TaskBoard`。
    private func refreshTaskBoard() {
        taskBoardRows = (try? repo.taskBoard()) ?? taskBoardRows
    }

    /// 待办列表当前范围的分组。空组不出现，完成与已取消在 `open` 范围里不出现。
    var taskBoardGroups: [TaskBoard.Group] {
        TaskBoard.groups(taskBoardRows, scope: nav.taskScope)
    }

    /// 未完成任务条数。模块栏的「待办」计数用。
    var taskOpenCount: Int { TaskBoard.openCount(taskBoardRows) }

    func isTaskGroupCollapsed(_ status: TaskStatus) -> Bool {
        collapsedTaskGroups.contains(status)
    }

    /// 列表栏顶部那行范围头（「未完成 5」）要不要显示。
    ///
    /// 待办模块只有「行内待办」范围保留它：未完成与全部的组标题自己带条数，页签就在正上方，
    /// 再加一行是重复（issue #70 第 5b 步）。搜索时保留，标题换成「搜索结果」，不是重复。
    var showsListRangeHeader: Bool {
        guard nav.active == .tasks else { return true }
        if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        return nav.taskScope == .inline
    }

    /// 折叠或展开一组。只有完成与已取消可折叠：两组默认收起，其余四个状态不收起。
    func toggleTaskGroup(_ status: TaskStatus) {
        guard status.isFinished else { return }
        if collapsedTaskGroups.contains(status) {
            collapsedTaskGroups.remove(status)
        } else {
            collapsedTaskGroups.insert(status)
        }
    }

    func loadAll(selectFirst: Bool = false) {
        do {
            summaries = try repo.summaries()
            orphanCount = try repo.orphanCount()
            noteCount = try repo.noteCount()
            refreshJournalLists()
            journalTemplateCount = JournalTemplates.templates(for: .journal, in: repo.vaultURL).count
            tags = try repo.allTags(types: repo.mainListTypes)
            refreshOtherScopeData()
            refreshAnnotationData()
            refreshClips()
            resolvedKeys = Set(summaries.map { TextNormalizer.key($0.title) })
            taskRowTable = (try? repo.taskRowTable()) ?? .empty
            refreshTaskBoard()
            if case .tag(let name) = nav.noteScope, !tags.contains(where: { $0.name == name }) {
                nav.setScope(.note(.all))
                persistNavigation()
            }
            if case .tag(let name) = nav.otherScope, !otherTags.contains(where: { $0.name == name }) {
                nav.setScope(.other(.all))
                persistNavigation()
            }
            if case .tag(let name) = nav.annotationScope, !annotationTags.contains(where: { $0.name == name }) {
                nav.setScope(.annotation(.all))
                persistNavigation()
            }

            if let id = selection, summaries.contains(where: { $0.id == id }) {
                loadNote(id: id)
            } else if selectFirst,
                      let first = summaries.first(where: { NoteTypes.descriptor(for: $0.type).inMainList }) {
                selection = first.id
                loadNote(id: first.id)
            } else {
                current = nil
                backlinks = []
                outgoing = []
                danglingTargets = []
                mentions = []
                aliases = []
            }
            // 启动自动选中的第一条、删除后落到的那一条，也要进历史：
            // 否则「最早那一篇」永远回不去（它没经过 `select`）。
            recordCurrentInHistory()
            refreshMentionGroups()
        } catch {
            notify("载入失败：\(error.localizedDescription)", level: .error)
        }
    }

    func loadNote(id: String) {
        // 有的入口（切范围、同步重载）直接换 `current`，不走 `select`。
        // 换了另一篇就收掉编辑会话，免得草稿落在这一篇上。
        if let editing = clipEditingNoteID, editing != id { endClipBodyEdit() }
        do {
            guard let note = try repo.note(id: id) else {
                current = nil
                return
            }
            current = note
            lastSavedBody = note.body
            // 从库里重新读出来 = 外部改写，编辑器要接收这次正文。
            bodyRevision &+= 1
            backlinks = try repo.backlinks(to: id)
            outgoing = try repo.outgoing(from: id)
            danglingTargets = try repo.danglingTargets()
            mentions = try repo.mentions(in: id)
            aliases = try repo.aliases(noteId: id)
            loadAIConversation()
        } catch {
            notify("打开笔记失败：\(error.localizedDescription)", level: .error)
        }
    }

    /// 全库提及聚合。批量面板与菜单状态用。
    func refreshMentionGroups() {
        mentionGroups = (try? repo.mentionGroups()) ?? []
    }

    // MARK: - 导航落盘（issue #94 第 3 条）

    // MARK: - 批注写入桥接（AppStateAnnotations.swift 用）
    //
    // `summaries` / `bodyRevision` 的 setter 与 `persistNavigation` 是 private（同文件），
    // 批注的写入口在另一个文件里，只能从这里过。

    func persistNavigationForAnnotation() {
        persistNavigation()
    }

    /// 批注动作切模块：只换模块与落盘，不替用户另选一条（随后由调用方选中目标）。
    func enterModuleForAnnotation(_ module: AppModule) {
        nav.enter(module)
        persistNavigation()
    }

    /// 批注新建 / 保存 / 删除之后刷新摘要与批注定位状态（当前正文不动）。
    func refreshSummariesForAnnotation() {
        summaries = (try? repo.summaries()) ?? summaries
        refreshAnnotationData()
    }

    /// 当前打开的笔记就是刚刚改过的批注：接住新正文，让编辑器走外部改写。
    func adoptAnnotationBodyEdit(_ saved: Note) {
        current = saved
        lastSavedBody = saved.body
        bodyRevision &+= 1
    }

    /// 把「停在哪一页」写进本机 UserDefaults。
    ///
    /// 只在三处写：切模块、换范围、换选中（每一处都是用户动作的收尾）。
    /// 搜索词不写：重启带一个陈旧的过滤词，看起来像数据丢了。
    private func persistNavigation() {
        guard persistsNavigation else { return }
        NavigationSettings.lastState = NavigationSettings.Snapshot(nav)
    }

    /// 启动还原：读回上次停的那一页。返回有没有真的还原。
    ///
    /// 只还原模块、范围与选中，搜索词保持空。校验不在这里做，而是交给紧接着的
    /// `loadAll(selectFirst:)`（选中不在库里落第一条、标签没笔记用了退回全部）
    /// 与 `restoreSelectionForActiveModule`（按当前模块自己的列表再校一次）。
    private func restoreNavigation() -> Bool {
        guard persistsNavigation, let snapshot = NavigationSettings.lastState else { return false }
        var restored = NavigationState()
        snapshot.apply(to: &restored)
        nav = restored
        // 换成待办模块的行内待办之后顺手把新写法写回去：下次启动不必再迁一次。
        if snapshot.hasLegacyJournalTodosScope { persistNavigation() }
        return true
    }

    // MARK: - 选择

    func select(_ id: String?) {
        guard let id else { return }
        // 编辑中直接点别的笔记 / 剪藏也要先把正文存下去。
        endClipBodyEdit()
        flushPendingSave()
        // 访问历史的唯一记账点（回退 / 前进时由 `isRestoringHistory` 挡住）。
        recordCurrentInHistory(to: id)
        selection = id
        loadNote(id: id)
        markOpenedClipReadIfNeeded(id: id)
    }

    // MARK: - 返回 / 前进

    /// 编辑器回报滚动位置与插入点。同一篇反复刷新只留最后一次。
    func updateViewport(scrollY: CGFloat, caret: Int) {
        guard let id = selection else { return }
        viewports[id] = NavigationEntry(noteID: id, scrollY: scrollY, caret: caret)
        // 当前条目跟着走：离开时它就是「回到这里要恢复的位置」。
        if history.current?.noteID == id {
            history.updateCurrent(scrollY: scrollY, caret: caret)
        }
    }

    /// 回退到上一篇。跳过已删除的笔记；一条都去不了就什么都不做。
    func goBack() {
        navigate { $0.goBack() }
    }

    /// 前进到下一篇。
    func goForward() {
        navigate { $0.goForward() }
    }

    private func navigate(_ step: (inout NavigationHistory) -> NavigationEntry?) {
        guard !isRestoringHistory else { return }
        // 先清掉已删除的笔记：不清的话按钮亮着、点了没反应，或者反复跳过同一条。
        let known = Set(summaries.map(\.id))
        history.prune { !known.contains($0) }
        while let entry = step(&history) {
            guard let position = position(for: entry) else { continue }
            viewportRestore = EditorViewportRestore(
                id: nextViewportRestoreID(),
                scrollY: position.scrollY,
                caret: position.caret
            )
            isRestoringHistory = true
            select(entry.noteID)
            isRestoringHistory = false
            refreshHistoryFlags()
            return
        }
        refreshHistoryFlags()
    }

    /// 条目对应的恢复位置。库里没有这篇（已删除）返回 nil，让调用方跳过。
    private func position(for entry: NavigationEntry) -> NavigationEntry? {
        guard summaries.contains(where: { $0.id == entry.noteID }) else { return nil }
        return viewports[entry.noteID] ?? entry
    }

    /// 记当前选中的这一篇（`to` 为空时用 `selection`）。同一篇重复调用不产生新条目。
    private func recordCurrentInHistory(to destination: String? = nil) {
        guard !isRestoringHistory else { return }
        guard let id = destination ?? selection else { return }
        history.record(viewports[id] ?? NavigationEntry(noteID: id))
        refreshHistoryFlags()
    }

    private func refreshHistoryFlags() {
        canGoBack = history.canGoBack
        canGoForward = history.canGoForward
    }

    private func nextViewportRestoreID() -> Int {
        viewportRestoreSeq += 1
        return viewportRestoreSeq
    }

    /// 打开剪藏时按设置自动标已读。放在统一的选择入口，侧栏、⌘P、右栏跳转都会命中。
    private func markOpenedClipReadIfNeeded(id: String) {
        guard clipSettings.markReadOnOpen,
              let note = current, note.id == id,
              note.type == NoteTypes.clipID,
              note.metaFields[ClipFields.status] == ClipStatus.unread.rawValue
        else { return }
        setClipStatus(id: id, status: .read)
    }

    /// 侧栏列表。搜索优先，其次是当前范围。
    ///
    /// 「全部」= 普通笔记，日记单独一层；孤儿也排除日记。
    /// 搜索命中在「含日记」时会带上日记。
    func visibleSummaries() -> [NoteSummary] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if nav.active == .clips { return [] }
        if !q.isEmpty {
            return (try? repo.search(q, types: searchTypes)) ?? []
        }
        switch nav.active {
        case .notes:
            switch nav.noteScope {
            case .all:
                return noteSummaries
            case .orphans:
                return noteSummaries.filter { $0.backlinkCount == 0 && $0.outgoingCount == 0 }
            case .tag(let name):
                let ids = Set(occurrenceSummaryIds(tagged: name))
                return noteSummaries.filter { ids.contains($0.id) }
            }
        case .other:
            switch nav.otherScope {
            case .all:
                return otherSummaries
            case .untagged:
                return otherSummaries.filter { otherUntaggedIds.contains($0.id) }
            case .tag(let name):
                let ids = Set(otherSummaryIds(tagged: name))
                return otherSummaries.filter { ids.contains($0.id) }
            }
        case .annotation:
            return visibleAnnotationSummaries()
        default:
            return []
        }
    }

    /// 当前模块搜索要查哪些类型。每个模块只查自己的，互不串。
    var searchTypes: Set<String> {
        switch nav.active {
        case .clips:
            return [NoteTypes.clipID]
        case .journal:
            return [NoteTypes.journalID]
        case .tasks:
            return [NoteTypes.taskID]
        case .notes:
            return Set(repo.mainListTypes)
        case .other:
            return [NoteTypes.otherID]
        case .annotation:
            return [NoteTypes.annotationID]
        }
    }

    /// 普通笔记（不含日记）。所有「全部 / 孤儿 / 标签」列表都从这里过滤。
    var noteSummaries: [NoteSummary] {
        summaries.filter { NoteTypes.descriptor(for: $0.type).inMainList }
    }

    /// 「其他」模块的全部条目与计数。归属只看 `type = other`。
    var otherSummaries: [NoteSummary] {
        summaries.filter { $0.type == NoteTypes.otherID }
    }

    var otherCount: Int { otherSummaries.count }

    var otherUntaggedCount: Int { otherUntaggedIds.count }

    /// 刷新「其他」的标签与无标签集合。保存与 loadAll 后调用。
    private func refreshOtherScopeData() {
        otherTags = (try? repo.allTags(types: [NoteTypes.otherID])) ?? otherTags
        let ids = Set(otherSummaries.map(\.id))
        let tagged = (try? repo.taggedNoteIds(types: [NoteTypes.otherID])) ?? []
        otherUntaggedIds = ids.subtracting(tagged)
    }

    /// 搜索结果里的日记命中。侧栏把日记单独渲染成日期行。
    ///
    /// 目前侧栏直接从 `visibleSummaries()` 里按 `isJournal` 分组，不重复查库。
    func journalSearchHits() -> [NoteSummary] {
        visibleSummaries().filter(\.isJournal)
    }

    /// 当前范围里笔记的数量。侧栏标题用。
    func visibleCount() -> Int { visibleSummaries().count }

    private func occurrenceSummaryIds(tagged name: String) -> [String] {
        (try? repo.summaries(tagged: name, types: repo.mainListTypes))?.map(\.id) ?? []
    }

    private func otherSummaryIds(tagged name: String) -> [String] {
        (try? repo.summaries(tagged: name, types: [NoteTypes.otherID]))?.map(\.id) ?? []
    }

    /// 切模块并指定范围。范围与模块不匹配时只切模块。
    func enterModule(_ module: AppModule, scope: ModuleScope) {
        nav.enter(module, scope: scope)
        persistNavigation()
    }

    /// 只改当前模块的范围。
    func setModuleScope(_ moduleScope: ModuleScope) {
        nav.setScope(moduleScope)
        persistNavigation()
    }

    /// `⌘N`：按当前模块分流。笔记与待办 → 新建面板；日记 → 今天；剪藏 → 新建剪藏。
    func newInActiveModule() {
        switch nav.active {
        case .notes: requestNewNote()
        case .journal: goToToday()
        case .clips: isShowingNewClip = true
        case .tasks: requestNewNote(isTask: true)
        case .other: requestNewNote(isOther: true)
        case .annotation:
            notify("在原文里选中一段文字，右键选择「添加批注…」。", level: .info)
        }
    }

    /// 打开新建面板。四个入口共用（issue #90）。
    ///
    /// 面板读的是 `newNoteRequest`，所以每次打开前都要整份覆盖：上一次的模板、
    /// 回调、转换行号不能漏到这一次。
    func requestNewNote(
        title: String = "",
        isTask: Bool = false,
        isOther: Bool = false,
        opensAfterCreate: Bool = true,
        hint: String? = nil,
        convertLineIndex: Int? = nil,
        onCreated: ((Note) -> Void)? = nil,
        onCancelled: (() -> Void)? = nil
    ) {
        newNoteRequest = NewNoteRequest(
            title: title,
            isTask: isTask,
            isOther: isOther && !isTask,
            opensAfterCreate: opensAfterCreate,
            hint: hint,
            onCreated: onCreated,
            onCancelled: onCancelled,
            convertLineIndex: convertLineIndex
        )
        isShowingNewNote = true
    }

    /// 面板取消（按钮、`Esc`、点相似笔记跳走）。不建任何东西。
    ///
    /// 回调只跑一次：清掉请求再调，重复取消不会重复补 `]]`。
    func cancelNewNote() {
        let request = newNoteRequest
        newNoteRequest = NewNoteRequest()
        request.onCancelled?()
    }

    /// `⌘N` 菜单标题，跟着模块变。
    var newInActiveModuleTitle: String {
        switch nav.active {
        case .notes: return "新建笔记"
        case .journal: return "打开今天的日记"
        case .clips: return "新建剪藏…"
        case .tasks: return "新建待办…"
        case .other: return "新建其他条目…"
        case .annotation: return "添加批注…"
        }
    }

    /// 中栏顶部那句话：没有选中任何东西时显示。
    ///
    /// 待办模块说「待办」不说「笔记」：进了待办模块还在说笔记，看上去就像选错了地方。
    var contentPaneEmptyTitle: String {
        switch nav.active {
        case .tasks: return "没有选中待办"
        case .other: return "没有选中条目"
        case .annotation: return "没有选中批注"
        default: return "没有选中笔记"
        }
    }

    /// `⌘P` Quick Open 的查询。
    func quickOpenItems(query: String, limit: Int = 12) -> [QuickOpenItem] {
        (try? repo.quickOpen(query: query, limit: limit)) ?? []
    }

    /// 打开 Quick Open 选中的条目。条目属于「其他」时切到「其他」模块，
    /// 其余仍按原来的入口落在「笔记」模块（任务打开的仍是任务笔记本身）。
    func openQuickOpenItem(_ item: QuickOpenItem) {
        let module = Self.module(forNoteType: item.type)
        selectModule(module)
        if !visibleSummaries().contains(where: { $0.id == item.id }) {
            applyScope(Self.allScope(for: module))
        }
        if current?.id != item.id { select(item.id) }
    }

    /// 笔记类型 → 它归属的模块。⌘P 与「打开原文 / 独立打开批注」共用这一份。
    static func module(forNoteType type: String) -> AppModule {
        switch type {
        case NoteTypes.otherID: return .other
        case NoteTypes.annotationID: return .annotation
        case NoteTypes.journalID: return .journal
        case NoteTypes.clipID: return .clips
        case NoteTypes.taskID: return .tasks
        default: return .notes
        }
    }

    /// 各模块的「全部」范围（切模块跳转时兜底用）。
    static func allScope(for module: AppModule) -> ModuleScope {
        switch module {
        case .notes: return .note(.all)
        case .journal: return .journal(.all)
        case .clips: return .clip(.all)
        case .tasks: return .task(.all)
        case .other: return .other(.all)
        case .annotation: return .annotation(.all)
        }
    }

    func filteredSummaries() -> [NoteSummary] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return summaries }
        do {
            return try repo.search(q, types: searchTypes)
        } catch {
            return summaries
        }
    }

    // MARK: - 日记

    /// 打开某天的日记；不存在就按模板与待办融合新建。`⌘⇧J` 与演示数据都走这里。
    ///
    /// `templates` 传 nil 时按「模板…」记住的选择取，记忆失效才退回 order 最小的前两个。
    @discardableResult
    func openJournal(on date: String, using templates: [String]? = nil) -> Note? {
        flushPendingSave()
        do {
            let names = templates ?? JournalTemplates.newJournalNames(in: repo.vaultURL)
            let note = try repo.journalNote(on: date, using: names)
            loadAll()
            nav.enter(.journal, scope: .journal(.all))
            searchQuery = ""
            selection = note.id
            loadNote(id: note.id)
            return note
        } catch {
            DebugLog.write("openJournal(\(date)) failed: \(error.localizedDescription)")
            notify("打开日记失败：\(error.localizedDescription)", level: .error)
            return nil
        }
    }

    /// `⌘⇧J`：打开今天。没有就建。
    func goToToday() {
        _ = openJournal(on: JournalDate.today())
    }

    /// 正文里任务行的行号。融合与未完成计数要跳过这些行。
    ///
    /// 读库失败时当作「没有任务行」：融合是可选动作，不能因为它整个失败。
    private func taskRowLines(in body: String) -> Set<Int> {
        (try? repo.taskRowLines(in: body)) ?? []
    }

    // MARK: - 日记补记（issue #59）

    /// 补记面板的预演结论。视图只读它，不自己算。
    struct BackdatePreview: Equatable {
        var day: String
        /// 这一天是否已有日记。为真时面板的按钮是「打开」。
        var exists: Bool
        /// 下一次新建会用到的模板名。
        var templateNames: [String]
        /// **真正会并进正文的条数**：与 `journalNote(on:using:)` 同一套骨架、同一个 `JournalMerge.merge`，
        /// 骨架里已有的同名待办会被判重跳过。已有日记时为 0。
        var carryCount: Int
        /// 上一篇里未完成待办的候选条数（并入前）。`carryCount` 为 0 时用它区分
        /// 「来源没有待办」与「来源的待办骨架里已经有了」。
        var sourceOpenCount: Int
        /// 上一篇日记的日期。
        var carryFrom: String?
        /// 下一篇日记的日期。面板提示「不会改动它」用。
        var nextDay: String?
        var isToday: Bool
    }

    /// 取证/调试用：面板打开时优先用它当初始日期。面板取走一次就清掉。
    var pendingBackdateDay: String?
    /// 面板里最近一次失败的原因。就地显示在按钮上方，换日期或成功时清掉。
    @Published var backdateError: String?

    /// 面板默认日期：从「昨天」往前找最近一个没有日记的日子，最多回看 60 天。
    ///
    /// 不默认今天：补记的常见场景是补前一天，落在缺失日上打开就能直接回车。
    func defaultBackdateDay() -> String {
        let yesterday = JournalDate.offset(JournalDate.today(), by: -1)
        return JournalBackfill.nearestMissingDay(startingAt: yesterday, known: repo.journalDays(), limit: 60)
            ?? yesterday
    }

    /// 某一天的预演结论。面板每次改日期都重新算一次。
    ///
    /// 已有日记时 `carryCount` / `sourceOpenCount` / `carryFrom` 归零：那天的正文不会被重写，也就没有「带入」。
    ///
    /// `carryCount` 必须是**真并入数**，不能拿来源的未完成项条数顶替：模板骨架里已有同名待办时
    /// `JournalMerge` 会判重跳过，面板说「带入 4 条」就得真是 4 条。行内待办与任务引用行都算
    /// （issue #97），`sourceOpenCount` 是两部分候选条数相加。
    func backdatePreview(day: String) -> BackdatePreview {
        let normalized = (try? JournalDate.normalized(day)) ?? day
        let exists = repo.journalExists(on: normalized)
        let previous = (try? repo.previousJournal(before: normalized)) ?? nil
        let next = (try? repo.nextJournal(after: normalized)) ?? nil
        let templateNames = JournalTemplates.newJournalNames(in: repo.vaultURL)
        // 与 `journalNote(on:using:)` 完全同一套：骨架取自同名模板，融合走同一个 `carry`。
        // 行内待办要跳过任务行（计划 §7），任务引用行只收未完成的。
        let items = previous.map { source in
            JournalMerge.openTodos(in: source.body, skippingLines: taskRowLines(in: source.body))
        } ?? []
        let taskRefs = previous.flatMap { try? repo.carryableTaskRefs(in: $0.body) } ?? []
        let carried = JournalMerge.carry(
            into: JournalTemplates.skeleton(named: templateNames, in: repo.vaultURL),
            todos: items,
            taskRefs: taskRefs
        ).added
        return BackdatePreview(
            day: normalized,
            exists: exists,
            templateNames: templateNames,
            carryCount: exists ? 0 : carried,
            sourceOpenCount: exists ? 0 : items.count + taskRefs.count,
            carryFrom: exists ? nil : previous.flatMap { GRDBNoteRepository.journalDay(of: $0) },
            nextDay: next.flatMap { GRDBNoteRepository.journalDay(of: $0) },
            isToday: normalized == JournalDate.today()
        )
    }

    /// 打开补记面板。`pendingBackdateDay` 已经被预置时不覆盖它。
    func openBackdateSheet() {
        backdateError = nil
        if pendingBackdateDay == nil { pendingBackdateDay = defaultBackdateDay() }
        isShowingBackdateSheet = true
    }

    /// 补记某天：没有就按模板 + 上一篇未完成待办新建，已有就打开。
    ///
    /// 复用 `openJournal(on:)` 那条链路，模板、待办融合、落盘、索引刷新、选中都不另写一份。
    /// 失败时把原因写进 `backdateError` 与状态栏并返回 nil，面板留在原地。
    @discardableResult
    func backfillJournal(on day: String) -> Note? {
        let normalized: String
        do {
            normalized = try JournalDate.normalized(day)
        } catch {
            return failBackdate("补记失败：\(error.localizedDescription)", level: .error)
        }
        // 选择器只给到今天；这里是第二道，防止别的入口绕过去（设计 B01）。
        guard !JournalBackfill.isFuture(normalized, today: JournalDate.today()) else {
            return failBackdate("\(normalized) 还没到，不能补记未来的日记。", level: .warning)
        }
        // 必须在建之前取：建完再问就永远返回「已存在」。
        let preview = backdatePreview(day: normalized)
        guard let note = openJournal(on: normalized) else {
            // `openJournal` 已经把原因写进状态栏，这里同步一份给面板。
            return failBackdate(statusMessage ?? "补记失败：\(normalized) 的日记没建成。", level: .error)
        }
        if preview.exists {
            notify("打开 \(normalized) 的日记。", level: .info)
        } else if preview.carryCount > 0, let from = preview.carryFrom {
            notify("已建 \(normalized) 的日记，从 \(JournalTodo.short(from)) 带入 \(preview.carryCount) 条。", level: .success)
        } else {
            notify("已建 \(normalized) 的日记。", level: .success)
        }
        backdateError = nil
        isShowingBackdateSheet = false
        return note
    }

    private func failBackdate(_ message: String, level: StatusLevel) -> Note? {
        backdateError = message
        notify(message, level: level)
        return nil
    }

    // MARK: - 日记待办融合（issue #48）

    /// 「融合上次未完成」：把上一篇日记的未完成待办按标题路径并进当前日记。
    ///
    /// 段归属、落点、判重、缺段补标题链都在 `JournalMerge.merge`。
    /// 这里只负责取上一篇、落库、给提示；与光标无关，插入位置由标题决定。
    @discardableResult
    func mergePreviousTodos() -> Bool {
        flushPendingSave()
        guard let note = current, note.type == NoteTypes.journalID else {
            notify("只有日记能融合未完成待办。", level: .warning)
            return false
        }
        guard let day = note.metaFields["date"], !day.isEmpty else { return false }
        guard let previous = try? repo.previousJournal(before: day),
              let previousDay = previous.metaFields["date"] else {
            notify("没有更早的日记可融合。", level: .warning)
            return false
        }
        let short = JournalTodo.short(previousDay)
        // 行内待办整块搬；任务引用行只搬未完成的（issue #97）。两类都不跨段、不改形态。
        let items = JournalMerge.openTodos(
            in: previous.body,
            skippingLines: taskRowLines(in: previous.body)
        )
        let taskRefs = (try? repo.carryableTaskRefs(in: previous.body)) ?? []
        guard !items.isEmpty || !taskRefs.isEmpty else {
            notify("\(short) 没有未完成项。", level: .warning)
            return false
        }

        let result = JournalMerge.carry(
            into: note.body,
            todos: items,
            taskRefs: taskRefs,
            skippingLines: taskRowLines(in: note.body)
        )
        guard result.added > 0 else {
            notify("\(short) 的未完成项已经在正文里了。", level: .warning)
            return false
        }

        var updated = note
        updated.body = result.body
        var meta = note.metaFields
        meta["carryFrom"] = previousDay
        updated.setMetaFields(meta)
        do {
            let saved = try repo.save(updated)
            loadAll()
            nav.enter(.journal, scope: .journal(.all))
            searchQuery = ""
            selection = saved.id
            loadNote(id: saved.id)
            notify(result.statusText, level: .success)
            return true
        } catch {
            notify("融合未完成待办失败：\(error.localizedDescription)", level: .error)
            return false
        }
    }

    // MARK: - 日记模板（记忆 + 「模板…」）

    /// 「模板…」里的候选：vault 里给日记用的模板，按 order 升序。
    ///
    /// `template.for: task` 的那一份不在这里出现：它只进新建待办面板（计划 §9）。
    func journalTemplateChoices() -> [JournalTemplate] {
        JournalTemplates.templates(for: .journal, in: repo.vaultURL)
    }

    /// 新建待办面板的模板候选：只列 `template.for: task` 的，按 order 升序。
    /// 面板自己加一项「空白」（不选模板）。
    func taskTemplateChoices() -> [JournalTemplate] {
        JournalTemplates.templates(for: .task, in: repo.vaultURL)
    }

    /// 下一次新建日记会用的模板名（记忆优先，失效退回默认）。
    func journalTemplateNames() -> [String] {
        JournalTemplates.newJournalNames(in: repo.vaultURL)
    }

    /// 不带记忆的默认模板名：order 最小的前 `limit` 个。
    func defaultJournalTemplateNames(limit: Int = 2) -> [String] {
        JournalTemplates.defaultNames(in: repo.vaultURL, limit: limit)
    }

    /// 面板里保存一份模板：`existing` 为 nil 时新建，否则覆盖（含改名）。
    ///
    /// 落盘格式由 `JournalTemplates.create/update` 决定，这里只补一条状态提示。
    /// 下一次 `⌘⇧J` 会重新读目录，所以保存后立刻生效，不用重启。
    @discardableResult
    func saveJournalTemplate(
        _ existing: JournalTemplate?,
        name: String,
        order: String,
        body: String
    ) throws -> JournalTemplate {
        let saved: JournalTemplate
        if let existing {
            saved = try JournalTemplates.update(existing, name: name, order: order, body: body, in: repo.vaultURL)
            // 改名后记忆里的旧名字换成新名字，否则下次新建会以为模板没了。
            let remembered = JournalTemplateMemory.names
            if saved.name != existing.name, remembered.contains(existing.name) {
                JournalTemplateMemory.names = remembered.map { $0 == existing.name ? saved.name : $0 }
            }
        } else {
            saved = try JournalTemplates.create(name: name, order: order, body: body, in: repo.vaultURL)
        }
        notify(existing == nil ? "模板已新建：\(saved.name)" : "模板已保存：\(saved.name)", level: .success)
        return saved
    }

    /// 面板里拖动排序：按 `ordered` 把 `template.order` 重写成 1..n，勾选记忆跟着新顺序走。
    ///
    /// 记忆的语义是「勾选了哪几份」（集合），数组顺序只是缓存；这里按新 order 重写缓存，
    /// 勾没勾不变。`newJournalNames` 本来就会按 order 再排一次，所以即使缓存没换成也不丢选择。
    /// 落盘失败直接抛给面板：面板把错误显示出来并重读磁盘，不会只改界面不落盘。
    /// 「按 order 最小的前两个」仍由 `defaultJournalTemplateNames` 按当前 order 算，这里不改它的语义。
    @discardableResult
    func reorderJournalTemplates(_ ordered: [JournalTemplate]) throws -> [JournalTemplate] {
        let written = try JournalTemplates.reorder(ordered, in: repo.vaultURL)
        let remembered = JournalTemplateMemory.names
        if !remembered.isEmpty {
            let reordered = JournalTemplates.reorderedMemory(remembered, by: written)
            if reordered != remembered { JournalTemplateMemory.names = reordered }
        }
        notify("模板顺序已保存：" + written.map(\.name).joined(separator: " → "), level: .success)
        return written
    }

    /// 面板里删除一份模板。记忆里留着已删掉的名字没有意义，顺手清掉。
    func deleteJournalTemplate(_ template: JournalTemplate) throws {
        try JournalTemplates.delete(template, in: repo.vaultURL)
        let remembered = JournalTemplateMemory.names
        if remembered.contains(template.name) {
            JournalTemplateMemory.names = remembered.filter { $0 != template.name }
        }
        notify("模板已删除：\(template.name)", level: .success)
    }

    /// 「模板…」确认：覆盖记忆。只影响之后新建的日记，不改已有日记正文。
    func setJournalTemplateNames(_ names: [String]) {
        JournalTemplateMemory.names = names
        let applied = journalTemplateNames()
        // 设置存下了、面板也告诉了用户下次会怎样，算一次完成反馈。
        notify(
            applied.isEmpty
                ? "下次新建日记不加模块骨架。"
                : "下次新建日记将用：\(applied.joined(separator: "、"))。",
            level: .success
        )
    }

    /// `⌘⇧T`：打开待办模块并选中「未完成」范围（计划 §10.2）。
    /// 旧的待办总览面板不再进这里，行内待办改在「行内待办」范围看。
    func openTaskBoard() {
        flushPendingSave()
        refreshTaskBoard()
        nav.enter(.tasks, scope: .task(.open))
        searchQuery = ""
        restoreSelectionForActiveModule()
        persistNavigation()
    }

    /// 待办列表按 `↩` 打开选中的那一行。
    ///
    /// 任务详情页下一步做，这一步先打开任务笔记本身；行内待办没有笔记可开，跳去它最近出现的那天。
    func openSelectedTask() {
        guard nav.active == .tasks, let id = selection else { return }
        if nav.taskScope == .inline {
            guard let todo = todoOverview.first(where: { $0.id == id }) else { return }
            jumpToTodo(todo)
            return
        }
        select(id)
    }

    /// 从「行内待办」列表跳到「最近出现」那天，并把那一行滚到可见。
    func jumpToTodo(_ todo: JournalTodo) {
        guard let note = try? repo.journal(on: todo.lastDate) else {
            notify("找不到 \(todo.lastDate) 的日记", level: .warning)
            return
        }
        flushPendingSave()
        nav.enter(.journal, scope: .journal(.all))
        searchQuery = ""
        selection = note.id
        loadNote(id: note.id)
        revealInEditor(todo.text)
    }

    /// 日记的提及开关。改完立即重扫全部日记，右栏当场能看到变化。
    func setJournalScanMentions(_ enabled: Bool) {
        JournalMentionSettings.scanMentions = enabled
        journalScanMentions = enabled
        repo.journalScanMentions = enabled
        do {
            try repo.reindexJournalMentions()
            reloadCurrent()
            notify(enabled ? "日记已参与提及扫描。" : "日记不再参与提及扫描。", level: .success)
        } catch {
            notify("重扫日记提及失败：\(error.localizedDescription)", level: .error)
        }
    }

    /// 在编辑区里选中并滚到某段文字。找不到就什么都不做。
    func revealInEditor(_ text: String) {
        let needle = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let textView = Self.findTextView(in: window.contentView!) else { return }
            let full = textView.string as NSString
            let range = full.range(of: needle)
            guard range.location != NSNotFound else { return }
            textView.setSelectedRange(range)
            textView.scrollRangeToVisible(range)
        }
    }

    private static func findTextView(in view: NSView) -> NSTextView? {
        if let textView = view as? NSTextView { return textView }
        for sub in view.subviews {
            if let found = findTextView(in: sub) { return found }
        }
        return nil
    }

    /// 正文与 `body` 一致的编辑区。窗口里还有搜索框的 field editor，不能只取第一个 `NSTextView`。
    /// 供 `AppStateAI` 取编辑区选区用，不能是 private。
    static func editorTextView(in view: NSView, matching body: String) -> NSTextView? {
        var candidates: [NSTextView] = []
        collectTextViews(in: view, into: &candidates)
        return candidates.first { $0.string == body } ?? candidates.first
    }

    private static func collectTextViews(in view: NSView, into out: inout [NSTextView]) {
        if let textView = view as? NSTextView { out.append(textView) }
        for sub in view.subviews { collectTextViews(in: sub, into: &out) }
    }

    // MARK: - 新建

    /// 新建面板的唯一落库入口（issue #90）。
    ///
    /// 待办的 `task.status` 与 `task.due` 在这里一次写好。不要建完再调
    /// `setTaskStatus` / `setTaskDue`：那是三次文件写入、三次 `updated` 刷新。
    ///
    /// - Parameter template: 待办模板名（`template.for: task`）。`nil` 或名字读不出来时
    ///   正文为空，只写 frontmatter。
    /// - Parameter status: 待办初始状态。
    /// - Parameter due: `task.due`，`YYYY-MM-DD`。`nil` 不写这个键。
    @discardableResult
    func createNote(
        title: String,
        isTask: Bool = false,
        isOther: Bool = false,
        template: String? = nil,
        status: TaskStatus = .todo,
        due: String? = nil
    ) -> Note? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let request = newNoteRequest
        let kind = isTask ? SaveNoteKind.task : (isOther ? .other : .note)
        do {
            let note: Note
            if isTask {
                let body = JournalTemplates.taskBody(named: template, in: repo.vaultURL)
                note = try repo.createTask(title: trimmed, body: body, status: status, due: due)
            } else if isOther {
                note = try repo.create(title: trimmed, type: NoteTypes.otherID)
            } else {
                note = try repo.create(title: trimmed)
            }
            if let lineIndex = request.convertLineIndex {
                rewriteConvertedLine(lineIndex, title: note.title)
            }
            loadAll()
            isShowingNewNote = false
            newNoteRequest = NewNoteRequest()
            if request.opensAfterCreate { select(note.id) }
            // 不跳转的入口（补全新建、悬空行、转换）停在原处，
            // 不给一句话用户看不出建成功了。
            if !request.opensAfterCreate {
                notify(
                    kind == .task ? "已新建待办《\(note.title)》。"
                        : kind == .other ? "已新建其他条目《\(note.title)》。"
                        : "已新建笔记《\(note.title)》。",
                    level: .success
                )
            }
            request.onCreated?(note)
            return note
        } catch {
            // 面板里的重名提示说「待办 / 条目」，错误文案也跟着说，不跟类型对不上。
            if case NoteWriter.SaveError.titleTaken(let title) = error {
                switch kind {
                case .task:
                    notify("已有同名待办《\(title)》，没有保存", level: .warning)
                    return nil
                case .other:
                    notify("已有同名条目《\(title)》，没有保存", level: .warning)
                    return nil
                case .note:
                    break
                }
            }
            notify(
                kind == .task ? "新建待办失败：\(error.localizedDescription)"
                    : kind == .other ? "新建其他条目失败：\(error.localizedDescription)"
                    : "新建失败：\(error.localizedDescription)",
                level: .error
            )
            return nil
        }
    }

    /// 新建面板落库时选的类型。
    enum SaveNoteKind { case note, task, other }

    // MARK: - 在「笔记」与「其他」之间移动

    /// 当前笔记能移到哪去。「笔记」↔「其他」，其余类型返回 nil。
    var currentMoveTarget: AppModule? {
        switch current?.type {
        case NoteTypes.noteID: return .other
        case NoteTypes.otherID: return .notes
        default: return nil
        }
    }

    var currentMoveTitle: String {
        currentMoveTarget == .notes ? "移到笔记" : "移到其他"
    }

    /// 菜单命令：把当前笔记移到另一个模块。
    @discardableResult
    func moveCurrentNote() -> Bool {
        guard let target = currentMoveTarget, let id = current?.id else { return false }
        return moveNote(id: id, to: target)
    }

    /// 把一篇笔记移到「笔记」或「其他」。只改类型；正文、标题、标签、别名、链接全留着。
    ///
    /// 移动后保持当前笔记打开：`loadAll` 按 `selection` 重新载入，只刷新模块归属与计数。
    @discardableResult
    func moveNote(id: String, to module: AppModule) -> Bool {
        let targetType: String
        switch module {
        case .notes: targetType = NoteTypes.noteID
        case .other: targetType = NoteTypes.otherID
        default:
            notify("只有「笔记」与「其他」可以互相移动。", level: .warning)
            return false
        }
        flushPendingSave()
        do {
            let saved = try repo.setNoteType(id: id, to: targetType)
            loadAll()
            notify("已移到「\(module.title)」：\(saved.title)", level: .success)
            return true
        } catch {
            notify("移动失败：\(error.localizedDescription)", level: .error)
            return false
        }
    }

    /// 「转为待办」确认后把这一行换成 `- [ ] [[标题]]`（§6.5）。
    ///
    /// 只改正文，待办已经建好；换完照常落库并让编辑器按 `bodyRevision` 接，
    /// 那条路走 `applyExternalText`（撤销栈以新正文为新起点）。
    private func rewriteConvertedLine(_ lineIndex: Int, title: String) {
        guard var note = current else { return }
        guard let next = TodoConversion.wrappingLink(in: note.body, at: lineIndex, title: title) else { return }
        note.body = next
        do {
            let saved = try repo.save(note)
            lastSavedBody = saved.body
            current = saved
            loadNote(id: saved.id)
        } catch {
            notify("转为待办失败：\(error.localizedDescription)", level: .error)
        }
    }

    // MARK: - 保存

    /// 编辑区每改一次调用。500 ms 防抖后落库。
    func bodyDidChange(_ body: String) {
        guard var note = current else { return }
        note.body = body
        current = note

        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run { self?.flushPendingSave() }
        }
    }

    /// 立即落库。切换笔记、失焦、退出时调用。
    ///
    /// 返回 `false` 表示真的写失败了。更新安装前要靠它判断「能不能动 App」：
    /// 没存进去就不替换、不退出，避免把用户刚敲的字留在旧进程的内存里。
    @discardableResult
    func flushPendingSave() -> Bool {
        saveTask?.cancel()
        saveTask = nil
        guard var note = current else { return true }
        guard note.body != lastSavedBody else { return true }
        note.body = current?.body ?? note.body
        do {
            let saved = try repo.save(note)
            current = saved
            lastSavedBody = saved.body
            // 只刷新索引相关状态，不重建整表以免抖动
            let keepSelection = selection
            summaries = try repo.summaries()
            orphanCount = try repo.orphanCount()
            refreshOtherScopeData()
            refreshAnnotationData()
            resolvedKeys = Set(summaries.map { TextNormalizer.key($0.title) })
            selection = keepSelection
            if let id = keepSelection {
                backlinks = try repo.backlinks(to: id)
                outgoing = try repo.outgoing(from: id)
                danglingTargets = try repo.danglingTargets()
                mentions = try repo.mentions(in: id)
            }
            refreshMentionGroups()
            refreshJournalLists()
            return true
        } catch {
            notify("保存失败：\(error.localizedDescription)", level: .error)
            return false
        }
    }

    func updateStatus(_ status: NoteStatus) {
        guard var note = current else { return }
        note.status = status
        current = note
        do {
            _ = try repo.save(note)
            loadAll()
        } catch {
            notify("状态保存失败：\(error.localizedDescription)", level: .error)
        }
    }

    /// 改任务状态。正文不动：状态存在任务笔记的 frontmatter 里。
    ///
    /// 两个入口都打到这里：渲染态点任务行复选框、源码态手改方括号
    /// （`docs/计划-待办任务双链.md` §6.1、§6.4）。下游只有 `repo.setTaskStatus` 一条写入路径。
    ///
    /// 写前先把当前笔记的待写正文交掉：状态写入读的是库里的那一篇，不交会把刚敲的字
    /// 留在内存里。写后刷新编辑器判任务行用的表（勾选态跟着状态走）与日记列表的未完成数；
    /// 当前笔记正好是这篇任务时，也换成写入后的版本。
    func setTaskStatus(id: String, status: TaskStatus) {
        flushPendingSave()
        do {
            let saved = try repo.setTaskStatus(id: id, status: status)
            taskRowTable = (try? repo.taskRowTable()) ?? .empty
            refreshTaskBoard()
            refreshJournalLists()
            if current?.id == saved.id { current = saved }
        } catch {
            notify("改任务状态失败：\(error.localizedDescription)", level: .error)
        }
    }

    /// 改任务到期日（`task.due`，`YYYY-MM-DD`）。`nil` 删掉这个键。
    ///
    /// 与 `setTaskStatus` 同一条链路：`repo.setTaskDue` 改 frontmatter，`save` 负责刷 `updated`、
    /// 写文件与重算索引，正文不动。列表副信息（「到期 12-06」）读 `taskBoardRows`，写后要跟着刷。
    func setTaskDue(id: String, due: String?) {
        flushPendingSave()
        do {
            let saved = try repo.setTaskDue(id: id, due: due)
            refreshTaskBoard()
            if current?.id == saved.id { current = saved }
        } catch {
            notify("改到期日失败：\(error.localizedDescription)", level: .error)
        }
    }

    func deleteNote(id: String) {
        do {
            try repo.delete(id: id)
            // vault 里也删掉。导出本身只写不删，删除必须显式做，否则删了的笔记会在下次同步时复活。
            if syncSettings.isConfigured || !syncSettings.vaultPath.isEmpty {
                try? VaultSync(repo: repo, settings: syncSettings).removeFromVault(id: id)
            }
            if selection == id {
                selection = nil
                current = nil
            }
            loadAll(selectFirst: true)
        } catch {
            notify("删除失败：\(error.localizedDescription)", level: .error)
        }
    }

    // MARK: - 引用导航

    /// 点击引用：已有则跳转，没有则开面板（issue #90）。
    ///
    /// 不在这一步直接建：建笔记也是「新建」，要能选类型、模板。
    /// 面板里改完标题后跳到新笔记；取消则停在原地。
    func openTitle(_ rawTitle: String) {
        let key = TextNormalizer.key(rawTitle)
        if let existing = summaries.first(where: { TextNormalizer.key($0.title) == key }) {
            // 批注不在「笔记」模块里，只 `select` 会停在原模块看不到选中。
            // 走「独立打开批注」同一条路：切到批注模块、落到「全部」，与 `⌘P` 一致。
            if existing.type == NoteTypes.annotationID {
                openAnnotation(id: existing.id)
                return
            }
            select(existing.id)
            return
        }
        requestNewNote(
            title: rawTitle,
            hint: "这条引用还不存在，确认后新建并跳过去。"
        )
    }

    // MARK: - 外观

    /// 应用新的外观设置：先夹取，再套用，最后落 UserDefaults。
    func updateAppearance(_ settings: AppearanceSettings) {
        let clamped = settings.clamped
        appearance = clamped
        Theme.apply(clamped)
        Tokens.apply(theme: clamped.themeColor)
        clamped.save()
    }

    func resetAppearance() {
        updateAppearance(AppearanceSettings())
    }

    // MARK: - 字体可用性（issue #60 字体安装）

    /// 检查本机字体，刷新可用性。
    ///
    /// 四个时机各跑一次：启动（`init`）、打开设置页、窗口变活跃、装完之后。
    /// 结论不缓存；`force = false` 时只挡掉 3 秒内的重复触发，避免窗口反复激活时起一串进程。
    /// 进程在后台队列跑，主线程不等它。
    func refreshFontAvailability(force: Bool = false) async {
        if !force, let last = lastFontCheck, Date().timeIntervalSince(last) < Self.fontCheckInterval {
            return
        }
        lastFontCheck = Date()
        await fontInstaller.check()
        adoptInstalledFonts()
    }

    /// 某个自装字体族现在能不能用。系统 / 衬线 / 等宽三族永远算可用。
    func isFontInstalled(_ family: AppearanceSettings.FontFamily) -> Bool {
        !family.requiresInstalledFont || installedFonts[family] != nil
    }

    func installedFontNames(for family: AppearanceSettings.FontFamily) -> InstalledFontNames? {
        installedFonts[family]
    }

    /// 把脚本报回来的字体名交给 `Theme`，并让编辑区重排。
    ///
    /// 字体文件不在 `AppearanceSettings` 里，装完设置值一点没变；只重发 `appearance` 的话
    /// 编辑器会认为外观未变而跳过重排（`lastAppearance != appearance` 不成立），
    /// 所以另给一个计数（`fontRevision`）让编辑区重新拿字体。
    private func adoptInstalledFonts() {
        let resolved = fontInstaller.report?.installedFontNames ?? [:]
        Theme.setInstalledFonts(resolved)
        Theme.invalidateFontCache()
        guard resolved != installedFonts else { return }
        installedFonts = resolved
        fontRevision &+= 1
    }

    // MARK: - 模型服务

    /// 重新读一遍 provider 列表与密钥状态。设置页出现时调用。
    func refreshProviders() {
        providerSettings = providerService.settings
        var ready = Set<UUID>()
        for provider in providerSettings.providers where providerService.hasSecret(for: provider.id) {
            ready.insert(provider.id)
        }
        providersWithKey = ready
    }

    @discardableResult
    func saveProvider(_ config: ProviderConfig, secret: String?) -> [String] {
        let errors = providerService.upsert(config, secret: secret)
        refreshProviders()
        return errors
    }

    func deleteProvider(_ id: UUID) {
        providerService.delete(id)
        refreshProviders()
    }

    func bindProvider(_ role: ProviderRole, to id: UUID?) {
        providerService.bind(role, to: id)
        refreshProviders()
    }

    func maskedKey(for id: UUID) -> String? {
        providerService.maskedSecret(for: id)
    }

    func hasKey(for id: UUID) -> Bool {
        providersWithKey.contains(id)
    }

    func testProvider(_ id: UUID, role: ProviderRole) async -> ProbeResult {
        guard let config = providerSettings.provider(id: id) else {
            return ProbeResult(ok: false, message: "找不到这个服务", latencyMs: 0, detail: "")
        }
        let key = providerService.secret(for: id) ?? ""
        if config.requiresKey && key.isEmpty {
            return ProbeResult(ok: false, message: "先填密钥再测试", latencyMs: 0, detail: "")
        }
        return await ProviderProbe.run(config: config, key: key, role: role)
    }

    func exportProviderConfig() -> Data? { providerService.exportJSON() }

    @discardableResult
    func importProviderConfig(_ data: Data) -> [String] {
        let messages = providerService.importJSON(data)
        refreshProviders()
        return messages
    }

    /// 恢复全部设置：外观回默认、清空服务商与密钥。
    func resetAllSettings() {
        providerService.resetAll(alsoAppearance: true)
        appearance = AppearanceSettings()
        Theme.apply(appearance)
        clipSettings = ClipSettings()
        aiSettings = AISettings()
        AISettings.clear()
        refreshProviders()
    }

    func rebuildIndexes() {
        do {
            try repo.rebuildAllIndexes()
            loadAll()
            notify("索引已重建。", level: .success)
        } catch {
            notify("重建失败：\(error.localizedDescription)", level: .error)
        }
    }

    // MARK: - 提及（L2）

    /// 当前笔记的提及区间与目标标题。编辑区用它画点状下划线。
    func mentionDecorations() -> [MentionDecoration] {
        mentions.map {
            MentionDecoration(
                range: NSRange(location: $0.location, length: $0.length),
                title: $0.targetTitle
            )
        }
    }

    func dismissMention(id: Int64) {
        do {
            try repo.dismissMention(id: id)
            reloadCurrent()
        } catch {
            notify("忽略提及失败：\(error.localizedDescription)", level: .error)
        }
    }

    var canUndoConversion: Bool { conversionUndo != nil }

    /// 把提及转成引用。整批一个事务，失败不改任何正文。
    @discardableResult
    func convertMentions(ids: [Int64]) -> Bool {
        guard !ids.isEmpty else { return false }
        flushPendingSave()
        do {
            let conversions = try repo.convertMentions(occurrenceIds: ids)
            guard !conversions.isEmpty else {
                reloadCurrent()
                return false
            }
            conversionUndo = Dictionary(uniqueKeysWithValues: conversions.map { ($0.id, $0.previousBody) })
            let inserted = conversions.reduce(0) { $0 + $1.insertedCount }
            let summary = "已把 \(inserted) 处提及转成引用，涉及 \(conversions.count) 篇笔记。"
            lastConversionSummary = summary
            loadAll()
            reloadCurrent()
            notify(summary, level: .success)
            return true
        } catch {
            notify("转换失败：\(error.localizedDescription)", level: .error)
            return false
        }
    }

    /// 单个目标在全部笔记里的提及 id。侧栏「全部转换」用。
    func occurrenceIds(forTarget targetId: String) -> [Int64] {
        mentionGroups.first { $0.targetId == targetId }?.occurrences.map(\.id) ?? []
    }

    /// 只算不改，供 diff 预览。
    func previewMentionConversion(ids: [Int64]) -> [NoteConversion] {
        (try? repo.previewMentionConversion(occurrenceIds: ids)) ?? []
    }

    func undoLastConversion() {
        guard let undo = conversionUndo else { return }
        do {
            try repo.restoreBodies(undo)
            conversionUndo = nil
            lastConversionSummary = nil
            loadAll()
            reloadCurrent()
            notify("已撤销上次批量转换。", level: .success)
        } catch {
            notify("撤销失败：\(error.localizedDescription)", level: .error)
        }
    }

    private func reloadCurrent() {
        if let id = selection { loadNote(id: id) }
        refreshMentionGroups()
    }

    // MARK: - 别名

    /// 加别名。返回错误说明，nil 表示成功。
    func addAlias(_ name: String) -> String? {
        guard let id = selection else { return "没有选中笔记" }
        do {
            let message = try repo.addAlias(noteId: id, name: name)
            if message == nil {
                aliases = try repo.aliases(noteId: id)
                loadAll()
                reloadCurrent()
            }
            return message
        } catch {
            return error.localizedDescription
        }
    }

    func removeAlias(_ name: String) {
        guard let id = selection else { return }
        do {
            _ = try repo.removeAlias(noteId: id, name: name)
            aliases = try repo.aliases(noteId: id)
            loadAll()
            reloadCurrent()
        } catch {
            notify("删除别名失败：\(error.localizedDescription)", level: .error)
        }
    }

    // MARK: - 改名

    func renameImpact(newTitle: String) -> [RenameImpact] {
        guard let id = selection else { return [] }
        return (try? repo.renameImpact(noteId: id, newTitle: newTitle)) ?? []
    }

    /// 改名并批量重写正文引用。返回错误说明，nil 表示成功。
    func rename(newTitle: String) -> String? {
        guard let id = selection else { return "没有选中笔记" }
        flushPendingSave()
        do {
            let changed = try repo.rename(noteId: id, newTitle: newTitle)
            selection = id
            loadAll()
            reloadCurrent()
            isShowingRenameSheet = false
            notify(
                changed > 0
                    ? "已改名，并改写了 \(changed) 篇笔记里的旧引用。"
                    : "已改名。",
                level: .success
            )
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func completionItems(query: String, limit: Int) -> [CompletionItem] {
        (try? repo.completionItems(query: query, limit: limit)) ?? []
    }

    func search(query: String) -> [NoteSummary] {
        (try? repo.search(query, types: searchTypes)) ?? []
    }

    func duplicateTitleExists(_ title: String) -> Bool {
        let key = TextNormalizer.key(title)
        return summaries.contains { TextNormalizer.key($0.title) == key }
    }

    /// 建新笔记前的查重：按标题字符二元组做 Jaccard，取前 3。
    func similarNotes(for title: String, limit: Int = 3) -> [(summary: NoteSummary, score: Double)] {
        let target = Self.bigrams(TextNormalizer.key(title))
        guard !target.isEmpty else { return [] }
        var scored: [(NoteSummary, Double)] = []
        for note in summaries where note.type == NoteTypes.noteID {
            let other = Self.bigrams(TextNormalizer.key(note.title))
            guard !other.isEmpty else { continue }
            let inter = target.intersection(other).count
            let union = target.union(other).count
            let score = Double(inter) / Double(max(union, 1))
            if score >= 0.2 { scored.append((note, score)) }
        }
        return scored
            .sorted { $0.1 > $1.1 }
            .prefix(limit)
            .map { ($0.0, $0.1) }
    }

    private static func bigrams(_ s: String) -> Set<String> {
        let chars = Array(s)
        guard chars.count > 1 else { return Set(chars.map(String.init)) }
        var out = Set<String>()
        for i in 0..<(chars.count - 1) {
            out.insert(String(chars[i...(i + 1)]))
        }
        return out
    }

    func setCompletionVisible(_ visible: Bool) {
        isCompletionVisible = visible
    }

    // MARK: - 待办（issue #70 第 3b 步）

    /// 悬空任务行点「新建待办」：打开面板，标题预填这一行的链接文字（§6.3、T28）。
    ///
    /// 不在这一步直接建：建完再发现标题错了只能改一次名，改名又会重写所有引用。
    /// 这一行本身不改，待办建好后 `[[标题]]` 自然解析上，勾选态与状态由 `taskRowTable` 带出来。
    func createTaskForTodoTitle(_ title: String) {
        flushPendingSave()
        requestNewNote(
            title: title,
            isTask: true,
            opensAfterCreate: false,
            hint: "这一行会显示成复选框，勾选状态存在待办笔记里。"
        )
    }

    /// 「转为待办」：打开面板，标题预填光标所在行的文字（§6.5、T20 / T21）。
    ///
    /// 确认后：建待办 → 把这一行换成 `- [ ] [[标题]]`。
    /// 批量「全部转为待办」没有单条标题可改，仍走 `convertAllTodosToTasks`。
    ///
    /// - Parameter lineIndex: 正文里的行号，由编辑器给（右键菜单按命中的那一行算）。
    func convertTodoToTask(lineIndex: Int) {
        flushPendingSave()
        guard let note = current else { return }
        let taskLines = (try? repo.taskRowLines(in: note.body)) ?? []
        let item = JournalTodos.items(in: note.body, skippingLines: taskLines)
            .first { $0.lineIndex == lineIndex }
        guard let item else {
            notify("这一行没有行内待办。", level: .warning)
            return
        }
        requestNewNote(
            title: item.text,
            isTask: true,
            opensAfterCreate: false,
            hint: "建好后这一行换成 `- [ ] [[标题]]`，复选框保留。",
            convertLineIndex: lineIndex
        )
    }

    /// 「把本篇的行内待办全部转为待办」：逐条执行，最后报成功与跳过的条数（§6.5）。
    func convertAllTodosToTasks() {
        convertTodosToTasks(lineIndices: nil)
    }

    /// 转换的公共部分：建待办、换正文、报结果。
    ///
    /// 正文一旦有改动就整篇落库、再让编辑器按 `bodyRevision` 接：那条路走 `applyExternalText`，
    /// 撤销栈以新正文为新起点（§6.5、issue #35）。
    private func convertTodosToTasks(lineIndices: [Int]?) {
        flushPendingSave()
        guard var note = current else { return }
        do {
            let result = try repo.convertInlineTodos(in: note, lineIndices: lineIndices)
            if result.body != note.body {
                note.body = result.body
                let saved = try repo.save(note)
                lastSavedBody = saved.body
                current = saved
                loadAll()
                selection = saved.id
                loadNote(id: saved.id)
            }
            let notice = conversionStatus(result, all: lineIndices == nil)
            notify(notice.text, level: notice.level)
        } catch {
            notify("转为待办失败：\(error.localizedDescription)", level: .error)
        }
    }

    /// 转换结果的一行字。界面文案一律「待办」，数据与代码里叫 task（§10.1）。
    ///
    /// 至少转了一条算完成反馈，带级别；一条都没转（重名 / 包不进双链）是前置条件
    /// 不满足，警告级。
    private func conversionStatus(_ result: TodoConversion.Result, all: Bool) -> StatusNotice {
        let converted = result.created
        let skipped = result.skipped
        if all {
            return StatusNotice(
                text: "已转 \(converted.count) 条为待办，跳过 \(skipped.count) 条。",
                level: converted.isEmpty ? .warning : .success
            )
        }
        if let title = converted.first {
            return StatusNotice(text: "已转为待办《\(title)》。", level: .success)
        }
        guard let first = skipped.first else {
            return StatusNotice(text: "这一行没有行内待办。", level: .warning)
        }
        switch first.reason {
        case .duplicate:
            return StatusNotice(text: "已有同名待办《\(first.title)》。", level: .warning)
        case .unwrappable:
            return StatusNotice(
                text: "《\(first.title)》里有 [ ] | 这类字符，包不进双链，没有转。",
                level: .warning
            )
        }
    }

    // MARK: - 状态提示

    /// 一条提示留多久。返回 `nil` 表示不自动消失。
    ///
    /// 默认按 `StatusLevel.lifetime`；测试进程里默认不消失 —— 定时器会在用例读到之前
    /// 把提示清成 nil，全量测试会随机红。要验「会自动消失」的用例把它换成短值。
    var statusNoticeLifetime: (StatusLevel) -> TimeInterval? = { level in
        #if DEBUG
        if TestEnvironment.isRunningTests() { return nil }
        #endif
        return level.lifetime
    }

    /// 待触发的自动消失。每次 `notify` / `clearStatus` 先取消旧的再排新的。
    private var statusClearTask: Task<Void, Never>?
    /// 提示的代号。与 `statusClearTask` 一起用：醒来对不上就说明消息已经换了。
    private var statusClearToken = 0

    /// 提示的唯一写入口：换文案、换级别，并按级别排一次自动消失。
    ///
    /// - Parameters:
    ///   - text: 看的一行字。
    ///   - level: `success` 完成反馈、`info` 中性信息、`warning` 前置条件不满足、`error` 失败。
    func notify(_ text: String, level: StatusLevel = .info) {
        statusMessage = text
        statusLevel = level
        scheduleStatusClear(after: statusNoticeLifetime(level))
    }

    /// 手动关掉提示（× 按钮、外部整体替换前清场）。顺带作废待触发的定时器。
    func clearStatus() {
        statusClearTask?.cancel()
        statusClearTask = nil
        statusClearToken &+= 1
        statusMessage = nil
    }

    /// 自动消失。每次 `notify` / `clearStatus` 都换一个 token：定时器醒来先对 token，
    /// 对不上就说明已经有更新的提示（或已被手动关掉），什么都不做。
    /// 于是就成了两条保证：旧消息的定时器不会清掉新消息；`clearStatus()` 之后也不会
    /// 把后来那条新消息清掉。
    private func scheduleStatusClear(after lifetime: TimeInterval?) {
        statusClearTask?.cancel()
        statusClearTask = nil
        statusClearToken &+= 1
        guard let lifetime else { return }
        let token = statusClearToken
        statusClearTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(lifetime * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.clearStatusIfCurrent(token)
        }
    }

    private func clearStatusIfCurrent(_ token: Int) {
        guard token == statusClearToken else { return }
        clearStatus()
    }
}

// MARK: - 备份与同步

extension AppState {

    /// vault 目录。模板管理等界面要用，不能只在 DEBUG 下存在。
    var vaultURL: URL { repo.vaultURL }

    #if DEBUG
    /// 仅 DEBUG：取证用，直接塞一组冲突。
    func debugSetConflicts(_ conflicts: [VaultConflict]) {
        syncBlockers = conflicts.map {
            SyncBlocker(
                key: "note:\($0.noteId)", kind: .note,
                reason: "《\($0.title)》正文两边都改了，未合并，已留档", conflict: $0
            )
        }
    }

    /// 仅 DEBUG：单测注入同步设置。`saveSyncSettings` 会写 `UserDefaults.standard`（真实偏好），
    /// 测试进程不能走那条路。
    func debugSetSyncSettings(_ settings: SyncSettings) {
        syncSettings = settings
    }


    /// 仅 DEBUG：取证用，不经编辑器直接写一篇日记的正文。
    func debugSeedJournal(on date: String, body: String) {
        flushPendingSave()
        guard let existing = try? repo.journalNote(on: date, using: []) else { return }
        var note = existing
        note.body = body
        _ = try? repo.save(note)
        loadAll()
    }

    /// 仅 DEBUG：取证用，把光标放到含 `keyword` 的段落之后回报行号。
    @discardableResult
    func debugPlaceCaret(atKeyword keyword: String) -> Bool {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
              let textView = Self.findTextView(in: window.contentView!) else { return false }
        let range = (textView.string as NSString).range(of: keyword)
        guard range.location != NSNotFound else { return false }
        window.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: range.location, length: 0))
        return true
    }
    #endif

    /// 用 LLM 合并一处冲突。返回合并后的正文，失败给中文原因。
    func resolveConflictWithLLM(_ conflict: VaultConflict) async -> Result<String, LLMError> {
        guard let effective = providerService.effective(.chat) else {
            let reason = providerService.unavailableReason(.chat) ?? "没有可用的对话模型"
            return .failure(LLMError(message: "需要先在「设置 → 模型服务」里配置对话模型：\(reason)"))
        }
        return await ConflictResolver.resolve(conflict, provider: effective.config, key: effective.key)
    }

    /// 没有「采用结果」按钮的阻断给的安全指引。这类冲突不交给模型，也不自动覆盖任何一边。
    ///
    /// 口径要准：同步层只认「两边内容一致」或显式的确认动作，普通本地改写不算解决；
    /// 也不承诺每种情形都有远端留档（例如远端已删除时可能只有本机那份被归档）。
    static let syncManualGuidance = "这些冲突没有「采用结果」入口，也不会交给模型或自动覆盖任何一边。"
        + "要继续同步：先自己备份本机这一份，再把本机内容改成与远端那一份一致"
        + "（远端版本见 .conflicts/ 留档或 git 远端，远端删除不一定有档案）。"
        + "同步只认「两边内容一致」或显式确认，普通改写不算解决。"

    /// 采用合并结果：写回笔记、确认待处理冲突状态、重算索引、导出到 vault。
    ///
    /// 写库前先把所有「会丢字 / 会过期」的情形拦住，一样都不动：
    /// - 正在同步；
    /// - 编辑器 500 ms 防抖里的草稿、剪藏编辑会话的草稿、剪藏在途 / 待重试的保存；
    /// - 旧面板：面板拿着的「本机版本」不是当前正文（`conflict.ours`），或待处理冲突已换版。
    /// 写库后立即确认待处理冲突；确认失败就回滚并读回核对，回滚没成功不声称已保留。
    func applyConflictResolution(_ conflict: VaultConflict, body: String) -> String? {
        guard !isSyncing else { return "正在同步，等这次同步结束再采用结果。" }
        guard (try? repo.note(id: conflict.noteId)) != nil else { return "笔记不存在" }
        // `bodyDidChange` 后 500 ms 内 `current.body` 已改、库里还没落：这时重载会冲掉刚敲的字。
        if current?.id == conflict.noteId, current?.body != lastSavedBody {
            return "这篇笔记有还没保存的修改，等保存完成后再采用结果。"
        }
        // 剪藏编辑会话的草稿不落库；在途 / 失败待重试的保存回来会写库，都会盖掉采用结果。
        if clipEditingNoteID == conflict.noteId {
            return "这篇剪藏正在编辑正文，先结束编辑再采用结果。"
        }
        if clipBodySaves[conflict.noteId] != nil {
            return "这篇剪藏还有没保存完的正文，等保存完成后再采用结果。"
        }
        // 别的笔记的防抖草稿先落库，后面的 `loadAll` / `reloadCurrent` 才不丢字。
        guard flushPendingSave() else {
            return "当前笔记有还没保存的修改，保存失败，暂不能采用结果。"
        }
        guard let original = try? repo.note(id: conflict.noteId) else { return "笔记不存在" }
        guard original.body == conflict.ours else {
            return "这篇笔记的正文在冲突后已经改过，这份冲突面板已过期。请重新同步后按最新冲突再采用。"
        }
        let settings = syncSettings
        let sync = VaultSync(repo: repo, settings: settings)
        // 写库前先核对待处理版本：过期面板 / 远端又改过在这里就拦住，正文一个字节不动。
        var canAdopt = false
        do {
            canAdopt = try sync.validateConflictResolution(conflict, currentBody: conflict.ours)
        } catch {
            canAdopt = false
        }
        guard canAdopt else {
            return "冲突状态已经变化，这份冲突已过期：请重新同步后再处理。正文没有改动。"
        }
        var note = original
        note.body = body
        do {
            _ = try repo.save(note)
        } catch {
            return error.localizedDescription
        }
        var acknowledged = false
        do {
            acknowledged = try sync.acknowledgeConflictResolution(conflict, resolvedBody: body)
        } catch {
            acknowledged = false
        }
        guard acknowledged else {
            // 确认没成功：回滚、读回核对；冲突列表和 git 都不动。
            let savedBack = (try? repo.save(original))?.body == original.body
            let readBack = ((try? repo.note(id: conflict.noteId))?.body == original.body)
            loadAll()
            reloadCurrent()
            if savedBack && readBack {
                return "冲突状态已经变化，确认失败：正文已回滚，保留采用前的内容。请重新同步后再处理。"
            }
            return "冲突状态已经变化，确认失败，而且回滚正文没有成功：正文现在可能是采用结果。请重新同步后核对这篇笔记。"
        }
        syncBlockers.removeAll { $0.key == "note:\(conflict.noteId)" }
        if settings.isConfigured || !settings.vaultPath.isEmpty {
            // 排除口径只在 `VaultSync.gitExcludes(for:)` / `gitUnstagePaths(for:)` 写一份：
            // 「同步剪藏」「同步原页快照」两个开关都要生效，不能在这里自己拼。
            let excludes = VaultSync.gitExcludes(for: settings)
            let unstage = VaultSync.gitUnstagePaths(for: settings)
            vaultWorkQueue.async { [weak self] in
                do {
                    _ = try sync.exportAll()
                } catch {
                    let reason = error.localizedDescription
                    DispatchQueue.main.async {
                        self?.notify("导出失败：\(reason)。合并结果已写在本机，没有提交到 git。", level: .error)
                    }
                    return
                }
                let git = sync.git
                // 暂存区里可能残留旧版本或手工 `git add` 留下的文件，先撤下来（与同步同一条路径）。
                if !unstage.isEmpty { git.unstage(unstage) }
                guard git.isRepository(), git.hasLocalChanges(excluding: excludes) else { return }
                do {
                    try git.stageAll(excluding: excludes)
                    if git.stagedChangesExist() {
                        try git.commit("resolve: \(conflict.title)")
                    }
                } catch {
                    let reason = error.localizedDescription
                    DispatchQueue.main.async {
                        self?.notify("提交冲突解决结果失败：\(reason)。稍后同步会再试。", level: .error)
                    }
                }
            }
        }
        loadAll()
        reloadCurrent()
        return nil
    }

    func saveSyncSettings(_ settings: SyncSettings) {
        let previousVault = syncSettings.vaultURL.standardizedFileURL
        syncSettings = settings
        settings.save()
        // 保存先写 vault，目录得跟着设置走，否则改完目录还会往旧目录写。
        repo.vaultURL = settings.vaultURL
        // 换到另一个目录：新目录可能是空的，当场补一次播种，不用等下次启动。
        if settings.vaultURL.standardizedFileURL != previousVault {
            // 复盘写的是旧 vault 的记忆与技能，换目录后结果已无意义。
            aiReviewTask?.cancel()
            aiReviewTask = nil
            healFromVault()
            reloadAgentKnowledge()
        }
    }

    /// 后台跑一次 vault 操作，回到主线程刷新界面。
    ///
    /// 不同步放在主线程：git 一次拉推可能几百毫秒，卡住界面比慢一点更糟。
    ///
    /// 状态口径：
    /// - 当前笔记还有没落盘的修改就中止（`flushPendingSave` 失败，导出 / 提交会是旧正文）；
    /// - 真的跑了 `sync()` 才更新冲突列表；抛错且这次没算出新阻断时保留已知冲突，不误清；
    /// - 有冲突就是「暂停」：不推进 `lastSyncedAt`、不写「已同步」、不触发后台重试；
    /// - 校验 / 导出 / 导入不碰冲突列表，也不推进成功时间，免得把暂停状态误清。
    func performSyncWork(
        _ work: @escaping (VaultSync) throws -> [String],
        done: @escaping ([String]) -> Void
    ) {
        guard !isSyncing else { return }
        guard flushPendingSave() else {
            syncStatusLine = "同步失败：当前笔记有还没保存的修改"
            notify("有还没保存的修改，暂不同步。", level: .error)
            done(["错误：当前笔记有还没保存的修改，暂不同步。"])
            return
        }
        isSyncing = true
        let settings = syncSettings
        let repo = self.repo

        vaultWorkQueue.async {
            let sync = VaultSync(repo: repo, settings: settings)
            var lines: [String] = []
            var failure: String?
            do {
                lines = try work(sync)
            } catch let err {
                failure = err.localizedDescription
            }
            let evaluated = sync.lastSyncReport != nil
            let blockers = sync.lastBlockers

            DispatchQueue.main.async {
                var settings = settings
                let paused = failure == nil && evaluated && !blockers.isEmpty
                if let failure {
                    settings.lastMessage = "失败：\(failure)"
                } else if paused {
                    settings.lastMessage = "已暂停：\(blockers.count) 处冲突待处理"
                } else if evaluated {
                    settings.lastSyncedAt = Int64(Date().timeIntervalSince1970 * 1000)
                    settings.lastMessage = lines.first ?? ""
                }
                self.syncSettings = settings
                self.persistSyncSettings(settings)
                self.isSyncing = false
                // 抛错且这次没算出任何阻断：保留已知冲突，不能当成「已清空」。
                if evaluated, failure == nil || !blockers.isEmpty { self.syncBlockers = blockers }
                self.recordSyncOutcome(
                    failure: failure,
                    pausedReasons: paused ? blockers.map(\.reason) : [],
                    evaluated: evaluated
                )
                self.loadAll()
                done(failure.map { ["错误：" + $0] } ?? lines)
            }
        }
    }

    /// 同步设置写到 UserDefaults。测试进程不写：`UserDefaults.standard` 是用户的真实偏好。
    private func persistSyncSettings(_ settings: SyncSettings) {
        #if DEBUG
        if TestEnvironment.isRunningTests() { return }
        #endif
        settings.save()
    }
}
