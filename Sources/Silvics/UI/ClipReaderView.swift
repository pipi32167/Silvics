import AppKit
import SwiftUI

/// 剪藏阅读视图。三档（issue #119）：
///
/// - **阅读版**：Typora 式只读渲染正文（只读时整篇按渲染态显示，不解析 `[[ ]]`，待办框不给点）。
/// - **原版**：离线读取 `attachments/<note.id>/original.html`，交给 `ClipSnapshotView` 隔离只读展示。
/// - **Markdown**：正文源文（`showsSource`），可选中复制；编辑仍走同一个编辑会话。
///
/// 正文能不能写、存不存，全看 AppState 上的编辑会话（`isEditingClipBody` /
/// `beginClipBodyEdit` / `endClipBodyEdit`）：视图自己的 `@State` 会随重建丢掉，
/// 存不存得下去就成了运气（issue #62）。档位也一样存在 `AppState.clipReadingMode`，
/// 跟着当前这一篇走（`syncClipReadingMode(for:)`），不放在视图里。
struct ClipReaderView: View {
    @EnvironmentObject private var app: AppState
    let note: Note
    var isOutlineVisible = false
    /// 是否画顶部的来源条。新版窗口把来源与「原文 / 编辑正文」搬到标题块，这里只留正文。
    var showsSourceBar = true
    /// 纸面底色。nil 用系统的 `textBackgroundColor`（旧窗口中栏）。
    var paperColor: NSColor? = nil
    /// 正文可见宽（新版窗口的标题块按它与正文共用列几何）。
    var onViewportWidthChange: ((CGFloat) -> Void)? = nil
    /// 精修稿字阶（原版提示卡与三档控件用）。旧窗口传 false。
    var refined: Bool = false

    /// 编辑器报上来的正文可见宽（`onViewportWidthChange`）。Markdown 档提示行按它与
    /// `EditorColumnLayout` 对齐正文左缘（issue #119）。未报上来前为 0（退回基础留白）。
    @State private var bodyViewport: CGFloat = 0

    /// 这一篇当前生效的档位。档位只属于当前这一篇：不属于这一篇时按设置里的默认档算，
    /// 免得 `AppState.current` 还没切换完的那一帧把上一篇的档位画到这一篇上。
    private var mode: ClipReadingMode {
        app.clipReadingModeNoteID == note.id ? app.clipReadingMode : app.clipSettings.defaultReadingMode
    }

    /// 当前显示的正文：编辑态是草稿（`clipDraftBody`），否则是落库正文。
    /// 提示行列几何要读它：编辑中新增 / 删掉宽表时列宽会立即变，读旧 `note.body` 会错位。
    private var visibleBody: String {
        app.isEditingClipBody ? app.clipDraftBody : note.body
    }

    var body: some View {
        VStack(spacing: 0) {
            if showsSourceBar {
                ClipReaderMetaBar(note: note, refined: refined)
                Divider()
            }
            if mode == .original {
                ClipOriginalPane(note: note, refined: refined)
                    .id(note.id)
            } else {
                // 阅读版与 Markdown 共用同一个编辑器实例（`showsSource` 只改画法）：
                // 切档不重建视图，撤销栈与选区都留着（issue #119）。
                // 提示行始终在位，只换高度：加 / 删兄弟视图会换掉下面编辑器的结构身份，
                // 那样一切档就重建 NSTextView，撤销栈没了。
                // 旧窗口左侧大纲打开时，提示行跟着编辑器一起往右让（实际配置，同 `OutlinedEditorView`）。
                sourceHint(outlineOffset: ClipMarkdownHintGeometry.outlineOffset(
                    outlineVisible: isOutlineVisible,
                    outlineSide: app.appearance.outlineSide
                ))
                OutlinedEditorView(editor: editor(showsSource: mode == .markdown), isOutlineVisible: isOutlineVisible)
                    .id("\(note.id)-\(app.isEditingClipBody)")
            }
        }
        // 三档只读翻页（issue #115）：窗口级监听 Space / Shift+Space（列表选中后自然阅读）。
        // 编辑 / 组字 / 按钮 / 搜索 / 批注 / AI 焦点由 `ClipReaderPaging` 让回原行为。
        .background(ClipReaderKeyMonitor(isEditing: app.isEditingClipBody))
        .onDisappear { app.endClipBodyEdit() }
    }

