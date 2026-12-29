import AppKit
import SwiftUI

/// 第二栏：当前模块 + 当前范围的列表。搜索框在顶部。
///
/// 范围切换在 `ModuleNavView`，这里只负责把选中的范围渲染出来。
struct ListPaneView: View {
    @EnvironmentObject private var app: AppState

    private var query: String {
        app.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var rows: [NoteSummary] { app.visibleSummaries() }

    private var noteRows: [NoteSummary] {
        if app.nav.active == .other { return rows }
        return rows.filter { NoteTypes.descriptor(for: $0.type).inMainList }
    }

    private var journalRows: [NoteSummary] {
        rows.filter(\.isJournal)
    }

    /// 日记模块列表：今天只留当天，其余按日期倒序。
    private var journalEntries: [JournalEntry] {
        switch app.nav.journalScope {
        case .today:
            let today = JournalDate.today()
            return app.journalEntries.filter { $0.date == today }
        case .all:
            return app.journalEntries
        case .templates:
            return []
        }
    }

    private var headTitle: String {
        if !query.isEmpty { return "搜索结果" }
        return app.nav.scope.title
    }

    private var headCount: Int {
        switch app.nav.active {
        case .notes: return rows.count
        case .journal:
            if !query.isEmpty { return rows.count }
            switch app.nav.journalScope {
            case .templates: return app.journalTemplateCount
            case .today, .all: return journalEntries.count
            }
        case .clips: return app.visibleClips.count
        case .tasks:
            if !query.isEmpty { return rows.count }
            return app.nav.taskScope == .inline
                ? app.todoOverview.count
                : app.taskBoardGroups.reduce(0) { $0 + $1.rows.count }
        case .other: return rows.count
        case .annotation: return rows.count
        }
    }

    /// 标题在列表行里拿到的宽度。行自己记不住（`List` 问行高那一趟按 0 宽摆行），
    /// 由这里收下再发回给行：见 `ListRowMetrics`。
    @State private var titleWidth: CGFloat = 0
    /// 批注转笔记失败的原因（标题不合规等）。用弹窗说明，原件保留。
    @State private var annotationConvertError: String?

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: Tokens.Space.sm) {
                if app.nav.active == .tasks { taskScopeTabs }
                searchField
            }
            .padding(Tokens.Space.md)
            List(selection: Binding(
                get: { app.selection },
                set: { app.select($0) }
            )) {
                // 待办模块的未完成与全部两个范围没有这一行（issue #70 第 5b 步）：
                // 页签就在正上方，组标题自己带条数，再加一行是重复。
                if app.showsListRangeHeader {
                    Section {
                        listRows
                    } header: {
                        rangeHeader
                    }
                } else {
                    Section {
                        listRows
                    }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .tint(Tokens.accent)
            .environment(\.defaultMinListRowHeight, 34)
            // 待办的 `↩` 打开选中项（计划 §10.6）。焦点在搜索框时不接管。
            .onKeyPress(.return) {
                guard app.nav.active == .tasks else { return .ignored }
                app.openSelectedTask()
                return .handled
            }

            if app.nav.active == .annotation {
                Divider()
                annotationExportRow
                    .background(Tokens.rail)
            } else if showsNewRow {
                Divider()
                newRow
                    .background(Tokens.rail)
            }
        }
        .background(Tokens.rail)
        // 窄列表栏里两行标题会把副信息挤掉（issue #70 验收）：行高必须按标题实际宽度算。
        // 报回来的 0 要丢掉——那是 `List` 问行高时按 0 宽摆行量到的，不是真宽度。
        .environment(\.listTitleWidth, titleWidth > 0 ? titleWidth : nil)
        .onPreferenceChange(ListRowTitleWidthKey.self) { width in

            guard width > 0, abs(width - titleWidth) > 0.5 else { return }
            titleWidth = width
        }
        .alert("不能转为笔记", isPresented: Binding(
            get: { annotationConvertError != nil },
            set: { if !$0 { annotationConvertError = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(annotationConvertError ?? "")
        }
    }

    /// 列表顶部的范围头：「未完成 5」。待办的未完成与全部两个范围不显示（见 `body`）。
    private var rangeHeader: some View {
        HStack(spacing: 0) {
            Text(headTitle)
            Spacer(minLength: Tokens.Space.sm)
            Text("\(headCount)")
                .monospacedDigit()
                // 计数是次级信息：比标题低一档，跟模块栏的计数同一个 token。
                .font(.system(size: Tokens.TypeScale.meta.size))
        }
        .font(.system(size: Tokens.TypeScale.label.size, weight: .medium))
        .foregroundStyle(Tokens.ink2)
        // 侧栏 List 给 Section 头的尾边距比行小得多：不加这一段，计数会贴到
        // 面板右缘、落进滚动条盖住的那一条，也不与行内容的右缘共线。
        .padding(.trailing, Tokens.Space.md)
    }

    // MARK: - 底部新建

    /// 日记的模板占满中栏，底层没有列表，不摆新建行。
    private var showsNewRow: Bool {
        if app.nav.active == .annotation { return false }
        if app.nav.active == .journal {
            switch app.nav.journalScope {
            case .templates: return false
            case .today, .all: return true
            }
        }
        return true
    }

    private var newRowTitle: String {
        switch app.nav.active {
        case .notes: return "新建笔记"
        case .journal: return "今天的日记"
        case .clips: return "新建剪藏"
        case .tasks: return "新建待办"
        case .other: return "新建其他条目"
        case .annotation: return "添加批注…"
        }
    }

    /// 列表底部的固定新建入口。与 `⌘N` 走同一个入口，按模块分流。
    ///
    /// 日记模块在右端多一个日历按钮（补记）：它只负责打开面板，不碰新建那条路径。
    private var newRow: some View {
        HStack(spacing: 0) {
            Button {
                app.newInActiveModule()
            } label: {
                HStack(spacing: Tokens.Space.sm) {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .semibold))
                    Text(newRowTitle)
                        .font(.system(size: Tokens.TypeScale.body.size))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Tokens.ink2)
                .padding(.horizontal, Tokens.Space.md)
                .padding(.vertical, Tokens.Space.sm)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("\(newRowTitle)（⌘N）")
            .accessibilityIdentifier("list-new-item")

            if app.nav.active == .journal {
                Button {
                    app.openBackdateSheet()
                } label: {
                    Image(systemName: "calendar.badge.clock")
                        .font(.system(size: 11))
                        .foregroundStyle(Tokens.ink2)
                        .padding(.leading, 2)
                        .padding(.trailing, 10)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("补记日记")
                .help("补记日记（⇧⌘D）")
                .accessibilityIdentifier("list-backdate")
            }
        }
        .padding(.horizontal, Tokens.Space.md)
        .padding(.vertical, Tokens.Space.xxs)
    }

    // MARK: - 列表内容

    @ViewBuilder
    private var listRows: some View {
        if app.nav.active == .clips {
            clipRows
        } else if app.nav.active == .annotation {
            annotationListRows
        } else if !query.isEmpty {
            if rows.isEmpty {
                emptyRow
            } else {
                ForEach(noteRows) { note in
                    noteListRow(note)
                }
                ForEach(journalRows) { hit in
                    journalHitRow(hit)
                }
            }
        } else if app.nav.active == .tasks {
            taskListRows
        } else if app.nav.active == .journal {
            journalRowsOrHint
        } else if rows.isEmpty {
            emptyRow
        } else {
            ForEach(rows) { note in
                noteListRow(note)
            }
        }
    }

    @ViewBuilder
    private var clipRows: some View {
        if app.visibleClips.isEmpty {
            emptyRow
        } else {
            ForEach(app.visibleClips) { clip in
                let isSelected = app.selection == clip.id
                ClipRow(clip: clip, isSelected: isSelected)
                    .listRowBackground(selectionBackground(isSelected))
                    .tag(clip.id)
                    .contextMenu {
                        Button(clip.status == .archived ? "取消归档" : "归档") {
                            app.setClipStatus(
                                id: clip.id,
                                status: clip.status == .archived ? .read : .archived
                            )
                        }
                        Button("删除剪藏", role: .destructive) {
                            app.deleteClip(id: clip.id)
                        }
                    }
            }
        }
    }

    @ViewBuilder
    private var journalRowsOrHint: some View {
        if case .templates = app.nav.journalScope {
            hintRow("模板在中栏显示")
        } else if journalEntries.isEmpty {
            emptyRow
        } else {
            ForEach(journalEntries) { entry in
                journalRow(entry)
            }
        }
    }

    // MARK: - 待办

    /// 待办列表：按状态分组；「行内待办」范围用现有日记待办行样式。
    ///
    /// 完成与已取消默认折叠（计划 §10.2），折叠后只留组标题与条数。
    @ViewBuilder
    private var taskListRows: some View {
        if app.nav.taskScope == .inline {
            if app.todoOverview.isEmpty {
                taskEmptyRow
            } else {
                ForEach(app.todoOverview) { todo in
                    inlineTodoRow(todo)
                }
            }
        } else if app.taskBoardGroups.isEmpty {
            taskEmptyRow
        } else {
            ForEach(app.taskBoardGroups) { group in
                Section {
                    if !app.isTaskGroupCollapsed(group.status) {
                        ForEach(group.rows) { row in
                            taskRow(row)
                        }
                    }
                } header: {
                    taskGroupHeader(group)
                }
            }
        }
    }

    private func taskGroupHeader(_ group: TaskBoard.Group) -> some View {
        let collapsed = app.isTaskGroupCollapsed(group.status)
        return Group {
            if group.status.isFinished {
                // 只有完成与已取消可折叠（计划 §10.2）：两者是按钮，键盘与旁白都能识别。
                Button {
                    app.toggleTaskGroup(group.status)
                } label: {
                    taskGroupHeaderContent(group, collapsed: collapsed)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(group.title) \(group.rows.count) 条")
                .accessibilityHint(collapsed ? "展开这一组" : "收起这一组")
                .help("\(collapsed ? "展开" : "收起")「\(group.title)」")
            } else {
                taskGroupHeaderContent(group, collapsed: false)
            }
        }
        .font(.system(size: Tokens.TypeScale.label.size, weight: .medium))
        .foregroundStyle(Tokens.ink2)
        // 与列表标题同一个尾边距：否则计数会贴到面板右缘（见上面 Section 头的说明）。
        .padding(.trailing, Tokens.Space.md)
    }

    private func taskGroupHeaderContent(_ group: TaskBoard.Group, collapsed: Bool) -> some View {
        HStack(spacing: Tokens.Space.xs) {
            if group.status.isFinished {
                Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                    .font(.system(size: Tokens.TypeScale.meta.size, weight: .semibold))
                    .frame(width: 8)
                    .accessibilityHidden(true)
            }
            Text(group.title)
            Spacer(minLength: Tokens.Space.sm)
            Text("\(group.rows.count)")
                .monospacedDigit()
                .font(.system(size: Tokens.TypeScale.meta.size))
        }
        .contentShape(Rectangle())
    }

    private func taskRow(_ row: TaskBoardRow) -> some View {
        let isSelected = app.selection == row.id
        return TaskListRow(row: row, isSelected: isSelected)
            .listRowBackground(selectionBackground(isSelected))
            .tag(row.id)
            .help(row.title)
            .contextMenu {
                Button("删除待办", role: .destructive) {
                    app.deleteNote(id: row.id)
                }
            }
    }

    /// 行内待办行：沿用旧总览的 `BrowsingRow` 样式，点击仍跳到最近出现的那天。
    private func inlineTodoRow(_ todo: JournalTodo) -> some View {
        Button {
            app.jumpToTodo(todo)
        } label: {
            BrowsingRow(title: todo.text, detail: todo.detail, symbol: "arrow.right", isSelected: false, titleLines: 2)
                .padding(.horizontal, Tokens.Space.xs)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(todo.text)
        .accessibilityValue(todo.detail)
        .help("跳到 \(todo.lastDate) 的日记")
    }

    /// 待办空态（计划 §10.3）。
    private var taskEmptyRow: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.xs) {
            Text("没有待办")
                .font(.system(size: Tokens.TypeScale.body.size, weight: .semibold))
                .foregroundStyle(Tokens.ink)
            Text("在日记里写 `- [ ] [[标题]]`，或按 ⌘N 新建待办。")
                .font(.system(size: Tokens.TypeScale.label.size))
                .foregroundStyle(Tokens.ink2)
        }
        // 与 `hintRow` 同一套换行设置：List 行默认只给一行高，不放开就截成「或按…」。
        .lineLimit(nil)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, Tokens.Space.sm)
    }

    // MARK: - 批注列表（issue #120）

    @ViewBuilder
    private var annotationListRows: some View {
        if !query.isEmpty {
            let rows = app.annotationRows()
            if rows.isEmpty {
                emptyRow
            } else {
                ForEach(rows) { row in annotationListRow(row) }
            }
        } else if app.nav.annotationScope == .bySource {
            let groups = app.annotationSourceGroups()
            if groups.isEmpty {
                emptyRow
            } else {
                ForEach(groups) { group in
                    Text(group.title)
                        .font(.system(size: Tokens.TypeScale.label.size, weight: .medium))
                        .foregroundStyle(Tokens.ink2)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(group.title)
                        .listRowSeparator(.hidden)
                        .padding(.top, Tokens.Space.sm)
                    ForEach(group.rows) { row in annotationListRow(row) }
                }
            }
        } else {
            let rows = app.annotationRows()
            if rows.isEmpty {
                emptyRow
            } else {
                ForEach(rows) { row in annotationListRow(row) }
            }
        }
    }

    @ViewBuilder
    private func annotationListRow(_ row: AnnotationListRow) -> some View {
        let isSelected = app.selection == row.id
        let symbol = row.placement.isPending || row.placement.isSourceDeleted
            ? "exclamationmark.bubble" : "text.bubble"
        Group {
            if row.searchContexts.isEmpty {
                BrowsingRow(
                    title: row.title,
                    detail: row.detail,
                    symbol: symbol,
                    isSelected: isSelected
                )
            } else {
                annotationSearchRow(row, symbol: symbol, isSelected: isSelected)
            }
        }
        .listRowBackground(selectionBackground(isSelected))
        .help(([row.title, row.detail] + row.searchContexts.map(\.display))
            .filter { !$0.isEmpty }
            .joined(separator: "\n"))
        .tag(row.id)
        .contextMenu {
            Button("独立打开") { app.openAnnotation(id: row.id) }
            Button("回到原文") { _ = app.openAnnotationSource(id: row.id) }
            Button("转为笔记") {
                if let error = app.convertAnnotationToNoteWithError(id: row.id).error {
                    annotationConvertError = error
                }
            }
            Divider()
            Button("删除批注", role: .destructive) { app.deleteAnnotation(id: row.id) }
        }
    }

    /// 搜索结果行：命中字段/状态一行，下面每个命中字段各给一段含关键词的上下文。
    private func annotationSearchRow(
        _ row: AnnotationListRow,
        symbol: String,
        isSelected: Bool
    ) -> some View {
        HStack(alignment: .top, spacing: Tokens.Space.sm) {
            Image(systemName: symbol)
                .font(.system(size: Tokens.TypeScale.label.size))
                .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(Tokens.ink2))
                .frame(width: 16)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                Text(row.title)
                    .font(Tokens.serif(Tokens.TypeScale.listTitle.size, isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(Tokens.ink))
                    .lineLimit(1)
                if !row.detail.isEmpty {
                    Text(row.detail)
                        .font(.system(size: Tokens.TypeScale.label.size))
                        .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(Tokens.ink2))
                        .lineLimit(1)
                }
                ForEach(Array(row.searchContexts.enumerated()), id: \.offset) { _, context in
                    // 长关键词在窄列表里可折两行，避免开头上下文把命中词挤出可视宽。
                    Text(context.display)
                        .font(.system(size: Tokens.TypeScale.label.size))
                        .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(Tokens.ink2))
                        .lineLimit(2)
                        .truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "checkmark")
                .font(.system(size: Tokens.TypeScale.label.size, weight: .semibold))
                .foregroundStyle(.primary)
                .opacity(isSelected ? 1 : 0)
                .accessibilityHidden(true)
        }
        .padding(.vertical, ListRowMetrics.verticalPadding)
        .frame(minHeight: ListRowMetrics.minimumHeight)
        .fixedSize(horizontal: false, vertical: true)
        .contentShape(Rectangle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// 批注模块底部的导出入口：明确由用户点击，打开系统保存面板写 Markdown 汇总。
    private var annotationExportRow: some View {
        Button {
            AnnotationExportAction.exportUsingPanel(app: app)
        } label: {
            HStack(spacing: Tokens.Space.sm) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 11, weight: .medium))
                Text("导出批注 Markdown…")
                    .font(.system(size: Tokens.TypeScale.body.size))
                Spacer(minLength: 0)
            }
            .foregroundStyle(Tokens.ink2)
            .padding(.horizontal, Tokens.Space.md)
            .padding(.vertical, Tokens.Space.sm)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("把全部批注按来源分组导出为 Markdown 汇总")
        .accessibilityLabel("导出批注 Markdown")
        .accessibilityIdentifier("annotation-export-markdown")
    }

