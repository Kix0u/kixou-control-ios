import SwiftUI

// MARK: - Résolution d'écran

/// Change la résolution du PC parmi les modes réellement pris en charge, avec
/// retour à l'original.
struct TweaksDisplayView: View {
    @EnvironmentObject var api: KixouAPI

    @State private var didLoad = false
    @State private var widthText = ""
    @State private var heightText = ""
    @State private var pendingWidth = 0
    @State private var pendingHeight = 0
    @State private var pendingRefresh: Int?
    @State private var showApplyConfirm = false
    @State private var showRestoreConfirm = false

    private var status: TweakDisplayStatus? { api.tweaksDisplay }
    private var current: TweakDisplayMode? { status?.current }
    private var original: TweakDisplayMode? { status?.original }
    private var modes: [TweakDisplayMode] { status?.modeList ?? [] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                currentCard
                modesCard
                customCard
            }
            .padding(.horizontal, KixouTheme.gutter)
            .padding(.top, KixouSpace.xs)
            .padding(.bottom, KixouSpace.xxl)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(KixouBackground())
        .navigationTitle("Résolution d'écran")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await api.fetchTweaksDisplay() }
        .task {
            if !didLoad {
                didLoad = true
                await api.fetchTweaksDisplay()
                syncFields()
            }
        }
        .onChange(of: api.tweaksDisplay) { _, _ in syncFields() }
        .confirmationDialog("Changer la résolution de l'écran ?",
                            isPresented: $showApplyConfirm,
                            titleVisibility: .visible) {
            Button("Appliquer", role: .destructive) {
                let width = pendingWidth
                let height = pendingHeight
                let refresh = pendingRefresh
                Task { await api.applyTweaksDisplay(width: width, height: height, refresh: refresh) }
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("L'écran du PC passera en \(pendingWidth) × \(pendingHeight). En cas d'affichage illisible, reviens sur cet écran pour restaurer la résolution d'origine.")
        }
        .confirmationDialog("Restaurer la résolution d'origine ?",
                            isPresented: $showRestoreConfirm,
                            titleVisibility: .visible) {
            Button("Restaurer", role: .destructive) {
                Task { await api.restoreTweaksDisplay() }
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("L'écran reprend la résolution enregistrée avant le premier changement.")
        }
    }

    private func syncFields() {
        guard let current else { return }
        if widthText.isEmpty { widthText = String(current.width) }
        if heightText.isEmpty { heightText = String(current.height) }
    }

    private func modeText(_ mode: TweakDisplayMode?) -> String {
        guard let mode else { return "Aucune" }
        return "\(mode.width) × \(mode.height) · \(mode.refresh ?? 0) Hz"
    }

    private func isCurrent(_ mode: TweakDisplayMode) -> Bool {
        current?.width == mode.width && current?.height == mode.height
    }

    private var currentCard: some View {
        KixouCard(title: "Écran",
                  icon: "rectangle.inset.filled",
                  badge: status?.isAvailable == false ? "INDISPONIBLE" : (status?.isModified == true ? "MODIFIÉ" : "NORMAL"),
                  badgeTone: status?.isModified == true ? .cyan : .neutral) {
            MetricRow(label: "Résolution actuelle", value: modeText(current), tone: .cyan)
            MetricRow(label: "Résolution d'origine", value: modeText(original))
            Text("Un mode hors de la liste n'est pas proposé : seuls les modes publiés par l'écran sont appliqués. La résolution d'origine est conservée avant le premier changement.")
                .font(KixouType.note)
                .foregroundStyle(KixouTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if let error = api.tweaksError {
                Text(error)
                    .font(KixouType.note)
                    .foregroundStyle(KixouTheme.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ActionButton(title: "Restaurer la résolution d'origine",
                         icon: "arrow.uturn.backward",
                         tone: .red,
                         filled: false,
                         compact: true) {
                showRestoreConfirm = true
            }
            .disabled(api.tweaksBusy || original == nil || status?.isAvailable == false)
        }
    }

    private var modesCard: some View {
        KixouCard(title: "Modes pris en charge", icon: "display", badge: "\(modes.count)") {
            if modes.isEmpty {
                EmptyStateRow(text: "Aucun mode détecté sur cet écran.")
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
                    ForEach(modes) { mode in
                        Button {
                            KixouHaptics.tap()
                            widthText = String(mode.width)
                            heightText = String(mode.height)
                            pendingWidth = mode.width
                            pendingHeight = mode.height
                            pendingRefresh = mode.refresh
                            showApplyConfirm = true
                        } label: {
                            VStack(spacing: 2) {
                                Text(mode.label)
                                    .font(.system(size: 12, weight: .semibold))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                                Text(mode.detail)
                                    .font(.system(size: 9, design: .monospaced))
                                    .opacity(0.8)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(isCurrent(mode) ? KixouTheme.accent : KixouTheme.cardRaised,
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(isCurrent(mode) ? Color.clear : KixouTheme.stroke, lineWidth: 1))
                            .foregroundStyle(isCurrent(mode) ? Color(hex: 0x17120A) : KixouTheme.secondary)
                        }
                        .buttonStyle(KixouPressStyle())
                        .disabled(api.tweaksBusy || status?.isAvailable == false)
                        .accessibilityAddTraits(isCurrent(mode) ? .isSelected : AccessibilityTraits())
                    }
                }
            }
        }
    }

    private var customCard: some View {
        KixouCard(title: "Résolution personnalisée", icon: "slider.horizontal.3") {
            HStack(spacing: KixouSpace.m) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Largeur")
                        .font(KixouType.micro)
                        .tracking(1.0)
                        .foregroundStyle(KixouTheme.muted)
                    TextField("1920", text: $widthText)
                        .font(.system(size: 15, weight: .medium, design: .monospaced))
                        .keyboardType(.numberPad)
                        .foregroundStyle(KixouTheme.text)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(KixouTheme.cardRaised))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(KixouTheme.stroke, lineWidth: 1))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Hauteur")
                        .font(KixouType.micro)
                        .tracking(1.0)
                        .foregroundStyle(KixouTheme.muted)
                    TextField("1080", text: $heightText)
                        .font(.system(size: 15, weight: .medium, design: .monospaced))
                        .keyboardType(.numberPad)
                        .foregroundStyle(KixouTheme.text)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(KixouTheme.cardRaised))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(KixouTheme.stroke, lineWidth: 1))
                }
            }
            Text("La largeur et la hauteur doivent correspondre à un mode réellement pris en charge (640×480 minimum).")
                .font(KixouType.note)
                .foregroundStyle(KixouTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            ActionButton(title: "Appliquer la résolution", icon: "checkmark", tone: .cyan) {
                confirmCustom()
            }
            .disabled(api.tweaksBusy || status?.isAvailable == false)
        }
    }

    private func confirmCustom() {
        let cleanWidth = widthText.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanHeight = heightText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let width = Int(cleanWidth), let height = Int(cleanHeight),
              width >= 640, height >= 480, width <= 7680, height <= 4320 else {
            api.showToast("Résolution invalide (640×480 minimum)", tone: .warning)
            return
        }
        KixouHaptics.tap()
        pendingWidth = width
        pendingHeight = height
        pendingRefresh = nil
        showApplyConfirm = true
    }
}

