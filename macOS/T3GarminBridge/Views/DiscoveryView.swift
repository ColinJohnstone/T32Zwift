import SwiftUI
import T3BluetoothMac
import T3Core

struct DiscoveryView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var bluetooth: BluetoothManager
    @State private var selection: String?
    @State private var ftmsOnly = false

    private var shownDevices: [DiscoveredDeviceRecord] {
        bluetooth.devices.filter { !ftmsOnly || $0.advertisement.advertisesFTMS }
    }

    var body: some View {
        HSplitView {
            deviceList
                .frame(minWidth: 340, idealWidth: 400)
            detail
                .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle("Discovery")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Toggle("FTMS only", isOn: $ftmsOnly)
                    .toggleStyle(.checkbox)
                Button("Clear") { bluetooth.clearDiscoveredDevices() }
                if bluetooth.isDiscoveryScanning {
                    Button { bluetooth.stopDiscoveryScan() } label: { Label("Stop scan", systemImage: "stop.circle") }
                } else {
                    Button { bluetooth.startDiscoveryScan() } label: { Label("Scan for devices", systemImage: "dot.radiowaves.left.and.right") }
                        .disabled(!bluetooth.isBluetoothReady)
                }
            }
        }
    }

    private var deviceList: some View {
        VStack(spacing: 0) {
            if !bluetooth.isBluetoothReady {
                Label("Bluetooth: \(bluetooth.bluetoothStatus)", systemImage: "exclamationmark.triangle")
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.15))
            }
            List(shownDevices, selection: $selection) { device in
                DeviceRow(device: device, isConnected: device.id == bluetooth.connectedDeviceID)
                    .tag(device.id)
            }
            .overlay {
                if shownDevices.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "dot.radiowaves.left.and.right").font(.largeTitle).foregroundStyle(.secondary)
                        Text(bluetooth.isDiscoveryScanning ? "Scanning…" : "Press “Scan for devices”")
                        Text("Wake the treadmill console and make sure Zwift is closed:\nFTMS treadmills usually accept only one connection.")
                            .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let id = selection, let device = bluetooth.devices.first(where: { $0.id == id }) {
            DeviceDetailView(device: device)
        } else {
            VStack(spacing: 8) {
                Text("Select a device").font(.title3)
                Text("Devices advertising the Fitness Machine Service (0x1826) are listed first.")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct DeviceRow: View {
    let device: DiscoveredDeviceRecord
    let isConnected: Bool

    var body: some View {
        HStack(spacing: 10) {
            SignalBars(rssi: device.rssi)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(device.name ?? "(no name)").font(.headline)
                    if let ftms = device.advertisement.ftms {
                        Chip(text: ftms.isTreadmill ? "FTMS treadmill" : "FTMS " + ftms.machineTypes.joined(separator: "/"),
                             color: ftms.isTreadmill ? .green : .blue)
                    } else if device.advertisement.advertisesFTMS {
                        Chip(text: "FTMS", color: .green)
                    }
                    if isConnected { Chip(text: "connected", color: .accentColor) }
                }
                Text(device.id).font(.caption2.monospaced()).foregroundStyle(.secondary)
                if !device.advertisement.serviceUUIDs.isEmpty {
                    Text(device.advertisement.serviceUUIDs.map { GATTUUID.name(for: $0) ?? $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            Text("\(device.rssi) dBm").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
        .opacity(Date().timeIntervalSince(device.lastSeen) > 30 ? 0.45 : 1)
    }
}

private struct DeviceDetailView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var bluetooth: BluetoothManager
    let device: DiscoveredDeviceRecord

    private var isThisDevice: Bool { bluetooth.connectedDeviceID == device.id }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading) {
                        Text(device.name ?? "(no name)").font(.title2.weight(.semibold))
                        Text(device.id).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    Spacer()
                    if isThisDevice {
                        Button("Disconnect") { model.disconnect() }
                    } else {
                        Button {
                            model.connect(to: device.id)
                        } label: {
                            Label("Connect & inspect GATT", systemImage: "link")
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(device.advertisement.isConnectable == false)
                    }
                }

                Card {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Advertisement").font(.headline)
                        LabeledContent("RSSI", value: "\(device.rssi) dBm")
                        LabeledContent("Local name", value: device.advertisement.localName ?? "–")
                        LabeledContent("Connectable", value: device.advertisement.isConnectable.map { $0 ? "yes" : "no" } ?? "unknown")
                        LabeledContent("Services", value: device.advertisement.serviceUUIDs.isEmpty ? "–"
                                       : device.advertisement.serviceUUIDs.map { "\($0) \(GATTUUID.name(for: $0) ?? "")" }.joined(separator: ", "))
                        ForEach(device.advertisement.serviceDataHex.sorted(by: { $0.key < $1.key }), id: \.key) { entry in
                            LabeledContent("Service data \(entry.key)", value: entry.value).font(.body.monospaced())
                        }
                        if let ftms = device.advertisement.ftms {
                            LabeledContent("FTMS", value: "\(ftms.machineTypes.joined(separator: ", ")) · available: \(ftms.fitnessMachineAvailable ? "yes" : "no")")
                        }
                        if let m = device.advertisement.manufacturerDataHex {
                            LabeledContent("Manufacturer data", value: m).font(.body.monospaced())
                        }
                        if let tx = device.advertisement.txPowerLevel {
                            LabeledContent("TX power", value: "\(tx) dBm")
                        }
                    }
                    .textSelection(.enabled)
                }

                if isThisDevice || (!bluetooth.services.isEmpty && bluetooth.connectedDeviceID == nil) {
                    StatusPill(state: bluetooth.connectionState)
                    if let p = bluetooth.identifiedProtocol {
                        Card {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Protocol identification").font(.headline)
                                Text(p.summary)
                                if let f = bluetooth.features {
                                    Text("Features: " + f.supportedMachineFeatures.joined(separator: ", ")).font(.callout)
                                    Text("Target settings (control – never used): " + (f.supportedTargetSettings.isEmpty ? "none" : f.supportedTargetSettings.joined(separator: ", ")))
                                        .font(.callout).foregroundStyle(.secondary)
                                }
                                if let r = bluetooth.speedRange { Text("Speed range \(MetricFormat.decimal(r.minimum, places: 2))–\(MetricFormat.decimal(r.maximum, places: 2)) km/h").font(.callout) }
                                if let r = bluetooth.inclinationRange { Text("Incline range \(MetricFormat.decimal(r.minimum))–\(MetricFormat.decimal(r.maximum)) %").font(.callout) }
                                ForEach(bluetooth.deviceInformation.sorted(by: { $0.key < $1.key }), id: \.key) { entry in
                                    LabeledContent(entry.key, value: entry.value)
                                }
                            }
                        }
                    }
                    GATTTreeView(services: bluetooth.services)
                }
            }
            .padding(20)
        }
    }
}

