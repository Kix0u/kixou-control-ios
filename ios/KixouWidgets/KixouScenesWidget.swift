import AppIntents
import SwiftUI
import WidgetKit

// MARK: - Intent

struct KixouSceneIntent: AppIntent {
    static var title: LocalizedStringResource { LocalizedStringResource(stringLiteral: T("Appliquer une scène")) }
    static var description = IntentDescription(LocalizedStringResource(stringLiteral: T("Applique une scène Kixou en un geste.")))
    static var openAppWhenRun = false

    @Parameter(title: LocalizedStringResource(stringLiteral: T("Scène")))
    var sceneID: String

    init() {}

    init(sceneID: String) {
        self.sceneID = sceneID
    }

    func perform() async throws -> some IntentResult {
        try await KixouControlClient.post("/api/scenes/\(sceneID)/apply")
        return .result()
    }
}

// MARK: - Timeline

struct KixouScenesEntry: TimelineEntry {
    let date: Date
    let scenes: [KixouWidgetScene]
    let paired: Bool
}

struct KixouScenesProvider: TimelineProvider {
    func placeholder(in context: Context) -> KixouScenesEntry {
        KixouScenesEntry(date: Date(), scenes: Self.preview, paired: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (KixouScenesEntry) -> Void) {
        if context.isPreview {
            completion(placeholder(in: context))
            return
        }
        Task { completion(await entry()) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<KixouScenesEntry>) -> Void) {
        Task {
            let entry = await entry()
            let refresh = entry.paired ? 600.0 : 120.0
            completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(refresh))))
        }
    }

    private func entry() async -> KixouScenesEntry {
        do {
            let scenes = try await KixouWidgetClient.fetchScenes(
                host: KixouShared.host,
                port: KixouShared.port,
                token: KixouShared.token,
                useHTTPS: KixouShared.useHTTPS
            )
            return KixouScenesEntry(date: Date(), scenes: scenes, paired: true)
        } catch {
            return KixouScenesEntry(date: Date(), scenes: [], paired: !KixouShared.token.isEmpty)
        }
    }

    static var preview: [KixouWidgetScene] { [
        KixouWidgetScene(id: "gaming", name: "Gaming", icon: "gamecontroller.fill", color: "orange", builtin: true),
        KixouWidgetScene(id: "focus", name: "Focus", icon: "brain.head.profile", color: "cyan", builtin: true),
        KixouWidgetScene(id: "night", name: T("Nuit"), icon: "moon.stars.fill", color: "purple", builtin: true),
        KixouWidgetScene(id: "eco-max", name: T("Éco max"), icon: "leaf.fill", color: "green", builtin: true)
    ] }
}

// MARK: - View

struct KixouScenesWidgetView: View {
    let entry: KixouScenesEntry

    private var visible: [KixouWidgetScene] { Array(entry.scenes.prefix(4)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Circle()
                    .fill(entry.paired ? KixouWidgetTint.green : KixouWidgetTint.red)
                    .frame(width: 6, height: 6)
                Text(T("SCÈNES"))
                    .font(.system(size: 9, weight: .heavy, design: .rounded))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
            }

            if entry.scenes.isEmpty {
                Spacer(minLength: 0)
                Text(entry.paired
                     ? T("Aucune scène. Crée-en dans l'app.")
                     : T("Ouvre l'app et appaire le PC."))
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                Spacer(minLength: 0)
            } else {
                ForEach(visible) { scene in
                    Button(intent: KixouSceneIntent(sceneID: scene.id)) {
                        HStack(spacing: 6) {
                            Image(systemName: scene.symbol)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(tint(scene.color))
                                .frame(width: 14)
                            Text(scene.name)
                                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 3)
                        .padding(.horizontal, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(Color.white.opacity(0.06))
                        )
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func tint(_ key: String?) -> Color {
        switch (key ?? "cyan").lowercased() {
        case "green": return KixouWidgetTint.green
        case "orange": return KixouWidgetTint.orange
        case "purple": return KixouWidgetTint.violet
        case "red": return KixouWidgetTint.red
        default: return KixouWidgetTint.cyan
        }
    }
}

struct KixouScenesWidget: Widget {
    let kind = "KixouScenesWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: KixouScenesProvider()) { entry in
            KixouScenesWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    LinearGradient(
                        colors: [Color(red: 0.102, green: 0.125, blue: 0.220),
                                 Color(red: 0.059, green: 0.075, blue: 0.141)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
        }
        .configurationDisplayName(LocalizedStringKey(T("Scènes Kixou")))
        .description(LocalizedStringKey(T("Applique une scène du PC en un geste.")))
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
