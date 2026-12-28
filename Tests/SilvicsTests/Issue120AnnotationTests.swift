import XCTest
@testable import Silvics

/// issue #120 阶段 A：批注的核心数据层（类型描述符、锚点、自动标题、搜索、同步、转换）。
///
/// 用例编号对应 issue 里的 AN01–AN14。UI（高亮、页签、模块导航）不在本文件范围。
final class Issue120AnnotationTests: XCTestCase {

    private var vault: TempVault!
    private var db: AppDatabase!
    private var repo: GRDBNoteRepository!

    override func setUpWithError() throws {
        vault = TempVault("annotation")
        db = try AppDatabase.makeInMemory()
        repo = vault.repo(db)
    }

    override func tearDown() {
        repo = nil
        db = nil
        vault = nil
    }

    // MARK: - 工具

    private func makeSource(body: String, title: String = "被批注的原文笔记") throws -> Note {
        var note = Note.draft(title: title)
        note.body = body
        return try repo.save(note)
    }

    /// 按引文第一次出现（`backwards: true` 取最后一次）采出锚点。
    private func anchor(
        for source: Note,
        quote: String,
        backwards: Bool = false
    ) throws -> AnnotationAnchor {
        let ns = source.body as NSString
        let range = ns.range(of: quote, options: backwards ? .backwards : [])
        XCTAssertNotEqual(range.location, NSNotFound, "原文里找不到引文：\(quote)")
        return try XCTUnwrap(AnnotationAnchor.capture(
            in: source.body, range: range, sourceId: source.id, sourceTitle: source.title
        ))
    }

    private func annotationFileURL(_ id: String) -> URL {
        vault.url
            .appendingPathComponent(VaultFormat.noteDir(for: NoteTypes.annotationID), isDirectory: true)
            .appendingPathComponent(VaultFormat.fileName(for: id))
    }

    private func noteFileURL(_ id: String) -> URL {
        vault.url
            .appendingPathComponent(VaultFormat.notesDir, isDirectory: true)
            .appendingPathComponent(VaultFormat.fileName(for: id))
    }

    // MARK: - 描述符

    func testAN01AnnotationDescriptorFlags() {
        let annotation = NoteTypes.descriptor(for: NoteTypes.annotationID)
        XCTAssertEqual(annotation.id, "annotation")
        XCTAssertEqual(annotation.fileDir, "annotations")
        XCTAssertEqual(annotation.metaNamespace, "annotation")
        XCTAssertEqual(annotation.metaFields, [
            AnnotationFields.sourceId,
            AnnotationFields.sourceTitle,
            AnnotationFields.quote,
            AnnotationFields.prefix,
            AnnotationFields.suffix,
            AnnotationFields.location,
            AnnotationFields.length,
        ])
        XCTAssertTrue(annotation.titleEditable)
        XCTAssertFalse(annotation.validatesTitle)
        XCTAssertTrue(annotation.linkable)
        XCTAssertTrue(annotation.emitsLinks)
        XCTAssertFalse(annotation.isMentionTarget)
        XCTAssertFalse(annotation.inMainList)
        XCTAssertTrue(annotation.inQuickOpen)
        XCTAssertFalse(annotation.countsAsOrphan)
        XCTAssertFalse(annotation.scanMentions)
        XCTAssertTrue(annotation.tagsInBody)
        XCTAssertEqual(NoteTypes.all[NoteTypes.annotationID], annotation, "要注册进注册表")

        // vault 路径与旧版本兼容的目录口径
        XCTAssertEqual(VaultFormat.noteDir(for: NoteTypes.annotationID), "annotations")
        XCTAssertTrue(VaultFormat.noteDirs.contains("annotations"))
        XCTAssertTrue(VaultFormat.isNotePath("annotations/n1.md"))
        XCTAssertFalse(repo.mainListTypes.contains(NoteTypes.annotationID))
    }

    // MARK: - AN01 创建与落盘

    func testAN01CreateAnnotationWritesFileAndAnchorResolves() throws {
        let source = try makeSource(body: "第一段内容。\n\n锚点以引文为主。\n\n最后一段。")
        let picked = try anchor(for: source, quote: "锚点以引文为主")
        let annotation = try repo.createAnnotation(anchor: picked, body: "引文优先，位置只作提示。")

        XCTAssertEqual(annotation.type, NoteTypes.annotationID)
        XCTAssertEqual(annotation.title, "引文优先，位置只作提示")
        XCTAssertEqual(annotation.annotationAnchor, picked)

        // 落 annotations/<id>.md，不在 notes/
        let url = annotationFileURL(annotation.id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "批注要落在 annotations/ 目录")
        XCTAssertFalse(FileManager.default.fileExists(atPath: noteFileURL(annotation.id).path))
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("\ntype: annotation"), text)
        XCTAssertTrue(text.contains("\nannotation:\n"), text)
        XCTAssertTrue(text.contains("  quote: 锚点以引文为主"), text)
        XCTAssertTrue(text.contains("  sourceId: \(source.id)"), text)
        XCTAssertTrue(text.contains("  sourceTitle: \(source.title)"), text)

        // 原文一个字节没动
        XCTAssertEqual(try repo.note(id: source.id)?.body, source.body)

        // 锚点定位回原文（阶段 B 的高亮读它）
        let range = try XCTUnwrap(annotation.annotationAnchor?.resolvedRange(in: source.body))
        XCTAssertEqual((source.body as NSString).substring(with: range), "锚点以引文为主")

