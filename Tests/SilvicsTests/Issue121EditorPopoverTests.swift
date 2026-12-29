import AppKit
import XCTest
@testable import Silvics

/// issue #121 编辑器侧：选区锚点、浮层布局、就地输入与查看状态机。
///
/// 这一层不依赖真实窗口：动作全部用可注入闭包替代存储与 AI 面板，验证
/// R01–R05 的交互契约（保存/取消/Esc/失败重试/重叠/纯高亮区分/未接线禁用）。
@MainActor
final class Issue121EditorPopoverTests: XCTestCase {

    // MARK: - 夹具

    private let sourceText = "第一段。\n被选中的文字在这里。\n最后一段。"

    private func makeSelection(
        quote: String = "被选中的文字",
        sourceId: String = "note-1",
        sourceTitle: String = "来源标题",
        text: String? = nil
    ) throws -> AnnotationSelection {
        let body = text ?? sourceText
        let ns = body as NSString
        let range = ns.range(of: quote)
        XCTAssertNotEqual(range.location, NSNotFound, "夹具里找不到引文 \(quote)")
        return try XCTUnwrap(AnnotationSelection.capture(
            text: body, range: range, sourceId: sourceId, sourceTitle: sourceTitle
        ))
    }

    private func makeMark(
        id: String,
        quote: String = "被选中的文字",
        body: String,
        location: Int? = nil
    ) throws -> EditorAnnotationMark {
        let selection = try makeSelection(quote: quote)
        var anchor = selection.anchor
        if let location {
            anchor = AnnotationAnchor(
                sourceId: anchor.sourceId,
                sourceTitle: anchor.sourceTitle,
                quote: anchor.quote,
                prefix: anchor.prefix,
                suffix: anchor.suffix,
                location: location,
                length: anchor.length
            )
        }
        let range = anchor.resolvedRange(in: sourceText) ?? selection.range
        return EditorAnnotationMark(
            id: id,
            anchor: anchor,
            range: range,
            title: "批注标题",
            body: body,
            placement: .located(range)
        )
    }

    private func showToolbar(
        _ controller: AnnotationPopoverController,
        selection: AnnotationSelection
    ) {
        controller.showToolbar(
            selection: selection,
            anchorRect: NSRect(x: 120, y: 240, width: 120, height: 20),
            viewportWidth: 640,
            visibleFrame: NSRect(x: 0, y: 0, width: 1280, height: 800),
            returnFocus: nil
        )
    }

    // MARK: - R01 选区快照与布局

    func testSelectionCaptureUsesCurrentSnapshotAndUTF16Range() throws {
        let text = "开头🙂甲乙丙\n尾段"
        let ns = text as NSString
        let range = ns.range(of: "甲乙丙")
        let selection = try XCTUnwrap(AnnotationSelection.capture(
            text: text, range: range, sourceId: "n9", sourceTitle: "带😀标题"
        ))
        XCTAssertEqual(selection.sourceId, "n9")
        XCTAssertEqual(selection.sourceTitle, "带😀标题")
        XCTAssertEqual(selection.range, range)
        XCTAssertEqual(selection.quote, "甲乙丙")
        XCTAssertEqual(selection.anchor.quote, "甲乙丙")
        XCTAssertEqual(selection.anchor.location, range.location)
        XCTAssertEqual(selection.anchor.length, range.length)
        XCTAssertEqual(selection.anchor.sourceId, "n9")
        XCTAssertEqual(selection.anchor.sourceTitle, "带😀标题")
        XCTAssertEqual(selection.anchor.prefix, "开头🙂")
        XCTAssertEqual(selection.anchor.suffix, "\n尾段")

        // 空白、空 ID、越界、空区间都不成立
        let blanks = ns.range(of: "\n")
        XCTAssertNil(AnnotationSelection.capture(text: text, range: blanks, sourceId: "n9", sourceTitle: "t"))
        XCTAssertNil(AnnotationSelection.capture(text: text, range: NSRange(location: 0, length: 0), sourceId: "n9", sourceTitle: "t"))
        XCTAssertNil(AnnotationSelection.capture(text: text, range: range, sourceId: "", sourceTitle: "t"))
        XCTAssertNil(AnnotationSelection.capture(text: text, range: NSRange(location: ns.length, length: 2), sourceId: "n9", sourceTitle: "t"))
    }

