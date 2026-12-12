import Foundation

/// 输入框里 `/` 命令的候选。
///
/// 现在只有 `skill` 一种：候选来自 `agent/skills/` 下已启用的技能。种类放在
/// `kind` 里、行上按种类显示徽标，加第二种命令时只要多一个 `Kind` 与一份来源，
/// 键盘与列表不用动。
struct AICommandCandidate: Equatable, Identifiable {
    enum Kind: String, Equatable {
        case skill

        /// 行上的种类徽标。
        var badge: String {
            switch self {
            case .skill: return "技能"
            }
        }
    }

    var kind: Kind
    /// 稳定 id：种类 + 该种类自己的名字（技能是 slug）。
    var id: String
    /// 插进草稿的规范写法。
    var insertion: String
    /// 给用户看的显示名。
    var title: String
    /// 说明，可能为空。
    var detail: String
}

/// 草稿里正在输入的一个命令词。
///
/// `range` 是从 `/` 到词尾的 UTF-16 区间，与 `NSTextView.selectedRange()` 同一单位：
/// 选中候选时整段替换，光标停在插入内容之后。
struct AICommandQuery: Equatable {
    var range: NSRange
    /// 用来筛候选的词：`/skill:con` → `con`；只打了 `/` 或 `/skill` → 空串（列出全部）。
    var needle: String
    /// 已经打出来的种类（`/skill:`或它还在打的前缀）。nil = 只打了 `/`。
    var kind: AICommandCandidate.Kind?
}

/// `/` 命令的扫描与筛选。全部是纯函数，单测不碰视图，也不碰磁盘。
///
/// 只认命令词边界：`/` 前面必须是行首或空白（所以 URL、`1/2`、`甲/乙` 里的斜杠不算命令），
/// `/` 后面只收词字符（字母、数字、`-`、`_`、`.`）。打了逗号、句号这类标点就当命令已经结束，
/// 不再弹候选；这时 Return 走换行，草稿原样保留。
enum AIComposerCommands {

    /// 技能命令的规范前缀。插入的全文是 `/skill:<slug>`。
    static let skillPrefix = "/skill:"

    // MARK: - 正在输入

    /// 光标处正在输入的命令词。不是命令边界、或已经打了标点就返回 nil。
    static func activeQuery(in text: String, caret: Int) -> AICommandQuery? {
        let ns = text as NSString
        guard caret > 0, caret <= ns.length else { return nil }

        // 往回找词头：停在空白或行首。URL 里没有空白，整段都不是以 `/` 开头，自然被排除。
        var start = caret
        while start > 0, !isSpace(ns.character(at: start - 1)) {
            start -= 1
        }
        let typedRange = NSRange(location: start, length: caret - start)
        let typed = ns.substring(with: typedRange)
        guard typed.hasPrefix("/") else { return nil }

        let raw = String(typed.dropFirst())
        guard isCommandWord(raw) else { return nil }

        // 词尾到下一个非词字符：光标停在词中间时，选中候选要整段替换，不能只换前半截。
        var end = caret
        while end < ns.length, isWordUnit(ns.character(at: end)) {
            end += 1
        }
        return AICommandQuery(
            range: NSRange(location: start, length: end - start),
            needle: needle(raw),
            kind: commandKind(raw)
        )
    }

    // MARK: - 候选

    /// 已启用技能里按显示名、slug、说明筛。空查询（只打了 `/`）列出全部。
    /// 排序固定：slug 前缀 → 名字前缀 → 其余，同档按 slug。
    static func candidates(skills: [AgentSkill], needle: String) -> [AICommandCandidate] {
        let query = needle.lowercased()
        let enabled = skills.filter(\.enabled)
        let matched = query.isEmpty ? enabled : enabled.filter {
            $0.slug.lowercased().contains(query)
                || $0.name.lowercased().contains(query)
                || $0.description.lowercased().contains(query)
        }
        return matched.sorted { lhs, rhs in
            let left = rank(lhs, query: query)
            let right = rank(rhs, query: query)
            return left == right ? lhs.slug < rhs.slug : left < right
        }.map { skill in
            AICommandCandidate(
                kind: .skill,
                id: "skill:\(skill.slug)",
                insertion: skillPrefix + skill.slug,
                title: skill.name,
                detail: skill.description
            )
        }
    }

    // MARK: - 发送时解析

