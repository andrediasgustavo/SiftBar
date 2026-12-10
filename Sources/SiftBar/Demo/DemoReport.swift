import Foundation

/// Synthetic report used only for README screenshots (`--demo`). Keeping the
/// sample data here means screenshots never expose a real user's paths or apps.
enum DemoReport {
    static func make() -> ScanReport {
        let disk = DiskStats(
            totalBytes: 245_110_000_000,
            usedBytes: 142_590_000_000,
            freeBytes: 99_700_000_000,
            dataVolumeUsedBytes: 114_300_000_000,
            availableForImportantUsageBytes: 102_520_000_000,
            purgeableBytes: 2_820_000_000,
            volumes: [
                DiskVolume(id: "disk3s5", name: "Data", roles: ["Data"], bytes: 114_300_000_000),
                DiskVolume(id: "disk3s1", name: "macOS", roles: ["System"], bytes: 13_760_000_000),
                DiskVolume(id: "disk3s2", name: "Preboot", roles: ["Preboot"], bytes: 9_710_000_000),
                DiskVolume(id: "disk3s6", name: "VM", roles: ["VM"], bytes: 3_220_000_000),
                DiskVolume(id: "disk3s3", name: "Recovery", roles: ["Recovery"], bytes: 1_520_000_000),
                DiskVolume(id: "disk3s4", name: "Update", roles: ["Update"], bytes: 79_800_000)
            ]
        )

        let memory = MemoryStats(
            totalBytes: 16_000_000_000,
            usedBytes: 9_130_000_000,
            swapUsedBytes: 0,
            pressure: .normal,
            appBytes: 5_200_000_000,
            wiredBytes: 2_100_000_000,
            compressedBytes: 1_830_000_000,
            cachedBytes: 5_900_000_000,
            freeBytes: 970_000_000
        )

        var items: [ScanItem] = []

        // Startup
        items.append(ScanItem(
            category: .startup,
            title: "Failing launch item: com.example.legacy",
            detail: "launchctl reports last exit status 1. Review whether this agent is still needed.",
            impactLabel: "exit 1",
            impactBytes: nil,
            risk: .caution,
            action: .disableLaunchItem(label: "com.example.legacy"),
            evidence: "launchctl list"
        ))
        items.append(ScanItem(
            category: .startup,
            title: "Launch item: com.example.user-agent",
            detail: "Registered in /Users/example/Library/LaunchAgents as a launch agent. Disable it only if the related app or service is no longer needed.",
            impactLabel: "launch agent",
            impactBytes: nil,
            risk: .safe,
            action: .disableLaunchItem(label: "com.example.user-agent"),
            evidence: "/Users/example/Library/LaunchAgents"
        ))
        items.append(ScanItem(
            category: .startup,
            title: "Launch item: com.example.system-daemon",
            detail: "Registered in /Library/LaunchDaemons as a launch daemon. Disable it only if the related app or service is no longer needed.",
            impactLabel: "launch daemon",
            impactBytes: nil,
            risk: .caution,
            action: .disableLaunchItem(label: "com.example.system-daemon"),
            evidence: "/Library/LaunchDaemons"
        ))
        items.append(ScanItem(
            category: .startup,
            title: "Orphaned launch item: OldSyncHelper",
            detail: "Points to a missing executable (/Applications/OldSync.app/Contents/MacOS/OldSyncHelper). Safe to disable.",
            impactLabel: "missing app",
            impactBytes: nil,
            risk: .caution,
            action: .disableLaunchItem(label: "com.example.oldsync"),
            evidence: "/Users/example/Library/LaunchAgents"
        ))
        items.append(ScanItem(
            category: .startup,
            title: "Disabled launch item: com.example.helper",
            detail: "Disabled with launchctl. Enable it to load it again at login. Registered in /Users/example/Library/LaunchAgents as a launch agent.",
            impactLabel: "disabled",
            impactBytes: nil,
            risk: .safe,
            action: .enableLaunchItem(label: "com.example.helper"),
            evidence: "/Users/example/Library/LaunchAgents"
        ))

        // Processes
        items.append(ScanItem(
            category: .processes,
            title: "184 processes running",
            detail: "Every app you can quit is listed below, even when it uses little memory. Heavy background processes are included too; helpers are grouped under the app and rows are sorted by total resident memory.",
            impactLabel: "184 processes",
            impactBytes: nil,
            risk: .safe,
            action: .none,
            evidence: "ps -Ao pid,user,rss,comm",
            isInformational: true
        ))
        items.append(ScanItem(
            category: .processes,
            title: "Design Helper",
            detail: "2 processes · example · 1.4 GB resident. SiftBar quits the main process; helpers usually exit with it. Expand to quit an individual process.",
            impactLabel: "1.4 GB",
            impactBytes: 1_400_000_000,
            risk: .caution,
            action: .killProcess(pid: 5151, name: "Design Helper"),
            evidence: "ps -Ao pid,user,rss,comm",
            children: [
                ScanItem(
                    category: .processes,
                    title: "Design Helper · PID 5151",
                    detail: "PID 5151 · example · 900 MB resident.",
                    impactLabel: "900 MB",
                    impactBytes: 900_000_000,
                    risk: .safe,
                    action: .killProcess(pid: 5151, name: "Design Helper"),
                    evidence: "ps -Ao pid,user,rss,comm"
                ),
                ScanItem(
                    category: .processes,
                    title: "Design Helper · PID 5152",
                    detail: "PID 5152 · example · 500 MB resident.",
                    impactLabel: "500 MB",
                    impactBytes: 500_000_000,
                    risk: .safe,
                    action: .killProcess(pid: 5152, name: "Design Helper Helper"),
                    evidence: "ps -Ao pid,user,rss,comm"
                )
            ],
            cpuPercent: 18.4
        ))
        items.append(ScanItem(
            category: .processes,
            title: "Example Browser",
            detail: "PID 4242 · example · 612 MB resident.",
            impactLabel: "612 MB",
            impactBytes: 612_000_000,
            risk: .safe,
            action: .killProcess(pid: 4242, name: "Example Browser"),
            evidence: "ps -Ao pid,user,rss,comm",
            cpuPercent: 2.1
        ))

        // Services
        items.append(ScanItem(
            category: .services,
            title: "Homebrew service: postgresql",
            detail: "Runs automatically at login. Stop it if you do not need it every session. User: example.",
            impactLabel: "started",
            impactBytes: nil,
            risk: .safe,
            action: .stopService(name: "postgresql"),
            evidence: "brew services list"
        ))

        // Caches
        items.append(ScanItem(
            category: .caches,
            title: "Xcode DerivedData",
            detail: "Recreatable cache data. Deleting it may slow the next run of the related tool, but does not remove personal files.",
            impactLabel: "2.1 GB",
            impactBytes: 2_100_000_000,
            risk: .safe,
            action: .deletePath(path: "/Users/example/Library/Developer/Xcode/DerivedData", bytes: 2_100_000_000),
            evidence: "du -sk /Users/example/Library/Developer/Xcode/DerivedData",
            warning: "Xcode is running. Quit it before moving this cache to the Trash."
        ))
        items.append(ScanItem(
            category: .caches,
            title: "npm cache",
            detail: "Recreatable cache data. Deleting it may slow the next run of the related tool, but does not remove personal files.",
            impactLabel: "820 MB",
            impactBytes: 820_000_000,
            risk: .safe,
            action: .deletePath(path: "/Users/example/.npm/_cacache", bytes: 820_000_000),
            evidence: "du -sk /Users/example/.npm/_cacache"
        ))
        items.append(ScanItem(
            category: .caches,
            title: "Design Helper cache",
            detail: "Recreatable cache data. Deleting it may slow the next run of the related tool, but does not remove personal files.",
            impactLabel: "1.1 GB",
            impactBytes: 1_100_000_000,
            risk: .caution,
            action: .deletePath(path: "/Users/example/Library/Caches/com.example.designhelper", bytes: 1_100_000_000),
            evidence: "du -sk /Users/example/Library/Caches/com.example.designhelper",
            warning: "Design Helper is running. Quit it before moving this cache to the Trash."
        ))

        // Leftovers
        let leftovers: [(name: String, bytes: Int64, confidence: LeftoverConfidence)] = [
            ("OldApp", 320_000_000, .high),
            ("LegacyTool", 480_000_000, .medium),
            ("JetBrains", 1_900_000_000, .low)
        ]
        for leftover in leftovers {
            let detail: String
            switch leftover.confidence {
            case .high:
                detail = "No app named \(leftover.name) is installed in /Applications, ~/Applications, /System/Applications, Homebrew Caskroom, or Spotlight. This folder can contain settings, history, saved games, or licenses, so it is not the same as a cache. Open it in Finder before deleting."
            case .medium:
                detail = "SiftBar could not finish reading every app location, so \(leftover.name) may still belong to an installed app. This folder can contain settings, history, saved games, or licenses, so it is not the same as a cache. Open it in Finder before deleting."
            case .low:
                detail = "A receipt or installed app uses the vendor identifier “jetbrains”, so this may be shared vendor data rather than an orphan. SiftBar shows it for review only and will not move it to the Trash."
            }

            items.append(ScanItem(
                category: .leftovers,
                title: "Possible leftover: \(leftover.name)",
                detail: detail,
                impactLabel: format(leftover.bytes),
                impactBytes: leftover.bytes,
                risk: .caution,
                action: .trashLeftover(
                    path: "/Users/example/Library/Application Support/\(leftover.name)",
                    bytes: leftover.bytes
                ),
                evidence: "/Users/example/Library/Application Support/\(leftover.name)",
                warning: leftover.confidence == .low
                    ? "Low confidence: an installed app or receipt is related to this folder. SiftBar will not remove it."
                    : "Review the contents first. This is app data, not recreatable cache.",
                isInformational: leftover.confidence == .low,
                leftoverConfidence: leftover.confidence
            ))
        }

        // Memory
        items.append(ScanItem(
            category: .memory,
            title: "Memory pressure",
            detail: "The system has enough free memory. No action needed.",
            impactLabel: "Normal",
            impactBytes: nil,
            risk: .safe,
            action: .none,
            evidence: "memory_pressure",
            isInformational: true
        ))

        // Disk summary and space map
        items.append(ScanItem(
            category: .disk,
            title: "Startup disk",
            detail: "142.59 GB used of 245.11 GB. 102.52 GB available, matching System Settings. macOS can also reclaim 2.82 GB of purgeable space on demand.",
            impactLabel: "102.52 GB available",
            impactBytes: 102_520_000_000,
            risk: .safe,
            action: .none,
            evidence: "df -k /System/Volumes/Data + volumeAvailableCapacityForImportantUsage",
            isInformational: true
        ))

        let systemOtherChildren: [ScanItem] = [
            demoRemainder("Homebrew", bytes: 12_400_000_000, detail: "Homebrew packages and Cellar on Apple Silicon. Installed app bundles are counted under Applications; Caskroom is excluded here.", evidence: "du -sk -I Caskroom /opt/homebrew", revealPath: "/opt/homebrew"),
            demoRemainder("Cloud storage", bytes: 9_100_000_000, detail: "Dropbox, OneDrive, Google Drive and other File Provider folders. This is your data, not cache.", evidence: "du -sk ~/Library/CloudStorage", revealPath: "/Users/example/Library/CloudStorage"),
            demoRemainder("Trash", bytes: 6_800_000_000, detail: "Files you deleted that still take space until the Trash is emptied. SiftBar does not empty it.", evidence: "du -sk ~/.Trash", revealPath: "/Users/example/.Trash"),
            demoRemainder("Swap files", bytes: 3_200_000_000, detail: "RAM that macOS paged to disk. The system grows and shrinks these files by itself.", evidence: "du -sk /private/var/vm", revealPath: nil),
            demoRemainder("Local snapshots", bytes: 0, detail: "3 APFS local snapshots. macOS creates and removes them automatically; SiftBar cannot size or delete them.", evidence: "tmutil listlocalsnapshots /", revealPath: nil),
            demoRemainder("Other macOS and protected data", bytes: 13_570_000_000, detail: "macOS itself, /System, /private, protected folders, purgeable space and other volumes. SiftBar cannot measure or clean it.", evidence: "used - measured - named categories", revealPath: nil)
        ]

        let breakdown: [(String, Int64, String)] = [
            ("System & other", 74_562_000_000, "Not measured by the main map: macOS itself, /System, /private, protected folders, purgeable space and other volumes. Expand it to see the parts SiftBar can name, including what still cannot be measured. SiftBar will not delete any of it."),
            ("App data", 27_200_000_000, "Application Support, Containers and Group Containers. This is app data, not cache."),
            ("Developer", 18_500_000_000, "Xcode, Android SDK/emulator, Gradle and npm data."),
            ("Applications", 9_500_000_000, "App bundles in /Applications and ~/Applications."),
            ("System-wide data", 5_400_000_000, "Support files and caches installed in /Library."),
            ("Caches", 4_100_000_000, "Recreatable caches. The Caches tab lists what SiftBar can move to the Trash."),
            ("Documents & media", 3_200_000_000, "Desktop, Documents and Downloads."),
            ("iCloud Drive", 128_000_000, "Files stored in iCloud Drive and downloaded to this Mac.")
        ]
        for (name, bytes, detail) in breakdown {
            items.append(ScanItem(
                category: .disk,
                title: name,
                detail: "\(format(bytes)). \(detail)",
                impactLabel: format(bytes),
                impactBytes: bytes,
                risk: .safe,
                action: .none,
                evidence: "du -sk /Users/example",
                isInformational: true,
                isBreakdown: true,
                children: name == "System & other" ? systemOtherChildren : []
            ))
        }

        items.append(ScanItem(
            category: .disk,
            title: "Large folder: Design Assets",
            detail: "~/Documents/Design Assets · Personal folder. Review in Finder if you no longer need it.",
            impactLabel: "2.4 GB",
            impactBytes: 2_400_000_000,
            risk: .caution,
            action: .none,
            evidence: "/Users/example/Documents/Design Assets",
            isInformational: true,
            revealPath: "/Users/example/Documents/Design Assets"
        ))
        items.append(ScanItem(
            category: .disk,
            title: "Old installer: ExampleInstaller.dmg",
            detail: "~/Downloads/ExampleInstaller.dmg · 94 days old. Review in Finder if already installed.",
            impactLabel: "640 MB",
            impactBytes: 640_000_000,
            risk: .caution,
            action: .none,
            evidence: "/Users/example/Downloads/ExampleInstaller.dmg",
            isInformational: true,
            revealPath: "/Users/example/Downloads/ExampleInstaller.dmg"
        ))

        return ScanReport(
            generatedAt: Date(),
            items: ScanCoordinator.sort(items),
            memory: memory,
            disk: disk
        )
    }