    func testCapturedAnchorDoesNotFollowLaterTextEdits() throws {
        let selection = try makeSelection(quote: "被选中的文字")
        var edited = sourceText.replacingOccurrences(of: "第一段。", with: "已经改掉的第一段。")
        edited += "\n补充。"
        XCTAssertEqual(selection.anchor.quote, "被选中的文字", "锚点来自采集时的原文快照")
        let resolved = try XCTUnwrap(selection.anchor.resolvedRange(in: edited))
        XCTAssertEqual((edited as NSString).substring(with: resolved), "被选中的文字")
        XCTAssertFalse(selection.anchor.prefix.contains("已经改掉"), "旧前缀留在锚点快照里，由定位逻辑按上下文择优")
    }

    func testLayoutAvoidsEdgesAndWindowWidth() {
        let visible = NSRect(x: 0, y: 0, width: 900, height: 600)
        let size = NSSize(width: 292, height: 40)

        // 中间：贴在选区下方
        let middle = AnnotationPopoverLayout.origin(
            anchor: NSRect(x: 400, y: 300, width: 100, height: 18),
            size: size, visibleFrame: visible
        )
        XCTAssertLessThanOrEqual(middle.y + size.height, 300)
        XCTAssertGreaterThanOrEqual(middle.y, AnnotationPopoverLayout.screenMargin)
        XCTAssertGreaterThanOrEqual(middle.x, AnnotationPopoverLayout.screenMargin)
        XCTAssertLessThanOrEqual(middle.x + size.width, visible.maxX - AnnotationPopoverLayout.screenMargin)

        // 贴底：翻到选区上方
        let bottom = AnnotationPopoverLayout.origin(
            anchor: NSRect(x: 100, y: 10, width: 80, height: 18),
            size: size, visibleFrame: visible
        )
        XCTAssertGreaterThanOrEqual(bottom.y, 28, "底下放不下要翻到选区上面")
        XCTAssertLessThanOrEqual(bottom.y + size.height, visible.maxY)

        // 贴右：不越出屏幕右边
        let right = AnnotationPopoverLayout.origin(
            anchor: NSRect(x: 860, y: 300, width: 30, height: 18),
            size: size, visibleFrame: visible
        )
        XCTAssertLessThanOrEqual(right.x + size.width, visible.maxX - AnnotationPopoverLayout.screenMargin)

        // 窄窗 / 窄屏：宽度按可见屏与正文可见宽夹住
        let narrowVisible = NSRect(x: 0, y: 0, width: 280, height: 500)
        let narrowWidth = AnnotationPopoverLayout.width(preferred: 340, viewportWidth: 260, visibleFrame: narrowVisible)
        XCTAssertLessThanOrEqual(narrowWidth, 280 - AnnotationPopoverLayout.screenMargin * 2)
        XCTAssertGreaterThanOrEqual(narrowWidth, 220)
        let narrowOrigin = AnnotationPopoverLayout.origin(
            anchor: NSRect(x: 230, y: 200, width: 40, height: 18),
            size: NSSize(width: narrowWidth, height: 150),
            visibleFrame: narrowVisible
        )
        XCTAssertGreaterThanOrEqual(narrowOrigin.x, AnnotationPopoverLayout.screenMargin)
        XCTAssertLessThanOrEqual(narrowOrigin.x + narrowWidth, narrowVisible.maxX - AnnotationPopoverLayout.screenMargin)

        XCTAssertLessThan(
            AnnotationPopoverLayout.composerHeight(isExpanded: false, visibleFrame: visible),
            AnnotationPopoverLayout.composerHeight(isExpanded: true, visibleFrame: visible),
            "展开后输入区变高"
        )
        XCTAssertGreaterThan(
            AnnotationPopoverLayout.viewerHeight(rowCount: 2, visibleFrame: visible),
            AnnotationPopoverLayout.viewerHeight(rowCount: 1, visibleFrame: visible),
            "多条重叠按行数增高"
        )
        XCTAssertLessThanOrEqual(
            AnnotationPopoverLayout.viewerHeight(rowCount: 20, visibleFrame: visible),
            AnnotationPopoverLayout.viewerMaxHeight
        )
    }

    // MARK: - R01/R02 工具栏动作

