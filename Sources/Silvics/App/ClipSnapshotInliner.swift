import Foundation

// MARK: - 限制

/// 内联资源的容量、并发与时间上限。超限只降级（保留原地址），不失败。
struct ClipSnapshotLimits: Equatable {
    /// 一次快照最多尝试下载几个资源（含失败与重复出现只算一次）。
    var maxResources: Int = 80
    /// 同时在飞的下载数。
    var maxConcurrent: Int = 6
    /// 单个资源上限。
    var maxBytesPerResource: Int = 4 * 1024 * 1024
    /// 一次快照所有资源合计上限（原始字节，不含 base64 膨胀）。
    var maxTotalBytes: Int = 8 * 1024 * 1024
    /// 单个资源的超时。
    var perResourceTimeout: TimeInterval = 6
    /// 整个内联阶段的总预算。
    var fetchBudget: TimeInterval = 8
}

// MARK: - 资源下载

/// 一个下载回来的资源。
struct ClipSnapshotResource: Equatable {
    var data: Data
    var mimeType: String
}

/// 取一个资源。**单测不许真联网**：纯字符串测试注入桩，渲染测试打本机回环。
protocol ClipSnapshotResourceFetching {
    func fetch(_ url: URL, maxBytes: Int, timeout: TimeInterval) async -> ClipSnapshotResource?
}

/// 真实实现：只发 GET，非持久会话，不带 cookie，只认 http(s)。
struct URLSessionSnapshotFetcher: ClipSnapshotResourceFetching {
    var session: URLSession

    init(session: URLSession = URLSessionSnapshotFetcher.makeSession()) {
        self.session = session
    }

    static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        return URLSession(configuration: config)
    }

    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

    func fetch(_ url: URL, maxBytes: Int, timeout: TimeInterval) async -> ClipSnapshotResource? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https", url.host != nil else {
            return nil
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = max(timeout, 1)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
            if http.expectedContentLength > Int64(maxBytes) { return nil }
            guard !data.isEmpty, data.count <= maxBytes else { return nil }
            return ClipSnapshotResource(data: data, mimeType: (http.mimeType ?? "").lowercased())
        } catch {
            return nil
        }
    }
}

// MARK: - 内联

struct ClipSnapshotInlineResult: Equatable {
    var html: String
    /// 内联成功的资源替换次数。
    var inlined: Int
    /// 请求了但没拿到的资源地址。界面可用来提示「离线快照缺 N 个资源」。
    var missing: [String]
}

/// 把清洗过的 HTML 变成自包含的单文件离线 HTML：样式表变 `<style>`，
/// 图片 / 字体 / CSS 里引用的资源变 `data:` 地址，最后封上离线 CSP。
///
/// 任何资源拿不到、超预算或超时都只保留原地址（降级），不影响整份快照。
enum ClipSnapshotInliner {

    static func inline(
        html: String,
        baseURL: URL?,
        downloadImages: Bool,
        preserveFonts: Bool,
        fetcher: any ClipSnapshotResourceFetching = URLSessionSnapshotFetcher(),
        limits: ClipSnapshotLimits = ClipSnapshotLimits(),
        now: @escaping () -> Date = Date.init
    ) async -> ClipSnapshotInlineResult {
        let run = Run(
            baseURL: baseURL,
            downloadImages: downloadImages,
            preserveFonts: preserveFonts,
            fetcher: fetcher,
            limits: limits,
            deadline: now().addingTimeInterval(limits.fetchBudget),
            now: now
        )
        return await run.inline(html: html)
    }

    /// 一次内联的全部状态。只在一次调用的异步流程里用，不跨调用共享。
    private final class Run {
        enum ResourceKind { case stylesheet, image, font }

        enum TagPlan {
            case stylesheet(URL)
            case icon(URL)
            case image(url: URL, fromSrcset: Bool)
            case source(url: URL, fromSrcset: Bool)
            case poster(URL)
        }

        let baseURL: URL?
        let downloadImages: Bool
        let preserveFonts: Bool
        let fetcher: any ClipSnapshotResourceFetching
        let limits: ClipSnapshotLimits
        let deadline: Date
        let now: () -> Date

