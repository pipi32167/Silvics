import XCTest
@testable import Silvics

/// 剪藏快照的纯字符串部分：清洗、CSS 引用、资源内联、封口 CSP。不碰 WebKit，不联网。
final class ClipSnapshotHTMLTests: XCTestCase {

    /// 一张 1×1 的 PNG。
    static let pngBase64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
    static var pngData: Data { Data(base64Encoded: pngBase64)! }

    /// 不出网的资源桩。`responses` 里没有的地址一律当作拿不到。
    final class StubFetcher: ClipSnapshotResourceFetching, @unchecked Sendable {
        struct Response {
            var data: Data
            var mimeType: String
        }

        private let responses: [String: Response]
        private let lock = NSLock()
        private var seen: [String] = []

        init(_ responses: [String: Response]) {
            self.responses = responses
        }

        func fetch(_ url: URL, maxBytes: Int, timeout: TimeInterval) async -> ClipSnapshotResource? {
            let key = url.absoluteString
            lock.withLock { seen.append(key) }
            guard let response = responses[key], response.data.count <= maxBytes else { return nil }
            return ClipSnapshotResource(data: response.data, mimeType: response.mimeType)
        }

        var requested: [String] {
            lock.lock()
            defer { lock.unlock() }
            return seen
        }
    }

    private func pngFetcher(_ extra: [String: StubFetcher.Response] = [:]) -> StubFetcher {
        var map: [String: StubFetcher.Response] = [
            "https://example.test/a.png": .init(data: Self.pngData, mimeType: "image/png"),
            "https://example.test/b.png": .init(data: Self.pngData, mimeType: "image/png"),
            "https://example.test/c.png": .init(data: Self.pngData, mimeType: "image/png"),
            "https://example.test/y.png": .init(data: Self.pngData, mimeType: "image/png")
        ]
        for (key, value) in extra { map[key] = value }
        return StubFetcher(map)
    }

    // MARK: - 清洗

    func testSanitizeRemovesActiveContent() {
        let html = """
        <html><head>
        <meta http-equiv="refresh" content="0;url=https://evil.test/">
        <meta http-equiv="Content-Security-Policy" content="default-src *">
        <link rel="preload" href="https://example.test/pre.js">
        <link rel="stylesheet" href="https://example.test/s.css">
        <style>.hero::after{content:"<b>"}</style>
        </head><body onload="alert(1)">
        <script>window.evil = true</script>
        <noscript>请打开 JavaScript</noscript>
        <iframe src="https://evil.test/frame" srcdoc="<script>1</script>"></iframe>
        <object data="https://evil.test/x.swf"></object>
        <embed src="https://evil.test/y.swf">
        <p onclick="steal()" onmouseover='steal()'>正文段落</p>
        <a href="javascript:alert(1)" ping="https://evil.test/ping" target="_blank">链接</a>
        <a href="https://example.test/next">正常链接</a>
        <img src="https://example.test/a.png" onerror="steal()" alt="图">
        <video src="https://example.test/v.mp4" autoplay poster="https://example.test/a.png"></video>
        </body></html>
        """
        let clean = ClipSnapshotHTML.sanitize(html)
        XCTAssertFalse(clean.lowercased().contains("<script"), "script 标签要整段去掉")
        XCTAssertFalse(clean.contains("window.evil"), "script 内容不能留")
        XCTAssertFalse(clean.lowercased().contains("<noscript"), "noscript 去掉")
        XCTAssertFalse(clean.lowercased().contains("<iframe"), "iframe 去掉")
        XCTAssertFalse(clean.lowercased().contains("<object"), "object 去掉")
        XCTAssertFalse(clean.lowercased().contains("<embed"), "embed 去掉")
        XCTAssertFalse(clean.contains("http-equiv"), "页面自带的 meta http-equiv 要去掉")
        XCTAssertFalse(clean.contains("rel=\"preload\""), "preload 链接去掉")
        XCTAssertFalse(clean.contains("onload"), "onload 去掉")
        XCTAssertFalse(clean.contains("onclick"), "onclick 去掉")
        XCTAssertFalse(clean.contains("onerror"), "onerror 去掉")
        XCTAssertFalse(clean.contains("onmouseover"), "onmouseover 去掉")
        XCTAssertFalse(clean.lowercased().contains("javascript:"), "javascript: 地址去掉")
        XCTAssertFalse(clean.contains("ping="), "ping 去掉")
        XCTAssertFalse(clean.contains("target="), "target 去掉")
        XCTAssertFalse(clean.contains("autoplay"), "autoplay 去掉")
        XCTAssertFalse(clean.contains("srcdoc"), "srcdoc 去掉")
        XCTAssertTrue(clean.contains("正文段落"), "正文要留")
        XCTAssertTrue(clean.contains("正常链接"), "正常链接要留")
        XCTAssertTrue(clean.contains("href=\"https://example.test/next\""), "http 地址保留")
        XCTAssertTrue(clean.contains("rel=\"stylesheet\""), "样式表链接要留")
        XCTAssertTrue(clean.contains(".hero::after{content:\"<b>\"}"), "样式内容里的尖括号不能被当成标签改掉")
        XCTAssertTrue(clean.contains("alt=\"图\""), "图片要留")
    }