    func testToolbarHighlightSavesImmediatelyAndDoesNotDuplicate() throws {
        let selection = try makeSelection()
        var highlights: [AnnotationAnchor] = []
        var annotations: [(AnnotationSaveTarget, String)] = []
        var actions = AnnotationEditorActions()
        actions.saveHighlight = { anchor in
            highlights.append(anchor)
            return .saved(id: "h1")
        }
        actions.saveAnnotation = { target, body in
            annotations.append((target, body))
            return .saved(id: "a1")
        }
        let controller = AnnotationPopoverController(actions: actions)
        addTeardownBlock { controller.teardown() }

        showToolbar(controller, selection: selection)
        XCTAssertEqual(controller.mode, .toolbar)
        XCTAssertTrue(controller.isPanelVisible, "有效选区松开鼠标要显示浮动工具栏")
        XCTAssertTrue(controller.performHighlight())
        XCTAssertEqual(highlights.count, 1)
        XCTAssertEqual(highlights.first, selection.anchor)
        XCTAssertEqual(controller.mode, .hidden, "高亮保存后收起工具栏")
        XCTAssertFalse(controller.isPanelVisible)
        XCTAssertFalse(controller.performHighlight(), "重复提交不再产生第二条记录")
        XCTAssertEqual(highlights.count, 1)
        XCTAssertTrue(annotations.isEmpty, "高亮不打开批注输入，也不写正文")
    }

    func testToolbarHighlightFailureKeepsToolbarAndRetries() throws {
        let selection = try makeSelection()
        var attempts = 0
        var actions = AnnotationEditorActions()
        actions.saveHighlight = { _ in
            attempts += 1
            if attempts == 1 { return .failed(message: "磁盘已满") }
            return .saved(id: "h1")
        }
        let controller = AnnotationPopoverController(actions: actions)
        addTeardownBlock { controller.teardown() }
        showToolbar(controller, selection: selection)

        XCTAssertFalse(controller.performHighlight())
        XCTAssertEqual(controller.mode, .toolbar, "失败保留工具栏")
        XCTAssertTrue(controller.lastErrorMessage?.contains("磁盘已满") ?? false)
        XCTAssertTrue(controller.performHighlight(), "同一选区可以直接重试")
        XCTAssertEqual(attempts, 2)
        XCTAssertEqual(controller.mode, .hidden)
    }

    func testToolbarAskAIOnlyQuotesExplicitlyAndDoesNotSave() throws {
        let selection = try makeSelection()
        var asked: [AnnotationAnchor] = []
        var highlightCalls = 0
        var actions = AnnotationEditorActions()
        actions.askAI = { anchor in asked.append(anchor) }
        actions.saveHighlight = { _ in highlightCalls += 1; return .saved(id: "x") }
        let controller = AnnotationPopoverController(actions: actions)
        addTeardownBlock { controller.teardown() }
        showToolbar(controller, selection: selection)

        controller.performAskAI()
        XCTAssertEqual(asked, [selection.anchor])
        XCTAssertEqual(highlightCalls, 0)
        XCTAssertEqual(controller.mode, .hidden)
    }

    func testToolbarCopyCopiesOriginalSelectionExactly() throws {
        let text = "前文\n  保留前后空白  \n后文"
        let ns = text as NSString
        let range = ns.range(of: "  保留前后空白  ")
        let selection = try XCTUnwrap(AnnotationSelection.capture(
            text: text, range: range, sourceId: "n", sourceTitle: "t"
        ))
        var copied: [String] = []
        var actions = AnnotationEditorActions()
        actions.copyText = { copied.append($0) }
        let controller = AnnotationPopoverController(actions: actions)
        addTeardownBlock { controller.teardown() }
        showToolbar(controller, selection: selection)

        controller.performCopy()
        XCTAssertEqual(copied, ["  保留前后空白  "])
        XCTAssertEqual(controller.mode, .hidden)
    }

    func testUnwiredActionsAreDisabled() throws {
        let selection = try makeSelection()
        let controller = AnnotationPopoverController(actions: AnnotationEditorActions())
        addTeardownBlock { controller.teardown() }
        showToolbar(controller, selection: selection)

        XCTAssertFalse(controller.performHighlight(), "没接 saveHighlight 就不假装保存成功")
        XCTAssertFalse(controller.canSaveCurrentDraft)
        controller.enterComposerFromToolbar()
        XCTAssertNotEqual(controller.mode, .composer, "没接保存闭包不进入可写输入")
    }

    // MARK: - R02/R03 就地输入、草稿与重试