    private func noteListRow(_ note: NoteSummary) -> some View {
        let isSelected = note.id == app.selection
        let isOther = note.type == NoteTypes.otherID
        return BrowsingRow(
            title: note.title,
            detail: note.snippet,
            symbol: note.status.symbolName,
            isSelected: isSelected,
            emphasizesSymbol: note.status == .evergreen
        )
        .listRowBackground(selectionBackground(isSelected))
        .help(note.title)
        .tag(note.id)
        .contextMenu {
            if note.type == NoteTypes.noteID {
                Button("移到其他") { app.moveNote(id: note.id, to: .other) }
            } else if isOther {
                Button("移到笔记") { app.moveNote(id: note.id, to: .notes) }
            }
            Button(isOther ? "删除条目" : "删除笔记", role: .destructive) {
                app.deleteNote(id: note.id)
            }
        }
    }

    private func journalRow(_ entry: JournalEntry) -> some View {
        journalRow(
            id: entry.id, title: entry.date,
            detail: "\(entry.weekday) · 未完成 \(entry.openTodoCount) 条"
        )
    }

    private func journalHitRow(_ hit: NoteSummary) -> some View {
        journalRow(
            id: hit.id, title: hit.title,
            detail: hit.snippet.isEmpty ? "命中正文" : hit.snippet
        )
    }

