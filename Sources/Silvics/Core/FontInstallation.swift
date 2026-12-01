import CoreText
import Foundation
import Observation

/// 字体安装：Swift 侧只做三件事——起 `scripts/install-fonts.sh`、读它的 JSON、把装好的文件注册进当前进程。
///
/// 下载、校验（HTTP 状态 / 字体结构 / 字体名 / 体积）、落盘、拒绝系统目录，全在那一个脚本里。
/// App 里点「下载并安装」与命令行跑脚本走同一条路径，不在 Swift 里再写一份下载实现。
///
/// 脚本随 App 打包（`project.yml` 里列为资源）。Debug 与单测下 Bundle 里找不到时，
/// 按本文件位置回溯仓库根目录的 `scripts/install-fonts.sh`。
enum FontInstallScript {
    static let fileName = "install-fonts.sh"

    /// 资源查找顺序：App Bundle → 仓库内的脚本（仅 DEBUG）。
    static func resolve(bundle: Bundle = .main, fileManager: FileManager = .default) -> URL? {
        if let bundled = bundle.url(forResource: "install-fonts", withExtension: "sh"),
           fileManager.isReadableFile(atPath: bundled.path) {
            return bundled
        }
        #if DEBUG
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // Core
            .deletingLastPathComponent()   // Silvics
            .deletingLastPathComponent()   // Sources
            .deletingLastPathComponent()   // 仓库根
        let fallback = repoRoot.appendingPathComponent("scripts/\(fileName)")
        if fileManager.isReadableFile(atPath: fallback.path) {
            return fallback
        }
        #endif
        return nil
    }

