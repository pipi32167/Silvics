import AppKit
import SwiftUI

/// 剪藏三档阅读（issue #119）的界面取值与文案。
///
/// 分段控件的颜色从这里取：同一份纯函数供视图与单测用（按主题与深浅外观逐一核对对比度），
/// 视图里只做 `Tokens.theme` / `Tokens.isDark` 的薄封装。
///
/// 选中态不只靠颜色：底色 + 2 pt 下划线 + 稍重字重 + `.isSelected` 辅助功能语义。
enum ClipModeControlStyle {

    /// 控件所在位置的一套颜色。全部是语义角色，没有写死的色值。
    struct Palette: Equatable {
        /// 控件背后的纸面。
        let surface: NSColor
        /// 未选中的文字。
        let ink2: NSColor
        /// 主题强调色（下划线、原版提示卡主按钮）。
        let accent: NSColor
        let selectedFill: NSColor
        let selectedInk: NSColor
        /// 选中项底部的 2 pt 下划线（识别状态所需的图形：3∶1）。
        let underline: NSColor
        /// 描边与分隔线。
        let hair: NSColor
    }

    /// - Parameters:
    ///   - theme: 当前主题色。
    ///   - dark: 深色外观。
    ///   - refined: `true` 用精修稿取值（`RefinedStyle`），`false` 用旧窗口的 `Tokens`。
    static func palette(theme: AppearanceSettings.ThemeColor, dark: Bool, refined: Bool) -> Palette {
        if refined {
            let p = RefinedStyle.palette(theme: theme, dark: dark)
            let fill = p.paper.blended(withFraction: dark ? 0.18 : 0.13, of: p.panelAccent) ?? p.paper
            let selectedInk = p.panelAccent.blended(withFraction: 0.12, of: p.panelInk) ?? p.panelInk
            return Palette(
                surface: p.paper,
                ink2: p.ink2,
                accent: p.panelAccent,
                selectedFill: fill,
                selectedInk: selectedInk,
                underline: p.panelAccent,
                hair: p.hair
            )
        }
        let t = theme.palette
        let surface = t.paper(dark)
        let accent = t.accent(dark)
        let ink = t.ink(dark)
        let fill = surface.blended(withFraction: dark ? 0.18 : 0.13, of: accent) ?? surface
        let selectedInk = accent.blended(withFraction: 0.12, of: ink) ?? ink
        return Palette(
            surface: surface,
            ink2: t.ink2(dark),
            accent: accent,
            selectedFill: fill,
            selectedInk: selectedInk,
            underline: accent,
            hair: t.hair(dark)
        )
    }

    /// 视图用的那一份：读当前主题与当前外观。
    static func palette(refined: Bool) -> Palette {
        palette(theme: Tokens.theme, dark: Tokens.isDark, refined: refined)
    }
}

/// 三档按钮的文案、悬停说明与辅助功能标识。纯值，单测直接验。
enum ClipReadingModeCopy {
    /// 整组控件的辅助功能名称。
    static let groupLabel = "阅读档位"
    /// 悬停整组控件时说明「原版」与「原文」的区别。
    static let groupHelp = "阅读版：裁好的正文。原版：本地离线快照，按原站排版，不连网。Markdown：正文源文，可选中复制。同一行的「原文」是在浏览器里打开来源网页。"

    static let markdownReadOnlyHint = "只读，可选中复制"
    static let markdownEditingHint = "编辑中"

    static func label(for mode: ClipReadingMode) -> String { mode.label }

    static func identifier(for mode: ClipReadingMode) -> String { "clip-mode-\(mode.rawValue)" }

    static func help(for mode: ClipReadingMode) -> String {
        switch mode {
        case .reader:
            return "阅读版：按 Markdown 渲染的正文，只读浏览；点「编辑正文」可改。"
        case .original:
            return "原版：本地保存的网页快照，保留原站排版，离线打开，不连网。与「原文」不同：那是在浏览器里打开来源网页。"
        case .markdown:
            return "Markdown：正文源文，可选中复制；点「编辑正文」可改。"
        }
    }

    /// 选中状态读给旁白的值（不只靠颜色）。
    static func accessibilityValue(selected: Bool) -> String { selected ? "选中" : "未选中" }
}