struct GATTTreeView: View {
    let services: [GATTServiceInfo]

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Text("GATT services").font(.headline)
                if services.isEmpty {
                    Text("Not discovered yet").foregroundStyle(.secondary)
                }
                ForEach(services, id: \.uuid) { service in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(service.uuid).font(.callout.monospaced().weight(.semibold))
                            Text(service.name ?? "Vendor-specific service").foregroundStyle(service.name == nil ? .orange : .primary)
                        }
                        ForEach(service.characteristics, id: \.uuid) { c in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(c.uuid).font(.caption.monospaced())
                                    Text(c.name ?? "Vendor-specific").font(.caption).foregroundStyle(c.name == nil ? .orange : .secondary)
                                    ForEach(c.properties, id: \.self) { Chip(text: $0) }
                                    if c.isNotifying { Chip(text: "subscribed", color: .green) }
                                }
                                if let hex = c.valueHex, !hex.isEmpty {
                                    Text(hex).font(.caption2.monospaced()).foregroundStyle(.secondary)
                                    if let decoded = Hex.decode(hex).flatMap({ CharacteristicDecoder.describe(uuid: c.uuid, bytes: $0) }) {
                                        Text(decoded).font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .padding(.leading, 16)
                        }
                    }
                    Divider()
                }
            }
            .textSelection(.enabled)
        }
    }
}
