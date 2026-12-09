import SwiftUI

/// AI 提问设置。全部即时生效，没有保存按钮。
struct AISettingsPane: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("系统提示词")
                    TextEditor(text: binding(\.systemPrompt))
                        .font(.system(size: 12))
                        .frame(minHeight: 96)
                        .padding(4)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.primary.opacity(0.04))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                        )
                        .accessibilityIdentifier("ai-system-prompt")
                    Text("每次请求都带上。正文与网页内容会附在后面，并标明是不可信数据。")
                        .font(FormTypography.detail)
                        .foregroundStyle(Tokens.ink2)
                }
            } header: {
                Text("提示词")
            }

            Section {
                ForEach($app.aiSettings.prompts) { $template in
                    promptRow($template)
                }
                HStack(spacing: 10) {
                    Button("新增提示词") { addPrompt() }
                    Button("恢复默认提示词") { app.resetAIPrompts() }
                    Spacer()
                }
                .font(.system(size: 12))
            } header: {
                Text("常用提示词")
            } footer: {
                Text("内置 4 条可改正文，不能删除。恢复默认只还原内置项，自定义项会清空。")
                    .font(FormTypography.detail)
                    .foregroundStyle(Tokens.ink2)
            }

            Section {
                Picker("正文上限", selection: binding(\.bodyLimit)) {
                    ForEach(AISettings.allowedBodyLimits, id: \.self) { limit in
                        Text(limit == 0 ? "不带正文" : "\(limit) 字").tag(limit)
                    }
                }
                .pickerStyle(.menu)

                Picker("历史轮数", selection: binding(\.historyRounds)) {
                    ForEach(AISettings.allowedHistoryRounds, id: \.self) { rounds in
                        Text("\(rounds) 轮").tag(rounds)
                    }
                }
                .pickerStyle(.menu)
            } header: {
                Text("上下文")
            } footer: {
                Text("超限时先丢最早的历史，再截正文。引用与当前正文不会被丢掉。一轮等于一问一答。")
                    .font(FormTypography.detail)
                    .foregroundStyle(Tokens.ink2)
            }

            Section {
                LabeledContent("会话存储") {
                    Text("vault/ai/<笔记 id>.jsonl").foregroundStyle(.secondary)
                }
                LabeledContent("单个会话上限") {
                    Text("\(AISettings.maxMessages) 条 / \(AISettings.maxFileBytes / 1024) KB")
                        .foregroundStyle(.secondary)
                }
                Text("会话跟着 vault 同步。vault 推到公开仓库时，提问与回答也会一起公开。")
                    .font(FormTypography.detail)
                    .foregroundStyle(Tokens.ink2)
            } header: {
                Text("同步")
            }

            Section {
                Toggle("启用工具检索", isOn: binding(\.agentEnabled))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .accessibilityIdentifier("agent-enabled-toggle")
                Toggle("对话后自动更新记忆与技能", isOn: binding(\.agentAutoReview))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(!app.aiSettings.agentEnabled)
                    .accessibilityIdentifier("agent-auto-review-toggle")
            } header: {
                Text("Agent 能力")
            } footer: {
                Text("""
                工具检索让模型自己搜笔记、读历史对话、翻技能库，可以连着调几轮。
                只读笔记，从不改写正文。关掉就退回纯问答：只带系统提示词与当前正文。
                自动更新只在对话成功后跑，写入的是长期记忆与技能库。
                """)
                    .font(FormTypography.detail)
                    .foregroundStyle(Tokens.ink2)
            }

            Section {
                VStack(alignment: .leading, spacing: 6) {
                    TextEditor(text: $app.agentMemoryText)
                        .font(.system(size: 12))
                        .frame(minHeight: 120)
                        .padding(4)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.primary.opacity(0.04))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                        )
                        .accessibilityLabel("长期记忆")
                        .accessibilityIdentifier("agent-memory-editor")
                    HStack(spacing: 10) {
                        Text("\(memoryLength) / \(AgentKnowledgeStore.memoryLimit) 字")
                            .font(FormTypography.detail)
                            .foregroundStyle(memoryLength > AgentKnowledgeStore.memoryLimit ? .red : Tokens.ink2)
                        Spacer()
                        Button("刷新") { app.reloadAgentKnowledge() }
                            .help("从 agent/memory.md 重新读一遍")
                        Button("保存记忆") { app.saveAgentMemory(app.agentMemoryText) }
                            .disabled(memoryLength > AgentKnowledgeStore.memoryLimit)
                            .accessibilityIdentifier("agent-memory-save")
                    }
                    .font(.system(size: 12))
                }
            } header: {
                Text("长期记忆")
            } footer: {
                Text("存于 vault/agent/memory.md，跟着 vault 同步。整篇覆盖，上限 \(AgentKnowledgeStore.memoryLimit) 字；超限拒绝保存，不静默截断。")
                    .font(FormTypography.detail)
                    .foregroundStyle(Tokens.ink2)
            }

            Section {
                if app.agentSkills.isEmpty {
                    Text("还没有技能。自动复盘总结出可复用的做法时会写到这里。")
                        .font(FormTypography.detail)
                        .foregroundStyle(Tokens.ink2)
                } else {
                    ForEach(app.agentSkills) { skill in
                        skillRow(skill)
                    }
                }
            } header: {
                Text("技能库")
            } footer: {
                Text("存于 vault/agent/skills/<slug>.md。禁用的技能不进提示词，文件保留；删除后能从下面的变更记录撤销。")
                    .font(FormTypography.detail)
                    .foregroundStyle(Tokens.ink2)
            }

            Section {
                if app.agentChanges.isEmpty {
                    Text("还没有变更记录。")
                        .font(FormTypography.detail)
                        .foregroundStyle(Tokens.ink2)
                } else {
                    ForEach(app.agentChanges) { change in
                        changeRow(change)
                    }
                }
            } header: {
                Text("最近变更与撤销")
            } footer: {
                Text("每次写入记忆或技能都留一份快照。撤销把那一个文件改回变更之前的样子，记录本身保留。")
                    .font(FormTypography.detail)
                    .foregroundStyle(Tokens.ink2)
            }

            Section {
                HStack {
                    Button("恢复默认") {
                        app.updateAISettings(AISettings())
                    }
                    Spacer()
                }
            } header: {
                Text("重置")
            } footer: {
                Text("只重置这一页的设置，不动已存的会话、记忆与技能。")
                    .font(FormTypography.detail)
                    .foregroundStyle(Tokens.ink2)
            }
        }
        .settingsFormStyle()
        .onAppear { app.reloadAgentKnowledge() }
    }

    /// 记忆字数只算去空白后的长度，与保存时的口径一致。
    private var memoryLength: Int {
        app.agentMemoryText.trimmingCharacters(in: .whitespacesAndNewlines).count
    }

    private func skillRow(_ skill: AgentSkill) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(skill.name)
                    .font(.system(size: 12, weight: .medium))
                Text("\(skill.slug) · 用过 \(skill.usageCount) 次")
                    .font(FormTypography.detail)
                    .foregroundStyle(Tokens.ink2)
                if !skill.description.isEmpty {
                    Text(skill.description)
                        .font(FormTypography.detail)
                        .foregroundStyle(Tokens.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            Toggle("启用", isOn: Binding(
                get: { skill.enabled },
                set: { _ in app.toggleAgentSkill(slug: skill.slug) }
            ))
            .toggleStyle(.switch)
            .controlSize(.mini)
            .accessibilityIdentifier("agent-skill-toggle-\(skill.slug)")
            Button {
                app.deleteAgentSkill(slug: skill.slug)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 10))
            }
            .buttonStyle(.borderless)
            .help("删除这个技能")
            .accessibilityLabel("删除技能 \(skill.name)")
        }
    }

    private func changeRow(_ change: AgentChangeRecord) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Self.changeTime(change.at)) · \(change.actionTitle)")
                    .font(.system(size: 12))
                Text(change.targetTitle)
                    .font(FormTypography.detail)
                    .foregroundStyle(Tokens.ink2)
                if !change.reason.isEmpty {
                    Text(change.reason)
                        .font(FormTypography.detail)
                        .foregroundStyle(Tokens.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            Button("撤销") { app.undoAgentChange(id: change.id) }
                .buttonStyle(.borderless)
                .help("把记忆或技能改回这次变更之前")
                .accessibilityLabel("撤销\(change.actionTitle)")
                .accessibilityIdentifier("agent-change-undo-\(change.id)")
        }
    }

    /// 变更时间按本地时区显示到分钟。同一屏几十行，静态 formatter 只建一次。
    private static let changeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter
    }()

    private static func changeTime(_ at: Int64) -> String {
        changeFormatter.string(from: Date(timeIntervalSince1970: Double(at) / 1000))
    }

    @ViewBuilder
    private func promptRow(_ template: Binding<AIPromptTemplate>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if template.wrappedValue.builtin {
                    Text(template.wrappedValue.title)
                        .font(.system(size: 12, weight: .medium))
                    Text("内置")
                        .font(.system(size: 9))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.secondary.opacity(0.15)))
                        .foregroundStyle(.secondary)
                } else {
                    TextField("标题", text: template.title)
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                        .font(.system(size: 11))
                        .frame(maxWidth: 200)
                }
                Spacer(minLength: 0)
                if !template.wrappedValue.builtin {
                    Button {
                        removePrompt(id: template.wrappedValue.id)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 10))
                    }
                    .buttonStyle(.borderless)
                    .help("删除这条提示词")
                }
            }
            TextField("提示词正文", text: template.body, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
                .font(.system(size: 11))
                .lineLimit(1...3)
        }
        .padding(.vertical, 2)
    }

    private func addPrompt() {
        var settings = app.aiSettings
        settings.prompts.append(
            AIPromptTemplate(
                id: "custom-\(UUID().uuidString.prefix(8))",
                title: "新提示词",
                body: "",
                builtin: false
            )
        )
        app.updateAISettings(settings)
    }

    private func removePrompt(id: String) {
        var settings = app.aiSettings
        settings.prompts.removeAll { $0.id == id && !$0.builtin }
        app.updateAISettings(settings)
    }

    /// 每次改动都先 `repaired()` 再落盘，界面不会出现半截状态。
    private func binding<Value>(_ keyPath: WritableKeyPath<AISettings, Value>) -> Binding<Value> {
        Binding(
            get: { app.aiSettings[keyPath: keyPath] },
            set: { newValue in
                var settings = app.aiSettings
                settings[keyPath: keyPath] = newValue
                app.updateAISettings(settings)
            }
        )
    }
}
