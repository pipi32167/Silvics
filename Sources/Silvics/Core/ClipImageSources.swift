import Foundation

/// 图片真实地址的候选规则。
///
/// 正文抽取（`ClipExtractor`）与离线快照内联（`ClipSnapshotInliner`）共用同一份属性表与
/// `srcset` 解析：两处各写一套时，「微信 `data-src` 是真实地址、`src` 只是占位图」这条规则
/// 很容易只修了其中一边。
enum ClipImageSource {

    /// 懒加载站点常把真实地址放在这些属性里，`src` 只是占位图（微信 `rich_pages` 用 `data-src`）。
    ///
    /// 顺序即优先级：先认最明确的懒加载属性，再退回 `srcset` 与 `src`。
    static let lazyAttributes: [String] = [
        "data-src", "data-original", "data-lazy-src", "data-actualsrc",
        "data-original-src", "data-url", "data-echo", "data-lazy", "data-src-large",
        "data-lazyload", "data-lazysrc", "data-lazy-load", "data-original-url",
        "data-ks-lazyload",
    ]

    /// 带候选描述的响应式 / 懒加载集合属性。`srcset` 是标准写法，其余是站点变体。
    static let srcsetAttributes: [String] = [
        "srcset", "imagesrcset", "data-srcset", "data-lazy-srcset",
    ]

    /// 快照内联成功后要去掉的占位标记类。
    ///
    /// 它们会给 `<img>` 挂上灰底 / 转圈加载样式（实测微信 `.js_img_placeholder` /
    /// `.wx_img_placeholder` 用 `background-image` 画 80px 的加载环）。离线快照已经换成真图，
    /// 留着这些类会继续画加载态。
    static let placeholderClasses: Set<String> = [
        "js_img_placeholder", "wx_img_placeholder", "img_loading", "js_img_loading",
    ]

    /// 解析 `srcset` 里的候选地址，按权重从高到低排。
    ///
    /// 权重：`2x` 记 2000、`800w` 记 800，无描述符记 0；同权重保持原顺序。
    /// 这里只拆出地址字符串，协议与可达性由调用方自己的 `absolute` / `imageDestination` 判断，
    /// 所以占位 `data:` 候选会被调用方自然跳过并继续看下一个候选。
    ///
    /// `data:` URI 本身带逗号（`data:image/gif;base64,AAAA 1x`），不能直接按逗号切：
    /// 先读到空白，再把后面的描述符读到下一个逗号。
    static func srcsetURLs(_ raw: String) -> [String] {
        struct Candidate {
            var url: String
            var weight: Double
            var order: Int
        }

        func isSeparator(_ ch: Character) -> Bool {
            ch == " " || ch == "\t" || ch == "\n" || ch == "\r"
        }

        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var index = text.startIndex
        var candidates: [Candidate] = []
        var order = 0

        while index < text.endIndex {
            while index < text.endIndex, isSeparator(text[index]) || text[index] == "," {
                index = text.index(after: index)
            }
            guard index < text.endIndex else { break }

            let urlStart = index
            let isData = text[index...].hasPrefix("data:")
            if isData {
                while index < text.endIndex, !isSeparator(text[index]) {
                    index = text.index(after: index)
                }
            } else {
                while index < text.endIndex, !isSeparator(text[index]), text[index] != "," {
                    index = text.index(after: index)
                }
            }
            let url = String(text[urlStart..<index])

            var descriptor = ""
            if index < text.endIndex, isSeparator(text[index]) {
                let descriptorStart = index
                while index < text.endIndex, text[index] != "," {
                    index = text.index(after: index)
                }
                descriptor = text[descriptorStart..<index]
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if index < text.endIndex, text[index] == "," {
                index = text.index(after: index)
            }
            guard !url.isEmpty else { continue }

            var weight = 0.0
            let firstToken = descriptor
                .split(whereSeparator: { isSeparator($0) })
                .first
                .map { String($0).lowercased() }
            if let token = firstToken {
                if token.hasSuffix("w"), let value = Double(token.dropLast()) {
                    weight = value
                } else if token.hasSuffix("x"), let value = Double(token.dropLast()) {
                    weight = value * 1000
                }
            }
            candidates.append(Candidate(url: url, weight: weight, order: order))
            order += 1
        }
        return candidates
            .sorted { $0.weight != $1.weight ? $0.weight > $1.weight : $0.order < $1.order }
            .map(\.url)
    }
}
