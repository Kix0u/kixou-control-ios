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
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    modeCard
                    hotspotCard
                    hotspotConfigCard
                    securityCard
                    whitelistCard
                    qosCard
                    toolsCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 28)
            }
            .scrollIndicators(.hidden)
            .background(KixouBackground())
            .navigationTitle("Réseau")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    ConnectionStatusButton()
                }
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

    private var modeCard: some View {
        KixouCard(title: "Double réseau", icon: "network",
                  badge: mode == "LAN_ONLY" ? "LAN ONLY" : "LAN + HOTSPOT",
                  badgeTone: mode == "LAN_ONLY" ? .orange : .green) {
            HStack(spacing: 8) {
                modeButton(title: "LAN + HOTSPOT", subtitle: "Bbox + Wi-Fi 6 iPhone",
                           target: "LAN_HOTSPOT", tone: .green,
                           active: mode != "LAN_ONLY")
                modeButton(title: "LAN ONLY", subtitle: "Hotspot radio off",
                           target: "LAN_ONLY", tone: .orange,
                           active: mode == "LAN_ONLY")
            }

            MetricRow(label: "Catégorie réseau",
                      value: category, tone: category == "Private" ? .green : .orange)
            HStack(spacing: 8) {
                ActionButton(title: "Privé", icon: "lock.shield.fill", tone: .green,
                             filled: category == "Private", compact: true) {
                    Task { await api.setNetworkCategory(private: true) }
                }
                ActionButton(title: "Public", icon: "globe", tone: .orange,
                             filled: category == "Public", compact: true) {
                    Task { await api.setNetworkCategory(private: false) }
                }
            }

            Divider().overlay(KixouTheme.stroke)

            endpointRow("LAN", api.networkEndpoints.lanUrl ?? api.networkEndpoints.lanIp ?? "--", tone: .cyan)
            endpointRow("Hotspot", api.networkEndpoints.hotspotUrl ?? api.networkEndpoints.hotspotIp ?? "--", tone: .green)
            endpointRow("mDNS", api.networkEndpoints.mdnsUrl ?? "http://kixou.local:8080", tone: .purple)
            endpointRow("MAC Ethernet", api.networkEndpoints.mac ?? "--", tone: .neutral, mono: true)

            ActionButton(title: "Ré-armer Wake-on-LAN", icon: "powerplug.fill", tone: .cyan, filled: false) {
                Task { await api.enableWOL() }
            }
        }
    }

    private func modeButton(title: String, subtitle: String, target: String,
                            tone: KixouTone, active: Bool) -> some View {
        Button {
            attemptMode(target)
        } label: {
            VStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                Text(subtitle)
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .opacity(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(active ? tone.color : tone.background)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(tone.color.opacity(active ? 0 : 0.35), lineWidth: 1)
                    )
            )
            .foregroundStyle(active ? Color.black.opacity(0.82) : tone.color)
        }
        .buttonStyle(.plain)
    }

    private func endpointRow(_ label: String, _ value: String,
                             tone: KixouTone, mono: Bool = false) -> some View {
        HStack(spacing: 8) {
            Text(label.uppercased())
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(KixouTheme.muted)
                .frame(width: 76, alignment: .leading)
            Text(value)
                .font(.system(size: 12, weight: .semibold,
                              design: mono ? .monospaced : .rounded))
                .foregroundStyle(tone == .neutral ? KixouTheme.text : tone.color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            Button {
                UIPasteboard.general.string = value
                api.showToast("Copié : \(value)", tone: .info)
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.kixou(size: 9, weight: .bold))
                    .foregroundStyle(KixouTheme.muted)
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Hotspot

    private var hotspotCard: some View {
        KixouCard(title: "Hotspot Wi-Fi 6", icon: "wifi.router.fill",
                  badge: hotspotOnline ? "ONLINE" : "OFFLINE",
                  badgeTone: hotspotOnline ? .green : .red) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(api.hotspotInfo.ssid ?? "Bbox-XXXXXXXX")
                        .font(.kixou(size: 13, weight: .bold, design: .monospaced))
                        .foregroundStyle(KixouTheme.text)
                    Text("Bande \(api.hotspotInfo.band ?? "5 GHz") · \(api.hotspotInfo.clientCount ?? api.hotspotInfo.clients.count) client(s)")
                        .font(.kixou(size: 9.5, weight: .medium, design: .rounded))
                        .foregroundStyle(KixouTheme.muted)
                }
                Spacer()
                TechBadge(text: api.hotspotInfo.status ?? "N/A",
                          tone: hotspotOnline ? .green : .red)
            }

            HStack(spacing: 8) {
                ActionButton(title: "Démarrer", icon: "play.fill", tone: .green,
                             filled: !hotspotOnline, compact: true) {
                    Task { await api.hotspotAction("start") }
                }
                ActionButton(title: "Redémarrer", icon: "arrow.clockwise", tone: .orange,
                             filled: false, compact: true) {
                    Task { await api.hotspotAction("restart") }
                }
                ActionButton(title: "Arrêter", icon: "stop.fill", tone: .red,
                             filled: false, compact: true) {
                    Task { await api.hotspotAction("stop") }
                }
            }

            ActionButton(title: "Partager le Wi-Fi (QR)", icon: "qrcode", tone: .cyan, filled: false) {
                Task { hotspotShare = await api.fetchHotspotShare() }
            }

            ToggleRow(title: "Démarrage automatique",
                      subtitle: "Lance le hotspot au boot de Windows",
                      isOn: $autoStart)
                .onChange(of: autoStart) { _, value in
                    Task { await api.setHotspotAutostart(value) }
                }

            if api.hotspotInfo.clients.isEmpty {
                EmptyStateRow(text: "Aucun client connecté au hotspot.")
            } else {
                VStack(spacing: 7) {
                    ForEach(api.hotspotInfo.clients) { client in
                        HStack(spacing: 8) {
                            Image(systemName: "iphone")
                                .font(.kixou(size: 12, weight: .semibold))
                                .foregroundStyle(KixouTheme.green)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(client.hostname ?? client.ip ?? "Client")
                                    .font(.kixou(size: 11, weight: .semibold, design: .rounded))
                                    .foregroundStyle(KixouTheme.text)
                                Text("\(client.ip ?? "--") · \(client.mac ?? "--")")
                                    .font(.kixou(size: 8.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(KixouTheme.muted)
                            }
                            Spacer()
                            TechBadge(text: client.type ?? "DHCP", tone: .green)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Hotspot config

    private var hotspotConfigCard: some View {
        KixouCard(title: "Configuration AP", icon: "slider.horizontal.3",
                  badge: "WINRT", badgeTone: .purple) {
            VStack(alignment: .leading, spacing: 5) {
                Text("SSID")
                    .font(.kixou(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(KixouTheme.muted)
                TextField("Bbox-XXXXXXXX", text: $ssid)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.kixou(size: 12, weight: .semibold, design: .monospaced))
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10).fill(KixouTheme.cardRaised))
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("MOT DE PASSE")
                    .font(.kixou(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(KixouTheme.muted)
                SecureField("Laisser vide pour conserver", text: $passphrase)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.kixou(size: 12, weight: .semibold, design: .monospaced))
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10).fill(KixouTheme.cardRaised))
            }

            Picker("Bande", selection: $band) {
                Text("5 GHz").tag("5ghz")
                Text("2.4 GHz").tag("2.4ghz")
                Text("Auto").tag("auto")
            }
            .pickerStyle(.segmented)

            HStack(spacing: 8) {
                ActionButton(title: "Appliquer", icon: "checkmark.circle.fill", tone: .cyan) {
                    Task {
                        await api.configureHotspot(ssid: ssid, passphrase: passphrase, band: band)
                        passphrase = ""
                    }
                }
                ActionButton(title: "SSID Bbox", icon: "sparkles", tone: .purple, filled: false) {
                    Task { await api.generateBbox(band: band) }
                }
            }

            if let bbox = api.generatedBbox {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("SSID BBOX GÉNÉRÉ")
                            .font(.kixou(size: 8.5, weight: .heavy, design: .rounded))
                            .foregroundStyle(KixouTheme.purple)
                        Spacer()
                        if let ssid = bbox.ssid {
                            Button {
                                UIPasteboard.general.string = ssid
                                api.showToast("SSID copié", tone: .info)
                            } label: {
                                Image(systemName: "doc.on.doc")
                                    .font(.kixou(size: 9, weight: .bold))
                                    .foregroundStyle(KixouTheme.muted)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Text(bbox.ssid ?? "—")
                        .font(.kixou(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(KixouTheme.text)
                    if let passphrase = bbox.passphrase, !passphrase.isEmpty {
                        HStack(spacing: 6) {
                            Text(passphrase)
                                .font(.kixou(size: 10.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(KixouTheme.green)
                                .textSelection(.enabled)
                            Spacer()
                            Button {
                                UIPasteboard.general.string = passphrase
                                api.showToast("Mot de passe copié", tone: .info)
                            } label: {
                                Image(systemName: "doc.on.doc")
                                    .font(.kixou(size: 9, weight: .bold))
                                    .foregroundStyle(KixouTheme.muted)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 9).fill(KixouTheme.purple.opacity(0.08)))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(KixouTheme.purple.opacity(0.25), lineWidth: 1))
            }

            Text("Le SSID Bbox usurpé permet aux appareils déjà appairés de se reconnecter automatiquement.")
                .font(.kixou(size: 9, weight: .regular, design: .rounded))
                .foregroundStyle(KixouTheme.muted)
        }
    }

    // MARK: - Security

    private var securityCard: some View {
        let overview = api.wifiSecurity
        return KixouCard(title: "Sécurité Wi-Fi", icon: "lock.shield.fill",
                         badge: (overview.hasIntruderAlert ?? false) ? "INTRUS" : "SECURE",
                         badgeTone: (overview.hasIntruderAlert ?? false) ? .red : .green) {
            if let message = overview.alertMessage {
                HStack(spacing: 7) {
                    Image(systemName: "exclamationmark.shield.fill")
                        .foregroundStyle(KixouTheme.red)
                    Text(message)
                        .font(.kixou(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(KixouTheme.red)
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 9).fill(KixouTheme.red.opacity(0.1)))
            }

            HStack(spacing: 8) {
                statPill("Actifs", "\(overview.clientCount ?? 0)", .cyan)
                statPill("Inconnus", "\(overview.unknownCount ?? 0)", .orange)
                statPill("Bloqués", "\(overview.blockedCount ?? 0)", .red)
            }

            ToggleRow(title: "Whitelist MAC stricte",
                      subtitle: "Bloque automatiquement tout appareil non approuvé",
                      badge: (overview.strictWhitelistMode ?? false) ? "STRICT" : "OFF",
                      badgeTone: (overview.strictWhitelistMode ?? false) ? .green : .neutral,
                      isOn: Binding(
                        get: { api.wifiSecurity.strictWhitelistMode ?? false },
                        set: { value in Task { await api.setStrictWhitelist(value) } }
                      ))

            ActionButton(title: "Scanner le réseau (ARP)", icon: "antenna.radiowaves.left.and.right",
                         tone: .cyan, filled: false) {
                Task { await api.scanWifi() }
            }

            if overview.activeClients.isEmpty {
                EmptyStateRow(text: "Aucun appareil détecté sur 192.168.137.0/24.")
            } else {
                VStack(spacing: 7) {
                    ForEach(overview.activeClients) { client in
                        wifiRow(client)
                    }
                }
            }

            if !overview.allKnownDevices.isEmpty {
                SectionTitle(text: "Appareils connus")
                VStack(spacing: 5) {
                    ForEach(overview.allKnownDevices) { device in
                        HStack(spacing: 6) {
                            Circle()
                                .fill((device.status ?? "").uppercased() == "BLOCKED" ? KixouTheme.red : KixouTheme.green)
                                .frame(width: 5, height: 5)
                            Text(device.name ?? device.mac ?? "Appareil")
                                .font(.kixou(size: 10, weight: .medium, design: .rounded))
                                .foregroundStyle(KixouTheme.text)
                                .lineLimit(1)
                            Spacer()
                            TechBadge(text: device.status ?? "TRUSTED",
                                      tone: (device.status ?? "").uppercased() == "BLOCKED" ? .red : .green)
                        }
                    }
                }
            }
        }
    }

    private func wifiRow(_ client: WifiClient) -> some View {
        let status = (client.status ?? "").uppercased()
        return HStack(spacing: 8) {
            Image(systemName: status == "BLOCKED" ? "xmark.circle.fill" : "wifi")
                .font(.kixou(size: 12, weight: .semibold))
                .foregroundStyle(status == "BLOCKED" ? KixouTheme.red : KixouTheme.cyan)
            VStack(alignment: .leading, spacing: 1) {
                Text(client.name ?? client.ip ?? "Appareil")
                    .font(.kixou(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(KixouTheme.text)
                Text("\(client.ip ?? "--") · \(client.mac ?? "--") · \(client.vendor ?? "Vendor ?")")
                    .font(.kixou(size: 8.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(KixouTheme.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            TechBadge(text: status.isEmpty ? "UNKNOWN" : status,
                      tone: status == "TRUSTED" ? .green : status == "BLOCKED" ? .red : .orange)
            if status == "BLOCKED" {
                MiniButton(title: "Débloquer", icon: "lock.open", tone: .green) {
                    Task { await api.unblockWifi(client) }
                }
            } else if status == "UNKNOWN" {
                MiniButton(title: "Trust", icon: "checkmark", tone: .green) {
                    Task { await api.trustWifi(client) }
                }
                MiniButton(title: "Block", icon: "hand.raised", tone: .red) {
                    Task { await api.blockWifi(client) }
                }
            }
        }
    }

    private func statPill(_ label: String, _ value: String, _ tone: KixouTone) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.kixou(size: 17, weight: .heavy, design: .rounded))
                .foregroundStyle(tone.color)
            Text(label.uppercased())
                .font(.kixou(size: 7.5, weight: .heavy, design: .rounded))
                .foregroundStyle(KixouTheme.muted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10).fill(tone.background))
    }

    // MARK: - Whitelist

    private var whitelistCard: some View {
        KixouCard(title: "Whitelist hotspot", icon: "list.bullet.rectangle",
                  badge: "\(api.whitelist.count) MAC", badgeTone: .purple) {
            if api.whitelist.isEmpty {
                EmptyStateRow(text: "Aucune MAC autorisée pour le moment.")
            } else {
                VStack(spacing: 6) {
                    ForEach(api.whitelist, id: \.self) { mac in
                        HStack(spacing: 6) {
                            Text(mac)
                                .font(.kixou(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(KixouTheme.text)
                            Spacer()
                            Button {
                                var list = api.whitelist
                                list.removeAll { $0 == mac }
                                Task { await api.saveWhitelist(list) }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.kixou(size: 9, weight: .bold))
                                    .foregroundStyle(KixouTheme.red)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }

            HStack(spacing: 8) {
                TextField("AA:BB:CC:DD:EE:FF", text: $newMac)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .font(.kixou(size: 11, weight: .medium, design: .monospaced))
                    .padding(9)
                    .background(RoundedRectangle(cornerRadius: 9).fill(KixouTheme.cardRaised))
                Button {
                    let value = newMac.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    guard !value.isEmpty else { return }
                    var list = api.whitelist
                    if !list.contains(value) { list.append(value) }
                    newMac = ""
                    Task { await api.saveWhitelist(list) }
                } label: {
                    Image(systemName: "plus")
                        .font(.kixou(size: 12, weight: .bold))
                        .foregroundStyle(.black.opacity(0.8))
                        .frame(width: 34, height: 34)
                        .background(RoundedRectangle(cornerRadius: 9).fill(KixouTheme.cyan))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - QoS

    private var qosCard: some View {
        let status = api.qos
        return KixouCard(title: "QoS & priorité", icon: "speedometer",
                         badge: (status.qosEnabled ?? false) ? "VIP" : "OFF",
                         badgeTone: (status.qosEnabled ?? false) ? .green : .neutral) {
            HStack(spacing: 8) {
                statPill("Hotspot", Fmt.number(status.hotspotMbps, digits: 1), .cyan)
                statPill("PC", Fmt.number(status.pcTotalMbps, digits: 1), .purple)
                statPill("WAN", Fmt.number(status.totalWanMbps, digits: 1), .green)
            }
            Text("Débits en Mbps — le PC et le hotspot partagent la même liaison montante.")
                .font(.kixou(size: 8.5, weight: .regular, design: .rounded))
                .foregroundStyle(KixouTheme.muted)

            ToggleRow(title: "Priorité hotspot (VIP)",
                      subtitle: "L'iPhone passe devant les téléchargements du PC",
                      isOn: Binding(
                        get: { api.qos.qosEnabled ?? false },
                        set: { value in Task { await api.setQosVip(value) } }
                      ))

            ToggleRow(title: "Pause Windows Update",
                      subtitle: "Suspend les téléchargements lourds en arrière-plan",
                      badge: (status.wuPaused ?? status.updatesPaused ?? false) ? "PAUSED" : "ACTIVE",
                      badgeTone: (status.wuPaused ?? status.updatesPaused ?? false) ? .orange : .green,
                      isOn: Binding(
                        get: { api.qos.wuPaused ?? api.qos.updatesPaused ?? false },
                        set: { value in Task { await api.setPauseUpdates(value) } }
                      ))

            VStack(alignment: .leading, spacing: 6) {
                Text("PLAFOND ARRIÈRE-PLAN")
                    .font(.kixou(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(KixouTheme.muted)
                HStack(spacing: 6) {
                    ForEach(["uncapped", "10mbps", "5mbps", "1mbps", "100kbps"], id: \.self) { preset in
                        presetButton(preset)
                    }
                }
            }
        }
    }

    private func presetButton(_ preset: String) -> some View {
        let active = (api.qos.capPreset ?? api.qos.activeProfile ?? "uncapped") == preset
        return Button {
            Task { await api.setQosCap(preset) }
        } label: {
            Text(presetLabel(preset))
                .font(.kixou(size: 8.5, weight: .bold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(active ? KixouTheme.cyan : KixouTheme.cardRaised)
                )
                .foregroundStyle(active ? Color.black.opacity(0.8) : KixouTheme.muted)
        }
        .buttonStyle(.plain)
    }

    private func presetLabel(_ preset: String) -> String {
        switch preset {
        case "uncapped": return "∞"
        case "10mbps": return "10M"
        case "5mbps": return "5M"
        case "1mbps": return "1M"
        case "100kbps": return "100K"
        default: return preset
        }
    }

    // MARK: - Tools

    private var toolsCard: some View {
        KixouCard(title: "Diagnostic réseau", icon: "stethoscope", badge: "LIVE", badgeTone: .cyan) {
            HStack(spacing: 8) {
                TextField("1.1.1.1", text: $pingTarget)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.kixou(size: 11, weight: .medium, design: .monospaced))
                    .padding(9)
                    .background(RoundedRectangle(cornerRadius: 9).fill(KixouTheme.cardRaised))
                ActionButton(title: "Ping", icon: "waveform.path.ecg", tone: .cyan, compact: true) {
                    Task { await api.runPing(target: pingTarget) }
                }
                .frame(width: 90)
            }

            if let ping = api.pingResult {
                MetricRow(label: "Latence \(ping.target ?? pingTarget)",
                          value: ping.ok == true ? "\(ping.latencyMs ?? 0) ms" : (ping.error ?? "Échec"),
                          tone: ping.ok == true ? .green : .red)
            }

            SectionTitle(text: "Journal hotspot")
            if api.hotspotEvents.isEmpty {
                EmptyStateRow(text: "Aucun événement hotspot récent.")
            } else {
                VStack(spacing: 5) {
                    ForEach(api.hotspotEvents.prefix(12)) { event in
                        HStack(alignment: .top, spacing: 6) {
                            Text(event.timestamp ?? "")
                                .font(.kixou(size: 8, weight: .medium, design: .monospaced))
                                .foregroundStyle(KixouTheme.muted)
                                .frame(width: 108, alignment: .leading)
                            Text(event.message ?? event.type ?? "")
                                .font(.kixou(size: 9.5, weight: .medium, design: .rounded))
                                .foregroundStyle(KixouTheme.text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
    }
}
