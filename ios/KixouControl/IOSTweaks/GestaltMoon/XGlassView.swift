// SPDX-License-Identifier: GPL-3.0-only
// GestaltMoon — Liquid Glass de X (Twitter) (eliyaabouei-cloud, GNU GPL v3),
// écran natif Kixou Aurora : active la refonte en verre de X en modifiant
// l'archive de feature switches du conteneur de l'app.

import SwiftUI

struct XGlassView: View {
    @StateObject private var glass = GlassStore()

    private var toggleBinding: Binding<Bool> {
        Binding(
            get: { glass.enabled },
            set: { newValue in
                KixouHaptics.tap()
                Task { await glass.setEnabled(newValue) }
            }
        )
    }

    private var canToggle: Bool {
        glass.phase == .ready && glass.available && !glass.busy
    }

    var body: some View {
        List {
            Section {
                KITInfoRow(label: "Application", value: glass.name)
                KITInfoRow(label: T("État"), value: statusLabel)
                if !glass.detail.isEmpty {
                    KITInfoRow(label: T("Compte X"), value: glass.detail)
                }
                if glass.phase == .checking {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(T("Analyse du conteneur de X…"))
                            .font(.subheadline)
                            .foregroundStyle(KixouTheme.secondary)
                    }
                }
            } header: {
                Text("X (Twitter)")
            } footer: {
                Text(T("L'archive TFSFeatureSwitches et le drapeau T1LiquidGlassRedesignPersistedGate sont modifiés dans les données locales de X. Aucune injection ni re-signature : la modification ne touche pas au binaire de l'app."))
            }

            Section {
                Toggle(isOn: toggleBinding) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(GMText("Enable the X (Twitter) glass redesign"))
                            .font(.body)
                            .foregroundStyle(KixouTheme.text)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(T("Redémarrez X complètement après le changement : l'app réécrit sa configuration en mémoire au lancement."))
                            .font(.caption)
                            .foregroundStyle(KixouTheme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(KixouTheme.accent)
                .disabled(!canToggle)
            }

            if glass.phase == .needsAccess {
                Section {
                    KITNotice(text: T("Accès au conteneur de X indisponible (worse_query non pris en charge ou X non installée)."), tone: .orange)
                }
            } else if glass.phase == .ready && !glass.available && !glass.busy {
                Section {
                    KITNotice(text: T("X n'est pas installée, ouverte au moins une fois, ou sa configuration de feature switches est introuvable."), tone: .orange, icon: "info.circle.fill")
                }
            }

            if let message = glass.message {
                Section {
                    KITNotice(text: message, tone: .green, icon: "checkmark.circle.fill")
                } footer: {
                    Text(T("X doit être entièrement quittée, puis l'appareil redémarré de force pour appliquer le changement."))
                }
            }
            if let errorText = glass.errorText {
                Section {
                    KITNotice(text: errorText, tone: .red, icon: "xmark.octagon.fill")
                }
            }

            Section {
                Button {
                    Task { await glass.bootstrap() }
                } label: {
                    Label(GMText("Reload"), systemImage: "arrow.clockwise")
                }
                .disabled(glass.busy)
            }
        }
        .navigationTitle(T("Liquid Glass de X"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await glass.bootstrap() }
    }

    private var statusLabel: String {
        if glass.busy { return T("Traitement…") }
        switch glass.phase {
        case .idle: return "—"
        case .checking: return T("Analyse…")
        case .needsAccess: return T("Accès indisponible")
        case .ready: return glass.available ? (glass.enabled ? T("Activé") : T("Désactivé")) : T("Introuvable")
        }
    }
}