    /// 默认安装目录：用户的 `~/Library/Fonts`。永远不是 `/Library/Fonts`（脚本也会拒绝）。
    static var defaultDestination: URL {
        #if DEBUG
        // 取证通道：`SILVICS_FONT_DIR=/tmp/…` 把安装目录指到临时目录，
        // 不往真实的 ~/Library/Fonts 里写。与 SILVICS_DB / SILVICS_VAULT 同一套做法。
        if let override = ProcessInfo.processInfo.environment["SILVICS_FONT_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        #endif
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Fonts", isDirectory: true)
    }

    /// `--hanyi` 盯哪个目录。nil = 让脚本按 `~/Downloads` / `~/桌面` / `~/Desktop` 自己找。
    ///
    /// 取证通道：`SILVICS_FONT_WATCH=/tmp/…` 只换「盯哪个目录」，盯着与校验仍是脚本同一份实现；
    /// 不设时不传 `--watch`，实际路径完全由脚本决定。
    static var watchDirectoryOverride: URL? {
        #if DEBUG
        if let override = ProcessInfo.processInfo.environment["SILVICS_FONT_WATCH"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        #endif
        return nil
    }
}

/// 脚本 `--json` 的输出。字段名与脚本里的 JSON 一一对应。
struct FontInstallReport: Decodable, Equatable {
    struct Family: Decodable, Equatable {
        let id: String
        let title: String
        let installed: Bool
        /// 字体文件里读出来的族名（优先拉丁写法）。
        let family: String?
        /// 代表字重的 PostScript 名。装了几个字重时取 Regular / 常规一档。
        let postscript: String?
        /// 代表字重（Regular / Light / W …）。
        let weight: String?
        /// 这一族装上的所有字重。
        let weights: [String]?
        let path: String?
    }

    /// 本次动作是否执行成功。检查模式下「还缺字体」不算失败（看 `allInstalled`）。
    let ok: Bool
    let action: String
    /// `--hanyi` 的结局：waiting / found / rejected / installed / timeout / cancelled。其他动作是 null。
    let state: String?
    let dest: String
    let version: String?
    let allInstalled: Bool
    let families: [Family]
    let message: String?

    static func decode(_ output: String) -> FontInstallReport? {
        try? JSONDecoder().decode(FontInstallReport.self, from: Data(output.utf8))
    }

    func family(_ id: String) -> Family? {
        families.first { $0.id == id }
    }

    /// 已安装字族的解析结果，交给 `Theme` 用来取 NSFont。
    ///
    /// 判定与命名只在 `scripts/install-fonts.sh` 里做一次：Swift 不再自己维护字体名清单。
    var installedFontNames: [AppearanceSettings.FontFamily: InstalledFontNames] {
        var result: [AppearanceSettings.FontFamily: InstalledFontNames] = [:]
        for entry in families where entry.installed {
            guard let family = AppearanceSettings.FontFamily(rawValue: entry.id),
                  family.requiresInstalledFont else { continue }
            result[family] = InstalledFontNames(
                family: entry.family ?? "",
                postscript: entry.postscript,
                weight: entry.weight,
                weights: entry.weights ?? []
            )
        }
        return result
    }

    /// 已经落在磁盘上的字体文件。装完要拿它注册进当前进程。
    var installedPaths: [URL] {
        families.compactMap { entry in
            guard entry.installed, let path = entry.path, !path.isEmpty else { return nil }
            return URL(fileURLWithPath: path)
        }
    }
}

/// 交给脚本的一次调用。`arguments` 与 `environment` 是纯数据，便于单测逐字核对。
struct FontInstallCommand: Equatable {
    enum Action: Equatable {
        case check
        case downloadWenKai
        case installFile(String)
        /// 打开汉仪字库产品页，盯下载目录，等用户自己下好再校验安装。
        case watchHanyi
    }

    /// 只用系统自带的 bash：不依赖用户的默认 shell 与交互式配置。
    static let shell = URL(fileURLWithPath: "/bin/bash")
    /// 脚本内部一律用绝对路径调工具；这里仍把 PATH 收到 /usr/bin:/bin，免得继承到 Xcode 的同名工具。
    static let searchPath = "/usr/bin:/bin"

    var executable: URL
    var arguments: [String]
    var environment: [String: String]

    static func make(
        action: Action,
        script: URL,
        destination: URL,
        watchDirectory: URL? = nil,
        baseEnvironment: [String: String] = ProcessInfo.processInfo.environment
    ) -> FontInstallCommand {
        var arguments = [script.path]
        switch action {
        case .check:
            arguments.append("--check")
        case .downloadWenKai:
            arguments.append("--wenkai")
        case .installFile(let path):
            arguments += ["--from", path]
        case .watchHanyi:
            arguments.append("--hanyi")
            if let watchDirectory {
                arguments += ["--watch", watchDirectory.path]
            }
        }
        arguments += ["--json", "--dest", destination.path]

        var environment = baseEnvironment
        environment["PATH"] = searchPath
        return FontInstallCommand(executable: shell, arguments: arguments, environment: environment)
    }
}

/// `--hanyi` 过程中脚本往 stderr 报的一个状态。`--json` 模式下每行一个。
struct FontWatchEvent: Decodable, Equatable, Sendable {
    let state: String
    let path: String?
    /// 从文件里读到的族名（被拒时告诉用户实际拿到的是什么）。
    let family: String?
    let message: String?

    static func decode(line: String) -> FontWatchEvent? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{") else { return nil }
        return try? JSONDecoder().decode(FontWatchEvent.self, from: Data(trimmed.utf8))
    }
}

/// 脚本执行结果。失败原因（stderr）要能带进界面，所以不抛错、不丢流。
struct FontCommandResult: Equatable {
    var status: Int32
    var stdout: String
    var stderr: String
}

protocol FontCommandRunning: Sendable {
    /// 跑一次脚本。`onEvent` 在进程运行期间就被回调（`--hanyi` 每换一个状态报一次），不在后台队列上等。
    func run(
        _ command: FontInstallCommand,
        onEvent: @Sendable @escaping (FontWatchEvent) -> Void
    ) async -> FontCommandResult

    /// 停掉正在跑的进程。没在跑就什么也不做。
    func cancel()
}

extension FontCommandRunning {
    func run(_ command: FontInstallCommand) async -> FontCommandResult {
        await run(command) { _ in }
    }

    func cancel() {}
}

/// 真正起进程。在后台队列上跑并读干两条管道，主线程不会因为下载 26 MB 而卡住。
///
/// stderr 逐行切分：`--hanyi` 等待期间靠这几行 JSON 告诉界面「在等 / 发现了 / 跳过了」。
struct ShellFontCommandRunner: FontCommandRunning {
    /// 当前进程的句柄：取消就是给它发 SIGTERM。
    private let current = FontProcessBox()

    func cancel() {
        current.terminate()
    }

    func run(
        _ command: FontInstallCommand,
        onEvent: @Sendable @escaping (FontWatchEvent) -> Void
    ) async -> FontCommandResult {
        let current = current
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: Self.execute(command, onEvent: onEvent, current: current))
            }
        }
    }

    static func execute(
        _ command: FontInstallCommand,
        onEvent: (@Sendable (FontWatchEvent) -> Void)? = nil,
        current: FontProcessBox? = nil
    ) -> FontCommandResult {
        let process = Process()
        process.executableURL = command.executable
        process.arguments = command.arguments
        process.environment = command.environment

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        // stdin 关掉：脚本不该等输入。
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return FontCommandResult(
                status: 127,
                stdout: "",
                stderr: "起不了脚本（\(command.executable.path)）：\(error.localizedDescription)"
            )
        }
        current?.set(process)
        defer { current?.set(nil) }

        // 两条管道必须同时读：先等退出再读，脚本输出填满管道缓冲区就会死锁。
        let stdoutBox = FontOutputBox()
        let stderrBox = FontOutputBox()
        let stderrLines = FontLineStream()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            stdoutBox.set(stdoutPipe.fileHandleForReading.readDataToEndOfFile())
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let handle = stderrPipe.fileHandleForReading
            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                stderrBox.append(chunk)
                for line in stderrLines.append(chunk) {
                    if let event = FontWatchEvent.decode(line: line) { onEvent?(event) }
                }
            }
            if let last = stderrLines.finish(), let event = FontWatchEvent.decode(line: last) {
                onEvent?(event)
            }
            group.leave()
        }
        group.wait()
        process.waitUntilExit()

        return FontCommandResult(
            status: process.terminationStatus,
            stdout: String(decoding: stdoutBox.value, as: UTF8.self),
            stderr: String(decoding: stderrBox.value, as: UTF8.self)
        )
    }
}

