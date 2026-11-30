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
@MainActor
final class EditorColumnWidthTests: XCTestCase {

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
        textView.managesColumnWidth = true
        return textView
    }

    func testCapAppliesOnWideWindow() {
        let textView = makeEditor(width: 2560)
        textView.limitsLineWidth = true
        textView.updateColumnLayout()

        XCTAssertEqual(textView.columnWidth, 561, accuracy: 1, "16.5 号字的上限是 34 em = 561 pt")
        XCTAssertEqual(textView.textContainer?.containerSize.width ?? 0, 561, accuracy: 1)
        XCTAssertFalse(textView.textContainer?.widthTracksTextView ?? true, "容器宽不能跟随视图宽")
        XCTAssertEqual(textView.textContainerInset.width, (2560 - 561) / 2, accuracy: 1, "列要居中")
        XCTAssertEqual(textView.textContainerInset.height, 24, accuracy: 0.01, "上下留白不变")
    }

    func testCapFollowsBodySize() {
        var settings = AppearanceSettings()
        settings.bodySize = 19
        Theme.apply(settings)

        let textView = makeEditor(width: 2560)
        textView.limitsLineWidth = true
        textView.updateColumnLayout()
        XCTAssertEqual(textView.columnWidth, 646, accuracy: 1)

        settings.bodySize = 13
        Theme.apply(settings)
        textView.updateColumnLayout()
        XCTAssertEqual(textView.columnWidth, 442, accuracy: 1)
    }

    func testNarrowPaneFallsBackToAvailableWidth() {
        // 1280 的窗口里编辑区只有 437 pt：可用宽 381 小于上限，列宽就是可用宽。
        let textView = makeEditor(width: 437)
        textView.limitsLineWidth = true
        textView.updateColumnLayout()

        XCTAssertEqual(textView.columnWidth, 381, accuracy: 1)
        XCTAssertEqual(textView.textContainerInset.width, 28, accuracy: 0.01, "窄窗口两侧仍是基础留白")
    }

    func testDisabledToggleMatchesFollowWindowBehaviour() {
        let textView = makeEditor(width: 2560)
        textView.limitsLineWidth = false
        textView.updateColumnLayout()

        XCTAssertEqual(textView.columnWidth, 2560 - 56, accuracy: 1, "关掉开关：列宽 = 可用宽")
        XCTAssertEqual(textView.textContainerInset.width, 28, accuracy: 0.01)
        XCTAssertEqual(textView.textContainerInset.height, 24, accuracy: 0.01)
    }

    func testWidthIsRecomputedWhenWindowResizes() {
        let textView = makeEditor(width: 2560)
        textView.limitsLineWidth = true
        textView.updateColumnLayout()
        XCTAssertEqual(textView.columnWidth, 561, accuracy: 1)

        textView.frame = NSRect(x: 0, y: 0, width: 900, height: 900)
        textView.updateColumnLayout()
        XCTAssertEqual(textView.columnWidth, 561, accuracy: 1, "900 宽仍装得下上限")

        textView.frame = NSRect(x: 0, y: 0, width: 437, height: 900)
        textView.updateColumnLayout()
        XCTAssertEqual(textView.columnWidth, 381, accuracy: 1, "变窄后要重算，不能留旧行宽")
    }

    func testFirstLineHoldsAboutThirtyFourHanzi() {
        let textView = makeEditor(width: 2560)
        textView.limitsLineWidth = true
        textView.font = Theme.bodyFont
        textView.textContainer?.lineFragmentPadding = 5
        textView.string = String(repeating: "甲", count: 200)
        textView.updateColumnLayout()
        textView.layoutSubtreeIfNeeded()
        let clamped = textView.firstLineCharacterCount()
        XCTAssertTrue((32...35).contains(clamped), "开上限时首行应是三十四个汉字左右，实测 \(clamped)")

        textView.limitsLineWidth = false
        textView.updateColumnLayout()
        textView.layoutSubtreeIfNeeded()
        let spread = textView.firstLineCharacterCount()
        XCTAssertGreaterThan(spread, clamped * 3, "关上限后一行能放的字数应翻好几倍，实测 \(spread)")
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

    func testBaseAttributesCarryCurrentFont() {
        var settings = AppearanceSettings()
        settings.bodySize = 13
        Theme.apply(settings)

        let font = Theme.baseAttributes()[.font] as? NSFont
        XCTAssertEqual(font?.pointSize, 13)
    }
}
