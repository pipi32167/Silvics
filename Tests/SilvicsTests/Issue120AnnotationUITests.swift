import XCTest
@testable import Silvics

/// issue #120 阶段 B：批注的界面状态、列表模型、高亮策略与右栏/模块数据。
///
/// 能纯函数 / 状态层验证的都放在这里；真实窗口、点击与截图由主 agent 验收（AN15 / AN17）。
@MainActor
final class Issue120AnnotationUITests: XCTestCase {

    private var vault: TempVault!
    private var db: AppDatabase!
    private var repo: GRDBNoteRepository!

    override func setUpWithError() throws {
        vault = TempVault("issue120-ui")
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

    // MARK: - 模块元数据、范围落盘与导航记忆

    func testAnnotationModuleMetadataAndScopeStorage() {
        let module = AppModule.annotation
        XCTAssertEqual(module.title, "批注")
        XCTAssertEqual(module.icon, "💬")
        XCTAssertEqual(module.shortcutKey, "6")
        XCTAssertEqual(module.shortcutLabel, "⌘6")
        XCTAssertEqual(AppModule.allCases, [.notes, .journal, .clips, .tasks, .other, .annotation])

        XCTAssertEqual(AnnotationScope.all.title, "全部")
        XCTAssertEqual(AnnotationScope.bySource.title, "按来源")
        XCTAssertEqual(AnnotationScope.pending.title, "待重新定位")
        XCTAssertEqual(AnnotationScope.tag("阅读").title, "#阅读")

        for scope in [AnnotationScope.all, .bySource, .pending, .tag("阅读:笔记")] {
            let wrapped = ModuleScope.annotation(scope)
            XCTAssertEqual(wrapped.module, .annotation)
            XCTAssertEqual(ModuleScope(storageValue: wrapped.storageValue), wrapped)
        }
        XCTAssertEqual(ModuleScope.annotation(.bySource).storageValue, "annotation:bySource")
        XCTAssertEqual(ModuleScope.annotation(.pending).storageValue, "annotation:pending")
        XCTAssertEqual(ModuleScope.annotation(.tag("阅读")).storageValue, "annotation:tag:阅读")

        var nav = NavigationState()
        XCTAssertEqual(nav.annotationScope, .all, "批注默认停在「全部」")
        nav.setScope(.annotation(.pending))
        XCTAssertEqual(nav.annotationScope, .all, "不在批注模块时范围改动被忽略")
        nav.enter(.annotation)
        nav.setScope(.annotation(.pending))
        nav.setSelection("a1")
        nav.setQuery("引文")
        XCTAssertEqual(nav.scope.title, "待重新定位")
        nav.enter(.notes)
        XCTAssertNil(nav.selection)
        nav.enter(.annotation)
        XCTAssertEqual(nav.annotationScope, .pending, "切走再切回保留范围")
        XCTAssertEqual(nav.selection, "a1")
        XCTAssertEqual(nav.query, "引文")
        nav.setQuery("")

        let snapshot = NavigationSettings.Snapshot(nav)
        var restored = NavigationState()
        snapshot.apply(to: &restored)
        XCTAssertEqual(restored, nav, "批注模块的范围与选中一起回读")
        XCTAssertEqual(snapshot.modules[AppModule.annotation.rawValue]?.scope, "annotation:pending")

        // 旧快照没有 annotation 键：回到默认「全部」，不影响别的模块
        let legacy = NavigationSettings.Snapshot(active: "notes", modules: [:])
        var legacyState = NavigationState()
        legacy.apply(to: &legacyState)
        XCTAssertEqual(legacyState.annotationScope, .all)
        XCTAssertEqual(legacyState.active, .notes)
    }

    // MARK: - 范围筛选：全部 / 按来源 / 待重新定位 / 标签隔离

    func testAnnotationModuleScopesCountsAndSourceGrouping() throws {
        let sourceA = try makeSource("来源甲", body: "第一段。\n\n被批注的引文甲。\n\n第二段。\n\n被批注的引文乙。\n\n尾段。")
        let sourceB = try makeSource("来源乙", body: "另一篇里有一段引文。")
        let sourceC = try makeSource("来源丙", body: "会被改掉的引文。")
        let sourceD = try makeSource("来源丁", body: "原文会被删除的引文。")
        let normal = try makeSource("带同名标签的普通笔记", body: "正文写 #批注甲 与 #普通标签。")

        let a = try addAnnotation(to: sourceA, quote: "引文甲", body: "对甲的批注 #批注甲")
        let b = try addAnnotation(to: sourceA, quote: "引文乙", body: "")
        let c = try addAnnotation(to: sourceB, quote: "另一篇里有一段引文", body: "另一条的批注 #批注乙")
        let d = try addAnnotation(to: sourceC, quote: "会被改掉的引文", body: "会失锚的批注")
        let e = try addAnnotation(to: sourceD, quote: "原文会被删除的引文", body: "来源删掉后独立保留")
        _ = normal

        // 原文丙删掉被批注的文字（原文还在，引文没了 → 待重新定位）
        var editedC = try XCTUnwrap(try repo.note(id: sourceC.id))
        editedC.body = "会被改掉的那句已经不存在。"
        _ = try repo.save(editedC)
        // 原文丁整篇删除（批注保留 → 原文已删除）
        try repo.delete(id: sourceD.id)

        let app = AppState(repo: repo)
        app.selectModule(.annotation)
        XCTAssertEqual(app.nav.active, .annotation)
        XCTAssertEqual(app.searchTypes, [NoteTypes.annotationID])
        XCTAssertEqual(app.annotationCount, 5)
        XCTAssertEqual(app.annotationPendingCount, 1, "只有原文还在但引文找不到的那条算待重新定位")
        XCTAssertEqual(app.annotationDeletedCount, 1)
        XCTAssertEqual(app.annotationPendingIds, [d.id])

        // 全部：五条都在（含纯高亮与原文已删除），行里带来源标题
        let allRows = app.annotationRows()
        XCTAssertEqual(Set(allRows.map(\.id)), Set([a.id, b.id, c.id, d.id, e.id]))
        let pureRow = try XCTUnwrap(allRows.first { $0.id == b.id })
        XCTAssertTrue(pureRow.detail.contains("纯高亮"), pureRow.detail)
        XCTAssertEqual(pureRow.detail, "纯高亮 · 引文乙 · 来源：来源甲", "摘要排在来源前")
        let deletedRow = try XCTUnwrap(allRows.first { $0.id == e.id })
        XCTAssertTrue(deletedRow.detail.contains("原文已删除"), deletedRow.detail)
        XCTAssertEqual(deletedRow.placement, .sourceDeleted)
        XCTAssertEqual(deletedRow.detail, "原文已删除 · 来源删掉后独立保留 · 来源：来源丁", "原文删了仍显示缓存的来源标题")

        // 按来源：按来源标题分组，组内按原文位置升序，行里不重复写「来源：」
        app.applyScope(.annotation(.bySource))
        let groups = app.annotationSourceGroups()
        XCTAssertEqual(groups.map(\.title), ["来源丁", "来源甲", "来源乙", "来源丙"].sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        })
        let groupA = try XCTUnwrap(groups.first { $0.id == sourceA.id })
        XCTAssertEqual(groupA.rows.map(\.id), [a.id, b.id], "组内按原文位置排序")
        XCTAssertFalse(groupA.rows.first?.detail.contains("来源：") ?? true, "分组标题已经写了来源")
        XCTAssertTrue(groupA.rows.first?.detail.contains("对甲的批注") ?? false)

        // 待重新定位：原文还在但 resolvedRange == nil 的那条
        app.applyScope(.annotation(.pending))
        XCTAssertEqual(app.visibleSummaries().map(\.id), [d.id])
        XCTAssertEqual(app.annotationRows().map(\.id), [d.id])
        XCTAssertEqual(app.annotationRows().first?.detail, "待重新定位 · 会失锚的批注 · 来源：来源丙")
        XCTAssertEqual(app.selection, d.id, "换范围后选中落到该范围第一条")

        // 标签：只认批注自己的标签，普通笔记里的同名标签不进批注标签表
        app.applyScope(.annotation(.tag("批注甲")))
        XCTAssertEqual(app.visibleSummaries().map(\.id), [a.id])
        XCTAssertEqual(app.annotationTags.map(\.name).sorted(), ["批注乙", "批注甲"].sorted())
        app.applyScope(.annotation(.tag("普通标签")))
        XCTAssertTrue(app.visibleSummaries().isEmpty, "切到别的类型的标签不能串进来")
        app.applyScope(.annotation(.tag("没有这个标签")))
        XCTAssertTrue(app.visibleSummaries().isEmpty)

        // 返回全部：五条 + 选中可还原
        app.applyScope(.annotation(.all))
        XCTAssertEqual(Set(app.visibleSummaries().map(\.id)), Set([a.id, b.id, c.id, d.id, e.id]))
        app.select(c.id)
        app.selectModule(.notes)
        app.selectModule(.annotation)
        XCTAssertEqual(app.selection, c.id, "批注模块记住上次选中")
    }