    private func journalRow(id: String, title: String, detail: String) -> some View {
        let isSelected = app.selection == id
        return BrowsingRow(title: title, detail: detail, symbol: "calendar", isSelected: isSelected)
            .listRowBackground(selectionBackground(isSelected))
            .tag(id)
            .contextMenu {
                Button("删除日记", role: .destructive) {
                    app.deleteNote(id: id)
                }
            }
    }

    private func selectionBackground(_ isSelected: Bool) -> some View {
        RoundedRectangle(cornerRadius: Tokens.Radius.row)
            .fill(isSelected ? Tokens.selectedFill : .clear)
            .padding(.horizontal, Tokens.Space.md)
            .padding(.vertical, Tokens.Space.xxs)
    }

    // MARK: - 搜索框

    private var searchField: some View {
        HStack(spacing: Tokens.Space.sm) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: Tokens.TypeScale.label.size))
                .foregroundStyle(Tokens.ink2)
                .accessibilityHidden(true)
            TextField("搜索\(app.nav.active.title)", text: Binding(
                get: { app.searchQuery },
                set: { app.searchQuery = $0 }
            ))
            .textFieldStyle(.plain)
            .font(.system(size: Tokens.TypeScale.body.size))
            .accessibilityIdentifier("list-search")
            if !app.searchQuery.isEmpty {
                Button {
                    app.searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: Tokens.TypeScale.label.size))
                        .foregroundStyle(Tokens.ink2)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, Tokens.Space.md)
        .padding(.vertical, Tokens.Space.sm)
        .background(Tokens.panel, in: RoundedRectangle(cornerRadius: Tokens.Radius.row))
    }

    // MARK: - 待办范围页签

    /// 待办的范围页签（计划 §10.2）：未完成、全部、行内待办。
    ///
    /// 待办模块栏只有模块项，范围收在列表栏顶部这三格。样式与右栏「详情 / AI」页签一致：
    /// 选中底色 `selectedFill`、文字 `selectedInk`、稍重字重与辅助功能选中语义。
    private var taskScopeTabs: some View {
        HStack(spacing: 3) {
            ForEach([TaskScope.open, .all, .inline], id: \.self) { scope in
                let selected = app.nav.taskScope == scope
                Button {
                    app.applyScope(.task(scope))
                } label: {
                    Text(scope.title)
                        .font(.system(size: Tokens.TypeScale.label.size, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Tokens.selectedInk : Tokens.ink2)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: Tokens.Radius.row, style: .continuous)
                                .fill(selected ? Tokens.selectedFill : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help(scope.title)
                .accessibilityIdentifier("task-scope-\(scope.title)")
            }
        }
    }

    // MARK: - 空态

    private func hintRow(_ text: String) -> some View {
        Text(text)
            .font(.system(size: Tokens.TypeScale.body.size))
            .foregroundStyle(Tokens.ink2)
            .lineLimit(nil)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, Tokens.Space.sm)
    }

    private var emptyRow: some View { hintRow(emptyText) }

    private var emptyText: String {
        if !query.isEmpty { return "没有命中" }
        switch app.nav.active {
        case .clips:
            if app.clipTotalCount == 0 { return "还没有剪藏。按 ⌘⇧V 收一篇。" }
            if case .pending = app.nav.clipScope { return "没有待整理的剪藏。" }
            return "这个范围里没有剪藏"
        case .journal:
            return app.journalEntries.isEmpty
                ? "还没有日记。按 ⌘⇧J 打开今天，或按 ⇧⌘D 补记某天。"
                : "今天还没有日记。⌘⇧J 建一篇，⇧⌘D 补记别的日子。"
        case .notes:
            if case .tag = app.nav.noteScope, app.noteCount > 0 { return "这个标签下没有笔记" }
            return app.noteCount == 0 ? "还没有笔记。按 ⌘N 开始。" : "这个范围里没有笔记"
        case .tasks:
            return app.nav.taskScope == .inline
                ? "日记里还没有行内待办。写 `- [ ] 条目` 就会出现在这里。"
                : "没有待办"
        case .other:
            if case .tag = app.nav.otherScope, app.otherCount > 0 { return "这个标签下没有条目" }
            if case .untagged = app.nav.otherScope, app.otherCount > 0 { return "没有无标签的条目" }
            return app.otherCount == 0 ? "还没有其他条目。按 ⌘N 新建。" : "这个范围里没有条目"
        case .annotation:
            switch app.nav.annotationScope {
            case .pending:
                return app.annotationPendingCount == 0
                    ? "没有待重新定位的批注。原文已删除的批注在「全部」里带标记显示。"
                    : "这个范围里没有批注"
            case .tag:
                return "这个标签下没有批注"
            case .all, .bySource:
                return app.annotationCount == 0
                    ? "还没有批注。在原文里选中文字右键「添加批注…」。"
                    : "这个范围里没有批注"
            }
        }
    }
}

