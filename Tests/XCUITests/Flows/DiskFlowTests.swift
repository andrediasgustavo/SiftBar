import XCTest

/// Storage opens with a compact disk map and plain-language tabs; technical
/// commands stay behind explicit disclosure, and large personal files stay
/// read-only under "Large files & app data".
final class DiskFlowTests: SiftBarFlowTestCase {
    func testDiskOpensCompactAndTechnicalDetailsAreOnDemand() {
        let app = AppLauncher.launchDemo(["--demo-page", "storage"])
        let dashboard = DashboardPage(app: app)

        dashboard.waitToLoad(page: "Storage")

        dashboard.base.require(app.staticTexts["Where your space goes"], timeout: 15)
        // The rows combine their label and amount into one accessibility
        // element, so match the title as a prefix.
        dashboard.base.textContaining("Apps and tools", timeout: 10)
        dashboard.base.textContaining("Your files", timeout: 10)
        dashboard.base.textContaining("macOS and protected", timeout: 10)

        // The Trash callout appears when Trash holds >= 100 MB.
        dashboard.base.require(app.buttons["storage.open-trash"], timeout: 10)

        // The technical button lives inside the collapsed disclosure.
        XCTAssertFalse(app.buttons["disk.technical"].exists)
        XCTAssertFalse(
            app.staticTexts.matching(
                NSPredicate(format: "label CONTAINS 'du -sk' OR value CONTAINS 'du -sk'")
            ).firstMatch.exists,
            "raw commands must stay out of the default Storage page"
        )

        // "Large folder: Design Assets" belongs under "Large files & app data", not "Safe to clean".
        XCTAssertFalse(
            app.staticTexts["Large folder: Design Assets"].exists,
            "large personal folders must not appear in Safe to clean"
        )

        let toggle = dashboard.diskDetailsToggle
        dashboard.base.require(toggle, timeout: 10).click()

        dashboard.base.textContaining("Homebrew", timeout: 10)
        dashboard.base.require(app.staticTexts["Trash"], timeout: 10)

        let technical = dashboard.base.linkOrButton("disk.technical")
        dashboard.base.require(technical, timeout: 10).click()

        dashboard.base.require(app.staticTexts["macOS volume layout"], timeout: 10)
        dashboard.base.require(
            app.staticTexts.matching(
                NSPredicate(format: "label CONTAINS 'du' OR value CONTAINS 'du'")
            ).firstMatch,
            timeout: 10
        )

        app.buttons["Done"].click()
        XCTAssertTrue(app.staticTexts["macOS volume layout"].waitForNonExistence(timeout: 5))

        // Collapse details again so the Storage tabs and rows stay cleanly visible.
        dashboard.diskDetailsToggle.click()

        dashboard.selectStorageTab("Large files & app data")
        dashboard.base.require(dashboard.row("Large folder: Design Assets"), timeout: 10)
        dashboard.base.require(app.buttons["Reveal in Finder"].firstMatch, timeout: 5)
    }
}
