import Foundation

/// 剪藏网页抓取的编排：浏览器渲染优先，失败退回静态 HTTP 抽取。
///
/// 为什么渲染优先：
///
/// - 正文要按**渲染后**的 DOM 抽取（懒加载、脚本写入的段落都在里面），相对地址也已经绝对化。
/// - 原页快照与正文来自同一次渲染，不多抓一遍网页。只有直链 PDF 直接走静态抓取：
///   PDF 没有原页快照，省掉一次 `WKWebView` 载入。
/// - 渲染失败、超时或渲染出来抽不到正文（例如 `WKWebView` 把 PDF 当文档打开）才退回
///   `ClipFetchService.fetch`：沿用原来的静态 HTML 抽取、PDF 识别与错误文案。这条回退路会多抓一次
///   网页，但只在失败路径上发生。
///
/// 这里的两个通道都可注入：单测用桩，不建 `WKWebView`、不联网；真实通道就是
/// `ClipWebCapture.capture` 与 `ClipFetchService.fetch`。
///
/// 粘贴正文、导入文件与 PDF 不经过这里，也就不会有网页快照。
@MainActor
enum ClipPageFetch {

    /// 浏览器渲染通道。默认 `ClipWebCapture.capture`。
    typealias Render = @MainActor (_ url: URL, _ settings: ClipSettings) async throws -> ClipWebCaptureResult
    /// 静态 HTTP 抓取通道。默认 `ClipFetchService.fetch`。
    typealias StaticFetch = @MainActor (_ raw: String, _ timeout: Int) async -> Result<ClipPage, ClipFetchError>

    /// 一次网页抓取的结果：抽取好的草稿、可选的自包含原页快照、给用户看的提示。
    struct Outcome: Equatable {
        /// 与现有 `ClipIngest` 同一份产物（草稿 + 它自己的提示，如 PDF 页数截断）。
        var ingest: ClipIngest.Outcome
        /// 自包含原页快照 HTML。nil = 这次没有可保存的原版（PDF、渲染失败退静态）。
        var snapshotHTML: String?
        /// 额外提示：渲染失败退回静态、快照资源缺失等。不阻断保存。
        var warnings: [String] = []
        /// 正文是否来自浏览器渲染后的 DOM。
        var rendered: Bool = false
    }

    /// 默认渲染通道：`ClipWebCapture`，参数全部来自剪藏设置。
    static func webRender(url: URL, settings: ClipSettings) async throws -> ClipWebCaptureResult {
        try await ClipWebCapture.capture(
            url: url,
            timeout: settings.fetchTimeout,
            downloadImages: settings.downloadImages,
            preserveFonts: settings.preserveFonts
        )
    }

    /// 默认静态抓取通道。
    static func staticFetch(raw: String, timeout: Int) async -> Result<ClipPage, ClipFetchError> {
        await ClipFetchService.fetch(raw: raw, timeout: timeout)
    }

