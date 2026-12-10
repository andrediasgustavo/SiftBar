import Foundation
import XCTest
@testable import SiftBar

final class StartupCollectorTests: XCTestCase {
    func testParsesFailingThirdPartyLaunchItems() {
        let output = """
        PID	Status	Label
        -	0	com.apple.healthy
        123	-	com.example.loaded
        456	1	com.example.failing
        789	-9	com.example.killed
        """

        let items = StartupCollector.parseFailingItems(output)

        XCTAssertEqual(items.map(\.title), [
            "Failing launch item: com.example.failing",
            "Failing launch item: com.example.killed"
        ])
        XCTAssertTrue(items.allSatisfy { $0.risk == .caution })
        XCTAssertTrue(items.allSatisfy { $0.category == .startup })
        XCTAssertEqual(items.first?.impactLabel, "exit 1")
    }

    func testSkipsAppleAgentsAndHeader() {
        let output = """
        PID	Status	Label
        1	-9	com.apple.cloudphotod
        2	-	com.apple.homed
        """

        XCTAssertTrue(StartupCollector.parseFailingItems(output).isEmpty)
    }

    func testSkipsZeroAndDashStatuses() {
        let output = """
        PID	Status	Label
        1	0	com.example.ok
        2	-	com.example.ondemand
        """

        XCTAssertTrue(StartupCollector.parseFailingItems(output).isEmpty)
    }

