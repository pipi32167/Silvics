import XCTest
@testable import Silvics

/// issue #121 / R05 + R06：锚点候选判定、搜索结果上下文、转笔记保留与导出。
@MainActor
final class Issue121OrganizeSearchTests: XCTestCase {

    private var vault: TempVault!
    private var db: AppDatabase!
    private var repo: GRDBNoteRepository!

    override func setUpWithError() throws {
        vault = TempVault("issue121-organize-search")
        db = try AppDatabase.makeInMemory()
        repo = vault.repo(db)
    }

    override func tearDown() {
        repo = nil
        db = nil
        vault = nil
    }

    @discardableResult
    private func makeSource(_ title: String, body: String) throws -> Note {
        var note = Note.draft(title: title)
        note.body = body
        return try repo.save(note)
    }

    private func captureAnchor(for source: Note, quote: String, backwards: Bool = false) throws -> AnnotationAnchor {
        let ns = source.body as NSString
        let range = ns.range(of: quote, options: backwards ? .backwards : [])
        XCTAssertNotEqual(range.location, NSNotFound, "原文里找不到引文：\(quote)")
        return try XCTUnwrap(AnnotationAnchor.capture(
            in: source.body, range: range, sourceId: source.id, sourceTitle: source.title
        ))
    }

    @discardableResult
    private func addAnnotation(
        to source: Note,
        quote: String,
        body: String,
        backwards: Bool = false
    ) throws -> Note {
        try repo.createAnnotation(anchor: try captureAnchor(for: source, quote: quote, backwards: backwards), body: body)
    }

    // MARK: - R06 搜索：来源与引文分别给含关键词的上下文

    func testR06QuoteAndSourceHitsShowSeparateContextsContainingKeyword() throws {
        let source = try makeSource(
            "独特来源关键词很特别的原文标题",
            body: "这段原文里有一个独特引文术语。\n\n别的段落。"
        )
        let annotation = try addAnnotation(
            to: source,
            quote: "这段原文里有一个独特引文术语",
            body: "批注正文只谈写作方法。"
        )
        let pure = try addAnnotation(
            to: source,
            quote: "这段原文里有一个独特引文术语",
            body: ""
        )

        let app = AppState(repo: repo)
        app.selectModule(.annotation)

        // 命中引文：上下文要真的含「引文术语」，不能拿正文开头糊弄
        app.searchQuery = "引文术语"
        let quoteRows = app.annotationRows()
        XCTAssertEqual(quoteRows.map(\.id), [annotation.id], "纯高亮不混入搜索")
        XCTAssertFalse(quoteRows.contains { $0.id == pure.id })
        let quoteRow = try XCTUnwrap(quoteRows.first)
        XCTAssertTrue(quoteRow.detail.hasPrefix("命中引文"), quoteRow.detail)
        XCTAssertTrue(quoteRow.detail.contains("来源：独特来源关键词很特别的原文标题"), quoteRow.detail)
        let quoteContext = try XCTUnwrap(quoteRow.searchContexts.first { $0.field == .quote })
        XCTAssertTrue(quoteContext.context.contains("引文术语"), quoteContext.context)
        XCTAssertTrue(quoteContext.display.hasPrefix("引文："), quoteContext.display)
        let quoteContextStart = try XCTUnwrap(quoteContext.context.range(of: "引文术语"))
        XCTAssertLessThanOrEqual(
            quoteContext.context.distance(from: quoteContext.context.startIndex, to: quoteContextStart.lowerBound),
            12,
            "关键词要靠前，254 pt 列表截断后仍能辨识：\(quoteContext.context)"
        )

        // 命中来源：上下文要含「来源关键词」
        app.searchQuery = "来源关键词"
        let sourceRow = try XCTUnwrap(app.annotationRows().first)
        XCTAssertTrue(sourceRow.detail.hasPrefix("命中来源"), sourceRow.detail)
        let sourceContext = try XCTUnwrap(sourceRow.searchContexts.first { $0.field == .sourceTitle })
        XCTAssertTrue(sourceContext.context.contains("来源关键词"), sourceContext.context)
        XCTAssertTrue(sourceContext.display.hasPrefix("来源："), sourceContext.display)

        // 同时命中引文与来源：两段上下文分开给，各自含关键词
        app.searchQuery = "原文"
        let bothRows = app.annotationRows()
        XCTAssertEqual(bothRows.map(\.id), [annotation.id])
        let bothContexts = bothRows[0].searchContexts
        XCTAssertTrue(bothContexts.contains { $0.field == .quote && $0.context.contains("原文") }, "\(bothContexts)")
        XCTAssertTrue(bothContexts.contains { $0.field == .sourceTitle && $0.context.contains("原文") }, "\(bothContexts)")
        XCTAssertTrue(bothRows[0].matchedLabels.contains("命中引文"))
        XCTAssertTrue(bothRows[0].matchedLabels.contains("命中来源"))
    }

