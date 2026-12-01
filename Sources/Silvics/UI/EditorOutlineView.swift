import SwiftUI

struct EditorOutlineJump {
    let id = UUID()
    let source: String
    let location: Int
}

struct OutlinedEditorView: View {
    var editor: NoteEditorView
    let isOutlineVisible: Bool
    @State private var jump: EditorOutlineJump?

    var body: some View {
        var editor = editor
        editor.outlineJump = jump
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
    }

    private func outline(source: String) -> some View {
        EditorOutlineView(headings: EditorStylePlan.plan(for: source).spans.outline) { heading in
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
                .font(PanelFont.label(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .accessibilityAddTraits(.isHeader)
            Divider()
            if headings.isEmpty {
                Text("暂无 Markdown 标题")
                    .font(PanelFont.label())
                    .foregroundStyle(.secondary)
                    .padding(12)
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(headings) { heading in
                            Button {
                                jump(heading)
                            } label: {
                                Text(heading.title)
                                    .font(PanelFont.label(heading.level == 1 ? .semibold : .regular))
                                    .lineLimit(2)
                                    .padding(.vertical, 5)
                                    .padding(.leading, CGFloat(heading.level - 1) * 8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .help(heading.title)
                            .accessibilityLabel("\(heading.level) 级标题：\(heading.title)")
                        }
                    }
                    .padding(10)
                }
            }
        }
        .frame(width: 156)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(Tokens.rail)
        .accessibilityIdentifier("editor-outline")
    }
}
