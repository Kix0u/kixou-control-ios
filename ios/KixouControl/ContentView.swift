import SwiftUI
import UIKit

struct ContentView: View {
    @EnvironmentObject var api: KixouAPI
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedTab: KixouTab = .home
    @State private var showAuthSheet = false

    var body: some View {
        TabView(selection: $selectedTab) {
            Tab("Accueil", systemImage: "house.fill", value: KixouTab.home) {
                HomeView()
            }
            Tab("Puissance", systemImage: "bolt.fill", value: KixouTab.power) {
                PowerView()
            }
            Tab("Réseau", systemImage: "wifi", value: KixouTab.network) {
                NetworkView()
            }
            Tab("Énergie", systemImage: "chart.line.uptrend.xyaxis", value: KixouTab.energy) {
                EnergyView()
            }
            Tab("Plus", systemImage: "square.grid.2x2.fill", value: KixouTab.more) {
                MoreView()
            }
        }
        .tint(KixouTheme.accent)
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
        .task { api.start() }
        .sheet(isPresented: $showAuthSheet) {
            ConnectionSettingsView()
                .environmentObject(api)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                api.start()
            } else if phase == .background {
                api.stop()
            }
        }
        .kixouShareSheet()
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
            HStack(spacing: 6) {
                Circle()
                    .fill(api.isConnected ? KixouTheme.green : KixouTheme.red)
                    .frame(width: 8, height: 8)
                    .shadow(color: (api.isConnected ? KixouTheme.green : KixouTheme.red).opacity(0.7), radius: 4)
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 14, weight: .semibold))
            }
            .foregroundStyle(KixouTheme.text)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(.ultraThinMaterial, in: Capsule())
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
        HStack(spacing: 12) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(KixouTheme.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("PC injoignable")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(KixouTheme.orange)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(KixouTheme.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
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
                            .font(.system(size: 11, weight: .bold))
                    }
                    Text("Réessayer")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(KixouTheme.orange)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(Capsule().fill(KixouTheme.orange.opacity(0.12)))
            }
            .buttonStyle(KixouPressStyle())
            .disabled(retrying)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial)
        .overlay(alignment: .bottom) {
            Rectangle().fill(KixouTheme.orange.opacity(0.2)).frame(height: 1)
        }
    }
}

// MARK: - Auth banner

struct AuthBanner: View {
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(KixouTheme.yellow)
            VStack(alignment: .leading, spacing: 2) {
                Text("Jeton d'accès requis")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(KixouTheme.yellow)
                Text("Colle le jeton affiché sur le PC pour déverrouiller l'app.")
                    .font(.caption)
                    .foregroundStyle(KixouTheme.muted)
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
            Button(action: action) {
                Text("Configurer")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(KixouTheme.yellow)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(KixouTheme.yellow.opacity(0.12)))
            }
            .buttonStyle(KixouPressStyle())
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial)
        .overlay(alignment: .bottom) {
            Rectangle().fill(KixouTheme.yellow.opacity(0.2)).frame(height: 1)
        }
    }
}

// MARK: - Connection settings

struct ConnectionSettingsView: View {
    @EnvironmentObject var api: KixouAPI
    @Environment(\.dismiss) private var dismiss
    @State private var testing = false
    @State private var scanning = false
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
                    Button {
                        scanning = true
                    } label: {
                        Label("Scanner le QR d'appairage", systemImage: "qrcode.viewfinder")
                    }
                    Text("Le jeton est affiché au démarrage du PC et stocké dans auth_token.txt. Il est conservé dans le trousseau iOS.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Section("Découverte automatique") {
                    Button {
                        discovery.start()
                    } label: {
                        HStack {
                            if discovery.isSearching { ProgressView().controlSize(.small) }
                            Text(discovery.isSearching ? "Recherche…" : "Rechercher le PC sur le réseau")
                        }
                    }
                    .disabled(discovery.isSearching)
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
                                Image(systemName: "arrow.up.right.circle")
                            }
                        }
                    }
                    if discovery.services.isEmpty && !discovery.isSearching {
                        Text("Le PC doit être allumé et connecté au même Wi-Fi (ou au hotspot).")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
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
                        Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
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
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { dismiss() }
                }
            }
        }
    }
}
