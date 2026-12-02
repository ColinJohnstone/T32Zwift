import SwiftUI
import T3BluetoothMac
import T3Core

struct DashboardView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var bluetooth: BluetoothManager
    @EnvironmentObject private var footPod: FootPodBridge
    @AppStorage(SettingsKey.relayToZwift) private var relayToZwift = false
    @AppStorage(SettingsKey.speedUnit) private var speedUnit: SpeedUnit = .kmh
    @AppStorage(SettingsKey.distanceUnit) private var distanceUnit: DistanceUnit = .kilometers

    private var m: TreadmillMetrics { model.metrics }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                footPodCard
                if model.simulatorRunning || model.usedSimulator {
                    simulatedBanner
                }
                paceHero
                Grid(horizontalSpacing: 16, verticalSpacing: 16) {
                    GridRow {
                        speedCard
                        distanceCard
                    }
                    GridRow {
                        inclineCard
                        elapsedCard
                    }
                }
                footer
            }
            .padding(24)
        }
        .navigationTitle("Dashboard")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Picker("Units", selection: $speedUnit) {
                    Text("km").tag(SpeedUnit.kmh)
                    Text("mi").tag(SpeedUnit.mph)
                }
                .pickerStyle(.segmented)
                .onChange(of: speedUnit) { newValue in
                    distanceUnit = newValue == .kmh ? .kilometers : .miles
                }
                .help("Primary units")
            }
        }
    }

    // MARK: Sections

    private var header: some View {
        HStack(spacing: 12) {
            StatusPill(state: model.connectionState, simulated: model.simulatorRunning)
            if let name = bluetooth.connectedDeviceName, !model.simulatorRunning {
                Text(name).font(.headline)
            }
            Spacer()
            if model.simulatorRunning {
                Button("Stop simulator") { model.stopSimulator() }
            } else if bluetooth.connectionState == .idle || isFailed {
                Button("Run simulator") { model.startSimulator() }
                    .help("Replay a simulated 30-minute workout through the real decoder")
                Button {
                    model.connect()
                } label: {
                    Label("Connect to treadmill", systemImage: "link")
                }
                .buttonStyle(.borderedProminent)
                .disabled(!bluetooth.isBluetoothReady)
            } else {
                Button("Disconnect") { model.disconnect() }
            }
        }
    }

    private var footPodCard: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "figure.run")
                .font(.title2)
                .foregroundStyle(footPod.subscriberCount > 0 ? Color.green : Color.secondary)
            VStack(alignment: .leading, spacing: 4) {
                Text("Relay to Garmin (foot pod)" + (relayToZwift ? " and Zwift" : "")).font(.headline)
                Text(footPod.isRunning ? footPod.status
                     : "Pair “\(footPod.localName)” on the watch (Sensors → Add New → Foot Pod): speed and distance. "
                       + "Zwift on another device can connect to “\(footPod.localName)” as a treadmill (speed, distance, incline).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Also act as a treadmill for Zwift (on an iPad, Apple TV or phone)", isOn: $relayToZwift)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                    .onChange(of: relayToZwift) { _ in model.restartFootPodIfRunning() }
            }
            Spacer()
            Toggle("Relay", isOn: Binding(
                get: { footPod.isRunning },
                set: { $0 ? model.startFootPod() : model.stopFootPod() }))
                .toggleStyle(.switch)
                .labelsHidden()
        }
        .padding(12)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private var isFailed: Bool {
        if case .failed = bluetooth.connectionState { return true }
        return false
    }

    private var simulatedBanner: some View {
        Label(model.simulatorRunning
              ? "SIMULATED DATA – replaying a 30-minute workout (\(MetricFormat.duration(model.simulatorSecond)) / 30:00). Not from a treadmill."
              : "Simulated data was used this session; exported captures will be flagged as simulated.",
              systemImage: "flask")
            .font(.callout.weight(.medium))
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.purple.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
    }

    private var paceHero: some View {
        let speed = m.instantaneousSpeedKmh?.value
        let perKm = m.paceSecondsPerKm?.value
        let perMile = speed.flatMap(UnitConversion.paceSecondsPerMile)
        let primaryIsKm = speedUnit == .kmh
        return MetricCard(
            title: "Pace",
            value: MetricFormat.pace(primaryIsKm ? perKm : perMile),
            unit: primaryIsKm ? "/km" : "/mi",
            secondary: primaryIsKm ? "\(MetricFormat.pace(perMile)) /mi" : "\(MetricFormat.pace(perKm)) /km",
            accent: Palette.pace,
            isStale: m.isStale,
            isAvailable: m.instantaneousSpeedKmh != nil,
            source: m.paceSecondsPerKm?.source,
            valueSize: 88)
    }

    private var speedCard: some View {
        let kmh = m.instantaneousSpeedKmh?.value
        let mph = kmh.map(UnitConversion.kmhToMph)
        let primaryIsKm = speedUnit == .kmh
        return MetricCard(
            title: "Speed",
            value: MetricFormat.decimal(primaryIsKm ? kmh : mph, places: 1),
            unit: primaryIsKm ? "km/h" : "mph",
            secondary: primaryIsKm ? "\(MetricFormat.decimal(mph, places: 2)) mph" : "\(MetricFormat.decimal(kmh, places: 2)) km/h",
            accent: Palette.speed,
            isStale: m.isStale,
            isAvailable: kmh != nil,
            source: m.instantaneousSpeedKmh?.source)
    }

    private var distanceCard: some View {
        let meters = m.totalDistanceMeters?.value
        let km = meters.map(UnitConversion.metersToKilometers)
        let mi = meters.map(UnitConversion.metersToMiles)
        let primaryIsKm = distanceUnit == .kilometers
        return MetricCard(
            title: "Distance",
            value: MetricFormat.decimal(primaryIsKm ? km : mi, places: 2),
            unit: primaryIsKm ? "km" : "mi",
            secondary: primaryIsKm ? "\(MetricFormat.decimal(mi, places: 2)) mi" : "\(MetricFormat.decimal(km, places: 2)) km",
            accent: Palette.distance,
            isStale: m.isStale,
            isAvailable: meters != nil,
            source: m.totalDistanceMeters?.source)
    }

    private var inclineCard: some View {
        MetricCard(
            title: "Incline",
            value: MetricFormat.decimal(m.inclinePercent?.value, places: 1),
            unit: "%",
            secondary: m.elevationGainMeters.map { "Elevation gain \(MetricFormat.decimal($0.value)) m" },
            accent: Palette.incline,
            isStale: m.isStale,
            isAvailable: m.inclinePercent != nil,
            source: m.inclinePercent?.source)
    }

    private var elapsedCard: some View {
        MetricCard(
            title: "Elapsed",
            value: MetricFormat.duration(m.elapsedTimeSeconds?.value),
            unit: "",
            secondary: m.remainingTimeSeconds.map { "Remaining \(MetricFormat.duration($0.value))" }
                ?? m.averageSpeedKmh.map { "Avg \(MetricFormat.decimal($0.value)) km/h" },
            accent: Palette.time,
            isStale: m.isStale,
            isAvailable: m.elapsedTimeSeconds != nil,
            source: m.elapsedTimeSeconds?.source)
    }

    private var footer: some View {
        HStack(spacing: 16) {
            if let last = m.lastUpdatedTimestamp {
                Text("Last packet \(last, style: .relative) ago")
            } else {
                Text("No treadmill data received yet")
            }
            Text("Packets \(model.statistics.packetsAccepted) ok · \(model.statistics.packetsRejected) rejected")
            if let status = bluetooth.lastMachineStatus { Text("Treadmill: \(status)") }
            Spacer()
            Text("Read-only · never controls the treadmill").foregroundStyle(.tertiary)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}