    // MARK: - R06 搜索：短查询、长关键词、标签、正文末尾

    func testR06ShortLongTagAndBodyEndContextsAllContainKeyword() throws {
        let source = try makeSource(
            "短查询与标签的来源原文",
            body: "引文里有吸附这个词。"
        )
        let annotation = try addAnnotation(
            to: source,
            quote: "引文里有吸附这个词",
            body: "第一句做标题。这里讲吸附，还带 #短标 标签。"
        )

        let app = AppState(repo: repo)
        app.selectModule(.annotation)

        // 两字短查询（LIKE 兜底）
        app.searchQuery = "吸附"
        let shortRow = try XCTUnwrap(app.annotationRows().first { $0.id == annotation.id })
        XCTAssertTrue(shortRow.matchedLabels.contains("命中正文") || shortRow.matchedLabels.contains("命中引文"))
        let shortBody = try XCTUnwrap(shortRow.searchContexts.first { $0.field == .body })
        XCTAssertTrue(shortBody.context.contains("吸附"), shortBody.context)

        // 标签关键词
        app.searchQuery = "短标"
        let tagRow = try XCTUnwrap(app.annotationRows().first { $0.id == annotation.id })
        let tagContext = try XCTUnwrap(tagRow.searchContexts.first { $0.field == .body })
        XCTAssertTrue(tagContext.context.contains("短标"), tagContext.context)
        XCTAssertTrue(tagContext.context.contains("#短标"), "标签上下文要带出 #：\(tagContext.context)")

        // 引文短查询
        app.searchQuery = "吸附"
        XCTAssertTrue(app.annotationRows().contains { $0.id == annotation.id })
        app.searchQuery = "引文"
        let quoteRow = try XCTUnwrap(app.annotationRows().first { $0.id == annotation.id })
        let quoteContext = try XCTUnwrap(quoteRow.searchContexts.first { $0.field == .quote })
        XCTAssertTrue(quoteContext.context.contains("引文"), quoteContext.context)

        // 长关键词落在正文末尾：FTS 命中，摘要/上下文要保留完整关键词，不能被 90 字截断切掉
        let longQuery = String(repeating: "长关键词", count: 30) // 120 字
        let longBody = String(repeating: "铺垫文字。", count: 30) + longQuery
        var edited = try XCTUnwrap(try repo.note(id: annotation.id))
        edited.body = longBody
        _ = try repo.save(edited)
        app.refreshAnnotationData()

        let snippet = GRDBNoteRepository.snippet(around: longQuery, in: longBody)
        XCTAssertTrue(snippet.contains(longQuery), "长关键词落在正文末尾时也要完整保留：\(snippet)")

        app.searchQuery = longQuery
        let longRow = try XCTUnwrap(app.annotationRows().first { $0.id == annotation.id })
        let longContext = try XCTUnwrap(longRow.searchContexts.first { $0.field == .body })
        XCTAssertTrue(longContext.context.contains(longQuery), longContext.context)
        XCTAssertTrue(longRow.matchedLabels.contains("命中正文"), "\(longRow.matchedLabels)")
    }

