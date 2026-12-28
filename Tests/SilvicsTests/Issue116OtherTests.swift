import XCTest
@testable import Silvics

/// issue #116：「其他」模块。
///
/// 编号对应 `docs/设计-其他模块.md` 第 9 节 macOS 侧用例（O01–O08），
/// 外加未链接提及扫描、提及候选与孤儿统计的排除规则。
@MainActor
final class Issue116OtherTests: XCTestCase {

    private var vault: TempVault!
    private var db: AppDatabase!
    private var repo: GRDBNoteRepository!

    override func setUpWithError() throws {
        vault = TempVault("issue116-other")
        db = try AppDatabase.makeInMemory()
        repo = vault.repo(db)
    }

    override func tearDown() {
        repo = nil
        db = nil
        vault = nil
    }

    // MARK: - 夹具

    @discardableResult
    private func makeNote(_ title: String, body: String = "") throws -> Note {
        var note = try repo.create(title: title)
        if !body.isEmpty {
            note.body = body
            note = try repo.save(note)
        }
        return note
    }

    @discardableResult
    private func makeOther(_ title: String, body: String = "") throws -> Note {
        var note = try repo.create(title: title, type: NoteTypes.otherID)
        if !body.isEmpty {
            note.body = body
            note = try repo.save(note)
        }
        return note
    }

    // MARK: - 描述符与模块元数据

    func testOtherDescriptorMatchesDesign() {
        let other = NoteTypes.other
        XCTAssertEqual(NoteTypes.descriptor(for: NoteTypes.otherID), other)
        XCTAssertTrue(NoteTypes.isKnown(NoteTypes.otherID))
        XCTAssertEqual(other.id, "other")
        XCTAssertEqual(other.fileDir, "", "与笔记共用 notes/，移动类型不移动文件")
        XCTAssertTrue(other.titleEditable)
        XCTAssertTrue(other.validatesTitle)
        XCTAssertTrue(other.linkable)
        XCTAssertTrue(other.emitsLinks)
        XCTAssertFalse(other.isMentionTarget)
        XCTAssertFalse(other.inMainList)
        XCTAssertTrue(other.inQuickOpen)
        XCTAssertFalse(other.countsAsOrphan)
        XCTAssertFalse(other.scanMentions)
        XCTAssertTrue(other.tagsInBody)
        XCTAssertNil(other.metaNamespace)
        XCTAssertTrue(other.metaFields.isEmpty)
        XCTAssertFalse(other.idIsDateDerived)
        XCTAssertEqual(VaultFormat.noteDir(for: NoteTypes.otherID), VaultFormat.notesDir)
        XCTAssertEqual(VaultFormat.relativePath(id: "n1", type: NoteTypes.otherID), "notes/n1.md")
    }

    func testOtherModuleMetadataAndScopeStorage() {
        let module = AppModule.other
        XCTAssertEqual(module.title, "其他")
        XCTAssertEqual(module.icon, "🗂")
        XCTAssertEqual(module.shortcutKey, "5")
        XCTAssertEqual(module.shortcutLabel, "⌘5")
        XCTAssertEqual(AppModule.allCases.map(\.shortcutKey), ["1", "2", "3", "4", "5", "6"])
        XCTAssertEqual(AppModule.allCases.last, .annotation, "批注是第六个模块（issue #120）")

        XCTAssertEqual(OtherScope.all.title, "全部")
        XCTAssertEqual(OtherScope.untagged.title, "无标签")
        XCTAssertEqual(OtherScope.tag("灵感").title, "#灵感")

        XCTAssertEqual(OtherScope.all.storageValue, "all")
        XCTAssertEqual(OtherScope.untagged.storageValue, "untagged")
        XCTAssertEqual(OtherScope.tag("读书:笔记").storageValue, "tag:读书:笔记")
        XCTAssertEqual(OtherScope(storageValue: "all"), .all)
        XCTAssertEqual(OtherScope(storageValue: "untagged"), .untagged)
        XCTAssertEqual(OtherScope(storageValue: "tag:读书:笔记"), .tag("读书:笔记"))
        XCTAssertNil(OtherScope(storageValue: "tag:"), "空标签名不认")
        XCTAssertNil(OtherScope(storageValue: "todos"))

        XCTAssertEqual(ModuleScope.other(.all).storageValue, "other:all")
        XCTAssertEqual(ModuleScope.other(.untagged).storageValue, "other:untagged")
        XCTAssertEqual(ModuleScope.other(.tag("灵感")).storageValue, "other:tag:灵感")
        XCTAssertEqual(ModuleScope(storageValue: "other:all"), .other(.all))
        XCTAssertEqual(ModuleScope(storageValue: "other:untagged"), .other(.untagged))
        XCTAssertEqual(ModuleScope(storageValue: "other:tag:灵感"), .other(.tag("灵感")))
        XCTAssertEqual(ModuleScope.other(.all).module, .other)
        XCTAssertEqual(ModuleScope.other(.all).title, "全部")
    }

