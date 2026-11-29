import SwiftUI

struct MoreView: View {
    @EnvironmentObject var api: KixouAPI
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            List {
                Section("Contrôle") {
                    NavigationLink {
                        NightView()
                    } label: {
                        moreRow(title: "Mode nuit",
                                subtitle: "Silence, écrans et périphériques",
                                icon: "moon.stars.fill", tone: .purple)
                    }
                    NavigationLink {
                        ScreenView()
                    } label: {
                        moreRow(title: "Écran distant",
                                subtitle: "Capture, trackpad, clavier et apps",
                                icon: "display", tone: .cyan)
                    }
                    NavigationLink {
                        FilesView()
                    } label: {
                        moreRow(title: "Fichiers",
                                subtitle: "Dropzone, partage et presse-papiers",
                                icon: "folder.fill", tone: .orange)
                    }
                }

                Section("Système") {
                    NavigationLink {
                        SystemView()
                    } label: {
                        moreRow(title: "Système & réglages",
                                subtitle: "Boot, processus, alertes et diagnostic",
                                icon: "gearshape.2.fill", tone: .green)
                    }
                }

                Section("Connexion") {
                    Button {
                        showSettings = true
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "network")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 30, height: 30)
                                .background(KixouTheme.blue, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Serveur & sécurité")
                                    .font(.body)
                                    .foregroundStyle(KixouTheme.text)
                                Text(api.baseURL)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            StatusDot(active: api.isConnected)
                        }
                        .padding(.vertical, 2)
                    }
                    .buttonStyle(.plain)
                }

                Section("Application") {
                    HStack {
                        Text("Version")
                        Spacer()
                        Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    Text("Kixou Control Center · pilotage local du PC depuis l'iPhone.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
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

    private func moreRow(title: String, subtitle: String, icon: String, tone: KixouTone) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(tone.color, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                    .foregroundStyle(KixouTheme.text)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
