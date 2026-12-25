import XCTest
@testable import Silvics

/// 真实 WKWebView 渲染 + 本机回环 HTTP 服务器：动态内容、离线快照、超时取消清理、隔离视图。
///
/// 全部打 127.0.0.1，不出公网。
@MainActor
final class ClipSnapshotCaptureTests: XCTestCase {

    private var servers: [LocalHTTPServer] = []

    override func tearDown() {
        for server in servers { server.stop() }
        servers.removeAll()
        super.tearDown()
    }

    private func startServer(_ routes: [String: LocalHTTPServer.Route]) async throws -> LocalHTTPServer {
        let server = LocalHTTPServer(routes: routes)
        try await server.start()
        servers.append(server)
        return server
    }

    // MARK: - 真实渲染

    func testCaptureRendersDynamicContentAndReportsFinalURL() async throws {
        let page = """
        <!DOCTYPE html><html><head><meta charset="utf-8"><title>动态页</title></head>
        <body><article><h1>标题一</h1><p id="static">静态正文段落。</p><div id="root"></div></article>
        <script>
        setTimeout(function () {
          var p = document.createElement('p');
          p.id = 'late';
          p.textContent = '动态内容已经出现';
          document.getElementById('root').appendChild(p);
        }, 150);
        </script></body></html>
        """
        let server = try await startServer([
            "/page": .html(page),
            "/start": .redirect(to: "/page")
        ])

        let outcome = try await ClipWebCapture.capture(
            url: server.url("/start"), timeout: 15, downloadImages: false, preserveFonts: false
        )

        XCTAssertEqual(outcome.finalURL, server.url("/page"), "重定向后的最终地址")
        XCTAssertTrue(outcome.renderedHTML.contains("静态正文段落"), "静态正文在")
        XCTAssertTrue(outcome.renderedHTML.contains("动态内容已经出现"), "等到了脚本后写入的动态内容")
        XCTAssertTrue(outcome.snapshotHTML.contains("动态内容已经出现"), "快照也包含动态内容")
        XCTAssertTrue(outcome.snapshotHTML.contains("静态正文段落"))
        XCTAssertFalse(outcome.renderedHTML.lowercased().contains("<script"), "渲染后的 HTML 已清掉 script")
        XCTAssertFalse(outcome.snapshotHTML.lowercased().contains("<script"))
        XCTAssertTrue(outcome.snapshotHTML.contains("Content-Security-Policy"), "快照封了离线 CSP")
        XCTAssertTrue(outcome.snapshotHTML.contains("default-src 'none'"))
    }

    func testCaptureInlinesLocalResourcesIntoOfflineSnapshot() async throws {
        let png = ClipSnapshotHTMLTests.pngBase64
        let page = """
        <!DOCTYPE html><html><head><meta charset="utf-8"><title>图文页</title>
        <link rel="stylesheet" href="/style.css">
        <style>.hero{background-image:url('/bg.png')}</style>
        </head><body>
        <article><h1>图文混排</h1><p>正文段落。</p>
        <img src="/pic.png" alt="插图">
        <div class="hero" style="background-image:url('/pic.png')">图前文字</div>
        </article></body></html>
        """
        let server = try await startServer([
            "/article": .html(page),
            "/style.css": .css("body{color:#123456} .cover{background:url(\"/bg.png\")}"),
            "/pic.png": .bytes(ClipSnapshotHTMLTests.pngData, contentType: "image/png"),
            "/bg.png": .bytes(ClipSnapshotHTMLTests.pngData, contentType: "image/png")
        ])

        let outcome = try await ClipWebCapture.capture(
            url: server.url("/article"), timeout: 15, downloadImages: true, preserveFonts: false
        )

        XCTAssertEqual(outcome.finalURL, server.url("/article"))
        XCTAssertFalse(outcome.snapshotHTML.contains("<link"), "样式表链接变成内联 style")
        XCTAssertTrue(outcome.snapshotHTML.contains("#123456"), "外部样式表内容进快照")
        XCTAssertTrue(outcome.snapshotHTML.contains("data:image/png;base64,"), "图片内联成 data:")
        if let range = outcome.snapshotHTML.range(of: server.baseURL) {
            let snippet = String(outcome.snapshotHTML[range.lowerBound...].prefix(120))
            XCTFail("快照里不再留任何本机回环地址（全内联），还剩：\(snippet)")
        }
        XCTAssertFalse(outcome.snapshotHTML.contains("url('/bg.png')"), "style 块里的图片也要内联")
        XCTAssertTrue(outcome.missingResources.isEmpty, "资源都在，不该报缺")
        XCTAssertGreaterThanOrEqual(outcome.inlinedResources, 3)
        XCTAssertTrue(outcome.snapshotHTML.contains(png), "内联的图就是原图字节")

        // 供抽取正文的那份保留地址、不内联资源，也不含执行内容。
        XCTAssertTrue(outcome.renderedHTML.contains("\(server.baseURL)/pic.png"), "渲染 HTML 里地址已绝对化")
        XCTAssertFalse(outcome.renderedHTML.contains("data:image/png;base64,"), "渲染 HTML 不做资源内联")
        XCTAssertTrue(outcome.renderedHTML.contains("图文混排"))
    }

