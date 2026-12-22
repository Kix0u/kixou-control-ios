import SwiftUI
import UniformTypeIdentifiers

/// Écran LiveContainer : certificat de signature, apps invitées et import d'IPA.
struct LiveContainerView: View {
    @ObservedObject private var store = LiveContainerStore.shared
    @ObservedObject private var sideStoreAccountStatus = BuiltInSideStoreAccountStatusModel.shared
    @State private var importing = false
    @State private var importingCertificate = false
    @State private var importingP12 = false

    /// Certificats de Control Center (@Observable) : la vue se redessine quand
    /// la sélection ou la liste change.
    private var signing: SigningIdentityStore { .shared }

    var body: some View {
        List {
            sideStoreSection
            certificateSection
            appsSection
            helpSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("LiveContainer")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    importing = true
                } label: {
                    Image(systemName: "plus")
                }
                .disabled(store.busyMessage != nil)
                .accessibilityLabel("Importer un IPA")
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.ipa]) { result in
            if case .success(let url) = result {
                Task { await store.install(from: url) }
            }
        }
        .sheet(isPresented: $importingCertificate, onDismiss: {
            if !store.certificateState.isReady { _ = store.ensureCertificateReady() }
        }) {
            CertificateImportSheet()
                .environmentObject(Localizer.shared)
        }
        .sheet(isPresented: $importingP12) {
            P12ImportSheet()
        }
        .overlay {
            if let message = store.busyMessage {
                LiveContainerBusyOverlay(message: message)
            }
        }
        .onAppear {
            store.refresh(showBootError: true)
            _ = store.ensureCertificateReady()
            sideStoreAccountStatus.refresh()
        }
        .onChange(of: signing.selectedID) { _, newID in
            // Un certificat qui vient d'être coché ou importé dans Control
            // Center est repris tout de suite : plus besoin de toucher
            // « Utiliser le certificat de signature ».
            guard newID != nil else { return }
            store.autoApplySelectedControlCenterCertificate()
        }
        .refreshable {
            await store.refresh()
            await sideStoreAccountStatus.refresh()
        }
        .alert(store.alertTitle, isPresented: alertBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.alertMessage ?? "")
        }
    }

    private var alertBinding: Binding<Bool> {
        Binding(get: { store.alertMessage != nil }, set: { if !$0 { store.alertMessage = nil } })
    }

    @ViewBuilder
    private var sideStoreSection: some View {
        if LiveContainerStore.hasBuiltInSideStore {
            Section {
                Button {
                    store.openBuiltInSideStore()
                } label: {
                    Label("Ouvrir SideStore", systemImage: "bag.fill")
                }
                .disabled(store.busyMessage != nil)
                BuiltInSideStoreAccountStatusRows()
            } header: {
                Text("SideStore intégré")
            } footer: {
                Text("SideStore est inclus dans Control Center. Le certificat choisi ci-dessous et le compte Apple coché dans Réglages › Compte lui sont fournis au lancement : il se connecte avec ce compte sans redemander l'identifiant (la double authentification Apple reste demandée). Si vous vous déconnectez ou choisissez un autre compte à la main dans SideStore, ce choix est respecté ; « Revenir au compte de Control Center » reprend alors le compte coché. Pour revenir à Control Center, forcez sa fermeture puis rouvrez-le.")
            }
        }
    }

    @ViewBuilder
    private var certificateSection: some View {
        Section {
            certificateRow
            if !signing.certificates.isEmpty {
                ForEach(signing.certificates) { certificate in
                    Button {
                        signing.selectedID = certificate.id
                    } label: {
                        HStack(spacing: 10) {
                            SigningIdentitySummary(info: certificate.info, udid: nil,
                                                   emphasized: signing.selectedID == certificate.id)
                            Spacer(minLength: 8)
                            if signing.selectedID == certificate.id {
                                Image(systemName: "checkmark")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(KixouTheme.green)
                            }
                        }
                        .foregroundStyle(KixouTheme.text)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(store.busyMessage != nil)
                }
            }
            Button {
                importingP12 = true
            } label: {
                Label("Importer un certificat .p12 (sans profil)…", systemImage: "key.fill")
            }
            .disabled(store.busyMessage != nil)
            Button {
                importingCertificate = true
            } label: {
                Label("Importer un certificat avec profil…", systemImage: "plus.circle")
            }
            .disabled(store.busyMessage != nil)
            Button("Utiliser le certificat de signature") {
                store.applyControlCenterCertificate()
            }
            .disabled(store.busyMessage != nil)
            if LiveContainerStore.hasBuiltInSideStore {
                Button("Utiliser le certificat de SideStore (intégré)") {
                    store.applyBuiltInSideStoreCertificate()
                }
                .disabled(store.busyMessage != nil)
            }
        } header: {
            Text("Certificat")
        } footer: {
            Text(certificateFooter)
        }
    }

    /// Explique le rôle du certificat choisi pour les apps invitées et SideStore.
    private var certificateFooter: String {
        if LiveContainerStore.hasBuiltInSideStore {
            return "Choisissez un certificat importé ou importez un .p12 seul, avec ou sans profil : il signe les apps invitées et le SideStore intégré s'en sert à son lancement. La sélection est enregistrée tout de suite pour les deux. « Utiliser le certificat de signature » reprend le certificat coché dans Control Center › Certificats ou, s'il n'y en a pas, le .p12 déjà prêt ci-dessus ; « Utiliser le certificat de SideStore (intégré) » reprend celui que SideStore a créé dans son Keychain."
        }
        return "Choisissez un certificat importé ou importez un .p12 seul, avec ou sans profil : il signe les apps invitées. La sélection est enregistrée tout de suite pour LiveContainer ; « Utiliser le certificat de signature » reprend le certificat coché dans Control Center › Certificats ou, s'il n'y en a pas, le .p12 déjà prêt."
    }

    @ViewBuilder
    private var certificateRow: some View {
        switch store.certificateState {
        case .ready(let team, let name):
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "checkmark.seal.fill")
                    .foregroundStyle(KixouTheme.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Certificat prêt")
                        .font(.body)
                        .foregroundStyle(KixouTheme.text)
                    Text("\(name) · équipe \(team)")
                        .font(.caption)
                        .foregroundStyle(KixouTheme.secondary)
                }
            }
        case .missing:
            SideMessageCard(text: "Aucun certificat de signature. Une app invitée ne peut être ni signée ni lancée sans certificat. Importez un fichier .p12 seul ou un certificat avec son profil : il est enregistré tout de suite pour LiveContainer\(LiveContainerStore.hasBuiltInSideStore ? " et le SideStore intégré" : "").")
        case .mismatch(let team, let expected):
            SideMessageCard(text: "Le certificat enregistré appartient à l'équipe \(team), pas à celle de Control Center (\(expected)).")
        }
    }

    @ViewBuilder
    private var appsSection: some View {
        Section {
            if store.apps.isEmpty {
                Text("Aucune app invitée. Importez un fichier .ipa non chiffré pour le lancer sans l'installer.")
                    .font(.subheadline)
                    .foregroundStyle(KixouTheme.secondary)
            } else {
                ForEach(store.apps) { app in
                    NavigationLink {
                        LiveContainerAppDetailView(appID: app.id)
                    } label: {
                        LiveContainerAppRow(app: app)
                    }
                }
            }
            Button {
                importing = true
            } label: {
                Label("Importer un IPA", systemImage: "square.and.arrow.down")
            }
            .disabled(store.busyMessage != nil)
        } header: {
            Text("Apps invitées")
        } footer: {
            if !store.apps.isEmpty {
                Text("\(store.apps.count) app\(store.apps.count > 1 ? "s" : "") dans Fichiers › Control Center › Applications. Réimporter l'IPA d'une app déjà installée la met à jour sans effacer ses données.")
            }
        }
    }

    @ViewBuilder
    private var helpSection: some View {
        Section {
            Text("L'app invitée s'exécute à la place de Control Center, avec son propre stockage. Pour revenir à Control Center, forcez sa fermeture dans le sélecteur d'apps puis rouvrez-le.")
                .font(.subheadline)
                .foregroundStyle(KixouTheme.secondary)
            Text("Les apps invitées tournent sans JIT, signées avec le certificat enregistré. Les apps 32 bits, chiffrées ou achetées sur l'App Store ne sont pas prises en charge.")
                .font(.subheadline)
                .foregroundStyle(KixouTheme.secondary)
        } header: {
            Text("Fonctionnement")
        }
    }
}

