import SwiftUI

struct OverviewView: View {
    let report: ScanReport
    let activeItems: [ScanItem]
    let includesProtectedFolders: Bool
    let delta: ScanDelta?
    let onDismissDelta: () -> Void
    let onNavigate: (AppSection, StorageTab?, StartupTab?) -> Void
    let onQuickAction: (ScanItem) -> Void
    let onOpenTrash: () -> Void

    private var summary: AttentionSummary {
        AttentionSummary.make(report: report, items: activeItems)
    }

    private var diskSummary: DiskSpaceSummary {
        DiskSpaceSummary.make(
            items: activeItems,
            disk: report.disk,
            includesProtectedFolders: includesProtectedFolders
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let delta {
                OverviewDeltaBanner(delta: delta, onDismiss: onDismissDelta)
            }

            OverviewHealthCards(
                report: report,
                activeItems: activeItems,
                summary: summary,
                diskSummary: diskSummary,
                onNavigate: onNavigate
            )

            OverviewAttentionSection(
                summary: summary,
                onNavigate: onNavigate,
                onQuickAction: onQuickAction,
                onOpenTrash: onOpenTrash
            )
        }
        .padding(.top, 12)
        .padding(.bottom, 16)
    }
}

// MARK: - Delta Banner

private struct OverviewDeltaBanner: View {
    let delta: ScanDelta
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)

            Text(delta.headline)
                .font(.system(size: 13))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 8)

            Button("Dismiss", action: onDismiss)
                .buttonStyle(.link)
                .font(.callout)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.25), lineWidth: 1)
        )
        .accessibilityIdentifier("overview.delta")
    }
}

// MARK: - Health Cards

