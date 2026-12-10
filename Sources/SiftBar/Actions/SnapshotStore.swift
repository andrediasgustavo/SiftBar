import Foundation

/// Persists the most recent scan summary so subsequent scans can surface
/// notable disk and startup changes. Best-effort: failed writes never block scanning.
struct SnapshotStore: Sendable {
    let fileURL: URL

    init(fileURL: URL = SnapshotStore.defaultURL) {
        self.fileURL = fileURL
    }

    static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/SiftBar/last-snapshot.json")
    }

    func load() -> ScanSnapshotSummary? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(ScanSnapshotSummary.self, from: data)
    }

    func save(_ snapshot: ScanSnapshotSummary) {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )

            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(snapshot).write(to: fileURL, options: .atomic)

            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: fileURL.path
            )
        } catch {
            // Best-effort: never block a scan because the snapshot could not be saved.
        }
    }
}
