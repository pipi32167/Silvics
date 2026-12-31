import Darwin
import Foundation

/// 一个已安装 App 的身份信息。安装前后都读这一份，不信任文件名。
struct AppUpdateBundle: Equatable {
    let bundleID: String
    let version: AppUpdateVersion
    let build: String
    let executableName: String
}

protocol AppUpdateBundleInspecting {
    func inspect(_ appURL: URL) throws -> AppUpdateBundle
}

/// 读取 Info.plist，并要求签名完整性通过。
///
/// ad-hoc 签名没有 Team ID，`codesign --verify --strict` 只能证明包没被改坏、不能证明来源；
/// 来源由「固定仓库 + 固定资产名 + release 里的 SHA-256」三件事保证。
struct AppUpdateBundleInspector: AppUpdateBundleInspecting {

    var verifySignature: Bool = true
    var tools = AppUpdateProcessTools()

    func inspect(_ appURL: URL) throws -> AppUpdateBundle {
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let object = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let info = object as? [String: Any]
        else {
            throw AppUpdateError.install("\(appURL.lastPathComponent) 没有可读的 Info.plist")
        }
        guard let bundleID = info["CFBundleIdentifier"] as? String, !bundleID.isEmpty else {
            throw AppUpdateError.install("\(appURL.lastPathComponent) 没有 CFBundleIdentifier")
        }
        guard let version = AppUpdateVersion(info["CFBundleShortVersionString"] as? String ?? "") else {
            throw AppUpdateError.install("\(appURL.lastPathComponent) 的版本号不是合法的三段数字版本号（如 2026.48.1）")
        }
        let build = info["CFBundleVersion"] as? String ?? ""
        let executable = info["CFBundleExecutable"] as? String ?? "Silvics"

        if verifySignature, appURL.pathExtension == "app" {
            let result = try tools.run("/usr/bin/codesign", ["--verify", "--strict", appURL.path])
            guard result.status == 0 else {
                throw AppUpdateError.install("签名校验没通过：\(result.message)")
            }
        }

        return AppUpdateBundle(
            bundleID: bundleID,
            version: version,
            build: build,
            executableName: executable
        )
    }
}

/// 当前进程表的可执行文件路径。只给「有没有另一个 Silvics 正在跑」这一项判断用。
///
/// 不解析 `ps` 文本：`ps -Ao command` 把 argv 用空格拼成一行，路径里带空格就会拆错，
/// 而那正是「App 放在带空格的目录里」这一种正常情况。
protocol AppUpdateProcessListing {
    /// pid → 可执行文件绝对路径。读不到进程表时返回 `nil`。
    func executablePaths() -> [Int32: String]?
}

struct LibprocProcessList: AppUpdateProcessListing {

    private static let maximumPathLength = 4 * Int(MAXPATHLEN)

    func executablePaths() -> [Int32: String]? {
        var pids = [pid_t](repeating: 0, count: 4096)
        let bytes = proc_listpids(
            UInt32(PROC_ALL_PIDS),
            0,
            &pids,
            Int32(pids.count * MemoryLayout<pid_t>.size)
        )
        guard bytes > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: Self.maximumPathLength)
        var paths: [Int32: String] = [:]
        for pid in pids.prefix(Int(bytes) / MemoryLayout<pid_t>.size) where pid > 0 {
            let length = proc_pidpath(pid, &buffer, UInt32(Self.maximumPathLength))
            guard length > 0 else { continue }
            paths[pid] = String(cString: buffer)
        }
        return paths
    }
}

/// 跑系统工具（`ditto` / `codesign` / `open` / `xattr`）。
/// 测试换成记录型实现，验证真正执行了哪条命令、参数有没有被 shell 拆开。
protocol AppUpdateToolRunning {
    func run(_ tool: String, _ arguments: [String], timeout: TimeInterval) throws -> AppUpdateProcessTools.Output
}

