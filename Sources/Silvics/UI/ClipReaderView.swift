import AppKit
import SwiftUI

/// 剪藏阅读视图。复用 Typora 式编辑器：
/// 只读时整篇按渲染态显示，不解析 `[[ ]]`，待办框不给点。
///
/// 正文能不能写、存不存，全看 AppState 上的编辑会话（`isEditingClipBody` /
/// `beginClipBodyEdit` / `endClipBodyEdit`）：视图自己的 `@State` 会随重建丢掉，
/// 存不存得下去就成了运气（issue #62）。
struct ClipReaderView: View {
    @EnvironmentObject private var app: AppState
    let note: Note
    var isOutlineVisible = false

    private var meta: [String: String] { note.metaFields }
    private var site: String { meta[ClipFields.site] ?? "" }
    private var author: String { meta[ClipFields.author] ?? "" }
    private var url: String { meta[ClipFields.url] ?? "" }
    private var published: String { meta[ClipFields.published] ?? "" }

    var body: some View {
        VStack(spacing: 0) {
            metaBar
            Divider()
            OutlinedEditorView(editor: editor, isOutlineVisible: isOutlineVisible)
                .id("\(note.id)-\(app.isEditingClipBody)")
        }
        .onDisappear { app.endClipBodyEdit() }
    }

    // MARK: - 来源行

    private var metaBar: some View {
        HStack(spacing: 8) {
            if !site.isEmpty {
                Text(site)
                    .font(.system(size: Tokens.TypeScale.label.size, weight: .medium))
                    .foregroundStyle(Tokens.ink2)
            }
            if !author.isEmpty {
                Text(author)
                    .font(.system(size: Tokens.TypeScale.label.size))
                    .foregroundStyle(Tokens.ink3)
            }
            if !published.isEmpty {
                Text(published)
                    .font(.system(size: Tokens.TypeScale.label.size))
                    .foregroundStyle(Tokens.ink3)
            }
            if !url.isEmpty, let link = URL(string: url) {
                Link(destination: link) {
                    Label("原文", systemImage: "arrow.up.right.square")
                        .font(.system(size: Tokens.TypeScale.label.size))
                        .foregroundStyle(Tokens.accent)
                }
            }
            Spacer()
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
                    .font(.system(size: Tokens.TypeScale.label.size))
                    .foregroundStyle(Tokens.ink2)
            }
            .buttonStyle(.borderless)
            .help("剪藏正文默认只读。修正抽取错误时才需要打开编辑。")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .frame(height: 30)
        .background(Tokens.paper)
    }

    // MARK: - 正文

    private var editor: NoteEditorView {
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
            onCreateNote: { _ in nil },
            onOpenLink: { _ in },
            onCompletionVisibilityChange: { _ in },
            onTextSelection: { text in app.captureAutoQuote(text) }
        )
    }
}
