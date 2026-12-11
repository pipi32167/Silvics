import AppKit
import SwiftUI

/// `⌘P` 按标题打开笔记。全文搜索在模块列表。
///
/// 布局按概念稿第 4 页：标题、查询框、候选、底栏提示。焦点进查询框；
/// `↑↓` 选候选、`↩` 打开、`Esc` 关闭都交给输入上下文，中文组字时先由输入法处理。
struct QuickOpenSheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var items: [QuickOpenItem] = []
    @State private var selected = 0
    @State private var isQueryFocused = true
    /// 每次自增都把焦点与文字交回查询框：清除查询后键盘仍能继续用。
    @State private var focusToken = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("打开笔记")
                .font(FormTypography.title)
                .foregroundStyle(Tokens.ink)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, Tokens.Space.lg)
                .padding(.top, Tokens.Space.lg)

            queryBar
                .padding(.horizontal, Tokens.Space.lg)
                .padding(.top, Tokens.Space.md)

            results
                .frame(height: 280)
                .padding(.top, Tokens.Space.sm)

            Rectangle()
                .fill(Tokens.hair)
                .frame(height: 1)

            footer
        }
        .frame(width: 560)
        .background(Tokens.panel)
        .onAppear {
            let initial = Self.initialQuery
            reload(initial)
            // 带查询打开时把文字也交给输入框：`reload` 只改状态，输入框的字符串得靠这次同步。
            if !initial.isEmpty { focusToken += 1 }
        }
        .onExitCommand { dismiss() }
    }

    /// 仅 DEBUG：`SILVICS_QUICKOPEN_QUERY=步行` 让面板带着一个查询打开，用于截筛选与空结果。
    private static var initialQuery: String {
        #if DEBUG
        ProcessInfo.processInfo.environment["SILVICS_QUICKOPEN_QUERY"] ?? ""
        #else
        ""
        #endif
    }

    // MARK: - 查询

    /// 查询框：放大镜、文字、清除按钮同一个圆角框。焦点在框内时描边换成主题色。
    private var queryBar: some View {
        HStack(spacing: Tokens.Space.sm) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: Tokens.TypeScale.listTitle.size))
                .foregroundStyle(Tokens.ink2)
                .accessibilityHidden(true)

            QuickOpenField(
                query: query,
                focusToken: focusToken,
                onQuery: reload,
                onFocusChange: { isQueryFocused = $0 },
                move: move,
                open: openSelected,
                cancel: { dismiss() }
            )

            Button {
                clearQuery()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: Tokens.TypeScale.listTitle.size))
                    .foregroundStyle(query.isEmpty ? Tokens.ink3 : Tokens.ink2)
            }
            .buttonStyle(.plain)
            .disabled(query.isEmpty)
            .help("清除查询")
            .accessibilityLabel("清除查询")
            .accessibilityIdentifier("quick-open-clear")
        }
        .padding(.horizontal, Tokens.Space.md)
        .padding(.vertical, Tokens.Space.sm)
        .background(Tokens.paper, in: RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
                .strokeBorder(isQueryFocused ? Tokens.accent : Tokens.hair, lineWidth: isQueryFocused ? 2 : 1)
                .allowsHitTesting(false)
        }
    }

    // MARK: - 候选

    @ViewBuilder
    private var results: some View {
        if items.isEmpty {
            emptyState
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: Tokens.Space.xxs) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            candidate(item, isSelected: index == selected)
                        }
                    }
                    .padding(.horizontal, Tokens.Space.sm)
                    .padding(.vertical, Tokens.Space.xs)
                }
                .onChange(of: selected) { _, index in
                    guard items.indices.contains(index) else { return }
                    proxy.scrollTo(items[index].id)
                }
                .onChange(of: query) { _, _ in
                    guard let first = items.first else { return }
                    proxy.scrollTo(first.id, anchor: .top)
                }
            }
        }
    }

    /// 空结果保留查询：可以清除、可以继续输入，底部仍写明怎么关。
    private var emptyState: some View {
        VStack(spacing: Tokens.Space.sm) {
            Image(systemName: query.isEmpty ? "doc.text" : "magnifyingglass")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(Tokens.ink3)
                .accessibilityHidden(true)
            Text(query.isEmpty ? "还没有笔记" : "没有匹配的标题")
                .font(FormTypography.label)
                .foregroundStyle(Tokens.ink)
            Text(query.isEmpty
                 ? "按 ⌘N 新建笔记，建好后标题会出现在这里。"
                 : "没有标题包含「\(query)」。可以清除查询，或继续输入。")
                .font(FormTypography.detail)
                .foregroundStyle(Tokens.ink2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if !query.isEmpty {
                Button("清除查询") { clearQuery() }
                    .controlSize(.small)
                    .accessibilityIdentifier("quick-open-clear-empty")
            }
        }
        .padding(.horizontal, Tokens.Space.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func candidate(_ item: QuickOpenItem, isSelected: Bool) -> some View {
        let count = item.backlinkCount > 0 ? ["\(item.backlinkCount) 条引用"] : []
        let detail = (count + item.tags.map { "#" + $0 }).joined(separator: " · ")
        return Button {
            activate(item)
        } label: {
            HStack(spacing: Tokens.Space.sm) {
                BrowsingRow(
                    title: item.title,
                    detail: detail,
                    symbol: item.status.symbolName,
                    isSelected: isSelected,
                    emphasizesSymbol: item.status == .evergreen
                )
            }
            .padding(.horizontal, Tokens.Space.md)
            .background(isSelected ? Tokens.selectedFill : .clear, in: RoundedRectangle(cornerRadius: Tokens.Radius.row))
        }
        .buttonStyle(.plain)
        .help(item.title)
        .accessibilityLabel(item.title)
        .accessibilityValue(([item.status.label] + (detail.isEmpty ? [] : [detail])).joined(separator: " · "))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onExitCommand { dismiss() }
    }

    // MARK: - 底栏

    private var footer: some View {
        HStack(spacing: Tokens.Space.md) {
            Text(countText)
                .monospacedDigit()
            Spacer(minLength: 0)
            keyHint("↑↓", "选择")
            keyHint("↩", "打开")
            Button {
                dismiss()
            } label: {
                HStack(spacing: Tokens.Space.xs) {
                    keyCap("Esc")
                    Text("关闭")
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭")
        }
        .font(FormTypography.detail)
        .foregroundStyle(Tokens.ink2)
        .padding(.horizontal, Tokens.Space.lg)
        .padding(.vertical, Tokens.Space.sm)
    }

    private var countText: String {
        if items.isEmpty { return query.isEmpty ? "没有笔记" : "0 条命中" }
        return query.isEmpty ? "\(items.count) 篇" : "\(items.count) 条命中"
    }

    private func keyHint(_ key: String, _ label: String) -> some View {
        HStack(spacing: Tokens.Space.xs) {
            keyCap(key)
            Text(label)
        }
        .accessibilityElement(children: .combine)
    }

    private func keyCap(_ key: String) -> some View {
        Text(key)
            .font(FormTypography.detail)
            .foregroundStyle(Tokens.ink2)
            .padding(.horizontal, Tokens.Space.xs)
            .padding(.vertical, 1)
            .background(Tokens.rail, in: RoundedRectangle(cornerRadius: 3, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .strokeBorder(Tokens.hair, lineWidth: 1)
            }
    }

    // MARK: - 状态

    private func reload(_ query: String) {
        self.query = query
        items = app.quickOpenItems(query: query)
        selected = 0
    }

    private func clearQuery() {
        reload("")
        focusToken += 1
    }

    private func move(_ delta: Int) {
        guard !items.isEmpty else { return }
        selected = min(max(0, selected + delta), items.count - 1)
    }

    private func openSelected() {
        guard items.indices.contains(selected) else { return }
        activate(items[selected])
    }

    private func activate(_ item: QuickOpenItem) {
        app.selectModule(.notes)
        if !app.visibleSummaries().contains(where: { $0.id == item.id }) {
            app.applyScope(.note(.all))
        }
        if app.current?.id != item.id {
            app.select(item.id)
        }
        dismiss()
    }
}

/// 命令经 NSTextField 的输入上下文解释，输入法先处理组字和候选键。
private struct QuickOpenField: NSViewRepresentable {
    let query: String
    let focusToken: Int
    let onQuery: (String) -> Void
    let onFocusChange: (Bool) -> Void
    let move: (Int) -> Void
    let open: () -> Void
    let cancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(field: self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = QueryTextField()
        field.placeholderString = "按标题打开笔记"
        field.font = NSFont.systemFont(ofSize: Tokens.TypeScale.title.size)
        // 边框与底色由外层圆角框画：这里只留文字、插入点与输入法。
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.delegate = context.coordinator
        field.setAccessibilityLabel("按标题打开笔记")
        field.setAccessibilityIdentifier("quick-open-query")
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.field = self
        guard context.coordinator.syncedFocusToken != focusToken else { return }
        context.coordinator.syncedFocusToken = focusToken
        if field.stringValue != query { field.stringValue = query }
        field.window?.makeFirstResponder(field)
    }

    private final class QueryTextField: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.initialFirstResponder = self
            window.makeFirstResponder(self)
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var field: QuickOpenField
        var syncedFocusToken = -1

        init(field: QuickOpenField) { self.field = field }

        func controlTextDidBeginEditing(_ notification: Notification) {
            field.onFocusChange(true)
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            field.onFocusChange(false)
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let control = notification.object as? NSTextField,
                  (control.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
            field.onQuery(control.stringValue)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            switch selector {
            case #selector(NSResponder.moveUp(_:)): field.move(-1)
            case #selector(NSResponder.moveDown(_:)): field.move(1)
            case #selector(NSResponder.insertNewline(_:)): field.open()
            case #selector(NSResponder.cancelOperation(_:)): field.cancel()
            default: return false
            }
            return true
        }
    }
}