private struct OverviewHealthCards: View {
    let report: ScanReport
    let activeItems: [ScanItem]
    let summary: AttentionSummary
    let diskSummary: DiskSpaceSummary
    let onNavigate: (AppSection, StorageTab?, StartupTab?) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            storageCard
            activityCard
            startupCard
        }
    }

    private var storageCard: some View {
        let freeText = ByteCountFormatter.string(
            fromByteCount: report.disk.importantFreeBytes,
            countStyle: .file
        )
        let usedRatio = report.disk.usedRatio
        let barColor: Color = usedRatio >= 0.90
            ? Color(nsColor: .systemRed)
            : (usedRatio >= 0.80 ? Color(nsColor: .systemOrange) : Color(nsColor: .systemBlue))

        let subtitle: String
        let subtitleColor: Color
        if summary.safeCleanableBytes > 0 {
            let safeText = ByteCountFormatter.string(
                fromByteCount: summary.safeCleanableBytes,
                countStyle: .file
            )
            subtitle = "\(safeText) safe to clean"
            subtitleColor = Color(nsColor: .systemGreen)
        } else {
            subtitle = "No large safe caches"
            subtitleColor = .secondary
        }

        let trashNote: String? = diskSummary.trashBytes >= 100_000_000
            ? "Trash holds \(ByteCountFormatter.string(fromByteCount: diskSummary.trashBytes, countStyle: .file))"
            : nil

        return OverviewHealthCard(
            title: "Storage",
            symbol: AppSection.storage.symbol,
            badgeText: "\(freeText) free",
            badgeColor: usedRatio >= 0.80 ? barColor : .secondary,
            badgeIsPill: false,
            progress: usedRatio,
            progressColor: barColor,
            primaryLine: subtitle,
            primaryLineColor: subtitleColor,
            secondaryLine: trashNote,
            accessibilityID: "overview.card.storage"
        ) {
            onNavigate(.storage, .cleanable, nil)
        }
    }

    private var activityCard: some View {
        let memory = report.memory
        let pressureColor: Color
        switch memory.pressure {
        case .normal: pressureColor = Color(nsColor: .systemGreen)
        case .warning: pressureColor = Color(nsColor: .systemOrange)
        case .critical: pressureColor = Color(nsColor: .systemRed)
        }

        let usedText = ByteCountFormatter.string(
            fromByteCount: Int64(memory.usedBytes),
            countStyle: .memory
        )
        let totalText = ByteCountFormatter.string(
            fromByteCount: Int64(memory.totalBytes),
            countStyle: .memory
        )
        var usageLine = "\(usedText) of \(totalText) used"
        if memory.swapUsedBytes > 0 {
            let swapText = ByteCountFormatter.string(
                fromByteCount: Int64(memory.swapUsedBytes),
                countStyle: .memory
            )
            usageLine += " · swap \(swapText)"
        }

        let topAppLine = activityTopLine(in: activeItems)

        return OverviewHealthCard(
            title: "Memory & Apps",
            symbol: AppSection.activity.symbol,
            badgeText: memory.pressure.label,
            badgeColor: pressureColor,
            badgeIsPill: true,
            progress: memory.usedRatio,
            progressColor: pressureColor,
            primaryLine: usageLine,
            primaryLineColor: .secondary,
            secondaryLine: topAppLine,
            accessibilityID: "overview.card.activity"
        ) {
            onNavigate(.activity, nil, nil)
        }
    }

    private var startupCard: some View {
        let userAgents = AppSection.startupItems(in: activeItems, tab: .userAgents).count
        let systemDaemons = AppSection.startupItems(in: activeItems, tab: .systemDaemons).count
        let services = AppSection.startupItems(in: activeItems, tab: .services).count
        let attentionCount = AppSection.badgeCount(for: .startup, items: activeItems, report: report)

        let countsLine = "\(userAgents) login agents · \(systemDaemons) daemons · \(services) services"
        let statusLine: String
        let statusColor: Color
        if attentionCount > 0 {
            let noun = attentionCount == 1 ? "item needs" : "items need"
            statusLine = "\(attentionCount) \(noun) attention"
            statusColor = Color(nsColor: .systemOrange)
        } else {
            statusLine = "All startup items healthy"
            statusColor = Color(nsColor: .systemGreen)
        }

        return OverviewHealthCard(
            title: "Startup & Services",
            symbol: AppSection.startup.symbol,
            badgeText: nil,
            badgeColor: .secondary,
            badgeIsPill: false,
            progress: nil,
            progressColor: statusColor,
            primaryLine: countsLine,
            primaryLineColor: .secondary,
            secondaryLine: statusLine,
            secondaryLineColor: statusColor,
            accessibilityID: "overview.card.startup"
        ) {
            onNavigate(.startup, nil, .all)
        }
    }

    private func activityTopLine(in items: [ScanItem]) -> String? {
        let processes = AppSection.activityItems(in: items)
        if let unresponsive = processes.first(where: \.isUnresponsive) {
            return "\(unresponsive.title) is not responding"
        }
        guard let heaviest = processes.max(by: { ($0.impactBytes ?? 0) < ($1.impactBytes ?? 0) }) else {
            return "No active app processes reported"
        }
        return "Top app: \(heaviest.title) (\(heaviest.formattedImpact))"
    }
}

private struct OverviewHealthCard: View {
    let title: String
    let symbol: String
    let badgeText: String?
    let badgeColor: Color
    let badgeIsPill: Bool
    let progress: Double?
    let progressColor: Color
    let primaryLine: String
    let primaryLineColor: Color
    let secondaryLine: String?
    var secondaryLineColor: Color = .secondary
    let accessibilityID: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                headerRow

                if let progress {
                    OverviewProgressBar(fraction: progress, tint: progressColor)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(primaryLine)
                        .font(.system(size: 12.5, weight: primaryLineColor == .secondary ? .regular : .medium))
                        .foregroundStyle(primaryLineColor)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    if let secondaryLine {
                        Text(secondaryLine)
                            .font(.system(size: 12, weight: secondaryLineColor == .secondary ? .regular : .medium))
                            .foregroundStyle(secondaryLineColor)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 118, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(accessibilityID)
    }

    private var headerRow: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            Text(title)
                .font(.system(size: 13.5, weight: .semibold))
                .lineLimit(1)

            Spacer(minLength: 4)

            if let badgeText {
                if badgeIsPill {
                    Text(badgeText)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(badgeColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(badgeColor.opacity(0.14), in: Capsule())
                } else {
                    Text(badgeText)
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(badgeColor)
                        .lineLimit(1)
                }
            }
        }
    }
}