    /// 抓一个网页剪藏。纯读：不写库、不写 vault。
    ///
    /// 只接受 http / https（校验走 `ClipFetchService.request`，与原来的入口同一条口径）。
    /// X / 知乎 / 微信按网址定位目标正文：渲染与静态回退都核对目标 ID、登录与拦截页，
    /// 渲染结果疑似截断或仅摘要时先试目标容器候选、再试校验过的静态候选，保留更优结果。
    static func load(
        raw: String,
        settings: ClipSettings,
        render: Render = ClipPageFetch.webRender,
        fetch: StaticFetch = ClipPageFetch.staticFetch
    ) async throws -> Outcome {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let url: URL
        switch ClipFetchService.request(for: trimmed, timeout: settings.fetchTimeout) {
        case .failure(let error):
            throw error
        case .success(let request):
            guard let value = request.url else { throw ClipFetchError.badURL }
            url = value
        }

        // 直链 PDF：不走浏览器渲染，PDF 没有原页快照。
        if url.pathExtension.lowercased() == "pdf" {
            let page = try await staticPage(trimmed, settings: settings, fetch: fetch)
            return Outcome(ingest: try ClipIngest.outcome(fromPage: page), snapshotHTML: nil)
        }

        let siteTarget = ClipSiteTarget.parse(url)
        var renderFailure: String?
        do {
            let captured = try await render(url, settings)
            try Task.checkCancellation()
            if let target = siteTarget,
               let issue = ClipSiteCapture.inspect(
                   html: captured.renderedHTML,
                   url: captured.finalURL,
                   target: target
               ) {
                throw issue
            }
            let page = ClipPage(url: captured.finalURL, html: captured.renderedHTML)
            do {
                // 目标站点优先用捕获下来的目标容器文档抽取，避免整页里别的帖/回答/文章
                // 被抽取器选中；整页仍作为候选参与比较。通用页面只有整页一个候选。
                var candidatePages: [(page: ClipPage, isFocused: Bool)] = []
                if let target = siteTarget, !target.id.isEmpty,
                   let focused = captured.focusedHTML, !focused.isEmpty {
                    candidatePages.append((ClipPage(url: captured.finalURL, html: focused), true))
                }
                candidatePages.append((page, false))

                var ingest: ClipIngest.Outcome?
                var bestIsFocused = false
                var fullExtractionFailed = false
                var restrictedError: ClipIngest.IngestError?
                var firstError: Error?
                for entry in candidatePages {
                    do {
                        let value = try ClipIngest.outcome(fromPage: entry.page)
                        if let current = ingest {
                            if ClipSiteCapture.isBetter(value, than: current) {
                                ingest = value
                                bestIsFocused = entry.isFocused
                            }
                        } else {
                            ingest = value
                            bestIsFocused = entry.isFocused
                        }
                    } catch let error as ClipIngest.IngestError {
                        if !entry.isFocused { fullExtractionFailed = true }
                        if firstError == nil { firstError = error }
                        switch error {
                        case .loginRequired, .blocked:
                            if restrictedError == nil { restrictedError = error }
                        default:
                            break
                        }
                    } catch {
                        if !entry.isFocused { fullExtractionFailed = true }
                        if firstError == nil { firstError = error }
                    }
                }

                if ingest == nil, let restrictedError = restrictedError {
                    throw restrictedError
                }
                guard let ingest = ingest else {
                    if let firstError = firstError { throw firstError }
                    throw ClipIngest.IngestError.emptyBody
                }

                var warnings = resourceWarnings(captured)
                warnings.append(contentsOf: captured.warnings)
                if bestIsFocused && fullExtractionFailed {
                    warnings.append("整页抽取没有拿到目标正文，已改用目标条目的正文容器抽取。")
                }

                if let target = siteTarget, ClipSiteCapture.needsBetterCandidate(ingest.quality) {
                    try Task.checkCancellation()
                    var betterStatic: ClipIngest.Outcome?
                    do {
                        let staticResult = try await validatedStaticPage(
                            raw: trimmed,
                            settings: settings,
                            fetch: fetch,
                            target: target
                        )
                        try Task.checkCancellation()
                        if !staticResult.isPDF {
                            betterStatic = try? ClipIngest.outcome(fromPage: staticResult)
                        }
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        betterStatic = nil
                    }
                    if let candidate = betterStatic, ClipSiteCapture.isBetter(candidate, than: ingest) {
                        var fallbackWarnings = [
                            "渲染结果疑似不完整，正文改用静态页面抽取；原版快照未保存，保存后可在剪藏资料里点「补抓原版」再试。"
                        ]
                        if let degraded = ClipSiteCapture.degradedWarning(for: candidate.quality) {
                            fallbackWarnings.append(degraded)
                        }
                        fallbackWarnings.append(contentsOf: captured.warnings)
                        return Outcome(
                            ingest: candidate,
                            snapshotHTML: nil,
                            warnings: fallbackWarnings,
                            rendered: false
                        )
                    }
                }

                try Task.checkCancellation()
                return Outcome(
                    ingest: ingest,
                    snapshotHTML: captured.snapshotHTML,
                    warnings: warnings,
                    rendered: true
                )
            } catch ClipIngest.IngestError.emptyBody {
                // 渲染出来了但没有可抽取的正文（最典型的是 WKWebView 把 PDF 当文档打开）：
                // 交给静态抓取识别，走 PDF 流程或给出原来的提示。
                renderFailure = "渲染后没有可抽取的正文"
            } catch let error as ClipIngest.IngestError {
                switch error {
                case .loginRequired, .blocked:
                    // 抽取层已确认是登录墙/拦截页：直接报本地化错误，不再探测静态页。
                    throw error
                default:
                    renderFailure = error.errorDescription ?? error.localizedDescription
                }
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as ClipIngest.IngestError {
            if Task.isCancelled { throw CancellationError() }
            switch error {
            case .loginRequired, .blocked:
                // 抽取层确认是登录墙/拦截页：直接报本地化错误，静态页也不再探测。
                throw error
            default:
                renderFailure = error.errorDescription ?? error.localizedDescription
            }
        } catch let error as ClipWebCaptureError {
            if Task.isCancelled || error == .cancelled {
                throw CancellationError()
            }
            if let target = siteTarget {
                let normalized = ClipSiteCapture.normalizedRenderError(error, target: target)
                if ClipSiteCapture.isRestricted(normalized, target: target) {
                    // 登录墙 / 验证页 / 已删除：不再额外探测静态页面。
                    throw normalized
                }
                renderFailure = normalized.errorDescription ?? normalized.localizedDescription
            } else {
                renderFailure = error.errorDescription ?? error.localizedDescription
            }
        } catch {
            if Task.isCancelled { throw CancellationError() }
            renderFailure = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }

        // 站点目标页的静态回退：必须核对最终地址、目标正文证据与登录/拦截页。
        if let target = siteTarget {
            let page = try await validatedStaticPage(raw: trimmed, settings: settings, fetch: fetch, target: target)
            try Task.checkCancellation()
            if page.isPDF {
                return Outcome(ingest: try ClipIngest.outcome(fromPage: page), snapshotHTML: nil)
            }
            let ingest = try ClipIngest.outcome(fromPage: page)
            var warnings: [String] = []
            let reason = renderFailure ?? "浏览器渲染不可用"
            warnings.append(
                "浏览器渲染失败（\(reason)），正文改用静态 HTML 抽取；原版快照未保存，保存后可在剪藏资料里点「补抓原版」再试。"
            )
            if let degraded = ClipSiteCapture.degradedWarning(for: ingest.quality) {
                warnings.append(degraded)
            }
            try Task.checkCancellation()
            return Outcome(ingest: ingest, snapshotHTML: nil, warnings: warnings, rendered: false)
        }

        // 通用页面沿用原有的静态 HTML 回退：正文照常预览与保存，原版快照这一篇没有。
        let page = try await staticPage(trimmed, settings: settings, fetch: fetch)
        try Task.checkCancellation()
        let ingest = try ClipIngest.outcome(fromPage: page)
        var warnings: [String] = []
        if !page.isPDF {
            let reason = renderFailure ?? "浏览器渲染不可用"
            warnings.append(
                "浏览器渲染失败（\(reason)），正文改用静态 HTML 抽取；原版快照未保存，保存后可在剪藏资料里点「补抓原版」再试。"
            )
        }
        return Outcome(ingest: ingest, snapshotHTML: nil, warnings: warnings, rendered: false)
    }

    private static func resourceWarnings(_ captured: ClipWebCaptureResult) -> [String] {
        guard !captured.missingResources.isEmpty else { return [] }
        return [
            "原版快照有 \(captured.missingResources.count) 个资源（图片、样式或字体）没拿到，离线打开时这些地方会留空。"
        ]
    }

    /// 静态抓取 + 目标页安全校验。校验失败会抛本地化错误，不把登录页/错帖当成功。
    private static func validatedStaticPage(
        raw: String,
        settings: ClipSettings,
        fetch: StaticFetch,
        target: ClipSiteTarget
    ) async throws -> ClipPage {
        try Task.checkCancellation()
        let result = await fetch(raw, settings.fetchTimeout)
        try Task.checkCancellation()
        switch result {
        case .failure(let error):
            throw ClipSiteCapture.localizedStaticError(error, site: target.site)
        case .success(let page):
            guard !page.isPDF else { return page }
            if let issue = ClipSiteCapture.inspect(html: page.html, url: page.url, target: target) {
                throw issue
            }
            return page
        }
    }

    private static func staticPage(
        _ raw: String,
        settings: ClipSettings,
        fetch: StaticFetch
    ) async throws -> ClipPage {
        try Task.checkCancellation()
        let result = await fetch(raw, settings.fetchTimeout)
        try Task.checkCancellation()
        switch result {
        case .success(let page):
            return page
        case .failure(let error):
            throw error
        }
    }
}

// MARK: - 补抓原版

/// 一篇剪藏「补抓原版」的当前状态。只活在本进程，不落盘、不进 vault。
struct ClipSnapshotRefresh: Equatable {
    /// 正在抓。同一篇进行中时重复点击不启动第二次。
    var isRunning: Bool = false
    /// 成功补抓过几次。界面按它知道「原版已更新」，也用来驱动快照视图重读磁盘上的快照。
    var completedRevision: Int = 0
    /// 最近一次失败的原因（给人看）。成功后清空。
    var failure: String?
    /// 成功后附带的降级提示（比如有资源没抓到、正文图片只存下一部分）。失败或未开始时为 nil。
    var warning: String?
    /// 最近一次成功补抓时，正文里存到本地（含复用已有文件）的图片张数。
    var localizedImages: Int = 0
    /// 最近一次成功补抓时，正文里没能存到本地的图片张数。
    var skippedImages: Int = 0
}

/// 一篇剪藏能不能「补抓原版」，以及要抓哪个地址。
///
/// 无网址的剪藏（粘贴、导入文件、PDF 文件）与 PDF 链接都不提供入口，也不接受误操作。
enum ClipSnapshotTarget {

    /// 可重抓的 http(s) 地址。无地址、非 http(s)、PDF 链接一律 nil。
    static func url(for note: Note) -> URL? {
        guard let raw = rawURL(for: note),
              ClipURL.normalized(raw) != nil,
              let url = URL(string: raw)
        else { return nil }
        guard url.pathExtension.lowercased() != "pdf" else { return nil }
        return url
    }

    /// 这篇剪藏是 PDF 链接（有 http(s) 网址，但指向 `.pdf`）。界面据此说明为什么不提供入口。
    static func isPDFLink(_ note: Note) -> Bool {
        guard let raw = rawURL(for: note),
              ClipURL.normalized(raw) != nil,
              let url = URL(string: raw)
        else { return false }
        return url.pathExtension.lowercased() == "pdf"
    }

    /// 不提供「补抓原版」的原因，给人看。可重抓时为 nil。
    static func unavailableReason(for note: Note) -> String? {
        guard let raw = rawURL(for: note) else {
            return "这篇剪藏没有网址（粘贴或文件导入），没有原版可抓。"
        }
        guard ClipURL.normalized(raw) != nil, URL(string: raw) != nil else {
            return "这篇剪藏的网址不是 http(s) 链接，不能重抓原版。"
        }
        if isPDFLink(note) { return "PDF 剪藏没有原版快照。" }
        return nil
    }

    private static func rawURL(for note: Note) -> String? {
        guard note.type == NoteTypes.clipID else { return nil }
        let raw = (note.metaFields[ClipFields.url] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? nil : raw
    }
}

// MARK: - 阅读档位

extension ClipReadingMode {
    /// 界面上的一档名字：阅读版 / 原版 / Markdown。三模式切换界面与设置页共用。
    var label: String {
        switch self {
        case .reader: return "阅读版"
        case .original: return "原版"
        case .markdown: return "Markdown"
        }
    }
}

// MARK: - 补抓原版的状态文案

/// 补抓原版的状态文案。纯函数，两个面板（资料页、旧详情栏）共用，单测直接验。
enum ClipSnapshotRefreshText {

    struct Status: Equatable {
        var text: String
        /// true = 失败 / 降级，用警示图标与主要文字色；false = 次要文字色。
        var isWarning: Bool
    }

    /// - Parameters:
    ///   - state: 这一篇当前的补抓状态。
    ///   - hasSnapshot: 磁盘上有没有原页快照。
    /// - Returns: 要显示的一行。nil = 不用显示（空闲且没失败，也没快照）。
    static func status(_ state: ClipSnapshotRefresh, hasSnapshot: Bool) -> Status? {
        if state.isRunning {
            return Status(text: "正在重新渲染网页并保存原版快照…", isWarning: false)
        }
        if let failure = state.failure, !failure.isEmpty {
            let kept = hasSnapshot ? "原版快照还是旧的那一份，没有变。" : "这篇剪藏还没有原版快照。"
            return Status(text: "补抓失败：\(failure)。\(kept)", isWarning: true)
        }
        if state.completedRevision > 0 {
            if let warning = state.warning, !warning.isEmpty {
                return Status(text: warning, isWarning: true)
            }
            if state.localizedImages > 0 {
                return Status(
                    text: "原版快照已更新，正文有 \(state.localizedImages) 张图片已存到本地。",
                    isWarning: false
                )
            }
            return Status(text: "原版快照已更新。", isWarning: false)
        }
        if hasSnapshot {
            return Status(text: "已有原版快照，可重新抓一次。", isWarning: false)
        }
        return Status(text: "还没有原版快照。", isWarning: false)
    }
}
