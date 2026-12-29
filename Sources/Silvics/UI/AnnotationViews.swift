import AppKit
import SwiftUI

/// 批注详情上方的一条说明：引文 + 来源标题 + 「回到原文」/「原文已删除」（issue #120）。
///
/// 独立打开批注时，正文是批注自己的 Markdown；这条说明把「它评的是哪一段」摆在编辑器上方。
/// 旧窗口与精修稿共用同一份，位置与配色取 `Tokens`。
struct AnnotationSourceBar: View {
    @EnvironmentObject private var app: AppState
    let note: Note
    var refined: Bool = false

    private var anchor: AnnotationAnchor? { note.annotationAnchor }

    var body: some View {
        let quote = anchor?.quote ?? ""
        let sourceTitle = app.annotationSourceTitle(for: note)
        let placement = app.annotationPlacement(for: note)
        HStack(alignment: .firstTextBaseline, spacing: Tokens.Space.sm) {
            Image(systemName: "quote.opening")
                .font(.system(size: 11))
                .foregroundStyle(Tokens.ink2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                if !quote.isEmpty {
                    Text(quoteText(quote))
                        .font(refined ? PanelFont.label() : .system(size: 11))
                        .foregroundStyle(Tokens.ink)
                        .lineLimit(1)
                        .help(quote)
                }
                if !sourceTitle.isEmpty || placement.isSourceDeleted {
                    Text(Self.sourceLine(sourceTitle, placement: placement))
                        .font(PanelFont.meta())
                        .foregroundStyle(Tokens.ink2)
                        .lineLimit(1)
                        .help(sourceTitle)
                }
            }
            Spacer(minLength: Tokens.Space.sm)
            switch placement {
            case .sourceDeleted:
                Text("原文已删除")
                    .font(PanelFont.meta())
                    .foregroundStyle(Tokens.ink2)
                    .accessibilityLabel("原文已删除")
            case .located, .pendingRelocation:
                Button("回到原文") {
                    if placement == .pendingRelocation {
                        _ = app.openAnnotationSourceForRelocation(id: note.id)
                    } else {
                        app.openAnnotationSource(id: note.id)
                    }
                }
                .buttonStyle(.plain)
                .font(PanelFont.meta())
                .foregroundStyle(Tokens.accent)
                .fixedSize()
                .help(placement == .pendingRelocation
                      ? "引文在原文里找不到，回到原文后选中新文字重新关联"
                      : "打开来源笔记并选中这段引文")
                .accessibilityIdentifier("annotation-return-to-source")
            }
        }
        .padding(.horizontal, Tokens.Space.lg)
        .padding(.vertical, Tokens.Space.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tokens.rail)
        .accessibilityElement(children: .contain)
    }

    private func quoteText(_ quote: String) -> String {
        let flat = quote
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        return "「\(flat)」"
    }

    /// 来源行只写来源标题；「原文已删除」由右侧状态单独给出，不在这里重复。
    /// 「待重新定位」右侧是「回到原文」动作，所以状态只在这里出现一次。
    static func sourceLine(_ title: String, placement: AnnotationPlacement) -> String {
        let name = title.isEmpty ? "来源" : title
        switch placement {
        case .pendingRelocation: return "\(name) · 待重新定位"
        case .located, .sourceDeleted: return name
        }
    }
}

/// 右栏批注正文的就地编辑框（issue #120）。
///
/// 用 `NSTextView` 而不是 `TextEditor`：要接住 `⌘↩` 保存（Enter 仍换行）、失焦保存，
/// 以及「添加批注…」之后按 `focusToken` 把焦点交给刚建的那一条。
struct AnnotationBodyEditor: NSViewRepresentable {
    @Binding var text: String
    /// 递增的聚焦信号。0 = 不请求焦点。
    var focusToken: Int = 0
    /// 递增的重试信号。0 = 不触发；失败后点「重试」再走一次 `onSave`。
    var retryToken: Int = 0
    /// 保存：返回是否成功。成功才推进已保存基线；失败保留原文，同样文本可直接重试。
    var onSave: (String) -> Bool
    /// 聚焦请求已经兑现（调用方据此清掉一次性的 focus token）。
    var onFocus: (() -> Void)? = nil

    init(
        text: Binding<String>,
        focusToken: Int = 0,
        retryToken: Int = 0,
        onSave: @escaping (String) -> Bool,
        onFocus: (() -> Void)? = nil
    ) {
        self._text = text
        self.focusToken = focusToken
        self.retryToken = retryToken
        self.onSave = onSave
        self.onFocus = onFocus
    }

