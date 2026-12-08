import XCTest
@testable import Silvics

/// issue #70 第 1 步：任务类型与状态写入。
///
/// 用例编号对应 `docs/计划-待办任务双链.md` 第 13.2 节 T11–T16。
/// 状态变化只改任务笔记的 frontmatter，正文一个字都不碰。
final class TaskTests: XCTestCase {

    private let vault = TempVault("task")
    private var repo: GRDBNoteRepository!

    override func setUpWithError() throws {
        repo = vault.repo(try AppDatabase.makeInMemory())
    }

    override func tearDown() {
        repo = nil
    }

    // MARK: - 夹具

    /// 任务文件：`tasks/<id>.md`，不是 `notes/`。
    private func fileURL(_ id: String) -> URL {
        vault.url
            .appendingPathComponent(VaultFormat.noteDir(for: NoteTypes.taskID), isDirectory: true)
            .appendingPathComponent(VaultFormat.fileName(for: id))
    }

    private func fileText(_ id: String) throws -> String {
        try String(contentsOf: fileURL(id), encoding: .utf8)
    }

    /// 外部写进来的一份任务（模拟同步或手工编辑）：可以带未知键与到期日。
    private func importedTask(
        id: String,
        title: String,
        body: String,
        meta: [String: String],
        extra: VaultFormat.FrontmatterExtra = VaultFormat.FrontmatterExtra(),
        updatedAt: Int64 = 1_700_000_000_000
    ) -> VaultFormat.Note {
        VaultFormat.Note(
            id: id,
            title: title,
            status: .seedling,
            createdAt: 1_700_000_000_000,
            updatedAt: updatedAt,
            aliases: [],
            dismissed: [],
            body: body,
            type: NoteTypes.taskID,
            meta: meta,
            extra: extra
        )
    }

    private func sync() -> VaultSync {
        var settings = SyncSettings()
        settings.vaultPath = vault.url.path
        return VaultSync(repo: repo, settings: settings)
    }

    private func manifestEntry(_ id: String) throws -> VaultFormat.Manifest.Entry? {
        let url = vault.url.appendingPathComponent(VaultFormat.manifestName)
        let manifest = try XCTUnwrap(VaultFormat.decodeManifest(try Data(contentsOf: url)))
        return manifest.notes.first { $0.id == id }
    }

    /// 拆成 frontmatter 行与正文行，用于断言「只差 frontmatter」。
    private func split(_ text: String) -> (frontmatter: [String], body: [String]) {
        let lines = text.components(separatedBy: "\n")
        guard let end = lines.dropFirst().firstIndex(of: "---") else { return ([], lines) }
        return (Array(lines[1..<end]), Array(lines[(end + 1)...]))
    }

    // MARK: - 类型描述符（§4.1）

    func testTaskDescriptorMatchesPlan() {
        let task = NoteTypes.descriptor(for: NoteTypes.taskID)
        XCTAssertEqual(NoteTypes.all[NoteTypes.taskID], task, "任务要注册进注册表")
        XCTAssertTrue(NoteTypes.isKnown(NoteTypes.taskID))
        XCTAssertEqual(task.id, "task")
        XCTAssertEqual(task.fileDir, "tasks")
        XCTAssertTrue(task.titleEditable, "标题会改，id 不能由标题派生")
        XCTAssertTrue(task.validatesTitle)
        XCTAssertTrue(task.linkable)
        XCTAssertTrue(task.emitsLinks, "任务正文可以引用笔记与任务")
        XCTAssertFalse(task.isMentionTarget, "任务数量多，进提及会淹没建议")
        XCTAssertFalse(task.inMainList, "不进「全部」与孤儿统计")
        XCTAssertTrue(task.inQuickOpen, "⌘P 要能按标题打开任务")
        XCTAssertFalse(task.countsAsOrphan)
        XCTAssertFalse(task.scanMentions)
        XCTAssertTrue(task.tagsInBody)
        XCTAssertEqual(task.metaNamespace, "task")
        XCTAssertEqual(task.metaFields, ["status", "done", "due"])
        XCTAssertFalse(task.idIsDateDerived)
        XCTAssertEqual(VaultFormat.noteDir(for: NoteTypes.taskID), "tasks")
    }

    // MARK: - 状态取值（§5）

