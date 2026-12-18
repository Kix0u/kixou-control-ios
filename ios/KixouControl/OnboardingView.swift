import SwiftUI

/// First-launch walkthrough in the Aurora style: a glowing orb per page, the
/// copy on one glass card, and an amber gradient call to action.
struct OnboardingView: View {
    @EnvironmentObject var api: KixouAPI
    let onFinish: () -> Void

    @State private var page = 0

    private let pages: [OnboardingPage] = [
        OnboardingPage(
            icon: "antenna.radiowaves.left.and.right",
            title: "Retrouve ton PC",
            body: "Connecte l'iPhone au hotspot du PC (192.168.137.1) ou au même réseau que la Box. L'app cherche le serveur Kixou toute seule."
        ),
        OnboardingPage(
            icon: "lock.shield",
            title: "Appaire en un scan",
            body: "Le jeton d'accès est affiché par le PC au démarrage. Colle-le ou scanne le QR d'appairage dans Connexion. Il reste dans le trousseau iOS."
        ),
        OnboardingPage(
            icon: "display.and.arrow.down",
            title: "Tout piloter",
            body: "Écran distant, scènes, fichiers, terminal, énergie et réveil à distance. Les actions sûres sont rejouées dès que le PC revient en ligne."
        )
    ]

    var body: some View {
        ZStack {
            KixouBackground()
            VStack(spacing: 0) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(KixouTheme.accent)
                        .frame(width: 6, height: 6)
                        .shadow(color: KixouTheme.accent.opacity(0.8), radius: 4)
                    Text("KIXOU CONTROL")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .tracking(2.2)
                        .foregroundStyle(KixouTheme.secondary)
                    Spacer()
                    Button {
                        KixouHaptics.tap()
                        onFinish()
                    } label: {
                        Text("Passer")
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .foregroundStyle(KixouTheme.secondary)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 34)
                            .background(Capsule().fill(Color.white.opacity(0.06)))
                            .overlay(Capsule().strokeBorder(KixouTheme.stroke, lineWidth: 1))
                    }
                    .buttonStyle(KixouPressStyle())
                }
                .padding(.horizontal, 24)
                .padding(.top, 18)

                TabView(selection: $page) {
                    ForEach(pages.indices, id: \.self) { index in
                        pageView(pages[index])
                            .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))

                HStack(spacing: 7) {
                    ForEach(pages.indices, id: \.self) { index in
                        Capsule()
                            .fill(index == page ? AnyShapeStyle(KixouTheme.accentGradient) : AnyShapeStyle(Color.white.opacity(0.14)))
                            .frame(width: index == page ? 24 : 7, height: 7)
                            .animation(.snappy, value: page)
                    }
                }
                .padding(.bottom, 18)

                Button {
                    KixouHaptics.tap()
                    if page < pages.count - 1 {
                        withAnimation(.snappy) { page += 1 }
                    } else {
                        onFinish()
                    }
                } label: {
                    HStack(spacing: 8) {
                        Text(page < pages.count - 1 ? "Continuer" : "Ouvrir Control Center")
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                        Image(systemName: page < pages.count - 1 ? "arrow.right" : "checkmark")
                            .font(.system(size: 13, weight: .heavy))
                    }
                    .foregroundStyle(Color(hex: 0x1B1305))
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(KixouTheme.accentGradient)
                            .overlay {
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                            }
                            .shadow(color: KixouTheme.accent.opacity(0.35), radius: 14, y: 7)
                    }
                }
                .buttonStyle(KixouPressStyle())
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
        }
    }

    private func pageView(_ item: OnboardingPage) -> some View {
        VStack(spacing: 24) {
            Spacer(minLength: 8)
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [KixouTheme.accent.opacity(0.34), KixouTheme.accent.opacity(0.02)],
                                         center: .center, startRadius: 4, endRadius: 96))
                    .frame(width: 190, height: 190)
                Circle()
                    .fill(KixouTheme.cardGradient)
                    .frame(width: 112, height: 112)
                    .overlay(Circle().strokeBorder(KixouTheme.cardStroke, lineWidth: 1))
                    .shadow(color: KixouTheme.accent.opacity(0.25), radius: 18, y: 8)
                Image(systemName: item.icon)
                    .font(.system(size: 44, weight: .medium))
                    .foregroundStyle(LinearGradient(colors: [Color(hex: 0xFFE0A8), KixouTheme.accent],
                                                    startPoint: .top, endPoint: .bottom))
            }
            VStack(spacing: 10) {
                Text(item.title)
                    .font(.system(size: 27, weight: .heavy, design: .rounded))
                    .foregroundStyle(KixouTheme.text)
                    .multilineTextAlignment(.center)
                Text(item.body)
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundStyle(KixouTheme.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
            }
            .padding(22)
            .frame(maxWidth: .infinity)
            .background {
                RoundedRectangle(cornerRadius: KixouTheme.cardRadius, style: .continuous)
                    .fill(KixouTheme.cardGradient)
            }
            .overlay {
                RoundedRectangle(cornerRadius: KixouTheme.cardRadius, style: .continuous)
                    .strokeBorder(KixouTheme.cardStroke, lineWidth: 1)
            }
            .padding(.horizontal, 6)
            if page == 1 {
                HStack(spacing: 7) {
                    Circle()
                        .fill(api.apiToken.isEmpty ? KixouTheme.orange : KixouTheme.green)
                        .frame(width: 7, height: 7)
                    Text(api.apiToken.isEmpty ? "Jeton non configuré" : "Jeton enregistré")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(api.apiToken.isEmpty ? KixouTheme.orange : KixouTheme.green)
                }
                .padding(.horizontal, 11)
                .frame(minHeight: 28)
                .background(Capsule().fill((api.apiToken.isEmpty ? KixouTheme.orange : KixouTheme.green).opacity(0.12)))
                .overlay(Capsule().strokeBorder((api.apiToken.isEmpty ? KixouTheme.orange : KixouTheme.green).opacity(0.28), lineWidth: 1))
            }
            Spacer()
            Spacer()
        }
        .padding(.horizontal, 24)
    }
}

private struct OnboardingPage {
    let icon: String
    let title: String
    let body: String
}