    func testComposerSaveIsDisabledWhenEmptyAndPreservesMarkdown() throws {
        let selection = try makeSelection()
        var saved: [(AnnotationSaveTarget, String)] = []
        var actions = AnnotationEditorActions()
        actions.saveAnnotation = { target, body in
            saved.append((target, body))
            return .saved(id: "a1")
        }
        let controller = AnnotationPopoverController(actions: actions)
        addTeardownBlock { controller.teardown() }
        showToolbar(controller, selection: selection)
        controller.enterComposerFromToolbar()

        XCTAssertEqual(controller.mode, .composer, "点批注先开就地输入框，不先落库")
        XCTAssertTrue(controller.draft.isEmpty)
        XCTAssertFalse(controller.canSaveCurrentDraft, "空内容禁存")
        XCTAssertNil(controller.performSave())
        XCTAssertTrue(saved.isEmpty, "打开输入框不产生笔记")

        controller.updateDraft("  \n\t ")
        XCTAssertFalse(controller.canSaveCurrentDraft)
        XCTAssertNil(controller.performSave())
        XCTAssertTrue(saved.isEmpty, "纯空白同样禁存")

        let markdown = "#观察 [[某概念]] **重点**\n- 第二行"
        controller.updateDraft(markdown)
        XCTAssertTrue(controller.canSaveCurrentDraft)
        let result = controller.performSave()
        XCTAssertEqual(result, .saved(id: "a1"))
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved.first?.0.annotationId, nil, "新建走 .new")
        XCTAssertEqual(saved.first?.0.anchor, selection.anchor)
        XCTAssertEqual(saved.first?.1, markdown, "Markdown / 双链 / 标签原样保存")
        XCTAssertEqual(controller.mode, .hidden)
        XCTAssertNil(controller.performSave(), "保存成功后重复提交不再产生第二条")
        XCTAssertEqual(saved.count, 1)
    }

    func testComposerCancelDiscardsWithoutSaving() throws {
        let selection = try makeSelection()
        var saveCalls = 0
        var cleared: [AnnotationPopoverDraftKey] = []
        var actions = AnnotationEditorActions()
        actions.saveAnnotation = { _, _ in saveCalls += 1; return .saved(id: "a1") }
        actions.clearDraft = { cleared.append($0) }
        let controller = AnnotationPopoverController(actions: actions)
        addTeardownBlock { controller.teardown() }
        showToolbar(controller, selection: selection)
        controller.enterComposerFromToolbar()
        controller.updateDraft("不要保存的草稿")
        controller.cancel()

        XCTAssertEqual(controller.mode, .hidden)
        XCTAssertEqual(saveCalls, 0, "取消不产生笔记")
        XCTAssertEqual(cleared.count, 1, "取消明确丢弃暂存草稿")
        controller.enterComposerFromToolbar()
        XCTAssertTrue(controller.draft.isEmpty, "取消后重开是空草稿")
    }

    func testComposerEscStashesNonEmptyDraftAndRestores() throws {
        let selection = try makeSelection()
        var store: [AnnotationPopoverDraftKey: AnnotationPopoverDraftValue] = [:]
        var stored: [(AnnotationPopoverDraftKey, AnnotationPopoverDraftValue)] = []
        var actions = AnnotationEditorActions()
        actions.saveAnnotation = { _, _ in .saved(id: "a1") }
        actions.storeDraft = { key, value in
            stored.append((key, value))
            store[key] = value
        }
        actions.loadDraft = { store[$0] }
        var cleared: [AnnotationPopoverDraftKey] = []
        actions.clearDraft = { key in
            cleared.append(key)
            store[key] = nil
        }
        let controller = AnnotationPopoverController(actions: actions)
        addTeardownBlock { controller.teardown() }
        showToolbar(controller, selection: selection)
        controller.enterComposerFromToolbar()
        controller.updateDraft("暂存的草稿")
        controller.escape()

        XCTAssertEqual(controller.mode, .hidden)
        XCTAssertEqual(stored.count, 1)
        XCTAssertEqual(stored.first?.1.body, "暂存的草稿")
        XCTAssertNil(stored.first?.1.baseBody, "新选区草稿没有基线正文")
        XCTAssertTrue(cleared.isEmpty)

        // 重新打开同一选区：恢复草稿
        showToolbar(controller, selection: selection)
        controller.enterComposerFromToolbar()
        XCTAssertEqual(controller.draft, "暂存的草稿")

        // 另一份控制器（模拟重新打开编辑器）走注入的 loadDraft，拿回同一份草稿
        let second = AnnotationPopoverController(actions: actions)
        addTeardownBlock { second.teardown() }
        showToolbar(second, selection: selection)
        second.enterComposerFromToolbar()
        XCTAssertEqual(second.draft, "暂存的草稿")

        // 空草稿按 Esc 不写入
        let emptyMark = try makeSelection(quote: "第一段")
        showToolbar(controller, selection: emptyMark)
        controller.enterComposerFromToolbar()
        controller.updateDraft("   ")
        let before = stored.count
        controller.escape()
        XCTAssertEqual(stored.count, before, "空草稿不暂存")
    }

    func testEscLocalDraftWithoutInjectedStorageDoesNotPersistAcrossControllers() throws {
        // 没有注入持久化闭包时，Esc 只在当前编辑器生命周期内保留，不偷偷另存一份。
        let selection = try makeSelection()
        let actions = AnnotationEditorActions(saveAnnotation: { _, _ in .saved(id: "a1") })
        let first = AnnotationPopoverController(actions: actions)
        addTeardownBlock { first.teardown() }
        showToolbar(first, selection: selection)
        first.enterComposerFromToolbar()
        first.updateDraft("本地草稿")
        first.escape()

        showToolbar(first, selection: selection)
        first.enterComposerFromToolbar()
        XCTAssertEqual(first.draft, "本地草稿", "同一个控制器里本地保留")

        let second = AnnotationPopoverController(actions: actions)
        addTeardownBlock { second.teardown() }
        showToolbar(second, selection: selection)
        second.enterComposerFromToolbar()
        XCTAssertTrue(second.draft.isEmpty, "未接存储闭包时跨控制器不保存")
    }

    func testComposerSaveFailureKeepsContentAndSameTextCanRetry() throws {
        let selection = try makeSelection()
        var attempts: [(AnnotationSaveTarget, String)] = []
        var actions = AnnotationEditorActions()
        actions.saveAnnotation = { target, body in
            attempts.append((target, body))
            if attempts.count == 1 { return .failed(message: "写入失败：磁盘只读") }
            return .saved(id: "a1")
        }
        let controller = AnnotationPopoverController(actions: actions)
        addTeardownBlock { controller.teardown() }
        showToolbar(controller, selection: selection)
        controller.enterComposerFromToolbar()
        controller.updateDraft("重要内容")
        let first = controller.performSave()

        XCTAssertEqual(first, .failed(message: "写入失败：磁盘只读"))
        XCTAssertEqual(controller.mode, .composer, "失败不关输入框")
        XCTAssertEqual(controller.draft, "重要内容", "失败保留内容")
        XCTAssertTrue(controller.errorMessage?.contains("写入失败") ?? false)
        XCTAssertTrue(controller.isPanelVisible)

        // 文本没改，直接再按一次 ⌘↩ 仍要重试
        let second = controller.performSave()
        XCTAssertEqual(second, .saved(id: "a1"))
        XCTAssertEqual(attempts.count, 2)
        XCTAssertEqual(attempts.map(\.1), ["重要内容", "重要内容"])
        XCTAssertEqual(controller.mode, .hidden)
        XCTAssertNil(controller.errorMessage)
    }

    func testComposerExpandTogglesHeight() throws {
        let selection = try makeSelection()
        var actions = AnnotationEditorActions()
        actions.saveAnnotation = { _, _ in .saved(id: "a1") }
        let controller = AnnotationPopoverController(actions: actions)
        addTeardownBlock { controller.teardown() }
        showToolbar(controller, selection: selection)
        controller.enterComposerFromToolbar()
        let compact = controller.panelFrame.height
        controller.toggleExpanded()
        XCTAssertTrue(controller.isExpanded)
        let expanded = controller.panelFrame.height
        XCTAssertGreaterThan(expanded, compact, "可展开输入区")
        controller.toggleExpanded()
        XCTAssertFalse(controller.isExpanded)
        XCTAssertEqual(controller.panelFrame.height, compact, accuracy: 0.5)
    }

    // MARK: - R04/R05 查看、重叠与编辑既有批注

    func testMarksKeepOverlapsAndDistinguishPureHighlight() throws {
        let anchor = try makeSelection().anchor
        let items = [
            AnnotationEditorItem(id: "h1", anchor: anchor, title: "高亮", body: "", placement: .located(NSRange(location: 0, length: 1))),
            AnnotationEditorItem(id: "a1", anchor: anchor, title: "解释批注", body: "有文字的批注", placement: .located(NSRange(location: 0, length: 1))),
        ]
        let marks = AnnotationMarks.marks(items: items, in: sourceText, isComposing: false)
        XCTAssertEqual(marks.count, 2, "同一段重叠的两条都保留")
        let pure = try XCTUnwrap(marks.first { $0.id == "h1" })
        let text = try XCTUnwrap(marks.first { $0.id == "a1" })
        XCTAssertTrue(pure.isPureHighlight)
        XCTAssertFalse(text.isPureHighlight)
        XCTAssertEqual(pure.kindLabel, "纯高亮")
        XCTAssertEqual(text.kindLabel, "批注")
        XCTAssertEqual(pure.range, text.range)
        XCTAssertEqual(marks.map(\.range), marks.map(\.range).sorted { $0.location < $1.location })
        XCTAssertTrue(AnnotationMarks.marks(items: items, in: sourceText, isComposing: true).isEmpty,
                      "组字期间隐藏高亮")

        // 失锚的批注不画，也不参与点击
        let missing = AnnotationEditorItem(
            id: "p1", anchor: anchor, title: "待重定位", body: "原文里找不到",
            placement: .pendingRelocation
        )
        let resolved = AnnotationMarks.marks(items: [missing], in: "引文没了", isComposing: false)
        XCTAssertTrue(resolved.isEmpty)
    }

    func testViewerListsAllAndOffersActionsOnlyWhenWired() throws {
        let marks = [
            try makeMark(id: "h1", body: ""),
            try makeMark(id: "a1", body: "重叠的批注正文"),
        ]
        let controller = AnnotationPopoverController(actions: AnnotationEditorActions())
        addTeardownBlock { controller.teardown() }
        controller.showViewer(
            marks: marks,
            anchorRect: NSRect(x: 80, y: 120, width: 80, height: 20),
            viewportWidth: 600,
            visibleFrame: NSRect(x: 0, y: 0, width: 1200, height: 800),
            returnFocus: nil
        )
        XCTAssertEqual(controller.mode, .viewer)
        XCTAssertEqual(controller.viewerMarks.map(\.id), ["h1", "a1"], "多条重叠全部列出")
        XCTAssertTrue(controller.viewerMarks.contains(where: \.isPureHighlight))
        XCTAssertTrue(controller.viewerMarks.contains(where: { !$0.isPureHighlight }))
        XCTAssertFalse(controller.canEditViewerAnnotations, "未接保存 API 时编辑禁用")
        XCTAssertFalse(controller.canOpenViewerAnnotations, "未接独立打开 API 时禁用")
        XCTAssertFalse(controller.canRevealViewerAnnotations, "未接右栏定位 API 时禁用")
    }

    func testViewerActionsOpenAndReveal() throws {
        let mark = try makeMark(id: "a1", body: "批注")
        var opened: [String] = []
        var revealed: [String] = []
        var actions = AnnotationEditorActions()
        actions.openAnnotation = { opened.append($0) }
        actions.revealAnnotation = { revealed.append($0) }
        let controller = AnnotationPopoverController(actions: actions)
        addTeardownBlock { controller.teardown() }

        controller.showViewer(
            marks: [mark], anchorRect: NSRect(x: 10, y: 10, width: 40, height: 18),
            viewportWidth: 500, visibleFrame: NSRect(x: 0, y: 0, width: 1000, height: 700), returnFocus: nil
        )
        controller.openStandalone(mark)
        XCTAssertEqual(opened, ["a1"])
        XCTAssertEqual(controller.mode, .hidden)

        controller.showViewer(
            marks: [mark], anchorRect: NSRect(x: 10, y: 10, width: 40, height: 18),
            viewportWidth: 500, visibleFrame: NSRect(x: 0, y: 0, width: 1000, height: 700), returnFocus: nil
        )
        controller.revealInPanel(mark)
        XCTAssertEqual(revealed, ["a1"])
        XCTAssertEqual(controller.mode, .hidden)
    }

    func testEditingExistingAnnotationKeepsIDAndRetriesSameText() throws {
        let mark = try makeMark(id: "a1", body: "旧批注正文")
        var targets: [AnnotationSaveTarget] = []
        var bodies: [String] = []
        var actions = AnnotationEditorActions()
        actions.saveAnnotation = { target, body in
            targets.append(target)
            bodies.append(body)
            if targets.count == 1 { return .failed(message: "暂时写不了") }
            return .saved(id: "a1")
        }
        let controller = AnnotationPopoverController(actions: actions)
        addTeardownBlock { controller.teardown() }
        controller.showViewer(
            marks: [mark], anchorRect: NSRect(x: 40, y: 80, width: 60, height: 18),
            viewportWidth: 500, visibleFrame: NSRect(x: 0, y: 0, width: 1000, height: 700), returnFocus: nil
        )
        controller.editExisting(mark)
        XCTAssertEqual(controller.mode, .composer)
        XCTAssertEqual(controller.draft, "旧批注正文")
        XCTAssertEqual(controller.target?.annotationId, "a1", "编辑既有批注保留 ID")

        controller.updateDraft("新的批注正文")
        let first = controller.performSave()
        XCTAssertEqual(first, .failed(message: "暂时写不了"))
        XCTAssertEqual(controller.draft, "新的批注正文")
        let second = controller.performSave()
        XCTAssertEqual(second, .saved(id: "a1"))
        XCTAssertEqual(targets.count, 2)
        XCTAssertTrue(targets.allSatisfy { $0.annotationId == "a1" }, "重试仍更新同一条，不新建")
        XCTAssertTrue(targets.allSatisfy { $0.baseBody == "旧批注正文" },
                      "保存带起草时的基线正文，交给 expectedBaseBody 拦外部修改")
        XCTAssertEqual(bodies, ["新的批注正文", "新的批注正文"])
    }

    func testDraftKeyCarriesFullAnchorAndExistingBaseBody() throws {
        let selection = try makeSelection()
        let selectionKey = AnnotationPopoverDraftKey(selection: selection)
        XCTAssertEqual(selectionKey.anchor, selection.anchor, "新选区键带完整 Anchor（含 prefix / suffix）")
        XCTAssertEqual(selectionKey.prefix, selection.anchor.prefix)
        XCTAssertEqual(selectionKey.suffix, selection.anchor.suffix)
        XCTAssertNil(selectionKey.annotationId)

        // 已有批注起草：键里带批注 ID 与完整锚点；草稿值带起草时的 baseBody
        let mark = try makeMark(id: "a1", body: "旧正文")
        var stored: [(AnnotationPopoverDraftKey, AnnotationPopoverDraftValue)] = []
        var actions = AnnotationEditorActions()
        actions.saveAnnotation = { _, _ in .saved(id: "a1") }
        actions.storeDraft = { key, value in stored.append((key, value)) }
        let controller = AnnotationPopoverController(actions: actions)
        addTeardownBlock { controller.teardown() }
        controller.showViewer(
            marks: [mark], anchorRect: NSRect(x: 10, y: 10, width: 40, height: 18),
            viewportWidth: 500, visibleFrame: NSRect(x: 0, y: 0, width: 1000, height: 700), returnFocus: nil
        )
        controller.editExisting(mark)
        controller.updateDraft("改了一半")
        controller.escape()
        let entry = try XCTUnwrap(stored.first)
        XCTAssertEqual(entry.0.annotationId, "a1")
        XCTAssertEqual(entry.0.anchor, mark.anchor, "草稿回调拿到完整锚点（含 prefix / suffix）")
        XCTAssertEqual(entry.1.body, "改了一半")
        XCTAssertEqual(entry.1.baseBody, "旧正文", "已有批注草稿带回起草时的基线正文")
    }

    func testPureHighlightSupplementKeepsID() throws {
        let mark = try makeMark(id: "h1", body: "")
        var targets: [AnnotationSaveTarget] = []
        var actions = AnnotationEditorActions()
        actions.saveAnnotation = { target, body in
            targets.append(target)
            _ = body
            return .saved(id: "h1")
        }
        let controller = AnnotationPopoverController(actions: actions)
        addTeardownBlock { controller.teardown() }
        controller.showViewer(
            marks: [mark], anchorRect: NSRect(x: 40, y: 80, width: 60, height: 18),
            viewportWidth: 500, visibleFrame: NSRect(x: 0, y: 0, width: 1000, height: 700), returnFocus: nil
        )
        controller.editExisting(mark)
        XCTAssertTrue(controller.draft.isEmpty)
        XCTAssertFalse(controller.canSaveCurrentDraft)
        controller.updateDraft("补写的批注")
        XCTAssertEqual(controller.performSave(), .saved(id: "h1"))
        XCTAssertEqual(targets.count, 1)
        XCTAssertEqual(targets.first?.annotationId, "h1", "高亮补写保留原 ID，不新建第二条")
    }

    // MARK: - 滚动 / 尺寸 / 焦点

    func testScrollRepositionsWhenVisibleAndHidesWhenOutOfView() throws {
        let selection = try makeSelection()
        var actions = AnnotationEditorActions()
        actions.saveHighlight = { _ in .saved(id: "h1") }
        let controller = AnnotationPopoverController(actions: actions)
        addTeardownBlock { controller.teardown() }
        showToolbar(controller, selection: selection)
        XCTAssertTrue(controller.isPanelVisible)
        let first = controller.panelFrame

        controller.editorDidScroll(anchorRect: NSRect(x: 120, y: 120, width: 120, height: 20))
        XCTAssertTrue(controller.isPanelVisible, "选区还在视口里时跟着改位置")
        XCTAssertNotEqual(controller.panelFrame.origin, first.origin)

        controller.editorDidScroll(anchorRect: nil)
        XCTAssertEqual(controller.mode, .hidden, "选区滚出视口就收起")
        XCTAssertFalse(controller.isPanelVisible)
    }

    func testTeardownHidesPanelAndStashesComposerDraft() throws {
        let selection = try makeSelection()
        var stored: [AnnotationPopoverDraftValue] = []
        var actions = AnnotationEditorActions()
        actions.saveAnnotation = { _, _ in .saved(id: "a1") }
        actions.storeDraft = { _, value in stored.append(value) }
        let controller = AnnotationPopoverController(actions: actions)
        showToolbar(controller, selection: selection)
        controller.enterComposerFromToolbar()
        controller.updateDraft("切走前的草稿")
        controller.teardown()

        XCTAssertEqual(controller.mode, .hidden)
        XCTAssertFalse(controller.isPanelVisible)
        XCTAssertEqual(stored.map(\.body), ["切走前的草稿"], "切文 / 收尾不静默丢掉未保存草稿")
    }

    // MARK: - 键盘策略

    func testComposerKeyPolicy() {
        XCTAssertEqual(
            AnnotationComposerKeyPolicy.action(keyCode: 36, characters: "\r", modifiers: [], isComposing: false),
            .newline
        )
        XCTAssertEqual(
            AnnotationComposerKeyPolicy.action(keyCode: 36, characters: "\r", modifiers: [.command], isComposing: false),
            .save
        )
        XCTAssertEqual(
            AnnotationComposerKeyPolicy.action(keyCode: 76, characters: "\r", modifiers: [.command], isComposing: false),
            .save
        )
        XCTAssertEqual(
            AnnotationComposerKeyPolicy.action(keyCode: 53, characters: "\u{1b}", modifiers: [], isComposing: false),
            .escape
        )
        XCTAssertEqual(
            AnnotationComposerKeyPolicy.action(keyCode: 36, characters: "\r", modifiers: [.command], isComposing: true),
            .passToInputMethod,
            "组字期间 ⌘↩ 交给输入法"
        )
        XCTAssertEqual(
            AnnotationComposerKeyPolicy.action(keyCode: 53, characters: "\u{1b}", modifiers: [], isComposing: true),
            .passToInputMethod,
            "组字期间 Esc 只取消组字"
        )
        XCTAssertEqual(
            AnnotationComposerKeyPolicy.action(keyCode: 36, characters: "\r", modifiers: [], isComposing: true),
            .passToInputMethod
        )
        XCTAssertEqual(
            AnnotationComposerKeyPolicy.action(keyCode: 0, characters: "a", modifiers: [], isComposing: false),
            .none
        )
    }

    func testComposerTextViewHandlesKeysButNotDuringComposition() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 240),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 360, height: 160))
        let textView = AnnotationComposerTextView(frame: NSRect(x: 0, y: 0, width: 360, height: 160))
        textView.isRichText = false
        textView.isEditable = true
        scroll.documentView = textView
        window.contentView = scroll
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)
        textView.string = "第一行"
        textView.setSelectedRange(NSRange(location: 3, length: 0))

        var saveCount = 0
        var escapeCount = 0
        textView.onCommandSave = { saveCount += 1 }
        textView.onEscape = { escapeCount += 1 }

        func key(_ chars: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil,
                characters: chars, charactersIgnoringModifiers: chars,
                isARepeat: false, keyCode: code
            ))
        }

        // Enter 交回 NSTextView 换行（默认行为）
        textView.keyDown(with: try key("\r", 36))
        XCTAssertEqual(saveCount, 0)
        XCTAssertGreaterThanOrEqual(textView.string.count, 4, "Enter 在输入框里换行，不保存")

        // ⌘↩ 保存
        textView.keyDown(with: try key("\r", 36, [.command]))
        XCTAssertEqual(saveCount, 1)

        // Esc 暂存/收起
        textView.keyDown(with: try key("\u{1b}", 53))
        XCTAssertEqual(escapeCount, 1)

        // 中文组字期间：三个功能键都交给输入法，不截获（每个都从组字态开始）
        func sendWhileComposing(_ chars: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) throws {
            if textView.hasMarkedText() { textView.unmarkText() }
            textView.setSelectedRange(NSRange(location: 0, length: 0))
            textView.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0),
                                   replacementRange: NSRange(location: 0, length: 0))
            XCTAssertTrue(textView.hasMarkedText())
            textView.keyDown(with: try key(chars, code, flags))
        }
        try sendWhileComposing("\r", 36, [.command])
        XCTAssertEqual(saveCount, 1, "组字期间 ⌘↩ 不保存")
        try sendWhileComposing("\u{1b}", 53)
        XCTAssertEqual(escapeCount, 1, "组字期间 Esc 不收起")
        try sendWhileComposing("\r", 36)
        XCTAssertEqual(saveCount, 1, "组字期间 Enter 不触发保存")
        XCTAssertEqual(escapeCount, 1)
    }
}
