import Foundation

/// 外观设置：正文字号、代码字号、行距、字体族、正文列宽上限。
///
/// 存 UserDefaults，不进数据库。理由与 `SyncSettings` 相同：设置属于本机，
/// 不该跟着笔记 vault 同步走。样式不进正文，`note.body` 永远是纯文本。
struct AppearanceSettings: Codable, Equatable {
    /// 主题色。深浅两套色值在 `Tokens` 里，这里只存选择。
    enum ThemeColor: String, Codable, CaseIterable, Identifiable {
        case moss
        case indigo
        case lilac
        case clay
        case graphite

        var id: Self { self }

        var title: String {
            switch self {
            case .moss: return "苔绿"
            case .indigo: return "靛蓝"
            case .lilac: return "藕荷"
            case .clay: return "墨褐"
            case .graphite: return "石墨"
            }
        }
    }

    /// 字体族。只影响渲染，不影响正文。
    enum FontFamily: String, Codable, CaseIterable, Identifiable {
        case system
        case serif
        case mono

        var id: Self { self }

        var title: String {
            switch self {
            case .system: return "系统无衬线"
            case .serif: return "系统衬线"
            case .mono: return "等宽"
            }
        }
    }

    /// 正文默认宋体 16.5 / 行距 7：对应原型的 16.5 / 行高 1.75。
    /// 只改新装默认值；已存过设置的用户保持自己的值。
    var bodySize: Double = 16.5
    var codeSize: Double = 13.5
    var lineSpacing: Double = 7
    var fontFamily: FontFamily = .serif
    /// 主题色。默认苔绿。
    var themeColor: ThemeColor = .moss
    /// 右栏（详情 / AI）与弹窗预览的字号。
    ///
    /// 比正文小一档，但仍要能读。默认 13.5：旧版本这里写死 11–12，偏小（issue #42）。
    var panelSize: Double = 13.5
    /// 是否把正文列宽限制在 `lineWidthEm` 以内（issue #57）。默认开启。
    ///
    /// 关掉就是旧行为：文本列跟随窗口宽度铺满。存的是布尔，不带像素值 ——
    /// 上限跟着 `bodySize` 走，用户调字号时列宽自己就会跟着变。
    var lineWidthEnabled: Bool = true

    static let bodySizeRange: ClosedRange<Double> = 13...19
    static let codeSizeRange: ClosedRange<Double> = 11...16
    static let lineSpacingRange: ClosedRange<Double> = 3...9
    static let panelSizeRange: ClosedRange<Double> = 11...18

    static let defaultsKey = "silvics.appearance.settings"

    // MARK: - 正文列宽（issue #57）

    /// 列宽上限：34 em。
    ///
    /// 一行放 34 个汉字（≈ 70 个英文字符）是长文阅读的常见上限，再宽眼睛回行容易串行。
    /// 用 em 而不是 px：上限按正文比例走，13 / 16.5 / 19 三种字号分别得到 442 / 561 / 646 pt。
    static let lineWidthEm: Double = 34

    /// 设置页开关下面的说明。换算规则由 `lineWidthEm` 决定，文案与数字放一处，免得改了一处忘了另一处。
    static let lineWidthHint = "约 34 个汉字 / 70 个英文字符换行；窄窗口自动跟随窗口"

    /// 列宽上限换算成点数。只管上限，窗口够不够宽由调用方和可用宽取小。
    static func columnCap(bodySize: Double) -> CGFloat { CGFloat(bodySize * lineWidthEm) }

    var columnCap: CGFloat { Self.columnCap(bodySize: bodySize) }

    // 标题字号按正文比例缩放。基准：正文 15 时一级标题 26。
    static let headingRatios: [Double] = [26, 21, 18, 16.5, 15.5, 15]
    static let referenceBodySize: Double = 15

    init() {}

    /// 解码后统一夹取，旧版本或手改的 JSON 不会把界面弄坏。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = AppearanceSettings()
        bodySize = try container.decodeIfPresent(Double.self, forKey: .bodySize) ?? fallback.bodySize
        codeSize = try container.decodeIfPresent(Double.self, forKey: .codeSize) ?? fallback.codeSize
        lineSpacing = try container.decodeIfPresent(Double.self, forKey: .lineSpacing) ?? fallback.lineSpacing
        fontFamily = try container.decodeIfPresent(FontFamily.self, forKey: .fontFamily) ?? fallback.fontFamily
        panelSize = try container.decodeIfPresent(Double.self, forKey: .panelSize) ?? fallback.panelSize
        themeColor = try container.decodeIfPresent(ThemeColor.self, forKey: .themeColor) ?? fallback.themeColor
        // 老版本存下的 JSON 没有这个键：缺键要当「开启」，不能当「关闭」，也不能整体解码失败。
        lineWidthEnabled = try container.decodeIfPresent(Bool.self, forKey: .lineWidthEnabled)
            ?? fallback.lineWidthEnabled
        clamp()
    }

    mutating func clamp() {
        bodySize = min(max(bodySize, Self.bodySizeRange.lowerBound), Self.bodySizeRange.upperBound)
        codeSize = min(max(codeSize, Self.codeSizeRange.lowerBound), Self.codeSizeRange.upperBound)
        lineSpacing = min(max(lineSpacing, Self.lineSpacingRange.lowerBound), Self.lineSpacingRange.upperBound)
        panelSize = min(max(panelSize, Self.panelSizeRange.lowerBound), Self.panelSizeRange.upperBound)
    }

    var clamped: AppearanceSettings {
        var copy = self
        copy.clamp()
        return copy
    }

    /// 某一级标题的字号。保留一位小数，避免 15.5000001 这种值。
    func headingSize(level: Int) -> Double {
        let index = min(max(level, 1), Self.headingRatios.count) - 1
        let raw = Self.headingRatios[index] * bodySize / Self.referenceBodySize
        return (raw * 10).rounded() / 10
    }

    var isDefault: Bool { self == AppearanceSettings() }

    // MARK: - 读写

    static func load(from defaults: UserDefaults = .standard) -> AppearanceSettings {
        guard let data = defaults.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode(AppearanceSettings.self, from: data)
        else { return AppearanceSettings() }
        return decoded.clamped
    }

    func save(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(clamped) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }

    static func clear(from defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: defaultsKey)
    }
}