extension AppUpdateToolRunning {
    func run(_ tool: String, _ arguments: [String]) throws -> AppUpdateProcessTools.Output {
        try run(tool, arguments, timeout: AppUpdateProcessTools.defaultTimeout)
    }
}

extension AppUpdateProcessTools: AppUpdateToolRunning {}

/// 新 App 启动后按这份计划完成替换。路径都是绝对路径，JSON 落在暂存目录里。
///
/// 计划文件是**不可信数据**：它躺在磁盘上、路径能在命令行里被指定，所以读进来的每一项
/// 都要先在 `AppUpdateInstaller.resolvePaths` 里按已知根重新推导并比对，对不上就不装。
struct AppUpdateInstallPlan: Codable, Equatable {
    var schemaVersion: Int = 1
    var stagedAppPath: String
    var stagedExecutablePath: String
    var targetAppPath: String
    var backupAppPath: String
    var workspacePath: String
    var logPath: String
    var expectedVersion: String
    var expectedBundleID: String
    var relaunch: Bool

    var stagedAppURL: URL { URL(fileURLWithPath: stagedAppPath) }
    var stagedExecutableURL: URL { URL(fileURLWithPath: stagedExecutablePath) }
    var targetAppURL: URL { URL(fileURLWithPath: targetAppPath) }
    var backupAppURL: URL { URL(fileURLWithPath: backupAppPath) }
    var workspaceURL: URL { URL(fileURLWithPath: workspacePath) }
    var logURL: URL { URL(fileURLWithPath: logPath) }
    var expected: AppUpdateVersion? { AppUpdateVersion(expectedVersion) }
}

protocol AppUpdateInstalling {
    func prepareInstall(
        staged: AppUpdateStaged,
        release: AppUpdateRelease,
        relaunch: Bool
    ) throws -> AppUpdateInstallPlan
    func launchHelper(_ plan: AppUpdateInstallPlan) throws
}

/// 安装更新：校验、退出后替换、失败回滚。
///
/// 旧 App 不自己替换自己：它只写一份计划并起一个脱离进程的 `/bin/sh`，
/// 等本进程退出后执行**新 App** 的 `--apply-update`。新 App 从暂存目录启动，
/// 替换目标时没有正在运行的旧进程；任何一步失败都把旧版本搬回原位。
///
/// 路径纪律（这几条都是回归过的缺陷）：
/// - 只替换 `installRoot/Silvics.app` 这一个确切路径，不接受「运行中那份 App」以外的名字。
/// - 暂存目录只认 `updatesRoot/stage-*/`，日志与安装计划都从它推导。
/// - 恢复备份只认目标目录里的 `.Silvics-backup-*.app`。
/// - 替换用原子交换（`renamex_np(RENAME_SWAP)`），进程在两次移动之间死掉也不会留下
///   「App 不见了」的中间态。
/// - 目标与运行实例的检查在替换前一刻重跑，任何一条不满足就不动目标。
struct AppUpdateInstaller: AppUpdateInstalling {

    static let logName = "install.log"
    static let planName = "install-plan.json"
    static let backupPrefix = ".Silvics-backup-"
    static let newCopyPrefix = ".Silvics-new-"

    var installRoot: URL
    var targetAppURL: URL
    /// 暂存根。`stage-*` 只认它下面的目录。
    var updatesRoot: URL
    var fileManager: FileManager
    var inspector: AppUpdateBundleInspecting
    var tools: AppUpdateToolRunning
    var processes: AppUpdateProcessListing
    var effectiveUserID: () -> uid_t
    var currentProcessID: () -> Int32
    var now: () -> Date

