import SwiftUI

struct MoreView: View {
    @EnvironmentObject var api: KixouAPI
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: KixouSpace.section) {
                    ConsoleHeader(eyebrow: "Kixou · Système",
                                  title: "Plus",
                                  subtitle: "Outils, réglages et connexion",
                                  trailing: AnyView(ConnectionStatusButton()))
                    controlCard
                    insightsCard
                    systemCard
                    connectionCard
                    aboutCard
                }
                .padding(.horizontal, KixouTheme.gutter)
                .padding(.top, KixouSpace.xs)
                .padding(.bottom, KixouSpace.xxl)
            }
            .scrollIndicators(.hidden)
            .background(KixouBackground())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showSettings) {
                ConnectionSettingsView()
                    .environmentObject(api)
            }
            .task {
                await api.fetchPowerMeter()
                await api.fetchPowerTarget()
                await api.fetchLeanStatus()
                await api.fetchTweaks()
            }
        }
    }

    // MARK: - Mesures & énergie

    private var insightsCard: some View {
        KixouCard(title: "Mesures & énergie") {
            VStack(spacing: 0) {
                NavigationLink {
                    PowerMeterView()
                } label: {
                    KixouLinkRow(title: "Prise connectée",
                                 subtitle: api.powerMeter.isLive
                                    ? "\(Fmt.watts(api.powerMeter.watts, digits: 1)) mesurés sur le secteur"
                                    : "Mesurer la puissance réelle du PC",
                                 icon: "power",
                                 badge: api.powerMeter.isLive ? "MESURÉ" : nil,
                                 tone: .green)
                }
                .buttonStyle(KixouPressStyle())

                rowDivider

                NavigationLink {
                    TargetPowerView()
                } label: {
                    KixouLinkRow(title: "Cible de puissance",
                                 subtitle: "Plafond en watts appliqué par paliers",
                                 icon: "target",
                                 badge: api.powerTarget.enabled == true
                                    ? "\(Fmt.number(api.powerTarget.targetWatts, digits: 0)) W"
                                    : nil,
                                 tone: .cyan)
                }
                .buttonStyle(KixouPressStyle())

                rowDivider

                NavigationLink {
                    AppEnergyView()
                } label: {
                    KixouLinkRow(title: "Énergie par app",
                                 subtitle: "Quelles applications coûtent des Wh",
                                 icon: "chart.bar.fill")
                }
                .buttonStyle(KixouPressStyle())

                rowDivider

                NavigationLink {
                    ReportView()
                } label: {
                    KixouLinkRow(title: "Rapport mensuel",
                                 subtitle: "kWh, coût, CO₂ et image à partager",
                                 icon: "doc.text")
                }
                .buttonStyle(KixouPressStyle())

                rowDivider

                NavigationLink {
                    AuditView()
                } label: {
                    KixouLinkRow(title: "Journal d'audit",
                                 subtitle: "Qui a changé quel réglage, avant et après",
                                 icon: "list.bullet")
                }
                .buttonStyle(KixouPressStyle())
            }
        }
    }

    private var controlCard: some View {
        KixouCard(title: "Contrôle") {
            VStack(spacing: 0) {
                NavigationLink {
                    NightView()
                } label: {
                    row(title: "Mode nuit",
                        subtitle: "Silence, écrans et périphériques",
                        icon: "moon.stars",
                        badge: api.isNightActive ? "Actif" : nil,
                        tone: api.isNightActive ? .cyan : .neutral)
                }
                .buttonStyle(KixouPressStyle())

                rowDivider

                NavigationLink {
                    ScreenView()
                } label: {
                    row(title: "Écran distant",
                        subtitle: "Capture, trackpad, clavier et apps",
                        icon: "display",
                        badge: api.isConnected ? "Live" : nil,
                        tone: .green)
                }
                .buttonStyle(KixouPressStyle())

                rowDivider

                NavigationLink {
                    FilesView()
                } label: {
                    row(title: "Fichiers",
                        subtitle: "Dropzone, partage et presse-papiers",
                        icon: "folder")
                }
                .buttonStyle(KixouPressStyle())

                rowDivider

                NavigationLink {
                    LeanView()
                } label: {
                    row(title: "Lean 4",
                        subtitle: "Écrire et exécuter du code Lean sur le PC",
                        icon: "chevron.left.forwardslash.chevron.right",
                        badge: api.leanStatusError == nil && api.leanStatus.isAvailable
                            ? api.leanStatus.version.map { "Lean \($0)" }
                            : nil,
                        tone: .cyan)
                }
                .buttonStyle(KixouPressStyle())

                rowDivider

                NavigationLink {
                    TweaksView()
                } label: {
                    row(title: "Tweaks",
                        subtitle: "Réglages réversibles du PC",
                        icon: "wrench.and.screwdriver",
                        badge: tweaksBadge,
                        tone: .cyan)
                }
                .buttonStyle(KixouPressStyle())
            }
        }
    }

    private var tweaksBadge: String? {
        let changed = api.tweaks?.changed ?? 0
        return changed > 0 ? "\(changed) mod." : nil
    }

    private var systemCard: some View {
        KixouCard(title: "Système") {
            NavigationLink {
                SystemView()
            } label: {
                row(title: "Système et réglages",
                    subtitle: "Boot, processus, alertes et diagnostic",
                    icon: "gearshape")
            }
            .buttonStyle(KixouPressStyle())
        }
    }

    private var connectionCard: some View {
        KixouCard(title: "Connexion", badge: api.isConnected ? "En ligne" : "Hors ligne",
                  badgeTone: api.isConnected ? .green : .red) {
            Button {
                KixouHaptics.tap()
                showSettings = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "network")
                        .font(.system(size: 16, weight: .regular))
                        .foregroundStyle(KixouTheme.secondary)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Serveur et sécurité")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(KixouTheme.text)
                        Text(api.baseURL)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(KixouTheme.muted)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(KixouTheme.muted)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(KixouPressStyle())

            Hairline()

            HStack(spacing: 8) {
                Image(systemName: api.useHTTPS ? "lock.fill" : "exclamationmark.triangle")
                    .font(.system(size: 11))
                    .foregroundStyle(api.useHTTPS ? KixouTheme.green : KixouTheme.orange)
                Text(api.useHTTPS ? "Transport chiffré (HTTPS)" : "Transport HTTP : le jeton circule en clair sur le LAN.")
                    .font(.system(size: 11))
                    .foregroundStyle(api.useHTTPS ? KixouTheme.muted : KixouTheme.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var aboutCard: some View {
        KixouCard(title: "Application") {
            HStack {
                Text("Version")
                    .font(.system(size: 13))
                    .foregroundStyle(KixouTheme.secondary)
                Spacer()
                Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "2.3")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(KixouTheme.muted)
            }
            Text("Kixou Control Center · pilotage local du PC depuis l'iPhone et l'iPad.")
                .font(.system(size: 11))
                .foregroundStyle(KixouTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(title: String, subtitle: String, icon: String,
                     badge: String? = nil, tone: KixouTone = .neutral) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .regular))
                .foregroundStyle(KixouTheme.secondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(KixouTheme.text)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(KixouTheme.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if let badge {
                TechBadge(text: badge, tone: tone)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(KixouTheme.muted.opacity(0.7))
        }
        .frame(minHeight: 46)
        .contentShape(Rectangle())
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(KixouTheme.stroke)
            .frame(height: 1)
    }
}
