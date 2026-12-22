import Foundation

/// Drives the Pairing tab: generate the pairing file, export it, and write it
/// into a chosen installed app. Only UI state lives here — the shared `Engine`
/// owns the device connection and serializes the work.
///
/// One for the app, so the JIT page generates a missing pairing file with the
/// same popups as this page (`generateForPage`).
@MainActor
final class PairingManager: ObservableObject {

    static let shared = PairingManager()

    private init() {}

    // Pairing file state, for the status pill and the Export button.
    @Published private(set) var pairingFileExists = false
    @Published private(set) var pairingFileSize = 0
    @Published private(set) var pairingFileDate: Date?

    // In-flight flags.
    @Published private(set) var isGenerating = false
    @Published private(set) var isScanning = false
    /// `id` (bundle id) of the target currently being written, if any.
    @Published private(set) var installingTargetID: String?
    /// True while writing into every scanned target at once.
    @Published private(set) var isInstallingAll = false

    // Results.
    @Published private(set) var targets: [InstalledPairingTarget] = []
    /// True once a scan has completed, for the "no apps found" empty state.
    @Published private(set) var hasScanned = false
    @Published var lastError: String?
    @Published var lastSuccess: String?
    /// Nom du fichier de pairage déposé dans Fichiers › Control Center et
    /// importé tout seul depuis le lancement, s'il y en a un.
    @Published private(set) var autoImportedName: String?

    /// Vrai pendant la recherche d'un fichier de pairage dans Documents.
    private var isAutoImporting = false

    private var engine: Engine { Engine.shared }

    /// Limits `autoScan` to one attempt per pairing file, so reopening the page
    /// doesn't rescan or retry a failed scan.
    private var didAutoScan = false

    /// Any operation in flight, which disables the controls.
    var isBusy: Bool {
        isGenerating || isScanning || isInstallingAll || installingTargetID != nil || engine.isImportingPairing
    }

    /// File for the Export share sheet: the merged file (readable by all
    /// supported apps) when it exists, otherwise the pairing file in use copied
    /// under a readable name.
    var exportURL: URL? {
        guard pairingFileExists else { return nil }
        return exportFileURL()
    }

    // MARK: - Actions

    /// Re-stat the pairing file, cheap enough to call whenever the tab appears.
    /// Also hands the pairing file to the built-in SideStore (so its onboarding
    /// and launch find it) and looks for a file dropped in Documents.
    func refresh(scheduleAutoImport: Bool = true) {
        let path = PairingController.pairingFilePath()
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        let size = (attrs?[.size] as? Int) ?? 0
        pairingFileExists = FileManager.default.fileExists(atPath: path) && size > 0
        pairingFileSize = size
        pairingFileDate = attrs?[.modificationDate] as? Date
        // Le SideStore intégré doit toujours avoir le même pairage que Control
        // Center : sans effet s'il est absent ou déjà à jour.
        _ = BuiltInSideStorePairing.sync()
        if scheduleAutoImport {
            scheduleAutoImport()
        }
    }

    // MARK: - Export