/// 两个读取线程各写一份数据，用锁隔开。
private final class FontOutputBox: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func set(_ newValue: Data) {
        lock.lock()
        data = newValue
        lock.unlock()
    }

    func append(_ chunk: Data) {
        lock.lock()
        data.append(chunk)
        lock.unlock()
    }

    var value: Data {
        lock.lock()
        defer { lock.unlock() }
        return data
    }
}

/// stderr 按行切分：只交出以换行结尾的完整行，剩下的留到下一次（或 `finish()`）再给。
private final class FontLineStream: @unchecked Sendable {
    private let lock = NSLock()
    private var pending = Data()

    func append(_ chunk: Data) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        pending.append(chunk)
        var lines: [String] = []
        while let index = pending.firstIndex(of: 0x0a) {
            lines.append(String(decoding: pending[pending.startIndex..<index], as: UTF8.self))
            pending.removeSubrange(pending.startIndex...index)
        }
        return lines
    }

    func finish() -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard !pending.isEmpty else { return nil }
        let tail = String(decoding: pending, as: UTF8.self)
        pending.removeAll()
        return tail
    }
}

/// 进度事件的线程安全日志：脚本在后台线程推事件，测试要在主线程按顺序读全。
final class FontEventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [FontWatchEvent] = []

    var events: [FontWatchEvent] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func append(_ event: FontWatchEvent) {
        lock.lock()
        storage.append(event)
        lock.unlock()
    }

    func reset() {
        lock.lock()
        storage.removeAll()
        lock.unlock()
    }
}

/// 正在跑的脚本进程。取消就是给它发 SIGTERM：脚本收到后清临时目录、补一份 JSON 报告再退。
final class FontProcessBox: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?

    func set(_ newValue: Process?) {
        lock.lock()
        process = newValue
        lock.unlock()
    }

    func terminate() {
        lock.lock()
        let running = process
        lock.unlock()
        guard let running, running.isRunning else { return }
        running.terminate()
    }
}

