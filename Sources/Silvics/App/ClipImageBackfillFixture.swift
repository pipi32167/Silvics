#if DEBUG
import AppKit
import Foundation

/// issue #115 微信懒加载图片补抓的取证夹具（仅 DEBUG，不联网）。
///
/// 供 `DebugCapture` 的截图场景与宿主 XCTest 共用；不写真实库、不访问真实偏好。
/// 场景由两态组成：
/// - **before**：一篇老剪藏，正文里仍是微信 `data-src` 对应的远程图片，原版快照是旧版
///   `src=data:image/svg+xml` 占位 + `data-src` 远程地址（原版里只看得到微信的灰底转圈占位）。
/// - **after**：走一次真实的 `AppState.refreshClipSnapshot`（渲染与图片下载换成桩），
///   原版快照换成内联真图，正文里的远程地址换成本地附件路径，阅读版能看到图。
///
/// 接线示例（`DebugCapture.applyPanelFlag` 里）：
/// ```swift
/// case "issue115-images":
///     ClipImageBackfillFixture.seedForCapture(app)
/// ```
/// 需要 after 态时，在 `SILVICS_SELFTEST=issue115-images-backfill` 里调用
/// `await ClipImageBackfillFixture.backfill(app)` 后再 `capture(...)`。
@MainActor
enum ClipImageBackfillFixture {

    static let title = "微信文章图片补抓演示"
    static let url = "https://mp.weixin.qq.com/s/issue115-demo"
    static let imageURL = "https://mmbiz.qpic.cn/issue115-demo/640?wx_fmt=png&from=appmsg"
    static let imageAlt = "示意图"

    /// 正文里除了图片地址之外，用户文字与批注引文都在这几段里；补抓前后必须一字不改。
    static let body: String = """
    一、新自由主义沙盘与对象化的“人”

    上世纪 60 年代，由教师梅布尔·阿迪斯（Mabel Addis）和程序员威廉·麦凯（William McKay）共同创作的纯文本策略模拟游戏《苏美尔游戏》（The Sumerian Game，1964），奠定了模拟经营游戏的最初特征。

    ![](\(imageURL))

    图片下方正文与批注锚点保持不变。
    """

    /// 摆好改前现场：老剪藏（正文是远程图片）+ 旧版占位快照。返回选中的剪藏。
    @discardableResult
    static func seedForCapture(_ app: AppState) -> Note? {
        let clip: Note
        if let existing = app.clipSummaries.first(where: { $0.title == title }),
           let note = (try? app.repo.clip(id: existing.id)) {
            clip = note
        } else if let created = try? app.repo.createClip(ClipDraft(
            url: url,
            title: title,
            sourceTitle: title,
            site: "BioArt",
            author: "Nature Portfolio",
            published: "2026-03-11",
            body: body,
            summary: "微信懒加载 data-src 图片在阅读版与原版里的修复演示。",
            tags: ["剪藏"],
            status: .unread,
            aiState: .done
        )) {
            clip = created
        } else {
            return nil
        }

        // 旧快照：微信渲染后 `<img src=data:image/svg+xml 占位 data-src=真实地址>`，
        // 旧版内联器没认 data-src，离线打开只剩灰底加载环。
        try? ClipSnapshotStore.save(
            html: legacySnapshotHTML(),
            noteID: clip.id,
            vaultURL: app.repo.vaultURL
        )
        app.refreshClips()
        app.selectModule(.clips)
        app.applyScope(.clip(.all))
        app.select(clip.id)
        return clip
    }

    /// 用桩走一次真实的「补抓原版 + 补抓正文图片」。不联网、不建 `WKWebView`。
    ///
    /// - Returns: 是否真的启动并完成了一次补抓（`refreshClipSnapshot` 的返回值）。
    @discardableResult
    static func backfill(_ app: AppState) async -> Bool {
        guard let clip = app.clipSummaries.first(where: { $0.title == title }).flatMap({
            try? app.repo.clip(id: $0.id)
        }) else { return false }

        let png = fixturePNG()
        let targetURL = imageURL
        let snapshot = afterSnapshotHTML(png: png)

        let previousRender = app.clipWebRender
        let previousFetcher = app.clipImageFetcher
        app.clipWebRender = { url, _ in
            ClipWebCaptureResult(
                renderedHTML: snapshot,
                finalURL: url,
                snapshotHTML: snapshot,
                inlinedResources: 1,
                missingResources: []
            )
        }
        app.clipImageFetcher = ClipImageBackfillFixtureImageFetcher(url: targetURL, data: png)
        defer {
            app.clipWebRender = previousRender
            app.clipImageFetcher = previousFetcher
        }
        let started = await app.refreshClipSnapshot(id: clip.id)
        app.select(clip.id)
        return started
    }

    // MARK: - 夹具图片与快照

