import Foundation
import XCTest
@testable import SiftBar

final class SnapshotStoreTests: XCTestCase {
    func testMissingFileReturnsNil() throws {
        let store = try makeStore()
        XCTAssertNil(store.load())
    }

    func testCorruptedFileReturnsNil() throws {
        let store = try makeStore()
        try Data("not valid json".utf8).write(to: store.fileURL)

        XCTAssertNil(store.load())
    }

    func testSaveAndLoadRoundTrip() throws {
        let store = try makeStore()
        let caches: [String: Int64] = [
            "Xcode DerivedData": Int64(4_500_000_000),
            "Homebrew cache": Int64(320_000_000)
        ]
        let snapshot = ScanSnapshotSummary(
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
            diskUsedBytes: Int64(250_000_000_000),
            diskFreeBytes: Int64(250_000_000_000),
            reclaimableBytes: Int64(4_820_000_000),
            cacheSizesByTitle: caches,
            startupLabels: ["com.example.helper", "com.example.updater"]
        )

        store.save(snapshot)

        let loaded = try XCTUnwrap(store.load())
        XCTAssertEqual(loaded, snapshot)
    }

    func testSnapshotFileHasPrivatePosixPermissions() throws {
        let store = try makeStore()
        let snapshot = ScanSnapshotSummary(
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
            diskUsedBytes: Int64(100_000_000_000),
            diskFreeBytes: Int64(400_000_000_000),
            reclaimableBytes: Int64(500_000_000),
            cacheSizesByTitle: [:],
            startupLabels: []
        )

        store.save(snapshot)

        let attributes = try FileManager.default.attributesOfItem(atPath: store.fileURL.path)
        let permissions = try XCTUnwrap(attributes[.posixPermissions] as? NSNumber)

        XCTAssertEqual(permissions.intValue & 0o777, 0o600)
    }

    // MARK: - Helpers

    private func makeStore() throws -> SnapshotStore {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SiftBarSnapshotStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        addTeardownBlock {
            try? FileManager.default.removeItem(at: directory)
        }

        return SnapshotStore(fileURL: directory.appendingPathComponent("last-snapshot.json"))
    }
}
