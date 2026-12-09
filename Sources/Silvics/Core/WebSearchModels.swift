import Foundation

/// 一条网页检索结果。三个通道给的字段是并集，缺的那项留空。
struct WebSearchResult: Equatable {
    var title: String
    var url: String
    var snippet: String
    /// 发布时间。只有 Exa 给（没有时回 `N/A`，解析时已当缺失处理）。
    var published: String?
}

/// 检索通道。`allCases` 的顺序就是降级顺序：先 Exa，再 DuckDuckGo，最后 degoog。
enum WebSearchProvider: String, CaseIterable, Equatable {
    case exaMCP
    case duckduckgo
    case degoog

    /// 界面上显示的名字。
    var displayName: String {
        switch self {
        case .exaMCP: return "Exa"
        case .duckduckgo: return "DuckDuckGo"
        case .degoog: return "degoog"
        }
    }
}

/// 降级链上的一次失败。要能说清「哪条通道、为什么不行」，否则用户只看到「检索失败」。
struct WebSearchFailure: Equatable {
    var provider: WebSearchProvider
    var reason: String
}

/// 一次检索的结果：命中的条目 + 是谁给的 + 之前哪些通道失败了。
struct WebSearchResponse: Equatable {
    var results: [WebSearchResult]
    /// 最终给出结果的通道。
    var provider: WebSearchProvider
    /// 在这之前失败的通道，按尝试顺序。全部成功时为空。
    var failures: [WebSearchFailure]
}

/// 设置页「试一次检索」的状态。结果就地显示，不弹窗。
enum WebSearchProbeState: Equatable {
    case idle
    case running
    case success(provider: WebSearchProvider, results: [WebSearchResult])
    /// 三个通道各自的失败原因。逐条显示，不只回一句「检索失败」。
    case failure([WebSearchFailure])
}

enum WebSearchError: Error, Equatable, LocalizedError {
    case emptyQuery
    /// 通道返回的东西看不懂：人机校验页、缺键、坏 JSON。
    case invalidResponse(String)
    /// 通道打不开：连不上、超时、非 2xx。
    case requestFailed(String)
    case allProvidersFailed([WebSearchFailure])
    case cancelled

    var errorDescription: String? {
        switch self {
        case .emptyQuery:
            return "检索词是空的"
        case .invalidResponse(let reason):
            return "返回的内容看不懂（\(reason)）"
        case .requestFailed(let reason):
            return "请求失败（\(reason)）"
        case .allProvidersFailed(let failures):
            // 全部失败必须逐条说清哪个通道怎么失败的，不许只回一句「检索失败」。
            guard !failures.isEmpty else { return "检索通道都不可用" }
            let detail = failures.map { "\($0.provider.displayName)：\($0.reason)" }.joined(separator: "；")
            return "检索通道都不可用（\(detail)）"
        case .cancelled:
            return "检索已取消"
        }
    }
}
