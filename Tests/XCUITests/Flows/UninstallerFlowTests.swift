import XCTest

/// App Uninstaller flows: installed apps list, running-app warning, component
/// selection, Trash confirmation preview, and locking of non-writable bundles.
/// Destructive actions are always cancelled here.
final class UninstallerFlowTests: SiftBarFlowTestCase {
    func testAppUninstallerPreviewsRemovalAndLocksNonWritableBundle() {
        let app = AppLauncher.launchDemo(["--demo-page", "apps"])
        let dashboard = DashboardPage(app: app)

        dashboard.waitToLoad(page: "Apps")

        let designStudio = app.buttons["uninstaller.app.Design Studio"]
        let notesPro = app.buttons["uninstaller.app.Notes Pro"]
        let legacyEditor = app.buttons["uninstaller.app.Legacy Editor"]

        dashboard.base.require(designStudio, timeout: 15)
        dashboard.base.require(notesPro, timeout: 10)
        dashboard.base.require(legacyEditor, timeout: 10)

        designStudio.click()

        dashboard.base.textContaining("This app is currently running", timeout: 10)
        dashboard.base.require(app.buttons["uninstaller.quit"], timeout: 5)
        dashboard.base.textContaining("Associated Files (5)", timeout: 10)
        dashboard.base.require(app.staticTexts["Design Studio.app"], timeout: 5)

        let apply = app.buttons["uninstaller.apply"]
        dashboard.base.require(apply, timeout: 10)
        dashboard.base.assertLabel(apply, "Move Selected to Trash…")
        apply.click()

        let confirmation = ConfirmationPage(app: app)
        confirmation.waitToOpen(actionCount: 5, expectedConfirmLabel: "Move 5 App Files to Trash")
        dashboard.base.textContaining("/Applications/Design Studio.app", timeout: 5)
        dashboard.base.textContaining("/Users/example/Library/Application Support/Design Studio", timeout: 5)
        dashboard.base.textContaining("/Users/example/Library/Caches/com.example.DesignStudio", timeout: 5)
        confirmation.cancelAndWaitToClose(actionCount: 5)

        XCTAssertTrue(designStudio.exists)

        // Legacy Editor has a non-writable .app bundle: no selectable checkbox for it.
        legacyEditor.click()
        dashboard.base.textContaining("/Applications/Legacy Editor.app", timeout: 10)
        dashboard.base.require(app.staticTexts["Legacy Editor.app"], timeout: 10)
        dashboard.base.require(app.staticTexts["com.example.LegacyEditor.plist"], timeout: 5)
        XCTAssertFalse(
            app.buttons["uninstaller.component.appBundle"].exists,
            "non-writable app bundle must not expose a selectable checkbox"
        )
        dashboard.base.require(app.buttons["uninstaller.component.appSupport"], timeout: 5)
    }
}