    // MARK: - 搜索命中字段文案与纯高亮过滤

    func testAnnotationSearchFieldsAndPureHighlightFiltering() throws {
        let source = try makeSource(
            "独特来源标题原文",
            body: "正文里有独特引文术语出现。"
        )
        let annotation = try repo.createAnnotation(
            anchor: try captureAnchor(for: source, quote: "独特引文术语"),
            body: "第一句做标题。命中正文关键词在此。"
        )
        let pure = try repo.createAnnotation(
            anchor: try captureAnchor(for: source, quote: "独特引文术语"),
            body: ""
        )

        let app = AppState(repo: repo)
        app.selectModule(.annotation)

        // 命中引文：标注「命中引文」并带来源
        app.searchQuery = "独特引文术语"
        let quoteRows = app.annotationRows()
        XCTAssertEqual(quoteRows.map(\.id), [annotation.id], "纯高亮默认不混入搜索结果")
        XCTAssertEqual(
            quoteRows[0].detail,
            "命中引文 · 来源：独特来源标题原文",
            "搜索行副信息保留命中字段/状态/来源；含关键词的上下文由 searchContexts 逐行给出"
        )
        XCTAssertTrue(quoteRows[0].detail.hasPrefix("命中引文"), quoteRows[0].detail)
        XCTAssertTrue(quoteRows[0].detail.contains("来源：独特来源标题原文"), quoteRows[0].detail)
        let quoteContext = try XCTUnwrap(quoteRows[0].searchContexts.first { $0.field == .quote })
        XCTAssertTrue(quoteContext.context.contains("独特引文术语"), quoteContext.context)

        // 命中来源
        app.searchQuery = "独特来源标题"
        let sourceRows = app.annotationRows()
        XCTAssertEqual(sourceRows.map(\.id), [annotation.id])
        XCTAssertTrue(sourceRows[0].detail.contains("命中来源"), sourceRows[0].detail)
        XCTAssertTrue(sourceRows[0].matchedLabels.contains("命中来源"))
        XCTAssertTrue(sourceRows[0].detail.hasPrefix("命中来源"), sourceRows[0].detail)
        XCTAssertFalse(sourceRows[0].detail.contains("来源："), "命中来源的上下文行已经给出来源，meta 不再重复：\(sourceRows[0].detail)")
        let sourceContext = try XCTUnwrap(sourceRows[0].searchContexts.first { $0.field == .sourceTitle })
        XCTAssertTrue(sourceContext.context.contains("独特来源标题"), sourceContext.context)

        // 命中正文
        app.searchQuery = "命中正文关键词"
        let bodyRows = app.annotationRows()
        XCTAssertEqual(bodyRows.map(\.id), [annotation.id])
        XCTAssertTrue(bodyRows[0].detail.contains("命中正文"), bodyRows[0].detail)

        // 命中标题
        app.searchQuery = "第一句做标题"
        XCTAssertTrue(app.annotationRows().first?.matchedLabels.contains("命中标题") ?? false)

        // 纯高亮：只命中引文但不混进搜索；空查询的「全部」仍列出
        app.searchQuery = "独特引文术语"
        XCTAssertFalse(app.annotationRows().contains { $0.id == pure.id })
        app.searchQuery = ""
        XCTAssertTrue(app.annotationRows().contains { $0.id == pure.id })
        let pureRow = try XCTUnwrap(app.annotationRows().first { $0.id == pure.id })
        XCTAssertTrue(pureRow.detail.contains("纯高亮"), pureRow.detail)
    }