    func testTaskStatusValuesAndLabels() {
        XCTAssertEqual(
            TaskStatus.allCases.map(\.rawValue),
            ["backlog", "todo", "work_in_progress", "test", "done", "cancel"]
        )
        XCTAssertEqual(
            TaskStatus.allCases.map(\.label),
            ["待整理", "待办", "进行中", "测试中", "完成", "已取消"]
        )
        XCTAssertTrue(TaskStatus.backlog.isOpen)
        XCTAssertTrue(TaskStatus.workInProgress.isOpen)
        XCTAssertTrue(TaskStatus.test.isOpen)
        XCTAssertTrue(TaskStatus.done.isFinished)
        XCTAssertTrue(TaskStatus.cancel.isFinished)
        XCTAssertNil(TaskStatus(rawValue: "doing"), "不认识的值不映射到任何状态")
    }

    /// 六个状态各一个 emoji，非空且两两不重复：浅色下要能一眼分清（issue #94 第 2 条）。
    func testTaskStatusEmojiDistinctAndNonEmpty() {
        let emoji = TaskStatus.allCases.map(\.emoji)
        XCTAssertEqual(emoji.count, 6)
        XCTAssertFalse(emoji.contains(where: \.isEmpty), "每个状态都要有 emoji")
        XCTAssertEqual(Set(emoji).count, 6, "六个 emoji 互不相同")
        XCTAssertEqual(
            TaskStatus.allCases.map { "\($0.emoji) \($0.label)" },
            ["⏳ 待整理", "⬜ 待办", "🔄 进行中", "🧪 测试中", "✅ 完成", "❌ 已取消"],
            "同一份 emoji 表：列表、正文行尾、详情菜单都从这里取"
        )
    }

    // MARK: - 状态文字（§6.3）

    /// 行尾状态文字 = `emoji + 空格 + 中文名`，取舍不变：只在四种状态挂。
    func testRowLabelOnlyForFourStates() {
        XCTAssertEqual(
            TaskStatus.allCases.compactMap(\.rowLabel),
            ["⏳ 待整理", "🔄 进行中", "🧪 测试中", "❌ 已取消"],
            "`todo` 由空框、`done` 由勾选表达，行尾不再挂字"
        )
        for status in TaskStatus.allCases where status.rowLabel != nil {
            XCTAssertEqual(status.rowLabel, "\(status.emoji) \(status.label)", "文案就是 emoji 加中文名")
        }
        XCTAssertNil(TaskStatus.todo.rowLabel)
        XCTAssertNil(TaskStatus.done.rowLabel)
    }

    // MARK: - T11 未完成任务改 done

    func testT11CompletingOpenTaskWritesDoneAndKeepsBody() throws {
        let body = "## 背景\n迁移脚本卡在导出的 JSON 编码上。\n\n- [ ] 补一个回滚脚本\n"
        let created = try repo.createTask(title: "确认 PG 版本", body: body, status: .workInProgress)
        let doneAt = Date(timeIntervalSince1970: 1_800_000_000)

        let updated = try repo.setTaskStatus(id: created.id, status: .done, now: doneAt)

        XCTAssertEqual(updated.taskStatus, .done)
        XCTAssertEqual(updated.taskStatusRaw, "done")
        XCTAssertEqual(updated.taskDone, VaultFormat.timestamp(1_800_000_000_000), "进入 done 要写 task.done")
        XCTAssertEqual(updated.body, body, "状态变化不碰正文")

        let text = try fileText(created.id)
        XCTAssertTrue(text.contains("\n  status: done\n"), text)
        XCTAssertTrue(text.contains("\n  done: \(VaultFormat.timestamp(1_800_000_000_000))\n"), text)
        XCTAssertEqual(try VaultFormat.decode(text).body, body, "文件里的正文也不能动")
    }

    // MARK: - T12 已完成任务改回 todo

