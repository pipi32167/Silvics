import AppKit
import XCTest
@testable import Silvics

/// issue #58 R2：光标落进行内标记那一段时，标记既要露回原宽，也要恢复成那一段正文的字号。
///
/// 根因：`applyInlineMarks` 的 hide 分支把标记压到 0.1 pt 字号，show 分支只撤 `.kern`。
/// 撤 kern 只还原来宽度，字号仍是 0.1 pt —— 光标移进来之后标记照样看不见，
/// `![本地图片](attachments/…)` 那一行看起来还是空白（取证：R2-source-zoom.png）。
///
/// 用例全部走「光标先停别段、再挪进目标段」这条路径（`textViewDidChangeSelection`
/// → `refreshSyntaxMarksForCaret`）：整篇 `restyle` 会从 `Theme.baseAttributes()` 重铺，
/// 字号本来就对，测不出这个缺陷。
final class Issue58InlineMarkRevealTests: XCTestCase {

    /// 造一个真编辑器：光标先停在末段，第一段的标记处于渲染态（已压到 0.1 pt）。
    @MainActor
    private func makeEditor(_ text: String) -> EditorTextView {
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
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)
        // 光标落在末段：第一段的标记按渲染态压宽。
        let last = (text as NSString).range(of: "光标放这一段")
        textView.setSelectedRange(NSRange(location: last.location, length: 0))
        coordinator.restyle(force: true)
        return textView
    }

    private func font(_ textView: EditorTextView, at location: Int) -> NSFont? {
        textView.textStorage?.attribute(.font, at: location, effectiveRange: nil) as? NSFont
    }

    /// 光标挪进标记所在那一段后，标记的字号要等于该段正文的字号。
    ///
    /// - Parameters:
    ///   - marker: 要量的标记原文（`**`、`` ` ``、`![`、`[`）。
    ///   - bodySample: 同一段里第一个可见字符的原文，用它取「该段正文的字号」。
    @MainActor
    private func assertMarkerTakesParagraphFont(
        text: String,
        marker: String,
        bodySample: String,
        _ message: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let textView = makeEditor(text)
        let ns = text as NSString
        let markerRange = ns.range(of: marker)
        let sampleRange = ns.range(of: bodySample)
        XCTAssertNotEqual(markerRange.location, NSNotFound, "正文里没有「\(marker)」", file: file, line: line)
        XCTAssertNotEqual(sampleRange.location, NSNotFound, "正文里没有「\(bodySample)」", file: file, line: line)

        let hidden = font(textView, at: markerRange.location)
        XCTAssertEqual(
            hidden?.pointSize ?? -1, 0.1, accuracy: 0.001,
            "前置：\(message) —— 光标在别段时标记应被压到 0.1 pt", file: file, line: line
        )

        // 走真链路：选区变化 → `textViewDidChangeSelection` → `refreshSyntaxMarksForCaret`。
        textView.setSelectedRange(NSRange(location: sampleRange.location + 1, length: 0))

        let bodyFont = font(textView, at: sampleRange.location)
        let markerFont = font(textView, at: markerRange.location)
        XCTAssertEqual(
            markerFont?.pointSize ?? -1, bodyFont?.pointSize ?? -2, accuracy: 0.001,
            "\(message) —— 标记要恢复成该段正文的字号（\(bodyFont?.pointSize ?? -2) pt）",
            file: file, line: line
        )
        XCTAssertGreaterThan(
            markerFont?.pointSize ?? 0, 1,
            "\(message) —— 标记不能停在压宽时的 0.1 pt", file: file, line: line
        )
    }

    @MainActor
    func testBoldMarkerTakesBodyFont() {
        assertMarkerTakesParagraphFont(
            text: "**加粗字** 后面跟正文\n\n光标放这一段",
            marker: "**",
            bodySample: "加粗字",
            "粗体定界符"
        )
    }

    @MainActor
    func testItalicMarkerTakesBodyFont() {
        assertMarkerTakesParagraphFont(
            text: "*斜体字* 后面跟正文\n\n光标放这一段",
            marker: "*",
            bodySample: "斜体字",
            "斜体定界符"
        )
    }

    @MainActor
    func testInlineCodeBacktickTakesCodeFont() {
        assertMarkerTakesParagraphFont(
            text: "行内 `let x = 1` 代码\n\n光标放这一段",
            marker: "`",
            bodySample: "let",
            "行内代码反引号"
        )
    }

    @MainActor
    func testImageMarkersTakeBodyFont() {
        assertMarkerTakesParagraphFont(
            text: "![本地图片](attachments/n-1/a.png)\n\n光标放这一段",
            marker: "![",
            bodySample: "本地图片",
            "图片 `![`"
        )
    }

    @MainActor
    func testImageTailTakesBodyFont() {
        assertMarkerTakesParagraphFont(
            text: "![本地图片](attachments/n-1/a.png)\n\n光标放这一段",
            marker: "](",
            bodySample: "本地图片",
            "图片 `](路径)`"
        )
    }

    @MainActor
    func testLinkMarkersTakeBodyFont() {
        assertMarkerTakesParagraphFont(
            text: "[链接文字](https://example.com) 后面跟正文\n\n光标放这一段",
            marker: "[",
            bodySample: "链接文字",
            "链接 `[`"
        )
    }

    /// 标记落在标题里：字号是标题字号，不能退回正文字号。
    @MainActor
    func testHeadingBoldMarkerTakesHeadingFont() {
        let text = "# **加粗标题**\n\n光标放这一段"
        assertMarkerTakesParagraphFont(
            text: text,
            marker: "**",
            bodySample: "加粗标题",
            "标题里的粗体定界符"
        )
        // 标题字号必须真的比正文大，否则上面的「等于该段字号」是空断言。
        let textView = makeEditor(text)
        let sample = (text as NSString).range(of: "加粗标题")
        textView.setSelectedRange(NSRange(location: sample.location + 1, length: 0))
        XCTAssertGreaterThan(
            font(textView, at: sample.location)?.pointSize ?? 0, Theme.bodyFont.pointSize,
            "前置：标题字号应大于正文字号"
        )
    }
}
