import SwiftUI
import UIKit

// MARK: - Dynamic Type

extension Font {
    /// System font that follows the user's Dynamic Type setting.
    static func kixou(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        let base = max(size, 11)
        let scaled = UIFontMetrics(forTextStyle: .body).scaledValue(for: base)
        let face: Font.Design = design == .monospaced ? .monospaced : .default
        return .system(size: min(scaled, base * 1.6), weight: weight, design: face)
    }
}

// MARK: - Palette (system semantic colors, light + dark)

/// Native iOS palette: every token maps to a system semantic color, so the
/// app follows light/dark mode, Increase Contrast and the user's tint.
enum KixouTheme {
    static let background = Color(.systemGroupedBackground)
    static let backgroundLift = Color(.secondarySystemGroupedBackground)
    static let card = Color(.secondarySystemGroupedBackground)
    static let cardRaised = Color(.secondarySystemFill)
    static let stroke = Color(.separator).opacity(0.5)
    static let strokeStrong = Color(.separator)

    /// System accent (systemBlue), the one action colour.
    static let accent = Color(.systemBlue)
    static let accentDeep = Color(.systemBlue)
    /// Warm partner colour for a second chart series.
    static let accentSecondary = Color(.systemOrange)

    static let blue = Color(.systemBlue)
    static let cyan = Color(.systemTeal)
    static let green = Color(.systemGreen)
    static let orange = Color(.systemOrange)
    static let purple = Color(.systemIndigo)
    static let red = Color(.systemRed)
    static let yellow = Color(.systemYellow)

    static let text = Color(.label)
    static let secondary = Color(.secondaryLabel)
    static let muted = Color(.secondaryLabel)
    static let onAccent = Color.white

    /// Kept for older screens: solid accent fill, no gradient.
    static let accentGradient = LinearGradient(colors: [accent, accent],
                                               startPoint: .top, endPoint: .bottom)
    static let cardGradient = LinearGradient(colors: [card, card],
                                             startPoint: .top, endPoint: .bottom)
    static let tileGradient = LinearGradient(colors: [card, card],
                                             startPoint: .top, endPoint: .bottom)
    static let cardStroke = LinearGradient(colors: [Color(.separator), Color(.separator)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing)

    /// Stock draw of the PC before any eco tuning. The rail measures against it.
    static let stockBaselineWatts: Double = 115

    static let cardRadius: CGFloat = 12
    static let tileRadius: CGFloat = 12
    static let controlRadius: CGFloat = 10
    static let gutter: CGFloat = 16
}

// MARK: - Type scale

enum KixouType {
    static let display = Font.largeTitle.weight(.bold)
    static let title = Font.title.weight(.semibold)
    static let headline = Font.headline
    static let body = Font.body
    static let note = Font.footnote
    static let label = Font.subheadline
    static let micro = Font.caption2.weight(.semibold)

    /// Monospaced figures: every measurement, so columns never shift.
    static func mono(_ size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .kixou(size: size, weight: weight, design: .monospaced)
    }
}

// MARK: - Spacing (grid 4 pt)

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
    var background: Color { self == .neutral ? Color(.tertiarySystemFill) : color.opacity(0.14) }
}

// MARK: - Button style

/// Subtle press feedback for custom rows: a native highlight, no scaling.
struct KixouPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.55 : 1)
    }
}

// MARK: - Global UIKit chrome

/// Leaves the native navigation bar, segmented controls and tab bar
/// appearance untouched; only sets the app tint.
enum KixouAppearance {
    static func apply() {
        UIView.appearance().tintColor = UIColor(KixouTheme.accent)
    }
}

// MARK: - Background

/// Native grouped background, shared by every screen that is not a `List`.
struct KixouBackground: View {
    var body: some View {
        KixouTheme.background
            .ignoresSafeArea()
    }
}

// MARK: - Icon tile

/// Small rounded SF Symbol tile, in the style of the Settings app icons.
struct KixouIconTile: View {
    let icon: String
    var tone: KixouTone = .neutral
    var size: CGFloat = 34

    private var tint: Color { tone == .neutral ? Color(.systemGray) : tone.color }

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: size * 0.44, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(tint, in: RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
    }
}

// MARK: - Headers

