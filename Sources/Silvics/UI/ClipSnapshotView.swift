import AppKit
import SwiftUI
import WebKit

/// 快照视图的三种状态。隔离规则初始化失败时用可见提示代替白屏。
enum ClipSnapshotPhase: Equatable {
    case loading
    case ready
    /// 隔离规则没准备好，快照不显示。带一句给用户看的原因。
    case unavailable(String)
}

/// 在隔离的 `WKWebView` 里展示不可信的剪藏快照。
///
/// 快照是从任意网页渲染出来的，一律按不可信内容对待。这里给出的隔离有五条：
///
/// 1. 禁脚本：`allowsContentJavaScript = false`，快照本身还带 `default-src 'none'` 的 CSP。
/// 2. 禁外网请求：`WKContentRuleList` 拦掉所有 http / https / ws / ftp / file 请求。
/// 3. 禁弹窗：`createWebViewWith` 恒返回 nil，JavaScript 不能开窗。
/// 4. 禁导航：只放行宿主自己发起的 `about:blank` 载入，其余导航一律取消。
/// 5. 不授予文件权限：走 `loadHTMLString(_:baseURL: nil)`，不用 `loadFileURL`。
///
/// 规则列表编译是异步的。编译失败时**不建视图、不加载**，改为显示「打不开」的可见提示，
/// 给出「重试」与切到「阅读版」的引导；旧任务（换 HTML、点重试、视图已拆）不能覆盖新状态。
struct ClipSnapshotView: View {
    let html: String

    @State private var phase: ClipSnapshotPhase = .loading
    @State private var attempt = 0

    init(html: String) {
        self.html = html
    }

    var body: some View {
        ZStack {
            ClipSnapshotHost(html: html, attempt: attempt) { next in
                if next != phase { phase = next }
            }
            if case .unavailable(let reason) = phase {
                unavailable(reason: reason)
            }
        }
    }

    // MARK: - 隔离失败提示