    // MARK: - 标题规则（截断计入省略号 ≤ 40）

    func testAnnotationTitleTruncatesWithinFortyCharacters() {
        let long = String(repeating: "长", count: 60)
        let title = AnnotationTitle.fromBody(long, quote: "引文")
        XCTAssertEqual(title.count, AnnotationTitle.maxLength, "省略号计入 40 字")
        XCTAssertTrue(title.hasSuffix("…"))
        XCTAssertEqual(title.count, 40)

        let justFit = String(repeating: "短", count: 40)
        XCTAssertEqual(AnnotationTitle.fromBody(justFit, quote: ""), justFit, "正好 40 字不截断")

        XCTAssertEqual(AnnotationTitle.fromBody("首句结束。第二句。", quote: "引文"), "首句结束")
        XCTAssertEqual(AnnotationTitle.fromBody("", quote: "只有引文"), "只有引文")
        XCTAssertEqual(AnnotationTitle.fromBody("", quote: ""), AnnotationTitle.fallback)
    }

    func testAnnotationTitleStaysStableWhenBodyEditedAndCanBeRenamed() throws {
        let source = try makeSource("标题稳定原文", body: "一段被批注的文字。")
        let annotation = try addAnnotation(to: source, quote: "被批注的文字", body: "初始标题句。后面的说明。")
        XCTAssertEqual(annotation.title, "初始标题句")

        let app = AppState(repo: repo)
        app.select(annotation.id)
        _ = app.saveAnnotationBody(id: annotation.id, body: "完全改写的正文。")
        XCTAssertEqual(try repo.annotation(id: annotation.id)?.title, "初始标题句", "改正文不自动改标题")

        // 手动改标题走既有重命名（批注标题可改；不套笔记的断言校验）
        let error = app.rename(newTitle: "好")
        XCTAssertNil(error, "批注标题允许短句，不套笔记的 4 字校验")
        XCTAssertEqual(try repo.annotation(id: annotation.id)?.title, "好")
    }

