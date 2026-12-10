import Foundation

struct ScanSnapshotSummary: Codable, Equatable, Sendable {
    let timestamp: Date
    let diskUsedBytes: Int64
    let diskFreeBytes: Int64
    let reclaimableBytes: Int64
    let cacheSizesByTitle: [String: Int64]
    let startupLabels: [String]

    private static let maxTrackedCaches = 20

    static func from(report: ScanReport) -> ScanSnapshotSummary {
        let reclaimable = report.items
            .filter { !$0.isInformational && $0.canBeChanged && $0.reclaimDomain == .disk }
            .compactMap(\.impactBytes)
            .reduce(Int64(0), +)

        var cacheTotals: [String: Int64] = [:]
        for item in report.items where item.category == .caches && item.canBeChanged {
            guard let bytes = item.impactBytes, bytes > 0 else { continue }
            cacheTotals[item.title, default: 0] += bytes
        }

        let topCaches = cacheTotals
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return lhs.key < rhs.key
            }
            .prefix(maxTrackedCaches)

        let labels = Set(
            report.items
                .filter { $0.category == .startup }
                .map { item -> String in
                    switch item.action {
                    case .disableLaunchItem(let label), .enableLaunchItem(let label):
                        return label
                    default:
                        return item.title
                    }
                }
        ).sorted()

        return ScanSnapshotSummary(
            timestamp: report.generatedAt,
            diskUsedBytes: report.disk.usedBytes,
            diskFreeBytes: report.disk.importantFreeBytes,
            reclaimableBytes: reclaimable,
            cacheSizesByTitle: Dictionary(uniqueKeysWithValues: topCaches.map { ($0.key, $0.value) }),
            startupLabels: labels
        )
    }
}

struct ScanDelta: Equatable, Sendable {
    struct CacheGrowth: Equatable, Sendable {
        let title: String
        let deltaBytes: Int64
    }

    let previousTimestamp: Date
    let diskUsedDeltaBytes: Int64
    let topGrowingCache: CacheGrowth?
    let newStartupLabels: [String]

    static let significantDiskDeltaBytes: Int64 = 250_000_000
    static let significantCacheGrowthBytes: Int64 = 150_000_000

    var isNotable: Bool {
        abs(diskUsedDeltaBytes) >= Self.significantDiskDeltaBytes || !newStartupLabels.isEmpty
    }

    var headline: String {
        var parts: [String] = []

        if diskUsedDeltaBytes >= Self.significantDiskDeltaBytes {
            var diskPart = "+\(Self.formatBytes(diskUsedDeltaBytes)) more disk used since last scan"
            if let growth = topGrowingCache {
                diskPart += " · \(growth.title) grew +\(Self.formatBytes(growth.deltaBytes))"
            }
            parts.append(diskPart)
        } else if diskUsedDeltaBytes <= -Self.significantDiskDeltaBytes {
            parts.append("\(Self.formatBytes(abs(diskUsedDeltaBytes))) freed since last scan")
        }

        if !newStartupLabels.isEmpty {
            let count = newStartupLabels.count
            let noun = count == 1 ? "item" : "items"
            let labels = newStartupLabels.joined(separator: ", ")
            if parts.isEmpty {
                parts.append("\(count) new startup \(noun) since last scan: \(labels)")
            } else {
                parts.append("\(count) new startup \(noun): \(labels)")
            }
        }

        return parts.joined(separator: " · ")
    }

    static func compare(previous: ScanSnapshotSummary, current: ScanSnapshotSummary) -> ScanDelta? {
        let diskDelta = current.diskUsedBytes - previous.diskUsedBytes

        let topGrowth: CacheGrowth? = current.cacheSizesByTitle
            .compactMap { title, currentBytes -> CacheGrowth? in
                let previousBytes = previous.cacheSizesByTitle[title] ?? 0
                let growth = currentBytes - previousBytes
                guard growth >= significantCacheGrowthBytes else { return nil }
                return CacheGrowth(title: title, deltaBytes: growth)
            }
            .max { lhs, rhs in
                if lhs.deltaBytes != rhs.deltaBytes {
                    return lhs.deltaBytes < rhs.deltaBytes
                }
                return lhs.title > rhs.title
            }

        let previousLabels = Set(previous.startupLabels)
        let newLabels = Set(current.startupLabels)
            .subtracting(previousLabels)
            .sorted()

        let delta = ScanDelta(
            previousTimestamp: previous.timestamp,
            diskUsedDeltaBytes: diskDelta,
            topGrowingCache: topGrowth,
            newStartupLabels: newLabels
        )

        return delta.isNotable ? delta : nil
    }

    private static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