        var hits: [String: ClipSnapshotResource] = [:]
        var tried: Set<String> = []
        var missing: [String] = []
        var totalBytes = 0
        var inlinedCount = 0
        /// 解码后的 CSS 文本，键是 CSS 的绝对地址。
        var cssStore: [String: String] = [:]

        init(
            baseURL: URL?,
            downloadImages: Bool,
            preserveFonts: Bool,
            fetcher: any ClipSnapshotResourceFetching,
            limits: ClipSnapshotLimits,
            deadline: Date,
            now: @escaping () -> Date
        ) {
            self.baseURL = baseURL
            self.downloadImages = downloadImages
            self.preserveFonts = preserveFonts
            self.fetcher = fetcher
            self.limits = limits
            self.deadline = deadline
            self.now = now
        }

        // MARK: 地址

        /// 相对地址按 base 补全。只认 http(s)；`data:` / 锚点 / 其他协议返回 nil（不下载）。
        ///
        /// `outerHTML` 会把查询串里的 `&` 序列化成 `&amp;`，先解回实体再解析，
        /// 否则下载到的是带 `amp;` 字样的错误参数。
        func absolute(_ raw: String?, base: URL?) -> URL? {
            guard var text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
            text = ClipExtractor.decodeEntities(text)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if text.hasPrefix("<") && text.hasSuffix(">") {
                text = String(text.dropFirst().dropLast())
            }
            let lower = text.lowercased()
            if lower.hasPrefix("data:") || lower.hasPrefix("#") || lower.hasPrefix("about:")
                || lower.hasPrefix("blob:") || lower.hasPrefix("javascript:") || lower.hasPrefix("mailto:")
                || lower.hasPrefix("tel:") {
                return nil
            }
            if text.hasPrefix("//") {
                let scheme = base?.scheme ?? "https"
                text = "\(scheme):\(text)"
            }
            if let url = URL(string: text), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                return url.host == nil ? nil : url
            }
            guard let base else { return nil }
            if let url = URL(string: text, relativeTo: base)?.absoluteURL,
               let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https", url.host != nil {
                return url
            }
            return nil
        }

        // MARK: 抓取

        func isAcceptable(kind: ResourceKind, resource: ClipSnapshotResource) -> Bool {
            guard !resource.data.isEmpty else { return false }
            let mime = resource.mimeType.lowercased()
            if kind == .stylesheet { return true }
            // 图片 / 字体拿到 HTML、JSON、纯文本：登录墙或错误页，当作没拿到。
            if mime.hasPrefix("text/html") || mime.hasPrefix("application/json") || mime.hasPrefix("text/plain") {
                return false
            }
            if mime.isEmpty { return true }
            return mime.hasPrefix("image/") || mime.hasPrefix("font/") || mime.hasPrefix("application/")
        }

        /// 分批下载。并发不超过上限，每个资源有独立超时，总量与总时间超了就不再发请求。
        /// 被预算挡下的也算缺资源（调用方靠它提示降级）。
        func ensure(_ entries: [(URL, ResourceKind)]) async {
            var pending: [(URL, ResourceKind)] = []
            var queued = Set<String>()
            var overBudget: [String] = []
            for (url, kind) in entries {
                let key = url.absoluteString
                if hits[key] != nil || tried.contains(key) || queued.contains(key) || overBudget.contains(key) { continue }
                if tried.count + queued.count + overBudget.count >= limits.maxResources {
                    overBudget.append(key)
                    continue
                }
                queued.insert(key)
                pending.append((url, kind))
            }
            for key in overBudget {
                tried.insert(key)
                missing.append(key)
            }
            guard !pending.isEmpty else { return }

            let batchSize = max(1, limits.maxConcurrent)
            var index = 0
            while index < pending.count {
                let remaining = deadline.timeIntervalSince(now())
                if remaining <= 0.05 { break }
                let end = min(index + batchSize, pending.count)
                let slice = Array(pending[index..<end])
                index = end
                let timeout = min(remaining, limits.perResourceTimeout)
                let fetcher = self.fetcher
                let maxBytes = limits.maxBytesPerResource
                let results = await withTaskGroup(of: (String, URL, ResourceKind, ClipSnapshotResource?).self) { group in
                    for (url, kind) in slice {
                        group.addTask {
                            let value = await clipSnapshotFetchWithTimeout(
                                fetcher,
                                url: url,
                                maxBytes: maxBytes,
                                timeout: timeout
                            )
                            return (url.absoluteString, url, kind, value)
                        }
                    }
                    var out: [(String, URL, ResourceKind, ClipSnapshotResource?)] = []
                    for await item in group { out.append(item) }
                    return out
                }
                for (key, _, kind, value) in results {
                    tried.insert(key)
                    guard let value, isAcceptable(kind: kind, resource: value),
                          totalBytes + value.data.count <= limits.maxTotalBytes else {
                        missing.append(key)
                        continue
                    }
                    totalBytes += value.data.count
                    hits[key] = value
                }
            }
            // 预算或时间用尽、没轮到的也算缺资源。
            for (url, _) in pending {
                let key = url.absoluteString
                if hits[key] == nil, !tried.contains(key) {
                    tried.insert(key)
                    missing.append(key)
                }
            }
        }

        func dataURI(_ url: URL) -> String? {
            guard let resource = hits[url.absoluteString] else { return nil }
            let mime = ClipSnapshotMIME.forResource(url: url, hinted: resource.mimeType)
            return "data:\(mime);base64,\(resource.data.base64EncodedString())"
        }

        // MARK: 种类

        func assetKind(for url: URL) -> ResourceKind? {
            if ClipSnapshotMIME.isFontURL(url) {
                return preserveFonts ? .font : nil
            }
            return downloadImages ? .image : nil
        }

        /// 标签里选一个图片地址。
        ///
        /// 先看懒加载属性（微信 `data-src` 是真实地址，`src` 只是 1×1 透明 SVG 占位），
        /// 再看 `srcset` 各候选（占位 `data:` 候选会被 `absolute` 跳过），最后才退回 `src`。
        func imageSource(in tag: ClipSnapshotHTML.Tag) -> (url: URL, fromSrcset: Bool)? {
            for name in ClipImageSource.lazyAttributes {
                if let url = absolute(tag.value(of: name), base: baseURL) {
                    return (url, false)
                }
            }
            for name in ClipImageSource.srcsetAttributes {
                guard let raw = tag.value(of: name) else { continue }
                for candidate in ClipImageSource.srcsetURLs(raw) {
                    if let url = absolute(candidate, base: baseURL) {
                        return (url, true)
                    }
                }
            }
            if let src = tag.value(of: "src"), let url = absolute(src, base: baseURL) {
                return (url, false)
            }
            return nil
        }

        // MARK: 主流程

        func inline(html: String) async -> ClipSnapshotInlineResult {
            let blocks = ClipSnapshotHTML.styleBlocks(in: html)
            let protected = ClipSnapshotHTML.protectedRanges(in: html)
            let tags = ClipSnapshotHTML.tags(in: html, excluding: protected)

            // 1. 规划标签，收第一批要下的资源（样式表 + 图片）。
            var plans: [Int: TagPlan] = [:]
            var firstBatch: [(URL, ResourceKind)] = []
            for (index, tag) in tags.enumerated() {
                switch tag.name {
                case "link":
                    let rel = (tag.value(of: "rel") ?? "").lowercased()
                    let tokens = rel.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }).map(String.init)
                    if tokens.contains("stylesheet"), let url = absolute(tag.value(of: "href"), base: baseURL) {
                        plans[index] = .stylesheet(url)
                        firstBatch.append((url, .stylesheet))
                    } else if tokens.contains("icon") || tokens.contains("shortcut"), downloadImages,
                              let url = absolute(tag.value(of: "href"), base: baseURL) {
                        plans[index] = .icon(url)
                        firstBatch.append((url, .image))
                    }
                case "img":
                    guard downloadImages, let source = imageSource(in: tag) else { break }
                    plans[index] = .image(url: source.url, fromSrcset: source.fromSrcset)
                    firstBatch.append((source.url, .image))
                case "source":
                    guard downloadImages, let source = imageSource(in: tag) else { break }
                    plans[index] = .source(url: source.url, fromSrcset: source.fromSrcset)
                    firstBatch.append((source.url, .image))
                case "video":
                    guard downloadImages, let url = absolute(tag.value(of: "poster"), base: baseURL) else { break }
                    plans[index] = .poster(url)
                    firstBatch.append((url, .image))
                default:
                    break
                }
            }

            // 2. 第一批：样式表 + 标签上的图片。
            await ensure(firstBatch)

            // 3. 把拿到的样式表解码，<style> 块也收进来，追 @import（最多两层）。
            let styleTexts = blocks.map { ClipSnapshotHTML.substring(html, $0.contentRange) }
            var stylesheetSeeds: [(key: String, url: URL)] = []
            for plan in plans.values {
                if case .stylesheet(let url) = plan, let resource = hits[url.absoluteString],
                   let text = decodeCSS(resource.data) {
                    cssStore[url.absoluteString] = text
                    stylesheetSeeds.append((url.absoluteString, url))
                }
            }
            await fetchImports(seeds: stylesheetSeeds, extra: styleTexts.map { ($0, baseURL) })

            // 4. <style> 块与 style 属性里的资源地址。
            var assetRequests: [(URL, ResourceKind)] = []
            var seenAssetKeys = Set<String>()
            func addAssets(in css: String, base: URL?) {
                for target in ClipSnapshotHTML.cssURLTargets(in: css) {
                    guard let url = absolute(target, base: base), let kind = assetKind(for: url) else { continue }
                    let key = "\(kind)|\(url.absoluteString)"
                    if seenAssetKeys.contains(key) { continue }
                    seenAssetKeys.insert(key)
                    assetRequests.append((url, kind))
                }
            }
            for (key, text) in cssStore {
                addAssets(in: text, base: URL(string: key))
            }
            for text in styleTexts {
                addAssets(in: text, base: baseURL)
            }
            for tag in tags {
                if let style = tag.value(of: "style"), style.lowercased().contains("url(") {
                    addAssets(in: style, base: baseURL)
                }
            }

            // 5. 第二批：CSS 引用的图片与字体。
            await ensure(assetRequests)

            // 6. 写回 HTML。
            var replacements: [(NSRange, String)] = []

            for (block, text) in zip(blocks, styleTexts) {
                let rendered = renderCSS(text, base: baseURL, depth: 0)
                let head = ClipSnapshotHTML.renderTag(name: "style", attributes: block.attributes)
                replacements.append((block.fullRange, "\(head)\(rendered)</style>"))
            }

            for (index, tag) in tags.enumerated() {
                let plan = plans[index]
                var attributes = tag.attributes
                var changed = false

                switch plan {
                case .stylesheet(let url)?:
                    if let text = cssStore[url.absoluteString] {
                        let rendered = renderCSS(text, base: url, depth: 0)
                        // 样式表直接变内联 <style>：不再留远程 link。
                        replacements.append((tag.range, "<style>\(rendered)</style>"))
                        continue
                    }
                case .icon(let url)?:
                    if let uri = dataURI(url) {
                        ClipSnapshotHTML.setAttribute(&attributes, name: "href", value: uri)
                        inlinedCount += 1
                        changed = true
                    }
                case .image(let url, let fromSrcset)?:
                    if let uri = dataURI(url) {
                        ClipSnapshotHTML.setAttribute(&attributes, name: "src", value: uri)
                        clipRemoveSrcset(&attributes)
                        clipRemoveLazySources(&attributes)
                        clipRemovePlaceholderClasses(&attributes)
                        inlinedCount += 1
                        changed = true
                    } else if fromSrcset {
                        // 选中的候选没拿到：保留原 srcset，交给离线 CSP 拦住。
                    }
                case .source(let url, let fromSrcset)?:
                    if let uri = dataURI(url) {
                        clipRemoveSrcset(&attributes)
                        clipRemoveLazySources(&attributes)
                        if fromSrcset {
                            ClipSnapshotHTML.setAttribute(&attributes, name: "srcset", value: uri)
                        } else {
                            ClipSnapshotHTML.setAttribute(&attributes, name: "src", value: uri)
                        }
                        inlinedCount += 1
                        changed = true
                    }
                case .poster(let url)?:
                    if let uri = dataURI(url) {
                        ClipSnapshotHTML.setAttribute(&attributes, name: "poster", value: uri)
                        inlinedCount += 1
                        changed = true
                    }
                case nil:
                    break
                }

                if let styleIndex = attributes.firstIndex(where: { $0.lowercased == "style" }),
                   let style = attributes[styleIndex].value, style.lowercased().contains("url(") {
                    // depth 给上限：style 属性里的 @import 不该展开。
                    let rewritten = renderCSS(style, base: baseURL, depth: 2)
                    if rewritten != style {
                        attributes[styleIndex].value = rewritten
                        changed = true
                    }
                }

                if changed {
                    replacements.append((tag.range, ClipSnapshotHTML.renderTag(name: tag.name, attributes: attributes)))
                }
            }

            let rewritten = ClipSnapshotHTML.apply(replacements, to: html)
            return ClipSnapshotInlineResult(
                html: ClipSnapshotHTML.seal(rewritten),
                inlined: inlinedCount,
                missing: missing
            )
        }

        /// 去掉 `srcset` / `imagesrcset`：src 已经是 data:，留着会让浏览器再去下远程候选。
        func clipRemoveSrcset(_ attributes: inout [ClipSnapshotHTML.Attribute]) {
            ClipSnapshotHTML.removeAttribute(&attributes, name: "srcset")
            ClipSnapshotHTML.removeAttribute(&attributes, name: "imagesrcset")
        }

        /// 去掉懒加载地址属性：真图已经写进 `src` / `srcset`，不再留远程地址或占位属性。
        func clipRemoveLazySources(_ attributes: inout [ClipSnapshotHTML.Attribute]) {
            for name in ClipImageSource.lazyAttributes + ClipImageSource.srcsetAttributes {
                ClipSnapshotHTML.removeAttribute(&attributes, name: name)
            }
        }

        /// 去掉占位标记类：离线快照已经内联真图，不能让站点的加载灰底 / 转圈样式继续盖在图上。
        func clipRemovePlaceholderClasses(_ attributes: inout [ClipSnapshotHTML.Attribute]) {
            guard let index = attributes.firstIndex(where: { $0.lowercased == "class" }),
                  let raw = attributes[index].value else { return }
            let tokens = raw.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" })
                .map(String.init)
            let kept = tokens.filter { !ClipImageSource.placeholderClasses.contains($0.lowercased()) }
            guard kept.count != tokens.count else { return }
            if kept.isEmpty {
                ClipSnapshotHTML.removeAttribute(&attributes, name: "class")
            } else {
                ClipSnapshotHTML.setAttribute(&attributes, name: "class", value: kept.joined(separator: " "))
            }
        }

        // MARK: 样式表

        func decodeCSS(_ data: Data) -> String? {
            if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
            return String(data: data, encoding: .isoLatin1)
        }

        /// 追 `@import`：把拿到的 CSS 也解码进 `cssStore`，最多两层。
        /// `extra` 是 `<style>` 块里的 CSS（没有自己的 URL，按 base 解析相对地址）。
        func fetchImports(seeds: [(key: String, url: URL)], extra: [(css: String, base: URL?)]) async {
            var pending: [(css: String, base: URL?)] = seeds.compactMap { seed in
                cssStore[seed.key].map { ($0, seed.url as URL?) }
            }
            pending.append(contentsOf: extra)
            for _ in 0..<2 {
                var requests: [(URL, ResourceKind)] = []
                var queued = Set<String>()
                for source in pending {
                    for target in ClipSnapshotHTML.cssImportTargets(in: source.css) {
                        guard let url = absolute(target, base: source.base) else { continue }
                        let key = url.absoluteString
                        if queued.contains(key) || cssStore[key] != nil { continue }
                        queued.insert(key)
                        requests.append((url, .stylesheet))
                    }
                }
                guard !requests.isEmpty else { return }
                await ensure(requests)
                var next: [(css: String, base: URL?)] = []
                for (url, _) in requests where cssStore[url.absoluteString] == nil {
                    guard let resource = hits[url.absoluteString], let text = decodeCSS(resource.data) else { continue }
                    cssStore[url.absoluteString] = text
                    next.append((text, url))
                }
                if next.isEmpty { return }
                pending = next
            }
        }

        /// 把 CSS 里的 `url()` 与 `@import` 换成内联结果。拿不到的资源保留原地址。
        func renderCSS(_ css: String, base: URL?, depth: Int) -> String {
            var text = ClipSnapshotHTML.replaceCSSURLs(css) { [self] target in
                guard let url = absolute(target, base: base), let uri = dataURI(url) else { return nil }
                inlinedCount += 1
                return "url(\"\(uri)\")"
            }
            guard depth < 2, text.contains("@import") else { return text }
            text = ClipSnapshotHTML.replaceCSSImports(text) { [self] target in
                guard let url = absolute(target, base: base), let child = cssStore[url.absoluteString] else {
                    // 没拿到的 @import 直接删掉：留着就是一条远程请求。
                    return ""
                }
                return renderCSS(child, base: url, depth: depth + 1)
            }
            return text
        }
    }
}

