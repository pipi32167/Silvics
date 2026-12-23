import Foundation

struct AppUpdateFailure: Equatable {
    let message: String
    let release: AppUpdateRelease?
}

enum AppUpdatePhase: Equatable {
    case idle
    case checking
    case upToDate(AppUpdateVersion)
    case available(AppUpdateRelease)
    case downloading(AppUpdateRelease)
    /// 字节已经下完，正在算 SHA-256 与写盘。百分比只属于 `.downloading`。
    case verifying(AppUpdateRelease)
    /// 正在挂载 DMG、拷 App、验签。
    case preparing(AppUpdateRelease)
    case ready(AppUpdateRelease, automatic: Bool)
    case installing(AppUpdateRelease)
    case failed(AppUpdateFailure)

    var release: AppUpdateRelease? {
        switch self {
        case .available(let release), .downloading(let release),
             .verifying(let release), .preparing(let release),
             .ready(let release, _), .installing(let release):
            return release
        case .failed(let failure):
            return failure.release
        case .idle, .checking, .upToDate:
            return nil
        }
    }
}

struct AppUpdateSchedule {
    var interval: TimeInterval = AppUpdateScheduler.interval
    var startupDelay: TimeInterval = AppUpdateScheduler.startupDelay
    var tick: TimeInterval = AppUpdateScheduler.tick
    var suppressed: Bool = AppUpdateScheduler.isSuppressed

    func shouldCheck(now: Date, startedAt: Date, lastCheck: Date?, isBusy: Bool) -> Bool {
        guard !suppressed, !isBusy else { return false }
        guard let lastCheck else {
            return now.timeIntervalSince(startedAt) >= startupDelay
        }
        return now.timeIntervalSince(lastCheck) >= interval
    }
}

/// 更新流程的唯一协调者：定时检查、自动下载、手动更新、退出安装都在这里排队。
///
/// 约束：
/// - 同一时刻只跑一个检查 / 下载 / 安装；重复点击与后台定时不会开出第二个任务。
/// - 自动更新关闭时不自动下载；已经排队的自动安装也会降级成手动。
/// - 安装前必须由调用方确认「待保存正文已经落库」；保存失败就不替换、不退出。
@MainActor
final class AppUpdateCoordinator: ObservableObject {

    @Published private(set) var phase: AppUpdatePhase = .idle
    @Published private(set) var autoUpdateEnabled: Bool
    @Published private(set) var downloadProgress: Double?
    @Published private(set) var lastCheckedAt: Date?

    let currentVersion: AppUpdateVersion

    /// 安装前保存当前正文。返回 `false` 表示保存失败，更新必须中止。
    var savePendingEdits: () -> Bool = { true }
    /// 手动更新在安装进程起好之后退出 App；测试里换成记录调用。
    var requestTermination: () -> Void = {}

    private var settings: AppUpdateSettings
    private let persistSettings: (AppUpdateSettings) -> Void
    private let feed: AppUpdateChecking
    private let stager: AppUpdateStaging
    private let installer: AppUpdateInstalling
    private let schedule: AppUpdateSchedule
    private let now: () -> Date

    private var timer: Timer?
    private var startedAt: Date
    private var isChecking = false
    /// 正在跑的下载。每次开始下载换一代；被取消或被新任务顶掉的旧任务只能自己退场，
    /// 不能再写 phase / 进度 / 句柄。
    private var downloadJob: DownloadJob?
    private var downloadGeneration = 0
    private var downloadTask: Task<Void, Never>?
    private var manualInstallAfterDownload = false
    private var staged: AppUpdateStaged?
    private var didLaunchInstall = false

    private struct DownloadJob {
        let generation: Int
        let release: AppUpdateRelease
        let automatic: Bool
    }

