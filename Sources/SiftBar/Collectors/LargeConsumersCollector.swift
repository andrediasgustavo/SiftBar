import Foundation

/// Read-only view of the biggest files and folders in the user's content
/// directories. SiftBar never deletes these: it points at the largest
/// consumers so the user can review them in Finder and decide.
struct LargeConsumersCollector: Collector {
    let category: ItemCategory = .disk
    private let includeProtectedFolders: Bool

    static let minimumBytes: Int64 = 1_000_000_000
    static let limit = 12
    static let directoryNames = ["Downloads", "Desktop", "Documents"]
    static let installerExtensions: Set<String> = ["dmg", "pkg", "iso"]
    static let installerMinimumBytes: Int64 = 50_000_000
    static let installerMinimumAgeDays = 30

    init(includeProtectedFolders: Bool = true) {
        self.includeProtectedFolders = includeProtectedFolders
    }

    struct Entry: Sendable, Equatable {
        let path: String
        let name: String
        let isDirectory: Bool
        let bytes: Int64
    }

    func collect() async -> [ScanItem] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let roots = Self.roots(home: home, includeProtected: includeProtectedFolders)
            .filter { FileManager.default.fileExists(atPath: $0) }

        var results = await collect(roots: roots, home: home)

        if includeProtectedFolders {
            let downloadsPath = "\(home)/Downloads"
            let seenPaths = Set(results.compactMap(\.revealPath).map {
                URL(fileURLWithPath: $0).standardizedFileURL.path
            })
            let installers = Self.oldInstallerItems(in: downloadsPath, home: home).filter { item in
                guard let path = item.revealPath else { return true }
                return !seenPaths.contains(URL(fileURLWithPath: path).standardizedFileURL.path)
            }
            results.append(contentsOf: installers)
        }

        return results
    }

    /// Entry point with explicit roots, also used by tests. Each root is sized
    /// with one real `du -d 1` call.
    func collect(
        roots: [String],
        home: String,
        minimumBytes: Int64 = LargeConsumersCollector.minimumBytes
    ) async -> [ScanItem] {
        var entries: [Entry] = []

        await withTaskGroup(of: [Entry].self) { group in
            for root in roots {
                group.addTask {
                    let sizes = await PathSizer.childSizes(
                        of: root,
                        minimumFileBytes: minimumBytes
                    )

                    return sizes.map { size in
                        var isDirectory: ObjCBool = false
                        FileManager.default.fileExists(
                            atPath: size.path,
                            isDirectory: &isDirectory
                        )

                        return Entry(
                            path: size.path,
                            name: URL(fileURLWithPath: size.path).lastPathComponent,
                            isDirectory: isDirectory.boolValue,
                            bytes: size.bytes
                        )
                    }
                }
            }

            for await batch in group {
                entries.append(contentsOf: batch)
            }
        }

        return Self.items(from: entries, minimumBytes: minimumBytes, home: home)
    }

    /// Only the folders people actually browse for space. Library, system
    /// paths, and caches are handled by their own collectors.
    static func roots(home: String, includeProtected: Bool = true) -> [String] {
        guard includeProtected else { return [] }
        return directoryNames.map { "\(home)/\($0)" }
    }

    static func items(
        from entries: [Entry],
        minimumBytes: Int64 = minimumBytes,
        limit: Int = limit,
        home: String = ""
    ) -> [ScanItem] {
        entries
            .filter { $0.bytes >= minimumBytes }
            .sorted { $0.bytes > $1.bytes }
            .prefix(limit)
            .map { item(for: $0, home: home) }
    }

    static func item(for entry: Entry, home: String) -> ScanItem {
        let kind = entry.isDirectory ? "folder" : "file"
        let location = abbreviate(entry.path, home: home)

        return ScanItem(
            category: .disk,
            title: "Large \(kind): \(entry.name)",
            detail: "\(location) · Personal \(kind). Review in Finder if you no longer need it.",
            impactLabel: format(entry.bytes),
            impactBytes: entry.bytes,
            risk: .caution,
            action: .none,
            evidence: entry.path,
            isInformational: true,
            isSlowRefresh: true,
            revealPath: entry.path
        )
    }

    /// Surfaces old disk image and package installers in `~/Downloads` without
    /// running `du`, using file metadata so they stay fast and read-only.
    static func oldInstallerItems(
        in downloadsPath: String,
        now: Date = Date(),
        minimumBytes: Int64 = installerMinimumBytes,
        minimumAgeDays: Int = installerMinimumAgeDays,
        home: String = "",
        fileManager: FileManager = .default
    ) -> [ScanItem] {
        guard fileManager.fileExists(atPath: downloadsPath) else { return [] }

        let keys: [URLResourceKey] = [
            .isRegularFileKey,
            .isSymbolicLinkKey,
            .fileSizeKey,
            .contentModificationDateKey
        ]

        guard let urls = try? fileManager.contentsOfDirectory(
            at: URL(fileURLWithPath: downloadsPath),
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let minimumAgeSeconds = TimeInterval(minimumAgeDays) * 86_400
        var matched: [(bytes: Int64, days: Int, url: URL)] = []

        for url in urls {
            let ext = url.pathExtension.lowercased()
            guard installerExtensions.contains(ext) else { continue }

            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true,
                  values.isSymbolicLink != true,
                  let fileSize = values.fileSize,
                  let modified = values.contentModificationDate else {
                continue
            }

            let bytes = Int64(fileSize)
            guard bytes >= minimumBytes else { continue }

            let age = now.timeIntervalSince(modified)
            guard age > minimumAgeSeconds else { continue }

            let days = Int(age / 86_400)
            matched.append((bytes: bytes, days: days, url: url))
        }

        let downloadsURL = URL(fileURLWithPath: downloadsPath, isDirectory: true)
        return matched
            .sorted { $0.bytes > $1.bytes }
            .map { entry in
                let name = entry.url.lastPathComponent
                let path = downloadsURL.appendingPathComponent(name).path
                let location = abbreviate(path, home: home)

                return ScanItem(
                    category: .disk,
                    title: "Old installer: \(name)",
                    detail: "\(location) · \(entry.days) days old. Review in Finder if already installed.",
                    impactLabel: format(entry.bytes),
                    impactBytes: entry.bytes,
                    risk: .caution,
                    action: .none,
                    evidence: path,
                    isInformational: true,
                    isSlowRefresh: true,
                    revealPath: path
                )
            }
    }

    static func abbreviate(_ path: String, home: String) -> String {
        guard !home.isEmpty, path.hasPrefix(home + "/") else { return path }
        return "~" + path.dropFirst(home.count)
    }

    static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
