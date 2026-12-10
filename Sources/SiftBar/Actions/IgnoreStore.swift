import Foundation

struct IgnoredItem: Codable, Identifiable, Equatable, Sendable {
    let key: String
    let title: String
    let category: String
    let ignoredAt: Date

    var id: String { key }

    init(key: String, title: String, category: String, ignoredAt: Date = Date()) {
        self.key = key
        self.title = title
        self.category = category
        self.ignoredAt = ignoredAt
    }
}

/// Persists items the user chose to ignore across scans. Best-effort: failed
/// disk writes never block or fail UI actions.
struct IgnoreStore: Sendable {
    let fileURL: URL

    init(fileURL: URL = IgnoreStore.defaultURL) {
        self.fileURL = fileURL
    }

    static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/SiftBar/ignored.json")
    }

    func load() -> [IgnoredItem] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([IgnoredItem].self, from: data)) ?? []
    }

    func save(_ items: [IgnoredItem]) {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )

            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(items).write(to: fileURL, options: .atomic)

            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: fileURL.path
            )
        } catch {
            // Best-effort: never break the UI because ignored items could not be written.
        }
    }

    @discardableResult
    func add(_ item: IgnoredItem) -> [IgnoredItem] {
        var items = load().filter { $0.key != item.key }
        items.append(item)
        items.sort { lhs, rhs in
            if lhs.ignoredAt != rhs.ignoredAt {
                return lhs.ignoredAt > rhs.ignoredAt
            }
            return lhs.key < rhs.key
        }
        save(items)
        return items
    }

    @discardableResult
    func remove(key: String) -> [IgnoredItem] {
        let updated = load().filter { $0.key != key }
        save(updated)
        return updated
    }

    func clear() {
        save([])
    }
}
