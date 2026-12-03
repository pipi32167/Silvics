import Foundation

/// 一份模板。vault 里一个文件：`templates/<名字>.md`。
///
/// frontmatter 用 `template:` 段给名字、顺序与用途，沿用 `VaultFormat.parse`，不新造格式：
///
/// ```yaml
/// ---
/// template:
///   name: 工作
///   order: 1
/// ---
/// - [ ] 写批次 7 的测试
/// ```
///
/// `---` 之后的正文会在新建日记时原样注入骨架（`skeleton(named:in:)`）。
/// `template.for: task` 的那一份不进日记骨架，只在新建待办面板里出现，正文原样进任务正文。
struct JournalTemplate: Equatable, Sendable, Identifiable {

    /// 这份模板给谁用：`template.for`。
    ///
    /// 缺这个键按 `.journal` 处理，所以加这个键之前写的模板一个字都不用改。
    enum Purpose: String, Sendable {
        /// 日记骨架（`⌘⇧J`）。
        case journal
        /// 新建待办。
        case task
    }

    /// 段名。`template.name` 缺省时取文件名。
    var name: String
    /// 拼接顺序。`template.order` 缺省或不是数字时排在最后。
    var order: Int
    /// vault 内的相对路径，给报错与排查用。也是列表的唯一标识（名字会改，路径跟着改）。
    var path: String
    /// 正文。骨架里原样注入；空字符串表示这份模板只有标题。
    var body: String = ""
    /// 用途（`template.for`）。日记骨架与新建待办各读各的那一份。
    var purpose: Purpose = .journal

    /// `ForEach` 用的稳定标识。与 `name` 不同：改名时路径同时变，但同一时刻不会撞。
    var id: String { path }
}

enum JournalTemplates {

    /// 没有显式 order 的模板排在这里。同值按名字排，保证结果与目录列举顺序无关。
    static let unorderedOrder = Int.max

    /// 模板文件内容不合规。面板直接把 `errorDescription` 显示给人看，不吞错。
    enum TemplateError: LocalizedError, Equatable {
        /// 名字去掉首尾空白后是空的。
        case emptyName
        /// 名字里有 `/`：会被当成目录分隔符，落到 `templates/` 之外。
        case nameHasSlash(String)
        /// 已经有同名模板（按 `template.name` 或文件名比较）。
        case duplicateName(String)
        /// order 不是整数。
        case orderNotNumber(String)
        /// `template:` 段的写法不认识（列表、更深缩进）。只换 order 那一行会把段写坏。
        case templateSectionUnreadable(String)
        /// 这一份的 order 没改成：文件读不出来、frontmatter 不完整、目录写不进去。
        case rewriteFailed(String, String)

        var errorDescription: String? {
            switch self {
            case .emptyName:
                return "模板名不能为空。"
            case .nameHasSlash(let name):
                return "模板名不能含「/」：\(name)"
            case .duplicateName(let name):
                return "已经有名为「\(name)」的模板了，换个名字。"
            case .orderNotNumber(let raw):
                return "order 要填整数，现在填的是「\(raw)」。"
            case .templateSectionUnreadable(let path):
                return "「\(path)」的 template: 段写法不认识（只支持 name/order 这样的键值行），先手改好再排序。"
            case .rewriteFailed(let path, let reason):
                return "「\(path)」的 order 没改成：\(reason)"
            }
        }
    }

