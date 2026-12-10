import Foundation
import XCTest
@testable import SiftBar

final class AttentionSummaryTests: XCTestCase {
    private func healthyReport(
        items: [ScanItem] = [],
        diskUsed: Int64 = 200_000_000_000,
        diskTotal: Int64 = 500_000_000_000,
        pressure: MemoryPressure = .normal,
        swapBytes: UInt64 = 0
    ) -> ScanReport {
        ScanReport(
            generatedAt: Date(),
            items: items,
            memory: MemoryStats(
                totalBytes: 16_000_000_000,
                usedBytes: 8_000_000_000,
                swapUsedBytes: swapBytes,
                pressure: pressure
            ),
            disk: DiskStats(
                totalBytes: diskTotal,
                usedBytes: diskUsed,
                freeBytes: diskTotal - diskUsed
            )
        )
    }

    func testNormalAppsReadOnlyFoldersAndLockedDaemonsProduceZeroAlerts() {
        let normalApp = ScanItem(
            category: .processes,
            title: "Safari",
            detail: "Normal",
            impactLabel: "1.2 GB",
            impactBytes: Int64(1_200_000_000),
            risk: .caution,
            action: .killProcess(pid: 11, name: "Safari"),
            evidence: "ps",
            cpuPercent: 15.0,
            isUnresponsive: false
        )
        let readOnlyFolder = ScanItem(
            category: .disk,
            title: "Large folder: Projects",
            detail: "Read-only",
            impactLabel: "15 GB",
            impactBytes: Int64(15_000_000_000),
            risk: .caution,
            action: .none,
            evidence: "/Users/tester/Documents/Projects",
            isInformational: true,
            revealPath: "/Users/tester/Documents/Projects"
        )
        let lockedDaemon = ScanItem(
            category: .startup,
            title: "Failing launch item: com.vendor.daemon",
            detail: "System daemon",
            impactLabel: "exit 1",
            impactBytes: nil,
            risk: .caution,
            action: .disableLaunchItem(label: "com.vendor.daemon"),
            evidence: "/Library/LaunchDaemons"
        )

        let report = healthyReport(items: [normalApp, readOnlyFolder, lockedDaemon])
        let summary = AttentionSummary.make(report: report)

        XCTAssertEqual(summary.attentionCount, 0)
        XCTAssertFalse(summary.hasCritical)
        XCTAssertFalse(summary.hasWarning)
        XCTAssertTrue(summary.highlights.isEmpty)
        XCTAssertEqual(normalApp.formattedImpact, "1.2 GB RAM")
        XCTAssertEqual(readOnlyFolder.displayStatusLabel, "Read-only")
        XCTAssertEqual(lockedDaemon.displayStatusLabel, "Admin required")
    }

    func testSafeCachesTrashAndLeftoversAppearAsOpportunitiesWithoutAttentionCount() {
        let safeCache = ScanItem(
            category: .caches,
            title: "Xcode DerivedData",
            detail: "",
            impactLabel: "3.5 GB",
            impactBytes: Int64(3_500_000_000),
            risk: .safe,
            action: .deletePath(path: "/tmp/dd", bytes: 3_500_000_000),
            evidence: "/tmp/dd"
        )
        let leftover = ScanItem(
            category: .leftovers,
            title: "Uninstalled App",
            detail: "",
            impactLabel: "800 MB",
            impactBytes: Int64(800_000_000),
            risk: .caution,
            action: .trashLeftover(path: "/tmp/leftover", bytes: 800_000_000),
            evidence: "/tmp/leftover",
            leftoverConfidence: .high
        )
        let trashChild = ScanItem(
            category: .disk,
            title: "Trash",
            detail: "",
            impactLabel: "2 GB",
            impactBytes: Int64(2_000_000_000),
            risk: .safe,
            action: .none,
            evidence: "du -sk ~/.Trash",
            isInformational: true,
            isBreakdown: true
        )
        let systemOther = ScanItem(
            category: .disk,
            title: "System & other",
            detail: "",
            impactLabel: "40 GB",
            impactBytes: Int64(40_000_000_000),
            risk: .safe,
            action: .none,
            evidence: "du",
            isInformational: true,
            isBreakdown: true,
            children: [trashChild]
        )

        let report = healthyReport(items: [safeCache, leftover, systemOther])
        let summary = AttentionSummary.make(report: report)

        XCTAssertEqual(summary.attentionCount, 0)
        XCTAssertFalse(summary.hasCritical)
        XCTAssertFalse(summary.hasWarning)
        XCTAssertEqual(summary.safeCleanableBytes, Int64(3_500_000_000))
        XCTAssertEqual(summary.totalCleanableBytes, Int64(4_300_000_000))
        XCTAssertEqual(summary.trashBytes, Int64(2_000_000_000))
        XCTAssertEqual(summary.highlights.count, 3)
        XCTAssertTrue(summary.highlights.allSatisfy { $0.severity == .opportunity })
        XCTAssertEqual(safeCache.displayStatusLabel, "Safe to clean")
        XCTAssertEqual(leftover.displayStatusLabel, "Review first")
    }

