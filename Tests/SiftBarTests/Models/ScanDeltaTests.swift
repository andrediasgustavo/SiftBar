import Foundation
import XCTest
@testable import SiftBar

final class ScanDeltaTests: XCTestCase {
    func testNoSignificantChangeReturnsNil() {
        let previous = makeSnapshot(
            timestamp: Date(timeIntervalSince1970: 1_000),
            diskUsedBytes: Int64(100_000_000_000),
            caches: ["Xcode DerivedData": Int64(1_000_000_000)],
            startupLabels: ["com.example.agent"]
        )
        let current = makeSnapshot(
            timestamp: Date(timeIntervalSince1970: 2_000),
            diskUsedBytes: Int64(100_120_000_000),
            caches: ["Xcode DerivedData": Int64(1_050_000_000)],
            startupLabels: ["com.example.agent"]
        )

        XCTAssertNil(ScanDelta.compare(previous: previous, current: current))
    }

    func testDiskGrowthAtThresholdIdentifiesTopGrowingCache() throws {
        let previous = makeSnapshot(
            timestamp: Date(timeIntervalSince1970: 1_000),
            diskUsedBytes: Int64(100_000_000_000),
            caches: [
                "Small cache": Int64(10_000_000),
                "Homebrew cache": Int64(100_000_000),
                "Xcode DerivedData": Int64(500_000_000)
            ]
        )
        let current = makeSnapshot(
            timestamp: Date(timeIntervalSince1970: 2_000),
            diskUsedBytes: Int64(100_400_000_000),
            caches: [
                "Small cache": Int64(110_000_000), // +100 MB (below 150 MB threshold)
                "Homebrew cache": Int64(260_000_000), // +160 MB
                "Xcode DerivedData": Int64(820_000_000) // +320 MB (top)
            ]
        )

        let delta = try XCTUnwrap(ScanDelta.compare(previous: previous, current: current))

        XCTAssertTrue(delta.isNotable)
        XCTAssertEqual(delta.diskUsedDeltaBytes, Int64(400_000_000))
        XCTAssertEqual(
            delta.topGrowingCache,
            ScanDelta.CacheGrowth(title: "Xcode DerivedData", deltaBytes: Int64(320_000_000))
        )
        XCTAssertTrue(delta.newStartupLabels.isEmpty)
        XCTAssertTrue(delta.headline.contains("more disk used since last scan"))
        XCTAssertTrue(delta.headline.contains("Xcode DerivedData grew"))
    }

    func testDiskDecreaseProducesFreedHeadline() throws {
        let previous = makeSnapshot(
            timestamp: Date(timeIntervalSince1970: 1_000),
            diskUsedBytes: Int64(120_000_000_000)
        )
        let current = makeSnapshot(
            timestamp: Date(timeIntervalSince1970: 2_000),
            diskUsedBytes: Int64(119_500_000_000)
        )

        let delta = try XCTUnwrap(ScanDelta.compare(previous: previous, current: current))

        XCTAssertTrue(delta.isNotable)
        XCTAssertEqual(delta.diskUsedDeltaBytes, Int64(-500_000_000))
        XCTAssertNil(delta.topGrowingCache)
        XCTAssertTrue(delta.headline.contains("freed since last scan"))
    }

    func testNewStartupLabelDetectedWithoutDiskChange() throws {
        let previous = makeSnapshot(
            timestamp: Date(timeIntervalSince1970: 1_000),
            diskUsedBytes: Int64(100_000_000_000),
            startupLabels: ["com.apple.existing"]
        )
        let current = makeSnapshot(
            timestamp: Date(timeIntervalSince1970: 2_000),
            diskUsedBytes: Int64(100_000_000_000),
            startupLabels: ["com.apple.existing", "com.vendor.helper"]
        )

        let delta = try XCTUnwrap(ScanDelta.compare(previous: previous, current: current))

        XCTAssertTrue(delta.isNotable)
        XCTAssertEqual(delta.diskUsedDeltaBytes, Int64(0))
        XCTAssertEqual(delta.newStartupLabels, ["com.vendor.helper"])
        XCTAssertEqual(delta.headline, "1 new startup item since last scan: com.vendor.helper")
    }

    func testCombinedDiskGrowthAndNewStartupLabelsHeadline() throws {
        let previous = makeSnapshot(
            timestamp: Date(timeIntervalSince1970: 1_000),
            diskUsedBytes: Int64(100_000_000_000),
            startupLabels: []
        )
        let current = makeSnapshot(
            timestamp: Date(timeIntervalSince1970: 2_000),
            diskUsedBytes: Int64(100_300_000_000),
            startupLabels: ["com.a.agent", "com.b.agent"]
        )

        let delta = try XCTUnwrap(ScanDelta.compare(previous: previous, current: current))

        XCTAssertTrue(delta.headline.contains("more disk used since last scan"))
        XCTAssertTrue(delta.headline.contains("2 new startup items: com.a.agent, com.b.agent"))
    }

