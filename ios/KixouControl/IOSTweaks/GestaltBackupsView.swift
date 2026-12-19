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

    var body: some View {
        List {
            topSection
            if gestalt.isLocalDocument { localHardwareSection }
            if gestalt.backups.isEmpty {
                Section {
                    EmptyStateRow(text: "Aucune sauvegarde. Une sauvegarde est créée automatiquement avant chaque écriture.")
                }
            } else {
                ForEach(gestalt.backups) { record in
                    backupSection(record)
                }
            }
        }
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

    private var topSection: some View {
        Section {
            Text("Chaque écriture crée une sauvegarde complète vérifiée (Before applying / Before restoring) dans Application Support/KixouTweaks/Backups. Les valeurs d'origine des champs modifiés sont aussi conservées séparément pour les restaurations.")
                .font(.footnote)
                .foregroundStyle(KixouTheme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Task { await gestalt.backup() }
            } label: {
                Label("Créer une sauvegarde", systemImage: "plus.circle")
            }
            .disabled(!gestalt.hasDocument || gestalt.isBusy)
            Button {
                Task { await gestalt.reloadBackups() }
            } label: {
                Label("Rafraîchir", systemImage: "arrow.clockwise")
            }
            if gestalt.changeCount > 0 {
                KITNotice(text: "Des modifications sont en attente. Applique-les ou annule-les avant de restaurer.", tone: .orange)
            }
            if !gestalt.hasDocument {
                KITNotice(text: "Lis d'abord le MobileGestalt de l'appareil dans Préréglages pour restaurer une sauvegarde sur l'appareil.", tone: .yellow, icon: "info.circle.fill")
            }
        } header: {
            HStack(spacing: 6) {
                Text("Sauvegardes MobileGestalt")
                Text("\(gestalt.backups.count)")
                    .foregroundStyle(KixouTheme.secondary)
            }
        }
    }

    private var localHardwareSection: some View {
        Section {
            Text("Ce plist local peut servir de sauvegarde d'identité matérielle d'origine s'il correspond au matériel réel de cet appareil.")
                .font(.footnote)
                .foregroundStyle(KixouTheme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                showLocalHardwareConfirm = true
            } label: {
                Label("Restaurer l'identité matérielle", systemImage: "arrow.uturn.backward")
            }
            .disabled(gestalt.changeCount > 0 || gestalt.isBusy || !gestalt.deviceAccessible)
        } header: {
            Text("Identité matérielle (plist local)")
        }
    }

    private func backupSection(_ record: BackupRecord) -> some View {
        Section {
            KITInfoRow(label: "Date", value: KITFormat.date(record.date))
            KITInfoRow(label: "Taille", value: KITFormat.bytes(record.byteCount))
            KITInfoRow(label: "Intégrité", value: record.sha256 != nil ? "SHA-256 vérifiée" : "ancienne sauvegarde")
            Text(record.filename)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(KixouTheme.secondary)
                .textSelection(.enabled)
            Button {
                pendingRestore = record
            } label: {
                Label("Restaurer", systemImage: "arrow.uturn.backward")
            }
            .disabled(gestalt.changeCount > 0 || !gestalt.hasDocument || gestalt.isBusy
                      || (gestalt.sourceIsDevice && record.source != .device))
            Button {
                Task { await gestalt.openBackup(record) }
            } label: {
                Label("Ouvrir en local", systemImage: "doc")
            }
            .disabled(gestalt.changeCount > 0 || gestalt.isBusy)
            Button {
                Task {
                    if let item = await gestalt.exportBackup(record) { exportItem = item }
                }
            } label: {
                Label("Exporter", systemImage: "square.and.arrow.up")
            }
            Button(role: .destructive) {
                pendingDelete = record
            } label: {
                Label("Supprimer", systemImage: "trash")
            }
            if record.source == .device && record.sha256 != nil {
                Divider()
                Text("Identité matérielle : restaure uniquement le type de produit, la carte, le CPU et le numéro de modèle d'origine de cette sauvegarde.")
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    pendingHardware = record
                } label: {
                    Label("Restaurer l'identité matérielle", systemImage: "cpu")
                }
                .disabled(gestalt.changeCount > 0 || !gestalt.sourceIsDevice || gestalt.isBusy)
            }
        } header: {
            HStack(spacing: 6) {
                Text(reasonLabel(record.reason))
                Spacer(minLength: 4)
                TechBadge(text: record.source == .device ? "APPAREIL" : "LOCAL",
                          tone: record.source == .device ? .green : .yellow)
            }
        }
    }
}
