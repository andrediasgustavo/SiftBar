import XCTest

/// Search, risk/confidence filters, and ignore/restore flows.
final class SearchAndFilterFlowTests: SiftBarFlowTestCase {
    func testSearchFiltersCacheRows() {
        let app = AppLauncher.launchDemo(["--demo-page", "caches"])
        let dashboard = DashboardPage(app: app)

        dashboard.waitToLoad(page: "Storage")
        dashboard.base.require(dashboard.row("Design Helper cache"), timeout: 15)

        let search = dashboard.searchField
        dashboard.base.require(search, timeout: 10)
        search.click()
        search.typeText("npm")

        dashboard.base.require(app.staticTexts["npm cache"], timeout: 10)
        XCTAssertTrue(
            app.staticTexts["Design Helper cache"].waitForNonExistence(timeout: 10),
            "search must hide rows that do not match"
        )

        search.typeKey("a", modifierFlags: .command)
        search.typeKey(.delete, modifierFlags: [])
        dashboard.base.require(app.staticTexts["Design Helper cache"], timeout: 10)
    }

    func testLeftoverConfidenceIsVisibleFilterableAndLocksLowRows() {
        let app = AppLauncher.launchDemo(["--demo-page", "leftovers"])
        let dashboard = DashboardPage(app: app)

        dashboard.waitToLoad(page: "Storage")
        dashboard.base.require(app.staticTexts["Possible leftover: OldApp"], timeout: 15)

        let high = dashboard.confidenceLabel(of: "Possible leftover: OldApp")
        dashboard.base.require(high, timeout: 10)
        dashboard.base.assertValueContains(high, "High confidence")

        let low = dashboard.confidenceLabel(of: "Possible leftover: JetBrains")
        dashboard.base.require(low, timeout: 10)
        dashboard.base.assertValueContains(low, "Low confidence")

        // Low confidence is review-only: there is no checkbox to select it.
        XCTAssertFalse(
            dashboard.selectCheckbox(for: "Possible leftover: JetBrains").exists,
            "low-confidence leftovers must not be selectable"
        )

        let picker = dashboard.confidencePicker
        dashboard.base.require(picker, timeout: 10)
        XCTAssertEqual(picker.value as? String, "All confidence")

        // All confidence -> High confidence (menu items are positional).
        picker.click()
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])

        XCTAssertTrue(
            app.staticTexts["Possible leftover: LegacyTool"].waitForNonExistence(timeout: 10),
            "the Medium row must disappear under the High filter"
        )
        dashboard.base.require(app.staticTexts["Possible leftover: OldApp"], timeout: 10)

        dashboard.base.require(dashboard.resetFilter, timeout: 5).click()
        dashboard.base.require(app.staticTexts["Possible leftover: LegacyTool"], timeout: 10)
    }

    func testRiskFilterNarrowsTheListAndResetRestoresIt() {
        let app = AppLauncher.launchDemo(["--demo-page", "caches"])
        let dashboard = DashboardPage(app: app)

        dashboard.waitToLoad(page: "Storage")
        dashboard.base.require(app.staticTexts["Xcode DerivedData"], timeout: 15)

        let picker = dashboard.riskPicker
        dashboard.base.require(picker, timeout: 10)
        XCTAssertEqual(picker.value as? String, "All risks")

        // SwiftUI picker menu items are exposed without labels on macOS, so
        // choose by position: All risks -> Safe -> Caution.
        picker.click()
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])

        XCTAssertTrue(
            app.staticTexts["Xcode DerivedData"].waitForNonExistence(timeout: 10),
            "the Safe-only row must disappear under the Caution filter"
        )
        XCTAssertTrue(app.staticTexts["Design Helper cache"].exists)

        let reset = dashboard.resetFilter
        dashboard.base.require(reset, timeout: 5)
        dashboard.base.assertLabel(reset, "Reset")
        reset.click()

        dashboard.base.require(app.staticTexts["Xcode DerivedData"], timeout: 10)
        XCTAssertEqual(picker.value as? String, "All risks")
    }

    func testIgnoreAndRestoreHidesItemAndRecoversIt() {
        let app = AppLauncher.launchDemo(["--demo-page", "caches"])
        let dashboard = DashboardPage(app: app)

        dashboard.waitToLoad(page: "Storage")
        dashboard.base.require(dashboard.row("npm cache"), timeout: 15)

        dashboard.base.require(dashboard.detailsToggle(for: "npm cache"), timeout: 10).click()
        dashboard.base.require(app.buttons["Ignore item"], timeout: 10).click()

        XCTAssertTrue(
            app.staticTexts["npm cache"].waitForNonExistence(timeout: 10),
            "ignored item must disappear from the active list"
        )

        let ignoredFooter = dashboard.ignoredFooterButton
        dashboard.base.require(ignoredFooter, timeout: 10)
        dashboard.base.assertValueContains(ignoredFooter, "Ignored (1)")
        ignoredFooter.click()

        dashboard.base.require(app.staticTexts["Ignored Items"], timeout: 10)
        let restore = app.buttons["ignored.restore.npm cache"]
        dashboard.base.require(restore, timeout: 5).click()

        let done = app.buttons["ignored.done"]
        dashboard.base.require(done, timeout: 5).click()
        XCTAssertTrue(app.staticTexts["Ignored Items"].waitForNonExistence(timeout: 10))

        dashboard.base.require(dashboard.row("npm cache"), timeout: 10)
    }
}
