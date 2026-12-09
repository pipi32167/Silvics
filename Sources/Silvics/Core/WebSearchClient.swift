import Foundation

/// 免费网页检索：Exa 公共 MCP → DuckDuckGo HTML → degoog，逐级降级。
///
/// 解析与网络分开：四个解析器是纯函数（单测零网络），网络层是注入的 `transport`
/// （单测塞假实现，不碰真网络）。降级顺序固定为 `WebSearchProvider.allCases`。
struct WebSearchClient {

    /// 发一次请求。默认走 `URLSession.shared`，单测注入假实现。
    typealias Transport = (URLRequest) async throws -> (Data, URLResponse)

    var transport: Transport
    /// 每个通道各自的超时（秒）。不是整条链路的总超时。
    var timeout: TimeInterval

    init(
        transport: @escaping Transport = { try await URLSession.shared.data(for: $0) },
        timeout: TimeInterval = 20
    ) {
        self.transport = transport
        self.timeout = timeout
    }

    static let maxResults = 10
    static let defaultResults = 5
    /// 摘要最多保留多少字。Exa 的 highlights 动辄几千字，整段塞给模型会吃掉上下文。
    static let snippetLimit = 300

    static let exaEndpoint = URL(string: "https://mcp.exa.ai/mcp")!
    static let duckDuckGoEndpoint = URL(string: "https://html.duckduckgo.com/html/")!
    static let degoogEndpoint = URL(string: "https://degoog.org/api/search")!

    /// 浏览器 UA。DuckDuckGo 的 html 端点对脚本客户端直接回人机校验页。
    static let browserUserAgent = """
    Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 \
    (KHTML, like Gecko) Version/17.0 Safari/605.1.15
    """

    // MARK: - 检索