    private static func fixturePNG() -> Data {
        let width = 720
        let height = 405
        if let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) {
            rep.size = NSSize(width: width, height: height)
            NSGraphicsContext.saveGraphicsState()
            if let context = NSGraphicsContext(bitmapImageRep: rep) {
                NSGraphicsContext.current = context
                NSColor(calibratedRed: 0.85, green: 0.91, blue: 0.87, alpha: 1).setFill()
                NSRect(x: 0, y: 0, width: width, height: height).fill()
                NSColor(calibratedRed: 0.24, green: 0.36, blue: 0.29, alpha: 1).setFill()
                NSRect(x: 48, y: 48, width: width - 96, height: height - 96).fill()
                let text = "issue #115 · 图片已存到本地" as NSString
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 32, weight: .semibold),
                    .foregroundColor: NSColor.white,
                ]
                let size = text.size(withAttributes: attrs)
                text.draw(
                    at: NSPoint(x: (CGFloat(width) - size.width) / 2, y: (CGFloat(height) - size.height) / 2),
                    withAttributes: attrs
                )
                context.flushGraphics()
            }
            NSGraphicsContext.restoreGraphicsState()
            if let data = rep.representation(using: .png, properties: [:]) { return data }
        }
        // 兜底：1×1 透明 PNG（正常不会走到）。
        return Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!
    }

    private static let placeholderSVG = "data:image/svg+xml,%3Csvg%20width='1'%20height='1'%20xmlns='http://www.w3.org/2000/svg'%3E%3Crect%20width='1'%20height='1'%20fill='%23000000'%20fill-opacity='0'/%3E%3C/svg%3E"

    /// 微信加载环背景（与真实页面 `.js_img_placeholder` 的 computed background 同形）。
    private static let spinnerBackground = "url(\"data:image/svg+xml,%3Csvg width='80px' height='80px' viewBox='0 0 80 80' xmlns='http://www.w3.org/2000/svg'%3E%3Ccircle cx='40' cy='40' r='30' fill='none' stroke='%23cfcfcf' stroke-width='7' stroke-dasharray='120 70'/%3E%3C/svg%3E\")"

    private static func legacySnapshotHTML() -> String {
        let escapedURL = imageURL.replacingOccurrences(of: "&", with: "&amp;")
        return """
        <!DOCTYPE html><html lang="zh"><head><meta charset="utf-8"><title>\(title) · 旧版占位快照</title>
        <style>
        body{margin:0;padding:28px 34px;font-family:-apple-system,"PingFang SC",sans-serif;background:#fff;color:#3e3e3e;line-height:1.75}
        h1{font-size:22px;line-height:1.4;margin:0 0 16px}
        p{margin:0 0 16px}
        .js_img_placeholder{display:block;width:100%;aspect-ratio:16/9;background:#f7f7f7 \(spinnerBackground) center/80px 80px no-repeat;border-radius:8px}
        </style></head>
        <body><article>
        <h1>一、新自由主义沙盘与对象化的“人”</h1>
        <p>上世纪 60 年代，由教师梅布尔·阿迪斯（Mabel Addis）和程序员威廉·麦凯（William McKay）共同创作的纯文本策略模拟游戏《苏美尔游戏》（The Sumerian Game，1964），奠定了模拟经营游戏的最初特征。</p>
        <img class="rich_pages wxw-img js_img_placeholder wx_img_placeholder" src="\(placeholderSVG)" data-src="\(escapedURL)" alt="\(imageAlt)">
        <p>图片下方正文与批注锚点保持不变。</p>
        </article></body></html>
        """
    }

    private static func afterSnapshotHTML(png: Data) -> String {
        let base64 = png.base64EncodedString()
        return """
        <!DOCTYPE html><html lang="zh"><head><meta charset="utf-8"><title>\(title) · 原版</title>
        <style>
        body{margin:0;padding:28px 34px;font-family:-apple-system,"PingFang SC",sans-serif;background:#fff;color:#3e3e3e;line-height:1.75}
        h1{font-size:22px;line-height:1.4;margin:0 0 16px}
        p{margin:0 0 16px}
        img{display:block;width:100%;height:auto;border-radius:8px}
        </style></head>
        <body><article>
        <h1>一、新自由主义沙盘与对象化的“人”</h1>
        <p>上世纪 60 年代，由教师梅布尔·阿迪斯（Mabel Addis）和程序员威廉·麦凯（William McKay）共同创作的纯文本策略模拟游戏《苏美尔游戏》（The Sumerian Game，1964），奠定了模拟经营游戏的最初特征。</p>
        <img src="data:image/png;base64,\(base64)" alt="\(imageAlt)">
        <p>图片下方正文与批注锚点保持不变。</p>
        </article></body></html>
        """
    }
}

/// 夹具用的假图片下载器（只有夹具那一个地址能成功）。
private final class ClipImageBackfillFixtureImageFetcher: ClipImageFetching, @unchecked Sendable {
    let url: String
    let data: Data

    init(url: String, data: Data) {
        self.url = url
        self.data = data
    }

    func fetchImage(from url: URL, maxBytes: Int) async -> ClipImageResponse {
        guard url.absoluteString == self.url, data.count <= maxBytes else {
            return .failed("夹具没有配这个地址")
        }
        return .image(data: data, contentType: "image/png")
    }
}
#endif
