import XCTest
@testable import Silvics

/// issue #119 第一期：网页正文转 Markdown 保留排版。
final class ClipMarkdownTests: XCTestCase {

    private let base = URL(string: "https://example.com/posts/2026/typography.html")!

    private func extract(_ html: String) -> ClipExtractor.Article {
        ClipExtractor.extract(html: html)
    }

    private func outcome(_ html: String, base: URL) throws -> ClipDraft {
        try ClipIngest.outcome(fromPage: ClipPage(url: base, html: html)).draft
    }

    // MARK: - 标题与行内格式

    func testPreservesAllSixHeadingLevels() {
        let body = extract("""
        <html><head><title>页面标题</title></head><body><article class="entry-content">
          <h1>一级标题</h1><h2>二级标题</h2><h3>三级标题</h3>
          <h4>四级标题</h4><h5>五级标题</h5><h6>六级标题</h6>
          <p>正文段落，用来确认不同标题层级都保留，并且正文段落不会被压进标题行里。</p>
        </article></body></html>
        """).body
        let lines = body.components(separatedBy: "\n")
        let expected = [
            "# 一级标题", "## 二级标题", "### 三级标题",
            "#### 四级标题", "##### 五级标题", "###### 六级标题",
        ]
        for line in expected {
            XCTAssertTrue(lines.contains(line), "缺少完整标题行：\(line)\n\(body)")
        }
        XCTAssertTrue(lines.contains("正文段落，用来确认不同标题层级都保留，并且正文段落不会被压进标题行里。"), body)
    }

    func testPreservesStrongEmphasisHighlightAndInlineCode() {
        let body = extract("""
        <html><head><title>页面标题</title></head><body><article class="article-body">
          <p>段落里有<strong>粗体重点</strong>、<em>斜体提示</em>、<mark>高亮句子</mark>与<code>let x = 1 &lt; 2</code>，还有 <b>加粗</b> 和 <i>倾斜</i>。</p>
          <p>嵌套格式：<strong><em>粗斜体</em></strong> 与 <code>a ` b</code> 也被保留。</p>
        </article></body></html>
        """).body
        XCTAssertTrue(body.contains("**粗体重点**"), body)
        XCTAssertTrue(body.contains("*斜体提示*"), body)
        XCTAssertTrue(body.contains("==高亮句子=="), body)
        XCTAssertTrue(body.contains("`let x = 1 < 2`"), body)
        XCTAssertTrue(body.contains("**加粗**"), body)
        XCTAssertTrue(body.contains("*倾斜*"), body)
        XCTAssertTrue(body.contains("***粗斜体***"), body)
        XCTAssertTrue(body.contains("``a ` b``"), body)
    }

    func testDecodesEntitiesOnceAndEscapesMarkdownLiterals() {
        let body = extract("""
        <html><head><title>页面标题</title></head><body><article>
          <p>实体 &amp;lt; 不二次解码，字面量星号 *不是斜体* 与方括号 [不是链接] 原样保留。</p>
        </article></body></html>
        """).body
        XCTAssertTrue(body.contains("&lt;"), body)
        XCTAssertTrue(body.contains("\\*不是斜体\\*"), body)
        XCTAssertTrue(body.contains("\\[不是链接\\]"), body)
    }

    // MARK: - 列表、引用、表格、代码

    func testNestedListsKeepOrderAndIndentation() {
        let body = extract("""
        <html><head><title>页面标题</title></head><body><article class="entry-content">
          <ul>
            <li>无序一级
              <ul>
                <li>无序二级</li>
                <li>无序二级第二项
                  <ol start="3">
                    <li>三级有序丙</li>
                    <li>三级有序丁</li>
                  </ol>
                </li>
              </ul>
            </li>
            <li>无序一级第二项</li>
          </ul>
          <ol>
            <li>有序甲</li>
            <li>有序乙<strong>加粗</strong></li>
          </ol>
        </article></body></html>
        """).body
        let lines = body.components(separatedBy: "\n")
        XCTAssertTrue(lines.contains("- 无序一级"), body)
        XCTAssertTrue(lines.contains("  - 无序二级"), body)
        XCTAssertTrue(lines.contains("  - 无序二级第二项"), body)
        XCTAssertTrue(lines.contains("    3. 三级有序丙"), body)
        XCTAssertTrue(lines.contains("    4. 三级有序丁"), body)
        XCTAssertTrue(lines.contains("- 无序一级第二项"), body)
        XCTAssertTrue(lines.contains("1. 有序甲"), body)
        XCTAssertTrue(lines.contains("2. 有序乙**加粗**"), body)
        XCTAssertFalse(body.contains("\n- -"), body)
    }

