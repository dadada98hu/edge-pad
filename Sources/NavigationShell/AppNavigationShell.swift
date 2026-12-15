import EdgePadCore
import SwiftUI

enum EdgePadTab: String, CaseIterable, Identifiable {
    case gestures
    case utilities

    var id: String { rawValue }

    var title: String {
        switch self {
        case .gestures: return String(localized: "Gestures")
        case .utilities: return String(localized: "Apps & Tools")
        }
    }
}

struct AppNavigationShell: View {
    @Bindable var coordinator: EdgePadCoordinator
    @AppStorage("io.github.dadada98hu.edgepad.selectedTab.v1") private var persistedTabRaw: String = EdgePadTab.gestures.rawValue
    @State private var selection: EdgePadTab = Self.initialTabFromLaunchArgs() ?? .gestures
    @State private var showDiagnosticsSheet: Bool = ProcessInfo.processInfo.arguments.contains("diagnostics")
    @State private var didApplyInitialTab = false

    private static func initialTabFromLaunchArgs() -> EdgePadTab? {
        let args = ProcessInfo.processInfo.arguments
        guard let idx = args.firstIndex(of: "--demo-tab"), idx + 1 < args.count else {
            return nil
        }
        switch args[idx + 1] {
        case "utilities", "diagnostics":
            return .utilities
        default:
            return .gestures
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                switch selection {
                case .gestures:
                    GestureConfigView(coordinator: coordinator)
                case .utilities:
                    UtilitiesAndExclusionsView(
                        coordinator: coordinator,
                        showDiagnosticsSheet: $showDiagnosticsSheet
                    )
                }
            }
            .navigationTitle(selection.title)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("View", selection: $selection) {
                        ForEach(EdgePadTab.allCases) { tab in
                            Text(tab.title).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(minWidth: 210)
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityLabel("View")
                }
            }
        }
        .frame(minWidth: 560, idealWidth: 600, minHeight: 620, idealHeight: 716)
        .sheet(isPresented: $showDiagnosticsSheet) {
            DiagnosticsView(coordinator: coordinator)
        }
        .onAppear {
            if !didApplyInitialTab {
                didApplyInitialTab = true
                if let argTab = Self.initialTabFromLaunchArgs() {
                    selection = argTab
                } else if let saved = EdgePadTab(rawValue: persistedTabRaw) {
                    selection = saved
                }
            }
            consumePendingNavigationRequests()
        }
        .onChange(of: selection) { _, newValue in
            if Self.initialTabFromLaunchArgs() == nil {
                persistedTabRaw = newValue.rawValue
            }
        }
        .onChange(of: coordinator.requestedTab) { _, _ in
            consumePendingNavigationRequests()
        }
        .onChange(of: coordinator.requestedDiagnosticsSheet) { _, _ in
            consumePendingNavigationRequests()
        }
        .onDisappear {
            coordinator.markInitialSetupCompleted()
        }
    }

    private func consumePendingNavigationRequests() {
        if let tab = coordinator.requestedTab {
            selection = tab
            coordinator.requestedTab = nil
        }
        if coordinator.requestedDiagnosticsSheet {
            showDiagnosticsSheet = true
            coordinator.requestedDiagnosticsSheet = false
        }
    }
}

#Preview("Navigation Shell") {
    AppNavigationShell(coordinator: EdgePadCoordinator())
}