    // MARK: - 正文

    /// Markdown 档的一行说明：说清楚现在看到的是源文、能不能改。
    /// 阅读版时高度压成 0（不在正文上方留空行）。
    ///
    /// 位置与正文左缘对齐：用 `ClipMarkdownHintGeometry`（与精修稿标题块同一份
    /// `EditorColumnLayout` 算术），旧窗口左大纲打开时再加上大纲栏的布局宽（`EditorOutlineLayout`，
    /// 与大纲视图同源），不猜窗口偏移。放在 `OutlinedEditorView` 外面、左缩到正文列左缘；
    /// 常驻只换高度，不改变编辑器实例身份。
    private func sourceHint(outlineOffset: CGFloat) -> some View {
        let shows = mode == .markdown
        // 正文列自己的内缩（viewport 算出来的）。左大纲在编辑器外侧，只加到左缩上，
        // 右缩仍按正文列的内缩（两边都加会把正文宽的提示行挤成 0 宽）。
        let insets = ClipMarkdownHintGeometry.insets(
            body: visibleBody,
            appearance: app.appearance,
            viewport: bodyViewport,
            outlineOffset: outlineOffset
        )
        return HStack(spacing: Tokens.Space.sm) {
            Text(app.isEditingClipBody
                 ? ClipReadingModeCopy.markdownEditingHint
                 : ClipReadingModeCopy.markdownReadOnlyHint)
                .font(.system(size: Tokens.TypeScale.label.size))
                .foregroundStyle(Tokens.ink2)
                .accessibilityIdentifier("clip-markdown-hint")
            Spacer(minLength: 0)
        }
        .padding(.leading, insets.leading)
        .padding(.trailing, insets.trailing)
        .padding(.vertical, shows ? Tokens.Space.xs : 0)
        .frame(height: shows ? nil : 0, alignment: .top)
        .clipped()
        .opacity(shows ? 1 : 0)
        .background(paperColor.map { Color(nsColor: $0) } ?? Tokens.paper)
        .accessibilityHidden(!shows)
    }

    /// 正文编辑器。`showsSource` 只改「怎么画」，正文、撤销栈、选区规则都不动。
    private func editor(showsSource: Bool) -> NoteEditorView {
        var editor = NoteEditorView(
            initialText: note.body,
            text: app.isEditingClipBody ? app.clipDraftBody : note.body,
            // 剪藏正文只靠 `updatedAt` 当外部改写的版本号：库里改了正文，读视图跟着重画。
            textRevision: Int(truncatingIfNeeded: note.updatedAt),
            liveText: { app.isEditingClipBody ? app.clipDraftBody : note.body },
            resolvedKeys: app.resolvedKeys,
            mentions: [],
            annotationAnchors: app.annotationAnchors(forSource: note.id),
            annotationItems: AnnotationEditorBridge.items(app: app, sourceId: note.id),
            annotationSourceId: note.id,
            annotationSourceTitle: note.title,
            annotationActions: AnnotationEditorBridge.actions(app: app),
            appearance: app.appearance,
            fontRevision: app.fontRevision,
            editable: app.isEditingClipBody,
            rendersWikiLinks: false,
            vaultURL: app.vaultURL,
            // 只读态编辑器不报 `onChange`，不必再判一次编辑态。
            onChange: { app.clipDraftBody = $0 },
            completionProvider: { _, _ in [] },
            onRequestNewNote: nil,
            onOpenLink: { _ in },
            onCompletionVisibilityChange: { _ in },
            paperColor: paperColor,
            showsSource: showsSource,
            // 剪藏阅读版与大纲支持 1–6 级标题（issue #115）；概念笔记与日记仍是 S03（1–3 级）。
            maxHeadingLevel: MarkdownStyler.clipMaxHeadingLevel,
            // 只读态 Space / Shift+Space 翻页（issue #115）；编辑态不接管。
            readOnlyPagingEnabled: true,
            onToggleSourceModeRequest: {
                // 剪藏的 `⌘/`：三档档位是唯一真相（阅读版 ↔ Markdown）。
                app.enterClipReadingMode(ClipReadingModeShortcut.toggled(mode))
            },
            onTextSelection: { text in app.captureAutoQuote(text) },
            onViewportWidthChange: { width in
                // 提示行的列几何跟正文可见宽走（issue #119）。外部回调（精修稿标题块）照旧。
                if abs(width - bodyViewport) > 0.5 { bodyViewport = width }
                onViewportWidthChange?(width)
            }
        )
        // 批注引文 / 「回到原文」跳进只读的剪藏阅读版时，把选区落到引文上（issue #120）。
        editor.outlineJump = app.annotationJump
        return editor
    }
}