/// 把字体文件注册进当前进程。
///
/// 用 process 作用域：这只影响本进程，立刻能取到 `NSFont`，不改用户的字体注册表。
/// 字体文件本身已经装进 `~/Library/Fonts`（或指定目录），下次启动由系统接管。
enum ProcessFontRegistrar {
    @discardableResult
    static func register(_ urls: [URL]) -> Int {
        var count = 0
        for url in urls {
            var error: Unmanaged<CFError>?
            let ok = CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error)
            if !ok { error?.release() }
            if ok { count += 1 }
        }
        return count
    }
}

/// 字体这一节能出现哪些动作。
///
/// 抽成纯函数：已安装时**不能**出现下载入口（重复下载 25 MB 是明确的缺陷），
/// 这条规则要能被单测钉住，而不是只靠界面上肉眼确认。
enum FontInstallAction: String, CaseIterable, Equatable {
    case downloadWenKai
    case installFromFile
    case openFontBook
    case revealInFontBook
    case openHanyiPage
    /// 一步安装汉仪空山楷：开页面 + 盯下载目录，用户自己下完就自动校验安装。
    case watchHanyiDownload
}

enum FontInstallActions {
    static func actions(
        for family: AppearanceSettings.FontFamily,
        installed: Bool
    ) -> [FontInstallAction] {
        if installed {
            return [.revealInFontBook]
        }
        var actions: [FontInstallAction] = []
        if family.canAutoInstall {
            actions.append(.downloadWenKai)
        }
        if family == .kongshanKai {
            actions.append(.watchHanyiDownload)
        }
        actions.append(.installFromFile)
        actions.append(.openFontBook)
        if family == .kongshanKai {
            actions.append(.openHanyiPage)
        }
        return actions
    }
}

/// 设置页上两个「用户自己去找」的入口。
///
/// 汉仪空山楷是专有字体：应用不下载、不附带、不再分发，也不自动化登录。
/// 自动化到此为止：打开官方页面，盯用户自己下载出来的文件，校验后安装。
enum FontInstallLinks {
    static let hanyiProductPage = URL(string: "https://www.hanyi.com.cn/productdetail?id=9024&type=0")!

    /// 系统字体册。macOS 13 起在 `/System/Applications`，旧位置留一个兜底。
    static func fontBookApplication(fileManager: FileManager = .default) -> URL? {
        let candidates = [
            "/System/Applications/Font Book.app",
            "/System/Library/CoreServices/Applications/Font Book.app",
        ]
        for path in candidates where fileManager.fileExists(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }
}

/// 安装状态机：检查、下载安装、从文件安装。
///
/// 所有进程都交给 `FontCommandRunning`，主线程只收结果；测试注入假 runner，不联网。
@MainActor
@Observable
final class FontInstaller {
    enum Phase: Equatable {
        case idle
        /// 正在跑的动作（中文，直接显示在设置页）。
        case running(String)
        case succeeded(String)
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    /// 当前 phase 是谁写的：检查还是安装。
    /// 检查是后台刷新，只清它自己上一次留下的失败；安装失败的原因必须留在界面上，
    /// 不能被紧随其后的那次检查抹掉（非字体文件被拒时，那句红字是唯一的解释）。
    private enum PhaseSource { case check, install }
    private var phaseSource: PhaseSource = .check
    private(set) var report: FontInstallReport?
    /// 字体可用性变了（装完 / 检查完）：界面要重排正文、清掉按字体名缓存的排版数值。
    var onAvailabilityChange: (() -> Void)?

    /// 正在跑「获取并安装汉仪空山楷」：等待期间界面要能取消。
    private(set) var isWatchingHanyi = false
    private var cancelledWatch = false
    /// 脚本在后台线程推事件，测试要在主线程按顺序读到全部事件，所以用一份带锁的日志。
    private nonisolated let watchLog = FontEventLog()
    var watchEvents: [FontWatchEvent] { watchLog.events }

