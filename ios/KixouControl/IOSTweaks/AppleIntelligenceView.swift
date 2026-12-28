import SwiftUI

/// Locate the Apple Intelligence model packages (UAF.FM.*) and try to remove
/// them: MobileAsset purgeSync, direct file deletion, then UAF reset.
struct AppleIntelligenceView: View {
    @EnvironmentObject private var store: AppleIntelligenceStore
    @State private var pendingDelete: AppleIntelligenceType?
    @State private var didRequest = false

    var body: some View {
        List {
            introSection
            ForEach(store.scans) { scan in
                typeSection(scan)
            }
            fallbackSection
        }
        .navigationTitle("Apple Intelligence")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await store.refresh(deep: true)
        }
        .task {
            guard !didRequest else { return }
            didRequest = true
            await store.refresh(deep: false)
        }
        .alert(T("Supprimer ce paquet ?"), isPresented: Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        )) {
            Button(T("Annuler"), role: .cancel) { pendingDelete = nil }
            Button(T("Supprimer"), role: .destructive) {
                if let type = pendingDelete {
                    Task { await store.delete(type) }
                }
                pendingDelete = nil
            }
        } message: {
            Text(removalWarning)
        }
        .kitAlert("Apple Intelligence", message: $store.message)
    }

    private var removalWarning: String {
        guard let type = pendingDelete else { return "" }
        return T("« %@ » (%@) : les assets téléchargés seront purgés. Apple pourra les retélécharger plus tard. Action irréversible.", String(describing: type.title), String(describing: type.id))
    }

    // MARK: - Intro

    private var introSection: some View {
        Section {
            KITNotice(text: T("L'app interroge MobileAsset pour les trois familles UAF_FM (modèles génératifs, réglages, modèles visuels), liste les fichiers par accès direct puis par pathleak, et ne supprime que les assets téléchargés dans AssetsV2. Les exemplaires préinstallés restent en lecture seule sur le volume système."),
                      tone: .cyan, icon: "sparkles")
            if let last = store.lastUpdate {
                KITInfoRow(label: T("Dernière recherche"), value: KITFormat.shortDate(last))
            }
            Button {
                Task { await store.refresh(deep: true) }
            } label: {
                Label(store.isBusy ? T("Recherche en cours…") : T("Localiser sur le disque (pathleak)"), systemImage: "magnifyingglass")
            }
            .disabled(store.isBusy)
            Button {
                Task { await store.refresh(deep: false) }
            } label: {
                Label(T("Rafraîchir l'état MobileAsset"), systemImage: "arrow.clockwise")
            }
            .disabled(store.isBusy)
            if store.isBusy {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(T("Lecture des assets…"))
                        .font(.subheadline)
                        .foregroundStyle(KixouTheme.secondary)
                }
            }
            Text(T("Emplacements connus"))
                .font(.footnote.weight(.medium))
                .foregroundStyle(KixouTheme.secondary)
            Text(AppleIntelligenceCatalog.assetsV2Root)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(KixouTheme.secondary)
                .textSelection(.enabled)
            ForEach(AppleIntelligenceCatalog.preinstalledRoots, id: \.self) { root in
                Text(root)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(KixouTheme.secondary)
                    .textSelection(.enabled)
            }
        } header: {
            Text(T("Paquet Apple Intelligence"))
        } footer: {
            Text(T("La recherche disque utilise l'intensité pathleak réglée dans Tweaks › Conteneurs. Si l'accès direct est refusé, elle peut prendre quelques secondes."))
        }
    }

    // MARK: - Un type d'asset

    @ViewBuilder
    private func typeSection(_ scan: AppleIntelligenceScan) -> some View {
        let mark = badge(for: scan)
        Section {
            KITInfoRow(label: T("Type d'asset"), value: scan.type.id)
            VStack(alignment: .leading, spacing: 2) {
                Text(T("Dossier"))
                    .font(.subheadline)
                    .foregroundStyle(KixouTheme.secondary)
                Text(AppleIntelligenceCatalog.assetsFolder(for: scan.type))
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(KixouTheme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .frame(minHeight: 28)
            KITInfoRow(label: T("État"), value: statusLabel(scan))
            if scan.queryOK {
                KITInfoRow(label: "MobileAsset", value: scan.assets.isEmpty ? T("Aucun asset") : "\(scan.assets.count) asset(s)")
                if scan.totalBytes > 0 {
                    KITInfoRow(label: T("Taille catalogue"), value: KITFormat.bytes(scan.totalBytes))
                }
                ForEach(scan.assets.prefix(6)) { asset in
                    assetRow(asset)
                }
                if scan.assets.count > 6 {
                    Text(T("… et %@ autre(s) dans le catalogue.", String(describing: scan.assets.count - 6)))
                        .font(.caption)
                        .foregroundStyle(KixouTheme.secondary)
                }
            } else if let error = scan.queryError {
                KITNotice(text: "MobileAsset : \(error)", tone: .orange)
            }
            if !scan.locatedPaths.isEmpty {
                KITInfoRow(label: T("Fichiers localisés"), value: "\(scan.locatedPaths.count)")
                ForEach(scan.locatedPaths.prefix(6), id: \.self) { path in
                    Text(URL(fileURLWithPath: path).lastPathComponent)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(KixouTheme.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
                if scan.locatedPaths.count > 6 {
                    Text(T("… et %@ autre(s).", String(describing: scan.locatedPaths.count - 6)))
                        .font(.caption)
                        .foregroundStyle(KixouTheme.secondary)
                }
            } else if scan.deepScanned {
                Text(T("Aucun fichier .asset listé dans purpose_auto (dossier vide ou inode hors portée pathleak)."))
                    .font(.caption)
                    .foregroundStyle(KixouTheme.secondary)
            }
            Button(role: .destructive) {
                KixouHaptics.warning()
                pendingDelete = scan.type
            } label: {
                Label(T("Supprimer « %@ »", String(describing: scan.type.title)), systemImage: "trash")
            }
            .disabled(store.isBusy)
        } header: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(scan.type.title)
                Spacer(minLength: 4)
                TechBadge(text: mark.text, tone: mark.tone)
            }
        } footer: {
            Text(scan.type.detail)
        }
    }

    // MARK: - Repli

    private var fallbackSection: some View {
        Section {
            KITNotice(text: T("Sans accès, changez la langue de Siri pour une variante non alignée avec la langue de l'iPhone : Réglages › Apple Intelligence et Siri › Langue, choisissez par exemple English (India) ou Français (Canada), attendez quelques secondes, puis redémarrez l'iPhone. iOS purge alors les modèles ; la ligne « Apple Intelligence » du stockage descend sans atteindre zéro (les composants préinstallés restent)."),
                      tone: .yellow, icon: "info.circle.fill")
            Text(T("L'accès varie avec iOS : worse_query fonctionne sur iOS 26 et jusqu'à iOS 27.2.x, ainsi que sur 27.3 bêta 1 (24C5037i) ; MobileAsset et le service UAF peuvent refuser une app non signée Apple. Le rapport affiché après chaque essai donne les codes exacts."))
                .font(.footnote)
                .foregroundStyle(KixouTheme.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } header: {
            Text(T("Repli sans accès"))
        }
    }

    // MARK: - Helpers

    private func badge(for scan: AppleIntelligenceScan) -> (text: String, tone: KixouTone) {
        if !scan.locatedPaths.isEmpty { return (T("LOCALISÉ"), .green) }
        if scan.folderLocated { return (T("DOSSIER"), .cyan) }
        if scan.queryOK && !scan.assets.isEmpty { return ("CATALOGUE", .orange) }
        if scan.queryOK { return (T("VIDE"), .neutral) }
        if scan.queryError != nil { return (T("REFUSÉ"), .red) }
        return (T("INCONNU"), .neutral)
    }

    private func statusLabel(_ scan: AppleIntelligenceScan) -> String {
        if !scan.locatedPaths.isEmpty {
            return T("%@ asset(s) localisé(s) sur le disque", String(describing: scan.locatedPaths.count))
        }
        if scan.accessible {
            return T("Dossier accessible, aucun fichier .asset listé")
        }
        if scan.folderLocated {
            return scan.deepScanned ? T("Dossier présent, contenu non lisible") : T("Dossier présent (recherche disque pour lister)")
        }
        if scan.queryOK {
            return scan.assets.isEmpty ? T("Aucun asset au catalogue MobileAsset") : T("Catalogue MobileAsset lisible")
        }
        return T("Non localisé (accès refusé)")
    }

    private func assetRow(_ asset: AppleIntelligenceAsset) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(asset.id)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(KixouTheme.text)
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Text(assetSubtitle(asset))
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(KixouTheme.secondary)
        }
        .frame(minHeight: 28)
    }

    private func assetSubtitle(_ asset: AppleIntelligenceAsset) -> String {
        var parts = [T("état %@", String(describing: asset.state))]
        if let size = asset.size {
            parts.append(KITFormat.bytes(size))
        } else if let download = asset.downloadSize {
            parts.append(KITFormat.bytes(download) + T(" à télécharger"))
        }
        return parts.joined(separator: " · ")
    }
}
