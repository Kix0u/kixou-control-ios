import SwiftUI

/// Hardware action history: who changed which setting, when, with the previous
/// and the new value. Native grouped `List`.
struct AuditView: View {
    @EnvironmentObject var api: KixouAPI

    @State private var didLoad = false
    @State private var showClearConfirm = false

    private var entries: [AuditEntry] { api.auditEntries }

    var body: some View {
        List {
            Section {
                Text(T("Chaque changement de profil, de limite ou de prise écrit une ligne : la source, l'ancienne valeur et la nouvelle."))
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
                HStack(spacing: 8) {
                    ActionButton(title: T("Actualiser"), icon: "arrow.clockwise", tone: .neutral,
                                 filled: false, compact: true) {
                        Task { await api.fetchAudit() }
                    }
                    ActionButton(title: T("Vider"), icon: "trash", tone: .orange,
                                 filled: false, compact: true) {
                        showClearConfirm = true
                    }
                }
            }

            Section {
                if entries.isEmpty {
                    EmptyStateRow(text: T("Journal vide. Change de profil pour créer la première entrée."))
                } else {
                    ForEach(entries) { entry in
                        row(entry)
                    }
                }
            } header: {
                HStack {
                    Text(T("Historique"))
                    Spacer()
                    TechBadge(text: "\(entries.count)", tone: entries.isEmpty ? .neutral : .cyan)
                }
            }
        }
        .navigationTitle(T("Journal d'audit"))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await api.fetchAudit() }
        .task {
            if !didLoad {
                didLoad = true
                await api.fetchAudit()
            }
        }
        .confirmationDialog(T("Vider le journal d'audit ?"),
                            isPresented: $showClearConfirm,
                            titleVisibility: .visible) {
            Button(T("Vider"), role: .destructive) {
                Task { await api.clearAudit() }
            }
            Button(T("Annuler"), role: .cancel) {}
        } message: {
            Text(T("L'historique des changements de profil, de limites et de prise ne pourra pas être récupéré."))
        }
    }

    private func row(_ entry: AuditEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(Fmt.clock(entry.ts))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(KixouTheme.secondary)
                Text(entry.action ?? "—")
                    .font(.subheadline.monospaced())
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(entry.sourceLabel)
                    .font(.caption)
                    .foregroundStyle(KixouTheme.secondary)
            }

            if let detail = entry.detail, !detail.isEmpty {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let transition = entry.transition {
                Text(transition)
                    .font(.caption.monospaced())
                    .foregroundStyle(KixouTheme.accent)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
