import XCTest
@testable import Silvics

/// 模板拖动排序：把 `template.order` 按界面顺序重写成 1..n。
///
/// 与 `JournalTemplateManagementTests` 的分工：那边测增删改与骨架，
/// 这里测「只换顺序」这一条路径：文件里除 order 那一行之外一个字节都不动。
final class JournalTemplateReorderTests: XCTestCase {

    override func setUp() {
        super.setUp()
        JournalTemplateMemory.defaults = UserDefaults(suiteName: "silvics.tests.reorder.\(UUID().uuidString)") ?? .standard
    }

    override func tearDown() {
        JournalTemplateMemory.defaults = .standard
        super.tearDown()
    }

    private let vault = TempVault("template-reorder")

    private var templatesDir: URL {
        vault.url.appendingPathComponent(VaultFormat.templatesDir, isDirectory: true)
    }

    private func templateURL(_ fileName: String) -> URL {
        templatesDir.appendingPathComponent(fileName)
    }

    /// 手写一份模板文件：面板不认识的写法（未知键、缺 order、段写成列表）都得能读进来。
    @discardableResult
    private func writeRaw(_ fileName: String, _ text: String) throws -> String {
        try FileManager.default.createDirectory(at: templatesDir, withIntermediateDirectories: true)
        try text.write(to: templateURL(fileName), atomically: true, encoding: .utf8)
        return text
    }

    private func readRaw(_ fileName: String) throws -> String {
        try String(contentsOf: templateURL(fileName), encoding: .utf8)
    }

    private func ordersByName() -> [String: Int] {
        Dictionary(uniqueKeysWithValues: JournalTemplates.load(in: vault.url).map { ($0.name, $0.order) })
    }

    // MARK: - 1. 按传入顺序重写成 1..n

    func testReorderRewritesOrderToSequence() throws {
        try JournalTemplates.create(name: "工作", order: "1", body: "- [ ] 写", in: vault.url)
        try JournalTemplates.create(name: "生活", order: "2", body: "- [ ] 跑", in: vault.url)
        try JournalTemplates.create(name: "复盘", order: "3", body: "今天做完的三件事。", in: vault.url)

        let loaded = JournalTemplates.sorted(JournalTemplates.load(in: vault.url))
        XCTAssertEqual(loaded.map(\.name), ["工作", "生活", "复盘"])

        // 把最后一份拖到最前。
        let written = try JournalTemplates.reorder([loaded[2], loaded[0], loaded[1]], in: vault.url)
        XCTAssertEqual(written.map(\.name), ["复盘", "工作", "生活"])
        XCTAssertEqual(written.map(\.order), [1, 2, 3], "落盘后的顺序就是 1..n")

        XCTAssertEqual(ordersByName(), ["复盘": 1, "工作": 2, "生活": 3])
        XCTAssertEqual(JournalTemplates.sorted(JournalTemplates.load(in: vault.url)).map(\.name), ["复盘", "工作", "生活"])
    }

    // MARK: - 2. 未知键原样保留（除 order 那一行，字节一致）

    func testReorderKeepsExtraTemplateSubkeys() throws {
        // `template:` 段里的额外子键（`emoji`）与顶层自定义键（`project`）都是本版本不认识的，
        // 拖排序绝不能把它们抹掉。
        let original = try writeRaw("工作.md", """
        ---
        template:
          name: 工作
          order: 2
          emoji: 📌
        project: silvics
        ---
        - [ ] 写测试

        """)

        let loaded = try XCTUnwrap(JournalTemplates.load(in: vault.url).first)
        XCTAssertEqual(loaded.name, "工作")
        XCTAssertEqual(loaded.order, 2)

        let moved = try JournalTemplates.reorder([loaded], in: vault.url)
        XCTAssertEqual(moved.map(\.order), [1])

        let expected = original.replacingOccurrences(of: "  order: 2", with: "  order: 1")
        XCTAssertEqual(try readRaw("工作.md"), expected)
        XCTAssertTrue(try readRaw("工作.md").contains("  emoji: 📌"), "template 段里的未知子键要原样留着")
        XCTAssertTrue(try readRaw("工作.md").contains("project: silvics"), "顶层未知键要原样留着")
        XCTAssertTrue(try readRaw("工作.md").hasSuffix("- [ ] 写测试\n"), "正文一字不变")
    }

