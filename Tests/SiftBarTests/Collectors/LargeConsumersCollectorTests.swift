import Foundation
import XCTest
@testable import SiftBar

final class LargeConsumersCollectorTests: XCTestCase {
    func testRootsAreTheContentDirectories() {
        let roots = LargeConsumersCollector.roots(home: "/Users/tester")

        XCTAssertEqual(roots, [
            "/Users/tester/Downloads",
            "/Users/tester/Desktop",
            "/Users/tester/Documents"
        ])
    }

    func testRootsAreSkippedWithoutProtectedFolderAccess() {
        XCTAssertTrue(
            LargeConsumersCollector.roots(
                home: "/Users/tester",
                includeProtected: false
            ).isEmpty
        )
    }

    func testItemsAreSortedBySizeAndLimited() {
        let entries = [
            entry("Small", bytes: 1_000_000_000),
            entry("Huge", bytes: 8_000_000_000),
            entry("Medium", bytes: 4_000_000_000)
        ]

        let items = LargeConsumersCollector.items(from: entries, limit: 2)

        XCTAssertEqual(items.map(\.title), [
            "Large folder: Huge",
            "Large folder: Medium"
        ])
        XCTAssertEqual(items.map(\.impactBytes), [Int64(8_000_000_000), Int64(4_000_000_000)])
    }

    func testItemsBelowTheMinimumAreDropped() {
        let items = LargeConsumersCollector.items(from: [
            entry("Below", bytes: LargeConsumersCollector.minimumBytes - 1),
            entry("At threshold", bytes: LargeConsumersCollector.minimumBytes)
        ])

        XCTAssertEqual(items.map(\.title), ["Large folder: At threshold"])
    }

