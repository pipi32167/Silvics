import AppKit
import SwiftUI

/// 关于页：版本、数据目录、链接，以及重置入口。
struct AboutSettingsPane: View {
    @EnvironmentObject private var app: AppState
    @State private var isConfirmingReset = false

    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0"
    }

    private var build: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
    }

    private var dataDirectory: URL? {
        // 显示真正在用的库目录：取证与测试把 `SILVICS_DB` 指到沙箱时，
        // 这一行不能再写死默认位置，否则截图与实际的隔离状态对不上。
        if let path = app.databasePath {
            return URL(fileURLWithPath: path).deletingLastPathComponent()
        }
        return try? AppDatabase.defaultDirectory()
    }

    private var clipStats: (count: Int, chars: Int) {
        let clips = app.clipSummaries
        return (clips.count, clips.reduce(0) { $0 + $1.charCount })
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("剪藏") {
                    Text("\(clipStats.count) 条 · \(clipStats.chars) 字")
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                HStack(alignment: .center, spacing: 16) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 72, height: 72)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Silvics")
                            .font(.largeTitle.bold())
                        Text("版本 \(version)（\(build)）")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text("笔记需要培育，不需要归档。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }

            UpdateSettingsSection(updates: app.updates)

            Section("数据") {
                VStack(alignment: .leading, spacing: 4) {
                    Text("数据库目录")
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "folder.fill")
                            .foregroundStyle(.secondary)
                            .font(.system(size: 12))
                            .padding(.top, 2)
                        Text(dataDirectory?.path ?? "—")
                            .font(.system(size: 11, design: .monospaced))
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                HStack(spacing: 8) {
                    Button("在 Finder 中显示") {
                        guard let dataDirectory else { return }
                        NSWorkspace.shared.activateFileViewerSelecting([dataDirectory])
                    }
                    .controlSize(.small)
                    .disabled(dataDirectory == nil)

                    Button("立即保存当前笔记") {
                        app.flushPendingSave()
                    }
                    .controlSize(.small)
                }
            }

            Section("项目") {
                Link("GitHub 仓库", destination: URL(string: "https://github.com/pipi32167/Silvics")!)
                Link("最新版本", destination: URL(string: "https://github.com/pipi32167/Silvics/releases/latest")!)
                Text("Markdown 纯文本 + [[引用]] + 自动生成连接。")
                    .font(FormTypography.detail)
                    .foregroundStyle(Tokens.ink2)
            }

            Section {
                HStack(spacing: 8) {
                    Button("恢复外观默认") {
                        app.resetAppearance()
                    }
                    .controlSize(.small)
                    .disabled(app.appearance.isDefault)

                    Button("恢复全部设置…") {
                        isConfirmingReset = true
                    }
                    .controlSize(.small)
                    .tint(.red)
                }

                Text("外观默认只改字号、行距与字体。恢复全部设置会清空服务商与钥匙串里的密钥。")
                    .font(FormTypography.detail)
                    .foregroundStyle(Tokens.ink2)
            } header: {
                Text("重置")
            }
        }
        .confirmationDialog("恢复全部设置？", isPresented: $isConfirmingReset, titleVisibility: .visible) {
            Button("恢复全部设置", role: .destructive) { app.resetAllSettings() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会清空外观设置、全部服务商与钥匙串里的密钥。笔记不受影响。")
        }
        .settingsFormStyle()
    }
}
