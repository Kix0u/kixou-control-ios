import ActivityKit
import Foundation
import SwiftUI
import WidgetKit

/// Draws `KixouPcActivityAttributes`: the PC's live numbers (CPU, GPU, RAM,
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
                    Text(state.connected ? T("PC en direct") : T("PC injoignable"))
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if state.connected {
                        VStack(spacing: 8) {
                            PcMetricsRow(state: state)
                            PcQuickActions(state: state)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 2)
                        .padding(.bottom, 4)
                    } else {
                        VStack(spacing: 8) {
                            Text(T("Vérifie le réseau puis réessaie."))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                            Button(intent: KixouPcRefreshIntent()) {
                                Label(T("Réessayer"), systemImage: "arrow.clockwise")
                                    .font(.system(size: 12, weight: .bold, design: .rounded))
                                    .foregroundStyle(.black.opacity(0.85))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 6)
                                    .background(Capsule().fill(KixouWidgetTint.cyan))
                            }
                            .buttonStyle(.plain)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 4)
                    }
                }
            } compactLeading: {
                Image(systemName: state.connected ? "desktopcomputer" : "wifi.slash")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(state.statusTint)
            } compactTrailing: {
                if !state.connected {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(KixouWidgetTint.red)
                } else if state.isHot, let temp = state.hottestTemp {
                    Text(PcFormat.compactTemperature(temp))
                        .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(KixouWidgetTint.red)
                } else {
                    Text(PcFormat.percent(state.cpuUsage))
                        .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(KixouWidgetTint.cyan)
                }
            } minimal: {
                Image(systemName: state.connected ? "desktopcomputer" : "wifi.slash")
                    .foregroundStyle(state.statusTint)
            }
            .keylineTint(state.statusTint)
        }
    }
}

// MARK: - Pieces

private typealias PcState = KixouPcActivityAttributes.ContentState

private extension PcState {
    /// Hottest of the CPU and GPU readings, when one is available.
    var hottestTemp: Double? {
        [cpuTemp, gpuTemp].compactMap { $0 }.max()
    }

    /// True from 85 °C: the island then warns in red/orange instead of green.
    var isHot: Bool { (hottestTemp ?? 0) >= 85 }

    /// Any profile other than STOCK is an eco profile.
    var isEco: Bool { profile != "STOCK_GAMING" }

    var statusTint: Color {
        if !connected { return KixouWidgetTint.red }
        return isHot ? KixouWidgetTint.orange : KixouWidgetTint.green
    }
}

/// A small badge: the PC symbol on green while connected, red once offline,
/// orange when running hot.
private struct PcGlyph: View {
    var state: PcState
    var size: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(state.statusTint)
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: state.connected ? "desktopcomputer" : "wifi.slash")
                    .font(.system(size: size * 0.46, weight: .bold))
                    .foregroundStyle(.black.opacity(0.82))
            }
    }
}

/// CPU, GPU, RAM, temperature and wall power in one line of five cells.
private struct PcMetricsRow: View {
    var state: PcState

    var body: some View {
        HStack(spacing: 4) {
            cell("CPU", PcFormat.percent(state.cpuUsage), KixouWidgetTint.cyan)
            cell("GPU", PcFormat.percent(state.gpuUsage), KixouWidgetTint.violet)
            cell("RAM", PcFormat.percent(state.ramUsage), KixouWidgetTint.green)
            cell(T("TEMP"), PcFormat.temperature(state.hottestTemp),
                 state.isHot ? KixouWidgetTint.red : KixouWidgetTint.orange)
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
                .font(.system(size: 13, weight: .heavy, design: .rounded))
                .foregroundStyle(tint)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity)
    }
}

/// The five quick actions: night mode, eco/stock profile, sound, screens and
/// lock. Each button runs its intent in the extension, which also refreshes
/// the activity.
private struct PcQuickActions: View {
    var state: PcState