    func testItemsAreReadOnlyAndCaution() {
        let items = LargeConsumersCollector.items(from: [entry("Archive", bytes: 2_000_000_000)])

        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].category, .disk)
        XCTAssertEqual(items[0].risk, .caution)
        XCTAssertEqual(items[0].action, .none)
        XCTAssertFalse(items[0].canBeChanged)
        XCTAssertTrue(items[0].isInformational)
        XCTAssertEqual(items[0].revealURL?.path, "/Users/tester/Documents/Archive")
    }

    func testTitleDistinguishesFilesFromFolders() {
        let items = LargeConsumersCollector.items(from: [
            entry("Movie.mp4", bytes: 5_000_000_000, isDirectory: false)
        ])

        XCTAssertEqual(items[0].title, "Large file: Movie.mp4")
    }

    func testDetailAbbreviatesTheHomeDirectory() {
        let items = LargeConsumersCollector.items(
            from: [entry("Backups", bytes: 2_000_000_000)],
            home: "/Users/tester"
        )

        XCTAssertTrue(items[0].detail.contains("~/Documents/Backups"))
        XCTAssertFalse(items[0].detail.contains("/Users/tester"))
    }

    func testEvidenceIsThePathSoFinderCanRevealIt() {
        let items = LargeConsumersCollector.items(from: [entry("Backups", bytes: 2_000_000_000)])

        XCTAssertEqual(items[0].evidence, "/Users/tester/Documents/Backups")
        XCTAssertEqual(items[0].revealURL?.path, "/Users/tester/Documents/Backups")
    }

    func testAbbreviateOnlyRewritesRealHomeChildren() {
        XCTAssertEqual(
            LargeConsumersCollector.abbreviate("/Users/tester/Documents/A", home: "/Users/tester"),
            "~/Documents/A"
        )
        XCTAssertEqual(
            LargeConsumersCollector.abbreviate("/Users/tester-evil/Documents/A", home: "/Users/tester"),
            "/Users/tester-evil/Documents/A"
        )
        XCTAssertEqual(
            LargeConsumersCollector.abbreviate("/tmp/A", home: ""),
            "/tmp/A"
        )
    }

    /// End-to-end over a real directory: `du` runs, sizes are parsed, files and
    /// folders are distinguished, and the threshold is applied.
    func testCollectSizesRealChildrenWithDU() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("SiftBarTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let large = base.appendingPathComponent("large.bin")
        let small = base.appendingPathComponent("small.bin")
        try Data(repeating: 0xAB, count: 2_000_000).write(to: large)
        try Data(repeating: 0xCD, count: 1_000).write(to: small)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: base)
        }

        let items = await LargeConsumersCollector().collect(
            roots: [base.path],
            home: base.path,
            minimumBytes: 1_000_000
        )

        XCTAssertEqual(items.map(\.title), ["Large file: large.bin"])
        XCTAssertEqual(items.first?.revealURL?.standardizedFileURL.path, large.standardizedFileURL.path)
    }

    func testOldInstallerItemsIncludeAgedLargeInstallersOnlyAndAreReadOnly() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("SiftBarTests-\(UUID().uuidString)", isDirectory: true)
        let downloads = base.appendingPathComponent("Downloads", isDirectory: true)
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: base)
        }

        let now = Date()
        let oldDate = now.addingTimeInterval(-45 * 86_400)
        let recentDate = now.addingTimeInterval(-5 * 86_400)

        let oldDmg = downloads.appendingPathComponent("OldApp.dmg")
        let oldPkg = downloads.appendingPathComponent("LegacyTool.PKG")
        let recentDmg = downloads.appendingPathComponent("FreshApp.dmg")
        let tinyDmg = downloads.appendingPathComponent("Tiny.dmg")
        let oldZip = downloads.appendingPathComponent("Archive.zip")

        // Use sparse/small data with a smaller test minimumBytes, or real 50 MB?
        // Using 1 MB payload with minimumBytes: 1_000_000 keeps tests fast, and
        // also check default threshold constant is 50_000_000.
        XCTAssertEqual(LargeConsumersCollector.installerMinimumBytes, 50_000_000)
        XCTAssertEqual(LargeConsumersCollector.installerMinimumAgeDays, 30)

        try Data(repeating: 0x11, count: 1_500_000).write(to: oldDmg)
        try Data(repeating: 0x22, count: 1_200_000).write(to: oldPkg)
        try Data(repeating: 0x33, count: 1_500_000).write(to: recentDmg)
        try Data(repeating: 0x44, count: 1_000).write(to: tinyDmg)
        try Data(repeating: 0x55, count: 1_500_000).write(to: oldZip)

        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: oldDmg.path)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: oldPkg.path)
        try FileManager.default.setAttributes([.modificationDate: recentDate], ofItemAtPath: recentDmg.path)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: tinyDmg.path)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: oldZip.path)

        let items = LargeConsumersCollector.oldInstallerItems(
            in: downloads.path,
            now: now,
            minimumBytes: 1_000_000,
            minimumAgeDays: 30,
            home: base.path
        )

        XCTAssertEqual(items.map(\.title), [
            "Old installer: OldApp.dmg",
            "Old installer: LegacyTool.PKG"
        ])
        XCTAssertEqual(items.map(\.impactBytes), [Int64(1_500_000), Int64(1_200_000)])
        for item in items {
            XCTAssertEqual(item.category, .disk)
            XCTAssertEqual(item.risk, .caution)
            XCTAssertEqual(item.action, .none)
            XCTAssertTrue(item.isInformational)
            XCTAssertFalse(item.canBeChanged)
            XCTAssertNotNil(item.revealPath)
            XCTAssertTrue(item.detail.contains("~/Downloads/"))
            XCTAssertTrue(item.detail.contains("45 days old"))
        }
    }

    // MARK: - Helpers

    private func entry(
        _ name: String,
        bytes: Int64,
        isDirectory: Bool = true
    ) -> LargeConsumersCollector.Entry {
        LargeConsumersCollector.Entry(
            path: "/Users/tester/Documents/\(name)",
            name: name,
            isDirectory: isDirectory,
            bytes: bytes
        )
    }
}
