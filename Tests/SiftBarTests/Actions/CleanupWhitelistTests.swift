import Foundation
import XCTest
@testable import SiftBar

final class CleanupWhitelistTests: XCTestCase {
    func testAllowsEveryKnownCacheTarget() {
        let home = "/Users/tester"

        for target in CacheCollector.targets(home: home) {
            XCTAssertTrue(
                CleanupWhitelist.allows(target.path, home: home),
                "\(target.path) should be whitelisted"
            )
        }
    }

    func testAllowsTheRootAndItsDescendants() {
        let roots = ["/tmp/siftbar-whitelist/root"]

        XCTAssertTrue(CleanupWhitelist.allows("/tmp/siftbar-whitelist/root", roots: roots))
        XCTAssertTrue(CleanupWhitelist.allows("/tmp/siftbar-whitelist/root/cache", roots: roots))
    }

    func testRejectsPathsOutsideTheRoots() {
        let roots = ["/tmp/siftbar-whitelist/root"]

        XCTAssertFalse(CleanupWhitelist.allows("/tmp/siftbar-whitelist/other", roots: roots))
        XCTAssertFalse(CleanupWhitelist.allows("/tmp", roots: roots))
        XCTAssertFalse(CleanupWhitelist.allows("/", roots: roots))
        XCTAssertFalse(CleanupWhitelist.allows("/System/Library", roots: roots))
    }

    func testRejectsSiblingsSharingTheRootPrefix() {
        let roots = ["/tmp/siftbar-whitelist/root"]

        XCTAssertFalse(CleanupWhitelist.allows("/tmp/siftbar-whitelist/root-evil", roots: roots))
    }

    func testRejectsPathTraversal() {
        let roots = ["/tmp/siftbar-whitelist/root"]

        XCTAssertFalse(CleanupWhitelist.allows("/tmp/siftbar-whitelist/root/../other", roots: roots))
        XCTAssertFalse(CleanupWhitelist.allows("/tmp/siftbar-whitelist/root/../../etc/passwd", roots: roots))
    }

    func testRejectsRelativeAndEmptyPaths() {
        let roots = ["/tmp/siftbar-whitelist/root"]

        XCTAssertFalse(CleanupWhitelist.allows("", roots: roots))
        XCTAssertFalse(CleanupWhitelist.allows("tmp/root", roots: roots))
        XCTAssertFalse(CleanupWhitelist.allows("~/Library/Caches", roots: roots))
    }

    func testRejectsSymlinksThatEscapeTheRoot() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("SiftBarTests-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("root", isDirectory: true)
        let outside = base.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("secret".utf8).write(to: outside.appendingPathComponent("file.txt"))
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("escape"),
            withDestinationURL: outside
        )

        addTeardownBlock {
            try? FileManager.default.removeItem(at: base)
        }