    static func sampleDelta() -> ScanDelta {
        ScanDelta(
            previousTimestamp: Date().addingTimeInterval(-3_600 * 6),
            diskUsedDeltaBytes: Int64(1_800_000_000),
            topGrowingCache: ScanDelta.CacheGrowth(
                title: "Xcode DerivedData",
                deltaBytes: Int64(1_200_000_000)
            ),
            newStartupLabels: []
        )
    }

    /// Rows used only by `--demo-simulators`. Kept out of the default report so
    /// README counts and screenshots do not change for the simulator UI tests.
    static func simulatorItems() -> [ScanItem] {
        let udid = "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"
        let devicePath = "/Users/example/Library/Developer/CoreSimulator/Devices/\(udid)/data"

        return [
            ScanItem(
                category: .caches,
                title: "iOS Simulator devices",
                detail: "3 simulators use 6.4 GB. 11 cannot boot with the current Xcode.",
                impactLabel: "6.4 GB",
                impactBytes: 6_400_000_000,
                risk: .safe,
                action: .none,
                evidence: "xcrun simctl list devices",
                isInformational: true
            ),
            ScanItem(
                category: .caches,
                title: "Unavailable simulators",
                detail: "11 simulators cannot boot because their runtime is no longer installed. Deleting them is safe.",
                impactLabel: "1.2 GB",
                impactBytes: 1_200_000_000,
                risk: .safe,
                action: .deleteUnavailableSimulators(count: 11),
                evidence: "xcrun simctl delete unavailable",
                warning: "Deleting a simulator cannot be undone. Xcode can create a new one."
            ),
            ScanItem(
                category: .caches,
                title: "iPhone 16 Pro simulator",
                detail: "iOS 18.2 · Shutdown. Simulator data: apps, settings and files. Deleting frees the space immediately; Xcode can create a new one.",
                impactLabel: "2.8 GB",
                impactBytes: 2_800_000_000,
                risk: .caution,
                action: .deleteSimulator(
                    udid: udid,
                    name: "iPhone 16 Pro",
                    path: devicePath,
                    bytes: 2_800_000_000
                ),
                evidence: devicePath
            )
        ]
    }

    private static func demoRemainder(
        _ name: String,
        bytes: Int64,
        detail: String,
        evidence: String,
        revealPath: String?
    ) -> ScanItem {
        ScanItem(
            category: .disk,
            title: name,
            detail: detail,
            impactLabel: bytes == 0 ? "macOS-managed" : format(bytes),
            impactBytes: bytes == 0 ? nil : bytes,
            risk: .safe,
            action: .none,
            evidence: evidence,
            isInformational: true,
            isBreakdown: true,
            isSlowRefresh: true,
            revealPath: revealPath
        )
    }

    private static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
