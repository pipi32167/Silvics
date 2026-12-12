import Foundation

enum ClipFetchError: LocalizedError, Equatable {
    case badURL
    case blockedScheme(String)
    case http(Int)
    case notHTML(String)
    case tooLarge
    case pdfTooLarge(Int)
    case timedOut
    case offline
    case empty

    static func httpMessage(_ code: Int) -> String {
        switch code {
        case 401, 403: return "网页拒绝访问（可能需要登录）"
        case 404: return "网页不存在（404）"
        case 410: return "网页已删除（410）"
        case 429: return "请求太频繁（429），稍后再试"
        case 500...599: return "站点出错（\(code)），稍后再试"
        default: return "网页返回 \(code)"
        }
    }

    var errorDescription: String? {
        switch self {
        case .badURL: return "地址格式不对"
        case .blockedScheme(let scheme): return "只支持 http 或 https，收到 \(scheme)"
        case .http(let code): return Self.httpMessage(code)
        case .notHTML(let type): return "返回的不是网页（\(type)）"
        case .tooLarge: return "网页超过 5 MB，请改用粘贴正文"
        case .pdfTooLarge(let bytes):
            return String(format: "这个 PDF 有 %.1f MB，超过 20 MB，请先下载再拖进来", Double(bytes) / 1024 / 1024)
        case .timedOut: return "抓取超时，网络可能不通"
        case .offline: return "连不上网络"
        case .empty: return "网页正文是空的"
        }
    }
}

struct ClipPage: Equatable {

    /// 抓回来的东西只有两种：网页（HTML 文本）与 PDF（原始字节）。
    enum Payload: Equatable {
        case html(String)
        case pdf(Data)
    }

    var url: URL
    var payload: Payload

    init(url: URL, payload: Payload) {
        self.url = url
        self.payload = payload
    }

    init(url: URL, html: String) {
        self.init(url: url, payload: .html(html))
    }

    init(url: URL, pdf: Data) {
        self.init(url: url, payload: .pdf(pdf))
    }

    /// HTML 正文。PDF 时为空串，调用方先看 `payload`。
    var html: String {
        if case .html(let text) = payload { return text }
        return ""
    }

    var isPDF: Bool {
        if case .pdf = payload { return true }
        return false
    }
}

/// 抓网页。只取 HTML，正文抽取交给 `ClipExtractor`。
enum ClipFetchService {

    static let maxBytes = 5 * 1024 * 1024

