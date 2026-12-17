import SwiftUI

/// Apply: preflight checks, Find My attestation (and the iOS 27 bootloop
/// risk acceptance), then the on-device restore engine:
///
/// - iOS 27+: full backup → payload → modify → restore → restart.
/// - iOS 26 and below: partial (sparse) restore, no wipe.
///
/// Nothing here is a preview: progress comes from the engine's
/// `RestoreProgress` ticks, and success is only reported when the device
/// confirms. Cancel really stops the run (Swift task cancelled, engine
/// cancel flag set, device socket closed).
struct WorkSlopApplyView: View {
    @EnvironmentObject private var status: StatusStore
    @EnvironmentObject private var selection: SelectionStore
    @EnvironmentObject private var iconStage: IconStage

    @State private var findMyOff = false
    @State private var riskAccepted = false
    @State private var backupPassword = ""
    @State private var running = false
    @State private var cancelling = false
    @State private var progress: RestoreProgress?
    @State private var logLines: [String] = []
    @State private var lastLoggedPercent = -1
    @State private var result: ApplyResult?
    @State private var showRestartSheet = false
    /// The live run's task, stored so Cancel can really stop it.
    @State private var applyTask: Task<Void, Never>?
    @State private var didAppear = false

    private enum ApplyResult {
        case succeeded
        case failed(String)
        /// Cancelled before the device was written: nothing changed.
        case cancelled(phaseName: String)
        /// Cancelled while the restore push was in flight: the device
        /// may hold partial changes — re-running Apply completes them.
        case cancelledDuringRestore(phaseName: String)
    }

    /// The iOS 27 full method needs the explicit bootloop-risk acceptance;
    /// the engine fail-closes without it.
    private var needsRiskAcceptance: Bool {
        DeviceInfo.iosVersion.major >= 27
    }

    /// Custom icons with a bundle ID count as staged: they ride the same
    /// restore payload, so icons alone are enough to enable Apply.
    private var hasStagedIcons: Bool {
        iconStage.entries.contains { !$0.bundleID.isEmpty }
    }

    /// Feature IDs sent to the engine: the toggled tweaks plus "custom-icons"
    /// when icons are staged (injected into the request only, never persisted).
    private var effectiveStaged: Set<String> {
        var ids = selection.staged
        if hasStagedIcons { ids.insert("custom-icons") }
        return ids
    }

    private var canStart: Bool {
        status.unlocked && !effectiveStaged.isEmpty && findMyOff
            && (!needsRiskAcceptance || riskAccepted) && !running
    }

