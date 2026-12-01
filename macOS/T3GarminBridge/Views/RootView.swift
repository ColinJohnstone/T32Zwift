import SwiftUI
import T3Core

enum Screen: String, CaseIterable, Identifiable {
    case dashboard = "Dashboard"
    case discovery = "Discovery"
    case diagnostics = "Diagnostics"
    case settings = "Settings"

    var id: Screen { self }

    var icon: String {
        switch self {
        case .dashboard: return "speedometer"
        case .discovery: return "dot.radiowaves.left.and.right"
        case .diagnostics: return "waveform.path.ecg.rectangle"
        case .settings: return "gearshape"
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @State private var screen: Screen? = .dashboard

    var body: some View {
        NavigationSplitView {
            List(Screen.allCases, selection: $screen) { s in
                Label(s.rawValue, systemImage: s.icon).tag(s)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190)
            .safeAreaInset(edge: .bottom) {
                StatusPill(state: model.connectionState, simulated: model.simulatorRunning)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } detail: {
            switch screen ?? .dashboard {
            case .dashboard: DashboardView()
            case .discovery: DiscoveryView()
            case .diagnostics: DiagnosticsView()
            case .settings: SettingsView()
            }
        }
    }
}
