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

    private var meta: [String: String] { note.metaFields }
    private var site: String { meta[ClipFields.site] ?? "" }
    private var author: String { meta[ClipFields.author] ?? "" }
    private var url: String { meta[ClipFields.url] ?? "" }
    private var published: String { meta[ClipFields.published] ?? "" }

    /// 这一篇当前生效的档位。档位只属于当前这一篇：不属于这一篇时按设置里的默认档算，
    /// 免得 `AppState.current` 还没切换完的那一帧把上一篇的档位画到这一篇上。
    private var mode: ClipReadingMode {
        app.clipReadingModeNoteID == note.id ? app.clipReadingMode : app.clipSettings.defaultReadingMode
    }

    var body: some View {
        VStack(spacing: 0) {
            if showsSourceBar {
                metaBar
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
                sourceHint
                OutlinedEditorView(editor: editor(showsSource: mode == .markdown), isOutlineVisible: isOutlineVisible)
                    .id("\(note.id)-\(app.isEditingClipBody)")
            }
        }
        .onDisappear { app.endClipBodyEdit() }
    }

    // MARK: - 来源行

    private var metaBar: some View {
        let source = [site, author].filter { !$0.isEmpty }.joined(separator: " · ")
        return HStack(spacing: Tokens.Space.md) {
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
            ClipReadingModeControl(refined: refined)
            Spacer(minLength: 0)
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
        .font(.system(size: Tokens.TypeScale.label.size))
        .padding(.horizontal, Tokens.Space.lg)
        .padding(.vertical, Tokens.Space.sm)
        .background(Tokens.paper)
    }

    // MARK: - 正文

    /// Markdown 档的一行说明：说清楚现在看到的是源文、能不能改。
    /// 阅读版时高度压成 0（不在正文上方留空行）。
    ///
    /// 位置与正文左缘对齐：用 `ClipMarkdownHintGeometry.leadingInset`（与精修稿标题块
    /// 同一份 `EditorColumnLayout` 算术），不猜窗口偏移。放在 `OutlinedEditorView` 外面、
    /// 左缩到正文列左缘；常驻只换高度，不改变编辑器实例身份。
    private var sourceHint: some View {
        let shows = mode == .markdown
        let leading = ClipMarkdownHintGeometry.leadingInset(
            body: note.body,
            appearance: app.appearance,
            viewport: bodyViewport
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
        .padding(.leading, leading)
        .padding(.trailing, leading)
        .padding(.vertical, shows ? Tokens.Space.xs : 0)
        .frame(height: shows ? nil : 0, alignment: .top)
        .clipped()
        .opacity(shows ? 1 : 0)
        .background(paperColor.map { Color(nsColor: $0) } ?? Tokens.paper)
        .accessibilityHidden(!shows)
    }

    /// 正文编辑器。`showsSource` 只改「怎么画」，正文、撤销栈、选区规则都不动。
    private func editor(showsSource: Bool) -> NoteEditorView {
        NoteEditorView(
            initialText: note.body,
            text: app.isEditingClipBody ? app.clipDraftBody : note.body,
            // 剪藏正文只靠 `updatedAt` 当外部改写的版本号：库里改了正文，读视图跟着重画。
            textRevision: Int(truncatingIfNeeded: note.updatedAt),
            liveText: { app.isEditingClipBody ? app.clipDraftBody : note.body },
            resolvedKeys: app.resolvedKeys,
            mentions: [],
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
            onTextSelection: { text in app.captureAutoQuote(text) },
            onViewportWidthChange: { width in
                // 提示行的列几何跟正文可见宽走（issue #119）。外部回调（精修稿标题块）照旧。
                if abs(width - bodyViewport) > 0.5 { bodyViewport = width }
                onViewportWidthChange?(width)
            }
        )
    }
}
