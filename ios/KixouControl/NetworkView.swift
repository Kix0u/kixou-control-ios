import SwiftUI
import UIKit

struct NetworkView: View {
    @EnvironmentObject var api: KixouAPI

    @State private var ssid = ""
    @State private var passphrase = ""
    @State private var band = "5ghz"
    @State private var autoStart = true
    @State private var newMac = ""
    @State private var pingTarget = "1.1.1.1"
    @State private var pendingMode: String?
    @State private var showForceMode = false
    @State private var hotspotShare: HotspotShare?
    @State private var didLoad = false

    private var mode: String { api.networkEndpoints.mode ?? "LAN_HOTSPOT" }
    private var category: String { api.networkEndpoints.category ?? "Private" }
    private var hotspotOnline: Bool {
        let status = (api.hotspotInfo.status ?? api.hotspotInfo.state ?? "").uppercased()
        return status.contains("ACTIVE") || status.contains("ON") || status.contains("START")
    }

    var body: some View {
        List {
            modeSection
            wakeSection
            hotspotSection
            hotspotConfigSection
            securitySection
            whitelistSection
            qosSection
            speedSection
            toolsSection
        }
        .navigationTitle("Réseau")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { ConnectionStatusButton() }
        }
        .refreshable { await loadAll() }
        .task {
            if !didLoad {
                didLoad = true
                await loadAll()
            }
        }
        .confirmationDialog("Couper le hotspot ?",
                            isPresented: $showForceMode,
                            titleVisibility: .visible) {
            Button("Forcer le mode LAN uniquement", role: .destructive) {
                if let target = pendingMode {
                    Task { _ = await api.setNetworkMode(target, force: true) }
                }
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Vous êtes connecté via le hotspot Wi-Fi. Forcer ce mode coupera la liaison actuelle avec l'iPhone.")
        }
        .sheet(item: $hotspotShare) { info in
            HotspotShareSheet(info: info)
        }
    }

    private func loadAll() async {
        await api.fetchNetworkEndpoints()
        await api.fetchHotspotInfo()
        await api.fetchHotspotEvents()
        await api.fetchWhitelist()
        await api.fetchQos()
        await api.fetchWifiSecurity()
        ssid = api.hotspotInfo.ssid ?? ssid
        band = bandValue(api.hotspotInfo.band)
    }

    private func bandValue(_ label: String?) -> String {
        let value = (label ?? "").lowercased()
        if value.contains("2.4") || value.contains("2,4") { return "2.4ghz" }
        if value.contains("5") { return "5ghz" }
        return band
    }

    private func attemptMode(_ target: String) {
        Task {
            if let result = await api.setNetworkMode(target) {
                if result.code == "CONNECTED_VIA_HOTSPOT" {
                    pendingMode = target
                    showForceMode = true
                }
            }
        }
    }

    // MARK: - Mode

    private var modeSection: some View {
        Section {
            modeRow(title: "LAN et hotspot", subtitle: "Bbox et Wi-Fi 6",
                    target: "LAN_HOTSPOT", active: mode != "LAN_ONLY")
            modeRow(title: "LAN seulement", subtitle: "Radio hotspot coupée",
                    target: "LAN_ONLY", active: mode == "LAN_ONLY")
            MetricRow(label: "Catégorie réseau",
                      value: category,
                      tone: category == "Private" ? .green : .orange)
            HStack(spacing: 8) {
                ActionButton(title: "Privé", icon: "lock.shield",
                             filled: category == "Private", compact: true) {
                    Task { await api.setNetworkCategory(private: true) }
                }
                ActionButton(title: "Public", icon: "globe",
                             filled: category != "Private", compact: true) {
                    Task { await api.setNetworkCategory(private: false) }
                }
            }
        } header: {
            Text("Double réseau")
        } footer: {
            Text(mode == "LAN_ONLY" ? "LAN seulement : la radio hotspot est coupée." : "LAN et hotspot : Bbox et Wi-Fi 6 actifs.")
        }
    }

