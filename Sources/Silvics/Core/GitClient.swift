import Foundation

/// 系统 git 的薄封装。
///
/// 只用命令行 git，不内嵌 libgit2：Mac 上系统自带，行为可预期，出错时输出能直接给人看。
/// GUI App 启动的进程拿不到终端里的 `ssh-agent`，所以显式指定私钥。
struct GitClient {

    var workDir: URL
    var sshKeyPath: String?
    var authorName: String
    var authorEmail: String

    enum Failure: LocalizedError {
        case gitMissing
        case failed(command: String, output: String)

        var errorDescription: String? {
            switch self {
            case .gitMissing:
                return "找不到 /usr/bin/git。需要先装 Xcode 或 Command Line Tools"
            case .failed(let command, let output):
                return "git \(command) 失败：\(output)"
            }
        }
    }

    // MARK: - 执行

    /// 执行并返回退出码与输出。判断成败只能看退出码：
    /// `allowFailure` 模式下 git 会把 `fatal: ...` 写进输出，拿输出内容当结果会误判。
    ///
    /// `trimOutput` 默认开，适合给人看的命令输出；读文件内容时必须关掉，
    /// 否则末尾换行被裁掉，字节与磁盘、base 副本对不上。
    func runChecked(_ args: [String], trimOutput: Bool = true) -> (status: Int32, output: String) {
        let result = runCheckedData(args)
        let raw = String(data: result.data, encoding: .utf8) ?? ""
        let output = trimOutput ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : raw
        return (result.status, output)
    }

    /// 与 `runChecked` 同一套进程环境，但返回原始字节。
    ///
    /// 快照这类按字节对比、按字节落盘的文件必须走它：经过 String 解码会把非法 UTF-8 变成空串，
    /// 把「读坏了」默默变成「内容不同」。
    func runCheckedData(_ args: [String]) -> (status: Int32, data: Data) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = args
        process.currentDirectoryURL = workDir

