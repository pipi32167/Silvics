import Foundation

/// 多轮工具调用循环。
///
/// 模型调用由外面注入（`call`），工具表也是注入的（`toolbox`），所以单测能零网络跑
/// 多轮 tool call、工具报错、步数上限与取消。循环本身不做 IO。
struct AgentLoop {

    /// 一次模型调用。参数是本轮到目前的完整对话与可用工具，返回模型的下一轮回复。
    typealias LLMCaller = (_ messages: [AgentChatMessage], _ tools: [AgentToolDefinition]) async -> Result<AgentTurnResponse, LLMError>

    /// 跑完一轮的结果。
    struct Outcome: Equatable {
        /// 完整对话（含新追加的 assistant / tool 消息）。调用方拿它续聊。
        var messages: [AgentChatMessage]
        /// 最终给用户看的正文。
        var content: String
        /// 这一轮实际执行的工具调用。
        var steps: [AgentToolResult]
        /// 到了步数上限被强制收尾：`content` 是总结而不是正常回答。
        var truncated: Bool
    }

    /// 开局对话（含 system）。
    var messages: [AgentChatMessage]
    var toolbox: AgentToolbox
    /// 最多几轮「模型 → 工具」。用完之后强制让模型收尾。
    var maxSteps: Int
    /// 每执行完一个工具调一次，供界面展示「正在用哪个工具、结果如何」。
    var onStep: ((AgentToolResult) -> Void)?
    var call: LLMCaller

    static let defaultMaxSteps = 6
    /// 步数用完后追加的一条指令。此时不再提供工具，模型只能总结。
    static let summaryPrompt = "工具调用次数已到上限。请直接根据上面已有的工具结果给出结论，不要再调用工具。"
    static let cancelledMessage = "已取消"

    init(
        messages: [AgentChatMessage],
        toolbox: AgentToolbox,
        maxSteps: Int = AgentLoop.defaultMaxSteps,
        onStep: ((AgentToolResult) -> Void)? = nil,
        call: @escaping LLMCaller
    ) {
        self.messages = messages
        self.toolbox = toolbox
        self.maxSteps = maxSteps
        self.onStep = onStep
        self.call = call
    }

    func run() async -> Result<Outcome, LLMError> {
        var messages = self.messages
        var steps: [AgentToolResult] = []

        for _ in 0..<Swift.max(maxSteps, 1) {
            if Task.isCancelled { return .failure(LLMError(message: Self.cancelledMessage)) }

            let turn: AgentTurnResponse
            switch await call(messages, toolbox.definitions) {
            case .success(let value): turn = value
            case .failure(let error): return .failure(error)
            }

            // 模型刚回来也可能已经被取消（用户在这期间点了停）。
            if Task.isCancelled { return .failure(LLMError(message: Self.cancelledMessage)) }

            messages.append(.assistant(turn.content, toolCalls: turn.toolCalls))
            guard !turn.toolCalls.isEmpty else {
                return .success(Outcome(
                    messages: messages, content: turn.content, steps: steps, truncated: false
                ))
            }

            for toolCall in turn.toolCalls {
                if Task.isCancelled { return .failure(LLMError(message: Self.cancelledMessage)) }
                let result = await execute(toolCall)
                messages.append(.tool(
                    toolCallID: result.toolCallID, name: result.name, content: result.content
                ))
                steps.append(result)
                onStep?(result)
            }
        }

        return await wrapUp(messages: messages, steps: steps)
    }

    /// 步数用完：收一次尾，不再给工具。
    ///
    /// 收尾调用失败时退回最后一条非空 assistant 正文，而不是把整轮判失败：
    /// 用户已经等了这么久，有一句话总比一个错误好。
    private func wrapUp(
        messages: [AgentChatMessage],
        steps: [AgentToolResult]
    ) async -> Result<Outcome, LLMError> {
        if Task.isCancelled { return .failure(LLMError(message: Self.cancelledMessage)) }

        var messages = messages
        messages.append(.user(Self.summaryPrompt))
        let lastText = messages.last { $0.role == .assistant && !$0.content.isEmpty }?.content ?? ""

        switch await call(messages, []) {
        case .success(let turn):
            if !turn.content.isEmpty { messages.append(.assistant(turn.content)) }
            let content = turn.content.isEmpty ? lastText : turn.content
            guard !content.isEmpty else {
                return .failure(LLMError(message: "工具调用次数已到上限，模型没有给出结论"))
            }
            return .success(Outcome(messages: messages, content: content, steps: steps, truncated: true))

        case .failure:
            guard !lastText.isEmpty else {
                return .failure(LLMError(message: "工具调用次数已到上限，模型没有给出结论"))
            }
            return .success(Outcome(messages: messages, content: lastText, steps: steps, truncated: true))
        }
    }

    /// 执行一次工具调用。抓到的异常变成错误文本回传模型：工具坏一次不该中断整轮。
    private func execute(_ toolCall: AgentToolCall) async -> AgentToolResult {
        do {
            return try await toolbox.run(toolCall)
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            return AgentToolResult(
                toolCallID: toolCall.id,
                name: toolCall.name,
                content: "工具执行失败：\(message)",
                isError: true
            )
        }
    }
}
