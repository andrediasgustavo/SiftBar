import AppKit
import Foundation

struct ProcessCollector: Collector {
    let category: ItemCategory = .processes

    /// Non-app process groups below this total stay off the list. Apps are
    /// always listed: a hung app can drop to a few MB, and the user still needs
    /// to be able to quit it from SiftBar.
    static let minimumBytes: Int64 = 150 * 1024 * 1024
    /// Caps the heavy background groups. Apps are always listed in addition.
    static let limit = 12

    struct Entry: Sendable, Equatable {
        let pid: Int32
        let user: String
        let bytes: Int64
        let command: String
        let state: String
        let cpuPercent: Double
        let runningAppName: String?
        let runningAppBundlePath: String?

        init(
            pid: Int32,
            user: String,
            bytes: Int64,
            command: String,
            state: String = "",
            cpuPercent: Double = 0,
            runningAppName: String? = nil,
            runningAppBundlePath: String? = nil
        ) {
            self.pid = pid
            self.user = user
            self.bytes = bytes
            self.command = command
            self.state = state
            self.cpuPercent = cpuPercent
            self.runningAppName = runningAppName
            self.runningAppBundlePath = runningAppBundlePath
        }

        var name: String {
            (command as NSString).lastPathComponent
        }

        /// Enclosing `.app` bundle path when the executable lives in one, or
        /// the bundle path resolved from `NSWorkspace.runningApplications`.
        var appBundlePath: String? {
            if let marker = command.range(of: ".app/") {
                return String(command[..<marker.lowerBound]) + ".app"
            }
            return runningAppBundlePath
        }

        /// Name of the enclosing `.app` bundle, when the executable lives in
        /// one. Grouping by bundle keeps every Chrome/Electron helper under the
        /// app the user recognizes instead of listing a dozen processes.
        var appBundleName: String? {
            if let marker = command.range(of: ".app/") {
                let bundlePath = command[..<marker.lowerBound]
                return bundlePath.split(separator: "/").last.map(String.init)
            }
            return runningAppName
        }

        var groupName: String {
            appBundleName ?? name
        }

        var isUnresponsive: Bool {
            state.hasPrefix("T") || state.hasPrefix("Z")
        }
    }

    /// Processes sharing an app bundle (or an executable name outside a
    /// bundle) are shown as one row to avoid flooding the list with dozens of
    /// identical helpers.
    struct Group: Sendable, Equatable {
        let name: String
        var entries: [Entry]

        var bytes: Int64 {
            entries.reduce(0) { $0 + $1.bytes }
        }

        var cpuPercent: Double {
            entries.reduce(0) { $0 + $1.cpuPercent }
        }

        var isUnresponsive: Bool {
            entries.contains { $0.isUnresponsive }
        }

        var appBundlePath: String? {
            entries.first { $0.command.contains(".app/Contents/MacOS/") }?.appBundlePath
                ?? entries.compactMap(\.appBundlePath).first
        }

        var isApplication: Bool {
            // Match the app's own executable (`.app/Contents/MacOS/...`) or a
            // running `.app` resolved from NSWorkspace. Helper bundles
            // (`Frameworks/...app/...`) still belong to the group, while a
            // system `.appex` alone must not make a group look like a user app.
            entries.contains {
                $0.command.contains(".app/Contents/MacOS/") || $0.runningAppBundlePath != nil
            }
        }

        /// SiftBar must not offer to quit itself; the row would be a trap.
        var isCurrentApp: Bool {
            let currentPID = ProcessInfo.processInfo.processIdentifier
            return entries.contains { $0.pid == currentPID }
        }

        var isProtected: Bool {
            entries.contains { ProcessSafety.isProtected($0) }
        }

        var risk: Risk {
            if isProtected { return .safe }
            return ProcessCollector.risk(for: bytes)
        }

        var userLabel: String {
            let users = Set(entries.map(\.user))
            return users.count == 1 ? (users.first ?? "-") : "multiple users"
        }
    }