    func testR06BodyEndMatchAndTagLookupHaveContext() throws {
        // 纯函数：命中在正文末尾，上下文仍含关键词并带前省略号
        let body = String(repeating: "前面的铺垫。", count: 40) + "末尾命中词"
        let atEnd = AnnotationBrowse.matchContext(in: body, query: "末尾命中词")
        XCTAssertTrue(atEnd.contains("末尾命中词"), atEnd)
        XCTAssertTrue(atEnd.hasPrefix("…"), atEnd)

        // 标签列（不在正文里）也要给出含标签的摘要，而不是正文开头
        var clip = Note.draft(title: "剪藏标签搜索来源")
        clip.type = NoteTypes.clipID
        clip.body = "剪藏正文没有那两个字的标签。"
        clip.setTagNames(["速记"])
        clip = try repo.save(clip)
        let hits = try repo.searchHits("速记", types: [NoteTypes.clipID])
        XCTAssertEqual(hits.map(\.id), [clip.id])
        XCTAssertTrue(hits[0].summary.snippet.contains("速记"), hits[0].summary.snippet)
    }

    func testR06SearchPreservesFieldsStatusScopeAndKeyboardOrder() throws {
        let sourceA = try makeSource("来源排前面", body: "前面的引文。\n\n中间。\n\n后面的引文。")
        let sourceB = try makeSource("来源排后面", body: "另一篇的引文。")
        let first = try addAnnotation(to: sourceA, quote: "前面的引文", body: "第一条批注带关键词。")
        let second = try addAnnotation(to: sourceA, quote: "后面的引文", body: "第二条批注也带关键词。")
        let third = try addAnnotation(to: sourceB, quote: "另一篇的引文", body: "第三条批注带关键词。")
        // 让 third 变成待重新定位：原文还在但引文被改掉
        var editedB = try XCTUnwrap(try repo.note(id: sourceB.id))
        editedB.body = "引文已经被改掉了。"
        _ = try repo.save(editedB)

        let app = AppState(repo: repo)
        app.selectModule(.annotation)
        app.applyScope(.annotation(.bySource))
        let groups = app.annotationSourceGroups()
        let groupedOrder = groups.flatMap { $0.rows.map(\.id) }
        XCTAssertEqual(app.annotationRows().map(\.id), groupedOrder, "列表行顺序与按来源分组展开顺序一致（上下键同一路）")
        XCTAssertTrue(groupedOrder.contains(first.id))
        XCTAssertTrue(groupedOrder.contains(second.id))
        XCTAssertTrue(groupedOrder.contains(third.id))

        app.searchQuery = "关键词"
        let rows = app.annotationRows()
        XCTAssertEqual(Set(rows.map(\.id)), Set([first.id, second.id, third.id]))
        XCTAssertEqual(rows.map(\.id), app.visibleSummaries().map(\.id), "搜索命中顺序与 keyboard selection 的可见摘要一致")

        let pendingRow = try XCTUnwrap(rows.first { $0.id == third.id })
        XCTAssertEqual(pendingRow.placement, .pendingRelocation)
        XCTAssertTrue(pendingRow.detail.contains("待重新定位"), pendingRow.detail)
        XCTAssertTrue(pendingRow.detail.contains("命中正文"), pendingRow.detail)
        XCTAssertTrue(pendingRow.matchedLabels.contains("命中正文"))
        let context = try XCTUnwrap(pendingRow.searchContexts.first { $0.field == .body })
        XCTAssertTrue(context.context.contains("关键词"), context.context)
    }

    // MARK: - R06 搜索展示：254 pt 列表去重、保全关键词、搜索不自动切走

    /// 命中来源时上下文行已经给出完整「来源：…」，meta 不再重复来源串；状态与命中字段保留。
    func testR06SourceHitMetaSkipsRepeatedSourceWhenContextShowsIt() throws {
        let source = try makeSource("被删除的原文笔记", body: "引文在这里。\n\n别处。")
        let annotation = try addAnnotation(to: source, quote: "引文在这里", body: "批注正文。")
        // 让原文引文失效：状态变成「待重新定位」，验证去重后状态与命中字段仍保留。
        var edited = try XCTUnwrap(try repo.note(id: source.id))
        edited.body = "原文改掉了这段引文。"
        _ = try repo.save(edited)

        let app = AppState(repo: repo)
        app.selectModule(.annotation)
        app.searchQuery = "原文笔记"
        let row = try XCTUnwrap(app.annotationRows().first { $0.id == annotation.id })
        XCTAssertTrue(row.matchedLabels.contains("命中来源"), "\(row.matchedLabels)")
        XCTAssertTrue(row.detail.hasPrefix("命中来源"), row.detail)
        XCTAssertTrue(row.detail.contains("待重新定位"), "状态保留：\(row.detail)")
        XCTAssertFalse(row.detail.contains("来源："), "来源由上下文行给出，meta 不重复：\(row.detail)")
        let sourceContext = try XCTUnwrap(row.searchContexts.first { $0.field == .sourceTitle })
        XCTAssertTrue(sourceContext.display.hasPrefix("来源："), sourceContext.display)
        XCTAssertTrue(sourceContext.context.contains("原文笔记"), sourceContext.context)

        // 命中引文时来源不在命中上下文里，meta 仍保留来源。
        app.searchQuery = "引文在这里"
        let quoteRow = try XCTUnwrap(app.annotationRows().first { $0.id == annotation.id })
        XCTAssertTrue(quoteRow.matchedLabels.contains("命中引文"), "\(quoteRow.matchedLabels)")
        XCTAssertTrue(quoteRow.detail.contains("来源：被删除的原文笔记"), quoteRow.detail)
    }

