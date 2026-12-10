import Foundation
import XCTest
@testable import SiftBar

final class MenuStatusTests: XCTestCase {
    // MARK: - Status dot

    func testScanningAndApplyingShowAnOrangeDot() {
        XCTAssertEqual(MenuStatus.dot(isScanning: true, isApplying: false, report: nil), "🟠")
        XCTAssertEqual(MenuStatus.dot(isScanning: false, isApplying: true, report: nil), "🟠")
    }

    func testWithoutReportShowsTheNeutralDot() {
        XCTAssertEqual(MenuStatus.dot(isScanning: false, isApplying: false, report: nil), "⚪️")
    }

    func testHealthyAppsAndCachesStayGreen() {
        let report = makeReport(items: [
            item(category: .caches, title: "Xcode DerivedData", impactBytes: 400_000_000, risk: .safe, action: .deletePath(path: "/tmp/dd", bytes: 400_000_000)),
            item(category: .caches, title: "Browser Cache", impactBytes: 200_000_000, risk: .caution, action: .deletePath(path: "/tmp/bc", bytes: 200_000_000)),
            item(category: .processes, title: "Safari", impactBytes: 600_000_000, risk: .safe, action: .killProcess(pid: 101, name: "Safari")),
            item(category: .processes, title: "WindowServer", impactBytes: 500_000_000, risk: .dangerous, action: .none, isProtected: true)
        ])

        XCTAssertEqual(MenuStatus.dot(isScanning: false, isApplying: false, report: report), "🟢")
        XCTAssertEqual(MenuStatus.text(isScanning: false, isApplying: false, report: report), "All clear")
    }

    func testInformationalAndProtectedItemsNeverTriggerAlarms() {
        let report = makeReport(items: [
            item(category: .startup, title: "Failing helper", risk: .caution, action: .none, isInformational: true),
            item(
                category: .startup,
                title: "Failing daemon",
                risk: .dangerous,
                action: .disableLaunchItem(label: "com.apple.daemon"),
                evidence: "/Library/LaunchDaemons/com.apple.daemon.plist"
            ),
            item(category: .disk, title: "System", impactBytes: 20_000_000_000, risk: .dangerous, action: .none, isInformational: true)
        ])

        XCTAssertEqual(MenuStatus.dot(isScanning: false, isApplying: false, report: report), "🟢")
        XCTAssertEqual(MenuStatus.text(isScanning: false, isApplying: false, report: report), "All clear")
    }

    func testCriticalDiskOrMemoryShowsRedDot() {
        let fullDiskReport = makeReport(
            items: [],
            disk: DiskStats(totalBytes: 100, usedBytes: 92, freeBytes: 8)
        )
        XCTAssertEqual(MenuStatus.dot(isScanning: false, isApplying: false, report: fullDiskReport), "🔴")
        XCTAssertEqual(MenuStatus.text(isScanning: false, isApplying: false, report: fullDiskReport), "1 item needs attention")

        let criticalMemoryReport = makeReport(
            items: [],
            memory: MemoryStats(totalBytes: 16, usedBytes: 15, swapUsedBytes: 0, pressure: .critical)
        )
        XCTAssertEqual(MenuStatus.dot(isScanning: false, isApplying: false, report: criticalMemoryReport), "🔴")
        XCTAssertEqual(MenuStatus.text(isScanning: false, isApplying: false, report: criticalMemoryReport), "1 item needs attention")
    }

    func testWarningSignalsShowOrangeDotAndAttentionCount() {
        let failingStartup = item(
            category: .startup,
            title: "Failing agent (com.example.sync)",
            risk: .caution,
            action: .disableLaunchItem(label: "com.example.sync")
        )
        let singleWarning = makeReport(items: [failingStartup])
        XCTAssertEqual(MenuStatus.dot(isScanning: false, isApplying: false, report: singleWarning), "🟠")
        XCTAssertEqual(MenuStatus.text(isScanning: false, isApplying: false, report: singleWarning), "1 item needs attention")

        let multiWarning = makeReport(
            items: [failingStartup],
            disk: DiskStats(totalBytes: 100, usedBytes: 85, freeBytes: 15)
        )
        XCTAssertEqual(MenuStatus.dot(isScanning: false, isApplying: false, report: multiWarning), "🟠")
        XCTAssertEqual(MenuStatus.text(isScanning: false, isApplying: false, report: multiWarning), "2 items need attention")
    }