        // 按原文列出、查来源
        XCTAssertEqual(try repo.annotations(forSource: source.id).map(\.id), [annotation.id])
        XCTAssertEqual(try repo.annotationSource(id: annotation.id)?.id, source.id)
        XCTAssertEqual(try repo.annotation(id: annotation.id)?.id, annotation.id)
        XCTAssertEqual(try repo.annotations().map(\.id), [annotation.id])
    }

    func testAnnotationMetaRoundTripsThroughFile() throws {
        let body = "开头一段。\n\n关键：要保留 原样 # 井号\n第二行\n\n尾段。"
        let source = try makeSource(body: body)
        let picked = try anchor(for: source, quote: "关键：要保留 原样 # 井号\n第二行")
        let annotation = try repo.createAnnotation(anchor: picked, body: "带特殊字符的批注。")

        let url = annotationFileURL(annotation.id)
        let text = try String(contentsOf: url, encoding: .utf8)
        let decoded = try VaultFormat.decode(text)
        XCTAssertEqual(decoded.type, NoteTypes.annotationID)
        XCTAssertEqual(decoded.meta, picked.metaFields)
        XCTAssertEqual(VaultFormat.encode(decoded), text, "读→写必须字节一致")

        let reloaded = try XCTUnwrap(try repo.annotation(id: annotation.id))
        XCTAssertEqual(reloaded.metaFields, picked.metaFields)
        XCTAssertEqual(reloaded.annotationAnchor, picked)
        XCTAssertEqual(reloaded.annotationAnchor?.prefix, picked.prefix)
        XCTAssertEqual(reloaded.annotationAnchor?.suffix, picked.suffix)
        XCTAssertEqual(reloaded.annotationAnchor?.location, picked.location)
        XCTAssertEqual(reloaded.annotationAnchor?.length, picked.length)
    }

    func testAnnotationsForSourceSortedByLocation() throws {
        let source = try makeSource(body: "第一段。\n\n第二段。\n\n第三段。")
        let first = try repo.createAnnotation(anchor: try anchor(for: source, quote: "第一段"), body: "先写第一条批注。")
        let second = try repo.createAnnotation(anchor: try anchor(for: source, quote: "第二段"), body: "再写第二条批注。")
        let third = try repo.createAnnotation(anchor: try anchor(for: source, quote: "第三段"), body: "最后写第三条批注。")
        // 另一篇原文的批注不能混进来
        let other = try makeSource(body: "别处的原文段落。", title: "另一篇原文笔记")
        _ = try repo.createAnnotation(anchor: try anchor(for: other, quote: "别处"), body: "别处的一条批注。")

        XCTAssertEqual(
            try repo.annotations(forSource: source.id).map(\.id),
            [first.id, second.id, third.id],
            "按原文位置排序，与创建顺序无关"
        )
    }

    func testDeleteAnnotationRemovesRowAndVaultFile() throws {
        let source = try makeSource(body: "第一段。\n\n要删的批注引文。")
        let annotation = try repo.createAnnotation(
            anchor: try anchor(for: source, quote: "要删的批注引文"),
            body: "这条批注会被删掉。"
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: annotationFileURL(annotation.id).path))

        try repo.deleteAnnotation(id: annotation.id)
        XCTAssertNil(try repo.note(id: annotation.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: annotationFileURL(annotation.id).path))
        XCTAssertTrue(try repo.annotations(forSource: source.id).isEmpty)
        XCTAssertNotNil(try repo.note(id: source.id), "删批注不能动原文")

        XCTAssertThrowsError(try repo.deleteAnnotation(id: source.id)) { error in
            XCTAssertEqual(error as? GRDBNoteRepository.AnnotationError, .notAnnotation(source.id))
        }
        XCTAssertThrowsError(try repo.deleteAnnotation(id: "missing")) { error in
            XCTAssertEqual(error as? GRDBNoteRepository.AnnotationError, .notFound("missing"))
        }
    }

    // MARK: - 自动标题

    func testAnnotationTitleFromFirstSentenceStaysStableAfterEdit() throws {
        let source = try makeSource(body: "第一段。\n\n被引用的句子。")
        let picked = try anchor(for: source, quote: "被引用的句子")
        let annotation = try repo.createAnnotation(anchor: picked, body: "这是批注的正文第一句。后面还有第二句。")
        XCTAssertEqual(annotation.title, "这是批注的正文第一句")

        // 改正文不自动改标题
        let edited = try repo.updateAnnotation(id: annotation.id, body: "完全换了一段话。")
        XCTAssertEqual(edited.title, "这是批注的正文第一句")
        XCTAssertEqual(edited.body, "完全换了一段话。")

        // 手动改标题生效
        let renamed = try repo.updateAnnotation(id: annotation.id, body: "完全换了一段话。", title: "手改标题")
        XCTAssertEqual(renamed.title, "手改标题")
    }

    func testAnnotationTitleStripsMarkdownAndReplacesBrackets() throws {
        let source = try makeSource(body: "有一个引文片段。")
        let picked = try anchor(for: source, quote: "有一个引文片段")
        let annotation = try repo.createAnnotation(
            anchor: picked,
            body: "## **加粗** 结论 [带括号] (也有)\n第二句说明。"
        )
        XCTAssertEqual(annotation.title, "加粗 结论 ［带括号］ （也有）")

        let media = try repo.createAnnotation(
            anchor: picked,
            body: "见 [[双链目标]] 与 `代码` 的说明。"
        )
        XCTAssertEqual(media.title, "见 双链目标 与 代码 的说明")
    }

    func testAnnotationTitleAppendsSourceThenNumber() throws {
        let source = try makeSource(body: "同一个引文。", title: "源文章标题")
        let picked = try anchor(for: source, quote: "同一个引文")
        let first = try repo.createAnnotation(anchor: picked, body: "同一句批注。")
        XCTAssertEqual(first.title, "同一句批注")
        let second = try repo.createAnnotation(anchor: picked, body: "同一句批注。")
        XCTAssertEqual(second.title, "同一句批注 · 源文章标题")
        let third = try repo.createAnnotation(anchor: picked, body: "同一句批注。")
        XCTAssertEqual(third.title, "同一句批注 · 源文章标题 (2)")
    }

    // MARK: - AN02 纯高亮

    func testAN02PureHighlightSavedButHiddenFromNormalSearch() throws {
        let source = try makeSource(body: "只要高亮不写文字的段落。")
        let picked = try anchor(for: source, quote: "只要高亮不写文字")
        let annotation = try repo.createAnnotation(anchor: picked, body: "")

        XCTAssertTrue(annotation.body.isEmpty)
        XCTAssertTrue(annotation.isPureHighlight)
        XCTAssertEqual(annotation.title, "只要高亮不写文字", "没有正文时标题退回引文")
        XCTAssertTrue(FileManager.default.fileExists(atPath: annotationFileURL(annotation.id).path))
        XCTAssertEqual(try repo.annotation(id: annotation.id)?.body, "")

        // 普通搜索不混入（按类型、混多个类型、旧签名三种入口）
        XCTAssertTrue(try repo.search("只要高亮", types: [NoteTypes.annotationID]).isEmpty)
        let mixed = try repo.search("只要高亮", types: [NoteTypes.noteID, NoteTypes.annotationID])
        XCTAssertFalse(mixed.contains { $0.id == annotation.id }, "纯高亮不能混进普通搜索")
        let legacy = try repo.search("只要高亮", limit: 20, includeJournal: true)
        XCTAssertFalse(legacy.contains { $0.id == annotation.id })

        // 显式包含时仍能搜到，并标出命中引文
        let hits = try repo.searchHits(
            "只要高亮", types: [NoteTypes.annotationID], includingPureHighlights: true
        )
        XCTAssertEqual(hits.map(\.id), [annotation.id])
        XCTAssertTrue(hits.first?.matchedFields.contains(.quote) ?? false, "\(hits)")

        // 列表（空查询 / 按来源）照常列出
        XCTAssertEqual(try repo.annotations(forSource: source.id).map(\.id), [annotation.id])
        XCTAssertEqual(try repo.search("", types: [NoteTypes.annotationID]).map(\.id), [annotation.id])
    }

    // MARK: - 锚点定位

    func testAN03InsertParagraphBeforeKeepsHighlightOnQuote() throws {
        let body = "开头一段。\n\n被批注的段落写在这里。\n\n末尾一段。"
        let source = try makeSource(body: body)
        let picked = try anchor(for: source, quote: "被批注的段落")

        let inserted = "新插入的开头第一段，比原来长一些。\n\n" + body
        var edited = source
        edited.body = inserted
        _ = try repo.save(edited)

        let range = try XCTUnwrap(picked.resolvedRange(in: inserted))
        XCTAssertEqual((inserted as NSString).substring(with: range), "被批注的段落")
        XCTAssertEqual(range, (inserted as NSString).range(of: "被批注的段落"))
        XCTAssertNotEqual(range.location, picked.location, "位置跟着原文后移")
    }

    func testAN04DuplicateParagraphKeepsOriginalOccurrence() throws {
        let body = "甲段说明。\n\n重复段落内容。\n\n重复段落内容。\n\n尾段说明。"
        let source = try makeSource(body: body)
        let ns = body as NSString
        let originalRange = ns.range(of: "重复段落内容。", options: .backwards)
        let picked = try XCTUnwrap(AnnotationAnchor.capture(
            in: body, range: originalRange, sourceId: source.id, sourceTitle: source.title
        ))

        // 原文没动：仍落在原来那一处（后一处）
        XCTAssertEqual(picked.resolvedRange(in: body), originalRange)
        XCTAssertEqual(picked.resolvedRange(in: body)?.location, originalRange.location)

        // 前面插入一段，旧位置失效：靠 prefix/suffix 仍辨出原来那一处
        let inserted = "前面新加的一段说明文字，让位置整体后移。\n\n" + body
        let insertedNS = inserted as NSString
        XCTAssertTrue(picked.resolvedRange(in: inserted) != nil)
        let expected = insertedNS.range(of: "重复段落内容。", options: .backwards)
        let firstOccurrence = insertedNS.range(of: "重复段落内容。")
        XCTAssertNotEqual(expected.location, firstOccurrence.location, "测试夹具本身要有两处重复")
        let resolved = try XCTUnwrap(picked.resolvedRange(in: inserted))
        XCTAssertEqual(resolved, expected, "要落回原来那一处，不是第一处")
        XCTAssertNotEqual(resolved.location, picked.location, "旧位置已经不成立，靠上下文选的")
    }

    func testAN05DeletingAnnotatedTextMarksPendingButKeepsAnnotationSearchable() throws {
        let source = try makeSource(body: "第一段。\n\n会被删掉的批注段落。\n\n尾段。")
        let picked = try anchor(for: source, quote: "会被删掉的批注段落")
        let annotation = try repo.createAnnotation(anchor: picked, body: "这条批注讲锚点要跟着引文。")

        var edited = source
        edited.body = "第一段。\n\n尾段。"
        _ = try repo.save(edited)

        XCTAssertNil(picked.resolvedRange(in: edited.body), "引文没了，锚点失效（待重新定位）")
        let kept = try XCTUnwrap(try repo.annotation(id: annotation.id), "批注保留，不能跟着删")
        XCTAssertEqual(kept.type, NoteTypes.annotationID)
        XCTAssertTrue(FileManager.default.fileExists(atPath: annotationFileURL(annotation.id).path))
        XCTAssertEqual(try repo.annotations(forSource: source.id).map(\.id), [annotation.id])
        // 仍可搜索：正文与引文都能命中
        XCTAssertTrue(try repo.search("锚点要跟着引文", types: [NoteTypes.annotationID]).contains { $0.id == annotation.id })
        XCTAssertTrue(try repo.search("删掉的批注段落", types: [NoteTypes.annotationID]).contains { $0.id == annotation.id })
    }

    func testAN06DeletingSourceKeepsAnnotationAndRestoringSourceRelinksByID() throws {
        let originalBody = "第一段。\n\n原文删除后批注独立保留的引文。\n\n尾段。"
        let source = try makeSource(body: originalBody)
        let picked = try anchor(for: source, quote: "原文删除后批注独立保留的引文")
        let annotation = try repo.createAnnotation(anchor: picked, body: "原文没了这条批注也还在。")

        try repo.delete(id: source.id)
        XCTAssertNil(try repo.note(id: source.id))
        let kept = try XCTUnwrap(try repo.annotation(id: annotation.id))
        XCTAssertEqual(kept.metaFields[AnnotationFields.sourceId], source.id)
        XCTAssertEqual(kept.metaFields[AnnotationFields.sourceTitle], source.title, "来源标题缓存留着给界面显示")
        XCTAssertNil(try repo.annotationSource(id: annotation.id), "原文已删除")
        XCTAssertEqual(try repo.annotations(forSource: source.id).map(\.id), [annotation.id], "按 sourceId 仍能列出")
        XCTAssertTrue(try repo.search("批注也还在", types: [NoteTypes.annotationID]).contains { $0.id == annotation.id })
        XCTAssertTrue(FileManager.default.fileExists(atPath: annotationFileURL(annotation.id).path))

        // 原文恢复（同 id 重建）：按 sourceId 自动重新关联
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let restored = Note(
            id: source.id,
            title: source.title,
            titleKey: TextNormalizer.key(source.title),
            body: originalBody,
            status: .seedling,
            createdAt: source.createdAt,
            updatedAt: now,
            bodyHash: TextNormalizer.bodyHash(originalBody),
            type: NoteTypes.noteID,
            meta: "{}",
            extra: "{}",
            tags: "[]"
        )
        _ = try repo.save(restored)
        XCTAssertEqual(try repo.annotationSource(id: annotation.id)?.id, source.id)
        XCTAssertEqual(try repo.annotations(forSource: source.id).map(\.id), [annotation.id])
        let relinked = try XCTUnwrap(picked.resolvedRange(in: originalBody))
        XCTAssertEqual((originalBody as NSString).substring(with: relinked), picked.quote)
    }

    func testOriginalRenameFollowsSourceIdAndRefreshesCachedSourceTitle() throws {
        let source = try makeSource(body: "第一段。\n\n改名之后仍然连着原文的引文。", title: "改名之前的原文标题")
        let picked = try anchor(for: source, quote: "改名之后仍然连着原文的引文")
        let annotation = try repo.createAnnotation(anchor: picked, body: "改名时这条批注要跟着走。")

        _ = try repo.rename(noteId: source.id, newTitle: "改名之后的原文标题")

        let kept = try XCTUnwrap(try repo.annotation(id: annotation.id))
        XCTAssertEqual(kept.metaFields[AnnotationFields.sourceId], source.id, "关联跟 id，不跟标题")
        XCTAssertEqual(kept.metaFields[AnnotationFields.sourceTitle], "改名之后的原文标题")
        XCTAssertEqual(try repo.annotationSource(id: annotation.id)?.title, "改名之后的原文标题")
        // 文件也写回了新的来源标题，删库重建后仍搜得到
        let text = try String(contentsOf: annotationFileURL(annotation.id), encoding: .utf8)
        XCTAssertTrue(text.contains("sourceTitle: 改名之后的原文标题"), text)
        XCTAssertTrue(
            try repo.search("改名之后的原文标题", types: [NoteTypes.annotationID]).contains { $0.id == annotation.id }
        )
    }

    // MARK: - AN07 / AN08 / AN09 搜索

    func testAN07SearchAnnotationBodyReportsSourceAndAgentSeesIt() async throws {
        let source = try makeSource(body: "关于间隔重复的原文内容。", title: "关于间隔重复的原文")
        let picked = try anchor(for: source, quote: "关于间隔重复的原文")
        let annotation = try repo.createAnnotation(anchor: picked, body: "这条批注在解释长期记忆的机制。")

        let hits = try repo.searchHits("长期记忆", types: [NoteTypes.annotationID])
        XCTAssertEqual(hits.map(\.id), [annotation.id])
        XCTAssertTrue(hits[0].matchedFields.contains(.body), "\(hits[0].matchedFields)")
        XCTAssertEqual(hits[0].sourceId, source.id)
        XCTAssertEqual(hits[0].sourceTitle, source.title, "结果要能带出所属来源")

        // 旧签名也包含批注
        let global = try repo.search("长期记忆", limit: 20, includeJournal: true)
        XCTAssertEqual(global.map(\.id), [annotation.id])
        // 按类型集合搜（阶段 B 批注模块的入口）同样命中
        XCTAssertEqual(try repo.search("长期记忆", types: [NoteTypes.annotationID]).map(\.id), [annotation.id])

        // Agent 搜索能命中批注，并保持现有格式、标明来源
        let tools = AgentTools(
            knowledge: AgentKnowledgeStore(vaultURL: vault.url),
            notes: AgentNoteSource(
                repo: repo,
                conversations: AIConversationStore(vaultURL: vault.url)
            )
        )
        let call = AgentToolCall(
            id: "call-1",
            name: AgentToolName.searchNotes,
            argumentsJSON: #"{"query":"长期记忆"}"#
        )
        let result = try await tools.conversationToolbox().run(call)
        XCTAssertFalse(result.isError, result.content)
        XCTAssertTrue(result.content.contains("[[\(annotation.title)]]"), result.content)
        XCTAssertTrue(result.content.contains("类型：annotation"), result.content)
        XCTAssertTrue(result.content.contains("来源：\(source.title)"), result.content)
        XCTAssertTrue(result.content.contains("长期记忆"), result.content)
    }

    func testAN08SearchQuoteAndSourceTitleReportsMatchedField() throws {
        let source = try makeSource(
            body: "这段原文里有一个独特引文术语。\n\n别的段落。",
            title: "来源关键词很特别的原文"
        )
        let picked = try anchor(for: source, quote: "这段原文里有一个独特引文术语")
        let annotation = try repo.createAnnotation(anchor: picked, body: "批注正文只谈写作方法。")

        // 命中引文：正文、标题、来源都没有那个词
        let quoteHits = try repo.searchHits("引文术语", types: [NoteTypes.annotationID])
        XCTAssertEqual(quoteHits.map(\.id), [annotation.id])
        XCTAssertEqual(quoteHits[0].matchedFields, [.quote], "要标出命中引文")
        XCTAssertTrue(quoteHits[0].summary.snippet.contains("引文术语"), quoteHits[0].summary.snippet)
        XCTAssertEqual(quoteHits[0].matchedFields.first?.label, "命中引文")
        XCTAssertEqual(quoteHits[0].quote, picked.quote)

        // 命中来源标题：正文、标题、引文都没有那个词
        let sourceHits = try repo.searchHits("来源关键词", types: [NoteTypes.annotationID])
        XCTAssertEqual(sourceHits.map(\.id), [annotation.id])
        XCTAssertEqual(sourceHits[0].matchedFields, [.sourceTitle], "要标出命中来源")
        XCTAssertEqual(sourceHits[0].matchedFields.first?.label, "命中来源")
        XCTAssertEqual(sourceHits[0].sourceTitle, source.title)

        // 普通笔记的搜索结果不受影响：非批注没有引文与来源
        let plain = try repo.create(title: "普通笔记也会被搜到")
        var draft = plain
        draft.body = "普通笔记正文里也有引文术语这个词。"
        _ = try repo.save(draft)
        let plainHits = try repo.searchHits("引文术语", types: [NoteTypes.noteID])
        let plainHit = try XCTUnwrap(plainHits.first { $0.id == plain.id }, "普通笔记正文命中要搜到")
        XCTAssertEqual(plainHit.matchedFields, [.body])
        XCTAssertNil(plainHit.quote)
        XCTAssertNil(plainHit.sourceTitle)
    }

    func testAN09ShortQueryHitsAnnotationBodyQuoteSourceAndTags() throws {
        let source = try makeSource(
            body: "原文里有独特引文「重复段」出现。\n\n尾段。",
            title: "机制说明原文标题"
        )
        let picked = try anchor(for: source, quote: "原文里有独特引文「重复段」出现")
        let annotation = try repo.createAnnotation(
            anchor: picked,
            body: "正文讲吸附，还带 #短标 标签。"
        )

        // 两字词命中正文
        XCTAssertEqual(
            try repo.search("吸附", types: [NoteTypes.annotationID]).map(\.id), [annotation.id],
            "少于 3 字的短查询要走 LIKE 兜底"
        )
        // 两字词命中引文（quote 在类型段，不在正文里）
        let quoteHits = try repo.searchHits("重复", types: [NoteTypes.annotationID])
        XCTAssertEqual(quoteHits.map(\.id), [annotation.id])
        XCTAssertTrue(quoteHits[0].matchedFields.contains(.quote), "\(quoteHits[0].matchedFields)")
        // 两字词命中来源标题
        let sourceHits = try repo.searchHits("机制", types: [NoteTypes.annotationID])
        XCTAssertEqual(sourceHits.map(\.id), [annotation.id])
        XCTAssertTrue(sourceHits[0].matchedFields.contains(.sourceTitle), "\(sourceHits[0].matchedFields)")
        // 两字词命中标题（批注标题来自正文首句）
        // 标签列：剪藏的标签不在正文里，短查询也要能命中 tags 列
        var clip = Note.draft(title: "剪藏标签短查询用例标题")
        clip.type = NoteTypes.clipID
        clip.body = "剪藏正文里没有那两个字的标签。"
        clip.setTagNames(["速记"])
        clip = try repo.save(clip)
        XCTAssertEqual(
            try repo.search("速记", types: [NoteTypes.clipID]).map(\.id), [clip.id],
            "LIKE 路径要覆盖 tags 列"
        )
        // 三字以上仍走 FTS：引文命中
        let ftsHits = try repo.searchHits("独特引文", types: [NoteTypes.annotationID])
        XCTAssertEqual(ftsHits.map(\.id), [annotation.id])
        XCTAssertTrue(ftsHits[0].matchedFields.contains(.quote), "\(ftsHits[0].matchedFields)")
    }

    // MARK: - AN10 双链、标签、提及规则

    func testAN10AnnotationLinksTagsAndMentionRules() throws {
        let target = try repo.create(title: "双链目标笔记一篇")
        let source = try makeSource(body: "第一段。\n\n批注要能链到别的笔记。\n\n尾段。")
        let picked = try anchor(for: source, quote: "批注要能链到别的笔记")
        let annotation = try repo.createAnnotation(
            anchor: picked,
            body: "批注里链到 [[双链目标笔记一篇]] 并带标签。 后面还有 #批注标签 收尾。"
        )
        let annotationTitle = annotation.title
        XCTAssertFalse(annotationTitle.isEmpty)

        // emitsLinks：批注正文解析 `[[ ]]` 产出边
        let links = try repo.outgoing(from: annotation.id)
        XCTAssertEqual(links.count, 1)
        XCTAssertEqual(links.first?.toId, target.id)
        XCTAssertEqual(links.first?.status, .resolved)
        XCTAssertEqual(try repo.backlinks(to: target.id).map(\.sourceId), [annotation.id])
        // 改目标标题时批注正文跟着改写（emitsLinks = true）
        _ = try repo.rename(noteId: target.id, newTitle: "双链目标笔记改名了")
        XCTAssertTrue(
            try repo.note(id: annotation.id)?.body.contains("[[双链目标笔记改名了]]") ?? false,
            "改名要改写批注正文里的引用"
        )
        let rewrittenLink = try repo.outgoing(from: annotation.id)
        XCTAssertEqual(rewrittenLink.first?.toId, target.id)
        XCTAssertEqual(rewrittenLink.first?.status, .resolved)

        // tagsInBody：标签从批注正文扫
        XCTAssertEqual(try repo.allTags(types: [NoteTypes.annotationID]).map(\.name), ["批注标签"])
        XCTAssertEqual(
            try repo.summaries(tagged: "批注标签", types: [NoteTypes.annotationID]).map(\.id),
            [annotation.id]
        )

        // isMentionTarget = false：批注标题不是提及目标；普通笔记照常被扫出提及
        let otherTarget = try repo.create(title: "可被提及的另一篇普通笔记")
        var mentionBody = Note.draft(title: "正文里提到别的笔记的普通笔记")
        mentionBody.body = "正文里提到「\(annotationTitle)」与「可被提及的另一篇普通笔记」。"
        mentionBody = try repo.save(mentionBody)
        let mentions = try repo.mentions(in: mentionBody.id)
        XCTAssertTrue(mentions.contains { $0.targetId == otherTarget.id }, "普通标题照常进提及，扫描器是好的")
        XCTAssertFalse(mentions.contains { $0.targetId == annotation.id }, "批注不当提及目标")
        // scanMentions = false：批注自己也不跑提及扫描
        let annotationNote = try XCTUnwrap(try repo.note(id: annotation.id))
        var withMention = annotationNote
        withMention.body += "\n这里提到「可被提及的另一篇普通笔记」。"
        _ = try repo.save(withMention)
        XCTAssertTrue(try repo.mentions(in: annotation.id).isEmpty, "批注不跑提及扫描")

        // linkable = true：`[[批注标题]]` 能解析过来，补全也列出批注
        var pointing = Note.draft(title: "指向批注的普通笔记")
        pointing.body = "见 [[\(annotationTitle)]]。"
        pointing = try repo.save(pointing)
        let pointingLinks = try repo.outgoing(from: pointing.id)
        XCTAssertEqual(pointingLinks.map(\.toId), [annotation.id])
        XCTAssertEqual(pointingLinks.first?.status, .resolved)
        XCTAssertTrue(
            try repo.completionItems(query: String(annotationTitle.prefix(6)), limit: 8)
                .contains { $0.id == annotation.id },
            "linkable 的批注要进补全"
        )

        // inQuickOpen = true；inMainList / countsAsOrphan = false
        XCTAssertTrue(
            try repo.quickOpen(query: annotationTitle, limit: 12).contains { $0.id == annotation.id },
            "批注要进 ⌘P"
        )
        XCTAssertTrue(try repo.searchTypes(includeJournal: false).contains(NoteTypes.annotationID))
        XCTAssertFalse(try repo.orphans().contains { $0.id == annotation.id })
        XCTAssertFalse(repo.mainListTypes.contains(NoteTypes.annotationID))
    }

    // MARK: - AN11 批注转笔记

    func testAN11ConvertAnnotationToNoteKeepsIdBodyLinksTagsAndSource() throws {
        let target = try repo.create(title: "转换后仍指向的目标")
        let source = try makeSource(
            body: "原文里有「批注转笔记后标题保留」这一句。",
            title: "被批注的原文标题够长"
        )
        let picked = try anchor(for: source, quote: "批注转笔记后标题保留")
        let annotation = try repo.createAnnotation(
            anchor: picked,
            body: "批注要保留了 [[转换后仍指向的目标]] 并带 #迁移标签。"
        )
        XCTAssertEqual(annotation.title, "批注要保留了 转换后仍指向的目标 并带 #迁移标签")

        let converted = try repo.convertAnnotationToNote(id: annotation.id)
        XCTAssertEqual(converted.id, annotation.id, "id 不变")
        XCTAssertEqual(converted.type, NoteTypes.noteID)
        XCTAssertEqual(converted.title, annotation.title)
        XCTAssertEqual(converted.body, annotation.body, "正文不变")

        // 文件挪到 notes/，annotations/ 那份清掉（留档进 .trash/）
        let notesURL = noteFileURL(annotation.id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: notesURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: annotationFileURL(annotation.id).path))
        let text = try String(contentsOf: notesURL, encoding: .utf8)
        XCTAssertFalse(text.contains("\ntype: annotation"), text)
        XCTAssertTrue(text.contains("\nannotation:\n"), "出处段原样保留（转成 note 后按未知段存）")
        let decoded = try VaultFormat.decode(text)
        XCTAssertEqual(decoded.type, NoteTypes.noteID)
        XCTAssertEqual(decoded.extra.sections[AnnotationFields.namespace]?[AnnotationFields.sourceId], source.id)
        XCTAssertEqual(decoded.extra.sections[AnnotationFields.namespace]?[AnnotationFields.quote], picked.quote)
        XCTAssertEqual(decoded.extra.sections[AnnotationFields.namespace]?[AnnotationFields.sourceTitle], source.title)
        let trash = (try? FileManager.default.contentsOfDirectory(atPath: vault.url
            .appendingPathComponent(VaultFormat.trashDir).path)) ?? []
        XCTAssertFalse(trash.isEmpty, "旧目录那份要留档进 .trash/")

        // 双链、标签不变，并进入笔记模块
        XCTAssertEqual(
            try repo.outgoing(from: annotation.id).compactMap(\.toId), [target.id],
            "双链不变"
        )
        XCTAssertEqual(try repo.allTags(types: [NoteTypes.noteID]).map(\.name), ["迁移标签"], "标签不变")
        XCTAssertFalse(repo.mainListTypes.contains(NoteTypes.annotationID))
        XCTAssertFalse(try repo.annotations().contains { $0.id == annotation.id })
        XCTAssertTrue(try repo.summaries().contains { $0.id == annotation.id && $0.type == NoteTypes.noteID })
        XCTAssertTrue(try repo.summaries().filter { NoteTypes.descriptor(for: $0.type).inMainList }.contains { $0.id == annotation.id }, "进入「全部」")
        XCTAssertEqual(try repo.outgoing(from: annotation.id).first?.status, .resolved)
        XCTAssertTrue(try repo.search("迁移标签", types: [NoteTypes.noteID]).contains { $0.id == annotation.id })
        XCTAssertEqual(try repo.annotationSource(id: annotation.id), nil, "转成普通笔记后不再是批注")
        // 转成笔记后 map 规则生效：重新解析提及扫描不报错，正常参与
        XCTAssertNoThrow(try repo.rebuildAllIndexes())
    }

    func testAN11ConvertRejectsTitleFailingValidateTitle() throws {
        let source = try makeSource(body: "第一段。\n\n要转换的引文。")
        let picked = try anchor(for: source, quote: "要转换的引文")
        // 「好」少于 4 个字，validateTitle 不通过
        let short = try repo.createAnnotation(anchor: picked, body: "好。")
        XCTAssertEqual(short.title, "好")

        XCTAssertThrowsError(try repo.convertAnnotationToNote(id: short.id)) { error in
            guard case .invalidTitle(let title, let reason) = error as? GRDBNoteRepository.AnnotationError else {
                return XCTFail("应当报标题不合规：\(error)")
            }
            XCTAssertEqual(title, "好")
            XCTAssertTrue(reason.contains("至少 4 个字"), reason)
        }
        // 失败时类型、文件都不动
        XCTAssertEqual(try repo.note(id: short.id)?.type, NoteTypes.annotationID)
        XCTAssertTrue(FileManager.default.fileExists(atPath: annotationFileURL(short.id).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: noteFileURL(short.id).path))

        // 非批注不能走转换
        XCTAssertThrowsError(try repo.convertAnnotationToNote(id: source.id)) { error in
            XCTAssertEqual(error as? GRDBNoteRepository.AnnotationError, .notAnnotation(source.id))
        }
    }

    // MARK: - AN12 删库重建

    func testAN12DeletingDatabaseRebuildsAnnotationsAndSearchFromVault() throws {
        let rebuildVault = TempVault("annotation-rebuild")
        let dbURL = rebuildVault.url.appendingPathComponent("silvics.sqlite")

        var diskDB: AppDatabase? = try AppDatabase.makeOnDisk(at: dbURL)
        var diskRepo: GRDBNoteRepository? = GRDBNoteRepository(db: diskDB!, vaultURL: rebuildVault.url)
        var source = Note.draft(title: "重建索引用的原文笔记")
        source.body = "原文第一段。\n\n重建后仍要能定位的引文。\n\n尾段。"
        source = try diskRepo!.save(source)
        let ns = source.body as NSString
        let range = ns.range(of: "重建后仍要能定位的引文")
        let picked = try XCTUnwrap(AnnotationAnchor.capture(
            in: source.body, range: range, sourceId: source.id, sourceTitle: source.title
        ))
        let annotation = try diskRepo!.createAnnotation(
            anchor: picked,
            body: "删库重建后这条批注还在。"
        )

        // 删掉 silvics.sqlite（连 -wal/-shm），重启后从 vault 重建
        diskRepo = nil
        diskDB = nil
        for suffix in ["", "-wal", "-shm"] {
            try? FileManager.default.removeItem(atPath: dbURL.path + suffix)
        }
        let freshDB = try AppDatabase.makeOnDisk(at: dbURL)
        let fresh = GRDBNoteRepository(db: freshDB, vaultURL: rebuildVault.url)
        XCTAssertTrue(try fresh.summaries().isEmpty, "新库初始为空")

        let line = try fresh.repairFromVaultIfNeeded()
        XCTAssertTrue(line?.contains("从 vault 重建") ?? false, "\(line ?? "nil")")

        // 批注从 vault 重建回来
        let rebuilt = try XCTUnwrap(try fresh.annotation(id: annotation.id))
        XCTAssertEqual(rebuilt.type, NoteTypes.annotationID)
        XCTAssertEqual(rebuilt.body, "删库重建后这条批注还在。")
        XCTAssertEqual(rebuilt.annotationAnchor, picked)
        XCTAssertEqual(try fresh.annotations(forSource: source.id).map(\.id), [annotation.id])
        XCTAssertEqual(try fresh.annotationSource(id: annotation.id)?.id, source.id)

        // 搜索恢复一致：正文、引文、来源、两字短查询
        XCTAssertTrue(try fresh.search("这条批注还在", types: [NoteTypes.annotationID]).contains { $0.id == annotation.id })
        XCTAssertTrue(try fresh.search("定位的引文", types: [NoteTypes.annotationID]).contains { $0.id == annotation.id })
        XCTAssertTrue(try fresh.search("重建索引", types: [NoteTypes.annotationID]).contains { $0.id == annotation.id })
        XCTAssertTrue(try fresh.search("引文", types: [NoteTypes.annotationID]).contains { $0.id == annotation.id })
        let hits = try fresh.searchHits("定位的引文", types: [NoteTypes.annotationID])
        XCTAssertEqual(hits.first?.matchedFields, [.quote], "\(hits)")

        // 导出后 manifest 与文件一致（批注进 manifest，校验通过）
        var settings = SyncSettings()
        settings.vaultPath = rebuildVault.url.path
        let sync = VaultSync(repo: fresh, settings: settings)
        _ = try sync.exportAll()
        let verify = try sync.verify()
        XCTAssertTrue(verify.ok, verify.problems.joined(separator: " / "))
    }

    // MARK: - AN14 旧版本兼容

    func testAN14OldVersionCompatKeepsAnnotationFileAndUnknownTypes() throws {
        let source = try makeSource(body: "第一段。\n\n旧版本也要看得见的引文。", title: "旧版本里的原文笔记")
        let picked = try anchor(for: source, quote: "旧版本也要看得见的引文")
        let annotation = try repo.createAnnotation(anchor: picked, body: "旧版本也要看得见这篇批注。")
        let annotationURL = annotationFileURL(annotation.id)
        let text = try String(contentsOf: annotationURL, encoding: .utf8)

        // 1. 旧版本读到含 `type: annotation` 的文件也不崩：类型与类型段都能解，读→写字节一致
        let decoded = try VaultFormat.decode(text)
        XCTAssertEqual(decoded.type, NoteTypes.annotationID)
        XCTAssertEqual(decoded.meta[AnnotationFields.quote], picked.quote)
        XCTAssertEqual(decoded.meta[AnnotationFields.sourceId], source.id)
        XCTAssertEqual(VaultFormat.encode(decoded), text, "旧版本重写这份文件也不会踩坏它")

        // 2. 旧版本库里没有这条批注（旧版本只导它认识的那些笔记）：导出只写不删，批注文件不动
        let legacyDB = try AppDatabase.makeInMemory()
        let legacyRepo = GRDBNoteRepository(db: legacyDB, vaultURL: vault.url)
        var legacyNote = Note.draft(title: "旧版本里的普通笔记")
        legacyNote.body = "旧版本照常显示这篇笔记。"
        _ = try legacyRepo.save(legacyNote)
        var legacySettings = SyncSettings()
        legacySettings.vaultPath = vault.url.path
        _ = try VaultSync(repo: legacyRepo, settings: legacySettings).exportAll()

        XCTAssertTrue(FileManager.default.fileExists(atPath: annotationURL.path), "导出只写不删，批注文件不能没")
        XCTAssertEqual(try String(contentsOf: annotationURL, encoding: .utf8), text)
        XCTAssertEqual(try legacyRepo.note(id: legacyNote.id)?.body, "旧版本照常显示这篇笔记。")

        // 3. 不认识的类型（未来版本写的）按普通笔记处理，不报错、不丢段
        let futureText = """
        ---
        schema: 1
        id: nfuture1
        type: future-type
        title: 未来类型也要能打开
        status: seedling
        created: 2026-11-20T00:00:00.000Z
        updated: 2026-11-20T00:00:00.000Z
        futureSection:
          key: 保留
        ---
        未来类型的正文。
        """
        try VaultFormat.writeAtomic(
            Data(futureText.utf8),
            to: vault.url.appendingPathComponent("notes/nfuture1.md")
        )
        XCTAssertEqual(NoteTypes.descriptor(for: "future-type").id, NoteTypes.noteID)
        XCTAssertFalse(NoteTypes.isKnown("future-type"))

        let disk = try legacyRepo.vaultNotesOnDisk()
        XCTAssertTrue(disk.contains { $0.id == annotation.id }, "新的读取链路认得批注文件")
        XCTAssertTrue(
            disk.contains { $0.id == "nfuture1" && $0.extra.sections["futureSection"]?["key"] == "保留" },
            "不认识的类型与段原样保留"
        )
        _ = try legacyRepo.importVaultNotes(disk)
        XCTAssertEqual(try legacyRepo.note(id: "nfuture1")?.type, "future-type")
        XCTAssertEqual(try legacyRepo.note(id: "nfuture1")?.title, "未来类型也要能打开")
        // 不认识的类型不清空、不崩：列表照常列出，按它的原始 type 也能搜到。
        // （已知模块按类型集过滤，不会自动收留未来类型 —— 既有行为，见 phaseA.md）
        XCTAssertTrue(try legacyRepo.summaries().contains { $0.id == "nfuture1" && $0.title == "未来类型也要能打开" })
        XCTAssertTrue(
            try legacyRepo.search("未来类型", types: ["future-type"]).contains { $0.id == "nfuture1" },
            "不认识的类型的正文照常进搜索"
        )
        // 旧笔记照常显示，库能正常列出
        XCTAssertTrue(try legacyRepo.summaries().contains { $0.id == legacyNote.id })
    }
}