    private var isEco: Bool { state.profile != "STOCK_GAMING" }
    private var isMuted: Bool { state.audioMuted ?? false }
    private var screenOff: Bool { state.screenOff ?? false }

    var body: some View {
        HStack(spacing: 4) {
            Button(intent: KixouPcNightModeIntent()) {
                actionLabel(T("Nuit"),
                            symbol: state.nightMode ? "moon.fill" : "moon",
                            tint: KixouWidgetTint.violet,
                            active: state.nightMode)
            }
            .buttonStyle(.plain)

            Button(intent: KixouPcProfileToggleIntent()) {
                actionLabel(isEco ? T("Éco") : "Stock",
                            symbol: isEco ? "leaf.fill" : "bolt.fill",
                            tint: KixouWidgetTint.green,
                            active: isEco)
            }
            .buttonStyle(.plain)

            Button(intent: KixouPcAudioIntent()) {
                actionLabel(isMuted ? T("Muet") : T("Son"),
                            symbol: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                            tint: KixouWidgetTint.cyan,
                            active: isMuted)
            }
            .buttonStyle(.plain)

            Button(intent: KixouPcScreenIntent()) {
                actionLabel(screenOff ? T("Éteint") : T("Écran"),
                            symbol: "desktopcomputer",
                            tint: KixouWidgetTint.orange,
                            active: screenOff)
            }
            .buttonStyle(.plain)

            Button(intent: KixouPcLockIntent()) {
                actionLabel(T("Verrou"), symbol: "lock.fill",
                            tint: KixouWidgetTint.orange, active: false)
            }
            .buttonStyle(.plain)
        }
    }

    /// One pill of the five-button row. The font, spacing and paddings keep
    /// the longest label (T("Verrou")) inside its 64 pt share of the 371 pt
    /// expanded island; `minimumScaleFactor` is only a safety net.
    private func actionLabel(_ title: String, symbol: String,
                             tint: Color, active: Bool) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol)
            Text(title)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .font(.system(size: 10, weight: .bold, design: .rounded))
        .foregroundStyle(active ? Color.black.opacity(0.85) : Color.white.opacity(0.9))
        .padding(.horizontal, 3)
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
        if !state.connected { return T("PC injoignable") }
        let profile = PcFormat.profileShort(state.profile)
        return state.nightMode ? T("%@ · mode nuit", String(describing: profile)) : profile
    }

    private var headerTint: Color {
        if state.isHot { return KixouWidgetTint.red }
        return state.nightMode ? KixouWidgetTint.violet : KixouWidgetTint.green
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                PcGlyph(state: state, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(T("PC en direct"))
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if state.connected {
                    VStack(alignment: .trailing, spacing: 2) {
                        Image(systemName: state.nightMode ? "moon.fill" : "desktopcomputer")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(headerTint)
                        Text(T("maj %@", PcFormat.clock(state.updatedAt)))
                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.55))
                            .monospacedDigit()
                    }
                }
            }
            if state.connected {
                PcMetricsRow(state: state)
                PcQuickActions(state: state)
            } else {
                HStack(spacing: 10) {
                    Text(T("PC injoignable — vérifie le réseau."))
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.7))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button(intent: KixouPcRefreshIntent()) {
                        Label(T("Réessayer"), systemImage: "arrow.clockwise")
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .foregroundStyle(.black.opacity(0.85))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(KixouWidgetTint.cyan))
                    }
                    .buttonStyle(.plain)
                }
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

    static func compactTemperature(_ value: Double) -> String {
        String(format: "%.0f°", value)
    }

    static func watts(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: "%.0f W", value)
    }

    static func clock(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    static func profileShort(_ raw: String) -> String {
        switch raw {
        case "SUPREME_ECO": return T("SUPRÊME")
        case "ULTRA_ECO": return "ULTRA"
        case "LIGHT_ECO": return "LIGHT"
        case "STOCK_GAMING": return "STOCK"
        default: return raw.replacingOccurrences(of: "_", with: " ")
        }
    }
}
