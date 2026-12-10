import AppKit
import SwiftUI

struct ItemRow: View {
    let item: ScanItem
    let isSelected: Bool
    let canSelect: Bool
    let showsCategory: Bool
    let isChild: Bool
    let hasChildren: Bool
    let isExpanded: Bool
    let onToggleExpanded: () -> Void
    let onToggle: () -> Void
    let quickActionTitle: String?
    let onQuickAction: (() -> Void)?
    /// True while a scan or an action batch is running. Selection and quick
    /// actions are disabled so a stale row cannot be acted on twice; Finder
    /// reveal and copy stay enabled.
    let controlsDisabled: Bool
    let onIgnore: (() -> Void)?

    @StateObject private var hover = HoverModel()
    @State private var showsDetails = false

    init(
        item: ScanItem,
        isSelected: Bool,
        canSelect: Bool,
        showsCategory: Bool,
        isChild: Bool,
        hasChildren: Bool,
        isExpanded: Bool,
        onToggleExpanded: @escaping () -> Void,
        onToggle: @escaping () -> Void,
        quickActionTitle: String?,
        onQuickAction: (() -> Void)?,
        controlsDisabled: Bool,
        onIgnore: (() -> Void)? = nil
    ) {
        self.item = item
        self.isSelected = isSelected
        self.canSelect = canSelect
        self.showsCategory = showsCategory
        self.isChild = isChild
        self.hasChildren = hasChildren
        self.isExpanded = isExpanded
        self.onToggleExpanded = onToggleExpanded
        self.onToggle = onToggle
        self.quickActionTitle = quickActionTitle
        self.onQuickAction = onQuickAction
        self.controlsDisabled = controlsDisabled
        self.onIgnore = onIgnore
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            selectionControl
                .frame(width: 18, alignment: .leading)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 4) {
                titleLine
                detailLine
                warningLine
                metadataLine
                if showsDetails {
                    technicalDrawer
                }
            }
        }
        .padding(.vertical, 11)
        .padding(.horizontal, 10)
        .padding(.leading, isChild ? 26 : 0)
        .background(rowBackground, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(alignment: .leading) { riskRail }
        .contentShape(Rectangle())
        .onHover { hover.isHovered = $0 }
        .contextMenu { contextMenuItems }
    }

    // MARK: - Context Menu

    @ViewBuilder
    private var contextMenuItems: some View {
        if let url = item.revealURL {
            Button("Show in Finder") { FinderReveal.show(url) }
            Divider()
        }

        if item.category == .processes {
            Button("Open in Activity Monitor") { ActivityMonitor.open() }
            Divider()
        }

        if let onIgnore {
            Button("Ignore this item", action: onIgnore)
            Divider()
        }

        Button("Copy Evidence") { copy(item.evidence) }
        Button("Copy Summary") { copy("\(item.title) — \(item.detail)") }
    }

    // MARK: - Lines

    private var titleLine: some View {
        HStack(alignment: .center, spacing: 7) {
            if hasChildren {
                Button(action: onToggleExpanded) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isExpanded ? "Hide individual processes" : "Show individual processes")
                .accessibilityLabel(isExpanded ? "Collapse processes" : "Expand processes")
            }

            rowIcon

            Text(item.title)
                .font(.system(size: isChild ? 13 : 14, weight: .medium))
                .lineLimit(1)

            Spacer(minLength: 8)

            trailingActionButton

            if let cpu = item.cpuPercent, cpu >= 5 {
                Text("\(Int(cpu.rounded()))% CPU")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(cpu >= 80 ? Color(nsColor: .systemOrange) : Color.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        (cpu >= 80 ? Color(nsColor: .systemOrange).opacity(0.14) : Color.primary.opacity(0.06)),
                        in: Capsule()
                    )
                    .lineLimit(1)
            }

            Text(item.formattedImpact)
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(minWidth: 70, alignment: .trailing)
                .accessibilityIdentifier("row.impact.\(item.title)")
        }
    }

    @ViewBuilder
    private var rowIcon: some View {
        if let nsImage = AppIconResolver.shared.icon(for: item) {
            Image(nsImage: nsImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 22, height: 22)
                .accessibilityHidden(!showsCategory)
                .accessibilityLabel(showsCategory ? item.category.title : "")
        } else {
            Image(systemName: item.category.symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .background(
                    Color.primary.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                )
                .accessibilityHidden(!showsCategory)
                .accessibilityLabel(showsCategory ? item.category.title : "")
        }
    }

    @ViewBuilder
    private var trailingActionButton: some View {
        if let quickActionTitle, let onQuickAction, !isChild {
            Button(quickActionTitle, action: onQuickAction)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(controlsDisabled)
        } else if !canSelect, quickActionTitle == nil, let url = item.revealURL, !isChild {
            Button("Reveal in Finder") {
                FinderReveal.show(url)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    @ViewBuilder
    private var detailLine: some View {
        if showsDetail {
            Text(item.detail)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .help(item.detail)
        }
    }

    /// Cache rows all share the same boilerplate sentence, which is already in
    /// the page description. Hide only that sentence so a future item-specific
    /// detail still shows up.
    private var showsDetail: Bool {
        if item.category == .caches && item.detail.hasPrefix("Recreatable cache data.") {
            return false
        }
        return !item.detail.isEmpty
    }

    @ViewBuilder
    private var warningLine: some View {
        if let warning = item.warning {
            Label(warning, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var metadataLine: some View {
        HStack(spacing: 8) {
            if let path = compactPath {
                Text(path)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(item.revealURL?.path ?? path)
            }

            if let confidence = item.leftoverConfidence {
                Text(confidence.label)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(confidenceTint(confidence))
                    .lineLimit(1)
                    .layoutPriority(1)
                    .help(confidenceHelp(confidence))
                    .accessibilityIdentifier("row.confidence.\(item.title)")
            }

            Button {
                showsDetails.toggle()
            } label: {
                Label("Details", systemImage: "info.circle")
                    .font(.system(size: 11.5))
                    .foregroundStyle(showsDetails ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)
            .layoutPriority(1)
            .help(showsDetails ? "Hide technical details" : "Show technical details")
            .accessibilityIdentifier("row.details.\(item.title)")

            Spacer(minLength: 8)

            // Keep the status label aligned with the impact value above.
            Text(item.displayStatusLabel)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(statusLabelTint)
                .lineLimit(1)
                .layoutPriority(1)
                .accessibilityIdentifier("row.risk.\(item.title)")
        }
    }

    private var technicalDrawer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !item.evidence.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Source / Command")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    Text(item.evidence)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let path = item.revealURL?.path, path != item.evidence {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Path")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    Text(path)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if item.canBeChanged {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Action Preview")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    Text(ActionExecutor.preview(for: item))
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 10) {
                Button("Copy Evidence") {
                    copy(item.evidence)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                if let onIgnore {
                    Button("Ignore item", action: onIgnore)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }

                Spacer(minLength: 0)
            }
            .padding(.top, 2)
        }
        .padding(10)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
        )
        .padding(.top, 2)
    }

    private var compactPath: String? {
        guard let url = item.revealURL else { return nil }
        return Self.abbreviateHome(url.path)
    }

    private static func abbreviateHome(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        guard !home.isEmpty, path.hasPrefix(home + "/") else { return path }
        return "~" + String(path.dropFirst(home.count))
    }

    // MARK: - Selection

    @ViewBuilder
    private var selectionControl: some View {
        if canSelect {
            Button(action: onToggle) {
                Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                    .font(.system(size: 14))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(controlsDisabled)
            .accessibilityIdentifier("row.select.\(item.title)")
            .accessibilityLabel(
                isSelected
                    ? "Deselect \(item.title), \(accessibilityRisk)"
                    : "Select \(item.title), \(accessibilityRisk)"
            )
            .help(isSelected ? "Deselect" : "Select")
        } else {
            Image(systemName: item.requiresAdmin || item.isProtected ? "lock.fill" : "minus")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .frame(width: 18, height: 18)
                .help(helpText)
                .accessibilityLabel(accessibilityText)
        }
    }

    private func confidenceTint(_ confidence: LeftoverConfidence) -> Color {
        switch confidence {
        case .high: return Color(nsColor: .systemGreen)
        case .medium: return Color(nsColor: .systemOrange)
        case .low: return Color.secondary
        }
    }

    private func confidenceHelp(_ confidence: LeftoverConfidence) -> String {
        switch confidence {
        case .high:
            return "No installed app, cask, or receipt matches this folder."
        case .medium:
            return "SiftBar could not read every app location. Confirm the app is gone before removing this folder."
        case .low:
            return "A receipt or vendor identifier relates this folder to an installed app. It is review-only."
        }
    }

    private var accessibilityRisk: String {
        if item.isProtected { return "protected" }
        if item.isInformational { return "informational" }
        return item.risk.label.lowercased()
    }

    private var helpText: String {
        if item.isProtected {
            return "Protected system process. SiftBar will not quit it; open Activity Monitor for details."
        }
        if item.requiresAdmin {
            return "Requires administrator rights. SiftBar will not change it."
        }
        return "SiftBar will not change this item."
    }

    private var accessibilityText: String {
        if item.isProtected { return "Protected system process" }
        return item.requiresAdmin ? "Requires administrator rights" : "Not changeable"
    }

    private var statusLabelTint: Color {
        if item.risk == .dangerous && !item.isProtected {
            return Color(nsColor: .systemRed)
        }
        if item.isUnresponsive || (item.cpuPercent ?? 0) >= 80 {
            return Color(nsColor: .systemOrange)
        }
        return Color.secondary
    }

    /// The risk rail is the row's at-a-glance signal. It is decorative: the
    /// status label stays in the metadata line and in the selection label, so
    /// nothing is conveyed by color alone.
    private var riskRail: some View {
        RoundedRectangle(cornerRadius: 2, style: .continuous)
            .fill(railColor)
            .frame(width: 3)
            .padding(.vertical, 7)
            .accessibilityHidden(true)
    }

    private var railColor: Color {
        if item.isProtected || item.isInformational {
            return Color(nsColor: .tertiaryLabelColor)
        }
        if item.risk == .dangerous {
            return Color(nsColor: .systemRed)
        }
        if item.category == .processes {
            let highCPU = (item.cpuPercent ?? 0) >= 80
            return (item.isUnresponsive || highCPU)
                ? Color(nsColor: .systemOrange)
                : Color(nsColor: .tertiaryLabelColor)
        }
        if !item.canBeChanged {
            return Color(nsColor: .tertiaryLabelColor)
        }

        switch item.risk {
        case .safe: return Color(nsColor: .systemGreen)
        case .caution: return Color(nsColor: .systemOrange)
        case .dangerous: return Color(nsColor: .systemRed)
        }
    }

    private var rowBackground: Color {
        if isSelected { return Color.accentColor.opacity(0.12) }
        if hover.isHovered { return Color.primary.opacity(0.045) }
        return .clear
    }

    private func copy(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }
}

extension ScanItem {
    /// Human-readable evidence for the row. Trash actions expose their exact
    /// path (with the home folder abbreviated); other rows keep their command
    /// but still abbreviate paths. The full command remains in the
    /// confirmation sheet and in "Copy Evidence".
    var displayEvidence: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let raw = action.targetPath ?? evidence

        guard !home.isEmpty, raw.hasPrefix(home + "/") else { return raw }
        return "~" + String(raw.dropFirst(home.count))
    }
}

/// `@State` is a macro in recent SwiftUI SDKs; using `@StateObject` keeps the
/// direct-`swiftc` build working with Command Line Tools only.
private final class HoverModel: ObservableObject {
    @Published var isHovered = false
}

/// Opens a folder in Finder, or reveals and selects a file.
enum FinderReveal {
    static func show(_ url: URL) {
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)

        if exists && isDirectory.boolValue && url.pathExtension.lowercased() != "app" {
            NSWorkspace.shared.open(url)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}

/// Protected processes cannot be quit from SiftBar. Activity Monitor is the
/// right place to inspect them, so the row offers that instead of a dead end.
enum ActivityMonitor {
    static func open() {
        let url = URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")
        NSWorkspace.shared.open(url)
    }
}

extension Risk {
    var tint: Color {
        switch self {
        case .safe: return Color(nsColor: .systemGreen)
        case .caution: return Color(nsColor: .systemOrange)
        case .dangerous: return Color(nsColor: .systemRed)
        }
    }

    /// Highest risk first, so the list reads as a triage queue.
    var sortRank: Int {
        switch self {
        case .dangerous: return 0
        case .caution: return 1
        case .safe: return 2
        }
    }
}