    static func request(for raw: String, timeout: Int) -> Result<URLRequest, ClipFetchError> {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased()
        else { return .failure(.badURL) }
        guard scheme == "http" || scheme == "https" else {
            return .failure(.blockedScheme(scheme))
        }
        guard let url = components.url, url.host != nil else { return .failure(.badURL) }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = TimeInterval(max(timeout, 5))
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )
        request.setValue("text/html,application/xhtml+xml,application/pdf;q=0.9,text/plain;q=0.8,*/*;q=0.5", forHTTPHeaderField: "Accept")
        request.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        return .success(request)
    }

    static func fetch(
        raw: String,
        timeout: Int = 15,
        session: URLSession = .shared
    ) async -> Result<ClipPage, ClipFetchError> {
        let built: URLRequest
        switch request(for: raw, timeout: timeout) {
        case .success(let value): built = value
        case .failure(let error): return .failure(error)
        }

        do {
            let (data, response) = try await session.data(for: built)
            guard let http = response as? HTTPURLResponse else { return .failure(.badURL) }
            guard (200..<300).contains(http.statusCode) else {
                return .failure(.http(http.statusCode))
            }

            let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
            guard let target = http.url ?? built.url else { return .failure(.badURL) }

            // PDF：同时看魔数、响应头、扩展名，服务器常把 PDF 报成 octet-stream。
            if isPDF(data: data, contentType: contentType, url: target) {
                guard data.count <= ClipPDFImport.maxDownloadBytes else {
                    return .failure(.pdfTooLarge(data.count))
                }
                return .success(ClipPage(url: target, pdf: data))
            }

            guard data.count <= maxBytes else { return .failure(.tooLarge) }

            let html = ClipExtractor.decode(data, contentType: contentType)
            let looksHTML = html.range(of: "<html", options: .caseInsensitive) != nil
                || html.range(of: "<body", options: .caseInsensitive) != nil
                || html.range(of: "<article", options: .caseInsensitive) != nil
            if !contentType.isEmpty, !contentType.contains("text/html"),
               !contentType.contains("text/plain"), !contentType.contains("xhtml"),
               !looksHTML {
                return .failure(.notHTML(contentType))
            }
            guard !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return .failure(.empty)
            }
            return .success(ClipPage(url: target, html: html))
        } catch let error as URLError where error.code == .timedOut {
            return .failure(.timedOut)
        } catch let error as URLError where error.code == .notConnectedToInternet
            || error.code == .cannotConnectToHost || error.code == .networkConnectionLost {
            return .failure(.offline)
        } catch {
            return .failure(.badURL)
        }
    }

    /// 只取网页标题（粘贴链接补标题用，issue #102 第 8 条）。
    ///
    /// 比 `fetch` 收窄：只要 HTML，任何失败一律 `nil`，用户就留着空方括号自己填。
    /// 标题抽取走 `ClipExtractor.pageTitle(in:)`，不跑正文抽取。
    ///
    /// **上限必须真的钉断传输**：边收边判，`</head>` 到且拿到标题就停（标题都在 head 里），
    /// 读满 `maxBytes` 还没停就放弃。`data(for:)` 先收完整段再比长度只能限制内存，不限制下载量。
    static func fetchPageTitle(
        raw: String,
        timeout: Int = 10,
        session: URLSession = .shared
    ) async -> String? {
        let built: URLRequest
        switch request(for: raw, timeout: timeout) {
        case .success(let value): built = value
        case .failure: return nil
        }

        do {
            let (bytes, response) = try await session.bytes(for: built)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let target = http.url ?? built.url else { return nil }
            let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
            // 响应头 / 扩展名能看出是 PDF 就不读了；魔数要等收到字节再看。
            guard !isPDF(data: Data(), contentType: contentType, url: target) else { return nil }

            var reader = PageTitleReader()
            var buffer = Data()
            buffer.reserveCapacity(PageTitleReader.chunkSize)
            for try await byte in bytes {
                buffer.append(byte)
                guard buffer.count >= PageTitleReader.chunkSize else { continue }
                let decision = reader.consume(buffer, contentType: contentType, url: target, limit: maxBytes)
                buffer.removeAll(keepingCapacity: true)
                switch decision {
                case .keepReading: break
                case .tooLarge: return nil
                case .headEnded(let title): if let title { return title }
                }
            }
            if !buffer.isEmpty {
                switch reader.consume(buffer, contentType: contentType, url: target, limit: maxBytes) {
                case .keepReading, .headEnded(nil): break
                case .tooLarge: return nil
                case .headEnded(let title): return title
                }
            }
            return reader.title(contentType: contentType, url: target)
        } catch {
            return nil
        }
    }

    /// 边收边判的标题探针。
    ///
    /// 两个停止条件都在收字节的过程中判：`</head>` 已出现、或已收字节超过 `limit`。
    /// 上限只多收最后不足 `chunkSize` 的那一段。
    struct PageTitleReader {
        enum Decision: Equatable {
            case keepReading
            /// 已收字节超过 `limit`（按「太大」处理，与 `fetch` 一致）。
            case tooLarge
            /// `</head>` 已出现在已收的字节里：head 读完了。
            /// 自带那一段里的标题（没有就 `nil`）；`nil` 时标题可能在违规页面的 body 里，继续读。
            case headEnded(title: String?)
        }

        /// 网络循环攒这么多字节判一次。
        static let chunkSize = 2048
        private static let headEnd = Data("</head>".utf8)

        private(set) var data = Data()
        private var scannedThrough = 0
        private var sawHeadEnd = false

        mutating func consume(_ chunk: Data, contentType: String, url: URL, limit: Int) -> Decision {
            guard !chunk.isEmpty else { return .keepReading }
            data.append(chunk)
            guard data.count <= limit else { return .tooLarge }
            guard !sawHeadEnd else { return .keepReading }
            // 只扫新来的这一段（带 `</head>` 长度 - 1 的重叠），不每次重扫全文。
            let from = max(0, scannedThrough - (Self.headEnd.count - 1))
            scannedThrough = data.count
            let window = from..<data.count
            guard data.range(of: Self.headEnd, options: [], in: window) != nil else { return .keepReading }
            sawHeadEnd = true
            return .headEnded(title: title(contentType: contentType, url: url))
        }

        /// 已收字节（上限内）解析出的标题。不是 HTML / 没标签一律 `nil`。
        func title(contentType: String, url: URL) -> String? {
            guard !data.isEmpty,
                  !ClipFetchService.isPDF(data: data, contentType: contentType, url: url) else { return nil }
            let html = ClipExtractor.decode(data, contentType: contentType)
            // 二进制 / 纯文本没有标签可找，先挡掉再跑正则。
            guard html.contains("<") else { return nil }
            return ClipExtractor.pageTitle(in: html)
        }
    }

    /// 判是不是 PDF。魔数最可靠；其次响应头；最后是「octet-stream 或没报 + 地址以 .pdf 结尾」。
    static func isPDF(data: Data, contentType: String, url: URL) -> Bool {
        if data.starts(with: Array("%PDF-".utf8)) { return true }
        if contentType.contains("application/pdf") { return true }
        let loose = contentType.contains("octet-stream") || contentType.isEmpty
        return loose && url.pathExtension.lowercased() == "pdf"
    }
}