    func testOtherScopesDoNotLeakAcrossModules() {
        var nav = NavigationState()
        XCTAssertEqual(nav.otherScope, .all, "默认停在「全部」")
        nav.setScope(.other(.untagged))
        XCTAssertEqual(nav.otherScope, .all, "不在其他模块时范围改动被忽略")

        nav.enter(.other)
        nav.setScope(.other(.untagged))
        XCTAssertEqual(nav.otherScope, .untagged)
        nav.enter(.notes)
        XCTAssertEqual(nav.noteScope, .all)
        nav.enter(.other)
        XCTAssertEqual(nav.otherScope, .untagged, "切走再切回保留范围")

        nav.enter(.other, scope: .other(.tag("书单")))
        XCTAssertEqual(nav.scope.title, "#书单")
        nav.setSelection("o1")
        nav.setQuery("灵感")
        nav.enter(.notes)
        XCTAssertNil(nav.selection)
        XCTAssertEqual(nav.query, "")
        nav.enter(.other)
        XCTAssertEqual(nav.selection, "o1")
        XCTAssertEqual(nav.query, "灵感")
    }

    // MARK: - O01 在「其他」新建

    func testO01CreateInOtherModuleWritesTypeOtherAndStaysOutOfNotes() throws {
        let app = AppState(repo: repo)
        app.selectModule(.other)
        app.newInActiveModule()

        XCTAssertTrue(app.isShowingNewNote)
        XCTAssertTrue(app.newNoteRequest.isOther, "其他模块的 ⌘N 预选其他")
        XCTAssertFalse(app.newNoteRequest.isTask)

        let created = try XCTUnwrap(app.createNote(title: "周末去海边看日出", isOther: true))

        XCTAssertEqual(created.type, NoteTypes.otherID)
        XCTAssertTrue(vault.fileExists(created.id), "其他与笔记共用 notes/<id>.md")
        let fileURL = vault.fileURL(created.id)
        XCTAssertEqual(fileURL.deletingLastPathComponent().lastPathComponent, "notes")
        let text = try vault.fileText(created.id)
        XCTAssertTrue(text.contains("\ntype: other\n"), text)

        XCTAssertEqual(app.otherCount, 1)
        XCTAssertEqual(app.otherSummaries.map(\.id), [created.id])
        XCTAssertTrue(app.visibleSummaries().map(\.id).contains(created.id))
        XCTAssertTrue(app.noteSummaries.isEmpty, "其他不进「笔记」的「全部」")
        XCTAssertEqual(app.noteCount, 0, "笔记计数不含其他")
        XCTAssertEqual(try repo.orphanCount(), 0, "其他不计孤儿")

        app.selectModule(.notes)
        XCTAssertFalse(app.visibleSummaries().map(\.id).contains(created.id))
    }

    func testO01TitleValidationMatchesNotes() throws {
        let other = try makeOther("带标签的杂项条目", body: "#灵感")
        XCTAssertNotNil(TextNormalizer.validateTitle("回滚"), "标题校验同笔记，至少 4 个字")
        do {
            _ = try repo.rename(noteId: other.id, newTitle: "回滚")
            XCTFail("其他条目的改名也要套笔记的标题校验")
        } catch let error as RenameError {
            guard case .invalidTitle(let message) = error else {
                return XCTFail("错误类型不对：\(error)")
            }
            XCTAssertTrue(message.contains("至少 4 个字"), message)
        }
    }

    // MARK: - O02 笔记与其他互转