// MARK: - 环境变量（仅 DEBUG 取证）

extension ClipReadingMode {
    /// 从 `SILVICS_CLIP_MODE` 读一档：`reader|original|markdown`（也认中文档名）。
    /// 空白、大小写不敏感；不认识的值返回 nil（不猜默认档，不把界面弄成意料之外的样子）。
    static func envValue(_ raw: String?) -> ClipReadingMode? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !raw.isEmpty else { return nil }
        switch raw {
        case "reader", "阅读版": return .reader
        case "original", "原版": return .original
        case "markdown", "md", "源文": return .markdown
        default: return nil
        }
    }
}

/// 剪藏三档阅读的调试入口（issue #119，均 DEBUG-only，且只在沙箱里生效）：
///
/// - `SILVICS_SHOW=clips-reading-demo`：建两篇演示剪藏（一篇带离线原版快照、一篇没有），
///   切到剪藏模块并选中第一篇；已存在就不重建。
/// - `SILVICS_CLIP_MODE=reader|original|markdown`（也认中文档名）：选中剪藏后切到该档。
///   与用户点三档控件走同一个 `AppState.enterClipReadingMode`，只改界面状态，不写偏好。
/// - 两篇都可以用 `SILVICS_SELECT_CLIP=<标题关键字>` 选到（场景播种完再选一次）。
///
/// 标准启动（隔离三样）：
///
/// ```bash
/// SANDBOX=/tmp/silvics-119-sandbox; rm -rf "$SANDBOX"; mkdir -p "$SANDBOX"
/// open <Silvics.app> \
///   --env SILVICS_DB="$SANDBOX/silvics.sqlite" --env SILVICS_VAULT="$SANDBOX/vault" \
///   --env SILVICS_NO_SYNC=1 --env SILVICS_SHOW=clips-reading-demo \
///   --env SILVICS_CLIP_MODE=original --env SILVICS_WINDOW_SIZE=1280x800 \
///   --env SILVICS_CAPTURE=/tmp/reports/clip-original.png --env SILVICS_CAPTURE_DELAY=3.0
/// ```
///
/// 旧窗口（四栏骨架）用 `defaults write <副本 bundle id> silvics.editor.refinedNoteWindow -bool NO`，
/// 不要写真实偏好域（用改名重签的副本）。
///
/// 未覆盖：三档控件的键盘 Tab / Return 走查、真实点击与中文组字在 Markdown 档的交互，
/// 交给 QA 在窗口通道验。

// MARK: - Markdown 提示行的列几何

/// Markdown 档提示行的列几何。
///
/// 提示要压在正文左缘上，而正文左缘在优宽的列宽上限 / 宽表撑开 / 窄窗退回基础留白 /
/// 旧窗口左侧大纲之间变。这里与精修稿标题块（`RefinedModuleColumn.columnGeometry`）读同一份
/// `EditorColumnLayout` 算术：同 `viewport`、同 `AppearanceSettings`、同
/// `EditorStylePlan` 的宽表宽；左大纲只加一个实测的容器偏移，不猜窗口也不写死栏宽。
enum ClipMarkdownHintGeometry {

    /// 编辑器左侧被大纲占掉的宽（只有大纲可见且在左边时非 0）。
    ///
    /// 取实际配置（`OutlinedEditorView` 自己用的 `isOutlineVisible` / `outlineSide`）与
    /// 大纲栏的布局尺寸（`EditorOutlineLayout`，与大纲视图的 frame 同源），不猜窗口也不写死 157。
    /// 大纲在右边 / 隐藏都返回 0。
    static func outlineOffset(
        outlineVisible: Bool,
        outlineSide: AppearanceSettings.OutlineSide
    ) -> CGFloat {
        guard outlineVisible, outlineSide == .left else { return 0 }
        return EditorOutlineLayout.leftOffset
    }

    /// 提示行的左右内缩。
    ///
    /// `leading = outlineOffset + 正文列 contentInset`，`trailing = 正文列 contentInset`：
    /// 左大纲在编辑器左侧，只把左缩推过去；右边仍按正文列收。两边都加会把正文宽的提示行挤成 0 宽。
    struct Insets: Equatable {
        var leading: CGFloat
        var trailing: CGFloat
    }

