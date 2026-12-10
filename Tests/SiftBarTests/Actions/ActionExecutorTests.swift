import Foundation
import XCTest
@testable import SiftBar

final class ActionExecutorTests: XCTestCase {
    func testPreviewForKillProcess() {
        XCTAssertEqual(
            ActionExecutor.preview(for: .killProcess(pid: 42, name: "Foo")),
            "kill -TERM 42    # Foo"
        )
    }

    func testPreviewForDisableLaunchItem() {
        let preview = ActionExecutor.preview(for: .disableLaunchItem(label: "com.example.agent"))

        XCTAssertTrue(preview.contains("launchctl bootout gui/"))
        XCTAssertTrue(preview.contains("launchctl disable gui/"))
        XCTAssertTrue(preview.contains("com.example.agent"))
    }

    func testPreviewForEnableLaunchItem() {
        let preview = ActionExecutor.preview(for: .enableLaunchItem(label: "com.example.agent"))

        XCTAssertTrue(preview.contains("launchctl enable gui/"))
        XCTAssertTrue(preview.contains("com.example.agent"))
    }

    func testPreviewForEnableLaunchItemIncludesPlistPath() throws {
        let directory = try makeTemporaryDirectory()
        let plist = directory.appendingPathComponent("com.example.agent.plist")
        try Data("test".utf8).write(to: plist)

        let item = item(
            action: .enableLaunchItem(label: "com.example.agent"),
            evidence: directory.path
        )

        let preview = ActionExecutor.preview(for: item)

        XCTAssertTrue(preview.contains("launchctl enable gui/"))
        XCTAssertTrue(preview.contains(plist.path))
    }

    func testEnableVerbAndTitle() {        let item = item(action: .enableLaunchItem(label: "com.example.agent"))

        XCTAssertEqual(ActionExecutor.verb(for: item.action), "Enable")
        XCTAssertEqual(ActionExecutor.title(for: [item]), "Enable Launch Item…")
    }

    func testEnableLaunchItemIsChangeableOnlyForUserAgents() {
        let user = item(
            action: .enableLaunchItem(label: "com.example.user"),
            evidence: "/Users/tester/Library/LaunchAgents"
        )
        let system = item(
            action: .enableLaunchItem(label: "com.example.system"),
            evidence: "/Library/LaunchDaemons"
        )

        XCTAssertTrue(user.canBeChanged)
        XCTAssertFalse(system.canBeChanged)
    }

    func testPreviewForStopService() {        XCTAssertEqual(
            ActionExecutor.preview(for: .stopService(name: "postgresql")),
            "brew services stop postgresql"
        )
    }

    func testPreviewForDeletePath() {
        XCTAssertEqual(
            ActionExecutor.preview(for: .deletePath(path: "/tmp/cache", bytes: 10)),
            "Move to Trash: /tmp/cache"
        )
    }

    func testPreviewForNoAction() {
        XCTAssertEqual(ActionExecutor.preview(for: .none), "No action")
    }

    func testPreviewAndVerbForTrashLeftover() {
        let action = ItemAction.trashLeftover(path: "/tmp/Leftover", bytes: 10)

        XCTAssertEqual(
            ActionExecutor.preview(for: action),
            "Move leftover app data to Trash: /tmp/Leftover"
        )
        XCTAssertEqual(ActionExecutor.verb(for: action), "Move to Trash")
        XCTAssertEqual(ActionExecutor.title(for: [item(action: action)]), "Move Leftover to Trash…")
    }

    func testTrashLeftoverIsChangeableAndRevealable() {
        let item = item(
            action: .trashLeftover(path: "/Users/tester/Library/Application Support/Leftover", bytes: 10),
            evidence: "/Users/tester/Library/Application Support/Leftover"
        )

        XCTAssertTrue(item.canBeChanged)
        XCTAssertEqual(item.revealURL?.path, "/Users/tester/Library/Application Support/Leftover")
        XCTAssertEqual(item.reclaimDomain, .disk)
    }

