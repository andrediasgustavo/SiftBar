import Foundation
import XCTest
@testable import SiftBar

final class IgnoreStoreTests: XCTestCase {
    func testAddAndReloadFromTempFile() throws {
        let url = try makeTempFileURL()
        let writer = IgnoreStore(fileURL: url)

        let older = IgnoredItem(
            key: "cache:/tmp/a",
            title: "Cache A",
            category: "caches",
            ignoredAt: Date(timeIntervalSince1970: 1_000)
        )
        let newer = IgnoredItem(
            key: "cache:/tmp/b",
            title: "Cache B",
            category: "caches",
            ignoredAt: Date(timeIntervalSince1970: 2_000)
        )

        writer.add(older)
        let afterSecond = writer.add(newer)

        XCTAssertEqual(afterSecond, [newer, older])

        let reader = IgnoreStore(fileURL: url)
        XCTAssertEqual(reader.load(), [newer, older])
    }

    func testAddDeduplicatesByKeyReplacingOlderEntry() throws {
        let store = try makeStore()

        let original = IgnoredItem(
            key: "startup:com.example.agent",
            title: "Example Agent",
            category: "startup",
            ignoredAt: Date(timeIntervalSince1970: 1_000)
        )
        let other = IgnoredItem(
            key: "cache:/tmp/other",
            title: "Other Cache",
            category: "caches",
            ignoredAt: Date(timeIntervalSince1970: 1_500)
        )
        let replacement = IgnoredItem(
            key: "startup:com.example.agent",
            title: "Example Agent (updated)",
            category: "startup",
            ignoredAt: Date(timeIntervalSince1970: 3_000)
        )

        store.add(original)
        store.add(other)
        let updated = store.add(replacement)

        XCTAssertEqual(updated, [replacement, other])
        XCTAssertEqual(store.load(), [replacement, other])
    }

    func testRemoveDeletesMatchingKeyOnly() throws {
        let store = try makeStore()

        let first = IgnoredItem(
            key: "k1",
            title: "First",
            category: "caches",
            ignoredAt: Date(timeIntervalSince1970: 1_000)
        )
        let second = IgnoredItem(
            key: "k2",
            title: "Second",
            category: "leftovers",
            ignoredAt: Date(timeIntervalSince1970: 2_000)
        )

        store.add(first)
        store.add(second)

        let remaining = store.remove(key: "k1")

        XCTAssertEqual(remaining, [second])
        XCTAssertEqual(store.load(), [second])
    }

    func testClearEmptiesStoredItems() throws {
        let store = try makeStore()
        store.add(IgnoredItem(
            key: "k1",
            title: "First",
            category: "caches",
            ignoredAt: Date(timeIntervalSince1970: 1_000)
        ))

        store.clear()

        XCTAssertTrue(store.load().isEmpty)
    }

    func testCorruptedFileReturnsEmpty() throws {
        let store = try makeStore()
        try Data("not json".utf8).write(to: store.fileURL)

        XCTAssertTrue(store.load().isEmpty)
    }

    func testIgnoredFileHasPrivatePosixPermissions() throws {
        let store = try makeStore()
        store.add(IgnoredItem(
            key: "k1",
            title: "First",
            category: "caches",
            ignoredAt: Date(timeIntervalSince1970: 1_000)
        ))

        let attributes = try FileManager.default.attributesOfItem(atPath: store.fileURL.path)
        let permissions = try XCTUnwrap(attributes[.posixPermissions] as? NSNumber)

        XCTAssertEqual(permissions.intValue & 0o777, 0o600)
    }

    // MARK: - Helpers

    private func makeStore() throws -> IgnoreStore {
        IgnoreStore(fileURL: try makeTempFileURL())
    }

    private func makeTempFileURL() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SiftBarIgnoreStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        addTeardownBlock {
            try? FileManager.default.removeItem(at: directory)
        }

        return directory.appendingPathComponent("ignored.json")
    }
}
