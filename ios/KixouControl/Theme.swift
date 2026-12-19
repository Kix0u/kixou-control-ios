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

// MARK: - Palette (Aurora 4 — Polaire)

/// Aurora 4 "Polaire": deep polar night, layered ice light, one electric
/// cyan signal. Amber stays as the warm partner colour. Glass cards carry a
/// gradient hairline and a soft top light instead of flat grey boxes.
enum KixouTheme {
    static let background = Color(hex: 0x040711)
    static let backgroundLift = Color(hex: 0x0A1226)
    static let card = Color(hex: 0x0D1730)
    static let cardRaised = Color(hex: 0x172645)
    static let stroke = Color.white.opacity(0.08)
    static let strokeStrong = Color.white.opacity(0.16)

    /// The one action accent: electric polar cyan.
    static let accent = Color(hex: 0x62E4FF)
    /// Deep end of the cyan gradient, for glows and chart fills.
    static let accentDeep = Color(hex: 0x2BA8FF)
    /// Quiet partner: warm amber for a second data series.
    static let accentSecondary = Color(hex: 0xFFB454)

    static let blue = Color(hex: 0x6EA8FF)
    static let cyan = accent
    static let green = Color(hex: 0x4FE3A1)
    static let orange = Color(hex: 0xFF9A5A)
    static let purple = Color(hex: 0xB79CFF)
    static let red = Color(hex: 0xFF6B8B)
    static let yellow = Color(hex: 0xFFD86B)

    static let text = Color(hex: 0xF4F8FF)
    static let secondary = Color(hex: 0xA9B6D4)
    /// Light enough to read on the tile gradient (≈ 4.6:1 at 10–11 pt).
    static let muted = Color(hex: 0x8492B4)
    /// Ink used on every bright fill (cyan, mint, amber buttons).
    static let onAccent = Color(hex: 0x04161F)

    /// Bright fill for primary buttons and selected segments (dark text on it).
    static let accentGradient = LinearGradient(colors: [Color(hex: 0xA8F3FF), Color(hex: 0x33B4FF)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing)
    /// Card body: raised top fading into the deep base.
    static let cardGradient = LinearGradient(colors: [Color(hex: 0x16264A), Color(hex: 0x0B1429)],
                                             startPoint: .top, endPoint: .bottom)
    /// Bento tile body, slightly lighter than the card.
    static let tileGradient = LinearGradient(colors: [Color(hex: 0x1A2D55), Color(hex: 0x0D1A35)],
                                             startPoint: .top, endPoint: .bottom)
    /// Glass hairline: bright top edge, quiet bottom edge.
    static let cardStroke = LinearGradient(colors: [Color.white.opacity(0.20), Color.white.opacity(0.04)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing)

    /// Stock draw of the PC before any eco tuning. The rail measures against it.
    static let stockBaselineWatts: Double = 115

    static let cardRadius: CGFloat = 28
    static let tileRadius: CGFloat = 20
    static let controlRadius: CGFloat = 14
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
/// across the six tabs instead of each view inventing its own padding.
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
    /// Horizontal page gutter, shared with ``KixouTheme/gutter``.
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
    var background: Color { self == .neutral ? Color.white.opacity(0.06) : color.opacity(0.14) }
}

// MARK: - Button style

/// Subtle press feedback used by every custom control so taps feel native.
struct KixouPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.88 : 1)
            .animation(.snappy(duration: 0.16), value: configuration.isPressed)
    }
}

// MARK: - Global UIKit chrome