    private func unavailable(reason: String) -> some View {
        VStack(spacing: Tokens.Space.md) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(Tokens.ink2)
                .accessibilityHidden(true)
            Text("离线快照暂时打不开")
                .font(.system(size: Tokens.TypeScale.title.size, weight: .semibold))
                .foregroundStyle(Tokens.ink)
            Text(reason)
                .font(.system(size: Tokens.TypeScale.body.size))
                .foregroundStyle(Tokens.ink2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text("可以先切到「阅读版」看正文。快照已经存在本地，重试或重启后再打开不会丢。")
                .font(.system(size: Tokens.TypeScale.label.size))
                .foregroundStyle(Tokens.ink2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("重试") {
                phase = .loading
                attempt += 1
            }
            .controlSize(.regular)
            .help("重新初始化快照隔离规则并载入快照")
        }
        .padding(Tokens.Space.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Tokens.paper)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("离线快照暂时打不开")
    }

    // MARK: - 协调器

    /// 跨异步编译维护容器与视图。视图创建晚于 `makeNSView`，期间的 HTML 变化以最后一次为准。
    @MainActor
    final class Coordinator {
        typealias WebViewFactory = @MainActor () async -> ClipSnapshotWebView?

        /// 状态回调。由宿主在每次布局时刷新，不缓存过期闭包。
        var onPhase: (ClipSnapshotPhase) -> Void

        private let makeWebView: WebViewFactory
        private weak var container: NSView?
        private var webView: ClipSnapshotWebView?
        private var buildTask: Task<Void, Never>?
        private var lastHTML: String?
        private var lastAttempt: Int?
        private var generation = 0

        init(
            onPhase: @escaping (ClipSnapshotPhase) -> Void = { _ in },
            makeWebView: @escaping WebViewFactory = { await ClipSnapshotWebView.make() }
        ) {
            self.onPhase = onPhase
            self.makeWebView = makeWebView
        }

        func attach(to container: NSView, html: String) {
            self.container = container
            load(html: html, attempt: 0)
        }

        func update(html: String, attempt: Int) {
            guard html != lastHTML || attempt != lastAttempt else { return }
            load(html: html, attempt: attempt)
        }

        func detach() {
            generation += 1
            buildTask?.cancel()
            buildTask = nil
            webView?.tearDown()
            webView?.removeFromSuperview()
            webView = nil
            lastHTML = nil
            lastAttempt = nil
        }

        /// 当前是否已经挂着可用的快照视图（测试用）。
        var hasWebView: Bool { webView != nil }

        private func load(html: String, attempt: Int) {
            lastHTML = html
            lastAttempt = attempt
            generation += 1
            let token = generation
            if let webView {
                webView.show(html)
                report(.ready, token: token)
                return
            }
            buildTask?.cancel()
            report(.loading, token: token)
            let make = makeWebView
            buildTask = Task { @MainActor [weak self] in
                let view = await make()
                // 旧任务（换了 HTML、点了重试、视图已拆）不许覆盖当前状态。
                guard let self, self.generation == token, !Task.isCancelled, let container = self.container else {
                    view?.tearDown()
                    return
                }
                guard let view else {
                    // 隔离规则拿不到：不建视图、不加载，交给界面显示可见提示。
                    self.report(.unavailable("快照隔离规则没有初始化成功。为了不加载外部网络，这里不会显示快照。"), token: token)
                    return
                }
                view.translatesAutoresizingMaskIntoConstraints = false
                container.addSubview(view)
                NSLayoutConstraint.activate([
                    view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                    view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                    view.topAnchor.constraint(equalTo: container.topAnchor),
                    view.bottomAnchor.constraint(equalTo: container.bottomAnchor)
                ])
                self.webView = view
                view.show(html)
                self.report(.ready, token: token)
            }
        }

        /// 状态回调异步化：别在 SwiftUI 布局 / 更新周期里同步改状态；回来时再对一次代次。
        private func report(_ phase: ClipSnapshotPhase, token: Int) {
            guard generation == token else { return }
            let callback = onPhase
            Task { @MainActor [weak self] in
                guard let self, self.generation == token else { return }
                callback(phase)
            }
        }
    }
}

// MARK: - NSView 宿主

/// SwiftUI 与 `ClipSnapshotView.Coordinator` 的桥。
private struct ClipSnapshotHost: NSViewRepresentable {
    let html: String
    let attempt: Int
    let onPhase: (ClipSnapshotPhase) -> Void

    func makeCoordinator() -> ClipSnapshotView.Coordinator {
        ClipSnapshotView.Coordinator(onPhase: onPhase)
    }

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        container.wantsLayer = true
        context.coordinator.onPhase = onPhase
        context.coordinator.attach(to: container, html: html)
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onPhase = onPhase
        context.coordinator.update(html: html, attempt: attempt)
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: ClipSnapshotView.Coordinator) {
        coordinator.detach()
    }
}

// MARK: - 隔离视图

/// 隔离快照视图。`make()` 是唯一构造入口：拦截规则与禁脚本都在建视图之前装好。
@MainActor
final class ClipSnapshotWebView: WKWebView, WKNavigationDelegate, WKUIDelegate {

    private var acceptsSnapshots = false

    /// 构造一个装好隔离配置的视图。拿不到拦截规则时返回 nil（宁可不显示）。
    static func make() async -> ClipSnapshotWebView? {
        guard let ruleList = await ClipSnapshotIsolation.remoteBlockRuleList() else { return nil }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        // 禁脚本：页面内容里的脚本一行都不跑。
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.preferences.isFraudulentWebsiteWarningEnabled = false
        config.mediaTypesRequiringUserActionForPlayback = .all
        config.allowsAirPlayForMediaPlayback = false
        config.userContentController.add(ruleList)
        let view = ClipSnapshotWebView(frame: .zero, configuration: config)
        view.navigationDelegate = view
        view.uiDelegate = view
        view.allowsBackForwardNavigationGestures = false
        view.acceptsSnapshots = true
        return view
    }

    /// 载入快照。`baseURL: nil`：不给任何文件读取权限，相对地址也解析不到本地文件。
    func show(_ html: String) {
        guard acceptsSnapshots else { return }
        loadHTMLString(html, baseURL: nil)
    }

