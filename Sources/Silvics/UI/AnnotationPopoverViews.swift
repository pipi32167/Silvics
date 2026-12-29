import AppKit
import SwiftUI

// MARK: - 浮层数据模型

/// 浮层视图的只读投影。控制器在每次状态变化后写入，SwiftUI 只负责画。
final class AnnotationPopoverModel: ObservableObject {
    @Published var mode: AnnotationPopoverController.Mode = .hidden
    @Published var size: CGSize = AnnotationPopoverLayout.toolbarSize
    @Published var quote: String = ""
    @Published var draft: String = ""
    @Published var isExpanded = false
    @Published var viewerMarks: [EditorAnnotationMark] = []
    @Published var errorMessage: String?
    @Published var isSubmitting = false
    @Published var focusToken = 0
    @Published var isComposerFocused = false
    @Published var composerKindLabel = "批注"
    @Published var canHighlight = false
    @Published var canAnnotate = false
    @Published var canAskAI = false
    @Published var canSave = false
    @Published var canEditViewer = false
    @Published var canOpenViewer = false
    @Published var canRevealViewer = false
}

// MARK: - 输入框（Delegate 与按键）

/// 批注输入框：Enter 换行，⌘↩ 保存，Esc 交给上层（暂存），组字期间全部交给输入法。
final class AnnotationComposerTextView: NSTextView {
    var onCommandSave: (() -> Void)?
    var onEscape: (() -> Void)?
    var onFocusChange: ((Bool) -> Void)?

    override func keyDown(with event: NSEvent) {
        let action = AnnotationComposerKeyPolicy.action(
            keyCode: event.keyCode,
            characters: event.characters ?? event.charactersIgnoringModifiers,
            modifiers: event.modifierFlags,
            isComposing: hasMarkedText()
        )
        switch action {
        case .save:
            if !hasMarkedText() { onCommandSave?() }
        case .escape:
            if !hasMarkedText() { onEscape?() }
        case .newline:
            super.keyDown(with: event)
        case .passToInputMethod, .none:
            super.keyDown(with: event)
        }
    }

    override func doCommand(by selector: Selector) {
        if selector == #selector(NSResponder.cancelOperation(_:)), !hasMarkedText() {
            onEscape?()
            return
        }
        super.doCommand(by: selector)
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onFocusChange?(true) }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted { onFocusChange?(false) }
        return accepted
    }
}

/// 就地批注输入框的 NSViewRepresentable。用 NSTextView 是为了拿准组字状态与按键；
/// 自动聚焦由 `focusToken` 驱动，失焦/保存不改正文选区。
struct AnnotationComposerTextViewRepresentable: NSViewRepresentable {
    @Binding var text: String
    var focusToken: Int
    let onCommandSave: () -> Void
    let onEscape: () -> Void
    let onFocusChange: (Bool) -> Void
    let onTextViewReady: (AnnotationComposerTextView) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasHorizontalScroller = false

        let textView = AnnotationComposerTextView(usingTextLayoutManager: true)
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.allowsUndo = true
        textView.importsGraphics = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.drawsBackground = false
        textView.font = Theme.font(
            ofSize: CGFloat(Theme.appearance.panelSize),
            weight: .regular,
            family: Theme.appearance.fontFamily
        )
        textView.textColor = NSColor(Tokens.ink)
        textView.insertionPointColor = NSColor(Tokens.accent)
        textView.textContainerInset = NSSize(width: 7, height: 6)
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 2
        textView.string = text
        textView.onCommandSave = { [weak coordinator = context.coordinator] in
            coordinator?.commitSave()
        }
        textView.onEscape = { [weak coordinator = context.coordinator] in
            coordinator?.commitEscape()
        }
        textView.onFocusChange = { [weak coordinator = context.coordinator] focused in
            coordinator?.parent.onFocusChange(focused)
        }
        scroll.documentView = textView
        context.coordinator.textView = textView
        context.coordinator.lastFocusToken = focusToken
        let ready = onTextViewReady
        DispatchQueue.main.async { ready(textView) }
        return scroll
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? AnnotationComposerTextView else { return }
        if !textView.hasMarkedText(), textView.string != text {
            textView.string = text
        }
        if context.coordinator.lastFocusToken != focusToken {
            context.coordinator.lastFocusToken = focusToken
            if focusToken > 0 {
                DispatchQueue.main.async { [weak textView] in
                    guard let textView, let window = textView.window else { return }
                    window.makeFirstResponder(textView)
                    textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))
                }
            }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: AnnotationComposerTextViewRepresentable
        weak var textView: AnnotationComposerTextView?
        var lastFocusToken = 0

        init(_ parent: AnnotationComposerTextViewRepresentable) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            // 组字期间不把半截拼音写进草稿；上屏后再同步。
            guard !textView.hasMarkedText() else { return }
            if parent.text != textView.string {
                parent.text = textView.string
            }
        }

        func commitSave() {
            guard let textView, !textView.hasMarkedText() else { return }
            if parent.text != textView.string { parent.text = textView.string }
            parent.onCommandSave()
        }

        func commitEscape() {
            guard let textView, !textView.hasMarkedText() else { return }
            parent.onEscape()
        }
    }
}

