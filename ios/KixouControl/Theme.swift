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
        let face: Font.Design = design == .monospaced ? .monospaced : .default
        return .system(size: min(scaled, base * 1.6), weight: weight, design: face)
    }
}

// MARK: - Palette

/// Console v2: near-black bench, one amber signal, hairline structure.
/// Colour marks a live value or a state. It never paints a whole surface.
enum KixouTheme {
    static let background = Color(hex: 0x08090B)
    static let backgroundLift = Color(hex: 0x0E1013)
    static let card = Color(hex: 0x111318)
    static let cardRaised = Color(hex: 0x191C22)
    static let stroke = Color.white.opacity(0.06)
    static let strokeStrong = Color.white.opacity(0.12)

    /// The one accent: the amber of a bench readout.
    static let accent = Color(hex: 0xF4A340)
    /// Quiet partner for a second data series, never decoration.
    static let accentSecondary = Color(hex: 0x8B9AAD)

    static let blue = Color(hex: 0x8B9AAD)
    static let cyan = accent
    static let green = Color(hex: 0x5BC98C)
    static let orange = Color(hex: 0xE07A45)
    static let purple = Color(hex: 0x8B9AAD)
    static let red = Color(hex: 0xE5534B)
    static let yellow = Color(hex: 0xE8C15C)

    static let text = Color(hex: 0xF4F5F7)
    static let secondary = Color(hex: 0xA7ADBA)
    static let muted = Color(hex: 0x717886)

    /// Stock draw of the PC before any eco tuning. The rail measures against it.
    static let stockBaselineWatts: Double = 115

    static let cardRadius: CGFloat = 20
    static let tileRadius: CGFloat = 14
    static let controlRadius: CGFloat = 12
    static let gutter: CGFloat = 16
}

// MARK: - Type scale

enum KixouType {
    static let display = Font.kixou(size: 40, weight: .semibold)
    static let title = Font.kixou(size: 30, weight: .semibold)
    static let headline = Font.kixou(size: 17, weight: .medium)
    static let body = Font.kixou(size: 14)
    static let note = Font.kixou(size: 11)
    static let label = Font.kixou(size: 13)
    static let micro = Font.kixou(size: 10, weight: .semibold)

    /// Monospaced figures: every measurement, so columns never shift.
    static func mono(_ size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .kixou(size: size, weight: weight, design: .monospaced)
    }
}

// MARK: - Spacing (grid 4 pt)

/// One spacing scale for every screen. Cards, gutters and section gaps line up
/// across the five tabs instead of each view inventing its own padding.
enum KixouSpace {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 22
    static let xxl: CGFloat = 32

    /// Gap between two sections of a screen.
    static let section: CGFloat = 22
    /// Horizontal page gutter, shared with ``KixouTheme.gutter``.
    static let page: CGFloat = KixouTheme.gutter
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
        ZStack {
            KixouTheme.background
            RadialGradient(colors: [KixouTheme.accent.opacity(0.07), .clear],
                           center: .topLeading,
                           startRadius: 0,
                           endRadius: 460)
            LinearGradient(colors: [.clear, Color.black.opacity(0.28)],
                           startPoint: .top,
                           endPoint: .bottom)
        }
        .ignoresSafeArea()
    }
}

// MARK: - Console header

/// Replaces the large navigation title on the root tabs. The eyebrow names the
/// station, the title names the console, the subtitle says what is live.
struct ConsoleHeader: View {
    let eyebrow: String
    let title: String
    var subtitle: String? = nil
    var trailing: AnyView? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(eyebrow.uppercased())
                    .font(KixouType.micro)
                    .tracking(1.7)
                    .foregroundStyle(KixouTheme.accent)
                Text(title)
                    .font(KixouType.title)
                    .foregroundStyle(KixouTheme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let subtitle {
                    Text(subtitle)
                        .font(KixouType.label)
                        .foregroundStyle(KixouTheme.muted)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let trailing {
                trailing
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ConsoleSectionHeader: View {
    let title: String
    var trailing: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title.uppercased())
                .font(KixouType.micro)
                .tracking(1.4)
                .foregroundStyle(KixouTheme.muted)
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(KixouTheme.muted)
            }
        }
    }
}

