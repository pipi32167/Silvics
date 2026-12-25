import AppKit
import SwiftUI
import XCTest
@testable import Silvics

/// issue #119：剪藏三档阅读（阅读版 / 原版 / Markdown）的界面规则。
///
/// 覆盖：
/// - 档位归属与切换（`enterClipReadingMode`：不改默认设置、阅读版 ↔ Markdown 留着编辑会话、
///   切原版先结束编辑并落库）。
/// - 原版快照读盘（`ClipOriginalSnapshotLoader`：有快照 → 可显示、无快照 / 坏文件 → 带原因的
///   提示、旧请求不覆盖新笔记 / 新一次读盘、补抓完成重读）。
/// - Markdown 档的源码显示（`NoteEditorView.showsSource` + `Coordinator.syncSourceMode`：
///   块级标记露出来、正文一字不改、撤销栈还在、可选可读）。
/// - 三档控件的语义色（五套主题 × 浅深各自的对比度，不写死颜色）与辅助功能标识。
///
/// 全部零外网、零真实偏好：库用内存库，vault 用 `TempVault`。
@MainActor
final class Issue119ReadingModeTests: XCTestCase {

    private var vault: TempVault!
    private var db: AppDatabase!
    private var repo: GRDBNoteRepository!

    override func setUpWithError() throws {
        vault = TempVault("issue119-reading")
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
    private func makeClip(
        title: String = "稀疏重复优于集中突击",
        body: String = "剪藏正文，第一段。",
        url: String? = "https://example.com/article"
    ) throws -> Note {
        try repo.createClip(ClipDraft(
            url: url ?? "",
            title: title,
            sourceTitle: title,
            site: "少数派",
            body: body,
            tags: ["记忆"],
            aiState: .done
        ))
    }

    private let sampleHTML = """
    <!DOCTYPE html><html><head><meta charset="utf-8"><title>原版标题</title>
    <style>body{font-family:-apple-system;color:#222}h1{font-size:24px}</style></head>
    <body><article><h1>原版大标题</h1><p>原版排版的段落，带离线样式。</p></article></body></html>
    """

    private func storedBody(_ id: String) -> String? {
        (try? repo.clip(id: id))?.body
    }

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

    // MARK: - 档位归属

    /// 三档名字与顺序对齐设置页；`enterClipReadingMode` 只影响当前一篇，不改默认设置。
    @MainActor
    func testEnterReadingModeOnlyAffectsCurrentClipAndNeverWritesSettings() throws {
        let clipA = try makeClip(title: "第一篇剪藏", body: "A 正文。", url: "https://example.com/a")
        let clipB = try makeClip(title: "第二篇剪藏", body: "B 正文。", url: "https://example.com/b")
        let app = AppState(repo: repo)
        app.select(clipA.id)

        for mode in ClipReadingMode.allCases {
            app.enterClipReadingMode(mode)
            XCTAssertEqual(app.clipReadingMode, mode)
            XCTAssertEqual(app.clipReadingModeNoteID, clipA.id, "档位只属于这一篇")
            XCTAssertEqual(app.clipSettings.defaultReadingMode, .reader, "临时切档不改默认设置")
        }

        app.select(clipB.id)
        XCTAssertEqual(app.clipReadingMode, .reader, "换一篇按默认设置初始化")
        XCTAssertEqual(app.clipReadingModeNoteID, clipB.id)
    }

    /// 阅读版 ↔ Markdown：同一份草稿，编辑会话留着，切档不丢键入、不写库。
    func testReaderAndMarkdownKeepEditingSession() async throws {
        let clip = try makeClip()
        let app = AppState(repo: repo)
        app.select(clip.id)
        let before = try XCTUnwrap(try repo.clip(id: clip.id)).updatedAt

        app.enterClipReadingMode(.markdown)
        app.beginClipBodyEdit()
        app.clipDraftBody += "\n切档前补的一句"
        let draft = app.clipDraftBody

        app.enterClipReadingMode(.reader)
        XCTAssertTrue(app.isEditingClipBody, "切回阅读版不该把编辑会话丢掉")
        XCTAssertEqual(app.clipDraftBody, draft, "草稿原样留着")
        app.enterClipReadingMode(.markdown)
        XCTAssertTrue(app.isEditingClipBody)
        XCTAssertEqual(app.clipDraftBody, draft)

        // 这时候还没点完成编辑：库里的正文与 updatedAt 都不该变。
        try? await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(storedBody(clip.id), clip.body, "切档不动正文")
        XCTAssertEqual(try XCTUnwrap(try repo.clip(id: clip.id)).updatedAt, before, "切档不触发保存")

        app.endClipBodyEdit()
        await waitUntil("草稿落库") { self.storedBody(clip.id) == draft }
    }

    /// 切进原版之前先结束编辑会话：正文落库一致，会话清空。
    func testEnteringOriginalEndsEditingSessionAndSaves() async throws {
        let clip = try makeClip()
        let app = AppState(repo: repo)
        app.select(clip.id)

        app.enterClipReadingMode(.markdown)
        app.beginClipBodyEdit()
        app.clipDraftBody += "\n进原版前补的一句"
        let draft = app.clipDraftBody

        app.enterClipReadingMode(.original)
        XCTAssertEqual(app.clipReadingMode, .original)
        XCTAssertFalse(app.isEditingClipBody, "进原版前结束编辑会话")
        XCTAssertNil(app.clipEditingNoteID)

        await waitUntil("落库一致") { self.storedBody(clip.id) == draft }
        XCTAssertEqual(app.current?.body, draft, "当前笔记也换成落库后的正文")
    }

    /// 没有改动时切进原版：结束会话，但不写库。
    func testEnteringOriginalWithoutChangesDoesNotWrite() async throws {
        let clip = try makeClip()
        let app = AppState(repo: repo)
        app.select(clip.id)
        app.beginClipBodyEdit()

        app.enterClipReadingMode(.original)
        XCTAssertFalse(app.isEditingClipBody)
        try? await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(storedBody(clip.id), clip.body)
    }

    // MARK: - 原版：读盘状态

    /// 有快照 → `.ready(html)`，内容一字不差（BOM 与行尾都留着）。
    func testLoaderReturnsSnapshotWhenPresent() async throws {
        let clip = try makeClip()
        try ClipSnapshotStore.save(html: sampleHTML, noteID: clip.id, vaultURL: repo.vaultURL)
        let loader = ClipOriginalSnapshotLoader()

        await loader.load(noteID: clip.id, vaultURL: repo.vaultURL, revision: 0)

        XCTAssertEqual(loader.phase, .ready(sampleHTML), "读到的就是磁盘上的原样快照")
        XCTAssertEqual(loader.requestedNoteID, clip.id)
        XCTAssertEqual(loader.requestedRevision, 0)
    }

    /// 无快照 → `.missing`（不是 `.failed`，也不是空白），界面据此给「先补抓原版」。
    func testLoaderReportsMissingWhenNoSnapshot() async throws {
        let clip = try makeClip()
        let loader = ClipOriginalSnapshotLoader()

        await loader.load(noteID: clip.id, vaultURL: repo.vaultURL, revision: 0)

        XCTAssertEqual(loader.phase, .missing)
    }

    /// 坏文件（不是 UTF-8）→ `.failed(原因)`，原因给得出、不为空。
    func testLoaderReportsFailureWithReasonForBrokenSnapshot() async throws {
        let clip = try makeClip()
        let dir = ClipAttachments.directory(noteID: clip.id, vaultURL: repo.vaultURL)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // 0xFF 0xFE 0x00 不是合法的 UTF-8。
        try Data([0xFF, 0xFE, 0x00, 0x01]).write(to: dir.appendingPathComponent(ClipSnapshotStore.fileName))
        let loader = ClipOriginalSnapshotLoader()

        await loader.load(noteID: clip.id, vaultURL: repo.vaultURL, revision: 0)

        guard case .failed(let reason) = loader.phase else {
            return XCTFail("坏文件要报失败，实际：\(loader.phase)")
        }
        XCTAssertFalse(reason.isEmpty, "失败要给一句给人看的原因")
        XCTAssertEqual(reason, ClipSnapshotStore.SnapshotError.notUTF8.errorDescription,
                       "原因用存储层自己的描述，界面不改写")
    }

    /// 读盘通道抛别的错误（磁盘权限等）也走 `.failed`，带原因。
    func testLoaderReportsFailureWhenReadThrows() async throws {
        let clip = try makeClip()
        let loader = ClipOriginalSnapshotLoader(read: { _, _ in
            throw CocoaError(.fileReadNoPermission)
        })

        await loader.load(noteID: clip.id, vaultURL: repo.vaultURL, revision: 0)

        guard case .failed(let reason) = loader.phase else {
            return XCTFail("读盘抛错要报失败，实际：\(loader.phase)")
        }
        XCTAssertFalse(reason.isEmpty)
    }

    /// 另一个 vault 目录里没有这篇的快照 → `.missing`（换目录后不拿旧目录的份）。
    func testLoaderUsesGivenVaultOnly() async throws {
        let clip = try makeClip()
        try ClipSnapshotStore.save(html: sampleHTML, noteID: clip.id, vaultURL: repo.vaultURL)
        let otherVault = TempVault("issue119-other")
        let loader = ClipOriginalSnapshotLoader()

        await loader.load(noteID: clip.id, vaultURL: otherVault.url, revision: 0)

        XCTAssertEqual(loader.phase, .missing, "不能拿别的目录里的快照充数")
    }

    // MARK: - 原版：异步结果不串篇

    /// 旧请求回来得晚：不许覆盖新笔记的结果（换篇后旧结果作废）。
    func testStaleLoadDoesNotOverwriteNewerNote() async throws {
        let clipA = try makeClip(title: "第一篇剪藏", body: "A 正文。", url: "https://example.com/a")
        let clipB = try makeClip(title: "第二篇剪藏", body: "B 正文。", url: "https://example.com/b")
        let gate = Gate()
        let loader = ClipOriginalSnapshotLoader(read: { noteID, _ in
            if noteID == clipA.id { gate.wait() }
            return noteID == clipA.id ? "<html>A 旧快照</html>" : "<html>B 新快照</html>"
        })

        let first = Task { await loader.load(noteID: clipA.id, vaultURL: repo.vaultURL, revision: 0) }
        await waitUntil("A 的读盘已经开始") { gate.entered }
        let second = Task { await loader.load(noteID: clipB.id, vaultURL: repo.vaultURL, revision: 0) }
        await waitUntil("B 读到了") { loader.phase == .ready("<html>B 新快照</html>") }

        gate.release()
        await first.value
        await second.value

        XCTAssertEqual(loader.phase, .ready("<html>B 新快照</html>"), "A 的迟到结果不许覆盖 B")
        XCTAssertEqual(loader.requestedNoteID, clipB.id)
    }

    /// 同一篇：先起的一次慢、后起的一次快（例如换档 / 补抓重读），以最后一次为准。
    func testStaleLoadDoesNotOverwriteNewerRevisionOfSameNote() async throws {
        let clip = try makeClip()
        let gate = Gate()
        let counter = Counter()
        let loader = ClipOriginalSnapshotLoader(read: { _, _ in
            let index = counter.next()
            if index == 1 { gate.wait() }
            return index == 1 ? "<html>第一版</html>" : "<html>第二版</html>"
        })

        let first = Task { await loader.load(noteID: clip.id, vaultURL: repo.vaultURL, revision: 0) }
        await waitUntil("第一版读盘开始") { gate.entered }
        let second = Task { await loader.load(noteID: clip.id, vaultURL: repo.vaultURL, revision: 1) }
        await waitUntil("第二版读到") { loader.phase == .ready("<html>第二版</html>") }

        gate.release()
        await first.value
        await second.value

        XCTAssertEqual(loader.phase, .ready("<html>第二版</html>"), "旧的一次不能盖掉后一次")
    }

    // MARK: - 原版：补抓完成重读

    /// 重读条件：换篇 / 补抓完成（`completedRevision` 变）/ 换 vault 都要变；进行中与失败不变。
    func testLoadKeyChangesOnNoteRevisionOrVaultOnly() {
        let base = ClipOriginalLoadKey(noteID: "n1", completedRevision: 0, vaultPath: "/tmp/v")
        XCTAssertEqual(base, ClipOriginalLoadKey(noteID: "n1", completedRevision: 0, vaultPath: "/tmp/v"))
        XCTAssertNotEqual(base, ClipOriginalLoadKey(noteID: "n2", completedRevision: 0, vaultPath: "/tmp/v"))
        XCTAssertNotEqual(
            base,
            ClipOriginalLoadKey(noteID: "n1", completedRevision: 1, vaultPath: "/tmp/v"),
            "补抓成功 completedRevision 加一，必须触发重读"
        )
        XCTAssertNotEqual(base, ClipOriginalLoadKey(noteID: "n1", completedRevision: 0, vaultPath: "/tmp/other"))

        // 失败 / 进行中不改 completedRevision，交给状态行，不重读盘。
        var state = ClipSnapshotRefresh()
        state.failure = "超时"
        XCTAssertEqual(state.completedRevision, 0)
        state.isRunning = true
        XCTAssertEqual(state.completedRevision, 0)
    }

    /// 补抓成功把快照换掉之后，同一篇按新 revision 重读能拿到新内容。
    func testLoaderRereadsAfterRefreshCompletes() async throws {
        let clip = try makeClip()
        try ClipSnapshotStore.save(html: "<html>旧原版</html>", noteID: clip.id, vaultURL: repo.vaultURL)
        let loader = ClipOriginalSnapshotLoader()
        await loader.load(noteID: clip.id, vaultURL: repo.vaultURL, revision: 0)
        XCTAssertEqual(loader.phase, .ready("<html>旧原版</html>"))

        try ClipSnapshotStore.save(html: "<html>新原版</html>", noteID: clip.id, vaultURL: repo.vaultURL)
        await loader.load(noteID: clip.id, vaultURL: repo.vaultURL, revision: 1)

        XCTAssertEqual(loader.phase, .ready("<html>新原版</html>"), "revision 变了要重读磁盘快照")
    }

    // MARK: - 原版：文案与状态

    /// 空闲时原版区不留状态行；补抓中 / 失败 / 成功给一行；失败保留旧快照的说法要写清楚。
    func testOriginalStatusLineOnlyWhenSomethingHappened() {
        var state = ClipSnapshotRefresh()
        XCTAssertNil(ClipOriginalCopy.statusText(state, hasSnapshot: true), "空闲不留多余一行")
        XCTAssertNil(ClipOriginalCopy.statusText(state, hasSnapshot: false))

        state.isRunning = true
        let running = ClipOriginalCopy.statusText(state, hasSnapshot: true)
        XCTAssertEqual(running, "正在重新渲染网页并保存原版快照…")

        state.isRunning = false
        state.failure = "超时"
        let failedWithSnapshot = try? XCTUnwrap(ClipOriginalCopy.statusText(state, hasSnapshot: true))
        XCTAssertTrue(failedWithSnapshot?.contains("旧的那一份") == true, "失败保留旧快照要说清楚：\(failedWithSnapshot ?? "nil")")
        let failedWithout = ClipOriginalCopy.statusText(state, hasSnapshot: false)
        XCTAssertTrue(failedWithout?.contains("还没有原版快照") == true, "没有快照时说没有，不让人以为正文丢了")

        var done = ClipSnapshotRefresh()
        done.completedRevision = 1
        XCTAssertEqual(ClipOriginalCopy.statusText(done, hasSnapshot: true), "原版快照已更新。")
    }

    /// 提示卡的两个入口与占位、状态的辅助功能标识是稳定的。
    func testOriginalIdentifiersAndCopyAreStable() {
        XCTAssertEqual(ClipOriginalCopy.loadingID, "clip-original-loading")
        XCTAssertEqual(ClipOriginalCopy.cardID, "clip-original-unavailable")
        XCTAssertEqual(ClipOriginalCopy.fetchID, "clip-original-fetch")
        XCTAssertEqual(ClipOriginalCopy.switchReaderID, "clip-original-switch-reader")
        XCTAssertEqual(ClipOriginalCopy.statusID, "clip-original-status")
        XCTAssertEqual(ClipOriginalCopy.fetchTitle, "先补抓原版")
        XCTAssertEqual(ClipOriginalCopy.switchReaderTitle, "切到阅读版")
        XCTAssertFalse(ClipOriginalCopy.reassures.isEmpty, "提示卡要说清楚正文没丢")
    }

    // MARK: - Markdown 提示行的列几何

    /// 提示行左缩 = 正文左缘（与标题块同一份 `EditorColumnLayout` 算术）。
    /// 宽窗（列宽上限生效、居中）看它比基础留白大得多；窄窗退回基础留白；未报上宽时也退回同一值。
    func testMarkdownHintLeadingInsetMatchesBodyColumn() {
        let appearance = AppearanceSettings()
        let cap = appearance.columnCap
        let body = "## 标题\n\n正文一段。\n"

        // 宽窗：列宽上限生效，列居中。
        let wideViewport: CGFloat = 920
        let wide = ClipMarkdownHintGeometry.leadingInset(body: body, appearance: appearance, viewport: wideViewport)
        let wideGeometry = EditorColumnLayout.geometry(viewport: wideViewport, cap: cap, limitsLineWidth: true)
        XCTAssertEqual(wide, wideGeometry.contentInset, accuracy: 0.01, "宽窗：提示左缩 = 正文 contentInset")
        XCTAssertGreaterThan(
            wide, EditorColumnLayout.textBaseInset + EditorColumnLayout.linePadding,
            "宽窗列居中：提示不能落在基础留白上（那会偏到左侧空白 / 大纲区）"
        )

        // 窄窗：列铺满，留白退回基础留白。
        let narrowViewport: CGFloat = cap / 2
        let narrow = ClipMarkdownHintGeometry.leadingInset(body: body, appearance: appearance, viewport: narrowViewport)
        let narrowGeometry = EditorColumnLayout.geometry(viewport: narrowViewport, cap: cap, limitsLineWidth: true)
        XCTAssertEqual(narrow, narrowGeometry.contentInset, accuracy: 0.01, "窄窗：提示左缩 = 正文 contentInset")
        XCTAssertEqual(narrow, EditorColumnLayout.textBaseInset + EditorColumnLayout.linePadding, accuracy: 0.01)

        // 还没报上宽（0 / ≤1）：退回基础留白 + linePadding。
        for viewport in [CGFloat(0), 1, -10] {
            XCTAssertEqual(
                ClipMarkdownHintGeometry.leadingInset(body: body, appearance: appearance, viewport: viewport),
                EditorColumnLayout.textBaseInset + EditorColumnLayout.linePadding,
                accuracy: 0.01,
                "未报上宽时退回基础留白（viewport=\(viewport)）"
            )
        }
    }

    /// 列宽上限关掉时：提示与正文一样靠基础留白。
    func testMarkdownHintFollowsLineWidthSwitch() {
        var appearance = AppearanceSettings()
        appearance.lineWidthEnabled = false
        let inset = ClipMarkdownHintGeometry.leadingInset(
            body: "正文。", appearance: appearance, viewport: 1400
        )
        XCTAssertEqual(inset, EditorColumnLayout.textBaseInset + EditorColumnLayout.linePadding, accuracy: 0.01)
    }

    /// 旧窗口左侧大纲打开时：提示行要再添编辑器外侧的左偏移（取大纲配置 + 大纲栏布局宽，不写死 157）。
    func testMarkdownHintOffsetsByLeftOutlineColumn() {
        XCTAssertEqual(
            ClipMarkdownHintGeometry.outlineOffset(outlineVisible: true, outlineSide: .left),
            EditorOutlineLayout.leftOffset,
            "左大纲：偏移 = 大纲栏宽 + 分隔线（与大纲视图的 frame 同源）"
        )
        XCTAssertGreaterThan(EditorOutlineLayout.leftOffset, 100, "左大纲真的把编辑器推开了")
        XCTAssertEqual(EditorOutlineLayout.leftOffset, EditorOutlineLayout.width + EditorOutlineLayout.dividerWidth)
        XCTAssertEqual(
            ClipMarkdownHintGeometry.outlineOffset(outlineVisible: true, outlineSide: .right),
            0, "右大纲在编辑器右边，不影响左缘"
        )
        XCTAssertEqual(
            ClipMarkdownHintGeometry.outlineOffset(outlineVisible: false, outlineSide: .left),
            0, "大纲隐藏：没偏移"
        )

        // 提示左缩 = 大纲偏移 + 正文列 contentInset；右缩不加偏移（否则正文宽的提示行被挤成 0 宽）。
        let appearance = AppearanceSettings()
        let body = "## 标题\n\n正文。\n"
        let viewport: CGFloat = 763
        let offset = EditorOutlineLayout.leftOffset
        let plain = ClipMarkdownHintGeometry.insets(body: body, appearance: appearance, viewport: viewport)
        let withOutline = ClipMarkdownHintGeometry.insets(
            body: body, appearance: appearance, viewport: viewport, outlineOffset: offset
        )
        XCTAssertEqual(withOutline.leading, plain.leading + offset, accuracy: 0.01, "左大纲可见时提示左缘仍贴正文列")
        XCTAssertEqual(withOutline.trailing, plain.trailing, accuracy: 0.01, "右缩不加左大纲偏移")
        XCTAssertEqual(
            ClipMarkdownHintGeometry.leadingInset(
                body: body, appearance: appearance, viewport: viewport, outlineOffset: offset
            ),
            withOutline.leading, accuracy: 0.01
        )
        // 提示可用宽 = 正文可用宽（容器 viewport + 偏移 减两侧内缩 = viewport − 2×contentInset）。
        XCTAssertEqual(
            (viewport + offset) - withOutline.leading - withOutline.trailing,
            viewport - plain.leading - plain.trailing,
            accuracy: 0.01,
            "左侧大纲场景下提示行仍占正文列宽，不会变成 0 宽"
        )
    }

    /// 提示几何读当前显示的正文：编辑中新增 / 删掉宽表时，列宽变了提示也得跟着变（不能等保存）。
    func testMarkdownHintFollowsWideTableInVisibleBody() {
        let appearance = AppearanceSettings()
        let plain = "## 标题\n\n正文一段。\n"
        let wideTable = wideTableBody(columns: 12)
        let viewport: CGFloat = 1100

        let plainInset = ClipMarkdownHintGeometry.leadingInset(
            body: plain, appearance: appearance, viewport: viewport
        )
        let wideInset = ClipMarkdownHintGeometry.leadingInset(
            body: wideTable, appearance: appearance, viewport: viewport
        )
        let base = EditorColumnLayout.textBaseInset + EditorColumnLayout.linePadding
        XCTAssertGreaterThan(plainInset, base + 10, "无宽表：列居中，提示跟着正文列缩进")
        XCTAssertGreaterThan(wideInset, base, "12 列宽表把列撑宽，但仍居中（侧留白比普通正文小）")
        XCTAssertLessThan(
            wideInset, plainInset - 1,
            "宽表撑开列后两侧留白变小，提示左缩必须跟着变（编辑态实时跟随）"
        )
        // 与编辑器自己算出来的列几何一致：宽表 body 的 contentInset 就是上面那个值。
        let tableWidth = EditorColumnLayout.wideTableWidth(
            blocks: TableLayout.blocks(in: wideTable),
            text: wideTable,
            cap: appearance.columnCap,
            availableWidth: appearance.columnCap,
            wrapEnabled: EditorTextView.defaultTableWrapEnabled
        )
        let geometry = EditorColumnLayout.geometry(
            viewport: viewport,
            cap: appearance.columnCap,
            limitsLineWidth: true,
            wideTableWidth: tableWidth
        )
        XCTAssertEqual(wideInset, geometry.contentInset, accuracy: 0.01)
    }

    /// 与 `EditorColumnLayoutTests` 同一份宽表样本：12 列，34 em 装不下，会撑开列宽。
    private func wideTableBody(columns: Int) -> String {
        let header = "| " + (1...columns).map { "列\($0)" }.joined(separator: " | ") + " |"
        let delimiter = "| " + (1...columns).map { _ in "---" }.joined(separator: " | ") + " |"
        return """
        开头一段普通正文。

        \(header)
        \(delimiter)
        \(header)

        结尾一段普通正文。
        """
    }

    // MARK: - 三档控件的文案、标识与环境变量

    func testModeControlCopyAndIdentifiers() {
        XCTAssertEqual(ClipReadingModeCopy.groupLabel, "阅读档位")
        XCTAssertEqual(ClipReadingModeCopy.identifier(for: .reader), "clip-mode-reader")
        XCTAssertEqual(ClipReadingModeCopy.identifier(for: .original), "clip-mode-original")
        XCTAssertEqual(ClipReadingModeCopy.identifier(for: .markdown), "clip-mode-markdown")
        XCTAssertEqual(ClipReadingModeCopy.label(for: .reader), "阅读版")
        XCTAssertEqual(ClipReadingModeCopy.label(for: .original), "原版")
        XCTAssertEqual(ClipReadingModeCopy.label(for: .markdown), "Markdown")

        // 选中态不只靠颜色：旁白读得到「选中 / 未选中」。
        XCTAssertEqual(ClipReadingModeCopy.accessibilityValue(selected: true), "选中")
        XCTAssertEqual(ClipReadingModeCopy.accessibilityValue(selected: false), "未选中")

        // 悬停说明必须讲清「原版」与「原文」的区别。
        let originalHelp = ClipReadingModeCopy.help(for: .original)
        XCTAssertTrue(originalHelp.contains("离线"), "原版说明要讲离线：\(originalHelp)")
        XCTAssertTrue(originalHelp.contains("原文"), "原版说明要对比「原文」：\(originalHelp)")
        XCTAssertTrue(ClipReadingModeCopy.groupHelp.contains("浏览器"), "整组说明要讲清「原文」在浏览器里打开")
    }

    func testEnvValueParsesReadingModes() {
        XCTAssertEqual(ClipReadingMode.envValue("reader"), .reader)
        XCTAssertEqual(ClipReadingMode.envValue(" ORIGINAL "), .original)
        XCTAssertEqual(ClipReadingMode.envValue("markdown"), .markdown)
        XCTAssertEqual(ClipReadingMode.envValue("md"), .markdown)
        XCTAssertEqual(ClipReadingMode.envValue("原版"), .original)
        XCTAssertNil(ClipReadingMode.envValue(nil))
        XCTAssertNil(ClipReadingMode.envValue("  "))
        XCTAssertNil(ClipReadingMode.envValue("pdf"), "不认识的取值不猜默认档")
    }

    // MARK: - 剪藏的 ⌘/：档位是唯一真相

    /// `⌘/` 在剪藏里只在阅读版 ↔ Markdown 之间来回；原版无编辑器，不动。
    func testCommandSlashMapsBetweenReaderAndMarkdown() {
        XCTAssertEqual(ClipReadingModeShortcut.toggled(.reader), .markdown)
        XCTAssertEqual(ClipReadingModeShortcut.toggled(.markdown), .reader)
        XCTAssertEqual(ClipReadingModeShortcut.toggled(.original), .original, "原版是只读快照，没有编辑器")
    }

    /// 剪藏里 `⌘/` 不直接改 `textView.showsSource`，只提交切档请求；下一次同步跟新档位一致、不翻回。
    func testCommandSlashRoutesToClipModeSwitchInsteadOfLocalToggle() {
        final class Box { var mode = ClipReadingMode.reader; var calls = 0 }
        let box = Box()
        let body = "## 甲标题\n\n正文。\n"
        let editor = makeEditor(body, showsSource: false, onToggleSource: {
            box.calls += 1
            box.mode = ClipReadingModeShortcut.toggled(box.mode)
        })

        // 阅读版按 ⌘/：只提交切档请求，不本地翻转。
        editor.textView.onToggleSourceMode?()
        XCTAssertEqual(box.calls, 1)
        XCTAssertEqual(box.mode, .markdown)
        XCTAssertFalse(editor.textView.showsSource, "本地开关不先翻（避免与档位脱节）")

        // 下一帧 SwiftUI 把新档位同步进来：与档位一致，不翻回。
        XCTAssertTrue(editor.coordinator.syncSourceMode(box.mode == .markdown))
        XCTAssertTrue(editor.textView.showsSource)
        XCTAssertFalse(editor.coordinator.syncSourceMode(true), "同一档位再同步不翻回")

        // Markdown 档再按 ⌘/：回去阅读版。
        editor.textView.onToggleSourceMode?()
        XCTAssertEqual(box.calls, 2)
        XCTAssertEqual(box.mode, .reader)
        XCTAssertTrue(editor.textView.showsSource, "仍由档位驱动，不当场翻")
        XCTAssertTrue(editor.coordinator.syncSourceMode(false))
        XCTAssertFalse(editor.textView.showsSource)
        XCTAssertTrue(isCompressed(editor.textView, at: 0), "回到阅读版：前缀重新压宽")
    }

    /// 非剪藏（`showsSource == nil`）不改既有 `⌘/` 行为：本地来回切源码模式，`updateNSView` 不接管。
    func testCommandSlashKeepsLocalToggleForPlainNotes() {
        let body = "## 甲标题\n\n正文。\n"
        let editor = makeEditor(body) // showsSource: nil
        XCTAssertTrue(isCompressed(editor.textView, at: 0))

        editor.textView.onToggleSourceMode?()
        XCTAssertTrue(editor.textView.showsSource, "笔记的 ⌘/ 照旧本地切")
        XCTAssertGreaterThan(fontSize(editor.textView, at: 0) ?? 0, 1)
        editor.textView.onToggleSourceMode?()
        XCTAssertFalse(editor.textView.showsSource)

        // `showsSource` 默认 nil = 外层不接管（updateNSView 不会用 false 把它压回去）。
        let plain = NoteEditorView(
            initialText: body,
            text: body,
            resolvedKeys: [],
            mentions: [],
            appearance: AppearanceSettings(),
            onChange: { _ in },
            completionProvider: { _, _ in [] },
            onRequestNewNote: nil,
            onOpenLink: { _ in }
        )
        XCTAssertNil(plain.showsSource)
    }

    /// 外层接管了 `showsSource` 却没接 `⌘/`：宁可不动作，也不要两处状态写岔。
    func testCommandSlashIgnoredWhenSourceControlledWithoutRequest() {
        let editor = makeEditor("## 甲标题\n\n正文。\n", showsSource: false)
        editor.textView.onToggleSourceMode?()
        XCTAssertFalse(editor.textView.showsSource)
    }

    // MARK: - 旧窗口来源条：窄栏折两行

    /// 旧窗口编辑栏最小 320 pt：来源条要折成两行（变高），宽版保持一行；控件与动作不丢。
    @MainActor
    func testLegacyMetaBarWrapsToTwoRowsAtNarrowWidth() throws {
        let clip = try makeClip()
        let app = AppState(repo: repo)
        app.select(clip.id)

        func height(_ width: CGFloat) -> CGFloat {
            let host = NSHostingView(
                rootView: ClipReaderMetaBar(note: clip, refined: false)
                    .environmentObject(app)
                    .frame(width: width)
            )
            host.layoutSubtreeIfNeeded()
            return host.fittingSize.height
        }

        let narrow = height(320)
        let wide = height(900)
        XCTAssertGreaterThan(narrow, wide + 4, "320 pt：折成两行（比一行高）")
        XCTAssertLessThanOrEqual(narrow, 90, "两行不应撑成一大块")
        XCTAssertGreaterThan(wide, 16, "宽版一行有内容的高度")
        XCTAssertLessThanOrEqual(wide, 56, "宽版一行不高")
    }

    // MARK: - Markdown 档：源码显示

    private struct Editor {
        let textView: EditorTextView
        let window: NSWindow
        let coordinator: NoteEditorView.Coordinator
    }

    private func makeEditor(
        _ text: String,
        editable: Bool = true,
        showsSource: Bool? = nil,
        onToggleSource: (() -> Void)? = nil
    ) -> Editor {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 420),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 620, height: 420))
        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = editable
        textView.isSelectable = true
        textView.allowsUndo = false
        textView.frame = NSRect(x: 0, y: 0, width: 620, height: 420)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 28, height: 24)
        scrollView.documentView = textView
        window.contentView = scrollView
        textView.string = text

        let parent = NoteEditorView(
            initialText: text,
            text: text,
            resolvedKeys: [],
            mentions: [],
            appearance: AppearanceSettings(),
            editable: editable,
            rendersWikiLinks: false,
            onChange: { _ in },
            completionProvider: { _, _ in [] },
            onRequestNewNote: nil,
            onOpenLink: { _ in },
            showsSource: showsSource,
            onToggleSourceModeRequest: onToggleSource
        )
        let coordinator = parent.makeCoordinator()
        coordinator.wire(textView: textView)
        coordinator.attach(textView: textView, scrollView: scrollView)
        textView.showsSource = showsSource ?? false
        textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        coordinator.restyle(force: true)
        textView.layoutSubtreeIfNeeded()
        return Editor(textView: textView, window: window, coordinator: coordinator)
    }

    /// 标记是否处于压宽态（字符还在、透明、带负 kern）。
    private func isCompressed(_ textView: EditorTextView, at index: Int) -> Bool {
        guard let storage = textView.textStorage, index < storage.length else { return false }
        let kern = storage.attribute(.kern, at: index, effectiveRange: nil) as? CGFloat
        let color = storage.attribute(.foregroundColor, at: index, effectiveRange: nil) as? NSColor
        let clear = (color?.alphaComponent ?? 1) < 0.01
        return (kern ?? 0) < 0 && clear
    }

    private func fontSize(_ textView: EditorTextView, at index: Int) -> CGFloat? {
        guard let storage = textView.textStorage, index < storage.length else { return nil }
        return (storage.attribute(.font, at: index, effectiveRange: nil) as? NSFont)?.pointSize
    }

    /// Markdown 档：块级标记（`##`、`- `）露出来，正文一字不改；回阅读版重新压宽。
    func testSourceModeRevealsMarkersWithoutTouchingBody() {
        let body = "## 甲标题\n\n- 甲条目\n- [ ] 甲待办\n\n正文一段，含**加粗**。\n"
        let editor = makeEditor(body)
        XCTAssertTrue(isCompressed(editor.textView, at: 0), "阅读版：`##` 压宽")

        XCTAssertTrue(editor.coordinator.syncSourceMode(true), "切 Markdown 档要真的改开关")
        editor.textView.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(fontSize(editor.textView, at: 0) ?? 0, 1, "Markdown 档：`##` 要露出来")
        let listStart = ("## 甲标题\n\n" as NSString).length
        XCTAssertGreaterThan(fontSize(editor.textView, at: listStart) ?? 0, 1, "Markdown 档：`- ` 要露出来")
        XCTAssertEqual(editor.textView.string, body, "正文一个字都不改")

        XCTAssertFalse(editor.coordinator.syncSourceMode(true), "已经在源码态：幂等，不重复重排")
        XCTAssertTrue(editor.coordinator.syncSourceMode(false), "回阅读版")
        editor.textView.layoutSubtreeIfNeeded()
        XCTAssertTrue(isCompressed(editor.textView, at: 0), "回阅读版 `##` 重新压宽")
        XCTAssertEqual(editor.textView.string, body)
    }

    /// Markdown 档可选中、复制得到的是原始源文（选区内就是带标记的文本）。
    func testSourceModeIsSelectableAndReadsRawMarkdown() {
        let body = "## 甲标题\n\n- 甲条目\n\n正文。\n"
        let editor = makeEditor(body, editable: false)
        editor.coordinator.syncSourceMode(true)
        editor.textView.layoutSubtreeIfNeeded()

        XCTAssertTrue(editor.textView.isSelectable, "只读也能选中复制")
        XCTAssertFalse(editor.textView.isEditable, "没点编辑正文时只读")
        let heading = ("## 甲标题" as NSString)
        editor.textView.setSelectedRange(NSRange(location: 0, length: heading.length))
        let copied = (editor.textView.string as NSString).substring(with: editor.textView.selectedRange())
        XCTAssertEqual(copied, "## 甲标题", "选中的是带标记的源码，不是渲染后的标题")
    }

    /// 切源码模式不碰撤销栈：改过的字在 Markdown 档里照样能 ⌘Z 退回去。
    func testSourceModeKeepsUndoStack() {
        let editor = makeEditor("原有正文\n")
        editor.textView.setSelectedRange(NSRange(location: ("原有正文\n" as NSString).length, length: 0))
        editor.textView.insertText("补两句。", replacementRange: editor.textView.selectedRange())
        let typed = editor.textView.string
        XCTAssertTrue(typed.contains("补两句。"))

        editor.coordinator.syncSourceMode(true)
        editor.textView.layoutSubtreeIfNeeded()
        XCTAssertEqual(editor.textView.string, typed, "切 Markdown 档不改正文")

        _ = NSApp.sendAction(#selector(EditorTextView.undo(_:)), to: editor.textView, from: nil)
        XCTAssertFalse(editor.textView.string.contains("补两句。"), "Markdown 档里撤销仍能退掉刚敲的字")
    }

    /// 只读的 Markdown 档里切源码模式不改变编辑性（不偷偷变成可写）。
    func testSourceModeDoesNotChangeEditability() {
        let editor = makeEditor("正文一段。\n", editable: false)
        editor.coordinator.syncSourceMode(true)
        XCTAssertFalse(editor.textView.isEditable)
        XCTAssertTrue(editor.textView.isSelectable)
    }

    // MARK: - 切回阅读版：插入点不得留在压宽的前缀里

    /// Markdown → 阅读版：源文态把插入点停在 `## ` 里合法（标记可见），
    /// 切回渲染态后前缀被重新压宽，插入点必须按 `CollapsedPrefix` 规则吸附到正文起点；
    /// 紧接着真键入（`insertText`）不得把标题写成 `#乙#`。
    func testSwitchingBackToReaderSnapsCaretOutOfHeadingPrefix() {
        let body = "## 甲标题\n\n正文一段。\n"
        let editor = makeEditor(body)
        XCTAssertTrue(editor.coordinator.syncSourceMode(true), "切 Markdown 档")
        editor.textView.layoutSubtreeIfNeeded()
        XCTAssertTrue(editor.textView.insertionPrefixes.isEmpty, "夹具：源码态前缀不参与吸附")

        // 插入点落在 `## ` 中间（两个 # 之间）。
        editor.textView.setSelectedRange(NSRange(location: 1, length: 0))
        XCTAssertEqual(editor.textView.selectedRange().location, 1, "夹具：源码态允许停在标记里")

        XCTAssertTrue(editor.coordinator.syncSourceMode(false), "切回阅读版")
        editor.textView.layoutSubtreeIfNeeded()
        XCTAssertTrue(isCompressed(editor.textView, at: 0), "前缀重新压宽")
        XCTAssertEqual(
            editor.textView.selectedRange().location, ("## " as NSString).length,
            "插入点要吸附到正文起点（`## ` 之后），不能停在压宽的前缀里"
        )
        XCTAssertEqual(editor.textView.string, body, "吸附只动选区，不改正文")

        // 紧接着真键入：字落在正文起点，标题结构不被写坏。
        editor.textView.insertText("乙", replacementRange: editor.textView.selectedRange())
        XCTAssertEqual(editor.textView.string, "## 乙甲标题\n\n正文一段。\n", "键入不得写坏标题前缀")
    }

    /// 列表前缀 `- ` 同样：源码态插入点在 `-` 与空格之间，切回阅读版后要吸附到条目正文起点。
    func testSwitchingBackToReaderSnapsCaretOutOfListPrefix() {
        let body = "- 甲条目\n\n正文一段。\n"
        let editor = makeEditor(body)
        XCTAssertTrue(editor.coordinator.syncSourceMode(true))
        editor.textView.layoutSubtreeIfNeeded()
        editor.textView.setSelectedRange(NSRange(location: 1, length: 0))

        XCTAssertTrue(editor.coordinator.syncSourceMode(false))
        editor.textView.layoutSubtreeIfNeeded()
        XCTAssertEqual(
            editor.textView.selectedRange().location, ("- " as NSString).length,
            "插入点吸收到列表正文起点"
        )
        editor.textView.insertText("乙", replacementRange: editor.textView.selectedRange())
        XCTAssertEqual(editor.textView.string, "- 乙甲条目\n\n正文一段。\n", "列表标记与内容都完好")
    }

    /// 切回阅读版后选区端点落在前缀深处：按既有规则向外夹紧（整段前缀要么在里要么在外）。
    func testSwitchingBackToReaderSnapsSelectionInsidePrefix() {
        let body = "- 甲条目\n\n正文一段。\n"
        let editor = makeEditor(body)
        XCTAssertTrue(editor.coordinator.syncSourceMode(true))
        editor.textView.setSelectedRange(NSRange(location: 0, length: 1)) // 只选了 `-`

        XCTAssertTrue(editor.coordinator.syncSourceMode(false))
        XCTAssertEqual(
            editor.textView.selectedRange(), NSRange(location: 0, length: 2),
            "选区端点藏在压宽前缀深处时按既有规则夹紧到整段前缀"
        )
    }

    // MARK: - 组字期间切档：取消组字后补一次重排

    /// 组字中切到 Markdown：组字期间属性不动（I01–I04），但按 Esc 取消组字后
    /// （不走 `textDidChange`）属性最终要跟上新档：`##` 露出来。
    func testSourceModeSwitchedDuringCompositionAppliesAfterCancel() {
        let body = "## 甲标题\n\n正文一段。\n"
        let editor = makeEditor(body)
        XCTAssertTrue(isCompressed(editor.textView, at: 0), "夹具：阅读版 `##` 压宽")
        editor.textView.setSelectedRange(NSRange(location: (body as NSString).length, length: 0))
        editor.coordinator.restyle(force: true)

        editor.textView.setMarkedText(
            "nihao",
            selectedRange: NSRange(location: 5, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        XCTAssertTrue(editor.textView.isComposingText, "夹具：确实在组字")

        XCTAssertTrue(editor.coordinator.syncSourceMode(true), "组字中切到 Markdown")
        XCTAssertTrue(editor.textView.showsSource, "开关要立刻记下（下一帧别再翻回去）")
        XCTAssertTrue(isCompressed(editor.textView, at: 0), "组字期间属性不动（I01–I04 让路）")

        // 取消组字（Esc）：不走 textDidChange。
        editor.textView.unmarkText()
        XCTAssertFalse(editor.textView.isComposingText)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))

        XCTAssertGreaterThan(
            fontSize(editor.textView, at: 0) ?? 0, 1,
            "取消组字后要补一次重排：`##` 不能再压着（档位已切到 Markdown）"
        )
        XCTAssertTrue(editor.textView.string.hasPrefix("## 甲标题\n\n正文一段。"), "正文结构没被碰坏")
    }

    /// 反方向：组字中切回阅读版，取消组字后前缀要重新压宽。
    func testReaderSwitchedDuringCompositionAppliesAfterCancel() {
        let body = "## 甲标题\n\n正文一段。\n"
        let editor = makeEditor(body)
        XCTAssertTrue(editor.coordinator.syncSourceMode(true))
        editor.textView.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(fontSize(editor.textView, at: 0) ?? 0, 1, "夹具：源码态 `##` 露出来")
        editor.textView.setSelectedRange(NSRange(location: (body as NSString).length, length: 0))
        editor.coordinator.restyle(force: true)

        editor.textView.setMarkedText(
            "nihao",
            selectedRange: NSRange(location: 5, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        XCTAssertTrue(editor.coordinator.syncSourceMode(false), "组字中切回阅读版")
        XCTAssertFalse(isCompressed(editor.textView, at: 0), "夹具：组字期间先不动属性（还是源码态）")

        editor.textView.unmarkText()
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        XCTAssertTrue(isCompressed(editor.textView, at: 0), "取消组字后前缀要重新压宽")
    }

    // MARK: - 调色：只用语义色，浅深各自过对比度

    private func contrastRatio(_ a: NSColor, _ b: NSColor) -> CGFloat {
        func luminance(_ color: NSColor) -> CGFloat {
            guard let srgb = color.usingColorSpace(.sRGB) else { return 0 }
            func channel(_ value: CGFloat) -> CGFloat {
                value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channel(srgb.redComponent)
                + 0.7152 * channel(srgb.greenComponent)
                + 0.0722 * channel(srgb.blueComponent)
        }
        let left = luminance(a)
        let right = luminance(b)
        return (max(left, right) + 0.05) / (min(left, right) + 0.05)
    }

    private func rgb(_ color: NSColor) -> [Int] {
        guard let srgb = color.usingColorSpace(.sRGB) else { return [] }
        return [srgb.redComponent, srgb.greenComponent, srgb.blueComponent].map { Int(round($0 * 255)) }
    }

    /// 每一套主题 × 浅深：三档控件的文字、选中态文字与下划线在自己底上过对比度。
    func testModeControlPaletteMeetsContrastForEveryThemeAndAppearance() {
        for theme in AppearanceSettings.ThemeColor.allCases {
            for dark in [false, true] {
                for refined in [false, true] {
                    let p = ClipModeControlStyle.palette(theme: theme, dark: dark, refined: refined)
                    let label = "\(theme.title)\(dark ? "深色" : "浅色")\(refined ? "精修稿" : "旧窗口")"
                    XCTAssertGreaterThanOrEqual(
                        contrastRatio(p.ink2, p.surface), 4.5, "未选中文字在纸面上 \(label)"
                    )
                    XCTAssertGreaterThanOrEqual(
                        contrastRatio(p.selectedInk, p.selectedFill), 4.5, "选中文字在选中底上 \(label)"
                    )
                    XCTAssertGreaterThanOrEqual(
                        contrastRatio(p.selectedInk, p.surface), 4.5, "选中文字在纸面上 \(label)"
                    )
                    XCTAssertGreaterThanOrEqual(
                        contrastRatio(p.underline, p.surface), 3.0, "选中下划线（图形 3∶1）\(label)"
                    )
                    XCTAssertGreaterThanOrEqual(
                        contrastRatio(p.underline, p.selectedFill), 3.0, "选中下划线压在选中底上 \(label)"
                    )
                }
            }
        }
    }

    /// 颜色是语义取来的，不是写死的：控件底色就是所在主题的纸面；浅深 / 主题不同色就不同。
    func testModeControlPaletteFollowsThemeInsteadOfHardcodedColors() {
        for theme in AppearanceSettings.ThemeColor.allCases {
            for dark in [false, true] {
                let refined = ClipModeControlStyle.palette(theme: theme, dark: dark, refined: true)
                XCTAssertEqual(
                    rgb(refined.surface),
                    rgb(RefinedStyle.palette(theme: theme, dark: dark).paper),
                    "精修稿控件底色应是该主题纸面 \(theme.title)\(dark ? "深" : "浅")"
                )
                let plain = ClipModeControlStyle.palette(theme: theme, dark: dark, refined: false)
                XCTAssertEqual(
                    rgb(plain.surface),
                    rgb(theme.palette.paper(dark)),
                    "旧窗口控件底色应是该主题纸面 \(theme.title)\(dark ? "深" : "浅")"
                )
                XCTAssertNotEqual(
                    rgb(plain.ink2), rgb(plain.selectedInk),
                    "未选中与选中的文字色不能是同一个（不能靠同一颜色兼做两种状态）"
                )
                XCTAssertGreaterThanOrEqual(plain.selectedFill.alphaComponent, 1)
            }
        }
        let light = ClipModeControlStyle.palette(theme: .moss, dark: false, refined: false)
        let dark = ClipModeControlStyle.palette(theme: .moss, dark: true, refined: false)
        XCTAssertNotEqual(rgb(light.surface), rgb(dark.surface), "浅色与深色纸面不同，说明跟着外观取色")
        XCTAssertNotEqual(rgb(light.selectedInk), rgb(dark.selectedInk), "深色选中文字要按深色纸面另取")
    }
}

// MARK: - 读盘测试用的闸门

/// 卡住一次读盘，等测试放行。用来造「旧请求回来得晚」的时序。
private final class Gate: @unchecked Sendable {
    private let semaphore = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var enteredFlag = false

    var entered: Bool {
        lock.lock()
        defer { lock.unlock() }
        return enteredFlag
    }

    func wait() {
        lock.lock()
        enteredFlag = true
        lock.unlock()
        _ = semaphore.wait(timeout: .now() + 5)
    }

    func release() {
        semaphore.signal()
    }
}

/// 第几次调用。
private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }
}
