import SwiftUI
import UIKit

// MARK: - Dynamic Type

extension Font {
    /// System font that follows the user's Dynamic Type setting. Sizes never
    /// drop below the 11 pt legibility floor and growth is capped at 1.6x so
    /// the dense instrument readouts stay intact at accessibility sizes.
    static func kixou(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        let base = max(size, 11)
        let scaled = UIFontMetrics(forTextStyle: .body).scaledValue(for: base)
        // Rounded was the old house style; the instrument look is plain SF.
        let face: Font.Design = design == .monospaced ? .monospaced : .default
        return .system(size: min(scaled, base * 1.6), weight: weight, design: face)
    }
}

// MARK: - Palette

/// One ink ramp, one amber readout, four semantic colours.
/// Everything structural is neutral; colour only marks a value that matters.
enum KixouTheme {
    static let background = Color(hex: 0x0B0D14)
    static let backgroundLift = Color(hex: 0x0F121A)
    static let card = Color(hex: 0x11141C)
    static let cardRaised = Color(hex: 0x1A1E28)
    static let stroke = Color.white.opacity(0.08)
    static let strokeStrong = Color.white.opacity(0.14)

    /// The one accent: the amber of a bench readout.
    static let accent = Color(hex: 0xF0A34E)
    /// Quiet partner for a second data series, never decoration.
    static let accentSecondary = Color(hex: 0x8FA6BF)

    static let blue = Color(hex: 0x8FA6BF)
    static let cyan = accent
    static let green = Color(hex: 0x4CC38A)
    static let orange = Color(hex: 0xE0713C)
    static let purple = Color(hex: 0x8FA6BF)
    static let red = Color(hex: 0xE5484D)
    static let yellow = Color(hex: 0xE8B85C)

    static let text = Color(hex: 0xEEF0F5)
    static let secondary = Color(hex: 0xA3A9B8)
    static let muted = Color(hex: 0x7A8296)

    /// Stock draw of the PC before any eco tuning. The rail measures against it.
    static let stockBaselineWatts: Double = 115

    static let cardRadius: CGFloat = 16
    static let tileRadius: CGFloat = 12
    static let controlRadius: CGFloat = 10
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
        case .cyan: return KixouTheme.accent
        case .green: return KixouTheme.green
        case .orange: return KixouTheme.orange
        case .purple: return KixouTheme.purple
        case .red: return KixouTheme.red
        case .yellow: return KixouTheme.yellow
        }
    }

    /// Tones never paint a surface. They tint a figure, an icon or a dot.
    var background: Color { KixouTheme.cardRaised }
}

// MARK: - Button style

/// Subtle press feedback used by every custom control so taps feel native.
struct KixouPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.86 : 1)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

// MARK: - Background