struct Hairline: View {
    var body: some View {
        Rectangle()
            .fill(KixouTheme.stroke)
            .frame(height: 1)
    }
}

struct StatusPill: View {
    let text: String
    var active: Bool = true

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(active ? KixouTheme.green : KixouTheme.red)
                .frame(width: 6, height: 6)
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(active ? KixouTheme.green : KixouTheme.red)
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 26)
        .background(KixouTheme.cardRaised, in: Capsule())
        .overlay(Capsule().strokeBorder(KixouTheme.stroke, lineWidth: 1))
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
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if let icon {
                        Image(systemName: icon)
                            .font(.system(size: 13, weight: .regular))
                            .foregroundStyle(KixouTheme.muted)
                            .frame(width: 18)
                    }
                    if let title {
                        Text(title.uppercased())
                            .font(KixouType.micro)
                            .tracking(1.3)
                            .foregroundStyle(KixouTheme.muted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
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
                .fill(LinearGradient(colors: [KixouTheme.cardRaised, KixouTheme.card],
                                     startPoint: .top,
                                     endPoint: .bottom))
        }
        .overlay {
            RoundedRectangle(cornerRadius: KixouTheme.cardRadius, style: .continuous)
                .strokeBorder(KixouTheme.stroke, lineWidth: 1)
        }
        .overlay(alignment: .topLeading) {
            if let accent {
                Capsule()
                    .fill(accent)
                    .frame(width: 3, height: 18)
                    .offset(x: 8, y: 14)
            }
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
                .font(.system(size: 11, weight: .medium))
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
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(tone.color)
                }
                Text(label.uppercased())
                    .font(KixouType.micro)
                    .tracking(1.1)
                    .foregroundStyle(KixouTheme.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }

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
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(KixouTheme.muted)
                }
            }

            if let detail {
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(KixouTheme.muted)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
        .background(KixouTheme.backgroundLift,
                    in: RoundedRectangle(cornerRadius: KixouTheme.tileRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: KixouTheme.tileRadius, style: .continuous)
                .strokeBorder(KixouTheme.stroke, lineWidth: 1)
        }
    }
}

// MARK: - Console tiles

struct MetricTile: View {
    let label: String
    let value: String
    var unit: String? = nil
    var detail: String? = nil
    var tone: KixouTone = .neutral

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label.uppercased())
                .font(KixouType.micro)
                .tracking(1.1)
                .foregroundStyle(KixouTheme.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: 24, weight: .medium, design: .monospaced))
                    .foregroundStyle(tone == .neutral ? KixouTheme.text : tone.color)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                    .contentTransition(.numericText())
                if let unit {
                    Text(unit)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(KixouTheme.muted)
                }
            }
            if let detail {
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(KixouTheme.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
        .background(KixouTheme.card,
                    in: RoundedRectangle(cornerRadius: KixouTheme.tileRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: KixouTheme.tileRadius, style: .continuous)
                .strokeBorder(KixouTheme.stroke, lineWidth: 1)
        }
    }
}

struct CommandTile: View {
    let title: String
    let detail: String
    let icon: String
    var badge: String? = nil
    var tone: KixouTone = .neutral

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(tone == .neutral ? KixouTheme.secondary : tone.color)
                Spacer(minLength: 0)
                if let badge {
                    Text(badge.uppercased())
                        .font(.system(size: 8, weight: .semibold))
                        .tracking(0.8)
                        .foregroundStyle(tone.color)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(KixouTheme.text)
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(KixouTheme.muted)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
        .background(KixouTheme.card,
                    in: RoundedRectangle(cornerRadius: KixouTheme.tileRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: KixouTheme.tileRadius, style: .continuous)
                .strokeBorder(KixouTheme.stroke, lineWidth: 1)
        }
    }
}

// MARK: - Power dial

/// The new signature: a 270-degree arc that reads the live wall draw against
/// the stock baseline. The fill stops at the measured watts, so the saving is
/// legible without a second number.
struct PowerDial: View {
    var watts: Double?
    var baseline: Double = KixouTheme.stockBaselineWatts
    var size: CGFloat = 232
    var tint: Color = KixouTheme.accent