    func collect() async -> [ScanItem] {
        async let psOutput = CommandRunner.run(
            "/bin/ps",
            arguments: ["-Ao", "pid=,state=,user=,rss=,%cpu=,comm="],
            timeout: 20
        )
        let runningApps: [Int32: (name: String, bundlePath: String?)] = await MainActor.run {
            var map: [Int32: (name: String, bundlePath: String?)] = [:]
            for app in NSWorkspace.shared.runningApplications {
                let rawPath = app.bundleURL?.path
                let bundlePath = (rawPath?.hasSuffix(".app") == true) ? rawPath : nil
                let name = app.localizedName
                    ?? bundlePath.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }
                guard let name, !name.isEmpty else { continue }
                map[app.processIdentifier] = (name: name, bundlePath: bundlePath)
            }
            return map
        }

        guard let result = try? await psOutput, result.exitCode == 0 else { return [] }

        let entries = Self.enrich(Self.parse(result.stdout), with: runningApps)
        return Self.items(from: entries)
    }

    static func enrich(
        _ entries: [Entry],
        with runningApps: [Int32: (name: String, bundlePath: String?)]
    ) -> [Entry] {
        guard !runningApps.isEmpty else { return entries }
        return entries.map { entry in
            guard let info = runningApps[entry.pid] else { return entry }
            return Entry(
                pid: entry.pid,
                user: entry.user,
                bytes: entry.bytes,
                command: entry.command,
                state: entry.state,
                cpuPercent: entry.cpuPercent,
                runningAppName: info.name,
                runningAppBundlePath: info.bundlePath
            )
        }
    }

    /// Parses `ps -Ao pid=,state=,user=,rss=,%cpu=,comm=` output, as well as
    /// the legacy 4-column `pid=,user=,rss=,comm=` format. Malformed lines are
    /// skipped.
    static func parse(_ output: String) -> [Entry] {
        var entries: [Entry] = []

        for rawLine in output.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))

            let sixParts = line
                .split(separator: " ", maxSplits: 5, omittingEmptySubsequences: true)
                .map(String.init)

            if sixParts.count == 6,
               let pid = Int32(sixParts[0]),
               let rssKilobytes = Int64(sixParts[3]),
               rssKilobytes >= 0,
               let cpu = parseCPU(sixParts[4]) {
                entries.append(Entry(
                    pid: pid,
                    user: sixParts[2],
                    bytes: rssKilobytes * 1024,
                    command: sixParts[5],
                    state: sixParts[1],
                    cpuPercent: cpu
                ))
                continue
            }

            let fourParts = line
                .split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
                .map(String.init)

            guard fourParts.count == 4,
                  let pid = Int32(fourParts[0]),
                  let rssKilobytes = Int64(fourParts[2]),
                  rssKilobytes >= 0 else { continue }

            entries.append(Entry(
                pid: pid,
                user: fourParts[1],
                bytes: rssKilobytes * 1024,
                command: fourParts[3]
            ))
        }

        return entries
    }

    private static func parseCPU(_ token: String) -> Double? {
        let normalized = token.replacingOccurrences(of: ",", with: ".")
        guard let value = Double(normalized), value.isFinite, value >= 0 else { return nil }
        return value
    }

    static func items(from entries: [Entry]) -> [ScanItem] {
        var items: [ScanItem] = [
            ScanItem(
                category: .processes,
                title: "\(entries.count) processes running",
                detail: "Total running processes currently active on this Mac.",
                impactLabel: "\(entries.count) processes",
                impactBytes: nil,
                risk: .safe,
                action: .none,
                evidence: "ps -Ao pid,state,user,rss,%cpu,comm",
                isInformational: true
            )
        ]

        let grouped = visibleGroups(from: groups(from: entries))

        for group in grouped {
            items.append(item(for: group))
        }

        return items
    }

    /// Groups shown in the Processes page: every app the user can quit, even
    /// when it uses little memory (a hung app may report only a few MB), any
    /// non-protected unresponsive or high-CPU process, plus the heaviest
    /// background process groups. Protected system app groups below the
    /// threshold stay hidden so menu bar helpers do not flood the list. Results
    /// remain sorted by total resident memory.
    static func visibleGroups(from groups: [Group]) -> [Group] {
        let userApps = groups
            .filter { $0.isApplication && !$0.isProtected && !$0.isCurrentApp }

        let appNames = Set(userApps.map(\.name))
        let urgentNonApps = groups.filter {
            !appNames.contains($0.name)
                && !$0.isProtected
                && !$0.isCurrentApp
                && ($0.isUnresponsive || $0.cpuPercent >= 80)
        }
        let urgentNames = Set(urgentNonApps.map(\.name))
        let background = groups
            .filter { !appNames.contains($0.name) && !urgentNames.contains($0.name) && $0.bytes >= minimumBytes }
            .sorted { $0.bytes > $1.bytes }
            .prefix(limit)

        return (userApps + urgentNonApps + background).sorted { $0.bytes > $1.bytes }
    }

    static func groups(from entries: [Entry]) -> [Group] {
        var groups: [Group] = []
        var indexByName: [String: Int] = [:]

        for entry in entries {
            let key = entry.groupName
            if let index = indexByName[key] {
                groups[index].entries.append(entry)
            } else {
                indexByName[key] = groups.count
                groups.append(Group(name: key, entries: [entry]))
            }
        }

        return groups
    }

    private static let protectedNotice = "Protected system process — SiftBar will never terminate it."

    static func item(for group: Group) -> ScanItem {
        let count = group.entries.count
        let cpuSuffix = group.cpuPercent >= 5
            ? " · \(Int(group.cpuPercent.rounded()))% CPU"
            : ""

        let detail: String
        let action: ItemAction

        if count == 1, let entry = group.entries.first {
            detail = singleProcessDetail(entry: entry, isProtected: group.isProtected)
            action = group.isProtected
                ? .none
                : .killProcess(pid: entry.pid, name: entry.name)
        } else {
            let primary = group.entries.max { $0.bytes < $1.bytes }
            let protectedSuffix = group.isProtected ? " \(protectedNotice)" : ""
            detail = "\(count) processes · \(group.userLabel)\(cpuSuffix) · Quits main process; expand for individual PIDs.\(protectedSuffix)"
            action = group.isProtected || primary == nil
                ? .none
                : .killProcess(pid: primary!.pid, name: group.name)
        }

        let children = count > 1
            ? group.entries.map { child(for: $0, in: group) }
            : []

        return ScanItem(
            category: .processes,
            title: group.name,
            detail: detail,
            impactLabel: format(group.bytes),
            impactBytes: group.bytes,
            risk: group.risk,
            action: action,
            evidence: "ps -Ao pid,state,user,rss,%cpu,comm",
            isInformational: group.isProtected,
            isProtected: group.isProtected,
            children: children,
            cpuPercent: group.cpuPercent,
            isUnresponsive: group.isUnresponsive,
            appBundlePath: group.appBundlePath
        )
    }

    static func child(for entry: Entry, in group: Group) -> ScanItem {
        let protected = ProcessSafety.isProtected(entry)

        return ScanItem(
            category: .processes,
            title: "\(group.name) · PID \(entry.pid)",
            detail: singleProcessDetail(entry: entry, isProtected: protected),
            impactLabel: format(entry.bytes),
            impactBytes: entry.bytes,
            risk: protected ? .safe : risk(for: entry.bytes),
            action: protected ? .none : .killProcess(pid: entry.pid, name: entry.name),
            evidence: "ps -Ao pid,state,user,rss,%cpu,comm",
            isInformational: protected,
            isProtected: protected,
            cpuPercent: entry.cpuPercent,
            isUnresponsive: entry.isUnresponsive,
            appBundlePath: entry.appBundlePath
        )
    }

    private static func singleProcessDetail(entry: Entry, isProtected: Bool) -> String {
        let cpuSuffix = entry.cpuPercent >= 5
            ? " · \(Int(entry.cpuPercent.rounded()))% CPU"
            : ""
        let protectedSuffix = isProtected ? " · \(protectedNotice)" : ""
        return "PID \(entry.pid) · \(entry.user)\(cpuSuffix)\(protectedSuffix)"
    }

    /// Non-protected processes at or above 1 GB are flagged as caution because
    /// quitting them can lose unsaved work.
    static func risk(for bytes: Int64) -> Risk {
        bytes >= 1_000_000_000 ? .caution : .safe
    }

    static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .memory)
    }
}
