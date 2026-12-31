import AppKit
import Foundation
import WebKit

/// 一次网页快照的结果。
struct ClipWebCaptureResult: Equatable {
    /// 渲染后的 DOM HTML（主动内容已清除、地址已绝对化），交给 `ClipExtractor` 抽正文。
    var renderedHTML: String
    /// 重定向与页面内跳转之后的最终地址。
    var finalURL: URL
    /// 自包含的单文件离线 HTML：样式表、图片、可选字体已内联，带离线 CSP。
    var snapshotHTML: String
    /// 内联成功的资源次数。
    var inlinedResources: Int = 0
    /// 请求了但没拿到的资源地址（降级保留原地址）。
    var missingResources: [String] = []
    /// 目标站点按网址定位到的目标容器（带 head 元信息）的候选 HTML；
    /// 整页抽取疑似截断或只有摘要时作为备用候选。通用页面与未定位到目标时为空。
    var focusedHTML: String? = nil
    /// 抓取阶段的降级提示（例如展开按钮没点开、正文可能被折叠）。
    var warnings: [String] = []
}

enum ClipWebCaptureError: LocalizedError, Equatable {
    case badURL
    case blockedScheme(String)
    case http(Int)
    case timedOut
    case loadFailed(String)
    case empty
    case cancelled
    /// 页面停在登录墙或需要登录才能看。
    case loginRequired(String)
    /// 站点拦截了自动访问（验证码、限流、环境异常等）。
    case accessBlocked(String)
    /// 页面明确提示内容不存在、已删除或违规不可查看。
    case contentUnavailable(String)
    /// 页面打开了，但没有找到目标帖/回答/文章的正文。
    case targetUnavailable(String)
    /// 重定向或页面内跳转走到了别的地址，已经丢失原链接目标。
    case redirectedAway(String)

    var errorDescription: String? {
        switch self {
        case .badURL: return "地址格式不对"
        case .blockedScheme(let scheme): return "只支持 http 或 https，收到 \(scheme)"
        case .http(let code): return "网页返回 \(code)"
        case .timedOut: return "渲染超时，网络可能不通"
        case .loadFailed(let reason): return "打不开网页：\(reason)"
        case .empty: return "网页正文是空的"
        case .cancelled: return "已取消"
        case .loginRequired(let detail):
            return detail.isEmpty
                ? "需要登录才能查看这篇内容。请在浏览器登录后再试，或改用粘贴正文。"
                : "需要登录才能查看这篇内容（\(detail)）。请在浏览器登录后再试，或改用粘贴正文。"
        case .accessBlocked(let detail):
            return detail.isEmpty
                ? "站点限制了自动访问（可能需要验证身份或稍后再试）。请稍后重试，或改用粘贴正文。"
                : "站点限制了自动访问（\(detail)）。请稍后重试，或改用粘贴正文。"
        case .contentUnavailable(let detail):
            return detail.isEmpty
                ? "这条内容暂时无法查看（可能已删除或受限）。请核对链接，或改用粘贴正文。"
                : "这条内容暂时无法查看（\(detail)）。请核对链接，或改用粘贴正文。"
        case .targetUnavailable(let detail):
            return detail.isEmpty
                ? "页面里没有找到这条内容的正文。请核对链接，或改用粘贴正文。"
                : "页面里没有找到这条内容的正文（\(detail)）。请核对链接，或改用粘贴正文。"
        case .redirectedAway(let detail):
            return detail.isEmpty
                ? "页面跳转到了别的地址，已丢失原链接目标，不能当成原文保存。"
                : "页面跳转到了别的地址（\(detail)），已丢失原链接目标，不能当成原文保存。"
        }
    }
}

/// 用独立、非持久会话的 `WKWebView` 渲染网页，得到两份 HTML：
/// 供正文抽取的渲染后 DOM，和自包含的单文件离线快照。
///
/// 只在这里碰 WebKit；清洗、内联在 `ClipSnapshotHTML` / `ClipSnapshotInliner`，都是纯字符串。
/// 会话不落盘（`WKWebsiteDataStore.nonPersistent()`），结束一律停加载、卸代理、释放视图。
/// 超时与调用方取消都会立刻中止并清理，不留孤儿视图。
@MainActor
enum ClipWebCapture {