    func testO02MovePreservesContentLinksAliasesAndUpdatesCounts() throws {
        let target = try makeNote("间隔重复对抗遗忘")
        var note = try makeNote("稀疏重复优于集中突击", body: "#记忆 参见 [[间隔重复对抗遗忘]] 的论述。")
        XCTAssertNil(try repo.addAlias(noteId: note.id, name: "遗忘规律"))
        note = try XCTUnwrap(try repo.note(id: note.id))
        let app = AppState(repo: repo)
        app.select(note.id)

        XCTAssertEqual(app.noteCount, 2)
        XCTAssertEqual(app.otherCount, 0)
        XCTAssertTrue(app.tags.contains { $0.name == "记忆" })
        XCTAssertTrue(app.otherTags.isEmpty)

        XCTAssertTrue(app.moveCurrentNote(), "笔记的菜单动作是「移到其他」")
        XCTAssertEqual(app.currentMoveTarget, .notes, "移过去之后菜单换成「移到笔记」")

        let moved = try XCTUnwrap(try repo.note(id: note.id))
        XCTAssertEqual(moved.type, NoteTypes.otherID)
        XCTAssertEqual(moved.id, note.id)
        XCTAssertEqual(moved.title, note.title)
        XCTAssertEqual(moved.body, note.body)
        XCTAssertEqual(try repo.aliases(noteId: note.id), ["遗忘规律"], "别名保留")
        XCTAssertTrue(vault.fileExists(note.id), "文件仍在 notes/<id>.md")
        XCTAssertTrue(try vault.fileText(note.id).contains("\ntype: other\n"))
        XCTAssertEqual(try repo.outgoing(from: note.id).first?.toId, target.id, "出链保留")
        XCTAssertEqual(try repo.backlinks(to: target.id).map(\.sourceId), [note.id], "反链保留")

        XCTAssertEqual(app.current?.id, note.id, "移动后保持当前笔记打开")
        XCTAssertEqual(app.selection, note.id)
        XCTAssertEqual(app.otherCount, 1)
        XCTAssertEqual(app.noteCount, 1)
        XCTAssertTrue(app.otherSummaries.map(\.id).contains(note.id))
        XCTAssertFalse(app.noteSummaries.map(\.id).contains(note.id))
        XCTAssertTrue(app.otherTags.contains { $0.name == "记忆" }, "标签跟着条目进「其他」范围")
        XCTAssertFalse(app.tags.contains { $0.name == "记忆" }, "笔记标签区不再出现它")

        XCTAssertTrue(app.moveNote(id: note.id, to: .notes))
        let back = try XCTUnwrap(try repo.note(id: note.id))
        XCTAssertEqual(back.type, NoteTypes.noteID)
        XCTAssertEqual(back.title, note.title)
        XCTAssertEqual(back.body, note.body)
        XCTAssertEqual(try repo.aliases(noteId: note.id), ["遗忘规律"])
        XCTAssertEqual(try repo.outgoing(from: note.id).first?.toId, target.id)
        XCTAssertEqual(try repo.backlinks(to: target.id).map(\.sourceId), [note.id])
        XCTAssertFalse(try vault.fileText(note.id).contains("\ntype:"))
        XCTAssertEqual(app.noteCount, 2)
        XCTAssertEqual(app.otherCount, 0)
        XCTAssertEqual(app.current?.id, note.id)
    }