/// Plain header for screens that are not a `List` yet: large title, subtitle,
/// optional trailing control. No pill, no gradient.
struct ConsoleHeader: View {
    let eyebrow: String
    let title: String
    var subtitle: String? = nil
    var trailing: AnyView? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(KixouTheme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(KixouTheme.secondary)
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

/// Grouped section header in the iOS Settings style.
struct ConsoleSectionHeader: View {
    let title: String
    var trailing: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title.uppercased())
                .font(.footnote.weight(.medium))
                .foregroundStyle(KixouTheme.secondary)
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing)
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
            }
        }
    }
}

struct KixouSectionTitle: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.footnote.weight(.medium))
            .foregroundStyle(KixouTheme.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Hairline: View {
    var body: some View {
        Divider()
    }
}

struct StatusPill: View {
    let text: String
    var active: Bool = true

    private var tint: Color { active ? KixouTheme.green : KixouTheme.red }

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(tint)
                .frame(width: 7, height: 7)
            Text(text)
                .font(.footnote.weight(.medium))
                .foregroundStyle(KixouTheme.text)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color(.tertiarySystemFill), in: Capsule())
    }
}

// MARK: - Card (inset grouped section)

/// Card container for scroll screens: native grouped look (no border, no
/// gradient, no shadow), section title above the block.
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
        VStack(alignment: .leading, spacing: 8) {
            if title != nil || badge != nil {
                HStack(alignment: .center, spacing: 6) {
                    if let icon {
                        Image(systemName: icon)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(KixouTheme.accent)
                    }
                    if let title {
                        Text(title.uppercased())
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(KixouTheme.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    Spacer(minLength: 8)
                    if let badge {
                        TechBadge(text: badge, tone: badgeTone)
                    }
                }
                .padding(.horizontal, 4)
            }
            VStack(alignment: .leading, spacing: 12) {
                content()
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(KixouTheme.card, in: RoundedRectangle(cornerRadius: KixouTheme.cardRadius, style: .continuous))
        }
    }
}

/// States and counts as quiet secondary text with a dot.
struct TechBadge: View {
    let text: String
    var tone: KixouTone = .neutral

    var body: some View {
        HStack(spacing: 4) {
            if tone != .neutral {
                Circle()
                    .fill(tone.color)
                    .frame(width: 5, height: 5)
            }
            Text(text)
                .font(.caption.weight(.medium))
                .lineLimit(1)
                .foregroundStyle(tone == .neutral ? KixouTheme.secondary : tone.color)
        }
    }
}

// MARK: - Tiles

/// Compact KPI used by the Files hub.
struct KpiCard: View {
    let label: String
    let value: String
    let unit: String?
    let detail: String?
    var icon: String?
    var tone: KixouTone = .cyan

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(tone == .neutral ? KixouTheme.accent : tone.color)
                }
                Text(label.uppercased())
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(KixouTheme.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 0)
            }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(KixouTheme.text)
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .contentTransition(.numericText())
                if let unit {
                    Text(unit)
                        .font(.footnote)
                        .foregroundStyle(KixouTheme.secondary)
                }
            }
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(KixouTheme.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
        .background(KixouTheme.card, in: RoundedRectangle(cornerRadius: KixouTheme.tileRadius, style: .continuous))
    }
}

/// Compact metric tile: caption label, bold figure, quiet detail.
struct MetricTile: View {
    let label: String
    let value: String
    var unit: String? = nil
    var detail: String? = nil
    var tone: KixouTone = .neutral

    private var tint: Color { tone == .neutral ? KixouTheme.accent : tone.color }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Text(label.uppercased())
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(KixouTheme.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 4)
                Circle()
                    .fill(tint)
                    .frame(width: 6, height: 6)
            }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(KixouTheme.text)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                    .contentTransition(.numericText())
                if let unit {
                    Text(unit)
                        .font(.footnote)
                        .foregroundStyle(KixouTheme.secondary)
                }
            }
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(KixouTheme.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 100, alignment: .topLeading)
        .background(KixouTheme.card, in: RoundedRectangle(cornerRadius: KixouTheme.tileRadius, style: .continuous))
    }
}

/// Command tile used by the explorer grids: SF Symbol, title, detail, state.
struct CommandTile: View {
    let title: String
    let detail: String
    let icon: String
    var badge: String? = nil
    var tone: KixouTone = .neutral

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: icon)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(tone == .neutral ? KixouTheme.accent : tone.color)
                Spacer(minLength: 6)
                if let badge {
                    TechBadge(text: badge, tone: tone)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(KixouTheme.text)
                    .lineLimit(1)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(KixouTheme.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 100, alignment: .topLeading)
        .background(KixouTheme.card, in: RoundedRectangle(cornerRadius: KixouTheme.tileRadius, style: .continuous))
    }
}

