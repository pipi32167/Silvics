import Foundation

/// 一次记忆或技能变更的快照。撤销靠它精确回到改之前。
struct AgentChangeRecord: Codable, Equatable, Identifiable {

    enum Action: String, Codable {
        case memory
        case createSkill
        case updateSkill
        case deleteSkill
    }

    var id: String
    /// 毫秒。
    var at: Int64
    /// 改的是谁。见 `AgentChangeTarget`。
    var target: String
    var action: Action
    /// 改之前的整篇内容。`nil` 表示文件本来不存在（撤销时删掉新建的文件）。
    var beforeContent: String?
    /// 改之后的整篇内容。删除操作是 `nil`。
    var afterContent: String?
    /// 为什么改。由模型给，界面上与内容一起显示。
    var reason: String
}

// MARK: - 界面措辞

extension AgentChangeRecord {

    /// 动作的中文短名。右栏轻提示与设置页共用一份，避免两处各写一套说法。
    var actionTitle: String {
        switch action {
        case .memory: return "更新记忆"
        case .createSkill: return "新建技能"
        case .updateSkill: return "更新技能"
        case .deleteSkill: return "删除技能"
        }
    }

    /// 改的是谁。记忆是「长期记忆」，技能给 slug。
    var targetTitle: String {
        AgentChangeTarget.skillSlug(target) ?? "长期记忆"
    }

    /// 右栏轻提示的一行字：只说起什么作用，不展开细节。
    var noticeTitle: String {
        switch action {
        case .memory: return "已更新记忆"
        case .createSkill, .updateSkill: return "已更新技能 \(targetTitle)"
        case .deleteSkill: return "已删除技能 \(targetTitle)"
        }
    }
}

/// 变更记录指向谁。存成字符串：`memory` 或 `skill:<slug>`。
enum AgentChangeTarget {
    static let memory = "memory"

    static func skill(_ slug: String) -> String { "skill:\(slug)" }

    static func skillSlug(_ target: String) -> String? {
        let prefix = "skill:"
        guard target.hasPrefix(prefix) else { return nil }
        let slug = String(target.dropFirst(prefix.count))
        return slug.isEmpty ? nil : slug
    }
}

/// 一个技能。真相是 `agent/skills/<slug>.md`：frontmatter + 正文。
struct AgentSkill: Equatable, Identifiable {
    var slug: String
    var name: String
    var description: String
    var enabled: Bool
    /// 毫秒。只在内容变化时更新；读一次只加 `usageCount`。
    var updatedAt: Int64
    var usageCount: Int
    var body: String

    var id: String { slug }

    // MARK: - 编解码

    /// 文件写法：简洁的 frontmatter + 正文。键序固定，同内容必得同样字节。
    func encode() -> String {
        var lines: [String] = ["---"]
        lines.append("name: \(VaultFormat.scalar(name))")
        lines.append("description: \(VaultFormat.scalar(description))")
        lines.append("enabled: \(enabled ? "true" : "false")")
        lines.append("updatedAt: \(VaultFormat.timestamp(updatedAt))")
        lines.append("usageCount: \(usageCount)")
        lines.append("---")
        var text = lines.joined(separator: "\n")
        if !body.isEmpty { text += "\n" + body }
        return text + "\n"
    }

    /// 解析技能文件。缺 frontmatter（手写的半截文件）返回 `nil`，不猜。
    static func parse(text: String, slug: String) -> AgentSkill? {
        guard let frontmatter = try? VaultFormat.parse(text) else { return nil }
        let scalars = frontmatter.scalars
        return AgentSkill(
            slug: slug,
            name: scalars["name"] ?? slug,
            description: scalars["description"] ?? "",
            enabled: (scalars["enabled"] ?? "true").lowercased() != "false",
            updatedAt: VaultFormat.parseDate(scalars["updatedAt"]) ?? 0,
            usageCount: Int(scalars["usageCount"] ?? "") ?? 0,
            body: frontmatter.body.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }
}

/// 记忆与技能的报错。`message` 直接回给模型或显示给用户。
enum AgentKnowledgeError: Error, Equatable, LocalizedError {
    case invalidSlug(String)
    case memoryTooLong(Int)
    case skillNotFound(String)
    case changeNotFound(String)

    var errorDescription: String? {
        switch self {
        case .invalidSlug(let reason):
            return reason
        case .memoryTooLong(let count):
            return "记忆最多 \(AgentKnowledgeStore.memoryLimit) 字，现在 \(count) 字。删一些再保存。"
        case .skillNotFound(let slug):
            return "没有技能 \(slug)"
        case .changeNotFound(let id):
            return "找不到变更记录 \(id)"
        }
    }
}

/// `agent/` 下记忆与技能的读写，以及 `.agent-history/` 里的变更快照。
///
/// 这里只碰 `<vault>/agent/` 与 `<vault>/.agent-history/`，一个字节都不写用户笔记。
/// 每次写入先记快照再落盘，`undoChange` 靠快照精确回到改之前。
struct AgentKnowledgeStore {