    private var ratio: Double {
        guard baseline > 0 else { return 0 }
        return min(1, max(0, (watts ?? 0) / baseline))
    }

    private var savingPct: Int? {
        guard let watts, watts.isFinite, baseline > 0 else { return nil }
        return Int(((1 - min(1, max(0, watts / baseline))) * 100).rounded())
    }

    var body: some View {
        ZStack {
            ForEach(0..<37, id: \.self) { index in
                Capsule()
                    .fill(index % 3 == 0 ? KixouTheme.strokeStrong : KixouTheme.stroke)
                    .frame(width: 1.5, height: index % 3 == 0 ? 9 : 5)
                    .offset(y: -(size / 2) + 7)
                    .rotationEffect(.degrees(-135 + Double(index) * 270 / 36))
            }

            Circle()
                .trim(from: 0.125, to: 0.875)
                .stroke(KixouTheme.cardRaised, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(90))
                .padding(20)

            Circle()
                .trim(from: 0.125, to: CGFloat(0.125 + 0.75 * ratio))
                .stroke(
                    AngularGradient(colors: [tint.opacity(0.45), tint, tint],
                                    center: .center,
                                    startAngle: .degrees(135),
                                    endAngle: .degrees(405)),
                    style: StrokeStyle(lineWidth: 10, lineCap: .round)
                )
                .rotationEffect(.degrees(90))
                .padding(20)

            VStack(spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(Fmt.number(watts, digits: 1))
                        .font(.system(size: 46, weight: .semibold, design: .monospaced))
                        .foregroundStyle(KixouTheme.text)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .contentTransition(.numericText())
                    Text("W")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(KixouTheme.muted)
                }
                Text(savingPct.map { "\($0) % sous le stock" } ?? "en attente du relevé")
                    .font(.system(size: 11))
                    .foregroundStyle((savingPct ?? 0) > 0 ? KixouTheme.green : KixouTheme.muted)
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Consommation murale")
        .accessibilityValue(Text(Fmt.watts(watts, digits: 1)))
    }
}

// MARK: - Profile rail

struct ProfileRail: View {
    var current: String
    var onSelect: (String) -> Void

    private struct Option: Identifiable {
        let id: String
        let title: String
        let detail: String
    }

    private let options: [Option] = [
        Option(id: "SUPREME_ECO", title: "SUPRÊME", detail: "1,2 GHz"),
        Option(id: "ULTRA_ECO", title: "ULTRA", detail: "22 park"),
        Option(id: "LIGHT_ECO", title: "LIGHT", detail: "6 actifs"),
        Option(id: "STOCK_GAMING", title: "STOCK", detail: "complet")
    ]

    init(current: String, onSelect: @escaping (String) -> Void) {
        self.current = current
        self.onSelect = onSelect
    }

    var body: some View {
        HStack(spacing: 8) {
            ForEach(options) { option in
                let active = isActive(option.id)
                Button {
                    KixouHaptics.tap()
                    onSelect(option.id)
                } label: {
                    VStack(spacing: 3) {
                        Text(option.title)
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Text(option.detail)
                            .font(.system(size: 9))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .opacity(0.8)
                    }
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(
                        active ? KixouTheme.accent : KixouTheme.card,
                        in: RoundedRectangle(cornerRadius: KixouTheme.controlRadius, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: KixouTheme.controlRadius, style: .continuous)
                            .strokeBorder(active ? Color.clear : KixouTheme.stroke, lineWidth: 1)
                    }
                    .foregroundStyle(active ? Color(hex: 0x17120A) : KixouTheme.secondary)
                }
                .buttonStyle(KixouPressStyle())
                .accessibilityLabel("Profil \(option.title)")
                .accessibilityAddTraits(active ? .isSelected : AccessibilityTraits())
            }
        }
    }

    private func isActive(_ id: String) -> Bool {
        if id == "STOCK_GAMING" {
            return current == "STOCK_GAMING" || current == "STOCK"
        }
        return current == id
    }
}

// MARK: - Score ring

struct ScoreRing: View {
    let score: Int
    var size: CGFloat = 116
    var tint: Color = KixouTheme.accent