/// Native segmented control.
struct KixouSegmented<T: Hashable>: View {
    let options: [(title: String, tag: T)]
    @Binding var selection: T

    var body: some View {
        Picker("", selection: $selection) {
            ForEach(options.indices, id: \.self) { index in
                Text(options[index].title).tag(options[index].tag)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }
}

// MARK: - Power

/// Wall draw readout: big figure, native progress bar, savings caption.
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
        VStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(Fmt.number(watts, digits: 1))
                    .font(.system(size: 44, weight: .semibold, design: .rounded))
                    .foregroundStyle(KixouTheme.text)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .contentTransition(.numericText())
                Text("W")
                    .font(.title3)
                    .foregroundStyle(KixouTheme.secondary)
            }
            ProgressView(value: ratio)
                .tint(tint)
                .frame(maxWidth: 220)
            Text(savingPct.map { "\($0) % sous le stock" } ?? "en attente du relevé")
                .font(.footnote)
                .foregroundStyle(KixouTheme.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Consommation murale")
        .accessibilityValue(Text(Fmt.watts(watts, digits: 1)))
    }
}

/// Native segmented profile picker.
struct ProfileRail: View {
    var current: String
    var onSelect: (String) -> Void

    private struct Option: Identifiable {
        let id: String
        let title: String
    }

    private let options: [Option] = [
        Option(id: "SUPREME_ECO", title: "SUPRÊME"),
        Option(id: "ULTRA_ECO", title: "ULTRA"),
        Option(id: "LIGHT_ECO", title: "LIGHT"),
        Option(id: "STOCK_GAMING", title: "STOCK")
    ]

    private var selected: String {
        if current == "STOCK" { return "STOCK_GAMING" }
        return options.contains { $0.id == current } ? current : "STOCK_GAMING"
    }

    var body: some View {
        Picker("Profil", selection: Binding(get: { selected }, set: { value in
            KixouHaptics.tap()
            withAnimation { onSelect(value) }
        })) {
            ForEach(options) { option in
                Text(option.title).tag(option.id)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityLabel("Profil")
    }
}

// MARK: - Score & baseline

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
                .stroke(Color(.tertiarySystemFill), lineWidth: 10)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(tint, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text("\(score)")
                    .font(.title.weight(.semibold))
                    .foregroundStyle(KixouTheme.text)
                    .monospacedDigit()
                Text("/100")
                    .font(.caption2)
                    .foregroundStyle(KixouTheme.secondary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Score éco")
        .accessibilityValue(Text("\(score) sur 100"))
    }
}

struct BaselineRail: View {
    var watts: Double?
    var baseline: Double = KixouTheme.stockBaselineWatts
    var tint: Color = KixouTheme.accent

    private var ratio: Double {
        guard baseline > 0 else { return 0 }
        return min(1, max(0, (watts ?? 0) / baseline))
    }

    var body: some View {
        VStack(spacing: 4) {
            ProgressView(value: ratio)
                .tint(tint)
            HStack {
                Text("0 W")
                Spacer()
                Text("\(Int(baseline)) W stock")
            }
            .font(.caption)
            .foregroundStyle(KixouTheme.secondary)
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
                .foregroundStyle(KixouTheme.text)
                .lineLimit(2)
            Spacer(minLength: 8)
            Text(value)
                .font(monospaced ? .subheadline.monospacedDigit() : .subheadline)
                .monospacedDigit()
                .foregroundStyle(tone == .neutral ? KixouTheme.secondary : tone.color)
                .multilineTextAlignment(.trailing)
                .lineLimit(3)
        }
        .frame(minHeight: 28)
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
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.body)
                        .foregroundStyle(KixouTheme.text)
                    if let badge {
                        TechBadge(text: badge, tone: badgeTone)
                    }
                }
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(KixouTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .tint(danger ? KixouTheme.red : KixouTheme.green)
        .padding(.vertical, 2)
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
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.body)
                    .foregroundStyle(KixouTheme.text)
                Spacer()
                Text(valueLabel)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(KixouTheme.secondary)
            }
            Slider(value: $value, in: range, step: step, onEditingChanged: onEditingChanged)
                .tint(tint)
        }
        .padding(.vertical, 2)
    }
}

