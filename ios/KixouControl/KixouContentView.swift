import SwiftUI
import UIKit
import Combine

struct KixouContentView: View {
    @EnvironmentObject var api: KixouAPI
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedTab: KixouTab = .home
    @State private var showAuthSheet = false
    /// Date à laquelle le bandeau « PC injoignable » a été masqué (bouton ×) ;
    /// nil = bandeau autorisé. Il redevient autorisé à la fin du délai réglé
    /// dans « Connexion au PC » (ou jamais tant que la réapparition est
    /// désactivée), et dès que le PC répond de nouveau.
    @State private var offlineBannerHiddenAt: Date?
    @State private var hiddenAuthBanner = false
    @State private var deepLink: KixouNotificationRoute?
    @State private var showOnboarding = false
    /// Erreur laissée par KixouLiveContainerBoot quand le dernier lancement
    /// invité (ou SideStore intégré) a échoué : affichée dès le retour sur
    /// Control Center, sans attendre l'écran LiveContainer.
    @State private var bootError: String?
    @AppStorage("kixou_onboarded") private var onboarded = false
    /// Automatic LAN search: runs when the saved server does not answer, so
    /// moving from the PC hotspot to the Box network reconnects by itself.
    @StateObject private var autoDiscovery = KixouDiscovery()
    // WorkSlop stores: one owner for the whole app so switching tabs keeps
    // the staged tweaks, the staged icons and the pairing + VPN gate.
    @StateObject private var workSlopSelection = SelectionStore()
    @StateObject private var workSlopStatus = StatusStore()
    @StateObject private var workSlopIconStage = IconStage()

