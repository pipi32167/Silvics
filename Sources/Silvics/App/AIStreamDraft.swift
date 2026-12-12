import Foundation

/// 一轮请求正在流出来的草稿（issue #102 第 3 条）。
///
/// 草稿带发起它的会话 id 与轮次，两个守卫都在 `apply` 里：
/// - 会话 id 不同就不显示（切到别的笔记时，别的笔记看不到这篇的半截回答）；
/// - 轮次不同就丢弃（停止后再发、上一轮迟到的增量，都不能改到新一轮的文字）。
///
/// 草稿永远不落盘：只有成功收尾的那一份正文由 `AppState.finishAIRequest` 写进会话，
/// 所以「一次成功只保存一次」靠的是这条线，而不是靠调用顺序。
struct AIStreamDraft: Equatable {

    /// 发起这一轮的会话（笔记 id 或 `AIConversation.globalID`）。
    let sessionID: String
    /// 与 `AIToolStepsRound.id` 对齐的轮次标识。
    let round: UUID
    /// 已经流出来的正文。
    private(set) var text = ""
    /// 正文每变一次就 +1。气泡是只读编辑器，外部改写要按版本号触达（`NoteEditorView.textRevision`）。
    private(set) var revision = 0

    init(sessionID: String, round: UUID = UUID()) {
        self.sessionID = sessionID
        self.round = round
    }

    /// 取证用：直接摆一份已经流到一半的草稿。
    init(sessionID: String, round: UUID = UUID(), text: String) {
        self.sessionID = sessionID
        self.round = round
        self.text = text
    }

    /// 收一个增量。轮次对不上就丢掉，返回 false。
    @discardableResult
    mutating func apply(_ event: ChatStreamEvent, round: UUID) -> Bool {
        guard round == self.round else { return false }
        switch event {
        case .text(let piece):
            guard !piece.isEmpty else { return false }
            text += piece
        case .toolCallDetected:
            // 工具调用一旦确定，前面流出来的正文只是预告（「我先查一下笔记」），
            // 撤掉它，等工具跑完再流最终回答。
            text = ""
        }
        revision += 1
        return true
    }
}
