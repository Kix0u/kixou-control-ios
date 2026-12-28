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
        case "Initial backup": return T("Sauvegarde initiale")
        case "Manual backup": return T("Sauvegarde manuelle")
        case "Before applying": return T("Avant application")
        case "Before restoring": return T("Avant restauration")
        case "Before editing": return T("Avant édition")
        case "Verified import": return T("Import vérifié")
        case "Original values snapshot": return T("Instantané des valeurs d'origine")
        default: return reason
        }
    }

    var body: some View {
        List {
            topSection
            if gestalt.isLocalDocument { localHardwareSection }
            if gestalt.backups.isEmpty {
                Section {
                    EmptyStateRow(text: T("Aucune sauvegarde pour le moment."))
                }
            } else {
                ForEach(gestalt.backups) { record in
                    backupSection(record)
                }
            }
        }
        .navigationTitle(T("Sauvegardes"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $exportItem) { item in
            ShareSheet(items: [item.url])
                .presentationDetents([.medium, .large])
        }
        .kitAlert("MobileGestalt", message: $gestalt.message)
        .alert(T("Restaurer cette sauvegarde ?"), isPresented: Binding(
            get: { pendingRestore != nil }, set: { if !$0 { pendingRestore = nil } }
        )) {
            Button(T("Annuler"), role: .cancel) { pendingRestore = nil }
            Button(T("Restaurer"), role: .destructive) {
                if let record = pendingRestore { Task { await gestalt.restore(record) } }
                pendingRestore = nil
            }
        } message: {
            Text(T("L'état actuel de l'appareil est sauvegardé d'abord, puis le plist est écrit et relu pour vérification. La disposition du cache doit correspondre."))
        }
        .alert(T("Supprimer cette sauvegarde ?"), isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
        )) {
            Button(T("Annuler"), role: .cancel) { pendingDelete = nil }
            Button(T("Supprimer"), role: .destructive) {
                if let record = pendingDelete { Task { await gestalt.deleteBackup(record) } }
                pendingDelete = nil
            }
        } message: {
            Text(T("La sauvegarde locale est supprimée définitivement. Aucun fichier de l'appareil n'est modifié."))
        }
        .alert(T("Restaurer l'identité matérielle ?"), isPresented: Binding(
            get: { pendingHardware != nil }, set: { if !$0 { pendingHardware = nil } }
        )) {
            Button(T("Annuler"), role: .cancel) { pendingHardware = nil }
            Button(T("Restaurer"), role: .destructive) {
                if let record = pendingHardware { Task { await gestalt.restoreHardwareIdentity(from: record) } }
                pendingHardware = nil
            }
        } message: {
            Text(T("Seuls le type de produit, la carte, le CPU et le numéro de modèle d'origine de cette sauvegarde sont restaurés. Les réglages IA et région sont conservés. Redémarrez puis testez Face ID et la dictée."))
        }
        .alert(T("Restaurer l'identité matérielle depuis ce plist local ?"), isPresented: $showLocalHardwareConfirm) {
            Button(T("Annuler"), role: .cancel) {}
            Button(T("Restaurer"), role: .destructive) {
                Task { await gestalt.restoreHardwareIdentityFromLocal() }
            }
        } message: {
            Text(T("Le plist local doit contenir l'identité matérielle réelle de cet appareil (type de produit, carte, CPU, numéro de modèle). Seuls ces quatre champs sont réécrits ; IA, Siri et région sont conservés. Redémarrez ensuite."))
        }
    }

    private var topSection: some View {
        Section {
            Text(T("Chaque écriture crée une sauvegarde complète vérifiée dans Application Support/KixouTweaks/Backups. Les valeurs d'origine des champs modifiés sont aussi conservées séparément pour les restaurations."))
                .font(.footnote)
                .foregroundStyle(KixouTheme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Task { await gestalt.backup() }
            } label: {
                Label(T("Créer une sauvegarde"), systemImage: "plus.circle")
            }
            .disabled(!gestalt.hasDocument || gestalt.isBusy)
            Button {
                Task { await gestalt.reloadBackups() }
            } label: {
                Label(T("Rafraîchir"), systemImage: "arrow.clockwise")
            }
            if gestalt.changeCount > 0 {
                KITNotice(text: T("Des modifications sont en attente. Appliquez-les ou annulez-les avant de restaurer."), tone: .orange)
            }
            if !gestalt.hasDocument {
                KITNotice(text: T("Lisez d'abord le MobileGestalt de l'appareil dans Préréglages pour restaurer une sauvegarde sur l'appareil."), tone: .yellow, icon: "info.circle.fill")
            }
        } header: {
            HStack(spacing: 6) {
                Text(T("Sauvegardes MobileGestalt"))
                Text("\(gestalt.backups.count)")
                    .foregroundStyle(KixouTheme.secondary)
            }
        }
    }

    private var localHardwareSection: some View {
        Section {
            Button {
                showLocalHardwareConfirm = true
            } label: {
                Label(T("Restaurer l'identité matérielle"), systemImage: "arrow.uturn.backward")
            }
            .disabled(gestalt.changeCount > 0 || gestalt.isBusy || !gestalt.deviceAccessible)
        } header: {
            Text(T("Identité matérielle (plist local)"))
        }
    }

    private func backupSection(_ record: BackupRecord) -> some View {
        Section {
            KITInfoRow(label: "Date", value: KITFormat.date(record.date))
            KITInfoRow(label: T("Taille"), value: KITFormat.bytes(record.byteCount))
            KITInfoRow(label: T("Intégrité"), value: record.sha256 != nil ? T("SHA-256 vérifiée") : T("ancienne sauvegarde"))
            Text(record.filename)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(KixouTheme.secondary)
                .textSelection(.enabled)
            Button {
                pendingRestore = record
            } label: {
                Label(T("Restaurer"), systemImage: "arrow.uturn.backward")
            }
            .disabled(gestalt.changeCount > 0 || !gestalt.hasDocument || gestalt.isBusy
                      || (gestalt.sourceIsDevice && record.source != .device))
            Button {
                Task { await gestalt.openBackup(record) }
            } label: {
                Label(T("Ouvrir en local"), systemImage: "doc")
            }
            .disabled(gestalt.changeCount > 0 || gestalt.isBusy)
            Button {
                Task {
                    if let item = await gestalt.exportBackup(record) { exportItem = item }
                }
            } label: {
                Label(T("Exporter"), systemImage: "square.and.arrow.up")
            }
            Button(role: .destructive) {
                pendingDelete = record
            } label: {
                Label(T("Supprimer"), systemImage: "trash")
            }
            if record.source == .device && record.sha256 != nil {
                Divider()
                Text(T("Identité matérielle d'origine (4 champs)."))
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    pendingHardware = record
                } label: {
                    Label(T("Restaurer l'identité matérielle"), systemImage: "cpu")
                }
                .disabled(gestalt.changeCount > 0 || !gestalt.sourceIsDevice || gestalt.isBusy)
            }
        } header: {
            HStack(spacing: 6) {
                Text(reasonLabel(record.reason))
                Spacer(minLength: 4)
                TechBadge(text: record.source == .device ? T("APPAREIL") : "LOCAL",
                          tone: record.source == .device ? .green : .yellow)
            }
        }
    }
}
