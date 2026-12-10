import AppKit
import SwiftUI

@MainActor
final class AppUninstallerModel: ObservableObject {
    enum AppSort: String, CaseIterable, Identifiable {
        case name = "Name"
        case size = "Size"

        var id: String { rawValue }
    }

    @Published private(set) var apps: [InstalledApp] = []
    @Published private(set) var isLoadingApps = false
    @Published var selectedAppID: String?
    @Published private(set) var componentsByAppID: [String: [AppFootprintComponent]] = [:]
    @Published private(set) var isLoadingFootprint = false
    @Published var selectedComponentIDs = Set<String>()
    @Published var searchText = ""
    @Published var sort: AppSort = .name

    private(set) var isDemoMode: Bool
    private var footprintScanToken = 0

    init(isDemoMode: Bool = false) {
        self.isDemoMode = isDemoMode
    }

    func configureDemoMode(_ enabled: Bool) {
        guard isDemoMode != enabled else { return }
        isDemoMode = enabled
        apps = []
        componentsByAppID = [:]
        selectedAppID = nil
        selectedComponentIDs.removeAll()
        isLoadingApps = false
        isLoadingFootprint = false
    }

    var filteredApps: [InstalledApp] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching: [InstalledApp]
        if query.isEmpty {
            matching = apps
        } else {
            matching = apps.filter { app in
                app.name.localizedCaseInsensitiveContains(query)
                    || (app.bundleID?.localizedCaseInsensitiveContains(query) ?? false)
                    || app.path.localizedCaseInsensitiveContains(query)
            }
        }

        return matching.sorted { lhs, rhs in
            switch sort {
            case .name:
                let comparison = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
                if comparison != .orderedSame { return comparison == .orderedAscending }
                return lhs.path.localizedCaseInsensitiveCompare(rhs.path) == .orderedAscending
            case .size:
                if lhs.appBytes != rhs.appBytes { return lhs.appBytes > rhs.appBytes }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
        }
    }

    var selectedApp: InstalledApp? {
        guard let selectedAppID else { return nil }
        return apps.first { $0.id == selectedAppID }
    }

    var selectedAppComponents: [AppFootprintComponent] {
        guard let selectedAppID else { return [] }
        return componentsByAppID[selectedAppID] ?? []
    }

    func canSelect(_ component: AppFootprintComponent, appName: String) -> Bool {
        component.isWritable && component.asScanItem(appName: appName).canBeChanged
    }

    var selectableComponentsForSelectedApp: [AppFootprintComponent] {
        guard let app = selectedApp else { return [] }
        return selectedAppComponents.filter { canSelect($0, appName: app.name) }
    }

    var selectedComponents: [AppFootprintComponent] {
        selectableComponentsForSelectedApp.filter { selectedComponentIDs.contains($0.id) }
    }

    var totalFootprintBytesForSelectedApp: Int64 {
        selectedAppComponents.reduce(0) { $0 + $1.bytes }
    }

    var selectedBytesForSelectedApp: Int64 {
        selectedComponents.reduce(0) { $0 + $1.bytes }
    }

    func loadApps(force: Bool = false) async {
        guard !isLoadingApps else { return }
        guard force || apps.isEmpty else { return }

        isLoadingApps = true
        defer { isLoadingApps = false }

        if force {
            componentsByAppID = [:]
            selectedComponentIDs.removeAll()
        }

        if isDemoMode {
            apps = Self.demoApps
        } else {
            let runningBundleIDs = Set(
                NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
            )
            apps = await AppUninstallerScanner.listInstalledApps(runningBundleIDs: runningBundleIDs)
        }

        if let currentID = selectedAppID,
           let currentApp = apps.first(where: { $0.id == currentID }) {
            await selectApp(currentApp)
        } else if let first = filteredApps.first ?? apps.first {
            await selectApp(first)
        } else {
            selectedAppID = nil
            selectedComponentIDs.removeAll()
        }
    }

    func selectApp(_ app: InstalledApp) async {
        selectedAppID = app.id
        selectedComponentIDs.removeAll()

        if let cached = componentsByAppID[app.id] {
            isLoadingFootprint = false
            applyDefaultSelection(for: app, components: cached)
            return
        }

        if isDemoMode {
            let components = Self.demoComponents(for: app.id)
            componentsByAppID[app.id] = components
            isLoadingFootprint = false
            applyDefaultSelection(for: app, components: components)
            return
        }

        footprintScanToken += 1
        let token = footprintScanToken
        isLoadingFootprint = true

        let components = await AppUninstallerScanner.scanFootprint(for: app)
        componentsByAppID[app.id] = components

        if footprintScanToken == token {
            isLoadingFootprint = false
            if selectedAppID == app.id {
                applyDefaultSelection(for: app, components: components)
            }
        }
    }

