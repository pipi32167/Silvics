import AppKit
import XCTest
@testable import Silvics

/// issue #121 锚点修复：剪藏编辑态校验、重复引文创建、提交标记、候选评分性能与长文。
///
/// 只碰隔离的临时 vault 与内存库，不写真实库 / vault / 偏好 / 钥匙串。
@MainActor
final class Issue121AnchorFixTests: XCTestCase {

    private var vault: TempVault!
    private var db: AppDatabase!
    private var repo: GRDBNoteRepository!
    private var app: AppState!

    override func setUpWithError() throws {
        vault = TempVault("issue121-anchorfix")
        db = try AppDatabase.makeInMemory()
        repo = vault.repo(db)
        app = AppState(repo: repo)
    }

    override func tearDown() {
        app = nil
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

    @discardableResult
    private func makeClip(title: String = "剪藏原文", body: String) throws -> Note {
        try repo.createClip(ClipDraft(
            url: "https://example.com/\(UUID().uuidString)",
            title: title,
            body: body
        ))
    }

    private func captureAnchor(
        in text: String,
        range: NSRange,
        sourceId: String,
        sourceTitle: String
    ) throws -> AnnotationAnchor {
        XCTAssertNotEqual(range.location, NSNotFound, "原文里找不到选区")
        return try XCTUnwrap(AnnotationAnchor.capture(
            in: text, range: range, sourceId: sourceId, sourceTitle: sourceTitle
        ))
    }

    private func anchor(
        for source: Note,
        quote: String,
        in body: String? = nil,
        backwards: Bool = false
    ) throws -> AnnotationAnchor {
        let text = body ?? source.body
        let range = (text as NSString).range(of: quote, options: backwards ? .backwards : [])
        return try captureAnchor(in: text, range: range, sourceId: source.id, sourceTitle: source.title)
    }

    /// 第 `index` 次（0 起）出现的 `quote` 的 UTF-16 区间。
    private func occurrenceRange(of quote: String, in text: String, index: Int) -> NSRange {
        let ns = text as NSString
        var search = NSRange(location: 0, length: ns.length)
        var found = NSRange(location: NSNotFound, length: 0)
        for _ in 0...index {
            found = ns.range(of: quote, options: [], range: search)
            guard found.location != NSNotFound else { return found }
            search = NSRange(location: NSMaxRange(found), length: ns.length - NSMaxRange(found))
        }
        return found
    }

    private func makeWindowEditor(text: String, sourceId: String? = nil) -> (NSWindow, EditorTextView) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 320),
            styleMask: [.titled], backing: .buffered, defer: false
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
        textView.annotationSourceId = sourceId
        window.orderFront(nil)
        return (window, textView)
    }

    private func waitUntil(
        _ label: String,
        timeout: TimeInterval = 3,
        _ condition: @escaping () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("等待超时：\(label)")
    }

    // MARK: - 剪藏编辑态：偏移变化、旧正文不参与校验、定位与跳转

    func testClipEditOffsetShiftValidatesLocatesAndJumpsWithLatestDraft() throws {
        let originalBody = "开头段。\n\n被选中的引文。\n\n尾段。"
        let clip = try makeClip(body: originalBody)
        let oldAnchor = try anchor(for: clip, quote: "被选中的引文")
        app.loadAll()
        app.select(clip.id)
        app.beginClipBodyEdit()

        // 在选区前插入一段，使后续选区偏移整体后移。
        let draft = "插入很长的新开头，让后面的位置全部后移。\n\n" + originalBody
        app.clipDraftBody = draft
        let draftRange = (draft as NSString).range(of: "被选中的引文")
        XCTAssertNotEqual(draftRange.location, oldAnchor.location, "夹具：编辑后偏移必须变化")
        let newAnchor = try captureAnchor(
            in: draft, range: draftRange, sourceId: clip.id, sourceTitle: clip.title
        )

        // 旧偏移的锚点在编辑态已失效，不能拿库里的旧正文放行。
        let stale = app.createHighlight(anchor: oldAnchor)
        guard case .rejected(let staleMessage) = stale else {
            return XCTFail("编辑态旧偏移选区应被拒绝：\(stale)")
        }
        XCTAssertTrue(staleMessage.contains("原文") || staleMessage.contains("选区"), staleMessage)
        XCTAssertTrue(try repo.annotations().isEmpty)
        XCTAssertTrue(app.isEditingClipBody, "校验失败不得强制结束编辑")
        XCTAssertEqual(app.clipEditingNoteID, clip.id)
        XCTAssertEqual(app.clipDraftBody, draft)

        // 高亮按最新草稿和偏移保存。
        let highlightResult = app.createHighlight(anchor: newAnchor)
        guard case .saved(let highlight) = highlightResult else {
            return XCTFail("编辑态按最新草稿应能高亮：\(highlightResult)")
        }
        XCTAssertEqual(highlight.annotationAnchor?.sourceId, clip.id)
        XCTAssertEqual(highlight.annotationAnchor?.location, draftRange.location)
        XCTAssertEqual(highlight.annotationAnchor?.quote, "被选中的引文")
        XCTAssertTrue(highlight.isPureHighlight)
        XCTAssertEqual(try repo.note(id: clip.id)?.body, originalBody, "编辑态不落库剪藏正文")
        XCTAssertTrue(app.isEditingClipBody)
        XCTAssertEqual(app.clipEditingNoteID, clip.id)
        XCTAssertEqual(app.clipDraftBody, draft, "保存批注不改用户草稿")
        XCTAssertEqual(app.annotationPlacement(for: highlight), .located(draftRange), "定位按最新草稿算")

        // 正式批注同样按最新草稿校验。
        let tailRange = (draft as NSString).range(of: "尾段")
        let tailAnchor = try captureAnchor(
            in: draft, range: tailRange, sourceId: clip.id, sourceTitle: clip.title
        )
        let annotationResult = app.createAnnotation(anchor: tailAnchor, body: "第一句批注标题。")
        guard case .saved(let annotation) = annotationResult else {
            return XCTFail("编辑态按最新草稿应能保存批注：\(annotationResult)")
        }
        XCTAssertEqual(annotation.annotationAnchor?.sourceId, clip.id)
        XCTAssertEqual(annotation.annotationAnchor?.location, tailRange.location)
        XCTAssertEqual(annotation.body, "第一句批注标题。")
        XCTAssertEqual(app.annotationPlacement(for: annotation), .located(tailRange))
        XCTAssertEqual(try repo.annotations().count, 2)
        XCTAssertTrue(app.isEditingClipBody)
        XCTAssertEqual(app.clipDraftBody, draft)

        // 跳转按最新草稿正文与偏移下发，不结束编辑。
        XCTAssertTrue(app.jumpToAnnotation(id: highlight.id))
        let jump = try XCTUnwrap(app.annotationJump)
        XCTAssertEqual(jump.source, draft, "跳转指令要匹配编辑器里的草稿正文")
        XCTAssertEqual(jump.location, draftRange.location)
        XCTAssertEqual(jump.length, draftRange.length)
        XCTAssertTrue(app.isEditingClipBody)
        XCTAssertEqual(app.clipEditingNoteID, clip.id)
        XCTAssertEqual(app.clipDraftBody, draft)
    }

    func testClipEditValidationFollowsAnchorSourceIdNotCurrentClipDraft() throws {
        let clipBody = "剪藏A的正文。\n\n剪藏引文。\n\n尾段。"
        let clip = try makeClip(title: "剪藏A", body: clipBody)
        let otherBody = "另一篇的正文。\n\n另一篇引文。\n\n尾段。"
        let other = try makeSource("另一篇原文", body: otherBody)
        let otherAnchor = try anchor(for: other, quote: "另一篇引文")
        app.loadAll()
        app.select(clip.id)
        app.beginClipBodyEdit()
        let draft = "只在草稿里的开头。\n\n" + clipBody
        app.clipDraftBody = draft

        // 锚点指向另一篇原文：按那篇的真实来源 ID 和库里的正文校验，
        // 不能套到当前正在编辑的剪藏草稿上。
        let result = app.createHighlight(anchor: otherAnchor)
        guard case .saved(let saved) = result else {
            return XCTFail("另一来源的有效选区应能保存：\(result)")
        }
        XCTAssertEqual(saved.annotationAnchor?.sourceId, other.id)
        XCTAssertEqual(saved.annotationAnchor?.location, otherAnchor.location)
        XCTAssertEqual(app.annotationPlacement(for: saved), .located(try XCTUnwrap(otherAnchor.resolvedRange(in: otherBody))))
        XCTAssertTrue(app.isEditingClipBody)
        XCTAssertEqual(app.clipEditingNoteID, clip.id)
        XCTAssertEqual(app.clipDraftBody, draft)
        XCTAssertEqual(try repo.note(id: clip.id)?.body, clipBody)
    }

    // MARK: - 剪藏编辑态：清空草稿不回落旧正文，失败保留草稿

    func testClipEditClearedDraftRejectsStaleAnchorsPlacementJumpAndRelocation() throws {
        let storedBody = "开头。\n\n会被清空引文。\n\n尾段。"
        let clip = try makeClip(body: storedBody)
        let oldAnchor = try anchor(for: clip, quote: "会被清空引文")
        let existing = try repo.createAnnotation(anchor: oldAnchor, body: "已有批注。")
        app.loadAll()
        app.select(clip.id)
        app.beginClipBodyEdit()
        app.clipDraftBody = ""

        // 清空后不能拿库里的旧正文算定位或跳转。
        XCTAssertEqual(app.annotationPlacement(for: existing), .pendingRelocation)
        XCTAssertFalse(app.jumpToAnnotation(id: existing.id))
        XCTAssertNil(app.annotationJump)
        XCTAssertTrue(app.statusMessage?.contains("待重新定位") ?? false, app.statusMessage ?? "nil")

        // 清空后创建新的高亮 / 批注都按空草稿判失效，不写入、不结束编辑、不回退旧正文。
        let highlight = app.createHighlight(anchor: oldAnchor)
        guard case .rejected(let highlightMessage) = highlight else {
            return XCTFail("清空草稿后旧锚点不能高亮：\(highlight)")
        }
        XCTAssertTrue(
            highlightMessage.contains("原文") || highlightMessage.contains("选区"),
            highlightMessage
        )
        let draftBody = "清空后还要保留的批注草稿。"
        let annotation = app.createAnnotation(anchor: oldAnchor, body: draftBody)
        guard case .rejected(let annotationMessage) = annotation else {
            return XCTFail("清空草稿后旧锚点不能保存批注：\(annotation)")
        }
        XCTAssertTrue(
            annotationMessage.contains("草稿") || annotationMessage.contains("原文")
                || annotationMessage.contains("选区"),
            annotationMessage
        )
        XCTAssertEqual(try repo.annotations().count, 1, "只有原来的那条，不新增记录")
        XCTAssertEqual(app.restoreAnnotationDraft(for: oldAnchor)?.body, draftBody)
        XCTAssertTrue(app.isEditingClipBody)
        XCTAssertEqual(app.clipEditingNoteID, clip.id)
        XCTAssertEqual(app.clipDraftBody, "", "校验失败不得把旧正文写回草稿")
        XCTAssertEqual(try repo.note(id: clip.id)?.body, storedBody)

        // 窗口里还留着旧正文的编辑器也不能拿来重新关联。
        let (window, editor) = makeWindowEditor(text: storedBody, sourceId: clip.id)
        defer { window.orderOut(nil) }
        editor.setSelectedRange((storedBody as NSString).range(of: "会被清空引文"))
        let relocate = app.relocateAnnotationFromSelection(id: existing.id)
        guard case .rejected(let relocateMessage) = relocate else {
            return XCTFail("清空草稿后不能拿旧正文编辑器重新关联：\(relocate)")
        }
        XCTAssertFalse(relocateMessage.isEmpty)
        XCTAssertEqual(try repo.annotation(id: existing.id)?.annotationAnchor, oldAnchor)
        XCTAssertTrue(app.isEditingClipBody)
        XCTAssertEqual(app.clipDraftBody, "")
        XCTAssertEqual(try repo.note(id: clip.id)?.body, storedBody)
    }

    func testClipEditWriteFailureKeepsDraftAndEditingSessionForRetry() throws {
        let clip = try makeClip(body: "开头。\n\n失败测试引文。\n\n结尾。")
        app.loadAll()
        app.select(clip.id)
        app.beginClipBodyEdit()
        let draft = "插入前缀。\n\n" + clip.body
        app.clipDraftBody = draft
        let range = (draft as NSString).range(of: "失败测试引文")
        let anchor = try captureAnchor(
            in: draft, range: range, sourceId: clip.id, sourceTitle: clip.title
        )

        let blocker = vault.url.appendingPathComponent("blocked-anchorfix-vault")
        try Data("x".utf8).write(to: blocker)
        let originalVault = repo.vaultURL
        repo.vaultURL = blocker
        app.repo.vaultURL = blocker
        defer {
            repo.vaultURL = originalVault
            app.repo.vaultURL = originalVault
        }

        let failedHighlight = app.createHighlight(anchor: anchor)
        guard case .failed(let highlightMessage) = failedHighlight else {
            return XCTFail("写盘失败应返回 failed：\(failedHighlight)")
        }
        XCTAssertFalse(highlightMessage.isEmpty)
        XCTAssertTrue(try repo.annotations().isEmpty)
        XCTAssertTrue(app.isEditingClipBody)
        XCTAssertEqual(app.clipDraftBody, draft)

        let draftBody = "失败后还要保留的批注草稿。"
        let failedAnnotation = app.createAnnotation(anchor: anchor, body: draftBody)
        guard case .failed(let annotationMessage) = failedAnnotation else {
            return XCTFail("写盘失败应返回 failed：\(failedAnnotation)")
        }
        XCTAssertFalse(annotationMessage.isEmpty)
        XCTAssertEqual(app.restoreAnnotationDraft(for: anchor)?.body, draftBody)
        XCTAssertTrue(try repo.annotations().isEmpty)
        XCTAssertTrue(app.isEditingClipBody)
        XCTAssertEqual(app.clipDraftBody, draft)

        // 恢复写入后同文直接重试成功，仍按编辑态最新草稿校验。
        repo.vaultURL = originalVault
        app.repo.vaultURL = originalVault
        guard case .saved(let highlight) = app.createHighlight(anchor: anchor) else {
            return XCTFail("恢复后高亮重试应成功")
        }
        XCTAssertEqual(highlight.annotationAnchor?.location, range.location)
        guard case .saved(let annotation) = app.createAnnotation(anchor: anchor, body: draftBody) else {
            return XCTFail("恢复后批注重试应成功")
        }
        XCTAssertEqual(annotation.annotationAnchor?.location, range.location)
        XCTAssertEqual(annotation.body, draftBody)
        XCTAssertNil(app.restoreAnnotationDraft(for: anchor))
        XCTAssertTrue(app.isEditingClipBody)
        XCTAssertEqual(app.clipDraftBody, draft)
        XCTAssertEqual(try repo.annotations().count, 2)
    }

    // MARK: - 剪藏编辑态：重新关联按草稿校验，重叠选区保留所选处

    func testClipEditRelocateFromSelectionUsesLatestDraftAndKeepsEditingSession() throws {
        let storedBody = "开头。\n\n旧引文。\n\n结尾。"
        let clip = try makeClip(body: storedBody)
        let oldAnchor = try anchor(for: clip, quote: "旧引文")
        let annotation = try repo.createAnnotation(anchor: oldAnchor, body: "失锚待关联。")
        app.loadAll()
        app.select(clip.id)
        app.beginClipBodyEdit()

        let draft = "开头。\n\n改写后的新引文。\n\n草稿独有段落。\n\n结尾。"
        app.clipDraftBody = draft
        XCTAssertEqual(app.annotationPlacement(for: annotation), .pendingRelocation)

        let (window, editor) = makeWindowEditor(text: draft, sourceId: clip.id)
        defer { window.orderOut(nil) }
        let newRange = (draft as NSString).range(of: "改写后的新引文")
        editor.setSelectedRange(newRange)
        let result = app.relocateAnnotationFromSelection(id: annotation.id)
        guard case .saved(let relocated) = result else {
            return XCTFail("编辑态按最新草稿选区应能重新关联：\(result)")
        }
        XCTAssertEqual(relocated.id, annotation.id, "重新关联保留同一 ID")
        XCTAssertEqual(relocated.annotationAnchor?.quote, "改写后的新引文")
        XCTAssertEqual(relocated.annotationAnchor?.location, newRange.location)
        XCTAssertEqual(relocated.body, "失锚待关联。")
        XCTAssertEqual(try repo.note(id: clip.id)?.body, storedBody, "重新关联不改剪藏正文")
        XCTAssertTrue(app.isEditingClipBody)
        XCTAssertEqual(app.clipEditingNoteID, clip.id)
        XCTAssertEqual(app.clipDraftBody, draft)
        XCTAssertEqual(app.annotationPlacement(for: relocated), .located(newRange))

        // 仓库层同样按传入的最新草稿正文复验，不能只靠 UI 前置检查。
        let draftOnlyRange = (draft as NSString).range(of: "草稿独有段落")
        let draftOnlyAnchor = try captureAnchor(
            in: draft, range: draftOnlyRange, sourceId: clip.id, sourceTitle: clip.title
        )
        let before = try XCTUnwrap(try repo.annotation(id: annotation.id)?.annotationAnchor)
        XCTAssertThrowsError(try repo.relocateAnnotation(id: annotation.id, anchor: draftOnlyAnchor)) { error in
            guard case GRDBNoteRepository.AnnotationError.invalidSelection = error else {
                return XCTFail("不传 sourceBody 时应按库里旧正文校验并拒绝：\(error)")
            }
        }
        XCTAssertThrowsError(
            try repo.relocateAnnotation(id: annotation.id, anchor: draftOnlyAnchor, sourceBody: storedBody)
        ) { error in
            guard case GRDBNoteRepository.AnnotationError.invalidSelection = error else {
                return XCTFail("传入旧正文时应拒绝草稿独有选区：\(error)")
            }
        }
        XCTAssertThrowsError(
            try repo.relocateAnnotation(id: annotation.id, anchor: draftOnlyAnchor, sourceBody: "")
        ) { error in
            guard case GRDBNoteRepository.AnnotationError.invalidSelection = error else {
                return XCTFail("传入空草稿时应拒绝：\(error)")
            }
        }
        XCTAssertEqual(try repo.annotation(id: annotation.id)?.annotationAnchor, before, "被拒时锚点不动")

        let saved = try repo.relocateAnnotation(
            id: annotation.id, anchor: draftOnlyAnchor, sourceBody: draft
        )
        XCTAssertEqual(saved.id, annotation.id)
        XCTAssertEqual(saved.body, "失锚待关联。", "重新关联不动批注正文")
        XCTAssertEqual(saved.annotationAnchor?.quote, "草稿独有段落")
        XCTAssertEqual(saved.annotationAnchor?.location, draftOnlyRange.location)
        XCTAssertEqual(try repo.note(id: clip.id)?.body, storedBody, "仓库重新关联也不改剪藏旧正文")
    }

    func testClipEditRelocateKeepsSelectedOverlappingOccurrenceInDraft() throws {
        let storedBody = "开头。\n\n旧引文。\n\n结尾。"
        let clip = try makeClip(body: storedBody)
        let oldAnchor = try anchor(for: clip, quote: "旧引文")
        let annotation = try repo.createAnnotation(anchor: oldAnchor, body: "重叠引文重新关联。")
        app.loadAll()
        app.select(clip.id)
        app.beginClipBodyEdit()

        let draft = "甲甲甲"
        app.clipDraftBody = draft
        let (window, editor) = makeWindowEditor(text: draft, sourceId: clip.id)
        defer { window.orderOut(nil) }
        // 选后两个「甲」：与第一个候选重叠。
        let selectedRange = NSRange(location: 1, length: 2)
        editor.setSelectedRange(selectedRange)

        let result = app.relocateAnnotationFromSelection(id: annotation.id)
        guard case .saved(let relocated) = result else {
            return XCTFail("重叠引文应能按选区重新关联：\(result)")
        }
        XCTAssertEqual(relocated.id, annotation.id)
        XCTAssertEqual(relocated.annotationAnchor?.quote, "甲甲")
        XCTAssertEqual(relocated.annotationAnchor?.prefix, "甲")
        XCTAssertEqual(relocated.annotationAnchor?.location, 1)
        XCTAssertEqual(relocated.annotationAnchor?.length, 2)
        XCTAssertEqual(app.annotationPlacement(for: relocated), .located(selectedRange))
        XCTAssertTrue(app.isEditingClipBody)
        XCTAssertEqual(app.clipDraftBody, draft)
    }

    // MARK: - 剪藏编辑完成：异步本地化后刷新、不跨笔记

    func testClipEndEditAsyncLocalizationRefreshesAnnotationsWithoutTouchingOtherClip() async throws {
        let imageURL = "https://example.com/very-long-image-name-for-issue-121-anchorfix-refresh-test.png"
        let fetcher = AnchorFixGatedFetcher()
        app.clipImageFetcher = fetcher

        let bodyA = "![图](\(imageURL))\n\n图片后的引文。\n\n尾段。"
        let clipA = try makeClip(title: "异步本地化剪藏A", body: bodyA)
        let bodyB = "B 原来的正文。\n\nB 引文。\n\nB 尾段。"
        let clipB = try makeClip(title: "异步本地化剪藏B", body: bodyB)
        app.loadAll()
        app.select(clipA.id)
        app.beginClipBodyEdit()

        let draftA = "![图](\(imageURL))\n\n前置插入。\n\n图片后的引文。\n\n尾段。"
        app.clipDraftBody = draftA
        let quoteRange = (draftA as NSString).range(of: "图片后的引文")
        let anchorA = try captureAnchor(
            in: draftA, range: quoteRange, sourceId: clipA.id, sourceTitle: clipA.title
        )
        guard case .saved(let annotation) = app.createAnnotation(anchor: anchorA, body: "本地化完成后要刷新定位。") else {
            return XCTFail("编辑态应能保存批注")
        }
        XCTAssertEqual(app.annotationPlacement(for: annotation), .located(quoteRange))
        XCTAssertTrue(app.isEditingClipBody)

        app.endClipBodyEdit()
        XCTAssertFalse(app.isEditingClipBody)
        await fetcher.waitUntilEntered()

        // 本地化还在路上：切到另一篇剪藏并开始编辑，A 的完成结果不能碰 B 的草稿/当前正文。
        app.select(clipB.id)
        app.beginClipBodyEdit()
        let draftB = "B 正在编辑的新草稿。\n\nB 引文。"
        app.clipDraftBody = draftB
        XCTAssertEqual(app.current?.id, clipB.id)
        XCTAssertEqual(app.clipEditingNoteID, clipB.id)

        fetcher.release()
        await waitUntil("A 的本地化正文落库") {
            guard let stored = try? self.repo.clip(id: clipA.id) else { return false }
            return stored.body.contains("attachments/\(clipA.id)/")
        }
        // 让 updateClipBody 在 MainActor 上把后续刷新走完。
        try? await Task.sleep(nanoseconds: 80_000_000)

        let storedA = try XCTUnwrap(try repo.clip(id: clipA.id)?.body)
        XCTAssertTrue(storedA.contains("attachments/\(clipA.id)/"), storedA)
        let refreshedRange = (storedA as NSString).range(of: "图片后的引文")
        XCTAssertNotEqual(refreshedRange.location, quoteRange.location, "夹具：本地化改写路径长度后偏移应变化")
        XCTAssertEqual(
            app.annotationPlacement(for: annotation), .located(refreshedRange),
            "编辑完成异步本地化后要刷新批注定位"
        )
        XCTAssertEqual(app.annotationSourceBody(forSource: clipA.id), storedA)

        // 不跨笔记：B 的当前笔记、编辑会话、草稿与落库正文都原样保留。
        XCTAssertEqual(app.current?.id, clipB.id)
        XCTAssertEqual(app.clipEditingNoteID, clipB.id)
        XCTAssertEqual(app.clipDraftBody, draftB)
        XCTAssertEqual(try repo.clip(id: clipB.id)?.body, bodyB)
    }

    // MARK: - 剪藏异步保存生命周期：重开继承、乱序意图、删除迟到回调、失败可恢复

    private func storedClipBody(_ id: String) -> String? {
        (try? repo.clip(id: id))?.body
    }

    private func clipEditorParent(
        app: AppState,
        text: String,
        revision: Int,
        onChange: @escaping (String) -> Void
    ) -> NoteEditorView {
        NoteEditorView(
            initialText: text,
            text: text,
            textRevision: revision,
            liveText: { app.isEditingClipBody ? app.clipDraftBody : (app.current?.body ?? text) },
            resolvedKeys: [],
            mentions: [],
            appearance: AppearanceSettings(),
            editable: true,
            rendersWikiLinks: false,
            onChange: onChange,
            completionProvider: { _, _ in [] },
            onRequestNewNote: nil,
            onOpenLink: { _ in }
        )
    }

    private func makeClipEditor(
        app: AppState,
        onChange: @escaping (String) -> Void
    ) -> (window: NSWindow, textView: EditorTextView, coordinator: NoteEditorView.Coordinator) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 360),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 520, height: 360))
        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = false
        textView.frame = NSRect(x: 0, y: 0, width: 520, height: 360)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 28, height: 24)
        scrollView.documentView = textView
        window.contentView = scrollView
        let text = app.clipDraftBody
        textView.string = text
        let parent = clipEditorParent(
            app: app,
            text: text,
            revision: Int(truncatingIfNeeded: app.current?.updatedAt ?? 0),
            onChange: onChange
        )
        let coordinator = parent.makeCoordinator()
        coordinator.wire(textView: textView)
        coordinator.attach(textView: textView, scrollView: scrollView)
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        coordinator.restyle(force: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)
        textView.layoutSubtreeIfNeeded()
        addTeardownBlock { [weak coordinator] in
            coordinator?.teardown()
            window.orderOut(nil)
        }
        return (window: window, textView: textView, coordinator: coordinator)
    }

    /// 同一篇在「完成编辑」等待图片期间重开：继承最新待保存草稿；
    /// 旧请求返回时不能覆盖新键入，也不能让编辑器走外部替换清掉撤销栈。
    func testClipReopenDuringLocalizationInheritsPendingDraftAndKeepsNewEditsAndUndo() async throws {
        let imageURL = "https://example.com/issue-121-reopen-very-long-image-name-for-pending-draft.png"
        let fetcher = AnchorFixGatedFetcher()
        app.clipImageFetcher = fetcher

        let originalBody = "开头段。\n\n图片后的引文。\n\n尾段。"
        let clip = try makeClip(title: "重入剪藏", body: originalBody)
        app.loadAll()
        app.select(clip.id)
        app.beginClipBodyEdit()

        let pendingDraft = "![图](\(imageURL))\n\n前置插入。\n\n图片后的引文。\n\n尾段。"
        app.clipDraftBody = pendingDraft
        let pendingQuoteRange = (pendingDraft as NSString).range(of: "图片后的引文")
        let anchor = try captureAnchor(
            in: pendingDraft,
            range: pendingQuoteRange,
            sourceId: clip.id,
            sourceTitle: clip.title
        )
        guard case .saved(let annotation) = app.createAnnotation(anchor: anchor, body: "批注要跟最新草稿定位。") else {
            return XCTFail("编辑态应能保存批注")
        }
        XCTAssertEqual(app.annotationPlacement(for: annotation), .located(pendingQuoteRange))

        app.endClipBodyEdit()
        XCTAssertFalse(app.isEditingClipBody)
        await fetcher.waitUntilEntered()

        // 同一篇在旧保存还卡在图片本地化时重开编辑：拿到的是待保存草稿，不是库里的旧正文。
        app.beginClipBodyEdit()
        XCTAssertTrue(app.isEditingClipBody)
        XCTAssertEqual(app.clipEditingNoteID, clip.id)
        XCTAssertEqual(app.clipDraftBody, pendingDraft, "同篇重开要继承最新待保存内容")

        // 真编辑器里继续键入：草稿与撤销栈都要留下来。
        let editor = makeClipEditor(app: app, onChange: { self.app.clipDraftBody = $0 })
        editor.textView.setSelectedRange(NSRange(location: 0, length: 0))
        editor.textView.insertText("新字", replacementRange: editor.textView.selectedRange())
        let typedDraft = "新字" + pendingDraft
        XCTAssertEqual(app.clipDraftBody, typedDraft)
        XCTAssertTrue(editor.coordinator.canUndo, "键入后应有可撤销步骤")
        let typedQuoteRange = (typedDraft as NSString).range(of: "图片后的引文")
        XCTAssertNotEqual(typedQuoteRange.location, pendingQuoteRange.location, "夹具：新键入让引文偏移后移")
        XCTAssertEqual(app.annotationPlacement(for: annotation), .located(typedQuoteRange))

        fetcher.release()
        await waitUntil("旧保存本地化落库") {
            guard let stored = self.storedClipBody(clip.id) else { return false }
            return stored.contains("attachments/\(clip.id)/")
        }
        try? await Task.sleep(nanoseconds: 80_000_000)

        // 旧请求回来：新键入的草稿与编辑器正文都不许被覆盖，撤销栈也不许被清。
        XCTAssertEqual(app.clipDraftBody, typedDraft, "旧保存返回不能覆盖重开后的新编辑")
        XCTAssertTrue(app.isEditingClipBody)
        XCTAssertEqual(app.clipEditingNoteID, clip.id)
        XCTAssertEqual(app.annotationPlacement(for: annotation), .located(typedQuoteRange))

        let currentNote = try XCTUnwrap(app.current)
        let updatedParent = clipEditorParent(
            app: app,
            text: app.clipDraftBody,
            revision: Int(truncatingIfNeeded: currentNote.updatedAt),
            onChange: { self.app.clipDraftBody = $0 }
        )
        editor.coordinator.parent = updatedParent
        editor.coordinator.syncEditorState()
        XCTAssertEqual(editor.textView.string, typedDraft, "旧请求返回不能把编辑器正文换成旧快照")
        XCTAssertTrue(editor.coordinator.canUndo, "旧请求返回不能清空撤销栈")
    }

    /// 两次保存乱序（旧保存卡住、新意图先落库）：用户把草稿改回库里原文，也要顶掉旧保存。
    func testClipOverlappingSavesLatestIntentWinsWhenRevertedToStoredBody() async throws {
        let imageURL = "https://example.com/issue-121-revert-very-long-image-name-for-overlap.png"
        let fetcher = AnchorFixGatedFetcher()
        app.clipImageFetcher = fetcher

        let originalBody = "原文第一段。\n\n原文引文。\n\n原文尾段。"
        let clip = try makeClip(title: "改回原文剪藏", body: originalBody)
        app.loadAll()
        app.select(clip.id)
        app.beginClipBodyEdit()
        app.clipDraftBody = "![图](\(imageURL))\n\n改过的正文。"
        app.endClipBodyEdit()
        await fetcher.waitUntilEntered()

        // 重开后改回库里原文：虽然与库里旧正文相同，仍是更新的保存意图。
        app.beginClipBodyEdit()
        app.clipDraftBody = originalBody
        app.endClipBodyEdit()
        try? await Task.sleep(nanoseconds: 100_000_000)

        fetcher.release()
        try? await Task.sleep(nanoseconds: 300_000_000)

        XCTAssertEqual(storedClipBody(clip.id), originalBody, "迟到的旧保存不能盖掉改回原文的意图")
        XCTAssertEqual(app.current?.body, originalBody)
        XCTAssertFalse(app.isEditingClipBody)
    }

    /// 两次保存乱序：用户把草稿清成空串，最新的空串意图必须赢过卡住的旧保存。
    func testClipOverlappingSavesLatestEmptyIntentWinsOverOlderStuckSave() async throws {
        let imageURL = "https://example.com/issue-121-empty-very-long-image-name-for-overlap.png"
        let fetcher = AnchorFixGatedFetcher()
        app.clipImageFetcher = fetcher

        let originalBody = "原文第一段。\n\n原文引文。\n\n原文尾段。"
        let clip = try makeClip(title: "清空草稿剪藏", body: originalBody)
        app.loadAll()
        app.select(clip.id)
        app.beginClipBodyEdit()
        app.clipDraftBody = "![图](\(imageURL))\n\n改过的正文。"
        app.endClipBodyEdit()
        await fetcher.waitUntilEntered()

        app.beginClipBodyEdit()
        app.clipDraftBody = ""
        app.endClipBodyEdit()
        await waitUntil("空串意图先落库") { self.storedClipBody(clip.id) == "" }

        fetcher.release()
        try? await Task.sleep(nanoseconds: 300_000_000)

        XCTAssertEqual(storedClipBody(clip.id), "", "迟到的旧保存不能盖掉空串意图")
        XCTAssertEqual(app.current?.body, "")
        XCTAssertFalse(app.isEditingClipBody)
    }

    /// 删除最后一篇剪藏时：清掉编辑会话与在途保存；批注显示原文已删除；
    /// 迟到回调不许复活/覆盖，也不报过期的保存失败。
    func testClipDeleteLastWhileEditingAndInFlightSaveClearsSessionAndAnnotationsSeeSourceDeleted() async throws {
        let imageURL = "https://example.com/issue-121-delete-very-long-image-name-for-late-result.png"
        let fetcher = AnchorFixGatedFetcher()
        app.clipImageFetcher = fetcher

        let body = "开头。\n\n删除测试引文。\n\n尾段。"
        let clip = try makeClip(title: "将被删除的剪藏", body: body)
        let oldAnchor = try anchor(for: clip, quote: "删除测试引文")
        let annotation = try repo.createAnnotation(anchor: oldAnchor, body: "原文删除后仍保留的批注。")
        app.loadAll()
        app.select(clip.id)
        XCTAssertEqual(app.annotationPlacement(for: annotation), .located(try XCTUnwrap(oldAnchor.resolvedRange(in: body))))

        app.beginClipBodyEdit()
        app.clipDraftBody = "![图](\(imageURL))\n\n删除测试引文。\n\n尾段。"
        app.endClipBodyEdit()
        await fetcher.waitUntilEntered()

        // 旧保存还在等图片时重开编辑并改动草稿，然后删掉最后一篇剪藏。
        app.beginClipBodyEdit()
        app.clipDraftBody = "删除前刚改的草稿。\n\n删除测试引文。\n\n尾段。"
        XCTAssertTrue(app.isEditingClipBody)
        app.deleteClip(id: clip.id)

        XCTAssertNil(try repo.clip(id: clip.id), "剪藏确实删掉")
        XCTAssertNil(app.current)
        XCTAssertFalse(app.isEditingClipBody, "删掉最后一篇要清掉编辑会话")
        XCTAssertNil(app.clipEditingNoteID)
        XCTAssertEqual(app.annotationPlacement(for: annotation), .sourceDeleted, "批注要显示原文已删除")
        XCTAssertNil(app.annotationSourceBody(forSource: clip.id))
        XCTAssertEqual(app.annotationDeletedCount, 1)

        // 迟到回调回来：不能复活、不能覆盖、不能把批注算回有原文。
        app.clearStatus()
        fetcher.release()
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertNil(try repo.clip(id: clip.id))
        XCTAssertNil(app.current)
        XCTAssertFalse(app.isEditingClipBody)
        XCTAssertEqual(app.annotationPlacement(for: annotation), .sourceDeleted)
        XCTAssertEqual(app.annotationDeletedCount, 1)
        let status = app.statusMessage ?? ""
        XCTAssertFalse(status.contains("保存正文失败"), "删除后的迟到回调不该报保存失败：\(status)")
    }

    /// 写盘失败：保留本次输入可重开恢复并同文重试；切到别篇不串写、别篇保存不碰这篇。
    func testClipWriteFailureKeepsRecoverableDraftForRetryWithoutCrossClipWrites() async throws {
        let bodyA = "A 原文。\n\nA 尾段。"
        let bodyB = "B 原文。\n\nB 尾段。"
        let clipA = try makeClip(title: "失败剪藏A", body: bodyA)
        let clipB = try makeClip(title: "剪藏B", body: bodyB)
        app.loadAll()
        app.select(clipA.id)
        app.beginClipBodyEdit()
        let recovered = "失败前输入的新正文。\n\nA 尾段。"
        app.clipDraftBody = recovered

        let blocker = vault.url.appendingPathComponent("blocked-clip-vault")
        try Data("x".utf8).write(to: blocker)
        let originalVault = repo.vaultURL
        repo.vaultURL = blocker
        app.repo.vaultURL = blocker
        defer {
            repo.vaultURL = originalVault
            app.repo.vaultURL = originalVault
        }

        app.endClipBodyEdit()
        await waitUntil("写盘失败提示") {
            self.app.statusMessage?.contains("保存正文失败") ?? false
        }
        XCTAssertEqual(storedClipBody(clipA.id), bodyA, "写盘失败不改库里正文")
        XCTAssertEqual(app.current?.body, bodyA)
        XCTAssertFalse(app.isEditingClipBody)

        // 切到另一篇：A 的失败草稿不能串到 B，B 正常保存。
        repo.vaultURL = originalVault
        app.repo.vaultURL = originalVault
        app.select(clipB.id)
        app.beginClipBodyEdit()
        XCTAssertEqual(app.clipEditingNoteID, clipB.id)
        XCTAssertEqual(app.clipDraftBody, bodyB, "别篇失败草稿不能串到 B")
        let draftB = "B 新正文。\n\nB 尾段。"
        app.clipDraftBody = draftB
        app.endClipBodyEdit()
        await waitUntil("B 落库") { self.storedClipBody(clipB.id) == draftB }
        XCTAssertEqual(storedClipBody(clipA.id), bodyA, "B 的保存不能碰 A")

        // 回到 A 重开编辑：恢复失败那次输入，同文直接重试成功。
        app.select(clipA.id)
        app.beginClipBodyEdit()
        XCTAssertEqual(app.clipEditingNoteID, clipA.id)
        XCTAssertEqual(app.clipDraftBody, recovered, "写盘失败要保留本次会话的可恢复输入")
        app.endClipBodyEdit()
        await waitUntil("A 重试落库") { self.storedClipBody(clipA.id) == recovered }
        XCTAssertEqual(app.current?.body, recovered)
        XCTAssertEqual(app.current?.id, clipA.id)
        XCTAssertEqual(storedClipBody(clipB.id), draftB)
    }

    // MARK: - 周期性重复引文：写入前提示扩大选区，不建看不见的高亮，保留批注草稿

    func testPeriodicRepeatedQuoteRejectsBeforeWriteAndKeepsAnnotationDraft() throws {
        let body = String(repeating: "- [ ] 待整理\n", count: 40)
        let source = try makeSource("周期性重复原文", body: body)
        app.loadAll()
        app.select(source.id)

        let lineRange = occurrenceRange(of: "- [ ] 待整理\n", in: body, index: 20)
        XCTAssertNotEqual(lineRange.location, NSNotFound)
        let quoteRange = NSRange(location: lineRange.location + 6, length: 3)
        XCTAssertEqual((body as NSString).substring(with: quoteRange), "待整理")
        let periodicAnchor = try captureAnchor(
            in: body, range: quoteRange, sourceId: source.id, sourceTitle: source.title
        )
        XCTAssertNil(periodicAnchor.resolvedRange(in: body), "夹具：周期性重复引文上下文并列，无法唯一确定")

        let highlight = app.createHighlight(anchor: periodicAnchor)
        guard case .rejected(let highlightMessage) = highlight else {
            return XCTFail("无法区分的重复引文不能先写入高亮：\(highlight)")
        }
        XCTAssertTrue(highlightMessage.contains("多选") || highlightMessage.contains("上下文"), highlightMessage)
        XCTAssertTrue(highlightMessage.contains("多处") || highlightMessage.contains("唯一"), highlightMessage)
        XCTAssertTrue(try repo.annotations().isEmpty, "不能新增看不见的高亮")
        XCTAssertEqual(app.annotationPendingCount, 0)
        XCTAssertTrue(app.annotationPendingIds.isEmpty)

        let draftBody = "周期性引文批注草稿要保留。"
        let annotation = app.createAnnotation(anchor: periodicAnchor, body: draftBody)
        guard case .rejected(let annotationMessage) = annotation else {
            return XCTFail("无法区分的重复引文不能写批注记录：\(annotation)")
        }
        XCTAssertTrue(annotationMessage.contains("多选") || annotationMessage.contains("上下文"), annotationMessage)
        XCTAssertTrue(annotationMessage.contains("草稿"), annotationMessage)
        XCTAssertTrue(try repo.annotations().isEmpty)
        XCTAssertEqual(app.restoreAnnotationDraft(for: periodicAnchor)?.body, draftBody)
        XCTAssertEqual(app.annotationPendingCount, 0)
        XCTAssertNil(app.annotationJump)
    }

    // MARK: - 重复高亮幂等、清楚提示、旧提交标记验证

    func testRepeatedHighlightIsIdempotentNotifiesAndIgnoresStaleSubmissionMarkers() throws {
        let body = "第一段。\n\n要重复高亮的引文。\n\n第二段。\n\n另一处引文。\n\n第三段。\n\n第三处引文。\n\n尾段。"
        let source = try makeSource("重复高亮原文", body: body)
        let anchorA = try anchor(for: source, quote: "要重复高亮的引文")
        let anchorB = try anchor(for: source, quote: "另一处引文")
        let anchorC = try anchor(for: source, quote: "第三处引文")
        app.loadAll()
        app.select(source.id)

        guard case .saved(let first) = app.createHighlight(anchor: anchorA) else {
            return XCTFail("首次高亮应保存")
        }
        app.clearStatus()
        let repeated = app.createHighlight(anchor: anchorA)
        guard case .saved(let again) = repeated else {
            return XCTFail("相同高亮连续点击仍应幂等成功：\(repeated)")
        }
        XCTAssertEqual(again.id, first.id)
        XCTAssertEqual(try repo.annotations().count, 1)
        let notice = try XCTUnwrap(app.statusMessage, "重复高亮要给提示")
        XCTAssertTrue(notice.contains("已经") || notice.contains("已有"), notice)
        XCTAssertTrue(notice.contains("高亮"), notice)

        // 旧提交标记指向已被重新关联到别处的记录：不能误报成原选区高亮成功。
        _ = try repo.relocateAnnotation(id: first.id, anchor: anchorB)
        app.loadAll()
        app.select(source.id)
        app.clearStatus()
        let afterRelocated = app.createHighlight(anchor: anchorA)
        guard case .saved(let movedHighlight) = afterRelocated else {
            return XCTFail("旧标记失效后原选区应新建高亮：\(afterRelocated)")
        }
        XCTAssertNotEqual(movedHighlight.id, first.id, "不能把已挪到别处的记录当作原选区的高亮")
        XCTAssertEqual(movedHighlight.annotationAnchor?.quote, "要重复高亮的引文")
        XCTAssertEqual(try repo.annotation(id: first.id)?.annotationAnchor?.quote, "另一处引文", "旧记录锚点不动")
        XCTAssertEqual(try repo.annotations().count, 2)
        XCTAssertTrue(app.statusMessage?.contains("高亮") ?? false, app.statusMessage ?? "nil")

        // 旧标记指向已补写成正式批注的记录（不再是纯高亮）：同样不能当作重复高亮。
        guard case .saved = app.saveAnnotationBody(
            id: movedHighlight.id, body: "补写成正式批注。", expectedBaseBody: ""
        ) else {
            return XCTFail("高亮补写应成功")
        }
        XCTAssertFalse(try XCTUnwrap(try repo.annotation(id: movedHighlight.id)).isPureHighlight)
        app.clearStatus()
        let afterFilled = app.createHighlight(anchor: anchorA)
        guard case .saved(let freshHighlight) = afterFilled else {
            return XCTFail("旧标记指向非纯高亮记录时应新建纯高亮：\(afterFilled)")
        }
        XCTAssertNotEqual(freshHighlight.id, movedHighlight.id)
        XCTAssertTrue(freshHighlight.isPureHighlight)
        XCTAssertEqual(try repo.annotation(id: movedHighlight.id)?.body, "补写成正式批注。")

        // 批注的旧提交标记同理：记录重新关联后不能把原选区提交误报成已保存那条。
        guard case .saved(let firstAnnotation) = app.createAnnotation(
            anchor: anchorC, body: "批注旧正文。"
        ) else {
            return XCTFail("首次批注应保存")
        }
        _ = try repo.relocateAnnotation(id: firstAnnotation.id, anchor: anchorB)
        app.loadAll()
        app.select(source.id)
        let resubmitted = app.createAnnotation(anchor: anchorC, body: "批注旧正文。")
        guard case .saved(let secondAnnotation) = resubmitted else {
            return XCTFail("旧批注标记失效后原选区应新建批注：\(resubmitted)")
        }
        XCTAssertNotEqual(secondAnnotation.id, firstAnnotation.id)
        XCTAssertEqual(secondAnnotation.annotationAnchor?.quote, "第三处引文")
        XCTAssertEqual(try repo.annotation(id: firstAnnotation.id)?.annotationAnchor?.quote, "另一处引文")
    }

    // MARK: - 候选评分：组合字符边界与长文性能

    func testCandidateScoringStaysGraphemeAlignedAtBoundedContextEdge() throws {
        // 每个组合字符 3 个 UTF-16 单元：11 个组合字符 = 33 个单元，超过 contextLength。
        // 限上下文时若硬按 32 个 UTF-16 单元截断，会从第一个组合字符中间开始，得分被削成 10。
        let composed = "e\u{301}\u{327}"
        let prefix = String(repeating: composed, count: 11)
        XCTAssertEqual((prefix as NSString).length, 33)
        let firstLocation = (prefix as NSString).length
        let body = prefix + "QQ" + "分隔" + "a" + String(repeating: composed, count: 10) + "QQ"
        let firstRange = NSRange(location: firstLocation, length: 2)
        let secondRange = (body as NSString).range(of: "QQ", options: .backwards)
        XCTAssertNotEqual(firstRange.location, secondRange.location)

        let anchor = AnnotationAnchor(
            sourceId: "s",
            sourceTitle: "来源",
            quote: "QQ",
            prefix: prefix,
            suffix: "",
            location: firstRange.location,
            length: 2
        )
        let candidates = anchor.candidates(in: body)
        XCTAssertEqual(candidates.map(\.range), [firstRange, secondRange])
        XCTAssertEqual(
            candidates.map(\.contextScore), [11, 10],
            "上下文评分按组合字符边界对齐，组合字符不能被劈成两半"
        )
        XCTAssertEqual(anchor.resolvedRange(in: body), firstRange)
    }

    func testCandidateScoringLongTextStaysWithinBudget() throws {
        // 每行都含一次引文且行号不同：4000 个候选。旧实现逐个拷贝整篇前缀/后缀并 Array 化，
        // 时间复杂度随全文长度×候选数增长；新实现只比对锚点记录的有限上下文。
        let lineCount = 4_000
        let lines = (0..<lineCount).map { "第\($0)行 关键词 的说明。" }
        let body = lines.joined(separator: "\n")
        let source = try makeSource("长文候选评分原文", body: body)
        let targetLine = lineCount / 2
        let targetLineText = lines[targetLine]
        let lineRange = (body as NSString).range(of: targetLineText)
        XCTAssertNotEqual(lineRange.location, NSNotFound)
        let quoteOffset = (targetLineText as NSString).range(of: "关键词").location
        let quoteRange = NSRange(location: lineRange.location + quoteOffset, length: 3)
        let anchor = try captureAnchor(
            in: body, range: quoteRange, sourceId: source.id, sourceTitle: source.title
        )

        let start = CFAbsoluteTimeGetCurrent()
        let resolved = anchor.resolvedRange(in: body)
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        XCTAssertEqual(resolved, quoteRange, "长文里应按上下文定位回原处")
        XCTAssertLessThan(
            elapsed, 0.5,
            String(format: "候选评分不能在 4000 个候选上拷贝全文（耗时 %.3fs）", elapsed)
        )
    }
}