    private var routeText: String {
        let major = DeviceInfo.iosVersion.major
        if major >= 27 {
            return "Cet iPhone tourne sur iOS \(major) : sauvegarde complète → payload → modification → restauration, puis redémarrage."
        }
        return "Cet iPhone tourne sur iOS \(major) : restauration partielle (sparse), sans effacement."
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                preflightCard
                attestCard
                actionCard
                if let progress {
                    progressCard(progress)
                }
                if let result {
                    resultCard(result)
                }
                if !logLines.isEmpty {
                    logCard
                }
                notes
            }
            .padding(.horizontal, KixouTheme.gutter)
            .padding(.top, KixouSpace.xs)
            .padding(.bottom, KixouSpace.xxl)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(KixouBackground())
        .navigationTitle("Appliquer")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showRestartSheet) {
            restartSheet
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
    }

    // MARK: - Preflight

    private var preflightCard: some View {
        KixouCard(title: "Contrôles avant application",
                  icon: "checklist",
                  badge: canStart ? "PRÊT" : "À COMPLÉTER",
                  badgeTone: canStart ? .green : .orange) {
            VStack(alignment: .leading, spacing: KixouSpace.s) {
                WorkSlopCheckRow(title: "Tweaks préparés",
                                 ok: !effectiveStaged.isEmpty,
                                 detail: "\(selection.staged.count + (hasStagedIcons ? 1 : 0))")
                WorkSlopCheckRow(title: "Fichier d'appairage",
                                 ok: status.pairingImported,
                                 detail: status.pairingImported ? "OK" : "Absent")
                WorkSlopCheckRow(title: "Tunnel VPN",
                                 ok: status.vpnDetected,
                                 detail: status.vpnDetected ? "Détecté" : "Absent")
                WorkSlopCheckRow(title: "Appareil",
                                 ok: true,
                                 detail: "iOS \(DeviceInfoEx.fullVersion)",
                                 info: true)
                WorkSlopCheckRow(title: "Méthode",
                                 ok: true,
                                 detail: DeviceInfo.iosVersion.major >= 27 ? "Complète" : "Partielle",
                                 info: true)
                Text(routeText)
                    .font(KixouType.note)
                    .foregroundStyle(KixouTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Attestations

    private var attestCard: some View {
        KixouCard(title: "Attestations", icon: "checkmark.shield") {
            VStack(alignment: .leading, spacing: KixouSpace.s) {
                ToggleRow(title: "Localiser mon iPhone désactivé",
                          subtitle: "Désactive Localiser (Réglages → [ton nom] → Localiser → Localiser mon iPhone) avant d'appliquer, puis réactive-le après.",
                          isOn: $findMyOff)
                if needsRiskAcceptance {
                    WorkSlopDivider()
                    ToggleRow(title: "J'accepte le risque de bootloop",
                              subtitle: "Sur iOS 27, appliquer des tweaks est expérimental : l'iPhone peut rester bloqué sur le logo Apple. Rien n'est écrit sans cette acceptation.",
                              isOn: $riskAccepted,
                              danger: true)
                }
                WorkSlopDivider()
                VStack(alignment: .leading, spacing: 5) {
                    Text("MOT DE PASSE DE SAUVEGARDE (OPTIONNEL)")
                        .font(KixouType.micro)
                        .tracking(1.1)
                        .foregroundStyle(KixouTheme.muted)
                    SecureField("Requis si la sauvegarde est chiffrée", text: $backupPassword)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(KixouTheme.text)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(.horizontal, 12)
                        .frame(minHeight: 42)
                        .background(KixouTheme.cardRaised,
                                    in: RoundedRectangle(cornerRadius: KixouTheme.controlRadius, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: KixouTheme.controlRadius, style: .continuous)
                                .strokeBorder(KixouTheme.stroke, lineWidth: 1)
                        }
                    Text("Jamais enregistré : le mot de passe ne sert qu'à cette exécution.")
                        .font(KixouType.note)
                        .foregroundStyle(KixouTheme.muted)
                }
            }
        }
        // Attestations and password are locked while a run is in flight:
        // the request already captured them, changes would be misleading.
        .disabled(running || cancelling)
        .opacity(running || cancelling ? 0.6 : 1)
    }

    // MARK: - Action

    private var actionCard: some View {
        KixouCard(title: "Exécution", icon: "play.circle") {
            VStack(alignment: .leading, spacing: KixouSpace.m) {
                ActionButton(title: running ? "Application en cours…" : "Appliquer maintenant",
                             icon: "play.fill",
                             tone: .cyan) {
                    startApply()
                }
                .disabled(!canStart || running)
                .opacity((!canStart || running) ? 0.5 : 1)

                if running {
                    ActionButton(title: cancelling ? "Annulation…" : "Annuler",
                                 icon: "stop.fill",
                                 tone: .red,
                                 filled: false) {
                        cancelApply()
                    }
                    .disabled(cancelling)
                    .opacity(cancelling ? 0.5 : 1)
                }

                NavigationLink {
                    WorkSlopSetupGuideView()
                } label: {
                    KixouLinkRow(title: "Guide de configuration",
                                 subtitle: "Tunnel VPN (LocalDevVPN) + fichier d'appairage",
                                 icon: "book.fill")
                }
                .buttonStyle(KixouPressStyle())

                Text("Annuler arrête réellement l'exécution : la tâche est annulée, les connexions à l'appareil sont fermées et rien ne continue en arrière-plan. Si tu annules pendant la restauration, relance Appliquer pour terminer les changements.")
                    .font(KixouType.note)
                    .foregroundStyle(KixouTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Progress / result / log

    private func progressCard(_ p: RestoreProgress) -> some View {
        let pct = Int(min(1, max(0, p.fraction)) * 100)
        return KixouCard(title: "Progression",
                         icon: "hourglass",
                         badge: "\(pct) %",
                         badgeTone: .cyan) {
            VStack(alignment: .leading, spacing: KixouSpace.s) {
                Text(WorkSlopText.phaseLabel(p.phase))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(KixouTheme.text)
                ProgressView(value: min(1, max(0, p.fraction)))
                    .tint(KixouTheme.accent)
                HStack(alignment: .top) {
                    Text("Étape en cours : \(WorkSlopText.phaseLabel(p.phase))")
                        .font(KixouType.note)
                        .foregroundStyle(KixouTheme.muted)
                        .lineLimit(2)
                    Spacer(minLength: 8)
                    Text("\(pct) %")
                        .font(KixouType.mono(11))
                        .foregroundStyle(KixouTheme.accent)
                }
            }
        }
    }

    @ViewBuilder
    private func resultCard(_ r: ApplyResult) -> some View {
        switch r {
        case .succeeded:
            KixouCard(title: "Résultat", icon: "checkmark.circle", badge: "TERMINÉ", badgeTone: .green) {
                Text(successText)
                    .font(.system(size: 13))
                    .foregroundStyle(KixouTheme.green)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .failed(let message):
            KixouCard(title: "Résultat", icon: "xmark.circle", badge: "ÉCHEC", badgeTone: .red) {
                Text(message)
                    .font(.system(size: 13))
                    .foregroundStyle(KixouTheme.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .cancelled(let phaseName):
            KixouCard(title: "Résultat", icon: "stop.circle", badge: "ANNULÉ", badgeTone: .orange) {
                Text("Annulé pendant « \(phaseName) » — avant toute écriture sur l'appareil. Rien n'a changé.")
                    .font(.system(size: 13))
                    .foregroundStyle(KixouTheme.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .cancelledDuringRestore(let phaseName):
            KixouCard(title: "Résultat", icon: "exclamationmark.triangle", badge: "ANNULÉ", badgeTone: .orange) {
                Text("Annulé pendant « \(phaseName) » : la restauration ou le redémarrage était engagé, l'appareil peut déjà contenir des changements partiels. Après le retour de l'iPhone, relance Appliquer pour terminer.")
                    .font(.system(size: 13))
                    .foregroundStyle(KixouTheme.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// iOS 27 runs the full method, whose last phase reboots the iPhone by
    /// itself (the app closes with the reboot). iOS 16–26 partial restore
    /// never reboots: the user restarts by hand.
    private var usesFullRoute: Bool {
        DeviceInfo.iosVersion.major >= 27
    }

    private var successText: String {
        if usesFullRoute {
            return "Toutes les phases sont confirmées par l'appareil, redémarrage compris. L'iPhone redémarre tout seul : l'app se ferme et tes changements seront là au retour. S'il reste sur le logo Apple, force le redémarrage (Volume +, Volume −, maintien du bouton latéral)."
        }
        return "Toutes les phases sont confirmées par l'appareil. Redémarre maintenant l'iPhone pour que SpringBoard charge les nouveaux fichiers."
    }

    private var logCard: some View {
        KixouCard(title: "Journal", icon: "terminal") {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(logLines.suffix(80).enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(KixouTheme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("iOS 26 et moins : restauration partielle (sparse), sans effacement. iOS 27 : sauvegarde complète → modification → restauration avec toutes les données, la méthode du bureau.")
            Text("Localiser mon iPhone doit être désactivé avant une application et réactivé après.")
            Text("Une restauration en cours ne s'interrompt pas toujours à mi-chemin. En cas de blocage, coupe le tunnel VPN puis force le redémarrage (Volume +, Volume −, maintien du bouton latéral).")
            Text("Cette app ne peut pas redémarrer ton iPhone : après une application, fais-le à la main.")
        }
        .font(KixouType.note)
        .foregroundStyle(KixouTheme.muted)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Restart sheet

    private var restartSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: KixouSpace.section) {
                    KixouCard(title: "Application terminée", icon: "checkmark.circle", badge: "OK", badgeTone: .green) {
                        Text(successText)
                            .font(.system(size: 14))
                            .foregroundStyle(KixouTheme.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    KixouCard(title: usesFullRoute ? "Si l'iPhone ne revient pas" : "Comment redémarrer", icon: "power") {
                        VStack(alignment: .leading, spacing: KixouSpace.m) {
                            if usesFullRoute {
                                restartStep(1, "Appuie brièvement sur Volume +")
                                restartStep(2, "Appuie brièvement sur Volume −")
                                restartStep(3, "Maintiens le bouton latéral jusqu'au logo Apple")
                                restartStep(4, "Rouvre Control Center et vérifie tes tweaks")
                            } else {
                                restartStep(1, "Ouvre Réglages → Général → Éteindre")
                                restartStep(2, "Glisse le curseur, attends 10 secondes")
                                restartStep(3, "Maintiens le bouton latéral jusqu'au logo Apple")
                                restartStep(4, "Vérifie que tes tweaks sont actifs")
                            }
                        }
                    }
                    Text("Si un tweak n'a pas pris effet, relance Appliquer : le moteur ne renvoie que le nécessaire.")
                        .font(KixouType.note)
                        .foregroundStyle(KixouTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, KixouTheme.gutter)
                .padding(.top, KixouSpace.xs)
                .padding(.bottom, KixouSpace.xxl)
            }
            .scrollIndicators(.hidden)
            .background(KixouBackground())
            .navigationTitle("Redémarrer l'iPhone")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { showRestartSheet = false }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    private func restartStep(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: KixouSpace.m) {
            Text("\(number)")
                .font(KixouType.mono(12))
                .foregroundStyle(KixouTheme.accent)
                .frame(width: 24, height: 24)
                .background(KixouTheme.cardRaised, in: Circle())
            Text(text)
                .font(.system(size: 14))
                .foregroundStyle(KixouTheme.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    // MARK: - Run

    private func startApply() {
        guard canStart, !running else { return }
        guard let version = DeviceVersion(DeviceInfoEx.fullVersion) else {
            result = .failed("Version iOS illisible — refus de deviner.")
            return
        }
        KixouHaptics.tap()
        running = true
        cancelling = false
        result = nil
        progress = nil
        lastLoggedPercent = -1
        logLines = ["[WorkSlop] Application lancée — iOS \(DeviceInfoEx.fullVersion) (\(DeviceInfoEx.buildNumber))"]
        let request = RestoreRequest(
            deviceVersion: version,
            stagedFeatureIDs: effectiveStaged,
            findMyDisabledAttested: findMyOff,
            deviceLabel: "device",
            backupPassword: backupPassword.isEmpty ? nil : backupPassword,
            deviceBuild: DeviceInfoEx.buildNumber,
            riskWarningAccepted: riskAccepted
        )
        applyTask = Task {
            do {
                try await RestoreEngine.shared.start(
                    request: request,
                    onProgress: { p in
                        // Engine ticks arrive off the main actor: hop back
                        // before touching @State.
                        Task { @MainActor in self.handleProgress(p) }
                    }
                )
                await MainActor.run {
                    self.applyTask = nil
                    self.running = false
                    self.cancelling = false
                    self.logLines.append("[100%] Terminé — toutes les phases sont confirmées par l'appareil.")
                    self.result = .succeeded
                    self.showRestartSheet = true
                    KixouHaptics.success()
                }
            } catch is CancellationError {
                await MainActor.run { self.finishCancelled() }
            } catch let error as RestoreError {
                await MainActor.run {
                    if case .cancelled = error {
                        self.finishCancelled()
                    } else {
                        self.applyTask = nil
                        self.running = false
                        self.cancelling = false
                        self.result = .failed(WorkSlopText.restoreError(error))
                        KixouHaptics.error()
                    }
                }
            } catch {
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                await MainActor.run {
                    self.applyTask = nil
                    self.running = false
                    self.cancelling = false
                    self.result = .failed(message)
                    KixouHaptics.error()
                }
            }
        }
    }

    /// One engine tick, on the main actor: clamp the fraction for the bar
    /// and log at most one line per percent point.
    @MainActor
    private func handleProgress(_ p: RestoreProgress) {
        progress = p
        let pct = Int(min(1, max(0, p.fraction)) * 100)
        if pct != lastLoggedPercent {
            lastLoggedPercent = pct
            logLines.append("[\(pct)%] [\(WorkSlopText.phaseLabel(p.phase))] \(p.message)")
        }
    }

    /// Real cancel: cancels the Swift task (trips Task.isCancelled inside
    /// every phase and transport loop, and the transport closes the device
    /// socket) and sets the engine's cancel flag as a backstop.
    private func cancelApply() {
        guard running, !cancelling else { return }
        cancelling = true
        KixouHaptics.warning()
        logLines.append("[WorkSlop] Annulation demandée — arrêt de l'exécution et fermeture des connexions…")
        applyTask?.cancel()
        Task { await RestoreEngine.shared.cancel() }
    }

    private func finishCancelled() {
        let phaseName = progress.map { WorkSlopText.phaseLabel($0.phase) } ?? "démarrage"
        // Restore and Restart both come after the device was already written:
        // the device may hold partial changes whatever happens next.
        let wasRestore = progress?.phase == .restore || progress?.phase == .restart
        applyTask = nil
        running = false
        cancelling = false
        logLines.append("[WorkSlop] Annulé pendant « \(phaseName) » — connexions fermées, rien ne continue en arrière-plan.")
        result = wasRestore ? .cancelledDuringRestore(phaseName: phaseName) : .cancelled(phaseName: phaseName)
    }
}
