import Foundation
import XCTest
@testable import Silvics

// MARK: - 设置页与 AppState 接线（issue #99 第 2 期）

/// `AppState` 的网页检索接线：设置落盘、工具表开关、默认条数注入、设置页探测。
///
/// 全部零网络：探测走 `webSearchTransport` 注入的假传输。
/// `UserDefaults` 全换成独立 suite（`AppState` 属性初始化就会 `load()` 一次，
/// 所以要在建 `AppState` 之前换好），不碰真实偏好。
@MainActor
final class WebSearchAppStateTests: XCTestCase {

    private var suite = ""
    private var defaults: UserDefaults!
    private var previousDefaults: UserDefaults!
    private var vault: TempVault!
    private var db: AppDatabase!
    private var repo: GRDBNoteRepository!
    private var app: AppState!

    override func setUpWithError() throws {
        suite = "silvics-websearch-app-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        previousDefaults = WebSearchSettings.defaults
        WebSearchSettings.defaults = defaults

        vault = TempVault("web-search-app")
        db = try AppDatabase.makeInMemory()
        repo = vault.repo(db)
        app = AppState(repo: repo)
    }

    override func tearDown() {
        app = nil
        repo = nil
        db = nil
        vault = nil
        WebSearchSettings.defaults = previousDefaults
        defaults.removePersistentDomain(forName: suite)
        defaults = nil
        previousDefaults = nil
    }

    // MARK: - 假通道

    /// n 条结果的 Exa 基础检索响应（SSE，正文里的换行按 JSON 转义）。
    private func exaSSE(resultCount: Int) -> String {
        let blocks: [String] = (0..<resultCount).map { index in
            let number = index + 1
            return """
            Title: 结果 \(number)
            URL: https://example.com/\(number)
            Highlights:
            第 \(number) 条的摘要。
            """
        }
        let text = blocks.joined(separator: "\n\n---\n\n")
        let escaped = text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\n", with: "\\n")
        return #"data: {"result":{"content":[{"type":"text","text":"\#(escaped)"}]}}"# + "\n"
    }

    private func responder(_ body: String) -> WebSearchClient.Transport {
        { request in
            let http = HTTPURLResponse(
                url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil
            )!
            return (Data(body.utf8), http)
        }
    }

    private func toolCall(_ name: String, _ arguments: [String: Any]) throws -> AgentToolCall {
        let data = try JSONSerialization.data(withJSONObject: arguments)
        return AgentToolCall(id: "c1", name: name, argumentsJSON: String(decoding: data, as: UTF8.self))
    }

    // MARK: - 设置落盘

    func testUpdateWebSearchSettingsSavesAndReadsBack() {
        let settings = WebSearchSettings(enabled: false, maxResults: 8, timeoutSeconds: 30)

        app.updateWebSearchSettings(settings)

        XCTAssertEqual(app.webSearchSettings, settings)
        XCTAssertEqual(WebSearchSettings.load(from: defaults), settings, "改完必须立即写 UserDefaults")
        XCTAssertEqual(WebSearchSettings.load(), settings, "下次启动读回同一份")
    }

    /// 手改过 UserDefaults 也不能把检索弄坏：先 `repaired()` 再落盘。
    func testUpdateWebSearchSettingsRepairsBeforeSaving() {
        app.updateWebSearchSettings(WebSearchSettings(enabled: true, maxResults: 42, timeoutSeconds: 1))

        XCTAssertEqual(app.webSearchSettings.maxResults, WebSearchSettings.allowedMaxResults.upperBound)
        XCTAssertEqual(app.webSearchSettings.timeoutSeconds, WebSearchSettings.allowedTimeoutSeconds.lowerBound)
        XCTAssertEqual(WebSearchSettings.load(from: defaults).maxResults, 10)
        XCTAssertEqual(WebSearchSettings.load(from: defaults).timeoutSeconds, 5)
    }

    // MARK: - 工具表

    func testSearchWebIsInToolboxOnlyWhenEnabled() {
        app.updateWebSearchSettings(WebSearchSettings(enabled: false))
        XCTAssertFalse(
            app.conversationToolbox().names.contains(AgentToolName.searchWeb),
            "关掉后模型看不到这条通道"
        )

        app.updateWebSearchSettings(WebSearchSettings(enabled: true))
        XCTAssertTrue(app.conversationToolbox().names.contains(AgentToolName.searchWeb))
    }