    func toggleComponent(_ component: AppFootprintComponent) {
        guard let app = selectedApp,
              canSelect(component, appName: app.name) else {
            return
        }

        if selectedComponentIDs.contains(component.id) {
            selectedComponentIDs.remove(component.id)
        } else {
            selectedComponentIDs.insert(component.id)
        }
    }

    func selectAllWritable() {
        selectedComponentIDs = Set(selectableComponentsForSelectedApp.map(\.id))
    }

    func deselectAll() {
        selectedComponentIDs.removeAll()
    }

    func pruneRemovedPaths(_ paths: Set<String>) {
        guard !paths.isEmpty else { return }

        let standardized = Set(
            paths.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
        )

        func isRemoved(_ path: String) -> Bool {
            if paths.contains(path) { return true }
            let normalized = URL(fileURLWithPath: path).standardizedFileURL.path
            return standardized.contains(normalized)
        }

        selectedComponentIDs = selectedComponentIDs.filter { !isRemoved($0) }

        for (appID, components) in componentsByAppID {
            componentsByAppID[appID] = components.filter { !isRemoved($0.path) }
        }

        let removedAppIDs = Set(
            apps.filter { isRemoved($0.path) }.map(\.id)
        )

        if !removedAppIDs.isEmpty {
            apps.removeAll { removedAppIDs.contains($0.id) }
            for appID in removedAppIDs {
                componentsByAppID.removeValue(forKey: appID)
            }
            if let selectedAppID, removedAppIDs.contains(selectedAppID) {
                self.selectedAppID = nil
                selectedComponentIDs.removeAll()
            }
        }
    }

    func markProcessesQuit(_ items: [ScanItem]) {
        guard !items.isEmpty else { return }

        let bundlePaths = Set(
            items.compactMap(\.appBundlePath).map {
                URL(fileURLWithPath: $0).standardizedFileURL.path
            }
        )
        let titles = Set(items.map { $0.title.lowercased() })

        apps = apps.map { app in
            let normalizedPath = URL(fileURLWithPath: app.path).standardizedFileURL.path
            let matched = bundlePaths.contains(normalizedPath)
                || titles.contains(app.name.lowercased())
            guard matched, app.isRunning else { return app }

            return InstalledApp(
                name: app.name,
                bundleID: app.bundleID,
                version: app.version,
                path: app.path,
                appBytes: app.appBytes,
                isWritable: app.isWritable,
                isRunning: false
            )
        }
    }

    private func applyDefaultSelection(
        for app: InstalledApp,
        components: [AppFootprintComponent]
    ) {
        selectedComponentIDs = Set(
            components
                .filter { canSelect($0, appName: app.name) }
                .map(\.id)
        )
    }

    // MARK: - Demo Data

    private static let demoApps: [InstalledApp] = [
        InstalledApp(
            name: "Design Studio",
            bundleID: "com.example.DesignStudio",
            version: "4.2",
            path: "/Applications/Design Studio.app",
            appBytes: 842_000_000,
            isWritable: true,
            isRunning: true
        ),
        InstalledApp(
            name: "Notes Pro",
            bundleID: "com.example.NotesPro",
            version: "2.4",
            path: "/Applications/Notes Pro.app",
            appBytes: 156_000_000,
            isWritable: true,
            isRunning: false
        ),
        InstalledApp(
            name: "Legacy Editor",
            bundleID: "com.example.LegacyEditor",
            version: "1.8",
            path: "/Applications/Legacy Editor.app",
            appBytes: 94_000_000,
            isWritable: false,
            isRunning: false
        )
    ]