/// Styles the native chrome (navigation bars, segmented controls) to match
/// Aurora: transparent navigation bar over the aurora background, glass
/// segmented control with an amber selected segment.
enum KixouAppearance {
    static func apply() {
        let nav = UINavigationBarAppearance()
        nav.configureWithTransparentBackground()
        nav.backgroundColor = .clear
        nav.shadowColor = .clear
        nav.titleTextAttributes = [
            .foregroundColor: UIColor(KixouTheme.text),
            .font: UIFont.systemFont(ofSize: 17, weight: .semibold)
        ]
        nav.largeTitleTextAttributes = [
            .foregroundColor: UIColor(KixouTheme.text),
            .font: UIFont.systemFont(ofSize: 32, weight: .heavy)
        ]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav

        let seg = UISegmentedControl.appearance()
        seg.backgroundColor = UIColor(KixouTheme.cardRaised)
        seg.selectedSegmentTintColor = UIColor(KixouTheme.accent)
        seg.setTitleTextAttributes([
            .foregroundColor: UIColor(KixouTheme.secondary),
            .font: UIFont.systemFont(ofSize: 13, weight: .semibold)
        ], for: .normal)
        seg.setTitleTextAttributes([
            .foregroundColor: UIColor(KixouTheme.onAccent),
            .font: UIFont.systemFont(ofSize: 13, weight: .bold)
        ], for: .selected)
    }
}

// MARK: - Background

/// Aurora 4 backdrop: polar night with four soft light pools (cyan top-left,
/// indigo right, mint bottom, amber breath bottom-right) and a quiet vignette.
/// Static on purpose: no running animation, so the bench stays low-power.
struct KixouBackground: View {
    var body: some View {
        ZStack {
            KixouTheme.background
            RadialGradient(colors: [KixouTheme.accent.opacity(0.18), .clear],
                           center: UnitPoint(x: 0.06, y: 0.0),
                           startRadius: 0, endRadius: 460)
            RadialGradient(colors: [Color(hex: 0x6C7BFF).opacity(0.17), .clear],
                           center: UnitPoint(x: 1.0, y: 0.24),
                           startRadius: 0, endRadius: 490)
            RadialGradient(colors: [KixouTheme.green.opacity(0.08), .clear],
                           center: UnitPoint(x: 0.16, y: 0.97),
                           startRadius: 0, endRadius: 440)
            RadialGradient(colors: [KixouTheme.accentSecondary.opacity(0.06), .clear],
                           center: UnitPoint(x: 0.95, y: 1.0),
                           startRadius: 0, endRadius: 380)
            LinearGradient(colors: [.clear, Color.black.opacity(0.34)],
                           startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
    }
}

// MARK: - Icon tile

/// Small rounded gradient tile holding an SF Symbol, shared by cards, tiles
/// and link rows so every icon sits on the same glass.
struct KixouIconTile: View {
    let icon: String
    var tone: KixouTone = .neutral
    var size: CGFloat = 34

    private var tint: Color { tone == .neutral ? KixouTheme.secondary : tone.color }

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: size * 0.44, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                    .fill(LinearGradient(colors: [tint.opacity(0.26), tint.opacity(0.08)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            )
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                    .strokeBorder(tint.opacity(0.30), lineWidth: 1)
            )
    }
}

// MARK: - Console header

/// Replaces the large navigation title on the root tabs. The eyebrow pill
/// names the station, the rounded title names the console, the subtitle says
/// what is live.
struct ConsoleHeader: View {
    let eyebrow: String
    let title: String
    var subtitle: String? = nil
    var trailing: AnyView? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(KixouTheme.accent)
                        .frame(width: 5, height: 5)
                    Text(eyebrow.uppercased())
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .tracking(1.8)
                        .foregroundStyle(KixouTheme.accent)
                }
                .padding(.horizontal, 10)
                .frame(minHeight: 24)
                .background(Capsule().fill(KixouTheme.accent.opacity(0.10)))
                .overlay(Capsule().strokeBorder(KixouTheme.accent.opacity(0.24), lineWidth: 1))

                Text(title)
                    .font(.system(size: 36, weight: .heavy, design: .rounded))
                    .foregroundStyle(LinearGradient(colors: [KixouTheme.text, KixouTheme.accent.opacity(0.85)],
                                                    startPoint: .top, endPoint: .bottom))
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .shadow(color: KixouTheme.accent.opacity(0.25), radius: 12, y: 4)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(KixouTheme.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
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
        HStack(alignment: .center, spacing: 8) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(KixouTheme.accentGradient)
                .frame(width: 3, height: 13)
            Text(title.uppercased())
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .tracking(1.5)
                .foregroundStyle(KixouTheme.secondary)
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(KixouTheme.muted)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 22)
                    .background(Capsule().fill(Color.white.opacity(0.05)))
            }
        }
    }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(KixouTheme.accentGradient)
                .frame(width: 3, height: 13)
            Text(text.uppercased())
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .tracking(1.5)
                .foregroundStyle(KixouTheme.secondary)
            Spacer(minLength: 0)
        }
    }
}

