import SwiftUI

/// Configuration profiles: Lock Screen footnote and supervision
/// (SharedDeviceConfiguration.plist + CloudConfigurationDetails.plist).
struct ConfigTweaksView: View {
    @EnvironmentObject private var config: ConfigTweaksStore
    @AppStorage("kit_config_auto_respring") private var autoRespring = false
    @State private var showRespring = false
    @State private var pendingReset = false

    var body: some View {
        List {
            previewSection
            if config.accessDenied {
                accessSection
            } else {
                formSection
                actionsSection
            }
            Section {
                Text(T("Les réglages sont écrits dans SharedDeviceConfiguration.plist (LockScreenFootnote) et CloudConfigurationDetails.plist (IsSupervised, OrganizationName) du groupe système configurationprofiles."))
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .navigationTitle(T("Écran verrouillé et supervision"))
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $showRespring) { NeoSpringView() }
        .kitAlert(T("Écran verrouillé et supervision"), message: $config.message)
        .alert(T("Réinitialiser la configuration ?"), isPresented: $pendingReset) {
            Button(T("Annuler"), role: .cancel) {}
            Button(T("Réinitialiser"), role: .destructive) {
                Task {
                    await config.reset()
                    if config.shouldRespring && autoRespring {
                        config.shouldRespring = false
                        showRespring = true
                    }
                }
            }
        } message: {
            Text(T("La note d'écran verrouillé est supprimée et l'appareil n'est plus supervisé (IsSupervised = false, OrganizationName retiré)."))
        }
        .task {
            if !config.loaded && !config.isBusy { await config.load() }
        }
    }

    private var previewSection: some View {
        Section {
            VStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.black)
                    VStack(spacing: 6) {
                        Text("9:41")
                            .font(.system(size: 46, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        Text(config.footnote.isEmpty ? " " : config.footnote)
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 20)
                        Capsule()
                            .fill(.white.opacity(0.5))
                            .frame(width: 120, height: 4)
                            .padding(.top, 10)
                    }
                    .padding(.vertical, 16)
                }
                .frame(height: 160)
                TechBadge(text: config.supervised
                          ? (config.organizationName.isEmpty ? T("SUPERVISÉ") : T("SUPERVISÉ · %@", String(describing: config.organizationName)))
                          : T("NON SUPERVISÉ"),
                          tone: config.supervised ? .orange : .neutral)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
        } header: {
            Text(T("Aperçu écran verrouillé"))
        }
    }

    private var accessSection: some View {
        Section {
            Text(config.message ?? T("Accès refusé au dossier ConfigurationProfiles."))
                .font(.footnote)
                .foregroundStyle(KixouTheme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Task { await config.load() }
            } label: {
                Label(T("Réessayer la lecture"), systemImage: "arrow.clockwise")
            }
        } header: {
            HStack(spacing: 6) {
                Text(T("Accès refusé"))
                Spacer(minLength: 4)
                TechBadge(text: T("ERREUR"), tone: .red)
            }
        }
    }

    private var formSection: some View {
        Section {
            TextField(T("Ex. Votre nom ou un message court"), text: $config.footnote)
            HStack {
                Text(T("Une seule ligne, 256 caractères maximum."))
                    .font(.caption)
                    .foregroundStyle(KixouTheme.secondary)
                Spacer()
                Text("\(config.footnote.count) / 256")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(config.footnote.count > 256 ? KixouTheme.red : KixouTheme.secondary)
            }
            ToggleRow(
                title: T("Activer la supervision"),
                subtitle: T("Déclare l'appareil comme supervisé (IsSupervised = true) avec un nom d'organisation. N'utilisez pas cette option si l'appareil est déjà configuré MDM."),
                badge: T("PRUDENCE"),
                badgeTone: .red,
                isOn: $config.supervised,
                danger: true
            )
            if config.supervised {
                KITNotice(text: T("Un écran de configuration peut apparaître après le respring. Utilisez cette option à vos risques."), tone: .red, icon: "exclamationmark.octagon.fill")
                TextField(T("Nom de l'organisation"), text: $config.organizationName)
            }
        } header: {
            HStack(spacing: 6) {
                Text("Personnalisation")
                if config.loaded {
                    Spacer(minLength: 4)
                    TechBadge(text: T("CHARGÉ"), tone: .green)
                }
            }
        }
    }

    private var actionsSection: some View {
        Section {
            ToggleRow(title: T("Respring automatique après application"),
                      subtitle: T("Ouvrez NeoSpring dès que l'écriture réussit."),
                      isOn: $autoRespring)
            Button {
                KixouHaptics.tap()
                Task {
                    await config.apply()
                    if config.shouldRespring && autoRespring {
                        config.shouldRespring = false
                        showRespring = true
                    }
                }
            } label: {
                Label(config.isBusy ? T("Traitement…") : T("Appliquer la configuration"), systemImage: "checkmark.circle.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(KixouTheme.green)
            .disabled(config.isBusy || !config.loaded)
            if config.shouldRespring {
                Button {
                    config.shouldRespring = false
                    showRespring = true
                } label: {
                    Label(T("Respring maintenant"), systemImage: "arrow.clockwise")
                }
            }
            Button {
                Task { await config.load() }
            } label: {
                Label(T("Relire"), systemImage: "arrow.clockwise")
            }
            .disabled(config.isBusy)
            Button(role: .destructive) {
                pendingReset = true
            } label: {
                Label(T("Réinitialiser la configuration"), systemImage: "arrow.uturn.backward")
            }
            .disabled(config.isBusy || !config.loaded)
            if config.isBusy {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(T("Traitement…"))
                        .font(.subheadline)
                        .foregroundStyle(KixouTheme.secondary)
                }
            }
        } header: {
            HStack(spacing: 6) {
                Text(T("Appliquer"))
                if config.shouldRespring {
                    Spacer(minLength: 4)
                    TechBadge(text: T("RESPRING CONSEILLÉ"), tone: .orange)
                }
            }
        }
    }
}