    private let scriptURL: URL?
    private let destination: URL
    private let watchDirectory: URL?
    private let runner: any FontCommandRunning
    private let register: ([URL]) -> Void

    init(
        scriptURL: URL? = FontInstallScript.resolve(),
        destination: URL = FontInstallScript.defaultDestination,
        watchDirectory: URL? = FontInstallScript.watchDirectoryOverride,
        runner: any FontCommandRunning = ShellFontCommandRunner(),
        register: @escaping ([URL]) -> Void = { ProcessFontRegistrar.register($0) }
    ) {
        self.scriptURL = scriptURL
        self.destination = destination
        self.watchDirectory = watchDirectory
        self.runner = runner
        self.register = register
    }

    /// 某个字体族是否已安装（以脚本的检查结果为准）。
    func isInstalled(_ family: AppearanceSettings.FontFamily) -> Bool {
        report?.family(family.rawValue)?.installed ?? false
    }

    var isRunning: Bool {
        if case .running = phase { return true }
        return false
    }

    /// 重新检查一遍。缺字体不算失败，只有脚本本身跑不起来才算。
    func check() async {
        guard let command = makeCommand(.check) else {
            phase = .failed(missingScriptMessage)
            phaseSource = .check
            return
        }
        let result = await runner.run(command)
        guard let report = FontInstallReport.decode(result.stdout) else {
            phase = .failed(Self.failureMessage(result))
            phaseSource = .check
            return
        }
        self.report = report
        apply(report)
        // 检查是后台刷新，不动「装完 / 失败」的提示：只清掉上一次检查自己的失败。
        if case .failed = phase, phaseSource == .check {
            phase = .idle
        }
    }

    /// 下载并安装霞鹜文楷。返回是否装成。
    @discardableResult
    func installWenKai() async -> Bool {
        await install(
            action: .downloadWenKai,
            family: .wenKai,
            running: "正在下载并安装霞鹜文楷…"
        )
    }

    /// 安装用户自己有的字体文件（汉仪空山楷走这条）。
    @discardableResult
    func installFromFile(_ url: URL, family: AppearanceSettings.FontFamily) async -> Bool {
        await install(
            action: .installFile(url.path),
            family: family,
            running: "正在安装 \(url.lastPathComponent)…"
        )
    }

    /// 一步安装汉仪空山楷：脚本打开产品页，盯下载目录，用户自己下好就校验安装。
    ///
    /// 应用自己不碰汉仪的文件：不抓页面、不存登录、不把文件打进包里。
    /// 等待期间可以用 `cancelHanyiWatch()` 随时停下，不留下盯目录的进程。
    @discardableResult
    func watchHanyiDownload() async -> Bool {
        guard let command = makeCommand(.watchHanyi) else {
            phase = .failed(missingScriptMessage)
            return false
        }
        watchLog.reset()
        cancelledWatch = false
        isWatchingHanyi = true
        phase = .running("正在等待你从汉仪字库下载汉仪空山楷…")
        phaseSource = .install

        let result = await runner.run(command) { [weak self] event in
            self?.note(event)
        }
        isWatchingHanyi = false

        if cancelledWatch {
            cancelledWatch = false
            if let report = FontInstallReport.decode(result.stdout) {
                self.report = report
                apply(report)
            }
            phase = .idle
            return false
        }
        return settle(result, family: .kongshanKai)
    }

    /// 停掉等待：给脚本发 SIGTERM，它清临时目录、补一份报告再退。
    /// 取消不算失败，界面上不留红字。
    func cancelHanyiWatch() {
        guard isWatchingHanyi else { return }
        cancelledWatch = true
        runner.cancel()
    }

    private func install(
        action: FontInstallCommand.Action,
        family: AppearanceSettings.FontFamily,
        running: String
    ) async -> Bool {
        guard let command = makeCommand(action) else {
            phase = .failed(missingScriptMessage)
            return false
        }
        phase = .running(running)
        phaseSource = .install
        let result = await runner.run(command) { _ in }
        return settle(result, family: family)
    }

