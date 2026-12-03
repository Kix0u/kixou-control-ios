import SwiftUI

/// First-launch walkthrough: connection, token, and the features that are not
/// obvious from the tab bar (remote screen, scenes, offline queue).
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
                HStack {
                    Text("KIXOU CONTROL")
                        .font(.kixou(size: 10, weight: .semibold, design: .monospaced))
                        .tracking(2)
                        .foregroundStyle(KixouTheme.muted)
                    Spacer()
                    Button("Passer") { onFinish() }
                        .font(.kixou(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(KixouTheme.muted)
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
                            .fill(index == page ? KixouTheme.accent : KixouTheme.strokeStrong)
                            .frame(width: index == page ? 22 : 7, height: 7)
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
                            .font(.kixou(size: 15, weight: .semibold, design: .rounded))
                        Image(systemName: page < pages.count - 1 ? "arrow.right" : "checkmark")
                            .font(.kixou(size: 13, weight: .bold))
                    }
                    .foregroundStyle(.black.opacity(0.85))
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(KixouTheme.accent,
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(KixouPressStyle())
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
        }
    }

    private func pageView(_ item: OnboardingPage) -> some View {
        VStack(spacing: 22) {
            Spacer()
            ZStack {
                Circle()
                    .fill(KixouTheme.accent.opacity(0.12))
                    .frame(width: 150, height: 150)
                Circle()
                    .strokeBorder(KixouTheme.accent.opacity(0.25), lineWidth: 1)
                    .frame(width: 120, height: 120)
                Image(systemName: item.icon)
                    .font(.system(size: 48, weight: .light))
                    .foregroundStyle(KixouTheme.accent)
            }
            VStack(spacing: 10) {
                Text(item.title)
                    .font(.kixou(size: 26, weight: .semibold, design: .rounded))
                    .foregroundStyle(KixouTheme.text)
                    .multilineTextAlignment(.center)
                Text(item.body)
                    .font(.kixou(size: 14, weight: .regular, design: .rounded))
                    .foregroundStyle(KixouTheme.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .padding(.horizontal, 12)
            }
            if page == 1 {
                HStack(spacing: 7) {
                    Circle()
                        .fill(api.apiToken.isEmpty ? KixouTheme.orange : KixouTheme.green)
                        .frame(width: 7, height: 7)
                    Text(api.apiToken.isEmpty ? "Jeton non configuré" : "Jeton enregistré")
                        .font(.kixou(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(KixouTheme.muted)
                }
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
