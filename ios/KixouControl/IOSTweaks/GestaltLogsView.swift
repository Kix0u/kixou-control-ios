import SwiftUI
import UIKit

struct GestaltLogsView: View {
    @EnvironmentObject private var gestalt: GestaltTweaksStore
    @ObservedObject private var tweakLog = TweakLogStore.shared
    @State private var showAll = false
    @State private var copied = false

    private var lines: [String] {
        showAll ? tweakLog.lines : gestalt.logs
    }

    private var transcript: String {
        lines.isEmpty ? "Aucune entrée pour le moment." : lines.joined(separator: "\n")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                KixouCard(title: "Journal", icon: "text.alignleft",
                          badge: "\(lines.count) LIGNES", badgeTone: .neutral) {
                    VStack(alignment: .leading, spacing: 12) {
                        KixouSegmented(options: [(title: "MobileGestalt", tag: false), (title: "Général", tag: true)], selection: $showAll)
                        Text(showAll
                             ? "Journal général : worse_query, conteneurs, PosterBoard, Dialer et configuration."
                             : "Journal MobileGestalt : lecture, différences avant écriture, relecture vérifiée et journal worse_query.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(KixouTheme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            MiniButton(title: copied ? "Copié" : "Copier", icon: "doc.on.doc", tone: copied ? .green : .cyan) {
                                UIPasteboard.general.string = transcript
                                copied = true
                                KixouHaptics.tap()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                            }
                            MiniButton(title: "Effacer", icon: "trash", tone: .red) {
                                if showAll { tweakLog.clear() } else { gestalt.clearLog() }
                            }
                        }
                    }
                }
                KixouCard {
                    Text(transcript)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(KixouTheme.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, KixouSpace.page)
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .background(KixouBackground())
        .navigationTitle("Journal")
        .navigationBarTitleDisplayMode(.inline)
    }
}