    private static func demoComponents(for appID: String) -> [AppFootprintComponent] {
        switch appID {
        case "/Applications/Design Studio.app":
            return [
                AppFootprintComponent(
                    path: "/Applications/Design Studio.app",
                    kind: .appBundle,
                    bytes: 842_000_000,
                    isWritable: true
                ),
                AppFootprintComponent(
                    path: "/Users/example/Library/Application Support/Design Studio",
                    kind: .appSupport,
                    bytes: 315_000_000,
                    isWritable: true
                ),
                AppFootprintComponent(
                    path: "/Users/example/Library/Caches/com.example.DesignStudio",
                    kind: .cache,
                    bytes: 128_000_000,
                    isWritable: true
                ),
                AppFootprintComponent(
                    path: "/Users/example/Library/Preferences/com.example.DesignStudio.plist",
                    kind: .preferences,
                    bytes: 24_000,
                    isWritable: true
                ),
                AppFootprintComponent(
                    path: "/Users/example/Library/LaunchAgents/com.example.DesignStudio.agent.plist",
                    kind: .launchAgent,
                    bytes: 4_096,
                    isWritable: true
                )
            ]

        case "/Applications/Notes Pro.app":
            return [
                AppFootprintComponent(
                    path: "/Applications/Notes Pro.app",
                    kind: .appBundle,
                    bytes: 156_000_000,
                    isWritable: true
                ),
                AppFootprintComponent(
                    path: "/Users/example/Library/Application Support/Notes Pro",
                    kind: .appSupport,
                    bytes: 48_000_000,
                    isWritable: true
                ),
                AppFootprintComponent(
                    path: "/Users/example/Library/Caches/com.example.NotesPro",
                    kind: .cache,
                    bytes: 19_500_000,
                    isWritable: true
                ),
                AppFootprintComponent(
                    path: "/Users/example/Library/Preferences/com.example.NotesPro.plist",
                    kind: .preferences,
                    bytes: 12_000,
                    isWritable: true
                )
            ]

        case "/Applications/Legacy Editor.app":
            return [
                AppFootprintComponent(
                    path: "/Applications/Legacy Editor.app",
                    kind: .appBundle,
                    bytes: 94_000_000,
                    isWritable: false
                ),
                AppFootprintComponent(
                    path: "/Users/example/Library/Application Support/Legacy Editor",
                    kind: .appSupport,
                    bytes: 62_000_000,
                    isWritable: true
                ),
                AppFootprintComponent(
                    path: "/Users/example/Library/Caches/com.example.LegacyEditor",
                    kind: .cache,
                    bytes: 11_200_000,
                    isWritable: true
                ),
                AppFootprintComponent(
                    path: "/Users/example/Library/Preferences/com.example.LegacyEditor.plist",
                    kind: .preferences,
                    bytes: 8_192,
                    isWritable: true
                ),
                AppFootprintComponent(
                    path: "/Users/example/Library/LaunchAgents/com.example.LegacyEditor.plist",
                    kind: .launchAgent,
                    bytes: 4_096,
                    isWritable: true
                )
            ]

        default:
            return []
        }
    }
}

// MARK: - Main View

struct AppUninstallerView: View {
    @ObservedObject var model: AppUninstallerModel
    let controlsDisabled: Bool
    var searchFocusToken: Int = 0
    let onRequestUninstall: ([ScanItem]) -> Void
    let onQuitRunningApp: (InstalledApp) -> Void