private struct OverviewProgressBar: View {
    let fraction: Double
    let tint: Color

    var body: some View {
        GeometryReader { geometry in
            let clamped = min(max(fraction, 0), 1)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.08))

                if clamped > 0 {
                    Capsule()
                        .fill(tint)
                        .frame(width: max(4, geometry.size.width * CGFloat(clamped)))
                }
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

// MARK: - Worth Your Attention

private struct OverviewAttentionSection: View {
    let summary: AttentionSummary
    let onNavigate: (AppSection, StorageTab?, StartupTab?) -> Void
    let onQuickAction: (ScanItem) -> Void
    let onOpenTrash: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader

            if summary.highlights.isEmpty {
                healthyCard
            } else {
                VStack(spacing: 8) {
                    ForEach(summary.highlights) { highlight in
                        OverviewHighlightRow(
                            highlight: highlight,
                            onNavigate: onNavigate,
                            onQuickAction: onQuickAction,
                            onOpenTrash: onOpenTrash
                        )
                    }
                }
            }
        }
    }

    private var sectionHeader: some View {
        HStack(spacing: 8) {
            Text("Worth your attention")
                .font(.system(size: 15, weight: .semibold))

            if summary.attentionCount > 0 {
                Text("\(summary.attentionCount)")
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(summary.hasCritical ? Color(nsColor: .systemRed) : Color(nsColor: .systemOrange))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(
                        (summary.hasCritical ? Color(nsColor: .systemRed) : Color(nsColor: .systemOrange)).opacity(0.14),
                        in: Capsule()
                    )
            } else {
                Text("All clear")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color(nsColor: .systemGreen))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color(nsColor: .systemGreen).opacity(0.12), in: Capsule())
            }

            Spacer()
        }
    }

    private var healthyCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 22))
                .foregroundStyle(Color(nsColor: .systemGreen))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("Your Mac looks healthy")
                    .font(.system(size: 14, weight: .medium))

                Text("No urgent issues or large safe caches detected.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
        .padding(14)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
        )
    }
}

private struct OverviewHighlightRow: View {
    let highlight: AttentionHighlight
    let onNavigate: (AppSection, StorageTab?, StartupTab?) -> Void
    let onQuickAction: (ScanItem) -> Void
    let onOpenTrash: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: severitySymbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(severityColor)
                .frame(width: 22, alignment: .center)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(highlight.title)
                    .font(.system(size: 13.5, weight: .medium))
                    .lineLimit(1)

                Text(highlight.detail)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Text(highlight.domainLabel)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color.primary.opacity(0.06), in: Capsule())

            Text(highlight.impactLabel)
                .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 68, alignment: .trailing)

            actionButton
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var actionButton: some View {
        if highlight.id == "opportunity:trash" {
            Button("Open Trash", action: onOpenTrash)
                .buttonStyle(.bordered)
                .controlSize(.small)
        } else if let item = highlight.sourceItem, item.canBeChanged {
            Button(ActionExecutor.verb(for: item.action)) {
                onQuickAction(item)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        } else {
            Button("Inspect →") {
                onNavigate(
                    highlight.targetSection,
                    highlight.targetStorageTab,
                    highlight.targetStartupTab
                )
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private var severitySymbol: String {
        switch highlight.severity {
        case .critical: return "exclamationmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .opportunity: return "sparkles"
        }
    }

    private var severityColor: Color {
        switch highlight.severity {
        case .critical: return Color(nsColor: .systemRed)
        case .warning: return Color(nsColor: .systemOrange)
        case .opportunity: return Color(nsColor: .systemGreen)
        }
    }
}
