import Darwin
import Foundation

struct StartupCollector: Collector {
    let category: ItemCategory = .startup

    static let failingLimit = 12
    static let launchItemLimit = 30

    struct PlistMetadata: Sendable, Equatable {
        let label: String?
        let programPath: String?
        let associatedBundleIdentifiers: [String]
        let runAtLoad: Bool
        let keepAlive: Bool

        static func read(
            fromPlistAt path: String,
            fileManager: FileManager = .default
        ) -> PlistMetadata? {
            guard let data = fileManager.contents(atPath: path),
                  let raw = try? PropertyListSerialization.propertyList(
                      from: data,
                      options: [],
                      format: nil
                  ),
                  let dict = raw as? [String: Any] else {
                return nil
            }

            let label = (dict["Label"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let program = (dict["Program"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let firstArg = (dict["ProgramArguments"] as? [String])?.first.flatMap { $0.isEmpty ? nil : $0 }
            let programPath = program ?? firstArg

            let associated: [String]
            if let ids = dict["AssociatedBundleIdentifiers"] as? [String] {
                associated = ids.filter { !$0.isEmpty }
            } else if let id = dict["AssociatedBundleIdentifiers"] as? String, !id.isEmpty {
                associated = [id]
            } else {
                associated = []
            }

            let runAtLoad = (dict["RunAtLoad"] as? Bool) ?? false
            let keepAlive = (dict["KeepAlive"] as? Bool) ?? (dict["KeepAlive"] is [String: Any])

            return PlistMetadata(
                label: label,
                programPath: programPath,
                associatedBundleIdentifiers: associated,
                runAtLoad: runAtLoad,
                keepAlive: keepAlive
            )
        }
    }

    func collect() async -> [ScanItem] {
        var items: [ScanItem] = []
        items.append(contentsOf: await failingItems())

        let disabled = await Self.disabledLabels()
        let standard = AppInventory.scanStandardDirectories()
        let inventory = AppInventory(
            apps: standard.apps,
            receipts: [],
            caskTokens: [],
            isIncomplete: standard.failed
        )
        items.append(contentsOf: Self.launchItems(
            in: Self.defaultDirectories(),
            disabled: disabled,
            inventory: inventory
        ))
        return items
    }

    static func defaultDirectories() -> [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            "\(home)/Library/LaunchAgents",
            "/Library/LaunchAgents",
            "/Library/LaunchDaemons"
        ]
    }

    private func failingItems() async -> [ScanItem] {
        guard let result = try? await CommandRunner.run(
            "/bin/launchctl",
            arguments: ["list"],
            timeout: 10
        ), result.exitCode == 0 else { return [] }

        return Self.parseFailingItems(result.stdout)
    }

    /// Parses `launchctl list` output. Apple agents are skipped because macOS
    /// manages them and they often report transient SIGKILL exit statuses.
    static func parseFailingItems(_ output: String, limit: Int = failingLimit) -> [ScanItem] {
        var items: [ScanItem] = []

        for line in output.split(separator: "\n") {
            let parts = line
                .split(separator: "\t", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }

            guard parts.count >= 3 else { continue }

            let status = parts[1]
            let label = parts[2]

            // Header row: PID <tab> Status <tab> Label
            guard parts[0] != "PID" else { continue }
            guard !label.isEmpty else { continue }
            guard !label.hasPrefix("com.apple.") else { continue }
            guard status != "0", status != "-" else { continue }

            items.append(ScanItem(
                category: .startup,
                title: "Failing launch item: \(label)",
                detail: "launchctl reports last exit status \(status). Review whether this agent is still needed.",
                impactLabel: "exit \(status)",
                impactBytes: nil,
                risk: .caution,
                action: .disableLaunchItem(label: label),
                evidence: "launchctl list"
            ))

            if items.count >= limit { break }
        }

        return items
    }

    /// Labels the user already disabled. Without this, a disabled launch item
    /// would keep showing up because its plist still exists on disk.
    private static func disabledLabels() async -> Set<String> {
        guard let result = try? await CommandRunner.run(
            "/bin/launchctl",
            arguments: ["print-disabled", "gui/\(getuid())"],
            timeout: 10
        ), result.exitCode == 0 else { return [] }

        return parseDisabledLabels(result.stdout)
    }

    static func parseDisabledLabels(_ output: String) -> Set<String> {
        var labels = Set<String>()

        for line in output.split(separator: "\n") {
            let parts = line
                .split(separator: "=>", maxSplits: 1, omittingEmptySubsequences: true)
                .map { $0.trimmingCharacters(in: .whitespaces) }

            guard parts.count == 2, parts[1].hasPrefix("disabled") else { continue }
            labels.insert(parts[0].trimmingCharacters(in: CharacterSet(charactersIn: "\"")))
        }

        return labels
    }

    static func appBundlePath(fromProgramPath programPath: String?) -> String? {
        guard let programPath, let marker = programPath.range(of: ".app/") else {
            return nil
        }
        return String(programPath[..<marker.lowerBound]) + ".app"
    }

    static func friendlyName(
        label: String,
        metadata: PlistMetadata?,
        inventory: AppInventory?
    ) -> String? {
        if let bundlePath = appBundlePath(fromProgramPath: metadata?.programPath) {
            let name = URL(fileURLWithPath: bundlePath).deletingPathExtension().lastPathComponent
            if !name.isEmpty { return name }
        }
        return matchingApp(label: label, metadata: metadata, inventory: inventory)?.name
    }

    private static func matchingApp(
        label: String,
        metadata: PlistMetadata?,
        inventory: AppInventory?
    ) -> AppInventory.App? {
        guard let inventory else { return nil }

        let associated = metadata?.associatedBundleIdentifiers ?? []
        let lowerLabel = label.lowercased()

        for app in inventory.apps {
            guard let bundleID = app.bundleID, !bundleID.isEmpty else { continue }
            if associated.contains(where: { $0.caseInsensitiveCompare(bundleID) == .orderedSame }) {
                return app
            }
            let lowerBundleID = bundleID.lowercased()
            if lowerLabel == lowerBundleID || lowerLabel.hasPrefix("\(lowerBundleID).") {
                return app
            }
        }
        return nil
    }

    static func isOrphaned(
        metadata: PlistMetadata?,
        fileManager: FileManager = .default
    ) -> Bool {
        guard let program = metadata?.programPath,
              program.hasPrefix("/") else {
            return false
        }
        let systemPrefixes = ["/bin/", "/usr/bin/", "/usr/sbin/", "/System/"]
        if systemPrefixes.contains(where: { program.hasPrefix($0) }) {
            return false
        }
        return !fileManager.fileExists(atPath: program)
    }

    /// Lists third-party launch agents and daemons found in the given folders.
    static func launchItems(
        in directories: [String],
        limit: Int = launchItemLimit,
        disabled: Set<String> = [],
        inventory: AppInventory? = nil,
        fileManager: FileManager = .default
    ) -> [ScanItem] {
        var items: [ScanItem] = []
        var seen = Set<String>()

        for directory in directories {
            guard let files = try? fileManager.contentsOfDirectory(atPath: directory) else { continue }

            for file in files.sorted() where file.hasSuffix(".plist") {
                let label = String(file.dropLast(".plist".count))
                guard !label.hasPrefix("com.apple.") else { continue }
                guard seen.insert(label).inserted else { continue }

                let plistPath = (directory as NSString).appendingPathComponent(file)
                let metadata = PlistMetadata.read(fromPlistAt: plistPath, fileManager: fileManager)
                let isDisabled = disabled.contains(label)
                let orphaned = !isDisabled
                    && !directory.hasPrefix("/Library/")
                    && isOrphaned(metadata: metadata, fileManager: fileManager)

                let matchedApp = matchingApp(label: label, metadata: metadata, inventory: inventory)
                let friendly = friendlyName(label: label, metadata: metadata, inventory: inventory)
                let appPath = appBundlePath(fromProgramPath: metadata?.programPath)
                    ?? (matchedApp?.path.hasSuffix(".app") == true ? matchedApp?.path : nil)
                let directoryKind = kind(forDirectory: directory)

                let title: String
                if orphaned {
                    title = "Orphaned launch item: \(friendly ?? label)"
                } else if isDisabled {
                    title = "Disabled launch item: \(friendly ?? label)"
                } else if let friendly {
                    title = "\(friendly) (\(label))"
                } else {
                    title = "Launch item: \(label)"
                }

                let detail: String
                if orphaned, let programPath = metadata?.programPath {
                    detail = "Points to a missing executable (\(programPath)). Safe to disable."
                } else if isDisabled {
                    detail = "Disabled \(directoryKind) in \(directory); enable to load it again at login."
                } else {
                    detail = activeDetail(
                        directory: directory,
                        kind: directoryKind,
                        metadata: metadata
                    )
                }

                let impactLabel: String
                if orphaned {
                    impactLabel = "missing app"
                } else if isDisabled {
                    impactLabel = "disabled"
                } else {
                    impactLabel = directoryKind
                }

                items.append(ScanItem(
                    category: .startup,
                    title: title,
                    detail: detail,
                    impactLabel: impactLabel,
                    impactBytes: nil,
                    risk: orphaned ? .caution : risk(forDirectory: directory),
                    action: isDisabled
                        ? .enableLaunchItem(label: label)
                        : .disableLaunchItem(label: label),
                    evidence: directory,
                    appBundlePath: appPath
                ))

                if items.count >= limit { return items }
            }
        }

        return items
    }

    private static func activeDetail(
        directory: String,
        kind: String,
        metadata: PlistMetadata?
    ) -> String {
        let timing: String
        switch (metadata?.runAtLoad ?? false, metadata?.keepAlive ?? false) {
        case (true, true):
            timing = " Starts at login and kept running in background."
        case (true, false):
            timing = " Starts at login."
        case (false, true):
            timing = " Kept running in background."
        case (false, false):
            timing = ""
        }
        return "Registered in \(directory) as a \(kind).\(timing)"
    }

    /// User agents are reversible without privileges. System-wide agents and
    /// daemons require admin rights, so they deserve extra attention.
    static func risk(forDirectory directory: String) -> Risk {
        directory.hasPrefix("/Library/") ? .caution : .safe
    }

    static func kind(forDirectory directory: String) -> String {
        directory.contains("/LaunchDaemons") ? "launch daemon" : "launch agent"
    }
}
