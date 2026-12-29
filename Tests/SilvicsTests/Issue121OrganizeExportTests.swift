import XCTest
@testable import Silvics

/// issue #121 / R06：按来源分组的 Markdown 汇总导出（显式触发、取消不写、防覆盖、不改源数据）。
@MainActor
final class Issue121OrganizeExportTests: XCTestCase {

    private var vault: TempVault!
    private var db: AppDatabase!
    private var repo: GRDBNoteRepository!

    override func setUpWithError() throws {
        vault = TempVault("issue121-organize-export")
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

    private func captureAnchor(for source: Note, quote: String) throws -> AnnotationAnchor {
        let range = (source.body as NSString).range(of: quote)
        XCTAssertNotEqual(range.location, NSNotFound, "原文里找不到引文：\(quote)")
        return try XCTUnwrap(AnnotationAnchor.capture(
            in: source.body, range: range, sourceId: source.id, sourceTitle: source.title
        ))
    }

    @discardableResult
    private func addAnnotation(to source: Note, quote: String, body: String) throws -> Note {
        try repo.createAnnotation(anchor: try captureAnchor(for: source, quote: quote), body: body)
    }

    private func existingSources(_ notes: [Note]) -> [String: String] {
        var map: [String: String] = [:]
        for note in notes {
            if let ok = try? repo.note(id: note.id) { map[note.id] = ok.title }
        }
        return map
    }

    // MARK: - 分组与特殊内容

    func testR06ExportGroupsBySourceAndPreservesPureHighlightLongQuoteAndMultiline() throws {
        let sourceA = try makeSource("来源甲", body: "甲引文一。\n\n甲引文二。")
        let sourceB = try makeSource("来源乙", body: "乙引文一。")
        let multiline = try addAnnotation(
            to: sourceA,
            quote: "甲引文一",
            body: "多行批注第一行\n\n第二段保留原文"
        )
        let longQuote = String(repeating: "很长很长的引文句子。", count: 30)
        let pureSource = try makeSource("纯高亮来源", body: longQuote)
        let pure = try addAnnotation(to: pureSource, quote: longQuote, body: "")
        let other = try addAnnotation(to: sourceB, quote: "乙引文一", body: "乙的批注正文")

        let annotations = try repo.annotations()
        let sources = existingSources([sourceA, sourceB, pureSource])
        let markdown = AnnotationExport.markdown(annotations: annotations, existingSources: sources)

        XCTAssertTrue(markdown.contains("# 批注汇总"), markdown)
        let expectedOrder = ["纯高亮来源", "来源甲", "来源乙"].sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
        let positions = try expectedOrder.map { title in
            try XCTUnwrap(markdown.range(of: "## \(title)")).lowerBound
        }
        XCTAssertEqual(positions, positions.sorted(), "按来源分组，组顺序稳定：\(expectedOrder)")
        XCTAssertEqual(markdown.components(separatedBy: "\n## ").count - 1, 3, "每个来源一组")

        // 纯高亮保留并有明确标记
        XCTAssertTrue(markdown.contains("纯高亮"), "纯高亮要保留并标明")
        XCTAssertTrue(markdown.contains(longQuote), "长引文不能截断")
        // 多行正文保留换行与空行
        XCTAssertTrue(markdown.contains("多行批注第一行\n\n第二段保留原文"), markdown)
        XCTAssertTrue(markdown.contains(multiline.title), markdown)
        XCTAssertTrue(markdown.contains(other.title), markdown)
        XCTAssertTrue(markdown.contains(pure.title), markdown)

        // 每条批注落在自己的来源组里
        let sections = markdown.components(separatedBy: "\n## ")
        let sectionA = try XCTUnwrap(sections.first { $0.hasPrefix("来源甲\n") })
        XCTAssertTrue(sectionA.contains(multiline.body), sectionA)
        XCTAssertFalse(sectionA.contains(other.body), "别处来源的批注不能串组")
        let sectionB = try XCTUnwrap(sections.first { $0.hasPrefix("来源乙\n") })
        XCTAssertTrue(sectionB.contains(other.body), sectionB)
        let sectionPure = try XCTUnwrap(sections.first { $0.hasPrefix("纯高亮来源\n") })
        XCTAssertTrue(sectionPure.contains("纯高亮"), sectionPure)
        XCTAssertTrue(sectionPure.contains(longQuote), sectionPure)

        // 不改源数据：源笔记与批注正文、锚点都原样
        XCTAssertEqual(try repo.note(id: sourceA.id)?.body, sourceA.body)
        XCTAssertEqual(try repo.note(id: sourceB.id)?.body, sourceB.body)
        XCTAssertEqual(try repo.annotation(id: multiline.id)?.body, multiline.body)
        XCTAssertEqual(try repo.annotation(id: pure.id)?.body, "")
        XCTAssertEqual(try repo.annotations().count, annotations.count)
    }

    func testR06ExportDeletedSourceUsesCachedTitleAndMarker() throws {
        let source = try makeSource("会被删除的原文来源", body: "会被删掉的引文。")
        let annotation = try addAnnotation(to: source, quote: "会被删掉的引文", body: "来源删掉后仍导出这条批注。")
        try repo.delete(id: source.id)

        let annotations = try repo.annotations()
        let markdown = AnnotationExport.markdown(annotations: annotations, existingSources: [:])

        XCTAssertTrue(markdown.contains("## 会被删除的原文来源（原文已删除）"), markdown)
        XCTAssertTrue(markdown.contains("来源删掉后仍导出这条批注。"), markdown)
        XCTAssertTrue(markdown.contains("会被删掉的引文"), markdown)
        XCTAssertTrue(markdown.contains(annotation.title), markdown)
        // 独立批注保留原锚点与缓存来源标题
        let kept = try XCTUnwrap(try repo.annotation(id: annotation.id))
        XCTAssertEqual(kept.metaFields[AnnotationFields.sourceId], source.id)
        XCTAssertEqual(kept.metaFields[AnnotationFields.sourceTitle], source.title)
    }

    // MARK: - 写入、取消、防意外覆盖

    func testR06ExportCancelWritesNothingAndLeavesRepoUntouched() throws {
        let source = try makeSource("取消导出测试来源", body: "取消导出用的引文。")
        let annotation = try addAnnotation(to: source, quote: "取消导出用的引文", body: "取消时不能写文件。")
        let annotationURL = vault.url.appendingPathComponent("annotations/\(annotation.id).md")
        let before = try String(contentsOf: annotationURL, encoding: .utf8)
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("silvics-export-cancel-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = directory.appendingPathComponent("cancel.md")

        var messages: [(String, StatusLevel)] = []
        let outcome = AnnotationExportAction.run(
            annotations: try repo.annotations(),
            existingSources: existingSources([source]),
            chooseDestination: { _ in nil },
            notify: { messages.append(($0, $1)) }
        )
        XCTAssertEqual(outcome, .cancelled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path), "用户取消不能写文件")
        XCTAssertTrue(messages.isEmpty, "取消不弹成功/失败提示")
        XCTAssertEqual(try String(contentsOf: annotationURL, encoding: .utf8), before, "导出不改批注文件")
        XCTAssertEqual(try repo.note(id: source.id)?.body, source.body)
    }

    func testR06ExportRefusesAccidentalOverwriteAndWritesAfterConfirmation() throws {
        let source = try makeSource("防覆盖测试来源", body: "防覆盖用的引文。")
        _ = try addAnnotation(to: source, quote: "防覆盖用的引文", body: "覆盖测试批注。")
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("silvics-export-write-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("批注汇总.md")

        let markdown = AnnotationExport.markdown(
            annotations: try repo.annotations(),
            existingSources: existingSources([source])
        )
        let written = try AnnotationExport.write(markdown, to: url)
        XCTAssertEqual(written, url)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), markdown)

        // 默认写入不覆盖已有文件
        XCTAssertThrowsError(try AnnotationExport.write("被意外覆盖", to: url)) { error in
            XCTAssertEqual(error as? AnnotationExportError, .destinationExists(url.path))
        }
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), markdown, "拒绝覆盖后原内容不变")

        // 控制器：用户未确认替换（保存面板点取消）不覆盖
        let refused = AnnotationExportAction.run(
            annotations: try repo.annotations(),
            existingSources: existingSources([source]),
            chooseDestination: { _ in url },
            confirmReplace: { _ in false }
        )
        XCTAssertEqual(refused, .cancelled)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), markdown)

        // 用户确认替换（系统保存面板确认过）才写入新内容
        let replaced = AnnotationExportAction.run(
            annotations: try repo.annotations(),
            existingSources: existingSources([source]),
            chooseDestination: { _ in url },
            confirmReplace: { _ in true }
        )
        XCTAssertEqual(replaced, .exported(url))
        XCTAssertTrue(try String(contentsOf: url, encoding: .utf8).contains("覆盖测试批注。"))
        XCTAssertEqual(try repo.annotations().count, 1, "导出不改库里的批注")
        XCTAssertEqual(try repo.note(id: source.id)?.body, source.body, "导出不改原文")
    }
}
