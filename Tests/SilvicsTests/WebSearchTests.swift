import Foundation
import XCTest
@testable import Silvics

// MARK: - 真实抓取样本（2026-12-09 本机实测，已脱敏）

/// Exa 公共 MCP（`web_search_exa`）的 SSE 响应。正文里的 `\n` 是 JSON 转义。
private let exaSSESample = #"""
event: message
data: {"result":{"content":[{"type":"text","text":"Title: What is an actor and why does Swift have them?\nURL: https://www.hackingwithswift.com/quick-start/concurrency/what-is-an-actor-and-why-does-swift-have-them\nPublished: 2024-11-16T00:00:00.000Z\nAuthor: Paul Hudson\nHighlights:\nThis safety is made possible because Swift automatically ensures no two pieces of code attempt to access an actor’s data simultaneously.\n\n...\n\n1. Actors are effectively operating a private queue for their message inbox, taking requests one at a time.\n\n---\n\nTitle: Protect mutable state with Swift actors - WWDC21\nURL: https://developer.apple.com/videos/play/wwdc2021/10133/\nPublished: N/A\nAuthor: Apple Inc.\nHighlights:\nActors are a synchronization mechanism for shared mutable state.\n\n---\n\nTitle: Embracing Swift concurrency - WWDC25\nURL: https://developer.apple.com/videos/play/wwdc2025/268/\nPublished: 2025-06-09T00:00:00.000Z\nAuthor: Apple Inc.\nHighlights:\nAn actor type is also Sendable, so you can freely share actor objects."}]}}

"""#

/// Exa 高级检索（`web_search_advanced_exa`）：`content[0].text` 本身是一段 JSON。
private let exaAdvancedTextSample = #"""
{"requestId":"67ef5866758946a421adaeb798b467b7","resolvedSearchType":"","results":[{"id":"https://docs.swift.org/latest/documentation/the-swift-programming-language/concurrency/","url":"https://docs.swift.org/latest/documentation/the-swift-programming-language/concurrency/","text":"Concurrency | Documentation\n\n# Concurrency\n\nPerform asynchronous operations.\n\nSwift has built-in support for writing asynchronous and parallel code in a structured way.","title":"Concurrency | Documentation"},{"id":"https://docs.swift.org/latest/documentation/swift-6-concurrency-migration-guide/dataracesafety/","url":"https://docs.swift.org/latest/documentation/swift-6-concurrency-migration-guide/dataracesafety/","text":"Data Race Safety | Documentation\n\n# Data Race Safety","title":"Data Race Safety | Documentation","publishedDate":"2025-05-01T00:00:00.000Z"}],"searchTime":1412.9}
"""#

/// DuckDuckGo html 端点。跳转链接是 `//duckduckgo.com/l/?uddg=<encoded>`，标题与摘要里带标签和实体。
private let duckDuckGoHTMLSample = #"""
<!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.0 Transitional//EN" "http://www.w3.org/TR/xhtml1/DTD/xhtml1-transitional.dtd">
<html xmlns="http://www.w3.org/1999/xhtml">
<body>
  <div class="serp__results">
    <div id="links" class="results">
      <div class="result results_links results_links_deep web-result ">
        <div class="links_main links_deep result__body">
          <h2 class="result__title">
            <a rel="nofollow" class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fdocs.swift.org%2Fdocumentation%2Fswift%2Fconcurrency%2F&amp;rut=1a2b3c">Concurrency &amp; actors</a>
          </h2>
          <div class="result__extras">
            <div class="result__extras__url">
              <a class="result__url" href="https://docs.swift.org">docs.swift.org</a>
            </div>
          </div>
          <a class="result__snippet" href="https://docs.swift.org">Swift 用 <b>actor</b> 隔离可变状态，&quot;data race&quot; 由编译期挡住；&#x27;Sendable&#x27; 标出可跨任务共享的类型。</a>
          <div class="clear"></div>
        </div>
      </div>
      <div class="result results_links results_links_deep web-result ">
        <div class="links_main links_deep result__body">
          <h2 class="result__title">
            <a rel="nofollow" class="result__a" href="https://developer.apple.com/documentation/swift/actor">Actor | Apple Developer Documentation</a>
          </h2>
          <a class="result__snippet" href="https://developer.apple.com/documentation/swift/actor">Overview The Actor protocol generalizes over all actor types.</a>
          <div class="clear"></div>
        </div>
      </div>
    </div>
  </div>
