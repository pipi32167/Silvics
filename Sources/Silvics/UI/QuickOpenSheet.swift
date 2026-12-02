import AppKit
import SwiftUI

/// `⌘P` 按标题打开笔记。全文搜索在模块列表。
struct QuickOpenSheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var items: [QuickOpenItem] = []
    @State private var selected = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Tokens.Space.md) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: Tokens.TypeScale.title.size))
                    .foregroundStyle(Tokens.ink2)
                    .accessibilityHidden(true)
                QuickOpenField(onQuery: reload, move: move, open: openSelected, cancel: { dismiss() })
            }
            .padding(Tokens.Space.lg)

            Divider()
            results
                .frame(height: 280)
            Divider()
            footer
        }
        .frame(width: 560)
        .background(Tokens.panel)
        .onAppear { reload("") }
    }

    @ViewBuilder
    private var results: some View {
        if items.isEmpty {
            VStack(spacing: Tokens.Space.xs) {
                Text(query.isEmpty ? "还没有笔记" : "没有匹配的标题")
                    .font(.system(size: Tokens.TypeScale.body.size, weight: .semibold))
                    .foregroundStyle(Tokens.ink)
                Text(query.isEmpty ? "关闭后按 ⌘N 新建笔记。" : "试试标题里的其他词。")
                    .font(.system(size: Tokens.TypeScale.label.size))
                    .foregroundStyle(Tokens.ink2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: Tokens.Space.xxs) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            candidate(item, isSelected: index == selected)
                        }
                    }
                    .padding(Tokens.Space.sm)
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

    private var footer: some View {
        HStack(spacing: Tokens.Space.md) {
            if !items.isEmpty {
                Text("↑↓ 选择")
                Text("↩ 打开")
            }
            Spacer()
            Text("\(items.count) 项").monospacedDigit()
            Button("取消 · Esc") { dismiss() }
                .accessibilityLabel("取消")
                .onExitCommand { dismiss() }
        }
        .font(.system(size: Tokens.TypeScale.label.size))
        .foregroundStyle(Tokens.ink2)
        .padding(.horizontal, Tokens.Space.lg)
        .padding(.vertical, Tokens.Space.sm)
    }

    private func candidate(_ item: QuickOpenItem, isSelected: Bool) -> some View {
        let count = item.backlinkCount > 0 ? ["\(item.backlinkCount) 条引用"] : []
        let detail = (count + item.tags.map { "#" + $0 }).joined(separator: " · ")
        return Button {
            activate(item)
        } label: {
            BrowsingRow(
                title: item.title,
                detail: detail,
                symbol: item.status.symbolName,
                isSelected: isSelected,
                emphasizesSymbol: item.status == .evergreen
            )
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

    private func reload(_ query: String) {
        self.query = query
        items = app.quickOpenItems(query: query)
        selected = 0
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
    let onQuery: (String) -> Void
    let move: (Int) -> Void
    let open: () -> Void
    let cancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(field: self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = QueryTextField()
        field.placeholderString = "按标题打开笔记"
        field.font = .systemFont(ofSize: Tokens.TypeScale.title.size)
        field.bezelStyle = .roundedBezel
        field.isBezeled = true
        field.usesSingleLineMode = true
        field.delegate = context.coordinator
        field.setAccessibilityLabel("按标题打开笔记")
        field.setAccessibilityIdentifier("quick-open-query")
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.field = self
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

        init(field: QuickOpenField) { self.field = field }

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