struct Hairline: View {
    var body: some View {
        LinearGradient(colors: [KixouTheme.stroke, KixouTheme.strokeStrong, KixouTheme.stroke],
                       startPoint: .leading, endPoint: .trailing)
            .frame(height: 1)
    }
}

struct StatusPill: View {
    let text: String
    var active: Bool = true

    private var tint: Color { active ? KixouTheme.green : KixouTheme.red }

    var body: some View {
        HStack(spacing: 6) {
            ZStack {
                Circle()
                    .stroke(tint.opacity(0.35), lineWidth: 1)
                    .frame(width: 13, height: 13)
                Circle()
                    .fill(tint)
                    .frame(width: 6, height: 6)
                    .shadow(color: tint.opacity(0.8), radius: 3)
            }
            Text(text)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(tint)
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 28)
        .background(Capsule().fill(tint.opacity(0.10)))
        .overlay(Capsule().strokeBorder(tint.opacity(0.26), lineWidth: 1))
    }
}

// MARK: - Card (glass)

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

    private var edge: AnyShapeStyle {
        if let accent {
            return AnyShapeStyle(LinearGradient(colors: [accent.opacity(0.55), accent.opacity(0.10)],
                                                startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        return AnyShapeStyle(KixouTheme.cardStroke)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if title != nil || badge != nil {
                HStack(alignment: .center, spacing: 10) {
                    if let icon {
                        KixouIconTile(icon: icon,
                                      tone: badgeTone == .neutral ? .cyan : badgeTone,
                                      size: 28)
                    }
                    if let title {
                        Text(title.uppercased())
                            .font(.system(size: 10.5, weight: .bold, design: .rounded))
                            .tracking(1.5)
                            .foregroundStyle(KixouTheme.secondary)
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
            ZStack {
                RoundedRectangle(cornerRadius: KixouTheme.cardRadius, style: .continuous)
                    .fill(KixouTheme.cardGradient)
                if let accent {
                    RoundedRectangle(cornerRadius: KixouTheme.cardRadius, style: .continuous)
                        .fill(RadialGradient(colors: [accent.opacity(0.18), .clear],
                                             center: .topTrailing, startRadius: 4, endRadius: 300))
                } else {
                    RoundedRectangle(cornerRadius: KixouTheme.cardRadius, style: .continuous)
                        .fill(LinearGradient(colors: [Color.white.opacity(0.06), .clear],
                                             startPoint: .top, endPoint: .center))
                }
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: KixouTheme.cardRadius, style: .continuous)
                .strokeBorder(edge, lineWidth: 1)
        }
        .shadow(color: Color.black.opacity(0.28), radius: 18, x: 0, y: 10)
    }
}

/// States and counts as a glass capsule chip, not a glowing pill.
struct TechBadge: View {
    let text: String
    var tone: KixouTone = .neutral

    var body: some View {
        HStack(spacing: 5) {
            if tone != .neutral {
                Circle()
                    .fill(tone.color)
                    .frame(width: 5, height: 5)
                    .shadow(color: tone.color.opacity(0.8), radius: 2)
            }
            Text(text)
                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                .lineLimit(1)
                .foregroundStyle(tone == .neutral ? KixouTheme.secondary : tone.color)
        }
        .padding(.horizontal, 9)
        .frame(minHeight: 24)
        .background(Capsule().fill(tone.background))
        .overlay(Capsule().strokeBorder(tone == .neutral ? KixouTheme.stroke : tone.color.opacity(0.28), lineWidth: 1))
    }
}

// MARK: - Bento tiles

/// Compact KPI used by the Files hub.
struct KpiCard: View {
    let label: String
    let value: String
    let unit: String?
    let detail: String?
    var icon: String?
    var tone: KixouTone = .cyan

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if let icon {
                    KixouIconTile(icon: icon, tone: tone, size: 26)
                }
                Text(label.uppercased())
                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                    .tracking(1.1)
                    .foregroundStyle(KixouTheme.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 0)
            }

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundStyle(KixouTheme.text)
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .contentTransition(.numericText())
                if let unit {
                    Text(unit)
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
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
        .padding(15)
        .frame(maxWidth: .infinity, minHeight: 98, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: KixouTheme.tileRadius, style: .continuous)
                .fill(KixouTheme.tileGradient)
        )
        .overlay(
            RoundedRectangle(cornerRadius: KixouTheme.tileRadius, style: .continuous)
                .strokeBorder(KixouTheme.cardStroke, lineWidth: 1)
        )
    }
}

/// Bento metric tile: label + glowing dot, big rounded figure, quiet detail.
struct MetricTile: View {
    let label: String
    let value: String
    var unit: String? = nil
    var detail: String? = nil
    var tone: KixouTone = .neutral

    private var tint: Color { tone == .neutral ? KixouTheme.accent : tone.color }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Text(label.uppercased())
                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                    .tracking(1.1)
                    .foregroundStyle(KixouTheme.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 4)
                Circle()
                    .fill(tint)
                    .frame(width: 5, height: 5)
                    .shadow(color: tint.opacity(0.8), radius: 3)
            }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundStyle(tone == .neutral ? KixouTheme.text : tone.color)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                    .contentTransition(.numericText())
                if let unit {
                    Text(unit)
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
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
        .padding(15)
        .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: KixouTheme.tileRadius, style: .continuous)
                    .fill(KixouTheme.tileGradient)
                RoundedRectangle(cornerRadius: KixouTheme.tileRadius, style: .continuous)
                    .fill(RadialGradient(colors: [tint.opacity(tone == .neutral ? 0.07 : 0.16), .clear],
                                         center: .topTrailing, startRadius: 2, endRadius: 130))
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: KixouTheme.tileRadius, style: .continuous)
                .strokeBorder(KixouTheme.cardStroke, lineWidth: 1)
        }
    }
}

