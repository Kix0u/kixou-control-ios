import SwiftUI
import UIKit

/// A ready-to-share Dropzone link (signed, short-lived).
struct FileShareLink: Identifiable {
    let id = UUID()
    let filename: String
    let url: URL
    let expiresAt: Date
}

// MARK: - Hotspot Wi-Fi

struct HotspotShareSheet: View {
    let info: HotspotShare
    @Environment(\.dismiss) private var dismiss
    @State private var copied: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let payload = info.payload {
                        QRCodeView(payload: payload, size: 230)
                    }

                    VStack(spacing: 3) {
                        Text(info.ssid)
                            .font(.kixou(size: 17, weight: .bold, design: .monospaced))
                            .foregroundStyle(KixouTheme.text)
                        Text("Bande \(info.band ?? "--") · \(info.security == "nopass" ? "réseau ouvert" : "WPA2")")
                            .font(.kixou(size: 10, weight: .medium, design: .rounded))
                            .foregroundStyle(KixouTheme.muted)
                    }

                    VStack(spacing: 8) {
                        shareRow(label: "SSID", value: info.ssid)
                        if !info.passphrase.isEmpty {
                            shareRow(label: "Mot de passe", value: info.passphrase, secret: true)
                        }
                    }

                    Text("Scanne ce QR avec l'appareil photo de l'invité : iOS propose de rejoindre le réseau, sans taper le mot de passe.")
                        .font(.kixou(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(KixouTheme.muted)
                        .multilineTextAlignment(.center)
                }
                .padding(18)
            }
            .background(KixouBackground())
            .navigationTitle("Partager le Wi-Fi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fermer") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func shareRow(label: String, value: String, secret: Bool = false) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(label.uppercased())
                    .font(.kixou(size: 8, weight: .heavy, design: .rounded))
                    .foregroundStyle(KixouTheme.muted)
                Text(value)
                    .font(.kixou(size: secret ? 13 : 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(KixouTheme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Spacer(minLength: 6)
            Button {
                UIPasteboard.general.string = value
                copied = label
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } label: {
                Image(systemName: copied == label ? "checkmark" : "doc.on.doc")
                    .font(.kixou(size: 13, weight: .semibold))
                    .foregroundStyle(copied == label ? KixouTheme.green : KixouTheme.cyan)
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(KixouTheme.cardRaised))
    }
}

// MARK: - File link

struct FileShareSheet: View {
    let link: FileShareLink
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    private var expiresText: String {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: link.expiresAt)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    QRCodeView(payload: link.url.absoluteString, size: 220)

                    VStack(spacing: 3) {
                        Text(link.filename)
                            .font(.kixou(size: 13, weight: .bold, design: .rounded))
                            .foregroundStyle(KixouTheme.text)
                            .lineLimit(1)
                        Text("Lien valable jusqu'à \(expiresText)")
                            .font(.kixou(size: 10, weight: .medium, design: .rounded))
                            .foregroundStyle(KixouTheme.orange)
                    }

                    Text(link.url.absoluteString)
                        .font(.kixou(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(KixouTheme.muted)
                        .textSelection(.enabled)
                        .multilineTextAlignment(.center)
                        .padding(10)
                        .frame(maxWidth: .infinity)
                        .background(RoundedRectangle(cornerRadius: 10).fill(KixouTheme.cardRaised))

                    HStack(spacing: 10) {
                        ActionButton(title: copied ? "Copié" : "Copier",
                                     icon: copied ? "checkmark" : "doc.on.doc",
                                     tone: copied ? .green : .cyan,
                                     filled: false) {
                            UIPasteboard.general.string = link.url.absoluteString
                            copied = true
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        }
                        ShareLink(item: link.url) {
                            Label("Partager", systemImage: "square.and.arrow.up")
                                .font(.kixou(size: 12, weight: .bold, design: .rounded))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(RoundedRectangle(cornerRadius: 10).fill(KixouTheme.orange.opacity(0.15)))
                                .foregroundStyle(KixouTheme.orange)
                        }
                    }

                    Text("Toute personne sur le même réseau (LAN ou hotspot) peut télécharger le fichier avec ce lien, jusqu'à expiration. Il devient invalide si le jeton d'accès change.")
                        .font(.kixou(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(KixouTheme.muted)
                        .multilineTextAlignment(.center)
                }
                .padding(18)
            }
            .background(KixouBackground())
            .navigationTitle("Partager le fichier")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fermer") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
