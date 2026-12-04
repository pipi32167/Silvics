import SwiftUI
import XCTest
@testable import Silvics

/// 模块导航栏的两套开关（issue #71）。
///
/// 这一栏同时受系统分栏可见性（`navColumnVisibility`，窄窗时 macOS 会自动折成 `.detailOnly`）
/// 与应用自己的「收成一列图标」（`isNavCollapsed`）控制。用户报的「怎么点都出不来」就是
/// 前者把整栏藏了、按钮只改后者造成的。这组用例守住：
/// 1. 栏被藏起来时，第一次点击把整栏叫回来，且不动用户原来的图标态。
/// 2. 窄窗叫回来时收成 46 pt 图标栏（直接展开 140 pt 会被系统再折一次），并落 UserDefaults。
/// 3. 栏可见时照旧在 展开 ↔ 图标栏 之间切换，设置跟着写。
/// 4. 连点三次不会出现「点了没反应」。
@MainActor
final class Issue71NavToggleTests: XCTestCase {

    private var vault: TempVault!
    private var db: AppDatabase!
    private var repo: GRDBNoteRepository!

    override func setUpWithError() throws {
        vault = TempVault("issue71-nav")
        db = try AppDatabase.makeInMemory()
        repo = vault.repo(db)
        ListPaneSettings.navCollapsed = false
    }

    override func tearDown() {
        ListPaneSettings.navCollapsed = false
        repo = nil
        db = nil
        vault = nil
    }

    // MARK: - 1. 整栏被藏 + 宽窗

    func testHiddenColumnComesBackWithoutTouchingIconState() {
        let app = AppState(repo: repo)
        app.setWindowWidth(1400)
        // 用户先前把模块栏收成了图标栏（记忆落在 UserDefaults 里，宽窄都一样）。
        XCTAssertFalse(app.isNavCollapsed)
        app.toggleNavPane()
        XCTAssertTrue(app.isNavCollapsed)

        // 系统分栏把整栏折掉：窄窗自动收起，或用户按了系统的侧栏按钮。
        app.navColumnVisibility = .detailOnly
        XCTAssertFalse(app.isNavColumnVisible)

        app.toggleNavPane()
        XCTAssertTrue(app.isNavColumnVisible, "第一次点击要把整栏叫回来")
        XCTAssertTrue(app.isNavCollapsed, "叫回来时不动用户原来的图标态")
        XCTAssertTrue(ListPaneSettings.navCollapsed)
    }

    // MARK: - 2. 整栏被藏 + 窄窗

    func testHiddenColumnComesBackAsIconRailInNarrowWindow() {
        let app = AppState(repo: repo)
        app.setWindowWidth(800)
        XCTAssertTrue(app.isNarrowWindow)
        XCTAssertFalse(app.isNavCollapsed)

        app.navColumnVisibility = .detailOnly
        app.toggleNavPane()

        XCTAssertTrue(app.isNavColumnVisible)
        XCTAssertTrue(app.isNavCollapsed, "窄窗叫回来时收成 46 pt 图标栏")
        XCTAssertTrue(ListPaneSettings.navCollapsed, "图标态要落 UserDefaults")
    }

    // MARK: - 3. 栏可见时照旧切换

    func testVisibleColumnStillTogglesIconState() {
        let app = AppState(repo: repo)
        app.setWindowWidth(1400)
        XCTAssertTrue(app.isNavColumnVisible)
        XCTAssertFalse(app.isNavCollapsed)

        app.toggleNavPane()
        XCTAssertTrue(app.isNavCollapsed)
        XCTAssertTrue(app.isNavColumnVisible, "切换图标态不该改分栏可见性")
        XCTAssertTrue(ListPaneSettings.navCollapsed)

        app.toggleNavPane()
        XCTAssertFalse(app.isNavCollapsed)
        XCTAssertTrue(app.isNavColumnVisible)
        XCTAssertFalse(ListPaneSettings.navCollapsed)
    }

    // MARK: - 4. 连点三次

    func testThreeTogglesInARowKeepSwitching() {
        let app = AppState(repo: repo)
        app.setWindowWidth(1400)
        XCTAssertFalse(app.isNavCollapsed)

        app.toggleNavPane()
        XCTAssertTrue(app.isNavCollapsed, "第一次：展开 → 图标栏")
        XCTAssertTrue(ListPaneSettings.navCollapsed)

        app.toggleNavPane()
        XCTAssertFalse(app.isNavCollapsed, "第二次：图标栏 → 展开")
        XCTAssertFalse(ListPaneSettings.navCollapsed)

        app.toggleNavPane()
        XCTAssertTrue(app.isNavCollapsed, "第三次：展开 → 图标栏")
        XCTAssertTrue(ListPaneSettings.navCollapsed)
        XCTAssertTrue(app.isNavColumnVisible, "连点三次后整栏仍然可见")
    }
}