    /// 模型没给 `numResults` 时按设置里的条数取，说明里给模型看的默认值也跟着变。
    func testToolDefaultResultCountFollowsSettings() async throws {
        app.updateWebSearchSettings(WebSearchSettings(enabled: true, maxResults: 3))
        app.webSearchTransport = responder(exaSSE(resultCount: 5))
        let toolbox = app.conversationToolbox()

        let definition = try XCTUnwrap(
            toolbox.definitions.first { $0.name == AgentToolName.searchWeb }
        )
        let schema = try XCTUnwrap(definition.parametersSchema.rawValue as? [String: Any])
        let properties = try XCTUnwrap(schema["properties"] as? [String: [String: Any]])
        XCTAssertEqual(
            properties["numResults"]?["description"] as? String,
            "返回条数，1-10，默认 3",
            "说明里的默认条数要与设置一致"
        )

        let result = try await toolbox.run(toolCall(AgentToolName.searchWeb, ["query": "笔记"]))
        XCTAssertFalse(result.isError, result.content)
        XCTAssertTrue(result.content.contains("https://example.com/3"), result.content)
        XCTAssertFalse(result.content.contains("https://example.com/4"), "要按设置裁到 3 条")

        app.webSearchTransport = responder(exaSSE(resultCount: 2))
        let capped = try await toolbox.run(toolCall(
            AgentToolName.searchWeb, ["query": "笔记", "numResults": 2]
        ))
        XCTAssertTrue(capped.content.contains("https://example.com/2"), capped.content)
        XCTAssertFalse(capped.content.contains("https://example.com/3"), "模型显式给条数时听模型的")
    }

    // MARK: - 设置页探测

    func testProbeWebSearchWritesSuccess() async {
        app.updateWebSearchSettings(WebSearchSettings(enabled: true, maxResults: 3))
        app.webSearchTransport = responder(exaSSE(resultCount: 5))

        await app.probeWebSearch()

        guard case .success(let provider, let results) = app.webSearchProbe else {
            return XCTFail("成功路径要写 success，实际 \(app.webSearchProbe)")
        }
        XCTAssertEqual(provider, .exaMCP)
        XCTAssertEqual(results.count, 3, "按设置条数裁")
        XCTAssertEqual(results.first?.title, "结果 1")
    }

    func testProbeWebSearchListsEveryProviderFailure() async {
        app.webSearchTransport = { _ in throw URLError(.notConnectedToInternet) }

        await app.probeWebSearch()

        guard case .failure(let failures) = app.webSearchProbe else {
            return XCTFail("三条通道都不通要写 failure，实际 \(app.webSearchProbe)")
        }
        XCTAssertEqual(failures.map(\.provider), WebSearchProvider.allCases, "按降级顺序逐条列")
        XCTAssertEqual(failures.count, 3)
        XCTAssertTrue(failures.allSatisfy { !$0.reason.isEmpty }, "每条都要带原因")
    }

    /// 探测发的是固定查询词，条数取设置里的值。
    func testProbeSendsFixedQueryWithSettingsCount() async {
        app.updateWebSearchSettings(WebSearchSettings(enabled: true, maxResults: 8))
        var sentQuery: String?
        var sentCount: Int?
        let body = exaSSE(resultCount: 1)
        app.webSearchTransport = { request in
            if let raw = request.httpBody,
               let object = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
               let params = object["params"] as? [String: Any],
               let arguments = params["arguments"] as? [String: Any] {
                sentQuery = arguments["query"] as? String
                sentCount = arguments["numResults"] as? Int
            }
            let http = HTTPURLResponse(
                url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil
            )!
            return (Data(body.utf8), http)
        }

        await app.probeWebSearch()

        XCTAssertEqual(sentQuery, AppState.webSearchProbeQuery)
        XCTAssertEqual(sentQuery, "macOS 笔记应用")
        XCTAssertEqual(sentCount, 8, "探测请求也要按设置的条数")
    }
}