    // MARK: - 锚点评分新规则（旧位置命中另一处相同文本仍按上下文）

    func testAnchorScoringPrefersContextWhenOldLocationHitsAnotherDuplicate() throws {
        let original = "AA\n\nQQ\n\nBB"
        let source = try makeSource("重复段落整体后移", body: original)
        let oldRange = (original as NSString).range(of: "QQ")
        XCTAssertEqual(oldRange.location, 4)
        let anchor = try XCTUnwrap(AnnotationAnchor.capture(
            in: original, range: oldRange, sourceId: source.id, sourceTitle: source.title
        ))

        // 前置一段新内容，再把「AA…QQ…BB」整段重复一次：
        // 新正文里旧位置 4 恰好仍是「QQ」，但它前面的上下文是 XX\n\n，不是 AA\n\n。
        let shifted = "XX\n\nQQ\n\nAA\n\nQQ\n\nBB"
        let shiftedNS = shifted as NSString
        XCTAssertEqual(shiftedNS.substring(with: NSRange(location: 4, length: 2)), "QQ", "夹具：旧位置仍命中另一处相同文本")
        let expected = shiftedNS.range(of: "QQ", options: .backwards)
        XCTAssertEqual(expected.location, 12, "夹具：原来那处整体后移到 12")
        XCTAssertEqual(anchor.resolvedRange(in: shifted), expected, "上下文分高的那处胜出，不是旧位置恰好压住的那处")

        // 没有上下文线索时退回「离旧位置更近」；同距离取靠前。
        let noContext = AnnotationAnchor(
            sourceId: source.id, sourceTitle: source.title, quote: "QQ",
            prefix: "", suffix: "", location: 12, length: 2
        )
        XCTAssertEqual(noContext.resolvedRange(in: shifted), NSRange(location: 12, length: 2))
        let tie = AnnotationAnchor(
            sourceId: source.id, sourceTitle: source.title, quote: "QQ",
            prefix: "", suffix: "", location: 8, length: 2
        )
        XCTAssertEqual(tie.resolvedRange(in: shifted), NSRange(location: 4, length: 2),
                       "4 与 12 到 8 等距，再平手取靠前的那一处")
    }

    // MARK: - 定位状态与组字高亮策略（AN16 纯函数部分）

