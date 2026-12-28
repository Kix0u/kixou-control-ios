// SPDX-License-Identifier: GPL-3.0-only
//
//  HomePresetView.swift
//  Préréglages d'écran d'accueil GestaltMoon, écran natif Kixou Aurora :
//  enregistrer la disposition courante sous un nom, l'appliquer, la supprimer.
//

import SwiftUI

struct HomePresetView: View {
    @StateObject private var model = HomePresetModel()
    @State private var naming = false
    @State private var name = ""
    @State private var showRespring = false

    var body: some View {
        List {
            Section {
                Button {
                    name = Self.defaultName()
                    naming = true
                } label: {
                    Label(GMText("Save current Home Screen"), systemImage: "square.and.arrow.down")
                }
                .disabled(model.busy)
                .alert(GMText("Save Home Screen"), isPresented: $naming) {
                    TextField(GMText("Name"), text: $name)
                    Button(GMText("Save")) {
                        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !title.isEmpty else { return }
                        KixouHaptics.tap()
                        Task { await model.savePreset(title) }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button(GMText("Cancel"), role: .cancel) {}
                } message: {
                    Text(T("Enregistre la disposition actuelle de l'écran d'accueil sous un nom."))
                }
                if model.busy {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(model.busyTitle)
                            .font(.subheadline)
                            .foregroundStyle(KixouTheme.secondary)
                    }
                }
            } footer: {
                Text(T("Enregistre la disposition actuelle de l'écran d'accueil (pages, dossiers, dock et icônes WebClip) sous un nom, puis la restaure à tout moment."))
            }

            Section {
                if model.presets.isEmpty {
                    EmptyStateRow(text: T("Aucun écran d'accueil enregistré pour l'instant."))
                } else {
                    ForEach(model.presets) { preset in row(preset) }
                }
            } header: {
                Text(GMText("Home Screen Presets"))
            }
        }
        .navigationTitle(GMText("Home Screen Presets"))
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $showRespring) { NeoSpringView() }
        .alert(GMText("Home Screen Presets"), isPresented: Binding(
            get: { model.alertMessage != nil },
            set: { if !$0 { model.alertMessage = nil } }
        )) {
            if model.offerRespring {
                Button(GMText("Refresh SpringBoard")) {
                    model.alertMessage = nil
                    showRespring = true
                }
                Button(GMText("Later"), role: .cancel) { model.alertMessage = nil }
            } else {
                Button(GMText("OK"), role: .cancel) { model.alertMessage = nil }
            }
        } message: {
            Text(model.alertMessage ?? "")
        }
        .onAppear { model.refresh() }
    }

    private func row(_ preset: HomePresetStore.HomePreset) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(preset.name)
                    .font(.body)
                    .foregroundStyle(KixouTheme.text)
                    .lineLimit(1)
                Text(KITFormat.date(preset.date))
                    .font(.caption2)
                    .foregroundStyle(KixouTheme.secondary)
            }
            Spacer(minLength: 8)
            Button(GMText("Apply")) {
                KixouHaptics.tap()
                Task { await model.restorePreset(preset) }
            }
            .buttonStyle(.bordered)
            .disabled(model.busy)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                model.deletePreset(preset)
            } label: {
                Label(GMText("Delete"), systemImage: "trash")
            }
        }
    }

    private static func defaultName() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.dateFormat = "d MMM HH:mm"
        return formatter.string(from: Date())
    }
}

@MainActor
final class HomePresetModel: ObservableObject {
    @Published var presets: [HomePresetStore.HomePreset] = []
    @Published var busy = false
    @Published var busyTitle = ""
    @Published var alertMessage: String?
    @Published var offerRespring = false

    init() {
        presets = HomePresetStore.shared.listPresets()
    }

    func refresh() {
        presets = HomePresetStore.shared.listPresets()
    }

    func savePreset(_ name: String) async {
        guard !busy else { return }
        busy = true
        busyTitle = GMText("Saving Home Screen…")
        let result: Result<HomePresetStore.HomePreset, Error> = await Task.detached(priority: .userInitiated) {
            do { return .success(try HomePresetStore.shared.savePreset(name: name, log: homePresetLog)) }
            catch { return .failure(error) }
        }.value
        busy = false
        presets = HomePresetStore.shared.listPresets()
        switch result {
        case .success:
            offerRespring = false
            KixouHaptics.success()
            alertMessage = GMText("Home Screen saved.")
        case .failure(let error):
            offerRespring = false
            KixouHaptics.error()
            alertMessage = GMText("Couldn’t save: ") + error.localizedDescription
        }
    }

    func restorePreset(_ preset: HomePresetStore.HomePreset) async {
        guard !busy else { return }
        busy = true
        busyTitle = GMText("Restoring Home Screen…")
        let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
            do { try HomePresetStore.shared.restorePreset(name: preset.name, log: homePresetLog); return .success(()) }
            catch { return .failure(error) }
        }.value
        busy = false
        switch result {
        case .success:
            offerRespring = true
            KixouHaptics.success()
            alertMessage = GMText("Home Screen restored. Refresh SpringBoard to see it.")
        case .failure(let error):
            offerRespring = false
            KixouHaptics.error()
            alertMessage = GMText("Couldn’t restore: ") + error.localizedDescription
        }
    }

    func deletePreset(_ preset: HomePresetStore.HomePreset) {
        HomePresetStore.shared.deletePreset(name: preset.name)
        presets = HomePresetStore.shared.listPresets()
    }
}

/// Journal des préréglages d'écran d'accueil (thread principal pour TweakLogStore).
private func homePresetLog(_ message: String) {
    DispatchQueue.main.async { TweakLogStore.shared.log("[gm-home-presets] " + message) }
}
