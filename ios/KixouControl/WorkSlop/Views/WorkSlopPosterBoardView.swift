import SwiftUI
import UniformTypeIdentifiers

/// PosterBoard file management: import `.tendies` wallpapers and `.batter`
/// templates into the app container; the next apply delivers them.
struct WorkSlopPosterBoardView: View {
    @State private var importing = false
    @State private var note: String?
    @State private var files: [String] = TendiesStore.list(kind: "Tendies")
    @State private var templateFiles: [String] = TendiesStore.list(kind: "Templates")
    /// Which table the single importer serves (one .fileImporter per view).
    @State private var importKind = "Tendies"

    var body: some View {
        List {
            Section {
                if files.isEmpty {
                    Text(T("Rien d'importé. PosterBoard ne reçoit rien tant qu'aucun .tendies n'est ici."))
                        .font(.subheadline)
                        .foregroundStyle(KixouTheme.secondary)
                } else {
                    ForEach(files, id: \.self) { name in
                        fileRow(name: name, kind: "Tendies")
                    }
                }
                Button {
                    importKind = "Tendies"
                    importing = true
                } label: {
                    Label(T("Importer un .tendies"), systemImage: "square.and.arrow.down")
                }
            } header: {
                Text("PosterBoard (.tendies) · \(files.count)")
            } footer: {
                Text(T("Jusqu'à 5 fichiers par application (limite du bureau)."))
            }

            Section {
                if templateFiles.isEmpty {
                    Text(T("Rien d'importé."))
                        .font(.subheadline)
                        .foregroundStyle(KixouTheme.secondary)
                } else {
                    ForEach(templateFiles, id: \.self) { name in
                        fileRow(name: name, kind: "Templates")
                    }
                }
                Button {
                    importKind = "Templates"
                    importing = true
                } label: {
                    Label(T("Importer un .batter"), systemImage: "square.and.arrow.down")
                }
            } header: {
                Text(T("Modèles (.batter) · %@", String(describing: templateFiles.count)))
            } footer: {
                Text(T("Les paquets de modèles (.batter) gèrent le contenu PosterBoard livré. Le côté base de données / Configurations existe sur le bureau et n'est pas proposé sur mobile."))
            }

            if let note {
                Section("Note") {
                    Text(note)
                        .font(.subheadline)
                        .foregroundStyle(KixouTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .navigationTitle(T("Fichiers PosterBoard"))
        .navigationBarTitleDisplayMode(.large)
        .fileImporter(isPresented: $importing,
                      allowedContentTypes: [importKind == "Tendies" ? .tendiesFile : .batterFile],
                      allowsMultipleSelection: true) { result in
            let kind = importKind
            let ext = kind == "Tendies" ? "tendies" : "batter"
            switch result {
            case .success(let urls):
                var imported = 0
                for url in urls {
                    guard url.pathExtension.lowercased() == ext else { continue }
                    let scoped = url.startAccessingSecurityScopedResource()
                    if TendiesStore.save(url: url, kind: kind) { imported += 1 }
                    if scoped { url.stopAccessingSecurityScopedResource() }
                }
                reload()
                note = imported > 0
                    ? T("%@ fichier(s) .%@ importé(s). Prêt(s) pour la prochaine application.", String(describing: imported), String(describing: ext))
                    : T("Rien importé : ce bouton accepte seulement les .%@.", String(describing: ext))
                if imported > 0 { KixouHaptics.success() } else { KixouHaptics.warning() }
            case .failure:
                note = T("Import annulé.")
            }
        }
    }

    private func reload() {
        files = TendiesStore.list(kind: "Tendies")
        templateFiles = TendiesStore.list(kind: "Templates")
    }

    // MARK: - Row

    private func fileRow(name: String, kind: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "doc")
                .foregroundStyle(KixouTheme.secondary)
            Text(name)
                .font(.callout.monospaced())
                .foregroundStyle(KixouTheme.text)
                .lineLimit(1)
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                TendiesStore.delete(named: name, kind: kind)
                reload()
                KixouHaptics.warning()
            } label: {
                Label(T("Supprimer"), systemImage: "trash")
            }
        }
    }
}
