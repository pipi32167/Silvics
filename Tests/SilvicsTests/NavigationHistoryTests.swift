import XCTest
@testable import Silvics

/// 访问历史的纯状态（issue #71 第 4 项）。
///
/// 语义与浏览器一致：`entries[index]` 是当前这一篇，`index` 之前是后退栈，之后是前进栈。
/// 这组用例守住六件事：记录、同笔记不重复、截断前进栈、上限 50、出界、当前位置。
final class NavigationHistoryTests: XCTestCase {

    private func entry(_ id: String, _ y: CGFloat = 0, _ caret: Int = 0) -> NavigationEntry {
        NavigationEntry(noteID: id, scrollY: y, caret: caret)
    }

    // MARK: - 空历史

    func testEmptyHistoryHasNoCurrentAndCannotMove() {
        let history = NavigationHistory()
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertNil(history.current)
        XCTAssertFalse(history.canGoBack)
        XCTAssertFalse(history.canGoForward)
    }

    func testGoBackAndForwardOnEmptyHistoryReturnNil() {
        var history = NavigationHistory()
        XCTAssertNil(history.goBack())
        XCTAssertNil(history.goForward())
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertNil(history.current)
    }

    // MARK: - 记录

    func testRecordBecomesCurrent() {
        var history = NavigationHistory()
        history.record(entry("A"))
        XCTAssertEqual(history.current?.noteID, "A")
        XCTAssertFalse(history.canGoBack, "第一页没有可后退的地方")
        XCTAssertFalse(history.canGoForward)
    }

    func testRecordKeepsPosition() {
        var history = NavigationHistory()
        history.record(entry("A", 120, 33))
        XCTAssertEqual(history.current?.scrollY, 120)
        XCTAssertEqual(history.current?.caret, 33)
    }

    func testRecordSameNoteDoesNotDuplicate() {
        var history = NavigationHistory()
        history.record(entry("A"))
        history.record(entry("A", 99, 12))
        XCTAssertEqual(history.entries.count, 1, "同一篇重复记录没有意义")
        XCTAssertEqual(history.entries.first?.scrollY, 0, "位置由 updateCurrent 跟，不由重复记录覆盖")
    }

    // MARK: - 后退 / 前进

    func testBackAndForwardWalkTheChain() {
        var history = NavigationHistory()
        history.record(entry("A"))
        history.record(entry("B"))
        history.record(entry("C"))
        XCTAssertEqual(history.current?.noteID, "C")
        XCTAssertTrue(history.canGoBack)
        XCTAssertFalse(history.canGoForward)

        XCTAssertEqual(history.goBack()?.noteID, "B")
        XCTAssertEqual(history.current?.noteID, "B")
        XCTAssertTrue(history.canGoBack)
        XCTAssertTrue(history.canGoForward)

        XCTAssertEqual(history.goBack()?.noteID, "A")
        XCTAssertFalse(history.canGoBack, "到最早一篇就不能再后退")

        XCTAssertEqual(history.goForward()?.noteID, "B")
        XCTAssertEqual(history.current?.noteID, "B")
    }

    func testGoBackOutOfBoundsKeepsState() {
        var history = NavigationHistory()
        history.record(entry("A"))
        let before = history
        XCTAssertNil(history.goBack())
        XCTAssertEqual(history, before, "出界不能动状态")
    }

    func testGoForwardOutOfBoundsKeepsState() {
        var history = NavigationHistory()
        history.record(entry("A"))
        history.record(entry("B"))
        _ = history.goBack()
        XCTAssertEqual(history.goForward()?.noteID, "B")
        let before = history
        XCTAssertNil(history.goForward(), "已到最新一条，不能再前进")
        XCTAssertEqual(history, before, "出界不能动状态")
    }

    // MARK: - 截断前进栈

    func testRecordAfterGoBackTruncatesForwardStack() {
        var history = NavigationHistory()
        history.record(entry("A"))
        history.record(entry("B"))
        history.record(entry("C"))
        _ = history.goBack()
        _ = history.goBack()
        XCTAssertEqual(history.current?.noteID, "A")
        XCTAssertTrue(history.canGoForward)

        history.record(entry("D"))
        XCTAssertEqual(history.entries.map(\.noteID), ["A", "D"], "前进栈要截断")
        XCTAssertEqual(history.current?.noteID, "D")
        XCTAssertFalse(history.canGoForward)
        XCTAssertTrue(history.canGoBack)
    }

    // MARK: - 上限

    func testLimitDropsOldestEntries() {
        var history = NavigationHistory()
        let total = NavigationHistory.limit + 10
        for i in 0..<total {
            history.record(entry("n\(i)"))
        }
        XCTAssertEqual(history.entries.count, NavigationHistory.limit)
        XCTAssertEqual(history.current?.noteID, "n\(total - 1)")
        XCTAssertEqual(history.entries.first?.noteID, "n10", "丢的是最老的那些")

        // index 跟着调整：从最后一篇一路后退，正好退 `limit - 1` 次到最老的一篇。
        var backs = 0
        while history.canGoBack {
            _ = history.goBack()
            backs += 1
        }
        XCTAssertEqual(backs, NavigationHistory.limit - 1)
        XCTAssertEqual(history.current?.noteID, "n10")
    }

    // MARK: - 清掉去不了的条目

    func testPruneDropsGoneEntriesAndKeepsIndexOnCurrent() {
        var history = NavigationHistory()
        history.record(entry("A"))
        history.record(entry("B"))
        history.record(entry("C"))
        history.prune { $0 == "B" }
        XCTAssertEqual(history.entries.map(\.noteID), ["A", "C"])
        XCTAssertEqual(history.current?.noteID, "C", "index 要跟着落到当前条目上")
        XCTAssertEqual(history.goBack()?.noteID, "A", "删掉的那条不再占位")
    }

    func testPruneEverythingLeavesEmptyHistory() {
        var history = NavigationHistory()
        history.record(entry("A"))
        history.record(entry("B"))
        history.prune { _ in true }
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertNil(history.current)
        XCTAssertFalse(history.canGoBack)
        XCTAssertFalse(history.canGoForward)
        XCTAssertNil(history.goBack())
    }

    func testPruneWithoutGoneEntriesChangesNothing() {
        var history = NavigationHistory()
        history.record(entry("A"))
        history.record(entry("B"))
        var probe = history
        _ = probe.goBack()
        history.prune { _ in false }
        XCTAssertEqual(history.entries.map(\.noteID), ["A", "B"])
        XCTAssertEqual(history.current?.noteID, "B")
        XCTAssertEqual(probe.current?.noteID, "A")
    }

    // MARK: - 位置

    func testUpdateCurrentOnlyTouchesCurrentEntry() {
        var history = NavigationHistory()
        history.record(entry("A", 10, 1))
        history.record(entry("B", 20, 2))
        history.updateCurrent(scrollY: 480, caret: 57)
        XCTAssertEqual(history.entries[0].scrollY, 10, "非当前条目不动")
        XCTAssertEqual(history.entries[0].caret, 1)
        XCTAssertEqual(history.current?.scrollY, 480)
        XCTAssertEqual(history.current?.caret, 57)

        _ = history.goBack()
        XCTAssertEqual(history.current?.scrollY, 10, "退回去还是离开时记下的位置")
    }

    func testUpdateCurrentOnEmptyHistoryDoesNothing() {
        var history = NavigationHistory()
        history.updateCurrent(scrollY: 100, caret: 5)
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertNil(history.current)
    }
}