    /// 一条 Markdown 正文的提示行要留多少左右缩。
    ///
    /// - Parameters:
    ///   - body: 当前显示的正文（宽表撑开要读它；编辑态是草稿，否则是落库正文）。
    ///   - appearance: 外观设置（字号 → 34 em 上限、列宽上限开关）。
    ///   - viewport: 正文列可见宽（编辑器 `onViewportWidthChange` 报上来的那个值）。
    ///   - outlineOffset: 编辑器外侧的左侧偏移（= `outlineOffset(containerWidth:...)`）。
    ///   - wrapEnabled: 表格折行开关。与 `EditorColumnLayout.wideTableWidth` 同一口径。
    /// - Returns: `leading = outlineOffset + contentInset`，`trailing = contentInset`；
    ///   `viewport` 还没报上来（≤ 1）时 contentInset 退回基础留白 + line padding。
    static func insets(
        body: String,
        appearance: AppearanceSettings,
        viewport: CGFloat,
        outlineOffset: CGFloat = 0,
        wrapEnabled: Bool = EditorTextView.defaultTableWrapEnabled
    ) -> Insets {
        let offset = max(0, outlineOffset)
        let contentInset: CGFloat
        if viewport > 1 {
            let cap = appearance.columnCap
            let plan = EditorStylePlan.plan(for: body)
            let tableWidth: CGFloat = appearance.lineWidthEnabled
                ? EditorColumnLayout.wideTableWidth(
                    blocks: plan.tables,
                    text: body,
                    cap: cap,
                    availableWidth: EditorColumnLayout.normalTextWidth(
                        viewport: viewport,
                        cap: cap,
                        limitsLineWidth: true
                    ),
                    wrapEnabled: wrapEnabled,
                    escapeMarkers: plan.spans.escapeMarkers
                )
                : 0
            contentInset = EditorColumnLayout.geometry(
                viewport: viewport,
                cap: cap,
                limitsLineWidth: appearance.lineWidthEnabled,
                wideTableWidth: tableWidth
            ).contentInset
        } else {
            contentInset = EditorColumnLayout.textBaseInset + EditorColumnLayout.linePadding
        }
        return Insets(leading: offset + contentInset, trailing: contentInset)
    }

    /// 提示行左缩（= 正文左缘）：`insets(...).leading`。
    static func leadingInset(
        body: String,
        appearance: AppearanceSettings,
        viewport: CGFloat,
        outlineOffset: CGFloat = 0,
        wrapEnabled: Bool = EditorTextView.defaultTableWrapEnabled
    ) -> CGFloat {
        insets(
            body: body,
            appearance: appearance,
            viewport: viewport,
            outlineOffset: outlineOffset,
            wrapEnabled: wrapEnabled
        ).leading
    }
}

// MARK: - 剪藏的 ⌘/（源码模式）

/// 剪藏里按 `⌘/`：三档档位是唯一真相，只能在阅读版与 Markdown 之间来回。
///
/// 原版是只读快照、没有编辑器，按不到 `⌘/`；真被调到就返回原档（不动作）。
/// 笔记 / 日记 / 待办不经过这里（它们 `NoteEditorView.showsSource == nil`，仍是旧的本地切换）。
enum ClipReadingModeShortcut {
    static func toggled(_ mode: ClipReadingMode) -> ClipReadingMode {
        switch mode {
        case .reader: return .markdown
        case .markdown: return .reader
        case .original: return .original
        }
    }
}

// MARK: - 三档切换控件

/// 剪藏阅读档位：阅读版 / 原版 / Markdown。
///
/// 新版窗口（标题块的来源行下）与旧窗口（`ClipReaderView.metaBar`）共用同一个控件。
/// 动作只走 `AppState.enterClipReadingMode(_:)`：只改当前这一篇的档位，不改设置里的默认档；
/// 切进原版会先结束正在进行的编辑会话（保存正文一致）。
///
/// 每个按钮是一个独立 `Button`：Tab 可达、Return 触发、旁白读得到档位名与选中值。
struct ClipReadingModeControl: View {
    @EnvironmentObject private var app: AppState
    /// `true` 用精修稿字阶与颜色，`false` 用旧窗口的。
    var refined: Bool = false

