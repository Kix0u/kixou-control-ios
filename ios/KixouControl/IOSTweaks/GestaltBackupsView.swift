import SwiftUI

struct GestaltBackupsView: View {
    @EnvironmentObject private var gestalt: GestaltTweaksStore
    @State private var exportItem: KITExport?
    @State private var pendingRestore: BackupRecord?
    @State private var pendingDelete: BackupRecord?
    @State private var pendingHardware: BackupRecord?
    @State private var showLocalHardwareConfirm = false

    private func reasonLabel(_ reason: String) -> String {
        switch reason {
        case "Initial backup": return "Sauvegarde initiale"
        case "Manual backup": return "Sauvegarde manuelle"
        case "Before applying": return "Avant application"
        case "Before restoring": return "Avant restauration"
        case "Before editing": return "Avant édition"
        case "Verified import": return "Import vérifié"
        case "Original values snapshot": return "Instantané des valeurs d'origine"
        default: return reason
        }
    }

    private func reasonIcon(_ reason: String) -> String {
        switch reason {
        case "Before applying", "Before restoring": return "clock.arrow.circlepath"
        case "Manual backup": return "hand.tap"
        case "Initial backup", "Original values snapshot": return "archivebox"
        default: return "doc"
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                topCard
                if gestalt.isLocalDocument { localHardwareCard }
                if gestalt.backups.isEmpty {
                    KixouCard { EmptyStateRow(text: "Aucune sauvegarde.\nUne sauvegarde est créée automatiquement avant chaque écriture.") }
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(gestalt.backups) { record in
                            backupCard(record)
                        }
                    }
                }
            }
            .padding(.horizontal, KixouSpace.page)
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .background(KixouBackground())
        .navigationTitle("Sauvegardes")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $exportItem) { item in
            ShareSheet(items: [item.url])
                .presentationDetents([.medium, .large])
        }
        .kitAlert("MobileGestalt", message: $gestalt.message)
        .alert("Restaurer cette sauvegarde ?", isPresented: Binding(
            get: { pendingRestore != nil }, set: { if !$0 { pendingRestore = nil } }
        )) {
            Button("Annuler", role: .cancel) { pendingRestore = nil }
            Button("Restaurer", role: .destructive) {
                if let record = pendingRestore { Task { await gestalt.restore(record) } }
                pendingRestore = nil
            }
        } message: {
            Text("L'état actuel de l'appareil est sauvegardé d'abord, puis le plist est écrit et relu pour vérification. La disposition du cache doit correspondre.")
        }
        .alert("Supprimer cette sauvegarde ?", isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
        )) {
            Button("Annuler", role: .cancel) { pendingDelete = nil }
            Button("Supprimer", role: .destructive) {
                if let record = pendingDelete { Task { await gestalt.deleteBackup(record) } }
                pendingDelete = nil
            }
        } message: {
            Text("La sauvegarde locale est supprimée définitivement. Aucun fichier de l'appareil n'est modifié.")
        }
        .alert("Restaurer l'identité matérielle ?", isPresented: Binding(
            get: { pendingHardware != nil }, set: { if !$0 { pendingHardware = nil } }
        )) {
            Button("Annuler", role: .cancel) { pendingHardware = nil }
            Button("Restaurer", role: .destructive) {
                if let record = pendingHardware { Task { await gestalt.restoreHardwareIdentity(from: record) } }
                pendingHardware = nil
            }
        } message: {
            Text("Seuls le type de produit, la carte, le CPU et le numéro de modèle d'origine de cette sauvegarde sont restaurés. Les réglages IA et région sont conservés. Redémarre puis teste Face ID et la dictée.")
        }
        .alert("Restaurer l'identité matérielle depuis ce plist local ?", isPresented: $showLocalHardwareConfirm) {
            Button("Annuler", role: .cancel) {}
            Button("Restaurer", role: .destructive) {
                Task { await gestalt.restoreHardwareIdentityFromLocal() }
            }
        } message: {
            Text("Le plist local doit contenir l'identité matérielle réelle de cet appareil (type de produit, carte, CPU, numéro de modèle). Seuls ces quatre champs sont réécrits ; IA, Siri et région sont conservés. Redémarre ensuite.")
        }
    }

    private var topCard: some View {
        KixouCard(title: "Sauvegardes MobileGestalt", icon: "externaldrive.badge.timemachine",
                  badge: "\(gestalt.backups.count)", badgeTone: .green) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Chaque écriture crée une sauvegarde complète vérifiée (Before applying / Before restoring) dans Application Support/KixouTweaks/Backups. Les valeurs d'origine des champs modifiés sont aussi conservées séparément pour les restaurations.")
                    .font(.system(size: 12))
                    .foregroundStyle(KixouTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    ActionButton(title: "Créer une sauvegarde", icon: "plus.circle.fill", tone: .green, compact: true) {
                        Task { await gestalt.backup() }
                    }
                    .disabled(!gestalt.hasDocument || gestalt.isBusy)
                    MiniButton(title: "Rafraîchir", icon: "arrow.clockwise") {
                        Task { await gestalt.reloadBackups() }
                    }
                }
                if gestalt.changeCount > 0 {
                    KITNotice(text: "Des modifications sont en attente. Applique-les ou annule-les avant de restaurer.", tone: .orange)
                }
                if !gestalt.hasDocument {
                    KITNotice(text: "Lis d'abord le MobileGestalt de l'appareil dans Préréglages pour restaurer une sauvegarde sur l'appareil.", tone: .yellow, icon: "info.circle.fill")
                }
            }
        }
    }

    private var localHardwareCard: some View {
        KixouCard(title: "Identité matérielle (plist local)", icon: "cpu", badge: "LOCAL", badgeTone: .yellow) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Ce plist local peut servir de sauvegarde d'identité matérielle d'origine s'il correspond au matériel réel de cet appareil.")
                    .font(.system(size: 12))
                    .foregroundStyle(KixouTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                MiniButton(title: "Restaurer l'identité matérielle", icon: "arrow.uturn.backward", tone: .orange) {
                    showLocalHardwareConfirm = true
                }
                .disabled(gestalt.changeCount > 0 || gestalt.isBusy || !gestalt.deviceAccessible)
            }
        }
    }

    private func backupCard(_ record: BackupRecord) -> some View {
        KixouCard(title: reasonLabel(record.reason), icon: reasonIcon(record.reason),
                  badge: record.source == .device ? "APPAREIL" : "LOCAL",
                  badgeTone: record.source == .device ? .green : .yellow) {
            VStack(alignment: .leading, spacing: 10) {
                KITInfoRow(label: "Date", value: KITFormat.date(record.date))
                KITInfoRow(label: "Taille", value: KITFormat.bytes(record.byteCount))
                KITInfoRow(label: "Intégrité", value: record.sha256 != nil ? "SHA-256 vérifiée" : "ancienne sauvegarde")
                Text(record.filename)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(KixouTheme.muted)
                    .textSelection(.enabled)
                HStack(spacing: 8) {
                    MiniButton(title: "Restaurer", icon: "arrow.uturn.backward", tone: .green) {
                        pendingRestore = record
                    }
                    .disabled(gestalt.changeCount > 0 || !gestalt.hasDocument || gestalt.isBusy
                              || (gestalt.sourceIsDevice && record.source != .device))
                    MiniButton(title: "Ouvrir en local", icon: "doc") {
                        Task { await gestalt.openBackup(record) }
                    }
                    .disabled(gestalt.changeCount > 0 || gestalt.isBusy)
                    MiniButton(title: "Exporter", icon: "square.and.arrow.up", tone: .cyan) {
                        Task {
                            if let item = await gestalt.exportBackup(record) { exportItem = item }
                        }
                    }
                }
                HStack(spacing: 8) {
                    MiniButton(title: "Supprimer", icon: "trash", tone: .red) {
                        pendingDelete = record
                    }
                    Spacer(minLength: 0)
                }
                if record.source == .device && record.sha256 != nil {
                    Hairline()
                    Text("Identité matérielle : restaure uniquement le type de produit, la carte, le CPU et le numéro de modèle d'origine de cette sauvegarde.")
                        .font(.system(size: 11))
                        .foregroundStyle(KixouTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    MiniButton(title: "Restaurer l'identité matérielle", icon: "cpu", tone: .orange) {
                        pendingHardware = record
                    }
                    .disabled(gestalt.changeCount > 0 || !gestalt.sourceIsDevice || gestalt.isBusy)
                }
            }
        }
    }
}
