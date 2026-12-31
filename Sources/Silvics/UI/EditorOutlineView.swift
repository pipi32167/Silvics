import SwiftUI

struct EditorOutlineJump {
    let id = UUID()
    let source: String
    let location: Int
    /// 要选中的长度（UTF-16）。0 = 只把插入点放到 `location`。
    /// 批注「点引文 / 回到原文」会带引文长度，把整段引文选出来（issue #120）。
    var length: Int = 0
    /// 跳过去后要不要把插入点放到那个标题上（并交回键盘焦点）。
    ///
    /// 原窗口编辑区内的大纲栏保持旧行为：只滚动，不动插入点。
    /// 精修稿（issue #100）把大纲搬到右栏页签，点一条就要「落到那一段接着写」。
    var movesCaret: Bool = false
}

/// 编辑区内大纲栏的布局尺寸。大纲视图的 frame 与外部按它算「正文列左缘偏移」共用这一份。
enum EditorOutlineLayout {
    /// 大纲栏宽（`EditorOutlineView` 的 frame）。
    static let width: CGFloat = 156
    /// 大纲栏与正文之间的分隔线宽（`Divider()` 在 macOS 上是 1 pt）。
    static let dividerWidth: CGFloat = 1
    /// 大纲在左侧时编辑器被推开的宽。
    static var leftOffset: CGFloat { width + dividerWidth }
}

struct OutlinedEditorView: View {
    var editor: NoteEditorView
    let isOutlineVisible: Bool
    /// 外部（批注引文 / 回到原文）下发的跳转。与大纲点选共用同一个 `outlineJump` 通道。
    var externalJump: EditorOutlineJump? = nil
    @State private var jump: EditorOutlineJump?

    var body: some View {
        var editor = editor
        editor.outlineJump = jump ?? externalJump
        return HStack(spacing: 0) {
            if isOutlineVisible, editor.appearance.outlineSide == .left {
                outline(source: editor.currentText)
                Divider()
            }
            editor
            if isOutlineVisible, editor.appearance.outlineSide == .right {
                Divider()
                outline(source: editor.currentText)
            }
        }
        .onAppear {
            if let externalJump { jump = externalJump }
        }
        .onChange(of: externalJump?.id) { _, _ in
            if let externalJump { jump = externalJump }
        }
    }

    private func outline(source: String) -> some View {
        // 大纲与正文同一份标题解析与级别上限（剪藏 1–6 级，issue #115）。
        EditorOutlineView(headings: EditorStylePlan.plan(
            for: source, maxHeadingLevel: editor.maxHeadingLevel
        ).spans.outline) { heading in
            jump = EditorOutlineJump(source: source, location: heading.range.location)
        }
    }
}

private struct EditorOutlineView: View {
    let headings: [OutlineHeading]
    let jump: (OutlineHeading) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("大纲")
                .font(PanelFont.control(.semibold))
                .foregroundStyle(Tokens.ink)
                .padding(Tokens.Space.md)
                .accessibilityAddTraits(.isHeader)
            Divider()
            if headings.isEmpty {
                Text("暂无 Markdown 标题")
                    .font(PanelFont.label())
                    .foregroundStyle(Tokens.ink2)
                    .padding(Tokens.Space.md)
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                        ForEach(headings) { heading in
                            Button {
                                jump(heading)
                            } label: {
                                Text(heading.title)
                                    .font(PanelFont.label(heading.level == 1 ? .semibold : .regular))
                                    .foregroundStyle(heading.level == 1 ? Tokens.ink : Tokens.ink2)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                    .padding(.vertical, Tokens.Space.xs)
                                    .padding(.leading, CGFloat(heading.level - 1) * Tokens.Space.sm)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .help(heading.title)
                            .accessibilityLabel("\(heading.level) 级标题：\(heading.title)")
                        }
                    }
                    .padding(Tokens.Space.md)
                }
            }
        }
        .frame(width: EditorOutlineLayout.width)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(Tokens.rail)
        .accessibilityIdentifier("editor-outline")
    }
}