    private func modeRow(title: String, subtitle: String, target: String, active: Bool) -> some View {
        Button {
            KixouHaptics.tap()
            attemptMode(target)
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body)
                        .foregroundStyle(KixouTheme.text)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Image(systemName: active ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(active ? KixouTheme.accent : KixouTheme.secondary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : AccessibilityTraits())
    }

    // MARK: - Remote wake

    private var wakeSection: some View {
        Section {
            Picker("Profil au démarrage", selection: $api.bootProfile) {
                ForEach(BootProfile.allCases) { choice in
                    Text(choice.title).tag(choice.rawValue)
                }
            }
            .pickerStyle(.menu)
            Text(api.bootProfileChoice.detail)
                .font(.caption)
                .foregroundStyle(.secondary)

            Picker("Profil au réveil", selection: $api.wakeProfile) {
                ForEach(WakeProfile.allCases) { choice in
                    Text(choice.title).tag(choice.rawValue)
                }
            }
            .pickerStyle(.menu)
            Text(api.wakeProfileChoice.detail)
                .font(.caption)
                .foregroundStyle(.secondary)

            if let progress = api.wakeProgress {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(progress)
                        .font(.footnote)
                        .foregroundStyle(KixouTheme.orange)
                }
            }

            endpointRow("LAN", api.networkEndpoints.lanUrl ?? api.networkEndpoints.lanIp ?? "--")
            endpointRow("Hotspot", api.networkEndpoints.hotspotUrl ?? api.networkEndpoints.hotspotIp ?? "--")
            endpointRow("mDNS", api.networkEndpoints.mdnsUrl ?? "http://kixou.local:8080")
            endpointRow("MAC Ethernet", api.wolMac.isEmpty ? (api.networkEndpoints.mac ?? "--") : api.wolMac)
            endpointRow("Diffusion WOL", api.wolBroadcast)

            ActionButton(title: "Réveiller le PC (éteint)", icon: "power", filled: true) {
                Task { await api.wakePC() }
            }
            .disabled(!api.canWakePC || api.wakeInProgress)

            ActionButton(title: "Ré-armer Wake-on-LAN", icon: "powerplug", filled: false) {
                Task { await api.enableWOL() }
            }
        } header: {
            Text("Réveil à distance")
        }
    }