/// Bento command tile: gradient icon tile, title, detail, state chip.
struct CommandTile: View {
    let title: String
    let detail: String
    let icon: String
    var badge: String? = nil
    var tone: KixouTone = .neutral

    private var tint: Color { tone == .neutral ? KixouTheme.accent : tone.color }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                KixouIconTile(icon: icon, tone: tone, size: 38)
                Spacer(minLength: 6)
                if let badge {
                    TechBadge(text: badge, tone: tone)
                } else {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(KixouTheme.muted)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.white.opacity(0.05)))
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 15.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(KixouTheme.text)
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(KixouTheme.muted)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, minHeight: 116, alignment: .topLeading)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: KixouTheme.tileRadius, style: .continuous)
                    .fill(KixouTheme.tileGradient)
                RoundedRectangle(cornerRadius: KixouTheme.tileRadius, style: .continuous)
                    .fill(RadialGradient(colors: [tint.opacity(tone == .neutral ? 0.05 : 0.15), .clear],
                                         center: .topLeading, startRadius: 2, endRadius: 140))
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: KixouTheme.tileRadius, style: .continuous)
                .strokeBorder(KixouTheme.cardStroke, lineWidth: 1)
        }
    }
}

/// Glass segmented control with an amber active segment.
struct KixouSegmented<T: Hashable>: View {
    let options: [(title: String, tag: T)]
    @Binding var selection: T

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                let active = option.tag == selection
                Button {
                    KixouHaptics.tap()
                    withAnimation(.snappy(duration: 0.22)) { selection = option.tag }
                } label: {
                    Text(option.title)
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(active ? KixouTheme.onAccent : KixouTheme.secondary)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background {
                            if active {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(KixouTheme.accentGradient)
                                    .shadow(color: KixouTheme.accent.opacity(0.30), radius: 6, y: 3)
                            }
                        }
                }
                .buttonStyle(KixouPressStyle())
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(KixouTheme.cardRaised.opacity(0.85)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(KixouTheme.stroke, lineWidth: 1))
    }
}