    func testAnnotationPlacementAndComposingHighlightPolicy() throws {
        let source = try makeSource("高亮策略原文", body: "第一段。\n\n高亮引文。\n\n尾段。")
        let anchor = try captureAnchor(for: source, quote: "高亮引文")
        let located = try XCTUnwrap(anchor.resolvedRange(in: source.body))
        XCTAssertEqual(anchor.placement(in: source.body), .located(located))
        XCTAssertEqual(anchor.placement(in: "第一段。\n\n尾段。"), .pendingRelocation)
        XCTAssertEqual(anchor.placement(in: nil), .sourceDeleted)

        let ranges = AnnotationHighlights.ranges(anchors: [anchor], in: source.body, isComposing: false)
        XCTAssertEqual(ranges, [located])

        // 组字期间隐藏：不按旧偏移画到一半拼音上
        XCTAssertEqual(
            AnnotationHighlights.ranges(anchors: [anchor], in: source.body, isComposing: true),
            [],
            "组字期间高亮隐藏，组字结束后由补排恢复"
        )

        // 组字结束后按新正文重算并恢复
        let moved = "新加的开头一段。\n\n" + source.body
        let movedRange = (moved as NSString).range(of: "高亮引文")
        XCTAssertNotEqual(movedRange.location, located.location)
        XCTAssertEqual(
            AnnotationHighlights.ranges(anchors: [anchor], in: moved, isComposing: false),
            [movedRange]
        )

        // 失锚不画
        XCTAssertEqual(
            AnnotationHighlights.ranges(anchors: [anchor], in: "引文被删掉了", isComposing: false),
            []
        )
        // 多条按位置升序
        let second = try captureAnchor(for: source, quote: "第一段")
        let sorted = AnnotationHighlights.ranges(
            anchors: [anchor, second], in: source.body, isComposing: false
        )
        XCTAssertEqual(sorted.map(\.location), sorted.map(\.location).sorted())
        XCTAssertEqual(sorted.count, 2)
    }

    // MARK: - 右栏数据与批注动作

    func testAnnotationPanelDataEditingDeletingAndConverting() throws {
        let source = try makeSource("批注面板原文", body: "开头。\n\n靠前的引文。\n\n靠后的引文。\n\n结尾。")
        let later = try addAnnotation(to: source, quote: "靠后的引文", body: "后一条的批注。")
        let earlier = try addAnnotation(to: source, quote: "靠前的引文", body: "")
        let short = try addAnnotation(to: source, quote: "靠后的引文", body: "好。", backwards: false)

        let app = AppState(repo: repo)
        app.select(source.id)

        // 按原文位置升序，纯高亮也列出来
        let list = app.annotations(forSource: source.id)
        XCTAssertEqual(list.map(\.id).first, earlier.id, "靠前的引文排在前面")
        XCTAssertTrue(list.contains { $0.id == later.id })
        XCTAssertEqual(app.annotationAnchors(forSource: source.id).count, list.count)

        // 纯高亮补写正文，再清空回到纯高亮
        let filled = try XCTUnwrap(app.saveAnnotationBody(id: earlier.id, body: "补写的批注正文。"))
        XCTAssertEqual(filled.body, "补写的批注正文。")
        XCTAssertFalse(filled.isPureHighlight)
        XCTAssertEqual(app.annotationNotes.first { $0.id == earlier.id }?.body, "补写的批注正文。")
        let emptied = try XCTUnwrap(app.saveAnnotationBody(id: earlier.id, body: "  \n"))
        XCTAssertEqual(emptied.body, "")
        XCTAssertTrue(emptied.isPureHighlight, "留空回到纯高亮")

        // 删除只删批注，不动原文
        app.deleteAnnotation(id: short.id)
        XCTAssertNil(try repo.annotation(id: short.id))
        XCTAssertNotNil(try repo.note(id: source.id))
        XCTAssertFalse(app.annotationNotes.contains { $0.id == short.id })

        // 标题不合规的批注转笔记：报原因、保留原件
        let bad = try repo.createAnnotation(
            anchor: try captureAnchor(for: source, quote: "靠后的引文"),
            body: "好。",
            title: "好"
        )
        let failed = app.convertAnnotationToNoteWithError(id: bad.id)
        XCTAssertNil(failed.note)
        XCTAssertTrue(failed.error?.contains("至少 4 个字") ?? false, "\(failed.error ?? "nil")")
        XCTAssertEqual(try repo.annotation(id: bad.id)?.type, NoteTypes.annotationID, "失败时保留原件")

        // 合规标题：转成普通笔记，不再出现在批注列表
        let valid = try repo.createAnnotation(
            anchor: try captureAnchor(for: source, quote: "靠后的引文"),
            body: "这条批注可以正常转为笔记。",
            title: "可以转为笔记的批注标题"
        )
        let converted = try XCTUnwrap(app.convertAnnotationToNote(id: valid.id))
        XCTAssertEqual(converted.type, NoteTypes.noteID)
        XCTAssertEqual(converted.id, valid.id)
        XCTAssertFalse(app.annotationNotes.contains { $0.id == valid.id })
        XCTAssertNil(try repo.annotation(id: valid.id))

        // 独立打开批注：切到批注模块并选中它
        app.openAnnotation(id: later.id)
        XCTAssertEqual(app.nav.active, .annotation)
        XCTAssertEqual(app.selection, later.id)
        XCTAssertEqual(app.current?.id, later.id)
    }

