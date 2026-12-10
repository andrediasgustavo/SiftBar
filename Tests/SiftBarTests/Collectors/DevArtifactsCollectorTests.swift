import Foundation
import XCTest
@testable import SiftBar

final class DevArtifactsCollectorTests: XCTestCase {
    func testRootsIncludeDocumentsOnlyWithProtectedFolderAccess() {
        XCTAssertEqual(
            DevArtifactsCollector.roots(home: "/Users/tester", includeProtected: true),
            [
                "/Users/tester/Developer",
                "/Users/tester/Projects",
                "/Users/tester/Code",
                "/Users/tester/Documents"
            ]
        )
        XCTAssertEqual(
            DevArtifactsCollector.roots(home: "/Users/tester", includeProtected: false),
            [
                "/Users/tester/Developer",
                "/Users/tester/Projects",
                "/Users/tester/Code"
            ]
        )
    }

    func testStaleItemsFilterSortLimitAndRemainReadOnly() {
        let candidates = [
            DevArtifactsCollector.Candidate(
                path: "/Users/tester/Developer/AppA/node_modules",
                folderName: "node_modules",
                projectName: "AppA",
                daysSinceModified: 60,
                bytes: 500_000_000
            ),
            DevArtifactsCollector.Candidate(
                path: "/Users/tester/Developer/AppB/.build",
                folderName: ".build",
                projectName: "AppB",
                daysSinceModified: 45,
                bytes: 900_000_000
            ),
            DevArtifactsCollector.Candidate(
                path: "/Users/tester/Developer/FreshApp/node_modules",
                folderName: "node_modules",
                projectName: "FreshApp",
                daysSinceModified: 10,
                bytes: 800_000_000
            ),
            DevArtifactsCollector.Candidate(
                path: "/Users/tester/Developer/TinyApp/.venv",
                folderName: ".venv",
                projectName: "TinyApp",
                daysSinceModified: 90,
                bytes: 50_000_000
            )
        ]

        let items = DevArtifactsCollector.staleItems(
            from: candidates,
            minimumBytes: DevArtifactsCollector.minimumBytes,
            minimumAgeDays: DevArtifactsCollector.minimumAgeDays,
            limit: 10,
            home: "/Users/tester"
        )

        XCTAssertEqual(items.map(\.title), [
            "Stale .build: AppB",
            "Stale node_modules: AppA"
        ])
        XCTAssertEqual(items.map(\.impactBytes), [Int64(900_000_000), Int64(500_000_000)])

        for item in items {
            XCTAssertEqual(item.category, .disk)
            XCTAssertEqual(item.risk, .caution)
            XCTAssertEqual(item.action, .none)
            XCTAssertTrue(item.isInformational)
            XCTAssertTrue(item.isSlowRefresh)
            XCTAssertFalse(item.canBeChanged)
            XCTAssertNotNil(item.revealPath)
            XCTAssertTrue(item.detail.contains("~/Developer/"))
        }
    }

    func testCollectFindsStaleBuildArtifactsOnDiskAndSkipsFreshOnes() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("SiftBarTests-\(UUID().uuidString)", isDirectory: true)
        let devRoot = base.appendingPathComponent("Developer", isDirectory: true)
        let staleModules = devRoot.appendingPathComponent("OldWeb/node_modules", isDirectory: true)
        let staleSwift = devRoot.appendingPathComponent("OldSwift/.build", isDirectory: true)
        let freshModules = devRoot.appendingPathComponent("ActiveWeb/node_modules", isDirectory: true)
        let nestedInsideModules = staleModules.appendingPathComponent("pkg/node_modules", isDirectory: true)

        try FileManager.default.createDirectory(at: staleModules, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: staleSwift, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: freshModules, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: nestedInsideModules, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: base)
        }

        try Data(repeating: 0xAA, count: 1_200_000).write(to: staleModules.appendingPathComponent("bundle.bin"))
        try Data(repeating: 0xBB, count: 900_000).write(to: staleSwift.appendingPathComponent("build.bin"))
        try Data(repeating: 0xCC, count: 1_200_000).write(to: freshModules.appendingPathComponent("active.bin"))

        let now = Date()
        let oldDate = now.addingTimeInterval(-45 * 86_400)
        let recentDate = now.addingTimeInterval(-3 * 86_400)

        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: staleModules.path)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: staleSwift.path)
        try FileManager.default.setAttributes([.modificationDate: recentDate], ofItemAtPath: freshModules.path)

        let items = await DevArtifactsCollector().collect(
            roots: [devRoot.path],
            home: base.path,
            now: now,
            minimumBytes: 500_000,
            minimumAgeDays: 30
        )

        XCTAssertEqual(items.map(\.title), [
            "Stale node_modules: OldWeb",
            "Stale .build: OldSwift"
        ])
        XCTAssertTrue(items.allSatisfy { $0.action == .none && $0.isInformational })
    }
}