    func testSkipsMalformedLaunchctlLines() {
        let output = """
        PID	Status	Label
        too	few
        3	1	com.example.valid
        """

        let items = StartupCollector.parseFailingItems(output)

        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].title, "Failing launch item: com.example.valid")
    }

    func testRespectsFailingItemLimit() {
        var output = "PID\tStatus\tLabel\n"
        for index in 0..<20 {
            output += "\(index)\t1\tcom.example.fail\(index)\n"
        }

        let items = StartupCollector.parseFailingItems(output)

        XCTAssertEqual(items.count, StartupCollector.failingLimit)
    }

    func testLaunchItemsIgnoreAppleAndHiddenAndNonPlistFiles() throws {
        let directory = try makeTemporaryDirectory()
        try writeFile(named: "com.example.agent.plist", in: directory)
        try writeFile(named: "com.apple.system.plist", in: directory)
        try writeFile(named: "notes.txt", in: directory)

        let items = StartupCollector.launchItems(in: [directory.path])

        XCTAssertEqual(items.map(\.title), ["Launch item: com.example.agent"])
        XCTAssertEqual(items[0].evidence, directory.path)
        XCTAssertEqual(items[0].impactLabel, "launch agent")
        XCTAssertEqual(items[0].risk, .safe)
    }

    func testLaunchItemsDeduplicateLabelsAcrossDirectories() throws {
        let first = try makeTemporaryDirectory()
        let second = try makeTemporaryDirectory()
        try writeFile(named: "com.example.duplicate.plist", in: first)
        try writeFile(named: "com.example.duplicate.plist", in: second)
        try writeFile(named: "com.example.second.plist", in: second)

        let items = StartupCollector.launchItems(in: [first.path, second.path])

        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(Set(items.map(\.title)).count, 2)
    }

    func testLaunchItemsRespectTheLimit() throws {
        let directory = try makeTemporaryDirectory()
        for index in 0..<5 {
            try writeFile(named: "com.example.agent\(index).plist", in: directory)
        }

        let items = StartupCollector.launchItems(in: [directory.path], limit: 2)

        XCTAssertEqual(items.count, 2)
    }

    func testLaunchItemsHandleMissingDirectories() {
        let items = StartupCollector.launchItems(in: ["/definitely/not/a/real/directory"])

        XCTAssertTrue(items.isEmpty)
    }

    func testSystemWideLaunchItemsAreCaution() {
        XCTAssertEqual(StartupCollector.risk(forDirectory: "/Library/LaunchAgents"), .caution)
        XCTAssertEqual(StartupCollector.risk(forDirectory: "/Library/LaunchDaemons"), .caution)
    }

    func testLaunchDaemonsAreLabelledAsDaemons() {
        XCTAssertEqual(StartupCollector.kind(forDirectory: "/Library/LaunchDaemons"), "launch daemon")
        XCTAssertEqual(StartupCollector.kind(forDirectory: "/Library/LaunchAgents"), "launch agent")
        XCTAssertEqual(
            StartupCollector.kind(forDirectory: "/Users/tester/Library/LaunchAgents"),
            "launch agent"
        )
    }

    func testUserLaunchAgentsAreSafe() {
        XCTAssertEqual(
            StartupCollector.risk(forDirectory: "/Users/tester/Library/LaunchAgents"),
            .safe
        )
    }

    func testParseDisabledLabels() {
        let output = """
        disabled services = {
            "com.example.one" => disabled
            "com.example.two" => enabled
            "com.example.three" => disabled
        }
        """

        XCTAssertEqual(
            StartupCollector.parseDisabledLabels(output),
            ["com.example.one", "com.example.three"]
        )
    }

    func testLaunchItemsIncludeDisabledLabelsAsEnableActions() throws {
        let directory = try makeTemporaryDirectory()
        try writeFile(named: "com.example.keep.plist", in: directory)
        try writeFile(named: "com.example.disabled.plist", in: directory)

        let items = StartupCollector.launchItems(
            in: [directory.path],
            disabled: ["com.example.disabled"]
        )

        XCTAssertEqual(items.map(\.title), [
            "Disabled launch item: com.example.disabled",
            "Launch item: com.example.keep"
        ])

        let disabled = items.first { $0.title.hasPrefix("Disabled") }
        XCTAssertEqual(disabled?.action, .enableLaunchItem(label: "com.example.disabled"))
        XCTAssertEqual(disabled?.impactLabel, "disabled")
    }

    func testParseDisabledLabelsIgnoresMalformedLines() {
        let output = """
        disabled services = {
            com.example.no-arrow
            "com.example.enabled" => enabled
            "com.example.disabled" => disabled
        }
        """

        XCTAssertEqual(
            StartupCollector.parseDisabledLabels(output),
            ["com.example.disabled"]
        )
    }

    func testValidPlistWithExistingAppResolvesFriendlyNameBundlePathAndRunAtLoad() throws {
        let root = try makeTemporaryDirectory()
        let launchAgents = root.appendingPathComponent("LaunchAgents", isDirectory: true)
        try FileManager.default.createDirectory(at: launchAgents, withIntermediateDirectories: true)

        let appBundle = root.appendingPathComponent("MyApp.app", isDirectory: true)
        let executable = appBundle.appendingPathComponent("Contents/MacOS/MyApp")
        try FileManager.default.createDirectory(
            at: executable.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data("#!/bin/sh\n".utf8).write(to: executable)

        try writePlist(
            [
                "Label": "com.example.myapp.helper",
                "ProgramArguments": [executable.path, "--login"],
                "RunAtLoad": true
            ],
            named: "com.example.myapp.helper.plist",
            in: launchAgents
        )

        let items = StartupCollector.launchItems(in: [launchAgents.path])

        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].title, "MyApp (com.example.myapp.helper)")
        XCTAssertEqual(items[0].appBundlePath, appBundle.path)
        XCTAssertTrue(items[0].detail.contains("Starts at login"))
        XCTAssertEqual(items[0].impactLabel, "launch agent")
        XCTAssertEqual(items[0].risk, .safe)
    }

    func testValidPlistWithMissingExecutableInUserLaunchAgentsIsFlaggedAsOrphan() throws {
        let launchAgents = try makeTemporaryDirectory()
        let missingExecutable = "/Applications/DeletedApp.app/Contents/MacOS/DeletedApp"

        try writePlist(
            [
                "Label": "com.example.deleted",
                "Program": missingExecutable,
                "RunAtLoad": true
            ],
            named: "com.example.deleted.plist",
            in: launchAgents
        )

        let items = StartupCollector.launchItems(in: [launchAgents.path])

        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].title, "Orphaned launch item: DeletedApp")
        XCTAssertEqual(items[0].impactLabel, "missing app")
        XCTAssertEqual(items[0].risk, .caution)
        XCTAssertTrue(items[0].detail.contains(missingExecutable))
        XCTAssertEqual(items[0].action, .disableLaunchItem(label: "com.example.deleted"))
        XCTAssertFalse(items[0].requiresAdmin)
    }

    func testSystemLibraryLaunchDaemonWithMissingExecutableIsNotFlaggedAsActionableOrphan() throws {
        let daemonPlistPath = "/Library/LaunchDaemons/com.example.sysdaemon.plist"
        let plistData = try PropertyListSerialization.data(
            fromPropertyList: [
                "Label": "com.example.sysdaemon",
                "Program": "/Applications/MissingDaemonApp.app/Contents/MacOS/MissingDaemonApp",
                "KeepAlive": true
            ],
            format: .xml,
            options: 0
        )
        let mockFM = MockStartupFileManager(
            directories: ["/Library/LaunchDaemons": ["com.example.sysdaemon.plist"]],
            files: [daemonPlistPath: plistData]
        )

        let items = StartupCollector.launchItems(
            in: ["/Library/LaunchDaemons"],
            fileManager: mockFM
        )

        XCTAssertEqual(items.count, 1)
        XCTAssertFalse(items[0].title.hasPrefix("Orphaned launch item:"))
        XCTAssertEqual(items[0].title, "MissingDaemonApp (com.example.sysdaemon)")
        XCTAssertEqual(items[0].impactLabel, "launch daemon")
        XCTAssertEqual(items[0].risk, .caution)
        XCTAssertTrue(items[0].requiresAdmin)
        XCTAssertFalse(items[0].canBeChanged)
    }

    func testFriendlyNameResolvesFromAppInventoryAssociatedBundleID() throws {
        let launchAgents = try makeTemporaryDirectory()
        let helper = launchAgents.appendingPathComponent("helper-bin")
        try Data("bin".utf8).write(to: helper)

        try writePlist(
            [
                "Label": "com.example.background.agent",
                "Program": helper.path,
                "AssociatedBundleIdentifiers": ["com.example.FancyApp"],
                "KeepAlive": true
            ],
            named: "com.example.background.agent.plist",
            in: launchAgents
        )

        let inventory = AppInventory(
            apps: [
                AppInventory.App(
                    name: "Fancy App",
                    bundleID: "com.example.FancyApp",
                    path: "/Applications/Fancy App.app",
                    source: .applications
                )
            ],
            receipts: [],
            caskTokens: [],
            isIncomplete: false
        )

        let items = StartupCollector.launchItems(
            in: [launchAgents.path],
            inventory: inventory
        )

        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].title, "Fancy App (com.example.background.agent)")
        XCTAssertEqual(items[0].appBundlePath, "/Applications/Fancy App.app")
        XCTAssertTrue(items[0].detail.contains("Kept running in background"))
    }

    // MARK: - Helpers

    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("SiftBarTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: url)
        }
        return url
    }

    private func writeFile(named name: String, in directory: URL) throws {
        try Data("test".utf8).write(to: directory.appendingPathComponent(name))
    }

    private func writePlist(_ contents: [String: Any], named name: String, in directory: URL) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: contents, format: .xml, options: 0)
        try data.write(to: directory.appendingPathComponent(name))
    }
}

private final class MockStartupFileManager: FileManager {
    private let directories: [String: [String]]
    private let files: [String: Data]

    init(directories: [String: [String]], files: [String: Data]) {
        self.directories = directories
        self.files = files
        super.init()
    }

    override func contentsOfDirectory(atPath path: String) throws -> [String] {
        if let entries = directories[path] {
            return entries
        }
        throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoSuchFileError)
    }

    override func contents(atPath path: String) -> Data? {
        files[path]
    }

    override func fileExists(atPath path: String) -> Bool {
        files[path] != nil || directories[path] != nil
    }
}
