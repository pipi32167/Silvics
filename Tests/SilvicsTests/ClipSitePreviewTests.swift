import XCTest
@testable import Silvics

/// issue #123：新建剪藏面板的正文预览、质量提示与「粘贴补充」路由。
///
/// 固定样本只覆盖界面状态与规则：正常 / 短帖默认折叠且不误警，截断与仅摘要
/// 展开并提示、禁止自动整理；手动粘贴不串网址，只有显式「改用粘贴补充」才保留原网址。
final class ClipSitePreviewTests: XCTestCase {

    private let sampleURL = "https://example.com/posts/123"

    /// 18 段固定长正文。前缀、结尾都明确，段落数与字数由用例直接核对。
    private let fixedLongBody: String = """
    第一段：这是固定样本的开头，用来检查正文预览默认折叠与展开后的段落统计。

    第二段：正文预览应该能核对段落，也应该能收起，不把后面的标题、摘要和标签挤出面板。

    第三段：这一段只用于固定样本，不包含任何真实网页内容，也不依赖网络或登录状态。

    第四段：截断提示要先说明可能不完整，再告诉用户自动整理已经跳过。

    第五段：摘要提示要说明这里只是网页摘要，不是文章正文。

    第六段：长正文在展开态里顺着面板滚动，底栏按钮始终留在窗口里。

    第七段：短帖经过核实后不应弹出登录墙或截断警告。

    第八段：手动切到粘贴页签时，粘贴正文不能自动带上刚才网址输入框里的地址。

    第九段：只有从错误提示里明确点「改用粘贴补充」，才把原网址记到这篇剪藏上。

    第十段：补充正文时，用户此前填写的标题与正文都要原样保留。

    第十一段：补充模式中仍可断开原网址，断开后已输入的内容不受影响。

    第十二段：返回网址模式重试时，原网址与已填写的粘贴内容都继续保留。

    第十三段：无法取得正文的登录或拦截页应保留错误原因，由用户选择重试或粘贴补充。

    第十四段：正文较长时预览可以只显示前一部分，但不能影响保存。

    第十五段：质量提示不使用「已完整抓取」这类说法。

    第十六段：已跳过自动整理的状态下，不应把摘要或截断内容交给模型。

    第十七段：段落统计忽略空行与首尾空白。

    第十八段：这是固定样本的最后一段，用来确认结尾没有被截断提示误伤。
    """

    private let fixedShortBody = "短帖正文：这次只发一段话，但内容已经核实过，不应该弹出可能被登录墙挡住或截断的警告。"

    private let fixedSummaryBody = "这是网页摘要，只说明文章主题，并非文章正文。"

    // MARK: - 正文预览默认状态

    func testNormalAndVerifiedShortPreviewStayCollapsed() {
        XCTAssertFalse(ClipBodyPreviewState(quality: .normal).isExpanded)
        XCTAssertFalse(ClipBodyPreviewState(quality: .verifiedShort).isExpanded)
        XCTAssertFalse(
            ClipPreviewRules.expandsBodyByDefault(.normal),
            "正常正文默认折叠"
        )
        XCTAssertFalse(
            ClipPreviewRules.expandsBodyByDefault(.verifiedShort),
            "已验证短帖也默认折叠，不制造警报"
        )
    }

    func testSuspectedTruncationAndSummaryOnlyExpandByDefault() {
        XCTAssertTrue(ClipBodyPreviewState(quality: .suspectedTruncation).isExpanded)
        XCTAssertTrue(ClipBodyPreviewState(quality: .summaryOnly).isExpanded)
        XCTAssertTrue(ClipPreviewRules.expandsBodyByDefault(.suspectedTruncation))
        XCTAssertTrue(ClipPreviewRules.expandsBodyByDefault(.summaryOnly))
    }

    func testToggleChangesExpansionWithoutLosingQuality() {
        var state = ClipBodyPreviewState(quality: .suspectedTruncation)
        XCTAssertTrue(state.isExpanded)
        state.toggle()
        XCTAssertFalse(state.isExpanded)
        XCTAssertEqual(state.quality, .suspectedTruncation)
        state.toggle()
        XCTAssertTrue(state.isExpanded)
    }

    // MARK: - 质量提示与自动整理

    func testNormalAndVerifiedShortHaveNoQualityNotice() {
        XCTAssertNil(ClipPreviewRules.qualityNotice(.normal, body: fixedLongBody))
        XCTAssertNil(
            ClipPreviewRules.qualityNotice(.verifiedShort, body: fixedShortBody),
            "短帖不误警"
        )
        XCTAssertNotNil(
            ClipIngest.shortBodyWarning(fixedShortBody),
            "旧短正文提示本来会命中，质量规则要把它挡在已验证短帖之外"
        )
    }

    func testSuspectedTruncationNoticeIsClearAndDoesNotClaimComplete() throws {
        let notice = try XCTUnwrap(
            ClipPreviewRules.qualityNotice(.suspectedTruncation, body: fixedLongBody)
        )
        XCTAssertTrue(notice.contains("可能被截断"), notice)
        XCTAssertTrue(notice.contains("已跳过自动整理"), notice)
        XCTAssertFalse(notice.contains("已完整"), "不能宣称完整")
        XCTAssertFalse(notice.contains("正文完整"), "不能宣称完整")
    }

