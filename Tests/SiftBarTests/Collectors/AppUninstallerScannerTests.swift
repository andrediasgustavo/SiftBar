import Foundation
import XCTest
@testable import SiftBar

final class AppUninstallerScannerTests: XCTestCase {
    func testDiscoverComponentPathsFindsAllAllowedKindsAndExcludesAppleAndMedia() throws {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("SiftBarTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: home)
        }

        let fm = FileManager.default
        let appsDir = home.appendingPathComponent("Applications", isDirectory: true)
        let appBundle = appsDir.appendingPathComponent("PixelCraft.app", isDirectory: true)
        let bundleID = "com.pixelcraft.studio"

        let expectedDirs: [(String, UninstallComponentKind)] = [
            ("Library/Application Support/com.pixelcraft.studio", .appSupport),
            ("Library/Application Support/PixelCraft", .appSupport),
            ("Library/Caches/com.pixelcraft.studio", .cache),
            ("Library/Caches/PixelCraft", .cache),
            ("Library/Saved Application State/com.pixelcraft.studio.savedState", .savedState),
            ("Library/Logs/PixelCraft", .logs),
            ("Library/WebKit/com.pixelcraft.studio", .webkit),
            ("Library/HTTPStorages/com.pixelcraft.studio", .httpStorages),
            ("Library/Containers/com.pixelcraft.studio", .container)
        ]

        try fm.createDirectory(at: appBundle, withIntermediateDirectories: true)
        for (relative, _) in expectedDirs {
            try fm.createDirectory(
                at: home.appendingPathComponent(relative, isDirectory: true),
                withIntermediateDirectories: true
            )
        }

        let prefsDir = home.appendingPathComponent("Library/Preferences", isDirectory: true)
        let agentsDir = home.appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        try fm.createDirectory(at: prefsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: agentsDir, withIntermediateDirectories: true)

        let prefsPlist = prefsDir.appendingPathComponent("\(bundleID).plist")
        let agentPlist = agentsDir.appendingPathComponent("\(bundleID).helper.plist")
        let applePrefs = prefsDir.appendingPathComponent("com.apple.Safari.plist")
        try Data("plist".utf8).write(to: prefsPlist)
        try Data("agent".utf8).write(to: agentPlist)
        try Data("apple".utf8).write(to: applePrefs)

        // Sensitive media container and system-owned folder must never be included.
        try fm.createDirectory(
            at: home.appendingPathComponent("Library/Containers/com.apple.Music", isDirectory: true),
            withIntermediateDirectories: true
        )
        try fm.createDirectory(
            at: home.appendingPathComponent("Library/Application Support/Safari", isDirectory: true),
            withIntermediateDirectories: true
        )

        let app = InstalledApp(
            name: "PixelCraft",
            bundleID: bundleID,
            version: "1.0",
            path: appBundle.path,
            appBytes: 1_024,
            isWritable: true,
            isRunning: false
        )

        let discovered = AppUninstallerScanner.discoverComponentPaths(for: app, home: home.path)
        let paths = Set(discovered.map(\.path))
        let kinds = Set(discovered.map(\.kind))

        XCTAssertTrue(paths.contains(appBundle.path))
        XCTAssertTrue(paths.contains(prefsPlist.path))
        XCTAssertTrue(paths.contains(agentPlist.path))
        for (relative, _) in expectedDirs {
            XCTAssertTrue(paths.contains(home.appendingPathComponent(relative).path), "Missing \(relative)")
        }

        XCTAssertFalse(paths.contains(applePrefs.path))
        XCTAssertFalse(paths.contains(home.appendingPathComponent("Library/Containers/com.apple.Music").path))
        XCTAssertFalse(paths.contains(home.appendingPathComponent("Library/Application Support/Safari").path))
        XCTAssertEqual(kinds.count, UninstallComponentKind.allCases.count)
    }