// MARK: - Power dial

/// The Aurora dial: a 270-degree arc lit by the measured wall draw against
/// the stock baseline, with a soft glow, fine ticks and a savings chip.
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

    private var savingTint: Color { (savingPct ?? 0) > 0 ? KixouTheme.green : KixouTheme.muted }

    var body: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [tint.opacity(0.20), .clear],
                                     center: .center,
                                     startRadius: size * 0.08,
                                     endRadius: size * 0.52))
                .frame(width: size * 1.04, height: size * 1.04)

            ForEach(0..<37, id: \.self) { index in
                Capsule()
                    .fill(index % 3 == 0 ? Color.white.opacity(0.22) : Color.white.opacity(0.09))
                    .frame(width: 1.5, height: index % 3 == 0 ? 8 : 4)
                    .offset(y: -(size / 2) + 6)
                    .rotationEffect(.degrees(-135 + Double(index) * 270 / 36))
            }

            Circle()
                .trim(from: 0.125, to: 0.875)
                .stroke(Color.white.opacity(0.06), style: StrokeStyle(lineWidth: 13, lineCap: .round))
                .rotationEffect(.degrees(90))
                .padding(18)

            Circle()
                .trim(from: 0.125, to: CGFloat(0.125 + 0.75 * ratio))
                .stroke(
                    AngularGradient(colors: [tint.opacity(0.30), tint, Color(hex: 0xE8FBFF), tint],
                                    center: .center,
                                    startAngle: .degrees(135),
                                    endAngle: .degrees(405)),
                    style: StrokeStyle(lineWidth: 13, lineCap: .round)
                )
                .rotationEffect(.degrees(90))
                .padding(18)
                .shadow(color: tint.opacity(0.55), radius: 10)

            VStack(spacing: 7) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(Fmt.number(watts, digits: 1))
                        .font(.system(size: size > 200 ? 50 : 42, weight: .heavy, design: .rounded))
                        .foregroundStyle(LinearGradient(colors: [KixouTheme.text, KixouTheme.text.opacity(0.78)],
                                                        startPoint: .top, endPoint: .bottom))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .contentTransition(.numericText())
                    Text("W")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(KixouTheme.muted)
                }
                Text(savingPct.map { "\($0) % sous le stock" } ?? "en attente du relevé")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(savingTint)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 24)
                    .background(Capsule().fill(savingTint.opacity(0.12)))
                    .overlay(Capsule().strokeBorder(savingTint.opacity(0.25), lineWidth: 1))
            }
            .padding(.horizontal, size * 0.16)
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Consommation murale")
        .accessibilityValue(Text(Fmt.watts(watts, digits: 1)))
    }
}

// MARK: - Profile rail