    init(
        installRoot: URL = URL(fileURLWithPath: "/Applications", isDirectory: true),
        targetAppURL: URL = Bundle.main.bundleURL,
        updatesRoot: URL = AppUpdateStorage.defaultRoot(),
        fileManager: FileManager = .default,
        inspector: AppUpdateBundleInspecting = AppUpdateBundleInspector(),
        tools: AppUpdateToolRunning = AppUpdateProcessTools(),
        processes: AppUpdateProcessListing = LibprocProcessList(),
        effectiveUserID: @escaping () -> uid_t = { geteuid() },
        currentProcessID: @escaping () -> Int32 = { ProcessInfo.processInfo.processIdentifier },
        now: @escaping () -> Date = Date.init
    ) {
        self.installRoot = installRoot
        self.targetAppURL = targetAppURL
        self.updatesRoot = updatesRoot
        self.fileManager = fileManager
        self.inspector = inspector
        self.tools = tools
        self.processes = processes
        self.effectiveUserID = effectiveUserID
        self.currentProcessID = currentProcessID
        self.now = now
    }

    // MARK: - 准备

    func prepareInstall(
        staged: AppUpdateStaged,
        release: AppUpdateRelease,
        relaunch: Bool
    ) throws -> AppUpdateInstallPlan {
        try validateTarget()

        let stagedApp = try stagedAppURL(for: staged)
        let stagedInfo = try inspector.inspect(stagedApp)
        guard stagedInfo.bundleID == AppUpdateChannel.bundleID else {
            throw AppUpdateError.install("更新包 bundle id 是 \(stagedInfo.bundleID)，期望 \(AppUpdateChannel.bundleID)")
        }
        guard stagedInfo.version == release.version else {
            throw AppUpdateError.install("更新包版本是 \(stagedInfo.version)，期望 \(release.version)")
        }
        let executable = stagedApp.appendingPathComponent("Contents/MacOS/\(stagedInfo.executableName)")
        guard fileManager.isExecutableFile(atPath: executable.path) else {
            throw AppUpdateError.install("更新包里没有可执行文件 \(stagedInfo.executableName)")
        }

        let target = expectedTargetURL
        let workspace = stagedApp.deletingLastPathComponent()
        let backup = target.deletingLastPathComponent().appendingPathComponent(
            "\(Self.backupPrefix)\(release.version)-\(String(UUID().uuidString.prefix(8))).app"
        )
        let plan = AppUpdateInstallPlan(
            stagedAppPath: stagedApp.path,
            stagedExecutablePath: executable.path,
            targetAppPath: target.path,
            backupAppPath: backup.path,
            workspacePath: workspace.path,
            logPath: workspace.appendingPathComponent(Self.logName).path,
            expectedVersion: release.version.description,
            expectedBundleID: AppUpdateChannel.bundleID,
            relaunch: relaunch
        )
        do {
            // 写出去之前先自己过一遍 `apply` 的那套推导：两边口径不一致就当场发现。
            _ = try resolvePaths(of: plan)
            let data = try JSONEncoder().encode(plan)
            try data.write(to: workspace.appendingPathComponent(Self.planName), options: .atomic)
        } catch {
            throw AppUpdateError.install("写安装计划失败：\((error as? AppUpdateError)?.message ?? error.localizedDescription)")
        }
        return plan
    }

    /// 唯一允许替换的目标：`installRoot/Silvics.app`。
    private var expectedTargetURL: URL {
        installRoot.standardizedFileURL.appendingPathComponent(AppUpdateChannel.appName, isDirectory: true)
    }

    /// 目标只能是当前 App，且必须在固定的安装目录、名字固定、由当前用户写入、bundle id 对上。
    /// 不接管别的副本（Debug 产物、AppTranslocation、改过名的副本、别的路径）。
    private func validateTarget() throws {
        let target = targetAppURL.standardizedFileURL
        guard target.pathExtension == "app" else {
            throw AppUpdateError.unsupportedEnvironment("当前运行的不是 .app 包")
        }
        guard target.path == expectedTargetURL.path else {
            throw AppUpdateError.unsupportedEnvironment(
                "当前 App 在 \(target.path)，不在 \(expectedTargetURL.path)"
            )
        }
        try checkReplacementEnvironment(at: target, backup: nil)
    }

