import CryptoKit
import Foundation

/// 一张远程图片取回来的结果。
enum ClipImageResponse: Equatable {
    case image(data: Data, contentType: String)
    /// 响应回来了，但不是图片（最常见的是登录墙或错误页返回 `text/html`）。
    case notImage(contentType: String)
    case tooLarge(Int)
    case failed(String)
}

/// 取一张远程图片。
///
/// 抽成协议是为了单测注入假 HTTP：**单测不许真联网**。
protocol ClipImageFetching {
    func fetchImage(from url: URL, maxBytes: Int) async -> ClipImageResponse
}

/// 真实实现。只发 GET，带浏览器 UA —— 有些 CDN 对空 UA 直接 403。
struct URLSessionClipImageFetcher: ClipImageFetching {
    var timeout: TimeInterval = 10
    var session: URLSession = .shared

    func fetchImage(from url: URL, maxBytes: Int) async -> ClipImageResponse {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return .failed("只支持 http(s)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeout
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return .failed("响应不是 HTTP") }
            guard (200..<300).contains(http.statusCode) else { return .failed("HTTP \(http.statusCode)") }
            let contentType = (http.mimeType ?? "").lowercased()
            guard contentType.hasPrefix("image/") else { return .notImage(contentType: contentType) }
            // 服务器自报的长度先看一眼，能省掉一次整篇下载；报少了再按实际字节数兜底。
            if http.expectedContentLength > Int64(maxBytes) { return .tooLarge(Int(http.expectedContentLength)) }
            guard data.count <= maxBytes else { return .tooLarge(data.count) }
            guard !data.isEmpty else { return .failed("空响应") }
            return .image(data: data, contentType: contentType)
        } catch let error as URLError where error.code == .timedOut {
            return .failed("超时")
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}

/// 保存剪藏时把正文里的远程图片落到本地 vault。
///
/// 正文是唯一真相：图片下载完必须把正文里的地址改成本地路径，否则断网、换设备、导出
/// Markdown 之后图就没了。
///
/// 存储：`<vault>/attachments/<note-id>/<url 的 sha256 前 16 位>.<ext>`。
/// 文件名只由地址决定，所以同一张图重复保存不会重复下载；文件已存在就直接复用。
/// 正文写相对 vault 的路径（`attachments/<note-id>/<名字>.<ext>`），与笔记文件同一层真相。
///
/// 边界：单张 10 MB、一次保存最多下 20 张、总预算 15 s。任何一张失败都只记日志，
/// 正文保留原远程地址，保存照常进行 —— 一张图不能让整次保存失败。
///
/// 附件不参与 `VaultFormat`：manifest 只收录笔记与 AI 会话，`verify()` 也只看笔记目录，
/// 所以多一个 `attachments/` 目录不会报漂移。它们跟着 vault 一起被备份与 git 同步。
enum ClipAttachments {

    static let dirName = "attachments"
    /// 单张上限。
    static let maxBytes = 10 * 1024 * 1024
    /// 一次保存最多下几张。
    static let maxImages = 20
    /// 一次保存的总预算（秒）。
    static let budget: TimeInterval = 15

    /// Markdown 图片：`![alt](url)`。也认 `<url>` 与 `"标题"`。
    /// 只抓 http(s)；`alt` 不参与替换，原样保留。第 2 个捕获组是「地址连同可能有的尖括号」，
    /// 整个换掉才不会在正文里留下 `<>`。
    static let imagePattern =
        #"!\[([^\]\n]*)\]\(\s*(<?https?://[^)\s<>"]+>?)(?:\s+"[^"\n]*")?\s*\)"#

    /// 尖括号只是 Markdown 的写法，取地址时要去掉。
    static func stripBrackets(_ token: String) -> String {
        var value = token
        if value.hasPrefix("<") { value.removeFirst() }
        if value.hasSuffix(">") { value.removeLast() }
        return value
    }

    /// 一次保存的结果。`skipped` 只给人看，不拦保存。
    struct Result: Equatable {
        var body: String
        var downloaded: Int = 0
        var reused: Int = 0
        var skipped: [String] = []
        /// 本次调用新写到磁盘的相对 vault 路径。
        /// 任务在途中笔记被删除时，调用方据此把刚落的文件清掉，不留孤儿附件。
        var createdFiles: [String] = []
    }

    /// 正文里是否还有可下载的远程图片（`![](http…)`）。
    static func hasRemoteImages(_ body: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: imagePattern) else { return false }
        let range = NSRange(location: 0, length: (body as NSString).length)
        return regex.firstMatch(in: body, options: [], range: range) != nil
    }

