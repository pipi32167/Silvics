import SwiftUI

/// 未链接提及的批量整理。
///
/// 流程固定三步：选择 → 看 diff → 转换。
/// 转换是不可逆的正文改动（有撤销，但先看 diff 是设计文档 5.3 的硬要求）。
struct MentionSheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss

    private enum Phase {
        case select
        case preview
        case done
    }

    @State private var phase: Phase = .select
    @State private var selectedTargets: Set<String> = []
    @State private var previews: [NoteConversion] = []
    @State private var converted = 0
    @State private var conversionError: String?

    private var groups: [MentionGroup] { app.mentionGroups }

    private var selectedOccurrenceIds: [Int64] {
        groups.filter { selectedTargets.contains($0.targetId) }.flatMap { $0.occurrences.map(\.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.lg) {
            header

            Divider()

            switch phase {
            case .select: selectList
            case .preview: previewList
            case .done: doneView
            }

            if let conversionError {
                FormFeedback(text: conversionError, kind: .warning)
            }
            Divider()
            footer
        }
        .padding(Tokens.Space.xl)
        .frame(width: 680)
        .frame(minHeight: 280, idealHeight: 520, maxHeight: 520)
        .background(Tokens.panel)
        .onAppear {
            app.refreshMentionGroups()
            #if DEBUG
            // 仅用于取证：`SILVICS_SHOW=mentions-preview` 启动时直接进 diff 预览。
            if ProcessInfo.processInfo.environment["SILVICS_SHOW"] == "mentions-preview" {
                selectedTargets = Set(groups.map(\.targetId))
                makePreview()
            }
            #endif
        }
    }

    // MARK: - 头尾

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.Space.md) {
            Text("未链接提及")
                .font(FormTypography.title)
                .accessibilityAddTraits(.isHeader)
            Text("\(groups.reduce(0) { $0 + $1.count }) 处 / \(groups.count) 个目标")
                .font(FormTypography.detail.monospacedDigit())
                .foregroundStyle(Tokens.ink2)
            Spacer()
            if phase == .select, !groups.isEmpty {
                Button("全选") { selectedTargets = Set(groups.map(\.targetId)) }
                    .buttonStyle(.link)
                Button("清空") { selectedTargets.removeAll() }
                    .buttonStyle(.link)
            }
        }
    }

    private var footer: some View {
        SheetActions {
            if phase == .select {
                Button("全部转换…") {
                    selectedTargets = Set(groups.map(\.targetId))
                    makePreview()
                }
                .buttonStyle(.link)
                .disabled(groups.isEmpty)
            }
            switch phase {
            case .select:
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("预览改动") { makePreview() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selectedOccurrenceIds.isEmpty)
            case .preview:
                Button("返回") {
                    conversionError = nil
                    phase = .select
                }
                .keyboardShortcut(.cancelAction)
                Button("确认转换") { commit() }
                    .keyboardShortcut(.defaultAction)
            case .done:
                if app.canUndoConversion {
                    Button("撤销这次转换") {
                        app.undoLastConversion()
                        phase = .select
                        app.refreshMentionGroups()
                    }
                }
                Button("完成") { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .onExitCommand { dismiss() }
            }
        }
    }

    // MARK: - 选择

    private var selectList: some View {
        Group {
            if groups.isEmpty {
                emptyState("没有未链接提及。正文里写到已有标题时，这里会出现。")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Tokens.Space.md) {
                        ForEach(groups) { group in
                            groupRow(group)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private func groupRow(_ group: MentionGroup) -> some View {
        let isOn = selectedTargets.contains(group.targetId)
        return Button {
            if isOn { selectedTargets.remove(group.targetId) } else { selectedTargets.insert(group.targetId) }
        } label: {
            HStack(alignment: .top, spacing: Tokens.Space.md) {
                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                    .font(.system(size: 12))
                    .foregroundStyle(isOn ? Color.accentColor : Color.secondary)
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: Tokens.Space.sm) {
                        Text(group.targetTitle)
                            .font(PanelFont.text(.medium))
                            .lineLimit(1)
                        Text("\(group.count) 处 · \(group.noteCount) 篇")
                            .font(FormTypography.detail.monospacedDigit())
                            .foregroundStyle(Tokens.ink2)
                        if group.occurrences.contains(where: { $0.kind == .partial }) {
                            Text("模糊匹配")
                                .font(FormTypography.detail)
                                .foregroundStyle(Tokens.ink2)
                        }
                        Spacer()
                    }
                    ForEach(group.occurrences.prefix(2)) { occurrence in
                        Text(occurrence.snippet)
                            .font(PanelFont.label())
                            .foregroundStyle(Tokens.ink2)
                            .lineLimit(2)
                    }
                }
            }
            .padding(Tokens.Space.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Tokens.Radius.row, style: .continuous)
                    .fill(Color.primary.opacity(isOn ? 0.075 : 0.04))
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    // MARK: - Diff

    private var previewList: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.sm) {
            Text("转换会插入 \(previews.reduce(0) { $0 + $1.insertedCount }) 个引用，改动 \(previews.count) 篇笔记的正文。")
                .font(FormTypography.detail)
                .foregroundStyle(Tokens.ink2)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: Tokens.Space.lg) {
                    ForEach(previews) { conversion in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(conversion.note.title)
                                .font(FormTypography.label)
                            ForEach(Array(LineDiff.changes(old: conversion.previousBody, new: conversion.note.body).enumerated()), id: \.offset) { _, change in
                                VStack(alignment: .leading, spacing: 2) {
                                    if let old = change.oldLine {
                                        diffLine(old, tone: .removed)
                                    }
                                    if let new = change.newLine {
                                        diffLine(new, tone: .added)
                                    }
                                }
                            }
                        }
                        .padding(Tokens.Space.md)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: Tokens.Radius.row, style: .continuous)
                                .fill(Color.primary.opacity(0.04))
                        )
                    }
                }
            }
        }
    }

    private enum DiffTone { case added, removed }

    private func diffLine(_ text: String, tone: DiffTone) -> some View {
        HStack(alignment: .top, spacing: Tokens.Space.sm) {
            Text(tone == .added ? "+" : "−")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(tone == .added ? Color.green : Color.red)
            Text(text.isEmpty ? " " : text)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(tone == .added ? Color.primary : Color.secondary)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(tone == .added ? Color.green.opacity(0.10) : Color.red.opacity(0.07))
        )
    }

    // MARK: - 完成

    private var doneView: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(Tokens.ink2)
            Text("已转换 \(converted) 处提及。")
                .font(PanelFont.text())
            Text("需要还原可按「撤销这次转换」，或用菜单「编辑 → 撤销上次批量转换」。")
                .font(FormTypography.detail)
                .foregroundStyle(Tokens.ink2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 动作

    private func makePreview() {
        let ids = selectedOccurrenceIds
        guard !ids.isEmpty else { return }
        previews = app.previewMentionConversion(ids: ids)
        conversionError = previews.isEmpty ? "所选提及已发生变化。请重新选择后再预览。" : nil
        phase = previews.isEmpty ? .select : .preview
    }

    private func commit() {
        let inserted = previews.reduce(0) { $0 + $1.insertedCount }
        if app.convertMentions(ids: selectedOccurrenceIds) {
            converted = inserted
            phase = .done
            app.refreshMentionGroups()
        } else {
            conversionError = "转换未完成。请返回并重新预览改动。"
        }
    }

    private func emptyState(_ text: String) -> some View {
        VStack(spacing: Tokens.Space.md) {
            Image(systemName: "link.badge.plus")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(.quaternary)
            Text(text)
                .font(PanelFont.text())
                .foregroundStyle(Tokens.ink2)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }
}