    /// 收尾：报告解析 → 注册字体 → 成功 / 失败文案。安装与等待两条路共用。
    private func settle(_ result: FontCommandResult, family: AppearanceSettings.FontFamily) -> Bool {
        guard let report = FontInstallReport.decode(result.stdout) else {
            phase = .failed(Self.failureMessage(result))
            return false
        }
        self.report = report
        apply(report)

        guard result.status == 0, report.ok else {
            let reason = report.message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            phase = .failed(reason.isEmpty ? Self.failureMessage(result) : reason)
            return false
        }
        guard let entry = report.family(family.rawValue), entry.installed else {
            phase = .failed("文件已复制到 \(report.dest)，但没识别出「\(family.title)」的字体名。确认选的是这个字体族的 .ttf / .otf / .ttc。")
            return false
        }
        let postscript = entry.postscript.map { "（\($0)）" } ?? ""
        phase = .succeeded("已安装 \(family.title)\(postscript)")
        return true
    }

    /// 脚本报回来的进度 → 设置页上那一行文字。纯函数，单测逐条核对。
    /// 收尾状态（installed / timeout / cancelled）由最后那份报告统一渲染，这里返回 nil。
    static func progressText(for event: FontWatchEvent) -> String? {
        switch event.state {
        case "waiting":
            return event.message ?? "正在等待你从汉仪字库下载汉仪空山楷…"
        case "found":
            return "发现新文件：\(fileName(event.path))，正在校验…"
        case "rejected":
            let why = event.family.map { "不是汉仪空山楷（读到 \($0)）" } ?? "不是汉仪空山楷"
            return "已跳过 \(fileName(event.path))：\(why)。继续等待…"
        default:
            return nil
        }
    }

    private static func fileName(_ path: String?) -> String {
        guard let path, !path.isEmpty else { return "新文件" }
        return URL(fileURLWithPath: path).lastPathComponent
    }

    /// 从后台线程收到一条进度：先记进日志（测试与上报要完整顺序），再回主线程改界面。
    private nonisolated func note(_ event: FontWatchEvent) {
        watchLog.append(event)
        Task { @MainActor in self.applyProgress(event) }
    }

    private func applyProgress(_ event: FontWatchEvent) {
        guard isWatchingHanyi, let text = Self.progressText(for: event) else { return }
        phase = .running(text)
    }

    private var missingScriptMessage: String {
        "找不到安装脚本 \(FontInstallScript.fileName)。重装应用，或在仓库里跑 xcodegen generate 后重新构建。"
    }

    private func makeCommand(_ action: FontInstallCommand.Action) -> FontInstallCommand? {
        guard let scriptURL else { return nil }
        return FontInstallCommand.make(
            action: action,
            script: scriptURL,
            destination: destination,
            watchDirectory: watchDirectory
        )
    }    /// 装好之后立刻能用：注册进本进程，再通知界面重排。
    ///
    /// 只有「已安装的字体族集合」变了才通知：设置页每次打开都会跑一次检查，
    /// 每次都让编辑区整篇重排是白费。
    private func apply(_ report: FontInstallReport) {
        let installedIDs = Set(report.families.filter(\.installed).map(\.id))
        let changed = installedIDs != knownInstalledIDs
        let isFirstReport = knownInstalledIDs == nil
        knownInstalledIDs = installedIDs

        let urls = report.installedPaths
        if !urls.isEmpty {
            register(urls)
        }
        if changed && !isFirstReport {
            onAvailabilityChange?()
        }
    }

    /// 上一次报告里已安装的字体族 id。nil 表示还没检查过。
    private var knownInstalledIDs: Set<String>?
    /// 失败原因要带脚本的 stderr：脚本自己打印的中文原因在主线程上是唯一线索。
    static func failureMessage(_ result: FontCommandResult) -> String {
        let stderr = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        let stdout = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let detail = stderr.isEmpty ? stdout : stderr
        let suffix = detail.isEmpty ? "" : "：\(detail)"
        return "字体脚本执行失败（退出码 \(result.status)）\(suffix)"
    }
}
