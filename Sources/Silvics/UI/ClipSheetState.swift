import Foundation

/// 新建剪藏面板的输入路由：网址、粘贴补充与手动粘贴。
///
/// 关键约束：只有从网址失败反馈里明确点「改用粘贴补充」才把原网址记在粘贴正文上；
/// 用户自己切到粘贴页签是手动粘贴，不关联网址，避免无关粘贴挂到上一次地址。
struct ClipSheetInputState: Equatable {
    var urlText: String = ""
    var isPasteMode: Bool = false
    var pastedTitle: String = ""
    var pastedBody: String = ""
    /// 显式「改用粘贴补充」时固定的原网址（去掉首尾空白）；其他路径为 nil。
    var supplementURL: String?

    var trimmedURL: String {
        urlText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var canIngest: Bool {
        if isPasteMode {
            return !pastedBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return ClipURL.normalized(urlText) != nil
    }

    /// 粘贴正文写进 `ClipDraft.url` 的值：显式补充带原网址，手动粘贴为空。
    var pastedDraftURL: String { supplementURL ?? "" }

    var isSupplementing: Bool { isPasteMode && supplementURL != nil }

    /// 用户在分段控件里手动切模式：清掉补充关联，已填的标题与正文原样保留。
    mutating func selectPasteMode(_ paste: Bool) {
        guard paste != isPasteMode else { return }
        isPasteMode = paste
        supplementURL = nil
    }

    /// 网址抓取失败后，用户明确选择「改用粘贴补充」。网址无效时不切换。
    @discardableResult
    mutating func beginPasteSupplement() -> Bool {
        let raw = trimmedURL
        guard ClipURL.normalized(raw) != nil else { return false }
        supplementURL = raw
        isPasteMode = true
        return true
    }

    /// 断开补充模式与原网址的关联；已经在粘贴框里的内容不丢。
    mutating func detachSupplementURL() {
        supplementURL = nil
    }
}

/// 抓取/整理的代次闸门：取消、重开或开始新一次时作废旧结果。
struct ClipIngestGate: Equatable {
    private(set) var current: Int = 0

    mutating func begin() -> Int {
        current &+= 1
        return current
    }

    /// 面板取消、关闭、返回或切换任务时调用，让正在跑的那一次回不来。
    mutating func cancel() {
        current &+= 1
    }

    func isCurrent(_ token: Int) -> Bool {
        token == current
    }
}

/// 在跑的抓取/抽取任务句柄。
///
/// 为什么不是只靠 `ClipIngestGate`：作废代次只让旧结果写不回界面，请求本身还在跑；
/// 取消关闭、返回输入态或开始新一次时必须真的 `cancel()` 在跑的 Task，
/// 让 `ClipPageFetch` / `ClipWebCapture` 停下加载、不再探测静态页。
/// 保存任务**不**登记在这里：面板保存成功后 `dismiss()` 会触发 `onDisappear`，
/// 登记进去就会被连带取消。
final class ClipIngestTaskRunner {
    private var task: Task<Void, Never>?

    /// 启动一次抓取/抽取并留下句柄；上一次还在跑就先取消它。
    @discardableResult
    func launch(_ operation: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        task?.cancel()
        let started = Task { @MainActor in
            await operation()
        }
        task = started
        return started
    }

    /// 取消在跑的那一次（取消关闭、返回输入态、面板消失）。
    func cancel() {
        task?.cancel()
        task = nil
    }
}

/// 正文预览的展开状态。初始化时按质量定默认：正常与短帖折叠，异常展开。
struct ClipBodyPreviewState: Equatable {
    var quality: ClipContentQuality
    var isExpanded: Bool

    init(quality: ClipContentQuality = .normal) {
        self.quality = quality
        self.isExpanded = ClipPreviewRules.expandsBodyByDefault(quality)
    }

    mutating func toggle() {
        isExpanded.toggle()
    }
}

struct ClipBodyStats: Equatable {
    let characters: Int
    let paragraphs: Int

    var label: String { "\(characters) 字 · \(paragraphs) 段" }
}

/// 剪藏正文预览的纯规则：展开默认、警告文案、统计与自动整理闸门。
///
/// 文案与 `NewClipSheet` 共用同一份，单测直接验。疑似截断与仅摘要不自动调用模型，
/// 也不使用「已完整抓取」这类说法；已验证短帖不弹警告。
enum ClipPreviewRules {

    /// 折叠态显示的行数（视图里的视觉折叠）。
    static let collapsedLineLimit = 3
    /// 折叠态先截到这么多字，避免把整篇长文交给 `Text` 排版。
    static let collapsedCharacterLimit = 320
    /// 展开态最多排这么多字；保存仍使用全部抓到的内容。
    static let expandedCharacterLimit = 20_000

    static var clippingNote: String {
        "正文较长，预览只显示前 \(expandedCharacterLimit) 字；保存不受影响。"
    }

    static func expandsBodyByDefault(_ quality: ClipContentQuality) -> Bool {
        switch quality {
        case .normal, .verifiedShort:
            return false
        case .suspectedTruncation, .summaryOnly:
            return true
        }
    }

    /// 只有正常与已验证短帖允许自动整理；截断与仅摘要不自动调用模型。
    static func allowsAutoOrganize(_ quality: ClipContentQuality) -> Bool {
        switch quality {
        case .normal, .verifiedShort:
            return true
        case .suspectedTruncation, .summaryOnly:
            return false
        }
    }

    /// 普通页面保留原来的短正文提示；已验证短帖和已有专门提示的异常不叠加误警。
    static func showsShortBodyWarning(_ quality: ClipContentQuality) -> Bool {
        switch quality {
        case .normal:
            return true
        case .verifiedShort, .suspectedTruncation, .summaryOnly:
            return false
        }
    }

    static func stats(_ body: String) -> ClipBodyStats {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let paragraphs = trimmed.split(whereSeparator: { $0.isNewline })
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .count
        return ClipBodyStats(characters: trimmed.count, paragraphs: paragraphs)
    }

    /// 异常正文的明确提示。正常与已验证短帖不提示（返回 nil）。
    static func qualityNotice(_ quality: ClipContentQuality, body: String) -> String? {
        let stats = stats(body)
        switch quality {
        case .normal, .verifiedShort:
            return nil
        case .suspectedTruncation:
            return "正文可能被截断，目前抓到 \(stats.characters) 字。已跳过自动整理；请先核对正文，必要时改用粘贴补充后再保存。"
        case .summaryOnly:
            return "只抓到了网页摘要（\(stats.characters) 字），不是文章正文。已跳过自动整理；请核对并补充正文，或确认只保存摘要。"
        }
    }

    static func previewText(_ body: String, isExpanded: Bool) -> String {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let limit = isExpanded ? expandedCharacterLimit : collapsedCharacterLimit
        guard trimmed.count > limit else { return trimmed }
        return String(trimmed.prefix(limit)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    /// 展开态是否因为字数上限被裁了预览（保存不受影响）。
    static func isPreviewClipped(_ body: String, isExpanded: Bool) -> Bool {
        guard isExpanded else { return false }
        return body.trimmingCharacters(in: .whitespacesAndNewlines).count > expandedCharacterLimit
    }
}
