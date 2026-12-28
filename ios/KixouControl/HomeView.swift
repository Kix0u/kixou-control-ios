import SwiftUI

/// Console : pilotage rapide en liste groupée. Profil, mode nuit, Live Activity
/// et scènes. Les mesures détaillées vivent dans Apps et Puissance, l'énergie
/// dans Puissance › Énergie, la protection thermique dans Puissance.
struct HomeView: View {
    @EnvironmentObject var api: KixouAPI

    @State private var didLoad = false
    @State private var showEmergency = false
    @State private var showSceneEditor = false
    @State private var editingScene: KixouScene?
    @State private var prefillScene = false

    private var power: PowerMetrics? { api.telemetry.power }

    var body: some View {
        List {
            profileSection
            liveActivitySection
            scenesSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Console")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ConnectionStatusButton()
            }
        }
        .refreshable { await loadAll() }
        .task {
            if !didLoad {
                didLoad = true
                await loadAll()
            }
        }
        .confirmationDialog(T("Éteindre le PC instantanément ?"),
                            isPresented: $showEmergency,
                            titleVisibility: .visible) {
            Button(T("Éteindre maintenant"), role: .destructive) {
                Task { await api.emergencyShutdown() }
            }
            Button(T("Annuler"), role: .cancel) {}
        } message: {
            Text(T("shutdown /s /f /t 0 — le serveur et le hotspot s'arrêteront immédiatement."))
        }
        .sheet(isPresented: $showSceneEditor) {
            SceneEditorView(existing: editingScene, prefill: prefillScene)
                .environmentObject(api)
        }
    }

    private func loadAll() async {
        async let telemetry: Void = api.fetchTelemetry()
        async let bootstrap: Void = api.fetchBootstrap()
        async let night: Void = api.fetchNight()
        async let scenes: Void = api.fetchScenes()
        _ = await (telemetry, bootstrap, night, scenes)
    }

    private var profileTitle: String {
        switch api.profile {
        case "SUPREME_ECO": return T("Profil SUPRÊME · 1,2 GHz · 25 %")
        case "ULTRA_ECO": return T("Profil ULTRA-ECO · 22 threads en C6")
        case "LIGHT_ECO": return T("Profil LIGHT-ECO · 6 threads actifs")
        default: return T("Profil STOCK · gaming complet")
        }
    }

    // MARK: - Profil

    private var profileSection: some View {
        Section {
            VStack(spacing: 14) {
                PowerDial(watts: power?.totalWallWatts, size: 170)
                ProfileRail(current: api.profile) { profile in
                    Task { await api.setProfile(profile) }
                }
                HStack(spacing: 8) {
                    StatusPill(text: api.isConnected ? T("PC en ligne") : T("PC hors ligne"),
                               active: api.isConnected)
                    MeasurementBadge(source: power?.source)
                    Spacer(minLength: 4)
                    if api.isNightActive {
                        TechBadge(text: T("NUIT"), tone: .purple)
                    }
                }
                HStack(spacing: 10) {
                    ActionButton(title: api.isNightActive ? T("Quitter la nuit") : T("Mode nuit"),
                                 icon: api.isNightActive ? "sun.max.fill" : "moon.stars.fill",
                                 filled: false) {
                        KixouHaptics.tap()
                        Task { await api.toggleNightMode(!api.isNightActive) }
                    }
                    ActionButton(title: T("Arrêt"), icon: "power", tone: .red, filled: false) {
                        KixouHaptics.warning()
                        showEmergency = true
                    }
                }
            }
            .padding(.vertical, 6)
        } footer: {
            Text(T("%@ · Réglages complets et horaire du mode nuit dans Outils PC.", String(describing: profileTitle)))
        }
    }

    // MARK: - Live Activity (Dynamic Island)

    private var liveActivitySection: some View {
        Section {
            Toggle(isOn: $api.liveActivityOn) {
                Label(T("PC en direct (Dynamic Island)"), systemImage: "rectangle.topthird.inset.filled")
            }
            .tint(KixouTheme.accent)
        } header: {
            Text("Live Activity")
        } footer: {
            Text(T("CPU, GPU, RAM, température et consommation dans la Dynamic Island et sur l'écran verrouillé, avec Mode nuit, Éco/Stock, Son, Écran et Verrouiller. Hors ligne : bouton Réessayer. L'arrêt programmé s'annule aussi depuis l'îlot."))
        }
    }

    // MARK: - Scènes

    private var scenesSection: some View {
        Section {
            if api.scenes.isEmpty {
                EmptyStateRow(text: T("Aucune scène configurée."))
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(api.scenes) { scene in
                            SceneChip(scene: scene,
                                      onEdit: { value in
                                          editingScene = value
                                          showSceneEditor = true
                                      },
                                      onDelete: { value in
                                          Task { await api.deleteScene(value) }
                                      })
                        }
                    }
                    .padding(.vertical, 2)
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            }
            HStack(spacing: 10) {
                MiniButton(title: T("Nouvelle"), icon: "plus") {
                    editingScene = nil
                    prefillScene = false
                    showSceneEditor = true
                }
                MiniButton(title: T("État actuel"), icon: "camera") {
                    editingScene = nil
                    prefillScene = true
                    showSceneEditor = true
                }
                Spacer(minLength: 0)
            }
        } header: {
            Text(T("Scènes"))
        } footer: {
            Text(T("Raccourcis manuels à un toucher. Le mode nuit a son propre écran avec horaire dans Outils PC."))
        }
    }
}