    func testCaptureRemovesScriptsFormsAndSensitiveValues() async throws {
        let page = """
        <!DOCTYPE html><html><head><meta charset="utf-8"><title>表单页</title></head><body>
        <form action="/submit" method="post">
        <input type="password" name="pw" value="secret-value">
        <input type="text" name="email" value="me@example.test">
        <input type="hidden" name="csrf" value="csrf-token-9">
        <textarea name="bio">隐私草稿</textarea>
        <button onclick="leak()">提交</button>
        </form>
        <iframe src="/frame.html"></iframe>
        <a href="javascript:alert(1)" id="jslink">危险链接</a>
        <p id="marker">正文段落。</p>
        <script>
          document.title = '脚本改的标题';
          var p = document.createElement('p');
          p.id = 'injected';
          p.textContent = '脚本注入的段落';
          document.body.appendChild(p);
        </script>
        </body></html>
        """
        let server = try await startServer([
            "/form": .html(page),
            "/frame.html": .html("<html><body><p>内嵌框架内容</p></body></html>")
        ])

        let outcome = try await ClipWebCapture.capture(
            url: server.url("/form"), timeout: 15, downloadImages: false, preserveFonts: false
        )

        XCTAssertTrue(outcome.renderedHTML.contains("脚本注入的段落"), "渲染阶段允许页面脚本跑出动态内容")
        XCTAssertFalse(outcome.renderedHTML.lowercased().contains("<script"), "供抽取的 HTML 不能带 script")
        XCTAssertFalse(outcome.snapshotHTML.lowercased().contains("<script"), "快照不能带 script")
        XCTAssertFalse(outcome.snapshotHTML.contains("secret-value"), "密码框的值要清")
        XCTAssertFalse(outcome.snapshotHTML.contains("me@example.test"), "邮箱输入值要清")
        XCTAssertFalse(outcome.snapshotHTML.contains("csrf-token-9"), "隐藏域整条丢掉")
        XCTAssertFalse(outcome.snapshotHTML.contains("隐私草稿"), "文本域内容要清")
        XCTAssertFalse(outcome.snapshotHTML.contains("onclick"), "事件处理属性要去掉")
        XCTAssertFalse(outcome.snapshotHTML.lowercased().contains("javascript:"), "javascript: 链接要去掉")
        XCTAssertFalse(outcome.snapshotHTML.lowercased().contains("<iframe"), "内嵌框架要去掉")
        XCTAssertTrue(outcome.snapshotHTML.contains("脚本注入的段落"), "渲染出的正文保留")
        XCTAssertTrue(outcome.snapshotHTML.contains("正文段落"), "原文正文保留")
    }

    func testFontsAreOnlyInlinedWhenPreserveFontsIsOn() async throws {
        let page = """
        <!DOCTYPE html><html><head><meta charset="utf-8"><title>字体页</title>
        <style>@font-face{font-family:SnapFont;src:url("/f.woff2") format("woff2")}
        body{font-family:SnapFont, "PingFang SC", sans-serif;color:#222}</style>
        </head><body><p>字体测试正文。</p></body></html>
        """
        let server = try await startServer([
            "/fontpage": .html(page),
            "/f.woff2": .bytes(Data("wOF2-fake-font-data".utf8), contentType: "font/woff2")
        ])

        let withFonts = try await ClipWebCapture.capture(
            url: server.url("/fontpage"), timeout: 15, downloadImages: false, preserveFonts: true
        )
        XCTAssertTrue(withFonts.snapshotHTML.contains("data:font/woff2;base64,"), "开启保留字体时字体内联")
        XCTAssertTrue(withFonts.snapshotHTML.contains("color:#222"), "样式照旧保留")

        let withoutFonts = try await ClipWebCapture.capture(
            url: server.url("/fontpage"), timeout: 15, downloadImages: false, preserveFonts: false
        )
        XCTAssertFalse(withoutFonts.snapshotHTML.contains("data:font/woff2"), "关闭时不内联字体")
        XCTAssertTrue(withoutFonts.snapshotHTML.contains("PingFang SC"), "字体声明保留，回退到系统字体（降级）")
    }

