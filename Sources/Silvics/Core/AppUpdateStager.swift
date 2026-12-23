import Foundation

/// 已经下载、校验、从 DMG 里取出并验过身份的 App。安装前只认这一份。
struct AppUpdateStaged: Equatable {
    let release: AppUpdateRelease
    let appURL: URL
    let workspace: URL

    /// 手头的暂存包能不能顶替这一次的发布。版本对上但资产或校验和变了就不算。
    func matches(_ release: AppUpdateRelease) -> Bool {
        self.release.carriesSamePayload(as: release)
    }
}

/// 暂存链路的可见阶段。与 `AppUpdatePhase` 的下载 / 校验 / 准备一一对应。
enum AppUpdateStagingStage: Equatable {
    case downloading
    case verifying
    case preparing
}

protocol AppUpdateStaging: AnyObject {
    func stage(
        _ release: AppUpdateRelease,
        onStage: @escaping (AppUpdateStagingStage) -> Void,
        progress: @escaping (Int64, Int64) -> Void
    ) async throws -> AppUpdateStaged

    /// 丢掉一份不再用的暂存包（被新下载顶掉、或最新发布已经用不上它）。
    func discard(_ staged: AppUpdateStaged)
}

extension AppUpdateStaging {
    func discard(_ staged: AppUpdateStaged) {}
}

/// 更新包与暂存目录的默认位置。与库同属「本机数据」，不进 vault。
enum AppUpdateStorage {
    static func defaultRoot(fileManager: FileManager = .default) -> URL {
        #if DEBUG
        // 取证与测试都不许往真实 Application Support 里落更新包。
        if let override = ProcessInfo.processInfo.environment["SILVICS_UPDATE_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        #endif
        let base = (try? fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )) ?? fileManager.temporaryDirectory
        return base
            .appendingPathComponent("Silvics", isDirectory: true)
            .appendingPathComponent("Updates", isDirectory: true)
    }
}

/// DMG → 暂存 App 的抽包。生产实现只用系统自带的 `hdiutil` 与 `ditto`，
/// 不执行发布资产里的任何脚本。
protocol AppUpdateDiskImageExtracting {
    func extractApp(from diskImage: URL, to destination: URL) throws -> URL
}

struct AppUpdateDiskImageExtractor: AppUpdateDiskImageExtracting {

    private let tools = AppUpdateProcessTools()

    func extractApp(from diskImage: URL, to destination: URL) throws -> URL {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)

        // 具名 mountpoint：靠 /Volumes 自动命名时，上次残留的挂载会把新卷改成
        // `/Volumes/Silvics 1`，脚本还去读 `/Volumes/Silvics`，装成上一版。
        let mountPoint = destination.appendingPathComponent("mnt", isDirectory: true)
        try fileManager.createDirectory(at: mountPoint, withIntermediateDirectories: true)

        defer {
            _ = try? tools.run("/usr/bin/hdiutil", ["detach", mountPoint.path, "-quiet"])
            _ = try? tools.run("/usr/bin/hdiutil", ["detach", mountPoint.path, "-force", "-quiet"])
        }

        let attach = try tools.run(
            "/usr/bin/hdiutil",
            ["attach", "-nobrowse", "-readonly", "-quiet", "-mountpoint", mountPoint.path, diskImage.path]
        )
        guard attach.status == 0 else {
            throw AppUpdateError.staging("挂载 DMG 失败：\(attach.message)")
        }

        let source = mountPoint.appendingPathComponent(AppUpdateChannel.appName, isDirectory: true)
        guard fileManager.fileExists(atPath: source.path) else {
            throw AppUpdateError.staging("DMG 里没有 \(AppUpdateChannel.appName)")
        }

        let staged = destination.appendingPathComponent(AppUpdateChannel.appName, isDirectory: true)
        if fileManager.fileExists(atPath: staged.path) {
            try fileManager.removeItem(at: staged)
        }
        let copy = try tools.run("/usr/bin/ditto", [source.path, staged.path])
        guard copy.status == 0 else {
            throw AppUpdateError.staging("拷贝 App 失败：\(copy.message)")
        }
        return staged
    }
}

final class AppUpdateStager: AppUpdateStaging {

    typealias Transport = (URLRequest) async throws -> (Data, URLResponse)

    var transport: Transport
    var extractor: AppUpdateDiskImageExtracting
    /// 暂存包的身份校验：bundle id / 版本 / 签名。下完就验，不留到退出时才验。
    var inspector: AppUpdateBundleInspecting
    var workspaceRoot: URL
    var fileManager: FileManager

    init(
        transport: @escaping Transport = { try await URLSession.shared.data(for: $0) },
        extractor: AppUpdateDiskImageExtracting = AppUpdateDiskImageExtractor(),
        inspector: AppUpdateBundleInspecting = AppUpdateBundleInspector(),
        workspaceRoot: URL = AppUpdateStorage.defaultRoot(),
        fileManager: FileManager = .default
    ) {
        self.transport = transport
        self.extractor = extractor
        self.inspector = inspector
        self.workspaceRoot = workspaceRoot
        self.fileManager = fileManager
    }

    /// 删掉一份不再用的暂存目录。只认自己造的 `stage-*` 目录，别的一律不碰。
    func discard(_ staged: AppUpdateStaged) {
        let workspace = staged.workspace.standardizedFileURL
        let root = workspaceRoot.standardizedFileURL
        guard workspace.deletingLastPathComponent().path == root.path,
              workspace.lastPathComponent.hasPrefix("stage-")
        else { return }
        try? fileManager.removeItem(at: workspace)
    }