    /// 渲染视口。只影响布局和懒加载图片的触发，不影响快照内容。
    static let viewport = CGSize(width: 1280, height: 900)
    /// 页面 load 完之后最多再等多久的动态内容（秒）。
    static let dynamicWaitCap: TimeInterval = 3
    /// DOM 连续多久没变化算稳定（秒）。
    static let quietPeriod: TimeInterval = 0.25
    /// 轮询间隔。
    static let pollInterval: UInt64 = 80_000_000

    /// 渲染一个地址。`timeout` 是加载阶段的硬超时（秒）。
    /// 动态内容等待有独立上限，不会让已加载完的页面失败。
    static func capture(
        url: URL,
        timeout: Int,
        downloadImages: Bool,
        preserveFonts: Bool
    ) async throws -> ClipWebCaptureResult {
        try await capture(
            url: url,
            timeout: timeout,
            downloadImages: downloadImages,
            preserveFonts: preserveFonts,
            fetcher: URLSessionSnapshotFetcher(),
            limits: ClipSnapshotLimits()
        )
    }

    /// 可注入资源下载器与上限的入口（测试用）。`siteTarget` 显式给出时用于按目标 ID 定位/校验；
    /// 留空时由原始 URL 自动识别 X、知乎、微信公众号。
    static func capture(
        url: URL,
        timeout: Int,
        downloadImages: Bool,
        preserveFonts: Bool,
        fetcher: any ClipSnapshotResourceFetching,
        limits: ClipSnapshotLimits,
        siteTarget: ClipSiteTarget? = nil
    ) async throws -> ClipWebCaptureResult {
        try validate(url)
        try Task.checkCancellation()

        let target = siteTarget ?? ClipSiteTarget.parse(url)
        let session = ClipWebRenderSession(
            viewport: viewport,
            dynamicWaitCap: dynamicWaitCap,
            quietPeriod: quietPeriod,
            pollInterval: pollInterval,
            siteTarget: target
        )
        let rendered: ClipWebRenderSession.Rendered
        do {
            rendered = try await withTaskCancellationHandler {
                try await session.render(url: url, timeout: TimeInterval(max(timeout, 1)))
            } onCancel: {
                Task { @MainActor in session.cancel() }
            }
        } catch {
            await session.tearDown()
            if Task.isCancelled { throw CancellationError() }
            throw error
        }
        try Task.checkCancellation()

        let domHTML = rendered.doctype.isEmpty ? rendered.html : rendered.doctype + "\n" + rendered.html
        let renderedHTML = ClipSnapshotHTML.sanitize(domHTML)
        let focusedHTML = ClipSiteCapture.focusedDocument(
            doctype: rendered.doctype,
            headHTML: rendered.headHTML,
            targetHTML: rendered.targetHTML
        )
        let inlined = await ClipSnapshotInliner.inline(
            html: renderedHTML,
            baseURL: rendered.finalURL,
            downloadImages: downloadImages,
            preserveFonts: preserveFonts,
            fetcher: fetcher,
            limits: limits
        )
        try Task.checkCancellation()
        return ClipWebCaptureResult(
            renderedHTML: renderedHTML,
            finalURL: rendered.finalURL,
            snapshotHTML: inlined.html,
            inlinedResources: inlined.inlined,
            missingResources: inlined.missing,
            focusedHTML: focusedHTML,
            warnings: rendered.warnings
        )
    }

    static func validate(_ url: URL) throws {
        guard let scheme = url.scheme?.lowercased() else { throw ClipWebCaptureError.badURL }
        guard scheme == "http" || scheme == "https" else {
            throw ClipWebCaptureError.blockedScheme(scheme)
        }
        guard url.host != nil else { throw ClipWebCaptureError.badURL }
    }
}

// MARK: - 渲染会话

/// 一次渲染的生命周期。不跨调用复用，结束即释放 `WKWebView`。
@MainActor
final class ClipWebRenderSession: NSObject, WKNavigationDelegate, WKUIDelegate {

    struct Rendered {
        var html: String
        var doctype: String
        var finalURL: URL
        var targetHTML: String = ""
        var headHTML: String = ""
        var warnings: [String] = []
    }

    private let viewport: CGSize
    private let dynamicWaitCap: TimeInterval
    private let quietPeriod: TimeInterval
    private let pollInterval: UInt64
    private let siteTarget: ClipSiteTarget?

