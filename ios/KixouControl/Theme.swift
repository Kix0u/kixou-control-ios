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
    static let stroke = Color.white.opacity(0.09)
    static let blue = Color(hex: 0x3B82F6)
    static let cyan = Color(hex: 0x22D3EE)
    static let green = Color(hex: 0x34D399)
    static let orange = Color(hex: 0xFB923C)
    static let purple = Color(hex: 0xA78BFA)
    static let red = Color(hex: 0xF87171)
    static let yellow = Color(hex: 0xFACC15)
    static let text = Color(hex: 0xF8FAFC)
    static let muted = Color(hex: 0x8B9BB4)

    /// Primary interactive tint used by the native tab bar and controls.
    static let accent = cyan
    static let accentSecondary = Color(hex: 0x6366F1)

    static let accentGradient = LinearGradient(
        colors: [cyan, accentSecondary],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let cardRadius: CGFloat = 24
    static let tileRadius: CGFloat = 18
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

// MARK: - Button style

/// Subtle press feedback used by every custom control so taps feel native.
struct KixouPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(.snappy(duration: 0.18), value: configuration.isPressed)
    }
}

// MARK: - Background

struct KixouBackground: View {
    var body: some View {
        ZStack {
            KixouTheme.background

            MeshGradient(
                width: 3,
                height: 3,
                points: [
                    SIMD2<Float>(0, 0), SIMD2<Float>(0.5, 0), SIMD2<Float>(1, 0),
                    SIMD2<Float>(0, 0.5), SIMD2<Float>(0.5, 0.5), SIMD2<Float>(1, 0.5),
                    SIMD2<Float>(0, 1), SIMD2<Float>(0.5, 1), SIMD2<Float>(1, 1)
                ],
                colors: [
                    Color(hex: 0x05070A), Color(hex: 0x0B1524), Color(hex: 0x05070A),
                    Color(hex: 0x0A1B2C), Color(hex: 0x123244), Color(hex: 0x1B1338),
                    Color(hex: 0x05070A), Color(hex: 0x0A1020), Color(hex: 0x05070A)
                ]
            )
            .opacity(0.9)

            RadialGradient(colors: [KixouTheme.cyan.opacity(0.10), .clear],
                           center: .topTrailing, startRadius: 20, endRadius: 520)

            RadialGradient(colors: [KixouTheme.purple.opacity(0.09), .clear],
                           center: .bottomLeading, startRadius: 20, endRadius: 460)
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

    private var tint: Color { accent ?? KixouTheme.accent }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if title != nil || badge != nil {
                HStack(spacing: 10) {
                    if let icon {
                        Image(systemName: icon)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(tint)
                            .frame(width: 32, height: 32)
                            .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    if let title {
                        Text(title)
                            .font(.headline)
                            .foregroundStyle(KixouTheme.text)
                    }
                    Spacer(minLength: 8)
                    if let badge {
                        TechBadge(text: badge, tone: badgeTone)
                    }
                }
            }
            content()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: KixouTheme.cardRadius, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay {
                    RoundedRectangle(cornerRadius: KixouTheme.cardRadius, style: .continuous)
                        .fill(
                            LinearGradient(colors: [tint.opacity(0.08), .clear],
                                           startPoint: .topLeading, endPoint: .bottomTrailing)
                        )
                }
                .overlay {
                    RoundedRectangle(cornerRadius: KixouTheme.cardRadius, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.09), lineWidth: 1)
                }
        }
        .shadow(color: .black.opacity(0.22), radius: 18, y: 10)
    }
}