    func testT12ReopeningDoneTaskRemovesDone() throws {
        let created = try repo.createTask(title: "补一个回滚脚本", body: "正文\n", status: .todo)
        let done = try repo.setTaskStatus(id: created.id, status: .done, now: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertNotNil(done.taskDone)

        let reopened = try repo.setTaskStatus(id: created.id, status: .todo)

        XCTAssertEqual(reopened.taskStatus, .todo)
        XCTAssertNil(reopened.taskDone, "离开 done 要删掉 task.done，不留空值")
        let text = try fileText(created.id)
        XCTAssertFalse(text.contains("\n  done:"), text)
    }

    // MARK: - T14 不认识的 task.status

    func testT14UnknownStatusStaysInFileAndReadsAsUnknown() throws {
        let body = "旧版本写的状态。\n"
        let report = try repo.importVaultNotes([importedTask(
            id: "n-doing",
            title: "导出的 JSON 编码要一次写完",
            body: body,
            meta: [TaskFields.status: "doing", TaskFields.due: "2026-12-06"]
        )])
        XCTAssertEqual(report.inserted, 1, "\(report)")

        let note = try XCTUnwrap(try repo.task(id: "n-doing"))
        XCTAssertEqual(note.taskStatusRaw, "doing", "原值要能读到")
        XCTAssertNil(note.taskStatus, "不认识的状态不映射")
        XCTAssertTrue(note.isOpenTask, "未知状态归入未完成")
        XCTAssertEqual(note.taskDue, "2026-12-06")

        // 保存别的字段时，原值不能被改写。
        var edited = note
        edited.body = body + "补一句。\n"
        _ = try repo.save(edited)

        let text = try fileText("n-doing")
        XCTAssertTrue(text.contains("\n  status: doing\n"), text)
        XCTAssertEqual(try repo.task(id: "n-doing")?.taskStatusRaw, "doing")
    }

    // MARK: - T15 状态变化只刷新 updated

    func testT15StatusChangeRefreshesUpdatedAndKeepsOtherTaskKeys() throws {
        var extra = VaultFormat.FrontmatterExtra()
        extra.scalars["futureScalar"] = "别丢我"
        _ = try repo.importVaultNotes([importedTask(
            id: "n-t15",
            title: "状态变化只动 updated 与 task 段",
            body: "正文不参与状态变化。\n",
            meta: [TaskFields.status: "todo", TaskFields.due: "2026-12-06", "priority": "高"],
            extra: extra
        )])
        let before = try XCTUnwrap(try repo.task(id: "n-t15"))
        XCTAssertEqual(before.updatedAt, 1_700_000_000_000)

        let after = try repo.setTaskStatus(id: "n-t15", status: .workInProgress, now: Date())

        XCTAssertGreaterThan(after.updatedAt, before.updatedAt, "状态变化必须刷新 updated")
        XCTAssertEqual(after.taskStatus, .workInProgress)
        XCTAssertNil(after.taskDone, "未完成状态不写 task.done")
        XCTAssertEqual(after.taskDue, "2026-12-06", "其他 task 键不变")
        XCTAssertEqual(after.metaFields["priority"], "高", "同段未知键不变")
        XCTAssertEqual(after.frontmatterExtra.scalars["futureScalar"], "别丢我", "顶层未知键不变")
        XCTAssertEqual(after.body, before.body, "正文不变")

        let text = try fileText("n-t15")
        XCTAssertTrue(text.contains("\n  due: 2026-12-06\n"), text)
        XCTAssertTrue(text.contains("\n  priority: 高\n"), text)
        XCTAssertTrue(text.contains("\nupdated: \(VaultFormat.timestamp(after.updatedAt))\n"), text)
    }

    // MARK: - T16 状态变化后 manifest 哈希变化

    func testT16StatusChangeChangesManifestHashAndOnlyFrontmatterDiffers() throws {
        let created = try repo.createTask(
            title: "状态变化要让 manifest 哈希变",
            body: "## 背景\n正文与状态无关。\n",
            status: .todo
        )
        let sync = self.sync()
        _ = try sync.exportAll()
        let hashBefore = try XCTUnwrap(try manifestEntry(created.id)?.hash)
        let (frontmatterBefore, bodyBefore) = split(try fileText(created.id))

        _ = try repo.setTaskStatus(id: created.id, status: .done, now: Date(timeIntervalSince1970: 1_800_000_000))
        _ = try sync.exportAll()
        let hashAfter = try XCTUnwrap(try manifestEntry(created.id)?.hash)
        let (frontmatterAfter, bodyAfter) = split(try fileText(created.id))

        XCTAssertNotEqual(hashBefore, hashAfter, "状态变化后 manifest 哈希必须变")
        XCTAssertEqual(bodyAfter, bodyBefore, "导出文件只差 frontmatter，正文一行不能动")

        // frontmatter 里只允许 updated、task.status、task.done 这三处变。
        let changed = Set(frontmatterBefore).symmetricDifference(frontmatterAfter)
        XCTAssertFalse(changed.isEmpty, "frontmatter 应该有变化")
        for line in changed {
            let allowed = line.hasPrefix("updated: ")
                || line.hasPrefix("  status: ")
                || line.hasPrefix("  done: ")
            XCTAssertTrue(allowed, "只允许 frontmatter 相关行变化，出现：\(line)")
        }
    }

    // MARK: - 补充：目录、终态、报错、重名、未知键

    func testTaskFileLandsInTasksDirectory() throws {
        let created = try repo.createTask(title: "文件要落在 tasks 目录", body: "正文\n", status: .backlog)

        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL(created.id).path), "\(fileURL(created.id).path)")
        XCTAssertFalse(vault.fileExists(created.id), "不能落到 notes/")
        let text = try fileText(created.id)
        XCTAssertTrue(text.contains("\ntype: task\n"), text)
        XCTAssertTrue(text.contains("\ntask:\n  status: backlog\n"), "刚建的任务只写 task.status：\(text)")
        XCTAssertFalse(text.contains("  done:"), text)
        XCTAssertFalse(text.contains("  due:"), text)
        XCTAssertEqual(created.body, "正文\n")
    }

    func testCancelWritesDoneAndCountsAsFinished() throws {
        let created = try repo.createTask(title: "已取消的任务也是终态", body: "正文\n", status: .todo)
        let cancelled = try repo.setTaskStatus(
            id: created.id,
            status: .cancel,
            now: Date(timeIntervalSince1970: 1_800_000_000)
        )

        XCTAssertEqual(cancelled.taskStatus, .cancel)
        XCTAssertEqual(cancelled.taskDone, VaultFormat.timestamp(1_800_000_000_000), "cancel 也要写 task.done")
        XCTAssertTrue(try fileText(created.id).contains("\n  status: cancel\n"))
    }

    func testSetTaskStatusRejectsNonTask() throws {
        let note = try repo.create(title: "普通笔记不是任务")
        do {
            _ = try repo.setTaskStatus(id: note.id, status: .done)
            XCTFail("普通笔记改状态应报错")
        } catch GRDBNoteRepository.TaskError.notATask(let id) {
            XCTAssertEqual(id, note.id)
        }

        do {
            _ = try repo.setTaskStatus(id: "n-不存在", status: .done)
            XCTFail("不存在的 id 改状态应报错")
        } catch GRDBNoteRepository.TaskError.notATask(let id) {
            XCTAssertEqual(id, "n-不存在")
        }

        XCTAssertNil(try repo.task(id: note.id), "task(id:) 对非任务返回 nil")
    }

    func testCreateTaskRejectsDuplicateTitle() throws {
        let first = try repo.createTask(title: "重名的任务只能有一条", body: "正文\n", status: .todo)

        do {
            _ = try repo.createTask(title: "重名的任务只能有一条", body: "", status: .todo)
            XCTFail("重名要按现有规则报错")
        } catch NoteWriter.SaveError.titleTaken(let title) {
            XCTAssertEqual(title, "重名的任务只能有一条")
        }

        let tasksDir = fileURL(first.id).deletingLastPathComponent()
        let files = try FileManager.default.contentsOfDirectory(atPath: tasksDir.path).filter { $0.hasSuffix(".md") }
        XCTAssertEqual(files, [VaultFormat.fileName(for: first.id)], "重名被拒时不能留第二个文件")
    }

    func testUnknownTaskSectionKeysSurviveRoundTrip() throws {
        var extra = VaultFormat.FrontmatterExtra()
        extra.scalars["futureScalar"] = "别丢我"
        extra.lists["futureList"] = ["甲", "乙"]
        _ = try repo.importVaultNotes([importedTask(
            id: "n-unknown",
            title: "任务段里的未知键要原样保留",
            body: "正文\n",
            meta: [TaskFields.status: "todo", "priority": "高", "estimate": "2h"],
            extra: extra
        )])

        _ = try repo.setTaskStatus(id: "n-unknown", status: .test)
        let sync = self.sync()
        _ = try sync.exportAll()

        let text = try fileText("n-unknown")
        XCTAssertTrue(text.contains("\n  priority: 高\n"), text)
        XCTAssertTrue(text.contains("\n  estimate: 2h\n"), text)
        XCTAssertTrue(text.contains("\nfutureScalar: 别丢我\n"), text)
        XCTAssertTrue(text.contains("\nfutureList:\n  - 甲\n  - 乙\n"), text)

        let decoded = try VaultFormat.decode(text)
        XCTAssertEqual(decoded.meta[TaskFields.status], "test")
        XCTAssertEqual(decoded.meta["priority"], "高")
        XCTAssertEqual(decoded.meta["estimate"], "2h")
        XCTAssertEqual(decoded.extra.scalars["futureScalar"], "别丢我")
        XCTAssertEqual(decoded.extra.lists["futureList"], ["甲", "乙"])
    }
}
