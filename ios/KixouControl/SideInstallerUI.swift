import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Shared pieces

struct SideShareItem: Identifiable {
    let urls: [URL]
    var id: String { urls.map(\.absoluteString).joined(separator: "|") }
}

/// Message en ligne dans une section : erreur, succès ou information.
struct SideMessageCard: View {
    let text: String
    var systemImage: String = "exclamationmark.triangle.fill"
    var tint: Color = KixouTheme.orange

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(KixouTheme.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

/// Icône d'une étape d'installation (checklist).
struct SideStepIcon: View {
    let state: StepState

    var body: some View {
        Group {
            switch state {
            case .pending: Image(systemName: "circle").foregroundStyle(.tertiary)
            case .active:  ProgressView().controlSize(.small)
            case .waiting: Image(systemName: "hand.raised.fill").foregroundStyle(KixouTheme.orange)
            case .done:    Image(systemName: "checkmark.circle.fill").foregroundStyle(KixouTheme.green)
            case .failed:  Image(systemName: "xmark.circle.fill").foregroundStyle(KixouTheme.red)
            }
        }
        .frame(width: 22, height: 22)
    }
}

// MARK: - Hub

@MainActor
struct SideInstallerHomeView: View {
    @State private var engine = Engine.shared
    @ObservedObject private var accounts = AccountStore.shared

    var body: some View {
        List {
            Section {
                NavigationLink { SideInstallerInstallView() } label: {
                    KixouLinkRow(title: T("Installer une app"),
                                 subtitle: installSubtitle,
                                 icon: "square.and.arrow.down", tone: .cyan)
                }
                NavigationLink { SideInstallerAppsView() } label: {
                    KixouLinkRow(title: T("Mes apps"),
                                 subtitle: T("Expiration et actualisation"),
                                 icon: "square.grid.2x2", tone: .purple)
                }
            } header: {
                Text("Installation")
            }

            Section {
                NavigationLink { SideInstallerAccountView() } label: {
                    KixouLinkRow(title: T("Compte Apple"),
                                 subtitle: accounts.active?.normalized ?? T("Aucun compte enregistré"),
                                 icon: "person.crop.circle", tone: .cyan)
                }
                NavigationLink { SideInstallerPairingView() } label: {
                    KixouLinkRow(title: "Pairage",
                                 subtitle: engine.hasPairingFile ? engine.pairingStatus : T("Aucun fichier de pairage"),
                                 icon: "lock.doc", tone: .orange)
                }
            } header: {
                Text(T("Compte et appareil"))
            }

            Section {
                statusRow("Tunnel", engine.vpnConnected, on: T("Connecté"), off: T("Hors ligne"))
                statusRow("Wi-Fi", engine.wifiConnected, on: T("Connecté"), off: T("Déconnecté"))
                if let summary = engine.deviceSummary {
                    LabeledContent(T("Appareil"), value: summary)
                }
                Button {
                    engine.refreshNetworkStatus()
                    engine.checkVPNAndWifi()
                } label: {
                    Label(T("Actualiser l'état"), systemImage: "arrow.clockwise")
                }
            } header: {
                Text(T("Connexion à l'iPhone"))
            } footer: {
                Text(T("Control Center communique avec l'iPhone par le tunnel local. L'état se met à jour automatiquement."))
            }

            Section(T("Outils")) {
                NavigationLink { SideInstallerCertsView() } label: {
                    KixouLinkRow(title: "Certificats",
                                 subtitle: T("Certificats de développement, révocation et export"),
                                 icon: "checkmark.seal", tone: .green)
                }
                NavigationLink { SideInstallerJITView() } label: {
                    KixouLinkRow(title: "JIT",
                                 subtitle: T("Activer le JIT pour une app installée"),
                                 icon: "bolt.fill", tone: .yellow)
                }
                NavigationLink { SideInstallerLocationView() } label: {
                    KixouLinkRow(title: "Localisation",
                                 subtitle: T("Position simulée, lieux, itinéraires et trajets"),
                                 icon: "location.fill", tone: .green)
                }
                NavigationLink { SideInstallerEntitlementsView() } label: {
                    KixouLinkRow(title: "Droits",
                                 subtitle: T("Capacités des App ID (entitlements)"),
                                 icon: "checklist", tone: .purple)
                }
                NavigationLink { SideInstallerSourcesView() } label: {
                    KixouLinkRow(title: "Sources",
                                 subtitle: T("Ajouter des catalogues AltStore et installer leurs apps"),
                                 icon: "tray.and.arrow.down", tone: .cyan)
                }
                NavigationLink { SideInstallerSideBySideView() } label: {
                    KixouLinkRow(title: "Side by Side",
                                 subtitle: T("Installer sur un autre iPhone du réseau"),
                                 icon: "arrow.left.arrow.right", tone: .purple)
                }
            }

            Section(T("Réglages")) {
                NavigationLink { SideInstallerSettingsView() } label: {
                    KixouLinkRow(title: T("Réglages et journal"),
                                 subtitle: T("Signature, connexion iPhone, serveur Anisette, IPA, journal, mise à jour"),
                                 icon: "gearshape", tone: .neutral)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Control Center")
        .navigationBarTitleDisplayMode(.large)
        .onAppear {
            engine.refreshNetworkStatus()
            PairingManager.shared.refresh()
        }
    }

    private var installSubtitle: String {
        if engine.isRunning { return T("Installation en cours…") }
        if engine.installSource == .custom { return engine.customIPAName ?? T("IPA personnalisé") }
        return engine.installSource.displayName
    }

    private func statusRow(_ title: String, _ on: Bool, on onText: String, off offText: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            HStack(spacing: 6) {
                Circle()
                    .fill(on ? KixouTheme.green : KixouTheme.red)
                    .frame(width: 7, height: 7)
                Text(on ? onText : offText)
                    .foregroundStyle(KixouTheme.secondary)
            }
        }
    }
}

// MARK: - Install

@MainActor
struct SideInstallerInstallView: View {
    @State private var engine = Engine.shared
    @StateObject private var certManager = CertManager()
    @State private var showIPAImporter = false
    @State private var showPairingImporter = false
    @State private var ipaLink = ""
    @State private var showRevokeChooser = false
    @State private var signingRevision = 0

    private var source: InstallSource { engine.installSource }
    private var channels: [ReleaseChannel] { engine.channels(for: source) }

    /// Relu à chaque rendu : la sélection peut changer dans Réglages › Control Center.
    private var importedCertName: String? {
        _ = signingRevision
        return SigningIdentityStore.shared.selected?.info.certificate.name
    }

    var body: some View {
        Form {
            sourceSection
            pairingFileSection
            actionSection
            progressSection
            pinSection
            guideSection
            popupsSection
            if let error = certManager.lastError {
                Section {
                    SideMessageCard(text: error)
                    Button("OK") { certManager.lastError = nil }
                }
            }
            if let success = certManager.lastSuccess {
                Section {
                    SideMessageCard(text: success, systemImage: "checkmark.circle.fill", tint: KixouTheme.green)
                    Button("OK") { certManager.lastSuccess = nil }
                }
            }
        }
        .navigationTitle(T("Installer"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: engine.installSource) {
            await engine.checkStableRelease(for: engine.installSource)
        }
        .task(id: engine.installSource) {
            await engine.loadReleaseCatalog(for: engine.installSource)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            // Coming back from Settings (or from the background) re-reads the
            // certificate shown above.
            signingRevision += 1
        }
        .onChange(of: engine.certificateToImport) { _, request in
            guard let request else { return }
            engine.certificateToImport = nil
            certManager.importCertificate(request)
        }
        .sheet(item: signInSheetBinding) { item in
            SideSignInSheetHost(kind: item.kind)
        }
        .confirmationDialog(T("Quel certificat révoquer ?"), isPresented: $showRevokeChooser, titleVisibility: .visible) {
            ForEach(certManager.certs) { cert in
                Button(revokeLabel(cert), role: .destructive) {
                    certManager.revoke(cert) {
                        engine.log(T("Nouvel essai d'installation après révocation de %@.", String(describing: cert.displayName)))
                        engine.runOneClick()
                    }
                }
            }
            Button(T("Annuler"), role: .cancel) { }
        } message: {
            Text(T("Toutes les apps déjà signées avec ce certificat cesseront de se lancer, sur tous les appareils. C'est irréversible. L'installation reprend juste après."))
        }
    }

    // MARK: Source

    @ViewBuilder
    private var sourceSection: some View {
        Section {
            Picker(T("Installer"), selection: sourceBinding) {
                ForEach(InstallSource.allCases) { src in
                    Text(src.displayName).tag(src)
                }
            }
            .disabled(engine.isRunning)

            if source == .custom {
                if let name = engine.customIPAName {
                    LabeledContent(T("IPA importé"), value: name)
                }
                Button {
                    showIPAImporter = true
                } label: {
                    Label(engine.isImportingIPA ? T("Import en cours…") : T("Importer un .ipa"), systemImage: "folder")
                }
                .disabled(engine.isRunning || engine.isImportingIPA)
                .fileImporter(isPresented: $showIPAImporter, allowedContentTypes: [.ipa], allowsMultipleSelection: false) { result in
                    if case .success(let urls) = result, let url = urls.first {
                        Task { await engine.importCustomIPA(from: url) }
                    }
                }
                HStack {
                    TextField(T("Lien direct vers un .ipa"), text: $ipaLink)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Button(T("Importer")) {
                        let link = ipaLink
                        ipaLink = ""
                        Task { _ = await engine.importCustomIPA(fromLink: link) }
                    }
                    .disabled(engine.isRunning || engine.isImportingIPA
                              || ipaLink.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if let build = engine.customIPABuild {
                    LabeledContent("Reconnu", value: build.displayName)
                }
            } else {
                if channels.count > 1 {
                    Picker("Canal", selection: channelBinding) {
                        ForEach(channels) { channel in
                            Text(channel.displayName).tag(channel)
                        }
                    }
                    .pickerStyle(.segmented)
                    .disabled(engine.isRunning)
                }
                versionRow
                customizeRow
            }
            if let importedCertName {
                Label(T("Signature avec le certificat importé « %@ »", String(describing: importedCertName)), systemImage: "checkmark.seal")
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
            }
        } header: {
            Text("Source")
        } footer: {
            if source == .custom {
                Text(T("Choisissez un IPA sur l'iPhone ou collez son lien direct. Il sera signé puis installé avec le bouton ci-dessous."))
            } else {
                Text(T("Choisissez l'app et sa version. La signature et l'installation se font avec le bouton ci-dessous."))
            }
        }
    }

    @ViewBuilder
    private var versionRow: some View {
        let catalog = engine.releaseCatalogs[source]
        let latest = catalog?.latest[engine.selectedChannel]
        let others = catalog?.others[engine.selectedChannel] ?? []
        if engine.loadingCatalog == source {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(T("Chargement des versions…")).foregroundStyle(KixouTheme.secondary)
            }
        } else if catalog != nil {
            Picker(String("Version"), selection: versionBinding) {
                Text(latest.map { T("Dernière (%@)", String(describing: $0.title)) } ?? T("Dernière")).tag(ReleaseVersion?.none)
                ForEach(others) { version in
                    Text(version.menuTitle).tag(Optional(version))
                }
            }
            .disabled(engine.isRunning)
        }
    }

    private var customizeRow: some View {
        let changed = engine.hasBuildCustomization(for: source)
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                Task { await engine.customizeSelectedBuild() }
            } label: {
                HStack {
                    Label("Personnaliser \(source.shortName)", systemImage: "slider.horizontal.3")
                    Spacer()
                    if engine.isPreparingBuildCustomize {
                        ProgressView().controlSize(.small)
                    } else if changed {
                        Text(T("Modifié")).font(.footnote).foregroundStyle(KixouTheme.accent)
                    }
                }
            }
            .disabled(engine.isRunning || engine.isPreparingBuildCustomize)
            .sheet(item: customizeBinding, onDismiss: { signingRevision += 1 }) { request in
                CustomizeView(request: request)
                    .environment(engine)
                    .environmentObject(Localizer.shared)
                    .environmentObject(AccountStore.shared)
                    .tint(KixouTheme.accent)
            }
            if let error = engine.buildCustomizeError {
                Text(error).font(.footnote).foregroundStyle(KixouTheme.orange)
            }
        }
    }

    // MARK: Pairing file

    @ViewBuilder
    private var pairingFileSection: some View {
        if !engine.canSelfPair && !engine.hasPairingFile {
            Section {
                Text(T("Cet iPhone ne peut pas créer son propre fichier de pairage. Importez-en un fait sur ordinateur, puis relancez l'installation."))
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
                Button {
                    showPairingImporter = true
                } label: {
                    Label(T("Importer un fichier de pairage"), systemImage: "lock.doc")
                }
                .disabled(engine.isRunning || engine.isImportingPairing)
                .fileImporter(isPresented: $showPairingImporter, allowedContentTypes: UTType.pairingFileTypes, allowsMultipleSelection: false) { result in
                    if case .success(let urls) = result, let url = urls.first {
                        Task { await engine.importPairingFile(from: url) }
                    }
                }
            } header: {
                Text(T("Fichier de pairage"))
            }
        } else if let name = engine.importedPairingName, engine.hasPairingFile {
            Section(T("Fichier de pairage")) {
                LabeledContent(T("Fichier importé"), value: name)
            }
        }
    }

    // MARK: Action

    @ViewBuilder
    private var actionSection: some View {
        Section {
            if engine.isRunning {
                Button(role: .cancel) {
                    engine.cancelOneClick()
                } label: {
                    HStack {
                        Image(systemName: "xmark.circle")
                        Text(engine.isCancelling ? T("Annulation…") : T("Annuler l'installation"))
                    }
                    .frame(maxWidth: .infinity)
                }
                .disabled(engine.isCancelling)
            } else {
                Button {
                    engine.runOneClick(customize: true)
                } label: {
                    HStack {
                        Image(systemName: engine.finished ? "arrow.clockwise" : "square.and.arrow.down")
                        Text(engine.finished ? T("Réinstaller %@", String(describing: installTargetName)) : T("Installer %@", String(describing: installTargetName)))
                    }
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(engine.isImportingIPA || engine.isPreparingBuildCustomize)
                .sheet(item: customizeBinding, onDismiss: { signingRevision += 1 }) { request in
                    CustomizeView(request: request)
                        .environment(engine)
                        .environmentObject(Localizer.shared)
                        .environmentObject(AccountStore.shared)
                }
            }
            if !engine.osSupported {
                SideMessageCard(text: T("Cet iPhone (iOS %@) n'est pas assez récent pour Control Center.", String(describing: engine.osVersionText)), systemImage: "iphone.gen3.slash", tint: KixouTheme.red)
            }
        } footer: {
            Text(T("L'installation ouvre le tunnel local, signe l'app avec votre compte Apple et l'installe sur l'iPhone. Suivez les étapes affichées si une action est demandée."))
        }
    }

    private var installTargetName: String {
        if source == .custom { return engine.customIPAName ?? T("l'IPA importé") }
        let name = source.shortName
        return engine.selectedVersion.map { "\(name) \($0.title)" } ?? name
    }

    // MARK: Progress

    @ViewBuilder
    private var progressSection: some View {
        if showProgress {
            Section(T("Progression")) {
                HStack(spacing: 10) {
                    ProgressView(value: engine.overallProgress)
                    Text("\(Int(engine.overallProgress * 100)) %")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(KixouTheme.secondary)
                        .frame(width: 42, alignment: .trailing)
                }
                ForEach(Step.allCases) { step in
                    let state = engine.stepStates[step] ?? .pending
                    HStack(spacing: 10) {
                        SideStepIcon(state: state)
                        Text(engine.stepTitle(step))
                            .font(.subheadline)
                            .foregroundStyle(state == .pending ? KixouTheme.secondary : KixouTheme.text)
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    private var showProgress: Bool {
        engine.isRunning || engine.finished || engine.overallProgress > 0
            || engine.stepStates.values.contains { $0 != .pending }
    }

    // MARK: Pairing code

    @ViewBuilder
    private var pinSection: some View {
        if let pin = engine.pairingPIN {
            Section(T("Code de pairage")) {
                Text(pin)
                    .font(.system(size: 40, weight: .bold, design: .monospaced))
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                Text(T("Saisissez ce code sur l'iPhone : Réglages › Confidentialité et sécurité › Mode développeur › Pairage, puis choisissez cet appareil."))
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
            }
        }
    }

    // MARK: Guide

    @ViewBuilder
    private var guideSection: some View {
        if let guide = engine.guide {
            Section {
                if guide.showsLoopbackSetup {
                    LoopbackSetup()
                } else {
                    ForEach(Array(guide.steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .top, spacing: 10) {
                            Text("\(index + 1)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(KixouTheme.accent)
                                .frame(width: 22, height: 22)
                                .background(Color(.tertiarySystemFill), in: Circle())
                            Text(step)
                                .font(.subheadline)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if let label = guide.actionLabel, let url = guide.actionURL {
                        Link(destination: url) {
                            Label(label, systemImage: "arrow.up.right")
                        }
                    }
                }
                if !engine.isRunning {
                    Button(T("Fermer")) { engine.closePopup(.guide(guide)) }
                }
            } header: {
                Label(guide.title, systemImage: guide.systemImage)
            } footer: {
                if engine.isRunning && engine.isWaitingOnUser {
                    Text(T("L'installation attend que vous fassiez cette étape."))
                }
            }
        }
    }

    // MARK: Popups

    @ViewBuilder
    private var popupsSection: some View {
        let popups = engine.popups
        if !popups.isEmpty {
            Section {
                ForEach(popups, id: \.self) { popup in
                    popupCard(popup)
                }
            } header: {
                Text("Messages")
            }
        }
    }

    @ViewBuilder
    private func popupCard(_ popup: Engine.Popup) -> some View {
        switch popup {
        case .pairingCode, .guide:
            EmptyView()
        case .certConflict:
            VStack(alignment: .leading, spacing: 10) {
                SideMessageCard(text: T("Apple refuse un second certificat de signature pour ce compte. Utilisez celui de SideStore, ou révoquez l'ancien certificat pour continuer."), systemImage: "exclamationmark.shield.fill", tint: KixouTheme.orange)
                if engine.canUseSideStoreCertificate {
                    Button {
                        certManager.requestSideStoreCertificate(retryInstall: true)
                    } label: {
                        HStack(spacing: 8) {
                            if certManager.isImporting { ProgressView().controlSize(.small) }
                            Text(certManager.isImporting ? T("Vérification du certificat…") : T("Utiliser le certificat de SideStore"))
                        }
                    }
                    .buttonStyle(.bordered).disabled(certManager.isBusy)
                }
                Button {
                    certManager.ensureLoaded {
                        if certManager.certs.isEmpty {
                            certManager.lastError = T("Apple signale un certificat, mais la liste est vide. Réessayez dans quelques minutes.")
                        } else {
                            showRevokeChooser = true
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        if certManager.isWorking { ProgressView().controlSize(.small) }
                        Text(certManager.isWorking ? T("Chargement des certificats…") : T("Révoquer le certificat et réessayer"))
                    }
                }
                .buttonStyle(.bordered).tint(KixouTheme.red).disabled(certManager.isBusy)
            }
        case .error(let message, _):
            VStack(alignment: .leading, spacing: 10) {
                SideMessageCard(text: message, systemImage: "xmark.octagon.fill", tint: KixouTheme.red)
                Button(T("Fermer")) { engine.closePopup(popup) }
            }
        case .success(let name, _, _):
            VStack(alignment: .leading, spacing: 10) {
                SideMessageCard(text: T("%@ est installé sur l'iPhone.", String(describing: name)), systemImage: "checkmark.circle.fill", tint: KixouTheme.green)
                Button("OK") { engine.closePopup(popup) }
            }
        case .liveContainerImport:
            VStack(alignment: .leading, spacing: 10) {
                SideMessageCard(text: T("LiveContainer a besoin du certificat de SideStore pour signer les apps qu'il héberge. Ouvrez Certificats pour l'utiliser."), systemImage: "shippingbox.fill", tint: KixouTheme.accent)
                Button("OK") { engine.closePopup(popup) }
            }
        case .appIDCost(let cost):
            VStack(alignment: .leading, spacing: 10) {
                SideMessageCard(
                    text: cost.isAffordable
                        ? T("Cette app demande %@ App ID (il en reste %@). Chaque App ID compte pendant 7 jours.", String(describing: cost.cost), String(describing: cost.available.map { "\($0)" } ?? "–"))
                        : T("Pas assez d'App ID disponibles : cette app en demande %@.", String(describing: cost.cost)),
                    systemImage: "number.square.fill",
                    tint: cost.isAffordable ? KixouTheme.accent : KixouTheme.orange
                )
                HStack(spacing: 10) {
                    if cost.isAffordable {
                        Button(T("Installer")) { engine.answerAppIDCost(true) }
                            .buttonStyle(.borderedProminent)
                    }
                    Button(T("Annuler"), role: .cancel) { engine.answerAppIDCost(false) }
                        .buttonStyle(.bordered)
                }
            }
        case .link(let link):
            VStack(alignment: .leading, spacing: 10) {
                SideMessageCard(text: linkDescription(link), systemImage: "link", tint: KixouTheme.accent)
                HStack(spacing: 10) {
                    Button("Accepter") { engine.answerLink(true) }
                        .buttonStyle(.borderedProminent)
                    Button("Refuser", role: .cancel) { engine.answerLink(false) }
                        .buttonStyle(.bordered)
                }
            }
        case .storeOrder:
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(T("Téléchargement du certificat…")).foregroundStyle(KixouTheme.secondary)
                }
                Button(T("Annuler"), role: .cancel) { engine.closePopup(popup) }
            }
        case .oldCopy:
            VStack(alignment: .leading, spacing: 10) {
                SideMessageCard(text: T("Une nouvelle copie de Control Center a été ouverte pour la première fois."), systemImage: "info.circle.fill", tint: KixouTheme.accent)
                Button("OK") { engine.closePopup(popup) }
            }
        }
    }

    private func linkDescription(_ link: DeepLink) -> String {
        switch link {
        case .install(let url):
            return T("Installer l'IPA depuis %@ ?", String(describing: url.absoluteString))
        case .pairingFile:
            return T("Importer le fichier de pairage reçu par lien ?")
        case .certificate:
            return T("Utiliser le certificat de signature reçu par lien ?")
        case .signingIdentity:
            return T("Importer le certificat de signature et son profil ?")
        }
    }

    // MARK: Bindings & helpers

    private var sourceBinding: Binding<InstallSource> {
        Binding(get: { engine.installSource }, set: { engine.installSource = $0 })
    }

    private var channelBinding: Binding<ReleaseChannel> {
        Binding(get: { engine.releaseChannel }, set: { engine.releaseChannel = $0 })
    }

    private var versionBinding: Binding<ReleaseVersion?> {
        Binding(get: { engine.selectedVersion }, set: { engine.selectedVersion = $0 })
    }

    private var customizeBinding: Binding<CustomizeRequest?> {
        Binding(get: { engine.customizeRequest }, set: { engine.customizeRequest = $0 })
    }

    private var signInSheetBinding: Binding<SideSignInSheet?> {
        Binding(
            get: {
                if let phase = engine.twoFactor { return SideSignInSheet(kind: .twoFactor(phase.request)) }
                if let question = engine.teamQuestion { return SideSignInSheet(kind: .team(question.request)) }
                return nil
            },
            set: { newValue in
                guard newValue == nil else { return }
                if let phase = engine.twoFactor { engine.cancelTwoFactor(phase) }
                if let question = engine.teamQuestion { engine.cancelTeamQuestion(question) }
            }
        )
    }

    private func revokeLabel(_ cert: DevCert) -> String {
        var label = cert.displayName
        if let machine = cert.machineLabel { label += " — \(machine)" }
        if cert.isExpired { label += T(" (expiré)") }
        if cert.signedSideInstaller { label += T(" (signe cette app)") }
        return label
    }
}

// MARK: - Sign-in sheets (2FA and team)

enum SideSignInKind: Hashable {
    case twoFactor(Int)
    case team(Int)
}

struct SideSignInSheet: Identifiable {
    let kind: SideSignInKind
    var id: String {
        switch kind {
        case .twoFactor(let request): return "2fa-\(request)"
        case .team(let request): return "team-\(request)"
        }
    }
}

struct SideSignInSheetHost: View {
    let kind: SideSignInKind

    @ViewBuilder
    var body: some View {
        switch kind {
        case .twoFactor: SideTwoFactorSheet()
        case .team: SideTeamSheet()
        }
    }
}

@MainActor
struct SideTwoFactorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var engine = Engine.shared
    @State private var code = ""
    @FocusState private var codeFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                if let phase = engine.twoFactor {
                    let prompt = phase.prompt
                    if let error = prompt.shownError {
                        Section {
                            SideMessageCard(text: error, systemImage: "exclamationmark.triangle.fill", tint: KixouTheme.orange)
                        }
                    }
                    Section {
                        Text(instructions(prompt))
                            .foregroundStyle(KixouTheme.secondary)
                        if prompt.expectsCode {
                            TextField(T("Code à 6 chiffres"), text: $code)
                                .keyboardType(.numberPad)
                                .textContentType(.oneTimeCode)
                                .font(.title2.monospacedDigit())
                                .focused($codeFocused)
                                .disabled(!phase.isAsking)
                                .onChange(of: code) { _, typed in
                                    let digits = String(typed.filter(\.isNumber).prefix(6))
                                    if digits != typed { code = digits }
                                }
                        }
                        if let answer = phase.answer {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text(status(answer, prompt)).foregroundStyle(KixouTheme.secondary)
                            }
                        }
                    } footer: {
                        Label(phase.appleID, systemImage: "person.crop.circle")
                    }
                    Section {
                        options(phase)
                    } header: {
                        if prompt.expectsCode { Text(T("Vous n'avez rien reçu ?")) }
                    }
                    .disabled(!phase.isAsking)
                }
            }
            .navigationTitle(engine.twoFactor?.prompt.expectsCode == true ? T("Code de vérification") : T("Comment recevoir le code ?"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(T("Annuler")) {
                        if let phase = engine.twoFactor { engine.cancelTwoFactor(phase) }
                        dismiss()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if let phase = engine.twoFactor, phase.prompt.expectsCode {
                        Button("Valider") {
                            engine.answerTwoFactor(.code(code), to: phase)
                        }
                        .fontWeight(.semibold)
                        .disabled(!phase.isAsking || code.count != 6)
                    }
                }
            }
            .onAppear { codeFocused = engine.twoFactor?.prompt.expectsCode == true }
            .onChange(of: engine.twoFactor) { _, newValue in
                if newValue == nil { dismiss() }
            }
            .onChange(of: engine.twoFactor?.request) { _, _ in
                code = ""
                codeFocused = engine.twoFactor?.prompt.expectsCode == true
            }
        }
    }

    @ViewBuilder
    private func options(_ phase: TwoFactorPhase) -> some View {
        let prompt = phase.prompt
        switch prompt.method {
        case .device: option(T("Renvoyer un code sur mes appareils"), "arrow.clockwise", .resend, phase)
        case .sms:    option(T("M'envoyer un nouveau SMS"), "arrow.clockwise", .resend, phase)
        case .voice:  option(T("Me rappeler"), "arrow.clockwise", .resend, phase)
        case .choose: EmptyView()
        }
        if prompt.method != .device {
            option(T("Envoyer un code sur mes appareils Apple"), "laptopcomputer.and.iphone", .devices, phase)
        }
        ForEach(prompt.numbers) { number in
            let inUse = number.id == prompt.selectedNumberId
            if number.takesTexts && !(inUse && prompt.method == .sms) {
                option(T("M'envoyer un SMS au %@", String(describing: number.number)), "message", .sms(number.id), phase)
            }
            if !(inUse && prompt.method == .voice) {
                option(T("M'appeler au %@", String(describing: number.number)), "phone", .voice(number.id), phase)
            }
        }
    }

    private func option(_ title: String, _ systemImage: String, _ answer: TwoFactorAnswer, _ phase: TwoFactorPhase) -> some View {
        Button {
            engine.answerTwoFactor(answer, to: phase)
        } label: {
            Label(title, systemImage: systemImage)
        }
    }

    private func instructions(_ prompt: TwoFactorPrompt) -> String {
        switch prompt.method {
        case .device:
            return T("Saisissez le code qu'Apple vient d'envoyer sur vos appareils de confiance.")
        case .sms:
            return prompt.selectedNumber.map { T("Saisissez le code envoyé par SMS au %@.", String(describing: $0.number)) }
                ?? T("Saisissez le code envoyé par SMS sur votre téléphone.")
        case .voice:
            return prompt.selectedNumber.map { T("Apple appelle le %@. Saisissez le code annoncé.", String(describing: $0.number)) }
                ?? T("Apple appelle votre téléphone. Saisissez le code annoncé.")
        case .choose:
            return T("Choisissez comment Apple doit envoyer votre code de vérification.")
        }
    }

    private func status(_ answer: TwoFactorAnswer, _ prompt: TwoFactorPrompt) -> String {
        let number = { (id: UInt32) in prompt.numbers.first { $0.id == id }?.number ?? "" }
        switch answer {
        case .code:          return T("Vérification du code…")
        case .resend:        return T("Demande d'un nouveau code…")
        case .devices:       return T("Envoi du code sur vos appareils…")
        case .sms(let id):   return T("Envoi du SMS au %@…", String(describing: number(id)))
        case .voice(let id): return T("Appel au %@…", String(describing: number(id)))
        }
    }
}

@MainActor
struct SideTeamSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var engine = Engine.shared
    @State private var picked: String?

    var body: some View {
        NavigationStack {
            Form {
                if let question = engine.teamQuestion {
                    let selected = question.teams.first { $0.teamId == picked } ?? question.suggested
                    Section {
                        Text(T("Ce compte Apple appartient à %@ équipes de développement. Choisissez celle qui signe.", String(describing: question.teams.count)))
                            .foregroundStyle(KixouTheme.secondary)
                        ForEach(question.teams) { team in
                            Button {
                                picked = team.teamId
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(team.label)
                                            .foregroundStyle(KixouTheme.text)
                                        if team.teamId == InstalledSigner.teamID {
                                            Text(T("A signé cette copie de Control Center"))
                                                .font(.caption)
                                                .foregroundStyle(KixouTheme.secondary)
                                        }
                                    }
                                    Spacer()
                                    if team.teamId == selected.teamId {
                                        Image(systemName: "checkmark")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(KixouTheme.accent)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    } footer: {
                        Text(T("Une équipe gratuite signe des apps valables 7 jours ; une équipe payante, un an."))
                    }
                    Section {
                        Button {
                            engine.answerTeamQuestion(selected, to: question)
                        } label: {
                            HStack {
                                Image(systemName: "checkmark.circle")
                                Text(T("Continuer"))
                            }
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        Button(T("Annuler"), role: .cancel) {
                            engine.cancelTeamQuestion(question)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(T("Quelle équipe ?"))
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: engine.teamQuestion?.request) { _, _ in picked = nil }
            .onChange(of: engine.teamQuestion) { _, newValue in
                if newValue == nil { dismiss() }
            }
        }
    }
}

// MARK: - Account

@MainActor
struct SideInstallerAccountView: View {
    @ObservedObject private var accounts = AccountStore.shared
    @State private var appleID = ""
    @State private var password = ""
    @State private var editingID: UUID?
    @State private var showForm = false

    var body: some View {
        List {
            Section {
                if accounts.accounts.isEmpty {
                    Text(T("Aucun compte Apple enregistré. Ajoutez-en un pour signer et installer des apps."))
                        .foregroundStyle(KixouTheme.secondary)
                }
                ForEach(accounts.accounts) { account in
                    VStack(alignment: .leading, spacing: 4) {
                        Button {
                            accounts.activate(account)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(account.normalized)
                                        .foregroundStyle(KixouTheme.text)
                                    if let team = accounts.team(for: account.appleID) {
                                        Text(team.label)
                                            .font(.caption)
                                            .foregroundStyle(KixouTheme.secondary)
                                    }
                                }
                                Spacer()
                                if accounts.isActive(account) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(KixouTheme.accent)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        if let team = accounts.team(for: account.appleID) {
                            Button(T("Oublier l'équipe choisie (%@)", String(describing: team.named))) {
                                accounts.forgetTeam(for: account.appleID)
                            }
                            .font(.footnote)
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            accounts.remove(account)
                        } label: {
                            Label(T("Supprimer"), systemImage: "trash")
                        }
                        Button {
                            editingID = account.id
                            appleID = account.normalized
                            password = ""
                            showForm = true
                        } label: {
                            Label(T("Modifier"), systemImage: "pencil")
                        }
                        .tint(KixouTheme.accent)
                    }
                }
                Button {
                    editingID = nil
                    appleID = ""
                    password = ""
                    showForm = true
                } label: {
                    Label(T("Ajouter un compte Apple"), systemImage: "plus.circle")
                }
            } header: {
                Text(T("Comptes Apple"))
            } footer: {
                Text(T("Le compte coché sert à toutes les connexions à Apple (installation, certificats, droits). Le mot de passe est gardé dans le trousseau de l'iPhone et n'est envoyé qu'à Apple."))
            }
            if LiveContainerStore.hasBuiltInSideStore {
                Section {
                    BuiltInSideStoreAccountStatusRows()
                } header: {
                    Text(T("SideStore intégré"))
                } footer: {
                    Text(T("Le SideStore intégré reçoit le compte coché ci-dessus à chaque ouverture depuis Control Center › LiveContainer, sauf si vous vous êtes déconnecté ou avez choisi un autre compte à la main dans SideStore : ce choix est respecté jusqu'à « Revenir au compte de Control Center ». « Connexion automatique » donne le résultat de la dernière connexion faite avec ce compte sans redemander l'identifiant."))
                }
            }
            if let warning = accounts.keychainWarning {
                Section {
                    SideMessageCard(text: warning)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(T("Compte Apple"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { BuiltInSideStoreAccountStatusModel.shared.refresh() }
        .sheet(isPresented: $showForm) {
            NavigationStack {
                Form {
                    Section(T("Identifiant Apple")) {
                        TextField(T("Adresse e-mail"), text: $appleID)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.emailAddress)
                        SecureField(T("Mot de passe"), text: $password)
                    }
                    Section {
                        Button(T("Enregistrer")) {
                            let existing = editingID.flatMap { id in accounts.accounts.first { $0.id == id } }
                            accounts.save(appleID: appleID, password: password, replacing: existing)
                            showForm = false
                        }
                        .disabled(appleID.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)
                    } footer: {
                        Text(T("La double authentification Apple est demandée à la première connexion."))
                    }
                }
                .navigationTitle(editingID == nil ? T("Ajouter un compte") : T("Modifier le compte"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(T("Annuler")) { showForm = false }
                    }
                }
            }
        }
    }
}

// MARK: - Pairing

@MainActor
struct SideInstallerPairingView: View {
    @State private var engine = Engine.shared
    @StateObject private var manager = PairingManager.shared
    @State private var showImporter = false
    @State private var shareURL: URL?

    var body: some View {
        Form {
            Section {
                LabeledContent(T("Fichier de pairage"), value: manager.pairingFileExists ? manager.pairingFileSizeText : T("Aucun"))
                if let date = manager.pairingFileDate {
                    LabeledContent(T("Mis à jour"), value: date.formatted(date: .abbreviated, time: .shortened))
                }
                LabeledContent(T("État"), value: engine.pairingStatus)
                if LiveContainerStore.hasBuiltInSideStore {
                    LabeledContent(T("SideStore intégré"), value: BuiltInSideStorePairing.installedSummary?.label ?? T("Aucun"))
                }
                if let imported = manager.autoImportedName {
                    Text(T("Dernier fichier détecté dans Fichiers : %@", String(describing: imported)))
                        .font(.caption)
                        .foregroundStyle(KixouTheme.secondary)
                }
            } header: {
                Text(T("Fichier de pairage"))
            } footer: {
                Text(T("Le fichier de pairage permet à Control Center de communiquer avec l'iPhone par le tunnel local. Sur iOS 27, l'iPhone peut le créer lui-même. Déposez un fichier de pairage (.mobiledevicepairing, .mobiledevicepair, .plist ou .xml) dans Fichiers › Control Center : il est détecté et importé automatiquement. Le SideStore intégré reçoit le même pairage à chaque lancement."))
            }

            if manager.isGenerating {
                Section(T("Pairage en cours")) {
                    if let pin = engine.pairingPIN {
                        Text(pin)
                            .font(.system(size: 38, weight: .bold, design: .monospaced))
                            .frame(maxWidth: .infinity)
                            .multilineTextAlignment(.center)
                            .textSelection(.enabled)
                    }
                    Text(T("Sur l'iPhone : Réglages › Confidentialité et sécurité › Mode développeur › Pairage, puis choisissez cet appareil et saisissez le code affiché ici."))
                        .font(.footnote)
                        .foregroundStyle(KixouTheme.secondary)
                    Button(T("Arrêter le pairage"), role: .cancel) {
                        manager.closePopup(.pairInSettings)
                    }
                }
            }

            Section("Actions") {
                if Engine.deviceCanSelfPair {
                    Button {
                        manager.generate()
                    } label: {
                        Label(T("Générer un nouveau fichier"), systemImage: "wave.3.right")
                    }
                    .disabled(manager.isBusy || engine.isRunning)
                }
                Button {
                    showImporter = true
                } label: {
                    Label(T("Importer un fichier"), systemImage: "square.and.arrow.down")
                }
                .disabled(manager.isBusy || engine.isRunning)
                .fileImporter(isPresented: $showImporter, allowedContentTypes: UTType.pairingFileTypes, allowsMultipleSelection: false) { result in
                    if case .success(let urls) = result, let url = urls.first {
                        manager.importFile(from: url)
                    }
                }
                if manager.pairingFileExists {
                    Button {
                        if let url = manager.exportFileURL() {
                            shareURL = url
                        }
                    } label: {
                        Label(T("Exporter le fichier"), systemImage: "square.and.arrow.up")
                    }
                }
                if manager.isBusy {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(T("Traitement en cours…")).foregroundStyle(KixouTheme.secondary)
                    }
                }
            }

            if let error = manager.lastError {
                Section {
                    SideMessageCard(text: error)
                    Button("OK") { manager.lastError = nil }
                }
            }
            if let success = manager.lastSuccess {
                Section {
                    SideMessageCard(text: success, systemImage: "checkmark.circle.fill", tint: KixouTheme.green)
                    Button("OK") { manager.lastSuccess = nil }
                }
            }

            Section {
                if manager.targets.isEmpty {
                    Text(manager.hasScanned
                         ? T("Aucune app compatible trouvée sur l'iPhone.")
                         : T("Recherchez les apps installées pour y placer le fichier de pairage."))
                        .foregroundStyle(KixouTheme.secondary)
                }
                ForEach(manager.targets) { target in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(target.name)
                            Text(target.bundleID)
                                .font(.caption)
                                .foregroundStyle(KixouTheme.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer(minLength: 6)
                        if manager.installingTargetID == target.id {
                            ProgressView().controlSize(.small)
                        } else {
                            Button(T("Installer")) { manager.install(into: target) }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(manager.isBusy)
                        }
                    }
                }
                if !manager.targets.isEmpty {
                    Button {
                        manager.installIntoAll()
                    } label: {
                        Label(manager.isInstallingAll ? T("Installation dans toutes les apps…") : T("Installer dans toutes les apps"),
                              systemImage: "square.stack.3d.down.right")
                    }
                    .disabled(manager.isBusy)
                }
                Button {
                    manager.scan()
                } label: {
                    Label(manager.isScanning ? T("Analyse en cours…") : T("Rechercher les apps installées"), systemImage: "magnifyingglass")
                }
                .disabled(manager.isBusy || engine.isRunning)
            } header: {
                Text(T("Apps compatibles"))
            } footer: {
                Text(T("Placez le fichier de pairage dans une app installée (SideStore, StikDebug, AltStore…) pour qu'elle se connecte à l'iPhone sans ordinateur."))
            }
        }
        .navigationTitle("Pairage")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { manager.refresh() }
        .sheet(item: Binding(get: { shareURL.map { (url: URL) in SideShareItem(urls: [url]) } },
                             set: { if $0 == nil { shareURL = nil } })) { item in
            ShareSheet(items: item.urls)
                .presentationDetents([.medium, .large])
        }
    }
}

// MARK: - My apps

@MainActor
struct SideInstallerAppsView: View {
    @State private var engine = Engine.shared
    @ObservedObject private var manager = SideloadedAppsManager.shared

    var body: some View {
        List {
            Section {
                if manager.isRefreshing {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(manager.refreshStatus ?? T("Actualisation en cours…"))
                            .foregroundStyle(KixouTheme.secondary)
                    }
                    Button(T("Arrêter après l'app en cours"), role: .cancel) {
                        manager.cancelRefresh()
                    }
                } else {
                    Button {
                        manager.load()
                    } label: {
                        Label(manager.isWorking ? T("Lecture en cours…") : T("Lire les apps installées"), systemImage: "arrow.clockwise")
                    }
                    .disabled(manager.isWorking)
                    if !manager.mineRefreshable.isEmpty {
                        Button {
                            manager.refreshMine()
                        } label: {
                            Label(T("Tout actualiser"), systemImage: "arrow.triangle.2.circlepath")
                        }
                        .disabled(manager.isWorking)
                    }
                }
                if let summary = manager.refreshSummary {
                    Text(summary)
                        .font(.footnote)
                        .foregroundStyle(KixouTheme.secondary)
                }
            } header: {
                Text(T("Apps installées"))
            } footer: {
                Text(T("Les apps signées avec votre compte Apple expirent au bout de 7 jours (1 an pour un compte payant). Actualisez-les pour prolonger leur durée."))
            }

            if let error = manager.lastError {
                Section {
                    SideMessageCard(text: error)
                    Button("OK") { manager.lastError = nil }
                }
            }

            Section {
                if manager.entries.isEmpty {
                    Text(manager.hasLoaded
                         ? T("Aucune app sideloadée trouvée sur l'iPhone.")
                         : T("Lecture des apps installées…"))
                        .foregroundStyle(KixouTheme.secondary)
                }
                ForEach(manager.entries) { status in
                    appRow(status)
                }
            } header: {
                if !manager.entries.isEmpty {
                    Text("\(manager.entries.count) app\(manager.entries.count == 1 ? "" : "s")")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(T("Mes apps"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { manager.autoLoadMine() }
        .sheet(item: signInSheetBinding) { item in
            SideSignInSheetHost(kind: item.kind)
        }
    }

    /// Feuilles 2FA et choix d'équipe : la connexion Apple ID lancée par
    /// l'actualisation les demande, comme depuis l'écran Installer.
    private var signInSheetBinding: Binding<SideSignInSheet?> {
        Binding(
            get: {
                if let phase = engine.twoFactor { return SideSignInSheet(kind: .twoFactor(phase.request)) }
                if let question = engine.teamQuestion { return SideSignInSheet(kind: .team(question.request)) }
                return nil
            },
            set: { newValue in
                guard newValue == nil else { return }
                if let phase = engine.twoFactor { engine.cancelTwoFactor(phase) }
                if let question = engine.teamQuestion { engine.cancelTeamQuestion(question) }
            }
        )
    }

    private func appRow(_ status: SideloadedAppStatus) -> some View {
        let urgency = ExpiryUrgency.of(status.current)
        let color: Color = {
            switch urgency {
            case .expired, .critical: return KixouTheme.red
            case .soon: return KixouTheme.orange
            case .later: return KixouTheme.yellow
            case .comfortable: return KixouTheme.green
            case .unknown: return KixouTheme.secondary
            }
        }()
        let refreshable = manager.job(for: status.id) != nil
        let job = manager.jobs.first { $0.bundleID == status.id }
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                KixouIconTile(icon: "app.badge", tone: tone(for: urgency), size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(status.app.name)
                        .font(.body)
                        .lineLimit(1)
                    Text((status.app.version.map { "v\($0) · " } ?? "") + ExpiryUrgency.text(for: status.current))
                        .font(.caption)
                        .foregroundStyle(color)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                trailing(job: job, status: status, refreshable: refreshable)
            }
            if case let .failed(message)? = job?.state {
                Text(message)
                    .font(.caption2)
                    .foregroundStyle(KixouTheme.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else if manager.hasLoaded, !refreshable {
                Text(T("Aucun IPA de cette app sur cet iPhone : réinstallez-la pour pouvoir l'actualiser."))
                    .font(.caption2)
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func tone(for urgency: ExpiryUrgency) -> KixouTone {
        switch urgency {
        case .expired, .critical: return .red
        case .soon: return .orange
        case .later: return .yellow
        case .comfortable: return .green
        case .unknown: return .neutral
        }
    }

    @ViewBuilder
    private func trailing(job: RefreshJob?, status: SideloadedAppStatus, refreshable: Bool) -> some View {
        switch manager.isRefreshing ? job?.state : nil {
        case .pending?:
            Text(T("En attente"))
                .font(.caption2)
                .foregroundStyle(KixouTheme.secondary)
        case .working?:
            ProgressView().controlSize(.small)
        case .done?:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(KixouTheme.green)
        default:
            if refreshable {
                Button(T("Actualiser")) {
                    manager.refresh(bundleID: status.id)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(manager.isRefreshing || manager.isWorking)
            } else if case .failed? = job?.state {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(KixouTheme.red)
            }
        }
    }
}

// MARK: - Settings

@MainActor
struct SideInstallerSettingsView: View {
    @State private var engine = Engine.shared
    @StateObject private var downloads = DownloadsManager()
    @StateObject private var updates = CIUpdateChecker()
    @State private var updateRequested = false
    @State private var signingRevision = 0
    @State private var showReport = false
    @State private var showSigningImporter = false
    @State private var importP12: (name: String, data: Data)?
    @State private var importProfile: (name: String, data: Data)?
    @State private var importPassword = ""
    @State private var importError: String?
    @State private var isImporting = false
    @StateObject private var pairing = PairingManager.shared
    @State private var pairingShareItem: SideShareItem?
    @State private var showPairingImporter = false
    @State private var pendingCertDelete: ImportedCertificate?

    var body: some View {
        let _ = signingRevision
        Form {
            signingSection
            pairingSection
            connectionSection
            anisetteSection
            downloadsSection
            troubleshootingSection
            updateSection
            aboutSection
        }
        .navigationTitle(T("Réglages Control Center"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            downloads.refresh()
            pairing.refresh()
            signingRevision += 1
        }
        .task {
            if case .idle = updates.status { await updates.check() }
        }
        .sheet(isPresented: $showReport) {
            ReportProblemView()
                .environment(engine)
                .environmentObject(Localizer.shared)
                .tint(KixouTheme.accent)
        }
        .sheet(item: signInSheetBinding) { item in
            SideSignInSheetHost(kind: item.kind)
        }
        .sheet(item: $pairingShareItem) { item in
            ShareSheet(items: item.urls)
                .presentationDetents([.medium, .large])
        }
        .confirmationDialog(T("Supprimer ce certificat importé ?"),
                            isPresented: Binding(get: { pendingCertDelete != nil },
                                                 set: { if !$0 { pendingCertDelete = nil } }),
                            titleVisibility: .visible) {
            Button(T("Supprimer"), role: .destructive) {
                if let cert = pendingCertDelete {
                    SigningIdentityStore.shared.remove(cert)
                    signingRevision += 1
                }
                pendingCertDelete = nil
            }
            Button(T("Annuler"), role: .cancel) { pendingCertDelete = nil }
        } message: {
            Text(T("Le fichier .p12 et son profil sont supprimés de Control Center. Les apps déjà signées avec ce certificat restent installées."))
        }
    }

    /// Feuilles 2FA et choix d'équipe : la connexion Apple ID lancée par la
    /// mise à jour les demande, comme depuis l'onglet Installer.
    private var signInSheetBinding: Binding<SideSignInSheet?> {
        Binding(
            get: {
                if let phase = engine.twoFactor { return SideSignInSheet(kind: .twoFactor(phase.request)) }
                if let question = engine.teamQuestion { return SideSignInSheet(kind: .team(question.request)) }
                return nil
            },
            set: { newValue in
                guard newValue == nil else { return }
                if let phase = engine.twoFactor { engine.cancelTwoFactor(phase) }
                if let question = engine.teamQuestion { engine.cancelTeamQuestion(question) }
            }
        )
    }

    // MARK: Signing

    @ViewBuilder
    private var signingSection: some View {
        let store = SigningIdentityStore.shared
        Section {
            if store.certificates.isEmpty {
                Text(T("Aucun certificat importé. Les apps sont signées avec votre compte Apple."))
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
            }
            ForEach(store.certificates) { cert in
                let selected = store.selectedID == cert.id
                Button {
                    store.selectedID = selected ? nil : cert.id
                    signingRevision += 1
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(cert.info.certificate.name)
                                .foregroundStyle(KixouTheme.text)
                                .lineLimit(1)
                            Text("\(cert.info.teamText) · \(cert.info.profile.kind.title)" + (cert.info.isExpired ? T(" · expiré") : ""))
                                .font(.caption)
                                .foregroundStyle(KixouTheme.secondary)
                                .lineLimit(2)
                        }
                        Spacer()
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selected ? KixouTheme.accent : KixouTheme.secondary)
                    }
                }
                .buttonStyle(.plain)
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) {
                        pendingCertDelete = cert
                    } label: {
                        Label(T("Supprimer"), systemImage: "trash")
                    }
                }
            }
            Button {
                showSigningImporter = true
            } label: {
                Label(T("Importer un certificat (.p12 + profil)"), systemImage: "plus.circle")
            }
            .disabled(isImporting)
            .fileImporter(isPresented: $showSigningImporter, allowedContentTypes: UTType.signingFileTypes, allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { takeSigningFiles(urls) }
            }
            if importP12 != nil || importProfile != nil {
                if let p12 = importP12 { LabeledContent("Certificat", value: p12.name) }
                if let profile = importProfile { LabeledContent(T("Profil"), value: profile.name) }
                SecureField(T("Mot de passe du .p12 (si besoin)"), text: $importPassword)
                Button(isImporting ? T("Import en cours…") : T("Importer")) { importSigningPair() }
                    .disabled(importP12 == nil || importProfile == nil || isImporting)
            }
            if let importError {
                Text(importError)
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.red)
            }
        } header: {
            Text(T("Signature (certificat importé)"))
        } footer: {
            Text(T("Un certificat importé remplace le compte Apple pour signer les apps installées et actualisées. Touchez un certificat pour l'utiliser, retouchez-le pour revenir au compte Apple."))
        }
    }

    private func takeSigningFiles(_ urls: [URL]) {
        importError = nil
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if url.pathExtension.lowercased() == "zip" {
                if let zip = CertificateZip.read(at: url) {
                    importP12 = (zip.p12Name, zip.p12)
                    importProfile = (zip.profileName, zip.profile)
                    if importPassword.isEmpty, let pw = zip.passwords.first { importPassword = pw }
                } else {
                    importError = T("Ce .zip ne contient pas de .p12 et de .mobileprovision.")
                }
                continue
            }
            guard let data = try? Data(contentsOf: url) else { continue }
            let ext = url.pathExtension.lowercased()
            let isProfile = ["mobileprovision", "provisionprofile"].contains(ext)
                || (!["p12", "pfx"].contains(ext) && data.range(of: Data("<plist".utf8)) != nil)
            if isProfile {
                importProfile = (url.lastPathComponent, data)
            } else {
                importP12 = (url.lastPathComponent, data)
            }
        }
    }

    private func importSigningPair() {
        guard let p12 = importP12, let profile = importProfile else { return }
        isImporting = true
        importError = nil
        let password = importPassword
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try SigningIdentityStore.inspect(p12: p12.data, password: password, profile: profile.data) }
            }.value
            do {
                let info = try result.get()
                try SigningIdentityStore.shared.add(p12: p12.data, password: password,
                                                    profile: profile.data, info: info)
                engine.logImportedCertificate(info, from: "\(p12.name) + \(profile.name)")
                importP12 = nil
                importProfile = nil
                importPassword = ""
            } catch {
                importError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            isImporting = false
            signingRevision += 1
        }
    }

    // MARK: Pairing

    /// Export et import du fichier de pairage depuis les réglages. Un fichier
    /// déposé dans Fichiers › Control Center est aussi détecté et importé tout
    /// seul (`PairingManager.autoImportFromDocumentsIfNeeded`).
    private var pairingSection: some View {
        Section {
            LabeledContent(T("Fichier de pairage"), value: pairing.pairingFileExists ? pairing.pairingFileSizeText : T("Aucun"))
            if LiveContainerStore.hasBuiltInSideStore {
                LabeledContent(T("SideStore intégré"), value: BuiltInSideStorePairing.installedSummary?.label ?? T("Aucun"))
            }
            Button {
                if let url = pairing.exportFileURL() {
                    pairingShareItem = SideShareItem(urls: [url])
                }
            } label: {
                Label(T("Exporter le fichier de pairage"), systemImage: "square.and.arrow.up")
            }
            .disabled(!pairing.pairingFileExists)
            Button {
                showPairingImporter = true
            } label: {
                Label(T("Importer un fichier de pairage"), systemImage: "square.and.arrow.down")
            }
            .disabled(pairing.isBusy || engine.isRunning)
            NavigationLink {
                SideInstallerPairingView()
            } label: {
                Label(T("Gérer le pairage"), systemImage: "lock.doc")
            }
            if let imported = pairing.autoImportedName {
                Text(T("Dernier fichier détecté dans Fichiers : %@", String(describing: imported)))
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
            }
        } header: {
            Text("Pairage")
        } footer: {
            Text(T("Le fichier de pairage permet à Control Center, au SideStore intégré et aux apps installées de communiquer avec l'iPhone. Déposez un fichier de pairage (.mobiledevicepairing, .mobiledevicepair, .plist ou .xml) dans Fichiers › Control Center : il est détecté et importé automatiquement. Exportez-le pour le donner à une autre app."))
        }
        .fileImporter(isPresented: $showPairingImporter, allowedContentTypes: UTType.pairingFileTypes, allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                pairing.importFile(from: url)
            }
        }
    }

    // MARK: Connection

    /// Seule la configuration reste ici : l'état du tunnel, du Wi-Fi et de
    /// l'appareil est affiché une seule fois, dans le hub Control Center.
    private var connectionSection: some View {
        Section {
            TextField(T("IP de l'iPhone"), text: Binding(get: { engine.deviceIP }, set: { engine.deviceIP = $0 }))
                .keyboardType(.numbersAndPunctuation)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Toggle(T("Démarrer le tunnel automatiquement"), isOn: Binding(get: { engine.autoStartVPN }, set: { engine.autoStartVPN = $0 }))
        } header: {
            Text(T("Connexion à l'iPhone"))
        } footer: {
            Text(T("L'IP de l'iPhone est l'adresse du tunnel local (10.7.0.1 par défaut). Ne la changez que si vous savez pourquoi. L'état du tunnel et du Wi-Fi est affiché dans Control Center."))
        }
    }

    // MARK: Anisette

    private var anisetteSection: some View {
        Section {
            Toggle(T("Choisir le serveur automatiquement"), isOn: Binding(get: { engine.anisetteAuto }, set: { engine.anisetteAuto = $0 }))
            if engine.anisetteAuto {
                LabeledContent(T("Serveur de départ"), value: anisetteName)
            } else {
                Picker(T("Serveur"), selection: Binding(get: { engine.anisetteURL }, set: { engine.anisetteURL = $0 })) {
                    ForEach(engine.anisetteServers) { server in
                        Text(server.name).tag(server.address)
                    }
                }
                TextField(T("Adresse du serveur"), text: Binding(get: { engine.anisetteURL }, set: { engine.anisetteURL = $0 }))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
            }
        } header: {
            Text(T("Serveur Anisette"))
        } footer: {
            Text(T("Anisette fournit les données d'authentification exigées par Apple. En automatique, Control Center essaie les serveurs les plus fiables. En manuel, seule l'adresse indiquée est utilisée."))
        }
    }

    private var anisetteName: String {
        engine.anisetteServers.first { $0.address == engine.anisetteURL }?.name ?? engine.anisetteURL
    }

    // MARK: Downloads

    private var downloadsSection: some View {
        Section {
            if downloads.downloads.isEmpty {
                Text(T("Aucun IPA téléchargé."))
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
            }
            ForEach(downloads.downloads) { item in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.displayName)
                            .font(.subheadline)
                            .lineLimit(2)
                        Text(item.sizeText)
                            .font(.caption)
                            .foregroundStyle(KixouTheme.secondary)
                    }
                    Spacer(minLength: 6)
                    if downloads.deletingID == item.id {
                        ProgressView().controlSize(.small)
                    } else {
                        Button(role: .destructive) {
                            downloads.delete(item)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            if !downloads.downloads.isEmpty {
                Text("Total : \(downloads.totalSizeText)")
                    .font(.caption)
                    .foregroundStyle(KixouTheme.secondary)
            }
            if let error = downloads.lastError {
                SideMessageCard(text: error)
            }
        } header: {
            Text(T("IPA téléchargés"))
        } footer: {
            Text(T("Les IPA téléchargés sont gardés pour accélérer une réinstallation. Vous pouvez les supprimer sans risque."))
        }
    }

    // MARK: Troubleshooting

    private var troubleshootingSection: some View {
        Section {
            Toggle(T("Journal détaillé (dépannage)"), isOn: Binding(get: { engine.verboseLogging }, set: { engine.verboseLogging = $0 }))
            NavigationLink {
                SideInstallerLogView()
            } label: {
                Label(T("Journal d'activité"), systemImage: "text.alignleft")
            }
            Button {
                showReport = true
            } label: {
                Label(T("Signaler un problème"), systemImage: "exclamationmark.bubble")
            }
        } header: {
            Text(T("Dépannage"))
        } footer: {
            Text(T("Le journal détaillé ajoute les échanges avec l'iPhone : à n'activer que pour diagnostiquer un problème."))
        }
    }

    // MARK: Update

    /// Builds published by the GitHub Actions workflow, installed over this copy.
    @ViewBuilder
    private var updateSection: some View {
        Section {
            LabeledContent(T("Version installée"), value: "\(updates.currentVersion) (\(updates.currentBuild))")
            if engine.isRunning {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: engine.overallProgress)
                        .tint(KixouTheme.accent)
                    HStack {
                        Text(engine.installedSourceName)
                        Spacer()
                        Text("\(Int(engine.overallProgress * 100)) %")
                    }
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
                }
                if let cost = engine.appIDCost {
                    SideMessageCard(
                        text: cost.isAffordable
                            ? T("Cette app demande %@ App ID (il en reste %@).", String(describing: cost.cost), String(describing: cost.available.map { "\($0)" } ?? "–"))
                            : T("Pas assez d'App ID disponibles : cette app en demande %@.", String(describing: cost.cost)),
                        tint: cost.isAffordable ? KixouTheme.accent : KixouTheme.orange)
                    HStack(spacing: 10) {
                        if cost.isAffordable {
                            Button(T("Continuer")) { engine.answerAppIDCost(true) }
                                .buttonStyle(.borderedProminent)
                        }
                        Button(T("Annuler"), role: .cancel) { engine.answerAppIDCost(false) }
                            .buttonStyle(.bordered)
                    }
                }
                Button(T("Annuler l'installation"), role: .cancel) {
                    engine.cancelOneClick()
                }
                .disabled(engine.isCancelling)
            } else {
                switch updates.status {
                case .available(let version, let build, let url):
                    Button {
                        updateRequested = true
                        engine.installLinkedIPA(url, customize: false)
                    } label: {
                        Label(T("Installer la mise à jour %@ (%@)", String(describing: version), String(describing: build)), systemImage: "arrow.down.circle")
                    }
                    .disabled(engine.isImportingIPA)
                    if engine.isImportingIPA {
                        if let progress = engine.importProgress {
                            ProgressView(value: progress).tint(KixouTheme.accent)
                        }
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(T("Téléchargement de la mise à jour…"))
                                .font(.footnote)
                                .foregroundStyle(KixouTheme.secondary)
                        }
                    }
                case .checking:
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(T("Recherche d'un nouveau build…"))
                            .foregroundStyle(KixouTheme.secondary)
                    }
                case .upToDate:
                    Label(T("Control Center est à jour."), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(KixouTheme.green)
                case .failed(let message):
                    SideMessageCard(text: message)
                case .idle:
                    EmptyView()
                }
                Button {
                    Task { await updates.check() }
                } label: {
                    Label(T("Vérifier les mises à jour"), systemImage: "arrow.clockwise")
                }
                .disabled(updates.status == .checking || engine.isImportingIPA)
                if updateRequested {
                    if let error = engine.lastError {
                        SideMessageCard(text: error)
                    } else if let guide = engine.guide {
                        VStack(alignment: .leading, spacing: 6) {
                            Label(guide.title, systemImage: guide.systemImage)
                                .font(.subheadline.weight(.semibold))
                            ForEach(Array(guide.steps.enumerated()), id: \.offset) { _, step in
                                Text(step)
                                    .font(.footnote)
                                    .foregroundStyle(KixouTheme.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
        } header: {
            Text(T("Mise à jour"))
        } footer: {
            Text(T("Le workflow GitHub Actions republie chaque build réussi de main dans la release ci-latest. La mise à jour se télécharge ici puis s'installe par-dessus cette copie, signée avec votre compte Apple ou votre certificat importé. Gardez Control Center ouvert : il se ferme et se rouvre à la fin."))
        }
    }

    // MARK: About

    private var aboutSection: some View {
        Section {
            Text(T("L'installation, la signature et les outils intégrés à Kixou Control Center reposent sur le moteur SideInstaller (FrizzleM), sous sa licence (SideInstaller/LICENSE.md)."))
                .font(.footnote)
                .foregroundStyle(KixouTheme.secondary)
        } header: {
            Text(T("À propos"))
        }
    }
}

// MARK: - Log

@MainActor
struct SideInstallerLogView: View {
    @State private var store = LogStore.shared
    @State private var shareURL: URL?
    @State private var confirmClear = false

    var body: some View {
        List {
            if store.lines.isEmpty {
                Text(T("Le journal est vide."))
                    .foregroundStyle(KixouTheme.secondary)
            }
            ForEach(store.lines) { entry in
                HStack(alignment: .top, spacing: 8) {
                    Text(entry.stamp)
                        .font(.caption2.monospaced())
                        .foregroundStyle(KixouTheme.secondary)
                        .frame(width: 62, alignment: .leading)
                    Text(entry.text)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle(T("Journal"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    let url = FileManager.default.temporaryDirectory.appendingPathComponent("kixou-side-installer.log")
                    try? store.text.write(to: url, atomically: true, encoding: .utf8)
                    shareURL = url
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                Button(role: .destructive) {
                    confirmClear = true
                } label: {
                    Image(systemName: "trash")
                }
            }
        }
        .sheet(item: Binding(get: { shareURL.map { (url: URL) in SideShareItem(urls: [url]) } },
                             set: { if $0 == nil { shareURL = nil } })) { item in
            ShareSheet(items: item.urls)
                .presentationDetents([.medium, .large])
        }
        .confirmationDialog(T("Vider le journal ?"), isPresented: $confirmClear, titleVisibility: .visible) {
            Button(T("Vider"), role: .destructive) { store.clear() }
            Button(T("Annuler"), role: .cancel) {}
        } message: {
            Text(T("Toutes les lignes du journal seront effacées."))
        }
    }
}
