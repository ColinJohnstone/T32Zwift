import SwiftUI

@main
struct T3GarminBridgeApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup("T3 Garmin Bridge") {
            RootView()
                .environmentObject(model)
                .environmentObject(model.bluetooth)
                .environmentObject(model.peripheralSimulator)
                .environmentObject(model.footPod)
                .frame(minWidth: 980, minHeight: 660)
        }
        .windowToolbarStyle(.unified)

        Settings {
            SettingsView()
                .environmentObject(model)
                .environmentObject(model.bluetooth)
                .environmentObject(model.peripheralSimulator)
                .environmentObject(model.footPod)
                .frame(width: 520, height: 520)
        }
    }
}
