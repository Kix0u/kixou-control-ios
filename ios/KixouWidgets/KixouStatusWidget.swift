import SwiftUI
import WidgetKit
import AppIntents

// MARK: - Configuration

struct KixouWidgetConfig: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "PC Control Center"
    static var description = IntentDescription(LocalizedStringResource(stringLiteral: T("Adresse et jeton du PC à surveiller. Laisse vide pour utiliser les réglages de l'app.")))

    @Parameter(title: LocalizedStringResource(stringLiteral: T("Adresse du PC")), description: LocalizedStringResource(stringLiteral: T("IP ou nom (vide = réglages de l'app)")))
    var host: String?

    @Parameter(title: "Port", description: LocalizedStringResource(stringLiteral: T("8080 par défaut")))
    var port: String?

    @Parameter(title: LocalizedStringResource(stringLiteral: T("Jeton d'accès")), description: LocalizedStringResource(stringLiteral: T("Affiché par le serveur au démarrage")))
    var token: String?

    init() {}

    var effectiveHost: String { host?.isEmpty == false ? host! : KixouShared.host }
    var effectivePort: String { port?.isEmpty == false ? port! : KixouShared.port }
    var effectiveToken: String { token?.isEmpty == false ? token! : KixouShared.token }
}

// MARK: - Timeline

struct KixouWidgetEntry: TimelineEntry {
    let date: Date
    let configuration: KixouWidgetConfig
    let snapshot: KixouWidgetSnapshot?
    let paired: Bool
}

struct KixouWidgetProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> KixouWidgetEntry {
        KixouWidgetEntry(date: Date(), configuration: KixouWidgetConfig(),
                         snapshot: Self.preview, paired: true)
    }

    func snapshot(for configuration: KixouWidgetConfig, in context: Context) async -> KixouWidgetEntry {
        if context.isPreview { return placeholder(in: context) }
        return await entry(for: configuration)
    }

    func timeline(for configuration: KixouWidgetConfig, in context: Context) async -> Timeline<KixouWidgetEntry> {
        let entry = await entry(for: configuration)
        let refresh = entry.snapshot == nil ? 120.0 : 900.0
        return Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(refresh)))
    }

    private func entry(for configuration: KixouWidgetConfig) async -> KixouWidgetEntry {
        do {
            let snapshot = try await KixouWidgetClient.fetch(
                host: configuration.effectiveHost,
                port: configuration.effectivePort,
                token: configuration.effectiveToken,
                useHTTPS: KixouShared.useHTTPS
            )
            return KixouWidgetEntry(date: Date(), configuration: configuration,
                                    snapshot: snapshot, paired: true)
        } catch {
            return KixouWidgetEntry(date: Date(), configuration: configuration,
                                    snapshot: nil, paired: !configuration.effectiveToken.isEmpty)
        }
    }

    private static let preview = KixouWidgetSnapshot(
        profile: "ULTRA_ECO",
        nightMode: false,
        cpu: .init(totalUsagePct: 12, packageTempC: 54),
        gpu: .init(coreTempC: 38, utilizationPct: 4),
        power: .init(totalWallWatts: 61),
        network: .init(activeClientsCount: 1)
    )
}

// MARK: - View

struct KixouWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: KixouWidgetEntry

    private var snapshot: KixouWidgetSnapshot? { entry.snapshot }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header

            if snapshot == nil {
                Spacer(minLength: 0)
                Text(entry.paired
                     ? T("PC injoignable.\nVérifie le Wi-Fi et l'IP.")
                     : T("Ouvre Control Center et appaire l'app, puis ajoute le jeton ici."))
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                Spacer(minLength: 0)
            } else {
                metric("CPU", value: percent(snapshot?.cpu?.totalUsagePct), tint: KixouWidgetTint.cyan)
                if family == .systemMedium {
                    metric("GPU", value: percent(snapshot?.gpu?.utilizationPct), tint: KixouWidgetTint.violet)
                    metric("Temp.", value: temperature(snapshot?.cpu?.packageTempC ?? snapshot?.gpu?.coreTempC), tint: KixouWidgetTint.orange)
                    metric("Conso", value: watts(snapshot?.power?.totalWallWatts), tint: KixouWidgetTint.green)
                } else {
                    metric("Temp.", value: temperature(snapshot?.cpu?.packageTempC), tint: KixouWidgetTint.orange)
                }
                Spacer(minLength: 0)
                footer
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var header: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(snapshot == nil ? KixouWidgetTint.red : KixouWidgetTint.green)
                .frame(width: 6, height: 6)
            Text("CONTROL CENTER")
                .font(.system(size: 9, weight: .heavy, design: .rounded))
                .foregroundStyle(.primary)
            Spacer(minLength: 0)
            if let profile = snapshot?.profile {
                Text(profile.replacingOccurrences(of: "_", with: " "))
                    .font(.system(size: 7.5, weight: .bold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private func metric(_ label: String, value: String, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(label.uppercased())
                .font(.system(size: 8, weight: .bold, design: .rounded))
                .foregroundStyle(.secondary)
                .frame(width: 34, alignment: .leading)
            Text(value)
                .font(.system(size: 15, weight: .heavy, design: .rounded))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    private var footer: some View {
        HStack(spacing: 4) {
            if snapshot?.nightMode == true {
                Image(systemName: "moon.fill")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(KixouWidgetTint.violet)
            }
            if let clients = snapshot?.network?.activeClientsCount {
                Text("\(clients) client\(clients > 1 ? "s" : "")")
                    .font(.system(size: 8, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Text(entry.date, style: .time)
                .font(.system(size: 8, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
        }
    }

    private func percent(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: "%.0f %%", value)
    }

    private func temperature(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: "%.0f °C", value)
    }

    private func watts(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: "%.0f W", value)
    }
}

enum KixouWidgetTint {
    // Aurora palette: cyan is the amber action accent, kept under its old
    // name so every widget call site follows the app's new colours.
    static let cyan = Color(red: 1.00, green: 0.706, blue: 0.329)
    static let green = Color(red: 0.239, green: 0.863, blue: 0.592)
    static let orange = Color(red: 1.00, green: 0.541, blue: 0.298)
    static let violet = Color(red: 0.655, green: 0.545, blue: 0.980)
    static let red = Color(red: 1.00, green: 0.361, blue: 0.478)
}

// MARK: - Widget

struct KixouStatusWidget: Widget {
    let kind = "KixouStatusWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: KixouWidgetConfig.self, provider: KixouWidgetProvider()) { entry in
            KixouWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    LinearGradient(
                        colors: [Color(red: 0.102, green: 0.125, blue: 0.220),
                                 Color(red: 0.059, green: 0.075, blue: 0.141)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
        }
        .configurationDisplayName("Control Center")
        .description(LocalizedStringKey(T("CPU, températures, consommation et clients du PC.")))
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
