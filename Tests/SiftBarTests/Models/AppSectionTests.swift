import Foundation
import XCTest
@testable import SiftBar

final class AppSectionTests: XCTestCase {
    private func makeReport(items: [ScanItem]) -> ScanReport {
        ScanReport(
            generatedAt: Date(),
            items: items,
            memory: MemoryStats(totalBytes: 16_000_000_000, usedBytes: 8_000_000_000, swapUsedBytes: 0, pressure: .normal),
            disk: DiskStats(totalBytes: 500_000_000_000, usedBytes: 200_000_000_000, freeBytes: 300_000_000_000)
        )
    }

    func testStorageRoutingSeparatesTabsAndExcludesBreakdownAndStartupDisk() {
        let cache = ScanItem(
            category: .caches,
            title: "Xcode DerivedData",
            detail: "",
            impactLabel: "4 GB",
            impactBytes: Int64(4_000_000_000),
            risk: .safe,
            action: .deletePath(path: "/tmp/dd", bytes: 4_000_000_000),
            evidence: "/tmp/dd"
        )
        let leftover = ScanItem(
            category: .leftovers,
            title: "Old App",
            detail: "",
            impactLabel: "1 GB",
            impactBytes: Int64(1_000_000_000),
            risk: .caution,
            action: .trashLeftover(path: "/tmp/old", bytes: 1_000_000_000),
            evidence: "/tmp/old",
            leftoverConfidence: .high
        )
        let largeFolder = ScanItem(
            category: .disk,
            title: "Large folder: Movies",
            detail: "",
            impactLabel: "10 GB",
            impactBytes: Int64(10_000_000_000),
            risk: .caution,
            action: .none,
            evidence: "/Users/tester/Movies",
            isInformational: true,
            revealPath: "/Users/tester/Movies"
        )
        let startupDisk = ScanItem(
            category: .disk,
            title: "Startup disk",
            detail: "",
            impactLabel: "300 GB available",
            impactBytes: Int64(300_000_000_000),
            risk: .safe,
            action: .none,
            evidence: "df",
            isInformational: true
        )
        let breakdown = ScanItem(
            category: .disk,
            title: "Applications",
            detail: "",
            impactLabel: "20 GB",
            impactBytes: Int64(20_000_000_000),
            risk: .safe,
            action: .none,
            evidence: "du",
            isInformational: true,
            isBreakdown: true
        )

        let all = [cache, leftover, largeFolder, startupDisk, breakdown]

        XCTAssertEqual(AppSection.storageItems(in: all, tab: .cleanable).map(\.id), [cache.id])
        XCTAssertEqual(AppSection.storageItems(in: all, tab: .leftovers).map(\.id), [leftover.id])
        XCTAssertEqual(AppSection.storageItems(in: all, tab: .largeItems).map(\.id), [largeFolder.id])
    }

    func testActivityRoutingAndRunningProcessCount() {
        let summary = ScanItem(
            category: .processes,
            title: "142 processes running",
            detail: "",
            impactLabel: "142 processes",
            impactBytes: nil,
            risk: .safe,
            action: .none,
            evidence: "ps",
            isInformational: true
        )
        let app = ScanItem(
            category: .processes,
            title: "Safari",
            detail: "",
            impactLabel: "1.2 GB",
            impactBytes: Int64(1_200_000_000),
            risk: .safe,
            action: .killProcess(pid: 100, name: "Safari"),
            evidence: "ps"
        )

        let items = [summary, app]

        XCTAssertEqual(AppSection.activityItems(in: items).map(\.id), [app.id])
        XCTAssertEqual(AppSection.runningProcessCount(in: items), 142)
        XCTAssertNil(AppSection.runningProcessCount(in: [app]))
    }

    func testStartupRoutingSplitsAgentsDaemonsAndServices() {
        let userAgent = ScanItem(
            category: .startup,
            title: "Launch item: com.example.agent",
            detail: "",
            impactLabel: "launch agent",
            impactBytes: nil,
            risk: .safe,
            action: .disableLaunchItem(label: "com.example.agent"),
            evidence: "/Users/tester/Library/LaunchAgents"
        )
        let systemDaemon = ScanItem(
            category: .startup,
            title: "Launch item: com.example.daemon",
            detail: "",
            impactLabel: "launch daemon",
            impactBytes: nil,
            risk: .caution,
            action: .disableLaunchItem(label: "com.example.daemon"),
            evidence: "/Library/LaunchDaemons"
        )
        let brewService = ScanItem(
            category: .services,
            title: "Homebrew service: postgres",
            detail: "",
            impactLabel: "started",
            impactBytes: nil,
            risk: .safe,
            action: .stopService(name: "postgres"),
            evidence: "brew services list"
        )

        let items = [userAgent, systemDaemon, brewService]

        XCTAssertEqual(AppSection.startupItems(in: items, tab: .all).count, 3)
        XCTAssertEqual(AppSection.startupItems(in: items, tab: .userAgents).map(\.id), [userAgent.id])
        XCTAssertEqual(AppSection.startupItems(in: items, tab: .systemDaemons).map(\.id), [systemDaemon.id])
        XCTAssertEqual(AppSection.startupItems(in: items, tab: .services).map(\.id), [brewService.id])
    }