struct TechBadge: View {
    let text: String
    var tone: KixouTone = .neutral

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .bold, design: .rounded))
            .tracking(0.3)
            .foregroundStyle(tone.color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(tone.background))
            .overlay(Capsule().strokeBorder(tone.color.opacity(0.26), lineWidth: 0.8))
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
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Text(label)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(KixouTheme.muted)
                    .lineLimit(1)
                Spacer(minLength: 2)
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(tone.color)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(size: 27, weight: .bold, design: .rounded))
                    .foregroundStyle(KixouTheme.text)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .contentTransition(.numericText())
                if let unit {
                    Text(unit)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(tone.color)
                }
            }
            if let detail {
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(KixouTheme.muted)
                    .lineLimit(2)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: KixouTheme.tileRadius, style: .continuous)
                .fill(tone.color.opacity(0.08))
                .overlay {
                    RoundedRectangle(cornerRadius: KixouTheme.tileRadius, style: .continuous)
                        .strokeBorder(tone.color.opacity(0.16), lineWidth: 1)
                }
        }
    }
}

// MARK: - Rows

struct MetricRow: View {
    let label: String
    let value: String
    var tone: KixouTone = .neutral
    var monospaced = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(KixouTheme.muted)
            Spacer(minLength: 8)
            Text(value)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(tone == .neutral ? KixouTheme.text : tone.color)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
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
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(KixouTheme.text)
                    if let badge {
                        TechBadge(text: badge, tone: badgeTone)
                    }
                }
                if let subtitle {
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(KixouTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .tint(danger ? KixouTheme.red : KixouTheme.accent)
        .padding(.vertical, 2)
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
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(KixouTheme.text)
                Spacer()
                Text(valueLabel)
                    .font(.footnote.weight(.semibold).monospacedDigit())
                    .foregroundStyle(tint)
            }
            Slider(value: $value, in: range, step: step, onEditingChanged: onEditingChanged)
                .tint(tint)
        }
        .padding(.vertical, 2)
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
                        .font(.system(size: compact ? 12 : 14, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: compact ? 13 : 15, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, compact ? 9 : 13)
            .padding(.horizontal, 12)
            .background {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(filled ? AnyShapeStyle(tone.color.opacity(0.92)) : AnyShapeStyle(tone.background))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(tone.color.opacity(filled ? 0 : 0.34), lineWidth: 1)
                    }
            }
            .foregroundStyle(filled ? Color.black.opacity(0.85) : tone.color)
        }
        .buttonStyle(KixouPressStyle())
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
                    Image(systemName: icon).font(.system(size: 10, weight: .bold))
                }
                Text(title)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Capsule().fill(tone.background))
            .overlay(Capsule().strokeBorder(tone.color.opacity(0.28), lineWidth: 0.7))
            .foregroundStyle(tone == .neutral ? KixouTheme.muted : tone.color)
        }
        .buttonStyle(KixouPressStyle())
    }
}

struct StatusDot: View {
    var active: Bool
    var color: Color = KixouTheme.green

    var body: some View {
        Circle()
            .fill(active ? color : KixouTheme.red)
            .frame(width: 8, height: 8)
            .shadow(color: (active ? color : KixouTheme.red).opacity(0.8), radius: 5)
    }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.footnote.weight(.semibold))
            .tracking(0.8)
            .foregroundStyle(KixouTheme.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct EmptyStateRow: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(KixouTheme.muted)
            .frame(maxWidth: .infinity, alignment: .center)
            .multilineTextAlignment(.center)
            .padding(.vertical, 16)
    }
}

// MARK: - Layout helpers

struct TwoColumnGrid<Content: View>: View {
    private let content: () -> Content
    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 12) { content() }
    }
}

struct ThreeColumnGrid<Content: View>: View {
    private let content: () -> Content
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 3)

    init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 10) { content() }
    }
}

// MARK: - Toast

struct ToastOverlay: View {
    @EnvironmentObject var api: KixouAPI

    var body: some View {
        VStack {
            if let toast = api.toast {
                HStack(spacing: 10) {
                    Image(systemName: icon(for: toast.tone))
                        .font(.system(size: 15, weight: .bold))
                        .symbolEffect(.bounce, value: toast.id)
                    Text(toast.text)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(3)
                }
                .foregroundStyle(color(for: toast.tone))
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(color(for: toast.tone).opacity(0.3), lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 16, y: 8)
                .padding(.top, 10)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .animation(.snappy, value: api.toast)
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
