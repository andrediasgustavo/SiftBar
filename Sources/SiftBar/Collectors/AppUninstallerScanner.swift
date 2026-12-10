import Foundation

struct InstalledApp: Identifiable, Equatable, Sendable {
    let name: String
    let bundleID: String?
    let version: String?
    let path: String
    let appBytes: Int64
    let isWritable: Bool
    let isRunning: Bool

    var id: String { path }
}

struct AppFootprintComponent: Identifiable, Equatable, Sendable {
    let path: String
    let kind: UninstallComponentKind
    let bytes: Int64
    let isWritable: Bool

    var id: String { path }

    func asScanItem(appName: String) -> ScanItem {
        ScanItem(
            category: .leftovers,
            title: "\(appName) — \(kind.label)",
            detail: "\(path) · \(kind.label) for \(appName).",
            impactLabel: ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file),
            impactBytes: bytes,
            risk: .caution,
            action: .trashAppComponent(path: path, kind: kind, bytes: bytes),
            evidence: path,
            revealPath: path,
            appBundlePath: kind == .appBundle ? path : nil
        )
    }
}

enum AppUninstallerScanner {
    static func defaultAppDirectories(
        home: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> [String] {
        ["/Applications", "\(home)/Applications"]
    }

    static func listInstalledApps(
        directories: [String]? = nil,
        runningBundleIDs: Set<String> = [],
        currentBundlePath: String = Bundle.main.bundlePath,
        fileManager: FileManager = .default
    ) async -> [InstalledApp] {
        let searchDirectories = directories ?? defaultAppDirectories()
        let resolvedCurrentBundle = currentBundlePath.isEmpty
            ? ""
            : URL(fileURLWithPath: currentBundlePath)
                .standardizedFileURL
                .resolvingSymlinksInPath()
                .path
        let lowerRunningBundleIDs = Set(runningBundleIDs.map { $0.lowercased() })

        struct DiscoveredApp {
            let name: String
            let bundleID: String?
            let version: String?
            let path: String
            let isWritable: Bool
            let isRunning: Bool
        }

        var discovered: [DiscoveredApp] = []
        var seenPaths = Set<String>()

        for directory in searchDirectories {
            let resolvedDir = URL(fileURLWithPath: directory)
                .standardizedFileURL
                .resolvingSymlinksInPath()
                .path
            guard resolvedDir != "/System", !resolvedDir.hasPrefix("/System/") else {
                continue
            }

            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: directory, isDirectory: &isDirectory),
                  isDirectory.boolValue,
                  let entries = try? fileManager.contentsOfDirectory(atPath: directory) else {
                continue
            }

            for entry in entries {
                guard !entry.hasPrefix("."),
                      entry.hasSuffix(".app"),
                      !entry.lowercased().hasPrefix("com.apple.") else {
                    continue
                }

                let appPath = "\(directory)/\(entry)"
                let resolvedAppPath = URL(fileURLWithPath: appPath)
                    .standardizedFileURL
                    .resolvingSymlinksInPath()
                    .path

                guard !resolvedAppPath.hasPrefix("/System/"),
                      resolvedAppPath != resolvedCurrentBundle,
                      seenPaths.insert(resolvedAppPath).inserted else {
                    continue
                }

                let bundle = Bundle(path: appPath)
                let bundleID = bundle?.bundleIdentifier?
                    .trimmingCharacters(in: .whitespacesAndNewlines)

                if let bundleID, bundleID.lowercased().hasPrefix("com.apple.") {
                    continue
                }

                let version = bundle?.infoDictionary?["CFBundleShortVersionString"] as? String
                let name = String(entry.dropLast(4))
                let isWritable = fileManager.isWritableFile(atPath: appPath)
                let isRunning = bundleID.map { lowerRunningBundleIDs.contains($0.lowercased()) } ?? false

                discovered.append(DiscoveredApp(
                    name: name,
                    bundleID: bundleID,
                    version: version,
                    path: appPath,
                    isWritable: isWritable,
                    isRunning: isRunning
                ))
            }
        }

        var results: [InstalledApp] = []
        var index = 0
        while index < discovered.count {
            let end = min(index + PathSizer.maxConcurrentDu, discovered.count)
            let chunk = Array(discovered[index..<end])

            await withTaskGroup(of: InstalledApp.self) { group in
                for app in chunk {
                    group.addTask {
                        let bytes = await PathSizer.sizeInBytes(of: app.path) ?? 0
                        return InstalledApp(
                            name: app.name,
                            bundleID: app.bundleID,
                            version: app.version,
                            path: app.path,
                            appBytes: bytes,
                            isWritable: app.isWritable,
                            isRunning: app.isRunning
                        )
                    }
                }

                for await installed in group {
                    results.append(installed)
                }
            }

            index = end
        }

        return results.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    static func discoverComponentPaths(
        for app: InstalledApp,
        home: String,
        fileManager: FileManager = .default
    ) -> [(path: String, kind: UninstallComponentKind)] {
        var candidates: [(path: String, kind: UninstallComponentKind)] = []

        if fileManager.fileExists(atPath: app.path) {
            candidates.append((app.path, .appBundle))
        }

        let library = "\(home)/Library"

        if let rawBundleID = app.bundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawBundleID.isEmpty,
           !rawBundleID.lowercased().hasPrefix("com.apple.") {
            let lowerBundleID = rawBundleID.lowercased()

            let exactEntryDirs: [(String, UninstallComponentKind, String)] = [
                ("\(library)/Application Support", .appSupport, lowerBundleID),
                ("\(library)/Caches", .cache, lowerBundleID),
                ("\(library)/Preferences", .preferences, "\(lowerBundleID).plist"),
                ("\(library)/Saved Application State", .savedState, "\(lowerBundleID).savedstate"),
                ("\(library)/Logs", .logs, lowerBundleID),
                ("\(library)/WebKit", .webkit, lowerBundleID),
                ("\(library)/HTTPStorages", .httpStorages, lowerBundleID),
                ("\(library)/Containers", .container, lowerBundleID)
            ]

            for (parentDir, kind, targetLowerName) in exactEntryDirs {
                guard let entries = try? fileManager.contentsOfDirectory(atPath: parentDir) else {
                    continue
                }
                for entry in entries {
                    guard !entry.hasPrefix("."),
                          entry.lowercased() == targetLowerName else {
                        continue
                    }
                    if kind == .container,
                       SensitivePaths.mediaNames.contains(entry.lowercased()) {
                        continue
                    }
                    candidates.append(("\(parentDir)/\(entry)", kind))
                }
            }

            let launchAgentsDir = "\(library)/LaunchAgents"
            if let agents = try? fileManager.contentsOfDirectory(atPath: launchAgentsDir) {
                for entry in agents {
                    let lower = entry.lowercased()
                    guard !entry.hasPrefix("."),
                          lower == "\(lowerBundleID).plist" || lower.hasPrefix("\(lowerBundleID)."),
                          lower.hasSuffix(".plist") else {
                        continue
                    }
                    candidates.append(("\(launchAgentsDir)/\(entry)", .launchAgent))
                }
            }
        }

        let normalizedAppName = AppInventory.normalize(app.name)
        if normalizedAppName.count >= 4,
           !OrphanCollector.systemOwnedNames.contains(normalizedAppName) {
            let nameSearchDirs: [(String, UninstallComponentKind)] = [
                ("\(library)/Application Support", .appSupport),
                ("\(library)/Caches", .cache),
                ("\(library)/Logs", .logs)
            ]

            for (parentDir, kind) in nameSearchDirs {
                guard let entries = try? fileManager.contentsOfDirectory(atPath: parentDir) else {
                    continue
                }
                for entry in entries {
                    guard !entry.hasPrefix("."),
                          !entry.lowercased().hasPrefix("com.apple."),
                          !OrphanCollector.isSystemOwned(entry),
                          AppInventory.normalize(entry) == normalizedAppName else {
                        continue
                    }
                    candidates.append(("\(parentDir)/\(entry)", kind))
                }
            }
        }

        var seen = Set<String>()
        var validated: [(path: String, kind: UninstallComponentKind)] = []

        for (path, kind) in candidates {
            let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
            guard seen.insert(standardized).inserted else { continue }
            guard CleanupWhitelist.allowsUninstallComponent(path, kind: kind, home: home) else {
                continue
            }
            validated.append((path, kind))
        }

        return validated
    }

    static func scanFootprint(
        for app: InstalledApp,
        home: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) async -> [AppFootprintComponent] {
        let discovered = discoverComponentPaths(for: app, home: home)
        guard !discovered.isEmpty else { return [] }

        var components: [AppFootprintComponent] = []
        var index = 0

        while index < discovered.count {
            let end = min(index + PathSizer.maxConcurrentDu, discovered.count)
            let chunk = Array(discovered[index..<end])

            await withTaskGroup(of: AppFootprintComponent.self) { group in
                for item in chunk {
                    group.addTask {
                        let bytes: Int64
                        if item.kind == .appBundle, app.appBytes > 0 {
                            bytes = app.appBytes
                        } else {
                            bytes = await PathSizer.sizeInBytes(of: item.path) ?? 0
                        }
                        let isWritable = FileManager.default.isWritableFile(atPath: item.path)
                        return AppFootprintComponent(
                            path: item.path,
                            kind: item.kind,
                            bytes: bytes,
                            isWritable: isWritable
                        )
                    }
                }

                for await component in group {
                    components.append(component)
                }
            }

            index = end
        }

        return components.sorted { lhs, rhs in
            if lhs.kind == .appBundle, rhs.kind != .appBundle { return true }
            if lhs.kind != .appBundle, rhs.kind == .appBundle { return false }
            if lhs.bytes != rhs.bytes { return lhs.bytes > rhs.bytes }
            return lhs.path.localizedCaseInsensitiveCompare(rhs.path) == .orderedAscending
        }
    }
}
