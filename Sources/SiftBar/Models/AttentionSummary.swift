import Foundation

/// A single actionable alert or reclaim opportunity surfaced on the Overview.
struct AttentionHighlight: Identifiable, Equatable, Sendable {
    enum Severity: Int, Equatable, Sendable, Comparable {
        case critical = 0
        case warning = 1
        case opportunity = 2

        static func < (lhs: Severity, rhs: Severity) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    let id: String
    let title: String
    let detail: String
    let impactLabel: String
    let domainLabel: String
    let severity: Severity
    let targetSection: AppSection
    let targetStorageTab: StorageTab?
    let targetStartupTab: StartupTab?
    let sourceItem: ScanItem?

    init(
        id: String,
        title: String,
        detail: String,
        impactLabel: String,
        domainLabel: String,
        severity: Severity,
        targetSection: AppSection,
        targetStorageTab: StorageTab? = nil,
        targetStartupTab: StartupTab? = nil,
        sourceItem: ScanItem? = nil
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.impactLabel = impactLabel
        self.domainLabel = domainLabel
        self.severity = severity
        self.targetSection = targetSection
        self.targetStorageTab = targetStorageTab
        self.targetStartupTab = targetStartupTab
        self.sourceItem = sourceItem
    }
}

/// Pure presentation model separating real user attention signals (disk
/// fullness, memory pressure, unresponsive/high-CPU apps, failing startup or
/// service entries) from positive cleanup opportunities (safe caches, Trash,
/// high-confidence leftovers).
struct AttentionSummary: Equatable, Sendable {
    let highlights: [AttentionHighlight]
    /// Count of `.critical` and `.warning` highlights across the report.
    /// Positive `.opportunity` entries never inflate this number.
    let attentionCount: Int
    let hasCritical: Bool
    let hasWarning: Bool
    /// Safe-to-clean caches and simulators (`canBeChanged && risk == .safe`).
    let safeCleanableBytes: Int64
    /// All disk items SiftBar can safely move to the Trash or delete.
    let totalCleanableBytes: Int64
    /// Measured bytes in the user's Trash.
    let trashBytes: Int64

    static let empty = AttentionSummary(
        highlights: [],
        attentionCount: 0,
        hasCritical: false,
        hasWarning: false,
        safeCleanableBytes: 0,
        totalCleanableBytes: 0,
        trashBytes: 0
    )