// MARK: - Services (daemons)

/// Liste blanche de 34 services Windows, arrêt / démarrage immédiat.
struct TweaksServicesView: View {
    @EnvironmentObject var api: KixouAPI

    @State private var didLoad = false
    @State private var group = "Tout"

    private var services: [TweakServiceItem] { api.tweaksServices }
    private var runningCount: Int { services.filter { $0.isRunning }.count }

    private var groups: [String] {
        var seen = Set<String>()
        var list = ["Tout"]
        for service in services where seen.insert(service.groupName).inserted {
            list.append(service.groupName)
        }
        return list
    }

    private var filtered: [TweakServiceItem] {
        group == "Tout" ? services : services.filter { $0.groupName == group }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                summaryCard
                servicesCard
            }
            .padding(.horizontal, KixouTheme.gutter)
            .padding(.top, KixouSpace.xs)
            .padding(.bottom, KixouSpace.xxl)
        }
        .scrollIndicators(.hidden)
        .background(KixouBackground())
        .navigationTitle("Services")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await api.fetchTweakServices() }
        .task {
            if !didLoad {
                didLoad = true
                await api.fetchTweakServices()
            }
        }
    }

    private var summaryCard: some View {
        KixouCard(title: "Daemons Windows",
                  icon: "gearshape.2",
                  badge: "\(runningCount) / \(services.count) actifs",
                  badgeTone: runningCount > 0 ? .green : .neutral) {
            Text("Arrêt ou démarrage immédiat, sans changer le type de démarrage Windows. Un service protégé peut être refusé par Windows ; le service Kixou doit tourner en administrateur.")
                .font(KixouType.note)
                .foregroundStyle(KixouTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(groups, id: \.self) { name in
                        Button {
                            KixouHaptics.tap()
                            group = name
                        } label: {
                            Text(name)
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 32)
                                .background(group == name ? KixouTheme.accent : KixouTheme.cardRaised,
                                            in: Capsule())
                                .overlay(Capsule().strokeBorder(group == name ? Color.clear : KixouTheme.stroke, lineWidth: 1))
                                .foregroundStyle(group == name ? Color(hex: 0x17120A) : KixouTheme.secondary)
                        }
                        .buttonStyle(KixouPressStyle())
                        .accessibilityAddTraits(group == name ? .isSelected : AccessibilityTraits())
                    }
                }
                .padding(.vertical, 1)
            }
        }
    }

    private var servicesCard: some View {
        KixouCard(title: group == "Tout" ? "Tous les services" : group,
                  icon: "list.bullet",
                  badge: "\(filtered.count)") {
            if filtered.isEmpty {
                EmptyStateRow(text: "Aucun service dans ce groupe.")
            } else {
                VStack(spacing: 2) {
                    ForEach(filtered) { service in
                        ToggleRow(title: service.title,
                                  subtitle: "\(service.detail) · \(service.name)",
                                  badge: service.isRunning ? "ACTIF" : "ARRÊTÉ",
                                  badgeTone: service.isRunning ? .green : .neutral,
                                  isOn: Binding(
                                    get: { service.isRunning },
                                    set: { newValue in
                                        guard !api.tweaksBusy else { return }
                                        KixouHaptics.tap()
                                        Task {
                                            await api.controlTweakService(name: service.name,
                                                                          action: newValue ? "start" : "stop")
                                        }
                                    }
                                  ))
                    }
                }
            }
        }
    }
}

