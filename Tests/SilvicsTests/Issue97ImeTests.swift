import AppKit
import XCTest
@testable import Silvics

/// issue #97 第 4 项：中文输入法组字期间，任务引用行的行首图形整片消失。
///
/// 用户报的场景：日记里三条任务引用行（裸链接 / 有项目符号没复选框 / 完整复选框），
/// 用拼音打字时行首图形全部不见；下方普通列表项的项目符号还在。
///
/// 根因：组字期间 `restyle` 让路，`refreshDecorationsDuringComposition` 只补了一部分装饰，
/// 任务行（`TaskRefs.rows`）停在组字前的偏移上；`taskRowsMatchCurrentText` 一比长度就整批作废，
/// 而 `- [[X]]` / `[[X]]` 的行首图形只认这一批 —— 于是只剩还留在 `listMarkers` 里的复选框写法。
///
/// 本文件两层分开测：
/// 1. `TaskRowRealign`（纯函数，不碰 AppKit）：按 `lineIndex` 重新对齐偏移。
/// 2. `EditorTextView` 真组字：`setMarkedText` 之后图形仍在正确位置（用例编号 R09，
///    见 `docs/日记编辑器边界用例.md` 4.1）。
@MainActor
final class Issue97ImeTests: XCTestCase {

    private var vault: TempVault!
    private var repo: GRDBNoteRepository!

    override func setUpWithError() throws {
        vault = TempVault("issue97-ime")
        repo = vault.repo(try AppDatabase.makeInMemory())
    }

    override func tearDown() {
        repo = nil
        vault = nil
    }

    // MARK: - 夹具

    @discardableResult
    private func task(_ title: String, status: TaskStatus) throws -> Note {
        try repo.createTask(title: title, status: status)
    }

    private func refs(_ body: String) throws -> [TaskRowRef] {
        try repo.taskRows(in: body)
    }

    /// 某条任务行的 `linkRange` 在当前正文里取出来的文字。区间对不对看它，不看数字。
    private func linkText(_ row: TaskRowRef, in text: String) -> String {
        (text as NSString).substring(with: row.linkRange)
    }

    /// 行号（0 起，按 `\n` 分行）对应的行首 UTF-16 偏移。
    private func lineStart(_ text: String, _ line: Int) -> Int {
        let ns = text as NSString
        var offset = 0
        for _ in 0..<line {
            let newline = ns.range(of: "\n", range: NSRange(location: offset, length: ns.length - offset))
            guard newline.location != NSNotFound else { break }
            offset = newline.location + 1
        }
        return offset
    }

    /// 在 `index` 处插一段文字。模拟组字：正文变长，后面的行整体后移。
    private func inserting(_ text: String, _ insert: String, at index: Int) -> String {
        let ns = text as NSString
        return ns.replacingCharacters(in: NSRange(location: index, length: 0), with: insert)
    }

    /// 建一篇日记、让 `AppState` 选中它，再照 `AppState` 的那一套接线造一个真编辑器。
    private func makeEditor(
        _ text: String,
        caret: Int,
        app: AppState
    ) -> (EditorTextView, NSWindow, NoteEditorView.Coordinator) {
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
        textView.string = text

        let parent = NoteEditorView(
            initialText: text,
            text: text,
            resolvedKeys: app.resolvedKeys,
            taskTable: app.taskRowTable,
            mentions: [],
            appearance: AppearanceSettings(),
            editable: true,
            rendersWikiLinks: true,
            onChange: { [weak app] text in app?.bodyDidChange(text) },
            onTaskStatusChange: { [weak app] taskId, status in app?.setTaskStatus(id: taskId, status: status) },
            completionProvider: { _, _ in [] },
            onRequestNewNote: nil,
            onOpenLink: { _ in }
        )
        let coordinator = parent.makeCoordinator()
        coordinator.wire(textView: textView)
        coordinator.attach(textView: textView, scrollView: scrollView)
        textView.setSelectedRange(NSRange(location: caret, length: 0))
        coordinator.restyle(force: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)
        textView.layoutSubtreeIfNeeded()
        return (textView, window, coordinator)
    }

    /// 行首偏移处画出来的行首图形。
    private func graphic(at location: Int, in editor: EditorTextView) -> TodoCheckbox? {
        editor.subviews.compactMap { $0 as? TodoCheckbox }.first { $0.lineLocation == location }
    }