    var body: some View {
        HStack(spacing: 0) {
            InstalledAppsListPane(
                model: model,
                controlsDisabled: controlsDisabled,
                searchFocusToken: searchFocusToken
            )
            .frame(width: 270)

            Divider()

            AppFootprintDetailPane(
                model: model,
                controlsDisabled: controlsDisabled,
                onRequestUninstall: onRequestUninstall,
                onQuitRunningApp: onQuitRunningApp
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task {
            await model.loadApps()
        }
    }
}

// MARK: - Left Pane

private struct InstalledAppsListPane: View {
    @ObservedObject var model: AppUninstallerModel
    let controlsDisabled: Bool
    let searchFocusToken: Int

    var body: some View {
        VStack(spacing: 0) {
            controlsHeader
            Divider()
            listBody
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var controlsHeader: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                SearchField(
                    text: $model.searchText,
                    placeholder: "Search apps",
                    focusToken: searchFocusToken
                )
                .frame(height: 22)

                Button {
                    Task { await model.loadApps(force: true) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.borderless)
                .disabled(model.isLoadingApps || controlsDisabled)
                .help("Refresh installed apps")
                .accessibilityLabel("Refresh installed apps")
                .accessibilityIdentifier("uninstaller.refresh")
            }

            Picker("Sort", selection: $model.sort) {
                ForEach(AppUninstallerModel.AppSort.allCases) { sort in
                    Text(sort.rawValue).tag(sort)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityIdentifier("uninstaller.sort")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var listBody: some View {
        let filtered = model.filteredApps

        if model.isLoadingApps && model.apps.isEmpty {
            VStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text("Scanning installed apps…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if filtered.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "app.dashed")
                    .font(.system(size: 24))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(model.apps.isEmpty ? "No installed apps found" : "No matching apps")
                    .font(.callout.weight(.medium))
                if !model.searchText.isEmpty {
                    Button("Clear search") {
                        model.searchText = ""
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(filtered) { app in
                        InstalledAppRow(
                            app: app,
                            isSelected: model.selectedAppID == app.id,
                            onSelect: {
                                Task { await model.selectApp(app) }
                            }
                        )
                    }
                }
                .padding(8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct InstalledAppRow: View {
    let app: InstalledApp
    let isSelected: Bool
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 10) {
                AppIconBadge(path: app.path, size: 28)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(app.name)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        if app.isRunning {
                            Circle()
                                .fill(Color(nsColor: .systemGreen))
                                .frame(width: 6, height: 6)
                                .help("Currently running")
                                .accessibilityLabel("Running")
                        }
                    }

                    if let version = app.version, !version.isEmpty {
                        Text("v\(version)")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 6)

                Text(ByteCountFormatter.string(fromByteCount: app.appBytes, countStyle: .file))
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                isSelected ? Color.accentColor.opacity(0.14) : Color.clear,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("uninstaller.app.\(app.name)")
    }
}

// MARK: - Right Pane

private struct AppFootprintDetailPane: View {
    @ObservedObject var model: AppUninstallerModel
    let controlsDisabled: Bool
    let onRequestUninstall: ([ScanItem]) -> Void
    let onQuitRunningApp: (InstalledApp) -> Void

    var body: some View {
        if let app = model.selectedApp {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        AppFootprintHeader(
                            app: app,
                            totalFootprintBytes: model.totalFootprintBytesForSelectedApp
                        )

                        if app.isRunning {
                            AppRunningWarningBanner(
                                app: app,
                                controlsDisabled: controlsDisabled,
                                onQuit: { onQuitRunningApp(app) }
                            )
                        }

                        componentsSection(for: app)
                    }
                    .padding(20)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                AppUninstallerFooterBar(
                    selectedCount: model.selectedComponents.count,
                    selectableCount: model.selectableComponentsForSelectedApp.count,
                    selectedBytes: model.selectedBytesForSelectedApp,
                    controlsDisabled: controlsDisabled,
                    onApply: {
                        let scanItems = model.selectedComponents.map {
                            $0.asScanItem(appName: app.name)
                        }
                        onRequestUninstall(scanItems)
                    }
                )
            }
        } else {
            emptySelectionState
        }
    }

    @ViewBuilder
    private func componentsSection(for app: InstalledApp) -> some View {
        let components = model.selectedAppComponents

        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Associated Files (\(components.count))")
                    .font(.system(size: 13.5, weight: .semibold))

                Spacer(minLength: 8)

                if !model.selectableComponentsForSelectedApp.isEmpty {
                    Button("Select All") {
                        model.selectAllWritable()
                    }
                    .buttonStyle(.link)
                    .font(.callout)
                    .disabled(controlsDisabled)

                    Button("None") {
                        model.deselectAll()
                    }
                    .buttonStyle(.link)
                    .font(.callout)
                    .disabled(controlsDisabled || model.selectedComponents.isEmpty)
                }
            }

            if model.isLoadingFootprint && components.isEmpty {
                HStack(spacing: 8) {
                    ProgressView("Scanning app files…")
                        .controlSize(.small)
                }
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity, alignment: .center)
            } else if components.isEmpty {
                Text("No associated files were found for this app.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 12)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(Array(components.enumerated()), id: \.element.id) { index, component in
                        AppFootprintComponentRow(
                            component: component,
                            isSelected: model.selectedComponentIDs.contains(component.id),
                            canSelect: model.canSelect(component, appName: app.name),
                            controlsDisabled: controlsDisabled,
                            onToggle: { model.toggleComponent(component) }
                        )

                        if index < components.count - 1 {
                            Rectangle()
                                .fill(Color(nsColor: .separatorColor))
                                .frame(height: 1)
                                .padding(.leading, 34)
                        }
                    }
                }
                .background(
                    Color.primary.opacity(0.025),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
                )
            }
        }
    }

    private var emptySelectionState: some View {
        VStack(spacing: 8) {
            Image(systemName: "square.stack.3d.up")
                .font(.system(size: 28))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            Text("Select an app to inspect its files")
                .font(.callout.weight(.medium))

            Text("Choose an installed application on the left to review its bundle, data, caches, and login agents.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct AppFootprintHeader: View {
    let app: InstalledApp
    let totalFootprintBytes: Int64

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AppIconBadge(path: app.path, size: 36)

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(app.name)
                        .font(.system(size: 17, weight: .semibold))
                        .lineLimit(1)

                    if let version = app.version, !version.isEmpty {
                        Text("v\(version)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if let bundleID = app.bundleID, !bundleID.isEmpty {
                    Text(bundleID)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Text(app.path)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 10)

            VStack(alignment: .trailing, spacing: 6) {
                Text(ByteCountFormatter.string(fromByteCount: totalFootprintBytes, countStyle: .file))
                    .font(.system(size: 15, weight: .semibold).monospacedDigit())
                    .lineLimit(1)

                Button("Reveal App") {
                    FinderReveal.show(URL(fileURLWithPath: app.path))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(14)
        .background(
            Color.primary.opacity(0.035),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
        )
    }
}

private struct AppRunningWarningBanner: View {
    let app: InstalledApp
    let controlsDisabled: Bool
    let onQuit: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.orange)
                .accessibilityHidden(true)

            Text("This app is currently running. Quit it before moving its files to the Trash.")
                .font(.system(size: 13))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 8)

            Button("Quit \(app.name)", action: onQuit)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(controlsDisabled)
                .accessibilityIdentifier("uninstaller.quit")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            Color.orange.opacity(0.10),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.30), lineWidth: 1)
        )
    }
}

private struct AppFootprintComponentRow: View {
    let component: AppFootprintComponent
    let isSelected: Bool
    let canSelect: Bool
    let controlsDisabled: Bool
    let onToggle: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            selectionControl
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(displayName)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)

                    Text(component.kind.label)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                        .lineLimit(1)
                }

                Text(abbreviatedPath)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(component.path)
            }