// MARK: - Entretien (caches, plantages)

/// Nettoyage des caches temporaires et rapports WER, liste des plantages récents.
struct TweaksMaintenanceView: View {
    @EnvironmentObject var api: KixouAPI

    @State private var didLoad = false
    @State private var showCleanConfirm = false

    private var cache: TweakCacheStatus? { api.tweaksCache }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                cacheCard
                crashesCard
            }
            .padding(.horizontal, KixouTheme.gutter)
            .padding(.top, KixouSpace.xs)
            .padding(.bottom, KixouSpace.xxl)
        }
        .scrollIndicators(.hidden)
        .background(KixouBackground())
        .navigationTitle("Entretien")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await loadAll() }
        .task {
            if !didLoad {
                didLoad = true
                await loadAll()
            }
        }
        .confirmationDialog("Nettoyer les caches du PC ?",
                            isPresented: $showCleanConfirm,
                            titleVisibility: .visible) {
            Button("Nettoyer", role: .destructive) {
                Task { await api.cleanTweaksCache() }
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Fichiers temporaires, vidages de plantage et rapports d'erreurs seront supprimés. Les fichiers utilisés ou refusés par Windows sont ignorés.")
        }
    }

    private func loadAll() async {
        async let cache: Void = api.fetchTweaksCache()
        async let crashes: Void = api.fetchTweaksCrashes()
        _ = await (cache, crashes)
    }

    private var cacheCard: some View {
        KixouCard(title: "Nettoyage des caches",
                  icon: "sparkles",
                  badge: Fmt.bytes(cache?.totalBytes),
                  badgeTone: .cyan) {
            if let targets = cache?.targetList, !targets.isEmpty {
                VStack(spacing: 0) {
                    ForEach(targets) { target in
                        VStack(spacing: 0) {
                            HStack(alignment: .center, spacing: KixouSpace.m) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(target.title)
                                        .font(.system(size: 14, weight: .medium))
                                        .foregroundStyle(KixouTheme.text)
                                    Text("\(target.detail)\(target.available == false ? " · inaccessible" : "")")
                                        .font(.system(size: 11))
                                        .foregroundStyle(KixouTheme.muted)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: KixouSpace.s)
                                Text(Fmt.bytes(target.bytes))
                                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                                    .foregroundStyle(KixouTheme.accent)
                                    .monospacedDigit()
                            }
                            .padding(.vertical, 8)
                            if target.id != targets.last?.id {
                                Hairline()
                            }
                        }
                    }
                }
            } else {
                EmptyStateRow(text: cache == nil ? "Analyse en cours…" : "Aucune cible de nettoyage.")
            }

            if let freed = cache?.freedBytes, freed > 0 {
                Text(cleanSummary(freed: freed))
                    .font(KixouType.note)
                    .foregroundStyle(KixouTheme.green)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: KixouSpace.s) {
                ActionButton(title: "Analyser", icon: "magnifyingglass", tone: .neutral,
                             filled: false, compact: true) {
                    Task { await api.fetchTweaksCache() }
                }
                .disabled(api.tweaksBusy)
                ActionButton(title: "Nettoyer", icon: "trash", tone: .cyan,
                             filled: true, compact: true) {
                    showCleanConfirm = true
                }
                .disabled(api.tweaksBusy || cache?.available == false)
            }
        }
    }

    private func cleanSummary(freed: Int) -> String {
        let deleted = cache?.deletedFiles ?? 0
        let skipped = cache?.skipped ?? 0
        let extra = skipped > 0 ? " · \(skipped) ignorés" : ""
        return "Dernier nettoyage : \(Fmt.bytes(freed)) libérés · \(deleted) fichiers\(extra)"
    }

    private var crashesCard: some View {
        KixouCard(title: "Plantages récents",
                  icon: "exclamationmark.triangle",
                  badge: "\(api.tweaksCrashes.count)",
                  badgeTone: api.tweaksCrashes.isEmpty ? .neutral : .orange) {
            if api.tweaksCrashes.isEmpty {
                EmptyStateRow(text: api.tweaksCrashesAvailable ? "Aucun plantage récent." : "Archives WER indisponibles.")
            } else {
                VStack(spacing: 0) {
                    ForEach(api.tweaksCrashes) { item in
                        VStack(spacing: 0) {
                            HStack(alignment: .top, spacing: KixouSpace.m) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.app ?? "Application inconnue")
                                        .font(.system(size: 14, weight: .medium))
                                        .foregroundStyle(KixouTheme.text)
                                        .lineLimit(2)
                                    Text(item.time ?? "")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(KixouTheme.muted)
                                }
                                Spacer(minLength: KixouSpace.s)
                                TechBadge(text: crashLabel(item.kind), tone: .orange)
                            }
                            .padding(.vertical, 8)
                            if item.id != api.tweaksCrashes.last?.id {
                                Hairline()
                            }
                        }
                    }
                }
            }
            Text("Archives WER de Windows (Archive + Queue). Le nettoyage des rapports d'erreurs les retire aussi.")
                .font(KixouType.note)
                .foregroundStyle(KixouTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func crashLabel(_ kind: String?) -> String {
        switch kind {
        case "AppCrash": return "CRASH"
        case "AppHang": return "BLOCAGE"
        case "Critical": return "CRITIQUE"
        case "BlueScreen": return "ÉCRAN BLEU"
        case "UnexpectedShutdown": return "ARRÊT"
        case "LiveKernelEvent": return "NOYAU"
        default: return (kind ?? "CRASH").uppercased()
        }
    }
}