    private var progress: CGFloat {
        CGFloat(max(0, min(100, score))) / 100
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(KixouTheme.cardRaised, lineWidth: 9)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(tint, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text("\(score)")
                    .font(.system(size: 30, weight: .semibold, design: .monospaced))
                    .foregroundStyle(KixouTheme.text)
                    .monospacedDigit()
                Text("/100")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(KixouTheme.muted)
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Score éco")
        .accessibilityValue(Text("\(score) sur 100"))
    }
}

// MARK: - Baseline rail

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
            .frame(maxWidth: .infinity, minHeight: compact ? 38 : 46)
            .padding(.horizontal, 12)
            .background {
                RoundedRectangle(cornerRadius: KixouTheme.controlRadius, style: .continuous)
                    .fill(filled ? KixouTheme.accent : KixouTheme.cardRaised)
                    .overlay {
                        RoundedRectangle(cornerRadius: KixouTheme.controlRadius, style: .continuous)
                            .strokeBorder(filled ? Color.clear : KixouTheme.stroke, lineWidth: 1)
                    }
            }
            .foregroundStyle(filled ? Color(hex: 0x17120A) : KixouTheme.text)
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
            .frame(minHeight: 34)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(KixouTheme.cardRaised))
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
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

// MARK: - Insight components

/// Says where the wall power comes from: a local plug measurement or the
/// CPU + GPU estimate. Every energy figure inherits the same badge.
struct MeasurementBadge: View {
    /// `meter` when a plug measured the value, anything else means estimate.
    var source: String?
    var age: Double? = nil

    private var measured: Bool { (source ?? "estimate") == "meter" }

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(measured ? KixouTheme.green : KixouTheme.muted)
                .frame(width: 5, height: 5)
            Text(measured ? "MESURÉ" : "ESTIMÉ")
                .font(.system(size: 9, weight: .semibold))
                .tracking(1.1)
            if measured, let age, age >= 0 {
                Text("\(Int(age)) s")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(KixouTheme.muted)
            }
        }
        .foregroundStyle(measured ? KixouTheme.green : KixouTheme.muted)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(measured ? "Puissance mesurée par la prise" : "Puissance estimée")
    }
}

/// Thin proportional bar used by the per-app energy ranking.
struct ShareBar: View {
    var fraction: Double
    var tint: Color = KixouTheme.accent
    var height: CGFloat = 5

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(KixouTheme.cardRaised)
                Capsule()
                    .fill(tint)
                    .frame(width: max(3, geo.size.width * CGFloat(min(1, max(0, fraction)))))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// The profile ladder of the target regulator, drawn as one rail.
struct LadderRail: View {
    var ladder: [String]
    var rung: Int

    private func title(_ id: String) -> String {
        switch id {
        case "SUPREME_ECO": return "SUPRÊME"
        case "ULTRA_ECO": return "ULTRA"
        case "LIGHT_ECO": return "LIGHT"
        default: return "STOCK"
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(ladder.enumerated()), id: \.offset) { index, id in
                let active = index == rung
                Text(title(id))
                    .font(.system(size: 9.5, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, minHeight: 34)
                    .background(
                        active ? KixouTheme.accent : KixouTheme.card,
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(active ? Color.clear : KixouTheme.stroke, lineWidth: 1)
                    }
                    .foregroundStyle(active ? Color(hex: 0x17120A) : KixouTheme.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Profil \(rung + 1) sur \(ladder.count)")
    }
}

/// Chevron row used by the hub screens. Wraps any content in a tappable row.
struct KixouLinkRow: View {
    let title: String
    let subtitle: String
    let icon: String
    var badge: String? = nil
    var tone: KixouTone = .neutral

    var body: some View {
        HStack(spacing: KixouSpace.m) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .regular))
                .foregroundStyle(KixouTheme.secondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: KixouSpace.xxs) {
                Text(title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(KixouTheme.text)
                Text(subtitle)
                    .font(KixouType.note)
                    .foregroundStyle(KixouTheme.muted)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: KixouSpace.s)
            if let badge {
                TechBadge(text: badge, tone: tone)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(KixouTheme.muted.opacity(0.7))
        }
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(KixouType.micro)
            .tracking(1.4)
            .foregroundStyle(KixouTheme.muted)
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
