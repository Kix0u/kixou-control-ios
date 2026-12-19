import SwiftUI

/// Review of every pending change (CacheExtra fields and CacheData flags)
/// before writing MobileGestalt.
struct GestaltChangesView: View {
    @EnvironmentObject private var gestalt: GestaltTweaksStore
    @State private var showClearConfirm = false

    private func summary(_ value: Any?) -> String {
        guard let value else { return "absent" }
        let text = PlistValueKind.detect(value).text(for: value)
        let flat = text.replacingOccurrences(of: "\n", with: " ")
        return flat.count > 160 ? String(flat.prefix(160)) + "…" : flat
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                if !gestalt.hasDocument {
                    KixouCard {
                        EmptyStateRow(text: "Aucun document chargé.\nOuvre les préréglages pour lire l'appareil ou importer un plist.")
                    }
                } else if gestalt.changeCount == 0 {
                    KixouCard {
                        EmptyStateRow(text: "Aucune modification en attente.\nLes changements apparaîtront ici avant application.")
                    }
                } else {
                    KixouCard(title: "Résumé", icon: "list.bullet.clipboard",
                              badge: "\(gestalt.changeCount)", badgeTone: .orange) {
                        VStack(alignment: .leading, spacing: 8) {
                            KITInfoRow(label: "Source", value: gestalt.sourceIsDevice ? "appareil" : "fichier local")
                            KITInfoRow(label: "Champs CacheExtra", value: "\(gestalt.changeKeys.count)")
                            KITInfoRow(label: "Indicateurs CacheData", value: "\(gestalt.cacheDataChanges.count)")
                            KITInfoRow(label: "Nom du modèle", value: gestalt.displayedName)
                        }
                    }
                    if !gestalt.changeKeys.isEmpty {
                        KixouCard(title: "Champs CacheExtra", icon: "curlybraces",
                                  badge: "\(gestalt.changeKeys.count)", badgeTone: .cyan) {
                            VStack(alignment: .leading, spacing: 12) {
                                ForEach(gestalt.changeKeys, id: \.self) { key in
                                    changeRow(key: key)
                                    if key != gestalt.changeKeys.last { Hairline() }
                                }
                            }
                        }
                    }
                    if !gestalt.cacheDataChanges.isEmpty {
                        KixouCard(title: "CacheData", icon: "memorychip",
                                  badge: "\(gestalt.cacheDataChanges.count)", badgeTone: .purple) {
                            VStack(alignment: .leading, spacing: 12) {
                                ForEach(gestalt.cacheDataChanges) { change in
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(change.name)
                                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(KixouTheme.text)
                                        Text("Décalage 0x\(String(change.offset, radix: 16, uppercase: true)) · \(change.before ? "true" : "false") → \(change.after ? "true" : "false")")
                                            .font(.system(size: 12, design: .monospaced))
                                            .foregroundStyle(KixouTheme.secondary)
                                    }
                                    if change.id != gestalt.cacheDataChanges.last?.id { Hairline() }
                                }
                            }
                        }
                    }
                    KixouCard(title: "Appliquer", icon: "checkmark.seal") {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Vérifie les valeurs ci-dessus. Une sauvegarde est créée avant l'écriture, puis le plist est relu et comparé.")
                                .font(.system(size: 12))
                                .foregroundStyle(KixouTheme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                            ActionButton(
                                title: gestalt.sourceIsDevice ? "Appliquer sur l'appareil" : "Enregistrer le fichier local",
                                icon: "checkmark.circle.fill",
                                tone: .green
                            ) {
                                KixouHaptics.tap()
                                Task { await gestalt.apply() }
                            }
                            .disabled(gestalt.isBusy)
                            MiniButton(title: "Annuler les modifications", icon: "arrow.uturn.backward", tone: .orange) {
                                showClearConfirm = true
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, KixouSpace.page)
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .background(KixouBackground())
        .navigationTitle("Modifications")
        .navigationBarTitleDisplayMode(.inline)
        .kitAlert("MobileGestalt", message: $gestalt.message)
        .alert("Annuler les modifications ?", isPresented: $showClearConfirm) {
            Button("Non", role: .cancel) {}
            Button("Annuler les modifications", role: .destructive) { gestalt.clearStaged() }
        } message: {
            Text("Toutes les modifications en attente seront perdues.")
        }
    }

    private func changeRow(key: String) -> some View {
        let before = gestalt.snapshot?.document.extra[key]
        let after = gestalt.preview?.extra[key]
        return VStack(alignment: .leading, spacing: 6) {
            Text(key)
                .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(KixouTheme.text)
                .textSelection(.enabled)
            HStack(alignment: .top, spacing: 8) {
                Text("AVANT")
                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                    .foregroundStyle(KixouTheme.muted)
                    .frame(width: 46, alignment: .leading)
                Text(summary(before))
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(KixouTheme.secondary)
                    .lineLimit(3)
            }
            HStack(alignment: .top, spacing: 8) {
                Text("APRÈS")
                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                    .foregroundStyle(KixouTheme.green)
                    .frame(width: 46, alignment: .leading)
                Text(summary(after))
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(KixouTheme.text)
                    .lineLimit(3)
            }
        }
    }
}