    /// 读 `templates/*.md`。目录不存在、文件解析失败、没有 `template:` 段的都跳过，不抛错。
    ///
    /// 两种用途的模板都在这里一起读出来；按用途挑的是 `templates(for:in:)`。
    static func load(in vaultURL: URL) -> [JournalTemplate] {
        let dir = vaultURL.appendingPathComponent(VaultFormat.templatesDir, isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        var templates: [JournalTemplate] = []
        for name in names.sorted() where name.hasSuffix(".md") {
            let url = dir.appendingPathComponent(name)
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            guard let frontmatter = try? VaultFormat.parse(text) else { continue }
            let section = frontmatter.section("template")
            let fallbackName = name.hasSuffix(".md") ? String(name.dropLast(3)) : name
            let templateName = (section?["name"]?.trimmingCharacters(in: .whitespacesAndNewlines))
                .flatMap { $0.isEmpty ? nil : $0 } ?? fallbackName
            let order = section?["order"].flatMap { Int($0.trimmingCharacters(in: .whitespaces)) } ?? unorderedOrder
            // 不认识的值按 `journal` 算：宁可让新版本的模板落回日记骨架，也不要它凭空消失。
            let purpose = section?["for"]
                .flatMap { JournalTemplate.Purpose(rawValue: $0.trimmingCharacters(in: .whitespaces)) } ?? .journal
            templates.append(JournalTemplate(
                name: templateName,
                order: order,
                path: "\(VaultFormat.templatesDir)/\(name)",
                body: frontmatter.body,
                purpose: purpose
            ))
        }
        return templates
    }

    /// 按 order 升序，同 order 按名字。列表与骨架共用这一份排序口径。
    static func sorted(_ templates: [JournalTemplate]) -> [JournalTemplate] {
        templates.sorted { a, b in a.order != b.order ? a.order < b.order : a.name < b.name }
    }

    /// 某一用途的模板，按 order 升序（同 order 按名字）。
    ///
    /// 日记侧（骨架、默认、记忆）只认 `.journal`，新建待办面板只认 `.task`：
    /// `template.for: task` 的那一份不会进 `⌘⇧J` 的骨架列表。
    static func templates(for purpose: JournalTemplate.Purpose, in vaultURL: URL) -> [JournalTemplate] {
        sorted(load(in: vaultURL).filter { $0.purpose == purpose })
    }

    /// 新建日记默认用的模板：order 最小的前 `limit` 个（同 order 按名字）。
    /// 目录里没有模板时返回空数组，调用方拿到的骨架就是空字符串。
    static func defaultNames(in vaultURL: URL, limit: Int = 2) -> [String] {
        templates(for: .journal, in: vaultURL)
            .prefix(limit)
            .map(\.name)
    }

    /// 新建日记实际要用的模板名：记忆优先，失效退回默认。
    ///
    /// - 记忆里按当前模板的 order 排序（不是记住时的顺序）。
    /// - 模板文件已被删掉的跳过；重名只取第一次出现。
    /// - 一个都不剩时退回 `defaultNames`（order 最小的前 `limit` 个）。
    static func newJournalNames(
        in vaultURL: URL,
        remembered: [String] = JournalTemplateMemory.names,
        limit: Int = 2
    ) -> [String] {
        let byName = templatesByName(for: .journal, in: vaultURL)
        var picked: [JournalTemplate] = []
        var seen = Set<String>()
        for raw in remembered {
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, seen.insert(name).inserted else { continue }
            guard let template = byName[name] else { continue }
            picked.append(template)
        }
        guard !picked.isEmpty else { return defaultNames(in: vaultURL, limit: limit) }
        return sorted(picked).map(\.name)
    }

    /// 名字 → 模板。重名只取第一份，与 `skeleton` 的口径一致。
    private static func templatesByName(
        for purpose: JournalTemplate.Purpose,
        in vaultURL: URL
    ) -> [String: JournalTemplate] {
        var byName: [String: JournalTemplate] = [:]
        for template in templates(for: purpose, in: vaultURL) where byName[template.name] == nil {
            byName[template.name] = template
        }
        return byName
    }

    /// 按 order 升序拼骨架：每段 `## <名字>`，有正文就紧跟在标题下一行。
    ///
    /// 段与段之间恰好一个空行；模板没有正文时只有标题，不多出空行。
    /// 正文里的 `- [ ]` 原样保留（融合逻辑按它扫未完成项，不能改写）。
    ///
    /// 点名但文件缺失的模板直接跳过（不报错，也不在正文里留空标题）。
    /// 名字重复时只取第一份。
    static func skeleton(named names: [String], in vaultURL: URL) -> String {
        guard !names.isEmpty else { return "" }
        let byName = templatesByName(for: .journal, in: vaultURL)

        var picked: [JournalTemplate] = []
        var seen = Set<String>()
        for raw in names {
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, seen.insert(name).inserted else { continue }
            guard let template = byName[name] else { continue }
            picked.append(template)
        }

        let sections = sorted(picked).map { template -> String in
            let body = normalizeBody(template.body)
            return body.isEmpty ? "## \(template.name)\n" : "## \(template.name)\n\(body)\n"
        }
        return sections.joined(separator: "\n")
    }

    /// 新建待办时注入的正文：任务模板的正文原样返回，不加 `## 名字` 段标题。
    ///
    /// 里面的 `- [ ] X` 是任务自己的行内待办、`[[ ]]` 只是链接，这里都不改写（计划 §9）。
    /// 名字为空、文件不在、或那份模板不是给任务用的，一律返回空字符串：
    /// 没有模板时任务正文为空，只写 frontmatter。
    static func taskBody(named name: String?, in vaultURL: URL) -> String {
        guard let name else { return "" }
        let wanted = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty else { return "" }
        guard let template = templates(for: .task, in: vaultURL).first(where: { $0.name == wanted }) else {
            return ""
        }
        return normalizeBody(template.body)
    }

    /// 正文规整：裁掉前后空行，段与段之间只留一个空行，其余行原样。
    ///
    /// 只动「空行」：不改缩进、不补标点、不碰列表前缀，`- [ ]` 一定原样留着。
    static func normalizeBody(_ raw: String) -> String {
        let lines = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        var out: [String] = []
        var blankPending = false
        for line in lines {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                // 文首的空行直接丢；中间的先记着，等下一行真的来了再补一个。
                if !out.isEmpty { blankPending = true }
                continue
            }
            if blankPending {
                out.append("")
                blankPending = false
            }
            out.append(line)
        }
        return out.joined(separator: "\n")
    }