    func testReorderKeepsUnknownFrontmatterKeys() throws {
        let original = try writeRaw("工作.md", """
        ---
        template:
          name: 工作
          order: 1
        color: red
        tags:
          - 工作
        custom:
          keeper: 1
        ---
        - [ ] 写测试


        """)

        let loaded = JournalTemplates.load(in: vault.url)
        XCTAssertEqual(loaded.map(\.order), [1])
        XCTAssertTrue(loaded.allSatisfy { $0.name == "工作" })

        try JournalTemplates.reorder(loaded, in: vault.url)

        XCTAssertEqual(try readRaw("工作.md"), original, "一份模板时 order 仍是 1，文件内容一个字都不该动")
        XCTAssertTrue(try readRaw("工作.md").contains("color: red"))
        XCTAssertTrue(try readRaw("工作.md").contains("  keeper: 1"))
    }

    func testReorderOnlyTouchesOrderLine() throws {
        let original = try writeRaw("工作.md", """
        ---
        template:
          name: 工作
          order: 7
        color: red
        ---
        第一段


        最后一行

        """)

        let loaded = try XCTUnwrap(JournalTemplates.load(in: vault.url).first)
        let moved = try JournalTemplates.reorder([loaded], in: vault.url)
        XCTAssertEqual(moved.map(\.order), [1])

        let expected = original.replacingOccurrences(of: "  order: 7", with: "  order: 1")
        XCTAssertEqual(try readRaw("工作.md"), expected, "除了 order 那一行，未知键与正文（含空行）都要原样留着")
    }

    // MARK: - 3. order 缺失 = unorderedOrder，重排后拿到真实序号

    func testReorderTreatsMissingOrderAsUnordered() throws {
        try writeRaw("工作.md", """
        ---
        template:
          name: 工作
          order: 1
        ---
        - [ ] 写

        """)
        let original = try writeRaw("无顺序.md", """
        ---
        template:
          name: 无顺序
        ---
        - [ ] 甲

        """)

        let loaded = JournalTemplates.load(in: vault.url)
        XCTAssertEqual(
            loaded.first(where: { $0.name == "无顺序" })?.order, JournalTemplates.unorderedOrder,
            "缺 order 按「排最后」读，只影响排序，不改文件"
        )
        XCTAssertEqual(JournalTemplates.sorted(loaded).map(\.name), ["工作", "无顺序"])

        // 把「无顺序」拖到最前：它必须拿到 1，而不是继续留在 unorderedOrder。
        let sorted = JournalTemplates.sorted(loaded)
        try JournalTemplates.reorder([sorted[1], sorted[0]], in: vault.url)

        XCTAssertEqual(ordersByName(), ["无顺序": 1, "工作": 2])

        // 契约是「缺 order 就补一行、其余字节不动」，不规定补在 name 前还是后：
        // 抽掉新补的那一行之后，文件必须与原文逐字节一致。
        let rewritten = try readRaw("无顺序.md")
        XCTAssertTrue(rewritten.contains("  order: 1"), rewritten)
        var lines = rewritten.components(separatedBy: "\n")
        if let inserted = lines.firstIndex(of: "  order: 1") { lines.remove(at: inserted) }
        XCTAssertEqual(lines.joined(separator: "\n"), original, "除了补的那一行 order，其余字节都要原样")

        // 读回来：order 是 1，名字与正文都没变。
        let reloaded = try XCTUnwrap(JournalTemplates.load(in: vault.url).first(where: { $0.name == "无顺序" }))
        XCTAssertEqual(reloaded.order, 1)
        XCTAssertEqual(JournalTemplates.normalizeBody(reloaded.body), "- [ ] 甲")
    }

    // MARK: - 4. 名字带空格