    func testO02OnlyNoteAndOtherCanChangeType() throws {
        let note = try makeNote("只允许这两种互转")
        let journal = try repo.journalNote(on: "2026-11-24", using: [])
        let task = try repo.createTask(title: "不能移到其他的待办", status: .todo)
        let clip = try repo.createClip(ClipDraft(
            url: "https://example.com/other", title: "不能移到其他的剪藏",
            sourceTitle: "不能移到其他的剪藏", site: "示例", body: "正文。", tags: [], aiState: .done
        ))

        XCTAssertTrue(NoteTypes.canConvert(from: NoteTypes.noteID, to: NoteTypes.otherID))
        XCTAssertTrue(NoteTypes.canConvert(from: NoteTypes.otherID, to: NoteTypes.noteID))
        XCTAssertFalse(NoteTypes.canConvert(from: NoteTypes.clipID, to: NoteTypes.otherID))
        XCTAssertFalse(NoteTypes.canConvert(from: NoteTypes.taskID, to: NoteTypes.otherID))
        XCTAssertFalse(NoteTypes.canConvert(from: NoteTypes.journalID, to: NoteTypes.otherID))
        XCTAssertFalse(NoteTypes.canConvert(from: NoteTypes.noteID, to: NoteTypes.clipID))

        let app = AppState(repo: repo)
        XCTAssertFalse(app.moveNote(id: journal.id, to: .other))
        XCTAssertFalse(app.moveNote(id: task.id, to: .other))
        XCTAssertFalse(app.moveNote(id: clip.id, to: .other))
        XCTAssertEqual(try repo.note(id: journal.id)?.type, NoteTypes.journalID)
        XCTAssertEqual(try repo.note(id: task.id)?.type, NoteTypes.taskID)
        XCTAssertEqual(try repo.note(id: clip.id)?.type, NoteTypes.clipID)

        XCTAssertThrowsError(try repo.setNoteType(id: note.id, to: NoteTypes.clipID))
        XCTAssertThrowsError(try repo.setNoteType(id: note.id, to: "future-type"))
        XCTAssertThrowsError(try repo.setNoteType(id: "missing-id", to: NoteTypes.otherID))
        XCTAssertEqual(try repo.note(id: note.id)?.type, NoteTypes.noteID)
    }

    func testSwitchingModulesKeepsOtherSelection() throws {
        let note = try makeNote("笔记的选中")
        let other = try makeOther("其他的选中")
        let app = AppState(repo: repo)
        app.select(note.id)
        app.selectModule(.other)
        app.select(other.id)
        app.selectModule(.notes)
        XCTAssertEqual(app.selection, note.id)
        app.selectModule(.other)
        XCTAssertEqual(app.selection, other.id, "切走再切回，其他记住自己的选中")
    }

    // MARK: - O03 标签隔离与范围

    func testO03TagsAndUntaggedScopeAreIsolatedByType() throws {
        let note = try makeNote("笔记条目带标签", body: "#共享 #笔记")
        let otherTagged = try makeOther("灵感带标签", body: "#共享 #灵感")
        let otherUntagged = try makeOther("灵感无标签", body: "没有标签的正文")
        let otherBook = try makeOther("书单带标签", body: "#书单")

        let app = AppState(repo: repo)
        XCTAssertEqual(Set(app.tags.map(\.name)), ["共享", "笔记"], "笔记标签区不出现其他标签")
        XCTAssertEqual(Set(app.otherTags.map(\.name)), ["共享", "灵感", "书单"], "其他只列自己的标签")
        XCTAssertEqual(app.otherCount, 3)
        XCTAssertEqual(app.otherUntaggedCount, 1)
        XCTAssertEqual(app.noteCount, 1)

        app.selectModule(.other)
        XCTAssertEqual(Set(app.visibleSummaries().map(\.id)), [otherTagged.id, otherUntagged.id, otherBook.id])

        app.applyScope(.other(.untagged))
        XCTAssertEqual(app.visibleSummaries().map(\.id), [otherUntagged.id])
        XCTAssertEqual(app.nav.scope.title, "无标签")

        app.applyScope(.other(.tag("共享")))
        XCTAssertEqual(app.visibleSummaries().map(\.id), [otherTagged.id], "标签按 type=other 隔离，不带笔记")

        app.selectModule(.notes)
        app.applyScope(.note(.tag("共享")))
        XCTAssertEqual(app.visibleSummaries().map(\.id), [note.id])
    }

    func testO03ModuleSearchOnlySearchesCurrentType() throws {
        let note = try makeNote("海边写作的笔记", body: "海边")
        let other = try makeOther("海边旅行的灵感", body: "海边")

        let app = AppState(repo: repo)
        app.selectModule(.notes)
        app.searchQuery = "海边"
        XCTAssertEqual(app.visibleSummaries().map(\.id), [note.id], "笔记模块搜索不命中其他")

        app.selectModule(.other)
        app.applyScope(.other(.all))
        app.searchQuery = "海边"
        XCTAssertEqual(app.visibleSummaries().map(\.id), [other.id], "其他模块搜索不命中笔记")
        XCTAssertEqual(app.searchTypes, [NoteTypes.otherID])
    }

    // MARK: - O04 ⌘P

