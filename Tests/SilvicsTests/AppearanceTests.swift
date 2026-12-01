import XCTest
import AppKit
@testable import Silvics

final class AppearanceSettingsTests: XCTestCase {

    override func tearDown() {
        Theme.apply(AppearanceSettings())
        super.tearDown()
    }

    // MARK: - 默认值与夹取

    func testDefaults() {
        let settings = AppearanceSettings()
        XCTAssertEqual(settings.bodySize, 16.5)
        XCTAssertEqual(settings.codeSize, 13.5)
        XCTAssertEqual(settings.lineSpacing, 7)
        XCTAssertEqual(settings.fontFamily, .serif)
        XCTAssertTrue(settings.isDefault)
    }

    func testClampOnDecode() throws {
        let json = #"{"bodySize":99,"codeSize":2,"lineSpacing":40,"fontFamily":"serif"}"#
        let decoded = try JSONDecoder().decode(AppearanceSettings.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.bodySize, 19)
        XCTAssertEqual(decoded.codeSize, 11)
        XCTAssertEqual(decoded.lineSpacing, 9)
        XCTAssertEqual(decoded.fontFamily, .serif)
    }

    func testMissingFieldsFallBackToDefaults() throws {
        let decoded = try JSONDecoder().decode(AppearanceSettings.self, from: Data(#"{"bodySize":17}"#.utf8))
        XCTAssertEqual(decoded.bodySize, 17)
        XCTAssertEqual(decoded.codeSize, 13.5)
        XCTAssertEqual(decoded.fontFamily, .serif)
    }

    func testOutlineSideDefaultsToRightAndPersistsLeft() throws {
        let legacy = try JSONDecoder().decode(AppearanceSettings.self, from: Data(#"{"bodySize":18}"#.utf8))
        XCTAssertEqual(legacy.outlineSide, .right)
        XCTAssertEqual(legacy.bodySize, 18)

        let domain = "silvics.tests.outline-side"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        var settings = AppearanceSettings()
        settings.outlineSide = .left
        settings.save(to: defaults)
        XCTAssertEqual(AppearanceSettings.load(from: defaults).outlineSide, .left)
    }

    func testNamedFontChoicesRoundTrip() throws {
        for family in [AppearanceSettings.FontFamily.wenKai, .kongshanKai] {
            var settings = AppearanceSettings()
            settings.fontFamily = family
            let data = try JSONEncoder().encode(settings)
            XCTAssertEqual(try JSONDecoder().decode(AppearanceSettings.self, from: data).fontFamily, family)
        }
    }

    func testClampedProperty() {
        var settings = AppearanceSettings()
        settings.bodySize = 100
        XCTAssertEqual(settings.clamped.bodySize, 19)
        XCTAssertEqual(settings.bodySize, 100, "clamped 不应修改原值")
    }

    // MARK: - 面板字号

    func testPanelSizeDefaultsOneStepBelowBody() {
        let settings = AppearanceSettings()
        XCTAssertEqual(settings.panelSize, 13.5)
        XCTAssertLessThan(settings.panelSize, settings.bodySize, "面板字号默认比正文小一档")
        XCTAssertTrue(AppearanceSettings.panelSizeRange.contains(settings.panelSize))
    }

    func testPanelSizeClamps() {
        var settings = AppearanceSettings()
        settings.panelSize = 99
        XCTAssertEqual(settings.clamped.panelSize, AppearanceSettings.panelSizeRange.upperBound)
        settings.panelSize = 1
        XCTAssertEqual(settings.clamped.panelSize, AppearanceSettings.panelSizeRange.lowerBound)
    }

    func testPanelSizeMissingInOldJSONFallsBack() throws {
        let legacy = Data(#"{"bodySize":17,"codeSize":12,"lineSpacing":6,"fontFamily":"system"}"#.utf8)
        let decoded = try JSONDecoder().decode(AppearanceSettings.self, from: legacy)
        XCTAssertEqual(decoded.panelSize, 13.5)
        XCTAssertEqual(decoded.bodySize, 17)
    }

    func testPanelSizeRoundTrips() throws {
        var settings = AppearanceSettings()
        settings.panelSize = 16
        let decoded = try JSONDecoder().decode(
            AppearanceSettings.self,
            from: try JSONEncoder().encode(settings)
        )
        XCTAssertEqual(decoded, settings)
    }

    // MARK: - 持久化

    func testSaveAndLoad() {
        let suite = UserDefaults(suiteName: "silvics.tests.appearance")!
        suite.removePersistentDomain(forName: "silvics.tests.appearance")

        var settings = AppearanceSettings()
        settings.bodySize = 18
        settings.fontFamily = .serif
        settings.save(to: suite)

        let loaded = AppearanceSettings.load(from: suite)
        XCTAssertEqual(loaded, settings)

        AppearanceSettings.clear(from: suite)
        XCTAssertEqual(AppearanceSettings.load(from: suite), AppearanceSettings())
        suite.removePersistentDomain(forName: "silvics.tests.appearance")
    }

    func testLoadFallsBackOnGarbage() {
        let suite = UserDefaults(suiteName: "silvics.tests.appearance.bad")!
        suite.set(Data("not json".utf8), forKey: AppearanceSettings.defaultsKey)
        XCTAssertEqual(AppearanceSettings.load(from: suite), AppearanceSettings())
        suite.removePersistentDomain(forName: "silvics.tests.appearance.bad")
    }

    // MARK: - 标题比例

    func testHeadingSizesScaleWithBody() {
        var settings = AppearanceSettings()
        settings.bodySize = 15
        XCTAssertEqual(settings.headingSize(level: 1), 26)
        XCTAssertEqual(settings.headingSize(level: 6), 15)

        settings.bodySize = 18
        XCTAssertEqual(settings.headingSize(level: 1), 31.2, accuracy: 0.01)
        XCTAssertEqual(settings.headingSize(level: 6), 18, accuracy: 0.01)
    }

    func testHeadingLevelOutOfRangeIsClamped() {
        let settings = AppearanceSettings()
        XCTAssertEqual(settings.headingSize(level: 0), settings.headingSize(level: 1))
        XCTAssertEqual(settings.headingSize(level: 99), settings.headingSize(level: 6))
    }

    // MARK: - 正文列宽（issue #57）

    func testLineWidthIsOnByDefault() {
        XCTAssertTrue(AppearanceSettings().lineWidthEnabled)
    }

    func testOldJSONWithoutLineWidthKeyStaysOn() throws {
        // 老用户存下的 JSON 没有这个键：缺键必须解成「开」，不能解成「关」，也不能整体解码失败。
        let legacy = Data(#"{"bodySize":17,"codeSize":12,"lineSpacing":6,"fontFamily":"system","panelSize":13,"themeColor":"moss"}"#.utf8)
        let decoded = try JSONDecoder().decode(AppearanceSettings.self, from: legacy)
        XCTAssertTrue(decoded.lineWidthEnabled)
        XCTAssertEqual(decoded.bodySize, 17)
        XCTAssertEqual(decoded.themeColor, .moss)
    }

    func testLineWidthRoundTrips() throws {
        var settings = AppearanceSettings()
        settings.lineWidthEnabled = false
        let decoded = try JSONDecoder().decode(
            AppearanceSettings.self,
            from: try JSONEncoder().encode(settings)
        )
        XCTAssertFalse(decoded.lineWidthEnabled)
        XCTAssertNotEqual(decoded, AppearanceSettings(), "关掉开关后不应再算默认值")
    }

    func testColumnCapFollowsBodySize() {
        // 34 em：13 / 16.5 / 19 三种正文字号对应 442 / 561 / 646 pt。
        XCTAssertEqual(AppearanceSettings.columnCap(bodySize: 13), 442, accuracy: 1)
        XCTAssertEqual(AppearanceSettings.columnCap(bodySize: 16.5), 561, accuracy: 1)
        XCTAssertEqual(AppearanceSettings.columnCap(bodySize: 19), 646, accuracy: 1)

        var settings = AppearanceSettings()
        settings.bodySize = 19
        XCTAssertEqual(settings.columnCap, 646, accuracy: 1)
    }
}

/// 正文列宽（issue #57）：上限按 34 em 算，窄窗口退化成跟随窗口，关掉开关时与旧行为一致。
///
/// 三个量在这里要对得上：文字宽（= 34 em 的承诺）→ 容器宽（+ 两侧 `lineFragmentPadding`）
/// → 两侧留白。对外只报文字宽，所以断言也按文字宽写。
@MainActor
final class EditorColumnWidthTests: XCTestCase {

    /// 容器两侧的 `lineFragmentPadding` 默认 5 pt，两侧共 10 pt 的排版宽度不算在文字宽里。
    private let padding: CGFloat = 5

    override func tearDown() {
        Theme.apply(AppearanceSettings())
        super.tearDown()
    }

    /// 只建 `EditorTextView` 本体：列宽只跟它的 bounds、留白与外观有关，不需要进窗口。
    private func makeEditor(width: CGFloat) -> EditorTextView {
        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = true
        textView.isHorizontallyResizable = false
        textView.frame = NSRect(x: 0, y: 0, width: width, height: 900)
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.baseTextInset = NSSize(width: 28, height: 24)
        textView.textContainerInset = textView.baseTextInset
        textView.font = Theme.bodyFont
        textView.managesColumnWidth = true
        launder(textView)
        return textView
    }

    /// 先把视图自己那份 `lineFragmentPadding` 固定成 5，量出来的三个量才可对账。
    private func launder(_ textView: EditorTextView) {
        textView.textContainer?.lineFragmentPadding = padding
    }

    /// 纯汉字段落，200 个字足够铺满任何宽度的首行。
    private func fillHanzi(_ textView: EditorTextView) {
        textView.string = String(repeating: "甲", count: 200)
    }

    func testCapAppliesOnWideWindow() {
        let textView = makeEditor(width: 2560)
        textView.limitsLineWidth = true
        textView.updateColumnLayout()

        XCTAssertEqual(textView.columnTextWidth, 561, accuracy: 1, "16.5 号字的上限是 34 em = 561 pt")
        XCTAssertEqual(textView.textContainer?.containerSize.width ?? 0, 561 + padding * 2, accuracy: 1,
                       "容器宽 = 文字宽 + 两侧 padding")
        XCTAssertFalse(textView.textContainer?.widthTracksTextView ?? true, "容器宽不能跟随视图宽")
        let expected = (2560 - (561 + padding * 2)) / 2
        XCTAssertEqual(textView.textContainerInset.width, expected, accuracy: 1, "容器要居中")
        XCTAssertEqual(textView.textContainerInset.height, 24, accuracy: 0.01, "上下留白不变")
    }

    func testCapFollowsBodySize() {
        var settings = AppearanceSettings()
        settings.bodySize = 19
        Theme.apply(settings)

        let textView = makeEditor(width: 2560)
        textView.limitsLineWidth = true
        textView.updateColumnLayout()
        XCTAssertEqual(textView.columnTextWidth, 646, accuracy: 1)

        settings.bodySize = 13
        Theme.apply(settings)
        textView.updateColumnLayout()
        XCTAssertEqual(textView.columnTextWidth, 442, accuracy: 1)
    }

    func testNarrowPaneFallsBackToAvailableWidth() {
        // 1280 的窗口里编辑区只有 437 pt：可用文字宽 437 − 56 − 10 = 371，小于上限 561。
        let textView = makeEditor(width: 437)
        textView.limitsLineWidth = true
        textView.updateColumnLayout()

        XCTAssertEqual(textView.columnTextWidth, 371, accuracy: 1)
        XCTAssertEqual(textView.textContainerInset.width, 28, accuracy: 0.01, "窄窗口两侧仍是基础留白")

        // 上限不起作用时，开与关量出来必须是同一个宽度。
        textView.limitsLineWidth = false
        textView.updateColumnLayout()
        XCTAssertEqual(textView.columnTextWidth, 371, accuracy: 1, "窄窗口开与关的文字宽必须一致")
    }

    func testDisabledToggleMatchesFollowWindowBehaviour() {
        let textView = makeEditor(width: 2560)
        textView.limitsLineWidth = false
        textView.updateColumnLayout()

        XCTAssertEqual(textView.textContainer?.containerSize.width ?? 0, 2560 - 56, accuracy: 0.01,
                       "关掉开关：容器宽 = 视图宽 − 两侧基础留白（改动前的行为）")
        XCTAssertEqual(textView.columnTextWidth, 2560 - 56 - padding * 2, accuracy: 0.01,
                       "文字宽 = 容器宽 − 两侧 padding")
        XCTAssertEqual(textView.textContainerInset.width, 28, accuracy: 0.01)
        XCTAssertEqual(textView.textContainerInset.height, 24, accuracy: 0.01)
    }

    func testWidthIsRecomputedWhenWindowResizes() {
        let textView = makeEditor(width: 2560)
        textView.limitsLineWidth = true
        textView.updateColumnLayout()
        XCTAssertEqual(textView.columnTextWidth, 561, accuracy: 1)

        textView.frame = NSRect(x: 0, y: 0, width: 900, height: 900)
        textView.updateColumnLayout()
        XCTAssertEqual(textView.columnTextWidth, 561, accuracy: 1, "900 宽仍装得下上限")

        textView.frame = NSRect(x: 0, y: 0, width: 437, height: 900)
        textView.updateColumnLayout()
        XCTAssertEqual(textView.columnTextWidth, 371, accuracy: 1, "变窄后要重算，不能留旧行宽")
    }

    /// 34 em 的承诺落在字上：纯汉字首行必须恰好 34 个，13 / 16.5 / 19 三种字号都一样。
    func testFirstLineHoldsExactlyThirtyFourHanziAtEveryBodySize() {
        for size in [13.0, 16.5, 19.0] {
            var settings = AppearanceSettings()
            settings.bodySize = size
            settings.fontFamily = .serif
            Theme.apply(settings)

            let textView = makeEditor(width: 2560)
            textView.limitsLineWidth = true
            fillHanzi(textView)
            textView.updateColumnLayout()
            textView.layoutSubtreeIfNeeded()

            let count = textView.firstLineCharacterCount()
            XCTAssertEqual(count, 34, "正文 \(size) pt 时首行应恰好 34 个汉字，实测 \(count)")
            XCTAssertEqual(textView.columnTextWidth, CGFloat(size) * 34, accuracy: 1,
                           "正文 \(size) pt 的文字宽应是 34 em")
        }
    }

    /// 关掉开关后一行能排更多字：钉住「上限确实在起作用」，也证明 34 不是量法本身的偏差。
    func testFirstLineGrowsWhenLimitIsOff() {
        let textView = makeEditor(width: 2560)
        textView.limitsLineWidth = false
        fillHanzi(textView)
        textView.updateColumnLayout()
        textView.layoutSubtreeIfNeeded()

        let spread = textView.firstLineCharacterCount()
        XCTAssertEqual(spread, 151, "关上限后文字宽 2494 pt，一行排 151 个汉字，实测 \(spread)")
    }
}

final class ThemeSettingsTests: XCTestCase {

    override func tearDown() {
        Theme.apply(AppearanceSettings())
        super.tearDown()
    }

    func testBodyFontFollowsSettings() {
        var settings = AppearanceSettings()
        settings.bodySize = 18
        settings.lineSpacing = 7
        Theme.apply(settings)

        XCTAssertEqual(Theme.bodyFont.pointSize, 18)
        XCTAssertEqual(Theme.bodyParagraph().lineSpacing, 7)
        XCTAssertEqual(Theme.headingFont(level: 1).pointSize, 31.2, accuracy: 0.01)
    }

    func testCodeFontFollowsSettings() {
        var settings = AppearanceSettings()
        settings.codeSize = 12
        Theme.apply(settings)

        XCTAssertEqual(Theme.codeFont.pointSize, 12)
        XCTAssertTrue(
            Theme.codeFont.fontDescriptor.symbolicTraits.contains(.monoSpace),
            "代码字体必须是等宽"
        )
    }

    func testSerifFamilyChangesFont() {
        let systemName = NSFont.systemFont(ofSize: 15).fontName
        var settings = AppearanceSettings()
        settings.fontFamily = .serif
        Theme.apply(settings)

        XCTAssertNotEqual(Theme.bodyFont.fontName, systemName, "衬线族应换成不同字体")
        XCTAssertEqual(Theme.bodyFont.pointSize, 16.5)
    }

    func testMonoFamilyIsMonospaced() {
        var settings = AppearanceSettings()
        settings.fontFamily = .mono
        Theme.apply(settings)

        XCTAssertTrue(Theme.bodyFont.fontDescriptor.symbolicTraits.contains(.monoSpace))
    }

    func testNamedFontUsesInstalledFamilyOrSerifAtBodyAndHeadingSizes() {
        for family in [AppearanceSettings.FontFamily.wenKai, .kongshanKai] {
            let installed = Theme.installedFont(for: family, size: 16.5, weight: .regular)
            var settings = AppearanceSettings()
            Theme.apply(settings)
            let serifBody = Theme.bodyFont
            let serifHeading = Theme.headingFont(level: 1)
            settings.fontFamily = family
            Theme.apply(settings)

            XCTAssertEqual(Theme.bodyFont.familyName, installed?.familyName ?? serifBody.familyName)
            XCTAssertEqual(Theme.headingFont(level: 1).familyName, installed?.familyName ?? serifHeading.familyName)
            XCTAssertEqual(Theme.bodyFont.pointSize, 16.5)
            XCTAssertTrue(Theme.codeFont.fontDescriptor.symbolicTraits.contains(.monoSpace))
        }
    }

    func testBaseAttributesCarryCurrentFont() {
        var settings = AppearanceSettings()
        settings.bodySize = 13
        Theme.apply(settings)

        let font = Theme.baseAttributes()[.font] as? NSFont
        XCTAssertEqual(font?.pointSize, 13)
    }
}