    /// 某段第一视觉行的矩形（视图坐标，已含容器原点）。
    private func firstLineFrame(_ editor: EditorTextView, at index: Int) -> NSRect? {
        guard let manager = editor.textLayoutManager else { return nil }
        let ns = editor.string as NSString
        let paragraph = ns.paragraphRange(for: NSRange(location: index, length: 0))
        guard let start = manager.location(manager.documentRange.location, offsetBy: paragraph.location),
              let end = manager.location(start, offsetBy: paragraph.length),
              let range = NSTextRange(location: start, end: end) else { return nil }
        manager.ensureLayout(for: range)
        var top: NSRect?
        manager.enumerateTextSegments(in: range, type: .standard, options: []) { _, frame, _, _ in
            if top == nil || frame.minY < top!.minY { top = frame }
            return true
        }
        guard let frame = top else { return nil }
        return frame.offsetBy(dx: editor.textContainerOrigin.x, dy: editor.textContainerOrigin.y)
    }

    // MARK: - realign：组字串插在任务行之前

    /// 组字串插在三条任务行**之前**：偏移全部平移到新位置，写法与任务归属一个都不变。
    func testComposedTextAboveRowsShiftsAllThreeForms() throws {
        try task("确认导出格式", status: .workInProgress)
        try task("排查导出超时", status: .test)
        try task("重跑回归用例", status: .todo)
        let body = "## 工作\n[[确认导出格式]]\n- [[排查导出超时]]\n- [ ] [[重跑回归用例]]"
        // 组字串落在第 0 行行尾：三条任务行整体后移 5 个字符。
        let composed = inserting(body, "nihao", at: 5)

        let rows = try refs(body)
        XCTAssertEqual(rows.count, 3, "夹具：三种写法各一条")
        let realigned = TaskRowRealign.realigned(rows, in: composed)

        XCTAssertEqual(realigned.count, 3, "三条都要保住")
        for (old, new) in zip(rows, realigned) {
            let start = lineStart(composed, old.lineIndex)
            XCTAssertEqual(new.lineIndex, old.lineIndex, "行号不动")
            XCTAssertEqual(new.form, old.form, "写法不动")
            XCTAssertEqual(new.target, old.target, "目标不动")
            XCTAssertEqual(new.taskId, old.taskId, "任务归属不动")
            XCTAssertEqual(new.status, old.status, "状态不动")
            XCTAssertEqual(new.checked, old.checked, "原文方括号不动")
            XCTAssertEqual(new.markerRange.location, start, "定位键＝新的行首")
            XCTAssertGreaterThan(new.markerRange.location, old.markerRange.location, "确实后移了")
            XCTAssertEqual(new.markerRange.length, old.markerRange.length, "前缀长度不变")
            XCTAssertEqual(new.linkRange.location, start + old.markerRange.length, "链接从文字起点开始")
            XCTAssertEqual(linkText(new, in: composed), "[[\(old.target)]]", "区间落在链接上")
        }
    }

    // MARK: - realign：组字串插在某个任务行行内

    /// 组字串插在某一行的行内（链接之后的备注里）：这一行仍定位得到行首，
    /// 链接区间也对得上，它下面的行照常后移。
    func testCompositionInsideRowKeepsLineStart() throws {
        try task("编排导出顺序", status: .workInProgress)
        try task("重跑回归用例", status: .todo)
        let body = "## 工作\n[[编排导出顺序]]\n- [ ] [[重跑回归用例]]"
        let rows = try refs(body)
        // 插到最后一行链接的后面：这一行的写法、目标都没变。
        let composed = inserting(body, "x", at: (body as NSString).length)

        let realigned = TaskRowRealign.realigned(rows, in: composed)

        XCTAssertEqual(realigned.count, 2, "两条都在")
        let first = try XCTUnwrap(realigned.first)
        XCTAssertEqual(first.markerRange.location, lineStart(composed, 1), "裸链接行行首")
        XCTAssertEqual(linkText(first, in: composed), "[[编排导出顺序]]")
        let second = try XCTUnwrap(realigned.last)
        XCTAssertEqual(second.markerRange.location, lineStart(composed, 2), "行内插入不改行首")
        XCTAssertEqual(second.markerRange.length, 6, "`- [ ] ` 仍是 6 个字符")
        XCTAssertEqual(linkText(second, in: composed), "[[重跑回归用例]]", "链接区间不动")
    }

    // MARK: - realign：三种写法的定位键都是行首

    /// `- [ ] [[X]]` / `- [[X]]` / `[[X]]` 三种写法，realign 后 `markerRange.location` 都等于行首。
    /// 缩进行一起验：定位键含行首缩进（与 `ListMarker.markerRange.location` 同一口径）。
    func testEachFormRealignsToItsLineStart() throws {
        try task("甲", status: .todo)
        try task("乙", status: .todo)
        try task("丙", status: .todo)
        let body = "## 工作\n- [ ] [[甲]]\n- [[乙]]\n    [[丙]]"
        let composed = inserting(body, "nihao", at: 5)

        let rows = try refs(body)
        XCTAssertEqual(rows.map(\.form), [.checkbox, .bullet, .bare], "夹具：三种写法")
        let realigned = TaskRowRealign.realigned(rows, in: composed)

        XCTAssertEqual(realigned.map(\.form), [.checkbox, .bullet, .bare])
        for row in realigned {
            XCTAssertEqual(row.markerRange.location, lineStart(composed, row.lineIndex), row.target)
        }
        XCTAssertEqual(realigned.map(\.markerRange.length), [6, 2, 0], "前缀长度分别是 `- [ ] ` / `- ` / 空")
    }