    /// 目标与运行环境的检查。`prepareInstall` 与 `apply` 各跑一次，
    /// 后者在真正交换前一刻跑：计划写完之后还要等旧 App 退出（helper 最多等 120 秒），
    /// 这段时间里目标可能被换成符号链接、目录变成只读、或者另开了一份 Silvics。
    private func checkReplacementEnvironment(at target: URL, backup: URL?) throws {
        guard effectiveUserID() != 0 else {
            throw AppUpdateError.unsupportedEnvironment("不要用 sudo 运行 Silvics")
        }
        guard target.pathExtension == "app" else {
            throw AppUpdateError.unsupportedEnvironment("当前运行的不是 .app 包")
        }
        guard fileManager.fileExists(atPath: target.path) else {
            throw AppUpdateError.unsupportedEnvironment("\(target.path) 不存在")
        }
        let resolved = target.resolvingSymlinksInPath()
        let expected = target.deletingLastPathComponent()
            .resolvingSymlinksInPath()
            .appendingPathComponent(target.lastPathComponent)
        guard resolved.path == expected.path else {
            throw AppUpdateError.unsupportedEnvironment("\(target.path) 是符号链接，不敢替换")
        }
        guard fileManager.isWritableFile(atPath: target.path),
              fileManager.isWritableFile(atPath: target.deletingLastPathComponent().path)
        else {
            throw AppUpdateError.unsupportedEnvironment(
                "\(target.deletingLastPathComponent().path) 不可写，换一个有权限安装的账号"
            )
        }
        if let backup, fileManager.fileExists(atPath: backup.path) {
            throw AppUpdateError.install("备份路径已存在，不敢覆盖：\(backup.path)")
        }
        let info = try inspector.inspect(target)
        guard info.bundleID == AppUpdateChannel.bundleID else {
            throw AppUpdateError.unsupportedEnvironment("目标 App 的 bundle id 是 \(info.bundleID)")
        }
        let executable = target.appendingPathComponent("Contents/MacOS/\(info.executableName)").path
        let others = try otherRunningInstances(executable)
        guard others.isEmpty else {
            throw AppUpdateError.unsupportedEnvironment(
                "另一个 Silvics 正在从 \(target.path) 运行（pid \(others.map(String.init).joined(separator: ", "))），先退出它"
            )
        }
    }

    /// 从目标路径启动的其它进程。按可执行文件全路径比对，不是按文件名。
    ///
    /// 读不到进程表时**失败**而不是放行：这一条正是「别把正在用的 App 换掉」的护栏，
    /// 看不到就等于不知道，不知道就不装。
    private func otherRunningInstances(_ executablePath: String) throws -> [Int32] {
        guard let paths = processes.executablePaths() else {
            throw AppUpdateError.unsupportedEnvironment("读不到系统进程表，无法确认没有第二个 Silvics 在运行")
        }
        let target = URL(fileURLWithPath: executablePath).resolvingSymlinksInPath().path
        let me = currentProcessID()
        return paths
            .filter { pid, path in pid != me && path == target }
            .keys
            .sorted()
    }

    // MARK: - 路径推导

    /// 计划里每一项路径的最终落点。全部从已知根推导，不采用计划里的写法。
    struct AppUpdateInstallPaths {
        let targetApp: URL
        let stagedApp: URL
        let workspace: URL
        let log: URL
        let backupApp: URL
    }

    /// 暂存包只认 `updatesRoot/stage-*/Silvics.app`，安装计划、日志都从它推导。
    private func stagedAppURL(for staged: AppUpdateStaged) throws -> URL {
        let app = staged.appURL.standardizedFileURL
        let workspace = app.deletingLastPathComponent()
        guard app.lastPathComponent == AppUpdateChannel.appName,
              workspace.lastPathComponent.hasPrefix("stage-"),
              workspace.deletingLastPathComponent().path == updatesRoot.standardizedFileURL.path
        else {
            throw AppUpdateError.install(
                "暂存包不在 \(updatesRoot.path) 的 stage-* 目录里：\(app.path)"
            )
        }
        guard staged.workspace.standardizedFileURL.path == workspace.path else {
            throw AppUpdateError.install("暂存包所在目录是 \(workspace.path)，记录的是 \(staged.workspace.path)")
        }
        return app
    }