    func testBlockquoteKeepsItsBlockStructure() {
        let body = extract("""
        <html><head><title>页面标题</title></head><body><article class="entry-content">
          <p>引用前的一段正文。</p>
          <blockquote>
            <p>引用第一段，含<strong>重点</strong>。</p>
            <p>引用第二段。</p>
          </blockquote>
          <p>引用后的一段正文。</p>
        </article></body></html>
        """).body
        XCTAssertTrue(body.contains("> 引用第一段，含**重点**。"), body)
        XCTAssertTrue(body.contains("> 引用第二段。"), body)
        XCTAssertFalse(body.contains("\n>\n引用第一段"), body)
        XCTAssertTrue(body.contains("引用前的一段正文。"), body)
        XCTAssertTrue(body.contains("引用后的一段正文。"), body)
    }

    func testTableKeepsCaptionHeaderAlignmentRowsAndEscapesPipes() throws {
        let body = try outcome("""
        <html><head><title>页面标题</title></head><body><article class="entry-content">
          <p>表格前正文，用来确认表格没有被当成站点噪声删掉。</p>
          <table>
            <caption>表 1：接口对照</caption>
            <thead><tr><th>名称</th><th align="center">状态</th><th align="right">说明</th></tr></thead>
            <tbody>
              <tr><td><code>outcome(fromPage:)</code></td><td>保留</td><td>HTML → Markdown</td></tr>
              <tr><td><a href="/docs/clip">文档</a></td><td>链接</td><td>包含 | 竖线</td></tr>
            </tbody>
          </table>
        </article></body></html>
        """, base: base).body
        let lines = body.components(separatedBy: "\n")
        XCTAssertTrue(body.contains("表 1：接口对照"), body)
        XCTAssertTrue(lines.contains("| 名称 | 状态 | 说明 |"), body)
        XCTAssertTrue(lines.contains("| --- | :---: | ---: |"), body)
        XCTAssertTrue(lines.contains("| `outcome(fromPage:)` | 保留 | HTML → Markdown |"), body)
        XCTAssertTrue(lines.contains("| [文档](https://example.com/docs/clip) | 链接 | 包含 \\| 竖线 |"), body)
    }

    func testCodeBlockKeepsLanguageIndentationAndBlankLines() {
        let body = extract("""
        <html><head><title>页面标题</title></head><body><article class="entry-content">
          <p>下面是一段带缩进的代码。</p>
          <pre><code class="language-swift">func demo() {
            let x = 1

                print(x)
        }</code></pre>
          <pre class="highlight highlight-source-js"><code>const a = 1;
        if (a) {
          console.log(a);
        }</code></pre>
          <pre><code class="hljs language-markdown">```js
        let y = 2
        ```</code></pre>
        </article></body></html>
        """).body
        XCTAssertTrue(body.contains("""
        ```swift
        func demo() {
            let x = 1

                print(x)
        }
        ```
        """), body)
        XCTAssertTrue(body.contains("""
        ```js
        const a = 1;
        if (a) {
          console.log(a);
        }
        ```
        """), body)
        XCTAssertTrue(body.contains("""
        ````markdown
        ```js
        let y = 2
        ```
        ````
        """), body)
    }

    // MARK: - 链接与图片

