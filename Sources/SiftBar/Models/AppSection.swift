import Foundation

/// Mutually exclusive primary sections shown in the SiftBar sidebar.
enum AppSection: String, CaseIterable, Hashable, Identifiable, Sendable {
    case overview
    case storage
    case activity
    case startup
    case apps

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .storage: return "Storage"
        case .activity: return "Memory & Apps"
        case .startup: return "Startup & Services"
        case .apps: return "Apps"
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .storage: return "internaldrive"
        case .activity: return "memorychip"
        case .startup: return "power"
        case .apps: return "square.stack.3d.up"
        }
    }

    var description: String {
        switch self {
        case .overview:
            return "Mac health summary, real alerts, and quick wins."
        case .storage:
            return "Disk map, safe-to-clean caches, leftovers, and large files."
        case .activity:
            return "Memory pressure, swap usage, and running apps or processes."
        case .startup:
            return "Login agents, system daemons, and Homebrew background services."
        case .apps:
            return "Installed applications and their supporting data."
        }
    }

    /// Maps legacy and current `--demo-page` CLI arguments into a section
    /// and optional sub-tab selection.
    static func fromDemoArgument(
        _ arg: String
    ) -> (section: AppSection, storageTab: StorageTab?, startupTab: StartupTab?)? {
        switch arg.lowercased() {
        case "overview":
            return (.overview, nil, nil)
        case "storage", "disk", "caches":
            return (.storage, .cleanable, nil)
        case "leftovers":
            return (.storage, .leftovers, nil)
        case "large":
            return (.storage, .largeItems, nil)
        case "activity", "memory", "processes":
            return (.activity, nil, nil)
        case "startup":
            return (.startup, nil, .all)
        case "services":
            return (.startup, nil, .services)
        case "apps", "uninstaller":
            return (.apps, nil, nil)
        default:
            return nil
        }
    }

    // MARK: - Routing Helpers

    static func storageItems(in items: [ScanItem], tab: StorageTab) -> [ScanItem] {
        items.filter { item in
            guard !item.isBreakdown else { return false }
            switch tab {
            case .cleanable:
                return item.category == .caches
            case .leftovers:
                return item.category == .leftovers
            case .largeItems:
                return item.category == .disk && item.title != "Startup disk"
            }
        }
    }

    static func activityItems(in items: [ScanItem]) -> [ScanItem] {
        items.filter { item in
            item.category == .processes && !item.title.hasSuffix("processes running")
        }
    }

    static func runningProcessCount(in items: [ScanItem]) -> Int? {
        guard let summary = items.first(where: {
            $0.category == .processes && $0.title.hasSuffix("processes running")
        }) else {
            return nil
        }
        guard let firstToken = summary.title.split(separator: " ").first else {
            return nil
        }
        return Int(firstToken)
    }

    static func startupItems(in items: [ScanItem], tab: StartupTab) -> [ScanItem] {
        items.filter { item in
            switch tab {
            case .all:
                return item.category == .startup || item.category == .services
            case .userAgents:
                return item.category == .startup && !item.requiresAdmin
            case .systemDaemons:
                return item.category == .startup && item.requiresAdmin
            case .services:
                return item.category == .services
            }
        }
    }

    static func badgeCount(
        for section: AppSection,
        items: [ScanItem],
        report: ScanReport?
    ) -> Int {
        switch section {
        case .overview:
            return report.map {
                AttentionSummary.make(report: $0, items: items).attentionCount
            } ?? 0
        case .storage:
            return items.filter {
                ($0.category == .caches || $0.category == .leftovers) && $0.canBeChanged
            }.count
        case .activity:
            return items.filter {
                $0.category == .processes
                    && !$0.title.hasSuffix("processes running")
                    && ($0.isUnresponsive || ($0.cpuPercent ?? 0) >= 80)
            }.count
        case .startup:
            return items.filter { item in
                if item.category == .startup {
                    return item.title.hasPrefix("Failing") || item.title.hasPrefix("Orphaned")
                }
                if item.category == .services {
                    return item.risk != .safe
                }
                return false
            }.count
        case .apps:
            return 0
        }
    }
}

enum StorageTab: String, CaseIterable, Hashable, Identifiable, Sendable {
    case cleanable
    case leftovers
    case largeItems

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cleanable: return "Safe to clean"
        case .leftovers: return "Leftovers"
        case .largeItems: return "Large files & app data"
        }
    }
}

enum StartupTab: String, CaseIterable, Hashable, Identifiable, Sendable {
    case all
    case userAgents
    case systemDaemons
    case services

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "All"
        case .userAgents: return "Login Agents"
        case .systemDaemons: return "System Daemons"
        case .services: return "Homebrew Services"
        }
    }
}

enum ActivitySort: String, CaseIterable, Hashable, Identifiable, Sendable {
    case memory
    case cpu
    case name

    var id: String { rawValue }

    var title: String {
        switch self {
        case .memory: return "Memory"
        case .cpu: return "CPU"
        case .name: return "Name"
        }
    }
}
