import SwiftUI
import UniformTypeIdentifiers

/// WorkSlop tab — every WorkSlop Mobile feature, rebuilt in the Kixou
/// console style (graphite, one amber accent, French labels):
/// on-device iOS tweaks, custom icons, PosterBoard files, AirFlit, the
/// pairing + VPN gate and the apply engine.
enum WorkSlopRoute: Hashable {
    case apply
    case group(String)
    case posterBoard
    case icons
    case airFlit
    case guide
    case about
}

struct WorkSlopHomeView: View {
    @EnvironmentObject private var selection: SelectionStore
    @EnvironmentObject private var status: StatusStore
    @EnvironmentObject private var iconStage: IconStage

    @State private var path: [WorkSlopRoute] = []
    @State private var importingPairing = false
    @State private var pairingNote: String?
    @State private var showTunnelInfo = false
    @State private var didAppear = false

    private var hasStagedIcons: Bool {
        iconStage.entries.contains { !$0.bundleID.isEmpty }
    }

    private var stagedTweaks: [Feature] {
        FeatureCatalog.all.filter { selection.staged.contains($0.id) }
    }

    private var stagedCount: Int {
        selection.staged.count + (hasStagedIcons ? 1 : 0)
    }

    private var canApply: Bool {
        status.unlocked && stagedCount > 0
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: KixouSpace.section) {
                    ConsoleHeader(eyebrow: "Kixou · iPhone",
                                  title: "WorkSlop",
                                  subtitle: "Tweaks iOS, icônes, PosterBoard et AirFlit",
                                  trailing: AnyView(StatusPill(text: status.unlocked ? "PRÊT" : "VERROUILLÉ",
                                                               active: status.unlocked)))
                    deviceCard
                    applyCard
                    tweaksCard
                    helpCard
                }
                .padding(.horizontal, KixouTheme.gutter)
                .padding(.top, KixouSpace.xs)
                .padding(.bottom, KixouSpace.xxl)
            }
            .scrollIndicators(.hidden)
            .background(KixouBackground())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: WorkSlopRoute.self) { route in
                switch route {
                case .apply:
                    WorkSlopApplyView()
                case .group(let id):
                    WorkSlopTweaksView(group: WorkSlopCatalog.group(id))
                case .posterBoard:
                    WorkSlopPosterBoardView()
                case .icons:
                    WorkSlopIconsView()
                case .airFlit:
                    WorkSlopAirFlitView()
                case .guide:
                    WorkSlopSetupGuideView()
                case .about:
                    WorkSlopAboutView()
                }
            }
        }
        .fileImporter(isPresented: $importingPairing,
                      allowedContentTypes: [.propertyList]) { result in
            switch result {
            case .success(let url):
                flashNote(importPairing(from: url))
            case .failure:
                flashNote("Import annulé.")
            }
        }
        .sheet(isPresented: $showTunnelInfo) {
            WorkSlopTunnelInfoView()
        }
        .onAppear {
            guard !didAppear else {
                status.pairingChanged()
                return
            }
            didAppear = true
            status.pairingChanged()
            status.refresh()
        }
        .onChange(of: pairingNote) { _, newValue in
            guard let current = newValue else { return }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                if pairingNote == current {
                    pairingNote = nil
                }
            }
        }
    }

    // MARK: - Device gate

    private var deviceCard: some View {
        KixouCard(title: "Appareil",
                  icon: "iphone",
                  badge: status.vpnDetected ? "TUNNEL ACTIF" : "TUNNEL ABSENT",
                  badgeTone: status.vpnDetected ? .green : .neutral) {
            VStack(alignment: .leading, spacing: KixouSpace.m) {
                HStack(spacing: KixouSpace.s) {
                    StatusDot(active: status.pairingImported)
                    Text("Fichier d'appairage")
                        .font(.system(size: 14))
                        .foregroundStyle(KixouTheme.text)
                    Spacer(minLength: 8)
                    Text(status.pairingImported ? "Importé" : "Absent")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(status.pairingImported ? KixouTheme.green : KixouTheme.muted)
                }
                HStack(spacing: KixouSpace.s) {
                    StatusDot(active: status.vpnDetected)
                    Text("Tunnel VPN")
                        .font(.system(size: 14))
                        .foregroundStyle(KixouTheme.text)
                    Spacer(minLength: 8)
                    Text(status.vpnDetected ? "Détecté" : "Absent")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(status.vpnDetected ? KixouTheme.green : KixouTheme.muted)
                }

                WorkSlopDivider()

                MetricRow(label: "Modèle", value: DeviceStatus.modelOrDash, monospaced: true)
                MetricRow(label: "iOS", value: DeviceInfoEx.versionWithBuild, monospaced: true)

                if !status.unlocked {
                    Text(WorkSlopText.lockedGate)
                        .font(KixouType.note)
                        .foregroundStyle(KixouTheme.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let pairingNote {
                    Text(pairingNote)
                        .font(KixouType.note)
                        .foregroundStyle(KixouTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: KixouSpace.s) {
                    MiniButton(title: status.pairingImported ? "Réimporter" : "Importer",
                               icon: "key.fill",
                               tone: .cyan) {
                        KixouHaptics.tap()
                        importingPairing = true
                    }
                    if status.pairingImported {
                        MiniButton(title: "Supprimer", icon: "trash", tone: .red) {
                            deletePairing()
                        }
                    }
                    Spacer(minLength: 0)
                    MiniButton(title: status.probing ? "Vérification…" : "Rafraîchir",
                               icon: "arrow.clockwise",
                               tone: .neutral) {
                        KixouHaptics.tap()
                        status.refresh()
                    }
                }

                HStack(spacing: KixouSpace.s) {
                    MiniButton(title: "Tunnel VPN ?", icon: "info.circle", tone: .neutral) {
                        showTunnelInfo = true
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    // MARK: - Apply

    private var applyCard: some View {
        KixouCard(title: "Appliquer",
                  icon: "play.circle",
                  badge: stagedCount > 0 ? "\(stagedCount) PRÉPARÉ(S)" : nil,
                  badgeTone: .cyan) {
            VStack(alignment: .leading, spacing: KixouSpace.m) {
                if selection.staged.isEmpty && !hasStagedIcons {
                    Text("Choisis des tweaks dans les catégories ci-dessous. Rien n'est envoyé avant « Appliquer ».")
                        .font(.system(size: 13))
                        .foregroundStyle(KixouTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    if !stagedTweaks.isEmpty {
                        VStack(alignment: .leading, spacing: KixouSpace.xs) {
                            ForEach(stagedTweaks) { feature in
                                HStack(spacing: KixouSpace.s) {
                                    Circle()
                                        .fill(KixouTheme.accent)
                                        .frame(width: 5, height: 5)
                                    Text(feature.title)
                                        .font(.system(size: 13))
                                        .foregroundStyle(KixouTheme.text)
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    Button {
                                        selection.set(feature.id, false)
                                        KixouHaptics.tap()
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(KixouTheme.muted)
                                            .frame(width: 26, height: 26)
                                    }
                                    .buttonStyle(KixouPressStyle())
                                }
                            }
                        }
                    }
                    if hasStagedIcons {
                        HStack(spacing: KixouSpace.s) {
                            Circle()
                                .fill(KixouTheme.accent)
                                .frame(width: 5, height: 5)
                            Text("Icônes personnalisées (\(iconStage.entries.count))")
                                .font(.system(size: 13))
                                .foregroundStyle(KixouTheme.text)
                            Spacer(minLength: 4)
                            Button {
                                clearIcons()
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(KixouTheme.muted)
                                    .frame(width: 26, height: 26)
                            }
                            .buttonStyle(KixouPressStyle())
                        }
                    }
                    HStack(spacing: KixouSpace.s) {
                        MiniButton(title: "Tout désélectionner", icon: "xmark.circle", tone: .neutral) {
                            selection.clear()
                            clearIcons()
                            KixouHaptics.warning()
                        }
                        Spacer(minLength: 0)
                    }
                }

                ActionButton(title: applyTitle, icon: "play.fill", tone: .cyan) {
                    KixouHaptics.tap()
                    path.append(.apply)
                }
                .disabled(!canApply)
                .opacity(canApply ? 1 : 0.5)

                Text(applyHint)
                    .font(KixouType.note)
                    .foregroundStyle(KixouTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var applyTitle: String {
        if stagedCount == 0 { return "Appliquer (prépare d'abord des tweaks)" }
        if !status.pairingImported { return "Appliquer (importe le pairing d'abord)" }
        if !status.vpnDetected { return "Appliquer (tunnel VPN absent)" }
        return "Appliquer (\(stagedCount))"
    }

    private var applyHint: String {
        if !status.unlocked { return "Importe le fichier d'appairage et démarre le tunnel VPN pour déverrouiller l'application." }
        if stagedCount == 0 { return "Les tweaks préparés restent sur l'iPhone jusqu'à l'application." }
        if DeviceInfo.iosVersion.major >= 27 {
            return "iOS 27 : sauvegarde complète → payload → modification → restauration, puis redémarrage."
        }
        return "iOS 26 et moins : restauration partielle (sparse), sans effacement."
    }

    // MARK: - Tweaks menu

    private var tweaksCard: some View {
        KixouCard(title: "Tweaks iPhone", icon: "wand.and.stars") {
            VStack(spacing: 0) {
                ForEach(Array(WorkSlopCatalog.groups.enumerated()), id: \.element.id) { index, group in
                    if index > 0 { WorkSlopDivider() }
                    Button {
                        KixouHaptics.tap()
                        open(group)
                    } label: {
                        KixouLinkRow(title: group.title,
                                     subtitle: group.blurb,
                                     icon: group.icon,
                                     badge: badgeText(group))
                    }
                    .buttonStyle(KixouPressStyle())
                }
            }
        }
    }

    private func badgeText(_ group: WorkSlopGroup) -> String? {
        let count = WorkSlopCatalog.count(for: group, stagedIcons: iconStage.entries.count)
        return count > 0 ? "\(count)" : nil
    }

    private func open(_ group: WorkSlopGroup) {
        switch group.id {
        case "custom-icons":
            path.append(.icons)
        case "airflit":
            path.append(.airFlit)
        default:
            path.append(.group(group.id))
        }
    }

    // MARK: - Help

    private var helpCard: some View {
        KixouCard(title: "Aide", icon: "book") {
            VStack(spacing: 0) {
                Button {
                    KixouHaptics.tap()
                    path.append(.guide)
                } label: {
                    KixouLinkRow(title: "Guide de configuration",
                                 subtitle: "Tunnel VPN (LocalDevVPN) + fichier d'appairage",
                                 icon: "book.fill")
                }
                .buttonStyle(KixouPressStyle())
                WorkSlopDivider()
                Button {
                    KixouHaptics.tap()
                    path.append(.about)
                } label: {
                    KixouLinkRow(title: "À propos et risques",
                                 subtitle: "Méthode iOS 26 / iOS 27, crédits et licence",
                                 icon: "info.circle")
                }
                .buttonStyle(KixouPressStyle())
            }
        }
    }

    // MARK: - Pairing actions

    private func clearIcons() {
        guard !iconStage.entries.isEmpty else { return }
        iconStage.remove(at: IndexSet(integersIn: 0..<iconStage.entries.count))
    }

    private func deletePairing() {
        do {
            try FileManager.default.removeItem(at: PairingStore.fileURL)
            status.pairingChanged()
            KixouHaptics.warning()
            flashNote("Fichier d'appairage supprimé du conteneur de l'app.")
        } catch {
            flashNote("Impossible de supprimer le fichier d'appairage : \(error.localizedDescription)")
        }
    }

    private func flashNote(_ note: String) {
        pairingNote = note
    }

    private func importPairing(from url: URL) -> String {
        guard url.pathExtension.lowercased() == "plist" else {
            KixouHaptics.error()
            return "Seul un fichier d'appairage .plist est accepté — rien n'a été enregistré."
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            KixouHaptics.error()
            return "Le fichier n'a pas pu être lu — rien n'a été enregistré."
        }
        guard let format = PairingStore.format(of: data) else {
            KixouHaptics.error()
            return WorkSlopText.pairingDiagnosis(data)
        }
        do {
            try PairingStore.save(data)
            status.pairingChanged()
            KixouHaptics.success()
            switch format {
            case .legacy:
                return "Fichier d'appairage enregistré (format lockdown classique)."
            case .remotePairing:
                return "Fichier d'appairage enregistré (format RemotePairing iOS 17+)."
            }
        } catch {
            KixouHaptics.error()
            return "Impossible d'enregistrer le fichier d'appairage : \(error.localizedDescription)"
        }
    }
}
