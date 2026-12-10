import Foundation

enum Risk: String, Codable, CaseIterable, Hashable, Sendable {
    case safe
    case caution
    case dangerous

    var label: String {
        switch self {
        case .safe: return "Safe"
        case .caution: return "Caution"
        case .dangerous: return "Dangerous"
        }
    }
}

enum ItemCategory: String, Codable, CaseIterable, Hashable, Sendable {
    case memory
    case processes
    case startup
    case services
    case disk
    case caches
    case leftovers

    var title: String {
        switch self {
        case .memory: return "Memory"
        case .processes: return "Processes"
        case .startup: return "Startup"
        case .services: return "Services"
        case .disk: return "Disk"
        case .caches: return "Caches"
        case .leftovers: return "Leftovers"
        }
    }

    var symbol: String {
        switch self {
        case .memory: return "memorychip"
        case .processes: return "cpu"
        case .startup: return "power"
        case .services: return "server.rack"
        case .disk: return "internaldrive"
        case .caches: return "archivebox"
        case .leftovers: return "questionmark.folder"
        }
    }

    var sortOrder: Int {
        switch self {
        case .memory: return 0
        case .processes: return 1
        case .startup: return 2
        case .services: return 3
        case .disk: return 4
        case .caches: return 5
        case .leftovers: return 6
        }
    }
}

/// How sure SiftBar is that an Application Support folder is really orphaned.
///
/// `high` means every app location was read and nothing matched. `medium`
/// means the inventory was incomplete, so the folder may still belong to an
/// installed app. `low` means a receipt, cask, or vendor identifier suggests
/// the data is shared or still owned — those rows stay visible but are never
/// offered as an action.
enum LeftoverConfidence: String, Sendable, Equatable, CaseIterable {
    case high
    case medium
    case low

    var label: String {
        switch self {
        case .high: return "High confidence"
        case .medium: return "Medium confidence"
        case .low: return "Low confidence"
        }
    }

    var shortLabel: String {
        switch self {
        case .high: return "High"
        case .medium: return "Medium"
        case .low: return "Low"
        }
    }

    /// Most confident first, so low-confidence rows sort after real findings.
    var sortRank: Int {
        switch self {
        case .high: return 0
        case .medium: return 1
        case .low: return 2
        }
    }
}

/// Component of an installed application discovered by the app uninstaller.
enum UninstallComponentKind: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case appBundle
    case appSupport
    case cache
    case preferences
    case savedState
    case logs
    case webkit
    case httpStorages
    case container
    case launchAgent

    var label: String {
        switch self {
        case .appBundle: return "App Bundle"
        case .appSupport: return "App Data"
        case .cache: return "Cache"
        case .preferences: return "Preferences"
        case .savedState: return "Saved State"
        case .logs: return "Logs"
        case .webkit: return "WebKit Data"
        case .httpStorages: return "HTTP Storage"
        case .container: return "Container"
        case .launchAgent: return "Login Agent"
        }
    }
}

enum ItemAction: Sendable, Equatable {
    case none
    case killProcess(pid: Int32, name: String)
    case disableLaunchItem(label: String)
    case enableLaunchItem(label: String)
    case stopService(name: String)
    case deletePath(path: String, bytes: Int64)
    /// Application Support data left behind by an app that is no longer
    /// installed. This is user data, not a cache, so it has its own action and
    /// a stricter confirmation path.
    case trashLeftover(path: String, bytes: Int64)
    /// One component of an app selected in the App Uninstaller (the `.app`
    /// bundle itself or one of its Library support/preference/cache entries).
    case trashAppComponent(path: String, kind: UninstallComponentKind, bytes: Int64)
    /// One iOS/iPadOS simulator device. Deletion goes through Apple's `simctl`
    /// so CoreSimulator stays consistent; it is not a manual Trash move.
    case deleteSimulator(udid: String, name: String, path: String, bytes: Int64)
    /// Devices whose runtime is no longer installed. `simctl` can remove them
    /// safely and only them.
    case deleteUnavailableSimulators(count: Int)

    /// Filesystem location a successful action removes. Used to prune every
    /// category view showing the same path even when a rescan mints new IDs.
    var targetPath: String? {
        switch self {
        case .deletePath(let path, _), .trashLeftover(let path, _), .trashAppComponent(let path, _, _):
            return path
        case .deleteSimulator(_, _, let path, _):
            return path
        case .none, .killProcess, .disableLaunchItem,
            .enableLaunchItem, .stopService, .deleteUnavailableSimulators:
            return nil
        }
    }
}

