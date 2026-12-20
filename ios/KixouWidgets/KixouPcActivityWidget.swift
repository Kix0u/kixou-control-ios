import ActivityKit
import SwiftUI
import WidgetKit

/// Draws `KixouPcActivityAttributes`: the PC's live numbers (CPU, GPU,
/// temperature, wall power, profile, night mode) in the Dynamic Island and on
/// the Lock Screen, with quick actions that talk to the PC directly.
struct KixouPcActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: KixouPcActivityAttributes.self) { context in
            KixouPcLockScreenCard(state: context.state)
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    PcGlyph(state: state, size: 34)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(PcFormat.profileShort(state.profile))
                        .font(.system(size: 10, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(.white.opacity(0.12)))
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text("PC en direct")
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if state.connected {
                        VStack(spacing: 10) {
                            PcMetricsRow(state: state)
                            PcQuickActions(state: state)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 2)
                        .padding(.bottom, 4)
                    } else {
                        Text("PC injoignable — ouvre Control Center pour réessayer.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.bottom, 6)
                    }
                }
            } compactLeading: {
                Image(systemName: state.connected ? "desktopcomputer" : "wifi.slash")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(state.connected ? KixouWidgetTint.green : KixouWidgetTint.red)
            } compactTrailing: {
                if state.connected {
                    Text(PcFormat.percent(state.cpuUsage))
                        .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(KixouWidgetTint.cyan)
                } else {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(KixouWidgetTint.red)
                }
            } minimal: {
                Image(systemName: state.connected ? "desktopcomputer" : "wifi.slash")
                    .foregroundStyle(state.connected ? KixouWidgetTint.green : KixouWidgetTint.red)
            }
            .keylineTint(state.connected ? KixouWidgetTint.green : KixouWidgetTint.red)
        }
    }
}

// MARK: - Pieces

private typealias PcState = KixouPcActivityAttributes.ContentState

/// A small badge: the PC symbol on green while connected, red once offline.
private struct PcGlyph: View {
    var state: PcState
    var size: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(state.connected ? KixouWidgetTint.green : KixouWidgetTint.red)
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: state.connected ? "desktopcomputer" : "wifi.slash")
                    .font(.system(size: size * 0.46, weight: .bold))
                    .foregroundStyle(.black.opacity(0.82))
            }
    }
}

/// CPU, GPU, temperature and wall power in one line of four cells.
private struct PcMetricsRow: View {
    var state: PcState

    var body: some View {
        HStack(spacing: 6) {
            cell("CPU", PcFormat.percent(state.cpuUsage), KixouWidgetTint.cyan)
            cell("GPU", PcFormat.percent(state.gpuUsage), KixouWidgetTint.violet)
            cell("TEMP", PcFormat.temperature(state.cpuTemp ?? state.gpuTemp), KixouWidgetTint.orange)
            cell("WATT", PcFormat.watts(state.watts), KixouWidgetTint.green)
        }
    }

    private func cell(_ label: String, _ value: String, _ tint: Color) -> some View {
        VStack(spacing: 1) {
            Text(label)
                .font(.system(size: 8, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.55))
                .lineLimit(1)
            Text(value)
                .font(.system(size: 14, weight: .heavy, design: .rounded))
                .foregroundStyle(tint)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
    }
}

/// The three quick actions: night mode, eco/stock profile, lock. Each button
/// runs its intent in the extension, which also refreshes the activity.
private struct PcQuickActions: View {
    var state: PcState

    private var isEco: Bool { state.profile == "ULTRA_ECO" }

    var body: some View {
        HStack(spacing: 6) {
            Button(intent: KixouPcNightModeIntent()) {
                actionLabel("Nuit",
                            symbol: state.nightMode ? "moon.fill" : "moon",
                            tint: KixouWidgetTint.violet,
                            active: state.nightMode)
            }
            .buttonStyle(.plain)

            Button(intent: KixouPcProfileToggleIntent()) {
                actionLabel(isEco ? "Stock" : "Éco",
                            symbol: isEco ? "bolt.fill" : "leaf.fill",
                            tint: isEco ? KixouWidgetTint.cyan : KixouWidgetTint.green,
                            active: isEco)
            }
            .buttonStyle(.plain)

            Button(intent: KixouPcLockIntent()) {
                actionLabel("Verrouiller", symbol: "lock.fill",
                            tint: KixouWidgetTint.orange, active: false)
            }
            .buttonStyle(.plain)
        }
    }

    private func actionLabel(_ title: String, symbol: String,
                             tint: Color, active: Bool) -> some View {
        Label(title, systemImage: symbol)
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .foregroundStyle(active ? Color.black.opacity(0.85) : Color.white.opacity(0.9))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(
                Capsule().fill(active ? tint : Color.white.opacity(0.12))
            )
    }
}

// MARK: - Lock Screen

private struct KixouPcLockScreenCard: View {
    var state: PcState

    private var subtitle: String {
        if !state.connected { return "PC injoignable" }
        let profile = PcFormat.profileShort(state.profile)
        return state.nightMode ? "\(profile) · mode nuit" : profile
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                PcGlyph(state: state, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text("PC en direct")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if state.connected {
                    Image(systemName: state.nightMode ? "moon.fill" : "desktopcomputer")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(state.nightMode ? KixouWidgetTint.violet
                                                          : KixouWidgetTint.green)
                }
            }
            if state.connected {
                PcMetricsRow(state: state)
                PcQuickActions(state: state)
            } else {
                Text("Ouvre Control Center pour te reconnecter au PC.")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(
            LinearGradient(
                colors: [Color(red: 0.102, green: 0.125, blue: 0.220),
                         Color(red: 0.059, green: 0.075, blue: 0.141)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .activityBackgroundTint(Color(red: 0.059, green: 0.075, blue: 0.141))
        .activitySystemActionForegroundColor(.white)
    }
}

// MARK: - Formatting

private enum PcFormat {
    static func percent(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: "%.0f %%", value)
    }

    static func temperature(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: "%.0f °C", value)
    }

    static func watts(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: "%.0f W", value)
    }

    static func profileShort(_ raw: String) -> String {
        switch raw {
        case "SUPREME_ECO": return "SUPRÊME"
        case "ULTRA_ECO": return "ULTRA"
        case "LIGHT_ECO": return "LIGHT"
        case "STOCK_GAMING": return "STOCK"
        default: return raw.replacingOccurrences(of: "_", with: " ")
        }
    }
}