    // MARK: - Status text

    func testTextForEveryScanState() {
        XCTAssertEqual(
            MenuStatus.text(isScanning: true, isApplying: false, report: nil),
            "Analyzing…"
        )
        XCTAssertEqual(
            MenuStatus.text(isScanning: false, isApplying: true, report: nil),
            "Applying…"
        )
        XCTAssertEqual(
            MenuStatus.text(isScanning: false, isApplying: false, report: nil),
            "Ready to analyze"
        )
    }

    func testTextShowsSafeCleanableAmountWhenAtLeastOneGigabyte() {
        let safeBytes: Int64 = 2_500_000_000
        let expectedFormatted = ByteCountFormatter.string(fromByteCount: safeBytes, countStyle: .file)
        let report = makeReport(items: [
            item(
                category: .caches,
                title: "Xcode DerivedData",
                impactBytes: safeBytes,
                risk: .safe,
                action: .deletePath(path: "/tmp/dd", bytes: safeBytes)
            )
        ])

        XCTAssertEqual(MenuStatus.dot(isScanning: false, isApplying: false, report: report), "🟢")
        XCTAssertEqual(
            MenuStatus.text(isScanning: false, isApplying: false, report: report),
            "All clear · \(expectedFormatted) safe to clean"
        )
    }

    func testCustomActiveItemsOverrideFiltersIgnoredWarnings() {
        let failingStartup = item(
            category: .startup,
            title: "Failing agent (com.example.sync)",
            risk: .caution,
            action: .disableLaunchItem(label: "com.example.sync")
        )
        let report = makeReport(items: [failingStartup])

        XCTAssertEqual(MenuStatus.dot(isScanning: false, isApplying: false, report: report, items: []), "🟢")
        XCTAssertEqual(MenuStatus.text(isScanning: false, isApplying: false, report: report, items: []), "All clear")
    }

    func testAnalyzeLabelFollowsTheScanState() {
        XCTAssertEqual(MenuStatus.analyzeLabel(isScanning: true, isApplying: false), "Analyzing…")
        XCTAssertEqual(MenuStatus.analyzeLabel(isScanning: false, isApplying: true), "Applying…")
        XCTAssertEqual(MenuStatus.analyzeLabel(isScanning: false, isApplying: false), "Run Analysis")
    }

    // MARK: - Header rule

    func testHeaderHidesAnalyzeUntilAReportExists() {
        XCTAssertFalse(DashboardPresentation.showsHeaderAnalyze(report: nil))
        XCTAssertTrue(DashboardPresentation.showsHeaderAnalyze(report: makeReport(items: [])))
    }

    // MARK: - Helpers

    private func item(
        category: ItemCategory = .caches,
        title: String = "Item",
        impactBytes: Int64? = nil,
        risk: Risk,
        action: ItemAction = .none,
        evidence: String = "",
        isInformational: Bool = false,
        isProtected: Bool = false
    ) -> ScanItem {
        ScanItem(
            category: category,
            title: title,
            detail: "",
            impactLabel: "",
            impactBytes: impactBytes,
            risk: risk,
            action: action,
            evidence: evidence,
            isInformational: isInformational,
            isProtected: isProtected
        )
    }

    private func makeReport(
        items: [ScanItem],
        memory: MemoryStats = MemoryStats(
            totalBytes: 8,
            usedBytes: 4,
            swapUsedBytes: 0,
            pressure: .normal
        ),
        disk: DiskStats = DiskStats(totalBytes: 100, usedBytes: 60, freeBytes: 40)
    ) -> ScanReport {
        ScanReport(
            generatedAt: Date(),
            items: items,
            memory: memory,
            disk: disk
        )
    }
}
