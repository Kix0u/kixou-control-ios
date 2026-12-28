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
        lines.isEmpty ? T("Aucune entrée pour le moment.") : lines.joined(separator: "\n")
    }

    var body: some View {
        List {
            Section {
                KixouSegmented(options: [(title: "MobileGestalt", tag: false), (title: T("Général"), tag: true)], selection: $showAll)
                Button {
                    UIPasteboard.general.string = transcript
                    copied = true
                    KixouHaptics.tap()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                } label: {
                    Label(copied ? T("Copié") : T("Copier"), systemImage: "doc.on.doc")
                }
                if !lines.isEmpty {
                    ShareLink(item: transcript) {
                        Label(T("Partager"), systemImage: "square.and.arrow.up")
                    }
                }
                Button(role: .destructive) {
                    confirmClear = true
                } label: {
                    Label(T("Effacer"), systemImage: "trash")
                }
                .disabled(lines.isEmpty)
            } header: {
                Text(T("Journal"))
            } footer: {
                Text(showAll
                     ? T("Journal général : worse_query, conteneurs, PosterBoard, Dialer et configuration.")
                     : T("Journal MobileGestalt : lecture, différences avant écriture, relecture vérifiée et journal worse_query."))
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
        .navigationTitle(T("Journal"))
        .navigationBarTitleDisplayMode(.inline)
        .alert(T("Effacer le journal ?"), isPresented: $confirmClear) {
            Button(T("Effacer"), role: .destructive) {
                if showAll { tweakLog.clear() } else { gestalt.clearLog() }
                KixouHaptics.tap()
            }
            Button(T("Annuler"), role: .cancel) {}
        } message: {
            Text(showAll ? T("Tout le journal général sera effacé.") : T("Tout le journal MobileGestalt sera effacé."))
        }
    }
}
