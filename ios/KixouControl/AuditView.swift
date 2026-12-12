import SwiftUI

/// Hardware action history: who changed which setting, when, with the previous
/// and the new value.
struct AuditView: View {
    @EnvironmentObject var api: KixouAPI

    @State private var didLoad = false
    @State private var showClearConfirm = false

    private var entries: [AuditEntry] { api.auditEntries }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                summaryCard
                listCard
            }
            .padding(.horizontal, KixouTheme.gutter)
            .padding(.top, KixouSpace.xs)
            .padding(.bottom, KixouSpace.xxl)
        }
        .scrollIndicators(.hidden)
        .background(KixouBackground())
        .navigationTitle("Journal d'audit")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await api.fetchAudit() }
        .task {
            if !didLoad {
                didLoad = true
                await api.fetchAudit()
            }
        }
        .confirmationDialog("Vider le journal d'audit ?",
                            isPresented: $showClearConfirm,
                            titleVisibility: .visible) {
            Button("Vider", role: .destructive) {
                Task { await api.clearAudit() }
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("L'historique des changements de profil, de limites et de prise ne pourra pas être récupéré.")
        }
    }

    private var summaryCard: some View {
        KixouCard(title: "Historique", icon: "list.bullet",
                  badge: "\(entries.count)",
                  badgeTone: entries.isEmpty ? .neutral : .cyan) {
            Text("Chaque changement de profil, de limite ou de prise écrit une ligne : la source, l'ancienne valeur et la nouvelle.")
                .font(KixouType.note)
                .foregroundStyle(KixouTheme.muted)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: KixouSpace.s) {
                ActionButton(title: "Actualiser", icon: "arrow.clockwise", tone: .neutral,
                             filled: false, compact: true) {
                    Task { await api.fetchAudit() }
                }
                ActionButton(title: "Vider", icon: "trash", tone: .orange,
                             filled: false, compact: true) {
                    showClearConfirm = true
                }
            }
        }
    }

    private var listCard: some View {
        KixouCard(title: "Derniers changements", icon: "clock.arrow.circlepath") {
            if entries.isEmpty {
                EmptyStateRow(text: "Journal vide. Change de profil pour créer la première entrée.")
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        row(entry)
                        if index < entries.count - 1 {
                            Hairline()
                        }
                    }
                }
            }
        }
    }

    private func row(_ entry: AuditEntry) -> some View {
        VStack(alignment: .leading, spacing: KixouSpace.xs) {
            HStack(spacing: KixouSpace.s) {
                Text(Fmt.clock(entry.ts))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(KixouTheme.muted)
                    .frame(width: 44, alignment: .leading)
                Text(entry.action ?? "action")
                    .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(KixouTheme.text)
                    .lineLimit(1)
                Spacer(minLength: KixouSpace.xs)
                TechBadge(text: entry.sourceLabel, tone: .neutral)
            }

            if let detail = entry.detail, !detail.isEmpty {
                Text(detail)
                    .font(KixouType.note)
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let transition = entry.transition {
                Text(transition)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(KixouTheme.accent)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, KixouSpace.s)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