    var body: some View {
        // Five tabs only (Console, Apps, Puissance, Tweaks, Autre): iPhone
        // collapses a sixth one into a system « Plus » list. Each tab owns its
        // screens; Autre only holds Control Center and a PC tools sub-list, so
        // no tab is reachable from another tab.
        VStack(spacing: 0) {
            // The PC banners sit above the tabs, not over them: they push the
            // screen down instead of covering the top of the current tab.
            if api.authRequired {
                if !hiddenAuthBanner {
                    AuthBanner(action: { showAuthSheet = true },
                               onClose: { withAnimation(.snappy) { hiddenAuthBanner = true } })
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            } else if let error = api.lastError, !api.isConnected, offlineBannerHiddenAt == nil {
                OfflineBanner(message: error) {
                    withAnimation(.snappy) { offlineBannerHiddenAt = Date() }
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            TabView(selection: $selectedTab) {
                Tab(KixouTab.home.title, systemImage: KixouTab.home.icon, value: KixouTab.home) {
                    NavigationStack { HomeView() }
                }
                Tab(KixouTab.apps.title, systemImage: KixouTab.apps.icon, value: KixouTab.apps) {
                    NavigationStack { KixouAppsView() }
                }
                Tab(KixouTab.power.title, systemImage: KixouTab.power.icon, value: KixouTab.power) {
                    NavigationStack { PowerView() }
                }
                Tab(KixouTab.modules.title, systemImage: KixouTab.modules.icon, value: KixouTab.modules) {
                    NavigationStack { IOSTweaksHomeView() }
                }
                Tab(KixouTab.autre.title, systemImage: KixouTab.autre.icon, value: KixouTab.autre) {
                    NavigationStack { AutreView() }
                }
            }
            .tint(KixouTheme.accent)
        }
        .animation(.snappy, value: api.authRequired)
        .animation(.snappy, value: api.isConnected)
        .animation(.snappy, value: hiddenAuthBanner)
        .animation(.snappy, value: offlineBannerHiddenAt)
        .onChange(of: api.isConnected) { _, connected in
            if connected { offlineBannerHiddenAt = nil }
        }
        .onChange(of: api.authRequired) { _, required in
            if !required { hiddenAuthBanner = false }
        }
        .environmentObject(workSlopSelection)
        .environmentObject(workSlopStatus)
        .environmentObject(workSlopIconStage)
        .overlay(alignment: .top) { ToastOverlay() }
        .task {
            api.start()
            // Détecte un fichier de pairage déposé dans Fichiers › Control
            // Center et le copie dans le SideStore intégré.
            PairingManager.shared.refresh()
            consumeBootError()
            if !onboarded { showOnboarding = true }
            // Give the saved address a moment, then sweep the current network.
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            autoDiscover()
        }
        .task(id: offlineBannerReappearKey) {
            await waitForOfflineBannerReappear()
        }
        .sheet(isPresented: $showAuthSheet) {
            ConnectionSettingsView()
                .environmentObject(api)
        }
        .sheet(item: $deepLink) { route in
            deepLinkView(route)
                .environmentObject(api)
        }
        .fullScreenCover(isPresented: $showOnboarding) {
            OnboardingView {
                onboarded = true
                showOnboarding = false
            }
            .environmentObject(api)
        }
        .onReceive(NotificationCenter.default.publisher(for: .kixouNotificationRoute)) { note in
            guard let raw = note.object as? String,
                  let route = KixouNotificationRoute(rawValue: raw) else { return }
            open(route)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                api.start()
                autoDiscover()
                PairingManager.shared.refresh()
                consumeBootError()
            } else if phase == .background {
                api.stop()
                autoDiscovery.stop()
            }
        }
        .onReceive(autoDiscovery.$services) { services in
            guard !api.isConnected, !showAuthSheet, let best = services.first else { return }
            guard best.host != api.serverHost || String(best.port) != api.serverPort else { return }
            api.serverHost = best.host
            api.serverPort = String(best.port)
            // The beacon advertises the plain HTTP server (port 8080): don't
            // keep trying TLS on it if the user had switched to HTTPS.
            api.useHTTPS = false
            api.applyServerSettings()
            api.showToast("PC détecté sur le réseau : \(best.host)", tone: .success)
            autoDiscovery.stop()
            Task { _ = await api.testConnection() }
        }
        .kixouShareSheet()
        .alert("Lancement impossible", isPresented: Binding(
            get: { bootError != nil },
            set: { if !$0 { bootError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(bootError ?? "")
        }
    }

    /// Affiche une seule fois l'erreur de boot invitée laissée par
    /// KixouLiveContainerBoot (fichier `kixou-boot-error.txt`, ou clé `error`
    /// des defaults pour les erreurs levées avant les hooks invités), puis
    /// l'efface.
    private func consumeBootError() {
        if let raw = BootErrorFile.take() {
            bootError = BootErrorFormatter.readable(raw)
            return
        }
        let defaults = UserDefaults.standard
        guard let raw = defaults.string(forKey: "error"), !raw.isEmpty else { return }
        defaults.removeObject(forKey: "error")
        bootError = BootErrorFormatter.readable(raw)
    }

    /// Starts a background discovery only when the saved server is unreachable.
    private func autoDiscover() {
        guard !api.isConnected, !showAuthSheet, !autoDiscovery.isSearching else { return }
        autoDiscovery.start()
    }

    /// Ce qui fait repartir le délai de réapparition du bandeau « PC
    /// injoignable » : masquage, activation de la réapparition et durée.
    private struct OfflineBannerReappearKey: Equatable {
        let hiddenAt: Date?
        let reappears: Bool
        let minutes: Int
    }

    private var offlineBannerReappearKey: OfflineBannerReappearKey {
        OfflineBannerReappearKey(hiddenAt: offlineBannerHiddenAt,
                                 reappears: api.offlineBannerReappears,
                                 minutes: api.offlineBannerReappearMinutes)
    }

    /// Remet le bandeau « PC injoignable » à l'écran à la fin du délai réglé
    /// dans « Connexion au PC », si la réapparition est activée et que le PC
    /// n'a pas répondu entre-temps.
    @MainActor
    private func waitForOfflineBannerReappear() async {
        guard let hiddenAt = offlineBannerHiddenAt, api.offlineBannerReappears else { return }
        let delay = TimeInterval(min(max(api.offlineBannerReappearMinutes, 1), 240) * 60)
        let remaining = delay - Date().timeIntervalSince(hiddenAt)
        if remaining > 0 {
            try? await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
            guard !Task.isCancelled else { return }
        }
        guard !api.isConnected, offlineBannerHiddenAt == hiddenAt else { return }
        withAnimation(.snappy) { offlineBannerHiddenAt = nil }
    }

    private func open(_ route: KixouNotificationRoute) {
        deepLink = route
    }

    @ViewBuilder
    private func deepLinkView(_ route: KixouNotificationRoute) -> some View {
        switch route {
        case .screen:
            NavigationStack { ScreenView() }
        case .files:
            NavigationStack { FilesView() }
        case .system:
            NavigationStack { SystemView() }
        case .night:
            NavigationStack { NightView() }
        case .energy:
            NavigationStack { EnergyView() }
        }
    }
}

// MARK: - Connection status (toolbar)

struct ConnectionStatusButton: View {
    @EnvironmentObject var api: KixouAPI
    @State private var showSettings = false

    var body: some View {
        Button {
            KixouHaptics.tap()
            showSettings = true
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(api.isConnected ? KixouTheme.green : KixouTheme.red)
                    .frame(width: 7, height: 7)
                Image(systemName: "gearshape")
            }
        }
        .accessibilityLabel("Connexion au PC et réglages")
        .sheet(isPresented: $showSettings) {
            ConnectionSettingsView()
                .environmentObject(api)
        }
    }
}

// MARK: - Offline banner

struct OfflineBanner: View {
    @EnvironmentObject var api: KixouAPI
    let message: String
    let onClose: () -> Void
    @State private var retrying = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: "wifi.exclamationmark")
                    .foregroundStyle(KixouTheme.orange)
                VStack(alignment: .leading, spacing: 1) {
                    Text("PC injoignable")
                        .font(.subheadline.weight(.semibold))
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if api.canWakePC {
                    Button {
                        KixouHaptics.tap()
                        Task { await api.wakePC() }
                    } label: {
                        Label("Réveiller", systemImage: "power")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(api.wakeInProgress)
                }
                Button {
                    retrying = true
                    KixouHaptics.tap()
                    Task {
                        _ = await api.testConnection()
                        api.applyServerSettings()
                        retrying = false
                    }
                } label: {
                    if retrying {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("Réessayer")
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(retrying)
                Button {
                    KixouHaptics.tap()
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Masquer le bandeau")
            }

            if api.pendingActionCount > 0 {
                HStack(spacing: 6) {
                    Image(systemName: "tray.and.arrow.up")
                        .font(.caption)
                        .foregroundStyle(KixouTheme.orange)
                    Text("\(api.pendingActionCount) action(s) en attente — rejouées dès que le PC répond.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button("Rejouer") {
                        Task { await api.replayQueuedActions() }
                    }
                    .font(.caption.weight(.medium))
                    .buttonStyle(.borderless)
                }
            }

            if api.canWakePC {
                HStack(spacing: 8) {
                    Text("Au réveil")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("Profil au réveil", selection: $api.wakeProfile) {
                        ForEach(WakeProfile.allCases) { choice in
                            Text(choice.title).tag(choice.rawValue)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    if let progress = api.wakeProgress {
                        Text(progress)
                            .font(.caption)
                            .foregroundStyle(KixouTheme.orange)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }
}

// MARK: - Auth banner

struct AuthBanner: View {
    let action: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.fill")
                .foregroundStyle(KixouTheme.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text("Jeton d'accès requis")
                    .font(.subheadline.weight(.semibold))
                Text("Collez le jeton affiché sur le PC pour déverrouiller l'app.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
            Button("Configurer", action: action)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            Button {
                KixouHaptics.tap()
                onClose()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Masquer le bandeau")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }
}

// MARK: - Connection settings

struct ConnectionSettingsView: View {
    @EnvironmentObject var api: KixouAPI
    @Environment(\.dismiss) private var dismiss
    @State private var testing = false
    @State private var scanning = false
    @State private var profileName = ""
    @State private var showRotateConfirm = false
    @State private var rotating = false
    @StateObject private var discovery = KixouDiscovery()

    private let presets: [(String, String, String)] = [
        ("Hotspot PC", "192.168.137.1", "8080"),
        ("mDNS", "kixou.local", "8080"),
        ("HTTPS", "192.168.137.1", "8443")
    ]

    /// Durée du délai de réapparition du bandeau, en minutes ou en heures
    /// rondes (ex. « 1 h 30 min »).
    private var offlineBannerDelayText: String {
        let minutes = min(max(api.offlineBannerReappearMinutes, 1), 240)
        if minutes >= 60 {
            let hours = minutes / 60
            let rest = minutes % 60
            return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
        }
        return "\(minutes) min"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Adresse IP ou nom", text: $api.serverHost)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    TextField("Port", text: $api.serverPort)
                        .keyboardType(.numberPad)
                    Toggle("Connexion HTTPS", isOn: $api.useHTTPS)
                } header: {
                    Text("Serveur Kixou")
                } footer: {
                    Text("Côté app : adresse, port et HTTPS du PC. Le certificat HTTPS du serveur se génère dans Outils PC › Système.")
                }

                Section("Sécurité") {
                    SecureField("Jeton d'accès", text: $api.apiToken)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit { api.applyServerSettings() }
                    Button {
                        if let value = UIPasteboard.general.string {
                            api.apiToken = value.trimmingCharacters(in: .whitespacesAndNewlines)
                            api.applyServerSettings()
                        }
                    } label: {
                        Label("Coller le jeton", systemImage: "doc.on.clipboard")
                    }
                    HStack {
                        Toggle("Face ID pour les actions critiques", isOn: $api.requireBiometrics)
                            .disabled(!KixouBiometrics.isAvailable)
                        if api.authRequired {
                            Text("Requis")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(KixouTheme.orange)
                        }
                    }
                    if !api.useHTTPS {
                        Label("Trafic non chiffré : active HTTPS pour protéger le jeton sur le Wi-Fi.",
                              systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(KixouTheme.orange)
                    }
                    Button {
                        scanning = true
                    } label: {
                        Label("Scanner le QR de pairage", systemImage: "qrcode.viewfinder")
                    }
                    Text("Le jeton est affiché au démarrage du PC et stocké dans auth_token.txt. Il est conservé dans le trousseau iOS.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button(role: .destructive) {
                        showRotateConfirm = true
                    } label: {
                        HStack {
                            if rotating { ProgressView().controlSize(.small) }
                            Label(rotating ? "Rotation…" : "Révoquer et régénérer le jeton",
                                  systemImage: "key.radiowaves.forward")
                        }
                    }
                    .disabled(rotating)
                }

                Section {
                    Toggle("Réapparition automatique du bandeau", isOn: $api.offlineBannerReappears)
                    if api.offlineBannerReappears {
                        Stepper(value: $api.offlineBannerReappearMinutes, in: 1...240) {
                            HStack {
                                Text("Délai avant réapparition")
                                Spacer()
                                Text(offlineBannerDelayText)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text("Bandeau « PC injoignable »")
                } footer: {
                    Text("Après avoir touché × sur le bandeau « PC injoignable », il reste masqué pendant ce délai tant que le PC ne répond pas, puis revient de lui-même. Désactivez la réapparition pour qu'il ne revienne qu'après une reconnexion au PC (ou au prochain lancement de l'app).")
                }

                Section("Serveurs enregistrés") {
                    if api.serverProfiles.isEmpty {
                        Text("Aucun profil. Enregistrez l'adresse actuelle pour basculer entre le hotspot, la Box et un PC distant.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(api.serverProfiles) { profile in
                            HStack(spacing: 10) {
                                Button {
                                    api.activateServerProfile(profile)
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(profile.name)
                                            .font(.subheadline)
                                            .foregroundStyle(KixouTheme.text)
                                        Text("\(profile.host):\(profile.port)\(profile.useHTTPS ? " · HTTPS" : "")")
                                            .font(.caption.monospaced())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if api.activeProfileID == profile.id {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(KixouTheme.accent)
                                }
                                Button(role: .destructive) {
                                    api.deleteServerProfile(profile)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                    HStack(spacing: 8) {
                        TextField("Nom du profil (ex. Hotspot)", text: $profileName)
                            .textInputAutocapitalization(.words)
                        Button("Enregistrer") {
                            api.saveCurrentServerProfile(named: profileName)
                            profileName = ""
                        }
                        .disabled(profileName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }

                Section {
                    Button {
                        discovery.start()
                    } label: {
                        HStack {
                            if discovery.isSearching { ProgressView().controlSize(.small) }
                            Text(discovery.isSearching ? "Recherche sur la Box et le hotspot…" : "Rechercher le PC (Box + Hotspot)")
                        }
                    }
                    .disabled(discovery.isSearching)
                    if !discovery.progress.isEmpty {
                        Text(discovery.progress)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(discovery.services) { service in
                        Button {
                            api.serverHost = service.host
                            api.serverPort = String(service.port)
                            api.useHTTPS = false
                            discovery.stop()
                            api.showToast("Serveur détecté : \(service.host)", tone: .success)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(service.name).font(.subheadline)
                                    Text("\(service.host):\(service.port)")
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(service.source.rawValue)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    if discovery.services.isEmpty && !discovery.isSearching {
                        Text("Aucun PC trouvé pour l'instant.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Découverte automatique")
                } footer: {
                    Text("La recherche couvre le réseau de la Box et le hotspot du PC (Bonjour, balayage IP et balise UDP), même si le routeur bloque le multicast. Elle se lance aussi automatiquement au démarrage si le PC enregistré ne répond pas.")
                        .font(.caption)
                }

                Section {
                    ForEach(presets.indices, id: \.self) { index in
                        Button {
                            api.serverHost = presets[index].1
                            api.serverPort = presets[index].2
                            api.useHTTPS = presets[index].0 == "HTTPS"
                        } label: {
                            HStack {
                                Text(presets[index].0)
                                Spacer()
                                Text("\(presets[index].1):\(presets[index].2)")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text("Adresses rapides")
                } footer: {
                    Text("Connectez l'iPhone au hotspot Wi-Fi du PC, puis utilisez 192.168.137.1:8080. Sur le réseau Bbox, utilisez l'IP LAN du PC ou kixou.local:8080.")
                }

                Section("Accès rapide") {
                    HStack {
                        Spacer()
                        KixouQRCodeView(payload: api.baseURL)
                        Spacer()
                    }
                    Button {
                        UIPasteboard.general.string = api.baseURL
                        api.showToast("URL copiée", tone: .info)
                    } label: {
                        HStack {
                            Image(systemName: "doc.on.doc")
                            Text("Copier l'URL")
                            Spacer()
                            Text(api.baseURL)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }

                Section("État") {
                    HStack {
                        KixouStatusDot(active: api.isConnected)
                        Text(api.isConnected ? "Connecté" : "Hors ligne")
                        Spacer()
                    }
                    HStack {
                        Text("Transport live")
                        Spacer()
                        Text(api.isSocketConnected ? "WebSocket" : "HTTP polling")
                            .font(.caption.monospaced())
                            .foregroundStyle(api.isSocketConnected ? KixouTheme.green : .secondary)
                    }
                    if let error = api.lastError {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(KixouTheme.red)
                    }
                    Button {
                        testing = true
                        Task {
                            let ok = await api.testConnection()
                            if ok { api.applyServerSettings() }
                            testing = false
                        }
                    } label: {
                        HStack {
                            if testing { ProgressView().controlSize(.small) }
                            Text(testing ? "Test en cours…" : "Tester la connexion")
                        }
                    }
                    .disabled(testing)
                    Button {
                        Task { await api.reconnect() }
                    } label: {
                        HStack {
                            if api.isRefreshing { ProgressView().controlSize(.small) }
                            Text(api.isRefreshing ? "Reconnexion…" : "Reconnecter le flux")
                        }
                    }
                    .disabled(api.isRefreshing)
                }

            }
            .navigationTitle("Connexion au PC")
            .navigationBarTitleDisplayMode(.inline)
            .onDisappear {
                discovery.stop()
                // Save the server settings if the user swipes the sheet down.
                api.applyServerSettings()
            }
            .sheet(isPresented: $scanning) {
                QRScannerSheet().environmentObject(api)
            }
            .confirmationDialog("Régénérer le jeton d'accès ?",
                                isPresented: $showRotateConfirm,
                                titleVisibility: .visible) {
                Button("Révoquer tous les clients", role: .destructive) {
                    rotating = true
                    Task {
                        _ = await api.rotateAccessToken()
                        rotating = false
                    }
                }
                Button("Annuler", role: .cancel) {}
            } message: {
                Text("Le jeton actuel sera immédiatement invalide. L'app le remplacera par le nouveau ; les autres clients et les liens de partage signés devront être mis à jour.")
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") {
                        api.applyServerSettings()
                        dismiss()
                    }
                }
            }
        }
    }
}
