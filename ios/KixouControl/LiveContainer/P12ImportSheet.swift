import SwiftUI
import UniformTypeIdentifiers

/// Feuille d'import d'un certificat .p12 seul (sans .mobileprovision) pour les
/// apps invitées de LiveContainer et le SideStore intégré.
struct P12ImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = LiveContainerStore.shared

    @State private var pickedName: String?
    @State private var pickedData: Data?
    @State private var password = ""
    @State private var showPicker = false
    @State private var error: String?
    @State private var isImporting = false
    @State private var imported: StandaloneP12ImportResult?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: "key.fill")
                            .foregroundStyle(.secondary)
                            .frame(width: 24)
                        Text(T("Certificat .p12"))
                        Spacer(minLength: 8)
                        Text(pickedName ?? T("Aucun"))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .font(.subheadline)
                    Button {
                        showPicker = true
                    } label: {
                        Label(T("Choisir un fichier .p12…"), systemImage: "folder")
                    }
                } footer: {
                    Text(T("Choisissez un fichier .p12 ou .pfx. Aucun profil .mobileprovision n'est demandé."))
                }
                Section {
                    SecureField(T("Mot de passe du .p12"), text: $password)
                } footer: {
                    Text(T("Le mot de passe qui ouvre le fichier .p12 (laissez vide s'il n'y en a pas)."))
                }
                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.subheadline)
                            .foregroundStyle(.red)
                    }
                }
                Section {
                    Text(T("Ce certificat signe les apps invitées de LiveContainer et, s'il est intégré, le SideStore. Il doit appartenir à la même équipe que Control Center."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle(T("Importer un .p12"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(T("Annuler")) { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if isImporting {
                        ProgressView()
                    } else {
                        Button(T("Importer")) { importP12() }
                            .disabled(pickedData == nil)
                    }
                }
            }
            .fileImporter(isPresented: $showPicker, allowedContentTypes: Self.allowedTypes) { result in
                switch result {
                case .success(let url):
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    if let data = try? Data(contentsOf: url), !data.isEmpty {
                        pickedData = data
                        pickedName = url.lastPathComponent
                        error = nil
                    } else {
                        error = T("Lecture du fichier impossible.")
                    }
                case .failure(let failure):
                    error = failure.localizedDescription
                }
            }
            .alert(T("Certificat enregistré"), isPresented: successBinding) {
                Button("OK") { dismiss() }
            } message: {
                Text(imported?.summary ?? "")
            }
        }
    }

    /// Types acceptés par le sélecteur de fichiers : .p12/.pfx et, pour les
    /// fournisseurs qui ne déclarent pas le type PKCS#12, tous les fichiers.
    private static var allowedTypes: [UTType] {
        var types: [UTType] = [.pkcs12]
        if let p12 = UTType(filenameExtension: "p12"), !types.contains(p12) { types.append(p12) }
        if let pfx = UTType(filenameExtension: "pfx"), !types.contains(pfx) { types.append(pfx) }
        types.append(.data)
        return types
    }

    private var successBinding: Binding<Bool> {
        Binding(get: { imported != nil }, set: { if !$0 { imported = nil } })
    }

    private func importP12() {
        guard let data = pickedData else { return }
        isImporting = true
        error = nil
        let password = self.password
        Task { @MainActor in
            defer { isImporting = false }
            do {
                let result = try store.importStandaloneP12(data: data, password: password)
                KixouHaptics.success()
                imported = result
            } catch {
                self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }
}
