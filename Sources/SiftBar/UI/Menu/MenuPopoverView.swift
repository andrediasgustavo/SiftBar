import AppKit
import SwiftUI

struct MenuPopoverView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    private var summary: AttentionSummary {
        guard let report = appState.report else { return .empty }
        return AttentionSummary.make(report: report, items: appState.activeItems)
    }

    private var topApps: [ScanItem] {
        guard appState.report != nil else { return [] }
        return Array(
            AppSection.activityItems(in: appState.activeItems)
                .filter { !$0.isProtected }
                .sorted { lhs, rhs in
                    if lhs.isUnresponsive != rhs.isUnresponsive {
                        return lhs.isUnresponsive
                    }
                    let lhsHighCPU = (lhs.cpuPercent ?? 0) >= 80
                    let rhsHighCPU = (rhs.cpuPercent ?? 0) >= 80
                    if lhsHighCPU != rhsHighCPU {
                        return lhsHighCPU
                    }
                    let lhsBytes = lhs.impactBytes ?? 0
                    let rhsBytes = rhs.impactBytes ?? 0
                    if lhsBytes != rhsBytes {
                        return lhsBytes > rhsBytes
                    }
                    return lhs.title < rhs.title
                }
                .prefix(3)
        )
    }

    private var primaryAttentionHighlight: AttentionHighlight? {
        summary.highlights.first { $0.severity == .critical || $0.severity == .warning }
    }

    private var activeDelta: ScanDelta? {
        guard let delta = appState.scanDelta, !appState.isDeltaDismissed, delta.isNotable else {
            return nil
        }
        return delta
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PopoverHeaderView(
                isScanning: appState.isScanning,
                isApplying: appState.isApplying,
                report: appState.report,
                activeItems: appState.activeItems,
                summary: summary,
                onAnalyze: { Task { await appState.analyze() } }
            )

            Divider()

            PopoverHealthBarsView(
                disk: appState.report?.disk ?? appState.liveSnapshot?.disk,
                memory: appState.report?.memory ?? appState.liveSnapshot?.memory,
                safeCleanableBytes: summary.safeCleanableBytes,
                onOpenStorage: {
                    openDashboard(section: .storage, storageTab: .cleanable)
                },
                onOpenMemory: {
                    openDashboard(section: .activity)
                }
            )

            if !topApps.isEmpty {
                Divider()

                PopoverTopAppsView(
                    apps: topApps,
                    onSeeAll: { openDashboard(section: .activity) },
                    onQuit: { item in
                        openDashboard(section: .activity, confirmItem: item)
                    }
                )
            }

            if primaryAttentionHighlight != nil || activeDelta != nil {
                Divider()

                PopoverCalloutView(
                    highlight: primaryAttentionHighlight,
                    delta: activeDelta,
                    onOpenHighlight: { highlight in
                        openDashboard(
                            section: highlight.targetSection,
                            storageTab: highlight.targetStorageTab,
                            startupTab: highlight.targetStartupTab,
                            confirmItem: highlight.sourceItem
                        )
                    },
                    onOpenDelta: {
                        openDashboard(section: .overview)
                    }
                )
            }

            Divider()

            PopoverFooterView(
                isBusy: appState.isScanning || appState.isApplying,
                onOpenDashboard: { openDashboard() },
                onAnalyze: { Task { await appState.analyze() } },
                onQuitApp: { NSApplication.shared.terminate(nil) }
            )
        }
        .padding(14)
        .frame(width: 324)
        .onAppear {
            Task { await appState.refreshQuickSnapshot() }
        }
    }

    private func openDashboard(
        section: AppSection? = nil,
        storageTab: StorageTab? = nil,
        startupTab: StartupTab? = nil,
        confirmItem: ScanItem? = nil
    ) {
        dismiss()
        DashboardWindowController.shared.show(
            state: appState,
            section: section,
            storageTab: storageTab,
            startupTab: startupTab,
            confirmItem: confirmItem
        )
    }
}

// MARK: - Header

