import SwiftUI
import T3BluetoothMac
import T3Core

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var bluetooth: BluetoothManager
    @EnvironmentObject private var peripheral: SimulatedTreadmillPeripheral
    @EnvironmentObject private var footPod: FootPodBridge
    @AppStorage(SettingsKey.speedUnit) private var speedUnit: SpeedUnit = .kmh
    @AppStorage(SettingsKey.distanceUnit) private var distanceUnit: DistanceUnit = .kilometers
    @AppStorage(SettingsKey.autoReconnect) private var autoReconnect = true
    @AppStorage(SettingsKey.diagnosticLogging) private var diagnosticLogging = true
    @AppStorage(SettingsKey.subscribeToAll) private var subscribeToAll = true
    @AppStorage(SettingsKey.rememberDevice) private var rememberDevice = true
    @AppStorage(SettingsKey.rememberedDeviceID) private var rememberedDeviceID = ""
    @AppStorage(SettingsKey.exportAllScannedDevices) private var exportAllScannedDevices = false

    var body: some View {
        Form {
            Section("Units") {
                Picker("Speed", selection: $speedUnit) {
                    Text("km/h").tag(SpeedUnit.kmh)
                    Text("mph").tag(SpeedUnit.mph)
                }
                Picker("Distance", selection: $distanceUnit) {
                    Text("Kilometres").tag(DistanceUnit.kilometers)
                    Text("Miles").tag(DistanceUnit.miles)
                }
            }

            Section("Connection") {
                Toggle("Reconnect automatically", isOn: $autoReconnect)
                Toggle("Remember the treadmill", isOn: $rememberDevice)
                LabeledContent("Remembered device") {
                    HStack {
                        Text(rememberedDeviceID.isEmpty ? "None – connects to the first FTMS treadmill found" : rememberedDeviceID)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                        if !rememberedDeviceID.isEmpty {
                            Button("Forget") { model.forgetRememberedDevice() }
                        }
                    }
                }
                Text("Connection settings apply the next time you connect. The app is read-only: it never sends speed or incline commands.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Diagnostics") {
                Toggle("Diagnostic logging", isOn: $diagnosticLogging)
                Toggle("Subscribe to all notifying characteristics", isOn: $subscribeToAll)
                    .help("Captures vendor-specific data too. The FTMS Control Point is never subscribed.")
                Toggle("Include non-FTMS devices in exports", isOn: $exportAllScannedDevices)
                    .help("Off by default so shared captures do not list nearby phones or headphones.")
            }

            Section("Simulated treadmill for Garmin testing") {
                Text("Advertises this Mac as an FTMS treadmill named “\(peripheral.localName)” and streams the simulated 30-minute workout. Use it to test the watch app without the T3.")
                    .font(.caption).foregroundStyle(.secondary)
                LabeledContent("Status", value: peripheral.status)
                if peripheral.isRunning {
                    LabeledContent("Workout time", value: MetricFormat.duration(peripheral.elapsedSeconds))
                    Button("Stop simulated treadmill") { peripheral.stop() }
                } else {
                    Button("Start simulated treadmill") { peripheral.start() }
                        .disabled(footPod.isRunning)
                        .help(footPod.isRunning ? "Turn off the foot pod bridge first" : "")
                }
            }

            Section("About") {
                LabeledContent("Version", value: AppInfo.version)
                LabeledContent("Bluetooth", value: bluetooth.bluetoothStatus)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
    }
}