    func testAnnotationQuickOpenAndModuleRouting() throws {
        let source = try makeSource("快速打开原文", body: "一段会被批注的文字。")
        let annotation = try addAnnotation(to: source, quote: "会被批注的文字", body: "快速打开批注的正文。")

        XCTAssertEqual(AppState.module(forNoteType: NoteTypes.annotationID), .annotation)
        XCTAssertEqual(AppState.module(forNoteType: NoteTypes.otherID), .other)
        XCTAssertEqual(AppState.module(forNoteType: NoteTypes.noteID), .notes)
        XCTAssertEqual(AppState.allScope(for: .annotation), .annotation(.all))

        let app = AppState(repo: repo)
        XCTAssertEqual(app.nav.active, .notes)
        let item = QuickOpenItem(
            id: annotation.id,
            title: annotation.title,
            status: annotation.status,
            backlinkCount: 0,
            tags: [],
            type: NoteTypes.annotationID
        )
        app.openQuickOpenItem(item)
        XCTAssertEqual(app.nav.active, .annotation, "⌘P 打开批注要落到批注模块")
        XCTAssertEqual(app.nav.annotationScope, .all)
        XCTAssertEqual(app.selection, annotation.id)
        XCTAssertEqual(app.current?.id, annotation.id)
        XCTAssertTrue(app.visibleSummaries().contains { $0.id == annotation.id })
    }

    /// 正文里的 `[[批注标题]]` 点开时不能只 `select`：批注不在笔记模块里，
    /// 要切到批注模块并落到「全部」，与 `⌘P` 打开批注同一条路。
    func testOpenTitleRoutesAnnotationToAnnotationModule() throws {
        let source = try makeSource("引用批注的原文", body: "一段会被批注的文字。")
        let annotation = try addAnnotation(to: source, quote: "会被批注的文字", body: "被正文链接的批注。")

        let app = AppState(repo: repo)
        // 批注模块先停在别的范围，再从笔记模块点引用，验证范围会被拉回「全部」。
        app.selectModule(.annotation)
        app.applyScope(.annotation(.tag("没有这个标签")))
        app.selectModule(.notes)
        app.select(source.id)
        app.searchQuery = "搜不到批注的关键词"

        app.openTitle(annotation.title)

        XCTAssertEqual(app.nav.active, .annotation, "点 [[批注标题]] 要切到批注模块")
        XCTAssertEqual(app.nav.annotationScope, .all, "批注不在当前范围时要落到「全部」")
        XCTAssertEqual(app.searchQuery, "")
        XCTAssertEqual(app.selection, annotation.id)
        XCTAssertEqual(app.current?.id, annotation.id)
        XCTAssertTrue(app.visibleSummaries().contains { $0.id == annotation.id })

        // 普通笔记的引用仍只 select，不换模块。
        app.selectModule(.notes)
        app.openTitle(source.title)
        XCTAssertEqual(app.nav.active, .notes)
        XCTAssertEqual(app.selection, source.id)
    }

    // MARK: - 列表模型与右栏格式

