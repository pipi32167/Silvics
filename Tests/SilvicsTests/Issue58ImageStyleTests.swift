import AppKit
import XCTest
@testable import Silvics

/// issue #58 R2：剪藏里的本地图片显示成原始 Markdown。
///
/// 根因：`MarkdownStyler` 的 collector 只收 `Link`，不收 `Image`，
/// 于是 `![alt](url)` 不在 spans 里，`![` 与 `](url)` 也不会被压宽。
/// 修法是把 `Image` 也收进 `spans.images`，头部按两个字符（`![`）压。
///
/// 四条写法各一条用例：远程 URL、本地相对路径、尖括号 `<url>`、带标题。
final class Issue58ImageStyleTests: XCTestCase {

    /// `image` 是整段 `![alt](…)` 原文；`alt` 是它里面的说明文字，`tail` 是尾部定界符原文。
    private func assertHidden(_ text: String, image: String, alt: String, tail: String) {
        let spans = MarkdownStyler.analyze(text)
        let ns = text as NSString
        let whole = ns.range(of: image)
        XCTAssertEqual(spans.images.count, 1, "图片没收进 spans：\(text)")
        XCTAssertEqual(spans.images.first, whole, "图片区间应覆盖整段 `![alt](…)`")

        let marks = MarkdownStyler.inlineSyntaxMarks(in: text, spans: spans, links: [])
        // 光标在别处（`caret: nil`）时，定界符应当全被压。
        let split = MarkdownStyler.splitInline(marks, caret: nil)
        XCTAssertTrue(split.show.isEmpty)
        let hidden = split.hide.sorted { $0.location < $1.location }
        XCTAssertEqual(hidden.first, NSRange(location: whole.location, length: 2), "`![` 要一起压掉")
        XCTAssertEqual(hidden.last, ns.range(of: tail), "尾巴 `](…)` 要压到图片结尾")
        // 剩下的可见部分只有 alt 文字。
        let hiddenLength = hidden.reduce(0) { $0 + $1.length }
        XCTAssertEqual(whole.length - hiddenLength, (alt as NSString).length, "压完只剩 alt 文字")
    }

    func testRemoteURLImageCollapses() {
        assertHidden("前言 ![示意图](https://example.com/a.png) 后记",
                     image: "![示意图](https://example.com/a.png)",
                     alt: "示意图",
                     tail: "](https://example.com/a.png)")
    }

    func testRelativePathImageCollapses() {
        // 剪藏落盘后的本地路径（C2 改成的形态）。
        assertHidden("前言 ![示意图](attachments/n-42/5f2c1d.png) 后记",
                     image: "![示意图](attachments/n-42/5f2c1d.png)",
                     alt: "示意图",
                     tail: "](attachments/n-42/5f2c1d.png)")
    }

    func testAngleBracketURLImageCollapses() {
        assertHidden("前言 ![示意图](<https://example.com/a b.png>) 后记",
                     image: "![示意图](<https://example.com/a b.png>)",
                     alt: "示意图",
                     tail: "](<https://example.com/a b.png>)")
    }

    func testTitledImageCollapses() {
        assertHidden("前言 ![示意图](https://example.com/a.png \"说明\") 后记",
                     image: "![示意图](https://example.com/a.png \"说明\")",
                     alt: "示意图",
                     tail: "](https://example.com/a.png \"说明\")")
    }

    /// 光标落在图片那一行时，定界符要露回原文（`![` 与 `](url)` 恢复原宽）。
    func testCaretInImageLineRevealsSource() {
        let text = "前言 ![示意图](attachments/n-42/5f2c1d.png) 后记"
        let spans = MarkdownStyler.analyze(text)
        let ns = text as NSString
        let image = ns.range(of: "![示意图]")
        let marks = MarkdownStyler.inlineSyntaxMarks(in: text, spans: spans, links: [])

        // 光标停在图片区间里（`![` 之后）。
        let split = MarkdownStyler.splitInline(marks, caret: NSRange(location: image.location + 1, length: 0))
        XCTAssertEqual(split.show.count, 2, "`![` 与 `](url)` 都要露出来")
        XCTAssertTrue(split.hide.isEmpty)
    }

    // MARK: - 编辑区链路

    /// 光标在别的段落时，图片那行的定界符被压宽（字号 0.1 pt），alt 文字是链接色。
    @MainActor
    func testRenderedImageKeepsOnlyAltText() {
        let text = """
        ![示意图](attachments/n-42/5f2c1d.png)
        这一行放光标
        """
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 260),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 460, height: 260))
        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = false
        textView.frame = NSRect(x: 0, y: 0, width: 460, height: 260)
        textView.textContainer?.widthTracksTextView = true
        scrollView.documentView = textView
        window.contentView = scrollView
        textView.string = text

        let parent = NoteEditorView(
            initialText: text,
            text: text,
            resolvedKeys: [],
            mentions: [],
            appearance: AppearanceSettings(),
            editable: true,
            rendersWikiLinks: true,
            onChange: { _ in },
            completionProvider: { _, _ in [] },
            onCreateNote: { _ in nil },
            onOpenLink: { _ in }
        )
        let coordinator = parent.makeCoordinator()
        coordinator.wire(textView: textView)
        coordinator.attach(textView: textView, scrollView: scrollView)
        // 光标落在第二行：图片行不是「光标段落」，按渲染态压宽。
        textView.setSelectedRange(NSRange(location: (text as NSString).range(of: "这一行").location, length: 0))
        coordinator.restyle(force: true)

        let storage = textView.textStorage!
        let headFont = storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        XCTAssertEqual(headFont?.pointSize ?? 99, 0.1, accuracy: 0.001, "`![` 应被压到 0.1 pt")
        let alt = (text as NSString).range(of: "示意图")
        let altColor = storage.attribute(.foregroundColor, at: alt.location, effectiveRange: nil) as? NSColor
        XCTAssertEqual(altColor, Theme.linkText, "alt 文字按链接色画")
        let tail = (text as NSString).range(of: "](")
        let tailFont = storage.attribute(.font, at: tail.location, effectiveRange: nil) as? NSFont
        XCTAssertEqual(tailFont?.pointSize ?? 99, 0.1, accuracy: 0.001, "`](路径)` 也要压掉")
    }
}
