import SwiftUI

/// 剪藏设置。全部即时生效，没有保存按钮。
struct ClipSettingsPane: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        Form {
            Section {
                Toggle(isOn: binding(\.autoSummarize)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("抓取后自动整理")
                        Text("关掉只保存正文，列表标「待整理」，之后可手动整理。")
                            .font(FormTypography.detail)
                            .foregroundStyle(Tokens.ink2)
                    }
                }
                Picker("标题来源", selection: binding(\.titleStrategy)) {
                    ForEach(ClipTitleStrategy.allCases, id: \.self) { strategy in
                        Text(strategy.label).tag(strategy)
                    }
                }
                .pickerStyle(.menu)
                Text(titleStrategyHint)
                    .font(FormTypography.detail)
                    .foregroundStyle(Tokens.ink2)
                Picker("摘要长度", selection: binding(\.summaryLimit)) {
                    Text("短（150 字）").tag(150)
                    Text("标准（300 字）").tag(300)
                    Text("长（500 字）").tag(500)
                }
                .pickerStyle(.menu)
                Picker("目标标签数", selection: binding(\.targetTagCount)) {
                    ForEach(ClipSettings.allowedTagCounts, id: \.self) { count in
                        Text("\(count) 个").tag(count)
                    }
                }
                .pickerStyle(.menu)
            } header: {
                Text("整理")
            } footer: {
                Text("新标签每次最多 2 个。已有标签优先，不够 3 个时不自动补。")
                    .font(FormTypography.detail)
                    .foregroundStyle(Tokens.ink2)
            }

            Section {
                Picker("抓取超时", selection: binding(\.fetchTimeout)) {
                    ForEach(ClipSettings.allowedTimeouts, id: \.self) { seconds in
                        Text("\(seconds) 秒").tag(seconds)
                    }
                }
                .pickerStyle(.menu)
                LabeledContent("大小上限") {
                    Text("5 MB").foregroundStyle(.secondary)
                }
            } header: {
                Text("抓取")
            } footer: {
                Text("超时或超过上限时停止抓取，可改用粘贴正文。")
                    .font(FormTypography.detail)
                    .foregroundStyle(Tokens.ink2)
            }

            Section {
                Toggle(isOn: binding(\.markReadOnOpen)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("打开即标已读")
                        Text("关掉后只手动改阅读状态。")
                            .font(FormTypography.detail)
                            .foregroundStyle(Tokens.ink2)
                    }
                }
                Picker("默认阅读模式", selection: binding(\.defaultReadingMode)) {
                    ForEach(ClipReadingMode.allCases, id: \.self) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.menu)
                Text("打开一篇剪藏时先进这一档；每一篇可以单独切。")
                    .font(FormTypography.detail)
                    .foregroundStyle(Tokens.ink2)
            } header: {
                Text("阅读")
            }

            Section {
                Toggle(isOn: binding(\.saveSnapshots)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("保存原版快照")
                        Text("新剪藏额外存一份离线网页（attachments/<剪藏>/original.html），原版那一档靠它排版。")
                            .font(FormTypography.detail)
                            .foregroundStyle(Tokens.ink2)
                    }
                }
                Toggle(isOn: binding(\.downloadImages)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("下载文章图片")
                        Text("正文里的远程图片存到本地 vault；关掉后正文与快照都保留原地址，断网时看不到图。")
                            .font(FormTypography.detail)
                            .foregroundStyle(Tokens.ink2)
                    }
                }
                Toggle(isOn: binding(\.preserveFonts)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("保留网页字体")
                        Text(app.clipSettings.saveSnapshots
                             ? "原版快照里内联网站字体。字体文件大，默认回退到系统字体。"
                             : "先打开「保存原版快照」才能保留网页字体：字体存在快照里。")
                            .font(FormTypography.detail)
                            .foregroundStyle(Tokens.ink2)
                    }
                }
                .disabled(!app.clipSettings.saveSnapshots)
            } header: {
                Text("原版快照")
            } footer: {
                Text("关掉「保存原版快照」后，已存下的原版不动；在剪藏资料里随时能「补抓原版」。")
                    .font(FormTypography.detail)
                    .foregroundStyle(Tokens.ink2)
            }

            Section {
                HStack {
                    Button("恢复默认") {
                        app.resetClipSettings()
                    }
                    Spacer()
                    Text("改动即时生效")
                        .font(FormTypography.detail)
                        .foregroundStyle(Tokens.ink2)
                }
            }
        }
        .settingsFormStyle()
    }

    private var titleStrategyHint: String {
        switch app.clipSettings.titleStrategy {
        case .smart: return "原文标题或文件名优先，缺失才让模型提炼。"
        case .alwaysModel: return "一律让模型按正文重写标题。"
        case .never: return "不调模型取标题：有就用，缺失取正文首行。"
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<ClipSettings, Value>) -> Binding<Value> {
        Binding(
            get: { app.clipSettings[keyPath: keyPath] },
            set: { value in
                var settings = app.clipSettings
                settings[keyPath: keyPath] = value
                app.updateClipSettings(settings)
            }
        )
    }
}