    func testAnnotationBrowseFormatAndSourceGroups() {
        let pending = AnnotationBrowse.detail(
            quote: "引文片段", body: "", sourceTitle: "来源标题",
            placement: .pendingRelocation, matchedLabels: [], groupedBySource: false
        )
        XCTAssertEqual(pending, "待重新定位 · 纯高亮 · 引文片段 · 来源：来源标题", "摘要排在来源前")
        XCTAssertTrue(pending.contains("待重新定位"), pending)
        XCTAssertTrue(pending.contains("纯高亮"), pending)
        XCTAssertTrue(pending.contains("来源：来源标题"), pending)
        XCTAssertTrue(pending.contains("引文片段"), pending)

        let hit = AnnotationBrowse.detail(
            quote: "引文片段", body: "批注正文", sourceTitle: "来源标题",
            placement: .located(NSRange(location: 0, length: 1)),
            matchedLabels: ["命中引文"], groupedBySource: true
        )
        XCTAssertEqual(hit, "命中引文 · 批注正文")
        XCTAssertTrue(hit.contains("命中引文"), hit)
        XCTAssertFalse(hit.contains("来源："), "按来源分组时不重复写来源")
        XCTAssertTrue(hit.contains("批注正文"), hit)

        // 顺序固定：命中字段 → 状态 → 摘要 → 来源
        let ordered = AnnotationBrowse.detail(
            quote: "引文片段", body: "批注正文", sourceTitle: "来源标题",
            placement: .pendingRelocation, matchedLabels: ["命中来源"], groupedBySource: false
        )
        XCTAssertEqual(ordered, "命中来源 · 待重新定位 · 批注正文 · 来源：来源标题")

        let rows = [
            AnnotationListRow(id: "b", title: "第二", detail: "", sourceId: "s1", sourceTitle: "Beta", location: 20, placement: .pendingRelocation, matchedLabels: []),
            AnnotationListRow(id: "a", title: "第一", detail: "", sourceId: "s1", sourceTitle: "Beta", location: 10, placement: .pendingRelocation, matchedLabels: []),
            AnnotationListRow(id: "c", title: "丙", detail: "", sourceId: "s2", sourceTitle: "Alpha", location: 5, placement: .pendingRelocation, matchedLabels: []),
        ]
        let groups = AnnotationBrowse.sourceGroups(rows)
        XCTAssertEqual(groups.map(\.id), ["s2", "s1"], "组按来源标题排序")
        XCTAssertEqual(groups[1].rows.map(\.id), ["a", "b"], "组内按原文位置升序")

        XCTAssertFalse(RefinedPanelFormat.annotationTime(0).isEmpty)
    }

    /// 来源条三态：状态文案（待重新定位 / 原文已删除）都只出现一次。
    func testAnnotationSourceBarShowsStatusOnce() {
        XCTAssertEqual(
            AnnotationSourceBar.sourceLine("已被删除的原文笔记", placement: .sourceDeleted),
            "已被删除的原文笔记",
            "原文已删除由右侧状态给出，左侧不再重复"
        )
        XCTAssertFalse(
            AnnotationSourceBar.sourceLine("来源标题", placement: .sourceDeleted).contains("原文已删除")
        )
        XCTAssertEqual(
            AnnotationSourceBar.sourceLine("", placement: .sourceDeleted),
            "来源",
            "没有来源标题时退回「来源」，仍不重复状态"
        )
        XCTAssertEqual(
            AnnotationSourceBar.sourceLine("会被改写的原文笔记", placement: .pendingRelocation),
            "会被改写的原文笔记 · 待重新定位",
            "待重新定位右侧是回到原文动作，状态只在这里出现一次"
        )
        XCTAssertEqual(
            AnnotationSourceBar.sourceLine("来源标题", placement: .located(NSRange(location: 0, length: 1))),
            "来源标题"
        )
    }

    func testRefinedPanelAnnotationTabMetadataAndPersistence() {
        XCTAssertEqual(RefinedPanelTab.allCases, [.links, .outline, .annotations, .ai])
        XCTAssertEqual(
            RefinedPanelTab.annotations,
            RefinedPanelTab.tab(for: .annotations)
        )
        XCTAssertEqual(RefinedPanelTab.annotations.title, "批注")
        XCTAssertEqual(RefinedPanelTab.annotations.symbolName, "text.bubble")
        XCTAssertTrue(RefinedPanelTab.annotations.help.contains("批注"))
        XCTAssertEqual(RefinedPanelTab.annotations.title(for: .notes), "批注")

        var settings = AISettings()
        settings.panelTab = AISettings.PanelTab.annotations.rawValue
        XCTAssertEqual(settings.repaired().panel, .annotations, "右栏页签选择可落盘并读回")
        XCTAssertEqual(AISettings.PanelTab.annotations.rawValue, "annotations")
    }