    func testSnapshotSummaryFromReportExcludesInformationalAndRAMFromReclaimable() {
        let items: [ScanItem] = [
            ScanItem(
                category: .caches,
                title: "User cache",
                detail: "",
                impactLabel: "400 MB",
                impactBytes: Int64(400_000_000),
                risk: .safe,
                action: .deletePath(path: "/Users/test/Library/Caches/Foo", bytes: Int64(400_000_000)),
                evidence: "/Users/test/Library/Caches/Foo"
            ),
            ScanItem(
                category: .leftovers,
                title: "Orphan app",
                detail: "",
                impactLabel: "200 MB",
                impactBytes: Int64(200_000_000),
                risk: .caution,
                action: .trashLeftover(path: "/Users/test/Library/Application Support/Orphan", bytes: Int64(200_000_000)),
                evidence: "/Users/test/Library/Application Support/Orphan",
                leftoverConfidence: .high
            ),
            // Informational item must be excluded even with deletePath action.
            ScanItem(
                category: .disk,
                title: "Breakdown row",
                detail: "",
                impactLabel: "5 GB",
                impactBytes: Int64(5_000_000_000),
                risk: .safe,
                action: .deletePath(path: "/Users/test/Breakdown", bytes: Int64(5_000_000_000)),
                evidence: "du",
                isInformational: true
            ),
            // RAM / process item must be excluded from disk reclaimableBytes.
            ScanItem(
                category: .processes,
                title: "Heavy App",
                detail: "",
                impactLabel: "2 GB",
                impactBytes: Int64(2_000_000_000),
                risk: .caution,
                action: .killProcess(pid: 42, name: "HeavyApp"),
                evidence: "ps"
            ),
            // Admin-only system cache cannot be changed and must be excluded.
            ScanItem(
                category: .caches,
                title: "System cache",
                detail: "",
                impactLabel: "1 GB",
                impactBytes: Int64(1_000_000_000),
                risk: .caution,
                action: .deletePath(path: "/Library/Caches/System", bytes: Int64(1_000_000_000)),
                evidence: "/Library/Caches/System"
            ),
            // Startup items: labels extracted from actions, fallback to title, deduplicated & sorted.
            ScanItem(
                category: .startup,
                title: "Agent Z",
                detail: "",
                impactLabel: "Enabled",
                impactBytes: nil,
                risk: .caution,
                action: .disableLaunchItem(label: "com.zeta.agent"),
                evidence: "/Users/test/Library/LaunchAgents"
            ),
            ScanItem(
                category: .startup,
                title: "Agent A",
                detail: "",
                impactLabel: "Disabled",
                impactBytes: nil,
                risk: .safe,
                action: .enableLaunchItem(label: "com.alpha.agent"),
                evidence: "/Users/test/Library/LaunchAgents"
            ),
            ScanItem(
                category: .startup,
                title: "Login item fallback",
                detail: "",
                impactLabel: "Enabled",
                impactBytes: nil,
                risk: .safe,
                action: .none,
                evidence: "Login Items"
            )
        ]

        let report = ScanReport(
            generatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            items: items,
            memory: MemoryStats(totalBytes: 16_000_000_000, usedBytes: 8_000_000_000, swapUsedBytes: 0, pressure: .normal),
            disk: DiskStats(
                totalBytes: Int64(500_000_000_000),
                usedBytes: Int64(200_000_000_000),
                freeBytes: Int64(280_000_000_000),
                availableForImportantUsageBytes: Int64(300_000_000_000)
            )
        )

        let summary = ScanSnapshotSummary.from(report: report)

        XCTAssertEqual(summary.timestamp, report.generatedAt)
        XCTAssertEqual(summary.diskUsedBytes, Int64(200_000_000_000))
        XCTAssertEqual(summary.diskFreeBytes, Int64(300_000_000_000))
        XCTAssertEqual(summary.reclaimableBytes, Int64(600_000_000))
        XCTAssertEqual(summary.cacheSizesByTitle, ["User cache": Int64(400_000_000)])
        XCTAssertEqual(
            summary.startupLabels,
            ["Login item fallback", "com.alpha.agent", "com.zeta.agent"]
        )
    }

    // MARK: - Helpers

    private func makeSnapshot(
        timestamp: Date,
        diskUsedBytes: Int64,
        diskFreeBytes: Int64 = Int64(100_000_000_000),
        reclaimableBytes: Int64 = Int64(0),
        caches: [String: Int64] = [:],
        startupLabels: [String] = []
    ) -> ScanSnapshotSummary {
        ScanSnapshotSummary(
            timestamp: timestamp,
            diskUsedBytes: diskUsedBytes,
            diskFreeBytes: diskFreeBytes,
            reclaimableBytes: reclaimableBytes,
            cacheSizesByTitle: caches,
            startupLabels: startupLabels
        )
    }
}