    func testO04QuickOpenIncludesOtherAndOpensOtherModule() throws {
        let note = try makeNote("概念笔记关于写作")
        let other = try makeOther("灵感周末去海边看日出")

        let hits = try repo.quickOpen(query: "海边")
        XCTAssertEqual(hits.map(\.id), [other.id])
        XCTAssertEqual(hits.first?.type, NoteTypes.otherID)

        let recent = try repo.quickOpen(query: "")
        XCTAssertTrue(recent.contains { $0.id == other.id }, "空查询的最近条目也包含其他")
        XCTAssertTrue(recent.contains { $0.id == note.id })
        let item = try XCTUnwrap(recent.first { $0.id == other.id })

        let app = AppState(repo: repo)
        app.selectModule(.notes)
        app.select(note.id)
        app.openQuickOpenItem(item)

        XCTAssertEqual(app.nav.active, .other, "打开其他条目要落在其他模块")
        XCTAssertEqual(app.nav.otherScope, .all)
        XCTAssertEqual(app.selection, other.id)
        XCTAssertEqual(app.current?.id, other.id)
        XCTAssertTrue(app.visibleSummaries().map(\.id).contains(other.id))
    }

    // MARK: - O05 提及、反链与孤儿

    func testO05MentionsExcludeOtherButLinksAndBacklinksWork() throws {
        let target = try makeNote("间隔重复对抗遗忘")
        let source = try makeNote("写作与记忆", body: "今天想到 间隔重复对抗遗忘 这句话。")
        XCTAssertTrue(try repo.mentions(in: source.id).contains { $0.targetId == target.id },
                      "普通笔记的未链接提及照旧")

        let other = try makeOther("灵感与杂项", body: "参考 [[间隔重复对抗遗忘]]，并写到 写作与记忆。")

        XCTAssertEqual(try repo.outgoing(from: other.id).first?.toId, target.id, "其他正文的 [[ ]] 产出边")
        XCTAssertEqual(try repo.backlinks(to: target.id).map(\.sourceId), [other.id], "手写 [[其他标题]] 能显示反链")
        XCTAssertTrue(try repo.mentions(in: other.id).isEmpty, "其他不跑未链接提及扫描")

        // 提及候选不包含其他：正文里写出其他标题也不产生提及。
        let mentioner = try makeNote("读书随笔", body: "今天读到 灵感与杂项 这个说法。")
        XCTAssertTrue(try repo.mentions(in: mentioner.id).isEmpty)
        let patterns = try db.reader.read { conn in try MentionIndex.patterns(in: conn) }
        XCTAssertFalse(patterns.contains { $0.targetId == other.id })

        // 别名同样不进提及候选。
        XCTAssertNil(try repo.addAlias(noteId: other.id, name: "杂物收纳"))
        let aliasPatterns = try db.reader.read { conn in try MentionIndex.patterns(in: conn) }
        XCTAssertFalse(aliasPatterns.contains { $0.targetId == other.id && $0.displayName == "杂物收纳" })
        let aliasSource = try makeNote("复习笔记", body: "整理进 杂物收纳 的清单。")
        XCTAssertTrue(try repo.mentions(in: aliasSource.id).isEmpty)

        // 别的笔记可以显式 [[ ]] 指向其他。
        let refNote = try makeNote("引用杂项", body: "见 [[灵感与杂项]]。")
        XCTAssertEqual(try repo.backlinks(to: other.id).map(\.sourceId), [refNote.id])
    }

    func testO05OrphansExcludeOther() throws {
        let chaotic = try makeOther("没有链接的杂项")
        let concept = try makeNote("没有链接的笔记")

        XCTAssertEqual(try repo.orphans().map(\.id), [concept.id])
        XCTAssertFalse(try repo.orphans().contains { $0.id == chaotic.id || $0.type == NoteTypes.otherID })
        XCTAssertEqual(try repo.orphanCount(), 1, "孤儿统计不包含其他")
        XCTAssertEqual(try repo.noteCount(), 1, "笔记「全部」计数不包含其他")
    }

    // MARK: - O06 旧版本兼容与写回