    func testSanitizeClearsSensitiveFormValues() {
        let html = """
        <form action="https://evil.test/post" method="post" target="_blank">
        <input type="hidden" name="csrf" value="token-123">
        <input type="text" name="email" value="me@example.test" autofocus>
        <input type="password" name="pw" value="hunter2" value2="keep">
        <input type="checkbox" name="remember" checked>
        <select name="city"><option value="bj" selected>北京</option><option value="sh">上海</option></select>
        <textarea name="bio" rows="4">我的隐私内容</textarea>
        <button formaction="javascript:alert(1)" type="submit">提交</button>
        </form>
        """
        let clean = ClipSnapshotHTML.sanitize(html)
        XCTAssertFalse(clean.contains("token-123"), "隐藏域整条丢掉")
        XCTAssertFalse(clean.contains("type=\"hidden\""), "隐藏域整条丢掉")
        XCTAssertFalse(clean.contains("me@example.test"), "输入框的 value 要清")
        XCTAssertFalse(clean.contains("hunter2"), "密码框的值要清")
        XCTAssertFalse(clean.contains("value=\"me@example.test\""), "文本输入框不再带值")
        XCTAssertFalse(clean.contains("checked"), "勾选状态要清")
        XCTAssertFalse(clean.contains("selected"), "下拉选中状态要清")
        XCTAssertFalse(clean.contains("我的隐私内容"), "文本域内容要清")
        XCTAssertFalse(clean.contains("action="), "表单提交地址去掉")
        XCTAssertFalse(clean.contains("method="), "表单方法去掉")
        XCTAssertFalse(clean.contains("formaction"), "按钮的提交地址去掉")
        XCTAssertFalse(clean.contains("autofocus"), "autofocus 去掉")
        XCTAssertTrue(clean.contains("<form>"), "表单本身留作版面")
        XCTAssertTrue(clean.contains("北京"), "选项文字要留")
        XCTAssertTrue(clean.contains("上海"), "选项文字要留")
        XCTAssertTrue(clean.contains("type=\"password\""), "控件类型保留（只是不带值）")
    }

    func testSanitizeDropsObfuscatedScriptSchemes() {
        let html = """
        <a href="java&#115;cript:alert(1)">甲</a>
        <a href="&#106;avascript:alert(1)">乙</a>
        <a href="java&Tab;script:alert(1)">丙</a>
        <a href="data:text/html;base64,PHNjcmlwdD4=">丁</a>
        <img src="data:image/png;base64,\(Self.pngBase64)">
        <a href="https://example.test/ok">戊</a>
        """
        let clean = ClipSnapshotHTML.sanitize(html)
        XCTAssertFalse(clean.lowercased().contains("script:"), "变形脚本协议要去掉")
        XCTAssertFalse(clean.contains("data:text/html"), "data:text/html 要去掉")
        XCTAssertTrue(clean.contains("data:image/png;base64,"), "内联图片的 data: 地址要留")
        XCTAssertTrue(clean.contains("https://example.test/ok"), "正常地址保留")
    }

    // MARK: - 内联

