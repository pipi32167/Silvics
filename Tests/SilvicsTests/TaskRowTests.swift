import XCTest
@testable import Silvics

/// issue #70 第 2 步：任务行识别。
///
/// 用例编号对应 `docs/计划-待办任务双链.md` 第 13.1 节 T01–T10b。
/// 两层分开测：`TaskRowScanner` 只看语法，`TaskRefs`（经 `repo.taskRows`）再查类型。
/// 相容用例（T17–T19）在 `TaskRowCompatTests`。
final class TaskRowTests: XCTestCase {

    private let vault = TempVault("taskrow")
    private var repo: GRDBNoteRepository!

    override func setUpWithError() throws {
        repo = vault.repo(try AppDatabase.makeInMemory())
    }

    override func tearDown() {
        repo = nil
    }

    // MARK: - 夹具

    @discardableResult
    private func task(_ title: String, status: TaskStatus = .todo, body: String = "") throws -> Note {
        try repo.createTask(title: title, body: body, status: status)
    }

    private func refs(_ body: String) throws -> [TaskRowRef] {
        try repo.taskRows(in: body)
    }

    // MARK: - T01 带复选框的引用是任务行

    func testT01CheckedTaskRowIsTaskRow() throws {
        let created = try task("买咖啡豆")

        let found = try refs("- [ ] [[买咖啡豆]]")
        XCTAssertEqual(found.count, 1)
        let row = try XCTUnwrap(found.first)
        XCTAssertEqual(row.lineIndex, 0)
        XCTAssertEqual(row.markerRange, NSRange(location: 0, length: 6), "`- [ ] ` 整段都是标记")
        XCTAssertEqual(row.taskId, created.id)
        XCTAssertEqual(row.target, "买咖啡豆")
        XCTAssertEqual(row.status, .todo)
        XCTAssertEqual(row.trailing, "")
        XCTAssertFalse(row.isDangling)
    }

    // MARK: - T02 `* [x]` 也是任务行，方括号不作数

    func testT02CheckedBoxIsRecordedButStatusComesFromTask() throws {
        _ = try task("确认 PG 版本", status: .workInProgress)

        let row = try XCTUnwrap(try refs("* [x] [[确认 PG 版本]]").first)
        XCTAssertTrue(row.checked, "原文 `[x]` 要记下来")
        XCTAssertEqual(row.status, .workInProgress, "状态取任务笔记，不取方括号")
        XCTAssertTrue(row.isOpen)
        XCTAssertEqual(row.markerRange, NSRange(location: 0, length: 6))
    }

    // MARK: - T03 链接后面的备注进 trailing

    func testT03TrailingNoteGoesToTrailing() throws {
        _ = try task("买咖啡豆")

        let row = try XCTUnwrap(try refs("- [ ] [[买咖啡豆]] 顺路买滤纸").first)
        XCTAssertEqual(row.target, "买咖啡豆")
        XCTAssertEqual(row.trailing, "顺路买滤纸")
    }

    // MARK: - T04 只有项目符号没有复选框也是任务引用行（issue #97 改）

    func testT04BulletLinkWithoutCheckboxIsTaskRow() throws {
        let created = try task("买咖啡豆")

        let line = try XCTUnwrap(TaskRowScanner.rows(in: "- [[买咖啡豆]]").first, "语法层就认")
        XCTAssertEqual(line.markerRange, NSRange(location: 0, length: 2), "标记区间从行首算到文字起点")
        XCTAssertFalse(line.checked, "没有复选框，方括号一律未勾选")
        let row = try XCTUnwrap(try refs("- [[买咖啡豆]]").first)
        XCTAssertEqual(row.taskId, created.id)
        XCTAssertEqual(row.target, "买咖啡豆")
    }

    // MARK: - T05 目标不是任务时仍按行内待办处理

    func testT05LinkToPlainNoteIsInlineTodo() throws {
        _ = try task("真任务")
        _ = try repo.create(title: "笔记")

        let body = "- [ ] [[笔记]]"
        XCTAssertEqual(TaskRowScanner.rows(in: body).count, 1, "语法层分不出类型")
        XCTAssertTrue(try refs(body).isEmpty, "目标是笔记，不是任务行")
        XCTAssertEqual(JournalTodos.openCount(in: body), 1, "按行内待办算，一条都不少")
    }

    // MARK: - T06 悬空任务行要能被识别