    func testListInstalledAppsExcludesAppleSystemAndSelfBundle() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("SiftBarTests-\(UUID().uuidString)", isDirectory: true)
        let appsDir = base.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: appsDir, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: base)
        }

        let thirdPartyApp = try makeAppBundle(
            at: appsDir.appendingPathComponent("ThirdParty.app"),
            bundleID: "com.example.thirdparty",
            version: "2.1.0"
        )
        let appleApp = try makeAppBundle(
            at: appsDir.appendingPathComponent("AppleHelper.app"),
            bundleID: "com.apple.AppleHelper",
            version: "1.0"
        )
        let siftBarApp = try makeAppBundle(
            at: appsDir.appendingPathComponent("SiftBar.app"),
            bundleID: "com.siftbar.app",
            version: "1.0"
        )

        let apps = await AppUninstallerScanner.listInstalledApps(
            directories: [appsDir.path, "/System/Applications"],
            runningBundleIDs: ["com.example.thirdparty"],
            currentBundlePath: siftBarApp.path
        )

        XCTAssertEqual(apps.count, 1)
        XCTAssertEqual(apps[0].name, "ThirdParty")
        XCTAssertEqual(apps[0].bundleID, "com.example.thirdparty")
        XCTAssertEqual(apps[0].version, "2.1.0")
        XCTAssertEqual(apps[0].path, thirdPartyApp.path)
        XCTAssertTrue(apps[0].isRunning)
        XCTAssertFalse(apps.contains { $0.path == appleApp.path })
        XCTAssertFalse(apps.contains { $0.path == siftBarApp.path })
    }

    func testFootprintComponentAsScanItemProducesValidTrashAppComponent() {
        let component = AppFootprintComponent(
            path: "/Applications/Example.app",
            kind: .appBundle,
            bytes: 4_096,
            isWritable: true
        )

        let item = component.asScanItem(appName: "Example")

        XCTAssertEqual(item.category, .leftovers)
        XCTAssertEqual(item.title, "Example — App Bundle")
        XCTAssertEqual(
            item.action,
            .trashAppComponent(path: "/Applications/Example.app", kind: .appBundle, bytes: 4_096)
        )
        XCTAssertEqual(item.appBundlePath, "/Applications/Example.app")
        XCTAssertEqual(item.revealPath, "/Applications/Example.app")
        XCTAssertEqual(item.reclaimDomain, .disk)
    }

    func testScanFootprintMeasuresAndSortsAppBundleFirstThenLargestFirst() async throws {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("SiftBarTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: home)
        }

        let appsDir = home.appendingPathComponent("Applications", isDirectory: true)
        let appBundle = appsDir.appendingPathComponent("MeasureApp.app", isDirectory: true)
        let supportDir = home.appendingPathComponent("Library/Application Support/MeasureApp", isDirectory: true)
        let cacheDir = home.appendingPathComponent("Library/Caches/com.example.measure", isDirectory: true)

        try FileManager.default.createDirectory(at: appBundle, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)

        try Data(repeating: 0x01, count: 20_000).write(to: supportDir.appendingPathComponent("small.bin"))
        try Data(repeating: 0x02, count: 200_000).write(to: cacheDir.appendingPathComponent("big.bin"))

        let app = InstalledApp(
            name: "MeasureApp",
            bundleID: "com.example.measure",
            version: "1.0",
            path: appBundle.path,
            appBytes: 1_024,
            isWritable: true,
            isRunning: false
        )

        let footprint = await AppUninstallerScanner.scanFootprint(for: app, home: home.path)

        XCTAssertEqual(footprint.map(\.kind), [.appBundle, .cache, .appSupport])
        XCTAssertEqual(footprint[0].bytes, 1_024)
        XCTAssertGreaterThan(footprint[1].bytes, footprint[2].bytes)
    }

    private func makeAppBundle(at url: URL, bundleID: String, version: String) throws -> URL {
        let contents = url.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleIdentifier": bundleID,
            "CFBundleShortVersionString": version
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
        return url
    }
}