    func testBadgeCountsHaveZeroDuplicationAndIgnoreReadOnlyItems() {
        let safeCache = ScanItem(
            category: .caches,
            title: "npm cache",
            detail: "",
            impactLabel: "1.5 GB",
            impactBytes: Int64(1_500_000_000),
            risk: .safe,
            action: .deletePath(path: "/tmp/npm", bytes: 1_500_000_000),
            evidence: "/tmp/npm"
        )
        let lowConfidenceLeftover = ScanItem(
            category: .leftovers,
            title: "Low confidence",
            detail: "",
            impactLabel: "500 MB",
            impactBytes: Int64(500_000_000),
            risk: .caution,
            action: .trashLeftover(path: "/tmp/low", bytes: 500_000_000),
            evidence: "/tmp/low",
            isInformational: true,
            leftoverConfidence: .low
        )
        let largeFile = ScanItem(
            category: .disk,
            title: "Large file: Archive.zip",
            detail: "",
            impactLabel: "10 GB",
            impactBytes: Int64(10_000_000_000),
            risk: .caution,
            action: .none,
            evidence: "/Users/tester/Downloads/Archive.zip",
            isInformational: true,
            revealPath: "/Users/tester/Downloads/Archive.zip"
        )
        let healthyApp = ScanItem(
            category: .processes,
            title: "Finder",
            detail: "",
            impactLabel: "250 MB",
            impactBytes: Int64(250_000_000),
            risk: .safe,
            action: .killProcess(pid: 20, name: "Finder"),
            evidence: "ps",
            cpuPercent: 12.0,
            isUnresponsive: false
        )
        let failingAgent = ScanItem(
            category: .startup,
            title: "Failing launch item: com.broken.agent",
            detail: "",
            impactLabel: "exit 1",
            impactBytes: nil,
            risk: .caution,
            action: .disableLaunchItem(label: "com.broken.agent"),
            evidence: "launchctl list"
        )
        let healthyService = ScanItem(
            category: .services,
            title: "Homebrew service: redis",
            detail: "",
            impactLabel: "started",
            impactBytes: nil,
            risk: .safe,
            action: .stopService(name: "redis"),
            evidence: "brew services list"
        )

        let items = [safeCache, lowConfidenceLeftover, largeFile, healthyApp, failingAgent, healthyService]
        let report = makeReport(items: items)

        // Overview counts only critical/warning alerts (only failingAgent here).
        XCTAssertEqual(AppSection.badgeCount(for: .overview, items: items, report: report), 1)
        // Storage counts only changeable caches + leftovers (safeCache only, not low-confidence leftover or large file).
        XCTAssertEqual(AppSection.badgeCount(for: .storage, items: items, report: report), 1)
        // Activity is 0 when all processes are responsive and below 80% CPU.
        XCTAssertEqual(AppSection.badgeCount(for: .activity, items: items, report: report), 0)
        // Startup counts failing/orphaned agents and non-safe services.
        XCTAssertEqual(AppSection.badgeCount(for: .startup, items: items, report: report), 1)
        XCTAssertEqual(AppSection.badgeCount(for: .apps, items: items, report: report), 0)
    }

    func testFromDemoArgumentMapsAllSupportedArguments() {
        let overview = AppSection.fromDemoArgument("overview")
        XCTAssertEqual(overview?.section, .overview)
        XCTAssertNil(overview?.storageTab)
        XCTAssertNil(overview?.startupTab)

        let disk = AppSection.fromDemoArgument("disk")
        XCTAssertEqual(disk?.section, .storage)
        XCTAssertEqual(disk?.storageTab, .cleanable)

        let caches = AppSection.fromDemoArgument("caches")
        XCTAssertEqual(caches?.section, .storage)
        XCTAssertEqual(caches?.storageTab, .cleanable)

        let leftovers = AppSection.fromDemoArgument("leftovers")
        XCTAssertEqual(leftovers?.section, .storage)
        XCTAssertEqual(leftovers?.storageTab, .leftovers)

        let large = AppSection.fromDemoArgument("large")
        XCTAssertEqual(large?.section, .storage)
        XCTAssertEqual(large?.storageTab, .largeItems)

        let processes = AppSection.fromDemoArgument("processes")
        XCTAssertEqual(processes?.section, .activity)

        let startup = AppSection.fromDemoArgument("startup")
        XCTAssertEqual(startup?.section, .startup)
        XCTAssertEqual(startup?.startupTab, .all)

        let services = AppSection.fromDemoArgument("services")
        XCTAssertEqual(services?.section, .startup)
        XCTAssertEqual(services?.startupTab, .services)

        let apps = AppSection.fromDemoArgument("uninstaller")
        XCTAssertEqual(apps?.section, .apps)

        XCTAssertNil(AppSection.fromDemoArgument("unknown"))
    }
}