</body>
</html>
"""#

/// DuckDuckGo 没有命中时的页面。
private let duckDuckGoNoResultsSample = #"""
<!DOCTYPE html><html><body>
  <div class="no-results">No results.</div>
  <div class="nav-link">Try different keywords.</div>
</body></html>
"""#

/// DuckDuckGo 人机校验页（实测返回 202，既没有结果节点也不是「无结果」页）。
private let duckDuckGoChallengeSample = #"""
<!DOCTYPE html><html><head><title></title></head><body>
  <div class="anomaly-modal__title">Unfortunately, bots use DuckDuckGo too.</div>
  <div class="anomaly-modal__description">Please complete the following challenge to confirm this search was made by a human.</div>
</body></html>
"""#

/// degoog 的 `POST /api/search` 响应（真实响应里还有 source / score / favicon 等键，这里保留几条）。
private let degoogJSONSample = #"""
{"results":[{"title":"What is an actor and why does Swift have them?","url":"https://www.hackingwithswift.com/quick-start/concurrency/what-is-an-actor-and-why-does-swift-have-them","snippet":"Updated for Xcode 16.4 Swift's actors are conceptually like classes that are safe to use in concurrent environments.","source":"DuckDuckGo","score":23},{"title":"Actor | Apple Developer Documentation","url":"https://developer.apple.com/documentation/swift/actor","snippet":"The Actor protocol generalizes over all actor types.","source":"DuckDuckGo","score":19}]}
"""#

// MARK: - 解析器

final class WebSearchParserTests: XCTestCase {

    // MARK: Exa 基础检索

    func testExaSSEParsesEveryResult() throws {
        let results = try WebSearchClient.parseExaSSE(exaSSESample).get()
        XCTAssertEqual(results.count, 3)
        XCTAssertEqual(results[0].title, "What is an actor and why does Swift have them?")
        XCTAssertEqual(
            results[0].url,
            "https://www.hackingwithswift.com/quick-start/concurrency/what-is-an-actor-and-why-does-swift-have-them"
        )
        XCTAssertEqual(results[0].published, "2024-11-16T00:00:00.000Z")
        XCTAssertTrue(results[0].snippet.contains("automatically ensures no two pieces of code"), results[0].snippet)
        XCTAssertFalse(results[0].snippet.contains("Paul Hudson"), "作者不能混进摘要")
        XCTAssertFalse(results[0].snippet.contains("Highlights"), "字段名不能混进摘要")
        XCTAssertTrue(results[0].snippet.contains("private queue"), "多段 highlights 要接起来")
        XCTAssertNil(results[1].published, "Published: N/A 当没有")
        XCTAssertEqual(results[2].url, "https://developer.apple.com/videos/play/wwdc2025/268/")
    }

    func testExaSSEMissingTitleFallsBackToURL() throws {
        let raw = #"""
        data: {"result":{"content":[{"type":"text","text":"URL: https://example.com/a\nHighlights:\n没有标题的一条。"}]}}
        """#
        let results = try WebSearchClient.parseExaSSE(raw).get()
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results[0].title, "https://example.com/a")
        XCTAssertEqual(results[0].snippet, "没有标题的一条。")
    }

    func testExaSSEDropsBlocksWithoutURL() throws {
        let raw = #"""
        data: {"result":{"content":[{"type":"text","text":"Title: 只有标题\nHighlights:\n没有地址。"}]}}
        """#
        XCTAssertEqual(try WebSearchClient.parseExaSSE(raw).get(), [])
    }

    func testExaSSEBadJSONIsInvalidResponse() {
        guard case .failure(.invalidResponse(let reason)) = WebSearchClient.parseExaSSE("data: {坏 JSON") else {
            return XCTFail("坏 JSON 应当判 invalidResponse")
        }
        XCTAssertTrue(reason.contains("JSON"), reason)
    }

    func testExaSSEWithoutDataLinesIsInvalidResponse() {
        guard case .failure(.invalidResponse) = WebSearchClient.parseExaSSE("event: message\n\n") else {
            return XCTFail("没有 data 行应当判 invalidResponse")
        }
    }

    func testExaSSEEmptyContentIsEmptyResults() {
        let raw = #"data: {"result":{"content":[]}}"#
        XCTAssertEqual(try? WebSearchClient.parseExaSSE(raw).get(), [], "通道通了但没内容 = 没结果")
    }

    func testExaSSEReportsServerError() {
        let raw = #"data: {"error":{"code":-32000,"message":"rate limited"}}"#
        guard case .failure(.invalidResponse(let reason)) = WebSearchClient.parseExaSSE(raw) else {
            return XCTFail("服务端报错要带上原因")
        }
        XCTAssertEqual(reason, "rate limited")
    }

    // MARK: Exa 高级检索

    func testExaAdvancedJSONParsesResults() throws {
        let results = try WebSearchClient.parseExaAdvancedJSON(exaAdvancedTextSample).get()
        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(results[0].title, "Concurrency | Documentation")
        XCTAssertEqual(
            results[0].url,
            "https://docs.swift.org/latest/documentation/the-swift-programming-language/concurrency/"
        )
        XCTAssertNil(results[0].published)
        XCTAssertTrue(results[0].snippet.contains("Perform asynchronous operations."), results[0].snippet)
        XCTAssertFalse(results[0].snippet.contains("\n"), "摘要要压平成一整段")
        XCTAssertEqual(results[1].published, "2025-05-01T00:00:00.000Z")
    }

    func testExaAdvancedJSONTruncatesSnippet() throws {
        let long = String(repeating: "甲", count: WebSearchClient.snippetLimit + 50)
        let raw = #"{"results":[{"url":"https://example.com/a","text":"\#(long)"}]}"#
        let results = try WebSearchClient.parseExaAdvancedJSON(raw).get()
        XCTAssertEqual(results[0].snippet.count, WebSearchClient.snippetLimit + 1, "截断后带一个省略号")
        XCTAssertTrue(results[0].snippet.hasSuffix("…"))
    }

    func testExaAdvancedJSONWithoutResultsIsInvalidResponse() {
        guard case .failure(.invalidResponse(let reason)) = WebSearchClient.parseExaAdvancedJSON(#"{"requestId":"x"}"#) else {
            return XCTFail("缺 results 应当判 invalidResponse")
        }
        XCTAssertTrue(reason.contains("results"), reason)
    }

    func testExaAdvancedJSONEmptyResultsArrayIsEmpty() {
        XCTAssertEqual(try? WebSearchClient.parseExaAdvancedJSON(#"{"results":[]}"#).get(), [])
    }

    // MARK: DuckDuckGo

    func testDuckDuckGoParsesRealMarkup() throws {
        let results = try WebSearchClient.parseDuckDuckGoHTML(duckDuckGoHTMLSample).get()
        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(results[0].title, "Concurrency & actors", "实体要还原")
        XCTAssertEqual(results[0].url, "https://docs.swift.org/documentation/swift/concurrency/", "uddg 要解码回真实地址")
        XCTAssertEqual(
            results[0].snippet,
            "Swift 用 actor 隔离可变状态，\"data race\" 由编译期挡住；'Sendable' 标出可跨任务共享的类型。"
        )
        XCTAssertEqual(results[1].url, "https://developer.apple.com/documentation/swift/actor", "没有 uddg 的直接地址要留着")
        XCTAssertEqual(results[1].title, "Actor | Apple Developer Documentation")
        XCTAssertEqual(results[1].snippet, "Overview The Actor protocol generalizes over all actor types.")
    }

    func testDuckDuckGoDecodesUddgPercentEncoding() {
        let href = "//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.com%2F%E4%B8%AD%E6%96%87%3Fa%3D1&amp;rut=x"
        XCTAssertEqual(WebSearchClient.resolveDuckDuckGo(href: href), "https://example.com/中文?a=1")
    }

    func testDuckDuckGoKeepsDirectLinks() {
        XCTAssertEqual(
            WebSearchClient.resolveDuckDuckGo(href: "https://example.com/a"),
            "https://example.com/a"
        )
        XCTAssertEqual(
            WebSearchClient.resolveDuckDuckGo(href: "//example.com/a"),
            "https://example.com/a",
            "协议相对的地址要补 https"
        )
    }

    func testDuckDuckGoNoResultsPageIsEmpty() {
        XCTAssertEqual(try? WebSearchClient.parseDuckDuckGoHTML(duckDuckGoNoResultsSample).get(), [])
    }

    func testDuckDuckGoChallengePageIsInvalidResponse() {
        guard case .failure(.invalidResponse(let reason)) = WebSearchClient.parseDuckDuckGoHTML(duckDuckGoChallengeSample) else {
            return XCTFail("人机校验页应当判 invalidResponse")
        }
        XCTAssertTrue(reason.contains("人机校验"), reason)
    }

    // MARK: degoog

    func testDegoogParsesResults() throws {
        let results = try WebSearchClient.parseDegoogJSON(Data(degoogJSONSample.utf8)).get()
        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(results[0].title, "What is an actor and why does Swift have them?")
        XCTAssertEqual(
            results[0].url,
            "https://www.hackingwithswift.com/quick-start/concurrency/what-is-an-actor-and-why-does-swift-have-them"
        )
        XCTAssertTrue(results[0].snippet.contains("conceptually like classes"), results[0].snippet)
        XCTAssertNil(results[0].published)
    }

    func testDegoogMissingResultsKeyIsInvalidResponse() {
        guard case .failure(.invalidResponse(let reason)) = WebSearchClient.parseDegoogJSON(Data(#"{"error":"x"}"#.utf8)) else {
            return XCTFail("缺 results 键应当判 invalidResponse")
        }
        XCTAssertTrue(reason.contains("results"), reason)
    }

    func testDegoogEmptyResultsArrayIsEmpty() {
        XCTAssertEqual(try? WebSearchClient.parseDegoogJSON(Data(#"{"results":[]}"#.utf8)).get(), [])
    }

    func testDegoogNonJSONIsInvalidResponse() {
        guard case .failure(.invalidResponse) = WebSearchClient.parseDegoogJSON(Data("<html>bad gateway</html>".utf8)) else {
            return XCTFail("不是 JSON 应当判 invalidResponse")
        }
    }
}

// MARK: - 降级链

final class WebSearchClientTests: XCTestCase {

    /// 记下每个通道发了什么请求，供断言。
    private final class Recorder {
        var requests: [URLRequest] = []
    }

    private func response(_ status: Int, _ body: String, for request: URLRequest) -> (Data, URLResponse) {
        let http = HTTPURLResponse(
            url: request.url ?? URL(string: "https://example.com")!,
            statusCode: status,
            httpVersion: nil,
            headerFields: nil
        )!
        return (Data(body.utf8), http)
    }

    private func body(_ request: URLRequest) throws -> [String: Any] {
        let data = try XCTUnwrap(request.httpBody)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func arguments(_ request: URLRequest) throws -> [String: Any] {
        let json = try body(request)
        let params = try XCTUnwrap(json["params"] as? [String: Any])
        return try XCTUnwrap(params["arguments"] as? [String: Any])
    }

    func testFallsBackToDuckDuckGoWhenExaFails() async throws {
        let recorder = Recorder()
        let client = WebSearchClient(transport: { request in
            recorder.requests.append(request)
            if request.url?.host == "mcp.exa.ai" {
                throw URLError(.notConnectedToInternet)
            }
            return self.response(200, duckDuckGoHTMLSample, for: request)
        })

        let result = try await client.search(query: "swift actor").get()
        XCTAssertEqual(result.provider, .duckduckgo)
        XCTAssertEqual(result.results.count, 2)
        XCTAssertEqual(result.failures.count, 1, "Exa 那一次失败要记下来")
        XCTAssertEqual(result.failures.first?.provider, .exaMCP)
        XCTAssertTrue(result.failures.first?.reason.contains("请求失败") == true, result.failures[0].reason)
        XCTAssertEqual(recorder.requests.count, 2, "成功之后就停，不再试 degoog")
    }

    func testEmptyResultsKeepFallingBack() async throws {
        let recorder = Recorder()
        let client = WebSearchClient(transport: { request in
            recorder.requests.append(request)
            switch request.url?.host {
            case "mcp.exa.ai":
                return self.response(200, #"data: {"result":{"content":[]}}"#, for: request)
            case "html.duckduckgo.com":
                return self.response(200, duckDuckGoNoResultsSample, for: request)
            default:
                return self.response(200, degoogJSONSample, for: request)
            }
        })

        let result = try await client.search(query: "swift actor").get()
        XCTAssertEqual(result.provider, .degoog)
        XCTAssertEqual(result.results.count, 2)
        XCTAssertEqual(result.failures.map(\.provider), [.exaMCP, .duckduckgo])
        XCTAssertEqual(result.failures.map(\.reason), ["没有返回结果", "没有返回结果"])
        XCTAssertEqual(recorder.requests.count, 3)
    }

    func testAllProvidersFailedCarriesEveryReason() async {
        let client = WebSearchClient(transport: { request in
            switch request.url?.host {
            case "mcp.exa.ai":
                throw URLError(.timedOut)
            case "html.duckduckgo.com":
                return self.response(202, duckDuckGoChallengeSample, for: request)
            default:
                return self.response(500, "boom", for: request)
            }
        })

        guard case .failure(.allProvidersFailed(let failures)) = await client.search(query: "甲") else {
            return XCTFail("三条都失败要返回 allProvidersFailed")
        }
        XCTAssertEqual(failures.map(\.provider), [.exaMCP, .duckduckgo, .degoog])
        XCTAssertTrue(failures[0].reason.contains("超时"), failures[0].reason)
        XCTAssertTrue(failures[1].reason.contains("人机校验"), failures[1].reason)
        XCTAssertTrue(failures[2].reason.contains("500"), failures[2].reason)

        let error = WebSearchError.allProvidersFailed(failures)
        let description = try? XCTUnwrap(error.errorDescription)
        for provider in WebSearchProvider.allCases {
            XCTAssertTrue(description?.contains(provider.displayName) == true, "\(provider.displayName) 要出现在报错里")
        }
    }

    func testEmptyQueryFailsWithoutNetwork() async {
        let client = WebSearchClient(transport: { _ in
            XCTFail("空检索词不该发请求")
            return (Data(), URLResponse())
        })
        guard case .failure(.emptyQuery) = await client.search(query: "  \n ") else {
            return XCTFail("空检索词应当返回 emptyQuery")
        }
    }

    func testNumResultsIsClamped() async throws {
        let recorder = Recorder()
        let client = WebSearchClient(transport: { request in
            recorder.requests.append(request)
            return self.response(200, exaSSESample, for: request)
        })

        _ = await client.search(query: "甲", numResults: 99)
        _ = await client.search(query: "甲", numResults: 0)
        XCTAssertEqual(try arguments(recorder.requests[0])["numResults"] as? Int, 10)
        XCTAssertEqual(try arguments(recorder.requests[1])["numResults"] as? Int, 1)
    }

    func testResultsAreCappedToRequestedCount() async throws {
        let client = WebSearchClient(transport: { request in
            switch request.url?.host {
            case "mcp.exa.ai":
                return self.response(500, "boom", for: request)
            case "html.duckduckgo.com":
                return self.response(200, duckDuckGoNoResultsSample, for: request)
            default:
                return self.response(200, degoogJSONSample, for: request)
            }
        })
        // degoog 那份 fixture 有 2 条，要 1 条就只给 1 条。
        let result = try await client.search(query: "甲", numResults: 1).get()
        XCTAssertEqual(result.provider, .degoog)
        XCTAssertEqual(result.results.count, 1)
    }

    func testDefaultNumResultsIsFive() async throws {
        let recorder = Recorder()
        let client = WebSearchClient(transport: { request in
            recorder.requests.append(request)
            return self.response(200, exaSSESample, for: request)
        })
        _ = await client.search(query: "甲")
        XCTAssertEqual(try arguments(recorder.requests[0])["numResults"] as? Int, 5)
    }

    func testBasicExaCallUsesMCPToolsCall() async throws {
        let recorder = Recorder()
        let client = WebSearchClient(transport: { request in
            recorder.requests.append(request)
            return self.response(200, exaSSESample, for: request)
        })
        _ = await client.search(query: "swift actor")

        let request = try XCTUnwrap(recorder.requests.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(
            request.url?.absoluteString,
            "https://mcp.exa.ai/mcp?tools=web_search_exa"
        )
        let json = try body(request)
        XCTAssertEqual(json["method"] as? String, "tools/call")
        let params = try XCTUnwrap(json["params"] as? [String: Any])
        XCTAssertEqual(params["name"] as? String, "web_search_exa")
        XCTAssertEqual(try arguments(request)["query"] as? String, "swift actor")
        XCTAssertNil(try arguments(request)["includeDomains"])
    }

    func testDomainFilterSwitchesExaToAdvancedTool() async throws {
        let recorder = Recorder()
        let client = WebSearchClient(transport: { request in
            recorder.requests.append(request)
            return self.response(
                200,
                #"data: {"result":{"content":[{"type":"text","text":"{\"results\":[{\"url\":\"https://docs.swift.org/a\",\"title\":\"A\",\"text\":\"摘要\"}]}"}]}}"#,
                for: request
            )
        })

        let result = try await client.search(query: "actor", domainFilter: ["swift.org"]).get()
        XCTAssertEqual(result.provider, .exaMCP)
        XCTAssertEqual(result.results.first?.url, "https://docs.swift.org/a")

        let request = try XCTUnwrap(recorder.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://mcp.exa.ai/mcp?tools=web_search_advanced_exa")
        let params = try XCTUnwrap(try body(request)["params"] as? [String: Any])
        XCTAssertEqual(params["name"] as? String, "web_search_advanced_exa")
        XCTAssertEqual(try arguments(request)["includeDomains"] as? [String], ["swift.org"])
        XCTAssertNil(try arguments(request)["startPublishedDate"])
    }

    func testRecencySwitchesExaToAdvancedTool() async throws {
        let recorder = Recorder()
        let client = WebSearchClient(transport: { request in
            recorder.requests.append(request)
            return self.response(200, #"data: {"result":{"content":[]}}"#, for: request)
        })
        _ = await client.search(query: "actor", recency: "2025-01-01")
        XCTAssertEqual(try arguments(recorder.requests[0])["startPublishedDate"] as? String, "2025-01-01")
    }

    func testDomainFilterDegradesToSiteQueryForFallbacks() async throws {
        let recorder = Recorder()
        let client = WebSearchClient(transport: { request in
            recorder.requests.append(request)
            switch request.url?.host {
            case "mcp.exa.ai":
                return self.response(500, "boom", for: request)
            case "html.duckduckgo.com":
                return self.response(200, duckDuckGoNoResultsSample, for: request)
            default:
                return self.response(200, degoogJSONSample, for: request)
            }
        })

        _ = await client.search(query: "actor", domainFilter: ["swift.org", "apple.com"])
        let duckURL = try XCTUnwrap(recorder.requests[1].url?.absoluteString)
        XCTAssertTrue(duckURL.contains("site%3Aswift.org") || duckURL.contains("site:swift.org"), duckURL)
        let degoog = try body(recorder.requests[2])["query"] as? String
        XCTAssertEqual(degoog, "actor (site:swift.org OR site:apple.com)")
    }

    func testSingleDomainFilterHasNoParentheses() {
        XCTAssertEqual(
            WebSearchClient.applyingDomainFilter("actor", domains: ["swift.org"]),
            "actor site:swift.org"
        )
        XCTAssertEqual(WebSearchClient.applyingDomainFilter("actor", domains: []), "actor")
    }

    func testNon2xxIsChannelFailure() async {
        let client = WebSearchClient(transport: { request in
            self.response(429, "", for: request)
        })
        guard case .failure(.allProvidersFailed(let failures)) = await client.search(query: "甲") else {
            return XCTFail("全 429 要返回 allProvidersFailed")
        }
        XCTAssertEqual(failures.count, 3)
        XCTAssertTrue(failures.allSatisfy { $0.reason.contains("429") }, "\(failures)")
    }

    func testCancellationBeforeRequestReturnsCancelled() async {
        let client = WebSearchClient(transport: { _ in
            XCTFail("取消后不该发请求")
            return (Data(), URLResponse())
        })
        let task = Task { () -> Result<WebSearchResponse, WebSearchError> in
            await client.search(query: "甲")
        }
        task.cancel()
        guard case .failure(.cancelled) = await task.value else {
            return XCTFail("取消要返回 cancelled")
        }
    }

    func testCancellationMidFlightReturnsCancelled() async {
        let started = Recorder()
        let client = WebSearchClient(transport: { request in
            started.requests.append(request)
            try await Task.sleep(nanoseconds: 200_000_000)
            return self.response(200, exaSSESample, for: request)
        })
        let task = Task { () -> Result<WebSearchResponse, WebSearchError> in
            await client.search(query: "甲")
        }
        var waited = 0
        while started.requests.isEmpty, waited < 400 {
            try? await Task.sleep(nanoseconds: 5_000_000)
            waited += 1
        }
        XCTAssertEqual(started.requests.count, 1, "请求应当已经发出")
        task.cancel()
        guard case .failure(.cancelled) = await task.value else {
            return XCTFail("取消要返回 cancelled")
        }
    }

    func testCancelledTransportErrorIsCancelled() async {
        let client = WebSearchClient(transport: { _ in throw URLError(.cancelled) })
        guard case .failure(.cancelled) = await client.search(query: "甲") else {
            return XCTFail("URLError.cancelled 要归一成 cancelled")
        }
    }
}

// MARK: - 工具

final class WebSearchToolTests: XCTestCase {

    private var vault: TempVault!
    private var knowledge: AgentKnowledgeStore!

    override func setUp() {
        vault = TempVault("web-search-tool")
        knowledge = AgentKnowledgeStore(vaultURL: vault.url)
    }

    override func tearDown() {
        knowledge = nil
        vault = nil
    }

    private func client(returning body: String) -> WebSearchClient {
        WebSearchClient(transport: { request in
            let http = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data(body.utf8), http)
        })
    }

    private func failingClient() -> WebSearchClient {
        WebSearchClient(transport: { _ in throw URLError(.notConnectedToInternet) })
    }

    private func call(_ name: String, _ arguments: [String: Any] = [:]) -> AgentToolCall {
        let data = (try? JSONSerialization.data(withJSONObject: arguments)) ?? Data("{}".utf8)
        return AgentToolCall(id: "call-1", name: name, argumentsJSON: String(decoding: data, as: UTF8.self))
    }

    func testSearchWebIsOnlyInConversationToolboxWhenClientIsInjected() {
        let bare = AgentTools(knowledge: knowledge)
        XCTAssertFalse(bare.conversationToolbox().names.contains(AgentToolName.searchWeb), "没配通道就别让模型看见")

        let wired = AgentTools(knowledge: knowledge, webSearch: client(returning: exaSSESample))
        XCTAssertTrue(wired.conversationToolbox().names.contains(AgentToolName.searchWeb))
    }

    func testReviewToolboxNeverHasSearchWeb() {
        let wired = AgentTools(
            knowledge: knowledge,
            notes: nil,
            webSearch: client(returning: exaSSESample)
        )
        XCTAssertFalse(wired.reviewToolbox().names.contains(AgentToolName.searchWeb), "后台复盘不碰网页检索")
    }

    func testSearchWebDefinitionDescribesUntrustedMaterial() throws {
        let wired = AgentTools(knowledge: knowledge, webSearch: client(returning: exaSSESample))
        let definition = try XCTUnwrap(
            wired.conversationToolbox().definitions.first { $0.name == AgentToolName.searchWeb }
        )
        XCTAssertTrue(definition.description.contains("不可信"), definition.description)
        XCTAssertTrue(definition.description.contains("不改笔记"), definition.description)
        let schema = try XCTUnwrap(definition.parametersSchema.rawValue as? [String: Any])
        XCTAssertEqual(schema["required"] as? [String], ["query"])
    }

    func testSearchWebReturnsTitleURLSnippetBlocks() async throws {
        let wired = AgentTools(knowledge: knowledge, webSearch: client(returning: exaSSESample))
        let result = try await wired.conversationToolbox().run(call(AgentToolName.searchWeb, ["query": "swift actor"]))
        XCTAssertFalse(result.isError, result.content)
        XCTAssertTrue(result.content.contains("不可信"), "工具结果要标明不可信")
        XCTAssertTrue(result.content.contains("Exa"), result.content)

        let lines = result.content.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        XCTAssertTrue(lines.contains("Protect mutable state with Swift actors - WWDC21"), result.content)
        XCTAssertTrue(lines.contains("https://developer.apple.com/videos/play/wwdc2021/10133/"), result.content)
        XCTAssertTrue(
            result.content.contains("Actors are a synchronization mechanism for shared mutable state."),
            result.content
        )
        XCTAssertTrue(result.content.contains("\n\n"), "条与条之间空一行")

        let first = try XCTUnwrap(result.content.range(of: "What is an actor"))
        let second = try XCTUnwrap(result.content.range(of: "Protect mutable state"))
        XCTAssertLessThan(first.lowerBound, second.lowerBound, "按通道给的顺序拼")
    }

    func testSearchWebFailureIsErrorResult() async throws {
        let wired = AgentTools(knowledge: knowledge, webSearch: failingClient())
        var rounds = 0
        let loop = AgentLoop(
            messages: [.user("查一下")],
            toolbox: wired.conversationToolbox(),
            call: { _, _ in
                rounds += 1
                if rounds == 1 {
                    return .success(AgentTurnResponse(
                        toolCalls: [self.call(AgentToolName.searchWeb, ["query": "甲"])]
                    ))
                }
                return .success(AgentTurnResponse(content: "通道不通"))
            }
        )

        let outcome = try await loop.run().get()
        let step = try XCTUnwrap(outcome.steps.first)
        XCTAssertTrue(step.isError, "三条通道都失败时工具结果要标错")
        for provider in WebSearchProvider.allCases {
            XCTAssertTrue(step.content.contains(provider.displayName), step.content)
        }
    }

    func testSearchWebRequiresQuery() async {
        let wired = AgentTools(knowledge: knowledge, webSearch: client(returning: exaSSESample))
        do {
            _ = try await wired.conversationToolbox().run(call(AgentToolName.searchWeb, [:]))
            XCTFail("缺 query 应当报错")
        } catch {
            XCTAssertEqual((error as? AgentToolError)?.message, "缺少 query")
        }
    }
}

// MARK: - 设置

final class WebSearchSettingsTests: XCTestCase {

    private var suite: String!
    private var defaults: UserDefaults!

    override func setUp() {
        suite = "silvics-websearch-settings-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        defaults = nil
        suite = nil
    }

    func testDefaults() {
        let settings = WebSearchSettings()
        XCTAssertTrue(settings.enabled)
        XCTAssertEqual(settings.maxResults, 5)
        XCTAssertEqual(settings.timeoutSeconds, 20)
        XCTAssertEqual(WebSearchSettings.load(from: defaults), settings, "没写过就读默认")
    }

    func testRepairedClampsOutOfRangeValues() {
        XCTAssertEqual(WebSearchSettings(maxResults: 0, timeoutSeconds: 1).repaired().maxResults, 1)
        XCTAssertEqual(WebSearchSettings(maxResults: 99, timeoutSeconds: 600).repaired().maxResults, 10)
        XCTAssertEqual(WebSearchSettings(maxResults: 99, timeoutSeconds: 600).repaired().timeoutSeconds, 60)
        XCTAssertEqual(WebSearchSettings(maxResults: 3, timeoutSeconds: 5).repaired().timeoutSeconds, 5)
        XCTAssertEqual(WebSearchSettings(maxResults: -5, timeoutSeconds: 0).repaired().maxResults, 1)
    }

    func testSaveLoadRoundTrip() {
        var settings = WebSearchSettings(enabled: false, maxResults: 8, timeoutSeconds: 30)
        settings.save(to: defaults)
        XCTAssertEqual(WebSearchSettings.load(from: defaults), settings)
    }

    func testLoadRepairsHandEditedData() throws {
        let broken = WebSearchSettings(enabled: true, maxResults: 42, timeoutSeconds: 500)
        defaults.set(try JSONEncoder().encode(broken), forKey: WebSearchSettings.defaultsKey)
        let loaded = WebSearchSettings.load(from: defaults)
        XCTAssertEqual(loaded.maxResults, 10)
        XCTAssertEqual(loaded.timeoutSeconds, 60)
    }

    func testLoadFallsBackWhenDataIsGarbage() {
        defaults.set(Data("not json".utf8), forKey: WebSearchSettings.defaultsKey)
        XCTAssertEqual(WebSearchSettings.load(from: defaults), WebSearchSettings())
    }

    func testClearRemovesTheKey() {
        WebSearchSettings(maxResults: 7).save(to: defaults)
        WebSearchSettings.clear(from: defaults)
        XCTAssertNil(defaults.data(forKey: WebSearchSettings.defaultsKey))
    }
}