    init(
        currentVersion: AppUpdateVersion = .current(),
        feed: AppUpdateChecking = AppUpdateFeed(),
        stager: AppUpdateStaging = AppUpdateStager(),
        installer: AppUpdateInstalling = AppUpdateInstaller(),
        settings: AppUpdateSettings = .load(),
        schedule: AppUpdateSchedule = AppUpdateSchedule(),
        persistSettings: ((AppUpdateSettings) -> Void)? = nil,
        now: @escaping () -> Date = Date.init
    ) {
        self.currentVersion = currentVersion
        self.feed = feed
        self.stager = stager
        self.installer = installer
        self.settings = settings
        self.autoUpdateEnabled = settings.autoUpdateEnabled
        self.schedule = schedule
        self.persistSettings = persistSettings ?? { $0.save() }
        self.now = now
        self.startedAt = now()
    }

    // MARK: - 生命周期

    /// App 启动时调用。测试进程与 `SILVICS_NO_UPDATE=1` 不装计时器。
    func start() {
        guard timer == nil, !schedule.suppressed else { return }
        startedAt = now()
        timer = Timer.scheduledTimer(withTimeInterval: schedule.tick, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.runScheduledCheckIfDue() }
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: UInt64(self.schedule.startupDelay * 1_000_000_000))
            self.runScheduledCheckIfDue()
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        cancelActiveDownload()
    }

    private func runScheduledCheckIfDue() {
        guard schedule.shouldCheck(
            now: now(),
            startedAt: startedAt,
            lastCheck: lastCheckedAt,
            isBusy: isBusy
        ) else { return }
        checkNow()
    }

    // MARK: - 检查

    /// 设置页按钮用。立即查一次，不等下一次定时。
    func checkNow() {
        Task { @MainActor [weak self] in await self?.check() }
    }

    /// 可等待的检查入口。重复调用会合并到正在跑的那一次。
    func check() async {
        guard !isBusy else { return }
        isChecking = true
        let phaseBeforeCheck = phase
        phase = .checking
        defer {
            isChecking = false
            lastCheckedAt = now()
        }

        let result = await feed.fetchLatest()
        guard !Task.isCancelled else {
            // 检查被取消（退出）：别把界面留在「正在检查」上。若期间状态已经被别的
            // 分支改过（例如下载自己开跑），就交给那个分支，不覆盖。
            if case .checking = phase { phase = phaseBeforeCheck }
            return
        }

        switch result {
        case .failure(let error):
            phase = .failed(AppUpdateFailure(message: error.message, release: nil))

        case .success(let release):
            guard release.version > currentVersion else {
                // 已是最新：手上那份暂存包用不上了，连同暂存目录一起丢掉，不占着磁盘。
                if let stale = staged {
                    staged = nil
                    stager.discard(stale)
                }
                phase = .upToDate(release.version)
                return
            }
            if let staged, staged.matches(release) {
                phase = .ready(release, automatic: autoUpdateEnabled)
            } else {
                if let stale = staged {
                    staged = nil
                    stager.discard(stale)
                }
                phase = .available(release)
                if autoUpdateEnabled {
                    startDownload(release, automatic: true)
                }
            }
        }
    }

    // MARK: - 下载

    private func startDownload(_ release: AppUpdateRelease, automatic: Bool) {
        guard downloadJob == nil, !isInstalling else { return }
        downloadGeneration += 1
        let job = DownloadJob(generation: downloadGeneration, release: release, automatic: automatic)
        downloadJob = job
        downloadProgress = 0
        phase = .downloading(release)

        downloadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let staged: AppUpdateStaged
            do {
                staged = try await self.stager.stage(
                    release,
                    onStage: { stage in
                        self.applyStagingStage(stage, release: release, generation: job.generation)
                    },
                    progress: { received, total in
                        guard self.downloadJob?.generation == job.generation else { return }
                        guard let fraction = total > 0
                            ? min(Double(received) / Double(total), 1)
                            : nil
                        else {
                            self.downloadProgress = nil
                            return
                        }
                        guard fraction < 1 else {
                            // 字节下完（100%）就离开「正在下载」：后面还有校验与准备，不能停在 100%。
                            self.downloadProgress = nil
                            if case .downloading = self.phase {
                                self.phase = .verifying(release)
                            }
                            return
                        }
                        self.downloadProgress = fraction
                    }
                )
            } catch {
                // 被取消或被新一轮下载顶掉：状态归新任务，旧任务不再动。
                guard self.downloadJob?.generation == job.generation else { return }
                self.clearDownloadJob(cancel: false)
                if Task.isCancelled || Self.isCancellation(error) {
                    self.phase = .available(release)
                    return
                }
                let message = (error as? AppUpdateError)?.message ?? error.localizedDescription
                self.phase = .failed(AppUpdateFailure(message: message, release: release))
                return
            }

            // 慢的是这一步之后：新任务可能已经完成，这个结果已经没人要了。
            guard self.downloadJob?.generation == job.generation else {
                self.stager.discard(staged)
                return
            }
            self.clearDownloadJob(cancel: false)
            if let previous = self.staged, previous != staged {
                self.stager.discard(previous)
            }
            self.staged = staged
            self.phase = .ready(release, automatic: job.automatic)
            if self.manualInstallAfterDownload {
                self.manualInstallAfterDownload = false
                self.installNow()
            }
        }
    }

    /// 阶段回调切 phase；代次对不上说明旧任务已经作废，不写状态。
    private func applyStagingStage(
        _ stage: AppUpdateStagingStage,
        release: AppUpdateRelease,
        generation: Int
    ) {
        guard downloadJob?.generation == generation else { return }
        switch stage {
        case .downloading:
            phase = .downloading(release)
        case .verifying:
            phase = .verifying(release)
            downloadProgress = nil
        case .preparing:
            phase = .preparing(release)
            downloadProgress = nil
        }
    }

    /// 把当前下载作废。代次往前跳一格，已经发出的旧任务醒来时所有写入都会被拦住；
    /// 句柄与进度当场清掉，于是立刻可以开下一次下载，不必等旧任务真正退出。
    @discardableResult
    private func cancelActiveDownload(automaticOnly: Bool = false) -> Bool {
        guard let job = downloadJob else { return false }
        guard !automaticOnly || job.automatic else { return false }
        downloadGeneration += 1
        clearDownloadJob()
        manualInstallAfterDownload = false
        phase = .available(job.release)
        return true
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let updateError = error as? AppUpdateError, case .cancelled = updateError { return true }
        return false
    }

    private func clearDownloadJob(cancel: Bool = true) {
        downloadJob = nil
        if cancel { downloadTask?.cancel() }
        downloadTask = nil
        downloadProgress = nil
    }

    // MARK: - 自动更新开关

    func setAutoUpdateEnabled(_ enabled: Bool) {
        guard enabled != autoUpdateEnabled else { return }
        autoUpdateEnabled = enabled
        settings.autoUpdateEnabled = enabled
        persistSettings(settings)

        if enabled {
            if case .available(let release) = phase {
                startDownload(release, automatic: true)
            } else if case .ready(let release, false) = phase {
                phase = .ready(release, automatic: true)
            }
            return
        }

        // 关掉自动更新：正在跑的自动下载取消，已经下好的降级成手动。
        // 手动发起的那次下载不受影响：用户自己点的「下载并更新」不该被开关拽回去。
        cancelActiveDownload(automaticOnly: true)
        if case .ready(let release, true) = phase {
            phase = .ready(release, automatic: false)
        }
    }

    // MARK: - 手动更新

    /// 设置页主按钮。自动更新关着也能走完整条链路。
    func installNow() {
        switch phase {
        case .ready(let release, _):
            beginInstall(release, relaunch: true)

        case .available(let release):
            if let staged, staged.matches(release) {
                beginInstall(release, relaunch: true)
            } else if downloadJob == nil {
                manualInstallAfterDownload = true
                startDownload(release, automatic: autoUpdateEnabled)
            }

        case .downloading, .verifying, .preparing:
            manualInstallAfterDownload = true

        case .failed(let failure):
            guard let release = failure.release else {
                checkNow()
                return
            }
            if let staged, staged.matches(release) {
                beginInstall(release, relaunch: true)
            } else if downloadJob == nil {
                manualInstallAfterDownload = true
                startDownload(release, automatic: autoUpdateEnabled)
            }

        case .idle, .upToDate, .installing, .checking:
            break
        }
    }

    private func beginInstall(_ release: AppUpdateRelease, relaunch: Bool) {
        guard !didLaunchInstall else { return }
        guard let staged, staged.matches(release) else {
            phase = .failed(AppUpdateFailure(
                message: "更新包还没有准备好，请重新检查更新。",
                release: release
            ))
            return
        }
        guard savePendingEdits() else {
            phase = .failed(AppUpdateFailure(
                message: "当前笔记保存失败，已取消更新。修好后可以重试。",
                release: release
            ))
            return
        }
        do {
            let plan = try installer.prepareInstall(staged: staged, release: release, relaunch: relaunch)
            try installer.launchHelper(plan)
            didLaunchInstall = true
            phase = .installing(release)
            requestTermination()
        } catch {
            let message = (error as? AppUpdateError)?.message ?? error.localizedDescription
            phase = .failed(AppUpdateFailure(message: message, release: release))
        }
    }

    /// 正常退出时调用。保存成功、自动更新开着、包已就绪才装；不重新启动。
    ///
    /// 被强制结束的进程根本走不到这里（`applicationWillTerminate` 不执行），所以不会安装。
    func installAutomaticUpdateOnQuit(saved: Bool) {
        guard saved, autoUpdateEnabled, !didLaunchInstall else { return }
        guard case .ready(let release, true) = phase,
              let staged,
              staged.matches(release)
        else { return }
        do {
            let plan = try installer.prepareInstall(staged: staged, release: release, relaunch: false)
            try installer.launchHelper(plan)
            didLaunchInstall = true
        } catch {
            DebugLog.write("自动更新安装未启动：\((error as? AppUpdateError)?.message ?? error.localizedDescription)")
        }
    }

    // MARK: - 状态

    var isBusy: Bool {
        if isChecking || downloadJob != nil || isInstalling { return true }
        switch phase {
        case .downloading, .verifying, .preparing:
            return true
        default:
            return false
        }
    }

    var isInstalling: Bool {
        if case .installing = phase { return true }
        return false
    }

    var canCheck: Bool { !isBusy && !didLaunchInstall }

    var canUpdate: Bool {
        guard !isBusy else { return false }
        switch phase {
        case .available, .ready, .failed:
            return true
        default:
            return false
        }
    }

    /// 主按钮文案。没有可点的动作时返回 `nil`。
    var primaryActionTitle: String? {
        switch phase {
        case .idle, .upToDate, .checking, .installing:
            return nil
        case .available:
            return "下载并更新"
        case .downloading:
            return "正在下载…"
        case .verifying:
            return "正在校验…"
        case .preparing:
            return "正在准备…"
        case .ready(let release, _):
            return "更新到 \(release.version)"
        case .failed:
            return "重试"
        }
    }

    var primaryActionHelp: String? {
        switch phase {
        case .ready(let release, _):
            return "保存当前笔记，退出 Silvics，安装 \(release.version) 后重新启动。"
        case .available:
            return "下载并校验 \(phase.release.map { "\($0.version)" } ?? "")，完成后保存笔记并重新启动。"
        case .downloading(let release):
            return "正在下载 \(release.version) 更新包，下载完成后自动校验并准备安装。"
        case .verifying(let release):
            return "正在校验 \(release.version) 更新包的 SHA-256 并写入暂存目录。"
        case .preparing(let release):
            return "正在挂载 \(release.version) 更新包、拷贝 App 并验证签名。"
        case .failed:
            return "重新检查或重试安装。"
        default:
            return nil
        }
    }

    #if DEBUG
    /// 取证用：直接摆一个状态，不联网、不写设置。
    func seedDebugPhase(
        _ phase: AppUpdatePhase,
        autoEnabled: Bool,
        downloadProgress: Double? = nil
    ) {
        self.phase = phase
        self.autoUpdateEnabled = autoEnabled
        self.downloadProgress = downloadProgress
        self.lastCheckedAt = now()
        if case .ready(let release, _) = phase {
            self.staged = AppUpdateStaged(
                release: release,
                appURL: URL(fileURLWithPath: "/tmp/Silvics.app"),
                workspace: URL(fileURLWithPath: "/tmp")
            )
        }
    }
    #endif
}