    // MARK: - 引文跳转与状态提示（AN15 数据路径）

    func testJumpToAnnotationSelectsResolvedRangeAndNotifiesWhenInvalid() throws {
        let source = try makeSource("跳转原文", body: "第一段。\n\n要跳过去的引文。\n\n尾段。")
        let annotation = try addAnnotation(to: source, quote: "要跳过去的引文", body: "跳转测试用。")
        let app = AppState(repo: repo)
        app.select(source.id)
        XCTAssertTrue(app.jumpToAnnotation(id: annotation.id))
        let expected = (source.body as NSString).range(of: "要跳过去的引文")
        let jump = try XCTUnwrap(app.annotationJump)
        XCTAssertEqual(jump.source, source.body)
        XCTAssertEqual(jump.location, expected.location)
        XCTAssertEqual(jump.length, expected.length, "跳转要带着引文长度，把整段选出来")
        XCTAssertTrue(jump.movesCaret)
        app.clearAnnotationJump()
        XCTAssertNil(app.annotationJump)

        // 引文被删掉：锚点失效，只提示，不产生跳转到错误位置
        var edited = try XCTUnwrap(try repo.note(id: source.id))
        edited.body = "第一段。\n\n引文没了。\n\n尾段。"
        _ = try repo.save(edited)
        app.loadAll()
        app.select(source.id)
        XCTAssertFalse(app.jumpToAnnotation(id: annotation.id))
        XCTAssertNil(app.annotationJump, "锚点失效时不能跳转")
        XCTAssertTrue(app.statusMessage?.contains("待重新定位") ?? false, app.statusMessage ?? "nil")
    }

    // MARK: - 高亮配色（AN17 对比度）

    func testAnnotationHighlightTokensDefineLightDarkAndKeepBarContrast() {
        func luminance(_ color: NSColor) -> CGFloat {
            let rgb = color.usingColorSpace(.sRGB) ?? color
            func channel(_ value: CGFloat) -> CGFloat {
                value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channel(rgb.redComponent)
                + 0.7152 * channel(rgb.greenComponent)
                + 0.0722 * channel(rgb.blueComponent)
        }
        func contrast(_ a: NSColor, _ b: NSColor) -> CGFloat {
            let left = luminance(a)
            let right = luminance(b)
            return (max(left, right) + 0.05) / (min(left, right) + 0.05)
        }
        for theme in AppearanceSettings.ThemeColor.allCases {
            let palette = theme.palette
            let lightFill = Tokens.annotationHighlightColor(palette, dark: false)
            let darkFill = Tokens.annotationHighlightColor(palette, dark: true)
            XCTAssertNotEqual(lightFill, palette.paper(false), "\(theme) 浅色批注底色要不同于纸面")
            XCTAssertNotEqual(darkFill, palette.paper(true), "\(theme) 深色批注底色要不同于纸面")
            XCTAssertNotEqual(lightFill, darkFill, "\(theme) 深浅色各有一套取值")
            // 左缘 2 pt 主题色标记承担「看得出这里有批注」的图形线索：对纸面至少 3∶1
            XCTAssertGreaterThanOrEqual(
                contrast(palette.accent(false), palette.paper(false)), 3.0,
                "\(theme) 浅色批注标记对纸面 3∶1"
            )
            XCTAssertGreaterThanOrEqual(
                contrast(palette.accent(true), palette.paper(true)), 3.0,
                "\(theme) 深色批注标记对纸面 3∶1"
            )
            // 底色与纸面要能区分（图形可辨即可，底色本身是柔和的语义色）
            XCTAssertGreaterThanOrEqual(
                contrast(lightFill, palette.paper(false)), 1.08,
                "\(theme) 浅色批注底色对纸面可分辨"
            )
            XCTAssertGreaterThanOrEqual(
                contrast(darkFill, palette.paper(true)), 1.08,
                "\(theme) 深色批注底色对纸面可分辨"
            )
        }
    }
}