    /// 长关键词前少留前导：254 pt 单行按约 16 字算，「正文：」+ 前导 + 整词不能把词挤出可视宽度。
    func testR06LongKeywordKeepsWholeTokenInsideNarrowListWidth() {
        let token = "集成唯一词121"
        let body = "第一句自测标题。正文\(token)\n第二行 [[自测目标]] #自测标签"
        let context = AnnotationBrowse.matchContext(in: body, query: token)
        XCTAssertTrue(context.contains(token), context)
        let display = "正文：" + context
        let found = (display as NSString).range(of: token)
        XCTAssertNotEqual(found.location, NSNotFound)
        XCTAssertLessThanOrEqual(
            NSMaxRange(found), 16,
            "关键词整词要落在前 16 字内，254 pt 列表单行不截掉它：\(display)"
        )
    }

    /// 搜索只过滤列表，不自动切走正在读的笔记；未保存正文与本地批注草稿都保留。
    /// 之后走正常结果选择路径（侧栏行 / 上下键都走 `app.select`）才打开实际命中项。
    func testR06SearchKeepsCurrentNoteThenNormalResultSelectionOpensHit() throws {
        let source = try makeSource("正在阅读的原文", body: "正在阅读的原文里有引文。")
        let reading = try addAnnotation(to: source, quote: "正在阅读的原文", body: "无关的阅读批注。")
        let hit = try addAnnotation(to: source, quote: "正在阅读的原文", body: "命中搜索词121的批注。")
        let app = AppState(repo: repo)
        app.selectModule(.annotation)
        app.applyScope(.annotation(.all))
        app.select(reading.id)
        app.bodyDidChange("阅读中的草稿正文还没保存。")
        let anchor = try captureAnchor(for: source, quote: "正在阅读的原文")
        app.stashAnnotationDraft("本地批注草稿", for: anchor)
        let beforeSelection = app.selection
        let beforeBody = app.current?.body

        app.searchQuery = "搜索词121"
        let rows = app.annotationRows()
        XCTAssertEqual(rows.map(\.id), [hit.id])
        XCTAssertEqual(app.selection, beforeSelection, "输入搜索词不自动切走正在读的笔记")
        XCTAssertEqual(app.current?.id, beforeSelection)
        XCTAssertEqual(app.current?.body, beforeBody, "尚未落库的正文草稿保留")
        XCTAssertEqual(app.restoreAnnotationDraft(for: anchor)?.body, "本地批注草稿", "本地批注草稿保留")

        // 键盘上下选择按屏幕行序走；当前选中不在命中里时 ↓ 落到首条命中。
        let target = RefinedSelection.step(current: app.selection, ids: rows.map(\.id), delta: 1)
        XCTAssertEqual(target, hit.id)
        app.select(try XCTUnwrap(target))
        XCTAssertEqual(app.selection, hit.id, "正常结果选择路径打开实际命中项")
        XCTAssertEqual(app.current?.id, hit.id)
        XCTAssertEqual(try repo.note(id: reading.id)?.body, "阅读中的草稿正文还没保存。", "显式换笔记前先把草稿落库")
    }

    // MARK: - R06 转为正式笔记：保留 ID / 双链 / 标签 / 出处