private struct PopoverHeaderView: View {
    let isScanning: Bool
    let isApplying: Bool
    let report: ScanReport?
    let activeItems: [ScanItem]
    let summary: AttentionSummary
    let onAnalyze: () -> Void

    private var statusText: String {
        MenuStatus.text(
            isScanning: isScanning,
            isApplying: isApplying,
            report: report,
            items: activeItems
        )
    }

    private var pillColor: Color {
        if isScanning || isApplying {
            return Color(nsColor: .systemOrange)
        }
        guard report != nil else {
            return .secondary
        }
        if summary.hasCritical {
            return Color(nsColor: .systemRed)
        }
        if summary.hasWarning {
            return Color(nsColor: .systemOrange)
        }
        return Color(nsColor: .systemGreen)
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal.decrease")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .accessibilityHidden(true)

            Text("SiftBar")
                .font(.headline)

            Text(statusText)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(pillColor)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(pillColor.opacity(0.14), in: Capsule())

            Spacer(minLength: 4)

            Button(action: onAnalyze) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.borderless)
            .disabled(isScanning || isApplying)
            .help("Run full analysis (⌘R)")
            .accessibilityLabel("Run full analysis")
        }
    }
}

// MARK: - Health Bars

private struct PopoverHealthBarsView: View {
    let disk: DiskStats?
    let memory: MemoryStats?
    let safeCleanableBytes: Int64
    let onOpenStorage: () -> Void
    let onOpenMemory: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            storageRow
            memoryRow
        }
    }

    private var storageRow: some View {
        let hasDisk = disk != nil && (disk?.totalBytes ?? 0) > 0
        let ratio = disk?.usedRatio ?? 0
        let barColor = storageColor(for: ratio)
        let freeLabel = disk.map { hasDisk ? "\(formatDisk($0.importantFreeBytes)) free" : "—" } ?? "—"

        return PopoverClickableCard(action: onOpenStorage) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text("Storage")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Text(freeLabel)
                        .font(.caption.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(hasDisk && ratio >= 0.80 ? barColor : .secondary)
                }

                PopoverProgressBar(progress: ratio, color: barColor)

                if safeCleanableBytes > 0 {
                    Text("\(formatDisk(safeCleanableBytes)) safe to clean →")
                        .font(.caption)
                        .foregroundStyle(Color(nsColor: .systemGreen))
                } else {
                    Text("Open Storage →")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var memoryRow: some View {
        let hasMemory = memory != nil && (memory?.totalBytes ?? 0) > 0
        let pressure = memory?.pressure ?? .normal
        let pressureColor = color(for: pressure)
        let usageText: String = {
            guard let memory, hasMemory else { return "—" }
            return "\(formatMemory(memory.usedBytes)) / \(formatMemory(memory.totalBytes))"
        }()

        return PopoverClickableCard(action: onOpenMemory) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text("Memory")
                        .font(.subheadline.weight(.medium))

                    if hasMemory {
                        Text(pressure.label)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(pressureColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(pressureColor.opacity(0.14), in: Capsule())
                    }

                    Spacer()

                    Text(usageText)
                        .font(.caption.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }

                PopoverProgressBar(
                    progress: memory?.usedRatio ?? 0,
                    color: hasMemory ? pressureColor : Color(nsColor: .systemBlue)
                )

                if let memory, memory.swapUsedBytes > 0 {
                    let highSwap = memory.swapUsedBytes > 2_000_000_000
                    Text("Swap used: \(formatMemory(memory.swapUsedBytes))")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(highSwap ? Color(nsColor: .systemOrange) : .secondary)
                }
            }
        }
    }

    private func storageColor(for ratio: Double) -> Color {
        if ratio >= 0.90 { return Color(nsColor: .systemRed) }
        if ratio >= 0.80 { return Color(nsColor: .systemOrange) }
        return Color(nsColor: .systemBlue)
    }

    private func color(for pressure: MemoryPressure) -> Color {
        switch pressure {
        case .normal: return Color(nsColor: .systemGreen)
        case .warning: return Color(nsColor: .systemOrange)
        case .critical: return Color(nsColor: .systemRed)
        }
    }

    private func formatDisk(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func formatMemory(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .memory)
    }
}

