import Foundation

/// Pure presentation rules for the menu bar popover and status label.
///
/// Kept outside the view so the status dot and label can be unit-tested and
/// remain consistent with `AttentionSummary`.
enum MenuStatus {
    static func dot(
        isScanning: Bool,
        isApplying: Bool,
        report: ScanReport?,
        items: [ScanItem]? = nil
    ) -> String {
        if isScanning || isApplying { return "🟠" }
        guard let report else { return "⚪️" }

        let summary = AttentionSummary.make(report: report, items: items)
        if summary.hasCritical { return "🔴" }
        if summary.hasWarning { return "🟠" }
        return "🟢"
    }

    static func text(
        isScanning: Bool,
        isApplying: Bool,
        report: ScanReport?,
        items: [ScanItem]? = nil
    ) -> String {
        if isScanning { return "Analyzing…" }
        if isApplying { return "Applying…" }
        guard let report else { return "Ready to analyze" }

        let summary = AttentionSummary.make(report: report, items: items)
        if summary.attentionCount > 0 {
            let noun = summary.attentionCount == 1 ? "item needs" : "items need"
            return "\(summary.attentionCount) \(noun) attention"
        }
        if summary.safeCleanableBytes >= 1_000_000_000 {
            return "All clear · \(formatDisk(summary.safeCleanableBytes)) safe to clean"
        }
        return "All clear"
    }

    static func analyzeLabel(isScanning: Bool, isApplying: Bool) -> String {
        if isScanning { return "Analyzing…" }
        if isApplying { return "Applying…" }
        return "Run Analysis"
    }

    private static func formatDisk(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

/// Presentation rules for the dashboard header.
enum DashboardPresentation {
    /// While no report exists the first-run screen owns the only primary
    /// action, so the header hides its own Analyze button.
    static func showsHeaderAnalyze(report: ScanReport?) -> Bool {
        report != nil
    }
}