    var vaultURL: URL

    /// 记忆上限（字）。超了拒绝保存，不静默截断：截掉的是用户画像，看不出来。
    static let memoryLimit = 8000
    /// `listChanges` 默认读多少条。历史本身不设上限，界面按需分页。
    static let changeListLimit = 200

    init(vaultURL: URL) {
        self.vaultURL = vaultURL
    }

    // MARK: - 路径

    var agentURL: URL {
        vaultURL.appendingPathComponent(VaultFormat.agentDir, isDirectory: true)
    }

    var memoryURL: URL {
        agentURL.appendingPathComponent(VaultFormat.agentMemoryName)
    }

    var skillsURL: URL {
        agentURL.appendingPathComponent(VaultFormat.agentSkillsDir, isDirectory: true)
    }

    var historyURL: URL {
        vaultURL.appendingPathComponent(VaultFormat.agentHistoryDir, isDirectory: true)
    }

    func skillURL(slug: String) -> URL {
        skillsURL.appendingPathComponent("\(slug).md")
    }

    // MARK: - slug 校验

    /// 技能 slug 能不能当文件名用。返回 `nil` 表示通过，否则是给用户看的说明。
    ///
    /// 拒绝路径穿越（`..`、`/`、`\`）与隐藏文件：技能文件名直接由用户/模型给，
    /// 放行就等于允许写到 `agent/` 外面去。
    static func validateSlug(_ raw: String) -> String? {
        let slug = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if slug.isEmpty { return "技能名不能为空" }
        if slug.count > 64 { return "技能名不超过 64 个字符" }
        if slug == "." || slug == ".." || slug.contains("..") { return "技能名不能含 .." }
        if slug.hasPrefix(".") { return "技能名不能以 . 开头" }
        let forbidden: Set<Character> = ["/", "\\", ":", "\0"]
        if slug.contains(where: { forbidden.contains($0) }) {
            return "技能名不能含 / \\ : 这类字符"
        }
        return nil
    }

    // MARK: - 记忆

    /// 原样的记忆文件内容。文件不存在时返回空串（不是 `nil`：没记忆与空记忆一样用）。
    func loadMemory() -> String {
        existingText(memoryURL) ?? ""
    }

    /// 更新记忆并记快照。整篇覆盖，模型必须自己带上原有内容。
    ///
    /// 超上限时抛 `memoryTooLong`，不截断：被截掉的可能是「回答要短」这类第一条偏好。
    @discardableResult
    func updateMemory(
        _ content: String,
        reason: String = "",
        at: Int64 = AIMessage.now()
    ) throws -> AgentChangeRecord {
        let text = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count > Self.memoryLimit {
            throw AgentKnowledgeError.memoryTooLong(text.count)
        }
        let before = existingText(memoryURL)
        let after = text.isEmpty ? "" : text + "\n"
        try VaultFormat.writeAtomic(Data(after.utf8), to: memoryURL)
        return try record(
            target: AgentChangeTarget.memory,
            action: .memory,
            before: before,
            after: after,
            reason: reason,
            at: at
        )
    }

    // MARK: - 技能

