import XCTest
@testable import SiftBar

final class DiskSpaceSummaryTests: XCTestCase {
    private func breakdown(_ title: String, _ bytes: Int64) -> ScanItem {
        ScanItem(
            category: .disk,
            title: title,
            detail: "",
            impactLabel: "\(bytes)",
            impactBytes: bytes,
            risk: .safe,
            action: .none,
            evidence: "du -sk /tmp",
            isInformational: true,
            isBreakdown: true
        )
    }

    private func items() -> [ScanItem] {
        [
            breakdown("Applications", 10),
            breakdown("Developer", 20),
            breakdown("Documents & media", 5),
            breakdown("iCloud Drive", 1),
            breakdown("App data", 30),
            breakdown("Caches", 40),
            breakdown("System-wide data", 50),
            breakdown("System & other", 60)
        ]
    }

    private func disk(used: Int64 = 216) -> DiskStats {
        DiskStats(totalBytes: 500, usedBytes: used, freeBytes: 500 - used)
    }

    func testGroupsTechnicalCategoriesIntoFourPlainGroups() {
        let summary = DiskSpaceSummary.make(
            items: items(),
            disk: disk(),
            includesProtectedFolders: true
        )

        XCTAssertEqual(summary.groups.map(\.kind), [.apps, .files, .appData, .system])
        XCTAssertEqual(summary.groups.map(\.title), [
            "Apps and tools",
            "Your files",
            "App data and caches",
            "macOS and protected"
        ])
        XCTAssertEqual(summary.groups.map(\.bytes), [30, 6, 70, 110])
        XCTAssertEqual(summary.groups.reduce(0) { $0 + $1.bytes }, 216)
        XCTAssertEqual(summary.usedBytes, 216)
    }

    func testPartsUseFriendlyNames() {
        let summary = DiskSpaceSummary.make(
            items: items(),
            disk: disk(),
            includesProtectedFolders: true
        )

        let names = summary.groups.flatMap { $0.parts.map(\.title) }
        XCTAssertTrue(names.contains("Developer tools"))
        XCTAssertTrue(names.contains("Documents, Desktop and Downloads"))
        XCTAssertTrue(names.contains("System files"))
        XCTAssertTrue(names.contains("macOS and protected files"))
        XCTAssertFalse(names.contains("System & other"))
    }

    func testPartialAccessKeepsYourFilesVisibleButUnmeasured() {
        let summary = DiskSpaceSummary.make(
            items: items().filter { $0.title != "Documents & media" && $0.title != "iCloud Drive" },
            disk: disk(),
            includesProtectedFolders: false
        )

        let files = summary.groups.first { $0.kind == .files }
        XCTAssertNotNil(files)
        XCTAssertEqual(files?.isMeasured, false)
        XCTAssertEqual(files?.bytes, 0)
        XCTAssertTrue(summary.groups.filter(\.isMeasured).allSatisfy { $0.bytes > 0 })
    }

    func testSmallGapIsKeptInsideTheSystemGroup() {
        let summary = DiskSpaceSummary.make(
            items: [breakdown("Applications", 10)],
            disk: disk(used: 15),
            includesProtectedFolders: false
        )

        let system = summary.groups.first { $0.kind == .system }
        XCTAssertEqual(system?.bytes, 5)
        XCTAssertEqual(system?.parts.first?.title, "Other system data")
        XCTAssertEqual(summary.usedBytes, 15)
    }

    func testEmptyReportProducesNoGroups() {
        let summary = DiskSpaceSummary.make(
            items: [],
            disk: DiskStats(totalBytes: 0, usedBytes: 0, freeBytes: 0),
            includesProtectedFolders: true
        )

        XCTAssertTrue(summary.groups.isEmpty)
        XCTAssertEqual(summary.usedBytes, 0)
    }

    func testKnownTechnicalTitlesMapToAGroup() {
        XCTAssertEqual(DiskSpaceSummary.kind(for: "Applications"), .apps)
        XCTAssertEqual(DiskSpaceSummary.kind(for: "Developer"), .apps)
        XCTAssertEqual(DiskSpaceSummary.kind(for: "Caches"), .appData)
        XCTAssertEqual(DiskSpaceSummary.kind(for: "System & other"), .system)
        XCTAssertNil(DiskSpaceSummary.kind(for: "Startup disk"))
    }