/// Native action button: `.borderedProminent` when filled, `.bordered` otherwise.
struct ActionButton: View {
    let title: String
    var icon: String?
    var tone: KixouTone = .cyan
    var filled = true
    var compact = false
    var action: () -> Void

    private var tint: Color {
        switch tone {
        case .neutral: return KixouTheme.accent
        case .cyan: return KixouTheme.accent
        default: return tone.color
        }
    }

    private var label: some View {
        HStack(spacing: 6) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: compact ? 12 : 14, weight: .semibold))
            }
            Text(title)
                .font(compact ? .subheadline.weight(.semibold) : .body.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, minHeight: compact ? 32 : 44)
    }

    @ViewBuilder
    var body: some View {
        if filled {
            Button(action: action) { label }
                .buttonStyle(.borderedProminent)
                .controlSize(compact ? .small : .regular)
                .tint(tint)
        } else {
            Button(action: action) { label }
                .buttonStyle(.bordered)
                .controlSize(compact ? .small : .regular)
                .tint(tint)
        }
    }
}

/// Native small bordered button.
struct MiniButton: View {
    let title: String
    var icon: String?
    var tone: KixouTone = .neutral
    var action: () -> Void

    private var tint: Color {
        switch tone {
        case .neutral: return KixouTheme.accent
        default: return tone.color
        }
    }

    var body: some View {
        Button(action: action) {
            if let icon {
                Label(title, systemImage: icon)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            } else {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .tint(tint)
    }
}

struct KixouStatusDot: View {
    var active: Bool
    var color: Color = KixouTheme.green

    var body: some View {
        Circle()
            .fill(active ? color : KixouTheme.red)
            .frame(width: 8, height: 8)
    }
}

// MARK: - Insight components

/// Says where the wall power comes from: a local plug measurement or the
/// CPU + GPU estimate.
struct MeasurementBadge: View {
    var source: String?
    var age: Double? = nil

    private var measured: Bool { (source ?? "estimate") == "meter" }
    private var tint: Color { measured ? KixouTheme.green : KixouTheme.secondary }

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(tint)
                .frame(width: 5, height: 5)
            Text(measured ? "MESURÉ" : "ESTIMÉ")
                .font(.caption2.weight(.semibold))
            if measured, let age, age >= 0 {
                Text("\(Int(age)) s")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(KixouTheme.secondary)
            }
        }
        .foregroundStyle(tint == KixouTheme.secondary ? KixouTheme.secondary : tint)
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
        ProgressView(value: min(1, max(0, fraction)))
            .progressViewStyle(.linear)
            .tint(tint)
            .scaleEffect(x: 1, y: height / 4, anchor: .center)
            .accessibilityHidden(true)
    }
}

/// The profile ladder of the target regulator, drawn as native capsules.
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
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, minHeight: 32)
                    .background(active ? KixouTheme.accent : Color(.tertiarySystemFill),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .foregroundStyle(active ? Color.white : KixouTheme.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Profil \(rung + 1) sur \(ladder.count)")
    }
}

/// Native list-row look: coloured SF Symbol, title, subtitle, trailing value.
struct KixouLinkRow: View {
    let title: String
    let subtitle: String
    let icon: String
    var badge: String? = nil
    var tone: KixouTone = .neutral

    var body: some View {
        HStack(spacing: 12) {
            KixouIconTile(icon: icon, tone: tone, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                    .foregroundStyle(KixouTheme.text)
                    .lineLimit(2)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(KixouTheme.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if let badge {
                TechBadge(text: badge, tone: tone)
            }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

struct EmptyStateRow: View {
    let text: String
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "tray")
                .font(.title3)
                .foregroundStyle(KixouTheme.secondary)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(KixouTheme.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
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
                HStack(spacing: 8) {
                    Image(systemName: icon(for: toast.tone))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(tone(for: toast.tone))
                    Text(toast.text)
                        .font(.subheadline)
                        .foregroundStyle(KixouTheme.text)
                        .lineLimit(3)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color(.separator), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
                .padding(.top, 10)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .animation(.snappy(duration: 0.25), value: api.toast)
        .allowsHitTesting(false)
    }

    private func tone(for tone: ToastMessage.Tone) -> Color {
        switch tone {
        case .success: return KixouTheme.green
        case .warning: return KixouTheme.orange
        case .error: return KixouTheme.red
        case .info: return KixouTheme.accent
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

    /// Native Form look: system grouped background and the app tint.
    func kixouFormStyle() -> some View {
        self.tint(KixouTheme.accent)
    }
}