    private var webView: WKWebView?
    private var loadContinuation: CheckedContinuation<Void, Error>?
    private var timeoutTask: Task<Void, Never>?
    private var httpStatus: Int?
    private var didCancel = false

    init(
        viewport: CGSize,
        dynamicWaitCap: TimeInterval,
        quietPeriod: TimeInterval,
        pollInterval: UInt64,
        siteTarget: ClipSiteTarget? = nil
    ) {
        self.viewport = viewport
        self.dynamicWaitCap = dynamicWaitCap
        self.quietPeriod = quietPeriod
        self.pollInterval = pollInterval
        self.siteTarget = siteTarget
        super.init()
    }

    /// 加载、等动态内容、取回 DOM。任何出口都会 `tearDown`。
    func render(url: URL, timeout: TimeInterval) async throws -> Rendered {
        let deadline = Date().addingTimeInterval(timeout)
        let view = makeWebView()
        webView = view
        do {
            try await load(view: view, url: url, timeout: timeout)
            if let status = httpStatus, status >= 400 {
                if let target = siteTarget {
                    throw ClipSiteCapture.normalizedRenderError(.http(status), target: target)
                }
                throw ClipWebCaptureError.http(status)
            }
            try Task.checkCancellation()
            if didCancel { throw ClipWebCaptureError.cancelled }

            var siteWarnings: [String] = []
            if let target = siteTarget {
                siteWarnings = try await waitForSiteTarget(view: view, url: url, target: target, deadline: deadline)
            }
            try Task.checkCancellation()
            if didCancel { throw ClipWebCaptureError.cancelled }

            // 动态内容：等到 DOM 连续 `quietPeriod` 无变化、图片与字体都到位，或到等待上限。
            await waitForDynamicContent(view: view, deadline: min(deadline, Date().addingTimeInterval(dynamicWaitCap)))
            try Task.checkCancellation()
            if didCancel { throw ClipWebCaptureError.cancelled }

            let raw = try await view.evaluateJavaScript(Self.serializeScript)
            guard let dict = raw as? [String: Any],
                  let html = dict["html"] as? String,
                  !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ClipWebCaptureError.empty
            }
            let doctype = dict["doctype"] as? String ?? ""
            let finalURL = (dict["url"] as? String).flatMap(URL.init(string:)) ?? view.url ?? url
            await tearDown()
            return Rendered(
                html: html,
                doctype: doctype,
                finalURL: finalURL,
                targetHTML: dict["targetHTML"] as? String ?? "",
                headHTML: dict["headHTML"] as? String ?? "",
                warnings: siteWarnings
            )
        } catch {
            await tearDown()
            throw error
        }
    }

    /// 调用方取消：立刻停下加载并释放视图；加载中的等待以 `CancellationError` 结束。
    func cancel() {
        didCancel = true
        guard let view = webView else { return }
        view.stopLoading()
        if let continuation = loadContinuation {
            loadContinuation = nil
            continuation.resume(throwing: CancellationError())
        }
    }

    /// 停加载、卸代理、丢视图。可以重复调。
    func tearDown() async {
        timeoutTask?.cancel()
        timeoutTask = nil
        if let continuation = loadContinuation {
            loadContinuation = nil
            continuation.resume(throwing: ClipWebCaptureError.cancelled)
        }
        guard let view = webView else { return }
        webView = nil
        view.stopLoading()
        view.navigationDelegate = nil
        view.uiDelegate = nil
        view.removeFromSuperview()
        // 非持久会话本来就只在内存里，这里再清一次，避免任何缓存被下一份视图继承。
        view.configuration.websiteDataStore.removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
            modifiedSince: .distantPast
        ) {}
        // 保住引用直到 stopLoading 生效，避免立即释放时 WebKit 还在回调。
        _ = view
    }

    // MARK: 视图

    private func makeWebView() -> WKWebView {
        let config = WKWebViewConfiguration()
        // 非持久会话：cookie、localStorage、缓存都不落盘，也不与别的会话共享。
        config.websiteDataStore = .nonPersistent()
        // 渲染动态内容要给页面执行脚本；快照输出前由 `ClipSnapshotHTML` 清掉主动内容。
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.preferences.isFraudulentWebsiteWarningEnabled = false
        config.mediaTypesRequiringUserActionForPlayback = .all
        config.allowsAirPlayForMediaPlayback = false
        let view = WKWebView(frame: CGRect(origin: .zero, size: viewport), configuration: config)
        view.customUserAgent = URLSessionSnapshotFetcher.userAgent
        view.navigationDelegate = self
        view.uiDelegate = self
        return view
    }

    // MARK: 加载

    private func load(view: WKWebView, url: URL, timeout: TimeInterval) async throws {
        timeoutTask?.cancel()
        timeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(timeout, 0.05) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.fireTimeout()
        }
        defer {
            timeoutTask?.cancel()
            timeoutTask = nil
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            if didCancel {
                continuation.resume(throwing: CancellationError())
                return
            }
            loadContinuation = continuation
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            request.timeoutInterval = max(timeout, 1)
            view.load(request)
        }
    }

    private func fireTimeout() {
        guard let continuation = loadContinuation else { return }
        loadContinuation = nil
        webView?.stopLoading()
        continuation.resume(throwing: ClipWebCaptureError.timedOut)
    }

    private func finishLoad(_ result: Result<Void, Error>) {
        guard let continuation = loadContinuation else { return }
        loadContinuation = nil
        continuation.resume(with: result)
    }

    // MARK: 动态内容

    private func waitForDynamicContent(view: WKWebView, deadline: Date) async {
        _ = try? await view.evaluateJavaScript(Self.prepareScript)
        while Date() < deadline {
            if Task.isCancelled || didCancel { return }
            let state = try? await view.evaluateJavaScript(Self.stateScript)
            if isSettled(state) { return }
            try? await Task.sleep(nanoseconds: pollInterval)
        }
    }

    private func isSettled(_ raw: Any?) -> Bool {
        guard let state = raw as? [String: Any] else { return false }
        let ready = state["ready"] as? String ?? ""
        let pendingImages = (state["pendingImages"] as? NSNumber)?.intValue ?? 0
        let fonts = state["fonts"] as? String ?? "loaded"
        let quiet = (state["quiet"] as? NSNumber)?.doubleValue ?? 0
        return ready == "complete" && pendingImages == 0 && fonts == "loaded" && quiet >= quietPeriod * 1000
    }

    // MARK: 站点目标等待

    private static func boolValue(_ raw: Any?) -> Bool {
        if let number = raw as? NSNumber { return number.boolValue }
        if let value = raw as? Bool { return value }
        return false
    }

    private static func intValue(_ raw: Any?) -> Int {
        if let number = raw as? NSNumber { return number.intValue }
        if let value = raw as? Int { return value }
        if let value = raw as? Double { return Int(value) }
        return 0
    }

    /// 按站点与目标 ID 等待目标容器出现；只在目标容器内展开正文；
    /// 登录墙、验证页、已删除提示会在等待确认后尽早以本地化错误抛出。
    /// 全程受 `deadline`（整体抓取超时）约束，取消时下一轮询即退出。
    private func waitForSiteTarget(
        view: WKWebView,
        url: URL,
        target: ClipSiteTarget,
        deadline: Date
    ) async throws -> [String] {
        let script = ClipSiteCaptureScript.stepScript(for: target)
        let waitDeadline = min(deadline, Date().addingTimeInterval(ClipSiteCapture.targetWaitCap(for: target.site)))
        let wallConfirmPeriod: TimeInterval = 0.5
        let expandSettlePeriod: TimeInterval = 0.6

        var lastLength = -1
        var stableSince = Date()
        var notBefore: Date?
        var wall = ""
        var wallSeenAt: Date?
        var warnings: [String] = []

        while true {
            try Task.checkCancellation()
            if didCancel { throw ClipWebCaptureError.cancelled }
            let now = Date()

            // 地址先核对：页面内跳转（pushState）与加载后重定向都可能是登录页或别的帖子。
            if let current = view.url, let issue = target.urlIssue(for: current) {
                throw issue
            }

            let rawState = try? await view.evaluateJavaScript(script)
            let state = rawState as? [String: Any]
            if let state = state {
                let currentString = state["url"] as? String ?? ""
                let currentURL = URL(string: currentString) ?? view.url ?? url
                if let issue = target.urlIssue(for: currentURL) {
                    throw issue
                }
            }

            let targetFound = Self.boolValue(state?["targetFound"])
            let bodyLength = Self.intValue(state?["bodyLength"])
            let expandable = Self.boolValue(state?["expandable"])
            let clicked = Self.boolValue(state?["clicked"])
            let currentWall = (state?["wall"] as? String) ?? ""
            let ready = targetFound && bodyLength > 0

            if ready {
                wall = ""
                wallSeenAt = nil
                if bodyLength != lastLength || clicked {
                    lastLength = bodyLength
                    stableSince = now
                }
                if clicked {
                    notBefore = now.addingTimeInterval(expandSettlePeriod)
                }
                let settleReached = siteSettled(now: now, stableSince: stableSince, notBefore: notBefore)
                if settleReached && (!expandable || clicked) {
                    return warnings
                }
                if now >= waitDeadline {
                    if expandable {
                        warnings.append("正文可能还有折叠内容没展开，预览时请核对。")
                    }
                    return warnings
                }
            } else {
                if !currentWall.isEmpty {
                    if wallSeenAt == nil {
                        wallSeenAt = now
                        wall = currentWall
                    }
                    if now.timeIntervalSince(wallSeenAt ?? now) >= wallConfirmPeriod {
                        if let error = ClipSiteCapture.error(forWall: currentWall) {
                            throw error
                        }
                    }
                } else {
                    wallSeenAt = nil
                    wall = ""
                }
                if now >= waitDeadline {
                    if let error = ClipSiteCapture.error(forWall: wall) { throw error }
                    if now >= deadline { throw ClipWebCaptureError.timedOut }
                    if targetFound && bodyLength == 0 {
                        throw ClipWebCaptureError.targetUnavailable("目标容器里没有正文")
                    }
                    throw ClipWebCaptureError.targetUnavailable("页面里没有找到匹配目标的内容")
                }
            }

            if didCancel { throw ClipWebCaptureError.cancelled }
            do {
                try await Task.sleep(nanoseconds: pollInterval)
            } catch {
                throw CancellationError()
            }
        }
    }

    private func siteSettled(now: Date, stableSince: Date, notBefore: Date?) -> Bool {
        if now.timeIntervalSince(stableSince) < quietPeriod { return false }
        if let notBefore = notBefore, now < notBefore { return false }
        return true
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if navigationResponse.isForMainFrame, let http = navigationResponse.response as? HTTPURLResponse {
            httpStatus = http.statusCode
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finishLoad(.success(()))
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finishLoad(.failure(ClipWebCaptureError.loadFailed(error.localizedDescription)))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain, ns.code == NSURLErrorCancelled { return }
        finishLoad(.failure(ClipWebCaptureError.loadFailed(error.localizedDescription)))
    }

    // MARK: WKUIDelegate

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        completionHandler()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        completionHandler(false)
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        completionHandler(nil)
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        completionHandler(nil)
    }
}