    func testInlinesStylesheetImagesAndFonts() async {
        let css = """
        @font-face{font-family:X;src:url(/f.woff2) format("woff2")}
        body{color:#123456;background:url(/c.png)}
        """
        var extra: [String: StubFetcher.Response] = [
            "https://example.test/s.css": .init(data: Data(css.utf8), mimeType: "text/css"),
            "https://example.test/f.woff2": .init(data: Data("wOF2-font".utf8), mimeType: "font/woff2")
        ]
        extra["https://example.test/c.png"] = .init(data: Self.pngData, mimeType: "image/png")
        let fetcher = pngFetcher(extra)
        let html = """
        <html><head>
        <link rel="stylesheet" href="https://example.test/s.css">
        <style>.inline{background:url(/b.png)}</style>
        </head><body>
        <div style="background-image:url('/a.png')">正文</div>
        <img src="/a.png" alt="甲">
        <img srcset="/a.png 1x, /b.png 2x" src="/a.png" alt="乙">
        </body></html>
        """
        let result = await ClipSnapshotInliner.inline(
            html: html,
            baseURL: URL(string: "https://example.test/page"),
            downloadImages: true,
            preserveFonts: true,
            fetcher: fetcher
        )
        XCTAssertFalse(result.html.contains("<link"), "样式表要变成内联 style")
        XCTAssertTrue(result.html.contains("color:#123456"), "样式表内容要内联")
        XCTAssertFalse(result.html.contains("@font-face{font-family:X;src:url(/f.woff2)"), "字体地址要换成 data:")
        XCTAssertTrue(result.html.contains("data:font/woff2;base64,"), "字体要内联")
        XCTAssertTrue(result.html.contains("data:image/png;base64,"), "图片要内联")
        XCTAssertFalse(result.html.contains("url(/a.png)"), "style 属性里的地址要内联")
        XCTAssertFalse(result.html.contains("url(/c.png)"), "CSS 里的图片要内联")
        XCTAssertFalse(result.html.contains("url(/b.png)"), "style 块里的图片要内联")
        XCTAssertFalse(result.html.contains("srcset="), "src 已是 data: 后不再留远程 srcset")
        XCTAssertTrue(result.html.contains("alt=\"乙\""), "图片其它属性保留")
        XCTAssertEqual(result.missing, [], "都能拿到就不该报缺资源")
        XCTAssertGreaterThanOrEqual(result.inlined, 5)
        XCTAssertTrue(result.html.contains("Content-Security-Policy"), "要封离线 CSP")
        XCTAssertTrue(result.html.contains("default-src 'none'"), "CSP 默认全禁")
        XCTAssertTrue(result.html.contains("charset=\"utf-8\""), "要带字符集")
    }

    func testSkipsImagesAndFontsWhenFlagsOff() async {
        let css = "@font-face{font-family:X;src:url(/f.woff2)}body{background:url(/c.png)}"
        let fetcher = pngFetcher([
            "https://example.test/s.css": .init(data: Data(css.utf8), mimeType: "text/css"),
            "https://example.test/f.woff2": .init(data: Data("wOF2-font".utf8), mimeType: "font/woff2"),
            "https://example.test/c.png": .init(data: Self.pngData, mimeType: "image/png")
        ])
        let html = "<html><head><link rel=\"stylesheet\" href=\"/s.css\"></head><body><img src=\"/a.png\" alt=\"甲\"></body></html>"
        let result = await ClipSnapshotInliner.inline(
            html: html,
            baseURL: URL(string: "https://example.test/page"),
            downloadImages: false,
            preserveFonts: false,
            fetcher: fetcher
        )
        XCTAssertTrue(result.html.contains("<style>"), "样式表本身照旧内联")
        XCTAssertFalse(result.html.contains("data:image/png;base64,"), "关掉图片就不内联图片")
        XCTAssertFalse(result.html.contains("data:font/woff2"), "关掉字体就不内联字体")
        XCTAssertTrue(result.html.contains("src=\"/a.png\""), "没内联的图片保留原地址（降级）")
        XCTAssertFalse(fetcher.requested.contains("https://example.test/a.png"), "关掉图片不该去下图片")
        XCTAssertFalse(fetcher.requested.contains("https://example.test/f.woff2"), "关掉字体不该去下字体")
        XCTAssertFalse(fetcher.requested.contains("https://example.test/c.png"), "关掉图片不该去下 CSS 背景图")
        XCTAssertTrue(fetcher.requested.contains("https://example.test/s.css"), "样式表总要拿")
    }