    // MARK: - realign：丢掉对不上的行

    /// 行数变少：`lineIndex` 已经不存在、或那个行号上已经换成了别的一条 —— 都丢掉，
    /// 不复用旧偏移（复用就是把图形画到别人那一行上）。
    func testDeletedLineDropsItsRow() throws {
        let a = try task("甲", status: .todo)
        let b = try task("乙", status: .todo)
        let c = try task("丙", status: .todo)
        let body = "[[甲]]\n[[乙]]\n[[丙]]"
        // 删掉中间那一行：丙顶到第 1 行，第 2 行不存在了。
        let shrunk = "[[甲]]\n[[丙]]"

        let rows = try refs(body)
        XCTAssertEqual(rows.map(\.taskId), [a.id, b.id, c.id], "夹具：三条")
        let realigned = TaskRowRealign.realigned(rows, in: shrunk)

        XCTAssertEqual(realigned.count, 1, "只剩第一条还对得上：\(realigned.map(\.target))")
        XCTAssertEqual(realigned.first?.taskId, a.id)
        XCTAssertFalse(realigned.contains { $0.taskId == b.id }, "乙那一行没了")
        XCTAssertFalse(realigned.contains { $0.taskId == c.id }, "丙换了行号，不许复用旧偏移")
        XCTAssertEqual(realigned.first?.markerRange.location, 0)
    }

    /// 同一行已经换了个链接（组字串落在 `[[ ]]` 里）：目标变了就不认这一行。
    func testChangedLinkTargetDropsItsRow() throws {
        let a = try task("甲", status: .todo)
        _ = try task("丙", status: .todo)
        let body = "[[甲]]\n[[丙]]"
        let composed = inserting(body, "续", at: 2)

        let rows = try refs(body)
        let realigned = TaskRowRealign.realigned(rows, in: composed)

        XCTAssertEqual(realigned.count, 1, "第一条的目标变成「甲续」，已经不是同一个链接")
        XCTAssertEqual(realigned.first?.target, "丙")
        XCTAssertEqual(realigned.first?.markerRange.location, lineStart(composed, 1))
        XCTAssertFalse(realigned.contains { $0.taskId == a.id })
    }

    // MARK: - R09 组字期间任务行图形不消失

