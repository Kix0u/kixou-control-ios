import SwiftUI
import UIKit
import Combine

struct ContentView: View {
    @EnvironmentObject var api: KixouAPI
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var router = KixouRouter()
    @State private var showAuthSheet = false
    @State private var deepLink: KixouNotificationRoute?
    @State private var showOnboarding = false
    @AppStorage("kixou_onboarded") private var onboarded = false
    /// Automatic LAN search: runs when the saved server does not answer, so
    /// moving from the PC hotspot to the Box network reconnects by itself.
    @StateObject private var autoDiscovery = KixouDiscovery()
    // WorkSlop tab: one owner for the whole app so switching tabs keeps the
    // staged tweaks, the staged icons and the pairing + VPN gate.
    @StateObject private var workSlopSelection = SelectionStore()
    @StateObject private var workSlopStatus = StatusStore()
    @StateObject private var workSlopIconStage = IconStage()

    var body: some View {
        ZStack {
            ForEach(KixouTab.allCases) { tab in
                if router.mounted.contains(tab) {
                    tabRoot(tab)
                        .opacity(router.tab == tab ? 1 : 0)
                        .allowsHitTesting(router.tab == tab)
                        .accessibilityHidden(router.tab != tab)
                        .zIndex(router.tab == tab ? 1 : 0)
                }
            }
        }
        .environmentObject(router)
        .environmentObject(workSlopSelection)
        .environmentObject(workSlopStatus)
        .environmentObject(workSlopIconStage)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            KixouDock(selection: router.tab) { tab in
                KixouHaptics.tap()
                withAnimation(.snappy(duration: 0.24)) {
                    router.select(tab)
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                if api.authRequired {
                    AuthBanner { showAuthSheet = true }
                        .transition(.move(edge: .top).combined(with: .opacity))
                } else if let error = api.lastError, !api.isConnected {
                    OfflineBanner(message: error)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.snappy, value: api.authRequired)
            .animation(.snappy, value: api.isConnected)
        }
        .overlay(alignment: .top) { ToastOverlay() }
        .preferredColorScheme(.dark)
        .task {
            api.start()
            if !onboarded { showOnboarding = true }
            // Give the saved address a moment, then sweep the current network.
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            autoDiscover()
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
            api.applyServerSettings()
            api.showToast("PC détecté sur le réseau : \(best.host)", tone: .success)
            autoDiscovery.stop()
            Task { _ = await api.testConnection() }
        }
        .kixouShareSheet()
    }

    /// Starts a background discovery only when the saved server is unreachable.
    private func autoDiscover() {
        guard !api.isConnected, !showAuthSheet, !autoDiscovery.isSearching else { return }
        autoDiscovery.start()
    }

    private func open(_ route: KixouNotificationRoute) {
        deepLink = route
    }

    /// Root of each tab: its own navigation stack, with the bar hidden on the
    /// root screen only so pushed screens keep the back button.
    @ViewBuilder
    private func tabRoot(_ tab: KixouTab) -> some View {
        switch tab {
        case .home:
            NavigationStack {
                HomeView()
                    .toolbar(.hidden, for: .navigationBar)
            }
        case .apps:
            NavigationStack {
                AppsView()
                    .toolbar(.hidden, for: .navigationBar)
            }
        case .power:
            NavigationStack {
                PowerView()
                    .toolbar(.hidden, for: .navigationBar)
            }
        case .modules:
            NavigationStack {
                IOSTweaksHomeView()
                    .toolbar(.hidden, for: .navigationBar)
            }
        case .autre:
            NavigationStack {
                AutreView()
                    .toolbar(.hidden, for: .navigationBar)
            }
        }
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
            HStack(spacing: 7) {
                StatusDot(active: api.isConnected)
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(KixouTheme.secondary)
            }
            .padding(.horizontal, 11)
            .frame(minHeight: 36)
            .background(Capsule().fill(KixouTheme.cardRaised.opacity(0.9)))
            .overlay(Capsule().strokeBorder(KixouTheme.strokeStrong, lineWidth: 1))
        }
        .accessibilityLabel("Connexion et réglages")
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
    @State private var retrying = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(KixouTheme.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("PC injoignable")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(KixouTheme.text)
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundStyle(KixouTheme.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if api.canWakePC {
                    Button {
                        KixouHaptics.tap()
                        Task { await api.wakePC() }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "power")
                                .font(.system(size: 12, weight: .medium))
                            Text("Réveiller")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .foregroundStyle(KixouTheme.green)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 32)
                        .background(KixouTheme.cardRaised, in: Capsule())
                    }
                    .buttonStyle(KixouPressStyle())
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
                    HStack(spacing: 5) {
                        if retrying {
                            ProgressView().controlSize(.mini).tint(KixouTheme.orange)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 12, weight: .medium))
                        }
                        Text("Réessayer")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(KixouTheme.orange)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 32)
                    .background(KixouTheme.cardRaised, in: Capsule())
                }
                .buttonStyle(KixouPressStyle())
                .disabled(retrying)
            }

            if api.pendingActionCount > 0 {
                HStack(spacing: 8) {
                    Image(systemName: "tray.and.arrow.up.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(KixouTheme.yellow)
                    Text("\(api.pendingActionCount) action(s) en attente — elles seront rejouées dès que le PC répond.")
                        .font(.system(size: 11))
                        .foregroundStyle(KixouTheme.muted)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button("Rejouer") {
                        Task { await api.replayQueuedActions() }
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(KixouTheme.yellow)
                }
            }

            if api.canWakePC {
                HStack(spacing: 8) {
                    Text("Au réveil")
                        .font(.system(size: 11))
                        .foregroundStyle(KixouTheme.muted)
                    Picker("Profil au réveil", selection: $api.wakeProfile) {
                        ForEach(WakeProfile.allCases) { choice in
                            Text(choice.title).tag(choice.rawValue)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .tint(KixouTheme.accent)
                    if let progress = api.wakeProgress {
                        Text(progress)
                            .font(.system(size: 11))
                            .foregroundStyle(KixouTheme.orange)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
        .overlay(alignment: .bottom) {
            Hairline()
        }
    }
}

// MARK: - Auth banner

struct AuthBanner: View {
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock")
                .font(.system(size: 16, weight: .regular))
                .foregroundStyle(KixouTheme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("Jeton d'accès requis")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(KixouTheme.text)
                Text("Colle le jeton affiché sur le PC pour déverrouiller l'app.")
                    .font(.system(size: 12))
                    .foregroundStyle(KixouTheme.muted)
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
            Button(action: action) {
                Text("Configurer")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(KixouTheme.accent)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 32)
                    .background(KixouTheme.cardRaised, in: Capsule())
            }
            .buttonStyle(KixouPressStyle())
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
        .overlay(alignment: .bottom) {
            Hairline()
        }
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

    var body: some View {
        NavigationStack {
            Form {
                Section("Serveur Kixou") {
                    TextField("Adresse IP ou nom", text: $api.serverHost)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    TextField("Port", text: $api.serverPort)
                        .keyboardType(.numberPad)
                    Toggle("Connexion HTTPS", isOn: $api.useHTTPS)
                }

                Section("Sécurité") {
                    SecureField("Jeton d'accès", text: $api.apiToken)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    HStack {
                        Button {
                            if let value = UIPasteboard.general.string {
                                api.apiToken = value.trimmingCharacters(in: .whitespacesAndNewlines)
                            }
                        } label: {
                            Label("Coller le jeton", systemImage: "doc.on.clipboard")
                        }
                        Spacer()
                        if api.authRequired {
                            Text("Requis")
                                .font(.caption2.bold())
                                .foregroundStyle(KixouTheme.orange)
                        }
                    }
                    Toggle("Face ID pour les actions critiques", isOn: $api.requireBiometrics)
                        .disabled(!KixouBiometrics.isAvailable)
                    if !api.useHTTPS {
                        Label("Trafic non chiffré : active HTTPS pour protéger le jeton sur le Wi-Fi.",
                              systemImage: "exclamationmark.triangle")
                            .font(.caption2)
                            .foregroundStyle(KixouTheme.orange)
                    }
                    Button {
                        scanning = true
                    } label: {
                        Label("Scanner le QR d'appairage", systemImage: "qrcode.viewfinder")
                    }
                    Text("Le jeton est affiché au démarrage du PC et stocké dans auth_token.txt. Il est conservé dans le trousseau iOS.")
                        .font(.caption2)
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
                    Text("Tous les autres clients appairés devront saisir le nouveau jeton. Les liens de partage signés sont invalidés.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Section("Serveurs enregistrés") {
                    if api.serverProfiles.isEmpty {
                        Text("Aucun profil. Enregistre l'adresse actuelle pour basculer entre le hotspot, la Box et un PC distant.")
                            .font(.caption2)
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
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .buttonStyle(.plain)
                                Spacer()
                                if api.activeProfileID == profile.id {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(KixouTheme.green)
                                }
                                Button(role: .destructive) {
                                    api.deleteServerProfile(profile)
                                } label: {
                                    Image(systemName: "trash")
                                        .foregroundStyle(KixouTheme.red)
                                }
                                .buttonStyle(.plain)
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
                            .font(.caption2)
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
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                TechBadge(text: service.source.rawValue,
                                          tone: service.source == .hotspot ? .cyan : .neutral)
                                Image(systemName: "arrow.up.right.circle")
                            }
                        }
                    }
                    if discovery.services.isEmpty && !discovery.isSearching {
                        Text("Le PC doit être allumé et connecté à la Box Wi-Fi (Ethernet ou Wi-Fi) ou au hotspot du PC.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Découverte automatique")
                } footer: {
                    Text("La recherche couvre le réseau de la Box et le hotspot du PC (Bonjour, balayage IP et balise UDP), même si le routeur bloque le multicast. Elle se lance aussi automatiquement au démarrage si le PC enregistré ne répond pas.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Section("Adresses rapides") {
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
                }

                Section("Accès rapide") {
                    HStack {
                        Spacer()
                        QRCodeView(payload: api.baseURL)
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
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }

                Section("État") {
                    HStack {
                        StatusDot(active: api.isConnected)
                        Text(api.isConnected ? "Connecté" : "Hors ligne")
                        Spacer()
                        Text(api.baseURL)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("Transport live")
                        Spacer()
                        Text(api.isSocketConnected ? "WebSocket" : "HTTP polling")
                            .font(.caption2.monospaced())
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

                Section("Application") {
                    HStack {
                        Text("Version")
                        Spacer()
                        Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "4.0")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    Text("Télémétrie live via WebSocket, avec repli HTTP automatique si le flux se coupe.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section {
                    Text("Connecte l'iPhone au hotspot Wi-Fi du PC, puis utilise 192.168.137.1:8080. Sur le réseau Bbox, utilise l'IP LAN du PC ou kixou.local:8080.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .tint(KixouTheme.accent)
            .navigationTitle("Connexion")
            .navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden)
            .background(KixouBackground())
            .onDisappear { discovery.stop() }
            .onChange(of: api.apiToken) { _, _ in api.applyServerSettings() }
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
                Text("Le jeton actuel sera immédiatement invalide. L'app le remplacera par le nouveau.")
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { dismiss() }
                }
            }
        }
    }
}
