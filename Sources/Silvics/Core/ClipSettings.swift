import Foundation

/// 剪藏的阅读视图。存 `ClipSettings`，改完立即生效；也可以只在单篇上临时切换。
enum ClipReadingMode: String, Codable, CaseIterable, Equatable {
    /// 渲染后的阅读视图（默认）。
    case reader
    /// 原页快照：用保存下来的 HTML 还原原文排版。
    case original
    /// Markdown 源文。
    case markdown
}

/// 剪藏的本机设置。存 UserDefaults，不进 vault。
///
/// 这些是「怎么剪」的偏好，不是任何一篇剪藏的内容。改完立即生效，没有保存按钮。
struct ClipSettings: Codable, Equatable {
    /// 抓取后立即调模型整理。关掉只存正文，列表标「待整理」。
    var autoSummarize: Bool = true
    var titleStrategy: ClipTitleStrategy = .smart
    /// 摘要字数上限。
    var summaryLimit: Int = 300
    /// 希望模型给出几个标签。
    var targetTagCount: Int = 4
    /// 抓取超时（秒）。
    var fetchTimeout: Int = 15
    /// 打开剪藏后自动标已读。
    var markReadOnOpen: Bool = true
    /// 打开剪藏时默认进哪个视图。
    var defaultReadingMode: ClipReadingMode = .reader
    /// 保存剪藏时把原页 HTML 存一份到 vault（`attachments/<id>/original.html`）。
    var saveSnapshots: Bool = true
    /// 保存剪藏时把正文里的远程图片下到本地。
    var downloadImages: Bool = true
    /// 原页快照里保留原站字体。默认关：字体文件大且跨站不可信。
    var preserveFonts: Bool = false

    static let defaultsKey = "silvics.clips.settings"
    static let allowedSummaryLimits = [150, 300, 500]
    static let allowedTagCounts = [3, 4, 5]
    static let allowedTimeouts = [10, 15, 30]

    /// 测试可换成独立 suite，避免污染真实 UserDefaults。
    nonisolated(unsafe) static var defaults: UserDefaults = .standard

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = ClipSettings()
        autoSummarize = try c.decodeIfPresent(Bool.self, forKey: .autoSummarize) ?? fallback.autoSummarize
        titleStrategy = try c.decodeIfPresent(ClipTitleStrategy.self, forKey: .titleStrategy) ?? fallback.titleStrategy
        summaryLimit = try c.decodeIfPresent(Int.self, forKey: .summaryLimit) ?? fallback.summaryLimit
        targetTagCount = try c.decodeIfPresent(Int.self, forKey: .targetTagCount) ?? fallback.targetTagCount
        fetchTimeout = try c.decodeIfPresent(Int.self, forKey: .fetchTimeout) ?? fallback.fetchTimeout
        markReadOnOpen = try c.decodeIfPresent(Bool.self, forKey: .markReadOnOpen) ?? fallback.markReadOnOpen
        // 旧设置没有这四个键；不认识的阅读档位回落默认，不能把其它字段一起丢了。
        let modeRaw = try? c.decode(String.self, forKey: .defaultReadingMode)
        defaultReadingMode = modeRaw.flatMap(ClipReadingMode.init(rawValue:)) ?? fallback.defaultReadingMode
        saveSnapshots = try c.decodeIfPresent(Bool.self, forKey: .saveSnapshots) ?? fallback.saveSnapshots
        downloadImages = try c.decodeIfPresent(Bool.self, forKey: .downloadImages) ?? fallback.downloadImages
        preserveFonts = try c.decodeIfPresent(Bool.self, forKey: .preserveFonts) ?? fallback.preserveFonts
        self = repaired()
    }

    /// 越界值钳回默认。手改过 UserDefaults 也不能把界面弄坏。
    func repaired() -> ClipSettings {
        var copy = self
        if !Self.allowedSummaryLimits.contains(copy.summaryLimit) { copy.summaryLimit = 300 }
        if !Self.allowedTagCounts.contains(copy.targetTagCount) { copy.targetTagCount = 4 }
        if !Self.allowedTimeouts.contains(copy.fetchTimeout) { copy.fetchTimeout = 15 }
        return copy
    }

    // MARK: - 读写

    static func load(from defaults: UserDefaults = ClipSettings.defaults) -> ClipSettings {
        guard let data = defaults.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode(ClipSettings.self, from: data)
        else { return ClipSettings() }
        return decoded.repaired()
    }

    func save(to defaults: UserDefaults = ClipSettings.defaults) {
        guard let data = try? JSONEncoder().encode(repaired()) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }

    static func clear(from defaults: UserDefaults = ClipSettings.defaults) {
        defaults.removeObject(forKey: defaultsKey)
    }

    static func reset() {
        clear()
    }
}