    func stage(
        _ release: AppUpdateRelease,
        onStage: @escaping (AppUpdateStagingStage) -> Void,
        progress: @escaping (Int64, Int64) -> Void
    ) async throws -> AppUpdateStaged {
        try fileManager.createDirectory(at: workspaceRoot, withIntermediateDirectories: true)
        let workspace = workspaceRoot.appendingPathComponent(
            "stage-\(release.version)-\(UUID().uuidString.prefix(8))",
            isDirectory: true
        )
        try fileManager.createDirectory(at: workspace, withIntermediateDirectories: true)

        var request = URLRequest(url: release.asset.downloadURL, timeoutInterval: 600)
        request.setValue("Silvics-Update", forHTTPHeaderField: "User-Agent")
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")

        do {
            onStage(.downloading)
            progress(0, release.asset.size)
            let (data, response) = try await transport(request)
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                let status = (response as? HTTPURLResponse)?.statusCode ?? -1
                throw AppUpdateError.http(status: status, message: "下载更新包失败")
            }
            guard data.count <= Int(AppUpdateChannel.maximumAssetBytes) else {
                throw AppUpdateError.assetTooLarge(Int64(data.count))
            }
            guard Int64(data.count) == release.asset.size else {
                throw AppUpdateError.staging(
                    "下载不完整：\(data.count) 字节，发布里写的是 \(release.asset.size) 字节"
                )
            }
            progress(Int64(data.count), release.asset.size)
            onStage(.verifying)

            let actual = AppUpdateChecksum.sha256Hex(data)
            guard actual == release.sha256.lowercased() else {
                throw AppUpdateError.checksumMismatch(expected: release.sha256, actual: actual)
            }

            let diskImage = workspace.appendingPathComponent(release.asset.name)
            try data.write(to: diskImage, options: .atomic)
            try Task.checkCancellation()

            onStage(.preparing)
            // hdiutil / ditto / codesign 都是同步进程，放到后台队列，别卡住主线程。
            let appURL = try await Task.detached(priority: .utility) { [extractor, inspector, workspace, diskImage] in
                let extracted = try extractor.extractApp(from: diskImage, to: workspace)
                try Self.verifyStagedBundle(at: extracted, release: release, inspector: inspector)
                return extracted
            }.value
            try Task.checkCancellation()
            guard fileManager.fileExists(atPath: appURL.path) else {
                throw AppUpdateError.staging("暂存目录里没有 \(AppUpdateChannel.appName)")
            }
            try? fileManager.removeItem(at: diskImage)
            return AppUpdateStaged(release: release, appURL: appURL, workspace: workspace)
        } catch {
            try? fileManager.removeItem(at: workspace)
            if error is CancellationError { throw AppUpdateError.cancelled }
            if let error = error as? AppUpdateError { throw error }
            throw AppUpdateError.staging(error.localizedDescription)
        }
    }

    /// 暂存包必须是官方的那个 App：bundle id 对、版本对、可执行文件在、签名完整。
    ///
    /// 这一步以前拖到退出时才做。晚做的代价是：用户看到「已就绪」、点了更新、退出后
    /// 才发现包装不上，而且干这项工作的是主队列上的同步子进程。
    private static func verifyStagedBundle(
        at appURL: URL,
        release: AppUpdateRelease,
        inspector: AppUpdateBundleInspecting
    ) throws {
        let info = try inspector.inspect(appURL)
        guard info.bundleID == AppUpdateChannel.bundleID else {
            throw AppUpdateError.staging(
                "更新包的 bundle id 是 \(info.bundleID)，期望 \(AppUpdateChannel.bundleID)"
            )
        }
        guard info.version == release.version else {
            throw AppUpdateError.staging("更新包版本是 \(info.version)，期望 \(release.version)")
        }
        let executable = appURL.appendingPathComponent("Contents/MacOS/\(info.executableName)")
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw AppUpdateError.staging("更新包里没有可执行文件 \(info.executableName)")
        }
    }
}

/// 运行系统工具并取回状态与 stderr。只给更新链路用。
struct AppUpdateProcessTools {

    struct Output {
        let status: Int32
        /// 完整输出。需要逐行解析时用它（例如 `ps`）。
        let raw: String
        /// 截断后的输出，适合直接放进错误提示。
        let message: String
    }

    static let defaultTimeout: TimeInterval = 120

    func run(
        _ tool: String,
        _ arguments: [String],
        timeout: TimeInterval = AppUpdateProcessTools.defaultTimeout
    ) throws -> Output {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments

        // 输出写临时文件，不走管道：`ps -Ao` 能超过管道容量（64 KB），先等退出再读会卡死；
        // 管道读写线程的 QoS 还会和主线程互相等。文件没有容量上限，也没有 EOF 生命周期问题。
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("silvics-update-tool-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: outputURL.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: outputURL) }

        guard let handle = FileHandle(forWritingAtPath: outputURL.path) else {
            throw AppUpdateError.staging("无法创建工具输出文件")
        }
        process.standardOutput = handle
        process.standardError = handle

        do {
            try process.run()
        } catch {
            try? handle.close()
            throw AppUpdateError.staging("\(tool) 启动失败：\(error.localizedDescription)")
        }

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        let timedOut = process.isRunning
        if timedOut {
            process.terminate()
            let grace = Date().addingTimeInterval(2)
            while process.isRunning && Date() < grace {
                Thread.sleep(forTimeInterval: 0.05)
            }
        }
        try? handle.close()

        let output = (try? Data(contentsOf: outputURL)) ?? Data()
        if timedOut {
            throw AppUpdateError.staging("\(tool) 超过 \(Int(timeout)) 秒没有结束")
        }

        let message = String(decoding: output, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return Output(
            status: process.terminationStatus,
            raw: message,
            message: message.count > 300 ? String(message.prefix(300)) + "…" : message
        )
    }
}