/// Glass segmented rail: the active profile is an amber gradient segment.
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
        HStack(spacing: 4) {
            ForEach(options) { option in
                let active = isActive(option.id)
                Button {
                    KixouHaptics.tap()
                    onSelect(option.id)
                } label: {
                    VStack(spacing: 2) {
                        Text(option.title)
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Text(option.detail)
                            .font(.system(size: 9, weight: .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .opacity(0.85)
                    }
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background {
                        if active {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(KixouTheme.accentGradient)
                        }
                    }
                    .overlay {
                        if active {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                        }
                    }
                    .foregroundStyle(active ? KixouTheme.onAccent : KixouTheme.secondary)
                    .shadow(color: active ? KixouTheme.accent.opacity(0.30) : Color.clear, radius: 8, y: 4)
                }
                .buttonStyle(KixouPressStyle())
                .accessibilityLabel("Profil \(option.title)")
                .accessibilityAddTraits(active ? .isSelected : AccessibilityTraits())
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(KixouTheme.card.opacity(0.92)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(KixouTheme.stroke, lineWidth: 1))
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
                .stroke(Color.white.opacity(0.07), lineWidth: 10)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(
                    AngularGradient(colors: [tint.opacity(0.35), tint, Color(hex: 0xFFE3B0), tint],
                                    center: .center),
                    style: StrokeStyle(lineWidth: 10, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .shadow(color: tint.opacity(0.55), radius: 6)
            VStack(spacing: 0) {
                Text("\(score)")
                    .font(.system(size: 32, weight: .heavy, design: .rounded))
                    .foregroundStyle(KixouTheme.text)
                    .monospacedDigit()
                Text("/100")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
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
                        .fill(Color.white.opacity(0.07))
                    Capsule()
                        .fill(LinearGradient(colors: [tint.opacity(0.55), tint],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(8, geo.size.width * CGFloat(ratio)))
                    Circle()
                        .fill(KixouTheme.text)
                        .frame(width: 12, height: 12)
                        .shadow(color: tint.opacity(0.7), radius: 6)
                        .offset(x: max(0, min(geo.size.width - 12, geo.size.width * CGFloat(ratio) - 6)))
                }
            }
            .frame(height: 12)

            HStack {
                Text("0 W")
                Spacer()
                Text("\(Int(baseline)) W stock")
            }
            .font(.system(size: 11, weight: .medium, design: .monospaced))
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
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(KixouTheme.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(tone == .neutral ? KixouTheme.text : tone.color)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
        }
        .frame(minHeight: 30)
    }
}

struct ToggleRow: View {
    let title: String
    var subtitle: String? = nil
    var badge: String? = nil
    var badgeTone: KixouTone = .neutral
    @Binding var isOn: Bool
    var danger = false

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(KixouTheme.text)
                    if let badge {
                        TechBadge(text: badge, tone: badgeTone)
                    }
                }
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 12.5))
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
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(KixouTheme.text)
                Spacer()
                Text(valueLabel)
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 9)
                    .frame(minHeight: 24)
                    .background(Capsule().fill(tint.opacity(0.14)))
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

    /// Every filled tone gets its own gradient, matching the halo colour.
    private var toneGradient: LinearGradient {
        switch tone {
        case .red:
            return LinearGradient(colors: [Color(hex: 0xFFA3B4), Color(hex: 0xFF5C7A)],
                                  startPoint: .topLeading, endPoint: .bottomTrailing)
        case .orange:
            return LinearGradient(colors: [Color(hex: 0xFFC59B), KixouTheme.orange],
                                  startPoint: .topLeading, endPoint: .bottomTrailing)
        case .green:
            return LinearGradient(colors: [Color(hex: 0x9AF6D2), Color(hex: 0x27CF95)],
                                  startPoint: .topLeading, endPoint: .bottomTrailing)
        case .purple:
            return LinearGradient(colors: [Color(hex: 0xDACBFF), Color(hex: 0x9A7BFF)],
                                  startPoint: .topLeading, endPoint: .bottomTrailing)
        case .yellow:
            return LinearGradient(colors: [Color(hex: 0xFFEDB0), Color(hex: 0xFFCE55)],
                                  startPoint: .topLeading, endPoint: .bottomTrailing)
        default:
            return KixouTheme.accentGradient
        }
    }

    private var fill: LinearGradient {
        guard filled else {
            return LinearGradient(colors: [KixouTheme.cardRaised, KixouTheme.cardRaised.opacity(0.72)],
                                  startPoint: .top, endPoint: .bottom)
        }
        return toneGradient
    }

    private var glow: Color {
        guard filled else { return .clear }
        return (tone == .cyan ? KixouTheme.accent : tone.color).opacity(0.30)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: compact ? 12 : 14, weight: .bold))
                }
                Text(title)
                    .font(.system(size: compact ? 13 : 15, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, minHeight: compact ? 40 : 50)
            .padding(.horizontal, 14)
            .background {
                RoundedRectangle(cornerRadius: compact ? 13 : 16, style: .continuous)
                    .fill(fill)
                    .overlay {
                        RoundedRectangle(cornerRadius: compact ? 13 : 16, style: .continuous)
                            .strokeBorder(filled ? Color.white.opacity(0.22) : KixouTheme.strokeStrong, lineWidth: 1)
                    }
                    .shadow(color: glow, radius: compact ? 6 : 11, y: compact ? 2 : 6)
            }
            .foregroundStyle(filled ? KixouTheme.onAccent : KixouTheme.text)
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
                    Image(systemName: icon).font(.system(size: 11, weight: .bold))
                }
                Text(title)
                    .font(.system(size: 12, weight: .bold, design: .rounded))
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 36)
            .background(Capsule().fill(KixouTheme.cardRaised.opacity(0.92)))
            .overlay(Capsule().strokeBorder(KixouTheme.strokeStrong, lineWidth: 1))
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
            .shadow(color: (active ? color : KixouTheme.red).opacity(0.7), radius: 3)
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
    private var tint: Color { measured ? KixouTheme.green : KixouTheme.muted }

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(tint)
                .frame(width: 5, height: 5)
            Text(measured ? "MESURÉ" : "ESTIMÉ")
                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                .tracking(1.1)
            if measured, let age, age >= 0 {
                Text("\(Int(age)) s")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(KixouTheme.muted)
            }
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .frame(minHeight: 24)
        .background(Capsule().fill(tint.opacity(measured ? 0.12 : 0.08)))
        .overlay(Capsule().strokeBorder(tint.opacity(0.25), lineWidth: 1))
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
                Capsule().fill(Color.white.opacity(0.07))
                Capsule()
                    .fill(LinearGradient(colors: [tint, tint.opacity(0.55)],
                                         startPoint: .leading, endPoint: .trailing))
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
                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .background {
                        if active {
                            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(KixouTheme.accentGradient)
                        } else {
                            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.05))
                        }
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(active ? Color.white.opacity(0.22) : KixouTheme.stroke, lineWidth: 1)
                    }
                    .foregroundStyle(active ? KixouTheme.onAccent : KixouTheme.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Profil \(rung + 1) sur \(ladder.count)")
    }
}