    func testR06ConvertAnnotationToNoteKeepsIdLinksTagsAndSource() throws {
        let target = try repo.create(title: "转换后仍指向的目标笔记")
        let source = try makeSource(
            "被批注的原文笔记标题",
            body: "原文第一段。\n\n批注转换后要保留的引文。\n\n原文尾段。"
        )
        let sourceBefore = try XCTUnwrap(try repo.note(id: source.id))
        let annotation = try repo.createAnnotation(
            anchor: try captureAnchor(for: source, quote: "批注转换后要保留的引文"),
            body: "批注正文链到 [[转换后仍指向的目标笔记]] 并带 #迁移标签。",
            title: "可转换为正式笔记的批注标题"
        )
        let annotationBody = annotation.body
        // 另一篇笔记指向这条批注：转换后 ID 不变，入链仍要解析
        var pointing = Note.draft(title: "指向批注的另一篇笔记")
        pointing.body = "引用 [[可转换为正式笔记的批注标题]]。"
        pointing = try repo.save(pointing)
        XCTAssertEqual(try repo.outgoing(from: pointing.id).first?.toId, annotation.id)
        XCTAssertEqual(try repo.outgoing(from: annotation.id).first?.toId, target.id)

        let converted = try repo.convertAnnotationToNote(id: annotation.id)

        XCTAssertEqual(converted.id, annotation.id, "ID 不变")
        XCTAssertEqual(converted.type, NoteTypes.noteID)
        XCTAssertEqual(converted.title, annotation.title)
        XCTAssertEqual(converted.body, annotationBody, "正文（含双链与标签）原样保留")
        XCTAssertEqual(try repo.note(id: source.id)?.body, sourceBefore.body, "原文不动")
        XCTAssertEqual(try repo.note(id: source.id)?.title, sourceBefore.title)

        // 出链与入链都保留
        XCTAssertEqual(try repo.outgoing(from: converted.id).compactMap(\.toId), [target.id])
        XCTAssertEqual(try repo.outgoing(from: converted.id).first?.status, .resolved)
        XCTAssertEqual(try repo.outgoing(from: pointing.id).first?.toId, converted.id)
        XCTAssertEqual(try repo.outgoing(from: pointing.id).first?.status, .resolved)
        XCTAssertEqual(try repo.backlinks(to: converted.id).map(\.sourceId), [pointing.id])

        // 标签仍从正文扫出来，并归到笔记类型范围
        XCTAssertTrue(try repo.allTags(types: [NoteTypes.noteID]).contains { $0.name == "迁移标签" })
        XCTAssertEqual(try repo.summaries(tagged: "迁移标签", types: [NoteTypes.noteID]).map(\.id), [converted.id])

        // 出处（annotation 段）留在文件里，转成 note 后按未知段保留；旧批注文件移走
        let notesURL = vault.url.appendingPathComponent("notes/\(converted.id).md")
        let annotationsURL = vault.url.appendingPathComponent("annotations/\(converted.id).md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: notesURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: annotationsURL.path))
        let text = try String(contentsOf: notesURL, encoding: .utf8)
        let decoded = try VaultFormat.decode(text)
        XCTAssertEqual(decoded.type, NoteTypes.noteID)
        let section = try XCTUnwrap(decoded.extra.sections[AnnotationFields.namespace])
        XCTAssertEqual(section[AnnotationFields.sourceId], source.id)
        XCTAssertEqual(section[AnnotationFields.sourceTitle], source.title)
        XCTAssertEqual(section[AnnotationFields.quote], "批注转换后要保留的引文")
        let anchor = try XCTUnwrap(annotation.annotationAnchor)
        XCTAssertEqual(section[AnnotationFields.prefix], anchor.prefix)
        XCTAssertEqual(section[AnnotationFields.suffix], anchor.suffix)
        XCTAssertEqual(section[AnnotationFields.location], String(anchor.location))
        XCTAssertEqual(section[AnnotationFields.length], String(anchor.length))

        XCTAssertNil(try repo.annotation(id: converted.id), "不再按批注列出")
        XCTAssertNoThrow(try repo.rebuildAllIndexes())
        XCTAssertTrue(try repo.search("迁移标签", types: [NoteTypes.noteID]).contains { $0.id == converted.id })
    }
}
