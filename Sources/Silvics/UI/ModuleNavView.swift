import SwiftUI

/// 第一栏：模块导航 + 当前模块的二级导航。
///
/// 收起后只留一列图标，范围与标签藏起来，把宽度让给内容。
/// 设置是独立窗口，不在这里。
struct ModuleNavView: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        Group {
            if app.isNavCollapsed {
                iconRail
            } else {
                fullList
            }
        }
        .navigationTitle("Silvics")
    }

    // MARK: - 收起后的一列图标

    private var iconRail: some View {
        VStack(spacing: 8) {
            ForEach(AppModule.allCases) { module in
                let active = app.nav.active == module
                Button {
                    app.selectModule(module)
                } label: {
                    Image(systemName: moduleSymbol(module))
                        .font(.system(size: 14, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? Tokens.accent : Tokens.ink2)
                        .frame(width: 30, height: 30)
                        .background(selectionBackground(active))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(module.title)
                .accessibilityAddTraits(active ? .isSelected : [])
                .help("\(module.title)（\(module.shortcutLabel)）")
            }

            Button {
                app.toggleNavPane()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.primary.opacity(0.55))
                    .symbolRenderingMode(.monochrome)
                    .frame(width: 26, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("展开模块栏")
            .help("展开模块栏 ⌘⌥S")

            Spacer(minLength: 0)
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: - 展开态

    private var fullList: some View {
        // 模块栏可以拖到 140 pt，一行放不下全部元素：按实际列宽收紧内边距、撤快捷键。
        GeometryReader { proxy in
            navList(style: ModuleNavRowMetrics.style(listWidth: proxy.size.width))
        }
    }

    private func navList(style: ModuleNavRowMetrics.RowStyle) -> some View {
        List {
            Section {
                ForEach(AppModule.allCases) { module in
                    moduleRow(module, style: style)
                }
            } header: {
                sectionHeader("模块")
            }

            if !scopes.isEmpty {
                Section {
                    ForEach(scopes, id: \.title) { row in
                        scopeRow(row, style: style)
                    }
                } header: {
                    sectionHeader("范围")
                }
            }

            if !tagRows.isEmpty {
                Section {
                    ForEach(tagRows, id: \.self) { tag in
                        scopeRow(ScopeRow(
                            title: "#\(tag.name)",
                            symbol: "number",
                            count: tag.count,
                            scope: navScope(for: tag.name)
                        ), style: style)
                    }
                } header: {
                    sectionHeader("标签")
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(Tokens.rail)
        .environment(\.defaultMinListRowHeight, 30)
    }

    // MARK: - 行

    private func moduleRow(_ module: AppModule, style: ModuleNavRowMetrics.RowStyle) -> some View {
        let active = app.nav.active == module
        return Button {
            app.selectModule(module)
        } label: {
            HStack(spacing: Tokens.Space.sm) {
                navIcon(moduleSymbol(module), active: active)
                Text(module.title)
                    .font(.system(size: 11.5, weight: active ? .medium : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    // 标题优先占位：模块栏压到 132 px 时先保住标题，不先退化成省略号。
                    .layoutPriority(1)
                    // 标题自己占满剩余宽度（不再用 Spacer）：窄行里 Spacer 也会分到间距，
                    // 把四字标题挤成「孤儿…」。
                    .frame(maxWidth: .infinity, alignment: .leading)
                // 条数（与窄态下的快捷键）当成一个不压缩的尾巴，中间留 6 pt，避免读成「22⌘1」。
                HStack(spacing: Tokens.Space.sm) {
                    Text("\(moduleCount(module))")
                    // 窄到放不下四字标题时只留条数：快捷键提示在 `.help` 里仍然看得到。
                    if style.showsShortcut {
                        Text(module.shortcutLabel)
                            .accessibilityIdentifier("module-shortcut-\(module.rawValue)")
                    }
                }
                .font(.system(size: Tokens.TypeScale.meta.size).monospacedDigit())
                .foregroundStyle(active ? Tokens.ink : Tokens.ink2)
                .fixedSize()
            }
            .padding(.vertical, 3)
            .padding(.horizontal, style.horizontalPadding)
            .background(selectionBackground(active))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(module.title)（\(module.shortcutLabel)）")
        .accessibilityAddTraits(active ? .isSelected : [])
        .listRowSeparator(.hidden)
    }

    /// 模块与范围按钮共用的选中态底色。
    private func selectionBackground(_ active: Bool) -> some View {
        RoundedRectangle(cornerRadius: Tokens.Radius.row, style: .continuous)
            .fill(active ? Tokens.selectedFill : Color.clear)
    }

    private func scopeRow(_ row: ScopeRow, style: ModuleNavRowMetrics.RowStyle) -> some View {
        let active = app.nav.scope == row.scope
        return Button {
            app.applyScope(row.scope)
        } label: {
            HStack(spacing: Tokens.Space.sm) {
                navIcon(row.symbol, active: active)
                Text(row.title)
                    .font(.system(size: 11.5, weight: active ? .medium : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    // 标签名本来就长：窄了只允许尾部省略号，不允许压掉条数。
                    .truncationMode(.tail)
                    .layoutPriority(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("\(row.count)")
                    .font(.system(size: Tokens.TypeScale.meta.size).monospacedDigit())
                    .foregroundStyle(active ? Tokens.ink : Tokens.ink2)
                    .fixedSize()
            }
            .padding(.vertical, 3)
            .padding(.horizontal, style.horizontalPadding)
            .background(selectionBackground(active))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
        .listRowSeparator(.hidden)
    }

    private func navIcon(_ symbol: String, active: Bool) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(active ? Tokens.accent : Tokens.ink2)
            .frame(width: 16)
            .accessibilityHidden(true)
    }

    private func moduleSymbol(_ module: AppModule) -> String {
        switch module {
        case .notes: return "note.text"
        case .journal: return "calendar"
        case .clips: return "bookmark"
        case .tasks: return "checklist"
        case .other: return "tray"
        case .annotation: return "text.bubble"
        }
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(.system(size: Tokens.TypeScale.meta.size, weight: .medium))
            .foregroundStyle(Tokens.ink2)
    }

    // MARK: - 数据

    private struct ScopeRow {
        let title: String
        let symbol: String
        let count: Int
        let scope: ModuleScope
    }

    private var scopes: [ScopeRow] {
        switch app.nav.active {
        case .notes:
            return [
                ScopeRow(title: "全部", symbol: "tray.full", count: app.noteCount, scope: .note(.all)),
                ScopeRow(title: "孤儿笔记", symbol: "circle.dashed", count: app.orphanCount, scope: .note(.orphans)),
            ]
        case .journal:
            return [
                ScopeRow(title: "今天", symbol: "sun.max", count: todayCount, scope: .journal(.today)),
                ScopeRow(title: "全部日记", symbol: "calendar", count: app.journalEntries.count, scope: .journal(.all)),
                ScopeRow(title: "模板", symbol: "doc.text", count: app.journalTemplateCount, scope: .journal(.templates)),
            ]
        case .clips:
            return [
                ScopeRow(title: "未读", symbol: "bookmark", count: app.clipUnreadCount, scope: .clip(.unread)),
                ScopeRow(title: "全部", symbol: "books.vertical", count: app.clipTotalCount, scope: .clip(.all)),
                ScopeRow(title: "已归档", symbol: "archivebox", count: app.clipArchivedCount, scope: .clip(.archived)),
                ScopeRow(title: "待整理", symbol: "sparkles", count: app.clipPendingCount, scope: .clip(.pending)),
            ]
        case .tasks:
            // 待办的范围是列表栏顶部的三个页签（计划 §10.2），这里不再重复一遍。
            return []
        case .other:
            return [
                ScopeRow(title: OtherScope.all.title, symbol: "tray.full", count: app.otherCount, scope: .other(.all)),
                ScopeRow(
                    title: OtherScope.untagged.title,
                    symbol: "tag.slash",
                    count: app.otherUntaggedCount,
                    scope: .other(.untagged)
                ),
            ]
        case .annotation:
            return [
                ScopeRow(
                    title: AnnotationScope.all.title,
                    symbol: "text.bubble",
                    count: app.annotationCount,
                    scope: .annotation(.all)
                ),
                ScopeRow(
                    title: AnnotationScope.bySource.title,
                    symbol: "square.stack.3d.up",
                    count: app.annotationCount,
                    scope: .annotation(.bySource)
                ),
                ScopeRow(
                    title: AnnotationScope.pending.title,
                    symbol: "exclamationmark.triangle",
                    count: app.annotationPendingCount,
                    scope: .annotation(.pending)
                ),
            ]
        }
    }

    private var tagRows: [TagCount] {
        switch app.nav.active {
        case .notes: return app.tags
        case .clips: return app.clipTags
        case .other: return app.otherTags
        case .annotation: return app.annotationTags
        case .journal, .tasks: return []
        }
    }

    private func navScope(for tag: String) -> ModuleScope {
        switch app.nav.active {
        case .clips: return .clip(.tag(tag))
        case .other: return .other(.tag(tag))
        case .annotation: return .annotation(.tag(tag))
        default: return .note(.tag(tag))
        }
    }

    private var todayCount: Int {
        let today = JournalDate.today()
        return app.journalEntries.contains { $0.date == today } ? 1 : 0
    }

    private func moduleCount(_ module: AppModule) -> Int {
        switch module {
        case .notes: return app.noteCount
        case .journal: return app.journalEntries.count
        case .clips: return app.clipTotalCount
        case .tasks: return app.taskOpenCount
        case .other: return app.otherCount
        case .annotation: return app.annotationCount
        }
    }
}

// MARK: - 行的宽度取舍

/// 模块栏一行放不下时先丢什么。
///
/// 侧栏 List 给每行左右各 16 pt，滚动条还会从右侧吃掉一条（系统「始终显示」
/// 时实测 17 pt：模块栏 140 pt 里行的右缘从 124 pt 退到 106.5 pt）。
/// 剩下的宽度要放图标槽、标题、计数和快捷键。
///
/// 实测（140 pt 模块栏、2× 渲染、苔绿浅色）：行内容 96 pt（无滚动条）/
/// 78.5 pt（有滚动条）；标题 11.5 pt 下「笔记」22 pt、「孤儿笔记」46 pt，
/// 计数两位 11 pt，`⌘1` 12 pt。140 pt 有滚动条时四个字的范围名会被截成「孤…」。
///
/// 取舍：窄的时候先把行内边距从 6 pt 收到 2 pt，再撤掉快捷键提示 ——
/// 它已经在 `.help` 里，把宽度让给标题。标签名本来就长，仍然允许尾部省略号。
enum ModuleNavRowMetrics {

    struct RowStyle: Equatable {
        let horizontalPadding: CGFloat
        let showsShortcut: Bool
    }

    /// 滚动条占位：系统「始终显示滚动条」时的实测值。
    static let scrollbarReserve: CGFloat = 17
    /// 侧栏 List 给每行左右各 16 pt。
    static let listInset: CGFloat = 32
    /// 图标槽 16 pt 加图标与标题之间的 6 pt。
    static let iconChrome: CGFloat = 22
    /// 尾巴：三位计数（9.5 pt 等宽数字）约 16 pt。
    static let countChrome: CGFloat = 16
    /// 计数与快捷键之间 6 pt，`⌘1` 约 12 pt。
    static let shortcutChrome: CGFloat = 18
    /// 标题至少要留的宽度：四字范围名（孤儿笔记 / 全部日记）实测 46 pt。
    static let minimumTitleWidth: CGFloat = 46

    static func style(listWidth: CGFloat) -> RowStyle {
        let compact = titleWidth(listWidth: listWidth, rowPadding: Tokens.Space.sm, showsShortcut: true) < minimumTitleWidth
        let padding = compact ? Tokens.Space.xxs : Tokens.Space.sm
        let showsShortcut = titleWidth(listWidth: listWidth, rowPadding: padding, showsShortcut: true) >= minimumTitleWidth
        return RowStyle(horizontalPadding: padding, showsShortcut: showsShortcut)
    }

    /// 按最窄的一档（有滚动条）算标题拿得到的宽度。
    static func titleWidth(listWidth: CGFloat, rowPadding: CGFloat, showsShortcut: Bool) -> CGFloat {
        let tail = showsShortcut ? countChrome + shortcutChrome : countChrome
        return listWidth - scrollbarReserve - listInset - 2 * rowPadding - iconChrome - tail
    }
}
