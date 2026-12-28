import XCTest
@testable import Silvics

/// 精修稿右栏（issue #100）的三条显示规则：连接片段的去噪、侧栏范围计数、大纲跳转参数。
///
/// 这些是面板里唯一能拿数据直接验的部分（视图本身要真窗口，见验收报告）。片段用例按
/// 「原文里有什么语法」逐条写：`[[ ]]`、`#标签`、标题、列表、待办、强调、行内代码、链接。
final class RefinedPanelFormatTests: XCTestCase {

    // MARK: - 连接片段

    func testSnippetStripsWikiBracketsAndKeepsTarget() {
        XCTAssertEqual(RefinedPanelFormat.snippet("整理时回看[[写作清单]]就知道"), "整理时回看写作清单就知道")
    }

    func testSnippetKeepsDisplayNameAndAnchor() {
        XCTAssertEqual(RefinedPanelFormat.snippet("见[[写作清单|清单]]"), "见清单")
        XCTAssertEqual(
            RefinedPanelFormat.snippet("见[[写作清单#检查]]"),
            "见写作清单 › 检查",
            "锚点要留着：只认标题会看丢指的是哪一段"
        )
    }

    func testSnippetDropsTagsButKeepsSentence() {
        XCTAssertEqual(
            RefinedPanelFormat.snippet("整理旧笔记时回看[[能被引用的笔记标题会说清一个判断]]。#写作方法"),
            "整理旧笔记时回看能被引用的笔记标题会说清一个判断。"
        )
        XCTAssertEqual(RefinedPanelFormat.snippet("#写作方法"), "", "只剩标签时片段为空，调用方不画这一段")
    }

    func testSnippetFoldsBlockMarkersAndEmphasis() {
        let raw = "## 先说结论，再补条件\n> 引用一句\n- 第一点 **重要**\n- [ ] 待办 `code`"
        XCTAssertEqual(
            RefinedPanelFormat.snippet(raw),
            "先说结论，再补条件 引用一句 第一点 重要 待办 code"
        )
    }

    func testSnippetFoldsOrderedListAndLinkSyntax() {
        XCTAssertEqual(RefinedPanelFormat.snippet("1. 第一步 [说明](https://example.com)"), "第一步 说明")
        XCTAssertEqual(RefinedPanelFormat.snippet("![配图](a.png)"), "配图")
    }

    func testSnippetDropsHalfBracketsWhenFragmentStartsInsideALink() {
        XCTAssertEqual(
            RefinedPanelFormat.snippet("…前面说过 [[写作"),
            "…前面说过 写作",
            "`contextSnippet` 会把引用从中间截断，剩下半截方括号只是噪声"
        )
    }

    func testSnippetCollapsesWhitespace() {
        XCTAssertEqual(RefinedPanelFormat.snippet("  两行\n\t之间  多个空格  "), "两行 之间 多个空格")
    }

    // MARK: - 悬空引用

    /// 造一条出链。`from` 是本笔记，`to` 为 nil 表示没解析出来。
    private func link(_ target: String, from: String = "d109", resolved: Bool) -> NoteLink {
        NoteLink(
            id: nil,
            fromId: from,
            toId: resolved ? "target-\(target)" : nil,
            rawTarget: target,
            displayText: target,
            anchor: nil,
            location: 0,
            length: 0,
            status: resolved ? .resolved : .dangling
        )
    }

    func testDanglingLinksListsUnresolvedTargetsOnly() {
        let outgoing = [
            link("已有的笔记", resolved: true),
            link("还没建出来的概念", resolved: false),
            link("另一个没建出来的", resolved: false),
        ]
        XCTAssertEqual(
            RefinedPanelFormat.danglingLinks(in: outgoing).map(\.rawTarget),
            ["还没建出来的概念", "另一个没建出来的"],
            "解析过的不进悬空分组，未解析的按正文顺序留下"
        )
    }

    func testDanglingLinksEmptyWhenEveryLinkResolved() {
        let outgoing = [link("已有的笔记", resolved: true), link("别名也能接上", resolved: true)]
        XCTAssertEqual(RefinedPanelFormat.danglingLinks(in: outgoing), [], "全解析时悬空分组整段不渲染")
    }

    /// 「悬空引用」只属于当前笔记：整库还有别的悬空引用时，本笔记一条都不该显示。
    /// 函数只接这一条的 `outgoing`，不接整库列表，所以别的笔记那几条根本进不来。
    func testDanglingLinksIgnoreOtherNotesDangling() {
        let otherNotes = [link("别的笔记的悬空引用", from: "d101", resolved: false)]
        let thisNote = [link("这一条已经解析了", resolved: true)]

        XCTAssertEqual(RefinedPanelFormat.danglingLinks(in: thisNote), [])
        XCTAssertTrue(
            otherNotes.contains { $0.status == .dangling },
            "前提：整库里确实还有别的悬空引用，空结果不是因为库里没有"
        )
    }

    func testDanglingLinksEmptyForNoOutgoing() {
        XCTAssertEqual(RefinedPanelFormat.danglingLinks(in: []), [])
    }

    func testDanglingLinksListEachTargetOnce() {
        let outgoing = [
            link("还没建出来的概念", resolved: false),
            link("已有的笔记", resolved: true),
            link("还没建出来的概念", resolved: false),
        ]
        XCTAssertEqual(
            RefinedPanelFormat.danglingLinks(in: outgoing).count,
            1,
            "同一个标题在正文里引用好几回，也只列一行"
        )
    }

    // MARK: - 侧栏范围计数

    func testScopeCountShowsHitsWhileSearching() {
        XCTAssertEqual(RefinedPanelFormat.scopeCount(scopeTotal: 9, searchHits: 2, isSearching: true).text, "2 条命中")
        XCTAssertEqual(RefinedPanelFormat.scopeCount(scopeTotal: 9, searchHits: 0, isSearching: true).text, "0 条命中")
    }