    func testO06OtherTypeRoundTripsThroughVaultAndUnknownTypesFallBackToNote() throws {
        let text = """
        ---
        schema: 1
        id: n-old
        type: other
        title: 旧版本读到的一篇其他
        status: seedling
        created: 2026-11-20T00:00:00.000Z
        updated: 2026-11-20T00:00:00.000Z
        futureScalar: 别丢我
        ---
        正文 #杂项
        """
        let decoded = try VaultFormat.decode(text)
        XCTAssertEqual(decoded.type, NoteTypes.otherID)
        XCTAssertEqual(decoded.extra.scalars["futureScalar"], "别丢我")

        let reencoded = VaultFormat.encode(decoded)
        XCTAssertTrue(reencoded.contains("\ntype: other\n"), "写回时保留 type: other")
        XCTAssertTrue(reencoded.contains("futureScalar: 别丢我"), reencoded)
        let again = try VaultFormat.decode(reencoded)
        XCTAssertEqual(again.type, NoteTypes.otherID)
        XCTAssertEqual(again.body, "正文 #杂项")

        // 旧版本不认识 other：未注册类型一律按笔记处理（inMainList 为真）。
        let unknown = NoteTypes.descriptor(for: "future-type")
        XCTAssertEqual(unknown, NoteTypes.note)
        XCTAssertTrue(unknown.inMainList)
        XCTAssertFalse(NoteTypes.isKnown("future-type"))

        // 从 vault 导进来再写回：类型不能丢。
        let report = try repo.importVaultNotes([decoded])
        XCTAssertEqual(report.inserted, 1, "\(report)")
        XCTAssertEqual(try repo.note(id: "n-old")?.type, NoteTypes.otherID)
        let exported = try XCTUnwrap(try repo.vaultNotes().first { $0.id == "n-old" })
        XCTAssertEqual(exported.type, NoteTypes.otherID)
        XCTAssertTrue(VaultFormat.encode(exported).contains("\ntype: other\n"))
    }

    // MARK: - O07 同步往返与类型冲突

