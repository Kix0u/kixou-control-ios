import SwiftUI

struct MoreView: View {
    @EnvironmentObject var api: KixouAPI
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            List {
                Section("Contrôle") {
                    NavigationLink { NightView() } label: {
                        moreRow(title: "Mode nuit",
                                subtitle: "Silence, écrans et périphériques",
                                icon: "moon")
                    }
                    NavigationLink { ScreenView() } label: {
                        moreRow(title: "Écran distant",
                                subtitle: "Capture, trackpad, clavier et apps",
                                icon: "display")
                    }
                    NavigationLink { FilesView() } label: {
                        moreRow(title: "Fichiers",
                                subtitle: "Dropzone, partage et presse-papiers",
                                icon: "folder")
                    }
                }

                Section("Système") {
                    NavigationLink { SystemView() } label: {
                        moreRow(title: "Système et réglages",
                                subtitle: "Boot, processus, alertes et diagnostic",
                                icon: "gearshape")
                    }
                }

                Section("Connexion") {
                    Button {
                        showSettings = true
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "network")
                                .font(.system(size: 16))
                                .foregroundStyle(KixouTheme.muted)
                                .frame(width: 20)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Serveur et sécurité")
                                    .font(.system(size: 15))
                                    .foregroundStyle(KixouTheme.text)
                                Text(api.baseURL)
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(KixouTheme.muted)
                            }
                            Spacer()
                            HStack(spacing: 6) {
                                StatusDot(active: api.isConnected)
                                Text(api.isConnected ? "En ligne" : "Hors ligne")
                                    .font(.system(size: 12))
                                    .foregroundStyle(KixouTheme.muted)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                }

                Section("Application") {
                    HStack {
                        Text("Version")
                            .font(.system(size: 15))
                        Spacer()
                        Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.1")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(KixouTheme.muted)
                    }
                    Text("Kixou Control Center · pilotage local du PC depuis l'iPhone.")
                        .font(.system(size: 12))
                        .foregroundStyle(KixouTheme.muted)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(KixouBackground())
            .navigationTitle("Plus")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    ConnectionStatusButton()
                }
            }
            .sheet(isPresented: $showSettings) {
                ConnectionSettingsView()
                    .environmentObject(api)
            }
        }
    }

    private func moreRow(title: String, subtitle: String, icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16))
                .foregroundStyle(KixouTheme.muted)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15))
                    .foregroundStyle(KixouTheme.text)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(KixouTheme.muted)
            }
        }
        .padding(.vertical, 4)
    }
}