struct ScanItem: Identifiable, Equatable, Sendable {
    let id: UUID
    let category: ItemCategory
    let title: String
    let detail: String
    let impactLabel: String
    let impactBytes: Int64?
    let risk: Risk
    let action: ItemAction
    let evidence: String
    /// Extra warning shown in the row and in the confirmation sheet, e.g. an
    /// app that is still running while its cache is selected for removal.
    let warning: String?
    /// Rows that explain the system rather than describe something to change.
    /// They stay visible but never count as findings, review items, or
    /// reclaimable space.
    let isInformational: Bool
    /// A protected macOS process. It is shown for context, but SiftBar will
    /// never terminate it, so it must not look like an actionable danger.
    let isProtected: Bool
    /// A measured space-map row. Informational, and rendered as a chart/legend
    /// instead of a triage row.
    let isBreakdown: Bool
    /// Row produced by a slow `du` walk (space map, large consumers). Quick
    /// refreshes skip these collectors and reuse the previous report's rows.
    let isSlowRefresh: Bool
    /// Per-process rows for grouped processes, or the read-only categories
    /// behind "System & other" for the disk map. Empty for every other item.
    let children: [ScanItem]
    /// Present only on leftovers. `nil` for every other category.
    let leftoverConfidence: LeftoverConfidence?
    /// Optional folder a read-only row can reveal in Finder (for example the
    /// Trash or CloudStorage rows inside "System & other").
    let revealPath: String?
    /// Optional instantaneous CPU percentage for process items.
    let cpuPercent: Double?
    /// Whether an app process is currently unresponsive (beachballing).
    let isUnresponsive: Bool
    /// Enclosing `.app` bundle path when known, used to resolve real app icons.
    let appBundlePath: String?
    /// Optional explicit key for persisting user-ignored items across rescans.
    let stableKey: String?

    init(
        id: UUID = UUID(),
        category: ItemCategory,
        title: String,
        detail: String,
        impactLabel: String,
        impactBytes: Int64?,
        risk: Risk,
        action: ItemAction,
        evidence: String,
        warning: String? = nil,
        isInformational: Bool = false,
        isProtected: Bool = false,
        isBreakdown: Bool = false,
        isSlowRefresh: Bool = false,
        children: [ScanItem] = [],
        leftoverConfidence: LeftoverConfidence? = nil,
        revealPath: String? = nil,
        cpuPercent: Double? = nil,
        isUnresponsive: Bool = false,
        appBundlePath: String? = nil,
        stableKey: String? = nil
    ) {
        self.id = id
        self.category = category
        self.title = title
        self.detail = detail
        self.impactLabel = impactLabel
        self.impactBytes = impactBytes
        self.risk = risk
        self.action = action
        self.evidence = evidence
        self.warning = warning
        self.isInformational = isInformational
        self.isProtected = isProtected
        self.isBreakdown = isBreakdown
        self.isSlowRefresh = isSlowRefresh
        self.children = children
        self.leftoverConfidence = leftoverConfidence
        self.revealPath = revealPath
        self.cpuPercent = cpuPercent
        self.isUnresponsive = isUnresponsive
        self.appBundlePath = appBundlePath
        self.stableKey = stableKey
    }

    /// Dangerous items are informational only; even if a collector attaches an
    /// action by mistake, the review UI must never offer to apply it.
    var isActionable: Bool {
        risk != .dangerous && action != .none
    }

    /// Which resource an action actually releases. Disk bytes and RAM must
    /// never be added together in a single "reclaimable" number.
    var reclaimDomain: ReclaimDomain? {
        switch action {
        case .deletePath, .trashLeftover, .trashAppComponent, .deleteSimulator, .deleteUnavailableSimulators:
            return .disk
        case .killProcess:
            return .memory
        case .none, .disableLaunchItem, .enableLaunchItem, .stopService:
            return nil
        }
    }

    /// Deterministic identifier that survives UUID regeneration across rescans,
    /// used for features like persistent item ignoring.
    var effectiveStableKey: String {
        if let stableKey, !stableKey.isEmpty {
            return stableKey
        }
        if let path = action.targetPath ?? revealPath {
            return "\(category.rawValue):\(path)"
        }
        switch action {
        case .disableLaunchItem(let label), .enableLaunchItem(let label):
            return "startup:\(label)"
        case .stopService(let name):
            return "service:\(name)"
        case .killProcess(_, let name):
            return "process:\(name.lowercased())"
        case .deleteUnavailableSimulators:
            return "caches:unavailable-simulators"
        case .deleteSimulator(let udid, _, _, _):
            return "caches:sim:\(udid)"
        case .none, .deletePath, .trashLeftover, .trashAppComponent:
            return "\(category.rawValue):\(title.lowercased())"
        }
    }

    /// Impact string formatted for row display, adding "RAM" to process memory
    /// totals so memory figures are never mistaken for disk usage.
    var formattedImpact: String {
        guard category == .processes,
              !impactLabel.isEmpty,
              !impactLabel.hasSuffix("RAM"),
              !impactLabel.localizedCaseInsensitiveContains("process") else {
            return impactLabel
        }
        return "\(impactLabel) RAM"
    }

    /// Contextual human-friendly status label for the row's right-edge badge.
    var displayStatusLabel: String {
        if isProtected { return "Protected" }
        if requiresAdmin { return "Admin required" }
        if isUnresponsive { return "Not responding" }
        if let cpu = cpuPercent, cpu >= 80 { return "High CPU" }
        if category == .leftovers && leftoverConfidence == .low { return "Read-only" }
        if isInformational {
            return (revealURL != nil || category == .disk) ? "Read-only" : "Info"
        }
        if category == .caches && canBeChanged && risk == .safe { return "Safe to clean" }
        if category == .caches && canBeChanged && risk == .caution { return "Review first" }
        if category == .leftovers && canBeChanged { return "Review first" }
        return risk.label
    }
}

enum ReclaimDomain: String, Sendable {
    case disk
    case memory
}
