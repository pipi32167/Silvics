import Foundation

/// 剪藏原页快照的落盘与读取。
///
/// 存一份抓取回来的原始 HTML，排版（标题、列表、表格、脚注、引用样式）就能按原样还原。
/// 位置与剪藏图片同目录：`<vault>/attachments/<note-id>/original.html`，所以：
///
/// - 不进 manifest，不改 `VaultFormat`；`verify()` 不会因为多一个快照报漂移。
/// - 跟着 vault 一起备份；进不进 git 由 `SyncSettings.syncClipSnapshots` 决定，
///   与 `syncClips` 一同控制（关掉同步剪藏时快照与图片一起排除）。
/// - 单文件原子写：先写同目录临时文件再替换；校验、大小或写入失败都**保留旧文件**。
///
/// 这个类型只管字节：要不要存、什么时候存由保存剪藏的那条链路按 `ClipSettings.saveSnapshots` 决定。
enum ClipSnapshotStore {

    /// 快照文件名。一篇剪藏一份。
    static let fileName = "original.html"

    /// 单份快照上限（UTF-8 字节）。抓取与文件导入的上限是 5 MB（`ClipFetchService` /
    /// `ClipFileImport`），粘贴或别处拿来的 HTML 给些余量，但不能无限大。
    static let maxBytes = 20 * 1024 * 1024

    /// 笔记 id 的长度上限。真 id 是 `n<毫秒><36 进制>`，十几个字符。
    static let maxNoteIDLength = 128

    /// 读哪个 id、删哪个 id 都由它校验：只收 ASCII 字母、数字、`-`、`_`。
    ///
    /// 不允许 `.`、`/`、`\`，所以 `../` 这类路径穿越在拼路径之前就被挡住。
    private static let allowedIDCharacters: Set<Unicode.Scalar> = {
        var set = Set<Unicode.Scalar>()
        for char in "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_" {
            for scalar in char.unicodeScalars { set.insert(scalar) }
        }
        return set
    }()

    enum SnapshotError: Error, LocalizedError, Equatable {
        /// 笔记 id 不合法（空、太长、带路径分隔符或其它字符）。拼路径前就该挡住。
        case invalidNoteID
        /// 要保存的内容是空的：存下来只会让「原页」打开一片空白。
        case empty
        /// 超过 `maxBytes`（按 UTF-8 字节算）。
        case tooLarge(Int)
        /// 磁盘上的快照不是合法 UTF-8。我们写进去的都是 Swift String，只可能是被外部改坏。
        case notUTF8

        var errorDescription: String? {
            switch self {
            case .invalidNoteID:
                return "笔记 id 不能用来拼附件路径"
            case .empty:
                return "原页快照内容是空的"
            case .tooLarge(let bytes):
                return "原页快照超过 \(ClipSnapshotStore.maxBytes) 字节（实际 \(bytes)）"
            case .notUTF8:
                return "原页快照不是合法的 UTF-8 文本"
            }
        }
    }

    // MARK: - 路径

    /// 相对 vault 的路径：`attachments/<note-id>/original.html`。
    ///
    /// 与 `ClipAttachments` 的图片同目录。不校验 id（只拼字符串）；落盘、读取一律走下面校验过的入口。
    static func relativePath(noteID: String) -> String {
        "\(ClipAttachments.dirName)/\(noteID)/\(fileName)"
    }

    /// 快照文件的完整 URL。`noteID` 不合法时抛 `invalidNoteID`。
    static func fileURL(noteID: String, vaultURL: URL) throws -> URL {
        try validate(noteID: noteID)
        let file = vaultURL
            .appendingPathComponent(ClipAttachments.dirName, isDirectory: true)
            .appendingPathComponent(noteID, isDirectory: true)
            .appendingPathComponent(fileName, isDirectory: false)
        // id 已经限定成单层安全字符；再确认一次最终路径确实落在 vault 的 attachments 下。
        let root = canonicalPath(vaultURL)
        let target = canonicalPath(file)
        guard target.hasPrefix(root.hasSuffix("/") ? root : root + "/"),
              target.hasSuffix("/\(ClipAttachments.dirName)/\(noteID)/\(fileName)")
        else { throw SnapshotError.invalidNoteID }
        return file
    }

    /// 把路径归一到「真实父目录 + 还存在的尾部组件」：从最近存在的父目录解析符号链接，
    /// 再把尚不存在的组件原样拼回去。
    ///
    /// 不能只比 `standardizedFileURL`：它把**已存在**的 `/private/tmp/...` 根目录收成
    /// `/tmp/...`，对**尚未存在**的 `attachments/<id>/original.html` 却不收，于是新剪藏第一次
    /// 保存快照会被误判成越界（issue #115 取证时在隔离沙箱实测）。也不能简单剥掉 `/private`
    /// 前缀：那会把不相干的 `/private/foo` 与 `/foo` 当成同一处。只解析真实存在的父目录，
    /// 既能对齐别名路径，也能发现 `attachments` 这类指向 vault 外的符号链接。
    private static func canonicalPath(_ url: URL) -> String {
        let fm = FileManager.default
        var existing = url.standardizedFileURL
        var missingComponents: [String] = []
        while !fm.fileExists(atPath: existing.path), existing.path != "/" {
            let parent = existing.deletingLastPathComponent()
            if parent.path == existing.path { break }
            missingComponents.insert(existing.lastPathComponent, at: 0)
            existing = parent
        }
        var resolved = existing.resolvingSymlinksInPath().standardizedFileURL
        for component in missingComponents {
            resolved.appendPathComponent(component)
        }
        return resolved.standardizedFileURL.path
    }

