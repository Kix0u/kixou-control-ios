import SwiftUI
import UIKit

// MARK: - Dynamic Type

extension Font {
    /// System font that follows the user's Dynamic Type setting. The growth is
    /// capped at 1.55x so the dense control grid stays usable at the largest
    /// accessibility sizes instead of clipping.
    static func kixou(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        let scaled = UIFontMetrics(forTextStyle: .body).scaledValue(for: size)
        return .system(size: min(scaled, size * 1.55), weight: weight, design: design)
    }
}

// MARK: - Palette

enum KixouTheme {
    static let background = Color(hex: 0x05070A)
    static let backgroundLift = Color(hex: 0x0A1018)
    static let card = Color(hex: 0x0E151E)
    static let cardRaised = Color(hex: 0x121C27)
    static let stroke = Color.white.opacity(0.08)
    static let blue = Color(hex: 0x3B82F6)
    static let cyan = Color(hex: 0x22D3EE)
    static let green = Color(hex: 0x34D399)
    static let orange = Color(hex: 0xFB923C)
    static let purple = Color(hex: 0xA78BFA)
    static let red = Color(hex: 0xF87171)
    static let yellow = Color(hex: 0xFACC15)
    static let text = Color(hex: 0xF8FAFC)
    static let muted = Color(hex: 0x8B9BB4)
}

// MARK: - Haptics

enum KixouHaptics {
    static func tap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    static func warning() {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }

    static func error() {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        let r = Double((hex >> 16) & 0xFF) / 255
        let g = Double((hex >> 8) & 0xFF) / 255
        let b = Double(hex & 0xFF) / 255
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

enum KixouTone: Equatable {
    case neutral, cyan, green, orange, purple, red, yellow

    var color: Color {
        switch self {
        case .neutral: return KixouTheme.muted
        case .cyan: return KixouTheme.cyan
        case .green: return KixouTheme.green
        case .orange: return KixouTheme.orange
        case .purple: return KixouTheme.purple
        case .red: return KixouTheme.red
        case .yellow: return KixouTheme.yellow
        }
    }

    var background: Color { color.opacity(0.14) }
}

// MARK: - Background

struct KixouBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [KixouTheme.background, Color(hex: 0x060B12), KixouTheme.background],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [KixouTheme.cyan.opacity(0.10), .clear],
                           center: .topTrailing, startRadius: 10, endRadius: 420)
            RadialGradient(colors: [KixouTheme.purple.opacity(0.08), .clear],
                           center: .bottomLeading, startRadius: 10, endRadius: 380)
        }
        .ignoresSafeArea()
    }
}

// MARK: - Card

struct KixouCard<Content: View>: View {
    var title: String?
    var icon: String?
    var badge: String?
    var badgeTone: KixouTone
    var accent: Color?
    @ViewBuilder var content: () -> Content

    init(title: String? = nil,
         icon: String? = nil,
         badge: String? = nil,
         badgeTone: KixouTone = .neutral,
         accent: Color? = nil,
         @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.icon = icon
        self.badge = badge
        self.badgeTone = badgeTone
        self.accent = accent
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if title != nil || badge != nil {
                HStack(spacing: 8) {
                    if let icon {
                        Image(systemName: icon)
                            .font(.kixou(size: 14, weight: .semibold))
                            .foregroundStyle(accent ?? KixouTheme.cyan)
                    }
                    if let title {
                        Text(title.uppercased())
                            .font(.kixou(size: 11, weight: .heavy, design: .rounded))
                            .tracking(0.8)
                            .foregroundStyle(KixouTheme.muted)
                    }
                    Spacer(minLength: 8)
                    if let badge {
                        TechBadge(text: badge, tone: badgeTone)
                    }
                }
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(KixouTheme.card)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(KixouTheme.stroke, lineWidth: 1)
                )
        )
    }
}

struct TechBadge: View {
    let text: String
    var tone: KixouTone = .neutral

    var body: some View {
        Text(text.uppercased())
            .font(.kixou(size: 9, weight: .heavy, design: .rounded))
            .tracking(0.4)
            .foregroundStyle(tone.color)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(tone.background))
            .overlay(Capsule().strokeBorder(tone.color.opacity(0.28), lineWidth: 0.8))
    }
}

// MARK: - KPI

struct KpiCard: View {
    let label: String
    let value: String
    let unit: String?
    let detail: String?
    var icon: String?
    var tone: KixouTone = .cyan

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Text(label.uppercased())
                    .font(.kixou(size: 9, weight: .bold, design: .rounded))
                    .tracking(0.3)
                    .foregroundStyle(KixouTheme.muted)
                    .lineLimit(1)
                Spacer(minLength: 2)
                if let icon {
                    Image(systemName: icon)
                        .font(.kixou(size: 11, weight: .semibold))
                        .foregroundStyle(tone.color)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.kixou(size: 24, weight: .heavy, design: .rounded))
                    .foregroundStyle(KixouTheme.text)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                if let unit {
                    Text(unit)
                        .font(.kixou(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(tone.color)
                }
            }
            if let detail {
                Text(detail)
                    .font(.kixou(size: 9.5, weight: .medium, design: .rounded))
                    .foregroundStyle(KixouTheme.muted)
                    .lineLimit(2)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(
                    LinearGradient(colors: [tone.color.opacity(0.10), KixouTheme.card],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .strokeBorder(tone.color.opacity(0.16), lineWidth: 1)
                )
        )
    }
}

// MARK: - Rows

struct MetricRow: View {
    let label: String
    let value: String
    var tone: KixouTone = .neutral
    var monospaced = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .font(.kixou(size: 12.5, weight: .medium, design: .rounded))
                .foregroundStyle(KixouTheme.muted)
            Spacer(minLength: 8)
            Text(value)
                .font(.kixou(size: 12.5, weight: .semibold,
                              design: monospaced ? .monospaced : .rounded))
                .foregroundStyle(tone == .neutral ? KixouTheme.text : tone.color)
                .multilineTextAlignment(.trailing)
        }
    }
}