    // MARK: - 失败、超时、取消

    func testTimeoutThrowsAndCleansUpForNextCapture() async throws {
        let server = try await startServer([
            "/stall": .init(stalls: true),
            "/page": .html("<!DOCTYPE html><html><body><p>活着的页面</p></body></html>")
        ])

        let started = Date()
        do {
            _ = try await ClipWebCapture.capture(
                url: server.url("/stall"), timeout: 1, downloadImages: false, preserveFonts: false
            )
            XCTFail("卡住的页面应超时")
        } catch let error as ClipWebCaptureError {
            XCTAssertEqual(error, .timedOut, "超时要报 timedOut")
        }
        let elapsed = Date().timeIntervalSince(started)
        XCTAssertLessThan(elapsed, 5, "超时应在 1 秒左右生效，不能一直挂着")

        // 超时清理后，同一进程里的下一次渲染照常可用。
        let after = try await ClipWebCapture.capture(
            url: server.url("/page"), timeout: 10, downloadImages: false, preserveFonts: false
        )
        XCTAssertTrue(after.snapshotHTML.contains("活着的页面"), "超时清理后下一次捕获正常")
    }

    func testUnreachableHostFails() async throws {
        let url = URL(string: "http://127.0.0.1:1/none")!
        do {
            _ = try await ClipWebCapture.capture(url: url, timeout: 3, downloadImages: false, preserveFonts: false)
            XCTFail("连不上的端口应失败")
        } catch let error as ClipWebCaptureError {
            switch error {
            case .loadFailed, .timedOut: break
            default: XCTFail("意外错误：\(error)")
            }
        }
    }

    func testCaptureRejectsNonHTTPSchemes() async {
        for raw in ["file:///etc/hosts", "ftp://example.test/a", "javascript:alert(1)"] {
            guard let url = URL(string: raw) else { continue }
            do {
                _ = try await ClipWebCapture.capture(url: url, timeout: 5, downloadImages: false, preserveFonts: false)
                XCTFail("\(raw) 不该被接受")
            } catch let error as ClipWebCaptureError {
                guard case .blockedScheme = error else {
                    XCTFail("\(raw) 应报 blockedScheme，实际 \(error)")
                    continue
                }
            } catch {
                XCTFail("\(raw) 意外错误：\(error)")
            }
        }
    }

    func testTaskCancellationStopsCaptureAndAllowsLaterCapture() async throws {
        let server = try await startServer([
            "/stall": .init(stalls: true),
            "/page": .html("<!DOCTYPE html><html><body><p>取消之后还能用</p></body></html>")
        ])
        let task = Task { @MainActor in
            try await ClipWebCapture.capture(
                url: server.url("/stall"), timeout: 30, downloadImages: false, preserveFonts: false
            )
        }
        try await Task.sleep(nanoseconds: 400_000_000)
        let cancelAt = Date()
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("取消应抛错")
        } catch is CancellationError {
            // 预期
        } catch let error as ClipWebCaptureError {
            XCTAssertEqual(error, .cancelled, "取消要么 CancellationError，要么 cancelled")
        }
        XCTAssertLessThan(Date().timeIntervalSince(cancelAt), 3, "取消要立刻生效")

