import ActivityKit
import AppIntents
import Foundation
import SwiftUI
import WidgetKit

/// Live Activity « arrêt programmé » : écran verrouillé + Dynamic Island.
/// Le bouton « Annuler » appelle le PC directement depuis l'îlot.
struct KixouShutdownActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: KixouActivityAttributes.self) { context in
            ShutdownLockScreenCard(state: context.state)
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(T("Arrêt"), systemImage: "power")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(KixouWidgetTint.orange)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(timerInterval: shutdownTimerRange(state.deadline), countsDown: true)
                        .font(.system(size: 15, weight: .heavy, design: .rounded).monospacedDigit())
                        .foregroundStyle(KixouWidgetTint.orange)
                        .frame(maxWidth: 90)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 8) {
                        if let error = state.cancelError {
                            Text(T("Annulation impossible : %@", String(describing: error)))
                                .font(.system(size: 11, weight: .medium, design: .rounded))
                                .foregroundStyle(KixouWidgetTint.red)
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                        } else {
                            Text(T("Le PC va s'éteindre à %@.", String(describing: shutdownClock(state.deadline))))
                                .font(.system(size: 11, weight: .medium, design: .rounded))
                                .foregroundStyle(.secondary)
                        }
                        ShutdownCancelButton()
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 4)
                }
            } compactLeading: {
                Image(systemName: "power")
                    .foregroundStyle(KixouWidgetTint.orange)
            } compactTrailing: {
                Text(timerInterval: shutdownTimerRange(state.deadline), countsDown: true)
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
}

// MARK: - Intent

/// Exécuté par le bouton « Annuler » de la Live Activity : annule l'arrêt
/// côté PC puis referme l'activité. En cas d'échec, l'îlot affiche l'erreur.
struct KixouShutdownCancelIntent: LiveActivityIntent {
    static var title: LocalizedStringResource { LocalizedStringResource(stringLiteral: T("Annuler l'arrêt")) }
    static var description = IntentDescription(LocalizedStringResource(stringLiteral: T("Annule l'arrêt programmé du PC depuis la Dynamic Island.")))

    func perform() async throws -> some IntentResult {
        do {
            try await KixouControlClient.post("/api/system/shutdown-cancel")
            for activity in Activity<KixouActivityAttributes>.activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            for activity in Activity<KixouActivityAttributes>.activities {
                var state = activity.content.state
                state.cancelError = message
                await activity.update(ActivityContent(state: state, staleDate: state.deadline))
            }
        }
        return .result()
    }
}

// MARK: - Lock Screen

private struct ShutdownLockScreenCard: View {
    var state: KixouActivityAttributes.ContentState

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "power")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(KixouWidgetTint.orange)

            VStack(alignment: .leading, spacing: 1) {
                Text(state.label)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(.secondary)
                Text(timerInterval: shutdownTimerRange(state.deadline), countsDown: true)
                    .font(.system(size: 24, weight: .heavy, design: .rounded).monospacedDigit())
                    .foregroundStyle(KixouWidgetTint.orange)
                if let error = state.cancelError {
                    Text(T("Annulation impossible : %@", String(describing: error)))
                        .font(.caption2)
                        .foregroundStyle(KixouWidgetTint.red)
                        .lineLimit(2)
                } else {
                    Text(T("Extinction à %@", String(describing: shutdownClock(state.deadline))))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 0)

            ShutdownCancelButton()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .activityBackgroundTint(Color(red: 0.059, green: 0.075, blue: 0.141))
        .activitySystemActionForegroundColor(KixouWidgetTint.orange)
    }
}

// MARK: - Pieces

private struct ShutdownCancelButton: View {
    var body: some View {
        Button(intent: KixouShutdownCancelIntent()) {
            Label(T("Annuler"), systemImage: "xmark")
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(.black.opacity(0.85))
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(KixouWidgetTint.orange))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(T("Annuler l'arrêt programmé"))
    }
}

/// `ClosedRange` exige `lower <= upper` : on borne la date si l'échéance est passée.
private func shutdownTimerRange(_ deadline: Date) -> ClosedRange<Date> {
    let now = Date()
    return now...max(deadline, now.addingTimeInterval(1))
}

private func shutdownClock(_ date: Date) -> String {
    date.formatted(date: .omitted, time: .shortened)
}
