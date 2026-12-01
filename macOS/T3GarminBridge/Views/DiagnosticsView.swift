import SwiftUI
import T3BluetoothMac
import T3Core

struct DiagnosticsView: View {
    enum Tab: String, CaseIterable { case packets = "Packets", events = "All events", errors = "Errors", gatt = "GATT" }

    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var bluetooth: BluetoothManager
    @State private var tab: Tab = .packets
    @State private var characteristicFilter = ""

    private var filtered: [DiagnosticEvent] {
        let base: [DiagnosticEvent]
        switch tab {
        case .packets: base = model.events.filter { $0.kind == .notification || $0.kind == .read }
        case .errors: base = model.events.filter { $0.kind == .error }
        case .events, .gatt: base = model.events
        }
        let f = characteristicFilter.trimmingCharacters(in: .whitespaces).uppercased()
        let matched = f.isEmpty ? base : base.filter { ($0.characteristic ?? "").contains(f) }
        return Array(matched.suffix(1500).reversed())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            summary
            HStack {
                Picker("", selection: $tab) {
                    ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 420)
                if tab != .gatt {
                    TextField("Filter characteristic (e.g. 2ACD)", text: $characteristicFilter)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 240)
                }
                Spacer()
            }
            if tab == .gatt {
                ScrollView { GATTTreeView(services: bluetooth.services) }
            } else {
                eventTable
            }
        }
        .padding(20)
        .navigationTitle("Diagnostics")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Clear log") { model.clearLog() }
                Button { model.exportCSV() } label: { Label("Export CSV", systemImage: "tablecells") }
                Button { model.exportJSON() } label: { Label("Export JSON", systemImage: "square.and.arrow.up") }
                    .help("Full capture for upload to the cloud project (Tools/Diagnostics/analyze_export.py)")
            }
        }
    }

    private var summary: some View {
        HStack(spacing: 12) {
            Card(padding: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Protocol").font(.caption).foregroundStyle(.secondary)
                    Text(bluetooth.identifiedProtocol?.summary ?? "Not identified – connect to a device").font(.callout.weight(.medium))
                }
            }
            Card(padding: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Treadmill Data packets").font(.caption).foregroundStyle(.secondary)
                    Text("\(model.statistics.packetsAccepted) decoded · \(model.statistics.packetsTruncated) truncated · \(model.statistics.packetsRejected) rejected · \(model.statistics.implausibleFields) implausible")
                        .font(.callout.weight(.medium)).monospacedDigit()
                }
            }
            Card(padding: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Log").font(.caption).foregroundStyle(.secondary)
                    Text("\(model.events.count) events\(model.usedSimulator ? " · contains SIMULATED data" : "")")
                        .font(.callout.weight(.medium))
                }
            }
        }
    }

    private var eventTable: some View {
        List(filtered) { e in
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(e.timestamp, format: .dateTime.hour().minute().second().secondFraction(.fractional(3)))
                    .font(.caption.monospacedDigit())
                    .frame(width: 92, alignment: .leading)
                Text(e.kind.rawValue)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(e.kind == .error ? .red : .secondary)
                    .frame(width: 80, alignment: .leading)
                if let c = e.characteristic {
                    Text("\(c) \(GATTUUID.name(for: c) ?? "")")
                        .font(.caption)
                        .frame(width: 170, alignment: .leading)
                        .lineLimit(1)
                }
                VStack(alignment: .leading, spacing: 2) {
                    if let hex = e.hex { Text(hex).font(.caption.monospaced()) }
                    if let d = e.decoded { Text(d).font(.caption).foregroundStyle(d.hasPrefix("DECODE ERROR") ? .red : .secondary) }
                    if let m = e.message { Text(m).font(.caption) }
                }
            }
            .textSelection(.enabled)
        }
        .listStyle(.inset(alternatesRowBackgrounds: true))
    }
}