    /// 只读翻页（issue #115）：按可见高度的 85% 上下滚，边界由浏览器自己夹住。
    ///
    /// 快照禁用页面脚本（`allowsContentJavaScript = false`），但宿主发的 `evaluateJavaScript`
    /// 仍可执行（隔离规则不拦宿主，CSP `default-src 'none'` 也不拦）：只调 `window.scrollBy`，
    /// 不改 DOM、不发请求。隔离五条（禁脚本 / 禁外网 / 禁弹窗 / 禁导航 / 不授文件权限）不变。
    @discardableResult
    func pageScroll(_ direction: ClipPageScroll.Direction) -> Bool {
        guard acceptsSnapshots else { return false }
        let fraction = Double(ClipPageScroll.fraction)
        let delta = direction == .down ? fraction : -fraction
        evaluateJavaScript("window.scrollBy(0, window.innerHeight * \(delta))", completionHandler: nil)
        return true
    }

    override func keyDown(with event: NSEvent) {
        if let direction = ClipPageKeyEvent.direction(for: event), pageScroll(direction) { return }
        super.keyDown(with: event)
    }

    /// 拆掉代理与加载，供视图移除时调用。
    func tearDown() {
        acceptsSnapshots = false
        stopLoading()
        navigationDelegate = nil
        uiDelegate = nil
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // 只放行宿主自己发起的 about:blank 载入（loadHTMLString）。链接点击、meta refresh、
        // 子框架导航，以及任何指向网络协议的导航全部取消。
        guard acceptsSnapshots,
              let url = navigationAction.request.url,
              url.scheme?.lowercased() == "about",
              navigationAction.navigationType == .other,
              navigationAction.targetFrame?.isMainFrame == true,
              navigationAction.sourceFrame.isMainFrame
        else {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let scheme = navigationResponse.response.url?.scheme?.lowercased() ?? ""
        decisionHandler(scheme == "about" ? .allow : .cancel)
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

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.deny)
    }
}

// MARK: - 拦截规则

/// 快照视图的出网拦截规则。编译一次、进程内缓存。
@MainActor
enum ClipSnapshotIsolation {

    static let ruleIdentifier = "silvics-clip-snapshot-block-remote-v2"

    /// 拦掉每一种会出网的协议。`about:` / `data:` / `blob:` 不拦：快照的一部分。
    ///
    /// WebKit 的内容拦截正则不支持 `|` 分支，每个协议写一条独立规则。
    static let ruleJSON = #"["#
        + #"{"trigger":{"url-filter":"^https://"},"action":{"type":"block"}},"#
        + #"{"trigger":{"url-filter":"^http://"},"action":{"type":"block"}},"#
        + #"{"trigger":{"url-filter":"^wss://"},"action":{"type":"block"}},"#
        + #"{"trigger":{"url-filter":"^ws://"},"action":{"type":"block"}},"#
        + #"{"trigger":{"url-filter":"^ftp://"},"action":{"type":"block"}},"#
        + #"{"trigger":{"url-filter":"^file://"},"action":{"type":"block"}}"#
        + #"]"#

    private static var cachedRuleList: WKContentRuleList?
    private static var compilingTask: Task<WKContentRuleList?, Never>?
    /// 上一次编译失败的原因。只用来诊断，不做界面文案。
    private(set) static var lastError: String?

    static func remoteBlockRuleList() async -> WKContentRuleList? {
        if let cachedRuleList { return cachedRuleList }
        if let compilingTask { return await compilingTask.value }
        let json = ruleJSON
        let identifier = ruleIdentifier
        let task = Task<(WKContentRuleList?, String?), Never> { @MainActor in
            await withCheckedContinuation { (continuation: CheckedContinuation<(WKContentRuleList?, String?), Never>) in
                guard let store = WKContentRuleListStore.default() else {
                    continuation.resume(returning: (nil, "WKContentRuleListStore.default() 不可用"))
                    return
                }
                store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: json) { list, error in
                    continuation.resume(returning: (list, error.map { "\($0)" }))
                }
            }
        }
        compilingTask = Task { (await task.value).0 }
        let (list, error) = await task.value
        lastError = list == nil ? (error ?? "未知原因") : nil
        cachedRuleList = list
        compilingTask = nil
        return list
    }
}
