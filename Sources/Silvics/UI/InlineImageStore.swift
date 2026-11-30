import AppKit

/// 内联图片的解码缓存。
///
/// 解码是真开销（一张截图要十几毫秒），而 `drawBackground(in:)` 每次滚动、每次重排都会重画，
/// 所以按 **(路径, 修改时间, 目标尺寸)** 缓存**已经缩放好的位图**，每帧只做一次合成。
/// 缓存上限 32 张 / 64 MB，超了丢最旧的。
///
/// 跨笔记共用一份：同一篇常来回切，切一次就清缓存等于每次都重解码。
/// 换 vault 必须 `clear()` —— 路径还在，但内容已经换成另一份库的文件了。
final class InlineImageStore {

    static let maxCount = 32
    static let maxBytes = 64 * 1024 * 1024

    /// 全 App 一份。只在主线程读写（绘制与样式重排都在主线程）。
    nonisolated(unsafe) static let shared = InlineImageStore()

    private struct Entry {
        var image: NSImage
        var cost: Int
    }

    private var images: [String: Entry] = [:]
    /// 插入顺序，用来丢最旧的。
    private var order: [String] = []
    private var bytes = 0
    private var naturalSizes: [String: NSSize] = [:]

    // MARK: - 取图

    /// 图片文件的原始尺寸。解不出来（损坏、不是图片）返回 nil —— 调用方维持 alt 文字。
    func naturalSize(for url: URL) -> NSSize? {
        let key = signature(of: url)
        if let cached = naturalSizes[key] { return cached }
        guard let image = NSImage(contentsOf: url) else { return nil }
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        if naturalSizes.count > Self.maxCount { naturalSizes.removeAll(keepingCapacity: true) }
        naturalSizes[key] = size
        return size
    }

    /// 按目标尺寸取一张画好的位图。`scale` 是屏幕倍率（Retina 传 2）。
    func image(for paragraph: InlineImageParagraph, scale: CGFloat) -> NSImage? {
        let key = cacheKey(for: paragraph)
        if let entry = images[key] { return entry.image }
        guard let source = NSImage(contentsOf: paragraph.fileURL),
              let rendered = Self.render(source, to: paragraph.displaySize, scale: max(1, scale))
        else { return nil }
        insert(rendered, cost: Self.cost(of: paragraph.displaySize, scale: max(1, scale)), key: key)
        return rendered
    }

    /// 换 vault 时清空。
    func clear() {
        images.removeAll(keepingCapacity: true)
        order.removeAll(keepingCapacity: true)
        naturalSizes.removeAll(keepingCapacity: true)
        bytes = 0
    }

    // MARK: - 缓存内部

    /// 缓存键：(路径, 修改时间 + 大小, 目标尺寸)。任一变了就重新解码。
    private func cacheKey(for paragraph: InlineImageParagraph) -> String {
        let width = Int(paragraph.displaySize.width.rounded())
        let height = Int(paragraph.displaySize.height.rounded())
        return "\(paragraph.fileURL.path)|\(signature(of: paragraph.fileURL))|\(width)x\(height)"
    }

    /// 文件的版本标记：修改时间 + 大小。内容改了但时间没变的情况实测不存在，
    /// 加大小是为了挡住「同一秒内换文件」。
    private func signature(of url: URL) -> String {
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let stamp = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
        return "\(stamp)-\(values?.fileSize ?? 0)"
    }

    private func insert(_ image: NSImage, cost: Int, key: String) {
        if let old = images[key] { bytes -= old.cost }
        images[key] = Entry(image: image, cost: cost)
        order.removeAll { $0 == key }
        order.append(key)
        bytes += cost
        while images.count > Self.maxCount || bytes > Self.maxBytes {
            guard let oldest = order.first else { break }
            order.removeFirst()
            if let entry = images.removeValue(forKey: oldest) { bytes -= entry.cost }
        }
    }

    private static func cost(of size: NSSize, scale: CGFloat) -> Int {
        Int(max(1, size.width * scale).rounded()) * Int(max(1, size.height * scale).rounded()) * 4
    }

    /// 把原图缩到目标尺寸画进位图。
    ///
    /// 缩放一次、存位图，比每次绘制都让 `NSImage.draw(in:)` 现场缩省得多；
    /// 位图按屏幕倍率给像素，Retina 上也不糊。
    private static func render(_ source: NSImage, to size: NSSize, scale: CGFloat) -> NSImage? {
        guard size.width >= 1, size.height >= 1 else { return nil }
        let pixelsWide = Int((size.width * scale).rounded())
        let pixelsHigh = Int((size.height * scale).rounded())
        guard pixelsWide > 0, pixelsHigh > 0,
              let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: pixelsWide,
                pixelsHigh: pixelsHigh,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
              ) else { return nil }
        rep.size = size

        NSGraphicsContext.saveGraphicsState()
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else {
            NSGraphicsContext.restoreGraphicsState()
            return nil
        }
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        source.draw(
            in: NSRect(origin: .zero, size: size),
            from: .zero,
            operation: .sourceOver,
            fraction: 1
        )
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()

        let rendered = NSImage(size: size)
        rendered.addRepresentation(rep)
        return rendered
    }
}