    func testT06DanglingTaskRowIsIdentified() throws {
        let row = try XCTUnwrap(try refs("- [ ] [[还没建出来的待办]]").first)

        XCTAssertEqual(row.target, "还没建出来的待办")
        XCTAssertNil(row.taskId, "解析不到 id")
        XCTAssertNil(row.status)
        XCTAssertTrue(row.isDangling, "第 3 步的「新建待办」靠它")
        XCTAssertTrue(row.isOpen, "没有状态的行按未完成算")
        XCTAssertFalse(row.countsAsOpen, "但不算进日记的未完成数：它还没有任务，也没有状态")
    }

    // MARK: - T07 围栏代码块里的不算

    func testT07FencedRowsAreNotTaskRows() throws {
        _ = try task("任务")
        let body = """
        ```
        - [ ] [[任务]]
        ```
        """
        XCTAssertTrue(TaskRowScanner.rows(in: body).isEmpty)
        XCTAssertTrue(try refs(body).isEmpty)
        XCTAssertEqual(JournalTodos.openCount(in: body), 0, "代码块里的行内待办也不算")
    }

    // MARK: - T08 一行多个链接只认第一个

    func testT08OnlyFirstLinkIsTheTaskRow() throws {
        let a = try task("A")
        _ = try task("B")

        let found = try refs("- [ ] [[A]] [[B]]")
        XCTAssertEqual(found.count, 1, "一个复选框只表达一个状态")
        let row = try XCTUnwrap(found.first)
        XCTAssertEqual(row.taskId, a.id)
        XCTAssertEqual(row.target, "A")
        XCTAssertEqual(row.trailing, "[[B]]", "第二个链接只当备注")
    }

    // MARK: - T09 有序列表不算

    func testT09OrderedListIsNotTaskRow() throws {
        _ = try task("任务")

        let body = "1. [ ] [[任务]]"
        XCTAssertTrue(TaskRowScanner.rows(in: body).isEmpty, "有序列表表达顺序，不表达待办")
        XCTAssertTrue(try refs(body).isEmpty)
        XCTAssertEqual(JournalTodos.openCount(in: body), 0, "也不是行内待办")
    }

    // MARK: - T10 缩进 4 空格仍是任务行

    func testT10IndentedRowIsTaskRow() throws {
        let created = try task("任务")

        let row = try XCTUnwrap(try refs("    - [ ] [[任务]]").first)
        XCTAssertEqual(row.taskId, created.id)
        XCTAssertEqual(row.markerRange, NSRange(location: 0, length: 10), "定位键是行首：缩进 4 + 标记 6")
    }

    // MARK: - T10a 删掉 `[ ]` 只是换成无复选框写法，任务本身不动

    func testT10aRemovingCheckboxFallsBackToPlainForm() throws {
        let created = try task("任务", status: .workInProgress)

        XCTAssertEqual(try refs("- [ ] [[任务]]").first?.markerRange, NSRange(location: 0, length: 6))
        let plain = try XCTUnwrap(try refs("- [[任务]]").first, "没有复选框也还是任务引用行（#97）")
        XCTAssertEqual(plain.markerRange, NSRange(location: 0, length: 2), "只剩项目符号")
        XCTAssertEqual(plain.taskId, created.id, "状态仍取任务笔记")

        let unchanged = try XCTUnwrap(try repo.task(id: created.id))
        XCTAssertEqual(unchanged.taskStatus, .workInProgress, "改正文不影响任务状态")
        XCTAssertEqual(unchanged.updatedAt, created.updatedAt)
    }

    // MARK: - T10b 状态 done 而原文仍是 `[ ]`

    func testT10bDoneStatusIgnoresUncheckedBox() throws {
        let created = try task("任务", status: .todo)
        _ = try repo.setTaskStatus(id: created.id, status: .done)

        let row = try XCTUnwrap(try refs("- [ ] [[任务]]").first)
        XCTAssertFalse(row.checked, "识别层只记原文，正文不被回写")
        XCTAssertEqual(row.status, .done, "状态由任务给出")
        XCTAssertFalse(row.isOpen)
    }
    // MARK: - T10c 裸链接（issue #97）