    private func endpointRow(_ label: String, _ value: String) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.subheadline)
                Text(value)
                    .font(.footnote.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Spacer(minLength: 4)
            Button {
                UIPasteboard.general.string = value
                api.showToast("Copié : \(value)", tone: .info)
            } label: {
                Image(systemName: "doc.on.doc")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Copier \(label)")
        }
    }

    // MARK: - Hotspot

    private var hotspotSection: some View {
        Section {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(api.hotspotInfo.ssid ?? "Bbox-XXXXXXXX")
                        .font(.body.monospaced())
                    Text("Bande \(api.hotspotInfo.band ?? "5 GHz") · \(api.hotspotInfo.clientCount ?? api.hotspotInfo.clients.count) client(s)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                TechBadge(text: hotspotOnline ? "En ligne" : "Hors ligne",
                          tone: hotspotOnline ? .green : .red)
            }
            HStack(spacing: 8) {
                ActionButton(title: "Démarrer", icon: "play", filled: !hotspotOnline, compact: true) {
                    Task { await api.hotspotAction("start") }
                }
                ActionButton(title: "Redémarrer", icon: "arrow.clockwise", filled: false, compact: true) {
                    Task { await api.hotspotAction("restart") }
                }
                ActionButton(title: "Arrêter", icon: "stop", filled: false, compact: true) {
                    Task { await api.hotspotAction("stop") }
                }
            }
            Button {
                Task { hotspotShare = await api.fetchHotspotShare() }
            } label: {
                Label("Partager le Wi-Fi", systemImage: "qrcode")
            }
            ToggleRow(title: "Démarrage automatique",
                      subtitle: "Lance le hotspot au boot de Windows",
                      isOn: $autoStart)
                .onChange(of: autoStart) { _, value in
                    Task { await api.setHotspotAutostart(value) }
                }
            if api.hotspotInfo.clients.isEmpty {
                EmptyStateRow(text: "Aucun client connecté au hotspot")
            } else {
                ForEach(api.hotspotInfo.clients) { client in
                    HStack(spacing: 10) {
                        Image(systemName: "iphone")
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(client.hostname ?? client.ip ?? "Client")
                                .font(.body)
                            Text("\(client.ip ?? "--") · \(client.mac ?? "--")")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        TechBadge(text: client.type ?? "DHCP", tone: .neutral)
                    }
                }
            }
        } header: {
            Text("Hotspot Wi-Fi 6")
        }
    }

    // MARK: - Hotspot config

    private var hotspotConfigSection: some View {
        Section {
            TextField("SSID", text: $ssid)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.body.monospaced())
            SecureField("Mot de passe (vide pour conserver)", text: $passphrase)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.body.monospaced())
            Picker("Bande", selection: $band) {
                Text("5 GHz").tag("5ghz")
                Text("2.4 GHz").tag("2.4ghz")
                Text("Auto").tag("auto")
            }
            .pickerStyle(.segmented)
            HStack(spacing: 8) {
                ActionButton(title: "Appliquer", icon: "checkmark", compact: true) {
                    Task {
                        await api.configureHotspot(ssid: ssid, passphrase: passphrase, band: band)
                        passphrase = ""
                    }
                }
                ActionButton(title: "SSID Bbox", filled: false, compact: true) {
                    Task { await api.generateBbox(band: band) }
                }
            }
            if let bbox = api.generatedBbox {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("SSID Bbox généré")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if let generated = bbox.ssid {
                            Button {
                                UIPasteboard.general.string = generated
                                api.showToast("SSID copié", tone: .info)
                            } label: {
                                Image(systemName: "doc.on.doc")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Copier le SSID")
                        }
                    }
                    Text(bbox.ssid ?? "—")
                        .font(.body.monospaced())
                    if let generatedPass = bbox.passphrase, !generatedPass.isEmpty {
                        HStack(spacing: 8) {
                            Text(generatedPass)
                                .font(.body.monospaced())
                                .textSelection(.enabled)
                            Spacer()
                            Button {
                                UIPasteboard.general.string = generatedPass
                                api.showToast("Mot de passe copié", tone: .info)
                            } label: {
                                Image(systemName: "doc.on.doc")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Copier le mot de passe")
                        }
                    }
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text("Configuration du point d'accès")
        } footer: {
            Text("Le SSID Bbox usurpé permet aux appareils déjà appairés de se reconnecter automatiquement.")
        }
    }

    // MARK: - Security

    private var securitySection: some View {
        let overview = api.wifiSecurity
        return Section {
            if let message = overview.alertMessage {
                Label(message, systemImage: "exclamationmark.shield")
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.red)
            }
            HStack(spacing: 12) {
                statTile("Actifs", "\(overview.clientCount ?? 0)")
                statTile("Inconnus", "\(overview.unknownCount ?? 0)")
                statTile("Bloqués", "\(overview.blockedCount ?? 0)")
            }
            ToggleRow(title: "Whitelist MAC stricte",
                      subtitle: "Bloque tout appareil non approuvé",
                      badge: (overview.strictWhitelistMode ?? false) ? "Activée" : "Désactivée",
                      badgeTone: (overview.strictWhitelistMode ?? false) ? .green : .neutral,
                      isOn: Binding(
                        get: { api.wifiSecurity.strictWhitelistMode ?? false },
                        set: { value in Task { await api.setStrictWhitelist(value) } }
                      ))
            ActionButton(title: "Scanner le réseau (ARP)", icon: "antenna.radiowaves.left.and.right", filled: false) {
                Task { await api.scanWifi() }
            }
            if overview.activeClients.isEmpty {
                EmptyStateRow(text: "Aucun appareil détecté sur 192.168.137.0/24")
            } else {
                ForEach(overview.activeClients) { client in
                    wifiRow(client)
                }
            }
            if !overview.allKnownDevices.isEmpty {
                Text("Appareils connus")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                ForEach(overview.allKnownDevices) { device in
                    HStack(spacing: 8) {
                        Circle()
                            .fill((device.status ?? "").uppercased() == "BLOCKED" ? KixouTheme.red : KixouTheme.green)
                            .frame(width: 7, height: 7)
                        Text(device.name ?? device.mac ?? "Appareil")
                            .font(.body)
                            .lineLimit(1)
                        Spacer()
                        TechBadge(text: (device.status ?? "TRUSTED").capitalized,
                                  tone: (device.status ?? "").uppercased() == "BLOCKED" ? .red : .green)
                    }
                }
            }
        } header: {
            Text("Sécurité Wi-Fi · \((overview.hasIntruderAlert ?? false) ? "Intrusion" : "Sécurisé")")
        }
    }

    private func wifiRow(_ client: WifiClient) -> some View {
        let status = (client.status ?? "").uppercased()
        return HStack(spacing: 10) {
            Image(systemName: status == "BLOCKED" ? "xmark.circle" : "wifi")
                .foregroundStyle(status == "BLOCKED" ? KixouTheme.red : KixouTheme.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(client.name ?? client.ip ?? "Appareil")
                    .font(.body)
                Text("\(client.ip ?? "--") · \(client.vendor ?? "Fabricant inconnu")")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if status == "BLOCKED" {
                Button("Débloquer") {
                    Task { await api.unblockWifi(client) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else if status == "UNKNOWN" {
                Button("Approuver") {
                    Task { await api.trustWifi(client) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                Button("Bloquer") {
                    Task { await api.blockWifi(client) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(KixouTheme.red)
            } else {
                TechBadge(text: "Approuvé", tone: .green)
            }
        }
    }

    private func statTile(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
    }

    // MARK: - Whitelist

    private var whitelistSection: some View {
        Section {
            if api.whitelist.isEmpty {
                EmptyStateRow(text: "Aucune adresse MAC autorisée")
            } else {
                ForEach(api.whitelist, id: \.self) { mac in
                    HStack(spacing: 8) {
                        Text(mac)
                            .font(.body.monospaced())
                        Spacer()
                        Button(role: .destructive) {
                            var list = api.whitelist
                            list.removeAll { $0 == mac }
                            Task { await api.saveWhitelist(list) }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Retirer \(mac)")
                    }
                }
            }
            HStack(spacing: 8) {
                TextField("AA:BB:CC:DD:EE:FF", text: $newMac)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .font(.body.monospaced())
                Button {
                    let value = newMac.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    guard !value.isEmpty else { return }
                    var list = api.whitelist
                    if !list.contains(value) { list.append(value) }
                    newMac = ""
                    Task { await api.saveWhitelist(list) }
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .accessibilityLabel("Ajouter l'adresse")
            }
        } header: {
            Text("Whitelist hotspot · \(api.whitelist.count) adresse(s)")
        }
    }

    // MARK: - QoS

    private var qosSection: some View {
        let status = api.qos
        let currentPreset = status.capPreset ?? status.activeProfile ?? "uncapped"
        return Section {
            HStack(spacing: 12) {
                statTile("Hotspot (Mbps)", Fmt.number(status.hotspotMbps, digits: 1))
                statTile("PC (Mbps)", Fmt.number(status.pcTotalMbps, digits: 1))
                statTile("WAN (Mbps)", Fmt.number(status.totalWanMbps, digits: 1))
            }
            Text("Débits en Mbps — le PC et le hotspot partagent la même liaison montante.")
                .font(.caption)
                .foregroundStyle(.secondary)
            ToggleRow(title: "Priorité hotspot",
                      subtitle: "L'iPhone passe devant les téléchargements du PC",
                      isOn: Binding(
                        get: { api.qos.qosEnabled ?? false },
                        set: { value in Task { await api.setQosVip(value) } }
                      ))
            ToggleRow(title: "Pause Windows Update",
                      subtitle: "Suspend les téléchargements lourds",
                      badge: (status.wuPaused ?? status.updatesPaused ?? false) ? "En pause" : "Actif",
                      badgeTone: (status.wuPaused ?? status.updatesPaused ?? false) ? .orange : .green,
                      isOn: Binding(
                        get: { api.qos.wuPaused ?? api.qos.updatesPaused ?? false },
                        set: { value in Task { await api.setPauseUpdates(value) } }
                      ))
            Picker("Plafond arrière-plan", selection: Binding(get: { currentPreset }, set: { preset in
                Task { await api.setQosCap(preset) }
            })) {
                Text("Illimité").tag("uncapped")
                Text("10 Mbps").tag("10mbps")
                Text("5 Mbps").tag("5mbps")
                Text("1 Mbps").tag("1mbps")
                Text("100 kbps").tag("100kbps")
            }
            .pickerStyle(.menu)
        } header: {
            Text("QoS et priorité · \((status.qosEnabled ?? false) ? "Priorité iPhone" : "Standard")")
        }
    }

    // MARK: - Speed test

    private var speedSection: some View {
        Section {
            Text("Mesure le débit réel du lien local (2 Mo). Le PC renvoie des octets aléatoires puis consomme l'envoi.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ActionButton(title: api.isRefreshing ? "Mesure en cours…" : "Lancer le test",
                         icon: "bolt.horizontal.circle.fill", tone: .cyan) {
                Task { await api.runSpeedTest() }
            }
            if let result = api.speedTest {
                HStack(spacing: 12) {
                    speedFigure(label: "Descendant", value: result.downloadMbps, icon: "arrow.down")
                    speedFigure(label: "Montant", value: result.uploadMbps, icon: "arrow.up")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Latence")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("\(Int(result.latencyMs)) ms")
                            .font(.title3.monospacedDigit())
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Text("Dernier test : \(result.date.formatted(date: .omitted, time: .standard)) · \(result.payloadBytes / 1_000_000) Mo")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Test de débit iPhone ↔ PC")
        }
    }

    private func speedFigure(label: String, value: Double, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(label, systemImage: icon)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(String(format: "%.1f", value))
                .font(.title3.weight(.semibold))
                .foregroundStyle(KixouTheme.accent)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text("Mbps")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Tools

    private var toolsSection: some View {
        Section {
            HStack(spacing: 8) {
                TextField("1.1.1.1", text: $pingTarget)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.body.monospaced())
                Button("Ping") {
                    Task { await api.runPing(target: pingTarget) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            if let ping = api.pingResult {
                MetricRow(label: "Latence \(ping.target ?? pingTarget)",
                          value: ping.ok == true ? "\(ping.latencyMs ?? 0) ms" : (ping.error ?? "Échec"),
                          tone: ping.ok == true ? .green : .red)
            }
            if api.hotspotEvents.isEmpty {
                EmptyStateRow(text: "Aucun événement hotspot récent")
            } else {
                ForEach(api.hotspotEvents.prefix(12)) { event in
                    HStack(alignment: .top, spacing: 10) {
                        Text(event.timestamp ?? "--:--")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 72, alignment: .leading)
                        Text(event.message ?? event.type ?? "")
                            .font(.subheadline)
                            .foregroundStyle(KixouTheme.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        } header: {
            Text("Diagnostic réseau")
        }
    }
}