    // MARK: - 面板里的增删改

    /// 模板文件名。名字已经过校验（非空、不含 `/`）。
    static func fileName(for name: String) -> String { "\(name).md" }

    /// 模板文件的完整内容。同样输入必得同样字节，方便 git 里看 diff。
    /// `purpose` 为 `.journal` 时不写 `for:`：缺这个键本来就按日记模板算，
    /// 已存在的模板文件重编码后字节不变。
    static func encode(
        name: String,
        order: Int,
        purpose: JournalTemplate.Purpose = .journal,
        body: String
    ) -> String {
        var lines = ["---", "template:", "  name: \(name)", "  order: \(order)"]
        if purpose != .journal { lines.append("  for: \(purpose.rawValue)") }
        lines.append("---")
        let normalized = normalizeBody(body)
        if !normalized.isEmpty { lines.append(normalized) }
        return lines.joined(separator: "\n") + "\n"
    }

    /// 名字校验：去首尾空白后不能空，不能含 `/`。
    static func validatedName(_ raw: String) throws -> String {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw TemplateError.emptyName }
        guard !name.contains("/") else { throw TemplateError.nameHasSlash(name) }
        return name
    }

    /// order 校验：必须是整数。空字符串和「一」都算不合法，由面板提示重填。
    static func validatedOrder(_ raw: String) throws -> Int {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Int(text) else { throw TemplateError.orderNotNumber(raw) }
        return value
    }

    /// 重名检查。`excluding` 是正在编辑的那份，改名后仍算它自己。
    static func ensureUnique(name: String, in vaultURL: URL, excluding: JournalTemplate?) throws {
        let excludedPath = excluding?.path
        for template in load(in: vaultURL) where template.path != excludedPath {
            if template.name == name || template.path == "\(VaultFormat.templatesDir)/\(fileName(for: name))" {
                throw TemplateError.duplicateName(name)
            }
        }
    }

    /// 新建模板：写 `templates/<名字>.md`，frontmatter 带 `template.name` / `template.order`。
    @discardableResult
    static func create(
        name rawName: String,
        order rawOrder: String,
        purpose: JournalTemplate.Purpose = .journal,
        body: String,
        in vaultURL: URL
    ) throws -> JournalTemplate {
        let name = try validatedName(rawName)
        let order = try validatedOrder(rawOrder)
        try ensureUnique(name: name, in: vaultURL, excluding: nil)
        let fileName = fileName(for: name)
        let url = vaultURL
            .appendingPathComponent(VaultFormat.templatesDir, isDirectory: true)
            .appendingPathComponent(fileName)
        try VaultFormat.writeAtomic(
            Data(encode(name: name, order: order, purpose: purpose, body: body).utf8),
            to: url
        )
        return JournalTemplate(
            name: name,
            order: order,
            path: "\(VaultFormat.templatesDir)/\(fileName)",
            body: normalizeBody(body),
            purpose: purpose
        )
    }

    /// 编辑模板。改名时先写新文件再删旧文件，仓库里不留两份。
    @discardableResult
    static func update(
        _ existing: JournalTemplate,
        name rawName: String,
        order rawOrder: String,
        purpose: JournalTemplate.Purpose? = nil,
        body: String,
        in vaultURL: URL
    ) throws -> JournalTemplate {
        let name = try validatedName(rawName)
        let order = try validatedOrder(rawOrder)
        // 没指定用途就沿用这一份原来的：改正文不能把 `template.for` 写没。
        let purpose = purpose ?? existing.purpose
        try ensureUnique(name: name, in: vaultURL, excluding: existing)
        let fileName = fileName(for: name)
        let newURL = vaultURL
            .appendingPathComponent(VaultFormat.templatesDir, isDirectory: true)
            .appendingPathComponent(fileName)
        try VaultFormat.writeAtomic(
            Data(encode(name: name, order: order, purpose: purpose, body: body).utf8),
            to: newURL
        )
        let oldURL = vaultURL.appendingPathComponent(existing.path)
        if oldURL.path != newURL.path, FileManager.default.fileExists(atPath: oldURL.path) {
            try FileManager.default.removeItem(at: oldURL)
        }
        return JournalTemplate(
            name: name,
            order: order,
            path: "\(VaultFormat.templatesDir)/\(fileName)",
            body: normalizeBody(body),
            purpose: purpose
        )
    }

    /// 删除模板。文件已经不在时按成功处理（幂等，重试不报错）。
    static func delete(_ template: JournalTemplate, in vaultURL: URL) throws {
        let url = vaultURL.appendingPathComponent(template.path)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
    }

    // MARK: - 拖动排序

    /// 面板里的拖动排序：按 `ordered` 把每份模板的 `template.order` 重写成 1..n，返回落盘后的顺序。
    ///
    /// 一条路径只改一行（`rewritingOrder`）：frontmatter 里用户手写的键、正文的空行都不动。
    /// 中途失败直接抛给面板：已经写过的文件停在新值上，面板重读磁盘就是真实顺序。
    @discardableResult
    static func reorder(_ ordered: [JournalTemplate], in vaultURL: URL) throws -> [JournalTemplate] {
        var written: [JournalTemplate] = []
        written.reserveCapacity(ordered.count)
        for (index, template) in ordered.enumerated() {
            let order = index + 1
            let url = vaultURL.appendingPathComponent(template.path)
            do {
                let text = try String(contentsOf: url, encoding: .utf8)
                try VaultFormat.writeAtomic(
                    Data(try rewritingOrder(in: text, to: order, path: template.path).utf8),
                    to: url
                )
            } catch let error as TemplateError {
                throw error
            } catch {
                // 带上路径：面板里要能看出是哪一份没改成，而不是一句系统原文。
                throw TemplateError.rewriteFailed(template.path, error.localizedDescription)
            }
            written.append(JournalTemplate(
                name: template.name,
                order: order,
                path: template.path,
                body: template.body,
                purpose: template.purpose
            ))
        }
        return written
    }

    /// 只把文件内容里的 `template.order` 换成 `order`，其余字节原样保留。
    ///
    /// 为什么按行改而不是整份重编码：模板文件也会被人手改，frontmatter 里可能有本版本不认识的键
    /// （`color:`、别的段），整份重编码会按本版本的排序与引号规则重排它们。只动那一行最省事，
    /// 也让 git diff 只剩一行的改动。
    ///
    /// `template:` 段里出现列表项或更深缩进时（`parseBlock` 判成 raw 的写法）拒绝改写：
    /// 那种文件读出来的 order 本来就不可信，插一行进去会把整段写坏。
    ///
    /// 没有 frontmatter 的文件按现有格式补一段（名字继续取文件名），正文原样接在后面：
    /// 补齐之后 `load` 就能读它了，不会因为拖了一下就少一份。
    static func rewritingOrder(in text: String, to order: Int, path: String) throws -> String {
        var lines = text.components(separatedBy: "\n")
        guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else {
            let header = ["---", "template:", "  order: \(order)", "---"]
            return (header + lines).joined(separator: "\n")
        }

        // 找顶格的 `template:`。标量形式（`template: 工作`）读不出 order，改写成段。
        var templateLine: Int?
        var templateHasValue = false
        for index in 1..<end {
            let line = lines[index]
            guard line.first?.isWhitespace != true, let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[line.startIndex..<colon]).trimmingCharacters(in: .whitespaces)
            guard key == "template" else { continue }
            templateLine = index
            templateHasValue = !String(line[line.index(after: colon)...])
                .trimmingCharacters(in: .whitespaces).isEmpty
            break
        }

        guard let templateLine else {
            // 没有 template 段：在 frontmatter 末尾补一段，名字继续取文件名。
            lines.insert(contentsOf: ["template:", "  order: \(order)"], at: end)
            return lines.joined(separator: "\n")
        }
        if templateHasValue {
            lines[templateLine] = "template:"
            lines.insert("  order: \(order)", at: templateLine + 1)
            return lines.joined(separator: "\n")
        }

        // 段的块：到下一个顶格行或 frontmatter 结束为止。
        var blockEnd = templateLine + 1
        while blockEnd < end {
            let line = lines[blockEnd]
            guard line.trimmingCharacters(in: .whitespaces).isEmpty || line.first?.isWhitespace == true else { break }
            blockEnd += 1
        }
        let blockLines = Array((templateLine + 1)..<blockEnd)
        let indent = blockLines
            .map { lines[$0] }
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { $0.prefix { $0 == " " || $0 == "\t" }.count }
            .min() ?? 2

        var orderLine: Int?
        for index in blockLines {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, line.prefix { $0 == " " || $0 == "\t" }.count <= indent else {
                throw TemplateError.templateSectionUnreadable(path)
            }
            guard !trimmed.hasPrefix("- "), let colon = trimmed.firstIndex(of: ":") else {
                throw TemplateError.templateSectionUnreadable(path)
            }
            let key = String(trimmed[trimmed.startIndex..<colon]).trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { throw TemplateError.templateSectionUnreadable(path) }
            if key == "order" { orderLine = index }
        }

        let orderText = String(repeating: " ", count: indent) + "order: \(order)"
        if let orderLine {
            lines[orderLine] = orderText
        } else {
            lines.insert(orderText, at: templateLine + 1)
        }
        return lines.joined(separator: "\n")
    }

    /// `List.onMove` 的下标语义：先把要移的项摘掉，再插到 `destination` 之前。
    ///
    /// `destination` 是「摘掉之前」的插入位置，所以往后移一格要给 `下标 + 2`。
    static func moved(
        _ templates: [JournalTemplate],
        from source: IndexSet,
        to destination: Int
    ) -> [JournalTemplate] {
        let valid = source.filter { templates.indices.contains($0) }
        guard !valid.isEmpty else { return templates }
        let moving = valid.map { templates[$0] }
        var rest = templates
        for index in valid.sorted(by: >) { rest.remove(at: index) }
        let insertAt = min(max(destination - valid.filter { $0 < destination }.count, 0), rest.count)
        rest.insert(contentsOf: moving, at: insertAt)
        return rest
    }

    /// 勾选记忆按 `ordered` 的新顺序重排；认不出来的名字（模板已删）留在末尾，保持原有相对顺序。
    ///
    /// 记忆的语义是「勾选了哪几份」（集合），数组顺序只是缓存：面板落记忆时已经按 order 写过一次
    /// （`orderedSelection()`），重排后再写一次，读的人（`newJournalNames`）不用再自己排。
    static func reorderedMemory(_ remembered: [String], by ordered: [JournalTemplate]) -> [String] {
        var rank: [String: Int] = [:]
        for (index, template) in ordered.enumerated() where rank[template.name] == nil {
            rank[template.name] = index
        }
        return remembered.enumerated().sorted { left, right in
            let a = rank[left.element] ?? Int.max
            let b = rank[right.element] ?? Int.max
            return a != b ? a < b : left.offset < right.offset
        }.map(\.element)
    }
}