    func testScopeCountShowsScopeTotalWhenNotSearching() {
        XCTAssertEqual(RefinedPanelFormat.scopeCount(scopeTotal: 9, searchHits: 2, isSearching: false).text, "9 篇")
        XCTAssertEqual(RefinedPanelFormat.scopeCount(scopeTotal: 0, searchHits: 0, isSearching: false).text, "0 篇")
    }

    /// 屏幕上那一格会截断长标签；悬停与旁白读这一句，用全名。
    func testScopeDescriptionCarriesFullTitleAndCount() {
        let long = "一个很长很长、在侧栏那一行放不下的标签名字"
        let count = RefinedPanelFormat.scopeCount(scopeTotal: 12, searchHits: 0, isSearching: false)
        XCTAssertEqual(
            RefinedPanelFormat.scopeDescription(title: long, count: count),
            "筛选范围与标签（当前\(long)，12 篇）"
        )
    }

    // MARK: - 大纲跳转

    func testOutlineJumpCarriesSourceOffsetAndCaret() throws {
        let body = "开头\n\n## 先说结论\n正文\n\n## 整理旧笔记\n"
        let headings = EditorStylePlan.plan(for: body).spans.outline
        let second = try XCTUnwrap(headings.last)

        let jump = RefinedPanelFormat.outlineJump(to: second, in: body)

        XCTAssertEqual(jump.source, body, "带上点这一刻的正文：正文变了编辑器会自己丢掉这次跳转")
        XCTAssertEqual(jump.location, second.range.location)
        XCTAssertTrue(jump.movesCaret, "页签里点标题要落到那一段接着写，不只是滚动")
    }

    // MARK: - 页签映射

    func testPanelTabsCoverFourPagesInOrder() {
        XCTAssertEqual(RefinedPanelTab.allCases, [.links, .outline, .annotations, .ai])
        XCTAssertEqual(RefinedPanelTab.allCases.map(\.title), ["连接", "大纲", "批注", "AI"])
        XCTAssertEqual(RefinedPanelTab.allCases.map(\.panel), [.details, .outline, .annotations, .ai])
        XCTAssertEqual(RefinedPanelTab.annotations.symbolName, "text.bubble")
    }

    func testPanelTabMapsEveryPersistedTab() {
        for tab in RefinedPanelTab.allCases {
            XCTAssertEqual(RefinedPanelTab.tab(for: tab.panel), tab)
        }
        XCTAssertEqual(RefinedPanelTab.tab(for: .details), .links, "`details` 是旧名，界面上叫「连接」")
    }

    func testUnknownPersistedPanelTabFallsBackToDetails() {
        var settings = AISettings()
        settings.panelTab = "outline"
        XCTAssertEqual(settings.panel, .outline)
        settings.panelTab = "nonsense"
        XCTAssertEqual(settings.repaired().panel, .details)
    }

    // MARK: - 模块下的页签名（issue #108）

    /// 剪藏的第一个页签叫「资料」，其余模块仍叫「连接」；大纲与 AI 不变。
    /// 选中仍存 `AISettings.PanelTab.details`，两个窗口共用一份设置。
    func testPanelTitlesFollowModule() {
        XCTAssertEqual(RefinedPanelTab.links.title(for: .clips), "资料")
        XCTAssertEqual(RefinedPanelTab.links.title(for: .notes), "连接")
        XCTAssertEqual(RefinedPanelTab.links.title(for: .journal), "连接")
        XCTAssertEqual(RefinedPanelTab.links.title(for: .tasks), "连接")
        XCTAssertEqual(RefinedPanelTab.outline.title(for: .clips), "大纲")
        XCTAssertEqual(RefinedPanelTab.ai.title(for: .notes), "AI")
        XCTAssertEqual(RefinedPanelTab.links.symbolName(for: .clips), "info.circle")
    }

    // MARK: - 日记与剪藏的标题行（issue #108）

    func testJournalTitleFormatsDayForContentAndSidebar() {
        XCTAssertEqual(RefinedPanelFormat.journalTitle(day: "2026-12-10"), "2026 年 12 月 10 日")
        XCTAssertEqual(RefinedPanelFormat.journalSidebarTitle(day: "2026-12-10"), "12 月 10 日")
    }

    /// 日期读不出来（外部写坏的文件）时原样显示：不替用户改标题，也不编日期。
    func testJournalTitleKeepsUnparsableDay() {
        XCTAssertEqual(RefinedPanelFormat.journalTitle(day: "2026-12"), "2026-12")
        XCTAssertEqual(RefinedPanelFormat.journalSidebarTitle(day: "随手记"), "随手记")
        XCTAssertEqual(RefinedPanelFormat.journalSidebarTitle(day: "2026-13-01"), "2026-13-01")
    }

    func testJournalDetailOmitsZeroOpenTodos() {
        XCTAssertEqual(
            RefinedPanelFormat.journalDetail(weekday: "周四", openTodoCount: 2),
            "周四 · 2 项未完成"
        )
        XCTAssertEqual(RefinedPanelFormat.journalDetail(weekday: "周四", openTodoCount: 0), "周四")
    }

    func testClipSourceSkipsMissingParts() {
        XCTAssertEqual(
            RefinedPanelFormat.clipSource(site: "街道观察", author: "林青", published: "2026-12-08"),
            "街道观察 · 林青 · 2026-12-08"
        )
        XCTAssertEqual(RefinedPanelFormat.clipSource(site: "街道观察", author: "", published: ""), "街道观察")
        XCTAssertEqual(RefinedPanelFormat.clipSource(site: "", author: "", published: ""), "")
    }
}
