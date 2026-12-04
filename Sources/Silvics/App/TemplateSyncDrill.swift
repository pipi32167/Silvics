#if DEBUG
import Foundation

/// 仅 DEBUG：`SILVICS_TEMPLATE_SYNC_DRILL=<dir>` 跑「两台设备同步日记模板」的命令行演练。
///
/// 用真 `AppDatabase` + 真 `VaultSync` + 本地 bare 仓库，不建测试替身：
/// 设备 A 写两份模板 → 同步 → 设备 B 同步 → 打印 B 磁盘上的模板与正文。
/// 对不上退出码 2。目录留着，可以用 `SILVICS_VAULT=<dir>/device-b` 打开 B 的面板截取证图。
enum TemplateSyncDrill {

    static func runIfRequested() {
        guard let raw = ProcessInfo.processInfo.environment["SILVICS_TEMPLATE_SYNC_DRILL"], !raw.isEmpty
        else { return }
        let root = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath, isDirectory: true)
        exit(run(root: root))
    }

    private static func run(root: URL) -> Int32 {
        do {
            let fm = FileManager.default
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            let remote = root.appendingPathComponent("remote.git", isDirectory: true)
            if fm.fileExists(atPath: remote.path) { try fm.removeItem(at: remote) }
            try git(at: root, ["init", "--bare", "-q", "-b", "main", remote.path])

            let a = try Device(name: "device-a", root: root, remote: remote)
            let b = try Device(name: "device-b", root: root, remote: remote)

            print("[drill] 远端 \(remote.path)")
            print("[drill] A vault \(a.vault.path)")
            print("[drill] B vault \(b.vault.path)")

            _ = try JournalTemplates.create(
                name: "工作", order: "1", body: "- [ ] 写批次 7 的测试\n- [ ] 回邮件", in: a.vault
            )
            _ = try JournalTemplates.create(name: "生活", order: "2", body: "- [ ] 买咖啡豆", in: a.vault)
            print("[drill] A 同步：\(try a.sync.sync().summary)")

            // B 第一次同步：应当拉到两份模板。
            print("[drill] B 同步：\(try b.sync.sync().summary)")
            let pulled = JournalTemplates.load(in: b.vault)
            print("[drill] B 磁盘上的模板：\(pulled.map(\.name))")

            // B 推回去，A 再拉一次：模板不能因此消失（`merge -s ours` 的回归点）。
            print("[drill] B 再同步：\(try b.sync.sync().summary)")
            print("[drill] A 再同步：\(try a.sync.sync().summary)")

            var failures = 0
            func check(_ ok: Bool, _ label: String) {
                print("[drill] \(ok ? "✓" : "✗") \(label)")
                if !ok { failures += 1 }
            }

            let names = pulled.map(\.name)
            check(names == ["工作", "生活"], "B 收到两份模板且按 order 排")
            check(
                pulled.first { $0.name == "工作" }?.body.contains("- [ ] 写批次 7 的测试") == true,
                "模板正文原样到了 B"
            )
            check(
                JournalTemplates.skeleton(named: names, in: b.vault).contains("## 工作"),
                "B 用拉到的模板能拼出骨架"
            )
            check(
                JournalTemplates.load(in: a.vault).map(\.name) == ["工作", "生活"],
                "A 再拉一次后模板还在"
            )
            let pulledBody = (try? String(
                contentsOf: b.vault.appendingPathComponent("templates/工作.md"),
                encoding: .utf8
            )) ?? ""
            check(!pulledBody.contains("<<<<<<<"), "模板文件里没有冲突标记")

            // `-z` + 关 quotePath：中文模板名默认会被 git 转成八进制转义。
            let tracked = try git(
                at: b.vault,
                ["-c", "core.quotePath=false", "ls-files", "-z", "--", "templates"]
            )
            .split(separator: "\0", omittingEmptySubsequences: true)
            .map(String.init)
            .sorted()
            print("[drill] B 仓库里的模板：\(tracked)")
            check(tracked == ["templates/工作.md", "templates/生活.md"], "模板进了 git")

            print("[drill] manifest 模板条数：\(manifestTemplateCount(in: b.vault))")
            check(manifestTemplateCount(in: b.vault) == 2, "manifest 里有两份模板")

            print("[drill] 结论：\(failures == 0 ? "模板跨设备同步符合预期" : "有 \(failures) 项不符")")
            return failures == 0 ? 0 : 2
        } catch {
            print("[drill] 失败：\(error)")
            return 2
        }
    }

    private struct Device {
        var repo: GRDBNoteRepository
        var sync: VaultSync
        var vault: URL

        init(name: String, root: URL, remote: URL) throws {
            let vault = root.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
            repo = GRDBNoteRepository(
                db: try AppDatabase.makeOnDisk(at: root.appendingPathComponent("\(name).sqlite")),
                vaultURL: vault
            )
            self.vault = vault
            var settings = SyncSettings()
            settings.vaultPath = vault.path
            settings.remoteURL = remote.path
            settings.authorName = name
            settings.authorEmail = "\(name)@example.com"
            sync = VaultSync(repo: repo, settings: settings)
        }
    }

    private static func manifestTemplateCount(in vault: URL) -> Int {
        guard let data = try? Data(contentsOf: vault.appendingPathComponent(VaultFormat.manifestName)),
              let manifest = VaultFormat.decodeManifest(data)
        else { return -1 }
        return manifest.templates.count
    }

    @discardableResult
    private static func git(at dir: URL, _ args: [String]) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = args
        p.currentDirectoryURL = dir
        var env = ProcessInfo.processInfo.environment
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GIT_AUTHOR_NAME"] = "drill"
        env["GIT_AUTHOR_EMAIL"] = "drill@example.com"
        env["GIT_COMMITTER_NAME"] = "drill"
        env["GIT_COMMITTER_EMAIL"] = "drill@example.com"
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let out = String(data: data, encoding: .utf8) ?? ""
        if p.terminationStatus != 0 {
            throw NSError(
                domain: "git",
                code: Int(p.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: out]
            )
        }
        return out
    }
}
#endif
