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
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                tendiesCard
                templatesCard
                if let note {
                    KixouCard(title: "Note", icon: "text.bubble") {
                        Text(note)
                            .font(.system(size: 13))
                            .foregroundStyle(KixouTheme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.horizontal, KixouTheme.gutter)
            .padding(.top, KixouSpace.xs)
            .padding(.bottom, KixouSpace.xxl)
        }
        .scrollIndicators(.hidden)
        .background(KixouBackground())
        .navigationTitle("Fichiers PosterBoard")
        .navigationBarTitleDisplayMode(.inline)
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
                files = TendiesStore.list(kind: "Tendies")
                templateFiles = TendiesStore.list(kind: "Templates")
                note = imported > 0
                    ? "\(imported) fichier(s) .\(ext) importé(s). Prêt(s) pour la prochaine application."
                    : "Rien importé : ce bouton accepte seulement les .\(ext)."
                if imported > 0 { KixouHaptics.success() } else { KixouHaptics.warning() }
            case .failure:
                note = "Import annulé."
            }
        }
    }

    // MARK: - Tendies

    private var tendiesCard: some View {
        KixouCard(title: "PosterBoard (.tendies)",
                  icon: "rectangle.on.rectangle",
                  badge: "\(files.count)") {
            VStack(alignment: .leading, spacing: KixouSpace.m) {
                if files.isEmpty {
                    Text("Rien d'importé. PosterBoard ne reçoit rien tant qu'aucun .tendies n'est ici.")
                        .font(.system(size: 13))
                        .foregroundStyle(KixouTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(files, id: \.self) { name in
                        fileRow(name: name, kind: "Tendies")
                    }
                }
                ActionButton(title: "Importer un .tendies",
                             icon: "square.and.arrow.down",
                             tone: .cyan,
                             filled: false,
                             compact: true) {
                    importKind = "Tendies"
                    importing = true
                }
                Text("Jusqu'à 5 fichiers par application (limite du bureau).")
                    .font(KixouType.note)
                    .foregroundStyle(KixouTheme.muted)
            }
        }
    }

    // MARK: - Templates

    private var templatesCard: some View {
        KixouCard(title: "Modèles (.batter)",
                  icon: "doc.on.doc",
                  badge: "\(templateFiles.count)") {
            VStack(alignment: .leading, spacing: KixouSpace.m) {
                if templateFiles.isEmpty {
                    Text("Rien d'importé. Les modèles installent et gèrent le contenu PosterBoard livré.")
                        .font(.system(size: 13))
                        .foregroundStyle(KixouTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(templateFiles, id: \.self) { name in
                        fileRow(name: name, kind: "Templates")
                    }
                }
                ActionButton(title: "Importer un .batter",
                             icon: "square.and.arrow.down",
                             tone: .cyan,
                             filled: false,
                             compact: true) {
                    importKind = "Templates"
                    importing = true
                }
                Text("Les paquets de modèles gèrent le contenu PosterBoard livré. (Le côté base de données / Configurations existe sur le bureau et n'est pas proposé sur mobile.)")
                    .font(KixouType.note)
                    .foregroundStyle(KixouTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Row

    private func fileRow(name: String, kind: String) -> some View {
        HStack(spacing: KixouSpace.s) {
            Image(systemName: "doc.fill")
                .font(.system(size: 13))
                .foregroundStyle(KixouTheme.secondary)
            Text(name)
                .font(KixouType.mono(11))
                .foregroundStyle(KixouTheme.text)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button {
                TendiesStore.delete(named: name, kind: kind)
                files = TendiesStore.list(kind: "Tendies")
                templateFiles = TendiesStore.list(kind: "Templates")
                KixouHaptics.warning()
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 13))
                    .foregroundStyle(KixouTheme.red)
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(KixouPressStyle())
            .accessibilityLabel("Supprimer \(name)")
        }
    }
}