    /// 把计划里的字符串逐项对到推导结果上。任何一项不符就整体拒绝：
    /// 后面要递归删目录、要搬 App，路径一旦能被命令行决定，就等于把 `rm -rf` 交出去。
    private func resolvePaths(of plan: AppUpdateInstallPlan) throws -> AppUpdateInstallPaths {
        let target = expectedTargetURL
        guard URL(fileURLWithPath: plan.targetAppPath).standardizedFileURL.path == target.path else {
            throw AppUpdateError.install("计划的目标不是 \(target.path)：\(plan.targetAppPath)")
        }
        let stagedApp = URL(fileURLWithPath: plan.stagedAppPath).standardizedFileURL
        let workspace = stagedApp.deletingLastPathComponent()
        guard stagedApp.lastPathComponent == AppUpdateChannel.appName,
              workspace.lastPathComponent.hasPrefix("stage-"),
              workspace.deletingLastPathComponent().path == updatesRoot.standardizedFileURL.path
        else {
            throw AppUpdateError.install(
                "计划的暂存包不在 \(updatesRoot.path) 的 stage-* 目录里：\(plan.stagedAppPath)"
            )
        }
        guard URL(fileURLWithPath: plan.workspacePath).standardizedFileURL.path == workspace.path else {
            throw AppUpdateError.install("计划的暂存目录与暂存包不一致：\(plan.workspacePath)")
        }
        let log = workspace.appendingPathComponent(Self.logName)
        guard URL(fileURLWithPath: plan.logPath).standardizedFileURL.path == log.path else {
            throw AppUpdateError.install("计划的日志路径与暂存目录不一致：\(plan.logPath)")
        }
        let backup = URL(fileURLWithPath: plan.backupAppPath).standardizedFileURL
        guard backup.deletingLastPathComponent().path == target.deletingLastPathComponent().path,
              backup.lastPathComponent.hasPrefix(Self.backupPrefix),
              backup.lastPathComponent.hasSuffix(".app")
        else {
            throw AppUpdateError.install(
                "备份路径不在 \(target.deletingLastPathComponent().path) 里：\(plan.backupAppPath)"
            )
        }
        return AppUpdateInstallPaths(
            targetApp: target,
            stagedApp: stagedApp,
            workspace: workspace,
            log: log,
            backupApp: backup
        )
    }

    // MARK: - 起安装进程

