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
            Form {
                if let payload = info.payload {
                    Section {
                        HStack {
                            Spacer()
                            KixouQRCodeView(payload: payload, size: 220)
                            Spacer()
                        }
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                    }
                }

                Section {
                    shareRow(label: "SSID", value: info.ssid)
                    if !info.passphrase.isEmpty {
                        shareRow(label: T("Mot de passe"), value: info.passphrase, secret: true)
                    }
                    LabeledContent("Bande", value: info.band ?? "--")
                    LabeledContent(T("Sécurité"), value: info.security == "nopass" ? T("Réseau ouvert") : "WPA2")
                } header: {
                    Text(T("Réseau"))
                } footer: {
                    Text(T("Scannez ce QR avec l'appareil photo de l'invité : iOS propose de rejoindre le réseau, sans saisir le mot de passe."))
                }
            }
            .navigationTitle(T("Partager le Wi-Fi"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(T("Fermer")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func shareRow(label: String, value: String, secret: Bool = false) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(KixouTheme.secondary)
                Text(value)
                    .font(secret ? .body.monospaced() : .subheadline.monospaced())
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
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(T("Copier %@", String(describing: label)))
        }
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
            Form {
                Section {
                    HStack {
                        Spacer()
                        KixouQRCodeView(payload: link.url.absoluteString, size: 220)
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }

                Section {
                    LabeledContent(T("Fichier")) {
                        Text(link.filename)
                            .lineLimit(1)
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent(T("Valable jusqu'à")) {
                        Text(expiresText)
                            .foregroundStyle(KixouTheme.orange)
                    }
                }

                Section {
                    Text(link.url.absoluteString)
                        .font(.footnote.monospaced())
                        .foregroundStyle(KixouTheme.secondary)
                        .textSelection(.enabled)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                    Button {
                        UIPasteboard.general.string = link.url.absoluteString
                        copied = true
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    } label: {
                        Label(copied ? T("Copié") : T("Copier le lien"),
                              systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                } header: {
                    Text(T("Lien"))
                } footer: {
                    Text(T("Toute personne sur le même réseau (LAN ou hotspot) peut télécharger le fichier avec ce lien, jusqu'à expiration. Il devient invalide si le jeton d'accès change."))
                }

                Section {
                    ShareLink(item: link.url) {
                        Label(T("Partager"), systemImage: "square.and.arrow.up")
                    }
                }
            }
            .navigationTitle(T("Partager le fichier"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(T("Fermer")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