    func testSummaryOnlyNoticeExplainsSummaryAndSkipsAutoOrganize() throws {
        let notice = try XCTUnwrap(
            ClipPreviewRules.qualityNotice(.summaryOnly, body: fixedSummaryBody)
        )
        XCTAssertTrue(notice.contains("网页摘要"), notice)
        XCTAssertTrue(notice.contains("不是文章正文"), notice)
        XCTAssertTrue(notice.contains("已跳过自动整理"), notice)
        XCTAssertFalse(notice.contains("已完整"), "不能宣称完整")
        XCTAssertFalse(notice.contains("正文完整"), "不能宣称完整")
    }

    func testOnlyTruncationAndSummaryOnlyBlockAutoOrganize() {
        XCTAssertTrue(ClipPreviewRules.allowsAutoOrganize(.normal))
        XCTAssertTrue(ClipPreviewRules.allowsAutoOrganize(.verifiedShort))
        XCTAssertFalse(ClipPreviewRules.allowsAutoOrganize(.suspectedTruncation))
        XCTAssertFalse(ClipPreviewRules.allowsAutoOrganize(.summaryOnly))
    }

    func testShortBodyWarningOnlyForNormalQuality() {
        XCTAssertTrue(
            ClipPreviewRules.showsShortBodyWarning(.normal),
            "普通页面仍保留原来的短正文提示"
        )
        XCTAssertFalse(
            ClipPreviewRules.showsShortBodyWarning(.verifiedShort),
            "已验证短帖不再叠加登录墙警告"
        )
        XCTAssertFalse(
            ClipPreviewRules.showsShortBodyWarning(.suspectedTruncation),
            "截断已有专门提示，不重复报登录墙"
        )
        XCTAssertFalse(
            ClipPreviewRules.showsShortBodyWarning(.summaryOnly),
            "仅摘要已有专门提示，不重复报登录墙"
        )
    }

    // MARK: - 统计、折叠与长文

    func testStatsCountTrimmedCharactersAndNonEmptyParagraphs() {
        let padded = "  \(fixedLongBody)\n\n  "
        let stats = ClipPreviewRules.stats(padded)
        XCTAssertEqual(stats.paragraphs, 18)
        XCTAssertEqual(stats.characters, fixedLongBody.count)
        XCTAssertEqual(stats.label, "\(fixedLongBody.count) 字 · 18 段")
    }

    func testCollapsedPreviewIsShortButExpandedPreviewKeepsFixedBody() {
        let collapsed = ClipPreviewRules.previewText(fixedLongBody, isExpanded: false)
        let expanded = ClipPreviewRules.previewText(fixedLongBody, isExpanded: true)
        XCTAssertLessThan(collapsed.count, fixedLongBody.count, "折叠态只显示开头一截")
        XCTAssertTrue(collapsed.hasSuffix("…"))
        XCTAssertEqual(expanded, fixedLongBody, "固定样本在展开态完整可见")
        XCTAssertFalse(ClipPreviewRules.isPreviewClipped(fixedLongBody, isExpanded: true))
    }

    func testLongBodyPreviewIsBoundedAndDoesNotClaimCompleteness() {
        let huge = String(repeating: "长", count: 25_000)
        let expanded = ClipPreviewRules.previewText(huge, isExpanded: true)
        XCTAssertEqual(expanded.count, ClipPreviewRules.expandedCharacterLimit + 1)
        XCTAssertTrue(expanded.hasSuffix("…"))
        XCTAssertTrue(ClipPreviewRules.isPreviewClipped(huge, isExpanded: true))
        XCTAssertFalse(
            ClipPreviewRules.isPreviewClipped(huge, isExpanded: false),
            "折叠态的省略是视觉折叠，不提示预览截断"
        )
        XCTAssertTrue(ClipPreviewRules.clippingNote.contains("保存不受影响"))
        XCTAssertFalse(ClipPreviewRules.clippingNote.contains("已完整"))
    }

    // MARK: - 取消、重开与旧任务作废

    func testIngestGateInvalidatesOldTaskOnRestartAndCancel() {
        var gate = ClipIngestGate()
        let first = gate.begin()
        XCTAssertTrue(gate.isCurrent(first))

        let second = gate.begin()
        XCTAssertFalse(gate.isCurrent(first), "开始新一次后，旧任务的结果不能再写界面")
        XCTAssertTrue(gate.isCurrent(second))

        gate.cancel()
        XCTAssertFalse(gate.isCurrent(second), "取消或关闭后，正在跑的那一次作废")
    }

    // MARK: - 网址失败后的粘贴补充路由

