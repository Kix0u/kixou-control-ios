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
        List {
            if !gestalt.hasDocument {
                Section {
                    EmptyStateRow(text: T("Aucun document chargé. Ouvrez les préréglages pour lire l'appareil ou importer un plist."))
                }
            } else if gestalt.changeCount == 0 {
                Section {
                    EmptyStateRow(text: T("Aucune modification en attente. Les changements apparaîtront ici avant application."))
                }
            } else {
                Section(T("Résumé")) {
                    KITInfoRow(label: "Source", value: gestalt.sourceIsDevice ? T("appareil") : T("fichier local"))
                    KITInfoRow(label: T("Nom du modèle"), value: gestalt.displayedName)
                }
                if !gestalt.changeKeys.isEmpty {
                    Section(T("Champs CacheExtra (%@)", String(describing: gestalt.changeKeys.count))) {
                        ForEach(gestalt.changeKeys, id: \.self) { key in
                            changeRow(key: key)
                        }
                    }
                }
                if !gestalt.cacheDataChanges.isEmpty {
                    Section("CacheData (\(gestalt.cacheDataChanges.count))") {
                        ForEach(gestalt.cacheDataChanges) { change in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(change.name)
                                    .font(.system(.subheadline, design: .monospaced))
                                    .foregroundStyle(KixouTheme.text)
                                Text(T("Décalage 0x%@ · %@ → %@", String(describing: String(change.offset, radix: 16, uppercase: true)), String(describing: change.before ? "true" : "false"), String(describing: change.after ? "true" : "false")))
                                    .font(.system(.footnote, design: .monospaced))
                                    .foregroundStyle(KixouTheme.secondary)
                            }
                        }
                    }
                }
                Section {
                    Text(T("Sauvegarde automatique avant écriture, puis relecture et comparaison du plist."))
                        .font(.footnote)
                        .foregroundStyle(KixouTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        KixouHaptics.tap()
                        Task { await gestalt.apply() }
                    } label: {
                        Label(gestalt.sourceIsDevice ? T("Appliquer sur l'appareil") : T("Enregistrer le fichier local"),
                              systemImage: "checkmark.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(KixouTheme.green)
                    .disabled(gestalt.isBusy)
                    Button(role: .destructive) {
                        showClearConfirm = true
                    } label: {
                        Label(T("Annuler les modifications"), systemImage: "arrow.uturn.backward")
                    }
                } header: {
                    Text(T("Appliquer"))
                }
            }
        }
        .navigationTitle("Modifications")
        .navigationBarTitleDisplayMode(.inline)
        .kitAlert("MobileGestalt", message: $gestalt.message)
        .alert(T("Annuler les modifications ?"), isPresented: $showClearConfirm) {
            Button(T("Non"), role: .cancel) {}
            Button(T("Annuler les modifications"), role: .destructive) { gestalt.clearStaged() }
        } message: {
            Text(T("Toutes les modifications en attente seront perdues."))
        }
    }

    private func changeRow(key: String) -> some View {
        let before = gestalt.snapshot?.document.extra[key]
        let after = gestalt.preview?.extra[key]
        return VStack(alignment: .leading, spacing: 6) {
            Text(key)
                .font(.system(.subheadline, design: .monospaced))
                .foregroundStyle(KixouTheme.text)
                .textSelection(.enabled)
            HStack(alignment: .top, spacing: 8) {
                Text(T("AVANT"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(KixouTheme.secondary)
                    .frame(width: 46, alignment: .leading)
                Text(summary(before))
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(KixouTheme.secondary)
                    .lineLimit(3)
            }
            HStack(alignment: .top, spacing: 8) {
                Text(T("APRÈS"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(KixouTheme.green)
                    .frame(width: 46, alignment: .leading)
                Text(summary(after))
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(KixouTheme.text)
                    .lineLimit(3)
            }
        }
    }
}