    /// 把正文里的远程图片换成本地路径。**不抛错**：失败与超预算都只是保留原地址。
    static func localize(
        body: String,
        noteID: String,
        vaultURL: URL,
        fetcher: any ClipImageFetching = URLSessionClipImageFetcher(),
        now: () -> Date = Date.init
    ) async -> Result {
        var result = Result(body: body)
        guard let regex = try? NSRegularExpression(pattern: imagePattern) else { return result }

        let text = body as NSString
        let matches = regex.matches(in: body, range: NSRange(location: 0, length: text.length))
        guard !matches.isEmpty else { return result }

        let deadline = now().addingTimeInterval(budget)
        let dir = directory(noteID: noteID, vaultURL: vaultURL)

        // 地址 → 本地路径。同一个地址出现两次只下一次：第二次直接命中同一个文件。
        var resolved: [String: String] = [:]
        for match in matches {
            let range = match.range(at: 2)
            guard range.location != NSNotFound else { continue }
            let raw = stripBrackets(text.substring(with: range))
            if resolved[raw] != nil { continue }
            guard let url = URL(string: raw) else { continue }

            switch await resolve(
                url: url,
                dir: dir,
                fetcher: fetcher,
                deadline: deadline,
                sofar: result.downloaded,
                now: now
            ) {
            case .stored(let path):
                resolved[raw] = path
                result.downloaded += 1
                result.createdFiles.append(path)
            case .reused(let path):
                resolved[raw] = path
                result.reused += 1
            case .skipped(let reason):
                result.skipped.append("\(shortForm(url))：\(reason)")
                DebugLog.write("[clip-images] 跳过 \(shortForm(url))：\(reason)")
            }
        }

        guard !resolved.isEmpty else { return result }

        // 倒着替换：前面匹配的 range 不受后面替换影响。
        let out = NSMutableString(string: body)
        for match in matches.reversed() {
            let range = match.range(at: 2)
            guard range.location != NSNotFound else { continue }
            if let path = resolved[stripBrackets(text.substring(with: range))] {
                out.replaceCharacters(in: range, with: path)
            }
        }
        result.body = out as String
        return result
    }

    /// 一篇笔记的附件目录：`<vault>/attachments/<note-id>/`。
    static func directory(noteID: String, vaultURL: URL) -> URL {
        vaultURL
            .appendingPathComponent(dirName, isDirectory: true)
            .appendingPathComponent(noteID, isDirectory: true)
    }

    // MARK: - 一张图

    private enum Resolution {
        case stored(String)
        case reused(String)
        case skipped(String)
    }

    private static func resolve(
        url: URL,
        dir: URL,
        fetcher: any ClipImageFetching,
        deadline: Date,
        sofar: Int,
        now: () -> Date
    ) async -> Resolution {
        let hash = digest(url.absoluteString)

        // 幂等：文件已经在，就不碰网络。
        if let existing = existingFile(hash: hash, in: dir) {
            return .reused(relativePath(dir: dir, name: existing))
        }
        guard now() <= deadline else { return .skipped("超过本次保存的 \(Int(budget)) s 预算") }
        guard sofar < maxImages else { return .skipped("超过单次最多 \(maxImages) 张") }

        switch await fetcher.fetchImage(from: url, maxBytes: maxBytes) {
        case .failed(let reason):
            return .skipped(reason)
        case .notImage(let type):
            return .skipped("不是图片（\(type.isEmpty ? "没报 Content-Type" : type)）")
        case .tooLarge(let bytes):
            return .skipped(String(format: "超过 %.1f MB", Double(bytes) / 1024 / 1024))
        case .image(let data, let contentType):
            let name = "\(hash).\(fileExtension(contentType: contentType, url: url))"
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try data.write(to: dir.appendingPathComponent(name), options: .atomic)
            } catch {
                return .skipped("写文件失败：\(error.localizedDescription)")
            }
            return .stored(relativePath(dir: dir, name: name))
        }
    }

    // MARK: - 命名

    /// 地址的稳定指纹。前 16 个十六进制字符，够长到不撞，也够短到能看清。
    static func digest(_ url: String) -> String {
        let sum = SHA256.hash(data: Data(url.utf8))
        return sum.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// 该地址对应的本地文件。扩展名由 Content-Type 决定，所以按前缀找。
    static func existingFile(hash: String, in dir: URL) -> String? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.sorted().first { $0.hasPrefix(hash + ".") }
    }

    /// 扩展名优先看 Content-Type；它没报或不认识时退回地址里的扩展名；都不认得就是 png。
    static func fileExtension(contentType: String, url: URL) -> String {
        switch contentType {
        case "image/png": return "png"
        case "image/jpeg", "image/jpg": return "jpg"
        case "image/gif": return "gif"
        case "image/webp": return "webp"
        case "image/svg+xml": return "svg"
        case "image/avif": return "avif"
        case "image/bmp": return "bmp"
        case "image/tiff": return "tiff"
        case "image/x-icon", "image/vnd.microsoft.icon": return "ico"
        default: break
        }
        let fromURL = url.pathExtension.lowercased()
        let known: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "svg", "avif", "bmp", "tiff", "ico"]
        guard known.contains(fromURL) else { return "png" }
        return fromURL == "jpeg" ? "jpg" : fromURL
    }

    /// 写进正文的路径：相对 vault。
    private static func relativePath(dir: URL, name: String) -> String {
        "\(dirName)/\(dir.lastPathComponent)/\(name)"
    }

    /// 日志里只写协议 + 主机 + 路径：图片地址常带签名参数，不能整条落盘。
    private static func shortForm(_ url: URL) -> String {
        guard let host = url.host else { return url.lastPathComponent }
        return "\(url.scheme ?? "https")://\(host)\(url.path)"
    }
}