    /// 按顺序试三条通道，任一通道返回非空结果就停。
    ///
    /// - Parameters:
    ///   - query: 检索词。去空白后为空返回 `.emptyQuery`。
    ///   - numResults: 要几条，钳到 1...10。
    ///   - domainFilter: 只在这些域名里检索。非空时 Exa 走 `web_search_advanced_exa`；
    ///     DuckDuckGo / degoog 不支持域名过滤，降级成 `site:` 查询词。
    ///   - recency: 发布时间下界（ISO 日期，例如 `2025-01-01`），非空时一起走高级检索。
    ///     DuckDuckGo / degoog 没有对应能力，这条过滤对它们直接丢掉。
    func search(
        query: String,
        numResults: Int = WebSearchClient.defaultResults,
        domainFilter: [String] = [],
        recency: String = ""
    ) async -> Result<WebSearchResponse, WebSearchError> {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.emptyQuery) }

        let limit = min(max(numResults, 1), Self.maxResults)
        let domains = domainFilter
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let publishedAfter = recency.trimmingCharacters(in: .whitespacesAndNewlines)

        var failures: [WebSearchFailure] = []
        for provider in WebSearchProvider.allCases {
            if Task.isCancelled { return .failure(.cancelled) }

            let result: Result<[WebSearchResult], WebSearchError>
            switch provider {
            case .exaMCP:
                result = await searchExa(
                    query: trimmed, limit: limit, domains: domains, publishedAfter: publishedAfter
                )
            case .duckduckgo:
                result = await searchDuckDuckGo(query: trimmed, domains: domains)
            case .degoog:
                result = await searchDegoog(query: trimmed, domains: domains)
            }

            switch result {
            case .success(let results) where !results.isEmpty:
                // 兜底通道自己决定返回几条（实测 degoog 一次给几十条），按要的条数裁。
                let capped = Array(results.prefix(limit))
                return .success(WebSearchResponse(results: capped, provider: provider, failures: failures))
            case .success:
                // 通道通了但一条都没有：算这条通道失败，继续降级。
                failures.append(WebSearchFailure(provider: provider, reason: "没有返回结果"))
            case .failure(.cancelled):
                return .failure(.cancelled)
            case .failure(let error):
                failures.append(WebSearchFailure(
                    provider: provider, reason: error.errorDescription ?? "未知错误"
                ))
            }
        }
        return .failure(.allProvidersFailed(failures))
    }

    // MARK: - 通道：Exa 公共 MCP

    /// Exa 的免 key 公共 MCP 端点。带域名或时间过滤时换用高级工具。
    private func searchExa(
        query: String,
        limit: Int,
        domains: [String],
        publishedAfter: String
    ) async -> Result<[WebSearchResult], WebSearchError> {
        let advanced = !domains.isEmpty || !publishedAfter.isEmpty
        let tool = advanced ? "web_search_advanced_exa" : "web_search_exa"

        var arguments: [String: Any] = ["query": query, "numResults": limit]
        if advanced {
            if !domains.isEmpty { arguments["includeDomains"] = domains }
            if !publishedAfter.isEmpty { arguments["startPublishedDate"] = publishedAfter }
        }
        let payload: [String: Any] = [
            "jsonrpc": "2.0",
            "id": 1,
            "method": "tools/call",
            "params": ["name": tool, "arguments": arguments],
        ]

        guard var components = URLComponents(url: Self.exaEndpoint, resolvingAgainstBaseURL: false) else {
            return .failure(.requestFailed("端点拼不出来"))
        }
        components.queryItems = [URLQueryItem(name: "tools", value: tool)]
        guard let url = components.url else { return .failure(.requestFailed("端点拼不出来")) }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // 服务端按 Accept 回 SSE；两个都声明，行为才和实测一致。
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else {
            return .failure(.requestFailed("请求体拼不出来"))
        }
        request.httpBody = body

        let data: Data
        switch await send(request) {
        case .success(let value): data = value
        case .failure(let error): return .failure(error)
        }

        let texts: [String]
        switch Self.exaTextBlocks(inSSE: String(decoding: data, as: UTF8.self)) {
        case .success(let value): texts = value
        case .failure(let error): return .failure(error)
        }
        if advanced {
            return Self.parseExaAdvancedJSON(texts.joined(separator: "\n"))
        }
        return .success(texts.flatMap(Self.parseExaSearchText))
    }

    // MARK: - 通道：DuckDuckGo HTML

    private func searchDuckDuckGo(
        query: String,
        domains: [String]
    ) async -> Result<[WebSearchResult], WebSearchError> {
        guard var components = URLComponents(
            url: Self.duckDuckGoEndpoint, resolvingAgainstBaseURL: false
        ) else { return .failure(.requestFailed("端点拼不出来")) }
        components.queryItems = [URLQueryItem(name: "q", value: Self.applyingDomainFilter(query, domains: domains))]
        guard let url = components.url else { return .failure(.requestFailed("端点拼不出来")) }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeout
        request.setValue(Self.browserUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml;q=0.9,*/*;q=0.5", forHTTPHeaderField: "Accept")
        request.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")

        let data: Data
        switch await send(request) {
        case .success(let value): data = value
        case .failure(let error): return .failure(error)
        }
        // 人机校验页实测也是 2xx（202），只能靠正文里有没有结果节点判。
        return Self.parseDuckDuckGoHTML(String(decoding: data, as: UTF8.self))
    }

    // MARK: - 通道：degoog

    private func searchDegoog(
        query: String,
        domains: [String]
    ) async -> Result<[WebSearchResult], WebSearchError> {
        var request = URLRequest(url: Self.degoogEndpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(Self.browserUserAgent, forHTTPHeaderField: "User-Agent")
        let payload: [String: Any] = [
            "query": Self.applyingDomainFilter(query, domains: domains),
            "page": 1,
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else {
            return .failure(.requestFailed("请求体拼不出来"))
        }
        request.httpBody = body

        let data: Data
        switch await send(request) {
        case .success(let value): data = value
        case .failure(let error): return .failure(error)
        }
        return Self.parseDegoogJSON(data)
    }

    // MARK: - 网络

    /// 发请求并归一错误。取消一路传到 `.cancelled`，不让它被吞成「通道失败」。
    private func send(_ request: URLRequest) async -> Result<Data, WebSearchError> {
        if Task.isCancelled { return .failure(.cancelled) }
        do {
            let (data, response) = try await transport(request)
            if Task.isCancelled { return .failure(.cancelled) }
            guard let http = response as? HTTPURLResponse else {
                return .failure(.requestFailed("没有 HTTP 响应"))
            }
            guard (200..<300).contains(http.statusCode) else {
                return .failure(.requestFailed("HTTP \(http.statusCode)"))
            }
            return .success(data)
        } catch is CancellationError {
            return .failure(.cancelled)
        } catch let error as URLError where error.code == .cancelled {
            return .failure(.cancelled)
        } catch let error as URLError where error.code == .timedOut {
            return .failure(.requestFailed("超时"))
        } catch {
            return .failure(.requestFailed(error.localizedDescription))
        }
    }

    /// DuckDuckGo / degoog 没有域名参数，只能把过滤写进检索词。
    static func applyingDomainFilter(_ query: String, domains: [String]) -> String {
        guard !domains.isEmpty else { return query }
        let terms = domains.map { "site:\($0)" }
        if terms.count == 1 { return "\(query) \(terms[0])" }
        return "\(query) (\(terms.joined(separator: " OR ")))"
    }
}

// MARK: - Exa 解析

extension WebSearchClient {

    /// 从 SSE 里取出所有 `data:` 行，拿到 `result.content` 里 `type == "text"` 的正文。
    static func exaTextBlocks(inSSE raw: String) -> Result<[String], WebSearchError> {
        let payloads = raw
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.hasPrefix("data:") }
            .map { $0.dropFirst("data:".count).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "[DONE]" }
        guard !payloads.isEmpty else {
            return .failure(.invalidResponse("响应里没有 SSE 数据"))
        }

        var texts: [String] = []
        var sawResult = false
        var lastProblem = "响应里没有 result"
        for payload in payloads {
            guard let data = payload.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else {
                lastProblem = "SSE 数据不是 JSON"
                continue
            }
            if let error = json["error"] as? [String: Any] {
                lastProblem = (error["message"] as? String) ?? "服务端报错"
                continue
            }
            guard let result = json["result"] as? [String: Any] else { continue }
            sawResult = true
            let content = result["content"] as? [[String: Any]] ?? []
            for item in content where (item["type"] as? String) == "text" {
                if let text = item["text"] as? String, !text.isEmpty { texts.append(text) }
            }
        }
        // 一条 result 都没有才是坏响应；content 为空算「没搜到」，交给降级链继续。
        guard sawResult else { return .failure(.invalidResponse(lastProblem)) }
        return .success(texts)
    }

    /// 基础检索的结果正文：`Title: / URL: / Published: / Author: / Highlights:`，结果之间用 `---` 隔开。
    static func parseExaSSE(_ raw: String) -> Result<[WebSearchResult], WebSearchError> {
        switch exaTextBlocks(inSSE: raw) {
        case .failure(let error): return .failure(error)
        case .success(let texts): return .success(texts.flatMap(parseExaSearchText))
        }
    }

    /// 把一段 `Title: …` 文本切成多条结果。
    ///
    /// 不能按空行切：Highlights 里本来就有空行（实测多条之间是空行 + `---`）。
    /// 所以遇到 `---` 分隔线收一条，遇到新的 `Title:` 行也收一条。
    static func parseExaSearchText(_ text: String) -> [WebSearchResult] {
        var blocks: [[String]] = []
        var current: [String] = []
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed == "---" {
                if !current.isEmpty { blocks.append(current); current = [] }
                continue
            }
            if trimmed.hasPrefix("Title:"), !current.isEmpty {
                blocks.append(current)
                current = []
            }
            current.append(line)
        }
        if !current.isEmpty { blocks.append(current) }
        return blocks.compactMap(parseExaBlock)
    }

    private static func parseExaBlock(_ lines: [String]) -> WebSearchResult? {
        var title = ""
        var url = ""
        var published: String?
        var highlightLines: [String] = []
        var inHighlights = false

        for line in lines {
            if inHighlights {
                highlightLines.append(line)
                continue
            }
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if let value = field(trimmed, "Title:") {
                title = value
            } else if let value = field(trimmed, "URL:") {
                url = value
            } else if let value = field(trimmed, "Published:") {
                published = normalizePublished(value)
            } else if trimmed.hasPrefix("Author:") {
                // 结果里没有作者字段，读掉即可，不能让它混进摘要。
                continue
            } else if let value = field(trimmed, "Highlights:") {
                inHighlights = true
                if !value.isEmpty { highlightLines.append(value) }
            }
        }

        // 没有 URL 的块不算结果：点了跳不过去，留着只会让模型引用一个空地址。
        guard !url.isEmpty else { return nil }
        return WebSearchResult(
            title: title.isEmpty ? url : title,
            url: url,
            snippet: collapse(highlightLines.joined(separator: " ")),
            published: published
        )
    }

    /// 高级检索：`content[0].text` 本身是 JSON 字符串，`results[]` 里取 url / title / text。
    static func parseExaAdvancedJSON(_ text: String) -> Result<[WebSearchResult], WebSearchError> {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.invalidResponse("高级检索返回空正文")) }
        guard let data = trimmed.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return .failure(.invalidResponse("高级检索返回的不是 JSON")) }
        guard let items = object["results"] as? [[String: Any]] else {
            return .failure(.invalidResponse("高级检索结果里没有 results"))
        }

        let results: [WebSearchResult] = items.compactMap { item in
            let url = (item["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !url.isEmpty else { return nil }
            let title = (item["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return WebSearchResult(
                title: title.isEmpty ? url : title,
                url: url,
                snippet: collapse(item["text"] as? String ?? ""),
                published: normalizePublished(item["publishedDate"] as? String)
            )
        }
        return .success(results)
    }
}

// MARK: - DuckDuckGo / degoog 解析

extension WebSearchClient {

    /// DuckDuckGo html 端点：结果标题在 `class="result__a"` 的锚点里，摘要在 `class="result__snippet"`。
    /// 跳转链接是 `//duckduckgo.com/l/?uddg=<encoded>`，要解码回真实地址。
    static func parseDuckDuckGoHTML(_ html: String) -> Result<[WebSearchResult], WebSearchError> {
        let source = html as NSString
        let anchors = matches(pattern: #"<a[^>]*class="result__a"[^>]*>(.*?)</a>"#, in: source)
        guard !anchors.isEmpty else {
            // 既没有结果节点也不是「无结果」页：实测 202 人机校验页就是这样。
            let lowered = html.lowercased()
            if lowered.contains("no-results") || lowered.contains("no results") { return .success([]) }
            return .failure(.invalidResponse("没有结果节点，可能是人机校验页"))
        }

        var results: [WebSearchResult] = []
        for (index, match) in anchors.enumerated() {
            let tag = source.substring(with: match.range)
            guard let href = firstGroup(pattern: #"href="([^"]*)""#, in: tag as NSString) else { continue }
            let url = resolveDuckDuckGo(href: href)
            guard !url.isEmpty else { continue }
            let titleRange = match.range(at: 1)
            let title = titleRange.location == NSNotFound
                ? ""
                : cleanHTML(source.substring(with: titleRange))
            let end = index + 1 < anchors.count ? anchors[index + 1].range.location : source.length
            let segment = source.substring(with: NSRange(
                location: NSMaxRange(match.range), length: max(0, end - NSMaxRange(match.range))
            ))
            results.append(WebSearchResult(
                title: title.isEmpty ? url : title,
                url: url,
                snippet: duckDuckGoSnippet(in: segment),
                published: nil
            ))
        }
        return .success(results)
    }

    /// `//duckduckgo.com/l/?uddg=<encoded>&rut=…` 里的 `uddg` 才是真实地址。
    static func resolveDuckDuckGo(href: String) -> String {
        let decoded = decodeEntities(href).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !decoded.isEmpty else { return "" }
        guard decoded.contains("uddg=") else {
            return decoded.hasPrefix("//") ? "https:" + decoded : decoded
        }
        let normalized = decoded.hasPrefix("//") ? "https:" + decoded
            : (decoded.hasPrefix("http") ? decoded : "https://duckduckgo.com" + decoded)
        guard let components = URLComponents(string: normalized),
              let target = components.queryItems?.first(where: { $0.name == "uddg" })?.value,
              !target.isEmpty
        else { return "" }
        return target
    }

    private static func duckDuckGoSnippet(in segment: String) -> String {
        let source = segment as NSString
        let marker = source.range(of: #"class="result__snippet""#)
        guard marker.location != NSNotFound else { return "" }
        let afterMarker = source.substring(from: NSMaxRange(marker)) as NSString
        let tagEnd = afterMarker.range(of: ">")
        guard tagEnd.location != NSNotFound else { return "" }
        let body = afterMarker.substring(from: NSMaxRange(tagEnd)) as NSString
        let close = body.range(of: "</a>")
        let raw = close.location == NSNotFound ? body as String : body.substring(to: close.location)
        return collapse(cleanHTML(raw))
    }

    /// degoog：`{"results":[{"title":…,"url":…,"snippet":…}]}`。
    static func parseDegoogJSON(_ data: Data) -> Result<[WebSearchResult], WebSearchError> {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failure(.invalidResponse("degoog 返回的不是 JSON"))
        }
        guard let items = object["results"] as? [[String: Any]] else {
            return .failure(.invalidResponse("degoog 结果里没有 results"))
        }
        let results: [WebSearchResult] = items.compactMap { item in
            let url = (item["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !url.isEmpty else { return nil }
            let title = (item["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return WebSearchResult(
                title: title.isEmpty ? url : title,
                url: url,
                snippet: collapse(item["snippet"] as? String ?? ""),
                published: normalizePublished(item["publishedDate"] as? String)
            )
        }
        return .success(results)
    }
}

// MARK: - 文本工具

extension WebSearchClient {

    /// 取 `Title: 甲` 这类单行字段的值。前缀对不上返回 nil。
    private static func field(_ line: String, _ prefix: String) -> String? {
        guard line.hasPrefix(prefix) else { return nil }
        return line.dropFirst(prefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `N/A` / 空都当没有。其余原样留着（Exa 给 ISO 时间戳）。
    static func normalizePublished(_ raw: String?) -> String? {
        guard let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        if value.caseInsensitiveCompare("N/A") == .orderedSame { return nil }
        return value
    }

    /// 压平空白并截到 `snippetLimit` 字。摘要只作材料，不需要保留换行结构。
    static func collapse(_ raw: String) -> String {
        let flat = raw.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return flat.count > snippetLimit ? String(flat.prefix(snippetLimit)) + "…" : flat
    }

    /// 去标签 + 解实体。DuckDuckGo 的标题与摘要里都有 `<b>` 与 `&amp;` 这类东西。
    static func cleanHTML(_ raw: String) -> String {
        var text = raw
        while let start = text.range(of: "<"), let end = text.range(of: ">", range: start.upperBound..<text.endIndex) {
            text.removeSubrange(start.lowerBound..<end.upperBound)
        }
        return decodeEntities(text).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func decodeEntities(_ raw: String) -> String {
        var text = raw
        let table = [
            "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#x27;": "'",
            "&#39;": "'", "&apos;": "'", "&nbsp;": " ", "&#x2F;": "/", "&#47;": "/",
            "&hellip;": "…", "&mdash;": "—", "&ndash;": "–", "&middot;": "·",
        ]
        for (entity, replacement) in table {
            text = text.replacingOccurrences(of: entity, with: replacement)
        }
        return text
    }

    private static func matches(pattern: String, in source: NSString) -> [NSTextCheckingResult] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else {
            return []
        }
        return regex.matches(in: source as String, range: NSRange(location: 0, length: source.length))
    }

    private static func firstGroup(pattern: String, in source: NSString) -> String? {
        guard let match = matches(pattern: pattern, in: source).first, match.numberOfRanges > 1 else { return nil }
        let range = match.range(at: 1)
        guard range.location != NSNotFound else { return nil }
        return source.substring(with: range)
    }
}