    static func make(
        report: ScanReport,
        items: [ScanItem]? = nil,
        maxHighlights: Int = 8
    ) -> AttentionSummary {
        let activeItems = items ?? report.items
        var candidates: [(highlight: AttentionHighlight, sortBytes: Int64)] = []

        // 1. Disk fullness
        if report.disk.totalBytes > 0 {
            let ratio = report.disk.usedRatio
            let percent = Int((ratio * 100).rounded())
            let freeText = formatBytes(report.disk.importantFreeBytes)
            let totalText = formatBytes(report.disk.totalBytes)

            if ratio >= 0.90 {
                candidates.append((
                    AttentionHighlight(
                        id: "disk:critical",
                        title: "Startup disk almost full",
                        detail: "\(freeText) available of \(totalText). Clean safe caches or review large files.",
                        impactLabel: "\(percent)% full",
                        domainLabel: "Storage",
                        severity: .critical,
                        targetSection: .storage,
                        targetStorageTab: .cleanable
                    ),
                    report.disk.usedBytes
                ))
            } else if ratio >= 0.80 {
                candidates.append((
                    AttentionHighlight(
                        id: "disk:warning",
                        title: "Startup disk getting full",
                        detail: "\(freeText) available of \(totalText). Review safe caches and large items.",
                        impactLabel: "\(percent)% full",
                        domainLabel: "Storage",
                        severity: .warning,
                        targetSection: .storage,
                        targetStorageTab: .cleanable
                    ),
                    report.disk.usedBytes
                ))
            }
        }

        // 2. Memory pressure & high swap usage
        let swapBytes = Int64(clamping: report.memory.swapUsedBytes)
        let usedMemoryBytes = Int64(clamping: report.memory.usedBytes)
        switch report.memory.pressure {
        case .critical:
            let swapNote = swapBytes > 2_000_000_000
                ? " Swap is at \(formatBytes(swapBytes))."
                : ""
            candidates.append((
                AttentionHighlight(
                    id: "memory:critical",
                    title: "Memory pressure is critical",
                    detail: "macOS is running low on free memory.\(swapNote) Quitting heavy apps can restore responsiveness.",
                    impactLabel: "Critical",
                    domainLabel: "Memory",
                    severity: .critical,
                    targetSection: .activity
                ),
                usedMemoryBytes
            ))
        case .warning:
            let swapNote = swapBytes > 2_000_000_000
                ? " Swap is at \(formatBytes(swapBytes))."
                : ""
            candidates.append((
                AttentionHighlight(
                    id: "memory:warning",
                    title: "Memory pressure is elevated",
                    detail: "Memory is under pressure.\(swapNote) Check heavy apps in Memory & Apps.",
                    impactLabel: "Warning",
                    domainLabel: "Memory",
                    severity: .warning,
                    targetSection: .activity
                ),
                usedMemoryBytes
            ))
        case .normal:
            if swapBytes > 2_000_000_000 {
                candidates.append((
                    AttentionHighlight(
                        id: "memory:swap",
                        title: "High swap usage",
                        detail: "macOS has paged \(formatBytes(swapBytes)) to disk. Quitting idle memory-heavy apps can help.",
                        impactLabel: formatBytes(swapBytes),
                        domainLabel: "Memory",
                        severity: .warning,
                        targetSection: .activity
                    ),
                    swapBytes
                ))
            }
        }

        // 3. Unresponsive or high-CPU processes
        for item in activeItems where item.category == .processes && !item.title.hasSuffix("processes running") {
            let itemBytes = item.impactBytes ?? 0
            if item.isUnresponsive {
                candidates.append((
                    AttentionHighlight(
                        id: "process:unresponsive:\(item.effectiveStableKey)",
                        title: "\(item.title) is not responding",
                        detail: item.detail,
                        impactLabel: "Not responding",
                        domainLabel: "Apps",
                        severity: .warning,
                        targetSection: .activity,
                        sourceItem: item
                    ),
                    itemBytes
                ))
            } else if let cpu = item.cpuPercent, cpu >= 80 {
                candidates.append((
                    AttentionHighlight(
                        id: "process:cpu:\(item.effectiveStableKey)",
                        title: "\(item.title) using high CPU",
                        detail: item.detail,
                        impactLabel: "\(Int(cpu.rounded()))% CPU",
                        domainLabel: "Apps",
                        severity: .warning,
                        targetSection: .activity,
                        sourceItem: item
                    ),
                    itemBytes
                ))
            }
        }

        // 4. Failing or orphaned user launch items
        for item in activeItems where item.category == .startup
            && !item.isInformational
            && !item.requiresAdmin
            && (item.title.hasPrefix("Failing") || item.title.hasPrefix("Orphaned")) {
            candidates.append((
                AttentionHighlight(
                    id: "startup:\(item.effectiveStableKey)",
                    title: item.title,
                    detail: item.detail,
                    impactLabel: item.impactLabel,
                    domainLabel: "Startup",
                    severity: .warning,
                    targetSection: .startup,
                    targetStartupTab: .userAgents,
                    sourceItem: item
                ),
                item.impactBytes ?? 0
            ))
        }

        // 5. Failing Homebrew services
        for item in activeItems where item.category == .services && item.risk != .safe {
            candidates.append((
                AttentionHighlight(
                    id: "service:\(item.effectiveStableKey)",
                    title: item.title,
                    detail: item.detail,
                    impactLabel: item.impactLabel,
                    domainLabel: "Startup",
                    severity: .warning,
                    targetSection: .startup,
                    targetStartupTab: .services,
                    sourceItem: item
                ),
                item.impactBytes ?? 0
            ))
        }

        // Reclaim metrics (always computed even if below opportunity thresholds)
        let safeCleanableItems = activeItems.filter {
            $0.category == .caches && !$0.isInformational && $0.canBeChanged && $0.risk == .safe
        }
        let safeCleanableBytes = safeCleanableItems.compactMap(\.impactBytes).reduce(0, +)
        let totalCleanableBytes = activeItems
            .filter { $0.reclaimDomain == .disk && !$0.isInformational && $0.canBeChanged }
            .compactMap(\.impactBytes)
            .reduce(0, +)
        let trashBytes = DiskSpaceSummary.extractTrashBytes(from: activeItems)

        // 6. Safe cleanable caches/simulators >= 1 GB
        if safeCleanableBytes >= 1_000_000_000 {
            let count = safeCleanableItems.count
            let noun = count == 1 ? "item" : "items"
            candidates.append((
                AttentionHighlight(
                    id: "opportunity:safe-caches",
                    title: "Safe to clean",
                    detail: "\(count) safe cache or simulator \(noun) can be cleaned without losing your files.",
                    impactLabel: formatBytes(safeCleanableBytes),
                    domainLabel: "Storage",
                    severity: .opportunity,
                    targetSection: .storage,
                    targetStorageTab: .cleanable
                ),
                safeCleanableBytes
            ))
        }

        // 7. Trash >= 1 GB
        if trashBytes >= 1_000_000_000 {
            let trashLabel = formatBytes(trashBytes)
            candidates.append((
                AttentionHighlight(
                    id: "opportunity:trash",
                    title: "Trash holds \(trashLabel)",
                    detail: "Empty the Trash in Finder to reclaim space from deleted files.",
                    impactLabel: trashLabel,
                    domainLabel: "Storage",
                    severity: .opportunity,
                    targetSection: .storage,
                    targetStorageTab: .cleanable
                ),
                trashBytes
            ))
        }

        // 8. High-confidence leftovers >= 500 MB
        let highLeftovers = activeItems.filter {
            $0.category == .leftovers
                && !$0.isInformational
                && $0.canBeChanged
                && $0.leftoverConfidence == .high
        }
        let highLeftoverBytes = highLeftovers.compactMap(\.impactBytes).reduce(0, +)
        if highLeftoverBytes >= 500_000_000 {
            let count = highLeftovers.count
            let noun = count == 1 ? "folder" : "folders"
            candidates.append((
                AttentionHighlight(
                    id: "opportunity:leftovers",
                    title: "Review leftovers",
                    detail: "\(count) app data \(noun) left behind by apps that no longer appear installed.",
                    impactLabel: formatBytes(highLeftoverBytes),
                    domainLabel: "Storage",
                    severity: .opportunity,
                    targetSection: .storage,
                    targetStorageTab: .leftovers
                ),
                highLeftoverBytes
            ))
        }

        let sorted = candidates.sorted { lhs, rhs in
            if lhs.highlight.severity != rhs.highlight.severity {
                return lhs.highlight.severity < rhs.highlight.severity
            }
            if lhs.sortBytes != rhs.sortBytes {
                return lhs.sortBytes > rhs.sortBytes
            }
            return lhs.highlight.title < rhs.highlight.title
        }

        let allHighlights = sorted.map(\.highlight)
        let criticalCount = allHighlights.filter { $0.severity == .critical }.count
        let warningCount = allHighlights.filter { $0.severity == .warning }.count

        return AttentionSummary(
            highlights: Array(allHighlights.prefix(max(0, maxHighlights))),
            attentionCount: criticalCount + warningCount,
            hasCritical: criticalCount > 0,
            hasWarning: warningCount > 0,
            safeCleanableBytes: safeCleanableBytes,
            totalCleanableBytes: totalCleanableBytes,
            trashBytes: trashBytes
        )
    }

    private static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