    func testReorderKeepsNamesWithSpaces() throws {
        try JournalTemplates.create(name: "深度 工作", order: "1", body: "- [ ] 专注两小时", in: vault.url)
        try JournalTemplates.create(name: "生活", order: "2", body: "- [ ] 跑步", in: vault.url)

        let loaded = JournalTemplates.sorted(JournalTemplates.load(in: vault.url))
        XCTAssertEqual(loaded.map(\.name), ["深度 工作", "生活"])

        let written = try JournalTemplates.reorder([loaded[1], loaded[0]], in: vault.url)
        XCTAssertEqual(written.map(\.name), ["生活", "深度 工作"])

        // 文件名带空格也要写到同一个文件，不能多出一份。
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: templatesDir.path)) ?? []).sorted()
        XCTAssertEqual(files, ["深度 工作.md", "生活.md"])
        XCTAssertEqual(ordersByName(), ["生活": 1, "深度 工作": 2])
    }

    // MARK: - 5. 重排后再读出：顺序与名字对得上（重复执行结果不变）

    func testReorderRoundTripsThroughLoad() throws {
        try JournalTemplates.create(name: "A 计划", order: "3", body: "", in: vault.url)
        try JournalTemplates.create(name: "B 复盘", order: "1", body: "", in: vault.url)
        try JournalTemplates.create(name: "C 生活", order: "2", body: "", in: vault.url)

        let loaded = JournalTemplates.sorted(JournalTemplates.load(in: vault.url))
        XCTAssertEqual(loaded.map(\.name), ["B 复盘", "C 生活", "A 计划"])

        let once = try JournalTemplates.reorder([loaded[2], loaded[1], loaded[0]], in: vault.url)
        let reloaded = JournalTemplates.sorted(JournalTemplates.load(in: vault.url))
        XCTAssertEqual(reloaded.map(\.name), ["A 计划", "C 生活", "B 复盘"])
        XCTAssertEqual(once.map(\.order), [1, 2, 3])

        // 同样的顺序再跑一次：结果稳定，可以放心重试。
        let twice = try JournalTemplates.reorder(reloaded, in: vault.url)
        XCTAssertEqual(twice.map(\.name), ["A 计划", "C 生活", "B 复盘"])
        XCTAssertEqual(ordersByName(), ["A 计划": 1, "C 生活": 2, "B 复盘": 3])
    }

    // MARK: - 6. 文件被人删掉：报错，不静默跳过

    func testReorderThrowsWhenFileDisappears() throws {
        try JournalTemplates.create(name: "工作", order: "1", body: "", in: vault.url)
        try JournalTemplates.create(name: "生活", order: "2", body: "", in: vault.url)
        let loaded = JournalTemplates.sorted(JournalTemplates.load(in: vault.url))

        try FileManager.default.removeItem(at: templateURL("生活.md"))

        XCTAssertThrowsError(try JournalTemplates.reorder([loaded[1], loaded[0]], in: vault.url)) { error in
            guard case let .rewriteFailed(path, reason)? = error as? JournalTemplates.TemplateError else {
                return XCTFail("应该是 rewriteFailed，实际是 \(error)")
            }
            XCTAssertEqual(path, "templates/生活.md", "报错要指到哪一份没改成")
            XCTAssertFalse(reason.isEmpty, "原因要能直接显示在面板里")
        }
    }

    // MARK: - 7. `template:` 段写法不认识时拒绝改写，不猜

    func testReorderRejectsUnreadableTemplateSection() throws {
        try writeRaw("列表.md", """
        ---
        template:
          - 甲
          - 乙
        ---

        """)

        let loaded = JournalTemplates.load(in: vault.url)
        XCTAssertEqual(loaded.first?.order, JournalTemplates.unorderedOrder, "段解析不了，按排最后读")

        XCTAssertThrowsError(try JournalTemplates.reorder(loaded, in: vault.url)) { error in
            XCTAssertEqual(error as? JournalTemplates.TemplateError, .templateSectionUnreadable("templates/列表.md"))
        }
        XCTAssertEqual(try readRaw("列表.md"), """
        ---
        template:
          - 甲
          - 乙
        ---

        """, "拒绝改写时文件必须原封不动")
    }

    // MARK: - 8. 没有 template 段：写进 order，名字仍取文件名

    func testReorderAddsOrderToFileWithoutTemplateSection() throws {
        try writeRaw("裸文件.md", """
        ---
        color: blue
        ---
        - [ ] 甲

        """)

        let loaded = JournalTemplates.load(in: vault.url)
        XCTAssertEqual(loaded.first?.name, "裸文件", "没有 template.name 时取文件名")
        XCTAssertEqual(loaded.first?.order, JournalTemplates.unorderedOrder)

        try JournalTemplates.reorder(loaded, in: vault.url)
        XCTAssertEqual(try readRaw("裸文件.md"), """
        ---
        color: blue
        template:
          order: 1
        ---
        - [ ] 甲

        """)
        XCTAssertEqual(ordersByName(), ["裸文件": 1])
    }

    // MARK: - 9. 没有 frontmatter 的文件：补齐后能读，正文接在后面

    func testRewritingOrderAddsFrontmatterToBareFile() throws {
        let rewritten = try JournalTemplates.rewritingOrder(in: "- [ ] 甲\n", to: 3, path: "templates/裸文件.md")
        XCTAssertEqual(rewritten, "---\ntemplate:\n  order: 3\n---\n- [ ] 甲\n")

        // 写回去之后 `load` 就能读到它（名字取文件名），不会因为拖了一下就少一份。
        try writeRaw("裸文件.md", rewritten)
        let loaded = try XCTUnwrap(JournalTemplates.load(in: vault.url).first)
        XCTAssertEqual(loaded.name, "裸文件")
        XCTAssertEqual(loaded.order, 3)
        XCTAssertEqual(JournalTemplates.normalizeBody(loaded.body), "- [ ] 甲")
    }

    // MARK: - 10. 新建日记的段序跟着新 order 走

    func testSkeletonOrderFollowsReorder() throws {
        try JournalTemplates.create(name: "工作", order: "1", body: "- [ ] 写", in: vault.url)
        try JournalTemplates.create(name: "生活", order: "2", body: "- [ ] 跑", in: vault.url)
        try JournalTemplates.create(name: "复盘", order: "3", body: "今天做完的三件事。", in: vault.url)

        XCTAssertEqual(
            JournalTemplates.skeleton(named: JournalTemplates.newJournalNames(in: vault.url), in: vault.url),
            "## 工作\n- [ ] 写\n\n## 生活\n- [ ] 跑\n",
            "重排前：新建日记取 order 最小的前两个"
        )

        let loaded = JournalTemplates.sorted(JournalTemplates.load(in: vault.url))
        try JournalTemplates.reorder([loaded[2], loaded[0], loaded[1]], in: vault.url)

        // 骨架读的就是 order：重排后新建日记的段序跟着变。
        XCTAssertEqual(JournalTemplates.newJournalNames(in: vault.url), ["复盘", "工作"])
        XCTAssertEqual(
            JournalTemplates.skeleton(named: ["复盘", "工作"], in: vault.url),
            "## 复盘\n今天做完的三件事。\n\n## 工作\n- [ ] 写\n"
        )
    }

    // MARK: - 11. 记忆跟着新顺序走

    func testReorderReordersMemoryToNewOrder() {
        let templates = [
            JournalTemplate(name: "工作", order: 1, path: "templates/工作.md"),
            JournalTemplate(name: "生活", order: 2, path: "templates/生活.md"),
            JournalTemplate(name: "复盘", order: 3, path: "templates/复盘.md"),
        ]
        // 契约：记忆的语义是「勾选了哪几份」（集合），数组顺序只是缓存；
        // 重排后按模板当前顺序重写这份缓存，读的人不用再自己排一次。
        // 模板顺序 工作1 / 生活2 / 复盘3：记忆 [复盘, 工作] → [工作, 复盘]。
        XCTAssertEqual(
            JournalTemplates.reorderedMemory(["复盘", "工作"], by: templates),
            ["工作", "复盘"],
            "记忆按模板当前 order 排，不按记住时的顺序"
        )

        // 把「工作」拖到最后：记忆里它跟着沉底。
        let moved = [templates[1], templates[2], templates[0]]
        XCTAssertEqual(JournalTemplates.reorderedMemory(["复盘", "工作"], by: moved), ["复盘", "工作"])
        let moved2 = [templates[1], templates[0], templates[2]]
        XCTAssertEqual(JournalTemplates.reorderedMemory(["复盘", "工作"], by: moved2), ["工作", "复盘"])

        // 记忆里有已删掉的模板：认不出来的留在末尾，顺序不乱。
        XCTAssertEqual(
            JournalTemplates.reorderedMemory(["已删除", "工作"], by: moved2),
            ["工作", "已删除"]
        )
    }

    // MARK: - 12. onMove 的下标语义

    func testMovedMatchesListOnMoveSemantics() {
        let items = ["a", "b", "c"].map { JournalTemplate(name: $0, order: 0, path: "templates/\($0).md") }
        func names(_ result: [JournalTemplate]) -> [String] { result.map(\.name) }

        XCTAssertEqual(names(JournalTemplates.moved(items, from: [0], to: 1)), ["a", "b", "c"], "拖到原位不动")
        XCTAssertEqual(names(JournalTemplates.moved(items, from: [0], to: 3)), ["b", "c", "a"], "第一项拖到最后")
        XCTAssertEqual(names(JournalTemplates.moved(items, from: [2], to: 0)), ["c", "a", "b"], "最后一项拖到最前")
        XCTAssertEqual(names(JournalTemplates.moved(items, from: [1], to: 3)), ["a", "c", "b"], "中间项往后一格")
        XCTAssertEqual(names(JournalTemplates.moved(items, from: [1], to: 0)), ["b", "a", "c"], "中间项往前一格")
        XCTAssertEqual(names(JournalTemplates.moved(items, from: [5], to: 0)), ["a", "b", "c"], "越界下标按没动处理")
    }
}