    func testLinksResolveAgainstFinalURLAndDropDangerousProtocols() throws {
        let html = """
        <html><head><title>页面标题</title></head><body><article class="entry-content">
          <p>正文包含
            <a href="/notes/formatting">站内链接</a>、
            <a href="../outside/page.html">上级链接</a>、
            <a href="sub/child?x=1&amp;y=2">查询参数</a>、
            <a href="#tail">锚点链接</a>、
            <a href="//cdn.example.com/a">协议相对链接</a>、
            <a href="mailto:edit@example.com">邮件链接</a>、
            <a href="javascript:alert(1)">危险协议链接</a>、
            <a href="data:text/html,&lt;script&gt;">数据链接</a>、
            <a href="file:///etc/passwd">文件链接</a>、
            <a href="vbscript:msgbox(1)">脚本链接</a>。
          </p>
        </article></body></html>
        """
        let draft = try outcome(html, base: base)
        let body = draft.body
        XCTAssertTrue(body.contains("[站内链接](https://example.com/notes/formatting)"), body)
        XCTAssertTrue(body.contains("[上级链接](https://example.com/posts/outside/page.html)"), body)
        XCTAssertTrue(body.contains("[查询参数](https://example.com/posts/2026/sub/child?x=1&y=2)"), body)
        XCTAssertTrue(body.contains("[锚点链接](https://example.com/posts/2026/typography.html#tail)"), body)
        XCTAssertTrue(body.contains("[协议相对链接](https://cdn.example.com/a)"), body)
        XCTAssertTrue(body.contains("[邮件链接](mailto:edit@example.com)"), body)
        XCTAssertTrue(body.contains("危险协议链接"), body)
        XCTAssertTrue(body.contains("数据链接"), body)
        XCTAssertTrue(body.contains("文件链接"), body)
        XCTAssertTrue(body.contains("脚本链接"), body)
        for bad in ["javascript:", "data:text/html", "file://", "vbscript:", "[危险协议链接]"] {
            XCTAssertFalse(body.contains(bad), "不该保留 \(bad)\n\(body)")
        }
        XCTAssertEqual(draft.url, "https://example.com/posts/2026/typography.html")
    }

    func testNoBaseURLKeepsAbsoluteLinksAndDoesNotResolveRelativePaths() {
        let body = extract("""
        <html><head><title>页面标题</title></head><body><article class="entry-content">
          <p>绝对链接 <a href="https://example.com/ok">可用</a>，相对链接 <a href="/local/secret.txt">不可解析</a>，文件链接 <a href="file:///etc/passwd">也不可用</a>。</p>
        </article></body></html>
        """).body
        XCTAssertTrue(body.contains("[可用](https://example.com/ok)"), body)
        XCTAssertTrue(body.contains("不可解析"), body)
        XCTAssertTrue(body.contains("也不可用"), body)
        XCTAssertFalse(body.contains("/local/secret.txt"), body)
        XCTAssertFalse(body.contains("file://"), body)
    }

    func testNoBaseURLStillAcceptsOnlyHTTPImagesAndDropsRelativeOnes() {
        let body = extract("""
        <html><head><title>页面标题</title></head><body><article class="entry-content">
          <p><img src="https://cdn.example.com/a.png" alt="绝对图"><img src="/local.png" alt="相对图"><img src="file:///tmp/secret.png" alt="文件图"></p>
        </article></body></html>
        """).body
        XCTAssertTrue(body.contains("![绝对图](https://cdn.example.com/a.png)"), body)
        XCTAssertTrue(body.contains("相对图"), body)
        XCTAssertTrue(body.contains("文件图"), body)
        XCTAssertFalse(body.contains("/local.png"), body)
        XCTAssertFalse(body.contains("file://"), body)
    }

    func testImagesUseLazySourcesSrcsetAndKeepFigureCaptions() throws {
        let html = """
        <html><head><title>页面标题</title></head><body><article class="entry-content">
          <figure>
            <img src="data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==" data-src="/images/diagram.png" alt="排版示意">
            <figcaption>图 1：保留图注说明。</figcaption>
          </figure>
          <p><img data-original="https://cdn.example.com/lazy(1).jpg" alt="懒加载图"></p>
          <p><img srcset="small.png 1x, big.png 2x" alt="高分图"></p>
          <picture>
            <source srcset="https://cdn.example.com/hero.webp 2x" type="image/webp">
            <img src="images/pic.png" alt="相对图片">
          </picture>
          <p><img src="javascript:alert(1)" alt="危险图片替代文字"></p>
        </article></body></html>
        """
        let body = try outcome(html, base: base).body
        XCTAssertTrue(body.contains("![排版示意](https://example.com/images/diagram.png)"), body)
        XCTAssertTrue(body.contains("图 1：保留图注说明。"), body)
        XCTAssertTrue(body.contains("![懒加载图]("), body)
        XCTAssertTrue(body.contains("https://cdn.example.com/lazy(1).jpg") || body.contains("https://cdn.example.com/lazy%281%29.jpg"), body)
        XCTAssertTrue(body.contains("![高分图](https://example.com/posts/2026/big.png)"), body)
        XCTAssertTrue(body.contains("![相对图片](https://example.com/posts/2026/images/pic.png)"), body)
        XCTAssertTrue(body.contains("危险图片替代文字"), body)
        XCTAssertFalse(body.contains("javascript:"), body)
        XCTAssertFalse(body.contains("data:image"), body)
    }

