import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

struct DashboardView: View {
    @EnvironmentObject private var appState: AppState
    @StateObject private var page = ReviewPageModel()
    @StateObject private var filter = ReviewFilterModel()
    @StateObject private var actions = ReviewActionModel()
    @StateObject private var expanded = ExpansionModel()
    @StateObject private var history = HistoryPanelModel()
    @StateObject private var searchFocus = SearchFocusModel()
    @StateObject private var uninstaller = AppUninstallerModel()
    /// Advanced disk information starts collapsed every time the page opens.
    /// It is intentionally not persisted: a previous deep dive should not make
    /// the next visit dense.
    @State private var showDiskDetails = false
    @State private var showTechnicalDetails = false
    @State private var showsIgnoredSheet = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 220)

            Divider()

            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(minWidth: 900, minHeight: 600)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { keyboardShortcuts }
        .sheet(isPresented: $actions.isConfirming) {
            ActionConfirmationView(
                items: actions.pending,
                isRunning: actions.isRunning,
                onCancel: { actions.cancelConfirmation() },
                onConfirm: { confirmActions() }
            )
        }
        .sheet(isPresented: $history.isPresented) {
            HistoryView(records: history.records) {
                history.isPresented = false
            }
        }
        .sheet(isPresented: $showsIgnoredSheet) {
            IgnoredItemsView(
                items: appState.ignoredItems,
                onRestore: { key in appState.unignore(key: key) },
                onRestoreAll: { appState.clearIgnored() },
                onClose: { showsIgnoredSheet = false }
            )
        }
        .sheet(isPresented: $appState.isAccessSheetPresented, onDismiss: {
            appState.accessSheetDidDismiss()
        }) {
            AccessOnboardingView(state: appState)
        }
        .onAppear { handleOnAppear() }
        .onChange(of: appState.requestedSection) { _ in handlePendingNavigation() }
        .onChange(of: page.section) { _ in resetViewStateOnNavigation() }
        .onChange(of: page.storageTab) { _ in resetSubTabState() }
        .onChange(of: page.startupTab) { _ in resetSubTabState() }
        .onReceive(NotificationCenter.default.publisher(for: .siftBarShowHistory)) { _ in
            history.show()
        }
        .onReceive(NotificationCenter.default.publisher(for: .siftBarFocusSearch)) { _ in
            searchFocus.focus()
        }
        .onReceive(NotificationCenter.default.publisher(for: .siftBarExportReport)) { _ in
            exportReport()
        }
    }

    private var keyboardShortcuts: some View {
        VStack {
            Button("") { Task { await appState.analyze() } }
                .keyboardShortcut("r", modifiers: .command)

            Button("") { history.show() }
                .keyboardShortcut("y", modifiers: .command)

            Button("") { searchFocus.focus() }
                .keyboardShortcut("f", modifiers: .command)

            Button("") { exportReport() }
                .keyboardShortcut("e", modifiers: .command)
                .disabled(appState.report == nil)
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    private func handleOnAppear() {
        #if SIFTBAR_DEMO
        if CommandLine.arguments.contains("--demo") {
            uninstaller.configureDemoMode(true)
        }
        #endif

        appState.presentAccessSheetIfNeeded()
        handlePendingNavigation()

        #if SIFTBAR_DEMO
        let arguments = CommandLine.arguments
        if arguments.contains("--demo-result") {
            actions.loadDemoReports()
        }
        if arguments.contains("--demo-refresh") {
            Task {
                await appState.refreshQuickly()
                await appState.refreshInBackground()
            }
        }
        if arguments.contains("--demo-confirmation"),
           let item = appState.report?.items.first(where: {
               $0.category == .caches && $0.canBeChanged
           }) {
            actions.beginConfirmation(with: [item])
        }

        if let index = arguments.firstIndex(of: "--demo-page"),
           index + 1 < arguments.count,
           let target = AppSection.fromDemoArgument(arguments[index + 1]) {
            page.section = target.section
            if let storageTab = target.storageTab {
                page.storageTab = storageTab
            }
            if let startupTab = target.startupTab {
                page.startupTab = startupTab
            }
        }
        if arguments.contains("--demo-details") || arguments.contains("--demo-system-other") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                showDiskDetails = true
            }
        }
        #endif
    }

    private func handlePendingNavigation() {
        guard let section = appState.requestedSection else { return }
        page.section = section
        if let storageTab = appState.requestedStorageTab {
            page.storageTab = storageTab
        }
        if let startupTab = appState.requestedStartupTab {
            page.startupTab = startupTab
        }
        if let item = appState.requestedQuickConfirmItem {
            actions.beginConfirmation(with: [item])
        }
        appState.clearNavigationRequest()
    }

    private func resetViewStateOnNavigation() {
        actions.clear()
        expanded.clear()
        showDiskDetails = false
        showTechnicalDetails = false
        filter.confidence = nil
    }

    private func resetSubTabState() {
        actions.clear()
        expanded.clear()
        filter.confidence = nil
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(selection: $page.section) {
                sidebarRow(.overview)

                Section {
                    ForEach(Self.manageSections) { section in
                        sidebarRow(section)
                    }
                } header: {
                    Text("Manage")
                        .font(.system(size: 12.5, weight: .semibold))
                }
            }
            .listStyle(.sidebar)

            Divider()

            sidebarFooter
        }
    }

    private static let manageSections: [AppSection] = [
        .storage,
        .activity,
        .startup,
        .apps
    ]

    private func sidebarRow(_ section: AppSection) -> some View {
        let count = AppSection.badgeCount(
            for: section,
            items: activeItems,
            report: appState.report
        )
        return Label(section.title, systemImage: section.symbol)
            .font(.system(size: 14))
            .badge(badge(count))
            .tag(section)
            .contentShape(Rectangle())
            .accessibilityIdentifier("sidebar.\(section.rawValue)")
            .onTapGesture { page.section = section }
    }

    private var sidebarFooter: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "lock.shield")
                    .accessibilityHidden(true)

                Text("Read-only by default")
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)

            if !appState.ignoredItems.isEmpty {
                Button("Ignored (\(appState.ignoredItems.count))") {
                    showsIgnoredSheet = true
                }
                .buttonStyle(.link)
                .font(.system(size: 12))
                .accessibilityIdentifier("sidebar.ignored")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private func badge(_ count: Int) -> Text? {
        count > 0 ? Text("\(count)") : nil
    }

    // MARK: - Detail

    private var detail: some View {
        VStack(alignment: .leading, spacing: 0) {
            pageHeader
                .padding(.horizontal, 24)

            if appState.scanPresentation == .workspace {
                ScanWorkspaceView(
                    progress: appState.scanProgress,
                    onStop: { appState.cancelScan() }
                )
            } else {
                if appState.scanPresentation == .slim {
                    ScanProgressLine(progress: appState.scanProgress)
                        .padding(.horizontal, 24)
                        .padding(.top, 8)
                }

                if appState.scanPresentation == .banner {
                    ScanProgressBanner(
                        progress: appState.scanProgress,
                        onStop: { appState.cancelScan() }
                    )
                    .padding(.horizontal, 24)
                    .padding(.top, 12)
                }

                detailBody
            }
        }
        .padding(.top, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(
            reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85),
            value: actions.reports.count
        )
    }

    @ViewBuilder
    private var detailBody: some View {
        if page.section == .apps {
            appsBody
        } else if let report = appState.report {
            switch page.section {
            case .overview:
                overviewBody(report)
            case .storage:
                storageBody(report)
            case .activity:
                activityBody(report)
            case .startup:
                startupBody(report)
            case .apps:
                EmptyView()
            }
        } else {
            firstRunView
                .padding(.horizontal, 24)
        }
    }

    private func overviewBody(_ report: ScanReport) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if !actions.reports.isEmpty {
                    resultCard
                        .padding(.horizontal, 24)
                        .padding(.top, 12)
                }

                OverviewView(
                    report: report,
                    activeItems: activeItems,
                    includesProtectedFolders: appState.includesProtectedFolders,
                    delta: appState.isDeltaDismissed ? nil : appState.scanDelta,
                    onDismissDelta: { appState.dismissDelta() },
                    onNavigate: { section, storageTab, startupTab in
                        page.section = section
                        if let storageTab { page.storageTab = storageTab }
                        if let startupTab { page.startupTab = startupTab }
                    },
                    onQuickAction: { item in
                        guard !isBusy else { return }
                        actions.beginConfirmation(with: [item])
                    },
                    onOpenTrash: { openTrash() }
                )
                .padding(.horizontal, 24)
                .opacity(appState.scanPresentation == .banner ? 0.45 : 1)
                .allowsHitTesting(appState.scanPresentation != .banner)
            }
        }
        .frame(maxHeight: .infinity)
        .accessibilityIdentifier("page.scroll")
    }

    private func storageBody(_ report: ScanReport) -> some View {
        let diskSummary = DiskSpaceSummary.make(
            items: activeItems,
            disk: report.disk,
            includesProtectedFolders: appState.includesProtectedFolders
        )
        let items = visibleItems

        return VStack(alignment: .leading, spacing: 0) {
            statStrip(for: storageStats(report, summary: diskSummary))
                .padding(.horizontal, 24)
                .padding(.top, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    diskCard(report, summary: diskSummary)
                        .padding(.horizontal, 24)
                        .padding(.top, 12)

                    if diskSummary.trashBytes >= 100_000_000 {
                        trashCallout(bytes: diskSummary.trashBytes)
                            .padding(.horizontal, 24)
                            .padding(.top, 10)
                    }

                    if !actions.reports.isEmpty {
                        resultCard
                            .padding(.horizontal, 24)
                            .padding(.top, 12)
                    }

                    Picker("Storage", selection: $page.storageTab) {
                        ForEach(StorageTab.allCases) { tab in
                            Text(tab.title).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .accessibilityIdentifier("storage.tab")
                    .padding(.horizontal, 24)
                    .padding(.top, 14)

                    filterRow(
                        showConfidence: page.storageTab == .leftovers,
                        showSort: false,
                        showSelect: page.storageTab != .largeItems
                    )
                    .padding(.horizontal, 24)

                    sectionContent(items: items, sorted: sortedForReview(items))
                        .padding(.horizontal, 24)
                        .opacity(appState.scanPresentation == .banner ? 0.45 : 1)
                        .allowsHitTesting(appState.scanPresentation != .banner)
                }
                .padding(.bottom, 8)
            }
            .frame(maxHeight: .infinity)
            .accessibilityIdentifier("page.scroll")

            if page.storageTab != .largeItems {
                actionBar(for: items)
            }
        }
    }

    private func activityBody(_ report: ScanReport) -> some View {
        let items = visibleItems
        let sorted = sortedActivityItems(items)

        return VStack(alignment: .leading, spacing: 0) {
            statStrip(for: activityStats(report))
                .padding(.horizontal, 24)
                .padding(.top, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    memoryCard(report)
                        .padding(.horizontal, 24)
                        .padding(.top, 12)

                    if !actions.reports.isEmpty {
                        resultCard
                            .padding(.horizontal, 24)
                            .padding(.top, 12)
                    }

                    filterRow(
                        showConfidence: false,
                        showSort: true,
                        showSelect: true
                    )
                    .padding(.horizontal, 24)

                    sectionContent(items: items, sorted: sorted)
                        .padding(.horizontal, 24)
                        .opacity(appState.scanPresentation == .banner ? 0.45 : 1)
                        .allowsHitTesting(appState.scanPresentation != .banner)
                }
                .padding(.bottom, 8)
            }
            .frame(maxHeight: .infinity)
            .accessibilityIdentifier("page.scroll")

            actionBar(for: items)
        }
    }

    private func startupBody(_ report: ScanReport) -> some View {
        let items = visibleItems

        return VStack(alignment: .leading, spacing: 0) {
            statStrip(for: startupStats(report))
                .padding(.horizontal, 24)
                .padding(.top, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !actions.reports.isEmpty {
                        resultCard
                            .padding(.horizontal, 24)
                            .padding(.top, 12)
                    }

                    Picker("Startup", selection: $page.startupTab) {
                        ForEach(StartupTab.allCases) { tab in
                            Text(tab.title).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .accessibilityIdentifier("startup.tab")
                    .padding(.horizontal, 24)
                    .padding(.top, 14)

                    filterRow(
                        showConfidence: false,
                        showSort: false,
                        showSelect: true
                    )
                    .padding(.horizontal, 24)

                    sectionContent(items: items, sorted: sortedForReview(items))
                        .padding(.horizontal, 24)
                        .opacity(appState.scanPresentation == .banner ? 0.45 : 1)
                        .allowsHitTesting(appState.scanPresentation != .banner)
                }
                .padding(.bottom, 8)
            }
            .frame(maxHeight: .infinity)
            .accessibilityIdentifier("page.scroll")

            actionBar(for: items)
        }
    }

    private var appsBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !actions.reports.isEmpty {
                resultCard
                    .padding(.horizontal, 24)
                    .padding(.top, 12)
            }

            AppUninstallerView(
                model: uninstaller,
                controlsDisabled: isBusy,
                searchFocusToken: searchFocus.token,
                onRequestUninstall: { items in
                    guard !isBusy else { return }
                    actions.beginConfirmation(with: items)
                },
                onQuitRunningApp: { app in
                    guard !isBusy else { return }
                    quitRunningApp(app)
                }
            )
            .padding(.top, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private func sectionContent(items: [ScanItem], sorted: [ScanItem]) -> some View {
        if items.isEmpty {
            if filter.isActive {
                noResultsState
                    .padding(.vertical, 28)
            } else {
                emptySectionState
                    .padding(.vertical, 28)
            }
        } else {
            itemList(sorted)
        }
    }

    private var pageHeader: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 12) {
                Text(page.section.title)
                    .font(.system(size: 24, weight: .semibold))

                Spacer(minLength: 12)

                if appState.report != nil {
                    Button {
                        exportReport()
                    } label: {
                        Label("Export", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.bordered)
                    .help("Export the current report as Markdown (⌘E)")
                    .accessibilityIdentifier("header.export")
                }

                Button {
                    history.show()
                } label: {
                    Label("History", systemImage: "clock.arrow.circlepath")
                }
                .buttonStyle(.bordered)
                .help("Show action history (⌘Y)")
                .accessibilityIdentifier("header.history")

                // The first-run screen owns the only primary action while no
                // report exists; showing both would duplicate the button.
                if DashboardPresentation.showsHeaderAnalyze(report: appState.report) {
                    Button {
                        Task { await appState.analyze() }
                    } label: {
                        Label(analyzeLabel, systemImage: "magnifyingglass")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isBusy || appState.isScanning)
                    .accessibilityIdentifier("header.analyze")
                }
            }

            Text(page.section.description)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            let showsHeaderStatus = appState.errorMessage != nil
                || appState.scanPresentation == .slim
                || (appState.scanPresentation == .none
                    && (appState.isScanning || appState.lastDuration != nil))

            if showsHeaderStatus {
                HStack(spacing: 5) {
                    if appState.isScanning && appState.scanPresentation == .none {
                        ProgressView()
                            .controlSize(.mini)
                    }

                    Text(appState.errorMessage ?? appState.status)
                        .font(.caption)
                        .foregroundStyle(appState.errorMessage == nil ? Color.secondary : Color.red)
                        .lineLimit(1)
                }
                .padding(.top, 1)
            }
        }
    }

    private func filterRow(showConfidence: Bool, showSort: Bool, showSelect: Bool) -> some View {
        HStack(spacing: 10) {
            SearchField(text: $filter.searchText, placeholder: "Search", focusToken: searchFocus.token)
                .frame(width: 240, height: 22)

            Picker("Risk", selection: $filter.risk) {
                Text("All risks").tag(Risk?.none)

                ForEach(Risk.allCases, id: \.rawValue) { risk in
                    Text("\(risk.label) (\(count(of: risk)))").tag(Risk?.some(risk))
                }
            }
            .labelsHidden()
            .frame(width: 135)
            .accessibilityIdentifier("filter.risk")

            if showConfidence {
                Picker("Confidence", selection: $filter.confidence) {
                    Text("All confidence").tag(LeftoverConfidence?.none)

                    ForEach(LeftoverConfidence.allCases, id: \.rawValue) { confidence in
                        Text("\(confidence.shortLabel) (\(confidenceCount(confidence)))")
                            .tag(LeftoverConfidence?.some(confidence))
                    }
                }
                .labelsHidden()
                .frame(width: 145)
                .accessibilityIdentifier("filter.confidence")
            }

            if showSort {
                Picker("Sort", selection: $page.activitySort) {
                    ForEach(ActivitySort.allCases) { sort in
                        Text("Sort: \(sort.title)").tag(sort)
                    }
                }
                .labelsHidden()
                .frame(width: 135)
                .accessibilityIdentifier("activity.sort")
            }

            if showSelect {
                Menu("Select") {
                    Button("None") { actions.clear() }
                    Button("All Changeable") { actions.selectAll(flattened(visibleItems)) }
                    Button("Needs Review") { actions.selectNeedingReview(flattened(visibleItems)) }
                }
                .frame(width: 80)
                .disabled(isBusy)
                .accessibilityIdentifier("filter.select")
            }

            Spacer(minLength: 0)

            if filter.isActive {
                Button("Reset") { filter.reset() }
                    .buttonStyle(.link)
                    .accessibilityIdentifier("filter.reset")
            }
        }
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    private func itemList(_ items: [ScanItem]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            rows(items)
        }
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func rows(_ items: [ScanItem]) -> some View {
        let showsCategory = page.section == .startup && page.startupTab == .all
        let display = displayRows(items)

        ForEach(Array(display.enumerated()), id: \.element.id) { index, row in
            ItemRow(
                item: row.item,
                isSelected: actions.isSelected(row.item),
                canSelect: row.item.canBeChanged,
                showsCategory: showsCategory && !row.isChild,
                isChild: row.isChild,
                hasChildren: !row.item.children.isEmpty,
                isExpanded: expanded.contains(row.item.id),
                onToggleExpanded: { expanded.toggle(row.item.id) },
                onToggle: {
                    guard !isBusy else { return }
                    actions.toggle(row.item)
                },
                quickActionTitle: quickActionTitle(for: row.item, isChild: row.isChild),
                onQuickAction: { performQuickAction(for: row.item, isChild: row.isChild) },
                controlsDisabled: isBusy,
                onIgnore: row.isChild ? nil : { appState.ignore(row.item) }
            )

            if index < display.count - 1 {
                Hairline()
                    .padding(.leading, row.isChild ? 66 : 40)
            }
        }
    }

    private func displayRows(_ items: [ScanItem]) -> [DisplayRow] {
        items.flatMap { item -> [DisplayRow] in
            var rows = [DisplayRow(item: item, isChild: false)]

            if expanded.contains(item.id) {
                rows.append(contentsOf: item.children.map { DisplayRow(item: $0, isChild: true) })
            }

            return rows
        }
    }

    private func flattened(_ items: [ScanItem]) -> [ScanItem] {
        items.flatMap { item in
            guard expanded.contains(item.id) else { return [item] }
            return [item] + item.children
        }
    }

    private func quickActionTitle(for item: ScanItem, isChild: Bool) -> String? {
        guard !isChild else { return nil }
        if item.isProtected { return "Activity Monitor" }
        if item.category == .disk && item.title == "Startup disk" && item.risk != .safe { return "Review caches" }
        if item.category == .memory && item.risk != .safe { return "Open Processes" }
        if isBusy { return nil }
        guard item.canBeChanged else { return nil }

        switch item.action {
        case .killProcess:
            return "Quit"
        case .trashLeftover:
            return "Review"
        case .deleteSimulator, .deleteUnavailableSimulators:
            return "Delete"
        default:
            return nil
        }
    }

    private func performQuickAction(for item: ScanItem, isChild: Bool) {
        guard !isChild else { return }

        if item.isProtected {
            ActivityMonitor.open()
        } else if item.category == .disk && item.title == "Startup disk" && item.risk != .safe {
            page.section = .storage
            page.storageTab = .cleanable
        } else if item.category == .memory && item.risk != .safe {
            page.section = .activity
        } else {
            guard !isBusy else { return }
            actions.beginConfirmation(with: [item])
        }
    }

    private func sortedForReview(_ items: [ScanItem]) -> [ScanItem] {
        ReviewOrdering.sorted(items)
    }

    private func sortedActivityItems(_ items: [ScanItem]) -> [ScanItem] {
        items.sorted { lhs, rhs in
            switch page.activitySort {
            case .memory:
                if lhs.isProtected != rhs.isProtected { return !lhs.isProtected }
                let left = lhs.impactBytes ?? -1
                let right = rhs.impactBytes ?? -1
                if left != right { return left > right }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending

            case .cpu:
                if lhs.isProtected != rhs.isProtected { return !lhs.isProtected }
                let leftCPU = lhs.cpuPercent ?? -1
                let rightCPU = rhs.cpuPercent ?? -1
                if leftCPU != rightCPU { return leftCPU > rightCPU }
                let leftMem = lhs.impactBytes ?? -1
                let rightMem = rhs.impactBytes ?? -1
                if leftMem != rightMem { return leftMem > rightMem }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending

            case .name:
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
        }
    }

    @ViewBuilder
    private func actionBar(for visible: [ScanItem]) -> some View {
        let items = flattened(visible)
        let changeable = items.filter(\.canBeChanged)
        let selected = items.filter { actions.isSelected($0) }

        if !changeable.isEmpty {
            HStack(spacing: 12) {
                if actions.isRunning {
                    ProgressView()
                        .controlSize(.small)
                }

                Text(selected.isEmpty
                     ? "\(changeable.count) \(changeable.count == 1 ? "item" : "items") can be changed"
                     : "\(selected.count) of \(changeable.count) selected")
                    .font(.callout)
                    .foregroundStyle(selected.isEmpty ? Color.secondary : Color.primary)
                    .accessibilityIdentifier("action-bar.status")

                Spacer(minLength: 8)

                if !selected.isEmpty {
                    Button("Deselect") { actions.clear() }
                        .buttonStyle(.link)
                        .accessibilityIdentifier("action-bar.deselect")

                    Button(ActionExecutor.title(for: selected)) {
                        guard !isBusy else { return }
                        actions.beginConfirmation(with: selected)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(actions.isRunning || appState.isScanning)
                    .accessibilityIdentifier("action-bar.apply")
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 10)
            .background(.regularMaterial)
            .overlay(alignment: .top) { Hairline() }
        }
    }

    // MARK: - Stats

    private func statStrip(for stats: [Stat]) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(stats.enumerated()), id: \.offset) { index, stat in
                if index > 0 {
                    Rectangle()
                        .fill(Color(nsColor: .separatorColor))
                        .frame(width: 1, height: 32)
                        .padding(.horizontal, 14)
                }

                StatBlock(stat: stat)
            }
        }
        .padding(.vertical, 10)
        .overlay(alignment: .top) { Hairline() }
        .overlay(alignment: .bottom) { Hairline() }
        .accessibilityElement(children: .contain)
    }

    private func storageStats(_ report: ScanReport, summary: DiskSpaceSummary) -> [Stat] {
        let safeBytes = activeItems
            .filter { $0.category == .caches && !$0.isInformational && $0.canBeChanged && $0.risk == .safe }
            .compactMap(\.impactBytes)
            .reduce(0, +)

        var stats = [
            Stat(
                value: format(report.disk.usedBytes),
                label: "Used",
                tint: diskTint(report.disk),
                help: "Space used on this Mac, including macOS and protected files."
            ),
            Stat(
                value: format(report.disk.importantFreeBytes),
                label: "Free",
                tint: .primary,
                help: "Includes space macOS can free on demand, so it matches System Settings."
            ),
            Stat(
                value: format(safeBytes),
                label: "Safe to clean",
                tint: safeBytes > 0 ? .green : .secondary,
                help: "Caches and unavailable simulators SiftBar can safely clean without losing personal files."
            )
        ]

        if summary.trashBytes >= 100_000_000 {
            stats.append(
                Stat(
                    value: format(summary.trashBytes),
                    label: "Trash",
                    tint: .secondary,
                    help: "Deleted files waiting in your Trash until you empty it in Finder."
                )
            )
        }

        return stats
    }

    private func activityStats(_ report: ScanReport) -> [Stat] {
        let memory = report.memory
        let tint = memoryTint(memory)
        let swap = memory.swapUsedBytes > 0 ? formatMemory(memory.swapUsedBytes) : "None"
        let processCountNote = AppSection.runningProcessCount(in: activeItems)
            .map { " \($0) processes currently running." } ?? ""

        return [
            Stat(
                value: formatMemory(memory.usedBytes),
                label: "Used",
                tint: tint,
                help: "App + wired + compressed, matching Activity Monitor. \(formatMemory(memory.totalBytes)) total.\(processCountNote)"
            ),
            Stat(
                value: memory.hasBreakdown ? formatMemory(memory.appBytes) : "—",
                label: "App memory",
                tint: .primary,
                help: "Memory used by apps and processes, excluding compressed and wired memory."
            ),
            Stat(
                value: memory.hasBreakdown ? formatMemory(memory.compressedBytes) : "—",
                label: "Compressed",
                tint: memory.compressedBytes > 1_500_000_000 ? .orange : .secondary,
                help: "Memory macOS compressed instead of writing it to swap."
            ),
            Stat(
                value: swap,
                label: "Swap",
                tint: memory.swapUsedBytes > 2_000_000_000 ? .orange : .secondary,
                help: "Disk space being used as RAM."
            )
        ]
    }

    private func startupStats(_ report: ScanReport) -> [Stat] {
        let userAgents = AppSection.startupItems(in: activeItems, tab: .userAgents).count
        let services = AppSection.startupItems(in: activeItems, tab: .services).count
        let daemons = AppSection.startupItems(in: activeItems, tab: .systemDaemons).count
        let attention = AppSection.badgeCount(for: .startup, items: activeItems, report: report)

        return [
            Stat(
                value: "\(userAgents + services)",
                label: "Login items",
                tint: .primary,
                help: "\(userAgents) user launch agents and \(services) Homebrew background services."
            ),
            Stat(
                value: "\(attention)",
                label: "Need attention",
                tint: attention > 0 ? .orange : .green,
                help: "Failing or orphaned login agents and non-healthy Homebrew services."
            ),
            Stat(
                value: "\(daemons)",
                label: "System daemons",
                tint: .secondary,
                help: "Read-only system-wide launch daemons requiring administrator rights."
            )
        ]
    }

    // MARK: - Domain cards

    private static let breakdownColors: [Color] = [
        Color(nsColor: .systemBlue),
        Color(nsColor: .systemOrange),
        Color(nsColor: .systemPurple),
        Color(nsColor: .systemTeal),
        Color(nsColor: .systemPink),
        Color(nsColor: .systemIndigo),
        Color(nsColor: .systemYellow),
        Color(nsColor: .systemGray)
    ]

    private func trashCallout(bytes: Int64) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "trash")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            Text("Trash holds \(format(bytes)). Empty the Trash in Finder to reclaim this space.")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)

            Spacer(minLength: 8)

            Button("Open Trash in Finder") {
                openTrash()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityIdentifier("storage.open-trash")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
        )
    }

    private func memoryCard(_ report: ScanReport) -> some View {
        let memory = report.memory
        let used = memory.hasBreakdown
            ? min(memory.appBytes + memory.wiredBytes + memory.compressedBytes, memory.totalBytes)
            : memory.usedBytes
        let remaining = memory.totalBytes > used ? memory.totalBytes - used : 0
        let free = min(memory.freeBytes, remaining)
        let other = remaining - free

        var segments: [BreakdownSegment] = []
        if memory.hasBreakdown {
            segments = [
                BreakdownSegment(name: "App", bytes: Int64(memory.appBytes), color: Self.breakdownColors[0], memoryUnits: true),
                BreakdownSegment(name: "Wired", bytes: Int64(memory.wiredBytes), color: Self.breakdownColors[1], memoryUnits: true),
                BreakdownSegment(name: "Compressed", bytes: Int64(memory.compressedBytes), color: Self.breakdownColors[2], memoryUnits: true),
                BreakdownSegment(name: "Cached & other", bytes: Int64(other), color: Self.breakdownColors[7], memoryUnits: true)
            ]
        } else {
            segments = [
                BreakdownSegment(name: "Used", bytes: Int64(used), color: Self.breakdownColors[0], memoryUnits: true)
            ]
        }
        segments.append(BreakdownSegment(
            name: "Free",
            bytes: Int64(free),
            color: Color(nsColor: .systemGreen).opacity(0.65),
            memoryUnits: true
        ))

        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Memory breakdown")
                    .font(.headline)

                if let count = AppSection.runningProcessCount(in: activeItems) {
                    Text("\(count) processes running")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                Text(memory.pressure.label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(memoryTint(memory))

                Text("\(formatMemory(memory.totalBytes)) total")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if memory.swapUsedBytes > 0 {
                    Text("· swap \(formatMemory(memory.swapUsedBytes))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            BreakdownBar(segments: segments, total: Int64(memory.totalBytes))

            HStack(spacing: 14) {
                ForEach(segments) { segment in
                    BreakdownLegend(segment: segment)
                }

                Spacer(minLength: 0)
            }

            if !memory.hasBreakdown {
                Text("Detailed memory counters were unavailable in this scan. Run Analyze again to refresh them.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
        )
    }

    private func diskCard(_ report: ScanReport, summary: DiskSpaceSummary) -> some View {
        let segments = summary.groups.map { group in
            BreakdownSegment(
                name: group.title,
                bytes: group.isMeasured ? group.bytes : 0,
                color: Self.color(for: group.kind)
            )
        }

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Where your space goes")
                    .font(.system(size: 16, weight: .semibold))

                Spacer(minLength: 8)

                Text("\(format(summary.usedBytes)) of \(format(summary.totalBytes)) used")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            if summary.usedBytes > 0 {
                BreakdownBar(segments: segments, total: summary.usedBytes)
            }

            VStack(alignment: .leading, spacing: 9) {
                ForEach(summary.groups) { group in
                    diskGroupRow(group)
                }
            }

            Button {
                showDiskDetails.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: showDiskDetails ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))

                    Text("Show details")
                        .font(.system(size: 13, weight: .medium))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("disk.details")
            .accessibilityValue(showDiskDetails ? "Expanded" : "Collapsed")

            if showDiskDetails {
                diskDetails(summary, report: report)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: showDiskDetails)
        .padding(16)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
        )
    }

    /// Friendly sub-buckets plus the single, explicitly technical entry point.
    @ViewBuilder
    private func diskDetails(_ summary: DiskSpaceSummary, report: ScanReport) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Button {
                showTechnicalDetails = true
            } label: {
                Label("How SiftBar measured this", systemImage: "info.circle")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.accentColor)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("disk.technical")
            .sheet(isPresented: $showTechnicalDetails) {
                DiskTechnicalDetailsView(report: report)
            }

            ForEach(summary.groups.filter(\.isMeasured)) { group in
                if !group.parts.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(group.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.secondary)

                        ForEach(group.parts) { part in
                            HStack(spacing: 8) {
                                Text(part.title)
                                    .font(.system(size: 13))
                                    .foregroundStyle(.secondary)

                                if let revealPath = part.revealPath {
                                    Button {
                                        let expanded = (revealPath as NSString).expandingTildeInPath
                                        FinderReveal.show(URL(fileURLWithPath: expanded))
                                    } label: {
                                        Image(systemName: "folder")
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .help("Show \(part.title) in Finder")
                                    .accessibilityLabel("Show \(part.title) in Finder")
                                }

                                Spacer(minLength: 8)

                                Text(format(part.bytes))
                                    .font(.system(size: 13).monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .padding(.top, 6)
    }

    @ViewBuilder
    private func diskGroupRow(_ group: DiskSpaceSummary.Group) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle()
                    .fill(Self.color(for: group.kind))
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)

                Text(group.title)
                    .font(.system(size: 14, weight: .medium))

                Spacer(minLength: 8)

                if group.isMeasured {
                    Text(format(group.bytes))
                        .font(.system(size: 14, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text("Not measured")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)

                    Button("Add access") {
                        appState.presentAccessSheet()
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 13))
                    .accessibilityIdentifier("disk.addAccess")
                }
            }

            if group.kind == .system || !group.isMeasured {
                Text(group.detail)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .help(group.detail)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel(for: group))
    }

    private func accessibilityLabel(for group: DiskSpaceSummary.Group) -> String {
        if group.isMeasured {
            return "\(group.title): \(format(group.bytes)). \(group.detail)"
        }
        return "\(group.title): not measured. \(group.detail)"
    }

    private static func color(for kind: DiskSpaceSummary.Kind) -> Color {
        switch kind {
        case .apps: return Color(nsColor: .systemBlue)
        case .files: return Color(nsColor: .systemTeal)
        case .appData: return Color(nsColor: .systemOrange)
        case .system: return Color(nsColor: .systemGray)
        }
    }

    private func diskTint(_ disk: DiskStats) -> Color {
        if disk.usedRatio >= 0.90 { return .red }
        if disk.usedRatio >= 0.80 { return .orange }
        return .primary
    }

    private func memoryTint(_ memory: MemoryStats) -> Color {
        switch memory.pressure {
        case .critical: return .red
        case .warning: return .orange
        case .normal: return .primary
        }
    }

    // MARK: - Result

    private var resultCard: some View {
        let tint: Color = actions.failedCount > 0 ? .orange : .green
        let symbol = actions.failedCount > 0 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"

        let summary = ActionResultSummary.make(
            changedCount: actions.changedCount,
            failedCount: actions.failedCount,
            reportCount: actions.reports.count,
            freedBytes: actions.diskFreedBytes,
            movedBytes: actions.diskMovedBytes,
            memoryBytes: actions.memoryReleasedBytes,
            formatDisk: { format($0) },
            formatMemory: { formatMemory(UInt64($0)) }
        )

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 26))
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(summary.headline)
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                        .accessibilityIdentifier("result.headline")

                    Text(summary.detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                Button("Dismiss") { actions.dismissSummary() }
                    .buttonStyle(.link)
                    .accessibilityIdentifier("result.dismiss")
            }

            if actions.failedCount > 0 {
                HStack(spacing: 14) {
                    Button(actions.showsFailureDetails ? "Hide failure details" : "Show failure details") {
                        actions.showsFailureDetails.toggle()
                    }
                    .buttonStyle(.link)
                    .font(.callout)

                    Button("Retry \(actions.failedItems.count) Failed \(actions.failedItems.count == 1 ? "Item" : "Items")…") {
                        actions.beginRetryOfFailures()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(actions.isRunning)
                }

                if actions.showsFailureDetails {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(actions.reports.filter { !$0.success }) { report in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(report.title)
                                    .font(.caption.weight(.medium))

                                Text(report.message)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    .padding(.leading, 4)
                }
            }

            if summary.showsTrashButton {
                Button("Show Trash in Finder") {
                    openTrash()
                }
                .buttonStyle(.link)
                .font(.callout)
                .accessibilityIdentifier("result.show-trash")
            }
        }
        .padding(14)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(tint.opacity(0.30), lineWidth: 1)
        )
        .transition(reduceMotion ? .opacity : .scale(scale: 0.96).combined(with: .opacity))
    }

    private var noResultsState: some View {
        VStack(spacing: 8) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .font(.system(size: 28))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            Text("No items match")
                .font(.callout.weight(.medium))

            Text("Try a different search or clear the filters.")
                .font(.caption)
                .foregroundStyle(.secondary)

            Button("Reset filters") { filter.reset() }
                .buttonStyle(.link)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptySectionState: some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 28))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            Text("Nothing to show here")
                .font(.callout.weight(.medium))

            Text("No items were reported in this view.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var firstRunView: some View {
        FirstRunView(
            includesProtectedFolders: appState.includesProtectedFolders,
            isBusy: isBusy || appState.isScanning,
            onAnalyze: { Task { await appState.analyze() } },
            onGrantAccess: { appState.presentAccessSheet() }
        )
    }

    // MARK: - Data

    private var isBusy: Bool {
        appState.locksInteraction || actions.isRunning
    }

    private var analyzeLabel: String {
        if actions.isRunning { return "Applying…" }
        if appState.isScanning { return "Analyzing…" }
        return "Analyze"
    }

    private var activeItems: [ScanItem] {
        appState.activeItems
    }

    private var sectionRawItems: [ScanItem] {
        let items = activeItems
        switch page.section {
        case .overview, .apps:
            return []
        case .storage:
            return AppSection.storageItems(in: items, tab: page.storageTab)
        case .activity:
            return AppSection.activityItems(in: items)
        case .startup:
            return AppSection.startupItems(in: items, tab: page.startupTab)
        }
    }

    private var visibleItems: [ScanItem] {
        filter.apply(to: sectionRawItems)
    }

    private func confidenceCount(_ confidence: LeftoverConfidence) -> Int {
        AppSection.storageItems(in: activeItems, tab: .leftovers)
            .filter { $0.leftoverConfidence == confidence }
            .count
    }

    private func count(of risk: Risk) -> Int {
        var base = filter.current
        base.risk = nil

        return base
            .apply(to: sectionRawItems)
            .filter { $0.risk == risk }
            .count
    }

    private func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func formatMemory(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .memory)
    }

    private func exportReport() {
        guard let report = appState.report else { return }

        let markdown = ReportExporter.markdown(
            for: report,
            includesProtectedFolders: appState.includesProtectedFolders,
            delta: appState.isDeltaDismissed ? nil : appState.scanDelta
        )

        let panel = NSSavePanel()
        panel.title = "Export SiftBar Report"
        panel.prompt = "Export"
        panel.nameFieldStringValue = ReportExporter.suggestedFilename()
        if let markdownType = UTType(filenameExtension: "md") {
            panel.allowedContentTypes = [markdownType]
        }
        panel.canCreateDirectories = true

        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }

            do {
                try markdown.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                NSSound.beep()
            }
        }
    }

    private func openTrash() {
        let trash = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".Trash", isDirectory: true)
        NSWorkspace.shared.open(trash)
    }

    private func quitRunningApp(_ app: InstalledApp) {
        let standardizedAppPath = URL(fileURLWithPath: app.path).standardizedFileURL.path

        if let matchingProcess = appState.activeItems.first(where: { item in
            guard item.category == .processes, item.canBeChanged else { return false }
            if let bundlePath = item.appBundlePath {
                let normalized = URL(fileURLWithPath: bundlePath).standardizedFileURL.path
                if normalized == standardizedAppPath { return true }
            }
            return item.title.localizedCaseInsensitiveCompare(app.name) == .orderedSame
        }) {
            actions.beginConfirmation(with: [matchingProcess])
            return
        }

        if let runningApp = NSWorkspace.shared.runningApplications.first(where: { candidate in
            if let bundlePath = candidate.bundleURL?.standardizedFileURL.path,
               bundlePath == standardizedAppPath {
                return true
            }
            if let appBundleID = app.bundleID,
               let runningBundleID = candidate.bundleIdentifier,
               runningBundleID.caseInsensitiveCompare(appBundleID) == .orderedSame {
                return true
            }
            return false
        }) {
            let pid = runningApp.processIdentifier
            guard pid > 0 else { return }
            let name = runningApp.localizedName ?? app.name
            let item = ScanItem(
                category: .processes,
                title: name,
                detail: "PID \(pid) · Running application at \(app.path).",
                impactLabel: "PID \(pid)",
                impactBytes: nil,
                risk: .caution,
                action: .killProcess(pid: pid, name: name),
                evidence: "kill -TERM \(pid)",
                appBundlePath: app.path
            )
            actions.beginConfirmation(with: [item])
            return
        }

        #if SIFTBAR_DEMO
        if uninstaller.isDemoMode {
            let item = ScanItem(
                category: .processes,
                title: app.name,
                detail: "PID 5150 · Running application at \(app.path).",
                impactLabel: "PID 5150",
                impactBytes: nil,
                risk: .caution,
                action: .killProcess(pid: 5150, name: app.name),
                evidence: "kill -TERM 5150",
                appBundlePath: app.path
            )
            actions.beginConfirmation(with: [item])
        }
        #endif
    }

    private func confirmActions() {
        Task {
            let targets = actions.pending
            appState.beginApplying()
            await actions.run()
            let succeeded = actions.succeededIDs
            if !succeeded.isEmpty {
                let succeededTargets = targets.filter { succeeded.contains($0.id) }
                let paths = Set(succeededTargets.compactMap { $0.action.targetPath })
                appState.removeItems(withIDs: succeeded, paths: paths)
                if !paths.isEmpty {
                    uninstaller.pruneRemovedPaths(paths)
                }

                let quitItems = succeededTargets.filter { target in
                    if case .killProcess = target.action { return true }
                    return false
                }
                if !quitItems.isEmpty {
                    uninstaller.markProcessesQuit(quitItems)
                }
            }
            appState.endApplying()
            if appState.report != nil {
                await appState.refreshQuickly()
                await appState.refreshInBackground()
            }
        }
    }
}

private struct DisplayRow: Identifiable {
    let item: ScanItem
    let isChild: Bool

    var id: UUID { item.id }
}

private struct Hairline: View {
    var body: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(height: 1)
    }
}
