import XCTest

/// Review flows: Overview health cards, selection, action bar, technical
/// details disclosure, and confirmation sheet. Destructive actions are never confirmed.
final class ReviewFlowTests: SiftBarFlowTestCase {
    func testOverviewShowsHealthCardsAndAttention() {
        let app = AppLauncher.launchDemo()
        let dashboard = DashboardPage(app: app)

        dashboard.waitToLoad()
        dashboard.verifyOverviewStats()

        let storageCard = app.buttons["overview.card.storage"]
        dashboard.base.require(storageCard, timeout: 5).click()

        dashboard.waitToLoad(page: "Storage")
        dashboard.base.require(app.staticTexts["Where your space goes"], timeout: 10)
    }

    func testCacheSelectionShowsActionBarAndConfirmation() {
        let app = AppLauncher.launchDemo(["--demo-page", "caches"])
        let dashboard = DashboardPage(app: app)

        dashboard.waitToLoad(page: "Storage")
        dashboard.base.require(dashboard.row("Design Helper cache"), timeout: 15)

        dashboard.selectRow("Design Helper cache")
        dashboard.verifyStatus("selected")
        dashboard.verifyApplyLabel("Move to Trash…")
        dashboard.apply()

        let confirmation = ConfirmationPage(app: app)
        confirmation.waitToOpen(expectedConfirmLabel: "Move to Trash")
        confirmation.cancelAndWaitToClose()

        XCTAssertTrue(dashboard.row("Design Helper cache").exists)
    }

    func testProcessQuitRequiresConfirmation() {
        let app = AppLauncher.launchDemo()
        let dashboard = DashboardPage(app: app)

        dashboard.waitToLoad()
        dashboard.openSection("activity", title: "Memory & Apps")
        dashboard.waitToLoad(page: "Memory & Apps")

        dashboard.base.require(dashboard.row("Design Helper"), timeout: 15)
        let impact = app.staticTexts["row.impact.Design Helper"]
        dashboard.base.require(impact, timeout: 5)
        dashboard.base.assertValueContains(impact, "1.4 GB RAM")

        dashboard.selectRow("Design Helper")
        dashboard.verifyApplyLabel("Quit Process…")
        dashboard.apply()

        let confirmation = ConfirmationPage(app: app)
        confirmation.waitToOpen(expectedConfirmLabel: "Quit")
        confirmation.cancelAndWaitToClose()

        XCTAssertTrue(dashboard.row("Design Helper").exists)
    }

    func testSelectAllAndDeselectUpdateTheActionBar() {
        let app = AppLauncher.launchDemo(["--demo-page", "caches"])
        let dashboard = DashboardPage(app: app)

        dashboard.waitToLoad(page: "Storage")
        dashboard.selectAllChangeable()
        dashboard.verifyStatus("of 3 selected")

        dashboard.deselectAll()
        dashboard.verifyStatus("items can be changed")
    }

    /// Regression cover for c141ec3: the hover-only Finder button used to
    /// reserve width after the risk word, pushing it left of the impact value.
    func testRiskLabelAlignsWithTheImpactValue() {
        let app = AppLauncher.launchDemo(["--demo-page", "caches"])
        let dashboard = DashboardPage(app: app)

        dashboard.waitToLoad(page: "Storage")

        let title = "Design Helper cache"
        let impact = app.staticTexts["row.impact.\(title)"]
        let risk = app.staticTexts["row.risk.\(title)"]

        dashboard.base.require(impact, timeout: 15)
        dashboard.base.require(risk, timeout: 5)
        dashboard.base.assertValueContains(impact, "GB")
        dashboard.base.assertValueContains(risk, "Review first")

        XCTAssertEqual(
            impact.frame.maxX,
            risk.frame.maxX,
            accuracy: 1,
            "the status label must share the impact value's right edge"
        )
    }

    func testRowHidesRawCommandUntilDetailsExpanded() {
        let app = AppLauncher.launchDemo(["--demo-page", "activity"])
        let dashboard = DashboardPage(app: app)

        dashboard.waitToLoad(page: "Memory & Apps")
        dashboard.base.require(dashboard.row("Design Helper"), timeout: 15)

        XCTAssertFalse(
            app.staticTexts.matching(
                NSPredicate(format: "label CONTAINS 'ps -Ao' OR value CONTAINS 'ps -Ao'")
            ).firstMatch.exists,
            "raw command evidence must stay hidden until Details is expanded"
        )

        let details = dashboard.detailsToggle(for: "Design Helper")
        dashboard.base.require(details, timeout: 10).click()

        dashboard.base.textContaining("ps -Ao", timeout: 10)
    }
}