    func testPromotesTrashHomebrewAndCloudStorageWithoutDoubleCounting() {
        let children: [ScanItem] = [
            ScanItem(
                category: .disk,
                title: "Homebrew",
                detail: "",
                impactLabel: "15",
                impactBytes: Int64(15),
                risk: .safe,
                action: .none,
                evidence: "du -sk /opt/homebrew",
                isInformational: true,
                isBreakdown: true,
                revealPath: "/opt/homebrew"
            ),
            ScanItem(
                category: .disk,
                title: "Cloud storage",
                detail: "",
                impactLabel: "10",
                impactBytes: Int64(10),
                risk: .safe,
                action: .none,
                evidence: "du -sk ~/Library/CloudStorage",
                isInformational: true,
                isBreakdown: true,
                revealPath: "/Users/tester/Library/CloudStorage"
            ),
            ScanItem(
                category: .disk,
                title: "Trash",
                detail: "",
                impactLabel: "12",
                impactBytes: Int64(12),
                risk: .safe,
                action: .none,
                evidence: "du -sk ~/.Trash",
                isInformational: true,
                isBreakdown: true,
                revealPath: "/Users/tester/.Trash"
            ),
            ScanItem(
                category: .disk,
                title: "Other macOS and protected data",
                detail: "",
                impactLabel: "23",
                impactBytes: Int64(23),
                risk: .safe,
                action: .none,
                evidence: "",
                isInformational: true,
                isBreakdown: true
            )
        ]

        let systemOther = ScanItem(
            category: .disk,
            title: "System & other",
            detail: "",
            impactLabel: "60",
            impactBytes: Int64(60),
            risk: .safe,
            action: .none,
            evidence: "",
            isInformational: true,
            isBreakdown: true,
            children: children
        )

        var reportItems = items().filter { $0.title != "System & other" }
        reportItems.append(systemOther)

        let summary = DiskSpaceSummary.make(
            items: reportItems,
            disk: disk(used: 216),
            includesProtectedFolders: true
        )

        XCTAssertEqual(summary.trashBytes, Int64(12))
        XCTAssertEqual(DiskSpaceSummary.extractTrashBytes(from: reportItems), Int64(12))

        // Applications (10) + Developer (20) + Homebrew (15) = 45
        let apps = summary.groups.first { $0.kind == .apps }
        XCTAssertEqual(apps?.bytes, Int64(45))
        XCTAssertEqual(apps?.parts.first { $0.title == "Homebrew" }?.revealPath, "/opt/homebrew")

        // Documents (5) + iCloud (1) + Cloud storage (10) + Trash (12) = 28
        let files = summary.groups.first { $0.kind == .files }
        XCTAssertEqual(files?.bytes, Int64(28))
        XCTAssertEqual(files?.parts.first { $0.title == "Trash" }?.revealPath, "/Users/tester/.Trash")
        XCTAssertEqual(
            files?.parts.first { $0.title == "Cloud storage" }?.revealPath,
            "/Users/tester/Library/CloudStorage"
        )

        // System-wide data (50) + remaining System & other (60 - 15 - 10 - 12 = 23) = 73
        let system = summary.groups.first { $0.kind == .system }
        XCTAssertEqual(system?.bytes, Int64(73))

        // Total across all groups reconciles cleanly with usedBytes (216)
        XCTAssertEqual(summary.groups.reduce(Int64(0)) { $0 + $1.bytes }, Int64(216))
        XCTAssertEqual(summary.usedBytes, Int64(216))
    }

    func testPromotedCloudAndTrashMoveToAppDataWhenProtectedFoldersExcluded() {
        let children: [ScanItem] = [
            ScanItem(
                category: .disk,
                title: "Cloud storage",
                detail: "",
                impactLabel: "10",
                impactBytes: Int64(10),
                risk: .safe,
                action: .none,
                evidence: "",
                isInformational: true,
                isBreakdown: true
            ),
            ScanItem(
                category: .disk,
                title: "Trash",
                detail: "",
                impactLabel: "12",
                impactBytes: Int64(12),
                risk: .safe,
                action: .none,
                evidence: "",
                isInformational: true,
                isBreakdown: true
            )
        ]

        let systemOther = ScanItem(
            category: .disk,
            title: "System & other",
            detail: "",
            impactLabel: "60",
            impactBytes: Int64(60),
            risk: .safe,
            action: .none,
            evidence: "",
            isInformational: true,
            isBreakdown: true,
            children: children
        )

        let reportItems = [
            breakdown("App data", 30),
            systemOther
        ]

        let summary = DiskSpaceSummary.make(
            items: reportItems,
            disk: disk(used: 90),
            includesProtectedFolders: false
        )

        let files = summary.groups.first { $0.kind == .files }
        XCTAssertEqual(files?.isMeasured, false)
        XCTAssertEqual(files?.bytes, Int64(0))

        let appData = summary.groups.first { $0.kind == .appData }
        XCTAssertEqual(appData?.bytes, Int64(52))
        XCTAssertEqual(summary.trashBytes, Int64(12))
        XCTAssertEqual(
            summary.groups.filter(\.isMeasured).reduce(Int64(0)) { $0 + $1.bytes },
            Int64(90)
        )
    }
}
