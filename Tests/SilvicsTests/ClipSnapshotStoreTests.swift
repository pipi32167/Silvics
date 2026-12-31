import XCTest
@testable import Silvics

/// 剪藏原页快照的落盘与读取。`attachments/<note-id>/original.html`。
final class ClipSnapshotStoreTests: XCTestCase {

    private var vault: TempVault!
    private let noteID = "n1795488810644ab12"
    private let html = """
    <!doctype html>
    <html><head><meta charset="utf-8"><title>稀疏重复优于集中突击</title></head>
    <body><article><h1>稀疏重复优于集中突击</h1><p>第一段，带 emoji 🍃 与「引号」。</p></article></body></html>
    """

    override func setUpWithError() throws {
        vault = TempVault("clip-snapshots")
    }

    override func tearDown() {
        vault = nil
    }

    private var snapshotURL: URL {
        vault.url
            .appendingPathComponent("attachments", isDirectory: true)
            .appendingPathComponent(noteID, isDirectory: true)
            .appendingPathComponent("original.html")
    }

    // MARK: - 路径

    func testSnapshotLivesNextToAttachments() throws {
        XCTAssertEqual(ClipSnapshotStore.fileName, "original.html")
        XCTAssertEqual(ClipSnapshotStore.relativePath(noteID: noteID), "attachments/\(noteID)/original.html")
        let url = try ClipSnapshotStore.fileURL(noteID: noteID, vaultURL: vault.url)
        XCTAssertEqual(
            url.standardizedFileURL.path,
            ClipAttachments.directory(noteID: noteID, vaultURL: vault.url)
                .appendingPathComponent("original.html").standardizedFileURL.path,
            "与剪藏图片同一个目录：attachments/<id>/"
        )
    }

    /// 新剪藏的 `original.html` 还不存在时，vault 走 `/private/tmp/...` 别名也要能保存。
    ///
    /// `standardizedFileURL` 对已存在的根目录解析 `/private/tmp` → `/tmp`，对尚未存在的目标
    /// 文件却不解析，原来的前缀校验会把同一条路径判成越界（issue #115 集成取证实测）。
    func testNewSnapshotUnderPrivateTmpAliasPathIsAccepted() throws {
        let name = "silvics-snapshot-alias-\(UUID().uuidString)"
        let aliasVault = URL(fileURLWithPath: "/private/tmp/\(name)/vault", isDirectory: true)
        let otherVault = URL(fileURLWithPath: "/tmp/\(name)/vault", isDirectory: true)
        try FileManager.default.createDirectory(at: aliasVault, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: aliasVault.deletingLastPathComponent()) }

        let id = "n1798677780934p6mm1z"
        _ = try ClipSnapshotStore.fileURL(noteID: id, vaultURL: aliasVault)
        XCTAssertNoThrow(try ClipSnapshotStore.save(html: html, noteID: id, vaultURL: aliasVault))
        XCTAssertTrue(ClipSnapshotStore.exists(noteID: id, vaultURL: aliasVault))
        XCTAssertEqual(try ClipSnapshotStore.load(noteID: id, vaultURL: aliasVault), html)
        XCTAssertEqual(try ClipSnapshotStore.load(noteID: id, vaultURL: otherVault), html)
        let aliasURL = try ClipSnapshotStore.fileURL(noteID: id, vaultURL: aliasVault)
        let otherURL = try ClipSnapshotStore.fileURL(noteID: id, vaultURL: otherVault)
        XCTAssertEqual(
            aliasURL.standardizedFileURL, otherURL.standardizedFileURL,
            "保存后两种写法解析到同一个文件"
        )

