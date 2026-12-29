import AppKit
import Combine
import SwiftUI
import XCTest
@testable import Silvics

/// 手动推进 `AnnotationDraftAutoSave` 的延迟任务，避免用例依赖真实睡眠。
private final class ManualDraftScheduler {
    private(set) var works: [() -> Void] = []

    func schedule(_ delay: TimeInterval, _ work: @escaping () -> Void) {
        works.append(work)
    }

    func runAll() {
        let snapshot = works
        for work in snapshot { work() }
    }
}

/// issue #121 草稿修复：切换选区不丢草稿、右栏草稿停笔才落盘。
///
/// 这一组用例覆盖：
/// - 就地输入框在 `beginComposer` / `showToolbar` / `showViewer` / `editExisting` 之间切换时
///   先把上一条草稿写进 storage（不是只留在控制器内存），恢复时保留原 `baseBody`；
/// - 同选区再次打开、重入、取消、失焦、组字；
/// - 右栏批注正文草稿只在停笔或明确收起时落盘，失焦/切笔记/关闭/保存失败及时保留，
///   取消/保存成功后延迟写不得复活，外部修改仍按起草基线拦覆盖。
@MainActor
final class Issue121DraftFixTests: XCTestCase {

    private var vault: TempVault!
    private var db: AppDatabase!
    private var repo: GRDBNoteRepository!
    private var app: AppState!