// MARK: - AN13 同步

/// 两台设备 + 本机 bare 仓库模拟远端。只覆盖批注相关的同步行为。
final class Issue120AnnotationSyncTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("silvics-annotation-sync-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func makeBareRepo() throws -> URL {
        let url = root.appendingPathComponent("remote.git", isDirectory: true)
        try git(at: root, ["init", "--bare", "-q", "-b", "main", url.path])
        return url
    }

    @discardableResult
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
            throw NSError(domain: "git", code: Int(p.terminationStatus), userInfo: [NSLocalizedDescriptionKey: out])
        }
        return out
    }

    private func makeDevice(_ name: String, remote: URL) throws -> (repo: GRDBNoteRepository, sync: VaultSync) {
        let deviceVault = root.appendingPathComponent(name, isDirectory: true)
        let repo = GRDBNoteRepository(db: try AppDatabase.makeInMemory(), vaultURL: deviceVault)
        var settings = SyncSettings()
        settings.vaultPath = deviceVault.path
        settings.remoteURL = remote.path
        settings.authorName = name
        settings.authorEmail = "\(name)@example.com"
        return (repo, VaultSync(repo: repo, settings: settings))
    }

    private func anchor(in source: Note, quote: String) throws -> AnnotationAnchor {
        let range = (source.body as NSString).range(of: quote)
        XCTAssertNotEqual(range.location, NSNotFound, "原文里找不到引文：\(quote)")
        return try XCTUnwrap(AnnotationAnchor.capture(
            in: source.body, range: range, sourceId: source.id, sourceTitle: source.title
        ))
    }

    func testAN13TwoDevicesEachWriteAnnotationAndMergeSameAnnotationFields() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote)
        var source = Note.draft(title: "两台设备共同批注的原文")
        source.body = "原文第一段。\n\n共同引用的那一段文字。\n\n尾段。"
        source = try a.repo.save(source)
        let picked = try anchor(in: source, quote: "共同引用的那一段文字")
        _ = try a.sync.sync()

        let b = try makeDevice("device-b", remote: remote)
        _ = try b.sync.sync()
        XCTAssertEqual(try b.repo.note(id: source.id)?.body, source.body)

        // A 写一条批注并推上去
        let annotationA = try a.repo.createAnnotation(anchor: picked, body: "A 写的第一条批注。")
        let reportA1 = try a.sync.sync()
        XCTAssertTrue(reportA1.conflicts.isEmpty, reportA1.conflicts.joined(separator: " / "))

        // B 也写一条批注（不同的批注，各自一个文件）
        let annotationB = try b.repo.createAnnotation(anchor: picked, body: "B 写的第二条批注。")
        let reportB1 = try b.sync.sync()
        XCTAssertTrue(reportB1.conflicts.isEmpty, reportB1.conflicts.joined(separator: " / "))

        // A 再拉：两条批注都在
        let reportA2 = try a.sync.sync()
        XCTAssertTrue(reportA2.conflicts.isEmpty, reportA2.conflicts.joined(separator: " / "))
        XCTAssertNotNil(try a.repo.note(id: annotationA.id))
        XCTAssertNotNil(try a.repo.note(id: annotationB.id), "对面新写的批注要合并保留")
        XCTAssertNotNil(try b.repo.note(id: annotationA.id), "B 也要拿到 A 写的批注")
        XCTAssertNotNil(try b.repo.note(id: annotationB.id))
        // 两条都落在 annotations/ 目录，且锚点完整
        for device in ["device-a", "device-b"] {
            for id in [annotationA.id, annotationB.id] {
                let url = root.appendingPathComponent("\(device)/annotations/\(id).md")
                XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "缺 \(device)/annotations/\(id).md")
            }
        }
        XCTAssertEqual(try a.repo.annotations(forSource: source.id).count, 2)

        // 同一条批注按字段合并：B 先改类型段的 sourceTitle 并推上去，A 再改正文并拉
        var editB = try XCTUnwrap(try b.repo.note(id: annotationA.id))
        editB.mergeMetaFields([AnnotationFields.sourceTitle: "远端改过的原文标题"])
        _ = try b.repo.save(editB)
        let reportB2 = try b.sync.sync()
        XCTAssertTrue(reportB2.conflicts.isEmpty, reportB2.conflicts.joined(separator: " / "))

        var editA = try XCTUnwrap(try a.repo.note(id: annotationA.id))
        editA.body = "A 改写过的第一条批注正文。"
        _ = try a.repo.save(editA)
        let reportA3 = try a.sync.sync()
        XCTAssertTrue(reportA3.conflicts.isEmpty, reportA3.conflicts.joined(separator: " / "))

        let mergedA = try XCTUnwrap(try a.repo.note(id: annotationA.id))
        XCTAssertEqual(mergedA.body, "A 改写过的第一条批注正文。", "本地改的正文保留")
        XCTAssertEqual(
            mergedA.metaFields[AnnotationFields.sourceTitle], "远端改过的原文标题",
            "远端只改 frontmatter 的字段也要合进来"
        )
        XCTAssertEqual(mergedA.metaFields[AnnotationFields.quote], picked.quote, "未改的字段不能丢")
        XCTAssertEqual(mergedA.metaFields[AnnotationFields.sourceId], source.id)
        XCTAssertEqual(mergedA.title, annotationA.title, "标题没改就保持原样")

        // B 再拉一次：同一份合并结果，两边一致
        let reportB3 = try b.sync.sync()
        XCTAssertTrue(reportB3.conflicts.isEmpty, reportB3.conflicts.joined(separator: " / "))
        let mergedB = try XCTUnwrap(try b.repo.note(id: annotationA.id))
        XCTAssertEqual(mergedB.body, "A 改写过的第一条批注正文。")
        XCTAssertEqual(mergedB.metaFields[AnnotationFields.sourceTitle], "远端改过的原文标题")
        // 合并后仍能按批注内容与来源搜到
        XCTAssertTrue(
            try a.repo.search("第一条批注正文", types: [NoteTypes.annotationID]).contains { $0.id == annotationA.id }
        )
        XCTAssertTrue(
            try b.repo.search("改写过的第一条批注", types: [NoteTypes.annotationID]).contains { $0.id == annotationA.id }
        )
    }

    func testAnnotationSyncsWhenClipsSyncDisabled() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote)
        a.sync.settings.syncClips = false

        // 一篇剪藏 + 以它为来源的批注
        let clip = try a.repo.createClip(ClipDraft(title: "剪藏标题示范", body: "剪藏正文足够长的一段内容。"))
        let clipAnchor = try XCTUnwrap(AnnotationAnchor.capture(
            in: clip.body,
            range: NSRange(location: 0, length: 5),
            sourceId: clip.id,
            sourceTitle: clip.title
        ))
        let annotation = try a.repo.createAnnotation(anchor: clipAnchor, body: "来自剪藏的批注正文。")
        XCTAssertEqual(annotation.metaFields[AnnotationFields.sourceTitle], clip.title)

        let report = try a.sync.sync()
        XCTAssertTrue(report.pushed, report.summary)
        let deviceVault = root.appendingPathComponent("device-a")
        // 剪藏文件由保存链路写在本机 vault 里，但关闭「同步剪藏」时不进 git。
        let tracked = try git(at: deviceVault, ["ls-files"])
            .split(separator: "\n").map(String.init)
        XCTAssertTrue(tracked.contains("annotations/\(annotation.id).md"), "剪藏不同步时批注照常进 git")
        XCTAssertFalse(tracked.contains("clips/\(clip.id).md"), "关闭同步剪藏时剪藏不进 git")

        // 另一台设备（同样关闭剪藏同步）拉到批注，不拉剪藏
        let b = try makeDevice("device-b", remote: remote)
        b.sync.settings.syncClips = false
        let reportB = try b.sync.sync()
        XCTAssertTrue(reportB.conflicts.isEmpty, reportB.conflicts.joined(separator: " / "))
        let pulled = try XCTUnwrap(try b.repo.note(id: annotation.id), "批注要能拉过来")
        XCTAssertEqual(pulled.type, NoteTypes.annotationID)
        XCTAssertEqual(pulled.metaFields[AnnotationFields.sourceId], clip.id)
        XCTAssertNil(try b.repo.note(id: clip.id), "关闭同步剪藏时剪藏不进库")
        XCTAssertTrue(try b.repo.search("来自剪藏", types: [NoteTypes.annotationID]).contains { $0.id == annotation.id })
    }
}
