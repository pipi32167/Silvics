import Foundation

/// 一行任务行的语法。判定规则见 `docs/计划-待办任务双链.md` §6.2。
struct TaskRowLine: Equatable {
    /// 行号，从 0 开始。与 `JournalTodos.Item.lineIndex` 同一口径。
    var lineIndex: Int
    /// 列表标记到文字起点的区间（`- [ ] `），整篇 UTF-16 偏移，不含行首缩进。
    var markerRange: NSRange
    /// 原文方括号里的字符。只记录，不用来判断状态。
    var checked: Bool
    /// 文字部分第一个 `[[ ]]`。区间落在**整篇正文**上，可直接 `nsRange(in: body)`。
    var link: WikiLink
    /// 链接之后的剩余文字，已去首尾空白。只是行内备注，不落盘。
    var trailing: String
}

/// 扫正文找任务行：只看语法，不查库。
///
/// 任务行 = 列表项 + 复选框 + 文字以 `[[ ]]` 开头。目标是不是任务笔记由 `TaskRefs`
/// 查库判断，这里一律不认识类型：`- [ ] [[笔记]]` 在语法层也是任务行。
///
/// 链接取自整篇一次的 `WikiScanner.scan`，不是逐行扫：
/// ① 区间落在正文上，后续步骤直接可用；② `reindex` 建边用同一份口径，
/// 围栏代码块、行内代码里的链接两边都不会认。
enum TaskRowScanner {

    /// 正文里的全部任务行，按出现顺序。围栏代码块里的行不算。
    static func rows(in body: String) -> [TaskRowLine] {
        let ns = body as NSString
        let links = WikiScanner.scan(body)
        guard !links.isEmpty else { return [] }

        var linkByStart: [Int: WikiLink] = [:]
        for link in links {
            let location = link.nsRange(in: body).location
            if linkByStart[location] == nil { linkByStart[location] = link }
        }

        var out: [TaskRowLine] = []
        var offset = 0
        var inFence = false
        for (index, raw) in body.components(separatedBy: "\n").enumerated() {
            let length = (raw as NSString).length
            defer { offset += length + 1 }
            let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
            // 与 `JournalTodos.items` 同一条围栏规则：``` 开头的行整段跳过。
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                inFence.toggle()
                continue
            }
            guard !inFence else { continue }
            guard let parsed = TodoLineSyntax.parse(line) else { continue }

            let linkStart = offset + parsed.textStart
            guard let link = linkByStart[linkStart] else { continue }
            let linkEnd = linkStart + link.nsRange(in: body).length
            let lineEnd = offset + length
            guard linkEnd <= lineEnd else { continue }

            out.append(TaskRowLine(
                lineIndex: index,
                markerRange: NSRange(
                    location: offset + parsed.markerRange.location,
                    length: parsed.markerRange.length
                ),
                checked: parsed.checked,
                link: link,
                trailing: ns.substring(with: NSRange(location: linkEnd, length: lineEnd - linkEnd))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            ))
        }
        return out
    }
}