    func testManualPasteNeverCarriesURL() throws {
        var state = ClipSheetInputState()
        state.urlText = "  \(sampleURL)  "
        XCTAssertTrue(state.canIngest)

        state.selectPasteMode(true)
        XCTAssertTrue(state.isPasteMode)
        XCTAssertNil(state.supplementURL)
        XCTAssertFalse(state.isSupplementing)
        XCTAssertEqual(state.pastedDraftURL, "", "手动粘贴不串网址")

        state.pastedTitle = "手写标题"
        state.pastedBody = "与刚才网址无关的手动粘贴正文。"
        let draft = try ClipIngest.draft(
            fromText: state.pastedBody,
            title: state.pastedTitle,
            url: state.pastedDraftURL
        )
        XCTAssertEqual(draft.url, "")
        XCTAssertEqual(draft.title, "手写标题")
    }

    func testExplicitPasteSupplementKeepsOriginalURLAndUserInput() throws {
        var state = ClipSheetInputState()
        state.urlText = "  \(sampleURL)  "
        state.pastedTitle = "此前填的标题"
        state.pastedBody = "此前粘贴的正文"

        XCTAssertTrue(state.beginPasteSupplement())
        XCTAssertTrue(state.isPasteMode)
        XCTAssertTrue(state.isSupplementing)
        XCTAssertEqual(state.pastedDraftURL, sampleURL, "显式补充保留去掉首尾空白的原网址")
        XCTAssertEqual(state.urlText, "  \(sampleURL)  ", "不改写用户输入的原始字串")
        XCTAssertEqual(state.pastedTitle, "此前填的标题", "切换时不丢标题")
        XCTAssertEqual(state.pastedBody, "此前粘贴的正文", "切换时不丢正文")

        let draft = try ClipIngest.draft(
            fromText: state.pastedBody,
            title: state.pastedTitle,
            url: state.pastedDraftURL
        )
        XCTAssertEqual(draft.url, sampleURL, "补充正文仍落在这个网址下")
        XCTAssertEqual(draft.body, "此前粘贴的正文")
    }

    func testManualModeSwitchClearsSupplementButKeepsTypedContent() {
        var state = ClipSheetInputState()
        state.urlText = sampleURL
        XCTAssertTrue(state.beginPasteSupplement())
        state.pastedTitle = "补充标题"
        state.pastedBody = "补充正文"

        state.selectPasteMode(false)
        XCTAssertFalse(state.isPasteMode)
        XCTAssertNil(state.supplementURL)
        XCTAssertEqual(state.urlText, sampleURL, "返回网址重试仍保留原网址")
        XCTAssertEqual(state.pastedTitle, "补充标题")
        XCTAssertEqual(state.pastedBody, "补充正文")

        state.selectPasteMode(true)
        XCTAssertTrue(state.isPasteMode)
        XCTAssertNil(state.supplementURL, "再次手动切入粘贴不能复活旧网址关联")
        XCTAssertEqual(state.pastedDraftURL, "")
        XCTAssertEqual(state.pastedBody, "补充正文", "手动切换不丢已经输入的内容")
    }

    func testDetachSupplementKeepsPastedContentAndClearsURL() {
        var state = ClipSheetInputState()
        state.urlText = sampleURL
        XCTAssertTrue(state.beginPasteSupplement())
        state.pastedBody = "已经粘好的正文"

        state.detachSupplementURL()
        XCTAssertTrue(state.isPasteMode)
        XCTAssertFalse(state.isSupplementing)
        XCTAssertNil(state.supplementURL)
        XCTAssertEqual(state.pastedDraftURL, "")
        XCTAssertEqual(state.pastedBody, "已经粘好的正文")
        XCTAssertEqual(state.urlText, sampleURL)
    }

    func testInvalidURLCannotEnterSupplementMode() {
        var state = ClipSheetInputState()
        state.urlText = "不是网址"
        state.pastedBody = "已有正文"

        XCTAssertFalse(state.beginPasteSupplement())
        XCTAssertFalse(state.isPasteMode)
        XCTAssertNil(state.supplementURL)
        XCTAssertEqual(state.pastedBody, "已有正文")
        XCTAssertFalse(state.canIngest)
    }

    func testCanIngestRequiresURLOrNonBlankPaste() {
        var state = ClipSheetInputState()
        XCTAssertFalse(state.canIngest)

        state.urlText = "ftp://example.com/a"
        XCTAssertFalse(state.canIngest)
        state.urlText = sampleURL
        XCTAssertTrue(state.canIngest)

        state.selectPasteMode(true)
        XCTAssertFalse(state.canIngest, "空白粘贴不能开始")
        state.pastedBody = " \n\t "
        XCTAssertFalse(state.canIngest)
        state.pastedBody = "有内容"
        XCTAssertTrue(state.canIngest)
    }

    func testReturningToURLRetryKeepsUserInput() {
        var state = ClipSheetInputState()
        state.urlText = sampleURL
        XCTAssertTrue(state.beginPasteSupplement())
        state.pastedTitle = "标题"
        state.pastedBody = "正文"

        state.selectPasteMode(false)
        XCTAssertTrue(state.canIngest, "原网址仍可直接重试")
        XCTAssertEqual(state.urlText, sampleURL)
        XCTAssertEqual(state.pastedTitle, "标题")
        XCTAssertEqual(state.pastedBody, "正文")
    }
}