    override func setUpWithError() throws {
        vault = TempVault("issue121-draftfix")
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

    private func selection(_ source: Note, quote: String, in body: String? = nil) throws -> AnnotationSelection {
        let text = body ?? source.body
        let range = (text as NSString).range(of: quote)
        XCTAssertNotEqual(range.location, NSNotFound, "原文里找不到引文：\(quote)")
        return try XCTUnwrap(AnnotationSelection.capture(
            text: text, range: range, sourceId: source.id, sourceTitle: source.title
        ))
    }

    private func captureAnchor(for source: Note, quote: String, in body: String? = nil) throws -> AnnotationAnchor {
        let text = body ?? source.body
        let range = (text as NSString).range(of: quote)
        XCTAssertNotEqual(range.location, NSNotFound, "原文里找不到引文：\(quote)")
        return try XCTUnwrap(AnnotationAnchor.capture(
            in: text, range: range, sourceId: source.id, sourceTitle: source.title
        ))
    }

    private let popoverRect = NSRect(x: 120, y: 240, width: 120, height: 20)
    private let popoverViewport = NSRect(x: 0, y: 0, width: 640, height: 800)

    private func showToolbar(
        _ controller: AnnotationPopoverController,
        selection: AnnotationSelection
    ) {
        controller.showToolbar(
            selection: selection,
            anchorRect: popoverRect,
            viewportWidth: 640,
            visibleFrame: popoverViewport,
            returnFocus: nil
        )
    }

    private func begin(
        _ controller: AnnotationPopoverController,
        target: AnnotationSaveTarget,
        initialText: String = ""
    ) {
        controller.beginComposer(
            target: target,
            initialText: initialText,
            anchorRect: popoverRect,
            viewportWidth: 640,
            visibleFrame: popoverViewport,
            returnFocus: nil
        )
    }

    private func makeMark(
        id: String,
        anchor: AnnotationAnchor,
        range: NSRange,
        body: String
    ) -> EditorAnnotationMark {
        EditorAnnotationMark(
            id: id,
            anchor: anchor,
            range: range,
            title: "批注标题",
            body: body,
            placement: .located(range)
        )
    }

    private func showViewer(
        _ controller: AnnotationPopoverController,
        marks: [EditorAnnotationMark]
    ) {
        controller.showViewer(
            marks: marks,
            anchorRect: popoverRect,
            viewportWidth: 640,
            visibleFrame: popoverViewport,
            returnFocus: nil
        )
    }

    private func makeLiveEditor(
        note: Note,
        text: String? = nil
    ) -> (textView: EditorTextView, coordinator: NoteEditorView.Coordinator, window: NSWindow, scroll: NSScrollView) {
        let sourceText = text ?? note.body
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 420),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 560, height: 420))
        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = false
        textView.frame = NSRect(x: 0, y: 0, width: 560, height: 420)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 28, height: 24)
        scrollView.documentView = textView
        window.contentView = scrollView
        textView.string = sourceText

        let view = NoteEditorView(
            initialText: sourceText,
            text: sourceText,
            resolvedKeys: app.resolvedKeys,
            taskTable: app.taskRowTable,
            mentions: app.mentionDecorations(),
            annotationAnchors: app.annotationAnchors(forSource: note.id),
            annotationItems: AnnotationEditorBridge.items(app: app, sourceId: note.id),
            annotationSourceId: note.id,
            annotationSourceTitle: note.title,
            annotationActions: AnnotationEditorBridge.actions(app: app),
            appearance: app.appearance,
            editable: true,
            rendersWikiLinks: true,
            onChange: { _ in },
            completionProvider: { _, _ in [] },
            onRequestNewNote: nil,
            onOpenLink: { _ in },
            onViewportChange: nil
        )
        let coordinator = view.makeCoordinator()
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
        return (textView, coordinator, window, scrollView)
    }

    private func waitForComposer(_ controller: AnnotationPopoverController) throws -> AnnotationComposerTextView {
        let deadline = Date().addingTimeInterval(1.5)
        while controller.composerTextView == nil && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        let composer = try XCTUnwrap(controller.composerTextView, "就地输入框应已建立")
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        return composer
    }

    // MARK: - 就地输入：切换选区不丢草稿

    func testComposerSwitchByBeginComposerStashesToStorageAndRestoresWithoutMixing() throws {
        let source = try makeSource(
            "切换草稿原文",
            body: "开头。\n\n第一处选区。\n\n中间。\n\n第二处选区。\n\n结尾。"
        )
        app.select(source.id)
        let selA = try selection(source, quote: "第一处选区")
        let selB = try selection(source, quote: "第二处选区")

        let controller = AnnotationPopoverController(actions: AnnotationEditorBridge.actions(app: app))
        addTeardownBlock { controller.teardown() }
        begin(controller, target: .new(selA.anchor))
        XCTAssertEqual(controller.mode, .composer)
        controller.updateDraft("甲草稿")

        // 输入框还开着，直接对另一选区开始新输入（右键 / ⌥⌘B 不走 mouseDown）。
        begin(controller, target: .new(selB.anchor))
        XCTAssertEqual(controller.mode, .composer)
        XCTAssertEqual(controller.draft, "", "切到另一选区不能吞进甲草稿或带出旧值")
        XCTAssertEqual(app.restoreAnnotationDraft(for: selA.anchor)?.body, "甲草稿",
                       "切走时甲草稿必须已经写进 storage，不能只留在控制器内存")
        XCTAssertNil(app.restoreAnnotationDraft(for: selB.anchor))

        controller.updateDraft("乙草稿")
        XCTAssertEqual(app.restoreAnnotationDraft(for: selA.anchor)?.body, "甲草稿", "写乙不覆盖甲")
        controller.setComposerFocus(false)
        XCTAssertEqual(app.restoreAnnotationDraft(for: selB.anchor)?.body, "乙草稿")
        XCTAssertTrue(try repo.annotations().isEmpty, "切换选区不产生记录")

        // 另一个控制器（重新打开编辑器）只靠 storage 也能恢复，证明不是只在本控制器内存里。
        let reopened = AnnotationPopoverController(actions: AnnotationEditorBridge.actions(app: app))
        addTeardownBlock { reopened.teardown() }
        begin(reopened, target: .new(selA.anchor))
        XCTAssertEqual(reopened.draft, "甲草稿", "新控制器从 storage 恢复甲草稿")
        begin(reopened, target: .new(selB.anchor))
        XCTAssertEqual(reopened.draft, "乙草稿", "新控制器从 storage 恢复乙草稿")
    }

    func testComposerSwitchByShowToolbarAndViewerStashesPreviousDraft() throws {
        let source = try makeSource(
            "工具栏切换原文",
            body: "开头。\n\n甲选区。\n\n中间。\n\n乙选区。\n\n结尾。"
        )
        app.select(source.id)
        let selA = try selection(source, quote: "甲选区")
        let selB = try selection(source, quote: "乙选区")
        let mark = makeMark(id: "m1", anchor: selA.anchor, range: selA.range, body: "示例批注")

        let controller = AnnotationPopoverController(actions: AnnotationEditorBridge.actions(app: app))
        addTeardownBlock { controller.teardown() }
        begin(controller, target: .new(selA.anchor))
        controller.updateDraft("甲保留草稿")

        // composer 进行中弹出另一个选区的工具栏。
        showToolbar(controller, selection: selB)
        XCTAssertEqual(controller.mode, .toolbar)
        XCTAssertEqual(app.restoreAnnotationDraft(for: selA.anchor)?.body, "甲保留草稿",
                       "showToolbar 前先暂存 composer 草稿")
        XCTAssertNil(app.restoreAnnotationDraft(for: selB.anchor))

        controller.enterComposerFromToolbar()
        XCTAssertEqual(controller.mode, .composer)
        XCTAssertEqual(controller.draft, "", "乙选区输入框不串入甲草稿")
        controller.updateDraft("乙工具草稿")

        // composer 进行中打开查看浮层。
        showViewer(controller, marks: [mark])
        XCTAssertEqual(controller.mode, .viewer)
        XCTAssertEqual(app.restoreAnnotationDraft(for: selB.anchor)?.body, "乙工具草稿",
                       "showViewer 前先暂存 composer 草稿")
        XCTAssertEqual(app.restoreAnnotationDraft(for: selA.anchor)?.body, "甲保留草稿")

        let reopened = AnnotationPopoverController(actions: AnnotationEditorBridge.actions(app: app))
        addTeardownBlock { reopened.teardown() }
        begin(reopened, target: .new(selA.anchor))
        XCTAssertEqual(reopened.draft, "甲保留草稿")
        begin(reopened, target: .new(selB.anchor))
        XCTAssertEqual(reopened.draft, "乙工具草稿")
    }

    func testComposerSwitchByEditExistingKeepsOtherDraftAndOriginalBaseBody() throws {
        let body = "开头。\n\n第一处批注引文。\n\n中间。\n\n第二处批注引文。\n\n结尾。"
        let source = try makeSource("编辑切换原文", body: body)
        let annotation1 = try repo.createAnnotation(
            anchor: try captureAnchor(for: source, quote: "第一处批注引文"),
            body: "旧批注一",
            title: "批注一"
        )
        let annotation2 = try repo.createAnnotation(
            anchor: try captureAnchor(for: source, quote: "第二处批注引文"),
            body: "旧批注二",
            title: "批注二"
        )
        app.loadAll()
        app.select(source.id)
        let marks1 = AnnotationMarks.marks(
            items: AnnotationEditorBridge.items(app: app, sourceId: source.id),
            in: body,
            isComposing: false
        )
        let mark1 = try XCTUnwrap(marks1.first { $0.id == annotation1.id })
        let mark2 = try XCTUnwrap(marks1.first { $0.id == annotation2.id })

        let controller = AnnotationPopoverController(actions: AnnotationEditorBridge.actions(app: app))
        addTeardownBlock { controller.teardown() }
        controller.editExisting(mark1)
        XCTAssertEqual(controller.draft, "旧批注一")
        XCTAssertEqual(controller.target?.baseBody, "旧批注一")
        controller.updateDraft("改了一半一")

        controller.editExisting(mark2)
        XCTAssertEqual(controller.draft, "旧批注二", "切到第二条批注不带上第一条草稿")
        XCTAssertEqual(controller.target?.annotationId, annotation2.id)
        XCTAssertEqual(app.restoreAnnotationDraft(forAnnotationID: annotation1.id)?.body, "改了一半一",
                       "切走时第一条批注草稿落 storage")
        XCTAssertEqual(app.restoreAnnotationDraft(forAnnotationID: annotation1.id)?.baseBody, "旧批注一",
                       "草稿带回原 baseBody")
        controller.updateDraft("改了一半二")
        XCTAssertEqual(app.restoreAnnotationDraft(forAnnotationID: annotation1.id)?.body, "改了一半一")
        controller.setComposerFocus(false)
        XCTAssertEqual(app.restoreAnnotationDraft(forAnnotationID: annotation2.id)?.body, "改了一半二")

        // 外部改了第一条批注正文：草稿和原基线都要留着，保存时拦覆盖。
        _ = try repo.updateAnnotation(id: annotation1.id, body: "外部改了一", title: "批注一")
        app.loadAll()
        app.select(source.id)
        let marks2 = AnnotationMarks.marks(
            items: AnnotationEditorBridge.items(app: app, sourceId: source.id),
            in: body,
            isComposing: false
        )
        let mark1Fresh = try XCTUnwrap(marks2.first { $0.id == annotation1.id })
        let mark2Fresh = try XCTUnwrap(marks2.first { $0.id == annotation2.id })

        let reopened = AnnotationPopoverController(actions: AnnotationEditorBridge.actions(app: app))
        addTeardownBlock { reopened.teardown() }
        reopened.editExisting(mark1Fresh)
        XCTAssertEqual(reopened.draft, "改了一半一", "从 storage 恢复第一条草稿")
        XCTAssertEqual(reopened.target?.baseBody, "旧批注一",
                       "恢复时保留起草时的 baseBody，不被最新 mark.body 顶掉")
        let blocked = reopened.performSave()
        guard case .failed(let message) = blocked else {
            return XCTFail("外部修改后旧草稿应被拦下：\(blocked as Any)")
        }
        XCTAssertTrue(message.contains("外部") || message.contains("没有覆盖"), message)
        XCTAssertEqual(try repo.annotation(id: annotation1.id)?.body, "外部改了一", "不覆盖外部正文")
        XCTAssertEqual(app.restoreAnnotationDraft(forAnnotationID: annotation1.id)?.body, "改了一半一")

        // 第二条正常保存成功后不得恢复旧缓存。
        reopened.editExisting(mark2Fresh)
        XCTAssertEqual(reopened.draft, "改了一半二")
        XCTAssertEqual(reopened.performSave(), .saved(id: annotation2.id))
        XCTAssertEqual(try repo.annotation(id: annotation2.id)?.body, "改了一半二")
        XCTAssertNil(app.restoreAnnotationDraft(forAnnotationID: annotation2.id))
        app.loadAll()
        app.select(source.id)
        let latestMark2 = try XCTUnwrap(
            AnnotationMarks.marks(
                items: AnnotationEditorBridge.items(app: app, sourceId: source.id),
                in: body,
                isComposing: false
            ).first { $0.id == annotation2.id }
        )
        let reopenedAgain = AnnotationPopoverController(actions: AnnotationEditorBridge.actions(app: app))
        addTeardownBlock { reopenedAgain.teardown() }
        reopenedAgain.editExisting(latestMark2)
        XCTAssertEqual(reopenedAgain.draft, "改了一半二", "保存成功后重开取最新正文，不恢复旧草稿")
        XCTAssertEqual(reopenedAgain.target?.baseBody, "改了一半二")
    }

    func testComposerSameSelectionReentryCancelAndSaveDoNotResurrectCache() throws {
        let source = try makeSource(
            "同选区重入原文",
            body: "开头。\n\n重入选区。\n\n中间。\n\n已有批注选区。\n\n结尾。"
        )
        app.select(source.id)
        let chosen = try selection(source, quote: "重入选区")

        let controller = AnnotationPopoverController(actions: AnnotationEditorBridge.actions(app: app))
        addTeardownBlock { controller.teardown() }
        begin(controller, target: .new(chosen.anchor))
        controller.updateDraft("重入一")

        // 同一选区再次打开（不换选区）：不能把草稿清成空。
        begin(controller, target: .new(chosen.anchor))
        XCTAssertEqual(controller.draft, "重入一", "同选区重入保留当前草稿")
        controller.updateDraft("重入二")
        begin(controller, target: .new(chosen.anchor))
        XCTAssertEqual(controller.draft, "重入二")
        XCTAssertEqual(app.restoreAnnotationDraft(for: chosen.anchor)?.body, "重入二")

        // 明确取消：本控制器本地缓存与 storage 都要清掉，重开不得恢复旧缓存。
        controller.cancel()
        XCTAssertEqual(controller.mode, .hidden)
        XCTAssertNil(app.restoreAnnotationDraft(for: chosen.anchor))
        begin(controller, target: .new(chosen.anchor))
        XCTAssertEqual(controller.draft, "", "取消后同一控制器重开没有旧本地缓存")
        let freshAfterCancel = AnnotationPopoverController(actions: AnnotationEditorBridge.actions(app: app))
        addTeardownBlock { freshAfterCancel.teardown() }
        begin(freshAfterCancel, target: .new(chosen.anchor))
        XCTAssertEqual(freshAfterCancel.draft, "", "取消后新控制器重开也没有旧 storage 缓存")

        // 保存成功后同样不得恢复旧本地缓存。
        controller.updateDraft("保存前草稿")
        XCTAssertEqual(controller.performSave(), .saved(id: try XCTUnwrap(try repo.annotations().first).id))
        XCTAssertNil(app.restoreAnnotationDraft(for: chosen.anchor))
        begin(controller, target: .new(chosen.anchor))
        XCTAssertEqual(controller.draft, "", "保存成功后同控制器重开不恢复旧缓存")
        let freshAfterSave = AnnotationPopoverController(actions: AnnotationEditorBridge.actions(app: app))
        addTeardownBlock { freshAfterSave.teardown() }
        begin(freshAfterSave, target: .new(chosen.anchor))
        XCTAssertEqual(freshAfterSave.draft, "", "保存成功后新控制器重开不恢复旧缓存")

        // 已有批注：同条重入、取消、保存成功后的缓存行为。
        let annotation = try repo.createAnnotation(
            anchor: try captureAnchor(for: source, quote: "已有批注选区"),
            body: "已有正文",
            title: "已有批注"
        )
        app.loadAll()
        app.select(source.id)
        let body = source.body
        let mark = try XCTUnwrap(
            AnnotationMarks.marks(
                items: AnnotationEditorBridge.items(app: app, sourceId: source.id),
                in: body,
                isComposing: false
            ).first { $0.id == annotation.id }
        )

        let existing = AnnotationPopoverController(actions: AnnotationEditorBridge.actions(app: app))
        addTeardownBlock { existing.teardown() }
        existing.editExisting(mark)
        XCTAssertEqual(existing.draft, "已有正文")
        existing.updateDraft("已有改一")
        existing.editExisting(mark)
        XCTAssertEqual(existing.draft, "已有改一", "已有批注同条重入保留草稿")
        XCTAssertEqual(existing.target?.baseBody, "已有正文", "重入时保留原 baseBody")
        existing.cancel()
        XCTAssertNil(app.restoreAnnotationDraft(forAnnotationID: annotation.id))
        existing.editExisting(mark)
        XCTAssertEqual(existing.draft, "已有正文", "取消后重开是库里的正文，不恢复旧草稿")

        existing.updateDraft("已有改二")
        XCTAssertEqual(existing.performSave(), .saved(id: annotation.id))
        XCTAssertNil(app.restoreAnnotationDraft(forAnnotationID: annotation.id))
        app.loadAll()
        app.select(source.id)
        let latestMark = try XCTUnwrap(
            AnnotationMarks.marks(
                items: AnnotationEditorBridge.items(app: app, sourceId: source.id),
                in: body,
                isComposing: false
            ).first { $0.id == annotation.id }
        )
        let freshExisting = AnnotationPopoverController(actions: AnnotationEditorBridge.actions(app: app))
        addTeardownBlock { freshExisting.teardown() }
        freshExisting.editExisting(latestMark)
        XCTAssertEqual(freshExisting.draft, "已有改二", "保存成功后重开取最新正文，不恢复旧缓存")
        XCTAssertEqual(freshExisting.target?.baseBody, "已有改二")
    }

    func testComposerBlurHideStashesToStorageThenCancelDiscards() throws {
        let source = try makeSource(
            "失焦暂存原文",
            body: "开头。\n\n失焦选区。\n\n中间。\n\n隐藏选区。\n\n结尾。"
        )
        app.select(source.id)
        let selA = try selection(source, quote: "失焦选区")
        let selB = try selection(source, quote: "隐藏选区")

        let controller = AnnotationPopoverController(actions: AnnotationEditorBridge.actions(app: app))
        addTeardownBlock { controller.teardown() }
        begin(controller, target: .new(selA.anchor))
        controller.updateDraft("失焦草稿")

        // 输入框失焦：非空草稿要及时进 storage，输入框仍可继续写。
        controller.setComposerFocus(false)
        XCTAssertEqual(app.restoreAnnotationDraft(for: selA.anchor)?.body, "失焦草稿")
        XCTAssertEqual(controller.mode, .composer)
        XCTAssertEqual(controller.draft, "失焦草稿")

        controller.updateDraft("失焦后继续")
        begin(controller, target: .new(selB.anchor))
        XCTAssertEqual(app.restoreAnnotationDraft(for: selA.anchor)?.body, "失焦后继续")

        // 直接 hide 收起 composer 也要保留草稿。
        controller.updateDraft("隐藏草稿")
        controller.hide()
        XCTAssertEqual(controller.mode, .hidden)
        XCTAssertEqual(app.restoreAnnotationDraft(for: selB.anchor)?.body, "隐藏草稿")

        // 失焦暂存后取消：草稿必须清掉。
        begin(controller, target: .new(selA.anchor))
        XCTAssertEqual(controller.draft, "失焦后继续")
        controller.cancel()
        XCTAssertNil(app.restoreAnnotationDraft(for: selA.anchor))
        let reopened = AnnotationPopoverController(actions: AnnotationEditorBridge.actions(app: app))
        addTeardownBlock { reopened.teardown() }
        begin(reopened, target: .new(selA.anchor))
        XCTAssertEqual(reopened.draft, "", "取消后不恢复失焦暂存的旧草稿")
    }

    func testComposerCompositionSwitchStashesCommittedOnlyAndKeepsOtherSelection() throws {
        let source = try makeSource(
            "组字切换原文",
            body: "开头。\n\n第一段组字选区。\n\n中间。\n\n第二段组字选区。\n\n结尾。"
        )
        app.select(source.id)
        let rangeA = (source.body as NSString).range(of: "第一段组字选区")
        let rangeB = (source.body as NSString).range(of: "第二段组字选区")
        let anchorA = try captureAnchor(for: source, quote: "第一段组字选区")
        let anchorB = try captureAnchor(for: source, quote: "第二段组字选区")

        let editor = makeLiveEditor(note: source)
        editor.textView.setSelectedRange(rangeA)
        editor.textView.addAnnotation(nil)
        let popover = try XCTUnwrap(editor.coordinator.annotationPopover)
        XCTAssertEqual(popover.mode, .composer)
        let composer = try waitForComposer(popover)

        composer.insertText("已确认", replacementRange: composer.selectedRange())
        popover.updateDraft(composer.string)
        XCTAssertEqual(popover.draft, "已确认")

        // 进入中文组字：半截拼音不能进草稿，也不能在切换时带走。
        composer.setSelectedRange(NSRange(location: (composer.string as NSString).length, length: 0))
        composer.setMarkedText(
            "pinyin",
            selectedRange: NSRange(location: 6, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        XCTAssertTrue(composer.hasMarkedText())
        XCTAssertEqual(popover.draft, "已确认", "组字未上屏不写进草稿")

        // 组字期间直接对另一选区开始新输入（右键 / ⌥⌘B）。
        editor.textView.setSelectedRange(rangeB)
        editor.textView.addAnnotation(nil)
        XCTAssertEqual(popover.mode, .composer)
        XCTAssertEqual(popover.draft, "", "切到乙选区不带甲草稿与半截拼音")
        XCTAssertEqual(app.restoreAnnotationDraft(for: anchorA)?.body, "已确认",
                       "甲只把已确认部分落 storage")
        XCTAssertNil(app.restoreAnnotationDraft(for: anchorB))
        popover.updateDraft("乙组字草稿")
        XCTAssertEqual(app.restoreAnnotationDraft(for: anchorA)?.body, "已确认")
        popover.setComposerFocus(false)
        XCTAssertEqual(app.restoreAnnotationDraft(for: anchorB)?.body, "乙组字草稿")
        composer.unmarkText()
    }

    func testComposerSwitchPersistsToDraftFileAndRestoresFromNewAppInstance() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("silvics-121-draftfix-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let dbURL = dir.appendingPathComponent("silvics.sqlite")
        let vaultURL = dir.appendingPathComponent("vault", isDirectory: true)
        try FileManager.default.createDirectory(at: vaultURL, withIntermediateDirectories: true)
        let draftURL = dir.appendingPathComponent("annotation-drafts.json")

        let diskDB = try AppDatabase.makeOnDisk(at: dbURL)
        let diskRepo = GRDBNoteRepository(db: diskDB, vaultURL: vaultURL)
        var source = Note.draft(title: "磁盘草稿原文")
        source.body = "开头。\n\n磁盘甲选区。\n\n中间。\n\n磁盘乙选区。\n\n结尾。"
        source = try diskRepo.save(source)
        let selA = try XCTUnwrap(AnnotationSelection.capture(
            text: source.body,
            range: (source.body as NSString).range(of: "磁盘甲选区"),
            sourceId: source.id,
            sourceTitle: source.title
        ))
        let selB = try XCTUnwrap(AnnotationSelection.capture(
            text: source.body,
            range: (source.body as NSString).range(of: "磁盘乙选区"),
            sourceId: source.id,
            sourceTitle: source.title
        ))

        let firstApp = AppState(repo: diskRepo)
        firstApp.select(source.id)
        let controller = AnnotationPopoverController(actions: AnnotationEditorBridge.actions(app: firstApp))
        addTeardownBlock { controller.teardown() }
        begin(controller, target: .new(selA.anchor))
        controller.updateDraft("磁盘甲草稿")
        begin(controller, target: .new(selB.anchor))
        XCTAssertTrue(FileManager.default.fileExists(atPath: draftURL.path),
                      "切换选区后草稿已落到库旁的 annotation-drafts.json")
        XCTAssertEqual(try diskRepo.annotations().count, 0)

        // 新进程/新 AppState 只从磁盘读：证明恢复来自 storage，不是旧控制器内存。
        let secondDB = try AppDatabase.makeOnDisk(at: dbURL)
        let secondRepo = GRDBNoteRepository(db: secondDB, vaultURL: vaultURL)
        let secondApp = AppState(repo: secondRepo)
        secondApp.select(source.id)
        XCTAssertEqual(secondApp.restoreAnnotationDraft(for: selA.anchor)?.body, "磁盘甲草稿")
        let reopened = AnnotationPopoverController(actions: AnnotationEditorBridge.actions(app: secondApp))
        addTeardownBlock { reopened.teardown() }
        begin(reopened, target: .new(selA.anchor))
        XCTAssertEqual(reopened.draft, "磁盘甲草稿")
        XCTAssertEqual(try secondRepo.annotations().count, 0)
    }

    // MARK: - 右栏：停笔才落盘（真实 SwiftUI 接线）

    private func findAnnotationInput(in view: NSView?) -> AnnotationInputTextView? {
        guard let view else { return nil }
        if let input = view as? AnnotationInputTextView { return input }
        for sub in view.subviews {
            if let found = findAnnotationInput(in: sub) { return found }
        }
        return nil
    }

    private func pump(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    func testRightPanelTypingDoesNotWriteDraftFileUntilPause() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("silvics-121-rightpanel-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let dbURL = dir.appendingPathComponent("silvics.sqlite")
        let vaultURL = dir.appendingPathComponent("vault", isDirectory: true)
        try FileManager.default.createDirectory(at: vaultURL, withIntermediateDirectories: true)
        let draftURL = dir.appendingPathComponent("annotation-drafts.json")

        let diskDB = try AppDatabase.makeOnDisk(at: dbURL)
        let diskRepo = GRDBNoteRepository(db: diskDB, vaultURL: vaultURL)
        var source = Note.draft(title: "右栏原文")
        source.body = "开头。\n\n右栏引文。\n\n结尾。"
        source = try diskRepo.save(source)
        let anchor = try XCTUnwrap(AnnotationAnchor.capture(
            in: source.body,
            range: (source.body as NSString).range(of: "右栏引文"),
            sourceId: source.id,
            sourceTitle: source.title
        ))
        let annotation = try diskRepo.createAnnotation(anchor: anchor, body: "旧正文", title: "右栏批注")

        let panelApp = AppState(repo: diskRepo)
        panelApp.aiSettings = AISettings()
        panelApp.aiSettings.panelTab = AISettings.PanelTab.annotations.rawValue
        panelApp.select(source.id)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 560),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let hosting = NSHostingView(
            rootView: RefinedReferencePanel().environmentObject(panelApp).frame(width: 400, height: 540)
        )
        window.contentView = hosting
        window.makeKeyAndOrderFront(nil)
        addTeardownBlock { window.orderOut(nil) }
        pump(0.3)
        hosting.layoutSubtreeIfNeeded()
        let input = try XCTUnwrap(findAnnotationInput(in: hosting), "右栏批注输入框应已显示")
        XCTAssertEqual(input.string, "旧正文")
        XCTAssertFalse(FileManager.default.fileExists(atPath: draftURL.path))
        window.makeFirstResponder(input)
        pump(0.05)

        // 短时间连续输入（三次按键）：停笔前不得每次都写草稿文件。
        for text in ["旧正文甲", "旧正文甲乙", "旧正文甲乙丙"] {
            input.string = text
            input.didChangeText()
            pump(0.04)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: draftURL.path),
                       "连续按键未停笔时不应同步写草稿文件")
        XCTAssertNil(panelApp.restoreAnnotationDraft(forAnnotationID: annotation.id),
                     "停笔前草稿只在输入框里，不写 storage")

        // 停笔后延时落盘一次，取最后一次输入。
        let deadline = Date().addingTimeInterval(1.5)
        while !FileManager.default.fileExists(atPath: draftURL.path) && Date() < deadline {
            pump(0.05)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: draftURL.path), "停笔后草稿落盘")
        let stored = AnnotationDraftStore(fileURL: draftURL)
        let key = AnnotationDraftKey.existing(
            annotationId: annotation.id,
            sourceId: source.id,
            library: panelApp.annotationLibraryKey
        )
        XCTAssertEqual(stored.draft(for: key)?.body, "旧正文甲乙丙", "只落最后一次输入")
        XCTAssertEqual(stored.draft(for: key)?.baseBody, "旧正文")
    }
    // MARK: - 右栏：延时落盘状态机（真实 AppState + 手动时钟）

    private func makeManualModel() -> (
        scheduler: ManualDraftScheduler,
        saver: AnnotationDraftAutoSave,
        model: AnnotationPanelDraftModel
    ) {
        let scheduler = ManualDraftScheduler()
        let saver = AnnotationDraftAutoSave(delay: 0.45, scheduler: scheduler.schedule)
        return (scheduler, saver, AnnotationPanelDraftModel(autoSave: saver))
    }

    func testRightPanelAutoSaveCoalescesRapidTypingAndCancelsDelayedWrite() {
        let scheduler = ManualDraftScheduler()
        let saver = AnnotationDraftAutoSave(delay: 0.45, scheduler: scheduler.schedule)
        var stored: [AnnotationDraftAutoSave.Pending] = []
        let base = "旧正文"

        saver.schedule(.init(text: "甲", baseBody: base)) { stored.append($0) }
        saver.schedule(.init(text: "甲乙", baseBody: base)) { stored.append($0) }
        saver.schedule(.init(text: "甲乙丙", baseBody: base)) { stored.append($0) }
        XCTAssertEqual(scheduler.works.count, 3)
        XCTAssertTrue(stored.isEmpty, "停笔前不落盘")

        scheduler.runAll()
        XCTAssertEqual(stored, [.init(text: "甲乙丙", baseBody: base)],
                       "短时间连续输入只落最后一次")

        // 取消待写：旧延迟任务不得复活。
        saver.schedule(.init(text: "会被取消", baseBody: base)) { stored.append($0) }
        saver.cancelPending()
        scheduler.runAll()
        XCTAssertEqual(stored.count, 1)

        // 失焦 / 收起：立即写，不等停笔；之后的延迟任务不再重复写。
        saver.schedule(.init(text: "失焦立即写", baseBody: base)) { stored.append($0) }
        XCTAssertTrue(saver.flush { stored.append($0) })
        scheduler.runAll()
        XCTAssertEqual(stored.map(\.text), ["甲乙丙", "失焦立即写"])
    }

    func testRightPanelModelCoalescesTypingAndFlushesOnBlurSwitchClose() throws {
        let source = try makeSource("右栏停笔原文", body: "开头。\n\n右栏停笔引文。\n\n结尾。")
        let annotation = try repo.createAnnotation(
            anchor: try captureAnchor(for: source, quote: "右栏停笔引文"),
            body: "旧正文",
            title: "右栏批注"
        )
        app.select(source.id)
        let (scheduler, _, model) = makeManualModel()
        model.attach(app: app, annotation: annotation)
        XCTAssertEqual(model.draft, "旧正文")
        XCTAssertEqual(model.baseBody, "旧正文")

        // 短时间连续输入：停笔前不写 storage，不触发整窗发布。
        model.setDraft("旧正文甲")
        model.setDraft("旧正文甲乙")
        model.setDraft("旧正文甲乙丙")
        XCTAssertEqual(scheduler.works.count, 3)
        XCTAssertNil(app.restoreAnnotationDraft(forAnnotationID: annotation.id),
                     "停笔前不写 storage")
        scheduler.runAll()
        XCTAssertEqual(app.restoreAnnotationDraft(forAnnotationID: annotation.id)?.body, "旧正文甲乙丙")
        XCTAssertEqual(app.restoreAnnotationDraft(forAnnotationID: annotation.id)?.baseBody, "旧正文")

        // 还没停笔就失焦 / 切笔记 / 关窗：显式 flush 必须立即写，不等 0.45s。
        model.setDraft("切走或关窗前草稿")
        XCTAssertEqual(app.restoreAnnotationDraft(forAnnotationID: annotation.id)?.body, "旧正文甲乙丙",
                       "还没到停笔点，storage 仍是上一次")
        model.flushPendingDraft()
        XCTAssertEqual(app.restoreAnnotationDraft(forAnnotationID: annotation.id)?.body, "切走或关窗前草稿")
        XCTAssertEqual(app.restoreAnnotationDraft(forAnnotationID: annotation.id)?.baseBody, "旧正文")
        scheduler.runAll()
        XCTAssertEqual(app.restoreAnnotationDraft(forAnnotationID: annotation.id)?.body, "切走或关窗前草稿",
                       "已经 flush 过，旧延迟任务不覆盖最新草稿")

        // 改回与库里正文一致：立即清草稿，旧延迟任务不得复活。
        model.setDraft("旧正文")
        XCTAssertNil(app.restoreAnnotationDraft(forAnnotationID: annotation.id))
        scheduler.runAll()
        XCTAssertNil(app.restoreAnnotationDraft(forAnnotationID: annotation.id),
                     "回退到已保存正文后旧延迟写不能复活草稿")
        XCTAssertTrue(try repo.annotations().count == 1, "草稿读写不建新记录")
    }

    func testRightPanelModelSaveFailureRetriesAndCancelNoResurrect() throws {
        let source = try makeSource("右栏失败原文", body: "开头。\n\n右栏失败引文。\n\n结尾。")
        let annotation = try repo.createAnnotation(
            anchor: try captureAnchor(for: source, quote: "右栏失败引文"),
            body: "旧正文",
            title: "右栏批注"
        )
        app.select(source.id)
        let (scheduler, _, model) = makeManualModel()
        model.attach(app: app, annotation: annotation)

        let dir = vault.url.appendingPathComponent(VaultFormat.noteDir(for: NoteTypes.annotationID), isDirectory: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)

        model.setDraft("失败也要保留\n第二行")
        XCTAssertFalse(model.saveCurrent("失败也要保留\n第二行"), "写盘失败应返回 false")
        XCTAssertFalse(model.isConflict)
        XCTAssertTrue(model.saveError?.contains("保存批注失败") ?? false, model.saveError ?? "")
        XCTAssertEqual(try repo.annotation(id: annotation.id)?.body, "旧正文", "失败不改库")
        XCTAssertEqual(app.restoreAnnotationDraft(forAnnotationID: annotation.id)?.body, "失败也要保留\n第二行",
                       "失败立刻保留草稿")
        XCTAssertEqual(app.restoreAnnotationDraft(forAnnotationID: annotation.id)?.baseBody, "旧正文")
        scheduler.runAll()
        XCTAssertEqual(app.restoreAnnotationDraft(forAnnotationID: annotation.id)?.body, "失败也要保留\n第二行")

        // 恢复写入：同文本重试成功，成功后延迟写不得复活草稿。
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
        XCTAssertTrue(model.saveCurrent("失败也要保留\n第二行"))
        XCTAssertEqual(try repo.annotation(id: annotation.id)?.body, "失败也要保留\n第二行")
        XCTAssertNil(app.restoreAnnotationDraft(forAnnotationID: annotation.id))
        scheduler.runAll()
        XCTAssertNil(app.restoreAnnotationDraft(forAnnotationID: annotation.id),
                     "保存成功后旧延迟写不能复活草稿")
        XCTAssertEqual(try repo.annotation(id: annotation.id)?.body, "失败也要保留\n第二行")
        XCTAssertEqual(model.draft, "失败也要保留\n第二行")
    }

    func testRightPanelModelExternalChangeFlushesDraftKeepsBaseAndReloadCancelsDelayed() throws {
        let source = try makeSource("右栏外部原文", body: "开头。\n\n右栏外部引文。\n\n结尾。")
        let annotation = try repo.createAnnotation(
            anchor: try captureAnchor(for: source, quote: "右栏外部引文"),
            body: "旧正文",
            title: "右栏批注"
        )
        app.select(source.id)
        let (scheduler, _, model) = makeManualModel()
        model.attach(app: app, annotation: annotation)
        model.setDraft("本地草稿")

        // 外部（同步 / 另一窗口）已把正文改成另一段；此时本地草稿还没停笔落盘。
        _ = try repo.updateAnnotation(id: annotation.id, body: "外部新正文", title: "右栏批注")
        app.loadAll()
        app.select(source.id)
        model.externalBodyChanged("外部新正文")

        XCTAssertTrue(model.isConflict)
        XCTAssertTrue(model.saveError?.contains("外部") ?? false, model.saveError ?? "")
        XCTAssertEqual(app.restoreAnnotationDraft(forAnnotationID: annotation.id)?.body, "本地草稿",
                       "外部修改时立即保留本地草稿")
        XCTAssertEqual(app.restoreAnnotationDraft(forAnnotationID: annotation.id)?.baseBody, "旧正文",
                       "baseBody 保留起草时正文，不能用外部新正文顶掉")
        scheduler.runAll()
        XCTAssertEqual(try repo.annotation(id: annotation.id)?.body, "外部新正文",
                       "延迟写只写草稿，不改库")
        XCTAssertFalse(model.saveCurrent("本地草稿"), "旧基线保存必须被拦下")
        XCTAssertEqual(try repo.annotation(id: annotation.id)?.body, "外部新正文", "不覆盖外部正文")
        XCTAssertTrue(model.isConflict)

        // 载入最新：丢掉草稿并取消待写，之后的延迟任务不得复活。
        model.setDraft("载入前又改一笔")
        model.reloadLatest()
        XCTAssertEqual(model.draft, "外部新正文")
        XCTAssertEqual(model.baseBody, "外部新正文")
        XCTAssertFalse(model.isConflict)
        XCTAssertNil(model.saveError)
        XCTAssertNil(app.restoreAnnotationDraft(forAnnotationID: annotation.id))
        scheduler.runAll()
        XCTAssertNil(app.restoreAnnotationDraft(forAnnotationID: annotation.id),
                     "载入最新后旧延迟写不能复活草稿")

        // 没动过草稿时外部修改直接跟上，不留冲突。
        model.externalBodyChanged("外部又改一段")
        XCTAssertEqual(model.draft, "外部又改一段")
        XCTAssertEqual(model.baseBody, "外部又改一段")
        XCTAssertFalse(model.isConflict)
        XCTAssertNil(app.restoreAnnotationDraft(forAnnotationID: annotation.id))
    }

    func testRightPanelTypingAndDraftStoreDoNotPublishWholeWindowChange() throws {
        let source = try makeSource("右栏刷新原文", body: "开头。\n\n右栏刷新引文。\n\n结尾。")
        let annotation = try repo.createAnnotation(
            anchor: try captureAnchor(for: source, quote: "右栏刷新引文"),
            body: "旧正文",
            title: "右栏批注"
        )
        app.select(source.id)
        let (scheduler, _, model) = makeManualModel()
        model.attach(app: app, annotation: annotation)

        var published = 0
        let cancellable = app.objectWillChange.sink { _ in published += 1 }
        defer { cancellable.cancel() }

        // 逐字输入：只更新右栏这一行的草稿状态，不触发 AppState 发布（不重算整窗）。
        model.setDraft("旧正文一")
        model.setDraft("旧正文一二")
        model.setDraft("旧正文一二三")
        XCTAssertEqual(published, 0, "按键不触发 AppState 发布")
        XCTAssertNil(app.restoreAnnotationDraft(forAnnotationID: annotation.id))

        // 停笔落盘：写草稿文件 + storage，但草稿不是发布属性，仍不触发整窗刷新。
        scheduler.runAll()
        XCTAssertEqual(app.restoreAnnotationDraft(forAnnotationID: annotation.id)?.body, "旧正文一二三")
        XCTAssertEqual(published, 0, "草稿落盘不触发 AppState 发布")

        // 清草稿同样不走整窗刷新。
        model.flushPendingDraft()
        model.setDraft("旧正文")
        XCTAssertEqual(published, 0, "清草稿不触发 AppState 发布")
    }

    func testRightPanelModelFlushPersistsToStorageAcrossAppInstances() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("silvics-121-rightstorage-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let dbURL = dir.appendingPathComponent("silvics.sqlite")
        let vaultURL = dir.appendingPathComponent("vault", isDirectory: true)
        try FileManager.default.createDirectory(at: vaultURL, withIntermediateDirectories: true)
        let draftURL = dir.appendingPathComponent("annotation-drafts.json")

        let diskDB = try AppDatabase.makeOnDisk(at: dbURL)
        let diskRepo = GRDBNoteRepository(db: diskDB, vaultURL: vaultURL)
        var source = Note.draft(title: "右栏磁盘原文")
        source.body = "开头。\n\n右栏磁盘引文。\n\n结尾。"
        source = try diskRepo.save(source)
        let annotation = try diskRepo.createAnnotation(
            anchor: try XCTUnwrap(AnnotationAnchor.capture(
                in: source.body,
                range: (source.body as NSString).range(of: "右栏磁盘引文"),
                sourceId: source.id,
                sourceTitle: source.title
            )),
            body: "旧正文",
            title: "右栏磁盘批注"
        )

        let firstApp = AppState(repo: diskRepo)
        firstApp.select(source.id)
        let scheduler = ManualDraftScheduler()
        let saver = AnnotationDraftAutoSave(delay: 0.45, scheduler: scheduler.schedule)
        let model = AnnotationPanelDraftModel(autoSave: saver)
        model.attach(app: firstApp, annotation: annotation)
        model.setDraft("关窗前草稿")
        XCTAssertFalse(FileManager.default.fileExists(atPath: draftURL.path), "停笔前不写文件")
        model.flushPendingDraft()
        XCTAssertTrue(FileManager.default.fileExists(atPath: draftURL.path), "明确收起/关闭前 flush 写文件")
        scheduler.runAll()

        // 新 AppState 只从磁盘读：切笔记/重开后从 storage 恢复，不是从旧模型内存恢复。
        let secondDB = try AppDatabase.makeOnDisk(at: dbURL)
        let secondRepo = GRDBNoteRepository(db: secondDB, vaultURL: vaultURL)
        let secondApp = AppState(repo: secondRepo)
        secondApp.select(source.id)
        let saved = try XCTUnwrap(secondApp.restoreAnnotationDraft(forAnnotationID: annotation.id))
        XCTAssertEqual(saved.body, "关窗前草稿")
        XCTAssertEqual(saved.baseBody, "旧正文")
        let reopened = AnnotationPanelDraftModel(autoSave: AnnotationDraftAutoSave())
        reopened.attach(app: secondApp, annotation: annotation)
        XCTAssertEqual(reopened.draft, "关窗前草稿")
        XCTAssertEqual(reopened.baseBody, "旧正文")
        XCTAssertFalse(reopened.isConflict)

        // 载入最新（明确取消）后，新实例不得恢复旧草稿。
        reopened.reloadLatest()
        let thirdDB = try AppDatabase.makeOnDisk(at: dbURL)
        let thirdRepo = GRDBNoteRepository(db: thirdDB, vaultURL: vaultURL)
        let thirdApp = AppState(repo: thirdRepo)
        XCTAssertNil(thirdApp.restoreAnnotationDraft(forAnnotationID: annotation.id))
        XCTAssertEqual(try thirdRepo.annotation(id: annotation.id)?.body, "旧正文")
    }
    private func makeDiskPanelFixture(
        label: String
    ) throws -> (
        dir: URL,
        dbURL: URL,
        vaultURL: URL,
        draftURL: URL,
        source: Note,
        annotation: Note,
        app: AppState
    ) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("silvics-121-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dbURL = dir.appendingPathComponent("silvics.sqlite")
        let vaultURL = dir.appendingPathComponent("vault", isDirectory: true)
        try FileManager.default.createDirectory(at: vaultURL, withIntermediateDirectories: true)
        let draftURL = dir.appendingPathComponent("annotation-drafts.json")
        let diskDB = try AppDatabase.makeOnDisk(at: dbURL)
        let diskRepo = GRDBNoteRepository(db: diskDB, vaultURL: vaultURL)
        var source = Note.draft(title: "\(label)原文")
        source.body = "开头。\n\n\(label)引文。\n\n结尾。"
        source = try diskRepo.save(source)
        let anchor = try XCTUnwrap(AnnotationAnchor.capture(
            in: source.body,
            range: (source.body as NSString).range(of: "\(label)引文"),
            sourceId: source.id,
            sourceTitle: source.title
        ))
        let annotation = try diskRepo.createAnnotation(anchor: anchor, body: "旧正文", title: "\(label)批注")
        let app = AppState(repo: diskRepo)
        app.aiSettings = AISettings()
        app.aiSettings.panelTab = AISettings.PanelTab.annotations.rawValue
        app.select(source.id)
        return (dir, dbURL, vaultURL, draftURL, source, annotation, app)
    }

    private func hostPanel(app: AppState) -> (window: NSWindow, hosting: NSView, input: AnnotationInputTextView) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 560),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let hosting = NSHostingView(
            rootView: RefinedReferencePanel().environmentObject(app).frame(width: 400, height: 540)
        )
        window.contentView = hosting
        window.makeKeyAndOrderFront(nil)
        addTeardownBlock { window.orderOut(nil) }
        pump(0.3)
        hosting.layoutSubtreeIfNeeded()
        guard let input = findAnnotationInput(in: hosting) else {
            XCTFail("右栏批注输入框应已显示")
            // 返回占位会失去意义；直接用一个空输入框让后续断言失败得更明确。
            return (window, hosting, AnnotationInputTextView(frame: .zero))
        }
        return (window, hosting, input)
    }

    func testRightPanelSwitchAwayFlushesPendingDraftBeforeDebounce() throws {
        let fixture = try makeDiskPanelFixture(label: "切走")
        addTeardownBlock { try? FileManager.default.removeItem(at: fixture.dir) }
        let other = try repoOtherSource(fixture: fixture)
        let host = hostPanel(app: fixture.app)
        host.window.makeFirstResponder(host.input)
        pump(0.05)

        host.input.string = "切走前草稿"
        host.input.didChangeText()
        pump(0.05)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.draftURL.path), "停笔前不写")

        // 切到另一篇：行 onDisappear 立即 flush，不等 0.45s 停笔。
        fixture.app.select(other.id)
        let deadline = Date().addingTimeInterval(0.25)
        while !FileManager.default.fileExists(atPath: fixture.draftURL.path) && Date() < deadline {
            pump(0.01)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.draftURL.path),
                      "切笔记立即落盘待写草稿，不等停笔")
        let stored = AnnotationDraftStore(fileURL: fixture.draftURL)
        let key = AnnotationDraftKey.existing(
            annotationId: fixture.annotation.id,
            sourceId: fixture.source.id,
            library: fixture.app.annotationLibraryKey
        )
        XCTAssertEqual(stored.draft(for: key)?.body, "切走前草稿")
        XCTAssertEqual(stored.draft(for: key)?.baseBody, "旧正文")

        // 过了原停笔点也不会再写一次 / 覆盖。
        pump(0.6)
        let after = AnnotationDraftStore(fileURL: fixture.draftURL)
        XCTAssertEqual(after.draft(for: key)?.body, "切走前草稿")
    }

    private func repoOtherSource(fixture: (
        dir: URL, dbURL: URL, vaultURL: URL, draftURL: URL, source: Note, annotation: Note, app: AppState
    )) throws -> Note {
        // 借用同一个 AppState 的 repo 新建另一篇；行为空，不引用批注。
        var other = Note.draft(title: "另一篇")
        other.body = "另一篇正文。"
        let saved = try fixture.app.repo.save(other)
        fixture.app.loadAll()
        return saved
    }

    func testRightPanelBlurSaveFailureKeepsDraftBeforeDebounce() throws {
        let fixture = try makeDiskPanelFixture(label: "失焦失败")
        addTeardownBlock { try? FileManager.default.removeItem(at: fixture.dir) }
        let annotationsDir = fixture.vaultURL.appendingPathComponent(
            VaultFormat.noteDir(for: NoteTypes.annotationID),
            isDirectory: true
        )
        let host = hostPanel(app: fixture.app)
        host.window.makeFirstResponder(host.input)
        pump(0.05)

        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: annotationsDir.path)
        addTeardownBlock {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: annotationsDir.path)
        }

        host.input.string = "失焦失败草稿"
        host.input.didChangeText()
        pump(0.05)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.draftURL.path), "停笔前不写")

        // 真实失焦：触发保存；写盘失败时必须立刻保留草稿，不等停笔。
        host.window.makeFirstResponder(nil)
        let deadline = Date().addingTimeInterval(0.35)
        while !FileManager.default.fileExists(atPath: fixture.draftURL.path) && Date() < deadline {
            pump(0.01)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.draftURL.path),
                      "失焦保存失败立刻保留草稿")
        let stored = AnnotationDraftStore(fileURL: fixture.draftURL)
        let key = AnnotationDraftKey.existing(
            annotationId: fixture.annotation.id,
            sourceId: fixture.source.id,
            library: fixture.app.annotationLibraryKey
        )
        XCTAssertEqual(stored.draft(for: key)?.body, "失焦失败草稿")
        XCTAssertEqual(stored.draft(for: key)?.baseBody, "旧正文")
        XCTAssertEqual(try fixture.app.repo.annotation(id: fixture.annotation.id)?.body, "旧正文",
                       "保存失败不改库")
    }
}
