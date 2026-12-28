import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// System screen: native grouped `List` — restart, session, power off,
/// diagnostics, alerts, push, HTTPS and configuration backup. Process
/// management lives in the Apps tab.
struct SystemView: View {
    @EnvironmentObject var api: KixouAPI

    @State private var rebootMode: String?
    @State private var showRebootConfirm = false
    @State private var showEmergencyConfirm = false
    @State private var shutdownMinutes = 5

    @State private var alertsEnabled = false
    @State private var telegramToken = ""
    @State private var telegramChat = ""
    @State private var discordWebhook = ""
    @State private var ntfyTopic = ""
    @State private var ntfyServer = "https://ntfy.sh"
    @State private var eventThermal = true
    @State private var eventIntruder = true
    @State private var eventHotspot = true
    @State private var eventClientJoin = false
    @State private var eventBoot = true

    @State private var showImport = false
    @State private var importText = ""
    @State private var didLoad = false
    @State private var showConfigImporter = false

    private let shutdownChoices = [0, 1, 5, 10, 15, 30, 60]

    var body: some View {
        List {
            rebootSection
            sessionSection
            shutdownSection
            diagnosticsSection
            restoreSection
            alertsSection
            pushSection
            httpsSection
            configSection
        }
        .navigationTitle(T("Système"))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await loadAll() }
        .task {
            if !didLoad {
                didLoad = true
                await loadAll()
            }
        }
        .confirmationDialog(rebootTitle,
                            isPresented: $showRebootConfirm,
                            titleVisibility: .visible) {
            Button(T("Redémarrer"), role: .destructive) {
                if let mode = rebootMode {
                    Task { await api.reboot(mode: mode) }
                }
            }
            Button(T("Annuler"), role: .cancel) {}
        } message: {
            Text(T("Le PC va redémarrer immédiatement. Le hotspot et le serveur seront relancés selon le mode choisi."))
        }
        .confirmationDialog(T("Éteindre le PC maintenant ?"),
                            isPresented: $showEmergencyConfirm,
                            titleVisibility: .visible) {
            Button(T("Éteindre immédiatement"), role: .destructive) {
                Task { await api.emergencyShutdown() }
            }
            Button(T("Annuler"), role: .cancel) {}
        } message: {
            Text(T("shutdown /s /f /t 0 — aucune sauvegarde, aucune confirmation côté PC."))
        }
        .sheet(isPresented: $showImport) {
            importSheet
                .presentationDetents([.medium, .large])
        }
        .fileImporter(isPresented: $showConfigImporter,
                      allowedContentTypes: [.json]) { result in
            guard case .success(let url) = result else { return }
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            guard let text = try? String(contentsOf: url, encoding: .utf8) else {
                api.showToast(T("Lecture du fichier impossible"), tone: .error)
                return
            }
            Task { await api.importConfig(jsonString: text) }
        }
    }

    private func sectionHeader(_ title: String, badge: String? = nil, tone: KixouTone = .neutral) -> some View {
        HStack {
            Text(title)
            Spacer()
            if let badge {
                TechBadge(text: badge, tone: tone)
            }
        }
    }

    private func loadAll() async {
        await api.fetchAlerts()
        await api.fetchHttpsStatus()
        await api.fetchWatchdog()
        await api.fetchPushStatus()
        syncAlerts()
    }

    private func syncAlerts() {
        guard let config = api.alertsConfig else { return }
        alertsEnabled = config.enabled ?? false
        telegramChat = config.telegramChat ?? ""
        ntfyTopic = config.ntfyTopic ?? ""
        ntfyServer = config.ntfyServer ?? "https://ntfy.sh"
        telegramToken = ""
        discordWebhook = ""
        eventThermal = config.events?.thermal ?? true
        eventIntruder = config.events?.intruder ?? true
        eventHotspot = config.events?.hotspot ?? true
        eventClientJoin = config.events?.clientJoin ?? false
        eventBoot = config.events?.boot ?? true
    }

    private var rebootTitle: String {
        T("Redémarrer le PC en profil stock ?")
    }

    // MARK: - Reboot

    private var rebootSection: some View {
        Section {
            Button {
                rebootMode = "STOCK_RESTORE"
                showRebootConfirm = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "restart.circle")
                        .foregroundStyle(KixouTheme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(T("Redémarrer maintenant"))
                            .foregroundStyle(KixouTheme.text)
                        Text(T("Chaque boot repart en STOCK, service actif"))
                            .font(.caption)
                            .foregroundStyle(KixouTheme.secondary)
                    }
                }
            }
        } header: {
            sectionHeader(T("Redémarrage"), badge: "STOCK", tone: .cyan)
        }
    }

    // MARK: - Session

    private var sessionSection: some View {
        Section {
            HStack(spacing: 8) {
                ActionButton(title: T("Veille"), icon: "moon.zzz.fill", tone: .cyan, filled: false, compact: true) {
                    Task { await api.sleep() }
                }
                ActionButton(title: "Hiberner", icon: "snowflake", tone: .purple, filled: false, compact: true) {
                    Task { await api.hibernate() }
                }
                ActionButton(title: T("Verrouiller"), icon: "lock.fill", tone: .green, filled: false, compact: true) {
                    Task { await api.lockSession() }
                }
            }
            Button(role: .destructive) {
                showEmergencyConfirm = true
            } label: {
                Label(T("Arrêt d'urgence"), systemImage: "power.circle")
            }
        } header: {
            sectionHeader(T("Session Windows"), badge: "POWER", tone: .purple)
        }
    }

    // MARK: - Shutdown

    private var shutdownSection: some View {
        Section {
            Picker(T("Délai"), selection: $shutdownMinutes) {
                ForEach(shutdownChoices, id: \.self) { minutes in
                    Text(minutes == 0 ? T("Immédiat") : T("%@ min", String(describing: minutes))).tag(minutes)
                }
            }
            HStack(spacing: 8) {
                ActionButton(title: T("Programmer l'arrêt"), icon: "power", tone: .red, compact: true) {
                    Task { await api.shutdown(timer: shutdownMinutes * 60) }
                }
                ActionButton(title: T("Annuler"), icon: "xmark.circle", tone: .neutral, filled: false, compact: true) {
                    Task { await api.cancelShutdown() }
                }
            }
        } header: {
            sectionHeader(T("Arrêt programmé"), badge: "TIMER", tone: .orange)
        }
    }

    // MARK: - Diagnostics

    private var diagnosticsSection: some View {
        let report = api.diagnostics
        let verdict = report?.verdict ?? "—"
        let tone: KixouTone = verdict == "PASSED" ? .green : verdict == "WARNING" ? .orange : verdict == "FAILED" ? .red : .neutral
        return Section {
            HStack(spacing: 10) {
                ActionButton(title: T("Lancer les tests"), icon: "play.circle.fill", tone: .cyan, filled: false, compact: true) {
                    Task { await api.runDiagnostics() }
                }
                if let time = report?.formattedTime {
                    Text(time)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(KixouTheme.secondary)
                }
            }

            if let report {
                MetricRow(label: "Administrateur",
                          value: (report.isAdmin ?? false) ? T("Oui") : T("Non"),
                          tone: (report.isAdmin ?? false) ? .green : .orange)

                ForEach(report.suites.keys.sorted(), id: \.self) { key in
                    if let suite = report.suites[key] {
                        DisclosureGroup {
                            VStack(spacing: 6) {
                                ForEach(suite.details) { detail in
                                    HStack(alignment: .top, spacing: 8) {
                                        Circle()
                                            .fill(detailTone(detail.status).color)
                                            .frame(width: 6, height: 6)
                                            .padding(.top, 5)
                                        Text(detail.name)
                                            .font(.subheadline)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                        Text(detail.value ?? "")
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(KixouTheme.secondary)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.trailing)
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text(suite.title ?? key)
                                    .font(.subheadline)
                                    .lineLimit(2)
                                Spacer()
                                TechBadge(text: suite.status ?? "—", tone: detailTone(suite.status))
                            }
                        }
                    }
                }
            } else {
                EmptyStateRow(text: T("Lancez les tests pour vérifier CPU, GPU, périphériques, boot et réseau."))
            }
        } header: {
            sectionHeader(T("Diagnostics système"), badge: verdict, tone: tone)
        }
    }

    private func detailTone(_ status: String?) -> KixouTone {
        switch (status ?? "").uppercased() {
        case "OK", "PASSED": return .green
        case "WARNING": return .orange
        case "FAILED", "ERROR": return .red
        default: return .neutral
        }
    }

    // MARK: - Restore dry-run

    private var restoreSection: some View {
        let ok = api.dryRun?.ok ?? false
        return Section {
            ActionButton(title: T("Vérifier les scripts de secours"), icon: "checkmark.shield.fill",
                         tone: .green, filled: false, compact: true) {
                Task { await api.runRestoreDryRun() }
            }
            if let dryRun = api.dryRun {
                ForEach(dryRun.checks) { check in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: check.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(check.ok ? KixouTheme.green : KixouTheme.red)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(check.name)
                                .font(.subheadline)
                            if let detail = check.detail {
                                Text(detail)
                                    .font(.caption)
                                    .foregroundStyle(KixouTheme.secondary)
                            }
                        }
                        Spacer()
                    }
                }
            }
        } header: {
            sectionHeader(T("Restauration d'urgence"), badge: ok ? "READY" : "CHECK", tone: ok ? .green : .neutral)
        }
    }

    // MARK: - Alerts

    private var alertsSection: some View {
        Section {
            Toggle(T("Alertes actives"), isOn: $alertsEnabled)
                .tint(KixouTheme.green)

            SecureField(T("Token Telegram (vide pour conserver)"), text: $telegramToken)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            TextField("Chat ID Telegram", text: $telegramChat)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.numberPad)
            SecureField(T("Webhook Discord (vide pour conserver)"), text: $discordWebhook)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            TextField("Topic ntfy", text: $ntfyTopic)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            TextField(T("Serveur ntfy"), text: $ntfyServer)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)

            Toggle(T("Alerte thermique"), isOn: $eventThermal)
            Toggle(T("Intrusion Wi-Fi"), isOn: $eventIntruder)
            Toggle(T("Hotspot coupé"), isOn: $eventHotspot)
            Toggle(T("Nouveau client"), isOn: $eventClientJoin)
            Toggle(T("Notification de boot"), isOn: $eventBoot)

            HStack(spacing: 8) {
                ActionButton(title: T("Enregistrer"), icon: "checkmark.circle.fill", tone: .cyan, compact: true) {
                    Task {
                        await api.saveAlerts(
                            enabled: alertsEnabled,
                            token: telegramToken,
                            chat: telegramChat,
                            discord: discordWebhook,
                            ntfyTopic: ntfyTopic,
                            ntfyServer: ntfyServer,
                            events: [
                                "thermal": eventThermal,
                                "intruder": eventIntruder,
                                "hotspot": eventHotspot,
                                "client_join": eventClientJoin,
                                "boot": eventBoot
                            ]
                        )
                        telegramToken = ""
                        discordWebhook = ""
                        syncAlerts()
                    }
                }
                ActionButton(title: T("Tester alertes"), icon: "paperplane.fill", tone: .purple, filled: false, compact: true) {
                    Task { await api.testAlerts() }
                }
            }

            if let push = api.alertsConfig?.push {
                MetricRow(label: T("Abonnements Web Push"),
                          value: "\(push.subscriptions ?? 0)",
                          tone: .purple)
            }
        } header: {
            sectionHeader(T("Alertes & notifications"))
        } footer: {
            Text(T("Les jetons saisis ne sont jamais relus : laisse le champ vide pour conserver la valeur enregistrée."))
        }
    }

    // MARK: - Native push (APNs)

    private var pushSection: some View {
        let status = api.apnsStatus
        return Section {
            MetricRow(label: T("Serveur APNs"),
                      value: status.configured ? (status.environment ?? "—") : T("Clés absentes"),
                      tone: status.configured ? .green : .orange,
                      monospaced: true)
            if let topic = status.topic, !topic.isEmpty {
                MetricRow(label: "Bundle", value: topic, tone: .neutral, monospaced: true)
            }
            MetricRow(label: T("Appareils enregistrés"),
                      value: "\(status.deviceCount)",
                      tone: status.deviceCount > 0 ? .green : .neutral)

            ForEach(status.devices.indices, id: \.self) { index in
                let device = status.devices[index]
                HStack(spacing: 10) {
                    Image(systemName: "iphone")
                        .foregroundStyle(KixouTheme.secondary)
                    Text("•••• \(device.tokenSuffix ?? "—")")
                        .font(.subheadline.monospaced())
                        .foregroundStyle(KixouTheme.secondary)
                    Spacer()
                    Text(device.environment ?? "—")
                        .font(.caption)
                        .foregroundStyle(KixouTheme.secondary)
                }
            }

            HStack(spacing: 8) {
                ActionButton(title: T("Activer"), icon: "bell.badge.fill", tone: .cyan, compact: true) {
                    Task {
                        await api.enablePushNotifications()
                        await api.fetchPushStatus()
                    }
                }
                ActionButton(title: "Test push", icon: "paperplane.fill", tone: .purple, filled: false, compact: true) {
                    Task {
                        await api.sendPushTest()
                        await api.fetchPushStatus()
                    }
                }
            }
        } header: {
            sectionHeader("Notifications APNs")
        } footer: {
            Text(status.configured
                 ? T("Les alertes du PC arrivent même quand l'app est en arrière-plan.")
                 : T("Ajoutez les variables KIXOU_APNS_* côté PC pour activer les notifications distantes."))
        }
    }

    // MARK: - HTTPS

    private var httpsSection: some View {
        let status = api.httpsStatus
        let enabled = status?.enabled ?? false
        return Section {
            MetricRow(label: "Port HTTPS", value: "\(status?.port ?? 8443)", monospaced: true)
            if let lan = status?.lanUrl, !lan.isEmpty {
                MetricRow(label: "LAN", value: lan, tone: .cyan, monospaced: true)
            }
            if let hotspot = status?.hotspotUrl, !hotspot.isEmpty {
                MetricRow(label: "Hotspot", value: hotspot, tone: .green, monospaced: true)
            }
            MetricRow(label: "mDNS", value: status?.mdnsUrl ?? "https://kixou.local:8443",
                      tone: .purple, monospaced: true)
            if let expires = status?.expires {
                MetricRow(label: "Expiration", value: expires, monospaced: true)
            }
            if let missing = status?.missingIps, !missing.isEmpty {
                Label("SAN manquants : \(missing.joined(separator: ", "))",
                      systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.orange)
            }
            HStack(spacing: 8) {
                ActionButton(title: T("Générer le certificat"), icon: "key.fill", tone: .cyan, filled: false, compact: true) {
                    Task { await api.generateHTTPS() }
                }
                ActionButton(title: T("Télécharger la CA"), icon: "arrow.down.circle", tone: .purple, filled: false, compact: true) {
                    Task { await api.downloadCA() }
                }
            }
        } header: {
            sectionHeader(T("HTTPS serveur"), badge: enabled ? "TLS" : "HTTP", tone: enabled ? .green : .orange)
        } footer: {
            Text(T("Certificat et CA du serveur PC. Côté app, active « Connexion HTTPS » dans Connexion au PC."))
        }
    }

    // MARK: - Config

    private var configSection: some View {
        Section {
            HStack(spacing: 8) {
                ActionButton(title: T("Exporter"), icon: "square.and.arrow.up", tone: .cyan, compact: true) {
                    Task { await api.exportConfig() }
                }
                ActionButton(title: T("Coller JSON"), icon: "square.and.arrow.down", tone: .purple, filled: false, compact: true) {
                    importText = ""
                    showImport = true
                }
                ActionButton(title: T("Importer JSON"), icon: "doc.badge.plus", tone: .neutral, filled: false, compact: true) {
                    showConfigImporter = true
                }
            }
        } header: {
            sectionHeader(T("Sauvegarde de configuration"), badge: "JSON", tone: .purple)
        } footer: {
            Text(T("L'export contient tous les réglages persistants : scènes, profils de démarrage/réveil, limites, automatisations, alertes et appareils connus. Les jetons d'alerte sont inclus : garde le fichier privé."))
        }
    }

    private var importSheet: some View {
        NavigationStack {
            Form {
                Section(T("Export JSON Kixou")) {
                    TextEditor(text: $importText)
                        .font(.system(.footnote, design: .monospaced))
                        .frame(minHeight: 180)
                }
                Section {
                    Button {
                        if let text = UIPasteboard.general.string { importText = text }
                    } label: {
                        Label(T("Coller"), systemImage: "doc.on.clipboard")
                    }
                    Button {
                        let text = importText
                        showImport = false
                        Task { await api.importConfig(jsonString: text) }
                    } label: {
                        Label(T("Importer le JSON"), systemImage: "checkmark.circle.fill")
                    }
                    .disabled(importText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .navigationTitle(T("Coller un export JSON"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(T("Fermer")) { showImport = false }
                }
            }
        }
    }
}