    /// Fichier prêt à partager (feuille de partage, Fichiers) : le fusionné
    /// (RPPairing + lockdown) s'il existe, sinon le fichier en cours copié sous
    /// un nom lisible par les autres apps.
    func exportFileURL() -> URL? {
        let source: URL
        if let merged = CompositePairingFile.existingPath() {
            source = URL(fileURLWithPath: merged)
        } else {
            let path = PairingController.pairingFilePath()
            let size = ((try? FileManager.default.attributesOfItem(atPath: path)[.size]) as? Int) ?? 0
            guard FileManager.default.fileExists(atPath: path), size > 0 else { return nil }
            source = URL(fileURLWithPath: path)
        }
        // Un fichier complet prend le nom générique pairingFile.plist ; un
        // RPPairing seul prend celui que SideStore et StikDebug reconnaissent.
        let kind = PairingFileKind.of(path: source.path)
        let name = kind.hasLockdown ? "pairingFile.plist" : "ALTPairingFile.mobiledevicepairing"
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("PairingExport", isDirectory: true)
        let destination = folder.appendingPathComponent(name)
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            if fm.fileExists(atPath: destination.path) {
                try fm.removeItem(at: destination)
            }
            try fm.copyItem(at: source, to: destination)
            return destination
        } catch {
            return source
        }
    }

    // MARK: - Import automatique

    /// Empreinte (taille + date + contenu) de chaque fichier de Documents déjà
    /// examiné, pour ne pas le réimporter à chaque passage.
    private static let autoImportLedgerKey = "pairingAutoImportedFiles"
    /// Extensions qui peuvent être un fichier de pairage.
    private static let autoImportExtensions: Set<String> = ["mobiledevicepairing", "mobiledevicepair", "plist", "xml"]
    /// Un fichier de pairage pèse quelques Ko ; au-delà, ce n'en est pas un.
    private static let autoImportMaxBytes = 1 << 20

    /// Lance la détection d'un fichier de pairage déposé dans Fichiers ›
    /// Control Center, sans bloquer l'appelant.
    private func scheduleAutoImport() {
        guard !isAutoImporting else { return }
        Task { self.autoImportFromDocumentsIfNeeded() }
    }

    /// Regarde dans Fichiers › Control Center (Documents) si l'utilisateur y a
    /// déposé un fichier de pairage. Le plus récent des fichiers utilisables,
    /// jamais examiné et plus récent que le pairage en cours (ou sans pairage
    /// en cours) est importé tout seul, puis copié dans le SideStore intégré
    /// par `refresh()`. Le fichier déposé n'est pas supprimé.
    @MainActor
    func autoImportFromDocumentsIfNeeded() {
        guard !isAutoImporting else { return }
        isAutoImporting = true
        defer { isAutoImporting = false }
        guard !isGenerating, !engine.isRunning, !engine.isImportingPairing else { return }
        let fm = FileManager.default
        let docs = IPALibrary.documentsDir
        guard let urls = try? fm.contentsOfDirectory(
            at: docs,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]) else { return }
        let currentURL = URL(fileURLWithPath: PairingController.pairingFilePath())
        let currentPath = currentURL.standardizedFileURL.path
        let currentDate = ((try? fm.attributesOfItem(atPath: currentPath)[.modificationDate]) as? Date)
        let currentData = try? Data(contentsOf: currentURL)
        var ledger = (UserDefaults.standard.dictionary(forKey: Self.autoImportLedgerKey) as? [String: String]) ?? [:]
        // Un candidat à importer : le plus récent de ceux trouvés.
        var best: (name: String, data: Data, fingerprint: String, modified: Date)?
        for url in urls.sorted(by: { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }) {
            let ext = url.pathExtension.lowercased()
            guard Self.autoImportExtensions.contains(ext) else { continue }
            guard url.standardizedFileURL.path != currentPath else { continue }
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else { continue }
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = values?.fileSize ?? 0
            guard size > 0, size <= Self.autoImportMaxBytes else { continue }
            let modified = values?.contentModificationDate ?? .distantPast
            let name = url.lastPathComponent
            guard let data = try? Data(contentsOf: url),
                  PairingFileKind.of(data: data).isUsable else { continue }
            // Taille, date et contenu : un fichier remplacé dans la même
            // seconde par un autre de même taille n'est pas pris pour l'ancien.
            let fingerprint = "\(size)@\(Int(modified.timeIntervalSince1970))#\(Self.shortContentHash(data))"
            guard ledger[name] != fingerprint else { continue }
            // Déjà le pairage en cours : rien à importer.
            if let currentData, currentData == data {
                ledger[name] = fingerprint
                continue
            }
            // Un pairage plus récent que le fichier déposé reste en place.
            if let currentDate, currentDate >= modified {
                ledger[name] = fingerprint
                engine.log("Pairing: \(name) in Documents is older than the pairing file in use — left alone.")
                continue
            }
            // Un seul fichier par passage : le plus récent.
            if best.map({ modified > $0.modified }) ?? true {
                best = (name, data, fingerprint, modified)
            }
        }
        var adopted: String?
        if let best {
            do {
                try engine.importPairingFile(data: best.data, name: best.name)
                ledger[best.name] = best.fingerprint
                adopted = best.name
            } catch {
                engine.log("⚠️ Pairing: couldn't import \(best.name) from Documents (\(error.localizedDescription)).")
            }
        }
        UserDefaults.standard.set(ledger, forKey: Self.autoImportLedgerKey)
        if let adopted {
            autoImportedName = adopted
            engine.log("Pairing: \(adopted) found in Documents and imported automatically.")
            lastSuccess = L("Pairing file detected and imported: %@.", adopted)
            refresh(scheduleAutoImport: false)
        }
    }

    /// Empreinte courte du contenu (FNV-1a 64 bits), pour distinguer deux
    /// fichiers de même nom, même taille et même date.
    private static func shortContentHash(_ data: Data) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in data {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 16)
    }

    /// Run the RPPairing host for a fresh pairing file, showing the PIN through
    /// `Engine.pairingPIN`. Drops the device link, which a re-pair invalidates.
    func generate() {
        guard !isBusy else { return }
        lastError = nil
        lastSuccess = nil
        isGenerating = true
        Task {
            do {
                try await MobileDataMode.shared.run(.pairing) { try await pairThisDevice() }
                lastSuccess = L("Pairing file ready. You can export it or install it into an app below.")
            } catch is CancellationError {
                // User backed out — no error banner.
            } catch {
                lastError = message(error)
            }
            refresh()
            isGenerating = false
        }
    }

    /// Makes a pairing file made elsewhere (idevice_pair, iLoader, another
    /// iPhone's export) the one in use, as the Install tab's import does, with
    /// this page's popups.
    func importFile(from url: URL) {
        guard !isBusy, !engine.isRunning else { return }
        lastError = nil
        lastSuccess = nil
        Task {
            await engine.importPairingFile(from: url)
            refresh()
            if let error = engine.lastError {
                // Shown here, and not left for the Install tab as well.
                engine.lastError = nil
                lastError = error
                return
            }
            targets = []
            hasScanned = false
            // Allow an auto-scan again for the new pairing file.
            didAutoScan = false
            lastSuccess = L("Pairing file ready. You can export it or install it into an app below.")
        }
    }

    /// Generates the pairing file for another page that can't go on without
    /// one (JIT), with the same popups as Generate. That page reports how it
    /// went. Throws `CancellationError` when the popups are closed.
    func generateForPage() async throws {
        // A new pairing drops the device link, which an install may be using.
        guard !engine.isRunning else {
            throw EngineError.message(ErrorHelp.explained(L("An install is already running. Wait for it to finish, then try again.")))
        }
        guard !isBusy else { throw PairingController.PairingError.busy }
        isGenerating = true
        defer {
            refresh()
            isGenerating = false
        }
        try await pairThisDevice()
    }

    /// Pairs this iPhone with itself while `isGenerating` holds up the code and
    /// the steps for Settings.
    private func pairThisDevice() async throws {
        // On mobile data alone, Mobile Data Mode can try pairing in Airplane
        // Mode, as the connections after it need.
        if NetworkStatus.links().mobileDataOnly {
            try await MobileDataMode.shared.prepareNewTunnel(forPairing: true)
            MobileDataMode.shared.dialEnded(opened: false)
        }
        _ = try await PairingController.shared.startAndWait()
        engine.connection.disconnect()
        targets = []
        hasScanned = false
        // Allow an auto-scan again for the new pairing file.
        didAutoScan = false
    }

    // MARK: - Popups

    /// One of this page's popups; they stack in this order. Each carries what
    /// it shows, so it keeps its content while it closes.
    enum Popup: Hashable {
        /// The code Settings asks for while the file is generated.
        case pairingCode(String)
        /// How to pair from Settings, while the file is generated.
        case pairInSettings
        case error(String)
        case success(String)
    }

    /// The popups up now, top to bottom.
    var popups: [Popup] {
        var shown: [Popup] = []
        if isGenerating {
            if let pin = engine.pairingPIN { shown.append(.pairingCode(pin)) }
            shown.append(.pairInSettings)
        }
        if let lastError { shown.append(.error(lastError)) }
        if let lastSuccess { shown.append(.success(lastSuccess)) }
        return shown
    }

    /// True for a popup generating waits on: closing it stops pairing.
    func blocks(_ popup: Popup) -> Bool {
        switch popup {
        case .pairingCode, .pairInSettings: return isGenerating
        case .error, .success:              return false
        }
    }

    /// Closes one popup. Generating can't go on without the pairing steps or
    /// the code, so closing either stops it, and both go.
    func closePopup(_ popup: Popup) {
        if blocks(popup) {
            PairingController.shared.softCancel()
            engine.pairingPIN = nil
            return
        }
        switch popup {
        case .error:                        lastError = nil
        case .success:                      lastSuccess = nil
        case .pairingCode, .pairInSettings: break
        }
    }

    /// Scans automatically when the tunnel is up and a pairing file exists.
    /// Does nothing otherwise.
    func autoScan() {
        // Refresh first, since the status poll only runs every 2 seconds.
        engine.refreshNetworkStatus()
        guard !didAutoScan, !hasScanned, !isBusy, !engine.isRunning,
              engine.vpnConnected, pairingFileExists else { return }
        // On mobile data alone a scan needs Mobile Data Mode, which only asks
        // when the user taps Scan, unless its tunnel is still open.
        guard !NetworkStatus.links().mobileDataOnly || MobileDataMode.shared.mayHaveOpenTunnel else { return }
        didAutoScan = true
        scan()
    }

    /// Connect over the loopback tunnel and list the supported apps on device.
    func scan() {
        guard !isBusy else { return }
        lastError = nil
        isScanning = true
        Task {
            do {
                targets = try await MobileDataMode.shared.run(.pairing) {
                    try await engine.installedPairingTargets()
                }
                hasScanned = true
            } catch is CancellationError {
                // Mobile Data Mode's popup was closed: nothing to report.
            } catch {
                lastError = message(error)
            }
            isScanning = false
        }
    }

    /// Write the pairing file into one installed target app.
    func install(into target: InstalledPairingTarget) {
        guard !isBusy else { return }
        lastError = nil
        lastSuccess = nil
        installingTargetID = target.id
        Task {
            do {
                try await MobileDataMode.shared.run(.pairing) {
                    try await engine.installPairing(into: target)
                }
                lastSuccess = L("Pairing file installed into %@.", target.name)
            } catch is CancellationError {
                // Mobile Data Mode's popup was closed: nothing to report.
            } catch {
                lastError = message(error)
            }
            installingTargetID = nil
        }
    }

    /// Write the pairing file into every scanned target, as iLoader's
    /// "Place In All Apps" does.
    func installIntoAll() {
        guard !isBusy, !targets.isEmpty else { return }
        lastError = nil
        lastSuccess = nil
        isInstallingAll = true
        let all = targets
        Task {
            do {
                try await MobileDataMode.shared.run(.pairing) {
                    try await engine.installPairing(intoAll: all)
                }
                lastSuccess = all.count == 1
                    ? L("Pairing file installed into %@.", all[0].name)
                    : L("Pairing file installed into all %d apps.", all.count)
            } catch is CancellationError {
                // Mobile Data Mode's popup was closed: nothing to report.
            } catch {
                lastError = message(error)
            }
            isInstallingAll = false
        }
    }

    // MARK: - Helpers

    /// Human-readable pairing-file size, e.g. "2 KB".
    var pairingFileSizeText: String {
        ByteCountFormatter.string(fromByteCount: Int64(pairingFileSize), countStyle: .file)
    }

    private func message(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? String(describing: error)
    }
}
