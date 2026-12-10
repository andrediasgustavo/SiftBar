import AppKit
import SwiftUI

@main
struct SiftBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var appState = AppState.shared

    var body: some Scene {
        MenuBarExtra {
            MenuPopoverView()
                .environmentObject(appState)
        } label: {
            Image(systemName: menuBarSymbol)
                .accessibilityLabel(menuBarTitle)
        }
        .menuBarExtraStyle(.window)
    }

    /// Accessibility label for the icon-only menu bar item. Counts live in the
    /// popover so the item does not steal menu bar space from other apps.
    private var menuBarTitle: String {
        guard let report = appState.report else { return "SiftBar" }

        let summary = AttentionSummary.make(report: report, items: appState.activeItems)
        return summary.attentionCount > 0
            ? "SiftBar, \(summary.attentionCount) need attention"
            : "SiftBar, all clear"
    }

    private var menuBarSymbol: String {
        if appState.isScanning { return "arrow.triangle.2.circlepath" }

        if let report = appState.report {
            let summary = AttentionSummary.make(report: report, items: appState.activeItems)
            if summary.hasCritical {
                return "exclamationmark.triangle.fill"
            }
        }

        return "line.3.horizontal.decrease"
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu bar only: no Dock icon, no main window at launch.
        NSApp.setActivationPolicy(.accessory)

        // Development hooks:
        //   open SiftBar.app --args --show-dashboard
        //   open SiftBar.app --args --show-dashboard --analyze
        // Demo/screenshot hooks only exist in `./scripts/build.sh demo|debug`.
        let arguments = CommandLine.arguments

        #if SIFTBAR_DEMO
        if arguments.contains("--demo") {
            AppState.shared.loadDemoReport()
            DashboardWindowController.shared.show(state: AppState.shared)

            if arguments.contains("--demo-simulators") {
                AppState.shared.addDemoSimulatorItems()
            }
            if arguments.contains("--demo-delta") {
                AppState.shared.loadDemoDelta()
            }
            if arguments.contains("--demo-access") {
                AppState.shared.presentAccessSheet()
            }
            if arguments.contains("--resume-access-check") {
                AppState.shared.resumeAccessCheckAfterRestart()
            }

            return
        }
        #endif

        if arguments.contains("--show-dashboard") {
            DashboardWindowController.shared.show(state: AppState.shared)
        }

        if arguments.contains("--resume-access-check") {
            AppState.shared.resumeAccessCheckAfterRestart()
        } else if arguments.contains("--analyze") {
            Task { await AppState.shared.analyze() }
        }
    }
}

extension Notification.Name {
    static let siftBarShowHistory = Notification.Name("SiftBarShowHistory")
    static let siftBarFocusSearch = Notification.Name("SiftBarFocusSearch")
    static let siftBarExportReport = Notification.Name("SiftBarExportReport")
}