    func testPreviewVerbBatchTitleAndRevealURLForTrashAppComponent() {
        let appAction = ItemAction.trashAppComponent(
            path: "/Applications/Example.app",
            kind: .appBundle,
            bytes: 100
        )
        let cacheAction = ItemAction.trashAppComponent(
            path: "/Users/tester/Library/Caches/com.example.app",
            kind: .cache,
            bytes: 50
        )

        XCTAssertEqual(
            ActionExecutor.preview(for: appAction),
            "Move app bundle to Trash: /Applications/Example.app"
        )
        XCTAssertEqual(ActionExecutor.verb(for: appAction), "Move to Trash")
        XCTAssertEqual(ActionExecutor.title(for: [item(action: appAction)]), "Move to Trash…")
        XCTAssertEqual(
            ActionExecutor.title(for: [item(action: appAction), item(action: cacheAction)]),
            "Move 2 App Files to Trash…"
        )
        XCTAssertEqual(
            ActionExecutor.confirmTitle(for: [item(action: appAction), item(action: cacheAction)]),
            "Move 2 App Files to Trash"
        )

        let scanItem = item(action: appAction, evidence: "/Applications/Example.app")
        XCTAssertEqual(scanItem.revealURL?.path, "/Applications/Example.app")
        XCTAssertEqual(scanItem.reclaimDomain, .disk)
    }

    func testTrashAppComponentRefusesUnsafePaths() async {
        let unsafePaths: [(String, UninstallComponentKind)] = [
            ("/System/Applications/Notes.app", .appBundle),
            ("/Users/tester/Library/Preferences/com.apple.finder.plist", .preferences),
            ("/tmp/outside/Example.app", .appBundle)
        ]

        for (path, kind) in unsafePaths {
            let report = await ActionExecutor.perform(
                item(action: .trashAppComponent(path: path, kind: kind, bytes: 10))
            )
            XCTAssertFalse(report.success, "Expected refusal for \(path)")
            XCTAssertEqual(report.reclaimedBytes, 0)
            XCTAssertTrue(report.movedToTrash)
            XCTAssertTrue(report.message.contains("Refused"))
        }
    }

