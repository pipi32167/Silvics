import Foundation

/// 当前这一轮的工具调用步骤挂在哪条提问后面（issue #102 第 2 项）。
///
/// 面板顺序要「提问 → 工具调用 → 回答」，所以工具卡片不能当成会话末尾的一条。
/// 锚点是提问消息的 id，只做内存关联：会话文件格式、同步与历史消息都不变。
/// 新一轮开始时清空并换锚点；`onStep` 回调带着发起它的轮次标识，上一轮迟到的
/// 步骤（已取消、已换新一轮）对不上就丢掉，不会接到别的问题或回答下面。
struct AIToolStepsRound {
    /// 本轮提问的消息 id。为空时不显示：新提问要写进会话后才知道自己的 id。
    private(set) var anchorID: String?
    private(set) var steps: [AgentToolResult] = []
    /// 本轮标识。只用于认出迟到的回调，不显示也不落盘。
    private(set) var id = UUID()

    init() {}

    /// 取证用：直接摆一轮已经跑完的步骤。
    init(anchorID: String, steps: [AgentToolResult]) {
        self.anchorID = anchorID
        self.steps = steps
    }

    /// 开新一轮。`anchorID` 只在重试时给：没有新提问，步骤仍挂在原来那条后面。
    mutating func begin(anchorID: String? = nil) {
        id = UUID()
        self.anchorID = anchorID
        steps = []
    }

    /// 提问写进会话后补锚点。轮次已经换了就不认。
    mutating func anchor(_ messageID: String, round: UUID) {
        guard round == id else { return }
        anchorID = messageID
    }

    /// 收一步工具结果。轮次对不上就丢掉。
    @discardableResult
    mutating func append(_ step: AgentToolResult, round: UUID) -> Bool {
        guard round == id else { return false }
        steps.append(step)
        return true
    }

    /// 这条消息后面要显示的工具卡片。锚点对不上（换过会话、换过轮次）就是空的。
    func steps(after messageID: String) -> [AgentToolResult] {
        anchorID == messageID ? steps : []
    }
}