    var body: some View {
        let palette = ClipModeControlStyle.palette(refined: refined)
        HStack(spacing: 2) {
            ForEach(ClipReadingMode.allCases, id: \.self) { mode in
                button(mode, palette: palette, selected: mode == app.clipReadingMode)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(ClipReadingModeCopy.groupLabel)
        .accessibilityIdentifier("clip-reading-mode")
    }

    private func button(_ mode: ClipReadingMode, palette: ClipModeControlStyle.Palette, selected: Bool) -> some View {
        Button {
            app.enterClipReadingMode(mode)
        } label: {
            VStack(spacing: 0) {
                Text(ClipReadingModeCopy.label(for: mode))
                    .font(PanelFont.control(selected ? .semibold : .regular))
                    .foregroundStyle(Color(nsColor: selected ? palette.selectedInk : palette.ink2))
                    .padding(.horizontal, 8)
                    .padding(.top, 3)
                    .padding(.bottom, 2)
                Rectangle()
                    .fill(selected ? Color(nsColor: palette.underline) : Color.clear)
                    .frame(height: 2)
                    .padding(.horizontal, 6)
            }
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(selected ? Color(nsColor: palette.selectedFill) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help(ClipReadingModeCopy.help(for: mode))
        .accessibilityLabel(ClipReadingModeCopy.label(for: mode))
        .accessibilityValue(ClipReadingModeCopy.accessibilityValue(selected: selected))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(ClipReadingModeCopy.identifier(for: mode))
    }
}

// MARK: - 原版快照读取

/// 原版快照这次读盘的结果。
enum ClipSnapshotLoadPhase: Equatable {
    /// 正在读（未读盘完成前一直显示占位，不白屏）。
    case loading
    /// 读到了，交给 `ClipSnapshotView` 渲染。
    case ready(String)
    /// 磁盘上没有这份快照。
    case missing
    /// 读失败（非 UTF-8、超大、id 不合法、磁盘错误）。带一句给人看的原因。
    case failed(String)
}

/// 按当前这一篇读取 `attachments/<note.id>/original.html`。
///
/// 只在 `.task(id:)` 里调用，不在 `body` 里读盘。两条不变量：
///
/// 1. **代次**：每次 `load` 递增。异步读盘回来时代次不符就丢掉结果 ——
///    换笔记、换档位、补抓回来都只让最后一次请求落地，旧结果不覆盖新状态。
/// 2. **失败带原因**：`ClipSnapshotStore.SnapshotError` 走 `errorDescription`，其余走本地化描述。
@MainActor
final class ClipOriginalSnapshotLoader: ObservableObject {

    @Published private(set) var phase: ClipSnapshotLoadPhase = .loading
    /// 最近一次发起的请求属于哪一篇、哪一版（`completedRevision`）。
    private(set) var requestedNoteID: String?
    private(set) var requestedRevision: Int = -1

    /// 读盘通道。单测换成桩；默认走 `ClipSnapshotStore.load`。
    private let read: @Sendable (String, URL) throws -> String?

    private var generation = 0

    init(read: @escaping @Sendable (String, URL) throws -> String? = { noteID, vaultURL in
        try ClipSnapshotStore.load(noteID: noteID, vaultURL: vaultURL)
    }) {
        self.read = read
    }

    /// 读一篇的原版快照。文件不存在 → `.missing`；抛错 → `.failed(原因)`。
    ///
    /// 读盘放到后台线程（文件上限 20 MB），回来后先对代次再写 `phase`。
    func load(noteID: String, vaultURL: URL, revision: Int) async {
        generation += 1
        let token = generation
        requestedNoteID = noteID
        requestedRevision = revision
        if phase != .loading { phase = .loading }
        let read = self.read
        let outcome: ClipSnapshotLoadPhase = await Task.detached(priority: .userInitiated) {
            do {
                if let html = try read(noteID, vaultURL) {
                    return .ready(html)
                }
                return .missing
            } catch {
                return .failed(Self.message(for: error))
            }
        }.value
        guard token == generation else { return }
        phase = outcome
    }

    /// 失败原因那一句。`LocalizedError` 用自己的描述，其余退回系统本地化描述。
    nonisolated static func message(for error: Error) -> String {
        if let localized = (error as? LocalizedError)?.errorDescription, !localized.isEmpty {
            return localized
        }
        return error.localizedDescription
    }
}

/// 「原版」档什么时候要重读磁盘快照：哪一篇、哪一版快照（`completedRevision`）、哪个 vault 目录。
///
/// 抽成值是为了单测：换篇、补抓完成、vault 换目录都必须让 key 变；补抓失败 / 进行中不变（不重读）。
struct ClipOriginalLoadKey: Equatable {
    let noteID: String
    let revision: Int
    let vaultPath: String

    init(noteID: String, completedRevision: Int, vaultPath: String) {
        self.noteID = noteID
        self.revision = completedRevision
        self.vaultPath = vaultPath
    }
}

// MARK: - 原版正文区

/// 「原版」档的正文区：离线读取本地原页快照，交给 `ClipSnapshotView` 隔离只读展示。
///
/// 状态：
/// - 读取中：清楚的占位与文案（不白屏）。
/// - 无快照 / 读失败：可操作的提示卡 —— 「先补抓原版」（走同一个 `refreshClipSnapshot`）与
///   「切到阅读版」；并说明正文没丢。
/// - 补抓进行中 / 失败：一行状态（失败保留旧快照，旧快照照常显示）。
/// - 补抓成功：`completedRevision` 变化驱动 `.task(id:)` 重读磁盘快照。
struct ClipOriginalPane: View {
    @EnvironmentObject private var app: AppState
    let note: Note
    var refined: Bool = false

    @StateObject private var loader = ClipOriginalSnapshotLoader()

    private var palette: ClipModeControlStyle.Palette {
        ClipModeControlStyle.palette(refined: refined)
    }

    private var refresh: ClipSnapshotRefresh { app.clipSnapshotRefresh(for: note.id) }

    /// 重读条件：哪一篇、哪一版快照、哪个 vault 目录。任一变了就重读。
    private var loadKey: ClipOriginalLoadKey {
        ClipOriginalLoadKey(
            noteID: note.id,
            completedRevision: refresh.completedRevision,
            vaultPath: app.vaultURL.path
        )
    }

    private var hasSnapshot: Bool {
        if case .ready = loader.phase { return true }
        return false
    }

    var body: some View {
        VStack(spacing: 0) {
            if let status = ClipOriginalCopy.statusText(refresh, hasSnapshot: hasSnapshot) {
                statusRow(status)
            }
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: palette.surface))
        .task(id: loadKey) {
            await loader.load(noteID: note.id, vaultURL: app.vaultURL, revision: refresh.completedRevision)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch loader.phase {
        case .loading:
            loadingPlaceholder
        case .ready(let html):
            snapshot(html)
        case .missing:
            unavailableCard(title: ClipOriginalCopy.missingTitle, reason: missingReason)
        case .failed(let message):
            unavailableCard(title: ClipOriginalCopy.failedTitle, reason: message)
        }
    }

    /// 没有快照时的原因：有网址但还没抓 → 说清楚点「先补抓原版」；无网址 / PDF → 原文就抓不了。
    private var missingReason: String {
        if let reason = ClipSnapshotTarget.unavailableReason(for: note) { return reason }
        return ClipOriginalCopy.missingReason
    }

    private var canFetch: Bool { ClipSnapshotTarget.url(for: note) != nil }

    // MARK: 快照

    private func snapshot(_ html: String) -> some View {
        ClipSnapshotView(html: html)
            .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
                    .strokeBorder(Color(nsColor: palette.hair), lineWidth: 1)
            )
            .padding(.horizontal, Tokens.Space.lg)
            .padding(.vertical, Tokens.Space.md)
    }

    // MARK: 状态行

    private func statusRow(_ status: String) -> some View {
        HStack(spacing: 6) {
            if refresh.isRunning {
                ProgressView().controlSize(.mini)
            } else if refresh.failure != nil || refresh.warning != nil {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 10))
                    .foregroundStyle(Color(nsColor: palette.ink2))
                    .accessibilityHidden(true)
            }
            Text(status)
                .font(PanelFont.meta())
                .foregroundStyle(Color(nsColor: palette.ink2))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Tokens.Space.lg)
        .padding(.top, Tokens.Space.sm)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(status)
        .accessibilityIdentifier(ClipOriginalCopy.statusID)
    }

    // MARK: 占位

    private var loadingPlaceholder: some View {
        VStack(spacing: Tokens.Space.md) {
            ProgressView().controlSize(.small)
            Text(ClipOriginalCopy.loadingLabel)
                .font(PanelFont.control())
                .foregroundStyle(Color(nsColor: palette.ink2))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(ClipOriginalCopy.loadingLabel)
        .accessibilityIdentifier(ClipOriginalCopy.loadingID)
    }

    // MARK: 可操作提示卡

    private func unavailableCard(title: String, reason: String) -> some View {
        VStack(spacing: Tokens.Space.md) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(Color(nsColor: palette.ink2))
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: Tokens.TypeScale.title.size, weight: .semibold))
                .foregroundStyle(Color(nsColor: palette.ink2))
                .accessibilityAddTraits(.isHeader)
            Text(reason)
                .font(.system(size: Tokens.TypeScale.body.size))
                .foregroundStyle(Color(nsColor: palette.ink2))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Tokens.Space.md) {
                if canFetch {
                    Button(ClipOriginalCopy.fetchTitle) {
                        Task { await app.refreshClipSnapshot(id: note.id) }
                    }
                    .controlSize(.regular)
                    .buttonStyle(.borderedProminent)
                    .tint(Color(nsColor: palette.accent))
                    .disabled(refresh.isRunning)
                    .help(ClipOriginalCopy.refreshHelp)
                    .accessibilityIdentifier(ClipOriginalCopy.fetchID)
                    if refresh.isRunning { ProgressView().controlSize(.small) }
                }
                Button(ClipOriginalCopy.switchReaderTitle) {
                    app.enterClipReadingMode(.reader)
                }
                .controlSize(.regular)
                .help("回到裁好的正文（阅读版）；正文一直都在。")
                .accessibilityIdentifier(ClipOriginalCopy.switchReaderID)
            }
            .padding(.top, Tokens.Space.xs)
            Text(ClipOriginalCopy.reassures)
                .font(.system(size: Tokens.TypeScale.label.size))
                .foregroundStyle(Color(nsColor: palette.ink2))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Tokens.Space.xl)
        .frame(maxWidth: 460)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .accessibilityIdentifier(ClipOriginalCopy.cardID)
    }
}