    func testTrashAppComponentInsideWhitelistMovesItToTrash() async throws {
        let name = "SiftBarAppTest-\(UUID().uuidString)"
        let home = FileManager.default.homeDirectoryForCurrentUser
        let directory = home
            .appendingPathComponent("Library/Caches", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
        let trashed = home
            .appendingPathComponent(".Trash", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("app cache".utf8).write(to: directory.appendingPathComponent("cache.bin"))
        addTeardownBlock {
            try? FileManager.default.removeItem(at: directory)
            try? FileManager.default.removeItem(at: trashed)
        }

        let report = await ActionExecutor.perform(
            item(
                action: .trashAppComponent(path: directory.path, kind: .cache, bytes: 9),
                impactBytes: 9
            )
        )

        XCTAssertTrue(report.success, report.message)
        XCTAssertTrue(report.movedToTrash)
        XCTAssertEqual(report.reclaimedBytes, 9)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testRequiresAdminForTrashAppComponentChecksExistingReadOnlyAppBundle() throws {
        let directory = try makeTemporaryDirectory()
        let readOnlyApp = directory.appendingPathComponent("Locked.app", isDirectory: true)
        try FileManager.default.createDirectory(at: readOnlyApp, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: readOnlyApp.path)
        addTeardownBlock {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: readOnlyApp.path)
        }

        let lockedItem = item(action: .trashAppComponent(path: readOnlyApp.path, kind: .appBundle, bytes: 100))
        let missingItem = item(action: .trashAppComponent(path: "/Applications/Missing-\(UUID().uuidString).app", kind: .appBundle, bytes: 100))
        let cacheItem = item(action: .trashAppComponent(path: readOnlyApp.path, kind: .cache, bytes: 100))

        XCTAssertTrue(lockedItem.requiresAdmin)
        XCTAssertFalse(missingItem.requiresAdmin)
        XCTAssertFalse(cacheItem.requiresAdmin)
    }

    func testSimulatorDeletionPreviewAndTitle() {
        let action = ItemAction.deleteSimulator(
            udid: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE",
            name: "iPhone 16 Pro",
            path: "/tmp/simulator",
            bytes: 2_000_000_000
        )

        XCTAssertTrue(ActionExecutor.preview(for: action).contains("xcrun simctl delete AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"))
        XCTAssertEqual(ActionExecutor.verb(for: action), "Delete")
        XCTAssertEqual(ActionExecutor.title(for: [item(action: action)]), "Delete Simulator…")
        XCTAssertEqual(
            ActionExecutor.title(for: [
                item(action: action),
                item(action: action)
            ]),
            "Delete 2 Simulators…"
        )
    }

    func testUnavailableSimulatorsPreviewAndTitle() {
        let action = ItemAction.deleteUnavailableSimulators(count: 3)

        XCTAssertTrue(ActionExecutor.preview(for: action).contains("xcrun simctl delete unavailable"))
        XCTAssertEqual(ActionExecutor.verb(for: action), "Delete")
        XCTAssertEqual(
            ActionExecutor.title(for: [item(action: action)]),
            "Delete Unavailable Simulators…"
        )
    }

    func testInvalidSimulatorIdentifierIsRefusedWithoutRunning() async {
        let item = ScanItem(
            category: .caches,
            title: "Simulator",
            detail: "",
            impactLabel: "1 GB",
            impactBytes: 1_000_000_000,
            risk: .caution,
            action: .deleteSimulator(
                udid: "not-a-uuid",
                name: "Simulator",
                path: "/tmp/simulator",
                bytes: 1_000_000_000
            ),
            evidence: "/tmp/simulator"
        )

        let report = await ActionExecutor.perform(item)

        XCTAssertFalse(report.success)
        XCTAssertTrue(report.message.contains("not a simulator identifier"))
        XCTAssertTrue(report.freesImmediately)
    }

    func testLowConfidenceLeftoverIsRefused() async {
        let item = ScanItem(
            category: .leftovers,
            title: "JetBrains",
            detail: "",
            impactLabel: "1 GB",
            impactBytes: 1_000_000_000,
            risk: .caution,
            action: .trashLeftover(path: "/tmp/JetBrains", bytes: 1_000_000_000),
            evidence: "/tmp/JetBrains",
            leftoverConfidence: .low
        )

        XCTAssertFalse(item.canBeChanged)

        let report = await ActionExecutor.perform(item)
        XCTAssertFalse(report.success)
        XCTAssertTrue(report.message.contains("Low-confidence"))
    }

    func testVerbsMatchTheAction() {
        XCTAssertEqual(ActionExecutor.verb(for: .killProcess(pid: 1, name: "Foo")), "Quit")
        XCTAssertEqual(ActionExecutor.verb(for: .disableLaunchItem(label: "x")), "Disable")
        XCTAssertEqual(ActionExecutor.verb(for: .stopService(name: "x")), "Stop")
        XCTAssertEqual(ActionExecutor.verb(for: .deletePath(path: "/tmp/x", bytes: 0)), "Move to Trash")
        XCTAssertEqual(ActionExecutor.verb(for: .none), "Change")
    }

    func testTitlesForOneAndManyActions() {
        let one = item(action: .killProcess(pid: 1, name: "Foo"))
        let two = item(action: .killProcess(pid: 2, name: "Bar"))

        XCTAssertEqual(ActionExecutor.title(for: [one]), "Quit Process…")
        XCTAssertEqual(ActionExecutor.title(for: [one, two]), "Quit 2 Processes…")
        XCTAssertEqual(ActionExecutor.sheetTitle(for: [one]), "Review 1 Action")
        XCTAssertEqual(ActionExecutor.sheetTitle(for: [one, two]), "Review 2 Actions")
    }

    func testBatchTitleMatchesTheSharedAction() {
        let cacheA = item(action: .deletePath(path: "/tmp/a", bytes: 1))
        let cacheB = item(action: .deletePath(path: "/tmp/b", bytes: 1))
        let leftoverA = item(action: .trashLeftover(path: "/tmp/c", bytes: 1))
        let leftoverB = item(action: .trashLeftover(path: "/tmp/d", bytes: 1))

        XCTAssertEqual(ActionExecutor.title(for: [cacheA, cacheB]), "Move 2 to Trash…")
        XCTAssertEqual(ActionExecutor.confirmTitle(for: [cacheA, cacheB]), "Move 2 to Trash")
        XCTAssertEqual(
            ActionExecutor.title(for: [leftoverA, leftoverB]),
            "Move 2 Leftovers to Trash…"
        )
    }

    func testMixedBatchUsesANeutralTitle() {
        let cache = item(action: .deletePath(path: "/tmp/a", bytes: 1))
        let process = item(action: .killProcess(pid: 42, name: "App"))

        XCTAssertEqual(ActionExecutor.title(for: [cache, process]), "Apply 2 Actions…")
        XCTAssertEqual(ActionExecutor.confirmTitle(for: [cache, process]), "Apply 2 Actions")
    }

    func testLibraryLaunchItemsRequireAdmin() {
        let system = item(
            action: .disableLaunchItem(label: "com.example.system"),
            evidence: "/Library/LaunchDaemons"
        )
        let user = item(
            action: .disableLaunchItem(label: "com.example.user"),
            evidence: "/Users/tester/Library/LaunchAgents"
        )

        XCTAssertTrue(system.requiresAdmin)
        XCTAssertFalse(user.requiresAdmin)
    }

    func testRequiresAdminOnlyAppliesToLaunchItems() {
        let process = item(
            action: .killProcess(pid: 42, name: "Foo"),
            evidence: "/Library/LaunchDaemons"
        )

        XCTAssertFalse(process.requiresAdmin)
    }

    func testCanBeChangedRejectsDangerousAndNoActionItems() {
        XCTAssertTrue(item(action: .killProcess(pid: 42, name: "Foo")).canBeChanged)
        XCTAssertFalse(item(action: .killProcess(pid: 42, name: "Foo"), risk: .dangerous).canBeChanged)
        XCTAssertFalse(item(action: .none).canBeChanged)
        XCTAssertFalse(item(
            action: .disableLaunchItem(label: "x"),
            evidence: "/Library/LaunchDaemons"
        ).canBeChanged)
    }

    func testSystemCachesRequireAdmin() {
        let system = item(action: .deletePath(path: "/Library/Developer/CoreSimulator/Caches", bytes: 1))
        let user = item(action: .deletePath(path: "/Users/tester/Library/Caches", bytes: 1))

        XCTAssertTrue(system.requiresAdmin)
        XCTAssertFalse(system.canBeChanged)
        XCTAssertFalse(user.requiresAdmin)
        XCTAssertTrue(user.canBeChanged)
    }

    func testDeletePathOutsideTheWhitelistIsRefused() async {
        let report = await ActionExecutor.perform(
            item(action: .deletePath(path: "/tmp/siftbar-not-whitelisted", bytes: 1))
        )

        XCTAssertFalse(report.success)
        XCTAssertEqual(report.reclaimedBytes, 0)
        XCTAssertTrue(report.message.contains("whitelist"))
    }

    /// End-to-end happy path: creates a real folder inside a whitelisted cache
    /// root, runs the executor, and verifies the folder really moved to Trash.
    func testDeletePathInsideTheWhitelistMovesItToTrash() async throws {
        let name = "SiftBarTests-\(UUID().uuidString)"
        let home = FileManager.default.homeDirectoryForCurrentUser
        let directory = home
            .appendingPathComponent("Library/Caches", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
        let trashed = home
            .appendingPathComponent(".Trash", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("cache payload".utf8).write(to: directory.appendingPathComponent("payload.bin"))
        addTeardownBlock {
            try? FileManager.default.removeItem(at: directory)
            try? FileManager.default.removeItem(at: trashed)
        }

        let report = await ActionExecutor.perform(
            item(action: .deletePath(path: directory.path, bytes: 12), impactBytes: 12)
        )

        XCTAssertTrue(report.success, report.message)
        XCTAssertEqual(report.reclaimedBytes, 12)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testRevealURLUsesTheDeletePath() {
        let item = item(action: .deletePath(path: "/tmp/example-cache", bytes: 10))

        XCTAssertEqual(item.revealURL?.path, "/tmp/example-cache")
    }

    func testRevealURLResolvesTheLaunchItemPlist() throws {
        let directory = try makeTemporaryDirectory()
        let plist = directory.appendingPathComponent("com.example.agent.plist")
        try Data("test".utf8).write(to: plist)

        let item = item(
            action: .disableLaunchItem(label: "com.example.agent"),
            evidence: directory.path
        )

        XCTAssertEqual(item.revealURL?.path, plist.path)
    }

    func testRevealURLFallsBackToTheLaunchDirectory() throws {
        let directory = try makeTemporaryDirectory()
        let item = item(
            action: .disableLaunchItem(label: "com.example.missing"),
            evidence: directory.path
        )

        XCTAssertEqual(item.revealURL?.path, directory.path)
    }

    func testRevealURLIgnoresCommandEvidence() {
        XCTAssertNil(item(action: .killProcess(pid: 1, name: "Foo"), evidence: "ps -Ao pid,user,rss,comm").revealURL)
        XCTAssertNil(item(action: .none, evidence: "memory_pressure").revealURL)
    }

    func testRevealURLUsesAPathForReadOnlyItems() {
        let item = item(action: .none, evidence: "/Users/tester/Library/Application Support/Example")

        XCTAssertEqual(item.revealURL?.path, "/Users/tester/Library/Application Support/Example")
    }

    func testActionReportOnlyCountsReclaimedBytesOnSuccess() {
        let success = ActionReport(item: item(action: .killProcess(pid: 1, name: "Foo"), impactBytes: 1_000), success: true, message: "")
        let failure = ActionReport(item: item(action: .killProcess(pid: 1, name: "Foo"), impactBytes: 1_000), success: false, message: "")
        let noBytes = ActionReport(item: item(action: .none), success: true, message: "")

        XCTAssertEqual(success.reclaimedBytes, 1_000)
        XCTAssertEqual(failure.reclaimedBytes, 0)
        XCTAssertEqual(noBytes.reclaimedBytes, 0)
    }

    func testPerformNoActionFailsGracefully() async {
        let report = await ActionExecutor.perform(item(action: .none))

        XCTAssertFalse(report.success)
        XCTAssertEqual(report.reclaimedBytes, 0)
    }

    func testProcessNameMatchesTheCurrentCommand() {
        XCTAssertTrue(ActionExecutor.processStillMatches(
            command: "/Applications/Example.app/Contents/MacOS/Example",
            name: "Example"
        ))
        // Group rows store the bundle name, not the executable name.
        XCTAssertTrue(ActionExecutor.processStillMatches(
            command: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome Helper (GPU)",
            name: "Google Chrome.app"
        ))
        XCTAssertTrue(ActionExecutor.processStillMatches(command: "/bin/sleep", name: "SLEEP"))
        XCTAssertFalse(ActionExecutor.processStillMatches(command: "/bin/sleep", name: "Finder"))
        XCTAssertFalse(ActionExecutor.processStillMatches(command: "", name: "Finder"))
        XCTAssertFalse(ActionExecutor.processStillMatches(command: "/bin/sleep", name: ""))
    }

    func testKillProcessVerifiesThePidStillBelongsToTheProcess() async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["30"]
        try process.run()
        addTeardownBlock {
            if process.isRunning {
                process.terminate()
            }
        }

        // Give `ps` a moment to see the new process.
        try await Task.sleep(nanoseconds: 200_000_000)

        let report = await ActionExecutor.perform(
            item(action: .killProcess(pid: process.processIdentifier, name: "sleep"))
        )

        XCTAssertTrue(report.success, report.message)
    }

    func testKillProcessRefusesWhenThePidBelongsToAnotherProcess() async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["30"]
        try process.run()
        addTeardownBlock {
            if process.isRunning {
                process.terminate()
            }
        }

        try await Task.sleep(nanoseconds: 200_000_000)

        let report = await ActionExecutor.perform(
            item(action: .killProcess(pid: process.processIdentifier, name: "Finder"))
        )

        XCTAssertFalse(report.success)
        XCTAssertTrue(report.message.contains("different process"))
        XCTAssertTrue(process.isRunning)
    }

    // MARK: - Helpers

    private func item(
        action: ItemAction,
        risk: Risk = .safe,
        evidence: String = "/tmp/example",
        impactBytes: Int64? = nil
    ) -> ScanItem {
        ScanItem(
            category: .startup,
            title: "Example",
            detail: "Detail",
            impactLabel: "1 MB",
            impactBytes: impactBytes,
            risk: risk,
            action: action,
            evidence: evidence
        )
    }

    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("SiftBarTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: url)
        }
        return url
    }
}
