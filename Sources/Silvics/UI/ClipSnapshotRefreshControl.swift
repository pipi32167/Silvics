import SwiftUI

/// 剪藏「补抓原版」的入口：按钮加一行状态。同一个动作也会把正文里仍是远程地址的图片
/// 存到本地（正文文字、批注与阅读状态不动）。
///
/// 两处资料页共用：精修稿右栏的「资料」页签（`RefinedClipMaterialsPage`，`refined: true`）与
/// 旧窗口的右栏（`ContextPanelView`，`refined: false`），只换字阶与颜色。
///
/// - 无网址 / PDF：**不显示按钮**，给一行说明（`ClipSnapshotTarget.unavailableReason`），不给误操作。
/// - 进行中：按钮禁用，旁边转圈与文案；重复点击由 `AppState.refreshClipSnapshot` 的「进行中不再启动」兜底。
/// - 成功 / 失败：状态文案在按钮下面，失败用警示图标与主要文字色（不只靠颜色）。
///
/// 辅助功能标识：`clip-snapshot-refresh`（按钮）、`clip-snapshot-refresh-status`（状态行）、
/// `clip-snapshot-refresh-unavailable`（不提供入口时的说明）。
struct ClipSnapshotRefreshControl: View {
    @EnvironmentObject private var app: AppState
    let note: Note
    /// 精修稿右栏的字阶与取值；false = 旧右栏（`PanelFont` + `Tokens`）。
    var refined: Bool = true

    private var state: ClipSnapshotRefresh { app.clipSnapshotRefresh(for: note.id) }
    private var hasSnapshot: Bool { app.clipHasSnapshot(id: note.id) }

    private var bodyFont: Font {
        refined ? PanelFont.font(refinedBase - 0.5) : PanelFont.control()
    }

    private var metaFont: Font {
        refined ? PanelFont.font(max(refinedBase - 3, 10)) : PanelFont.meta()
    }

    private var primaryInk: Color { refined ? RefinedStyle.panelInk : Tokens.ink }
    private var secondaryInk: Color { refined ? RefinedStyle.panelInk2 : Tokens.ink2 }
    private var actionInk: Color { refined ? RefinedStyle.panelAccent : Tokens.accent }

    /// 精修稿右栏的字阶基准：面板字号 + 1.5（与 `RefinedPanelFont` 同一取值）。
    private var refinedBase: CGFloat { CGFloat(Theme.appearance.panelSize) + 1.5 }

    var body: some View {
        VStack(alignment: .leading, spacing: refined ? 6 : 5) {
            if ClipSnapshotTarget.url(for: note) != nil {
                HStack(spacing: 8) {
                    Button {
                        Task { await app.refreshClipSnapshot(id: note.id) }
                    } label: {
                        Label("补抓原版", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.plain)
                    .font(bodyFont)
                    .foregroundStyle(actionInk)
                    .disabled(state.isRunning)
                    .help("重新渲染网页并更新原版快照；同时把正文里仍是远程地址的图片存到本地。正文文字、标题、摘要、批注与阅读状态都不动。")
                    .accessibilityLabel("补抓原版")
                    .accessibilityIdentifier("clip-snapshot-refresh")
                    if state.isRunning {
                        ProgressView().controlSize(.small)
                    }
                }
            } else if let reason = ClipSnapshotTarget.unavailableReason(for: note) {
                Text(reason)
                    .font(metaFont)
                    .foregroundStyle(secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("clip-snapshot-refresh-unavailable")
            }
            if let status = ClipSnapshotRefreshText.status(state, hasSnapshot: hasSnapshot) {
                Text(status.text)
                    .font(metaFont)
                    .foregroundStyle(status.isWarning ? primaryInk : secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(status.isWarning ? "注意：\(status.text)" : status.text)
                    .accessibilityIdentifier("clip-snapshot-refresh-status")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