    // MARK: - 隔离与文件导入

    func testLocalHTMLFileImportDoesNotTurnRelativePathsIntoFileURLs() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("clip-markdown-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("本地页面.html")
        try """
        <html><head><title>本地页面</title></head><body><article class="entry-content">
          <p>正文保留 <a href="../secret.txt">本地链接</a> 与 <a href="https://example.com/ok">绝对链接</a>，图片 <img src="../secret.png" alt="本地图"> 不应解析到磁盘。</p>
        </article></body></html>
        """.write(to: file, atomically: true, encoding: .utf8)

        let draft = try ClipFileImport.draft(from: file)
        XCTAssertTrue(draft.body.contains("本地链接"), draft.body)
        XCTAssertTrue(draft.body.contains("[绝对链接](https://example.com/ok)"), draft.body)
        XCTAssertTrue(draft.body.contains("本地图"), draft.body)
        XCTAssertFalse(draft.body.contains("file://"), draft.body)
        XCTAssertFalse(draft.body.contains("../secret"), draft.body)
        XCTAssertFalse(draft.body.contains(dir.path), draft.body)
    }

    // MARK: - 回归：去噪、重复段落、结构化短行正文

    func testKeepsFormattedContentWhileDroppingSiteNoise() {
        let body = extract("""
        <html><head><title>页面标题</title></head><body>
          <nav><a href="/">首页</a></nav>
          <article class="entry-content">
            <p>第一段正文，含<strong>重点</strong>与<a href="https://example.com/a">链接</a>。</p>
            <div class="comment-list"><p>评论区不该进正文，内容很短。</p></div>
            <div class="related-posts"><p>相关阅读不该进正文。</p></div>
            <div class="share-bar"><p>分享到微博和朋友圈</p></div>
            <p>第二段正文，保留<mark>高亮</mark>。</p>
          </article>
          <footer>版权</footer>
        </body></html>
        """).body
        XCTAssertTrue(body.contains("第一段正文，含**重点**与[链接](https://example.com/a)。"), body)
        XCTAssertTrue(body.contains("第二段正文，保留==高亮==。"), body)
        for noise in ["首页", "评论区", "相关阅读", "分享到微博", "版权"] {
            XCTAssertFalse(body.contains(noise), "不该保留：\(noise)\n\(body)")
        }
    }

    func testDuplicateFormattedParagraphsAreStillRemoved() {
        let p1 = "重复的第一段，带<strong>粗体</strong>和<a href=\"https://example.com/a\">链接</a>，长度足够组成完整段落，不会被误当成单段复述或短列表。"
        let p2 = "重复的第二段，带<em>斜体</em>与<code>code()</code>，长度也足够组成完整段落，确保去重判断能命中响应式双布局重复内容。"
        let body = extract("""
        <html><head><title>页面标题</title></head><body><article class="entry-content">
          <p>\(p1)</p><p>\(p2)</p><p>\(p1)</p><p>\(p2)</p>
        </article></body></html>
        """).body
        XCTAssertEqual(body.components(separatedBy: "**粗体**").count - 1, 1, body)
        XCTAssertEqual(body.components(separatedBy: "*斜体*").count - 1, 1, body)
    }

    func testStructuredShortLineBodyIsNotReplacedByDescription() {
        let items = (1...12).map { "<li>条目 \($0) 含 <strong>说明</strong></li>" }.joined()
        let html = """
        <html><head><title>列表页</title>
          <meta name="description" content="这是 meta 摘要，不应该覆盖已经抽取出来的结构化正文。">
        </head><body><article class="entry-content">
          <h2>清单</h2><ul>\(items)</ul>
        </article></body></html>
        """
        let body = extract(html).body
        XCTAssertTrue(body.contains("## 清单"), body)
        XCTAssertTrue(body.contains("- 条目 1 含 **说明**"), body)
        XCTAssertTrue(body.contains("- 条目 12 含 **说明**"), body)
        XCTAssertFalse(body.contains("meta 摘要"), body)
    }
}
