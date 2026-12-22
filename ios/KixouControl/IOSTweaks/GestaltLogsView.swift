import SwiftUI
import UIKit

struct GestaltLogsView: View {
    @EnvironmentObject private var gestalt: GestaltTweaksStore
    @ObservedObject private var tweakLog = TweakLogStore.shared
    @State private var showAll = false
    @State private var copied = false
    @State private var confirmClear = false

    private var lines: [String] {
        showAll ? tweakLog.lines : gestalt.logs
    }

    private var transcript: String {
        lines.isEmpty ? "Aucune entrée pour le moment." : lines.joined(separator: "\n")
    }

    var body: some View {
        List {
            Section {
                KixouSegmented(options: [(title: "MobileGestalt", tag: false), (title: "Général", tag: true)], selection: $showAll)
                Button {
                    UIPasteboard.general.string = transcript
                    copied = true
                    KixouHaptics.tap()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                } label: {
                    Label(copied ? "Copié" : "Copier", systemImage: "doc.on.doc")
                }
                if !lines.isEmpty {
                    ShareLink(item: transcript) {
                        Label("Partager", systemImage: "square.and.arrow.up")
                    }
                }
                Button(role: .destructive) {
                    confirmClear = true
                } label: {
                    Label("Effacer", systemImage: "trash")
                }
                .disabled(lines.isEmpty)
            } header: {
                Text("Journal")
            } footer: {
                Text(showAll
                     ? "Journal général : worse_query, conteneurs, PosterBoard, Dialer et configuration."
                     : "Journal MobileGestalt : lecture, différences avant écriture, relecture vérifiée et journal worse_query.")
            }
            Section("Lignes (\(lines.count))") {
                Text(transcript)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(KixouTheme.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .navigationTitle("Journal")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Effacer le journal ?", isPresented: $confirmClear) {
            Button("Effacer", role: .destructive) {
                if showAll { tweakLog.clear() } else { gestalt.clearLog() }
                KixouHaptics.tap()
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text(showAll ? "Tout le journal général sera effacé." : "Tout le journal MobileGestalt sera effacé.")
        }
    }
}