            Spacer(minLength: 8)

            Button {
                FinderReveal.show(URL(fileURLWithPath: component.path))
            } label: {
                Image(systemName: "folder")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Reveal in Finder")
            .accessibilityLabel("Reveal \(displayName) in Finder")

            Text(ByteCountFormatter.string(fromByteCount: component.bytes, countStyle: .file))
                .font(.system(size: 12.5).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(minWidth: 68, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }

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
            .accessibilityIdentifier("uninstaller.component.\(component.kind.rawValue)")
            .accessibilityLabel(isSelected ? "Deselect \(displayName)" : "Select \(displayName)")
        } else {
            Image(systemName: "lock.fill")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .frame(width: 18, height: 18)
                .help("Requires Finder or administrator rights")
                .accessibilityLabel("Requires Finder or administrator rights")
        }
    }

    private var displayName: String {
        URL(fileURLWithPath: component.path).lastPathComponent
    }

    private var abbreviatedPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        guard !home.isEmpty, component.path.hasPrefix(home + "/") else {
            return component.path
        }
        return "~" + String(component.path.dropFirst(home.count))
    }
}

private struct AppUninstallerFooterBar: View {
    let selectedCount: Int
    let selectableCount: Int
    let selectedBytes: Int64
    let controlsDisabled: Bool
    let onApply: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text("\(selectedCount) of \(selectableCount) selected · \(formattedBytes) total")
                .font(.callout)
                .foregroundStyle(selectedCount == 0 ? Color.secondary : Color.primary)
                .monospacedDigit()

            Spacer(minLength: 8)

            Button("Move Selected to Trash…", action: onApply)
                .buttonStyle(.borderedProminent)
                .disabled(selectedCount == 0 || controlsDisabled)
                .accessibilityIdentifier("uninstaller.apply")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(.regularMaterial)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color(nsColor: .separatorColor))
                .frame(height: 1)
        }
    }

    private var formattedBytes: String {
        ByteCountFormatter.string(fromByteCount: selectedBytes, countStyle: .file)
    }
}

private struct AppIconBadge: View {
    let path: String
    let size: CGFloat

    var body: some View {
        if let nsImage = AppIconResolver.shared.icon(forPath: path) {
            Image(nsImage: nsImage)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
        } else {
            Image(systemName: "app")
                .font(.system(size: size * 0.55, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
                .background(
                    Color.primary.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                )
        }
    }
}
