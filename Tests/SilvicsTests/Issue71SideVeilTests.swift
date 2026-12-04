import AppKit
import XCTest
@testable import Silvics

/// issue #71 第 1 条：正文列两侧的非输入区蒙板。
///
/// 判据是「什么时候有、什么时候没有」，不看属性表猜：
/// - 列宽上限生效且左右留白明显宽于基础留白 → 两侧各一块，且不压到正文列。
/// - 窄窗（列宽退化成可用宽）、紧凑模式（AI 气泡）、自动高度 → 一块都没有。
/// - 字号线变了，蒙板跟着列的边缘走。
final class Issue71SideVeilTests: XCTestCase {

    /// `lineFragmentPadding` 默认值。量位置时先钉死，否则对不上账。
    private let padding: CGFloat = 5
    /// 基础留白（`EditorTextView.baseTextInset.width` 的默认值）。
    private let baseInset: CGFloat = 28

    private var savedAppearance: AppearanceSettings!

    override func setUp() {
        super.setUp()
        savedAppearance = Theme.appearance
        var settings = AppearanceSettings()
        settings.bodySize = 16.5
        Theme.apply(settings)
    }

    override func tearDown() {
        // 外观是全局的，用完还回去（同 AGENTS「测试不得碰真实状态」）。
        Theme.apply(savedAppearance)
        savedAppearance = nil
        super.tearDown()
    }

    // MARK: - 工具

    /// 只建 `EditorTextView` 本体：蒙板只跟 bounds、留白与列宽有关，不需要进窗口。
    private func makeEditor(width: CGFloat) -> EditorTextView {
        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = true
        textView.isHorizontallyResizable = false
        textView.frame = NSRect(x: 0, y: 0, width: width, height: 900)
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.baseTextInset = NSSize(width: baseInset, height: 24)
        textView.textContainerInset = textView.baseTextInset
        textView.textContainer?.lineFragmentPadding = padding
        textView.font = Theme.bodyFont
        textView.managesColumnWidth = true
        textView.limitsLineWidth = true
        textView.string = String(repeating: "甲", count: 200)
        textView.updateColumnLayout()
        return textView
    }

    /// 正文列（含两侧 padding）在视图坐标里的矩形。
    private func columnRect(_ textView: EditorTextView) -> NSRect {
        let origin = textView.textContainerOrigin
        return NSRect(
            x: origin.x + padding,
            y: 0,
            width: textView.columnTextWidth,
            height: textView.bounds.height
        )
    }

    // MARK: - 什么时候画

    /// 1200 宽、正文 16.5 pt（上限 34 em = 561 pt）：两侧各一块，都不压到正文列。
    func testWideWindowHasOneVeilOnEachSide() {
        let textView = makeEditor(width: 1200)
        XCTAssertEqual(textView.columnTextWidth, 561, accuracy: 1, "16.5 pt 的上限是 34 em")

        let veils = textView.sideVeilRects
        XCTAssertEqual(veils.count, 2, "宽窗两侧各一块")

        let column = columnRect(textView)
        for veil in veils {
            XCTAssertFalse(veil.intersects(column), "蒙板不能压到正文列：\(veil)")
            XCTAssertGreaterThan(veil.width, 200, "留白 314 pt，蒙板要明显成片，实测 \(veil.width)")
            XCTAssertEqual(veil.height, textView.bounds.height, accuracy: 0.01, "纵向铺满，不跟内容高度")
        }
        XCTAssertEqual(veils[0].minX, 0, accuracy: 0.01, "左蒙板贴住视图左缘")
        XCTAssertEqual(veils[0].maxX, column.minX, accuracy: 0.01, "左蒙板止于列左缘（含 padding）")
        XCTAssertEqual(veils[1].minX, column.maxX, accuracy: 0.01, "右蒙板起于列右缘")
        XCTAssertEqual(veils[1].maxX, textView.bounds.width, accuracy: 0.01, "右蒙板贴住视图右缘")
    }