    /// 起一个脱离的 `/bin/sh`：等本进程退出后，执行暂存新 App 的 `--apply-update`。
    ///
    /// 用 `/bin/sh -c` 加位置参数，不生成脚本文本；路径不经过 shell 拼接，带空格也照旧。
    /// 父进程不退出（例如退出被取消）时等待 120 秒后放弃，不杀父进程。
    func launchHelper(_ plan: AppUpdateInstallPlan) throws {
        guard fileManager.isExecutableFile(atPath: plan.stagedExecutablePath) else {
            throw AppUpdateError.install("安装程序不存在：\(plan.stagedExecutablePath)")
        }

        try fileManager.createDirectory(
            at: plan.logURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        if !fileManager.fileExists(atPath: plan.logURL.path) {
            fileManager.createFile(atPath: plan.logURL.path, contents: nil)
        }
        let logHandle = FileHandle(forWritingAtPath: plan.logURL.path)

        let script = """
        i=0
        while [ "$i" -lt 600 ] && kill -0 "$1" 2>/dev/null; do
          i=$((i + 1))
          sleep 0.2
        done
        if kill -0 "$1" 2>/dev/null; then
          echo "父进程 120 秒内没有退出，放弃安装" >&2
          exit 12
        fi
        exec "$2" --apply-update "$3"
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c", script, "silvics-update",
            String(currentProcessID()),
            plan.stagedExecutablePath,
            plan.workspaceURL.appendingPathComponent(Self.planName).path,
        ]
        process.standardOutput = logHandle ?? FileHandle.nullDevice
        process.standardError = logHandle ?? FileHandle.nullDevice
        process.currentDirectoryURL = plan.workspaceURL
        do {
            try process.run()
        } catch {
            throw AppUpdateError.install("启动安装进程失败：\(error.localizedDescription)")
        }
    }

    // MARK: - 新 App 执行替换

    /// 新 App 的 `--apply-update <计划>` 入口。返回进程退出码。
    static func applyPlanPath(from arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: "--apply-update"),
              arguments.indices.contains(index + 1)
        else { return nil }
        return arguments[index + 1]
    }

    /// 命令行入口。`installer` 只在测试与演练时换成临时根，生产路径用默认值。
    static func applyFromCommandLine(
        planPath: String,
        installer: AppUpdateInstaller = AppUpdateInstaller()
    ) -> Int32 {
        let planURL = URL(fileURLWithPath: planPath)
        do {
            let plan = try JSONDecoder().decode(AppUpdateInstallPlan.self, from: Data(contentsOf: planURL))
            try installer.apply(plan, planURL: planURL)
            return 0
        } catch {
            let message = (error as? AppUpdateError)?.message ?? error.localizedDescription
            installer.reportFailure(message, planURL: planURL)
            return 1
        }
    }

    /// 失败原因只写回可确认的暂存目录；杂项目录一律不碰，只走 stderr
    /// （helper 已经把 stderr 重定向到暂存目录里的日志）。
    private func reportFailure(_ message: String, planURL: URL) {
        let directory = planURL.standardizedFileURL.deletingLastPathComponent()
        if directory.lastPathComponent.hasPrefix("stage-"),
           directory.deletingLastPathComponent().path == updatesRoot.standardizedFileURL.path {
            log("失败：\(message)", to: directory.appendingPathComponent(Self.logName))
        } else {
            FileHandle.standardError.write(Data("失败：\(message)\n".utf8))
        }
    }

    /// 完整替换流程。
    ///
    /// 顺序：校验计划 → 校验目标与暂存包 → 同卷拷一份新的 → 再校验一次目标 →
    /// 原子交换 → 校验换上的结果（不对就换回去）→ 旧版本留作恢复备份。
    func apply(_ plan: AppUpdateInstallPlan, planURL: URL? = nil) throws {
        let paths = try resolvePaths(of: plan)
        if let planURL {
            let expected = paths.workspace.appendingPathComponent(Self.planName).standardizedFileURL
            guard planURL.standardizedFileURL.path == expected.path else {
                throw AppUpdateError.install("安装计划不在暂存目录里：\(planURL.path)")
            }
        }
        guard let expected = plan.expected else {
            throw AppUpdateError.install("计划里的版本号不合法：\(plan.expectedVersion)")
        }
        log("开始安装 \(expected)，目标 \(paths.targetApp.path)", to: paths.log)

        guard plan.expectedBundleID == AppUpdateChannel.bundleID else {
            throw AppUpdateError.unsupportedEnvironment("计划里的 bundle id 不是 \(AppUpdateChannel.bundleID)")
        }
        guard fileManager.fileExists(atPath: paths.targetApp.path) else {
            throw AppUpdateError.install("旧版本已经不在了：\(paths.targetApp.path)")
        }

        // 已经装好（例如重跑）就幂等返回；比目标新时也不降级。
        let current = try inspector.inspect(paths.targetApp)
        guard current.bundleID == AppUpdateChannel.bundleID else {
            throw AppUpdateError.install("目标 App 的 bundle id 是 \(current.bundleID)")
        }
        if current.version >= expected {
            log("目标已是 \(current.version)，不重复替换", to: paths.log)
            try finish(plan, paths: paths, expected: expected)
            return
        }

        let stagedInfo = try inspector.inspect(paths.stagedApp)
        guard stagedInfo.bundleID == AppUpdateChannel.bundleID, stagedInfo.version == expected else {
            throw AppUpdateError.install(
                "暂存 App 是 \(stagedInfo.bundleID) \(stagedInfo.version)，期望 \(plan.expectedBundleID) \(expected)"
            )
        }

        // 先在同卷拷出一份完整的新 App，再动目标。跨卷直接 rename 会失败。
        let newCopy = paths.targetApp.deletingLastPathComponent().appendingPathComponent(
            "\(Self.newCopyPrefix)\(String(UUID().uuidString.prefix(8))).app"
        )
        guard !fileManager.fileExists(atPath: newCopy.path) else {
            throw AppUpdateError.install("临时目录名撞车：\(newCopy.path)")
        }
        let copy = try tools.run("/usr/bin/ditto", [paths.stagedApp.path, newCopy.path])
        guard copy.status == 0 else {
            throw AppUpdateError.install("拷贝新版本失败：\(copy.message)")
        }
        do {
            let copiedInfo = try inspector.inspect(newCopy)
            guard copiedInfo.bundleID == AppUpdateChannel.bundleID, copiedInfo.version == expected else {
                throw AppUpdateError.install("拷贝后的新版本校验失败")
            }
            // 最后一刻再确认目标没被换掉、也没人又开了一份。
            try checkReplacementEnvironment(at: paths.targetApp, backup: paths.backupApp)
        } catch {
            try? fileManager.removeItem(at: newCopy)
            throw error
        }

        try swapIn(newCopy, over: paths.targetApp, paths: paths, expected: expected)
        try finish(plan, paths: paths, expected: expected)
    }

    /// 把新拷贝换到目标位置。
    ///
    /// 首选原子交换：进程在交换前后任何一刻死掉，目标路径上都有一份完整 App。
    /// 文件系统不支持交换（少数网络卷）时退回两次 move，但先把旧版本搬到恢复备份路径，
    /// 保证任意时刻都有一份能搬回来的完整副本。
    private func swapIn(
        _ newCopy: URL,
        over target: URL,
        paths: AppUpdateInstallPaths,
        expected: AppUpdateVersion
    ) throws {
        if renamex_np(newCopy.path, target.path, UInt32(RENAME_SWAP)) == 0 {
            // 交换后旧版本落在 newCopy 上。
            do {
                try verifyInstalled(target, expected: expected)
            } catch {
                if renamex_np(newCopy.path, target.path, UInt32(RENAME_SWAP)) == 0 {
                    try? fileManager.removeItem(at: newCopy)
                    log("换上的版本校验失败，已换回旧版本", to: paths.log)
                    throw error
                }
                log("换上的版本校验失败，换回也失败；旧版本在 \(newCopy.path)", to: paths.log)
                throw AppUpdateError.install(
                    "换上的版本校验失败，换回也失败；旧版本在 \(newCopy.path)：\((error as? AppUpdateError)?.message ?? error.localizedDescription)"
                )
            }
            do {
                try fileManager.moveItem(at: newCopy, to: paths.backupApp)
            } catch {
                log("旧版本留在 \(newCopy.path)：\(error.localizedDescription)", to: paths.log)
            }
            log("替换完成（原子交换）：\(expected)", to: paths.log)
            return
        }

        let code = errno
        guard code == ENOTSUP || code == EINVAL || code == EXDEV else {
            try? fileManager.removeItem(at: newCopy)
            throw AppUpdateError.install("交换目标 App 失败：\(String(cString: strerror(code)))")
        }

        do {
            try fileManager.moveItem(at: target, to: paths.backupApp)
        } catch {
            try? fileManager.removeItem(at: newCopy)
            throw AppUpdateError.install("旧版本搬进备份失败，目标未改动：\(error.localizedDescription)")
        }
        do {
            try fileManager.moveItem(at: newCopy, to: target)
            try verifyInstalled(target, expected: expected)
        } catch {
            let rollback = restore(backup: paths.backupApp, target: target)
            throw AppUpdateError.install(
                "替换失败：\((error as? AppUpdateError)?.message ?? error.localizedDescription)；\(rollback)"
            )
        }
        log("替换完成（两次移动）：\(expected)", to: paths.log)
    }

    private func verifyInstalled(_ target: URL, expected: AppUpdateVersion) throws {
        let info = try inspector.inspect(target)
        guard info.bundleID == AppUpdateChannel.bundleID, info.version == expected else {
            throw AppUpdateError.install(
                "换上的 App 是 \(info.bundleID) \(info.version)，期望 \(AppUpdateChannel.bundleID) \(expected)"
            )
        }
    }

    /// 替换成功后的收尾：去隔离标记、按需启动、清暂存目录。
    ///
    /// 恢复备份**不删**：这一刻新版本还没证明自己能启动，删掉备份就把唯一能回退的东西
    /// 弄丢了。备份由新版本下次启动时 `removeSettledRecoveryBackups` 清掉。
    private func finish(
        _ plan: AppUpdateInstallPlan,
        paths: AppUpdateInstallPaths,
        expected: AppUpdateVersion
    ) throws {
        // 与 scripts/install.sh 同一口径：拷贝之后再清隔离标记（ditto 会把源卷上的带过来）。
        _ = try? tools.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", paths.targetApp.path])

        if plan.relaunch {
            let open = try tools.run("/usr/bin/open", ["-n", paths.targetApp.path])
            if open.status != 0 {
                log("安装完成，但重新启动失败：\(open.message)；旧版本留在 \(paths.backupApp.path)", to: paths.log)
            }
        }
        log("安装结束：\(expected)；恢复备份 \(paths.backupApp.path)", to: paths.log)
        try? fileManager.removeItem(at: paths.workspace)
    }

    private func restore(backup: URL, target: URL) -> String {
        if fileManager.fileExists(atPath: target.path) {
            do { try fileManager.removeItem(at: target) } catch {
                return "备份仍在 \(backup.path)，删掉新版本失败：\(error.localizedDescription)"
            }
        }
        guard fileManager.fileExists(atPath: backup.path) else {
            return "备份不存在，需手动重装"
        }
        do {
            try fileManager.moveItem(at: backup, to: target)
            return "已回滚到旧版本"
        } catch {
            return "回滚失败，旧版本备份在 \(backup.path)：\(error.localizedDescription)"
        }
    }

    // MARK: - 恢复备份的收尾

    /// 删掉本 App 旁边的恢复备份（`installRoot/.Silvics-backup-*.app`）。
    ///
    /// 由**已经在运行**的这份 App 调用：它起来了，说明上一次安装的重启验收通过，
    /// 备份可以退场。路径从正在运行的 App 的父目录推导，不做任意递归删除；
    /// 名字前缀是一条硬条件，别的东西一个都不碰。
    @discardableResult
    static func removeSettledRecoveryBackups(
        around bundle: URL = Bundle.main.bundleURL,
        fileManager: FileManager = .default
    ) -> [URL] {
        let directory = bundle.standardizedFileURL.deletingLastPathComponent()
        guard let names = try? fileManager.contentsOfDirectory(atPath: directory.path) else { return [] }
        var removed: [URL] = []
        for name in names.sorted() where name.hasPrefix(backupPrefix) && name.hasSuffix(".app") {
            let url = directory.appendingPathComponent(name, isDirectory: true)
            if (try? fileManager.removeItem(at: url)) != nil { removed.append(url) }
        }
        return removed
    }

    func log(_ line: String, to directoryOrFile: URL) {
        let file: URL
        if directoryOrFile.pathExtension == "log" {
            file = directoryOrFile
        } else {
            file = directoryOrFile.appendingPathComponent(Self.logName)
        }
        let stamp = ISO8601DateFormatter().string(from: now())
        let text = "\(stamp) \(line)\n"
        if let handle = try? FileHandle(forWritingTo: file) {
            handle.seekToEndOfFile()
            handle.write(Data(text.utf8))
            try? handle.close()
        } else {
            try? text.write(to: file, atomically: true, encoding: .utf8)
        }
    }
}
