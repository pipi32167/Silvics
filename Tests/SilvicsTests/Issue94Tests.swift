import AppKit
import XCTest
@testable import Silvics

/// issue #94 第 1 条：新建笔记 / 待办之后，当前编辑区里指向它的链接仍是悬空样式
/// （灰色 + 虚线），切到别的笔记再切回来才变成已解析（绿色 + 实线）。
///
/// 根因是一条 if/else：`updateNSView` 先问「外部正文这一轮要不要写进视图」，
/// 答案是「不用」就整块跳过样式重排。新建之后正文一个字没改、`bodyRevision` 却加了一，
/// `syncExternalText` 走「内容一样就别动」的早退（那条早退必须留着：`applyExternalText`
/// 会清撤销栈，白丢 ⌘Z），于是已经变了的 `resolvedKeys` 没人理，链接停在灰色虚线。
///
/// 用例分两层：
/// - `EditorStyleRefresh.needsRestyle`：正文没变时，哪些外部输入变了该重排（纯函数）。
/// - 真编辑器：换一份 `parent`（新的 `resolvedKeys`）再调 `syncEditorState`（`updateNSView`
///   同一条路），断言 `[[test]]` 当场从虚线变实线、从悬空色变链接色。
@MainActor
final class Issue94Tests: XCTestCase {

    // MARK: - 夹具

    private func snapshot(
        resolvedKeys: Set<String> = [],
        mentions: [MentionDecoration] = [],
        appearance: AppearanceSettings = AppearanceSettings(),
        fontRevision: Int = 0,
        taskTable: TaskRowTable? = nil
    ) -> EditorStyleSnapshot {
        EditorStyleSnapshot(
            resolvedKeys: resolvedKeys,
            mentions: mentions,
            appearance: appearance,
            fontRevision: fontRevision,
            taskTable: taskTable
        )
    }

    private func makeView(text: String, resolvedKeys: Set<String>, revision: Int) -> NoteEditorView {
        NoteEditorView(
            initialText: text,
            text: text,
            textRevision: revision,
            resolvedKeys: resolvedKeys,
            mentions: [],
            appearance: AppearanceSettings(),
            editable: true,
            rendersWikiLinks: true,
            onChange: { _ in },
            completionProvider: { _, _ in [] },
            onRequestNewNote: nil,
            onOpenLink: { _ in }
        )
    }