    private func git(at dir: URL, _ args: [String]) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = args
        p.currentDirectoryURL = dir
        var env = ProcessInfo.processInfo.environment
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GIT_AUTHOR_NAME"] = "测试"
        env["GIT_AUTHOR_EMAIL"] = "t@example.com"
        env["GIT_COMMITTER_NAME"] = "测试"
        env["GIT_COMMITTER_EMAIL"] = "t@example.com"
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let out = String(data: data, encoding: .utf8) ?? ""
        if p.terminationStatus != 0 {
            throw NSError(domain: "git", code: Int(p.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: out])
        }
        return out
    }

    private func makeSyncRoot() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("silvics-issue116-sync-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func makeBareRepo(at root: URL) throws -> URL {
        let remote = root.appendingPathComponent("remote.git", isDirectory: true)
        try git(at: root, ["init", "--bare", "-q", "-b", "main", remote.path])
        return remote
    }

    private func makeSyncDevice(
        _ name: String, root: URL, remote: URL
    ) throws -> (repo: GRDBNoteRepository, sync: VaultSync) {
        let dir = root.appendingPathComponent(name, isDirectory: true)
        let deviceRepo = GRDBNoteRepository(db: try AppDatabase.makeInMemory(), vaultURL: dir)
        var settings = SyncSettings()
        settings.vaultPath = dir.path
        settings.remoteURL = remote.path
        settings.authorName = name
        settings.authorEmail = "\(name)@example.com"
        return (deviceRepo, VaultSync(repo: deviceRepo, settings: settings))
    }

    func testO07SyncRoundTripKeepsOtherTypeAndBody() throws {
        let root = try makeSyncRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let remote = try makeBareRepo(at: root)
        let a = try makeSyncDevice("device-a", root: root, remote: remote)
        let other = try a.repo.create(title: "灵感周末去海边看日出", type: NoteTypes.otherID)
        var body = other
        body.body = "#灵感 带标签的其他正文。"
        _ = try a.repo.save(body)

        let reportA = try a.sync.sync()
        XCTAssertTrue(reportA.pushed, reportA.summary)

        let b = try makeSyncDevice("device-b", root: root, remote: remote)
        let reportB = try b.sync.sync()
        XCTAssertEqual(reportB.importedNotes, 1, reportB.summary)

        let pulled = try XCTUnwrap(try b.repo.note(id: other.id))
        XCTAssertEqual(pulled.type, NoteTypes.otherID)
        XCTAssertEqual(pulled.title, "灵感周末去海边看日出")
        XCTAssertEqual(pulled.body, "#灵感 带标签的其他正文。")

        let file = root.appendingPathComponent("device-a/notes/\(other.id).md")
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(text.contains("\ntype: other\n"), text)
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: root.appendingPathComponent("device-a/other").path
        ), "不新增目录，文件仍在 notes/")

        let manifestURL = root.appendingPathComponent("device-a/\(VaultFormat.manifestName)")
        let manifest = try XCTUnwrap(VaultFormat.decodeManifest(try Data(contentsOf: manifestURL)))
        let entry = try XCTUnwrap(manifest.notes.first { $0.id == other.id })
        let snapshot = try XCTUnwrap(try b.repo.vaultNotes().first { $0.id == other.id })
        XCTAssertEqual(entry.dir, VaultFormat.notesDir)
        XCTAssertEqual(entry.hash, VaultFormat.contentHash(snapshot))
    }

    func testO07OppositeTypeChangeUsesExistingConflictFlow() throws {
        let root = try makeSyncRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let remote = try makeBareRepo(at: root)
        let a = try makeSyncDevice("device-a", root: root, remote: remote)
        let note = try a.repo.create(title: "类型冲突不自动选")
        var seeded = note
        seeded.body = "同一段正文。"
        _ = try a.repo.save(seeded)
        _ = try a.sync.sync()

        let b = try makeSyncDevice("device-b", root: root, remote: remote)
        _ = try b.sync.sync()
        XCTAssertEqual(try b.repo.note(id: note.id)?.type, NoteTypes.noteID)

        // A 把笔记移到「其他」，B 没动。类型两边不同走既有冲突流程：不自动选，保留本机并留档。
        _ = try a.repo.setNoteType(id: note.id, to: NoteTypes.otherID)
        _ = try a.sync.sync()

        let reportB = try b.sync.sync()
        XCTAssertTrue(
            reportB.conflicts.contains { $0.contains("type") },
            reportB.conflicts.joined(separator: " / ")
        )
        XCTAssertEqual(try b.repo.note(id: note.id)?.type, NoteTypes.noteID, "type 两边不同不自动选")
        XCTAssertEqual(try b.repo.note(id: note.id)?.body, "同一段正文。")

        let archived = (try? FileManager.default.contentsOfDirectory(atPath: b.sync.conflictsURL.path)) ?? []
        XCTAssertEqual(archived.count, 2, "远端与本机两份原文都要留档")
    }

    // MARK: - O08 长内容与空态

    func testO08EmptyStateCountsAreZero() throws {
        let app = AppState(repo: repo)
        app.selectModule(.other)
        app.applyScope(.other(.all))

        XCTAssertEqual(app.otherCount, 0)
        XCTAssertEqual(app.otherUntaggedCount, 0)
        XCTAssertTrue(app.otherTags.isEmpty)
        XCTAssertTrue(app.visibleSummaries().isEmpty)
        XCTAssertEqual(app.contentPaneEmptyTitle, "没有选中条目")
        XCTAssertEqual(app.nav.scope.title, "全部")

        app.newInActiveModule()
        XCTAssertTrue(app.newNoteRequest.isOther)
    }

    func testO08LongTitleAndLongTagSurviveRoundTrip() throws {
        let longTitle = "把今年读过的书单按主题重新整理并补上每本书的推荐理由与阅读时间安排以及下一次要买的清单"
        let longTag = "这是一个非常非常长的标签名用来确认计数不会被挤掉"
        let other = try makeOther(longTitle, body: "#\(longTag)")

        let app = AppState(repo: repo)
        app.selectModule(.other)
        app.applyScope(.other(.all))

        XCTAssertEqual(app.otherSummaries.first?.title, longTitle)
        XCTAssertEqual(app.otherTags.first?.name, longTag)
        XCTAssertEqual(app.otherTags.first?.count, 1)
        XCTAssertEqual(app.visibleSummaries().map(\.id), [other.id])

        app.applyScope(.other(.tag(longTag)))
        XCTAssertEqual(app.visibleSummaries().map(\.id), [other.id])
        XCTAssertEqual(app.nav.scope.title, "#\(longTag)")
    }
}
