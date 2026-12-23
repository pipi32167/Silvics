import SwiftUI

/// 「关于」页版本下面的更新区。原生 grouped Form，状态、开关与操作放在同一组里。
struct UpdateSettingsSection: View {
    @ObservedObject var updates: AppUpdateCoordinator

    var body: some View {
        Section {
            Toggle("自动更新", isOn: Binding(
                get: { updates.autoUpdateEnabled },
                set: { updates.setAutoUpdateEnabled($0) }
            ))
            .help("发现新版本后自动下载并校验，正常退出 Silvics 时安装。默认关闭。")

            LabeledContent("状态") {
                status
            }

            HStack(spacing: Tokens.Space.sm) {
                Button("检查更新") {
                    updates.checkNow()
                }
                .controlSize(.small)
                .disabled(!updates.canCheck)
                .help("立即向 GitHub 查询最新正式版，不等下一次后台检查。")

                if let title = updates.primaryActionTitle {
                    if updates.isBusy {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel("正在处理更新")
                        Text(title)
                            .font(FormTypography.detail)
                            .foregroundStyle(Tokens.ink2)
                    } else {
                        Button(title) {
                            updates.installNow()
                        }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                        .tint(Tokens.accent)
                        .disabled(!updates.canUpdate)
                        .help(updates.primaryActionHelp ?? "")
                    }
                }

                Spacer(minLength: 0)

                if let release = updates.phase.release,
                   case .failed = updates.phase {
                    Link("发布说明", destination: release.pageURL)
                        .font(FormTypography.detail)
                }
            }

            if case .failed(let failure) = updates.phase {
                FormFeedback(text: failure.message, kind: .warning)
            }

            if case .ready(let release, true) = updates.phase {
                Text("退出 Silvics 时安装 \(release.version)，不会自动重新启动。")
                    .font(FormTypography.detail)
                    .foregroundStyle(Tokens.ink2)
            }
        } header: {
            Text("更新")
        } footer: {
            Text("每 10 分钟检查一次。开启自动更新后，会在后台下载并校验，正常退出 Silvics 时安装；手动更新会先保存笔记再重新启动。")
                .font(FormTypography.detail)
                .foregroundStyle(Tokens.ink2)
        }
    }

    @ViewBuilder
    private var status: some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.Space.sm) {
            statusIcon
            Text(statusText)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(statusIsWarning ? Tokens.ink : Tokens.ink2)
                .accessibilityLabel("更新状态：\(statusText)")
        }
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch updates.phase {
        case .checking, .downloading, .verifying, .preparing, .installing:
            ProgressView()
                .controlSize(.small)
                .accessibilityHidden(true)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
        case .upToDate:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .accessibilityHidden(true)
        case .available, .ready:
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(Tokens.accent)
                .accessibilityHidden(true)
        case .idle:
            Image(systemName: "circle")
                .foregroundStyle(Tokens.ink3)
                .accessibilityHidden(true)
        }
    }

    private var statusIsWarning: Bool {
        if case .failed = updates.phase { return true }
        return false
    }

    private var statusText: String {
        switch updates.phase {
        case .idle:
            return "尚未检查"
        case .checking:
            return "正在检查…"
        case .upToDate(let version):
            return "已是最新版本（\(version)）"
        case .available(let release):
            return "发现新版本 \(release.version)"
        case .downloading(let release):
            if let progress = updates.downloadProgress, progress > 0 {
                return "正在下载 \(release.version)（\(Int(progress * 100))%）"
            }
            return "正在下载 \(release.version)…"
        case .verifying(let release):
            return "正在校验更新包 \(release.version)…"
        case .preparing(let release):
            return "正在准备更新包 \(release.version)…"
        case .ready(let release, true):
            return "\(release.version) 已下载，退出时安装"
        case .ready(let release, false):
            return "\(release.version) 已下载，等待安装"
        case .installing(let release):
            return "正在安装 \(release.version)…"
        case .failed:
            return "更新失败"
        }
    }
}
