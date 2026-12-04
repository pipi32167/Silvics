import Foundation

/// 行尾空白标记（issue #80）。
///
/// 屏幕上行尾的空格不可见：Markdown 里两个空格是硬换行，多出来的空格只是脏数据，
/// 两者看起来一样。这里把它们找出来交给 UI 画标记，判定规则如下（逐条对应）：
///
/// - 行尾空白 = 从换行符（或文末）往前连续属于 `{U+0020 空格, U+0009 制表符, U+3000 全角空格}` 的字符。
/// - 空运行（一个空白都没有）不产出标记。
/// - `.hardBreak` 仅当：运行正好是 2 个 `U+0020`，**且**这一行后面还有换行符。
///   文末最后一行行尾的 2 个空格不构成硬换行，按 `.redundant` 处理。
/// - 其余一律 `.redundant`：1 个空格、≥3 个空格、含制表符或全角空格、纯空白行、
///   行尾 2 个空格前面还夹着全角空格……都算。
/// - `\n` 与 `\r\n` 都支持；`\r\n` 里的 `\r` 不算行尾空白，也不进区间。
///
/// 纯函数，不 import AppKit：区间单位是 UTF-16（`NSRange`），由 UI 层负责换算成屏幕位置。
public enum TrailingWhitespace {

    /// 一处行尾空白。`range` 是空白字符本身（不含换行符），UTF-16 单位。
    public struct Mark: Equatable {
        /// 硬换行（Markdown 的两个空格）还是多余空白。
        public enum Kind: Equatable {
            case hardBreak
            case redundant
        }

        public var range: NSRange
        public var kind: Kind

        public init(range: NSRange, kind: Kind) {
            self.range = range
            self.kind = kind
        }
    }

    /// 行尾空白字符集合。
    private static func isWhitespace(_ codeUnit: unichar) -> Bool {
        codeUnit == 0x20 || codeUnit == 0x09 || codeUnit == 0x3000
    }

    /// 全文每一行的行尾空白，按位置升序。`skipping` 里的区间（围栏代码块）跳过。
    ///
    /// `skipping` 按**行**判定：某一行与任一区间相交，这一行的行尾空白就不产出
    /// （代码块里的对齐空白是内容，不该被当成脏数据）。
    public static func marks(in text: String, skipping: [NSRange] = []) -> [Mark] {
        let ns = text as NSString
        let length = ns.length
        guard length > 0 else { return [] }

        var out: [Mark] = []
        var lineStart = 0
        while lineStart <= length {
            // 找这一行的换行符：`\n` 或 `\r`（`\r\n` 在下面一起跳掉）。
            var cursor = lineStart
            var contentEnd = length
            var terminated = false
            while cursor < length {
                let unit = ns.character(at: cursor)
                if unit == 0x0A || unit == 0x0D {
                    contentEnd = cursor
                    terminated = true
                    break
                }
                cursor += 1
            }

            // 从行尾往前吃空白。
            var runStart = contentEnd
            while runStart > lineStart, isWhitespace(ns.character(at: runStart - 1)) {
                runStart -= 1
            }
            if runStart < contentEnd, !isSkipped(line: NSRange(location: lineStart, length: contentEnd - lineStart), by: skipping) {
                let run = NSRange(location: runStart, length: contentEnd - runStart)
                out.append(Mark(range: run, kind: kind(of: run, in: ns, terminated: terminated)))
            }

            guard terminated else { break }
            // 跳过换行符：`\r\n` 算一个。
            var next = contentEnd + 1
            if ns.character(at: contentEnd) == 0x0D, next < length, ns.character(at: next) == 0x0A {
                next += 1
            }
            lineStart = next
        }
        return out
    }

    /// 只保留落在 `lineRange` 里的标记（UI 用：只在插入点那一行画）。
    public static func marks(in marks: [Mark], lineRange: NSRange) -> [Mark] {
        marks.filter { NSIntersectionRange($0.range, lineRange).length > 0 }
    }

    /// 硬换行判定：正好 2 个 `U+0020`，且这一行后面还有换行符。
    private static func kind(of run: NSRange, in ns: NSString, terminated: Bool) -> Mark.Kind {
        guard terminated, run.length == 2,
              ns.character(at: run.location) == 0x20,
              ns.character(at: run.location + 1) == 0x20 else { return .redundant }
        return .hardBreak
    }

    /// 这一行是否落在某个跳过区间里。
    private static func isSkipped(line: NSRange, by skipping: [NSRange]) -> Bool {
        guard line.length > 0 else { return false }
        return skipping.contains { NSIntersectionRange($0, line).length > 0 }
    }
}