struct ToggleRow: View {
    let title: String
    var subtitle: String?
    var badge: String?
    var badgeTone: KixouTone = .neutral
    @Binding var isOn: Bool
    var danger = false

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.kixou(size: 12.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(KixouTheme.text)
                    if let badge {
                        TechBadge(text: badge, tone: badgeTone)
                    }
                }
                if let subtitle {
                    Text(subtitle)
                        .font(.kixou(size: 10.5, weight: .regular, design: .rounded))
                        .foregroundStyle(KixouTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .tint(danger ? KixouTheme.red : KixouTheme.cyan)
    }
}

struct SliderRow: View {
    let title: String
    let valueLabel: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 1
    var tint: Color = KixouTheme.cyan
    var onEditingChanged: (Bool) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.kixou(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(KixouTheme.text)
                Spacer()
                Text(valueLabel)
                    .font(.kixou(size: 11.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(tint)
            }
            Slider(value: $value, in: range, step: step, onEditingChanged: onEditingChanged)
                .tint(tint)
        }
    }
}

struct ActionButton: View {
    let title: String
    var icon: String?
    var tone: KixouTone = .cyan
    var filled = true
    var compact = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.kixou(size: compact ? 11 : 13, weight: .bold))
                }
                Text(title)
                    .font(.kixou(size: compact ? 11 : 12.5, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, compact ? 8 : 11)
            .padding(.horizontal, 10)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(filled ? tone.color.opacity(0.92) : tone.background)
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(tone.color.opacity(filled ? 0 : 0.4), lineWidth: 1)
                    )
            )
            .foregroundStyle(filled ? Color.black.opacity(0.82) : tone.color)
        }
        .buttonStyle(.plain)
    }
}

struct MiniButton: View {
    let title: String
    var icon: String?
    var tone: KixouTone = .neutral
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let icon {
                    Image(systemName: icon).font(.kixou(size: 9, weight: .bold))
                }
                Text(title)
                    .font(.kixou(size: 9.5, weight: .bold, design: .rounded))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Capsule().fill(tone.background))
            .overlay(Capsule().strokeBorder(tone.color.opacity(0.3), lineWidth: 0.7))
            .foregroundStyle(tone == .neutral ? KixouTheme.muted : tone.color)
        }
        .buttonStyle(.plain)
    }
}

struct StatusDot: View {
    var active: Bool
    var color: Color = KixouTheme.green

    var body: some View {
        Circle()
            .fill(active ? color : KixouTheme.red)
            .frame(width: 7, height: 7)
            .shadow(color: (active ? color : KixouTheme.red).opacity(0.8), radius: 4)
    }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.kixou(size: 10, weight: .heavy, design: .rounded))
            .tracking(1.1)
            .foregroundStyle(KixouTheme.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct EmptyStateRow: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.kixou(size: 11.5, weight: .medium, design: .rounded))
            .foregroundStyle(KixouTheme.muted)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 12)
    }
}

// MARK: - Layout helpers

struct TwoColumnGrid<Content: View>: View {
    private let content: () -> Content
    private let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 10) { content() }
    }
}

struct ThreeColumnGrid<Content: View>: View {
    private let content: () -> Content
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)

    init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 8) { content() }
    }
}

// MARK: - Toast

struct ToastOverlay: View {
    @EnvironmentObject var api: KixouAPI

    var body: some View {
        VStack {
            if let toast = api.toast {
                HStack(spacing: 8) {
                    Image(systemName: icon(for: toast.tone))
                        .font(.kixou(size: 13, weight: .bold))
                    Text(toast.text)
                        .font(.kixou(size: 12, weight: .semibold, design: .rounded))
                        .lineLimit(3)
                }
                .foregroundStyle(color(for: toast.tone))
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(
                    Capsule()
                        .fill(KixouTheme.cardRaised)
                        .overlay(Capsule().strokeBorder(color(for: toast.tone).opacity(0.35), lineWidth: 1))
                        .shadow(color: .black.opacity(0.4), radius: 12, y: 5)
                )
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: api.toast)
        .allowsHitTesting(false)
    }

    private func color(for tone: ToastMessage.Tone) -> Color {
        switch tone {
        case .success: return KixouTheme.green
        case .warning: return KixouTheme.orange
        case .error: return KixouTheme.red
        case .info: return KixouTheme.cyan
        }
    }

    private func icon(for tone: ToastMessage.Tone) -> String {
        switch tone {
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        case .info: return "info.circle.fill"
        }
    }
}

// MARK: - Share sheet

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct ShareSheetModifier: ViewModifier {
    @EnvironmentObject var api: KixouAPI

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(
            get: { api.shareURL != nil },
            set: { if !$0 { api.shareURL = nil } }
        )) {
            if let url = api.shareURL {
                ShareSheet(items: [url])
                    .presentationDetents([.medium, .large])
            }
        }
    }
}

extension View {
    func kixouShareSheet() -> some View { modifier(ShareSheetModifier()) }
}