    /// 全部技能，按 slug 排序。解析不了的文件跳过，不阻塞其余技能。
    func skills() -> [AgentSkill] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: skillsURL.path)) ?? []
        var out: [AgentSkill] = []
        for name in names.sorted() where name.hasSuffix(".md") {
            let slug = String(name.dropLast(3))
            guard Self.validateSlug(slug) == nil else { continue }
            guard let text = existingText(skillURL(slug: slug)),
                  let skill = AgentSkill.parse(text: text, slug: slug)
            else { continue }
            out.append(skill)
        }
        return out.sorted { $0.slug < $1.slug }
    }

    func enabledSkills() -> [AgentSkill] {
        skills().filter(\.enabled)
    }

    func skill(slug: String) -> AgentSkill? {
        guard Self.validateSlug(slug) == nil, let text = existingText(skillURL(slug: slug)) else { return nil }
        return AgentSkill.parse(text: text, slug: slug)
    }

    /// 新建或更新技能并记快照。内容没变也照记：模型每次写入都该留下痕迹。
    @discardableResult
    func upsertSkill(
        slug: String,
        name: String,
        description: String,
        body: String,
        enabled: Bool = true,
        reason: String = "",
        at: Int64 = AIMessage.now()
    ) throws -> AgentChangeRecord {
        if let invalid = Self.validateSlug(slug) { throw AgentKnowledgeError.invalidSlug(invalid) }

        let url = skillURL(slug: slug)
        let before = existingText(url)
        let existing = before.flatMap { AgentSkill.parse(text: $0, slug: slug) }
        let cleanedName = Self.singleLine(name)
        let skill = AgentSkill(
            slug: slug,
            name: cleanedName.isEmpty ? slug : cleanedName,
            description: Self.singleLine(description),
            enabled: enabled,
            updatedAt: at,
            usageCount: existing?.usageCount ?? 0,
            body: body.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        let text = skill.encode()
        try VaultFormat.writeAtomic(Data(text.utf8), to: url)
        return try record(
            target: AgentChangeTarget.skill(slug),
            action: before == nil ? .createSkill : .updateSkill,
            before: before,
            after: text,
            reason: reason,
            at: at
        )
    }

    /// 删除技能并记快照。`beforeContent` 留着全文，撤销时能原样写回。
    @discardableResult
    func deleteSkill(
        slug: String,
        reason: String = "",
        at: Int64 = AIMessage.now()
    ) throws -> AgentChangeRecord {
        if let invalid = Self.validateSlug(slug) { throw AgentKnowledgeError.invalidSlug(invalid) }
        let url = skillURL(slug: slug)
        guard let before = existingText(url) else { throw AgentKnowledgeError.skillNotFound(slug) }
        try FileManager.default.removeItem(at: url)
        return try record(
            target: AgentChangeTarget.skill(slug),
            action: .deleteSkill,
            before: before,
            after: nil,
            reason: reason,
            at: at
        )
    }

    /// 读一次技能就加一次计数。这是计量不是内容变更：不动 `updatedAt`，也不记快照。
    @discardableResult
    func incrementUsage(slug: String) throws -> AgentSkill {
        guard var skill = skill(slug: slug) else { throw AgentKnowledgeError.skillNotFound(slug) }
        skill.usageCount += 1
        try VaultFormat.writeAtomic(Data(skill.encode().utf8), to: skillURL(slug: slug))
        return skill
    }

    /// 技能索引：一行一个 `- slug: name — description`。给系统提示词与 `list_skills` 用。
    /// 一个启用的都没有时返回空串。
    func skillsSummary(limit: Int = 40) -> String {
        let enabled = enabledSkills()
        guard !enabled.isEmpty else { return "" }
        return enabled.prefix(max(limit, 0)).map { skill in
            let description = skill.description.isEmpty ? "" : " — \(skill.description)"
            return "- \(skill.slug): \(skill.name)\(description)"
        }.joined(separator: "\n")
    }

    // MARK: - 变更历史

    /// 变更记录，新的在前。坏文件跳过，不让一条坏记录挡住整份历史。
    func listChanges(limit: Int = AgentKnowledgeStore.changeListLimit) -> [AgentChangeRecord] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: historyURL.path)) ?? []
        var out: [AgentChangeRecord] = []
        for name in names where name.hasSuffix(".json") {
            let url = historyURL.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: url),
                  let record = try? JSONDecoder().decode(AgentChangeRecord.self, from: data)
            else { continue }
            out.append(record)
        }
        return Array(out.sorted { a, b in
            a.at != b.at ? a.at > b.at : a.id < b.id
        }.prefix(max(limit, 0)))
    }

    /// 撤销一条变更：把记忆或技能文件恢复成 `beforeContent`。
    ///
    /// `beforeContent` 为 `nil` 表示那次是新建文件，撤销就是把文件删掉。
    /// 撤销本身不记新快照（否则历史会无限增长），也不删那条旧记录：留痕，
    /// 再点一次也只是再做一遍同样的事。
    @discardableResult
    func undoChange(id: String) throws -> AgentChangeRecord {
        guard let record = listChanges(limit: .max).first(where: { $0.id == id }) else {
            throw AgentKnowledgeError.changeNotFound(id)
        }

        let url: URL
        if record.target == AgentChangeTarget.memory {
            url = memoryURL
        } else if let slug = AgentChangeTarget.skillSlug(record.target) {
            if let invalid = Self.validateSlug(slug) { throw AgentKnowledgeError.invalidSlug(invalid) }
            url = skillURL(slug: slug)
        } else {
            throw AgentKnowledgeError.changeNotFound(id)
        }

        if let before = record.beforeContent {
            try VaultFormat.writeAtomic(Data(before.utf8), to: url)
        } else if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        return record
    }

    // MARK: - 内部

    /// 读文件原文。不存在时返回 `nil`：快照要靠它区分「新建」与「改空」。
    private func existingText(_ url: URL) -> String? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return (try? Data(contentsOf: url)).flatMap { String(data: $0, encoding: .utf8) }
    }

    /// 落一条快照。文件名按时间排，`listChanges` 不必再读内容排。
    private func record(
        target: String,
        action: AgentChangeRecord.Action,
        before: String?,
        after: String?,
        reason: String,
        at: Int64
    ) throws -> AgentChangeRecord {
        let record = AgentChangeRecord(
            id: UUID().uuidString,
            at: at,
            target: target,
            action: action,
            beforeContent: before,
            afterContent: after,
            reason: reason
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(record)
        let name = String(format: "%015lld-%@.json", at, record.id)
        try VaultFormat.writeAtomic(data, to: historyURL.appendingPathComponent(name))
        return record
    }

    /// frontmatter 一个键只能一行。描述里的换行压成空格，否则写出去的文件读不回来。
    private static func singleLine(_ raw: String) -> String {
        raw.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}