/// 受闸的假图片抓取器：用来把「完成编辑」后的异步本地化停在半路，验证刷新与不跨笔记。
private final class AnchorFixGatedFetcher: ClipImageFetching, @unchecked Sendable {
    private let lock = NSLock()
    private var enteredWaiters: [CheckedContinuation<Void, Never>] = []
    private var releaseWaiters: [CheckedContinuation<Void, Never>] = []
    private var didEnter = false
    private var didRelease = false

    func fetchImage(from url: URL, maxBytes: Int) async -> ClipImageResponse {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            didEnter = true
            let waiters = enteredWaiters
            enteredWaiters.removeAll()
            if didRelease {
                lock.unlock()
                continuation.resume()
            } else {
                releaseWaiters.append(continuation)
                lock.unlock()
            }
            for waiter in waiters { waiter.resume() }
        }
        return .image(data: Data([0x89, 0x50, 0x4E, 0x47]), contentType: "image/png")
    }

    func waitUntilEntered() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            if didEnter {
                lock.unlock()
                continuation.resume()
            } else {
                enteredWaiters.append(continuation)
                lock.unlock()
            }
        }
    }

    func release() {
        lock.lock()
        didRelease = true
        let waiters = releaseWaiters
        releaseWaiters.removeAll()
        lock.unlock()
        for waiter in waiters { waiter.resume() }
    }
}
