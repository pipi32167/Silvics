import XCTest
@testable import Silvics

/// issue #62：「编辑正文」改完点「完成编辑」后正文没变化。
///
/// 根因是编辑会话存在视图的 `@State` 里，`isEditing` 变 false 那一刻才 flush，
/// 而 flush 的 `guard isEditing` 恒假。修法把会话提到 AppState，保存由
/// `beginClipBodyEdit` / `endClipBodyEdit` 决定，不依赖 SwiftUI 生命周期。
///
/// 用例按编号 E1–E6 对齐验收单。
@MainActor
final class Issue62ClipEditTests: XCTestCase {

    private var vault: TempVault!
    private var db: AppDatabase!
    private var repo: GRDBNoteRepository!

    override func setUpWithError() throws {
        vault = TempVault("issue62-clip-edit")
        db = try AppDatabase.makeInMemory()
        repo = vault.repo(db)
    }

    override func tearDown() {
        repo = nil
        db = nil
        vault = nil
    }

    @discardableResult
    private func makeClip(
        title: String = "间隔重复为什么有效",
        body: String = "原文正文，包含 [[间隔重复对抗遗忘]] 作为字面示例。"
    ) throws -> Note {
        try repo.createClip(ClipDraft(
            url: "https://example.com/\(UUID().uuidString)",
            title: title,
            sourceTitle: title,
            site: "少数派",
            body: body,
            tags: ["记忆"],
            aiState: .done
        ))
    }

    private func storedBody(_ id: String) -> String? {
        (try? repo.clip(id: id))?.body
    }

    private func storedUpdatedAt(_ id: String) -> Int64? {
        (try? repo.clip(id: id))?.updatedAt
    }

    /// 保存是异步 Task（要先落远程图片），不能假设同步完成。
    private func waitUntil(
        _ label: String,
        timeout: TimeInterval = 3,
        _ condition: () -> Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTFail("等待超时：\(label)", file: file, line: line)
    }

    // MARK: - E1 核心缺陷

    func testEndEditSavesChangedBody() async throws {
        let clip = try makeClip()
        let app = AppState(repo: repo)
        app.select(clip.id)

        app.beginClipBodyEdit()
        XCTAssertTrue(app.isEditingClipBody)
        XCTAssertEqual(app.clipDraftBody, clip.body)

        app.clipDraftBody += "\n【#62 编辑生效】"
        let expected = app.clipDraftBody
        app.endClipBodyEdit()
        XCTAssertFalse(app.isEditingClipBody)

        await waitUntil("正文落库") { self.storedBody(clip.id) == expected }
        XCTAssertEqual(storedBody(clip.id), expected, "点「完成编辑」后正文必须落库")
        XCTAssertEqual(app.current?.body, expected, "当前笔记也要换成落库后的正文")
    }

    // MARK: - E2 无改动不写库

    func testEndEditWithoutChangesDoesNotWrite() async throws {
        let clip = try makeClip()
        let app = AppState(repo: repo)
        app.select(clip.id)
        let before = storedUpdatedAt(clip.id)

        app.beginClipBodyEdit()
        app.endClipBodyEdit()
        // 给可能存在的异步写留足时间，再用时间戳判「一次都没写」。
        try? await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertEqual(storedUpdatedAt(clip.id), before, "没改正文就不该产生写库")
        XCTAssertEqual(storedBody(clip.id), clip.body)
    }

    // MARK: - E3 编辑中切走

    func testSwitchingNoteWhileEditingSavesBody() async throws {
        let first = try makeClip(title: "间隔重复为什么有效")
        let second = try makeClip(title: "写作工具如何影响写作频率", body: "另一篇的正文。")
        let app = AppState(repo: repo)
        app.select(first.id)

        app.beginClipBodyEdit()
        app.clipDraftBody += "\n切走前补的一段"
        let expected = app.clipDraftBody

        // 编辑中直接点另一篇：走动 `select`，不需要先点「完成编辑」。
        app.select(second.id)
        XCTAssertFalse(app.isEditingClipBody)
        XCTAssertEqual(app.current?.id, second.id)

        await waitUntil("切走后正文落库") { self.storedBody(first.id) == expected }
        XCTAssertEqual(storedBody(first.id), expected, "切到另一篇前要把草稿存到原来那篇")
        XCTAssertEqual(storedBody(second.id), "另一篇的正文。", "另一篇的正文不能被串改")
    }

    // MARK: - E4 幂等

    func testEndEditTwiceWritesOnce() async throws {
        let clip = try makeClip()
        let app = AppState(repo: repo)
        app.select(clip.id)

        app.beginClipBodyEdit()
        app.clipDraftBody += "\n只该存一次"
        let expected = app.clipDraftBody
        app.endClipBodyEdit()
        await waitUntil("首次落库") { self.storedBody(clip.id) == expected }
        let afterFirst = storedUpdatedAt(clip.id)

        // 第二次没有会话，必须直接返回：不抛错、不重写。
        app.endClipBodyEdit()
        try? await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertEqual(storedUpdatedAt(clip.id), afterFirst, "重复结束编辑不能再写一次库")
        XCTAssertEqual(storedBody(clip.id), expected)
    }

    // MARK: - E5 只读浏览不动正文

    func testBrowsingClipsWithoutEditingLeavesBodiesAlone() async throws {
        let first = try makeClip(title: "间隔重复为什么有效")
        let second = try makeClip(title: "双向链接笔记的真实使用率", body: "第二篇的正文。")
        let app = AppState(repo: repo)

        app.select(first.id)
        let firstBefore = storedUpdatedAt(first.id)
        // 再选另一篇：没有编辑会话，两篇都不该被写。
        app.select(second.id)
        try? await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertEqual(storedBody(first.id), first.body)
        XCTAssertEqual(storedUpdatedAt(first.id), firstBefore)
        XCTAssertEqual(storedBody(second.id), "第二篇的正文。")
    }

    // MARK: - E6 只对剪藏生效

    func testBeginEditIsIgnoredForConceptNote() throws {
        let concept = try repo.create(title: "间隔重复对抗遗忘")
        let app = AppState(repo: repo)
        app.select(concept.id)

        app.beginClipBodyEdit()

        XCTAssertFalse(app.isEditingClipBody, "普通笔记不进剪藏编辑态")
        XCTAssertNil(app.clipEditingNoteID)
    }
}
