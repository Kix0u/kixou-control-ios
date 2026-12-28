import SwiftUI
import CoreLocation
import UniformTypeIdentifiers

// MARK: - Certificates

@MainActor
struct SideInstallerCertsView: View {
    @State private var engine = Engine.shared
    @StateObject private var manager = CertManager()
    @State private var revoking: DevCert?
    @State private var exporting: DevCert?
    @State private var shareURLs: [URL] = []

    var body: some View {
        List {
            Section {
                if manager.certs.isEmpty {
                    Text(manager.hasLoaded
                         ? T("Aucun certificat de développement sur ce compte Apple.")
                         : T("Chargez les certificats pour voir ceux de votre compte Apple."))
                        .foregroundStyle(KixouTheme.secondary)
                }
                ForEach(manager.certs) { cert in
                    certRow(cert)
                }
                if manager.isBusy {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(T("Traitement en cours…")).foregroundStyle(KixouTheme.secondary)
                    }
                }
            } header: {
                Text(T("Certificats de développement"))
            } footer: {
                Text(T("Apple limite les certificats de développement. Révoquer un certificat empêche de lancer les apps déjà signées avec lui, sur tous les appareils."))
            }

            Section {
                Button {
                    manager.loadCerts()
                } label: {
                    Label(T("Charger les certificats"), systemImage: "arrow.clockwise")
                }
                .disabled(manager.isBusy)
                if manager.canUseSideStoreCertificate {
                    Button {
                        manager.requestSideStoreCertificate(retryInstall: false)
                    } label: {
                        Label(manager.isImporting ? T("Vérification du certificat…") : T("Utiliser le certificat de SideStore"),
                              systemImage: "checkmark.seal")
                    }
                    .disabled(manager.isBusy)
                }
            } footer: {
                Text(T("SideStore peut créer le certificat à la place de Control Center : Control Center le récupère et signe avec, sans rien révoquer."))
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
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Certificats")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { manager.autoLoad() }
        .confirmationDialog(T("Révoquer « %@ » ?", String(describing: revoking?.displayName ?? "")),
                            isPresented: Binding(get: { revoking != nil }, set: { if !$0 { revoking = nil } }),
                            titleVisibility: .visible) {
            if let cert = revoking {
                Button(T("Révoquer"), role: .destructive) {
                    manager.revoke(cert)
                    revoking = nil
                }
            }
            Button(T("Annuler"), role: .cancel) { revoking = nil }
        } message: {
            Text(T("Les apps déjà signées avec ce certificat ne se lanceront plus, sur tous les appareils. Cette action est irréversible."))
        }
        .sheet(item: $exporting) { cert in
            CertExportSheet(cert: cert) { password, bundleID in
                manager.export(cert, password: password, bundleID: bundleID) { urls in
                    shareURLs = urls
                }
            }
        }
        .sheet(item: Binding(get: { shareURLs.isEmpty ? nil : SideShareItem(urls: shareURLs) },
                             set: { if $0 == nil { shareURLs = [] } })) { item in
            ShareSheet(items: item.urls)
                .presentationDetents([.medium, .large])
        }
    }

    private func certRow(_ cert: DevCert) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(cert.displayName)
                    .font(.body.weight(.medium))
                    .lineLimit(2)
                if cert.isSigning { TechBadge(text: T("Utilisé"), tone: .green) }
                if cert.isExpired { TechBadge(text: T("Expiré"), tone: .red) }
                if cert.signedSideInstaller { TechBadge(text: T("Signe cette app"), tone: .orange) }
            }
            if let machine = cert.machineLabel {
                Text(machine)
                    .font(.caption)
                    .foregroundStyle(KixouTheme.secondary)
            }
            if let date = cert.expiresAt {
                Text(T("Expire le %@", String(describing: date.formatted(date: .abbreviated, time: .omitted))))
                    .font(.caption)
                    .foregroundStyle(KixouTheme.secondary)
            }
            HStack(spacing: 8) {
                Button(T("Exporter")) {
                    exporting = cert
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(manager.isBusy)
                Button(T("Révoquer"), role: .destructive) {
                    revoking = cert
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(KixouTheme.red)
                .disabled(manager.isBusy)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Export sheet

/// Sheet behind "Exporter": the .p12 password, the app to sign (picked from
/// the apps installed on this iPhone, or typed by hand) and what the
/// .mobileprovision is made for.
private struct CertExportSheet: View {
    let cert: DevCert
    let onExport: (String, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var bundleID = ""
    @State private var apps: [InstalledAppChoice] = []
    @State private var isLoading = true
    @State private var loadError: String?

    struct InstalledAppChoice: Identifiable {
        let bundleID: String
        let name: String?
        var id: String { bundleID }
        var title: String { (name?.isEmpty == false) ? name! : bundleID }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField(T("Mot de passe du fichier .p12"), text: $password)
                } header: {
                    Text(cert.displayName)
                } footer: {
                    Text(T("Choisissez un mot de passe pour protéger le fichier .p12 (laissez vide pour un fichier sans mot de passe)."))
                }

                Section {
                    TextField(T("Bundle ID (ex. com.exemple.app)"), text: $bundleID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    if !bundleID.trimmingCharacters(in: .whitespaces).isEmpty {
                        Button(T("Effacer")) { bundleID = "" }
                            .foregroundStyle(KixouTheme.red)
                    }
                } header: {
                    Text(T("App à signer"))
                } footer: {
                    Text(T("Le profil .mobileprovision est créé pour ce Bundle ID. Laissez vide pour tenter un App ID wildcard * : si l'équipe n'en a pas et qu'Apple refuse d'en créer un, Control Center réessaie avec son propre Bundle ID, et le .p12 est exporté quand même pour LiveContainer et SideStore."))
                }

                Section {
                    if isLoading {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(T("Lecture des apps installées…")).foregroundStyle(KixouTheme.secondary)
                        }
                    } else if let loadError {
                        Text(T("Apps installées illisibles : %@", String(describing: loadError)))
                            .font(.footnote)
                            .foregroundStyle(KixouTheme.secondary)
                    } else if apps.isEmpty {
                        Text(T("Aucune app installée trouvée. Saisissez le Bundle ID à la main."))
                            .font(.footnote)
                            .foregroundStyle(KixouTheme.secondary)
                    } else {
                        ForEach(apps) { app in
                            Button {
                                bundleID = app.bundleID
                            } label: {
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(app.title)
                                            .foregroundStyle(KixouTheme.text)
                                            .lineLimit(1)
                                        Text(app.bundleID)
                                            .font(.caption)
                                            .foregroundStyle(KixouTheme.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 4)
                                    if bundleID == app.bundleID {
                                        Image(systemName: "checkmark")
                                            .font(.body.weight(.semibold))
                                            .foregroundStyle(KixouTheme.accent)
                                    }
                                }
                            }
                        }
                    }
                } header: {
                    Text(T("Apps installées"))
                } footer: {
                    Text(T("Touchez une app pour utiliser son Bundle ID."))
                }
            }
            .navigationTitle(T("Exporter le certificat"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(T("Annuler")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(T("Exporter")) {
                        onExport(password, bundleID.trimmingCharacters(in: .whitespacesAndNewlines))
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .tint(KixouTheme.accent)
            .task { await loadApps() }
        }
    }

    @MainActor
    private func loadApps() async {
        isLoading = true
        do {
            let inventory = try await Engine.shared.sideloadedAppInventory()
            var choices: [InstalledAppChoice] = []
            for dict in inventory.apps {
                guard let bid = dict["CFBundleIdentifier"] as? String, !bid.isEmpty,
                      !choices.contains(where: { $0.bundleID == bid }) else { continue }
                let name = (dict["CFBundleDisplayName"] as? String) ?? (dict["CFBundleName"] as? String)
                choices.append(InstalledAppChoice(bundleID: bid, name: name))
            }
            apps = choices.sorted {
                $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
        } catch {
            loadError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isLoading = false
    }
}

// MARK: - JIT

@MainActor
struct SideInstallerJITView: View {
    @State private var engine = Engine.shared
    @StateObject private var manager = JITManager()

    var body: some View {
        List {
            if let status = manager.status {
                Section(T("Session")) {
                    Text(status.app.name)
                        .font(.headline)
                    Text(phaseText(status))
                        .font(.footnote)
                        .foregroundStyle(KixouTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if status.preparedBytes > 0 {
                        Text(T("%@ de mémoire JIT préparée", String(describing: ByteCountFormatter.string(fromByteCount: Int64(status.preparedBytes), countStyle: .memory))))
                            .font(.caption)
                            .foregroundStyle(KixouTheme.secondary)
                    }
                    if status.phase == .attached {
                        Button("Quitter \(status.app.name)", role: .destructive) {
                            manager.quit()
                        }
                    }
                }
            }
            Section {
                Button {
                    manager.load()
                } label: {
                    Label(manager.isLoading ? T("Chargement…") : T("Lire les apps compatibles"), systemImage: "arrow.clockwise")
                }
                .disabled(manager.isBusy || manager.isLoading)
                if manager.isPairing {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(T("Préparation du fichier de pairage…")).foregroundStyle(KixouTheme.secondary)
                    }
                }
            } footer: {
                Text(T("Le JIT permet à un émulateur ou à une app de faire tourner du code généré à la volée. Control Center ouvre l'app sous le debugger et reste en arrière-plan pendant qu'elle tourne."))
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
            Section("Apps") {
                if manager.apps.isEmpty {
                    Text(manager.hasLoaded
                         ? T("Aucune app compatible avec le JIT.")
                         : T("Charge la liste des apps installées avec le droit de débogage."))
                        .foregroundStyle(KixouTheme.secondary)
                }
                ForEach(manager.apps) { app in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(app.name)
                                    .font(.body)
                                Text(app.bundleID + (app.version.map { " · v\($0)" } ?? ""))
                                    .font(.caption)
                                    .foregroundStyle(KixouTheme.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer(minLength: 6)
                            if manager.startingBundleID == app.bundleID || manager.status?.app.id == app.id {
                                ProgressView().controlSize(.small)
                            } else {
                                Button(T("Activer")) {
                                    manager.enable(app)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .disabled(manager.isBusy || engine.isRunning)
                            }
                        }
                        Picker(T("Mode"), selection: Binding(get: { manager.mode(for: app) },
                                                         set: { manager.setMode($0, for: app) })) {
                            ForEach(JITMode.allCases) { mode in
                                Text(modeTitle(mode)).tag(mode)
                            }
                        }
                        .pickerStyle(.menu)
                        .disabled(manager.isBusy)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("JIT")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { manager.autoLoad() }
    }

    private func phaseText(_ status: JITManager.Status) -> String {
        switch status.phase {
        case .connecting: return T("Connexion au debugger de l'iPhone…")
        case .launching:  return T("Ouverture de %@…", String(describing: status.app.name))
        case .attaching:  return T("Attachement du debugger…")
        case .attached, .ended:
            return T("Le JIT est actif. Control Center reste attaché pendant que %@ tourne : gardez Control Center en arrière-plan, car le fermer coupe le JIT.", String(describing: status.app.name))
        }
    }

    private func modeTitle(_ mode: JITMode) -> String {
        switch mode {
        case .automatic: return "Automatique"
        case .detach:    return T("Détacher")
        case .universal: return "Universel"
        case .legacy:    return T("Ancien (legacy)")
        case .geode:     return "Geode"
        }
    }
}

// MARK: - Location

@MainActor
struct SideInstallerLocationView: View {
    @State private var engine = Engine.shared
    @StateObject private var manager = LocationManager.shared
    @State private var latitude = ""
    @State private var longitude = ""
    @State private var placeName = ""
    @State private var showRouteImporter = false

    var body: some View {
        Form {
            Section {
                if let simulated = manager.simulated {
                    LabeledContent(T("Position simulée"), value: LocationManager.format(simulated))
                    Button(T("Arrêter la simulation"), role: .destructive) {
                        manager.stop()
                    }
                } else {
                    Text(manager.stage == .ready
                         ? T("Aucune position simulée.")
                         : T("Choisissez une position ci-dessous : la connexion à l'iPhone se prépare toute seule."))
                        .foregroundStyle(KixouTheme.secondary)
                }
                if manager.isBusy || manager.isImportingRoute || manager.isPlanningRoute {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(T("Traitement en cours…")).foregroundStyle(KixouTheme.secondary)
                    }
                }
            } header: {
                Text("Simulation")
            }

            Section(T("Coordonnées")) {
                TextField("Latitude (ex. 48.8566)", text: $latitude)
                    .keyboardType(.numbersAndPunctuation)
                TextField("Longitude (ex. 2.3522)", text: $longitude)
                    .keyboardType(.numbersAndPunctuation)
                Button {
                    simulateTyped()
                } label: {
                    Label(T("Simuler cette position"), systemImage: "location.fill")
                }
                .disabled(!canSimulate || manager.isBusy || manager.isPlayingRoute)
            }

            Section(T("Lieux enregistrés")) {
                if manager.savedPlaces.isEmpty {
                    Text(T("Aucun lieu enregistré."))
                        .foregroundStyle(KixouTheme.secondary)
                }
                ForEach(manager.savedPlaces) { place in
                    HStack(spacing: 10) {
                        Button {
                            manager.simulate(place.coordinate, name: place.name)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(place.name)
                                    .foregroundStyle(KixouTheme.text)
                                Text(Self.coordinateText(place.latitude, place.longitude))
                                    .font(.caption)
                                    .foregroundStyle(KixouTheme.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                        Spacer(minLength: 6)
                        Button(role: .destructive) {
                            manager.deletePlace(place)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }
                HStack {
                    TextField(T("Nom du lieu"), text: $placeName)
                    Button(T("Enregistrer")) {
                        saveTypedPlace()
                    }
                    .disabled(!canSimulate || placeName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }

            Section(T("Itinéraire GPX")) {
                if let route = manager.route {
                    LabeledContent(T("Itinéraire"), value: route.name)
                    Picker(T("Vitesse"), selection: Binding(get: { manager.routeSpeed }, set: { manager.routeSpeed = $0 })) {
                        ForEach(RouteSpeed.allCases) { speed in
                            Text(routeSpeedTitle(speed)).tag(speed)
                        }
                    }
                    if manager.isPlayingRoute && manager.plannedRoute == nil {
                        if let progress = manager.routeProgress {
                            VStack(alignment: .leading, spacing: 4) {
                                ProgressView(value: progress.fraction)
                                Text("\(Int(progress.elapsed)) s / \(Int(progress.duration)) s")
                                    .font(.caption)
                                    .foregroundStyle(KixouTheme.secondary)
                            }
                        }
                        Button(T("Arrêter l'itinéraire"), role: .destructive) {
                            manager.stopRoute()
                        }
                    }
                }
                Button {
                    showRouteImporter = true
                } label: {
                    Label(manager.route == nil ? T("Importer un itinéraire (GPX, KML, JSON…)") : T("Remplacer l'itinéraire"),
                          systemImage: "doc.badge.plus")
                }
                .disabled(manager.isImportingRoute || manager.isPlayingRoute || manager.isBusy)
                .fileImporter(isPresented: $showRouteImporter, allowedContentTypes: UTType.routeFiles, allowsMultipleSelection: false) { result in
                    if case .success(let urls) = result, let url = urls.first {
                        let scoped = url.startAccessingSecurityScopedResource()
                        Task {
                            _ = await manager.importRoute(from: url)
                            if scoped { url.stopAccessingSecurityScopedResource() }
                        }
                    }
                }
                if let route = manager.route, !manager.isPlayingRoute {
                    Button {
                        manager.playRoute()
                    } label: {
                        Label(T("Lancer l'itinéraire"), systemImage: "play.fill")
                    }
                    .disabled(manager.isBusy || manager.isPlayingRoute)
                    Button(T("Retirer l'itinéraire"), role: .destructive) {
                        manager.removeRoute()
                    }
                    .disabled(manager.isBusy)
                    if route.points.count == 1 {
                        Text(T("Ce fichier ne contient qu'un seul point : utilise les coordonnées pour simuler cette position."))
                            .font(.caption)
                            .foregroundStyle(KixouTheme.secondary)
                    }
                }
            }

            Section {
                Toggle(T("Partir de la position actuelle"), isOn: Binding(get: { manager.startsFromDevice }, set: { manager.startsFromDevice = $0 }))
                Picker(T("Déplacement"), selection: Binding(get: { manager.travelMode }, set: { manager.travelMode = $0 })) {
                    ForEach(TravelMode.allCases) { mode in
                        Text(travelModeTitle(mode)).tag(mode)
                    }
                }
                ForEach(manager.stops) { stop in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(stop.name ?? Self.coordinateText(stop.latitude, stop.longitude))
                            if stop.name != nil {
                                Text(Self.coordinateText(stop.latitude, stop.longitude))
                                    .font(.caption)
                                    .foregroundStyle(KixouTheme.secondary)
                            }
                        }
                        Spacer(minLength: 6)
                        Button(role: .destructive) {
                            manager.removeStop(stop)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .disabled(manager.isPlayingRoute)
                    }
                }
                Button {
                    addTypedStop()
                } label: {
                    Label(T("Ajouter les coordonnées comme arrêt"), systemImage: "plus.circle")
                }
                .disabled(!canSimulate)
                Button {
                    manager.planRoute()
                } label: {
                    Label(manager.isPlanningRoute ? T("Calcul du trajet…") : T("Calculer le trajet"), systemImage: "point.topleft.down.to.point.bottomright.curvepath.fill")
                }
                .disabled(!manager.canPlanRoute)
                if let planned = manager.plannedRoute {
                    LabeledContent("Trajet", value: "\(Int(planned.distance)) m · \(LocationView.formatDuration(planned.duration))")
                    if manager.isPlayingPlannedRoute {
                        if let progress = manager.routeProgress {
                            ProgressView(value: progress.fraction)
                            Text("\(Int(progress.elapsed)) s / \(Int(progress.duration)) s")
                                .font(.caption)
                                .foregroundStyle(KixouTheme.secondary)
                        }
                        Button(T("Arrêter le trajet"), role: .destructive) {
                            manager.stopRoute()
                        }
                    } else {
                        Button {
                            manager.playRoute()
                        } label: {
                            Label(T("Lancer le trajet"), systemImage: "play.fill")
                        }
                        .disabled(manager.isBusy || manager.isPlayingRoute)
                    }
                    Button(T("Effacer le trajet"), role: .destructive) {
                        manager.removePlannedRoute()
                    }
                    .disabled(manager.isPlayingRoute)
                }
                if !manager.stops.isEmpty {
                    Button(T("Vider les arrêts"), role: .destructive) {
                        manager.removeAllStops()
                    }
                    .disabled(manager.isPlayingRoute)
                }
            } header: {
                Text(T("Trajet planifié"))
            } footer: {
                Text(T("Le trajet planifié suit les routes (OpenStreetMap) à la vitesse autorisée de chaque portion. Ajoutez au moins deux arrêts pour pouvoir le calculer."))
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
        }
        .navigationTitle("Localisation")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { manager.prepareQuietly() }
    }

    // MARK: Helpers

    private var typedCoordinate: CLLocationCoordinate2D? {
        let lat = Double(latitude.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces))
        let lon = Double(longitude.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces))
        guard let lat, let lon else { return nil }
        let coordinate = CLLocationCoordinate2D(latitude: lat, longitude: lon)
        return LocationManager.isValid(coordinate) ? coordinate : nil
    }

    private var canSimulate: Bool { typedCoordinate != nil }

    private func simulateTyped() {
        guard let coordinate = typedCoordinate else { return }
        manager.simulate(coordinate, name: placeName.trimmingCharacters(in: .whitespaces).isEmpty ? nil : placeName)
    }

    private func saveTypedPlace() {
        guard let coordinate = typedCoordinate else { return }
        let name = placeName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        _ = manager.savePlace(named: name, at: coordinate)
        placeName = ""
    }

    private func addTypedStop() {
        guard let coordinate = typedCoordinate else { return }
        manager.addStop(at: coordinate,
                        name: placeName.trimmingCharacters(in: .whitespaces).isEmpty ? nil : placeName)
    }

    private static func coordinateText(_ latitude: Double, _ longitude: Double) -> String {
        String(format: "%.4f, %.4f", latitude, longitude)
    }

    private func routeSpeedTitle(_ speed: RouteSpeed) -> String {
        switch speed {
        case .recorded: return T("Comme enregistré")
        case .walk:     return T("À pied")
        case .cycle:    return T("À vélo")
        case .drive:    return T("En voiture")
        }
    }

    private func travelModeTitle(_ mode: TravelMode) -> String {
        switch mode {
        case .drive: return "Voiture"
        case .cycle: return T("Vélo")
        case .walk:  return T("À pied")
        }
    }
}

// MARK: - Entitlements

@MainActor
struct SideInstallerEntitlementsView: View {
    @State private var engine = Engine.shared
    @StateObject private var manager = EntitlementsManager()
    @State private var chosen: AppIdentifier?
    @State private var selection: Set<String> = Entitlement.recommendedIDs

    var body: some View {
        List {
            Section {
                Button {
                    manager.loadApps()
                } label: {
                    Label(manager.isWorking ? T("Chargement…") : T("Charger les App ID"), systemImage: "arrow.clockwise")
                }
                .disabled(manager.isBusy)
            } footer: {
                Text(T("Les droits (entitlements) ajoutent des capacités à une app : plus de mémoire, accès aux groupes, etc. Chaque droit est demandé séparément à Apple."))
            }
            if let error = manager.lastError {
                Section {
                    SideMessageCard(text: error)
                    Button("OK") { manager.lastError = nil }
                }
            }
            Section("App ID") {
                if manager.apps.isEmpty {
                    Text(manager.hasLoaded
                         ? T("Aucun App ID sur cette équipe.")
                         : T("Chargez les App ID de votre compte Apple."))
                        .foregroundStyle(KixouTheme.secondary)
                }
                ForEach(manager.apps) { app in
                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            selection = Entitlement.recommendedIDs
                            chosen = app
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(app.displayName)
                                        .foregroundStyle(KixouTheme.text)
                                    Text(app.identifier)
                                        .font(.caption)
                                        .foregroundStyle(KixouTheme.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Spacer()
                                if manager.applyingID == app.id {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "chevron.right")
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(manager.isBusy)
                        if let outcomes = manager.outcomes[app.id], !outcomes.isEmpty {
                            ForEach(outcomes) { outcome in
                                Label(outcome.ok ? T("%@ : activé", String(describing: outcome.name)) : "\(outcome.name) : \(outcome.error)",
                                      systemImage: outcome.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(outcome.ok ? KixouTheme.green : KixouTheme.red)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Droits")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { manager.autoLoad() }
        .sheet(item: Binding(get: { chosen }, set: { if $0 == nil { chosen = nil } })) { app in
            NavigationStack {
                List {
                    ForEach(Entitlement.Group.allCases) { group in
                        Section(group.title) {
                            ForEach(Entitlement.inGroup(group)) { item in
                                Button {
                                    if selection.contains(item.id) {
                                        selection.remove(item.id)
                                    } else {
                                        selection.insert(item.id)
                                    }
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.name)
                                                .foregroundStyle(KixouTheme.text)
                                            if item.recommended {
                                                Text(T("Recommandé pour une app sideloadée"))
                                                    .font(.caption)
                                                    .foregroundStyle(KixouTheme.secondary)
                                            }
                                        }
                                        Spacer()
                                        Image(systemName: selection.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(selection.contains(item.id) ? KixouTheme.accent : KixouTheme.secondary)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .navigationTitle(app.displayName)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(T("Annuler")) { chosen = nil }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(T("Activer")) {
                            let ids = Array(selection)
                            chosen = nil
                            manager.enable(ids, on: app)
                        }
                        .fontWeight(.semibold)
                        .disabled(selection.isEmpty)
                    }
                }
            }
        }
    }
}

// MARK: - Sources

@MainActor
struct SideInstallerSourcesView: View {
    @State private var engine = Engine.shared
    @StateObject private var manager = SourcesManager()
    @ObservedObject private var apps = SideloadedAppsManager.shared
    @State private var newSource = ""

    var body: some View {
        List {
            Section {
                ForEach(manager.urls, id: \.self) { url in
                    sourceRow(url)
                }
                HStack {
                    TextField(T("Adresse d'une source (https://…)"), text: $newSource)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Button(T("Ajouter")) {
                        let text = newSource
                        newSource = ""
                        Task { _ = await manager.add(text) }
                    }
                    .disabled(manager.isAdding || newSource.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if let error = manager.addError {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(KixouTheme.red)
                }
            } header: {
                Text("Sources")
            } footer: {
                Text(T("Une source est un catalogue JSON (format AltStore) qui liste des apps installables. Control Center télécharge l'app choisie, la signe avec votre compte Apple et l'installe."))
            }

            if !manager.openSuggestions.isEmpty {
                Section(T("Sources suggérées")) {
                    ForEach(manager.openSuggestions) { suggestion in
                        Button {
                            Task { _ = await manager.add(suggestion.url.absoluteString) }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(suggestion.name)
                                        .foregroundStyle(KixouTheme.text)
                                    Text(suggestion.developer)
                                        .font(.caption)
                                        .foregroundStyle(KixouTheme.secondary)
                                }
                                Spacer()
                                Image(systemName: "plus.circle")
                                    .foregroundStyle(KixouTheme.accent)
                            }
                        }
                        .disabled(manager.isAdding)
                    }
                }
            }

            Section {
                Button {
                    Task { await manager.refresh() }
                } label: {
                    Label(manager.isRefreshing ? T("Actualisation…") : T("Actualiser les sources"), systemImage: "arrow.clockwise")
                }
                .disabled(manager.isRefreshing)
            }

            Section {
                if listings.isEmpty {
                    Text(manager.isRefreshing ? T("Chargement des catalogues…") : T("Aucune app disponible pour l'instant."))
                        .foregroundStyle(KixouTheme.secondary)
                }
                ForEach(listings) { listing in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(listing.app.name)
                                    .font(.body.weight(.medium))
                                if let dev = listing.app.developerName {
                                    Text(dev)
                                        .font(.caption)
                                        .foregroundStyle(KixouTheme.secondary)
                                }
                                Text("\(listing.sourceName) · v\(listing.app.latest?.version ?? "?")"
                                     + (listing.installedVersion.map { T(" · installée v%@", String(describing: $0)) } ?? ""))
                                    .font(.caption)
                                    .foregroundStyle(KixouTheme.secondary)
                                    .lineLimit(2)
                            }
                            Spacer(minLength: 6)
                            if let version = listing.app.latest {
                                Button(listing.hasUpdate ? T("Mettre à jour") : T("Installer")) {
                                    manager.install(version, of: listing.app)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .disabled(engine.isRunning)
                            }
                        }
                        if let notes = listing.app.latest?.notes, !notes.isEmpty {
                            Text(notes)
                                .font(.caption)
                                .foregroundStyle(KixouTheme.secondary)
                                .lineLimit(3)
                        }
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text(T("Apps disponibles"))
            } footer: {
                Text(T("Toucher « Installer » prépare le lien de téléchargement : accepte-le dans l'écran d'installation pour lancer l'installation."))
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Sources")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            apps.autoLoad()
            await manager.refreshMissing()
        }
    }

    private var listings: [SourceListing] {
        manager.listings(installed: apps.entries)
    }

    @ViewBuilder
    private func sourceRow(_ url: URL) -> some View {
        let state = manager.states[url]
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(sourceName(url, state))
                        .font(.body)
                    Text(url.absoluteString)
                        .font(.caption)
                        .foregroundStyle(KixouTheme.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 6)
                switch state {
                case .loading?:
                    ProgressView().controlSize(.small)
                case .failed?:
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(KixouTheme.orange)
                default:
                    EmptyView()
                }
                if !manager.isBuiltIn(url) {
                    Button(role: .destructive) {
                        manager.remove(url)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                }
            }
            if case .failed(let message)? = state {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(KixouTheme.orange)
            }
        }
    }

    private func sourceName(_ url: URL, _ state: SourcesManager.SourceState?) -> String {
        if case .loaded(let source)? = state {
            return SourcesManager.name(of: source, at: url)
        }
        return url.host ?? url.absoluteString
    }
}

// MARK: - Side by Side

@MainActor
struct SideInstallerSideBySideView: View {
    @State private var engine = Engine.shared
    @StateObject private var manager = SideBySideManager()
    @State private var showIPAImporter = false

    var body: some View {
        Form {
            whatSection
            targetSection
            accountSection
            runSection
        }
        .navigationTitle("Side by Side")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear {
            if !manager.isRunning {
                manager.signOut()
            }
        }
    }

    // MARK: What

    @ViewBuilder
    private var whatSection: some View {
        Section {
            Picker(T("App à installer"), selection: Binding(get: { manager.app }, set: { newApp in
                manager.app = newApp
                // Keep the channel on one the new app offers.
                let offered = newApp.source?.channels(stableReleased: true) ?? ReleaseChannel.allCases
                if !offered.contains(manager.channel) {
                    manager.channel = offered.first ?? .stable
                }
            })) {
                ForEach(SideBySideApp.builtIn + [.custom]) { app in
                    Text(appName(app)).tag(app)
                }
            }
            .disabled(manager.isRunning)
            if manager.app == .custom {
                if let custom = manager.customIPA {
                    LabeledContent(T("IPA choisi"), value: custom.name + (custom.version.map { " (v\($0))" } ?? ""))
                }
                Button {
                    showIPAImporter = true
                } label: {
                    Label(manager.isImportingIPA ? T("Import en cours…") : T("Choisir un .ipa"), systemImage: "folder")
                }
                .disabled(manager.isRunning || manager.isImportingIPA)
                .fileImporter(isPresented: $showIPAImporter, allowedContentTypes: [.ipa], allowsMultipleSelection: false) { result in
                    if case .success(let urls) = result, let url = urls.first {
                        Task { await manager.importCustomIPA(from: url) }
                    }
                }
                if let error = manager.importError {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(KixouTheme.red)
                }
            }
            if let source = manager.app.source, source != .custom, source.channels(stableReleased: true).count > 1 {
                Picker(T("Canal"), selection: Binding(get: { manager.channel }, set: { manager.channel = $0 })) {
                    Text(verbatim: "Stable").tag(ReleaseChannel.stable)
                    Text(verbatim: "Nightly").tag(ReleaseChannel.nightly)
                }
                .pickerStyle(.segmented)
                .disabled(manager.isRunning)
            }
        } header: {
            Text(T("App à installer sur son iPhone"))
        } footer: {
            Text(T("Side by Side installe une app sur un autre iPhone du même réseau Wi-Fi, avec votre compte Apple : SideStore, LiveContainer, AltStore ou un IPA de votre choix (par exemple Kixou Control Center)."))
        }
    }

    // MARK: Target

    private var targetSection: some View {
        Section(T("Son iPhone")) {
            Toggle(T("Je connais son adresse IP"),
                   isOn: Binding(get: { manager.knowsAddress }, set: { manager.knowsAddress = $0 }))
                .disabled(manager.isRunning)
            if manager.knowsAddress {
                TextField(T("Adresse IP (ex. 192.168.1.42)"),
                          text: Binding(get: { manager.targetIP }, set: { manager.targetIP = $0 }))
                    .keyboardType(.numbersAndPunctuation)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .disabled(manager.isRunning)
                if let problem = manager.addressProblem {
                    Text(problem)
                        .font(.footnote)
                        .foregroundStyle(KixouTheme.red)
                }
            } else {
                Text(T("Sans adresse, son iPhone se pairera depuis ses réglages (Mode développeur › Pairage)."))
                    .font(.caption)
                    .foregroundStyle(KixouTheme.secondary)
            }
        }
    }

    // MARK: Account

    @ViewBuilder
    private var accountSection: some View {
        let saved = AccountStore.shared.active
        Section {
            if let saved {
                Toggle(T("Utiliser le compte enregistré (%@)", String(describing: saved.normalized)),
                       isOn: Binding(get: { manager.usesSavedAccount }, set: { manager.usesSavedAccount = $0 }))
                    .disabled(manager.isRunning)
            }
            if !manager.usesSavedAccount || saved == nil {
                TextField(T("Identifiant Apple"),
                          text: Binding(get: { manager.appleID }, set: { manager.appleID = $0 }))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.emailAddress)
                    .disabled(manager.isRunning)
                SecureField(T("Mot de passe"),
                            text: Binding(get: { manager.password }, set: { manager.password = $0 }))
                    .disabled(manager.isRunning)
            }
        } header: {
            Text(T("Compte Apple qui signe"))
        } footer: {
            Text(T("Les identifiants saisis ici ne sont pas enregistrés : ils servent uniquement à cette installation. La double authentification peut être demandée sur son iPhone."))
        }
    }

    // MARK: Run

    @ViewBuilder
    private var runSection: some View {
        Section("Installation") {
            if manager.isRunning {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: manager.overallProgress)
                    Text("\(Int(manager.overallProgress * 100)) %")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(KixouTheme.secondary)
                }
                ForEach(manager.runSteps) { step in
                    let state = manager.stepStates[step] ?? .pending
                    HStack(spacing: 10) {
                        SideStepIcon(state: state)
                        Text(step.title(for: manager.runApp))
                            .font(.subheadline)
                            .foregroundStyle(state == .pending ? KixouTheme.secondary : KixouTheme.text)
                        Spacer(minLength: 0)
                    }
                }
                if let summary = manager.targetSummary {
                    LabeledContent(T("Appareil cible"), value: summary)
                }
                if manager.waitingForTrust {
                    SideMessageCard(text: T("Confirmez la demande de confiance (Trust) qui s'affiche sur son iPhone."),
                                    systemImage: "hand.raised.fill", tint: KixouTheme.orange)
                }
                if manager.pairingInSettings {
                    if let pin = manager.pairingPIN {
                        Text(pin)
                            .font(.system(size: 34, weight: .bold, design: .monospaced))
                            .frame(maxWidth: .infinity)
                            .multilineTextAlignment(.center)
                            .textSelection(.enabled)
                    }
                    Text(T("Sur son iPhone : Réglages › Confidentialité et sécurité › Mode développeur › Pairage, puis choisissez cet appareil et saisissez le code affiché ici."))
                        .font(.footnote)
                        .foregroundStyle(KixouTheme.secondary)
                }
                Button(T("Annuler"), role: .cancel) {
                    manager.cancel()
                }
                .disabled(manager.isCancelling)
            } else {
                if manager.finished {
                    SideMessageCard(text: T("%@ est installé sur son iPhone.", String(describing: manager.installedAppName ?? manager.runName)),
                                    systemImage: "checkmark.circle.fill", tint: KixouTheme.green)
                }
                if let error = manager.lastError {
                    SideMessageCard(text: error)
                    Button(T("Modifier les réglages")) {
                        manager.editDetails()
                    }
                }
                if let left = manager.pairingLeftOutOn {
                    Text(T("Son iPhone (iOS %@) a besoin d'un fichier de pairage créé sur ordinateur pour que l'app se connecte sans câble.", String(describing: left)))
                        .font(.footnote)
                        .foregroundStyle(KixouTheme.secondary)
                }
                Button {
                    manager.start()
                } label: {
                    HStack {
                        Image(systemName: "arrow.down.app")
                        Text(manager.finished || manager.lastError != nil ? T("Réessayer") : T("Installer sur son iPhone"))
                    }
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!manager.hasCredentials || manager.addressProblem != nil)
                if manager.finished {
                    Button(T("Installer une autre app")) {
                        manager.installAnother()
                    }
                    Button(T("Terminer et effacer les identifiants"), role: .destructive) {
                        manager.finishAndReset()
                    }
                }
                if manager.remembersTheirIPhone && !manager.finished {
                    Button(T("Oublier son iPhone et les identifiants"), role: .destructive) {
                        manager.clear()
                    }
                }
            }
        }
    }

    private func appName(_ app: SideBySideApp) -> String {
        switch app {
        case .sideInstaller:  return "Control Center"
        case .sideStore:      return "SideStore"
        case .liveContainer:  return "LiveContainer + SideStore"
        case .altStore:       return "AltStore"
        case .custom:         return T("IPA personnalisé")
        }
    }
}
