import AppKit
import XCTest
@testable import Silvics

/// issue #121 编辑器侧的线上接线：现有 AppState / Core API 能直接接的都接好，
/// 草稿 / 重关联留闭包给集成者绑定，不写假成功或重复存储。
@MainActor
final class Issue121EditorBridgeTests: XCTestCase {

    private var vault: TempVault!
    private var db: AppDatabase!
    private var repo: GRDBNoteRepository!
    private var app: AppState!
    private var source: Note!
    private let sourceText = "第一段。\n\n被选中的文字在这里。\n\n最后一段。"

    override func setUpWithError() throws {
        vault = TempVault("issue121-editor-bridge")
        db = try AppDatabase.makeInMemory()
        repo = vault.repo(db)
        var note = Note.draft(title: "来源标题")
        note.body = sourceText
        source = try repo.save(note)
        app = AppState(repo: repo)
        app.select(source.id)
    }

    override func tearDown() {
        app = nil
        source = nil
        repo = nil
        db = nil
        vault = nil
    }

    private func selection(quote: String = "被选中的文字") throws -> AnnotationSelection {
        let range = (sourceText as NSString).range(of: quote)
        return try XCTUnwrap(AnnotationSelection.capture(
            text: sourceText, range: range, sourceId: source.id, sourceTitle: source.title
        ))
    }

    // MARK: - 现有 API 的直接接线

    func testLiveBridgeHighlightWritesOneAnnotationAndKeepsSource() throws {
        let chosen = try selection()
        let actions = AnnotationEditorBridge.actions(app: app)
        XCTAssertNotNil(actions.saveHighlight)
        XCTAssertNotNil(actions.saveAnnotation)

        let result = try XCTUnwrap(actions.saveHighlight)(chosen.anchor)
        guard case .saved(let id) = result else {
            return XCTFail("高亮应保存成功，实际 \(result)")
        }
        let saved = try XCTUnwrap(try repo.annotation(id: id))
        XCTAssertEqual(saved.type, NoteTypes.annotationID)
        XCTAssertEqual(saved.body, "", "纯高亮正文为空")
        XCTAssertEqual(saved.annotationAnchor?.quote, "被选中的文字")
        XCTAssertEqual(saved.annotationAnchor?.sourceId, source.id)
        XCTAssertEqual(saved.annotationAnchor?.location, chosen.range.location)
        XCTAssertEqual(app.current?.id, source.id, "高亮不离开原文")
        XCTAssertEqual(app.current?.body, sourceText, "批注不改正文")
        XCTAssertEqual(app.annotationNotes.map(\.id), [id], "AppState 批注数据已刷新")
    }

    func testLiveBridgeRepeatSubmissionThroughControllerProducesSingleRecord() throws {
        let chosen = try selection()
        let actions = AnnotationEditorBridge.actions(app: app)
        let controller = AnnotationPopoverController(actions: actions)
        addTeardownBlock { controller.teardown() }
        controller.showToolbar(
            selection: chosen,
            anchorRect: NSRect(x: 80, y: 80, width: 100, height: 20),
            viewportWidth: 600,
            visibleFrame: NSRect(x: 0, y: 0, width: 1200, height: 800),
            returnFocus: nil
        )
        XCTAssertTrue(controller.performHighlight())
        XCTAssertFalse(controller.performHighlight())
        XCTAssertEqual(try repo.annotations().count, 1, "重复提交只产生一条记录")
    }

    func testLiveBridgeSaveAnnotationUsesFirstSentenceTitleAndKeepsMarkdown() throws {
        let chosen = try selection()
        let actions = AnnotationEditorBridge.actions(app: app)
        let markdown = "#观察 [[某概念]] **重点**\n- 第一条\n#标签"
        let result = try XCTUnwrap(actions.saveAnnotation)(.new(chosen.anchor), markdown)
        guard case .saved(let id) = result else {
            return XCTFail("批注应保存成功，实际 \(result)")
        }
        let saved = try XCTUnwrap(try repo.annotation(id: id))
        XCTAssertEqual(saved.body, markdown, "Markdown / 双链 / 标签原样保存")
        XCTAssertEqual(saved.title, AnnotationTitle.fromBody(markdown, quote: chosen.anchor.quote))
        XCTAssertTrue(saved.body.contains("[[某概念]]"))
        XCTAssertTrue(saved.body.contains("#标签"))
    }