    /// 组字期间的对齐结果只算一次：`relayoutTodoCheckboxes` 与 `draw`（避项目符号）都读它，
    /// 每帧重算就是每帧全文重扫。
    func testComposingRealignIsComputedOncePerRefresh() throws {
        try task("确认导出格式", status: .workInProgress)
        let body = "## 工作\n[[确认导出格式]]"
        var journal = try repo.journalNote(on: "2026-12-13", using: [])
        journal.body = body
        journal = try repo.save(journal)
        let app = AppState(repo: repo)
        app.select(journal.id)
        let (editor, _, _) = makeEditor(body, caret: 5, app: app)
        let before = try refs(body)
        XCTAssertEqual(editor.debugComposingRealignCount, 0, "组字前一次都不算")
        XCTAssertNil(editor.composingTaskRows, "组字前没有缓存")

        editor.setMarkedText(
            "nihao",
            selectedRange: NSRange(location: 5, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        let afterCompose = editor.debugComposingRealignCount
        XCTAssertGreaterThanOrEqual(afterCompose, 1, "组字刷新要算一次")
        let cached = try XCTUnwrap(editor.composingTaskRows, "刷新时就把缓存填好")
        XCTAssertEqual(
            cached, TaskRowRealign.realigned(before, in: editor.string),
            "缓存里的行就是直接调 realign 的结果"
        )

        // 反复布局与重绘：两条读它的路都走一遍，不再重算。
        let location = lineStart(editor.string, 1)
        for _ in 0..<3 {
            editor.layoutSubtreeIfNeeded()
            editor.display()
            XCTAssertNotNil(graphic(at: location, in: editor), "重绘后图形还在自己那一行上")
        }
        XCTAssertEqual(editor.debugComposingRealignCount, afterCompose, "读缓存不算，一次组字只算一次")
        XCTAssertEqual(editor.composingTaskRows, cached, "缓存内容不因重复访问而变")
    }

    /// 组字串插在任务行**之前**：三种写法（裸链接 / 有项目符号 / 完整复选框）的行首图形
    /// 都要跟着正文后移，一个都不能少。老代码上这一条会红：前两种整片消失。
    func testComposingAboveTaskRowsKeepsAllThreeGraphics() throws {
        let titles = ["确认导出格式", "排查导出超时", "重跑回归用例"]
        let statuses: [TaskStatus] = [.workInProgress, .test, .todo]
        for (title, status) in zip(titles, statuses) {
            try task(title, status: status)
        }
        let body = """
        ## 工作
        [[确认导出格式]]
        - [[排查导出超时]]
        - [ ] [[重跑回归用例]]
        """
        var journal = try repo.journalNote(on: "2026-12-11", using: [])
        journal.body = body
        journal = try repo.save(journal)
        let app = AppState(repo: repo)
        app.select(journal.id)
        // 光标停在第一行行尾：组字往这一行里插字，下面三行整体后移。
        let caret = 5
        let (editor, _, _) = makeEditor(body, caret: caret, app: app)

        let before = try refs(body)
        XCTAssertEqual(before.count, 3, "夹具：三条任务引用行")
        for row in before {
            XCTAssertNotNil(graphic(at: row.markerRange.location, in: editor), "组字前每条都要有图形")
        }

        // 拼音组字：只走 `setMarkedText`，不提交（`insertText` 是上屏）。
        editor.setMarkedText(
            "nihao",
            selectedRange: NSRange(location: 5, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        XCTAssertTrue(editor.isComposingText, "夹具：确实在组字")
        let composed = editor.string
        XCTAssertEqual(composed.count, body.count + 5, "组字串是正文的一部分：\(composed)")

        for (row, expected) in zip(before, ["进行中", "测试中", "未完成"]) {
            let location = lineStart(composed, row.lineIndex)
            XCTAssertGreaterThan(location, row.markerRange.location, "这一行的行首后移了")
            let box = graphic(at: location, in: editor)
            XCTAssertNotNil(box, "组字期间第 \(row.lineIndex) 行的图形不许消失：\(composed)")
            XCTAssertEqual(box?.accessibilityValue() as? String, expected, "\(row.target) 的状态图形")
            let line = try XCTUnwrap(firstLineFrame(editor, at: location))
            XCTAssertEqual(box?.frame.midY ?? -1, line.midY, accuracy: 1, "图形要落在自己那一行上")
        }
    }

    /// 上屏之后回到真解析：`taskRows` 换回从当前正文算出来的那一批，不留 realign 的残留偏移。
    func testCommittingCompositionRestoresRealParse() throws {
        try task("确认导出格式", status: .workInProgress)
        try task("重跑回归用例", status: .todo)
        let body = "## 工作\n[[确认导出格式]]\n- [ ] [[重跑回归用例]]"
        var journal = try repo.journalNote(on: "2026-12-12", using: [])
        journal.body = body
        journal = try repo.save(journal)
        let app = AppState(repo: repo)
        app.select(journal.id)
        let (editor, _, _) = makeEditor(body, caret: 5, app: app)

        editor.setMarkedText(
            "nihao",
            selectedRange: NSRange(location: 5, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        editor.insertText("你好", replacementRange: NSRange(location: NSNotFound, length: 0))

        XCTAssertFalse(editor.isComposingText, "上屏就是组字结束")
        let committed = editor.string
        XCTAssertEqual(committed, "## 工作你好\n[[确认导出格式]]\n- [ ] [[重跑回归用例]]")
        let fresh = try refs(committed)
        XCTAssertEqual(editor.taskRows, fresh, "组字结束后走原来的 `setTaskRows`")
        XCTAssertEqual(editor.taskRows.map(\.target), ["确认导出格式", "重跑回归用例"])
        XCTAssertNil(editor.composingTaskRows, "上屏后不留 realign 的缓存（`setTaskRows` 清）")
        for row in fresh {
            XCTAssertNotNil(
                graphic(at: row.markerRange.location, in: editor),
                "上屏后图形在真解析的位置上：\(row.target)"
            )
        }

        // 再组一次、然后取消（`unmarkText`）：缓存同样要清，且回到真解析。
        editor.setMarkedText(
            "zaijian",
            selectedRange: NSRange(location: 7, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        XCTAssertNotNil(editor.composingTaskRows, "组字中缓存要有东西")
        editor.unmarkText()
        XCTAssertFalse(editor.isComposingText)
        XCTAssertNil(editor.composingTaskRows, "取消组字也清缓存")
        // 取消组字把组合串留在正文里（AppKit 语义），重排后又按当前正文真解析。
        XCTAssertEqual(editor.taskRows, try refs(editor.string), "回到真解析，不留对齐过的偏移")
    }
}
