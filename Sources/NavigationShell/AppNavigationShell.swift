import EdgePadCore
import SwiftUI

enum EdgePadTab: String, CaseIterable, Identifiable {
    case gestures
    case utilities

    var id: String { rawValue }

    var title: String {
        switch self {
        case .gestures: return "手势"
        case .utilities: return "排除与工具"
        }
    }
}

struct AppNavigationShell: View {
    @Bindable var coordinator: EdgePadCoordinator
    @State private var selection: EdgePadTab = Self.initialTabFromLaunchArgs()
    @State private var showDiagnosticsSheet: Bool = ProcessInfo.processInfo.arguments.contains("diagnostics")

    private static func initialTabFromLaunchArgs() -> EdgePadTab {
        let args = ProcessInfo.processInfo.arguments
        guard let idx = args.firstIndex(of: "--demo-tab"), idx + 1 < args.count else {
            return .gestures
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
            .navigationTitle("触边 EdgePad")
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("视图切换", selection: $selection) {
                        ForEach(EdgePadTab.allCases) { tab in
                            Text(tab.title).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 210)
                }
            }
        }
        .frame(minWidth: 560, idealWidth: 600, minHeight: 620, idealHeight: 716)
        .sheet(isPresented: $showDiagnosticsSheet) {
            DiagnosticsView(coordinator: coordinator)
        }
        .onDisappear {
            coordinator.markInitialSetupCompleted()
        }
    }
}

#Preview("Navigation Shell") {
    AppNavigationShell(coordinator: EdgePadCoordinator())
}
