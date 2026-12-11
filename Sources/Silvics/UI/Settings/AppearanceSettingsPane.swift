import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 外观设置。
///
/// 全部即时生效：拖动即写入 UserDefaults 并重排编辑区样式。
/// 改的是渲染参数，不碰正文——`note.body` 永远是纯文本。
struct AppearanceSettingsPane: View {
    @EnvironmentObject private var app: AppState

    @State private var draft = AppearanceSettings()
    @State private var isLoaded = false

    /// 字体安装与检查用 AppState 那一个：启动、窗口激活、设置页打开共用同一份状态。
    /// 进程在后台队列跑，下载 25 MB 不卡界面。
    private var installer: FontInstaller { app.fontInstaller }

    var body: some View {
        Form {
            previewSection

            Section {
                LabeledContent("正文字号") {
                    HStack(spacing: 12) {
                        Slider(value: $draft.bodySize, in: AppearanceSettings.bodySizeRange, step: 0.5)
                            .frame(maxWidth: 190)
                            .accessibilityLabel("正文字号")
                        Text(String(format: "%.1f pt", draft.bodySize))
                            .monospacedDigit()
                            .foregroundStyle(Tokens.ink2)
                            .frame(width: 48, alignment: .trailing)
                    }
                }

                LabeledContent("代码字号") {
                    HStack(spacing: 12) {
                        Slider(value: $draft.codeSize, in: AppearanceSettings.codeSizeRange, step: 0.5)
                            .frame(maxWidth: 190)
                            .accessibilityLabel("代码字号")
                        Text(String(format: "%.1f pt", draft.codeSize))
                            .monospacedDigit()
                            .foregroundStyle(Tokens.ink2)
                            .frame(width: 48, alignment: .trailing)
                    }
                }

                LabeledContent("行距") {
                    HStack(spacing: 12) {
                        Slider(value: $draft.lineSpacing, in: AppearanceSettings.lineSpacingRange, step: 1)
                            .frame(maxWidth: 190)
                            .accessibilityLabel("行距")
                        Text("\(Int(draft.lineSpacing)) pt")
                            .monospacedDigit()
                            .foregroundStyle(Tokens.ink2)
                            .frame(width: 48, alignment: .trailing)
                    }
                }

                LabeledContent("面板字号") {
                    HStack(spacing: 12) {
                        Slider(value: $draft.panelSize, in: AppearanceSettings.panelSizeRange, step: 0.5)
                            .frame(maxWidth: 190)
                            .accessibilityLabel("面板字号")
                            .accessibilityIdentifier("panel-size-slider")
                        Text(String(format: "%.1f pt", draft.panelSize))
                            .monospacedDigit()
                            .foregroundStyle(Tokens.ink2)
                            .frame(width: 48, alignment: .trailing)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Toggle("限制正文行宽", isOn: $draft.lineWidthEnabled)
                        .accessibilityIdentifier("line-width-toggle")
                    Text(AppearanceSettings.lineWidthHint)
                        .font(FormTypography.detail)
                        .foregroundStyle(Tokens.ink2)
                }

                Picker("大纲位置", selection: $draft.outlineSide) {
                    ForEach(AppearanceSettings.OutlineSide.allCases) { side in
                        Text(side.title).tag(side)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("outline-side")
            } header: {
                Text("文字")
            } footer: {
                Text("标题字号按正文比例缩放：正文 15 时一级标题 26。面板字号作用于右栏（详情 / AI）与弹窗预览。")
                    .font(FormTypography.detail)
                    .foregroundStyle(Tokens.ink2)
            }

            Section {
                HStack(spacing: 14) {
                    ForEach(AppearanceSettings.ThemeColor.allCases) { color in
                        Button {
                            draft.themeColor = color
                        } label: {
                            Circle()
                                .fill(Color(nsColor: color.swatch))
                                .frame(width: 20, height: 20)
                                .overlay(
                                    Circle()
                                        .strokeBorder(Tokens.ink.opacity(draft.themeColor == color ? 0.55 : 0),
                                                      lineWidth: 2)
                                        .padding(-3)
                                )
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help(color.title)
                        .accessibilityLabel(color.title)
                        .accessibilityAddTraits(draft.themeColor == color ? .isSelected : [])
                        .accessibilityIdentifier("theme-color-\(color.rawValue)")
                    }
                    Text(draft.themeColor.title)
                        .font(FormTypography.detail)
                        .foregroundStyle(Tokens.ink2)
                    Spacer()
                }
            } header: {
                Text("主题色")
            } footer: {
                Text("每个主题色各有一套浅色与深色值，切换后侧栏、纸面、选中态一起变。")
                    .font(FormTypography.detail)
                    .foregroundStyle(Tokens.ink2)
            }

            Section("字体") {
                Picker("字体族", selection: $draft.fontFamily) {
                    ForEach(AppearanceSettings.FontFamily.allCases) { family in
                        Text(app.isFontInstalled(family) ? family.title : "\(family.title)（未安装）").tag(family)
                    }
                }
                .accessibilityIdentifier("editor-font-family")

                if draft.fontFamily.requiresInstalledFont {
                    fontInstallation(for: draft.fontFamily)
                }
            }

            Section {
                HStack(spacing: 8) {
                    Button("恢复默认") {
                        draft = AppearanceSettings()
                    }
                    .controlSize(.small)
                    .disabled(draft.isDefault)

                    Spacer()

                    Text(draft.isDefault ? "当前为默认值" : "改动已保存")
                        .font(FormTypography.detail)
                        .foregroundStyle(Tokens.ink2)
                }
            }
        }
        .settingsFormStyle()
        .onAppear {
            if !isLoaded {
                draft = app.appearance
                isLoaded = true
            }
            // 打开设置页就查一次：不缓存「未安装」的结论。
            Task { await app.refreshFontAvailability() }
        }
        .onChange(of: draft) { _, newValue in
            guard isLoaded else { return }
            app.updateAppearance(newValue)
        }
    }

    // MARK: - 字体安装

    /// 选中需要自装字体的族时，给出真能点的动作。
    ///
    /// 只显提示不够——用户不知道去哪里找文件、文件该放哪。动作清单由
    /// `FontInstallActions` 决定：**已安装时不出现下载入口**（避免重复下载 25 MB），
    /// 改成「在字体册中显示」；未安装时才出下载 / 从文件安装 / 打开字体册。
    @ViewBuilder
    private func fontInstallation(for family: AppearanceSettings.FontFamily) -> some View {
        let installed = app.isFontInstalled(family)
        let actions = FontInstallActions.actions(for: family, installed: installed)

        VStack(alignment: .leading, spacing: 8) {
            if installed, let names = app.installedFontNames(for: family) {
                Label("已安装：\(names.displayName)", systemImage: "checkmark.seal")
                    .font(FormTypography.detail)
                    .foregroundStyle(Tokens.ink2)
                    .accessibilityIdentifier("font-install-state")
                if names.weights.count > 1 {
                    Text("可用字重：\(names.weights.joined(separator: "、"))")
                        .font(FormTypography.detail)
                        .foregroundStyle(Tokens.ink3)
                        .accessibilityIdentifier("font-install-weights")
                }
            } else {
                Text("系统里还没有安装\(family.title)。目前以系统衬线字体显示，装好后预览与编辑区立即改用这个字体。")
                    .font(FormTypography.detail)
                    .foregroundStyle(Tokens.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("font-install-state")
            }

            HStack(spacing: 8) {
                ForEach(actions, id: \.rawValue) { action in
                    actionButton(action, family: family)
                }
            }
            .controlSize(.small)
            .padding(.top, 2)

            if !installed {
                if family.canAutoInstall {
                    Text("霞鹜文楷是开源字体（OFL），从官方 release 下载，装到 ~/Library/Fonts。")
                        .font(FormTypography.detail)
                        .foregroundStyle(Tokens.ink3)
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("汉仪空山楷是专有字体，应用不能替你下载。个人非商用可在汉仪字库注册后免费获取（授权期 3 年），商用需购买授权。")
                            .font(FormTypography.detail)
                            .foregroundStyle(Tokens.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("「获取并安装…」会打开官方页面并盯下载目录：你把文件下下来，脚本校字体名后装好；已经下好了也可以用 .ttf / .otf / .ttc / .zip 从文件导入。")
                            .font(FormTypography.detail)
                            .foregroundStyle(Tokens.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityIdentifier("font-install-hanyi-note")
                }
            }

            installStatus
            if installer.isWatchingHanyi {
                Button("取消等待") {
                    installer.cancelHanyiWatch()
                }
                .controlSize(.small)
                .accessibilityIdentifier("font-install-hanyi-cancel")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func actionButton(_ action: FontInstallAction, family: AppearanceSettings.FontFamily) -> some View {
        switch action {
        case .downloadWenKai:
            Button("下载并安装霞鹜文楷") {
                Task {
                    await installer.installWenKai()
                    await app.refreshFontAvailability(force: true)
                }
            }
            .disabled(installer.isRunning)
            .accessibilityIdentifier("font-install-download")
        case .installFromFile:
            Button("从文件安装…") {
                chooseFontFile(for: family)
            }
            .disabled(installer.isRunning)
            .accessibilityIdentifier("font-install-from-file")
        case .watchHanyiDownload:
            Button("获取并安装…") {
                Task {
                    await installer.watchHanyiDownload()
                    await app.refreshFontAvailability(force: true)
                }
            }
            .disabled(installer.isRunning)
            .accessibilityIdentifier("font-install-hanyi-watch")
        case .openFontBook:
            Button("打开字体册") {
                openFontBook()
            }
            .accessibilityIdentifier("font-install-open-font-book")
        case .revealInFontBook:
            Button("在字体册中显示") {
                revealInFontBook(family: family)
            }
            .accessibilityIdentifier("font-install-reveal")
        case .openHanyiPage:
            Button("打开汉仪字库页面") {
                NSWorkspace.shared.open(FontInstallLinks.hanyiProductPage)
            }
            .accessibilityIdentifier("font-install-hanyi-page")
        }
    }

    @ViewBuilder
    private var installStatus: some View {
        switch installer.phase {
        case .idle:
            EmptyView()
        case .running(let text):
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text(text)
                    .font(FormTypography.detail)
                    .foregroundStyle(Tokens.ink2)
            }
            .accessibilityIdentifier("font-install-status")
        case .succeeded(let text):
            Label(text, systemImage: "checkmark.circle")
                .font(FormTypography.detail)
                .foregroundStyle(Tokens.ink2)
                .accessibilityIdentifier("font-install-status")
        case .failed(let text):
            Label(text, systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.red)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("font-install-status")
        }
    }

    /// 选一个字体文件。系统面板只让选字体类型，最终拦截靠脚本的字体头校验。
    private func chooseFontFile(for family: AppearanceSettings.FontFamily) {
        #if DEBUG
        // 取证通道：`SILVICS_FONT_PICK=<文件>` 跳过系统面板，直接走同一条安装路径。
        if let picked = ProcessInfo.processInfo.environment["SILVICS_FONT_PICK"], !picked.isEmpty {
            installFromFile(URL(fileURLWithPath: picked), family: family)
            return
        }
        #endif
        let panel = NSOpenPanel()
        panel.title = "选择\(family.title)字体文件"
        panel.prompt = "安装"
        panel.message = "选 .ttf / .otf / .ttc 文件，装到 ~/Library/Fonts。"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canCreateDirectories = false
        panel.allowedContentTypes = [.font]
        if panel.runModal() == .OK, let url = panel.url {
            installFromFile(url, family: family)
        }
    }

    private func installFromFile(_ url: URL, family: AppearanceSettings.FontFamily) {
        Task {
            await installer.installFromFile(url, family: family)
            await app.refreshFontAvailability(force: true)
        }
    }

    /// 打开字体册。应用不自己删字体，卸载统一交给系统的字体管理。
    private func openFontBook() {
        guard let url = FontInstallLinks.fontBookApplication() else {
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications"))
            return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// 在字体册里显示这一族：把装好的字体文件交给系统默认处理器（就是字体册）。
    /// 脚本没报路径（例如字体是别处登记进来的）时退回打开字体册。
    private func revealInFontBook(family: AppearanceSettings.FontFamily) {
        if let path = installer.report?.family(family.rawValue)?.path, !path.isEmpty {
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
            return
        }
        openFontBook()
    }

    // MARK: - 预览

    private var previewSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Text("稀疏重复优于集中突击")
                    .font(PanelFont.font(draft.headingSize(level: 3), .semibold, family: draft.fontFamily))

                (Text("集中突击可以短期记住更多，但")
                    + Text("[[遗忘曲线]]").foregroundStyle(Tokens.accent)
                    + Text("决定了长期留存。写完记得打上 ")
                    + Text("#记忆").foregroundStyle(Tokens.ink2))
                    .font(PanelFont.font(draft.bodySize, family: draft.fontFamily))
                    .lineSpacing(draft.lineSpacing)

                Text("let pattern = \"间隔重复\"")
                    .font(.system(size: draft.codeSize, design: .monospaced))
                    .foregroundStyle(Tokens.ink2)

                Text("右栏与弹窗预览按这一档显示：模型名、摘要、标签。")
                    .font(PanelFont.font(draft.panelSize, family: draft.fontFamily))
                    .foregroundStyle(Tokens.ink2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Tokens.Space.lg)
            .background(
                RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
                    .fill(Tokens.rail)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
                    .strokeBorder(Tokens.hair, lineWidth: 1)
            )
        } header: {
            Text("预览")
        }
    }
}