private struct PopoverProgressBar: View {
    let progress: Double
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            let clamped = min(max(progress, 0), 1)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.09))
                Capsule()
                    .fill(color)
                    .frame(width: max(clamped > 0 ? 4 : 0, proxy.size.width * clamped))
            }
        }
        .frame(height: 5)
    }
}

private struct PopoverClickableCard<Content: View>: View {
    let action: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            content()
                .padding(.horizontal, 8)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(isHovered ? 0.08 : 0.04))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

// MARK: - Top Apps

private struct PopoverTopAppsView: View {
    let apps: [ScanItem]
    let onSeeAll: () -> Void
    let onQuit: (ScanItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Top Apps")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("See all →", action: onSeeAll)
                    .buttonStyle(.link)
                    .font(.caption)
            }

            VStack(spacing: 6) {
                ForEach(apps) { item in
                    PopoverTopAppRow(item: item) {
                        onQuit(item)
                    }
                }
            }
        }
    }
}

private struct PopoverTopAppRow: View {
    let item: ScanItem
    let onQuit: () -> Void

    private var metricText: String {
        if let cpu = item.cpuPercent, cpu >= 50 {
            return "\(Int(cpu.rounded()))% CPU"
        }
        return item.formattedImpact
    }

    private var metricColor: Color {
        if item.isUnresponsive || (item.cpuPercent ?? 0) >= 80 {
            return Color(nsColor: .systemOrange)
        }
        return .secondary
    }

    var body: some View {
        HStack(spacing: 8) {
            appIcon

            Text(item.title)
                .font(.callout)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            Text(metricText)
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(metricColor)

            Button("Quit", action: onQuit)
                .controlSize(.mini)
                .buttonStyle(.bordered)
        }
    }

    @ViewBuilder
    private var appIcon: some View {
        if let nsImage = AppIconResolver.shared.icon(for: item) {
            Image(nsImage: nsImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 18, height: 18)
                .cornerRadius(4)
        } else {
            Image(systemName: "app.dashed")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .frame(width: 18, height: 18)
        }
    }
}

// MARK: - Attention / Delta Callout

private struct PopoverCalloutView: View {
    let highlight: AttentionHighlight?
    let delta: ScanDelta?
    let onOpenHighlight: (AttentionHighlight) -> Void
    let onOpenDelta: () -> Void

    var body: some View {
        if let highlight {
            let tint: Color = highlight.severity == .critical
                ? Color(nsColor: .systemRed)
                : Color(nsColor: .systemOrange)
            let symbol = highlight.severity == .critical
                ? "exclamationmark.triangle.fill"
                : "exclamationmark.circle.fill"

            calloutButton(
                symbol: symbol,
                tint: tint,
                text: highlight.title,
                trailing: highlight.impactLabel.isEmpty ? nil : highlight.impactLabel
            ) {
                onOpenHighlight(highlight)
            }
        } else if let delta {
            calloutButton(
                symbol: "arrow.triangle.2.circlepath",
                tint: Color.accentColor,
                text: delta.headline,
                trailing: nil,
                action: onOpenDelta
            )
        }
    }

    private func calloutButton(
        symbol: String,
        tint: Color,
        text: String,
        trailing: String?,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)

                Text(text)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)

                if let trailing {
                    Text(trailing)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(tint)
                        .lineLimit(1)
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Footer

private struct PopoverFooterView: View {
    let isBusy: Bool
    let onOpenDashboard: () -> Void
    let onAnalyze: () -> Void
    let onQuitApp: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button("Open Dashboard", action: onOpenDashboard)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .keyboardShortcut("d")

            Button("Analyze", action: onAnalyze)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isBusy)
                .keyboardShortcut("r")

            Spacer(minLength: 4)

            Button("Quit", action: onQuitApp)
                .buttonStyle(.borderless)
                .controlSize(.small)
                .foregroundStyle(.secondary)
                .keyboardShortcut("q")
        }
    }
}
