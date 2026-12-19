import SwiftUI

// MARK: - Router

/// Owns the selected tab. The native `TabView` in `ContentView` binds to
/// `tab`, so any screen can switch tab with `router.select(_:)`.
final class KixouRouter: ObservableObject {
    @Published var tab: KixouTab = .home

    func select(_ tab: KixouTab) {
        self.tab = tab
    }
}

// MARK: - Navigation buttons

/// Shared label of the primary navigation buttons.
struct KixouActionFace: View {
    let title: String
    var icon: String? = nil
    var tone: KixouTone = .cyan
    var filled: Bool = true

    private var tint: Color {
        switch tone {
        case .neutral, .cyan: return KixouTheme.accent
        default: return tone.color
        }
    }

    @ViewBuilder
    var body: some View {
        if filled {
            Label(title, systemImage: icon ?? "")
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .buttonStyle(.borderedProminent)
                .tint(tint)
        } else {
            Label(title, systemImage: icon ?? "")
                .font(.body.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 44)
        }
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
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                }
                Text(title).lineLimit(1).minimumScaleFactor(0.8)
            }
            .font(.body.weight(.medium))
        }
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
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                }
                Text(title).lineLimit(1).minimumScaleFactor(0.8)
            }
            .font(.body.weight(.medium))
        }
    }
}