    /// 这一篇有没有原页快照。`noteID` 不合法时返回 false（当不存在）。
    static func exists(noteID: String, vaultURL: URL) -> Bool {
        guard let file = try? fileURL(noteID: noteID, vaultURL: vaultURL) else { return false }
        return FileManager.default.fileExists(atPath: file.path)
    }

    /// 从 vault 相对路径认出快照：`attachments/<id>/original.html`。不是快照返回 nil。
    ///
    /// 层数不对、id 不合法、文件名不对都不算，免得把别处同名的文件当快照处理。
    static func noteID(fromRelativePath path: String) -> String? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3,
              parts[0] == ClipAttachments.dirName,
              parts[2] == fileName,
              (try? validate(noteID: parts[1])) != nil
        else { return nil }
        return parts[1]
    }

    // MARK: - 存取

    /// 保存原页快照。单文件原子写：先写同目录临时文件，再替换目标文件。
    ///
    /// - 校验在动盘之前：id 不合法、内容为空、超过 `maxBytes` 直接抛错，**旧文件原样留着**。
    /// - 内容与磁盘上一模一样时不重写（返回 `false`），避免无意义的 mtime 抖动。
    /// - 任何写入失败也会清掉临时文件并抛出，旧文件不动。
    ///
    /// - Returns: 真的写了字节返回 `true`；内容没变返回 `false`。
    @discardableResult
    static func save(html: String, noteID: String, vaultURL: URL) throws -> Bool {
        let data = Data(html.utf8)
        guard !data.isEmpty else { throw SnapshotError.empty }
        guard data.count <= maxBytes else { throw SnapshotError.tooLarge(data.count) }

        let file = try fileURL(noteID: noteID, vaultURL: vaultURL)
        let fm = FileManager.default
        if let attrs = try? fm.attributesOfItem(atPath: file.path),
           let existing = attrs[.size] as? NSNumber,
           existing.intValue == data.count,
           let current = try? Data(contentsOf: file),
           current == data {
            return false
        }

        let dir = file.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let tmp = dir.appendingPathComponent(".tmp-\(UUID().uuidString)", isDirectory: false)
        do {
            try data.write(to: tmp)
            if fm.fileExists(atPath: file.path) {
                _ = try fm.replaceItemAt(file, withItemAt: tmp)
            } else {
                try fm.moveItem(at: tmp, to: file)
            }
        } catch {
            try? fm.removeItem(at: tmp)
            throw error
        }
        return true
    }

    /// 读原页快照。文件不存在返回 `nil`；id 不合法、文件不是 UTF-8 或超过上限抛错。
    ///
    /// 读取上限与保存一致：正常写进来的永远不超过它，超了说明文件被外部换成了一个巨大的东西，
    /// 宁可报错也不要把几十 MB 读进内存。
    static func load(noteID: String, vaultURL: URL) throws -> String? {
        let file = try fileURL(noteID: noteID, vaultURL: vaultURL)
        let fm = FileManager.default
        guard fm.fileExists(atPath: file.path) else { return nil }
        if let attrs = try? fm.attributesOfItem(atPath: file.path),
           let size = attrs[.size] as? NSNumber,
           size.intValue > maxBytes {
            throw SnapshotError.tooLarge(size.intValue)
        }
        let data = try Data(contentsOf: file)
        guard data.count <= maxBytes else { throw SnapshotError.tooLarge(data.count) }
        guard String(data: data, encoding: .utf8) != nil else { throw SnapshotError.notUTF8 }
        // `String(data:encoding:)` 会吃掉开头的 BOM，`load` 回来的文本就和存进去的不一致了。
        // 合法性已经校验过，这里按字节原样解码，BOM 也留着。
        return String(decoding: data, as: UTF8.self)
    }

    /// 删掉原页快照，同目录的图片不碰。文件本来就不在返回 `false`（不抛错，删两次也安全）。
    @discardableResult
    static func delete(noteID: String, vaultURL: URL) throws -> Bool {
        let file = try fileURL(noteID: noteID, vaultURL: vaultURL)
        let fm = FileManager.default
        guard fm.fileExists(atPath: file.path) else { return false }
        try fm.removeItem(at: file)
        return true
    }

    // MARK: - git 排除用的 pathspec

    /// 只匹配快照文件本身的正面 pathspec（撤暂存区、列已跟踪文件用）。
    ///
    /// `:(glob)` 下 `*` 不跨 `/`，所以只命中 `attachments/<单层 id>/original.html`：
    /// 同目录的图片、子目录里同名的文件都不受影响。
    static let gitPathspec = ":(glob)\(ClipAttachments.dirName)/*/\(fileName)"

    /// 给 `git status` / `git add` 的排除形态（`:(exclude)` 只能是排除项，不能单独交给 `git reset`）。
    static let gitExcludePathspec = ":(exclude,glob)\(ClipAttachments.dirName)/*/\(fileName)"

    // MARK: - 校验

    private static func validate(noteID: String) throws {
        guard !noteID.isEmpty, noteID.count <= maxNoteIDLength else {
            throw SnapshotError.invalidNoteID
        }
        guard noteID.unicodeScalars.allSatisfy({ allowedIDCharacters.contains($0) }) else {
            throw SnapshotError.invalidNoteID
        }
        // 单层路径：以 `-` 开头不是穿越，但也不是我们生成的 id，一并拒掉更好排查。
        guard noteID.first != "-" else { throw SnapshotError.invalidNoteID }
    }
}