    private func makeEditor(
        text: String
    ) -> (textView: EditorTextView, window: NSWindow, coordinator: NoteEditorView.Coordinator) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 360),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 520, height: 360))
        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = false
        textView.frame = NSRect(x: 0, y: 0, width: 520, height: 360)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 28, height: 24)
        scrollView.documentView = textView
        window.contentView = scrollView
        textView.string = text

        let view = makeView(text: text, resolvedKeys: [], revision: 1)
        let coordinator = view.makeCoordinator()
        coordinator.wire(textView: textView)
        coordinator.attach(textView: textView, scrollView: scrollView)
        coordinator.restyle(force: true)
        window.makeKeyAndOrderFront(nil)
        textView.layoutSubtreeIfNeeded()
        return (textView, window, coordinator)
    }

    /// `[[test]]` 里 `test` 的那几个字符（不含方括号）。
    private let titleRange = NSRange(location: 6, length: 4)
    private let text = "今天读 [[test]]"

    private func underline(at index: Int, in textView: EditorTextView) -> NSUnderlineStyle {
        let attributes = textView.textStorage?.attributes(at: index, effectiveRange: nil) ?? [:]
        let raw = attributes[.underlineStyle] as? Int ?? 0
        return NSUnderlineStyle(rawValue: raw)
    }

    private func foreground(at index: Int, in textView: EditorTextView) -> NSColor? {
        let attributes = textView.textStorage?.attributes(at: index, effectiveRange: nil) ?? [:]
        return attributes[.foregroundColor] as? NSColor
    }

    // MARK: - 判定：正文没变，外部输入变了也要重排

    /// 这条就是 bug 本身：正文一样、`bodyRevision` 加了一，解析目标集合换了。
    func testUnchangedTextRestylesWhenResolvedKeysChange() {
        let applied = snapshot()
        let incoming = snapshot(resolvedKeys: [TextNormalizer.key("test")])

        XCTAssertTrue(
            EditorStyleRefresh.needsRestyle(textSync: .unchanged, applied: applied, incoming: incoming),
            "新建笔记后正文没变、解析结果变了：不重排的话链接停在悬空样式（issue #94）"
        )
    }

    /// 新建待办：`taskRowTable` 换了，悬空任务行要当场变成复选框那一行。
    func testUnchangedTextRestylesWhenTaskTableChanges() {
        let applied = snapshot()
        let incoming = snapshot(taskTable: .empty)

        XCTAssertTrue(EditorStyleRefresh.needsRestyle(
            textSync: .unchanged, applied: applied, incoming: incoming
        ), "任务表变了（建 / 改名 / 改状态）要重排，与 issue #94 同一条根因")
    }

    /// 提及、外观、字体装完都要重排：与原来的逐项比较等价。
    func testUnchangedTextRestylesForMentionsAppearanceAndFont() {
        let applied = snapshot()
        var mentions = applied
        mentions.mentions = [MentionDecoration(range: NSRange(location: 0, length: 2), title: "今")]
        var appearance = applied
        appearance.appearance.bodySize += 1
        var font = applied
        font.fontRevision = 3

        for incoming in [mentions, appearance, font] {
            XCTAssertTrue(
                EditorStyleRefresh.needsRestyle(textSync: .unchanged, applied: applied, incoming: incoming),
                "外部输入变了就要重排：\(incoming)"
            )
        }
    }

    /// 正文被整体替换时不必再排：`applyExternalText` 已经排过一遍。
    func testReplacedTextIsNotRestyledTwice() {
        XCTAssertFalse(EditorStyleRefresh.needsRestyle(
            textSync: .replaced,
            applied: snapshot(),
            incoming: snapshot(resolvedKeys: [TextNormalizer.key("test")])
        ))
    }

    /// 什么都没变：不排。别把这条优化改回「每次 updateNSView 都整篇重排」。
    func testNothingChangedDoesNotRestyle() {
        XCTAssertFalse(EditorStyleRefresh.needsRestyle(
            textSync: .none, applied: snapshot(), incoming: snapshot()
        ))
        XCTAssertFalse(EditorStyleRefresh.needsRestyle(
            textSync: .unchanged, applied: snapshot(), incoming: snapshot()
        ))
    }

    // MARK: - 真编辑器：样式当场刷新

    /// 旧代码上这条会红：`syncEditorState` 走「外部正文没变」的早退，
    /// `[[test]]` 留在灰色虚线，要重建视图才变绿。
    func testResolvedKeysRefreshLinkStyleWithoutReplacingText() {
        let (textView, _, coordinator) = makeEditor(text: text)

        XCTAssertEqual(
            underline(at: titleRange.location, in: textView),
            [.single, .patternDash],
            "建之前是悬空样式：虚线"
        )
        XCTAssertEqual(foreground(at: titleRange.location, in: textView), Theme.danglingText)
        let restylesBefore = coordinator.restyleCount

        // 新建笔记之后：正文一样、`bodyRevision` 加了一、`resolvedKeys` 多了一条。
        let updated = makeView(text: text, resolvedKeys: [TextNormalizer.key("test")], revision: 2)
        coordinator.parent = updated
        coordinator.syncEditorState()

        XCTAssertGreaterThan(coordinator.restyleCount, restylesBefore, "正文没变也要重排样式")
        XCTAssertEqual(underline(at: titleRange.location, in: textView), .single, "已解析：实线")
        XCTAssertEqual(foreground(at: titleRange.location, in: textView), Theme.linkText)
        XCTAssertEqual(textView.string, text, "重排不许改正文一个字")
    }

    /// 正文一个字没变时不能调 `applyExternalText`：它清撤销栈，⌘Z 会白丢（issue #35）。
    func testUnchangedTextKeepsUndoStack() {
        let (textView, _, coordinator) = makeEditor(text: text)
        textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        textView.insertText("！", replacementRange: textView.selectedRange())
        let typed = textView.string

        let updated = makeView(text: typed, resolvedKeys: [TextNormalizer.key("test")], revision: 2)
        coordinator.parent = updated
        coordinator.syncEditorState()

        XCTAssertEqual(textView.string, typed)
        XCTAssertTrue(coordinator.canUndo, "撤销栈要留着（不能走 `applyExternalText`）")
    }
}