    func testFontFlagOnlyControlsFonts() async {
        let css = "@font-face{font-family:X;src:url(/f.woff2)}body{background:url(/c.png)}"
        let fetcher = pngFetcher([
            "https://example.test/s.css": .init(data: Data(css.utf8), mimeType: "text/css"),
            "https://example.test/f.woff2": .init(data: Data("wOF2-font".utf8), mimeType: "font/woff2"),
            "https://example.test/c.png": .init(data: Self.pngData, mimeType: "image/png")
        ])
        let html = "<html><head><link rel=\"stylesheet\" href=\"/s.css\"></head><body></body></html>"
        let result = await ClipSnapshotInliner.inline(
            html: html,
            baseURL: URL(string: "https://example.test/page"),
            downloadImages: true,
            preserveFonts: false,
            fetcher: fetcher
        )
        XCTAssertTrue(result.html.contains("data:image/png;base64,"), "图片照旧内联")
        XCTAssertFalse(result.html.contains("data:font/woff2"), "关掉字体就不内联字体")
        XCTAssertFalse(fetcher.requested.contains("https://example.test/f.woff2"), "不该去下字体")
    }

    func testDegradesWhenResourceMissingOrTooLarge() async {
        var extra: [String: StubFetcher.Response] = [
            "https://example.test/s.css": .init(data: Data("body{color:red}".utf8), mimeType: "text/css"),
            "https://example.test/big.png": .init(data: Data(repeating: 0x89, count: 2048), mimeType: "image/png")
        ]
        extra["https://example.test/a.png"] = .init(data: Self.pngData, mimeType: "image/png")
        let fetcher = StubFetcher(extra)
        var limits = ClipSnapshotLimits()
        limits.maxBytesPerResource = 512
        let html = """
        <html><head><link rel="stylesheet" href="/s.css"></head><body>
        <img src="/a.png" alt="好的">
        <img src="/missing.png" alt="缺的">
        <img src="/big.png" alt="太大的">
        </body></html>
        """
        let result = await ClipSnapshotInliner.inline(
            html: html,
            baseURL: URL(string: "https://example.test/page"),
            downloadImages: true,
            preserveFonts: false,
            fetcher: fetcher,
            limits: limits
        )
        XCTAssertTrue(result.html.contains("data:image/png;base64,"), "拿得到的照旧内联")
        XCTAssertTrue(result.html.contains("src=\"/missing.png\""), "缺的图片保留原地址，快照照出")
        XCTAssertTrue(result.html.contains("alt=\"缺的\""), "缺图时 alt 还在，能看出降级")
        XCTAssertTrue(result.missing.contains("https://example.test/missing.png"), "缺资源要记下来")
        XCTAssertTrue(result.missing.contains("https://example.test/big.png"), "超单资源上限也算缺")
        XCTAssertTrue(result.html.contains("color:red"), "样式不受连累")
    }

    func testResourceCountBudgetIsEnforced() async {
        let fetcher = pngFetcher()
        var limits = ClipSnapshotLimits()
        limits.maxResources = 1
        let html = "<html><body><img src=\"/a.png\" alt=\"甲\"><img src=\"/b.png\" alt=\"乙\"></body></html>"
        let result = await ClipSnapshotInliner.inline(
            html: html,
            baseURL: URL(string: "https://example.test/page"),
            downloadImages: true,
            preserveFonts: false,
            fetcher: fetcher,
            limits: limits
        )
        XCTAssertEqual(fetcher.requested.count, 1, "超出资源数上限就不再发请求")
        XCTAssertEqual(result.missing.count, 1, "没轮到的算缺资源")
        let inlinedCount = result.html.components(separatedBy: "data:image/png;base64,").count - 1
        XCTAssertEqual(inlinedCount, 1)
    }

    func testTotalByteBudgetIsEnforced() async {
        var limits = ClipSnapshotLimits()
        limits.maxTotalBytes = Self.pngData.count + 4
        let fetcher = pngFetcher()
        let html = "<html><body><img src=\"/a.png\"><img src=\"/b.png\"></body></html>"
        let result = await ClipSnapshotInliner.inline(
            html: html,
            baseURL: URL(string: "https://example.test/page"),
            downloadImages: true,
            preserveFonts: false,
            fetcher: fetcher,
            limits: limits
        )
        let inlinedCount = result.html.components(separatedBy: "data:image/png;base64,").count - 1
        XCTAssertEqual(inlinedCount, 1, "第二个超总预算，降级不内联")
        XCTAssertEqual(result.missing.count, 1)
    }

    func testServerReturningHTMLForImageIsTreatedAsMissing() async {
        let fetcher = StubFetcher([
            "https://example.test/a.png": .init(data: Data("<html>login</html>".utf8), mimeType: "text/html")
        ])
        let html = "<html><body><img src=\"/a.png\" alt=\"甲\"></body></html>"
        let result = await ClipSnapshotInliner.inline(
            html: html,
            baseURL: URL(string: "https://example.test/page"),
            downloadImages: true,
            preserveFonts: false,
            fetcher: fetcher
        )
        XCTAssertFalse(result.html.contains("data:image/png;base64,"), "登录墙返回的 HTML 不能当图片内联")
        XCTAssertTrue(result.missing.contains("https://example.test/a.png"))
        XCTAssertTrue(result.html.contains("alt=\"甲\""), "降级成原地址与 alt")
    }

