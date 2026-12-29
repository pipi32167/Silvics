import AppKit
import SwiftUI
import XCTest
@testable import Silvics

/// issue #121 存储与右栏（R02 / R03 / R05）：选区批注的数据动作、草稿、重新关联与右栏保存。
///
/// 只碰隔离的临时 vault 与内存/临时磁盘库，不写真实数据、UserDefaults 与钥匙串。
@MainActor
final class Issue121StorageTests: XCTestCase {

    private var vault: TempVault!
    private var db: AppDatabase!
    private var repo: GRDBNoteRepository!

    override func setUpWithError() throws {
        vault = TempVault("issue121-storage")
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
    private func makeSource(_ title: String, body: String) throws -> Note {
        var note = Note.draft(title: title)
        note.body = body
        return try repo.save(note)
    }

    private func captureAnchor(
        for source: Note,
        quote: String,
        backwards: Bool = false,
        in body: String? = nil
    ) throws -> AnnotationAnchor {
        let text = body ?? source.body
        let ns = text as NSString
        let range = ns.range(of: quote, options: backwards ? .backwards : [])
        XCTAssertNotEqual(range.location, NSNotFound, "原文里找不到引文：\(quote)")
        return try XCTUnwrap(AnnotationAnchor.capture(
            in: text, range: range, sourceId: source.id, sourceTitle: source.title
        ))
    }

    @discardableResult
    private func addAnnotation(
        to source: Note,
        quote: String,
        body: String,
        title: String? = nil
    ) throws -> Note {
        let anchor = try captureAnchor(for: source, quote: quote)
        let created = try repo.createAnnotation(anchor: anchor, body: body, title: title)
        return created
    }

    private func annotationsDir() -> URL {
        vault.url.appendingPathComponent(VaultFormat.noteDir(for: NoteTypes.annotationID), isDirectory: true)
    }

    private func makeWindowEditor(text: String) -> (NSWindow, EditorTextView) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 320),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 420, height: 320))
        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.frame = NSRect(x: 0, y: 0, width: 420, height: 320)
        textView.textContainer?.widthTracksTextView = true
        scrollView.documentView = textView
        window.contentView = scrollView
        textView.string = text
        window.orderFront(nil)
        return (window, textView)
    }

    // MARK: - R02：高亮 / 正式批注 / 空内容 / 标题 / 重复提交

    func testR02HighlightSavesImmediatelyAndRepeatedSubmitKeepsOneRecord() throws {
        let source = try makeSource("高亮原文", body: "开头。\n\n要立刻高亮的一句。\n\n结尾。")
        let anchor = try captureAnchor(for: source, quote: "要立刻高亮的一句")
        let app = AppState(repo: repo)
        app.select(source.id)

        let first = app.createHighlight(anchor: anchor)
        guard case .saved(let highlight) = first else {
            return XCTFail("高亮应立刻保存：\(first)")
        }
        XCTAssertEqual(highlight.type, NoteTypes.annotationID)
        XCTAssertTrue(highlight.isPureHighlight)
        XCTAssertEqual(highlight.annotationAnchor?.quote, "要立刻高亮的一句")
        XCTAssertNil(app.restoreAnnotationDraft(for: anchor), "高亮不需要留下可恢复草稿")
        XCTAssertEqual(try repo.annotations().count, 1)

        // 重复提交（同一次动作）只产生一条记录
        let second = app.createHighlight(anchor: anchor)
        guard case .saved(let again) = second else {
            return XCTFail("重复高亮应返回同一条：\(second)")
        }
        XCTAssertEqual(again.id, highlight.id)
        XCTAssertEqual(try repo.annotations().count, 1)
    }

    func testR02OpenAndCancelDoNotCreateRecordAndTitleComesFromFirstSentence() throws {
        let source = try makeSource("批注标题原文", body: "开头。\n\n会被批注的一句。\n\n另一句。")
        let anchor = try captureAnchor(for: source, quote: "会被批注的一句")
        let app = AppState(repo: repo)
        app.select(source.id)

        // 打开输入 / 取消：不建记录
        XCTAssertEqual(app.beginAnnotationDraft(for: anchor), "")
        XCTAssertNil(app.restoreAnnotationDraft(for: anchor))
        app.clearAnnotationDraft(for: anchor)
        XCTAssertEqual(try repo.annotations().count, 0)

        // 空内容禁用保存
        let empty = app.createAnnotation(anchor: anchor, body: " \n\t ")
        guard case .rejected = empty else {
            return XCTFail("空白正文不能保存：\(empty)")
        }
        XCTAssertEqual(try repo.annotations().count, 0)

        // 首次成功保存用首句定标题
        let body = "第一句做标题。后面是说明 #标签 [[批注标题原文]]"
        let created = app.createAnnotation(anchor: anchor, body: body)
        guard case .saved(let note) = created else {
            return XCTFail("正式批注应保存：\(created)")
        }
        XCTAssertEqual(note.title, "第一句做标题")
        XCTAssertEqual(note.body, body, "正文原样保存，双链与标签不动")
        XCTAssertNil(app.restoreAnnotationDraft(for: anchor), "成功后草稿清掉")
        XCTAssertEqual(try repo.annotations().count, 1)

        // 重复提交只产生一条记录
        let duplicate = app.createAnnotation(anchor: anchor, body: body)
        guard case .saved(let same) = duplicate else {
            return XCTFail("重复提交应返回已保存那条：\(duplicate)")
        }
        XCTAssertEqual(same.id, note.id)
        XCTAssertEqual(try repo.annotations().count, 1)
    }

    func testR02HighlightAndAnnotationOnSameSelectionAreSeparateActions() throws {
        let source = try makeSource("同一选区两种动作", body: "开头。\n\n同一段引文。\n\n结尾。")
        let anchor = try captureAnchor(for: source, quote: "同一段引文")
        let app = AppState(repo: repo)
        app.select(source.id)

        guard case .saved(let highlight) = app.createHighlight(anchor: anchor) else {
            return XCTFail("高亮没保存")
        }
        // 高亮之后再对同一选区写正式批注：不是重复提交，应另建一条
        guard case .saved(let annotation) = app.createAnnotation(anchor: anchor, body: "正式批注第一句。") else {
            return XCTFail("同一选区可以另写批注")
        }
        XCTAssertNotEqual(highlight.id, annotation.id)
        XCTAssertEqual(try repo.annotations().count, 2)
    }

    // MARK: - R02 / R03：草稿按库、来源、选区/已有批注区分

    func testR02FillingHighlightKeepsIDUserTitleAndLinks() throws {
        let target = try makeSource("补写目标笔记", body: "目标的正文。")
        let source = try makeSource("高亮补写原文", body: "开头。\n\n先高亮再补写的引文。\n\n结尾。")
        let anchor = try captureAnchor(for: source, quote: "先高亮再补写的引文")
        let app = AppState(repo: repo)
        app.select(source.id)

        guard case .saved(let highlight) = app.createHighlight(anchor: anchor) else {
            return XCTFail("高亮没保存")
        }
        // 用户手动改过高亮标题
        let titled = try repo.updateAnnotation(id: highlight.id, body: "", title: "用户改过的标题")
        app.loadAll()
        app.select(source.id)

        let body = "补写的批注正文 [[补写目标笔记]] #标签"
        let filled = app.saveAnnotationBody(id: titled.id, body: body, expectedBaseBody: "")
        guard case .saved(let saved) = filled else {
            return XCTFail("补写应成功：\(filled)")
        }
        XCTAssertEqual(saved.id, highlight.id, "补写保留 ID")
        XCTAssertEqual(saved.title, "用户改过的标题", "已有用户标题不被破坏")
        XCTAssertEqual(saved.body, body)
        XCTAssertEqual(try repo.outgoing(from: saved.id).count, 1, "补写里的双链正常建边")
        XCTAssertFalse(saved.isPureHighlight)
        XCTAssertEqual(try repo.annotations().count, 1)
        XCTAssertNotEqual(target.id, saved.id)
    }


    func testR03DraftKeepsSelectionScopeAndClearsOnlyTarget() throws {
        let sourceA = try makeSource("来源甲", body: "甲开头。\n\n共同引文。\n\n甲结尾。")
        let sourceB = try makeSource("来源乙", body: "乙开头。\n\n共同引文。\n\n乙结尾。")
        let sameBody = try makeSource("同文来源", body: "重复句。\n\n重复句。\n\n尾。")
        let anchorA = try captureAnchor(for: sourceA, quote: "共同引文")
        let anchorB = try captureAnchor(for: sourceB, quote: "共同引文")
        let anchorA2 = try captureAnchor(for: sourceA, quote: "甲开头")
        let firstRepeat = try captureAnchor(for: sameBody, quote: "重复句")
        let secondRepeat = try captureAnchor(for: sameBody, quote: "重复句", backwards: true)
        XCTAssertNotEqual(firstRepeat.location, secondRepeat.location)

        let app = AppState(repo: repo)
        app.select(sourceA.id)
        XCTAssertEqual(app.beginAnnotationDraft(for: anchorA), "")
        XCTAssertTrue(app.stashAnnotationDraft("甲选区的草稿", for: anchorA))
        XCTAssertTrue(app.stashAnnotationDraft("甲另一选区的草稿", for: anchorA2))
        XCTAssertTrue(app.stashAnnotationDraft("乙选区的草稿", for: anchorB))
        XCTAssertTrue(app.stashAnnotationDraft("重复一", for: firstRepeat))
        XCTAssertTrue(app.stashAnnotationDraft("重复二", for: secondRepeat))

        // 切换笔记后恢复各自草稿，不串笔记
        app.select(sourceB.id)
        XCTAssertEqual(app.beginAnnotationDraft(for: anchorB), "乙选区的草稿")
        XCTAssertEqual(app.beginAnnotationDraft(for: anchorA), "甲选区的草稿")
        XCTAssertEqual(app.restoreAnnotationDraft(for: anchorA2)?.body, "甲另一选区的草稿")
        XCTAssertEqual(app.restoreAnnotationDraft(for: firstRepeat)?.body, "重复一")
        XCTAssertEqual(app.restoreAnnotationDraft(for: secondRepeat)?.body, "重复二")

        // 已有批注按批注 id 单独一份，不与新选区草稿混用
        let annotation = try addAnnotation(to: sourceA, quote: "共同引文", body: "已有批注旧正文。")
        XCTAssertTrue(app.stashAnnotationDraft("右栏草稿", forAnnotationID: annotation.id, baseBody: "已有批注旧正文。"))
        XCTAssertEqual(app.restoreAnnotationDraft(forAnnotationID: annotation.id)?.body, "右栏草稿")
        XCTAssertEqual(app.restoreAnnotationDraft(forAnnotationID: annotation.id)?.baseBody, "已有批注旧正文。")
        XCTAssertEqual(app.restoreAnnotationDraft(for: anchorA)?.body, "甲选区的草稿")

        // 空白草稿按清掉处理；取消只清目标
        XCTAssertFalse(app.stashAnnotationDraft("  \n", for: anchorA))
        XCTAssertNil(app.restoreAnnotationDraft(for: anchorA))
        XCTAssertEqual(app.restoreAnnotationDraft(for: anchorB)?.body, "乙选区的草稿", "清甲不影响乙")
        app.clearAnnotationDraft(for: anchorA2)
        XCTAssertNil(app.restoreAnnotationDraft(for: anchorA2))
        app.clearAnnotationDraft(forAnnotationID: annotation.id)
        XCTAssertNil(app.restoreAnnotationDraft(forAnnotationID: annotation.id))
        XCTAssertEqual(app.restoreAnnotationDraft(for: firstRepeat)?.body, "重复一")
        XCTAssertEqual(try repo.annotations().count, 1, "暂存/恢复/取消都不建记录")
    }

    func testR03DraftStoreKeysIncludeLibraryAndSource() throws {
        let source = try makeSource("草稿分库", body: "一段文字。")
        let anchor = try captureAnchor(for: source, quote: "一段文字")
        let keyA = AnnotationDraftKey.newSelection(anchor, library: "db:/tmp/a/silvics.sqlite")
        let keyB = AnnotationDraftKey.newSelection(anchor, library: "db:/tmp/b/silvics.sqlite")
        let keyOtherSource = AnnotationDraftKey.newSelection(
            AnnotationAnchor(
                sourceId: "other-source", sourceTitle: "别处", quote: anchor.quote,
                prefix: anchor.prefix, suffix: anchor.suffix, location: anchor.location, length: anchor.length
            ),
            library: "db:/tmp/a/silvics.sqlite"
        )
        let keyExisting = AnnotationDraftKey.existing(annotationId: "a1", sourceId: source.id, library: "db:/tmp/a/silvics.sqlite")

        var store = AnnotationDraftStore()
        XCTAssertTrue(store.stash(body: "甲的草稿", for: keyA))
        XCTAssertNil(store.draft(for: keyB), "不同库不共用草稿")
        XCTAssertNil(store.draft(for: keyOtherSource), "不同来源不共用草稿")
        XCTAssertNil(store.draft(for: keyExisting), "已有批注键不共用新选区草稿")
        XCTAssertEqual(store.draft(for: keyA)?.body, "甲的草稿")

        // 提交标记按动作区分，成功后正文清掉但同一输入会话重复提交仍认得出
        store.clearBodyKeepSubmission(for: keyA)
        store.recordSubmission(annotationId: "n1", kind: .annotation, for: keyA)
        XCTAssertNil(store.draft(for: keyA))
        XCTAssertEqual(store.submission(for: keyA, kind: .annotation), "n1")
        XCTAssertNil(store.submission(for: keyA, kind: .highlight))
        XCTAssertEqual(store.begin(keyA), "", "重新打开输入框才开启新一轮")
        XCTAssertNil(store.submission(for: keyA, kind: .annotation))
    }

    func testR03LocalDraftPersistsAcrossRestartOutsideVault() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("silvics-121-draft-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let dbURL = dir.appendingPathComponent("silvics.sqlite")
        let draftURL = dir.appendingPathComponent("annotation-drafts.json")
        let vaultURL = dir.appendingPathComponent("vault", isDirectory: true)
        try FileManager.default.createDirectory(at: vaultURL, withIntermediateDirectories: true)

        let diskDB = try AppDatabase.makeOnDisk(at: dbURL)
        let diskRepo = GRDBNoteRepository(db: diskDB, vaultURL: vaultURL)
        var source = Note.draft(title: "重启恢复草稿原文")
        source.body = "开头。\n\n本地草稿引文。\n\n尾段。"
        source = try diskRepo.save(source)
        let anchor = try captureAnchor(for: source, quote: "本地草稿引文")

        let first = AppState(repo: diskRepo)
        first.select(source.id)
        XCTAssertEqual(first.beginAnnotationDraft(for: anchor), "")
        XCTAssertTrue(first.stashAnnotationDraft("还没保存的草稿", for: anchor))
        XCTAssertTrue(FileManager.default.fileExists(atPath: draftURL.path), "磁盘库旁边落本地草稿文件")
        XCTAssertFalse(draftURL.path.hasPrefix(vaultURL.path), "草稿不能写进 vault")
        XCTAssertEqual(try diskRepo.annotations().count, 0)

        // 重新打开同一个库：草稿可恢复，仍没有建出批注记录
        let secondDB = try AppDatabase.makeOnDisk(at: dbURL)
        let secondRepo = GRDBNoteRepository(db: secondDB, vaultURL: vaultURL)
        let second = AppState(repo: secondRepo)
        XCTAssertEqual(second.restoreAnnotationDraft(for: anchor)?.body, "还没保存的草稿")
        XCTAssertEqual(try secondRepo.annotations().count, 0)

        // 取消后本地草稿清掉
        second.clearAnnotationDraft(for: anchor)
        let thirdDB = try AppDatabase.makeOnDisk(at: dbURL)
        let thirdRepo = GRDBNoteRepository(db: thirdDB, vaultURL: vaultURL)
        let third = AppState(repo: thirdRepo)
        XCTAssertNil(third.restoreAnnotationDraft(for: anchor))
    }

    // MARK: - R03：保存失败保留内容、外部修改不覆盖

    func testR03ExistingAnnotationSaveFailureKeepsDraftAndRetries() throws {
        let source = try makeSource("右栏保存原文", body: "开头。\n\n右栏引文。\n\n结尾。")
        let annotation = try addAnnotation(to: source, quote: "右栏引文", body: "旧正文。")
        let app = AppState(repo: repo)
        app.select(source.id)

        let dir = annotationsDir()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
        }

        let draft = "新的批注正文。\n第二行。"
        let failed = app.saveAnnotationBody(id: annotation.id, body: draft, expectedBaseBody: "旧正文。")
        guard case .failed(let message) = failed else {
            return XCTFail("写不进去时应返回失败：\(failed)")
        }
        XCTAssertTrue(message.contains("保存批注失败"), message)
        XCTAssertEqual(try repo.annotation(id: annotation.id)?.body, "旧正文。", "失败时不能改库")
        XCTAssertEqual(app.restoreAnnotationDraft(forAnnotationID: annotation.id)?.body, draft, "失败保留草稿")
        XCTAssertEqual(app.restoreAnnotationDraft(forAnnotationID: annotation.id)?.baseBody, "旧正文。")

        // 恢复写入后，用同样的文本重试成功
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
        let retried = app.saveAnnotationBody(id: annotation.id, body: draft, expectedBaseBody: "旧正文。")
        guard case .saved(let saved) = retried else {
            return XCTFail("重试应成功：\(retried)")
        }
        XCTAssertEqual(saved.id, annotation.id, "补写保留 ID")
        XCTAssertEqual(saved.body, draft)
        XCTAssertEqual(saved.title, annotation.title, "正文编辑不改已有标题")
        XCTAssertNil(app.restoreAnnotationDraft(forAnnotationID: annotation.id), "成功后草稿清掉")
    }

    func testR03ExternalBodyModificationBlocksOverwriteAndKeepsDraft() throws {
        let source = try makeSource("外部修改原文", body: "开头。\n\n外部修改引文。\n\n结尾。")
        let annotation = try addAnnotation(to: source, quote: "外部修改引文", body: "旧正文。", title: "原标题")
        let app = AppState(repo: repo)
        app.select(source.id)

        // 模拟另一处（同步/另一窗口）改了正文与标题
        _ = try repo.updateAnnotation(id: annotation.id, body: "外部已经改成这一句。", title: "外部标题")
        app.loadAll()
        app.select(source.id)

        let blocked = app.saveAnnotationBody(
            id: annotation.id,
            body: "我的草稿正文。",
            expectedBaseBody: "旧正文。"
        )
        guard case .conflict(let message) = blocked else {
            return XCTFail("外部改过应拒绝覆盖：\(blocked)")
        }
        XCTAssertFalse(message.isEmpty)
        XCTAssertEqual(try repo.annotation(id: annotation.id)?.body, "外部已经改成这一句。")
        XCTAssertEqual(try repo.annotation(id: annotation.id)?.title, "外部标题")
        XCTAssertEqual(app.restoreAnnotationDraft(forAnnotationID: annotation.id)?.body, "我的草稿正文。")
        XCTAssertEqual(app.restoreAnnotationDraft(forAnnotationID: annotation.id)?.baseBody, "旧正文。")

        // 以外部最新正文为基线重试：成功，且外部标题不被覆盖
        let savedResult = app.saveAnnotationBody(
            id: annotation.id,
            body: "外部已经改成这一句。\n我的补充。",
            expectedBaseBody: "外部已经改成这一句。"
        )
        guard case .saved(let saved) = savedResult else {
            return XCTFail("以最新基线保存应成功：\(savedResult)")
        }
        XCTAssertEqual(saved.title, "外部标题", "保存正文不覆盖外部改过的标题")
        XCTAssertEqual(saved.body, "外部已经改成这一句。\n我的补充。")
        XCTAssertNil(app.restoreAnnotationDraft(forAnnotationID: annotation.id))
    }

    func testR02StaleOrInvalidSelectionIsRejectedWithoutWriting() throws {
        let source = try makeSource("选区失效原文", body: "开头。\n\n原来的引文。\n\n结尾。")
        let anchor = try captureAnchor(for: source, quote: "原来的引文")
        let app = AppState(repo: repo)
        app.select(source.id)

        // 原文后来在前面插入了一段：旧选区位置不再压着原引文
        var edited = try XCTUnwrap(try repo.note(id: source.id))
        edited.body = "新插入的开头。\n\n" + source.body
        _ = try repo.save(edited)
        app.loadAll()
        app.select(source.id)

        let stale = app.createAnnotation(anchor: anchor, body: "草稿正文要保留。")
        guard case .rejected(let message) = stale else {
            return XCTFail("选区变了应拒绝：\(stale)")
        }
        XCTAssertTrue(message.contains("选区") || message.contains("原文"), message)
        XCTAssertEqual(try repo.annotations().count, 0)
        XCTAssertEqual(app.restoreAnnotationDraft(for: anchor)?.body, "草稿正文要保留。", "拒绝时草稿保留")

        // 来源不存在
        let ghost = AnnotationAnchor(
            sourceId: "missing-source", sourceTitle: "不存在", quote: "原来的引文",
            prefix: "", suffix: "", location: 0, length: 5
        )
        let noSource = app.createAnnotation(anchor: ghost, body: "不存在的来源。")
        guard case .rejected(let sourceMessage) = noSource else {
            return XCTFail("来源不存在应拒绝：\(noSource)")
        }
        XCTAssertTrue(sourceMessage.contains("来源"), sourceMessage)
        XCTAssertEqual(try repo.annotations().count, 0)

        // 空白引文
        let blank = AnnotationAnchor(
            sourceId: source.id, sourceTitle: source.title, quote: "   ",
            prefix: "", suffix: "", location: 0, length: 3
        )
        guard case .rejected = app.createHighlight(anchor: blank) else {
            return XCTFail("空白引文不能高亮")
        }
        XCTAssertEqual(try repo.annotations().count, 0)
    }

    // MARK: - R03：AnnotationBodyEditor 的 lastSaved / 初始化 / 清空 / 组字

    func testR03AnnotationBodyEditorOnlyAdvancesLastSavedAfterSuccessAndRetries() {
        var published = "旧正文"
        var attempts: [String] = []
        var succeeds = false
        let binding = Binding<String>(get: { published }, set: { published = $0 })
        let editor = AnnotationBodyEditor(text: binding, onSave: { value in
            attempts.append(value)
            if succeeds {
                published = value
                return true
            }
            return false
        })
        let coordinator = editor.makeCoordinator()
        let textView = AnnotationInputTextView(frame: NSRect(x: 0, y: 0, width: 240, height: 42))
        textView.isEditable = true
        textView.string = "旧正文"
        coordinator.textView = textView

        textView.string = "新正文"
        XCTAssertFalse(coordinator.commitSave(), "保存失败不能算已提交")
        XCTAssertEqual(attempts, ["新正文"])
        XCTAssertFalse(coordinator.commitSave(), "失败后同样的文本必须能直接重试")
        XCTAssertEqual(attempts, ["新正文", "新正文"], "lastSaved 不能在成功前提前推进")

        succeeds = true
        XCTAssertTrue(coordinator.commitSave(), "重试成功")
        XCTAssertEqual(attempts, ["新正文", "新正文", "新正文"])
        XCTAssertTrue(coordinator.commitSave(), "成功后再提交同样文本不再重复保存")
        XCTAssertEqual(attempts.count, 3, "成功后才推进 lastSaved")

        // 清空：空正文也是一次真实修改，成功后才算已保存
        attempts = []
        textView.string = ""
        XCTAssertTrue(coordinator.commitSave(), "清空要能保存")
        XCTAssertEqual(attempts, [""], "清空要提交空串")
        XCTAssertTrue(coordinator.commitSave())
        XCTAssertEqual(attempts, [""], "空正文成功后不重复提交")

        // 外部载入（初始化 / 载入最新）：以新正文为新起点，不自动再保存
        attempts = []
        coordinator.adoptExternalText("外部最新正文")
        textView.string = "外部最新正文"
        XCTAssertTrue(coordinator.commitSave())
        XCTAssertTrue(attempts.isEmpty, "外部载入的正文不该被当成用户未保存修改")
    }

    func testR03AnnotationBodyEditorLeavesCompositionToInputMethod() {
        var published = "旧正文"
        var attempts: [String] = []
        let binding = Binding<String>(get: { published }, set: { published = $0 })
        let editor = AnnotationBodyEditor(text: binding, onSave: { value in
            attempts.append(value)
            published = value
            return true
        })
        let coordinator = editor.makeCoordinator()
        let textView = AnnotationInputTextView(frame: NSRect(x: 0, y: 0, width: 240, height: 42))
        textView.isEditable = true
        textView.string = "旧正文"
        coordinator.textView = textView

        textView.setMarkedText(
            "ni",
            selectedRange: NSRange(location: 2, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        XCTAssertTrue(textView.hasMarkedText(), "夹具：进入组字状态")
        XCTAssertFalse(coordinator.commitSave(), "组字期间不提交，交给输入法")
        XCTAssertTrue(attempts.isEmpty)

        textView.unmarkText()
        textView.string = "旧正文ni"
        XCTAssertTrue(coordinator.commitSave(), "组字结束后可以保存")
        XCTAssertEqual(attempts, ["旧正文ni"])
    }

    // MARK: - R05：失锚重新关联同一 ID、歧义不静默错挂、来源删除保留

    func testR05RelocateSameIDKeepsTitleBodyLinksAndTags() throws {
        let target = try makeSource("目标笔记", body: "目标的正文。")
        let source = try makeSource("重新关联原文", body: "开头。\n\n会被改写的引文。\n\n结尾。")
        let anchor = try captureAnchor(for: source, quote: "会被改写的引文")
        let app = AppState(repo: repo)
        app.select(source.id)

        let body = "批注正文 [[目标笔记]] #保留标签"
        guard case .saved(let created) = app.createAnnotation(anchor: anchor, body: body) else {
            return XCTFail("批注没建成")
        }
        let titled = try repo.updateAnnotation(id: created.id, body: body, title: "用户自己的标题")
        XCTAssertEqual(try repo.outgoing(from: created.id).count, 1, "双链建出出链")

        // 原文引文被改掉 → 失锚
        var edited = try XCTUnwrap(try repo.note(id: source.id))
        edited.body = "开头。\n\n改写后的新引文。\n\n结尾。"
        _ = try repo.save(edited)
        app.loadAll()
        app.select(source.id)
        XCTAssertEqual(app.annotationPlacement(for: titled), .pendingRelocation)

        let newAnchor = try captureAnchor(for: source, quote: "改写后的新引文", in: edited.body)
        let result = app.relocateAnnotation(id: titled.id, anchor: newAnchor)
        guard case .saved(let relocated) = result else {
            return XCTFail("重新关联应成功：\(result)")
        }
        XCTAssertEqual(relocated.id, titled.id, "重新绑定同一 ID")
        XCTAssertEqual(relocated.title, "用户自己的标题", "已有用户标题不被破坏")
        XCTAssertEqual(relocated.body, body, "正文、双链、标签原样保留")
        XCTAssertEqual(relocated.annotationAnchor?.quote, "改写后的新引文")
        XCTAssertEqual(relocated.annotationAnchor?.sourceId, source.id)
        XCTAssertEqual(app.annotationPlacement(for: relocated), .located((edited.body as NSString).range(of: "改写后的新引文")))
        XCTAssertEqual(try repo.outgoing(from: relocated.id).count, 1, "双链仍在")
        XCTAssertEqual(try repo.annotations().count, 1, "不新建记录")
        XCTAssertNotEqual(target.id, relocated.id)
    }

    func testR05RelocateAcceptsDuplicateWithUniqueContext() throws {
        let source = try makeSource("重复段落有上下文原文", body: "开头。\n\n旧引文。\n\n结尾。")
        let oldAnchor = try captureAnchor(for: source, quote: "旧引文")
        let annotation = try repo.createAnnotation(anchor: oldAnchor, body: "按上下文重新关联。")

        let newBody = "甲段。\n\n重复引文。\n\n乙段。\n\n丙段。\n\n重复引文。\n\n丁段。"
        var edited = try XCTUnwrap(try repo.note(id: source.id))
        edited.body = newBody
        _ = try repo.save(edited)
        let secondRange = (newBody as NSString).range(of: "重复引文", options: .backwards)
        let uniqueAnchor = try XCTUnwrap(AnnotationAnchor.capture(
            in: newBody, range: secondRange, sourceId: source.id, sourceTitle: source.title
        ))
        XCTAssertNil(AnnotationRelocation.verifyRelocation(anchor: uniqueAnchor, in: newBody))

        let app = AppState(repo: repo)
        app.select(source.id)
        let result = app.relocateAnnotation(id: annotation.id, anchor: uniqueAnchor)
        guard case .saved(let relocated) = result else {
            return XCTFail("上下文唯一的重复引文应能重新关联：\(result)")
        }
        XCTAssertEqual(relocated.annotationAnchor?.resolvedRange(in: newBody), secondRange)
    }

    func testR05RelocateOverlappingQuoteKeepsSelectedOccurrence() throws {
        let source = try makeSource("重叠引文原文", body: "开头。\n\n旧引文。\n\n结尾。")
        let oldAnchor = try captureAnchor(for: source, quote: "旧引文")
        let annotation = try repo.createAnnotation(anchor: oldAnchor, body: "重叠引文重新关联。")

        // 「甲甲甲」里手选后两个「甲」：候选必须包含重叠出现处，否则会把选区认成前两个。
        let newBody = "甲甲甲"
        var edited = try XCTUnwrap(try repo.note(id: source.id))
        edited.body = newBody
        _ = try repo.save(edited)
        let selectedRange = NSRange(location: 1, length: 2)
        let overlappingAnchor = try XCTUnwrap(AnnotationAnchor.capture(
            in: newBody, range: selectedRange, sourceId: source.id, sourceTitle: source.title
        ))
        XCTAssertEqual(overlappingAnchor.quote, "甲甲")
        XCTAssertEqual(overlappingAnchor.prefix, "甲")
        XCTAssertNil(
            AnnotationRelocation.verifyRelocation(anchor: overlappingAnchor, in: newBody),
            "重叠引文按上下文应唯一落到选中的那一处"
        )

        let app = AppState(repo: repo)
        app.select(source.id)
        let result = app.relocateAnnotation(id: annotation.id, anchor: overlappingAnchor)
        guard case .saved(let relocated) = result else {
            return XCTFail("重叠引文应能重新关联：\(result)")
        }
        XCTAssertEqual(relocated.id, annotation.id)
        XCTAssertEqual(relocated.annotationAnchor?.location, 1, "保留选中的后两个「甲」")
        XCTAssertEqual(relocated.annotationAnchor?.length, 2)
        XCTAssertEqual(relocated.annotationAnchor?.prefix, "甲")
        XCTAssertEqual(relocated.annotationAnchor?.quote, "甲甲")
    }

    func testR05RelocateRejectsDifferentSource() throws {
        let sourceA = try makeSource("原来源", body: "甲的一段引文。")
        let sourceB = try makeSource("另一篇", body: "乙的一段引文。")
        let anchorA = try captureAnchor(for: sourceA, quote: "甲的一段引文")
        let annotation = try repo.createAnnotation(anchor: anchorA, body: "不能挂到别的来源。")
        let anchorB = try captureAnchor(for: sourceB, quote: "乙的一段引文")

        let app = AppState(repo: repo)
        app.select(sourceB.id)
        let result = app.relocateAnnotation(id: annotation.id, anchor: anchorB)
        guard case .rejected(let message) = result else {
            return XCTFail("不能重新关联到别的来源：\(result)")
        }
        XCTAssertTrue(message.contains("原来源"), message)
        XCTAssertEqual(try repo.annotation(id: annotation.id)?.annotationAnchor, anchorA)
    }

    func testR05RelocateRejectsAmbiguousSelectionWithoutSilentWrongBinding() throws {
        let source = try makeSource("歧义引文原文", body: "开头。\n\n旧引文。\n\n结尾。")
        let oldAnchor = try captureAnchor(for: source, quote: "旧引文")
        let annotation = try repo.createAnnotation(anchor: oldAnchor, body: "歧义测试用批注。")

        // 两处「引文」前后各 32 字上下文完全相同，超过 contextLength 的部分隔开
        let left = String(repeating: "左", count: AnnotationAnchor.contextLength)
        let right = String(repeating: "右", count: AnnotationAnchor.contextLength)
        let gap = String(repeating: "隔", count: 80)
        let newBody = left + "引文" + right + gap + left + "引文" + right
        var edited = try XCTUnwrap(try repo.note(id: source.id))
        edited.body = newBody
        _ = try repo.save(edited)

        let secondRange = (newBody as NSString).range(of: "引文", options: .backwards)
        let ambiguousAnchor = try XCTUnwrap(AnnotationAnchor.capture(
            in: newBody, range: secondRange, sourceId: source.id, sourceTitle: source.title
        ))
        XCTAssertEqual(
            AnnotationRelocation.verifyRelocation(anchor: ambiguousAnchor, in: newBody),
            .ambiguous,
            "上下文并列最高分应判歧义"
        )

        let app = AppState(repo: repo)
        app.select(source.id)
        let result = app.relocateAnnotation(id: annotation.id, anchor: ambiguousAnchor)
        guard case .rejected(let message) = result else {
            return XCTFail("歧义选区不能静默错挂：\(result)")
        }
        XCTAssertTrue(message.contains("多处") || message.contains("唯一"), message)
        XCTAssertEqual(try repo.annotation(id: annotation.id)?.annotationAnchor, oldAnchor, "锚点保持原样")
        XCTAssertEqual(try repo.annotation(id: annotation.id)?.body, "歧义测试用批注。")
    }

    func testR05DeletedSourceKeepsAnnotationAndRefusesRelocation() throws {
        let source = try makeSource("待删除来源", body: "开头。\n\n原文会被删除的引文。\n\n结尾。")
        let anchor = try captureAnchor(for: source, quote: "原文会被删除的引文")
        let annotation = try repo.createAnnotation(anchor: anchor, body: "来源删掉也保留。")
        try repo.delete(id: source.id)

        let app = AppState(repo: repo)
        app.loadAll()
        app.select(annotation.id)
        XCTAssertNotNil(try repo.annotation(id: annotation.id), "来源删除不级联删批注")
        XCTAssertEqual(app.annotationPlacement(for: annotation), .sourceDeleted)
        XCTAssertFalse(app.jumpToAnnotation(id: annotation.id))
        XCTAssertNil(app.annotationJump)

        let relocate = app.relocateAnnotation(id: annotation.id, anchor: anchor)
        guard case .rejected(let message) = relocate else {
            return XCTFail("来源已删除不能重新关联：\(relocate)")
        }
        XCTAssertTrue(message.contains("删除"), message)
        XCTAssertNotNil(try repo.annotation(id: annotation.id), "失败的重新关联不删批注")
        XCTAssertEqual(try repo.annotation(id: annotation.id)?.annotationAnchor, anchor)
    }

    func testR05RelocateFromCurrentSelectionUsesExplicitSelectedText() throws {
        let source = try makeSource("选区重新关联原文", body: "开头。\n\n旧引文。\n\n结尾。")
        let anchor = try captureAnchor(for: source, quote: "旧引文")
        let annotation = try repo.createAnnotation(anchor: anchor, body: "用选区重新关联。")

        var edited = try XCTUnwrap(try repo.note(id: source.id))
        edited.body = "开头。\n\n新选中的引文。\n\n结尾。"
        edited = try repo.save(edited)

        let app = AppState(repo: repo)
        app.select(source.id)
        let (window, editor) = makeWindowEditor(text: edited.body)
        defer { window.orderOut(nil) }
        editor.annotationSourceId = source.id
        let range = (edited.body as NSString).range(of: "新选中的引文")
        editor.setSelectedRange(range)

        let result = app.relocateAnnotationFromSelection(id: annotation.id)
        guard case .saved(let relocated) = result else {
            return XCTFail("按当前选区重新关联应成功：\(result)")
        }
        XCTAssertEqual(relocated.id, annotation.id)
        XCTAssertEqual(relocated.annotationAnchor?.quote, "新选中的引文")

        // 没选文字时明确拒绝，不改锚点
        var another = try XCTUnwrap(try repo.note(id: source.id))
        another.body = "开头。\n\n又一段旧引文。\n\n结尾。"
        _ = try repo.save(another)
        app.loadAll()
        app.select(source.id)
        editor.string = another.body
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        guard case .rejected = app.relocateAnnotationFromSelection(id: annotation.id) else {
            return XCTFail("没有选区时应拒绝")
        }
        XCTAssertEqual(try repo.annotation(id: annotation.id)?.annotationAnchor?.quote, "新选中的引文")
    }

    // MARK: - R05：右栏焦点请求显式、可消费，不强制每次打开

    func testR05FocusRequestIsExplicitAndConsumedOnlyForMatchingToken() throws {
        let source = try makeSource("焦点请求原文", body: "开头。\n\n焦点引文。\n\n结尾。")
        let anchor = try captureAnchor(for: source, quote: "焦点引文")
        let annotation = try repo.createAnnotation(anchor: anchor, body: "焦点测试批注。")
        let app = AppState(repo: repo)
        app.select(source.id)

        // 独立打开 / 回到原文 / 新建都不强制抢右栏焦点
        let panelRequests = app.referencePanelRequests
        app.openAnnotation(id: annotation.id)
        XCTAssertNil(app.annotationFocusRequest, "普通打开不给聚焦请求")
        app.openAnnotationSource(id: annotation.id)
        XCTAssertNil(app.annotationFocusRequest)
        _ = app.createAnnotation(anchor: try captureAnchor(for: source, quote: "开头"), body: "新批注。")
        XCTAssertNil(app.annotationFocusRequest, "就地保存不抢右栏焦点")
        XCTAssertEqual(app.referencePanelRequests, panelRequests)

        app.requestAnnotationFocus(annotation.id)
        let first = try XCTUnwrap(app.annotationFocusRequest)
        XCTAssertEqual(first.id, annotation.id)
        app.requestAnnotationFocus(annotation.id)
        let second = try XCTUnwrap(app.annotationFocusRequest)
        XCTAssertGreaterThan(second.token, first.token)

        app.consumeAnnotationFocus(id: "别的批注", token: second.token)
        XCTAssertEqual(app.annotationFocusRequest, second, "不匹配的消费不能清掉请求")
        app.consumeAnnotationFocus(id: annotation.id, token: first.token)
        XCTAssertEqual(app.annotationFocusRequest, second, "旧 token 不能清掉新请求")
        app.consumeAnnotationFocus(id: annotation.id, token: second.token)
        XCTAssertNil(app.annotationFocusRequest)
    }

    func testR05PendingJumpOpensSourceWithoutWrongSelection() throws {
        let source = try makeSource("待重新定位跳转原文", body: "开头。\n\n会被删掉的引文。\n\n结尾。")
        let anchor = try captureAnchor(for: source, quote: "会被删掉的引文")
        let annotation = try repo.createAnnotation(anchor: anchor, body: "跳转不到也不能跳错。")
        var edited = try XCTUnwrap(try repo.note(id: source.id))
        edited.body = "开头。\n\n引文被改掉了。\n\n结尾。"
        _ = try repo.save(edited)

        let app = AppState(repo: repo)
        app.select(annotation.id)
        let result = app.jumpToAnnotation(id: annotation.id)
        XCTAssertFalse(result, "失锚时不跳选区")
        XCTAssertNil(app.annotationJump, "不能设一个错位置的选区跳转")
        XCTAssertTrue(app.statusMessage?.contains("待重新定位") ?? false, app.statusMessage ?? "nil")

        // 独立的「回到原文」入口：打开原文但不跳选区，供用户选中新文字后重新关联
        app.select(annotation.id)
        XCTAssertTrue(app.openAnnotationSourceForRelocation(id: annotation.id))
        XCTAssertEqual(app.current?.id, source.id)
        XCTAssertNil(app.annotationJump, "重新关联前不能跳到错位置")
        XCTAssertTrue(app.statusMessage?.contains("待重新定位") ?? false, app.statusMessage ?? "nil")
    }
}
