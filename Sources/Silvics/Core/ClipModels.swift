import Foundation

/// 剪藏类型段的字段名。真相在 frontmatter 的 `clip:` 段，`note.meta` 只是镜像。
///
/// 不存派生值：字数、正文哈希、地址归一化结果都算出来，不进文件。
enum ClipFields {
    static let url = "url"
    static let site = "site"
    static let author = "author"
    static let published = "published"
    static let sourceTitle = "sourceTitle"
    static let summary = "summary"
    static let status = "clipStatus"
    static let aiState = "aiState"
    static let aiModel = "aiModel"

    /// 写进 frontmatter、被识别为已知键的字段。其余键按未知原样保留。
    static let allKeys = [url, site, author, published, sourceTitle, summary, status, aiState, aiModel]
}

/// 剪藏的阅读状态。与概念笔记的成熟度 `NoteStatus` 无关。
enum ClipStatus: String, Codable, CaseIterable, Sendable {
    case unread
    case read
    case archived

    var label: String {
        switch self {
        case .unread: return "未读"
        case .read: return "已读"
        case .archived: return "已归档"
        }
    }
}

/// 剪藏整理（标题、摘要、标签）的状态。
enum ClipAIState: String, Codable, Sendable {
    case done
    case pending
    case failed

    var label: String {
        switch self {
        case .done: return "已整理"
        case .pending: return "待整理"
        case .failed: return "整理失败"
        }
    }
}

/// 剪藏内容的质量标记。UI 据此决定提示与是否自动调用模型。
///
/// - `verifiedShort`：已核验的目标内容确实很短（短帖、短回答），不是登录墙。
/// - `suspectedTruncation`：正文疑似被折叠或截断，不能当完整文章交给模型。
/// - `summaryOnly`：只拿到了页面摘要（meta description），不是正文。
enum ClipContentQuality: Equatable {
    case normal
    case verifiedShort
    case suspectedTruncation
    case summaryOnly
}

/// 剪藏地址的归一化。只做影响「同一个网页」的部分：协议小写、主机小写、去尾斜杠、去追踪参数。
///
/// 存进 `clip.url` 的就是归一化结果，查重也用它，所以不需要单独的 `urlKey` 列。
enum ClipURL {

    /// 常见的追踪参数。命中就删，不影响页面内容。
    static let trackingKeys: Set<String> = [
        "utm_source", "utm_medium", "utm_campaign", "utm_term", "utm_content",
        "spm", "from", "share_token", "ref", "ref_src",
    ]

    /// X / Twitter 分享链接常带的参数。只在 X 域名上删，避免改掉其他站点的语义。
    static let xShareKeys: Set<String> = ["s", "t", "ref_src", "ref_url", "twclid"]

    private static let xHosts: Set<String> = [
        "x.com", "www.x.com", "mobile.x.com",
        "twitter.com", "www.twitter.com", "mobile.twitter.com", "m.twitter.com",
    ]

    /// X 与 Twitter 的域名（含常见子域）。
    static func isXHost(_ host: String) -> Bool {
        xHosts.contains(host.lowercased())
    }

    /// 从路径里取 `status` / `statuses` 后的字符串 ID。原样返回，不转整数。
    static func xStatusID(fromPath path: String) -> String? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        var index = 0
        while index + 1 < parts.count {
            let token = parts[index].lowercased()
            if token == "status" || token == "statuses" {
                let candidate = String(parts[index + 1])
                if !candidate.isEmpty, candidate.allSatisfy({ $0.isASCII && $0.isNumber }) {
                    return candidate
                }
            }
            index += 1
        }
        return nil
    }

    /// 从链接 `href` 里取 X 帖子 ID。相对地址允许，带 host 时必须是 X / Twitter。
    static func xStatusID(fromHref href: String) -> String? {
        let trimmed = href.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let components = URLComponents(string: trimmed) {
            if let host = components.host?.lowercased(), !host.isEmpty, !isXHost(host) {
                return nil
            }
            return xStatusID(fromPath: components.path)
        }
        let path = trimmed.split(separator: "?").first.map(String.init) ?? trimmed
        let withoutFragment = path.split(separator: "#").first.map(String.init) ?? path
        return xStatusID(fromPath: withoutFragment)
    }

    /// 路径里 `token` 后紧跟的数字 ID，例如 `/p/789`、`/answer/456`、`/article/123`。
    static func pathID(after tokenName: String, in path: String) -> String? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        let target = tokenName.lowercased()
        var index = 0
        while index + 1 < parts.count {
            if parts[index].lowercased() == target {
                let candidate = String(parts[index + 1])
                if !candidate.isEmpty, candidate.allSatisfy({ $0.isASCII && $0.isNumber }) {
                    return candidate
                }
            }
            index += 1
        }
        return nil
    }

    static func normalized(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host?.lowercased(), !host.isEmpty
        else { return nil }

        var out = components
        let canonicalHost = isXHost(host) ? "x.com" : host
        out.scheme = scheme
        out.host = canonicalHost
        out.fragment = nil
        if let items = out.queryItems, !items.isEmpty {
            let isX = canonicalHost == "x.com"
            let kept = items.filter { item in
                let key = item.name.lowercased()
                if trackingKeys.contains(key) { return false }
                if isX, xShareKeys.contains(key) { return false }
                return true
            }
            out.queryItems = kept.isEmpty ? nil : kept
        }
        var text = out.string ?? trimmed
        while text.hasSuffix("/") { text.removeLast() }
        return text
    }
}

/// 剪藏列表的一行。正文不进列表，避免每次查询搬运长文本。
struct ClipSummary: Identifiable, Equatable, Hashable {
    var id: String
    var title: String
    var site: String
    var url: String
    var summary: String
    var status: ClipStatus
    var aiState: ClipAIState
    var tags: [String]
    var createdAt: Int64
    var charCount: Int
}

/// 新建剪藏的输入。抓取、粘贴、文件导入都产出这一份。
struct ClipDraft: Equatable {
    var url: String = ""
    var title: String = ""
    /// 原文标题。与 `title` 不同：`title` 是最终落库的标题，可能被清洗或追加来源。
    var sourceTitle: String = ""
    var site: String = ""
    var author: String = ""
    var published: String = ""
    var body: String
    var summary: String = ""
    var tags: [String] = []
    var status: ClipStatus = .unread
    var aiState: ClipAIState = .pending
    var aiModel: String = ""
    /// 本次抓来的原页快照（自包含离线 HTML）。nil = 这次没有可保存的原版
    /// （粘贴正文、导入文件、PDF 与渲染失败退静态）。
    ///
    /// 不写进 `clips/<id>.md`：快照由 `ClipSnapshotStore` 存成 `attachments/<id>/original.html`，
    /// 只有保存链路读它（听 `ClipSettings.saveSnapshots`）。
    var snapshotHTML: String? = nil
}

enum ClipError: LocalizedError, Equatable {
    case invalidURL(String)
    case emptyBody
    case duplicateURL(noteId: String, title: String)

    var errorDescription: String? {
        switch self {
        case .invalidURL(let raw): return "地址不是 http(s) 链接：\(raw)"
        case .emptyBody: return "正文是空的，没有可保存的内容"
        case .duplicateURL(_, let title): return "这个地址已经剪藏过：《\(title)》"
        }
    }
}
