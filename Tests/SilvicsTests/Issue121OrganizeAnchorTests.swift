import XCTest
@testable import Silvics

/// issue #121 / R05：锚点候选判定纯函数（重复引文、重叠选区、文本已变）。
final class Issue121OrganizeAnchorTests: XCTestCase {

    private func capture(_ body: String, range: NSRange, id: String = "src") throws -> AnnotationAnchor {
        try XCTUnwrap(AnnotationAnchor.capture(
            in: body, range: range, sourceId: id, sourceTitle: "来源"
        ))
    }

    /// 重复引文、上下文丢失且两处分数相同：不自动挂到任何一处（待重新定位）。
    func testR05LostContextDuplicateIsAmbiguousInsteadOfAttachingElsewhere() throws {
        let original = "甲段说明。\n\n重复段落内容。\n\n尾段说明。"
        let originalRange = (original as NSString).range(of: "重复段落内容。")
        let anchor = try capture(original, range: originalRange)
        XCTAssertEqual(anchor.resolvedRange(in: original), originalRange, "原文没动时仍定位到原处")

        // 前后段落都被改写，两处重复引文的上下文得分相同：不能按旧位置随便挂一处
        let changed = "丙段改写说明。\n\n重复段落内容。\n\n丁段改写说明。\n\n戊段改写说明。\n\n重复段落内容。\n\n己段改写说明。"
        let changedNS = changed as NSString
        let first = changedNS.range(of: "重复段落内容。")
        let second = changedNS.range(of: "重复段落内容。", options: .backwards)
        XCTAssertNotEqual(first.location, second.location, "夹具要有两处重复引文")

        XCTAssertEqual(anchor.resolvedRange(in: changed), nil, "上下文分不出高下时不能随意挂到某一段")
        XCTAssertEqual(anchor.resolution(in: changed), .ambiguous([first, second]), "要明确报歧义并给出候选")
        XCTAssertEqual(anchor.placement(in: changed), .pendingRelocation)
        XCTAssertEqual(
            AnnotationHighlights.ranges(anchors: [anchor], in: changed, isComposing: false),
            [],
            "歧义不画高亮，避免高亮停在错段落"
        )
    }

    /// 重叠选区：同一段文字里可重叠出现多处时，要按上下文选中原来的那一处，不能退回第一处。
    func testR05OverlappingOccurrencesResolveToContextMatchedSelection() throws {
        let body = "开头甲乙甲乙甲结尾"
        let ns = body as NSString
        let first = ns.range(of: "甲乙甲")
        let second = NSRange(location: 4, length: 3)
        XCTAssertEqual(first.location, 2)
        XCTAssertEqual(ns.substring(with: second), "甲乙甲", "夹具：两处「甲乙甲」重叠（2 与 4）")
        XCTAssertTrue(NSIntersectionRange(first, second).length > 0, "夹具：两处候选确实重叠")

        let anchor = try capture(body, range: second)
        XCTAssertEqual(anchor.resolvedRange(in: body), second, "重叠候选里要认准原来的第二处，不能只找不重叠的第一处")
        XCTAssertEqual(anchor.resolution(in: body), .resolved(second))

        let shifted = "新开头。" + body
        let expected = NSRange(location: second.location + 4, length: second.length)
        XCTAssertEqual((shifted as NSString).substring(with: expected), "甲乙甲")
        XCTAssertEqual(anchor.resolvedRange(in: shifted), expected, "前文插入后仍按上下文落回原来那处重叠候选")
    }

    /// 可明确区分时仍按上下文：前文改写、另加一处重复，原处上下文更贴合。
    func testR05DistinguishableDuplicateStillResolvesByContext() throws {
        let original = "AA\n\nQQ\n\nBB"
        let oldRange = (original as NSString).range(of: "QQ")
        let anchor = try capture(original, range: oldRange)

        let shifted = "XX\n\nQQ\n\nAA\n\nQQ\n\nBB"
        let expected = (shifted as NSString).range(of: "QQ", options: .backwards)
        XCTAssertEqual(anchor.resolvedRange(in: shifted), expected, "上下文分更高的那处胜出")
        XCTAssertEqual(anchor.resolution(in: shifted), .resolved(expected))
        XCTAssertEqual(anchor.placement(in: shifted), .located(expected))
    }

    /// 没有采到上下文（prefix/suffix 都为空）的旧锚点保持既有确认行为：旧位置近者优先，同距取靠前。
    func testR05NoContextFallbackNearestThenEarlierIsPreserved() {
        let shifted = "XX\n\nQQ\n\nAA\n\nQQ\n\nBB"
        let nearest = AnnotationAnchor(
            sourceId: "s", sourceTitle: "来源", quote: "QQ",
            prefix: "", suffix: "", location: 12, length: 2
        )
        XCTAssertEqual(nearest.resolvedRange(in: shifted), NSRange(location: 12, length: 2))
        let tie = AnnotationAnchor(
            sourceId: "s", sourceTitle: "来源", quote: "QQ",
            prefix: "", suffix: "", location: 8, length: 2
        )
        XCTAssertEqual(tie.resolvedRange(in: shifted), NSRange(location: 4, length: 2))
    }

    /// 只有一处引文时即使上下文变了也仍能定位（没有歧义）。
    func testR05SingleOccurrenceStillResolvesWhenContextChanged() throws {
        let original = "甲段。\n\n唯一引文。\n\n乙段。"
        let range = (original as NSString).range(of: "唯一引文。")
        let anchor = try capture(original, range: range)
        let changed = "改写后的开头。\n\n唯一引文。\n\n改写后的结尾。"
        let expected = (changed as NSString).range(of: "唯一引文。")
        XCTAssertEqual(anchor.resolution(in: changed), .resolved(expected))
        XCTAssertEqual(anchor.resolvedRange(in: changed), expected)
    }
}
