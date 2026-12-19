import SwiftUI

// MARK: - Router

/// Routes between the five top-level tabs and keeps every visited tab mounted,
/// so a tab keeps its scroll position and state when the user comes back.
final class KixouRouter: ObservableObject {
    @Published var tab: KixouTab = .home
    @Published private(set) var mounted: Set<KixouTab> = [.home]

    func select(_ tab: KixouTab) {
        mounted.insert(tab)
        self.tab = tab
    }
}

// MARK: - Floating dock

/// Kixou 4 tab bar: a floating glass capsule with five destinations. The
/// active tab wears the polar cyan gradient and a soft glow.
struct KixouDock: View {
    let selection: KixouTab
    var onSelect: (KixouTab) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(KixouTab.allCases) { tab in
                let active = tab == selection
                Button {
                    onSelect(tab)
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 16, weight: .semibold))
                            .frame(height: 20)
                        Text(tab.title)
                            .font(.system(size: 9.5, weight: .bold, design: .rounded))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(active ? KixouTheme.onAccent : KixouTheme.secondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background {
                        if active {
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .fill(KixouTheme.accentGradient)
                                .shadow(color: KixouTheme.accent.opacity(0.42), radius: 12, y: 5)
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .buttonStyle(KixouPressStyle())
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(active ? .isSelected : AccessibilityTraits())
            }
        }
        .padding(6)
        .background {
            Capsule()
                .fill(.ultraThinMaterial)
                .overlay(Capsule().fill(KixouTheme.card.opacity(0.72)))
                .overlay(Capsule().strokeBorder(KixouTheme.cardStroke, lineWidth: 1))
                .shadow(color: Color.black.opacity(0.45), radius: 22, y: 10)
        }
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .padding(.bottom, 6)
    }
}

// MARK: - Navigation buttons

/// Shared face of the primary navigation buttons: same shape and fill as
/// `ActionButton` filled.
struct KixouActionFace: View {
    let title: String
    var icon: String? = nil
    var tone: KixouTone = .cyan
    var filled: Bool = true

    private var tint: Color { tone == .cyan ? KixouTheme.accent : tone.color }

    var body: some View {
        HStack(spacing: 7) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .bold))
            }
            Text(title)
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, minHeight: 50)
        .padding(.horizontal, 14)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(filled ? AnyShapeStyle(KixouTheme.accentGradient)
                             : AnyShapeStyle(KixouTheme.cardRaised.opacity(0.9)))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(filled ? Color.white.opacity(0.22) : KixouTheme.strokeStrong,
                                      lineWidth: 1)
                }
                .shadow(color: filled ? tint.opacity(0.30) : .clear, radius: 11, y: 6)
        }
        .foregroundStyle(filled ? KixouTheme.onAccent : KixouTheme.text)
    }
}

/// Primary button that pushes a screen through a destination closure.
struct KixouNavButton<Destination: View>: View {
    let title: String
    var icon: String? = nil
    var tone: KixouTone = .cyan
    var filled: Bool = true
    @ViewBuilder var destination: () -> Destination

    var body: some View {
        NavigationLink {
            destination()
        } label: {
            KixouActionFace(title: title, icon: icon, tone: tone, filled: filled)
        }
        .buttonStyle(KixouPressStyle())
    }
}

/// Value-based twin of `KixouNavButton`: pushes `value` through the enclosing
/// stack's `navigationDestination(for:)`.
struct KixouNavValueButton<Value: Hashable>: View {
    let title: String
    var icon: String? = nil
    var tone: KixouTone = .cyan
    var filled: Bool = true
    let value: Value

    var body: some View {
        NavigationLink(value: value) {
            KixouActionFace(title: title, icon: icon, tone: tone, filled: filled)
        }
        .buttonStyle(KixouPressStyle())
    }
}