/// 旧窗口顶部的来源条（issue #119）：来源 / 日期、三档控件、原文 / 编辑正文。
///
/// 宽到摆得下一行就一行（与 issue #62 的版式一致）；窄到固定项 + 最少来源文字放不下时
/// 折成两行（来源一行；三档 + 原文 + 编辑正文一行）—— 旧窗口编辑栏最小 320 pt 时也不裁切、不重叠。
/// 用 `ViewThatFits` 按可用宽随内容自适应，不按窗口宽硬编码。
struct ClipReaderMetaBar: View {
    @EnvironmentObject private var app: AppState
    let note: Note
    var refined: Bool = false

    private var meta: [String: String] { note.metaFields }
    private var site: String { meta[ClipFields.site] ?? "" }
    private var author: String { meta[ClipFields.author] ?? "" }
    private var url: String { meta[ClipFields.url] ?? "" }
    private var published: String { meta[ClipFields.published] ?? "" }

    private var mode: ClipReadingMode {
        app.clipReadingModeNoteID == note.id ? app.clipReadingMode : app.clipSettings.defaultReadingMode
    }

    private var source: String {
        [site, author].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            singleLine
            twoLines
        }
        .font(.system(size: Tokens.TypeScale.label.size))
        .padding(.horizontal, Tokens.Space.lg)
        .padding(.vertical, Tokens.Space.sm)
        .background(Tokens.paper)
    }

    /// 宽版：来源 + 日期 + 三档 + 原文 / 编辑正文同在一行。
    private var singleLine: some View {
        HStack(spacing: Tokens.Space.md) {
            sourceAndDate
            ClipReadingModeControl(refined: refined)
            Spacer(minLength: 0)
            actions
        }
    }

    /// 窄版（旧窗口编辑栏最窄 320 pt）：来源一行，三档与动作另一行，都不裁切。
    private var twoLines: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.sm) {
            HStack(spacing: Tokens.Space.md) {
                sourceAndDate
                Spacer(minLength: 0)
            }
            HStack(spacing: Tokens.Space.md) {
                ClipReadingModeControl(refined: refined)
                Spacer(minLength: 0)
                actions
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var sourceAndDate: some View {
        if !source.isEmpty {
            Text(source)
                .foregroundStyle(Tokens.ink2)
                .lineLimit(1)
                .help(source)
        }
        if !published.isEmpty {
            Text(published)
                .foregroundStyle(Tokens.ink2)
                .lineLimit(1)
                .help(published)
        }
    }

    @ViewBuilder
    private var actions: some View {
        if !url.isEmpty, let link = URL(string: url) {
            Link(destination: link) {
                Label("原文", systemImage: "arrow.up.right.square")
                    .foregroundStyle(Tokens.accent)
            }
            .fixedSize()
            .help("在浏览器里打开原文（联网）。离线排版看「原版」。")
        }
        Button {
            if app.isEditingClipBody {
                app.endClipBodyEdit()
            } else {
                app.beginClipBodyEdit()
            }
        } label: {
            Label(
                app.isEditingClipBody ? "完成编辑" : "编辑正文",
                systemImage: app.isEditingClipBody ? "checkmark" : "pencil"
            )
            .foregroundStyle(Tokens.ink2)
        }
        .buttonStyle(.borderless)
        .fixedSize()
        .disabled(mode == .original)
        .help(mode == .original
              ? "原版是离线只读快照。切到阅读版或 Markdown 再编辑正文。"
              : "剪藏正文默认只读。修正抽取错误时才需要打开编辑。")
        .accessibilityIdentifier("clip-body-edit")
    }
}

// MARK: - 三档只读翻页（issue #115）

/// 剪藏三档只读的翻页入口：Space 向下、Shift+Space 向上，每次 85% 视口，到边界停住。
///
/// 监听器装在 `ClipReaderView` 上（窗口内局部）：焦点在列表里也能翻正文（列表选中后自然阅读）。
/// 下列焦点一律让回原行为，不抢键：
/// - 编辑中的正文（`isEditing` 或可编辑 `NSTextView`）：空格要能输入；
/// - 中文组字（`hasMarkedText`）：空格是选字候选；
/// - 按钮 / 分段控件 / 开关等控件（`NSButton` / `NSSegmentedControl` / `accessibilityRole` 为按钮类）；
/// - 搜索框 / AI 输入框 / 批注浮层：都是输入控件或别的窗口，事件不归这里。
@MainActor
enum ClipReaderPaging {

    /// 处理一次窗口内的键盘事件。返回 `nil` = 已消费（翻页或到底停住）；返回原事件 = 不拦。
    static func handle(_ event: NSEvent, in window: NSWindow, isEditing: Bool) -> NSEvent? {
        guard !isEditing, event.window === window,
              let direction = ClipPageKeyEvent.direction(for: event),
              canStartPaging(in: window) else { return event }
        if let reader = readerTextView(in: window), reader.pageScroll(direction) {
            return nil
        }
        if let snapshot = snapshotWebView(in: window), snapshot.pageScroll(direction) {
            return nil
        }
        return event
    }

    /// 当前第一响应者是否适合接翻页键（编辑 / 组字 / 控件一律不接）。
    static func canStartPaging(in window: NSWindow) -> Bool {
        guard let responder = window.firstResponder else { return true }
        if let client = responder as? NSTextInputClient, client.hasMarkedText() { return false }
        if let text = responder as? NSTextView {
            if text.isEditable || text.hasMarkedText() || (text as? EditorTextView)?.isComposingText == true {
                return false
            }
            if let editor = text as? EditorTextView { return editor.readOnlyPagingEnabled && !editor.isEditable }
            return false
        }
        if responder is NSTextField || responder is NSSearchField { return false }
        if isButtonLike(responder) { return false }
        return true
    }

    /// 按钮 / 分段控件 / 开关等「按 Space 应该激活它」的控件。
    static func isButtonLike(_ responder: NSResponder) -> Bool {
        if responder is NSButton || responder is NSSegmentedControl || responder is NSSwitch { return true }
        if let view = responder as? NSView, let accessibilityRole = view.accessibilityRole() {
            switch accessibilityRole {
            case .button, .radioButton, .checkBox, .popUpButton, .menuButton, .slider:
                return true
            default:
                break
            }
        }
        return false
    }

    /// 窗口里的剪藏正文编辑器（只认 `readOnlyPagingEnabled` 的那一个，AI 气泡等不认）。
    static func readerTextView(in window: NSWindow) -> EditorTextView? {
        guard let root = window.contentView else { return nil }
        return findEditor(in: root)
    }

    /// 窗口里的原版快照视图（只认隔离的 `ClipSnapshotWebView`）。
    static func snapshotWebView(in window: NSWindow) -> ClipSnapshotWebView? {
        guard let root = window.contentView else { return nil }
        return findSnapshot(in: root)
    }

    private static func findEditor(in view: NSView) -> EditorTextView? {
        // 隐藏页签 / 卸下的视图不参与：其它模式留下的只读编辑器不能抢当前正文的翻页。
        guard !view.isHiddenOrHasHiddenAncestor else { return nil }
        if let editor = view as? EditorTextView, editor.readOnlyPagingEnabled { return editor }
        for sub in view.subviews {
            if let found = findEditor(in: sub) { return found }
        }
        return nil
    }

    private static func findSnapshot(in view: NSView) -> ClipSnapshotWebView? {
        guard !view.isHiddenOrHasHiddenAncestor else { return nil }
        if let snapshot = view as? ClipSnapshotWebView { return snapshot }
        for sub in view.subviews {
            if let found = findSnapshot(in: sub) { return found }
        }
        return nil
    }
}

/// 窗口级键盘监听（局部，不进入全局事件流）。与 `AIComposerKeyMonitor` 同一套写法：
/// 只处理本视图所在窗口的 keyDown，先于第一响应者拿到空格键。
private struct ClipReaderKeyMonitor: NSViewRepresentable {
    let isEditing: Bool

    func makeNSView(context: Context) -> MonitorView { MonitorView() }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.isEditing = isEditing
    }

    final class MonitorView: NSView {
        private var monitor: Any?
        var isEditing = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window else { return event }
                return MainActor.assumeIsolated {
                    ClipReaderPaging.handle(event, in: window, isEditing: self.isEditing)
                }
            }
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
    }
}