/// 原版区的文案与状态规则。纯函数，单测直接验。
enum ClipOriginalCopy {
    static let loadingLabel = "正在读取原版快照…"
    static let missingTitle = "还没有原版快照"
    static let failedTitle = "原版快照读不出来"
    static let fetchTitle = "先补抓原版"
    static let switchReaderTitle = "切到阅读版"
    static let reassures = "正文没有丢：阅读版里是已经裁好的正文，Markdown 档是源文。"
    static let refreshHelp = "重新渲染网页并更新原版快照；同时把正文里仍是远程地址的图片存到本地。正文文字、标题、摘要、批注与阅读状态都不动。"
    static let missingReason = "这篇剪藏还没存下原版快照。点「先补抓原版」抓一次；正文文字不受影响。"

    static let loadingID = "clip-original-loading"
    static let cardID = "clip-original-unavailable"
    static let fetchID = "clip-original-fetch"
    static let switchReaderID = "clip-original-switch-reader"
    static let statusID = "clip-original-status"
    static let statusInCardID = "clip-original-card-status"

    /// 原版区顶部那一行状态。空闲且没有任何补抓动静时返回 nil（不在阅读区留多余一行）。
    ///
    /// 失败保留旧快照：有快照时文案由 `ClipSnapshotRefreshText` 说明「还是旧的那一份」，
    /// 没有快照时说「还没有原版快照」，不让人误以为正文丢了。
    static func statusText(_ refresh: ClipSnapshotRefresh, hasSnapshot: Bool) -> String? {
        let busy = refresh.isRunning || refresh.failure != nil || refresh.warning != nil
            || refresh.completedRevision > 0
        guard busy else { return nil }
        return ClipSnapshotRefreshText.status(refresh, hasSnapshot: hasSnapshot)?.text
    }
}