        // 路径保护仍然生效：非法 id 不能借别名绕过。
        XCTAssertThrowsError(try ClipSnapshotStore.fileURL(noteID: "../\(id)", vaultURL: aliasVault))
            { error in
                XCTAssertEqual(error as? ClipSnapshotStore.SnapshotError, .invalidNoteID)
            }
    }

    /// vault 里的 `attachments` 若是指向 vault 外的符号链接，快照路径必须被拒（不能借别名越界）。
    func testSnapshotPathThroughSymlinkOutsideVaultIsRejected() throws {
        let name = "silvics-snapshot-link-\(UUID().uuidString)"
        let root = URL(fileURLWithPath: "/private/tmp/\(name)", isDirectory: true)
        let vaultURL = root.appendingPathComponent("vault", isDirectory: true)
        let outside = root.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: vaultURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let link = vaultURL.appendingPathComponent("attachments", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)

        let id = "n1798677780934p6mm1z"
        XCTAssertThrowsError(try ClipSnapshotStore.fileURL(noteID: id, vaultURL: vaultURL)) { error in
            XCTAssertEqual(error as? ClipSnapshotStore.SnapshotError, .invalidNoteID)
        }
        XCTAssertThrowsError(try ClipSnapshotStore.save(html: html, noteID: id, vaultURL: vaultURL)) { error in
            XCTAssertEqual(error as? ClipSnapshotStore.SnapshotError, .invalidNoteID)
        }
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: outside.appendingPathComponent("\(id)/original.html").path
            ),
            "不能写到 vault 外"
        )
    }

    // MARK: - 存取

    func testSaveLoadRoundTrip() throws {
        try ClipSnapshotStore.save(html: html, noteID: noteID, vaultURL: vault.url)
        XCTAssertEqual(try ClipSnapshotStore.load(noteID: noteID, vaultURL: vault.url), html)
        XCTAssertTrue(ClipSnapshotStore.exists(noteID: noteID, vaultURL: vault.url))
    }

    func testBytesArePreservedExactlyAcrossLineEndingsAndUnicode() throws {
        let exact = "\u{FEFF}<html>\r\n<body>中文\n第二行\t制表</body>\r\n</html>"
        try ClipSnapshotStore.save(html: exact, noteID: noteID, vaultURL: vault.url)
        XCTAssertEqual(try Data(contentsOf: snapshotURL), Data(exact.utf8), "落盘字节要与传入文本完全一致")
        XCTAssertEqual(try ClipSnapshotStore.load(noteID: noteID, vaultURL: vault.url), exact)
    }

    func testLoadReturnsNilWhenAbsentAndCreatesNothing() throws {
        XCTAssertNil(try ClipSnapshotStore.load(noteID: noteID, vaultURL: vault.url))
        XCTAssertFalse(ClipSnapshotStore.exists(noteID: noteID, vaultURL: vault.url))
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: vault.url.appendingPathComponent("attachments").path),
            "只读不存在的一份不能凭空建目录"
        )
    }

    func testSaveWritesExactlyOneFile() throws {
        try ClipSnapshotStore.save(html: html, noteID: noteID, vaultURL: vault.url)
        let dir = snapshotURL.deletingLastPathComponent()
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertEqual(names, ["original.html"], "原子写的临时文件不能留下")
        XCTAssertEqual(try String(contentsOf: snapshotURL, encoding: .utf8), html)
    }

    func testSaveDoesNotDisturbExistingImagesInSameDirectory() throws {
        let dir = ClipAttachments.directory(noteID: noteID, vaultURL: vault.url)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let image = dir.appendingPathComponent("9f8c1a.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: image)

        try ClipSnapshotStore.save(html: html, noteID: noteID, vaultURL: vault.url)
        XCTAssertEqual(try Data(contentsOf: image), Data([0x89, 0x50, 0x4E, 0x47]), "图片原样保留")
        XCTAssertEqual(try ClipSnapshotStore.load(noteID: noteID, vaultURL: vault.url), html)
    }

    func testSameContentDoesNotRewriteFile() throws {
        try ClipSnapshotStore.save(html: html, noteID: noteID, vaultURL: vault.url)
        let before = try FileManager.default.attributesOfItem(atPath: snapshotURL.path)[.modificationDate] as? Date
        Thread.sleep(forTimeInterval: 0.05)

        try ClipSnapshotStore.save(html: html, noteID: noteID, vaultURL: vault.url)

        let after = try FileManager.default.attributesOfItem(atPath: snapshotURL.path)[.modificationDate] as? Date
        XCTAssertEqual(before, after, "内容没变就不该重写文件")
    }

    func testOverwriteReplacesContent() throws {
        try ClipSnapshotStore.save(html: "<html>第一版</html>", noteID: noteID, vaultURL: vault.url)
        try ClipSnapshotStore.save(html: "<html>第二版</html>", noteID: noteID, vaultURL: vault.url)
        XCTAssertEqual(try ClipSnapshotStore.load(noteID: noteID, vaultURL: vault.url), "<html>第二版</html>")
    }

    func testLoadRejectsNonUTF8File() throws {
        let dir = snapshotURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data([0xFF, 0xFE, 0x00, 0x80]).write(to: snapshotURL)

        XCTAssertThrowsError(try ClipSnapshotStore.load(noteID: noteID, vaultURL: vault.url)) { error in
            XCTAssertEqual(error as? ClipSnapshotStore.SnapshotError, .notUTF8)
        }
    }

    // MARK: - 路径校验

    func testInvalidNoteIDIsRejectedEverywhere() throws {
        let badIDs = [
            "", ".", "..", "../escape", "a/b", "a\\b", "a.b", "\(noteID)/../x",
            String(repeating: "n", count: ClipSnapshotStore.maxNoteIDLength + 1),
            "剪藏", "n 1", "n\u{0}1", "n\t1"
        ]
        for bad in badIDs {
            XCTAssertThrowsError(try ClipSnapshotStore.save(html: html, noteID: bad, vaultURL: vault.url), "保存要拒绝：\(bad)") { error in
                XCTAssertEqual(error as? ClipSnapshotStore.SnapshotError, .invalidNoteID, "错误要是 invalidNoteID：\(bad)")
            }
            XCTAssertThrowsError(try ClipSnapshotStore.load(noteID: bad, vaultURL: vault.url), "读取要拒绝：\(bad)") { error in
                XCTAssertEqual(error as? ClipSnapshotStore.SnapshotError, .invalidNoteID)
            }
            XCTAssertThrowsError(try ClipSnapshotStore.delete(noteID: bad, vaultURL: vault.url), "删除要拒绝：\(bad)") { error in
                XCTAssertEqual(error as? ClipSnapshotStore.SnapshotError, .invalidNoteID)
            }
            XCTAssertFalse(ClipSnapshotStore.exists(noteID: bad, vaultURL: vault.url), "不合法 id 一律当不存在：\(bad)")
        }
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: vault.url.appendingPathComponent("attachments").path),
            "被拒绝的写入不能在 vault 里留下任何目录"
        )
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: vault.url.deletingLastPathComponent().appendingPathComponent("escape").path),
            "不能写到 vault 外面"
        )
    }

    func testRejectedIDLeavesExistingSnapshotAlone() throws {
        try ClipSnapshotStore.save(html: html, noteID: noteID, vaultURL: vault.url)
        XCTAssertThrowsError(try ClipSnapshotStore.save(html: "<html>另一篇</html>", noteID: "../\(noteID)", vaultURL: vault.url))
        XCTAssertEqual(try ClipSnapshotStore.load(noteID: noteID, vaultURL: vault.url), html)
    }

    // MARK: - 大小上限

    func testEmptyHTMLIsRejectedAndKeepsOldFile() throws {
        try ClipSnapshotStore.save(html: "<html>旧版</html>", noteID: noteID, vaultURL: vault.url)
        XCTAssertThrowsError(try ClipSnapshotStore.save(html: "", noteID: noteID, vaultURL: vault.url)) { error in
            XCTAssertEqual(error as? ClipSnapshotStore.SnapshotError, .empty)
        }
        XCTAssertEqual(try ClipSnapshotStore.load(noteID: noteID, vaultURL: vault.url), "<html>旧版</html>")
    }

    func testOversizedHTMLIsRejectedAndKeepsOldFile() throws {
        try ClipSnapshotStore.save(html: "<html>旧版</html>", noteID: noteID, vaultURL: vault.url)
        let tooBig = String(repeating: "a", count: ClipSnapshotStore.maxBytes + 1)

        XCTAssertThrowsError(try ClipSnapshotStore.save(html: tooBig, noteID: noteID, vaultURL: vault.url)) { error in
            XCTAssertEqual(error as? ClipSnapshotStore.SnapshotError, .tooLarge(ClipSnapshotStore.maxBytes + 1))
        }
        XCTAssertEqual(try ClipSnapshotStore.load(noteID: noteID, vaultURL: vault.url), "<html>旧版</html>", "写失败要保留旧文件")
        let names = try FileManager.default.contentsOfDirectory(atPath: snapshotURL.deletingLastPathComponent().path)
        XCTAssertEqual(names, ["original.html"], "失败时也不能留临时文件")
    }

    func testSizeLimitCountsUTF8BytesNotCharacters() throws {
        // 「汉」是 3 字节：字符数不到上限，字节数超了，必须按字节判。
        let repeated = String(repeating: "汉", count: ClipSnapshotStore.maxBytes / 3 + 1)
        XCTAssertLessThan(repeated.count, ClipSnapshotStore.maxBytes)
        XCTAssertGreaterThan(repeated.utf8.count, ClipSnapshotStore.maxBytes)

        XCTAssertThrowsError(try ClipSnapshotStore.save(html: repeated, noteID: noteID, vaultURL: vault.url)) { error in
            XCTAssertEqual(error as? ClipSnapshotStore.SnapshotError, .tooLarge(repeated.utf8.count))
        }
        XCTAssertNil(try ClipSnapshotStore.load(noteID: noteID, vaultURL: vault.url))
    }

    func testHTMLAtExactSizeLimitIsAccepted() throws {
        let atLimit = String(repeating: "b", count: ClipSnapshotStore.maxBytes)
        XCTAssertNoThrow(try ClipSnapshotStore.save(html: atLimit, noteID: "nlimitcase", vaultURL: vault.url))
        XCTAssertEqual(try ClipSnapshotStore.load(noteID: "nlimitcase", vaultURL: vault.url)?.utf8.count, ClipSnapshotStore.maxBytes)
    }

    func testOversizedExistingFileFailsLoad() throws {
        let dir = snapshotURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(repeating: 0x61, count: ClipSnapshotStore.maxBytes + 1).write(to: snapshotURL)

        XCTAssertThrowsError(try ClipSnapshotStore.load(noteID: noteID, vaultURL: vault.url)) { error in
            XCTAssertEqual(error as? ClipSnapshotStore.SnapshotError, .tooLarge(ClipSnapshotStore.maxBytes + 1))
        }
    }

    // MARK: - 写失败保留旧文件

    func testWriteFailureKeepsOldFileAndLeavesNoTempFile() throws {
        try ClipSnapshotStore.save(html: "<html>旧版</html>", noteID: noteID, vaultURL: vault.url)
        let dir = snapshotURL.deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path) }

        XCTAssertThrowsError(try ClipSnapshotStore.save(html: "<html>新版</html>", noteID: noteID, vaultURL: vault.url))

        XCTAssertEqual(try ClipSnapshotStore.load(noteID: noteID, vaultURL: vault.url), "<html>旧版</html>", "写失败要保留旧文件")
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertEqual(names, ["original.html"], "失败时不能留下临时文件")
    }

    // MARK: - 删除

    func testDeleteRemovesSnapshotAndKeepsImages() throws {
        try ClipSnapshotStore.save(html: html, noteID: noteID, vaultURL: vault.url)
        let image = snapshotURL.deletingLastPathComponent().appendingPathComponent("9f8c1a.png")
        try Data([0x89, 0x50]).write(to: image)

        XCTAssertTrue(try ClipSnapshotStore.delete(noteID: noteID, vaultURL: vault.url))
        XCTAssertNil(try ClipSnapshotStore.load(noteID: noteID, vaultURL: vault.url))
        XCTAssertFalse(FileManager.default.fileExists(atPath: snapshotURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: image.path), "删快照不能碰同目录的图片")
        XCTAssertFalse(try ClipSnapshotStore.delete(noteID: noteID, vaultURL: vault.url), "再删一次不抛错、返回 false")
    }

    func testDeleteOnMissingSnapshotReturnsFalse() throws {
        XCTAssertFalse(try ClipSnapshotStore.delete(noteID: noteID, vaultURL: vault.url))
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: vault.url.appendingPathComponent("attachments").path),
            "删不存在的一份不能建目录"
        )
    }

    // MARK: - git 排除用的 pathspec

    func testGitPathspecOnlyTargetsSnapshotFiles() {
        // 单层 glob：`*` 不跨 `/`，也不匹配别的文件名。
        XCTAssertEqual(ClipSnapshotStore.gitPathspec, ":(glob)attachments/*/original.html")
        XCTAssertEqual(ClipSnapshotStore.gitExcludePathspec, ":(exclude,glob)attachments/*/original.html")
    }
}