/// Détail d'une app invitée : lancement, mise à jour, re-signature, données et suppression.
struct LiveContainerAppDetailView: View {
    let appID: String
    @ObservedObject private var store = LiveContainerStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var confirmReset = false
    @State private var confirmDelete = false
    @State private var updating = false

    private var app: GuestApp? {
        store.apps.first { $0.id == appID }
    }

    var body: some View {
        List {
            if let app {
                headerSection(app)
                if !app.isSupported {
                    Section {
                        SideMessageCard(text: "Cette app a besoin de JIT ou d'un émulateur 32 bits. Control Center ne les gère pas : elle ne peut pas être lancée.")
                    }
                }
                actionsSection(app)
                dangerSection
            } else {
                Text("Cette app n'est plus installée.")
                    .foregroundStyle(KixouTheme.secondary)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(app?.name ?? "App invitée")
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if let message = store.busyMessage {
                LiveContainerBusyOverlay(message: message)
            }
        }
        .fileImporter(isPresented: $updating, allowedContentTypes: [.ipa]) { result in
            if case .success(let url) = result {
                Task { await store.update(appID: appID, from: url) }
            }
        }
        .onAppear {
            store.refresh()
            _ = store.ensureCertificateReady()
        }
        .confirmationDialog("Réinitialiser les données de cette app ?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Réinitialiser", role: .destructive) {
                store.resetData(appID: appID)
            }
        } message: {
            Text("Documents, réglages et caches de l'app sont effacés. L'app reste installée.")
        }
        .confirmationDialog("Supprimer cette app invitée ?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Supprimer", role: .destructive) {
                store.removeApp(appID: appID)
                dismiss()
            }
        } message: {
            Text("L'app et ses données sont supprimées de Control Center.")
        }
        .alert(store.alertTitle, isPresented: alertBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.alertMessage ?? "")
        }
    }

    private var alertBinding: Binding<Bool> {
        Binding(get: { store.alertMessage != nil }, set: { if !$0 { store.alertMessage = nil } })
    }

    @ViewBuilder
    private func headerSection(_ app: GuestApp) -> some View {
        Section {
            HStack(spacing: 14) {
                LiveContainerAppIcon(app: app, size: 56)
                VStack(alignment: .leading, spacing: 3) {
                    Text(app.name)
                        .font(.headline)
                        .foregroundStyle(KixouTheme.text)
                    Text("v\(app.version) · \(app.bundleID)")
                        .font(.caption)
                        .foregroundStyle(KixouTheme.secondary)
                        .textSelection(.enabled)
                }
            }
            LabeledContent("Dernier lancement") {
                Text(app.lastLaunched?.formatted(date: .abbreviated, time: .shortened) ?? "Jamais")
            }
            LabeledContent("Conteneur") {
                Text(app.dataUUID ?? "—")
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
            }
        } header: {
            Text("App")
        }
    }

    @ViewBuilder
    private func actionsSection(_ app: GuestApp) -> some View {
        Section {
            Button {
                store.launch(appID: app.id)
            } label: {
                Label("Lancer", systemImage: "play.fill")
            }
            .disabled(!app.isSupported || store.busyMessage != nil || !store.certificateState.isReady)
            Button {
                updating = true
            } label: {
                Label("Mettre à jour avec un IPA…", systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(store.busyMessage != nil || !store.certificateState.isReady)
            Button {
                store.resignApp(appID: app.id)
            } label: {
                Label("Ré-signer", systemImage: "signature")
            }
            .disabled(store.busyMessage != nil || !store.certificateState.isReady)
        } header: {
            Text("Actions")
        } footer: {
            Text(actionsHint)
        }
    }

    private var dangerSection: some View {
        Section {
            Button("Réinitialiser les données", role: .destructive) {
                confirmReset = true
            }
            .disabled(store.busyMessage != nil)
            Button("Supprimer l'app", role: .destructive) {
                confirmDelete = true
            }
            .disabled(store.busyMessage != nil)
        } header: {
            Text("Données et suppression")
        }
    }

    /// Explication des actions et de l'état du certificat.
    private var actionsHint: String {
        let updateHint = "« Mettre à jour avec un IPA… » installe une nouvelle version de la même app (même identifiant) sans effacer ses données ni ses réglages ; l'ancienne version est remise en place si la mise à jour échoue."
        switch store.certificateState {
        case .ready:
            return "L'app est signée avec le certificat enregistré quand sa signature n'est plus valide. " + updateHint
        case .missing:
            return "Enregistrez un certificat dans la section Certificat pour lancer, mettre à jour ou ré-signer une app."
        case .mismatch(let team, let expected):
            return "Le certificat enregistré (équipe \(team)) n'a pas la même équipe que Control Center (\(expected))."
        }
    }
}

/// Icône d'une app invitée : icône de l'app, ou tuile générique sinon.
struct LiveContainerAppIcon: View {
    let app: GuestApp
    var size: CGFloat = 40

    var body: some View {
        Group {
            if let icon = app.icon {
                Image(uiImage: icon)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "shippingbox.fill")
                    .font(.system(size: size * 0.44, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(KixouTheme.purple)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
    }
}

/// Ligne d'une app invitée dans la liste.
struct LiveContainerAppRow: View {
    let app: GuestApp

    var body: some View {
        HStack(spacing: 12) {
            LiveContainerAppIcon(app: app)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name)
                    .foregroundStyle(KixouTheme.text)
                    .lineLimit(1)
                Text(app.isSupported ? "v\(app.version)" : "JIT ou 32 bits requis")
                    .font(.caption)
                    .foregroundStyle(app.isSupported ? KixouTheme.secondary : KixouTheme.orange)
                    .lineLimit(1)
            }
        }
    }
}

/// Lignes d'état du compte Apple du SideStore intégré : compte et session
/// présents dans son trousseau, choix manuel fait dans SideStore (déconnexion
/// ou autre compte) avec le bouton pour revenir au compte de Control Center,
/// dernier transfert depuis Control Center et résultat de la dernière
/// connexion automatique. Affichées dans l'écran LiveContainer et dans
/// l'écran Compte Apple.
struct BuiltInSideStoreAccountStatusRows: View {
    @ObservedObject private var status = BuiltInSideStoreAccountStatusModel.shared
    @ObservedObject private var accounts = AccountStore.shared

    var body: some View {
        LabeledContent("Compte dans SideStore", value: status.current.email ?? "Aucun")
        LabeledContent("Session Apple", value: status.current.hasSession ? "Connectée" : "Non connectée")
        if let manual = status.snapshot.manual {
            VStack(alignment: .leading, spacing: 2) {
                Text("Choix manuel dans SideStore")
                    .foregroundStyle(KixouTheme.orange)
                Text(manual.summary)
                    .font(.caption)
                    .foregroundStyle(KixouTheme.secondary)
                Text(manual.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(KixouTheme.secondary)
            }
            Button {
                LiveContainerStore.shared.returnBuiltInSideStoreToControlCenterAccount()
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Revenir au compte de Control Center", systemImage: "arrow.uturn.backward")
                    if !accounts.activeAppleID.isEmpty {
                        Text(accounts.activeAppleID)
                            .font(.caption)
                            .foregroundStyle(KixouTheme.secondary)
                    }
                }
            }
            .disabled(accounts.active == nil || accounts.activePassword.isEmpty)
            if accounts.active == nil || accounts.activePassword.isEmpty {
                Text("Ajoutez d'abord un compte Apple avec son mot de passe dans Réglages › Compte pour revenir à celui de Control Center.")
                    .font(.caption)
                    .foregroundStyle(KixouTheme.secondary)
            }
        }
        if let handoff = status.snapshot.handoff {
            VStack(alignment: .leading, spacing: 2) {
                Text("Dernier transfert")
                    .foregroundStyle(KixouTheme.text)
                Text(handoff.summary)
                    .font(.caption)
                    .foregroundStyle(KixouTheme.secondary)
                Text(handoff.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(KixouTheme.secondary)
            }
        }
        // Un échec ne s'affiche pas quand une session est en place : une
        // connexion lancée ensuite (formulaire prérempli ou Réglages de
        // SideStore) a réussi, ou la connexion s'est arrêtée après avoir
        // enregistré les jetons.
        if let signIn = status.snapshot.signIn, signIn.succeeded || !status.current.hasSession {
            VStack(alignment: .leading, spacing: 2) {
                Text("Connexion automatique : \(signIn.summary.lowercased())")
                    .foregroundStyle(signIn.succeeded ? KixouTheme.green : KixouTheme.red)
                if let message = signIn.message {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(KixouTheme.secondary)
                }
                Text(signIn.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(KixouTheme.secondary)
            }
        }
    }
}

/// Voile de progression pendant un import, une signature ou un lancement.
struct LiveContainerBusyOverlay: View {
    let message: String

    var body: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView()
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(KixouTheme.text)
                    .multilineTextAlignment(.center)
            }
            .padding(20)
            .frame(maxWidth: 260)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}