struct KixouBackground: View {
    var body: some View {
        KixouTheme.background
            .overlay {
                LinearGradient(colors: [Color(hex: 0x0C0F17), KixouTheme.background],
                               startPoint: .top, endPoint: .bottom)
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
        VStack(alignment: .leading, spacing: 16) {
            if title != nil || badge != nil {
                HStack(spacing: 8) {
                    if let icon {
                        Image(systemName: icon)
                            .font(.system(size: 15, weight: .regular))
                            .foregroundStyle(KixouTheme.muted)
                            .frame(width: 20)
                    }
                    if let title {
                        Text(title)
                            .font(.system(size: 15, weight: .semibold))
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
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(KixouTheme.card, in: RoundedRectangle(cornerRadius: KixouTheme.cardRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: KixouTheme.cardRadius, style: .continuous)
                .strokeBorder(KixouTheme.stroke, lineWidth: 1)
        }
    }
}

/// Counts and states as quiet text, not a glowing pill.
struct TechBadge: View {
    let text: String
    var tone: KixouTone = .neutral

    var body: some View {
        HStack(spacing: 5) {
            if tone != .neutral {
                Circle()
                    .fill(tone.color)
                    .frame(width: 5, height: 5)
            }
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(tone == .neutral ? KixouTheme.muted : tone.color)
        }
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
        VStack(alignment: .leading, spacing: 8) {
            Text(label)
                .font(.system(size: 13))
                .foregroundStyle(KixouTheme.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(size: 26, weight: .medium, design: .monospaced))
                    .foregroundStyle(KixouTheme.text)
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .contentTransition(.numericText())
                if let unit {
                    Text(unit)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(KixouTheme.muted)
                }
            }

            if let detail {
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(KixouTheme.muted)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
        .background(KixouTheme.backgroundLift, in: RoundedRectangle(cornerRadius: KixouTheme.tileRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: KixouTheme.tileRadius, style: .continuous)
                .strokeBorder(KixouTheme.stroke, lineWidth: 1)
        }
    }
}

// MARK: - Baseline rail

/// The signature: the live draw measured against the PC's stock draw.
/// Track length is the stock baseline, the amber fill is what the machine
/// actually pulls right now, so the saving is legible without a second number.
struct BaselineRail: View {
    var watts: Double?
    var baseline: Double = KixouTheme.stockBaselineWatts
    var tint: Color = KixouTheme.accent

    private var ratio: Double {
        guard baseline > 0 else { return 0 }
        return min(1, max(0, (watts ?? 0) / baseline))
    }

    var body: some View {
        VStack(spacing: 8) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(KixouTheme.cardRaised)
                    Capsule()
                        .fill(tint)
                        .frame(width: max(4, geo.size.width * CGFloat(ratio)))
                }
            }
            .frame(height: 6)

            HStack {
                Text("0 W")
                Spacer()
                Text("\(Int(baseline)) W stock")
            }
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(KixouTheme.muted)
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
                .font(.system(size: 13))
                .foregroundStyle(KixouTheme.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 13, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(tone == .neutral ? KixouTheme.text : tone.color)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
        }
        .frame(minHeight: 28)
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
                HStack(spacing: 8) {
                    Text(title)
                        .font(.system(size: 15))
                        .foregroundStyle(KixouTheme.text)
                    if let badge {
                        TechBadge(text: badge, tone: badgeTone)
                    }
                }
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(KixouTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .tint(danger ? KixouTheme.red : KixouTheme.accent)
        .padding(.vertical, 4)
    }
}

struct SliderRow: View {
    let title: String
    let valueLabel: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 1
    var tint: Color = KixouTheme.accent
    var onEditingChanged: (Bool) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.system(size: 14))
                    .foregroundStyle(KixouTheme.text)
                Spacer()
                Text(valueLabel)
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .foregroundStyle(tint)
            }
            Slider(value: $value, in: range, step: step, onEditingChanged: onEditingChanged)
                .tint(tint)
        }
        .padding(.vertical, 4)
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
                        .font(.system(size: compact ? 12 : 14, weight: .medium))
                }
                Text(title)
                    .font(.system(size: compact ? 13 : 15, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, minHeight: compact ? 36 : 44)
            .padding(.horizontal, 12)
            .background {
                RoundedRectangle(cornerRadius: KixouTheme.controlRadius, style: .continuous)
                    .fill(filled ? KixouTheme.accent : KixouTheme.cardRaised)
                    .overlay {
                        RoundedRectangle(cornerRadius: KixouTheme.controlRadius, style: .continuous)
                            .strokeBorder(filled ? Color.clear : KixouTheme.stroke, lineWidth: 1)
                    }
            }
            .foregroundStyle(filled ? Color(hex: 0x14100A) : KixouTheme.text)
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
            HStack(spacing: 5) {
                if let icon {
                    Image(systemName: icon).font(.system(size: 11, weight: .medium))
                }
                Text(title)
                    .font(.system(size: 12, weight: .medium))
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 32)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(KixouTheme.cardRaised))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(KixouTheme.stroke, lineWidth: 1)
            }
            .foregroundStyle(tone == .neutral ? KixouTheme.text : tone.color)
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
            .frame(width: 7, height: 7)
    }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(KixouTheme.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct EmptyStateRow: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 13))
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
                HStack(spacing: 10) {
                    Image(systemName: icon(for: toast.tone))
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(color(for: toast.tone))
                    Text(toast.text)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(KixouTheme.text)
                        .lineLimit(3)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(KixouTheme.cardRaised, in: Capsule())
                .overlay(Capsule().strokeBorder(KixouTheme.strokeStrong, lineWidth: 1))
                .shadow(color: .black.opacity(0.3), radius: 12, y: 6)
                .padding(.top, 10)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .animation(.easeOut(duration: 0.2), value: api.toast)
        .allowsHitTesting(false)
    }

    private func color(for tone: ToastMessage.Tone) -> Color {
        switch tone {
        case .success: return KixouTheme.green
        case .warning: return KixouTheme.orange
        case .error: return KixouTheme.red
        case .info: return KixouTheme.accent
        }
    }

    private func icon(for tone: ToastMessage.Tone) -> String {
        switch tone {
        case .success: return "checkmark.circle"
        case .warning: return "exclamationmark.triangle"
        case .error: return "xmark.octagon"
        case .info: return "info.circle"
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
