import CryptoKit
import Foundation

/// 官方发布通道的固定参数。仓库、bundle id 与资产名都不从网络输入里取。
enum AppUpdateChannel {
    static let repository = "pipi32167/Silvics"
    static let bundleID = "com.silvics.app"
    /// 更新包里的 App 名。安装只认这个文件名：目标与暂存包都靠它定位，不信命令行里的名字。
    static let appName = "Silvics.app"
    static let latestReleaseURL = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    static let releasePageBase = "https://github.com/\(repository)/releases/tag/"
    static let downloadBase = "https://github.com/\(repository)/releases/download/"

    /// 一次更新包的上限。DMG 实测约 10 MB，200 MB 足够宽，又能挡住把整段错误页当包下载。
    static let maximumAssetBytes: Int64 = 200 * 1024 * 1024
    /// release 接口响应上限。说明再长也不该超过 1 MB。
    static let maximumFeedBytes = 1 * 1024 * 1024

    static func assetName(version: AppUpdateVersion) -> String {
        "Silvics-\(version).dmg"
    }
}

/// release 里唯一可信的下载资产。
struct AppUpdateAsset: Equatable, Sendable {
    let name: String
    let size: Int64
    let downloadURL: URL
}

/// 一次正式版发布。所有字段都经过 `AppUpdateFeed.parse` 的白名单校验。
struct AppUpdateRelease: Equatable, Sendable {
    let version: AppUpdateVersion
    let tag: String
    let name: String
    let notes: String
    let pageURL: URL
    let asset: AppUpdateAsset
    /// release 说明里 `sha256:` 后面的 64 位十六进制，已转小写。
    let sha256: String
    let publishedAt: Date?

    var displayName: String {
        name.isEmpty ? "Silvics \(version)" : name
    }

    /// 「同一份更新包」：版本、资产（名字 / 大小 / 下载地址）与 SHA-256 全等。
    ///
    /// 发布说明与发布时间不参与比较：release 说明改几个字不该让已经下好的包作废。
    /// 复用暂存包之前必须过这一关，只看版本号会把改过的包当成自己下的那个。
    func carriesSamePayload(as other: AppUpdateRelease) -> Bool {
        version == other.version && asset == other.asset && sha256 == other.sha256
    }

    #if DEBUG
    /// 取证与界面预览用的固定发布信息。不联网、不下载。
    static func debugPreview(version: AppUpdateVersion) -> AppUpdateRelease {
        let name = AppUpdateChannel.assetName(version: version)
        let url = URL(string: AppUpdateChannel.downloadBase + "v\(version)/\(name)")!
        return AppUpdateRelease(
            version: version,
            tag: "v\(version)",
            name: "Silvics \(version)",
            notes: "## 更新内容\n\n- 修复若干问题\n\nsha256: " + String(repeating: "0", count: 64),
            pageURL: URL(string: AppUpdateChannel.releasePageBase + "v\(version)")!,
            asset: AppUpdateAsset(name: name, size: 10_000_000, downloadURL: url),
            sha256: String(repeating: "0", count: 64),
            publishedAt: nil
        )
    }
    #endif
}

enum AppUpdateError: Error, Equatable {
    case network(String)
    case http(status: Int, message: String)
    case malformedFeed(String)
    case notStable(String)
    case unexpectedTag(String)
    case missingAsset(String)
    case untrustedAsset(String)
    case missingChecksum
    case checksumMismatch(expected: String, actual: String)
    case assetTooLarge(Int64)
    case cancelled
    case staging(String)
    case install(String)
    case unsupportedEnvironment(String)

    var message: String {
        switch self {
        case .network(let detail):
            return "网络请求失败：\(detail)"
        case .http(let status, let detail):
            return detail.isEmpty ? "GitHub 返回 HTTP \(status)" : "GitHub 返回 HTTP \(status)：\(detail)"
        case .malformedFeed(let detail):
            return "发布信息解析失败：\(detail)"
        case .notStable(let detail):
            return "最新发布不是正式版：\(detail)"
        case .unexpectedTag(let tag):
            return "发布 tag 不是正式版格式：\(tag)"
        case .missingAsset(let name):
            return "发布里没有预期的资产 \(name)"
        case .untrustedAsset(let detail):
            return "拒绝非官方下载地址：\(detail)"
        case .missingChecksum:
            return "发布说明里没有 sha256 校验和，已停止更新"
        case .checksumMismatch(let expected, let actual):
            return "sha256 不符：期望 \(expected.prefix(16))…，实际 \(actual.prefix(16))…"
        case .assetTooLarge(let bytes):
            return "更新包过大（\(bytes) 字节），已停止下载"
        case .cancelled:
            return "更新已取消"
        case .staging(let detail):
            return "准备更新包失败：\(detail)"
        case .install(let detail):
            return "安装更新失败：\(detail)"
        case .unsupportedEnvironment(let detail):
            return "这台机器不能自动安装更新：\(detail)"
        }
    }
}

protocol AppUpdateChecking {
    func fetchLatest() async -> Result<AppUpdateRelease, AppUpdateError>
}

/// GitHub 最新正式版的读取与白名单校验。
///
/// 网络通道可注入（单测零网络），解析是静态纯函数。信任链只认三样：
/// 固定仓库的 `releases/latest`、固定资产名、release 说明里的 SHA-256。
struct AppUpdateFeed: AppUpdateChecking {

    typealias Transport = (URLRequest) async throws -> (Data, URLResponse)

    var transport: Transport
    var endpoint: URL
    var repository: String
    var timeout: TimeInterval

