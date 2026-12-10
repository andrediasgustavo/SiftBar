import Foundation

/// Read-only view of stale developer build/dependency folders (`node_modules`,
/// `target`, `.build`, `.venv`) inside common code directories. SiftBar never
/// deletes project folders automatically; it points them out so the developer
/// can review and clean them in Finder or with their build tool.
struct DevArtifactsCollector: Collector {
    let category: ItemCategory = .disk
    private let includeProtectedFolders: Bool

    static let minimumBytes: Int64 = 200_000_000
    static let minimumAgeDays = 30
    static let limit = 10
    static let folderNames = ["node_modules", "target", ".build", ".venv"]

    struct Candidate: Sendable, Equatable {
        let path: String
        let folderName: String
        let projectName: String
        let daysSinceModified: Int
        let bytes: Int64
    }

    init(includeProtectedFolders: Bool = true) {
        self.includeProtectedFolders = includeProtectedFolders
    }

    static func roots(home: String, includeProtected: Bool = true) -> [String] {
        var directories = [
            "\(home)/Developer",
            "\(home)/Projects",
            "\(home)/Code"
        ]
        if includeProtected {
            directories.append("\(home)/Documents")
        }
        return directories
    }

    func collect() async -> [ScanItem] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let existingRoots = Self.roots(home: home, includeProtected: includeProtectedFolders)
            .filter { FileManager.default.fileExists(atPath: $0) }

        return await collect(roots: existingRoots, home: home)
    }

    func collect(
        roots: [String],
        home: String,
        now: Date = Date(),
        minimumBytes: Int64 = DevArtifactsCollector.minimumBytes,
        minimumAgeDays: Int = DevArtifactsCollector.minimumAgeDays,
        limit: Int = DevArtifactsCollector.limit
    ) async -> [ScanItem] {
        guard !roots.isEmpty else { return [] }

        var rawPaths: [String] = []
        await withTaskGroup(of: [String].self) { group in
            for root in roots {
                group.addTask {
                    await Self.findArtifactPaths(in: root)
                }
            }
            for await batch in group {
                rawPaths.append(contentsOf: batch)
            }
        }

        var seen = Set<String>()
        let uniquePaths = rawPaths.filter {
            let standardized = URL(fileURLWithPath: $0).standardizedFileURL.path
            return seen.insert(standardized).inserted
        }

        let stalePaths: [(path: String, days: Int)] = uniquePaths.compactMap { path in
            guard let days = Self.stalenessDays(for: path, now: now),
                  days > minimumAgeDays else {
                return nil
            }
            return (path: path, days: days)
        }

        var candidates: [Candidate] = []
        var index = 0
        while index < stalePaths.count {
            let end = min(index + PathSizer.maxConcurrentDu, stalePaths.count)
            let chunk = Array(stalePaths[index..<end])

            await withTaskGroup(of: Candidate?.self) { group in
                for entry in chunk {
                    group.addTask {
                        guard let bytes = await PathSizer.sizeInBytes(
                            of: entry.path,
                            timeout: 10,
                            ignoringNames: SensitivePaths.duIgnoreNames
                        ),
                              bytes >= minimumBytes else {
                            return nil
                        }
                        let url = URL(fileURLWithPath: entry.path)
                        let folderName = url.lastPathComponent
                        let projectName = url.deletingLastPathComponent().lastPathComponent
                        return Candidate(
                            path: entry.path,
                            folderName: folderName,
                            projectName: projectName,
                            daysSinceModified: entry.days,
                            bytes: bytes
                        )
                    }
                }

                for await candidate in group {
                    if let candidate {
                        candidates.append(candidate)
                    }
                }
            }

            index = end
        }

        return Self.staleItems(
            from: candidates,
            minimumBytes: minimumBytes,
            minimumAgeDays: minimumAgeDays,
            limit: limit,
            home: home
        )
    }

    static func findArtifactPaths(in root: String) async -> [String] {
        guard FileManager.default.fileExists(atPath: root) else { return [] }

        var arguments = [root, "-maxdepth", "3"]
        // Skip sensitive media folders before descending.
        arguments.append("(")
        arguments.append("-type")
        arguments.append("d")
        arguments.append("(")
        for (index, name) in SensitivePaths.duIgnoreNames.enumerated() {
            if index > 0 { arguments.append("-o") }
            arguments.append("-name")
            arguments.append(name)
        }
        arguments.append(")")
        arguments.append("-prune")
        arguments.append(")")
        arguments.append("-o")
        arguments.append("(")
        arguments.append("-type")
        arguments.append("d")
        arguments.append("(")
        for (index, name) in folderNames.enumerated() {
            if index > 0 { arguments.append("-o") }
            arguments.append("-name")
            arguments.append(name)
        }
        arguments.append(")")
        arguments.append("-prune")
        arguments.append("-print")
        arguments.append(")")

        guard let result = try? await CommandRunner.run(
            "/usr/bin/find",
            arguments: arguments,
            timeout: 10
        ) else {
            return []
        }

        return parseCandidatePaths(result.stdout)
    }

    static func parseCandidatePaths(_ output: String) -> [String] {
        var seen = Set<String>()
        var paths: [String] = []

        for line in output.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let standardized = URL(fileURLWithPath: trimmed).standardizedFileURL.path
            if seen.insert(standardized).inserted {
                paths.append(standardized)
            }
        }

        return paths
    }

    static func stalenessDays(
        for path: String,
        now: Date = Date(),
        fileManager: FileManager = .default
    ) -> Int? {
        guard let attributes = try? fileManager.attributesOfItem(atPath: path),
              let modified = attributes[.modificationDate] as? Date else {
            return nil
        }

        let age = now.timeIntervalSince(modified)
        guard age > 0 else { return 0 }
        return Int(age / 86_400)
    }

    static func staleItems(
        from candidates: [Candidate],
        minimumBytes: Int64 = minimumBytes,
        minimumAgeDays: Int = minimumAgeDays,
        limit: Int = limit,
        home: String = ""
    ) -> [ScanItem] {
        candidates
            .filter { $0.bytes >= minimumBytes && $0.daysSinceModified > minimumAgeDays }
            .sorted { $0.bytes > $1.bytes }
            .prefix(limit)
            .map { candidate in
                let location = LargeConsumersCollector.abbreviate(candidate.path, home: home)

                return ScanItem(
                    category: .disk,
                    title: "Stale \(candidate.folderName): \(candidate.projectName)",
                    detail: "\(location) · Unused for \(candidate.daysSinceModified) days. Review in Finder before removing.",
                    impactLabel: ByteCountFormatter.string(fromByteCount: candidate.bytes, countStyle: .file),
                    impactBytes: candidate.bytes,
                    risk: .caution,
                    action: .none,
                    evidence: candidate.path,
                    isInformational: true,
                    isSlowRefresh: true,
                    revealPath: candidate.path
                )
            }
    }
}