// MARK: - 页面脚本

extension ClipWebRenderSession {

    /// 触发懒加载图片：快照要的是整页内容，不是视口里那一屏。
    static let prepareScript = #"""
    (function () {
      try {
        var lazy = document.querySelectorAll('img[loading="lazy"]');
        for (var i = 0; i < lazy.length; i++) { lazy[i].loading = 'eager'; }
      } catch (e) {}
      return true;
    })()
    """#

    /// 页面是否已安静下来。`quiet` 是距上次 DOM 变化的毫秒数。
    static let stateScript = #"""
    (function () {
      var track = window.__silvicsClipTrack;
      if (!track) {
        track = window.__silvicsClipTrack = { last: Date.now(), count: 0 };
        try {
          var observer = new MutationObserver(function () {
            track.last = Date.now();
            track.count += 1;
          });
          observer.observe(document.documentElement || document, {
            subtree: true, childList: true, attributes: true, characterData: true
          });
          window.__silvicsClipObserver = observer;
        } catch (e) {}
      }
      var pending = 0;
      var images = document.images || [];
      for (var i = 0; i < images.length; i++) {
        var img = images[i];
        if ((img.src || img.currentSrc) && !img.complete) { pending += 1; }
      }
      var fonts = 'loaded';
      try {
        if (document.fonts && document.fonts.status) { fonts = document.fonts.status; }
      } catch (e) {}
      return {
        ready: document.readyState,
        pendingImages: pending,
        fonts: fonts,
        quiet: Date.now() - track.last
      };
    })()
    """#

    /// 懒加载地址属性（与 `ClipImageSource.lazyAttributes` 同一份口径）。
    private static let lazyAttributesJS = ClipImageSource.lazyAttributes
        .map { "'\($0)'" }.joined(separator: ", ")
    /// 响应式候选属性（与 `ClipImageSource.srcsetAttributes` 同一份口径）。
    private static let srcsetAttributesJS = ClipImageSource.srcsetAttributes
        .map { "'\($0)'" }.joined(separator: ", ")

    /// 取出渲染后的 DOM。先把地址都绝对化：outerHTML 里的相对地址离开原站点就解析不了。
    static let serializeScript = #"""
    (function () {
      var base = document.baseURI || location.href;
      function abs(value) {
        if (!value) { return value; }
        var v = String(value).trim();
        if (/^(data:|about:|blob:|javascript:|mailto:|tel:|#)/i.test(v)) { return v; }
        try { return new URL(v, base).href; } catch (e) { return v; }
      }
      function absSrcset(value) {
        var text = String(value);
        var out = [];
        var i = 0;
        function isSep(ch) { return ch === ' ' || ch === '\t' || ch === '\n' || ch === '\r'; }
        while (i < text.length) {
          while (i < text.length && (isSep(text[i]) || text[i] === ',')) { i++; }
          if (i >= text.length) { break; }
          var urlStart = i;
          var isData = text.slice(i, i + 5).toLowerCase() === 'data:';
          if (isData) {
            while (i < text.length && !isSep(text[i])) { i++; }
          } else {
            while (i < text.length && !isSep(text[i]) && text[i] !== ',') { i++; }
          }
          var url = text.slice(urlStart, i);
          var descStart = i;
          if (i < text.length && isSep(text[i])) {
            while (i < text.length && text[i] !== ',') { i++; }
          }
          var desc = text.slice(descStart, i).trim();
          if (i < text.length && text[i] === ',') { i++; }
          if (!url) { continue; }
          out.push(abs(url) + (desc ? (' ' + desc) : ''));
        }
        return out.join(', ');
      }
      function absCSS(text) {
        return String(text).replace(/url\(\s*(?:"([^"]*)"|'([^']*)'|([^)'"\s]*))\s*\)/gi, function (match, a, b, c) {
          var raw = a || b || c || '';
          if (!raw || /^(data:|about:|#)/i.test(raw)) { return match; }
          return 'url("' + abs(raw) + '")';
        });
      }
      var urlAttrs = ['src', 'href', 'poster', 'action', 'formaction', 'background', 'xlink:href', \#(lazyAttributesJS)];
      var srcsetAttrs = [\#(srcsetAttributesJS)];
      var nodes = document.querySelectorAll('*');
      for (var i = 0; i < nodes.length; i++) {
        var el = nodes[i];
        for (var j = 0; j < urlAttrs.length; j++) {
          var name = urlAttrs[j];
          var value = el.getAttribute(name);
          if (value) { el.setAttribute(name, abs(value)); }
        }
        for (var s = 0; s < srcsetAttrs.length; s++) {
          var srcsetName = srcsetAttrs[s];
          var srcsetValue = el.getAttribute(srcsetName);
          if (srcsetValue) { el.setAttribute(srcsetName, absSrcset(srcsetValue)); }
        }
        var style = el.getAttribute('style');
        if (style && style.indexOf('url(') >= 0) { el.setAttribute('style', absCSS(style)); }
      }
      var styles = document.querySelectorAll('style');
      for (var k = 0; k < styles.length; k++) {
        var text = styles[k].textContent || '';
        if (text.indexOf('url(') >= 0) { styles[k].textContent = absCSS(text); }
      }
      var doctype = '';
      try {
        if (document.doctype) { doctype = new XMLSerializer().serializeToString(document.doctype); }
      } catch (e) {}
      var targetHTML = '';
      var headHTML = '';
      try {
        var site = window.__silvicsSiteCapture;
        if (site && typeof site.findRoot === 'function') {
          var target = site.findRoot();
          if (target && target.outerHTML) { targetHTML = target.outerHTML; }
        }
      } catch (e) {}
      try {
        if (document.head) { headHTML = document.head.outerHTML || ''; }
      } catch (e) {}
      return {
        doctype: doctype,
        html: document.documentElement ? document.documentElement.outerHTML : '',
        url: location.href,
        targetHTML: targetHTML,
        headHTML: headHTML
      };
    })()
    """#
}
