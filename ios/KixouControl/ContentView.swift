import SwiftUI
import UIKit

struct ContentView: View {
    @EnvironmentObject var api: KixouAPI
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedTab: KixouTab = .power

    var body: some View {
        ZStack {
            KixouBackground()

            VStack(spacing: 0) {
                ConnectionHeader()

                if let error = api.lastError, !api.isConnected {
                    OfflineBanner(message: error)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                Group {
                    switch selectedTab {
                    case .power: PowerView()
                    case .night: NightView()
                    case .network: NetworkView()
                    case .screen: ScreenView()
                    case .files: FilesView()
                    case .energy: EnergyView()
                    case .system: SystemView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                KixouTabBar(selection: $selectedTab)
            }
        }
        .overlay(alignment: .top) { ToastOverlay() }
        .preferredColorScheme(.dark)
        .task { api.start() }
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

// MARK: - Header

struct ConnectionHeader: View {
    @EnvironmentObject var api: KixouAPI
    @State private var showSettings = false
    @State private var showEmergency = false

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(LinearGradient(colors: [KixouTheme.cyan, KixouTheme.blue], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 34, height: 34)
                    .shadow(color: KixouTheme.cyan.opacity(0.45), radius: 8)
                Image(systemName: "bolt.fill")
                    .font(.system(size: 16, weight: .black))
                    .foregroundStyle(.black.opacity(0.8))
            }

            VStack(alignment: .leading, spacing: 1) {
                Text("KIXOU CONTROL")
                    .font(.system(size: 13, weight: .black, design: .rounded))
                    .tracking(0.6)
                    .foregroundStyle(KixouTheme.text)
                Text(api.serverHost + ":" + api.serverPort)
                    .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(KixouTheme.muted)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            HStack(spacing: 5) {
                StatusDot(active: api.isConnected)
                Text(api.isConnected ? "LIVE" : "OFFLINE")
                    .font(.system(size: 8.5, weight: .heavy, design: .rounded))
                    .foregroundStyle(api.isConnected ? KixouTheme.green : KixouTheme.red)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Capsule().fill((api.isConnected ? KixouTheme.green : KixouTheme.red).opacity(0.12)))

            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(KixouTheme.muted)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(KixouTheme.cardRaised))
            }
            .buttonStyle(.plain)

            Button {
                showEmergency = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "power")
                        .font(.system(size: 10, weight: .black))
                    Text("ARRÊT")
                        .font(.system(size: 8.5, weight: .black, design: .rounded))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 7)
                .background(Capsule().fill(KixouTheme.red))
                .shadow(color: KixouTheme.red.opacity(0.45), radius: 7)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
        .overlay(alignment: .bottom) {
            Rectangle().fill(KixouTheme.stroke).frame(height: 1)
        }
        .confirmationDialog("Éteindre le PC instantanément ?",
                            isPresented: $showEmergency,
                            titleVisibility: .visible) {
            Button("Éteindre maintenant", role: .destructive) {
                Task { await api.emergencyShutdown() }
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("shutdown /s /f /t 0 — le serveur et le hotspot s'arrêteront immédiatement.")
        }
        .sheet(isPresented: $showSettings) {
            ConnectionSettingsView()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }
}

// MARK: - Bottom tab bar

struct KixouTabBar: View {
    @Binding var selection: KixouTab

    var body: some View {
        HStack(spacing: 0) {
            ForEach(KixouTab.allCases) { tab in
                Button {
                    KixouHaptics.tap()
                    withAnimation(.easeOut(duration: 0.18)) { selection = tab }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 16, weight: .semibold))
                        Text(tab.title)
                            .font(.system(size: 8.2, weight: .bold, design: .rounded))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(selection == tab ? KixouTheme.cyan : KixouTheme.muted)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(selection == tab ? KixouTheme.cyan.opacity(0.10) : .clear)
                    )
                    .overlay(alignment: .top) {
                        if selection == tab {
                            Capsule()
                                .fill(KixouTheme.cyan)
                                .frame(width: 18, height: 2)
                                .offset(y: -6)
                                .shadow(color: KixouTheme.cyan, radius: 4)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 5)
        .padding(.bottom, 2)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) {
            Rectangle().fill(KixouTheme.stroke).frame(height: 1)
        }
    }
}

// MARK: - Offline banner

struct OfflineBanner: View {
    @EnvironmentObject var api: KixouAPI
    let message: String
    @State private var retrying = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(KixouTheme.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text("PC injoignable")
                    .font(.system(size: 10.5, weight: .heavy, design: .rounded))
                    .foregroundStyle(KixouTheme.orange)
                Text(message)
                    .font(.system(size: 8.5, weight: .medium, design: .rounded))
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
                HStack(spacing: 4) {
                    if retrying {
                        ProgressView().controlSize(.mini).tint(KixouTheme.orange)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 9, weight: .bold))
                    }
                    Text("Réessayer")
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                }
                .foregroundStyle(KixouTheme.orange)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Capsule().fill(KixouTheme.orange.opacity(0.12)))
            }
            .buttonStyle(.plain)
            .disabled(retrying)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(KixouTheme.orange.opacity(0.06))
        .overlay(alignment: .bottom) {
            Rectangle().fill(KixouTheme.orange.opacity(0.2)).frame(height: 1)
        }
    }
}

// MARK: - Connection settings

struct ConnectionSettingsView: View {
    @EnvironmentObject var api: KixouAPI
    @Environment(\.dismiss) private var dismiss
    @State private var testing = false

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
            .navigationTitle("Connexion")
            .navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden)
            .background(KixouBackground())
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { dismiss() }
                }
            }
        }
    }
}