        let after = try await ClipWebCapture.capture(
            url: server.url("/page"), timeout: 10, downloadImages: false, preserveFonts: false
        )
        XCTAssertTrue(after.snapshotHTML.contains("取消之后还能用"), "取消清理后下一次捕获正常")
    }

    // MARK: - 隔离快照视图

    func testSnapshotViewBlocksScriptsNetworkPopupsAndNavigation() async throws {
        let ruleList = await ClipSnapshotIsolation.remoteBlockRuleList()
        let ruleError = ClipSnapshotIsolation.lastError ?? "未知"
        XCTAssertNotNil(ruleList, "出网拦截规则要能编译出来：\(ruleError)")

        let server = try await startServer([
            "/x.css": .css("body{color:red}"),
            "/track.png": .bytes(ClipSnapshotHTMLTests.pngData, contentType: "image/png"),
            "/frame.html": .html("<html><body><p>内嵌框架</p></body></html>"),
            "/next": .html("<html><head><title>不该打开</title></head><body><p>下一页</p></body></html>"),
            "/popup": .html("<html><body><p>弹窗</p></body></html>"),
            "/script.png": .bytes(ClipSnapshotHTMLTests.pngData, contentType: "image/png")
        ])
        let base = server.baseURL
        let untrusted = """
        <!DOCTYPE html><html><head><title>快照标题</title>
        <link rel="stylesheet" href="\(base)/x.css">
        <meta http-equiv="refresh" content="0;url=\(base)/next">
        </head><body>
        <p id="body-text">离线快照正文</p>
        <img src="\(base)/track.png" alt="跟踪图">
        <iframe src="\(base)/frame.html"></iframe>
        <a id="link" href="\(base)/next">下一页</a>
        <script>
          document.title = '脚本改写的标题';
          var img = new Image(); img.src = '\(base)/script.png';
          try { window.open('\(base)/popup'); } catch (e) {}
        </script>
        </body></html>
        """

        guard let view = await ClipSnapshotWebView.make() else {
            return XCTFail("拿不到拦截规则，快照视图不该放行")
        }
        defer { view.tearDown() }
        view.frame = CGRect(x: 0, y: 0, width: 900, height: 600)
        view.show(untrusted)

        // 系统读到的文档标题说明 DOM 已解析；禁脚本时页面脚本改不了它。
        let deadline = Date().addingTimeInterval(6)
        while Date() < deadline, view.title != "快照标题" {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(view.title, "快照标题", "快照能显示，且禁脚本：页面脚本不能改标题")

        // 再给潜在的图片 / 样式 / 弹窗请求一点时间。
        try await Task.sleep(nanoseconds: 800_000_000)
        let forbidden = ["/x.css", "/track.png", "/frame.html", "/next", "/popup", "/script.png"]
        let leaked = server.requests.filter { forbidden.contains($0) }
        XCTAssertEqual(leaked, [], "隔离视图不该发出任何网络请求（样式、图片、框架、脚本、弹窗都拦截）")

        // 导航被拦：直接让视图加载一个远程地址也不行。
        view.load(URLRequest(url: server.url("/next")))
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(server.requestCount("/next"), 0, "导航要被取消，请求都发不出去")
        XCTAssertNotEqual(view.url?.absoluteString, server.url("/next").absoluteString)

        // 宿主自己发起的第二次快照载入仍可用，不是一刀切废掉视图。
        view.show("<html><head><title>第二份快照</title></head><body><p>第二份</p></body></html>")
        let secondDeadline = Date().addingTimeInterval(6)
        while Date() < secondDeadline, view.title != "第二份快照" {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(view.title, "第二份快照", "宿主仍能替换快照内容")
    }

    // MARK: - 隔离规则拿不到时的可见提示与重试

    @MainActor
    private final class PhaseRecorder {
        private(set) var phases: [ClipSnapshotPhase] = []
        func record(_ phase: ClipSnapshotPhase) { phases.append(phase) }
    }

    private func waitForPhase(
        _ recorder: PhaseRecorder,
        timeout: TimeInterval = 5,
        matches: (ClipSnapshotPhase) -> Bool
    ) async -> ClipSnapshotPhase? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let found = recorder.phases.last(where: matches) { return found }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return recorder.phases.last(where: matches)
    }

    func testSnapshotViewReportsUnavailableWhenIsolationRulesFail() async throws {
        let recorder = PhaseRecorder()
        let coordinator = ClipSnapshotView.Coordinator(
            onPhase: { recorder.record($0) },
            makeWebView: { nil }
        )
        let container = NSView(frame: CGRect(x: 0, y: 0, width: 600, height: 400))
        coordinator.attach(to: container, html: "<p>不可信快照</p>")

        let phase = await waitForPhase(recorder) {
            if case .unavailable = $0 { return true }
            return false
        }
        guard case .unavailable(let reason)? = phase else {
            return XCTFail("隔离规则失败时要报告 unavailable，实际阶段：\(recorder.phases)")
        }
        XCTAssertFalse(reason.isEmpty, "要给用户一句可见原因")
        XCTAssertTrue(reason.contains("隔离"), "原因要说明是隔离规则没就绪：\(reason)")
        XCTAssertTrue(container.subviews.isEmpty, "失败时不能创建 / 挂上任何可加载的视图")
        XCTAssertFalse(coordinator.hasWebView, "失败时不持有视图，保持禁访")
        coordinator.detach()
    }

    func testSnapshotViewRetryBuildsAfterIsolationRecovers() async throws {
        let recorder = PhaseRecorder()
        let box = RetryBox()
        let coordinator = ClipSnapshotView.Coordinator(
            onPhase: { recorder.record($0) },
            makeWebView: {
                if box.shouldFail {
                    box.shouldFail = false
                    return nil
                }
                return await ClipSnapshotWebView.make()
            }
        )
        let container = NSView(frame: CGRect(x: 0, y: 0, width: 600, height: 400))
        coordinator.attach(to: container, html: "<html><head><title>首份</title></head><body><p>首份</p></body></html>")
        let failure = await waitForPhase(recorder) {
            if case .unavailable = $0 { return true }
            return false
        }
        XCTAssertNotNil(failure, "第一次失败要报 unavailable")
        XCTAssertFalse(coordinator.hasWebView)

        // 用户点「重试」：attempt 变化驱动重建。
        coordinator.update(html: "<html><head><title>首份</title></head><body><p>首份</p></body></html>", attempt: 1)
        let ready = await waitForPhase(recorder) { $0 == .ready }
        XCTAssertEqual(ready, .ready, "重试成功后回到 ready")
        XCTAssertTrue(coordinator.hasWebView, "重试成功后才挂视图")
        XCTAssertEqual(container.subviews.count, 1, "容器里只有一份视图")
        guard let view = container.subviews.first as? ClipSnapshotWebView else {
            return XCTFail("容器里应是隔离快照视图")
        }
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline, view.title != "首份" {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(view.title, "首份", "重试后快照真的显示了")
        coordinator.detach()
    }

    func testStaleSnapshotTaskCannotOverrideNewerState() async throws {
        let recorder = PhaseRecorder()
        let counter = CallCounter()
        let coordinator = ClipSnapshotView.Coordinator(
            onPhase: { recorder.record($0) },
            makeWebView: {
                counter.count += 1
                if counter.count == 1 {
                    // 第一份慢：等到它回来时，HTML 已经换过两次了。
                    try? await Task.sleep(nanoseconds: 350_000_000)
                }
                return await ClipSnapshotWebView.make()
            }
        )
        let container = NSView(frame: CGRect(x: 0, y: 0, width: 600, height: 400))
        let first = "<html><head><title>旧快照</title></head><body><p>旧</p></body></html>"
        let second = "<html><head><title>新快照</title></head><body><p>新</p></body></html>"
        coordinator.attach(to: container, html: first)
        coordinator.update(html: first, attempt: 0) // 同参不重建
        coordinator.update(html: second, attempt: 0)

        let ready = await waitForPhase(recorder) { $0 == .ready }
        XCTAssertEqual(ready, .ready)
        try await Task.sleep(nanoseconds: 600_000_000)
        XCTAssertEqual(container.subviews.count, 1, "旧任务回来也不许再挂一份视图")
        let unavailable = recorder.phases.contains { phase in
            if case .unavailable = phase { return true }
            return false
        }
        XCTAssertFalse(unavailable, "没有任何任务失败，状态里不该出现 unavailable")
        XCTAssertEqual(recorder.phases.last, .ready, "最终状态是 ready")
        XCTAssertEqual(
            recorder.phases.filter { $0 == .ready }.count, 1,
            "旧任务不许再发一次 ready 盖掉新状态"
        )
        guard let view = container.subviews.first as? ClipSnapshotWebView else {
            return XCTFail("应挂着新的隔离快照视图")
        }
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline, view.title != "新快照" {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(view.title, "新快照", "最终显示的是最新那份快照")
        coordinator.detach()
    }

    @MainActor
    private final class RetryBox {
        var shouldFail = true
    }

    @MainActor
    private final class CallCounter {
        var count = 0
    }
}