// MARK: - 带超时的单资源下载

/// 单个资源下载加一层硬超时：`URLSession` 的 `timeoutInterval` 只管空闲间隔，
/// 慢慢滴流的响应能拖过整个预算。两边赛跑，谁先回来用谁。
func clipSnapshotFetchWithTimeout(
    _ fetcher: any ClipSnapshotResourceFetching,
    url: URL,
    maxBytes: Int,
    timeout: TimeInterval
) async -> ClipSnapshotResource? {
    await withTaskGroup(of: ClipSnapshotResource?.self) { group in
        group.addTask {
            await fetcher.fetch(url, maxBytes: maxBytes, timeout: timeout)
        }
        group.addTask {
            try? await Task.sleep(nanoseconds: UInt64(max(timeout, 0.05) * 1_000_000_000))
            return nil
        }
        let first = await group.next() ?? nil
        group.cancelAll()
        return first
    }
}

// MARK: - MIME

enum ClipSnapshotMIME {

    private static let fontExtensions: Set<String> = ["woff2", "woff", "ttf", "otf", "eot", "ttc"]
    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "svg", "avif", "ico", "bmp", "tif", "tiff"
    ]

    /// 没有扩展名、但路径或查询里带字体特征（CDN 常见）。
    static func isFontURL(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if fontExtensions.contains(ext) { return true }
        if imageExtensions.contains(ext) { return false }
        let lower = url.absoluteString.lowercased()
        return lower.contains(".woff") || lower.contains(".ttf") || lower.contains(".otf")
            || lower.contains("font=") || lower.contains("type=font")
    }

    static func inferredMIME(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "svg": return "image/svg+xml"
        case "avif": return "image/avif"
        case "ico": return "image/x-icon"
        case "bmp": return "image/bmp"
        case "tif", "tiff": return "image/tiff"
        case "woff2": return "font/woff2"
        case "woff": return "font/woff"
        case "ttf": return "font/ttf"
        case "otf": return "font/otf"
        case "eot": return "application/vnd.ms-fontobject"
        default: return ""
        }
    }

    /// 响应头可信就用响应头，否则按扩展名猜。猜不到给 `application/octet-stream`。
    static func forResource(url: URL, hinted: String) -> String {
        let lower = hinted.lowercased()
        if lower.hasPrefix("image/") || lower.hasPrefix("font/") || lower.hasPrefix("application/font")
            || lower.hasPrefix("application/x-font") || lower.hasPrefix("application/vnd.ms-fontobject") {
            return lower
        }
        let inferred = inferredMIME(for: url)
        if !inferred.isEmpty { return inferred }
        return lower.isEmpty ? "application/octet-stream" : lower
    }
}
