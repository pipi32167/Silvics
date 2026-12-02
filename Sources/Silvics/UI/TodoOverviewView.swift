import SwiftUI

/// `⌘⇧T` 待办总览。跨日记聚合待办，按最近那天的状态显示未完成条目。
struct TodoOverviewView: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()

            if app.todoOverview.isEmpty {
                VStack(spacing: Tokens.Space.xs) {
                    Text("没有未完成的待办")
                        .font(.system(size: Tokens.TypeScale.body.size, weight: .semibold))
                        .foregroundStyle(Tokens.ink)
                    Text("在日记里写 `- [ ] 条目`，这里会跨天汇总。")
                        .font(.system(size: Tokens.TypeScale.label.size))
                        .foregroundStyle(Tokens.ink2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(app.todoOverview) { todo in
                            row(todo)
                            Divider()
                        }
                    }
                    .padding(.horizontal, Tokens.Space.md)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Tokens.paper)
    }

    private var header: some View {
        HStack(spacing: Tokens.Space.sm) {
            Label("待办总览", systemImage: "checklist")
                .font(.system(size: Tokens.TypeScale.title.size, weight: Tokens.TypeScale.title.weight))
                .foregroundStyle(Tokens.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Text("\(app.todoOverview.count) 条")
                .font(.system(size: Tokens.TypeScale.label.size).monospacedDigit())
                .foregroundStyle(Tokens.ink2)
        }
        .padding(.horizontal, Tokens.Space.lg)
        .padding(.vertical, Tokens.Space.md)
    }

    private func row(_ todo: JournalTodo) -> some View {
        Button {
            app.jumpToTodo(todo)
        } label: {
            BrowsingRow(title: todo.text, detail: todo.detail, symbol: "arrow.right", isSelected: false, titleLines: 2)
                .padding(.horizontal, Tokens.Space.xs)
                .padding(.vertical, Tokens.Space.xs)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(todo.text)
        .accessibilityValue(todo.detail)
        .help("跳到 \(todo.lastDate) 的日记")
    }
}