        var env = ProcessInfo.processInfo.environment
        env["PATH"] = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GIT_AUTHOR_NAME"] = authorName
        env["GIT_AUTHOR_EMAIL"] = authorEmail
        env["GIT_COMMITTER_NAME"] = authorName
        env["GIT_COMMITTER_EMAIL"] = authorEmail
        if let key = sshKeyPath, FileManager.default.fileExists(atPath: key) {
            env["GIT_SSH_COMMAND"] =
                "ssh -i \"\(key)\" -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=accept-new"
        }
        process.environment = env

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        do {
            try process.run()
        } catch {
            return (-1, Data())
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, data)
    }

    @discardableResult
    func run(_ args: [String], allowFailure: Bool = false) throws -> String {
        let result = runChecked(args)
        if result.status != 0 && !allowFailure {
            throw Failure.failed(command: args.joined(separator: " "), output: result.output)
        }
        return result.output
    }

    /// 成功才返回输出，失败一律 nil。所有「有没有 / 是什么」的判断都走这里。
    private func succeed(_ args: [String]) -> String? {
        let result = runChecked(args)
        return result.status == 0 ? result.output : nil
    }

    // MARK: - 仓库

    func isRepository() -> Bool {
        succeed(["rev-parse", "--is-inside-work-tree"]) == "true"
    }

    func initialize(remote: String, branch: String) throws {
        try run(["init", "-q", "-b", branch])
        if remoteURL() == nil {
            try run(["remote", "add", "origin", remote])
        } else {
            try run(["remote", "set-url", "origin", remote])
        }
    }

    func remoteURL() -> String? {
        let raw = succeed(["remote", "get-url", "origin"]) ?? ""
        return raw.isEmpty ? nil : raw
    }

    func setRemote(_ url: String) throws {
        if remoteURL() == nil {
            try run(["remote", "add", "origin", url])
        } else {
            try run(["remote", "set-url", "origin", url])
        }
    }

    func currentBranch() throws -> String {
        let name = succeed(["rev-parse", "--abbrev-ref", "HEAD"]) ?? ""
        return name.isEmpty || name == "HEAD" ? "main" : name
    }

    /// 把一个排除项拼成 git 的排除 pathspec。
    ///
    /// 普通路径（`clips`、`attachments`）套上 `:(exclude)`；
    /// 已经带排除魔法的（`:(exclude,glob)attachments/*/original.html`，只要排除某类文件）原样用，
    /// 不能再套一层：`:(exclude):(exclude,glob)…` 不是合法 pathspec。
    private static func excludePathspec(_ entry: String) -> String {
        entry.hasPrefix(":(exclude") ? entry : ":(exclude)\(entry)"
    }

    /// 工作区里有改动吗（含未跟踪文件）。`excluding` 传 vault 内相对目录或排除形态的 pathspec，
    /// 用于跳过不参与同步的类型。
    func hasLocalChanges(excluding: [String] = []) -> Bool {
        var args = ["status", "--porcelain"]
        if !excluding.isEmpty {
            args.append("--")
            args.append(".")
            args.append(contentsOf: excluding.map(Self.excludePathspec))
        }
        let out = succeed(args) ?? ""
        return !out.isEmpty
    }

    func stageAll(excluding: [String] = []) throws {
        var args = ["add", "-A"]
        if !excluding.isEmpty {
            args.append("--")
            args.append(".")
            args.append(contentsOf: excluding.map(Self.excludePathspec))
        }
        try run(args)
    }

    /// 只暂存指定路径（`git add -A -- <路径>`）。
    ///
    /// `stageAll(excluding:)` 排除了快照，但三方合并取远端版本时必须把那一份放回暂存区，
    /// 否则合并提交（`-s ours`）的树里没有它，远端最新树上的快照就被推掉了。
    func stage(_ paths: [String]) throws {
        guard !paths.isEmpty else { return }
        try run(["add", "-A", "--"] + paths)
    }

    /// 把某些路径撤出暂存区。传的是正面 pathspec（目录、文件或 `:(glob)` 模式）：
    /// `git reset` 不认单独的 `:(exclude)`，那样会把「除它以外全部」撤掉。
    func unstage(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        _ = succeed(["reset", "-q", "--"] + paths)
    }

    func stagedChangesExist() -> Bool {
        let out = succeed(["diff", "--cached", "--name-only"]) ?? ""
        return !out.isEmpty
    }

    func commit(_ message: String, allowEmpty: Bool = false) throws {
        var args = ["commit", "-q", "-m", message]
        if allowEmpty { args.insert("--allow-empty", at: 1) }
        try run(args)
    }

    func fetch() throws {
        try run(["fetch", "-q", "origin"])
    }

    func remoteBranchExists(_ branch: String) -> Bool {
        succeed(["rev-parse", "--verify", "-q", "origin/\(branch)"]) != nil
    }

    /// (领先, 落后)。没有远端分支时返回 (0, 0)。
    func aheadBehind(branch: String) -> (ahead: Int, behind: Int) {
        guard remoteBranchExists(branch) else { return (0, 0) }
        let out = succeed(["rev-list", "--count", "--left-right", "HEAD...origin/\(branch)"]) ?? ""
        let parts = out.split(whereSeparator: { $0 == "\t" || $0 == " " })
        guard parts.count == 2, let ahead = Int(parts[0]), let behind = Int(parts[1]) else {
            return (0, 0)
        }
        return (ahead, behind)
    }

    func push(branch: String, setUpstream: Bool = false) throws {
        var args = ["push", "-q", "origin", branch]
        if setUpstream { args.insert("-u", at: 1) }
        try run(args)
    }

    func mergeBase(_ ref: String) -> String? {
        let value = succeed(["merge-base", "HEAD", ref]) ?? ""
        return value.isEmpty ? nil : value
    }

    /// 某个版本相对另一个版本改过的路径。
    ///
    /// 用 `-z`：非 ASCII 文件名（模板叫「工作」）默认会被 git 加引号并转成八进制转义，
    /// 解析出来的路径既判不出目录也找不到文件。NUL 分隔拿到的是原始字节。
    ///
    /// `noRenames` 只给模板用。开着改名检测时，模板改名只报新增路径，「旧名字被删」
    /// 那一半丢了，另一台机器上就会旧名、新名各留一份；关掉后就是「删旧 + 建新」两条。
    /// 笔记不能关：改类型会让文件换目录，拆成删旧 + 建新会把同一篇当成「远端删了」删掉。
    func changedPaths(from: String, to: String, noRenames: Bool = false) -> [String] {
        var args = ["diff", "--name-only", "-z"]
        if noRenames { args.append("--no-renames") }
        args.append(contentsOf: [from, to])
        let out = succeed(args) ?? ""
        return out.split(separator: "\0", omittingEmptySubsequences: true).map(String.init)
    }

    func pathExists(_ path: String, ref: String) -> Bool {
        succeed(["ls-tree", "--name-only", ref, "--", path])?.isEmpty == false
    }

    /// 读某个版本里的文件内容。文件在该版本里不存在时返回 nil（表示「远端删了」）。
    ///
    /// 按原字节返回，不裁空白：模板的三方合并直接拿它和磁盘、`.base/` 比，
    /// 末尾换行被裁掉就会把「没改」判成「两边都改了」。
    func fileContent(path: String, ref: String) -> String? {
        guard pathExists(path, ref: ref) else { return nil }
        let result = runChecked(["show", "\(ref):\(path)"], trimOutput: false)
        return result.status == 0 ? result.output : nil
    }

    /// 某个版本里这个路径的条目（mode 与 blob sha）。路径不存在返回 nil；
    /// **git 本身出错抛错**，不能把读失败当成「该版本里没有这个文件」—— 同步里那等于把对面当删除。
    func fileEntry(path: String, ref: String) throws -> (mode: String, sha: String)? {
        let listed = runChecked(["ls-tree", ref, "--", path])
        guard listed.status == 0 else {
            throw Failure.failed(command: "ls-tree \(ref) -- \(path)", output: listed.output)
        }
        let line = listed.output.split(separator: "\n").first.map(String.init) ?? ""
        guard !line.isEmpty else { return nil }
        let head = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false).first
            .map(String.init) ?? ""
        let parts = head.split(separator: " ").map(String.init)
        guard parts.count >= 3 else {
            throw Failure.failed(command: "ls-tree \(ref) -- \(path)", output: line)
        }
        return (parts[0], parts[2])
    }

    /// 读某个版本里的文件原始字节。路径不存在返回 nil；git 读失败抛错（同上，不当成删除）。
    func fileData(path: String, ref: String) throws -> Data? {
        guard try fileEntry(path: path, ref: ref) != nil else { return nil }
        let shown = runCheckedData(["show", "\(ref):\(path)"])
        guard shown.status == 0 else {
            throw Failure.failed(
                command: "show \(ref):\(path)",
                output: String(decoding: shown.data, as: UTF8.self)
            )
        }
        return shown.data
    }

    /// 按 raw blob id 读任意历史对象（原始字节）。关闭剪藏同步期间记下的 base blob 恢复时用。
    func blobData(sha: String) throws -> Data {
        let shown = runCheckedData(["cat-file", "blob", sha])
        guard shown.status == 0 else {
            throw Failure.failed(
                command: "cat-file blob \(sha)",
                output: String(decoding: shown.data, as: UTF8.self)
            )
        }
        return shown.data
    }

    /// 只改索引里的一个条目（`update-index --add --cacheinfo`），不碰工作区文件。
    /// 关闭快照同步时用远端那一份占住合并树，本机工作区里的快照原样不动。
    func updateIndex(mode: String, sha: String, path: String) throws {
        try run(["update-index", "--add", "--cacheinfo", "\(mode),\(sha),\(path)"])
    }

    /// 只把路径从索引里拿掉（`update-index --force-remove`），**不删工作区文件**。
    func removeFromIndex(_ paths: [String]) throws {
        guard !paths.isEmpty else { return }
        try run(["update-index", "--force-remove", "--"] + paths)
    }

    /// 以我方为准生成合并提交，冲突留给我们自己算，绝不让 git 往正文里写 `<<<<<<<`。
    func beginMergeKeepingOurs(_ ref: String, allowUnrelated: Bool = false) {
        var args = ["merge", "-s", "ours", "--no-commit", "--no-ff"]
        if allowUnrelated { args.append("--allow-unrelated-histories") }
        args.append(ref)
        _ = runChecked(args)
    }

    /// 工作区与某个版本完全一致吗。
    func isTreeEqual(to ref: String) -> Bool {
        // `git diff --quiet` 用退出码表达结果，没有输出。
        runChecked(["diff", "--quiet", ref]).status == 0
    }

    func resetHard(_ ref: String) {
        _ = runChecked(["reset", "--hard", "-q", ref])
    }

    func abortMerge() {
        _ = runChecked(["merge", "--abort"])
    }

    func headSubject() -> String {
        succeed(["log", "-1", "--pretty=%s"]) ?? ""
    }
}