    func testCriticalAndWarningSignalsTriggerSortedAlertsAndRespectTruncation() {
        let unresponsive = ScanItem(
            category: .processes,
            title: "Slack",
            detail: "Hung app",
            impactLabel: "900 MB",
            impactBytes: Int64(900_000_000),
            risk: .caution,
            action: .killProcess(pid: 201, name: "Slack"),
            evidence: "ps",
            isUnresponsive: true
        )
        let highCPU = ScanItem(
            category: .processes,
            title: "clang",
            detail: "Compiling",
            impactLabel: "400 MB",
            impactBytes: Int64(400_000_000),
            risk: .safe,
            action: .killProcess(pid: 202, name: "clang"),
            evidence: "ps",
            cpuPercent: 95.0
        )
        let orphaned = ScanItem(
            category: .startup,
            title: "Orphaned launch item: com.old.helper",
            detail: "Missing binary",
            impactLabel: "orphaned",
            impactBytes: nil,
            risk: .caution,
            action: .disableLaunchItem(label: "com.old.helper"),
            evidence: "/Users/tester/Library/LaunchAgents"
        )
        let failingService = ScanItem(
            category: .services,
            title: "Homebrew service: mysql",
            detail: "Error",
            impactLabel: "error",
            impactBytes: nil,
            risk: .caution,
            action: .stopService(name: "mysql"),
            evidence: "brew services list"
        )

        // 92% disk full + critical memory pressure = 2 critical + 4 warning = 6 alerts
        let report = healthyReport(
            items: [unresponsive, highCPU, orphaned, failingService],
            diskUsed: 460_000_000_000,
            diskTotal: 500_000_000_000,
            pressure: .critical
        )
        let summary = AttentionSummary.make(report: report, maxHighlights: 3)

        XCTAssertEqual(summary.attentionCount, 6)
        XCTAssertTrue(summary.hasCritical)
        XCTAssertTrue(summary.hasWarning)
        XCTAssertEqual(summary.highlights.count, 3)
        XCTAssertEqual(summary.highlights[0].severity, .critical)
        XCTAssertEqual(summary.highlights[1].severity, .critical)
        XCTAssertEqual(summary.highlights[2].severity, .warning)
        XCTAssertEqual(unresponsive.displayStatusLabel, "Not responding")
        XCTAssertEqual(highCPU.displayStatusLabel, "High CPU")
    }

    func testDisk80PercentAndHighSwapTriggerWarnings() {
        let report = healthyReport(
            items: [],
            diskUsed: 410_000_000_000,
            diskTotal: 500_000_000_000,
            pressure: .normal,
            swapBytes: 3_000_000_000
        )
        let summary = AttentionSummary.make(report: report)

        XCTAssertEqual(summary.attentionCount, 2)
        XCTAssertFalse(summary.hasCritical)
        XCTAssertTrue(summary.hasWarning)
        XCTAssertTrue(summary.highlights.contains { $0.targetSection == .storage && $0.severity == .warning })
        XCTAssertTrue(summary.highlights.contains { $0.targetSection == .activity && $0.severity == .warning })
    }

    func testStableKeysAndScanReportRemovingItemsPreserveNewMetadata() {
        let child = ScanItem(
            category: .processes,
            title: "Helper",
            detail: "",
            impactLabel: "100 MB",
            impactBytes: Int64(100_000_000),
            risk: .safe,
            action: .killProcess(pid: 99, name: "Helper"),
            evidence: "ps"
        )
        let parent = ScanItem(
            category: .processes,
            title: "Xcode",
            detail: "",
            impactLabel: "2 GB",
            impactBytes: Int64(2_000_000_000),
            risk: .caution,
            action: .killProcess(pid: 98, name: "Xcode"),
            evidence: "ps",
            children: [child],
            cpuPercent: 88.5,
            isUnresponsive: true,
            appBundlePath: "/Applications/Xcode.app",
            stableKey: "custom:xcode"
        )

        XCTAssertEqual(parent.effectiveStableKey, "custom:xcode")
        XCTAssertEqual(child.effectiveStableKey, "process:helper")

        let report = healthyReport(items: [parent])
        let pruned = report.removingItems(withIDs: [child.id])

        XCTAssertEqual(pruned.items.count, 1)
        XCTAssertEqual(pruned.items[0].cpuPercent, 88.5)
        XCTAssertTrue(pruned.items[0].isUnresponsive)
        XCTAssertEqual(pruned.items[0].appBundlePath, "/Applications/Xcode.app")
        XCTAssertEqual(pruned.items[0].stableKey, "custom:xcode")
    }
}