    init(
        transport: @escaping Transport = { try await URLSession.shared.data(for: $0) },
        endpoint: URL = AppUpdateChannel.latestReleaseURL,
        repository: String = AppUpdateChannel.repository,
        timeout: TimeInterval = 20
    ) {
        self.transport = transport
        self.endpoint = endpoint
        self.repository = repository
        self.timeout = timeout
    }

    func fetchLatest() async -> Result<AppUpdateRelease, AppUpdateError> {
        var request = URLRequest(
            url: endpoint,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: timeout
        )
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Silvics-Update", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await transport(request)
            guard let http = response as? HTTPURLResponse else {
                return .failure(.malformedFeed("响应不是 HTTP"))
            }
            guard http.statusCode == 200 else {
                return .failure(.http(status: http.statusCode, message: Self.httpMessage(data)))
            }
            guard data.count <= AppUpdateChannel.maximumFeedBytes else {
                return .failure(.malformedFeed("响应超过 1 MB"))
            }
            do {
                return .success(try Self.parse(data: data, repository: repository))
            } catch let error as AppUpdateError {
                return .failure(error)
            } catch {
                return .failure(.malformedFeed(error.localizedDescription))
            }
        } catch is CancellationError {
            return .failure(.cancelled)
        } catch let error as URLError where error.code == .cancelled {
            return .failure(.cancelled)
        } catch {
            return .failure(.network(error.localizedDescription))
        }
    }

    // MARK: - 解析

    private struct GitHubRelease: Decodable {
        let tagName: String
        let name: String?
        let body: String?
        let draft: Bool?
        let prerelease: Bool?
        let publishedAt: String?
        let assets: [GitHubAsset]

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case name, body, draft, prerelease, assets
            case publishedAt = "published_at"
        }
    }

    private struct GitHubAsset: Decodable {
        let name: String
        let size: Int64?
        let browserDownloadURL: String?

        enum CodingKeys: String, CodingKey {
            case name, size
            case browserDownloadURL = "browser_download_url"
        }
    }

    /// 解析并校验一个 release JSON。失败即拒绝，不做「差不多能用」的降级。
    static func parse(
        data: Data,
        repository: String = AppUpdateChannel.repository
    ) throws -> AppUpdateRelease {
        let raw: GitHubRelease
        do {
            raw = try JSONDecoder().decode(GitHubRelease.self, from: data)
        } catch {
            throw AppUpdateError.malformedFeed(error.localizedDescription)
        }

        guard raw.draft != true, raw.prerelease != true else {
            throw AppUpdateError.notStable("draft=\(raw.draft == true) prerelease=\(raw.prerelease == true)")
        }
        guard raw.tagName.hasPrefix("v"),
              let version = AppUpdateVersion(raw.tagName)
        else {
            throw AppUpdateError.unexpectedTag(raw.tagName)
        }

        let expectedName = AppUpdateChannel.assetName(version: version)
        let matches = raw.assets.filter { $0.name == expectedName }
        guard matches.count == 1, let asset = matches.first else {
            throw AppUpdateError.missingAsset(expectedName)
        }
        guard let size = asset.size, size > 0 else {
            throw AppUpdateError.malformedFeed("资产 \(expectedName) 没有大小")
        }
        guard size <= AppUpdateChannel.maximumAssetBytes else {
            throw AppUpdateError.assetTooLarge(size)
        }
        guard let rawURL = asset.browserDownloadURL,
              let downloadURL = URL(string: rawURL)
        else {
            throw AppUpdateError.untrustedAsset("\(expectedName) 没有下载地址")
        }
        try validateAssetURL(downloadURL, version: version, repository: repository)

        let notes = raw.body ?? ""
        guard let checksum = sha256(in: notes) else {
            throw AppUpdateError.missingChecksum
        }

        return AppUpdateRelease(
            version: version,
            tag: raw.tagName,
            name: raw.name ?? "",
            notes: notes,
            pageURL: URL(string: AppUpdateChannel.releasePageBase + raw.tagName)!,
            asset: AppUpdateAsset(name: expectedName, size: size, downloadURL: downloadURL),
            sha256: checksum,
            publishedAt: parseDate(raw.publishedAt)
        )
    }

    /// 下载地址必须是固定仓库、固定 tag、固定资产名的 GitHub HTTPS 地址。
    static func validateAssetURL(
        _ url: URL,
        version: AppUpdateVersion,
        repository: String = AppUpdateChannel.repository
    ) throws {
        let expectedPath = "/\(repository)/releases/download/v\(version)/\(AppUpdateChannel.assetName(version: version))"
        guard url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "github.com",
              url.path == expectedPath,
              url.query == nil,
              url.fragment == nil
        else {
            throw AppUpdateError.untrustedAsset(url.absoluteString)
        }
    }

    /// release 说明里的 `sha256: <64 位>`。出现多次时必须全部相同，否则视为有歧义。
    static func sha256(in notes: String) -> String? {
        let pattern = "sha256:\\s*([0-9a-fA-F]{64})"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(notes.startIndex..., in: notes)
        let values = regex.matches(in: notes, range: range).compactMap { match -> String? in
            guard let valueRange = Range(match.range(at: 1), in: notes) else { return nil }
            return String(notes[valueRange]).lowercased()
        }
        guard let first = values.first, values.allSatisfy({ $0 == first }) else { return nil }
        return first
    }

    private static func parseDate(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: raw) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: raw)
    }

    private static func httpMessage(_ data: Data) -> String {
        guard data.count <= 2000 else { return "" }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let message = object["message"] as? String
        else {
            return String(decoding: data.prefix(200), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return String(message.prefix(200))
    }
}

enum AppUpdateChecksum {
    /// 从内存里的下载数据算 SHA-256。DMG 约 10 MB，直接算即可。
    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