    func testLiveBridgeUpdateExistingRetainsID() throws {
        let chosen = try selection()
        let actions = AnnotationEditorBridge.actions(app: app)
        let created = try XCTUnwrap(actions.saveHighlight)(chosen.anchor)
        guard case .saved(let id) = created else { return XCTFail("高亮失败") }
        let updated = try XCTUnwrap(actions.saveAnnotation)(
            .existing(id: id, anchor: chosen.anchor), "给高亮补写的批注"
        )
        XCTAssertEqual(updated, .saved(id: id), "补写保留原 ID")
        let saved = try XCTUnwrap(try repo.annotation(id: id))
        XCTAssertEqual(saved.body, "给高亮补写的批注")
        XCTAssertEqual(try repo.annotations().count, 1)
    }

    func testLiveBridgeSaveFailureReturnsFailureWithoutWriting() throws {
        let chosen = try selection()
        // 让保存失败：把 vault 目录换成一个普通文件路径，写文件必失败。
        let blocker = vault.url.appendingPathComponent("blocked-vault")
        try Data("x".utf8).write(to: blocker)
        var failingRepo = repo!
        failingRepo.vaultURL = blocker
        let failingApp = AppState(repo: failingRepo)
        failingApp.select(source.id)
        let actions = AnnotationEditorBridge.actions(app: failingApp)
        let result = try XCTUnwrap(actions.saveHighlight)(chosen.anchor)
        guard case .failed(let message) = result else {
            return XCTFail("写盘失败应返回 .failed，实际 \(result)")
        }
        XCTAssertFalse(message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    func testLiveBridgeAskAISetsExplicitQuoteWithoutSending() throws {
        let chosen = try selection()
        // 先把页签置成 AI，避免 setAIPanel 写真实 UserDefaults。
        app.aiSettings.panelTab = AISettings.PanelTab.ai.rawValue
        let actions = AnnotationEditorBridge.actions(app: app)
        try XCTUnwrap(actions.askAI)(chosen.anchor)

        XCTAssertEqual(app.aiQuote?.source, .explicit, "只显式引用")
        XCTAssertEqual(app.aiQuote?.noteID, source.id)
        XCTAssertEqual(app.aiQuote?.text, "被选中的文字")
        XCTAssertEqual(app.aiPanel, .ai)
        XCTAssertTrue(app.aiMessages.isEmpty, "不发送请求，不产生消息")
        XCTAssertNil(app.aiStream)
        XCTAssertNil(app.aiTask)
    }

    func testLiveBridgeAskAITruncatesLongSelectionLikeExistingQuotes() throws {
        let longQuote = String(repeating: "长", count: AISettings.evidenceLimit + 20)
        let anchor = AnnotationAnchor(
            sourceId: source.id, sourceTitle: source.title, quote: longQuote,
            prefix: "", suffix: "", location: 0, length: (longQuote as NSString).length
        )
        app.aiSettings.panelTab = AISettings.PanelTab.ai.rawValue
        let actions = AnnotationEditorBridge.actions(app: app)
        try XCTUnwrap(actions.askAI)(anchor)
        XCTAssertEqual(app.aiQuote?.wasTruncated, true, "沿用会话证据上限的截断")
        let text = app.aiQuote?.text ?? ""
        XCTAssertLessThan(text.count, longQuote.count, "长选区必须被截断")
        XCTAssertGreaterThanOrEqual(text.count, AISettings.evidenceLimit, "沿用 truncateEvidence 的口径（含省略标记）")
    }

    func testLiveBridgeOpenAndRevealUseExistingNavigation() throws {
        let chosen = try selection()
        let actions = AnnotationEditorBridge.actions(app: app)
        let created = try XCTUnwrap(actions.saveAnnotation)(.new(chosen.anchor), "批注正文")
        guard case .saved(let id) = created else { return XCTFail("保存失败") }

        app.aiSettings.panelTab = AISettings.PanelTab.annotations.rawValue
        try XCTUnwrap(actions.revealAnnotation)(id)
        XCTAssertEqual(app.aiPanel, .annotations, "右栏定位切到批注页签")
        XCTAssertEqual(app.annotationFocusRequest?.id, id, "并请求聚焦那一条")

        try XCTUnwrap(actions.openAnnotation)(id)
        XCTAssertEqual(app.nav.active, .annotation, "独立打开切到批注模块")
        XCTAssertEqual(app.selection, id)
        XCTAssertEqual(app.current?.id, id)
    }

    func testEditorPaneFactoryWiresSourceItemsAndActions() throws {
        let view = EditorPaneFactory.noteEditor(app: app, note: source)
        XCTAssertEqual(view.annotationSourceId, source.id, "工厂把当前 noteID 交给编辑器")
        XCTAssertEqual(view.annotationSourceTitle, source.title)
        XCTAssertNotNil(view.annotationActions, "编辑器直接接上现有动作")
        XCTAssertTrue(view.annotationItems.isEmpty)

        let chosen = try selection()
        _ = try XCTUnwrap(AnnotationEditorBridge.actions(app: app).saveHighlight)(chosen.anchor)
        let after = EditorPaneFactory.noteEditor(app: app, note: source)
        XCTAssertEqual(after.annotationItems.count, 1, "工厂每次带上最新批注条目")
        XCTAssertEqual(after.annotationItems.first?.body, "")
        XCTAssertEqual(after.annotationAnchors.count, 1)
    }

    func testLiveBridgeItemsIncludePureAndAnnotatedMarks() throws {
        let chosen = try selection()
        let actions = AnnotationEditorBridge.actions(app: app)
        _ = try XCTUnwrap(actions.saveHighlight)(chosen.anchor)
        _ = try XCTUnwrap(actions.saveAnnotation)(.new(chosen.anchor), "有文字的批注")

        let items = AnnotationEditorBridge.items(app: app, sourceId: source.id)
        XCTAssertEqual(items.count, 2)
        let marks = AnnotationMarks.marks(items: items, in: sourceText, isComposing: false)
        XCTAssertEqual(marks.count, 2)
        XCTAssertEqual(marks.filter(\.isPureHighlight).count, 1)
        XCTAssertEqual(marks.filter { !$0.isPureHighlight }.count, 1)
        XCTAssertEqual(Set(marks.map(\.range)), [chosen.range])
    }

    // MARK: - 草稿与重关联已接真实 storage

    func testDraftAndRelinkAreWiredToStorage() throws {
        let chosen = try selection()
        let actions = AnnotationEditorBridge.actions(app: app)
        XCTAssertNotNil(actions.loadDraft, "草稿读取接 storage")
        XCTAssertNotNil(actions.storeDraft)
        XCTAssertNotNil(actions.clearDraft)
        XCTAssertNotNil(actions.relinkAnnotation, "重关联接 storage")

        let key = AnnotationPopoverDraftKey(selection: chosen)
        let value = AnnotationPopoverDraftValue(body: "切走前草稿", baseBody: nil)
        try XCTUnwrap(actions.storeDraft)(key, value)
        XCTAssertEqual(app.restoreAnnotationDraft(for: chosen.anchor)?.body, "切走前草稿")
        let loaded = try XCTUnwrap(try XCTUnwrap(actions.loadDraft)(key))
        XCTAssertEqual(loaded.body, "切走前草稿")
        try XCTUnwrap(actions.clearDraft)(key)
        XCTAssertNil(app.restoreAnnotationDraft(for: chosen.anchor))
        XCTAssertNil(try XCTUnwrap(actions.loadDraft)(key))

        // 重新关联走 AppState：同一 ID 更新锚点。
        let annotation = try repo.createAnnotation(anchor: chosen.anchor, body: "待重关联批注。")
        var edited = try XCTUnwrap(try repo.note(id: source.id))
        edited.body = "第一段。\n\n改写后的新引文。\n\n最后一段。"
        _ = try repo.save(edited)
        app.loadAll()
        app.select(source.id)
        let newRange = (edited.body as NSString).range(of: "改写后的新引文")
        let newAnchor = try XCTUnwrap(AnnotationAnchor.capture(
            in: edited.body, range: newRange, sourceId: source.id, sourceTitle: source.title
        ))
        let relinked = try XCTUnwrap(actions.relinkAnnotation)(annotation.id, newAnchor)
        XCTAssertEqual(relinked, .saved(id: annotation.id))
        XCTAssertEqual(try repo.annotation(id: annotation.id)?.annotationAnchor?.quote, "改写后的新引文")
        XCTAssertEqual(try repo.annotations().count, 1)
    }

    func testLiveBridgeTeardownStashesDraftToStorageWithoutCreatingNote() throws {
        let chosen = try selection()
        let actions = AnnotationEditorBridge.actions(app: app)
        let controller = AnnotationPopoverController(actions: actions)
        addTeardownBlock { controller.teardown() }
        controller.showToolbar(
            selection: chosen,
            anchorRect: NSRect(x: 80, y: 80, width: 100, height: 20),
            viewportWidth: 600,
            visibleFrame: NSRect(x: 0, y: 0, width: 1200, height: 800),
            returnFocus: nil
        )
        controller.enterComposerFromToolbar()
        controller.updateDraft("切走前草稿")
        controller.escape()
        controller.teardown()
        XCTAssertEqual(try repo.annotations().count, 0, "Esc / 暂存不落批注")
        XCTAssertEqual(app.restoreAnnotationDraft(for: chosen.anchor)?.body, "切走前草稿",
                       "Esc 暂存落到真实 storage 离屏草稿")
    }
}
