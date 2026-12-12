import XCTest
@testable import Silvics

/// issue #102 第 2 项：工具调用卡片挂在提问后面，而不是会话末尾。
///
/// 面板上的顺序靠 `AIToolStepsRound` 的锚点定，这里覆盖四种会把卡片挂错地方的情形：
/// 新一轮开始、重试（没有新提问）、取消后迟到的回调、切到别的会话。
final class Issue102ToolStepsOrderTests: XCTestCase {

    private func step(_ id: String) -> AgentToolResult {
        AgentToolResult(toolCallID: id, name: AgentToolName.searchNotes, content: "命中 1 篇")
    }

    /// 提问 → 工具调用 → 回答：卡片只在锚点那条提问后面，回答后面不再接一份。
    func testStepsFollowTheirQuestionOnly() {
        var round = AIToolStepsRound()
        round.begin()
        let id = round.id
        round.anchor("q1", round: id)
        round.append(step("c1"), round: id)

        XCTAssertEqual(round.steps(after: "q1").map(\.toolCallID), ["c1"])
        XCTAssertTrue(round.steps(after: "a1").isEmpty, "回答后面不能重复显示工具卡片")
        XCTAssertTrue(round.steps(after: "q0").isEmpty, "上一轮的提问后面不能挂这一轮的卡片")
    }

    /// 抓红用的旧实现：`aiToolSteps` 与会话无关，换到别的会话后卡片还留在会话末尾。
    func testStepsDoNotFollowAnotherSessionQuestion() {
        var round = AIToolStepsRound()
        round.begin()
        let id = round.id
        round.append(step("c1"), round: id)

        XCTAssertTrue(round.steps(after: "other-note-question").isEmpty,
                      "锚点还没补上（或属于别的会话）时卡片不显示")
    }

    /// 新一轮开始就换锚点并清空：上一轮的「搜了 3 次」不能接着挂在新闻题下面。
    func testNewRoundClearsPreviousStepsAndAnchor() {
        var round = AIToolStepsRound()
        round.begin()
        let first = round.id
        round.anchor("q1", round: first)
        round.append(step("c1"), round: first)

        round.begin(anchorID: "q2")

        XCTAssertEqual(round.anchorID, "q2")
        XCTAssertTrue(round.steps.isEmpty)
        XCTAssertTrue(round.steps(after: "q1").isEmpty)
    }

    /// 重试不追加新的提问：步骤仍挂在原来那条提问后面。
    func testRetryKeepsOriginalQuestionAnchor() {
        var round = AIToolStepsRound()
        round.begin(anchorID: "q1")
        let id = round.id
        round.append(step("c1"), round: id)

        XCTAssertEqual(round.steps(after: "q1").map(\.toolCallID), ["c1"])
    }

    /// 取消后已经排到主线程的回调迟到一步：轮次对不上就丢，不能接到下一次回答上。
    func testLateStepFromCancelledRoundIsDropped() {
        var round = AIToolStepsRound()
        round.begin()
        let cancelled = round.id
        round.begin(anchorID: "q2")

        XCTAssertFalse(round.append(step("late"), round: cancelled))
        XCTAssertTrue(round.steps.isEmpty)
        XCTAssertTrue(round.steps(after: "q2").isEmpty)
    }

    /// 同理，上一轮迟到的那次「补锚点」也不能把卡片挂到新提问上。
    func testAnchorFromCancelledRoundIsIgnored() {
        var round = AIToolStepsRound()
        round.begin()
        let cancelled = round.id
        round.begin()

        round.anchor("stale-question", round: cancelled)

        XCTAssertNil(round.anchorID)
    }
}
