import SwiftUI

/// First-launch walkthrough: a native paged `TabView` with one symbol per
/// page, a title, a short body and a single prominent call to action.
struct OnboardingView: View {
    @EnvironmentObject var api: KixouAPI
    let onFinish: () -> Void

    @State private var page = 0

    private let pages: [OnboardingPage] = [
        OnboardingPage(
            icon: "antenna.radiowaves.left.and.right",
            title: T("Retrouve ton PC"),
            body: T("Connecte l'iPhone au hotspot du PC (192.168.137.1) ou au même réseau que la Box. L'app cherche le serveur Kixou toute seule.")
        ),
        OnboardingPage(
            icon: "lock.shield",
            title: T("Appaire en un scan"),
            body: T("Le jeton d'accès est affiché par le PC au démarrage. Collez-le ou scannez le QR de pairage dans Connexion. Il reste dans le trousseau iOS.")
        ),
        OnboardingPage(
            icon: "display.and.arrow.down",
            title: T("Tout piloter"),
            body: T("Écran distant, scènes, fichiers, terminal, énergie et réveil à distance. Les actions sûres sont rejouées dès que le PC revient en ligne.")
        )
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button(T("Passer")) {
                    KixouHaptics.tap()
                    onFinish()
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 12)

            TabView(selection: $page) {
                ForEach(pages.indices, id: \.self) { index in
                    pageView(pages[index], index: index)
                        .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))

            Button {
                KixouHaptics.tap()
                if page < pages.count - 1 {
                    withAnimation(.snappy) { page += 1 }
                } else {
                    onFinish()
                }
            } label: {
                Text(page < pages.count - 1 ? T("Continuer") : T("Ouvrir Control Center"))
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.horizontal, 24)
            .padding(.bottom, 20)
        }
        .background(KixouBackground())
    }

    private func pageView(_ item: OnboardingPage, index: Int) -> some View {
        VStack(spacing: 20) {
            Spacer(minLength: 8)
            Image(systemName: item.icon)
                .font(.system(size: 48, weight: .regular))
                .foregroundStyle(KixouTheme.accent)
                .frame(width: 112, height: 112)
                .background(Color(.secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            VStack(spacing: 8) {
                Text(item.title)
                    .font(.title.weight(.bold))
                    .foregroundStyle(KixouTheme.text)
                    .multilineTextAlignment(.center)
                Text(item.body)
                    .font(.body)
                    .foregroundStyle(KixouTheme.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12)
            if index == 1 {
                Label(api.apiToken.isEmpty ? T("Jeton non configuré") : T("Jeton enregistré"),
                      systemImage: api.apiToken.isEmpty ? "key.slash" : "checkmark.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(api.apiToken.isEmpty ? KixouTheme.orange : KixouTheme.green)
            }
            Spacer()
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
    }
}

private struct OnboardingPage {
    let icon: String
    let title: String
    let body: String
}
