import SwiftUI
import T3Core

enum Palette {
    static let pace = Color(red: 1.00, green: 0.55, blue: 0.20)
    static let speed = Color(red: 0.25, green: 0.70, blue: 1.00)
    static let distance = Color(red: 0.35, green: 0.85, blue: 0.55)
    static let incline = Color(red: 0.80, green: 0.55, blue: 1.00)
    static let time = Color(red: 0.95, green: 0.80, blue: 0.30)
}

struct Card<Content: View>: View {
    var padding: CGFloat = 18
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.primary.opacity(0.06)))
    }
}

/// One metric. Stale or missing values are visibly different from live ones.
struct MetricCard: View {
    let title: String
    let value: String
    let unit: String
    var secondary: String? = nil
    var accent: Color
    var isStale: Bool
    var isAvailable: Bool = true
    var source: MetricSource? = nil
    var valueSize: CGFloat = 44

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Circle().fill(accent).frame(width: 8, height: 8)
                    Text(title.uppercased())
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .tracking(1.2)
                    Spacer()
                    if source == .calculated {
                        Text("CALC")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(.quaternary, in: Capsule())
                            .help("Calculated by this app, not reported by the treadmill")
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(isAvailable ? value : "--")
                        .font(.system(size: valueSize, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    Text(unit)
                        .font(.title3.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                Text(isAvailable ? (secondary ?? " ") : "Not reported by treadmill")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .opacity(isStale || !isAvailable ? 0.38 : 1)
        }
    }
}

struct StatusPill: View {
    let state: ConnectionState
    var simulated = false

    private var color: Color {
        switch state {
        case .streaming: return simulated ? .purple : .green
        case .stale, .waitingForData, .reconnecting: return .orange
        case .failed, .bluetoothUnavailable: return .red
        case .scanning, .connecting, .discoveringServices, .subscribing: return .blue
        case .inspecting: return .teal
        case .idle: return .gray
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 9, height: 9)
                .shadow(color: color.opacity(0.7), radius: state == .streaming ? 4 : 0)
            Text(simulated ? "Simulator running" : state.label)
                .font(.callout.weight(.medium))
                .lineLimit(2)
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(color.opacity(0.14), in: Capsule())
    }
}

struct SignalBars: View {
    let rssi: Int

    private var level: Int {
        switch rssi {
        case (-60)...: return 4
        case (-70)...: return 3
        case (-80)...: return 2
        case (-90)...: return 1
        default: return 0
        }
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0 ..< 4) { i in
                RoundedRectangle(cornerRadius: 1)
                    .fill(i < level ? Color.primary : Color.primary.opacity(0.18))
                    .frame(width: 4, height: CGFloat(5 + i * 4))
            }
        }
        .help("\(rssi) dBm")
    }
}

struct Chip: View {
    let text: String
    var color: Color = .secondary

    var body: some View {
        Text(text)
            .font(.caption.monospaced())
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.15), in: RoundedRectangle(cornerRadius: 5))
    }
}
