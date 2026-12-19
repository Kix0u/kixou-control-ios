import SwiftUI

/// Configuration profiles: Lock Screen footnote and supervision
/// (SharedDeviceConfiguration.plist + CloudConfigurationDetails.plist).
struct ConfigTweaksView: View {
    @EnvironmentObject private var config: ConfigTweaksStore
    @AppStorage("kit_config_auto_respring") private var autoRespring = false
    @State private var showRespring = false
    @State private var pendingReset = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                previewCard
                if config.accessDenied {
                    accessCard
                } else {
                    formCard
                    actionsCard
                }
                Text("Les réglages sont écrits dans SharedDeviceConfiguration.plist (LockScreenFootnote) et CloudConfigurationDetails.plist (IsSupervised, OrganizationName) du groupe système configurationprofiles. Si l'appareil est déjà configuré MDM, n'utilise pas la supervision : un écran de configuration peut apparaître après un respring.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(KixouTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, KixouSpace.page)
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .background(KixouBackground())
        .navigationTitle("Configuration")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $showRespring) { NeoSpringView() }
        .kitAlert("Configuration", message: $config.message)
        .alert("Réinitialiser la configuration ?", isPresented: $pendingReset) {
            Button("Annuler", role: .cancel) {}
            Button("Réinitialiser", role: .destructive) {
                Task {
                    await config.reset()
                    if config.shouldRespring && autoRespring {
                        config.shouldRespring = false
                        showRespring = true
                    }
                }
            }
        } message: {
            Text("La note d'écran verrouillé est supprimée et l'appareil n'est plus supervisé (IsSupervised = false, OrganizationName retiré).")
        }
        .task {
            if !config.loaded && !config.isBusy { await config.load() }
        }
    }

    private var previewCard: some View {
        KixouCard(title: "Aperçu écran verrouillé", icon: "lock.display") {
            VStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(
                            LinearGradient(colors: [Color(hex: 0x1C2547), Color(hex: 0x0B1020)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing)
                        )
                    RadialGradient(colors: [KixouTheme.accent.opacity(0.25), .clear],
                                   center: .topTrailing, startRadius: 2, endRadius: 180)
                        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    VStack(spacing: 8) {
                        Text("9:41")
                            .font(.system(size: 46, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        Text(config.footnote.isEmpty ? " " : config.footnote)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.78))
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 20)
                        Capsule()
                            .fill(.white.opacity(0.55))
                            .frame(width: 130, height: 4)
                            .padding(.top, 12)
                    }
                    .padding(.vertical, 18)
                }
                .frame(height: 168)
                if config.supervised {
                    TechBadge(text: config.organizationName.isEmpty ? "SUPERVISÉ" : "SUPERVISÉ · \(config.organizationName)", tone: .orange)
                } else {
                    TechBadge(text: "NON SUPERVISÉ", tone: .neutral)
                }
            }
        }
    }

    private var accessCard: some View {
        KixouCard(title: "Accès refusé", icon: "lock.slash", badge: "ERREUR", badgeTone: .red) {
            VStack(alignment: .leading, spacing: 10) {
                Text(config.message ?? "Accès refusé au dossier ConfigurationProfiles.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ActionButton(title: "Réessayer la lecture", icon: "arrow.clockwise", tone: .cyan, compact: true) {
                    Task { await config.load() }
                }
            }
        }
    }

    private var formCard: some View {
        KixouCard(title: "Personnalisation", icon: "text.below.photo",
                  badge: config.loaded ? "CHARGÉ" : nil, badgeTone: .green) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("NOTE SOUS L'HEURE (FOOTNOTE)")
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .tracking(1.2)
                        .foregroundStyle(KixouTheme.muted)
                    KITTextField(placeholder: "Ex. Ton nom ou un message court", text: $config.footnote, monospaced: false)
                    HStack {
                        Text("Une seule ligne, 256 caractères maximum.")
                            .font(.system(size: 11))
                            .foregroundStyle(KixouTheme.muted)
                        Spacer()
                        Text("\(config.footnote.count) / 256")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(config.footnote.count > 256 ? KixouTheme.red : KixouTheme.muted)
                    }
                }
                Hairline()
                ToggleRow(
                    title: "Activer la supervision",
                    subtitle: "Déclare l'appareil comme supervisé (IsSupervised = true) avec un nom d'organisation. N'utilise pas cette option si l'appareil est déjà configuré MDM.",
                    badge: "PRUDENCE",
                    badgeTone: .red,
                    isOn: $config.supervised,
                    danger: true
                )
                if config.supervised {
                    KITNotice(text: "Un écran de configuration peut apparaître après le respring. Utilise cette option à tes risques.", tone: .red, icon: "exclamationmark.octagon.fill")
                    VStack(alignment: .leading, spacing: 6) {
                        Text("NOM DE L'ORGANISATION")
                            .font(.system(size: 10.5, weight: .bold, design: .rounded))
                            .tracking(1.2)
                            .foregroundStyle(KixouTheme.muted)
                        KITTextField(placeholder: "Organisation", text: $config.organizationName, monospaced: false)
                    }
                }
            }
        }
    }

    private var actionsCard: some View {
        KixouCard(title: "Appliquer", icon: "checkmark.seal",
                  badge: config.shouldRespring ? "RESPRING CONSEILLÉ" : nil, badgeTone: .orange) {
            VStack(alignment: .leading, spacing: 12) {
                ToggleRow(title: "Respring automatique après application",
                          subtitle: "Ouvre NeoSpring dès que l'écriture réussit.",
                          isOn: $autoRespring)
                ActionButton(title: config.isBusy ? "Traitement…" : "Appliquer la configuration", icon: "checkmark.circle.fill",
                             tone: .green) {
                    KixouHaptics.tap()
                    Task {
                        await config.apply()
                        if config.shouldRespring && autoRespring {
                            config.shouldRespring = false
                            showRespring = true
                        }
                    }
                }
                .disabled(config.isBusy || !config.loaded)
                if config.shouldRespring {
                    ActionButton(title: "Respring maintenant", icon: "arrow.clockwise", tone: .cyan, compact: true) {
                        config.shouldRespring = false
                        showRespring = true
                    }
                }
                HStack(spacing: 8) {
                    MiniButton(title: "Relire", icon: "arrow.clockwise") {
                        Task { await config.load() }
                    }
                    .disabled(config.isBusy)
                    MiniButton(title: "Réinitialiser", icon: "arrow.uturn.backward", tone: .red) {
                        pendingReset = true
                    }
                    .disabled(config.isBusy || !config.loaded)
                }
                if config.isBusy { ProgressView().tint(KixouTheme.accent) }
            }
        }
    }
}