// MARK: - 根视图

struct AnnotationPopoverRootView: View {
    @ObservedObject var model: AnnotationPopoverModel
    let onHighlight: () -> Void
    let onAnnotate: () -> Void
    let onAskAI: () -> Void
    let onCopy: () -> Void
    let onDraftChange: (String) -> Void
    let onSave: () -> Void
    let onCancel: () -> Void
    let onEscape: () -> Void
    let onToggleExpanded: () -> Void
    let onFocusChange: (Bool) -> Void
    let onComposerReady: (AnnotationComposerTextView) -> Void
    let onEdit: (EditorAnnotationMark) -> Void
    let onOpen: (EditorAnnotationMark) -> Void
    let onReveal: (EditorAnnotationMark) -> Void

    var body: some View {
        Group {
            switch model.mode {
            case .toolbar:
                toolbar
            case .composer:
                composer
            case .viewer:
                viewer
            case .hidden:
                EmptyView()
            }
        }
        .frame(width: model.size.width, height: model.size.height, alignment: .topLeading)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
                .strokeBorder(Tokens.hair, lineWidth: 1)
        )
        .accessibilityIdentifier("annotation-popover")
    }

    // MARK: 工具栏

    private var toolbar: some View {
        HStack(spacing: 2) {
            toolbarButton("高亮", symbol: "highlighter", enabled: model.canHighlight, id: "annotation-toolbar-highlight", action: onHighlight)
            toolbarDivider
            toolbarButton("批注", symbol: "text.bubble", enabled: model.canAnnotate, id: "annotation-toolbar-annotate", action: onAnnotate)
            toolbarDivider
            toolbarButton("问 AI", symbol: "sparkles", enabled: model.canAskAI, id: "annotation-toolbar-ai", action: onAskAI)
            toolbarDivider
            toolbarButton("复制", symbol: "doc.on.doc", enabled: true, id: "annotation-toolbar-copy", action: onCopy)
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("annotation-toolbar")
    }

    private var toolbarDivider: some View {
        Rectangle()
            .fill(Tokens.hair)
            .frame(width: 1, height: 18)
    }

    private func toolbarButton(
        _ title: String,
        symbol: String,
        enabled: Bool,
        id: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 10.5, weight: .medium))
                Text(title)
                    .font(PanelFont.control(.medium))
            }
            .foregroundStyle(enabled ? Tokens.ink : Tokens.ink3)
            .padding(.horizontal, 7)
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(title)
        .accessibilityIdentifier(id)
        .help(help(for: title))
    }

    private func help(for title: String) -> String {
        switch title {
        case "高亮": return "只高亮这段原文（立即保存）"
        case "批注": return "就这段原文写批注（⌥⌘B）"
        case "问 AI": return "把这段原文作为显式引用带到提问里（不发送）"
        default: return "复制选中的原文"
        }
    }

    // MARK: 就地输入

    private var composer: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: Tokens.Space.sm) {
                Text(model.composerKindLabel)
                    .font(PanelFont.control(.semibold))
                    .foregroundStyle(Tokens.ink)
                if !model.quote.isEmpty {
                    Text("「\(flattened(model.quote))」")
                        .font(PanelFont.meta())
                        .foregroundStyle(Tokens.ink2)
                        .lineLimit(1)
                        .help(model.quote)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 6)

            ZStack(alignment: .topLeading) {
                AnnotationComposerTextViewRepresentable(
                    text: Binding(
                        get: { model.draft },
                        set: { onDraftChange($0) }
                    ),
                    focusToken: model.focusToken,
                    onCommandSave: onSave,
                    onEscape: onEscape,
                    onFocusChange: onFocusChange,
                    onTextViewReady: onComposerReady
                )
                if model.draft.isEmpty {
                    Text("写批注… 支持 Markdown、[[双链]]、#标签")
                        .font(PanelFont.text())
                        .foregroundStyle(Tokens.ink3)
                        .padding(.leading, 13)
                        .padding(.top, 9)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: Tokens.Radius.row, style: .continuous)
                    .fill(Tokens.panel)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Tokens.Radius.row, style: .continuous)
                    .strokeBorder(model.isComposerFocused ? Tokens.accent : Tokens.hair,
                                  lineWidth: model.isComposerFocused ? 2 : 1)
            )
            .padding(.horizontal, 10)

            if let error = model.errorMessage, !error.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.orange)
                    Text(error)
                        .font(PanelFont.meta())
                        .foregroundStyle(Tokens.ink)
                        .lineLimit(2)
                        .accessibilityIdentifier("annotation-composer-error")
                }
                .padding(.horizontal, 12)
                .padding(.top, 5)
            }

            HStack(spacing: 8) {
                Button(model.isExpanded ? "收起" : "展开") {
                    onToggleExpanded()
                }
                .buttonStyle(.plain)
                .font(PanelFont.meta(.medium))
                .foregroundStyle(Tokens.accent)
                .help(model.isExpanded ? "缩回单行输入区" : "展开输入区写长批注")
                .accessibilityIdentifier("annotation-composer-expand")

                Spacer(minLength: 0)

                Button("取消") { onCancel() }
                    .buttonStyle(.plain)
                    .font(PanelFont.control())
                    .foregroundStyle(Tokens.ink2)
                    .accessibilityIdentifier("annotation-composer-cancel")

                Button("保存") { onSave() }
                    .buttonStyle(.borderedProminent)
                    .tint(Tokens.accent)
                    .controlSize(.small)
                    .font(PanelFont.control(.medium))
                    .disabled(!model.canSave || model.isSubmitting)
                    .help(model.canSave ? "保存批注（⌘↩）" : "先写点内容再保存")
                    .accessibilityIdentifier("annotation-composer-save")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("annotation-composer")
    }

    // MARK: 查看（单条 / 多条重叠）

    private var viewer: some View {
        VStack(spacing: 0) {
            HStack {
                Text(model.viewerMarks.count > 1 ? "批注（\(model.viewerMarks.count)）" : "批注")
                    .font(PanelFont.control(.semibold))
                    .foregroundStyle(Tokens.ink)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(height: AnnotationPopoverLayout.viewerHeaderHeight)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(model.viewerMarks.enumerated()), id: \.element.id) { index, mark in
                        viewerRow(mark)
                        if index < model.viewerMarks.count - 1 {
                            Divider().padding(.leading, 12)
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("annotation-viewer")
    }

    private func viewerRow(_ mark: EditorAnnotationMark) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: mark.isPureHighlight ? "highlighter" : "text.bubble")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Tokens.accent)
                Text(mark.kindLabel)
                    .font(PanelFont.meta(.semibold))
                    .foregroundStyle(Tokens.ink2)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Tokens.selectedFill))
                if !mark.isPureHighlight {
                    Text(mark.title)
                        .font(PanelFont.control(.semibold))
                        .foregroundStyle(Tokens.ink)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            Text("「\(flattened(mark.anchor.quote))」")
                .font(PanelFont.meta())
                .foregroundStyle(Tokens.ink2)
                .lineLimit(1)
                .help(mark.anchor.quote)
            if !mark.isPureHighlight {
                Text(mark.snippet)
                    .font(PanelFont.label())
                    .foregroundStyle(Tokens.ink)
                    .lineLimit(1)
            }
            HStack(spacing: 12) {
                Button("编辑") { onEdit(mark) }
                    .foregroundStyle(model.canEditViewer ? Tokens.accent : Tokens.ink3)
                    .disabled(!model.canEditViewer)
                    .accessibilityIdentifier("annotation-viewer-edit-\(mark.id)")
                Button("独立打开") { onOpen(mark) }
                    .foregroundStyle(model.canOpenViewer ? Tokens.accent : Tokens.ink3)
                    .disabled(!model.canOpenViewer)
                    .accessibilityIdentifier("annotation-viewer-open-\(mark.id)")
                Button("右栏定位") { onReveal(mark) }
                    .foregroundStyle(model.canRevealViewer ? Tokens.accent : Tokens.ink3)
                    .disabled(!model.canRevealViewer)
                    .accessibilityIdentifier("annotation-viewer-reveal-\(mark.id)")
                Spacer(minLength: 0)
            }
            .buttonStyle(.plain)
            .font(PanelFont.meta(.medium))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(minHeight: AnnotationPopoverLayout.viewerRowHeight, alignment: .topLeading)
    }

    private func flattened(_ text: String) -> String {
        let flat = text
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        return flat.count > 42 ? String(flat.prefix(42)) + "…" : flat
    }
}