    /// 把草稿里已经写完的 `/skill:<slug>` 解成技能，按在草稿里出现的顺序、去重。
    ///
    /// 只认边界，且按已有 slug 做最长匹配：`/skill:weekly-review.` 能解出
    /// `weekly-review`（句号留在正文里），`/skill:weekly-reviewx` 不会误认成
    /// `weekly-review`。停用或删掉的技能解不出来：命令原样留在正文里，不报错。
    static func resolvedSkills(in text: String, skills: [AgentSkill]) -> [AgentSkill] {
        let enabled = skills.filter(\.enabled)
        guard !enabled.isEmpty else { return [] }
        let ns = text as NSString
        let prefixLength = (skillPrefix as NSString).length
        var found: [AgentSkill] = []
        var seen: Set<String> = []
        var search = NSRange(location: 0, length: ns.length)

        while search.length > 0 {
            let hit = ns.range(of: skillPrefix, options: [.caseInsensitive], range: search)
            guard hit.location != NSNotFound else { break }
            search = NSRange(location: NSMaxRange(hit), length: ns.length - NSMaxRange(hit))
            guard isBoundaryBeforeToken(ns, at: hit.location) else { continue }

            // 同一个位置可能既像 `foo` 又像 `foo.bar`：取最长的那条。
            let matches = enabled.filter { skill in
                guard !seen.contains(skill.slug) else { return false }
                let token = skillPrefix + skill.slug
                let length = (token as NSString).length
                guard length <= ns.length - hit.location else { return false }
                let range = NSRange(location: hit.location, length: length)
                guard ns.substring(with: range).lowercased() == token.lowercased() else { return false }
                let after = NSMaxRange(range)
                return after == ns.length || !isSlugContinuation(ns.character(at: after))
            }
            guard let best = matches.max(by: { $0.slug.count < $1.slug.count }) else { continue }
            seen.insert(best.slug)
            found.append(best)
            // 从这条 token 之后接着扫：更短的子串不该再算一次。
            let next = min(hit.location + prefixLength + (best.slug as NSString).length, ns.length)
            search = NSRange(location: next, length: ns.length - next)
        }
        return found
    }

    // MARK: - 判定

    private static func rank(_ skill: AgentSkill, query: String) -> Int {
        guard !query.isEmpty else { return 0 }
        if skill.slug.lowercased().hasPrefix(query) { return 0 }
        if skill.name.lowercased().hasPrefix(query) { return 1 }
        return 2
    }

    /// 命令词本身是否还处在可以继续筛选的状态：只允许词字符与种类名的冒号。
    private static func isCommandWord(_ raw: String) -> Bool {
        raw.unicodeScalars.allSatisfy { scalar in
            scalar == ":" || scalar == "-" || scalar == "_" || scalar == "."
                || CharacterSet.alphanumerics.contains(scalar)
        }
    }

    /// `/skill:` 之后的筛选词。还在打种类名（`/s`、`/skill`）时列出全部。
    private static func needle(_ raw: String) -> String {
        let lower = raw.lowercased()
        if lower.hasPrefix("skill:") { return String(raw.dropFirst("skill:".count)) }
        if "skill:".hasPrefix(lower) { return "" }
        return raw
    }

    /// 已经打出来的种类。只打了 `/` 时是 nil（列全部种类）。
    private static func commandKind(_ raw: String) -> AICommandCandidate.Kind? {
        let lower = raw.lowercased()
        guard !lower.isEmpty else { return nil }
        return "skill:".hasPrefix(lower) || lower.hasPrefix("skill:") ? .skill : nil
    }

    private static func isSpace(_ unit: unichar) -> Bool {
        guard let scalar = UnicodeScalar(unit) else { return false }
        return CharacterSet.whitespacesAndNewlines.contains(scalar)
    }

    private static func isWordUnit(_ unit: unichar) -> Bool {
        guard let scalar = UnicodeScalar(unit) else { return false }
        if CharacterSet.alphanumerics.contains(scalar) { return true }
        return scalar == "-" || scalar == "_" || scalar == "."
    }

    /// 命令词后面还能接着写的字符。`.` 不算：`/skill:foo.` 的句号是标点，
    /// 不是 slug 的延续，这一句仍然能解出 `foo`。
    private static func isSlugContinuation(_ unit: unichar) -> Bool {
        guard let scalar = UnicodeScalar(unit) else { return false }
        if CharacterSet.alphanumerics.contains(scalar) { return true }
        return scalar == "-" || scalar == "_"
    }

    private static func isBoundaryBeforeToken(_ text: NSString, at location: Int) -> Bool {
        location == 0 || isSpace(text.character(at: location - 1))
    }
}