        XCTAssertFalse(CleanupWhitelist.allows(
            root.appendingPathComponent("escape/file.txt").path,
            roots: [root.path]
        ))
    }

    // MARK: - Final Trash gate (TOCTOU hardening)

    func testSafeToTrashAcceptsARealDirectoryInsideTheCachesRoot() throws {
        let home = try makeHome()
        let folder = home
            .appendingPathComponent("Library/Caches/ExampleCache", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        XCTAssertTrue(CleanupWhitelist.isSafeToTrash(folder.path, home: home.path))
    }

    func testSafeToTrashRejectsSymlinksEvenWhenTheyResolveInsideTheRoot() throws {
        let home = try makeHome()
        let caches = home.appendingPathComponent("Library/Caches", isDirectory: true)
        let target = caches.appendingPathComponent("Target", isDirectory: true)
        let link = caches.appendingPathComponent("Link", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        // The resolved path is inside the root, so only the lstat-style check
        // can reject it.
        XCTAssertTrue(CleanupWhitelist.allows(link.path, home: home.path))
        XCTAssertFalse(CleanupWhitelist.isSafeToTrash(link.path, home: home.path))
    }

    func testSafeToTrashRejectsMissingAndOutsidePaths() throws {
        let home = try makeHome()

        XCTAssertFalse(CleanupWhitelist.isSafeToTrash(
            home.appendingPathComponent("Library/Caches/Missing").path,
            home: home.path
        ))
        XCTAssertFalse(CleanupWhitelist.isSafeToTrash("/tmp/outside-siftbar", home: home.path))
    }

    func testSafeLeftoverToTrashRejectsSymlinks() throws {
        let home = try makeHome()
        let support = home.appendingPathComponent("Library/Application Support", isDirectory: true)
        let target = support.appendingPathComponent("Target", isDirectory: true)
        let link = support.appendingPathComponent("Link", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        XCTAssertTrue(CleanupWhitelist.allowsLeftover(link.path, home: home.path))
        XCTAssertFalse(CleanupWhitelist.isSafeLeftoverToTrash(link.path, home: home.path))
        XCTAssertTrue(CleanupWhitelist.isSafeLeftoverToTrash(target.path, home: home.path))
    }

    // MARK: - Leftovers

    func testAllowsTopLevelApplicationSupportFolder() throws {
        let home = try makeHome()
        let folder = home
            .appendingPathComponent("Library/Application Support/LeftoverApp", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        XCTAssertTrue(CleanupWhitelist.allowsLeftover(folder.path, home: home.path))
    }

    func testRejectsNestedApplicationSupportFolder() throws {
        let home = try makeHome()
        let folder = home
            .appendingPathComponent("Library/Application Support/LeftoverApp/nested", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        XCTAssertFalse(CleanupWhitelist.allowsLeftover(folder.path, home: home.path))
    }

    func testRejectsHiddenAndAppleFolders() throws {
        let home = try makeHome()
        let hidden = home.appendingPathComponent("Library/Application Support/.hidden", isDirectory: true)
        let apple = home.appendingPathComponent("Library/Application Support/com.apple.foo", isDirectory: true)
        try FileManager.default.createDirectory(at: hidden, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: apple, withIntermediateDirectories: true)

        XCTAssertFalse(CleanupWhitelist.allowsLeftover(hidden.path, home: home.path))
        XCTAssertFalse(CleanupWhitelist.allowsLeftover(apple.path, home: home.path))
    }

    func testRejectsPathsOutsideApplicationSupport() throws {
        let home = try makeHome()
        let outside = home.appendingPathComponent("Documents/Important", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)

        XCTAssertFalse(CleanupWhitelist.allowsLeftover(outside.path, home: home.path))
        XCTAssertFalse(CleanupWhitelist.allowsLeftover("/Library/Application Support/Foo", home: home.path))
    }

    // MARK: - App Uninstaller Components

    func testAllowsValidUninstallComponentsForAllKinds() throws {
        let home = try makeHome()
        let siftBarBundle = "/Applications/SiftBar.app"

        XCTAssertTrue(CleanupWhitelist.allowsUninstallComponent(
            "/Applications/Example.app",
            kind: .appBundle,
            home: home.path,
            currentBundlePath: siftBarBundle
        ))
        XCTAssertTrue(CleanupWhitelist.allowsUninstallComponent(
            home.appendingPathComponent("Applications/UserApp.app").path,
            kind: .appBundle,
            home: home.path,
            currentBundlePath: siftBarBundle
        ))
        XCTAssertTrue(CleanupWhitelist.allowsUninstallComponent(
            home.appendingPathComponent("Library/Application Support/Example").path,
            kind: .appSupport,
            home: home.path,
            currentBundlePath: siftBarBundle
        ))
        XCTAssertTrue(CleanupWhitelist.allowsUninstallComponent(
            home.appendingPathComponent("Library/Caches/com.example.app").path,
            kind: .cache,
            home: home.path,
            currentBundlePath: siftBarBundle
        ))
        XCTAssertTrue(CleanupWhitelist.allowsUninstallComponent(
            home.appendingPathComponent("Library/Preferences/com.example.app.plist").path,
            kind: .preferences,
            home: home.path,
            currentBundlePath: siftBarBundle
        ))
        XCTAssertTrue(CleanupWhitelist.allowsUninstallComponent(
            home.appendingPathComponent("Library/Saved Application State/com.example.app.savedState").path,
            kind: .savedState,
            home: home.path,
            currentBundlePath: siftBarBundle
        ))
        XCTAssertTrue(CleanupWhitelist.allowsUninstallComponent(
            home.appendingPathComponent("Library/Logs/Example").path,
            kind: .logs,
            home: home.path,
            currentBundlePath: siftBarBundle
        ))
        XCTAssertTrue(CleanupWhitelist.allowsUninstallComponent(
            home.appendingPathComponent("Library/WebKit/com.example.app").path,
            kind: .webkit,
            home: home.path,
            currentBundlePath: siftBarBundle
        ))
        XCTAssertTrue(CleanupWhitelist.allowsUninstallComponent(
            home.appendingPathComponent("Library/HTTPStorages/com.example.app").path,
            kind: .httpStorages,
            home: home.path,
            currentBundlePath: siftBarBundle
        ))
        XCTAssertTrue(CleanupWhitelist.allowsUninstallComponent(
            home.appendingPathComponent("Library/Containers/com.example.app").path,
            kind: .container,
            home: home.path,
            currentBundlePath: siftBarBundle
        ))
        XCTAssertTrue(CleanupWhitelist.allowsUninstallComponent(
            home.appendingPathComponent("Library/LaunchAgents/com.example.app.plist").path,
            kind: .launchAgent,
            home: home.path,
            currentBundlePath: siftBarBundle
        ))
    }

    func testUninstallWhitelistRejectsSystemAppleHiddenTraversalNestedAndSelf() throws {
        let home = try makeHome()
        let siftBarBundle = home.appendingPathComponent("Applications/SiftBar.app").path

        // SiftBar itself
        XCTAssertFalse(CleanupWhitelist.allowsUninstallComponent(
            siftBarBundle,
            kind: .appBundle,
            home: home.path,
            currentBundlePath: siftBarBundle
        ))

        // System apps and com.apple.*
        XCTAssertFalse(CleanupWhitelist.allowsUninstallComponent(
            "/System/Applications/Notes.app",
            kind: .appBundle,
            home: home.path,
            currentBundlePath: siftBarBundle
        ))
        XCTAssertFalse(CleanupWhitelist.allowsUninstallComponent(
            "/Applications/com.apple.Example.app",
            kind: .appBundle,
            home: home.path,
            currentBundlePath: siftBarBundle
        ))
        XCTAssertFalse(CleanupWhitelist.allowsUninstallComponent(
            home.appendingPathComponent("Library/Preferences/com.apple.finder.plist").path,
            kind: .preferences,
            home: home.path,
            currentBundlePath: siftBarBundle
        ))
        XCTAssertFalse(CleanupWhitelist.allowsUninstallComponent(
            home.appendingPathComponent("Library/LaunchAgents/com.apple.agent.plist").path,
            kind: .launchAgent,
            home: home.path,
            currentBundlePath: siftBarBundle
        ))
        XCTAssertFalse(CleanupWhitelist.allowsUninstallComponent(
            home.appendingPathComponent("Library/Application Support/Safari").path,
            kind: .appSupport,
            home: home.path,
            currentBundlePath: siftBarBundle
        ))
        XCTAssertFalse(CleanupWhitelist.allowsUninstallComponent(
            home.appendingPathComponent("Library/Containers/com.apple.Photos").path,
            kind: .container,
            home: home.path,
            currentBundlePath: siftBarBundle
        ))

        // Hidden, nested, wrong suffix, traversal, outside root
        XCTAssertFalse(CleanupWhitelist.allowsUninstallComponent(
            home.appendingPathComponent("Library/Caches/.hidden").path,
            kind: .cache,
            home: home.path,
            currentBundlePath: siftBarBundle
        ))
        XCTAssertFalse(CleanupWhitelist.allowsUninstallComponent(
            home.appendingPathComponent("Library/Caches/Example/Nested").path,
            kind: .cache,
            home: home.path,
            currentBundlePath: siftBarBundle
        ))
        XCTAssertFalse(CleanupWhitelist.allowsUninstallComponent(
            "/Applications/NotAnApp",
            kind: .appBundle,
            home: home.path,
            currentBundlePath: siftBarBundle
        ))
        XCTAssertFalse(CleanupWhitelist.allowsUninstallComponent(
            home.appendingPathComponent("Library/Preferences/com.example.app.txt").path,
            kind: .preferences,
            home: home.path,
            currentBundlePath: siftBarBundle
        ))
        XCTAssertFalse(CleanupWhitelist.allowsUninstallComponent(
            home.appendingPathComponent("Library/Saved Application State/com.example.app").path,
            kind: .savedState,
            home: home.path,
            currentBundlePath: siftBarBundle
        ))
        XCTAssertFalse(CleanupWhitelist.allowsUninstallComponent(
            home.appendingPathComponent("Library/LaunchAgents/com.example.app.sh").path,
            kind: .launchAgent,
            home: home.path,
            currentBundlePath: siftBarBundle
        ))
        XCTAssertFalse(CleanupWhitelist.allowsUninstallComponent(
            home.appendingPathComponent("Library/Caches/Foo/../Bar").path,
            kind: .cache,
            home: home.path,
            currentBundlePath: siftBarBundle
        ))
        XCTAssertFalse(CleanupWhitelist.allowsUninstallComponent(
            home.appendingPathComponent("Documents/Important.app").path,
            kind: .appBundle,
            home: home.path,
            currentBundlePath: siftBarBundle
        ))
    }

    func testSafeUninstallComponentToTrashRejectsSymlinks() throws {
        let home = try makeHome()
        let caches = home.appendingPathComponent("Library/Caches", isDirectory: true)
        let target = caches.appendingPathComponent("com.example.real", isDirectory: true)
        let link = caches.appendingPathComponent("com.example.link", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        XCTAssertTrue(CleanupWhitelist.allowsUninstallComponent(
            link.path,
            kind: .cache,
            home: home.path
        ))
        XCTAssertFalse(CleanupWhitelist.isSafeUninstallComponentToTrash(
            link.path,
            kind: .cache,
            home: home.path
        ))
        XCTAssertTrue(CleanupWhitelist.isSafeUninstallComponentToTrash(
            target.path,
            kind: .cache,
            home: home.path
        ))
    }

    private func makeHome() throws -> URL {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("SiftBarTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: home)
        }
        return home
    }
}