    /// 兼容旧调用：无返回值的保存按成功回调处理（集成期旧代码仍可编译）。
    init(
        text: Binding<String>,
        focusToken: Int = 0,
        onSave: @escaping (String) -> Void,
        onFocus: (() -> Void)? = nil
    ) {
        self.init(text: text, focusToken: focusToken, onSave: { value in
            onSave(value)
            return true
        }, onFocus: onFocus)
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasHorizontalScroller = false

        let textView = AnnotationInputTextView(frame: .zero)
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.allowsUndo = true
        textView.importsGraphics = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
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
        textView.frame = NSRect(x: 0, y: 0, width: 240, height: 42)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(
            width: 226, height: CGFloat.greatestFiniteMagnitude
        )
        textView.string = text
        context.coordinator.adoptExternalText(text)
        textView.onCommandSave = { [weak coordinator = context.coordinator] in
            coordinator?.commitSave()
        }
        scroll.documentView = textView
        context.coordinator.textView = textView
        context.coordinator.lastFocusToken = 0
        context.coordinator.lastRetryToken = retryToken
        return scroll
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? AnnotationInputTextView else { return }
        if !textView.hasMarkedText(), textView.string != text {
            textView.string = text
            // 外部改写（换批注 / 同步重载 / 载入最新）以新正文为新起点，不算未保存修改。
            context.coordinator.adoptExternalText(text)
        }
        if context.coordinator.lastFocusToken != focusToken {
            context.coordinator.lastFocusToken = focusToken
            if focusToken > 0 {
                context.coordinator.deliverFocus(token: focusToken)
            }
        }
        if context.coordinator.lastRetryToken != retryToken {
            context.coordinator.lastRetryToken = retryToken
            if retryToken > 0 {
                DispatchQueue.main.async { [weak coordinator = context.coordinator] in
                    coordinator?.commitSave()
                }
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 1,
              let textView = nsView.documentView as? NSTextView,
              let layout = textView.layoutManager,
              let container = textView.textContainer else { return nil }
        container.containerSize = NSSize(width: max(1, width - 14), height: .greatestFiniteMagnitude)
        textView.frame.size.width = width
        layout.ensureLayout(for: container)
        let used = layout.usedRect(for: container).height + 12
        return CGSize(width: width, height: min(max(used, 42), 150))
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: AnnotationBodyEditor
        weak var textView: AnnotationInputTextView?
        var lastFocusToken = 0
        var lastRetryToken = 0
        /// 已成功保存（或外部载入）的正文基线。只有成功才推进。
        private var lastSaved = ""

        init(_ parent: AnnotationBodyEditor) {
            self.parent = parent
            self.lastSaved = parent.text
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            if parent.text != textView.string { parent.text = textView.string }
        }

        func textDidEndEditing(_ notification: Notification) {
            commitSave()
        }

        /// 外部改写后以新正文为新起点（初始化、重载、载入最新）。
        func adoptExternalText(_ text: String) {
            lastSaved = text
            parent.text = text
        }

        /// 滚动到目标行后再交焦点：行刚实例化时可能还没进窗口，重试几次再放弃。
        func deliverFocus(token: Int, attempt: Int = 0) {
            guard token == parent.focusToken, token > 0 else { return }
            guard let textView, let window = textView.window else {
                guard attempt < 5 else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
                    self?.deliverFocus(token: token, attempt: attempt + 1)
                }
                return
            }
            window.makeFirstResponder(textView)
            textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))
            parent.onFocus?()
        }

        /// 保存：成功才推进 `lastSaved`；失败保留原文，下一次同样文本可直接重试。
        /// 组字期间不提交，按键交给输入法。
        @discardableResult
        func commitSave() -> Bool {
            guard let textView else { return false }
            guard !textView.hasMarkedText() else { return false }
            let text = textView.string
            guard text != lastSaved else { return true }
            parent.text = text
            guard parent.onSave(text) else { return false }
            lastSaved = text
            return true
        }
    }
}

/// 能接住 `⌘↩` 的输入框。Enter 仍由 `NSTextView` 换行。
final class AnnotationInputTextView: NSTextView {
    var onCommandSave: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        let isReturn = event.keyCode == 36 || event.keyCode == 76
            || event.charactersIgnoringModifiers == "\r"
        // 组字期间所有按键交给输入法，不能在这里截走 ⌘↩。
        if event.modifierFlags.contains(.command), isReturn, !hasMarkedText() {
            onCommandSave?()
            return
        }
        super.keyDown(with: event)
    }
}