// MARK: - 行

/// 模块列表与快速打开共用标题、辅助行、图标列及选中标记。
///
/// 正文与待办行是同一个 `ListRowBody`：行高按标题实际宽度算足，窄栏里两行标题
/// 不会把副信息挤掉（见 `ListRowMetrics`）。
struct BrowsingRow: View {
    let title: String
    let detail: String
    let symbol: String
    let isSelected: Bool
    var emphasizesSymbol = false
    var titleLines = 1

    var body: some View {
        ListRowBody(
            glyph: .symbol(symbol),
            iconTint: emphasizesSymbol ? Tokens.accent : Tokens.ink2,
            title: title,
            detail: detail,
            titleLines: titleLines,
            isSelected: isSelected
        )
    }
}

/// 剪藏列表行的副信息。列表栏与新版侧栏共用这一份：日期 · 待整理状态 · 站点 · 前两个标签。
enum ClipListFormat {
    static func detail(for clip: ClipSummary) -> String {
        let date = dateFormatter.string(from: Date(timeIntervalSince1970: Double(clip.createdAt) / 1000))
        let queue = clip.aiState == .done ? [] : [clip.aiState.label]
        return ([date] + queue + [clip.site] + Array(clip.tags.prefix(2)))
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd"
        return formatter
    }()
}

private struct ClipRow: View {
    let clip: ClipSummary
    let isSelected: Bool

    private var symbol: String {
        switch clip.status {
        case .unread: return "circle.fill"
        case .read: return "circle"
        case .archived: return "archivebox"
        }
    }

    private var detail: String { ClipListFormat.detail(for: clip) }

    var body: some View {
        BrowsingRow(
            title: clip.title,
            detail: detail,
            symbol: symbol,
            isSelected: isSelected,
            emphasizesSymbol: clip.status == .unread
        )
        .accessibilityRepresentation {
            Text("\(clip.title) · \(clip.status.label) · \(detail)")
        }
        .help([clip.title, clip.status.label, detail].joined(separator: "\n"))
    }
}