    func testInlineImportAndNestedRelativeURLs() async {
        let fetcher = pngFetcher([
            "https://example.test/css/s.css": .init(data: Data("@import url(\"/css/base.css\");\nbody{color:#111}".utf8), mimeType: "text/css"),
            "https://example.test/css/base.css": .init(data: Data(".y{background:url(y.png)}".utf8), mimeType: "text/css"),
            "https://example.test/css/y.png": .init(data: Self.pngData, mimeType: "image/png")
        ])
        let html = "<html><head><link rel=\"stylesheet\" href=\"/css/s.css\"></head><body><p>正文</p></body></html>"
        let result = await ClipSnapshotInliner.inline(
            html: html,
            baseURL: URL(string: "https://example.test/page"),
            downloadImages: true,
            preserveFonts: false,
            fetcher: fetcher
        )
        XCTAssertFalse(result.html.contains("@import"), "@import 要展开或删掉")
        XCTAssertTrue(result.html.contains("body{color:#111}"), "主样式表内容在")
        XCTAssertTrue(result.html.contains("data:image/png;base64,"), "被导入样式表里的相对地址按它自己的目录解析并内联")
        XCTAssertTrue(fetcher.requested.contains("https://example.test/css/y.png"), "相对地址要按 CSS 所在目录解析")
    }

    func testMissingImportIsDropped() async {
        let fetcher = StubFetcher([
            "https://example.test/s.css": .init(data: Data("@import url(\"/gone.css\");body{color:#222}".utf8), mimeType: "text/css")
        ])
        let html = "<html><head><link rel=\"stylesheet\" href=\"/s.css\"></head><body></body></html>"
        let result = await ClipSnapshotInliner.inline(
            html: html,
            baseURL: URL(string: "https://example.test/page"),
            downloadImages: true,
            preserveFonts: false,
            fetcher: fetcher
        )
        XCTAssertFalse(result.html.contains("@import"), "拿不到的 @import 要删掉，不留远程请求")
        XCTAssertTrue(result.html.contains("color:#222"))
    }

    func testStyleAttributeWithEscapedQuotesIsInlined() async {
        let fetcher = pngFetcher()
        // outerHTML 会把 style 属性里的双引号写成 `&quot;`：`url(&quot;/a.png&quot;)`。
        let html = #"<html><body><div style="background-image:url(&quot;/a.png&quot;)">正文</div></body></html>"#
        let result = await ClipSnapshotInliner.inline(
            html: html,
            baseURL: URL(string: "https://example.test/page"),
            downloadImages: true,
            preserveFonts: false,
            fetcher: fetcher
        )
        XCTAssertTrue(result.html.contains("data:image/png;base64,"), "style 属性里转义过引号的 url() 也要内联")
        XCTAssertFalse(result.html.contains("url(&quot;/a.png&quot;)"), "转义引号的 url() 不能原样留下")
        XCTAssertTrue(fetcher.requested.contains("https://example.test/a.png"))
    }

    func testSealWrapsFragmentAndDoesNotDoubleSeal() {
        let sealed = ClipSnapshotHTML.seal("<p>片段</p>")
        XCTAssertTrue(sealed.hasPrefix("<!DOCTYPE html><html><head>"), "没有 html/head 的片段要包起来")
        XCTAssertTrue(sealed.contains("Content-Security-Policy"))
        XCTAssertTrue(sealed.hasSuffix("</body></html>"))

        let full = ClipSnapshotHTML.seal("<html><head><title>甲</title></head><body><p>乙</p></body></html>")
        XCTAssertTrue(full.contains("<head><meta charset=\"utf-8\"><meta http-equiv=\"Content-Security-Policy\""), "head 里最前面插入")
        XCTAssertEqual(full.components(separatedBy: "Content-Security-Policy").count - 1, 1, "只封一次")

        let noHead = ClipSnapshotHTML.seal("<html><body><p>丙</p></body></html>")
        XCTAssertTrue(noHead.contains("<head><meta charset=\"utf-8\">"), "没有 head 就补一个")
        XCTAssertTrue(noHead.contains("<p>丙</p>"))
    }
}
