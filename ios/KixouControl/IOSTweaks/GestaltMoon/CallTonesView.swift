// SPDX-License-Identifier: GPL-3.0-only
// GestaltMoon — tonalités d'enregistrement d'appel (eliyaabouei-cloud, GNU GPL v3),
// écran natif Kixou Aurora : silencier, restaurer, verrouiller les fichiers.

import SwiftUI

struct CallTonesView: View {
    @StateObject private var model = ToneModel()

    var body: some View {
        List {
            Section {
                KITInfoRow(label: "Tonalités", value: model.silenced ? "Silencieuses" : "Normales")
                KITInfoRow(label: "Fichiers", value: model.locked ? "Verrouillés" : "Déverrouillés")
                KITInfoRow(label: "Sauvegarde", value: model.hasBackup ? "Disponible" : "Aucune")
                Text("Remplace les tonalités d'avertissement d'enregistrement d'appel (début et fin) par les fichiers silencieux fournis avec l'app. Les originaux sont sauvegardés avant la première modification.")
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if model.busy {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(model.busyTitle)
                            .font(.subheadline)
                            .foregroundStyle(KixouTheme.secondary)
                    }
                }
            } header: {
                HStack(spacing: 6) {
                    Text("Enregistrement d'appel")
                    Spacer(minLength: 4)
                    TechBadge(text: model.silenced ? "SILENCIEUSES" : "NORMALES",
                              tone: model.silenced ? .green : .neutral)
                }
            }

            Section {
                Button {
                    KixouHaptics.tap()
                    Task { await model.silence() }
                } label: {
                    Label("Silencier les tonalités", systemImage: "speaker.slash.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(KixouTheme.green)
                .disabled(model.busy || model.locked || model.silenced || !KITRuntime.isSupported())

                Button {
                    Task { await model.restore() }
                } label: {
                    Label("Restaurer les tonalités d'origine", systemImage: "arrow.uturn.backward")
                }
                .disabled(model.busy || model.locked || !model.hasBackup || !KITRuntime.isSupported())
            } header: {
                Text("Tonalités")
            } footer: {
                Text("Les fichiers StartDisclosureWithTone.m4a, StartDisclosure.caf et StopDisclosure.caf sont écrits dans CallServices/Greetings/default. Fermez l'app Téléphone ou redémarrez pour appliquer.")
            }

            Section {
                Button {
                    Task { await model.setLocked(!model.locked) }
                } label: {
                    Label(model.locked ? "Déverrouiller les fichiers" : "Verrouiller les fichiers",
                          systemImage: model.locked ? "lock.open" : "lock")
                }
                .disabled(model.busy || !KITRuntime.isSupported())
            } footer: {
                Text("Le verrouillage pose le drapeau immuable sur les fichiers : aucun outil ne peut modifier les tonalités tant qu'elles restent verrouillées.")
            }

            if !KITRuntime.isSupported() {
                Section {
                    KITNotice(text: "worse_query est corrigé sur cette version d'iOS : les écritures système ne fonctionneront pas.", tone: .red)
                }
            }
        }
        .navigationTitle("Tonalités d'appel")
        .navigationBarTitleDisplayMode(.inline)
        .kitAlert("Tonalités d'appel", message: $model.message)
        .task { await model.refresh() }
    }
}
