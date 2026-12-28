// SPDX-License-Identifier: GPL-3.0-only
// GestaltMoon — changer la résolution de rendu (eliyaabouei-cloud, GNU GPL v3),
// écran natif Kixou Aurora : préréglages Displays.json, valeur personnalisée,
// restauration et retour à la résolution native.

import SwiftUI

struct ResolutionView: View {
    @State private var presets: [DisplayPreset] = DisplayPreset.catalog
    @State private var selection = ""
    @State private var customWidth = ""
    @State private var customHeight = ""
    @State private var currentText = "—"
    @State private var nativeText = "—"
    @State private var hasBackup = false
    @State private var busy = false
    @State private var message: String?
    @State private var confirmReset = false
    @State private var showRespring = false

    private var chosen: DisplayPreset? { presets.first { $0.id == selection } }

    private var target: (width: Int, height: Int)? {
        if selection == "custom" {
            guard let w = Int(customWidth), let h = Int(customHeight) else { return nil }
            return (w, h)
        }
        if let preset = chosen { return (preset.width, preset.height) }
        return nil
    }

    private var targetValid: Bool {
        guard let target else { return false }
        return target.width >= 320 && target.height >= 480
            && target.width <= 4096 && target.height <= 4096
    }

    var body: some View {
        List {
            Section {
                KITInfoRow(label: T("Résolution actuelle"), value: currentText)
                KITInfoRow(label: T("Résolution native"), value: nativeText)
                Text(T("L'écriture se fait dans com.apple.iokit.IOMobileGraphicsFamily.plist (canvas_width, canvas_height). Le plist d'origine est sauvegardé avant la première modification."))
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text(T("Affichage"))
            }

            Section {
                Picker(T("Résolution"), selection: $selection) {
                    Text(T("Choisir…")).tag("")
                    ForEach(presets) { preset in
                        Text("\(preset.width) × \(preset.height)\(preset.names.isEmpty ? "" : " · \(preset.names)")")
                            .tag(preset.id)
                    }
                    Text(T("Personnalisée")).tag("custom")
                }
                if selection == "custom" {
                    HStack {
                        TextField("Largeur", text: $customWidth)
                            .keyboardType(.numberPad)
                            .font(.subheadline.monospacedDigit())
                        Text("×")
                            .foregroundStyle(KixouTheme.secondary)
                        TextField("Hauteur", text: $customHeight)
                            .keyboardType(.numberPad)
                            .font(.subheadline.monospacedDigit())
                    }
                } else if let preset = chosen, !preset.names.isEmpty {
                    Text(T("Appareils d'origine : %@", String(describing: preset.names)))
                        .font(.caption)
                        .foregroundStyle(KixouTheme.secondary)
                }
                if !targetValid && (selection != "" ) {
                    Text(T("Entrez une largeur et une hauteur entre 320×480 et 4096×4096."))
                        .font(.caption)
                        .foregroundStyle(KixouTheme.orange)
                }
            } header: {
                Text(T("Choisir"))
            } footer: {
                Text(T("Une résolution trop élevée peut rendre l'écran illisible. En cas de problème, redémarrez en mode sans échec ou restaurez l'original."))
            }

            Section {
                Button {
                    apply()
                } label: {
                    Label(busy ? T("Application…") : T("Appliquer la résolution"), systemImage: "checkmark.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(KixouTheme.green)
                .disabled(busy || !targetValid || !KITRuntime.isSupported())

                Button {
                    restore()
                } label: {
                    Label(T("Restaurer l'original"), systemImage: "arrow.uturn.backward")
                }
                .disabled(busy || !hasBackup || !KITRuntime.isSupported())

                Button(role: .destructive) {
                    confirmReset = true
                } label: {
                    Label(T("Revenir à la résolution native"), systemImage: "trash")
                }
                .disabled(busy || !KITRuntime.isSupported())

                if busy {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(T("Traitement…"))
                            .font(.subheadline)
                            .foregroundStyle(KixouTheme.secondary)
                    }
                }
                if !KITRuntime.isSupported() {
                    KITNotice(text: T("worse_query est corrigé sur cette version d'iOS : les écritures système ne fonctionneront pas."), tone: .red)
                }
            } header: {
                HStack(spacing: 6) {
                    Text(T("Appliquer"))
                    Spacer(minLength: 4)
                    if hasBackup {
                        TechBadge(text: T("SAUVEGARDE"), tone: .green)
                    }
                }
            } footer: {
                Text(T("Un respring ou un redémarrage complet est nécessaire pour appliquer la nouvelle résolution."))
            }

            if hasBackup {
                Section {
                    Button {
                        showRespring = true
                    } label: {
                        Label(GMText("Refresh SpringBoard"), systemImage: "arrow.clockwise")
                    }
                }
            }
        }
        .navigationTitle(GMText("Change Resolution"))
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $showRespring) { NeoSpringView() }
        .kitAlert(GMText("Change Resolution"), message: $message)
        .alert(T("Revenir à la résolution native ?"), isPresented: $confirmReset) {
            Button(T("Annuler"), role: .cancel) {}
            Button(T("Supprimer"), role: .destructive) { resetNative() }
        } message: {
            Text(T("Le plist de résolution est supprimé et la sauvegarde est effacée. iOS revient à la résolution native de l'appareil."))
        }
        .onAppear {
            if nativeText == "—" {
                let native = ResolutionStore.nativePreset
                nativeText = "\(native.width) × \(native.height)"
            }
            refresh()
        }
    }

