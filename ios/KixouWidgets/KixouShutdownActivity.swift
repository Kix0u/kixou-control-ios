import ActivityKit
import SwiftUI
import WidgetKit

/// Live Activity « arrêt programmé » : écran verrouillé + Dynamic Island.
struct KixouShutdownActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: KixouActivityAttributes.self) { context in
            HStack(spacing: 12) {
                Image(systemName: "power")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(KixouWidgetTint.orange)

                VStack(alignment: .leading, spacing: 1) {
                    Text(context.state.label)
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(.secondary)
                    Text(timerInterval: timerRange(context.state.deadline), countsDown: true)
                        .font(.system(size: 24, weight: .heavy, design: .rounded).monospacedDigit())
                        .foregroundStyle(KixouWidgetTint.orange)
                }

                Spacer(minLength: 0)

                Text("CONTROL CENTER")
                    .font(.system(size: 8, weight: .heavy, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .activityBackgroundTint(Color(red: 0.059, green: 0.075, blue: 0.141))
            .activitySystemActionForegroundColor(KixouWidgetTint.orange)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Arrêt", systemImage: "power")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(KixouWidgetTint.orange)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(timerInterval: timerRange(context.state.deadline), countsDown: true)
                        .font(.system(size: 15, weight: .heavy, design: .rounded).monospacedDigit())
                        .foregroundStyle(KixouWidgetTint.orange)
                        .frame(maxWidth: 90)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text("Le PC va s'éteindre — annule depuis Control Center.")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            } compactLeading: {
                Image(systemName: "power")
                    .foregroundStyle(KixouWidgetTint.orange)
            } compactTrailing: {
                Text(timerInterval: timerRange(context.state.deadline), countsDown: true)
                    .font(.system(size: 12, weight: .bold, design: .rounded).monospacedDigit())
                    .frame(width: 48)
                    .foregroundStyle(KixouWidgetTint.orange)
            } minimal: {
                Image(systemName: "power")
                    .foregroundStyle(KixouWidgetTint.orange)
            }
            .keylineTint(KixouWidgetTint.orange)
        }
    }

    /// `ClosedRange` exige `lower <= upper` : on borne la date si l'échéance est passée.
    private func timerRange(_ deadline: Date) -> ClosedRange<Date> {
        let now = Date()
        return now...max(deadline, now.addingTimeInterval(1))
    }
}
