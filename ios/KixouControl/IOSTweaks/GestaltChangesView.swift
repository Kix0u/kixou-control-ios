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
                    EmptyStateRow(text: "Aucun document chargé. Ouvre les préréglages pour lire l'appareil ou importer un plist.")
                }
            } else if gestalt.changeCount == 0 {
                Section {
                    EmptyStateRow(text: "Aucune modification en attente. Les changements apparaîtront ici avant application.")
                }
            } else {
                Section("Résumé") {
                    KITInfoRow(label: "Source", value: gestalt.sourceIsDevice ? "appareil" : "fichier local")
                    KITInfoRow(label: "Champs CacheExtra", value: "\(gestalt.changeKeys.count)")
                    KITInfoRow(label: "Indicateurs CacheData", value: "\(gestalt.cacheDataChanges.count)")
                    KITInfoRow(label: "Nom du modèle", value: gestalt.displayedName)
                }
                if !gestalt.changeKeys.isEmpty {
                    Section("Champs CacheExtra (\(gestalt.changeKeys.count))") {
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
                                Text("Décalage 0x\(String(change.offset, radix: 16, uppercase: true)) · \(change.before ? "true" : "false") → \(change.after ? "true" : "false")")
                                    .font(.system(.footnote, design: .monospaced))
                                    .foregroundStyle(KixouTheme.secondary)
                            }
                        }
                    }
                }
                Section {
                    Text("Vérifie les valeurs ci-dessus. Une sauvegarde est créée avant l'écriture, puis le plist est relu et comparé.")
                        .font(.footnote)
                        .foregroundStyle(KixouTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        KixouHaptics.tap()
                        Task { await gestalt.apply() }
                    } label: {
                        Label(gestalt.sourceIsDevice ? "Appliquer sur l'appareil" : "Enregistrer le fichier local",
                              systemImage: "checkmark.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(KixouTheme.green)
                    .disabled(gestalt.isBusy)
                    Button(role: .destructive) {
                        showClearConfirm = true
                    } label: {
                        Label("Annuler les modifications", systemImage: "arrow.uturn.backward")
                    }
                } header: {
                    Text("Appliquer")
                }
            }
        }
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
                .font(.system(.subheadline, design: .monospaced))
                .foregroundStyle(KixouTheme.text)
                .textSelection(.enabled)
            HStack(alignment: .top, spacing: 8) {
                Text("AVANT")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(KixouTheme.secondary)
                    .frame(width: 46, alignment: .leading)
                Text(summary(before))
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(KixouTheme.secondary)
                    .lineLimit(3)
            }
            HStack(alignment: .top, spacing: 8) {
                Text("APRÈS")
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