    func testT10cBareLinkToTaskIsTaskRow() throws {
        let created = try task("确认导出格式", status: .workInProgress)

        let line = try XCTUnwrap(TaskRowScanner.rows(in: "[[确认导出格式]]").first)
        XCTAssertEqual(line.markerRange, NSRange(location: 0, length: 0), "没有标记可藏，定位键是行首")

        let row = try XCTUnwrap(try refs("[[确认导出格式]]").first)
        XCTAssertEqual(row.taskId, created.id)
        XCTAssertEqual(row.status, .workInProgress)
        XCTAssertEqual(row.trailing, "")
    }

    // MARK: - T10j 缩进的 `- [[X]]` 与列表标记同一个 location（issue #97）

    /// 缩进的 `  - [[X]]`：标记区间从行首算起，与 `ListMarker.markerRange.location` 对齐。
    /// 绘制层靠这个对齐跳过项目符号；错一位就会同时画出项目符号与状态图形。
    func testT10jIndentedBulletSharesMarkerLocationWithListMarker() throws {
        _ = try task("重跑回归用例")
        let body = "  - [[重跑回归用例]]"

        let row = try XCTUnwrap(try refs(body).first)
        XCTAssertEqual(row.form, .bullet)
        XCTAssertEqual(row.markerRange.location, 0, "定位键是行首（含缩进），与 ListMarker 同一口径")

        let marker = try XCTUnwrap(MarkdownStyler.listMarkers(in: body).first)
        XCTAssertEqual(
            ListLayout.markersToDraw(
                MarkdownStyler.listMarkers(in: body),
                taskRowLocations: [row.markerRange.location]
            ).count,
            0,
            "同一 location，这一行的项目符号不画：\(marker.kind)"
        )
    }

    // MARK: - T10d 裸链接带行尾备注

    func testT10dBareLinkKeepsTrailingRemark() throws {
        _ = try task("确认导出格式")

        let row = try XCTUnwrap(try refs("[[确认导出格式]] 等运维确认").first)
        XCTAssertEqual(row.target, "确认导出格式")
        XCTAssertEqual(row.trailing, "等运维确认", "备注只显示，不落盘")
    }

    // MARK: - T10e 目标不是任务的裸链接不算

    func testT10eBareLinkToNoteIsNotTaskRow() throws {
        _ = try repo.create(title: "迁移笔记")

        XCTAssertEqual(TaskRowScanner.rows(in: "[[迁移笔记]]").count, 1, "语法层分不出类型")
        XCTAssertTrue(try refs("[[迁移笔记]]").isEmpty, "目标是笔记，不是任务引用行")
        XCTAssertTrue(try refs("- [[迁移笔记]]").isEmpty)
    }

    // MARK: - T10f 悬空裸链接不挂任务入口

    func testT10fDanglingBareLinkIsNotTaskRow() throws {
        XCTAssertTrue(try refs("[[还没建出来的待办]]").isEmpty, "裸链接不声明是待办，不能给它挂新建入口")
        XCTAssertTrue(try refs("- [[还没建出来的待办]]").isEmpty)
        XCTAssertFalse(try refs("- [ ] [[还没建出来的待办]]").isEmpty, "复选框写法仍是悬空任务行（T06）")
    }

    // MARK: - T10g 围栏代码块里的裸链接不算

    func testT10gFencedBareLinkIsNotTaskRow() throws {
        _ = try task("任务")
        let body = """
        ```
        [[任务]]
        - [[任务]]
        ```
        """
        XCTAssertTrue(TaskRowScanner.rows(in: body).isEmpty)
        XCTAssertTrue(try refs(body).isEmpty)
    }

    // MARK: - T10h 句子中间的链接、有序列表都不算

    func testT10hSentenceAndOrderedListAreNotTaskRows() throws {
        _ = try task("任务")

        XCTAssertTrue(try refs("今天要处理 [[任务]] 这件事").isEmpty, "链接不在行首就不是任务引用行")
        XCTAssertTrue(try refs("1. [[任务]]").isEmpty, "有序列表表达顺序，不表达待办")
        XCTAssertTrue(try refs("1. [ ] [[任务]]").isEmpty)
    }

    // MARK: - T10i 一行多个链接只认第一个（裸链接写法）

    func testT10iBareLinkTakesFirstLinkOnly() throws {
        let a = try task("A")
        _ = try task("B")

        let rows = try refs("[[A]] [[B]]")
        XCTAssertEqual(rows.count, 1, "一行只表达一件事")
        XCTAssertEqual(rows.first?.taskId, a.id)
        XCTAssertEqual(rows.first?.trailing, "[[B]]", "第二个链接只当备注")
    }

}