/// Chevron row used by the hub screens: gradient icon tile, title, hint,
/// state chip and chevron in a glass circle.
struct KixouLinkRow: View {
    let title: String
    let subtitle: String
    let icon: String
    var badge: String? = nil
    var tone: KixouTone = .neutral

    var body: some View {
        HStack(spacing: KixouSpace.m) {
            KixouIconTile(icon: icon, tone: tone, size: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(KixouTheme.text)
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(KixouTheme.muted)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: KixouSpace.s)
            if let badge {
                TechBadge(text: badge, tone: tone)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(KixouTheme.muted)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.white.opacity(0.05)))
        }
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}

struct EmptyStateRow: View {
    let text: String
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "sparkles")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(KixouTheme.accent.opacity(0.7))
            Text(text)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(KixouTheme.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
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
                    KixouIconTile(icon: icon(for: toast.tone),
                                  tone: tone(for: toast.tone),
                                  size: 28)
                    Text(toast.text)
                        .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(KixouTheme.text)
                        .lineLimit(3)
                }
                .padding(.leading, 10)
                .padding(.trailing, 16)
                .padding(.vertical, 8)
                .background {
                    Capsule()
                        .fill(.ultraThinMaterial)
                        .overlay(Capsule().fill(KixouTheme.card.opacity(0.55)))
                }
                .overlay(Capsule().strokeBorder(KixouTheme.strokeStrong, lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 16, y: 8)
                .padding(.top, 10)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .animation(.snappy(duration: 0.25), value: api.toast)
        .allowsHitTesting(false)
    }

    private func tone(for tone: ToastMessage.Tone) -> KixouTone {
        switch tone {
        case .success: return .green
        case .warning: return .orange
        case .error: return .red
        case .info: return .cyan
        }
    }

    private func icon(for tone: ToastMessage.Tone) -> String {
        switch tone {
        case .success: return "checkmark"
        case .warning: return "exclamationmark"
        case .error: return "xmark"
        case .info: return "info"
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

    /// Shared look for the three native Form screens (connection settings,
    /// scene editor, screen settings): hidden form background over the aurora
    /// backdrop, glass section rows.
    func kixouFormStyle() -> some View {
        self
            .scrollContentBackground(.hidden)
            .background(KixouBackground())
            .tint(KixouTheme.accent)
    }
}