    private func refresh() {
        if let current = ResolutionStore.currentOverride() {
            currentText = "\(current.width) × \(current.height)"
        } else {
            currentText = T("Native (aucune surcharge)")
        }
        hasBackup = ResolutionStore.hasBackup
    }

    private func apply() {
        guard let target, targetValid, !busy else { return }
        busy = true
        KixouHaptics.tap()
        Task {
            let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
                do {
                    try ResolutionStore.setResolution(width: target.width, height: target.height,
                                                      log: { TweakLogStore.shared.log("[gm-res] " + $0) })
                    return .success(())
                } catch {
                    return .failure(error)
                }
            }.value
            busy = false
            switch result {
            case .success:
                KixouHaptics.success()
                message = T("Résolution %@ × %@ écrite et vérifiée. Faites un respring ou redémarrez l'appareil pour l'appliquer.", String(describing: target.width), String(describing: target.height))
            case .failure(let error):
                KixouHaptics.error()
                message = T("Échec : %@", String(describing: error.localizedDescription))
            }
            refresh()
        }
    }

    private func restore() {
        guard !busy else { return }
        busy = true
        Task {
            let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
                do {
                    try ResolutionStore.restore(log: { TweakLogStore.shared.log("[gm-res] " + $0) })
                    return .success(())
                } catch {
                    return .failure(error)
                }
            }.value
            busy = false
            switch result {
            case .success:
                KixouHaptics.success()
                message = T("Résolution d'origine restaurée. Faites un respring ou redémarrez l'appareil.")
            case .failure(let error):
                KixouHaptics.error()
                message = T("Échec : %@", String(describing: error.localizedDescription))
            }
            refresh()
        }
    }

    private func resetNative() {
        guard !busy else { return }
        busy = true
        Task {
            let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
                do {
                    try ResolutionStore.resetResolution(log: { TweakLogStore.shared.log("[gm-res] " + $0) })
                    return .success(())
                } catch {
                    return .failure(error)
                }
            }.value
            busy = false
            switch result {
            case .success:
                KixouHaptics.success()
                message = T("Surcharge supprimée. Faites un respring ou redémarrez l'appareil.")
            case .failure(let error):
                KixouHaptics.error()
                message = T("Échec : %@", String(describing: error.localizedDescription))
            }
            refresh()
        }
    }
}
