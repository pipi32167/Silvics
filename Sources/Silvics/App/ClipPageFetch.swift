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

        var renderFailure: String?
        do {
            let captured = try await render(url, settings)
            try Task.checkCancellation()
            let page = ClipPage(url: captured.finalURL, html: captured.renderedHTML)
            do {
                let ingest = try ClipIngest.outcome(fromPage: page)
                var warnings: [String] = []
                if !captured.missingResources.isEmpty {
                    warnings.append(
                        "原版快照有 \(captured.missingResources.count) 个资源（图片、样式或字体）没拿到，离线打开时这些地方会留空。"
                    )
                }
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
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            renderFailure = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }

        // 退回静态 HTML 抽取：正文照常预览与保存，原版快照这一篇没有。
        let page = try await staticPage(trimmed, settings: settings, fetch: fetch)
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

    private static func staticPage(
        _ raw: String,
        settings: ClipSettings,
        fetch: StaticFetch
    ) async throws -> ClipPage {
        switch await fetch(raw, settings.fetchTimeout) {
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