    /// 600 宽装不下 561 pt 的列：正文铺满可用宽，只剩基础留白，不该出现两条窄灰边。
    func testNarrowWindowHasNoVeil() {
        let textView = makeEditor(width: 600)
        XCTAssertEqual(textView.textContainerInset.width, baseInset, accuracy: 0.01, "窄窗两侧只剩基础留白")
        XCTAssertTrue(textView.sideVeilRects.isEmpty, "窄窗不画蒙板，实测 \(textView.sideVeilRects)")
    }

    /// 紧凑模式（AI 气泡）与自动高度：`managesColumnWidth = false`。
    func testCompactModeHasNoVeil() {
        let textView = makeEditor(width: 1200)
        XCTAssertEqual(textView.sideVeilRects.count, 2, "前置条件：宽窗本来有蒙板")

        textView.managesColumnWidth = false
        XCTAssertTrue(textView.sideVeilRects.isEmpty, "AI 气泡不画蒙板")
    }

    /// 用户关掉列宽上限：正文铺满，没有「纸面」可言。
    func testLimitOffHasNoVeil() {
        let textView = makeEditor(width: 1200)
        textView.limitsLineWidth = false
        textView.updateColumnLayout()
        XCTAssertTrue(textView.sideVeilRects.isEmpty, "关掉上限后不画蒙板")
    }

    // MARK: - 跟着列宽走

    /// 正文 19 pt（上限 646 pt）：列更宽、两侧留白更窄，蒙板跟着列的边缘走。
    func testVeilFollowsColumnWidth() {
        let textView = makeEditor(width: 1200)
        let before = textView.sideVeilRects
        XCTAssertEqual(before.count, 2)

        var settings = AppearanceSettings()
        settings.bodySize = 19
        Theme.apply(settings)
        textView.font = Theme.bodyFont
        textView.updateColumnLayout()

        XCTAssertEqual(textView.columnTextWidth, 646, accuracy: 1, "19 pt 的上限是 34 em = 646 pt")
        let after = textView.sideVeilRects
        XCTAssertEqual(after.count, 2)
        XCTAssertLessThan(after[0].width, before[0].width - 20, "字号变大、列变宽，左留白跟着变窄")
        XCTAssertLessThan(after[1].width, before[1].width - 20, "右留白同样变窄")
        XCTAssertEqual(after[1].minX, columnRect(textView).maxX, accuracy: 0.01, "右蒙板仍从列右缘起")
        XCTAssertFalse(after[0].intersects(columnRect(textView)))
        XCTAssertFalse(after[1].intersects(columnRect(textView)))
    }

    /// 把动态色按指定外观解成 sRGB。
    ///
    /// 不用 `resolvedColor(with:)`：那是 UIKit 的 API，AppKit 没有；
    /// `usingColorSpace` 会按 `NSColor.currentAppearance` 解析，所以要包进 `performAsCurrentDrawingAppearance`。
    private func resolve(_ color: NSColor, _ appearance: NSAppearance) -> NSColor {
        var resolved = color
        appearance.performAsCurrentDrawingAppearance {
            resolved = color.usingColorSpace(.sRGB) ?? color
        }
        return resolved
    }

    /// 蒙板是半透明压暗，深浅两档 alpha 不同：浅色 `white 0 6%`、深色 `white 1 7%`。
    func testVeilColorDiffersBetweenAppearances() throws {
        let aqua = try XCTUnwrap(NSAppearance(named: .aqua))
        let dark = try XCTUnwrap(NSAppearance(named: .darkAqua))
        let lightColor = resolve(Theme.sideVeil, aqua)
        let darkColor = resolve(Theme.sideVeil, dark)

        XCTAssertEqual(lightColor.alphaComponent, 0.06, accuracy: 0.01, "浅色档 6%")
        XCTAssertEqual(darkColor.alphaComponent, 0.07, accuracy: 0.01, "深色档 7%")
        XCTAssertGreaterThan(
            abs(lightColor.alphaComponent - darkColor.alphaComponent),
            0.005,
            "深浅两档的 alpha 必须不同"
        )
        XCTAssertLessThan(lightColor.redComponent, 0.5, "浅色外观压暗用黑")
        XCTAssertGreaterThan(darkColor.redComponent, 0.5, "深色外观压暗用白")
    }
}
