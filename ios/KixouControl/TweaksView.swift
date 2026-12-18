import SwiftUI

/// Hub Tweaks : catalogue réversible du PC, sauvegarde automatique, accès à la
/// résolution d'écran, aux services (daemons) et à l'entretien, dans le design
/// system Console.
struct TweaksView: View {
    @EnvironmentObject var api: KixouAPI

    @State private var didLoad = false
    @State private var query = ""
    @State private var section = "all"
    @State private var drafts: [String: String] = [:]
    @State private var showRestoreConfirm = false
    @State private var showExplorerConfirm = false

    private var snapshot: TweaksSnapshot? { api.tweaks }
    private var items: [TweakItem] { snapshot?.items ?? [] }
    private var sections: [TweakSection] { snapshot?.sectionList ?? [] }
    private var modifiedCount: Int { snapshot?.changed ?? 0 }
    private var backupCount: Int { snapshot?.saved ?? 0 }
    private var needsExplorer: Bool { snapshot?.needsExplorerRestart == true }
    private var isAvailable: Bool { snapshot?.isAvailable ?? true }

    private var orderedSections: [TweakSection] {
        if sections.isEmpty {
            return [TweakSection(id: "display", title: "Affichage"),
                    TweakSection(id: "taskbar", title: "Barre des tâches"),
                    TweakSection(id: "system", title: "Système")]
        }
        return sections
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                statusCard
                catalogCard
                toolsCard
            }
            .padding(.horizontal, KixouTheme.gutter)
            .padding(.top, KixouSpace.xs)
            .padding(.bottom, KixouSpace.xxl)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(KixouBackground())
        .navigationTitle("Tweaks")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await loadAll() }
        .task {
            if !didLoad {
                didLoad = true
                await loadAll()
            }
        }
        .confirmationDialog("Restaurer tous les tweaks ?",
                            isPresented: $showRestoreConfirm,
                            titleVisibility: .visible) {
            Button("Restaurer", role: .destructive) {
                Task { await api.restoreTweaks() }
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Toutes les valeurs d'origine enregistrées seront remises en place, y compris la résolution d'écran.")
        }
        .confirmationDialog("Relancer l'explorateur Windows ?",
                            isPresented: $showExplorerConfirm,
                            titleVisibility: .visible) {
            Button("Relancer", role: .destructive) {
                Task { await api.restartExplorer() }
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("La barre des tâches et le bureau se rechargent un instant. Les fenêtres ouvertes restent ouvertes.")
        }
    }

    private func loadAll() async {
        async let tweaks: Void = api.fetchTweaks()
        async let display: Void = api.fetchTweaksDisplay()
        async let services: Void = api.fetchTweakServices()
        async let cache: Void = api.fetchTweaksCache()
        async let crashes: Void = api.fetchTweaksCrashes()
        _ = await (tweaks, display, services, cache, crashes)
    }

    // MARK: - État et sauvegarde

    private var statusCard: some View {
        KixouCard(title: "État",
                  icon: "wrench.and.screwdriver",
                  badge: statusBadge,
                  badgeTone: statusTone) {
            HStack(alignment: .top, spacing: KixouSpace.l) {
                statBlock(label: "Modifiés",
                          value: "\(modifiedCount)",
                          detail: "sur \(items.count)",
                          tint: modifiedCount > 0 ? KixouTheme.accent : KixouTheme.text)
                Spacer(minLength: KixouSpace.s)
                statBlock(label: "Sauvegardés",
                          value: "\(backupCount)",
                          detail: "valeurs d'origine",
                          tint: KixouTheme.text,
                          alignTrailing: true)
            }

            Text(statusHint)
                .font(KixouType.note)
                .foregroundStyle(needsExplorer ? KixouTheme.accent : KixouTheme.muted)
                .fixedSize(horizontal: false, vertical: true)

            if let error = api.tweaksError {
                Text(error)
                    .font(KixouType.note)
                    .foregroundStyle(KixouTheme.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: KixouSpace.s) {
                ActionButton(title: "Restaurer tout",
                             icon: "arrow.uturn.backward",
                             tone: .red,
                             filled: false,
                             compact: true) {
                    showRestoreConfirm = true
                }
                .disabled(api.tweaksBusy || backupCount == 0 || !isAvailable)

                ActionButton(title: "Explorer",
                             icon: "arrow.clockwise",
                             tone: .cyan,
                             filled: false,
                             compact: true) {
                    showExplorerConfirm = true
                }
                .disabled(api.tweaksBusy || snapshot?.explorerRestartAvailable == false || !isAvailable)
            }
        }
    }

    private var statusBadge: String {
        if snapshot == nil { return "…" }
        return isAvailable ? "PRÊT" : "INDISPONIBLE"
    }

    private var statusTone: KixouTone {
        if snapshot == nil { return .neutral }
        return isAvailable ? .green : .red
    }

    private var statusHint: String {
        if !isAvailable {
            return "Le registre Windows n'est pas accessible depuis le serveur Kixou."
        }
        if needsExplorer {
            return "Des réglages de la barre des tâches attendent un redémarrage de l'explorateur Windows."
        }
        if modifiedCount == 0 {
            return "Sauvegarde automatique avant la première modification. Rien à restaurer pour l'instant."
        }
        return "Chaque valeur d'origine est conservée. « Restaurer tout » remet le PC comme avant."
    }

    private func statBlock(label: String, value: String, detail: String,
                           tint: Color, alignTrailing: Bool = false) -> some View {
        VStack(alignment: alignTrailing ? .trailing : .leading, spacing: 3) {
            Text(label.uppercased())
                .font(KixouType.micro)
                .tracking(1.1)
                .foregroundStyle(KixouTheme.muted)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(size: 32, weight: .semibold, design: .monospaced))
                    .foregroundStyle(tint)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text(detail)
                    .font(KixouType.note)
                    .foregroundStyle(KixouTheme.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
    }

    // MARK: - Catalogue

    private var catalogCard: some View {
        KixouCard(title: "Catalogue",
                  icon: "slider.horizontal.3",
                  badge: "\(filteredItems.count)",
                  badgeTone: .cyan) {
            searchField

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    sectionChip("Tout", id: "all")
                    ForEach(orderedSections) { item in
                        sectionChip(item.title, id: item.id)
                    }
                }
                .padding(.vertical, 1)
            }

            if !isAvailable {
                EmptyStateRow(text: "Tweaks indisponibles sur ce PC.")
            } else if filteredItems.isEmpty {
                EmptyStateRow(text: "Aucun réglage pour cette recherche.")
            } else {
                VStack(alignment: .leading, spacing: KixouSpace.m) {
                    ForEach(orderedSections) { item in
                        if !groupItems(for: item.id).isEmpty {
                            VStack(alignment: .leading, spacing: KixouSpace.s) {
                                SectionTitle(text: item.title)
                                ForEach(groupItems(for: item.id)) { tweak in
                                    VStack(alignment: .leading, spacing: 8) {
                                        tweakRow(tweak)
                                        if tweak.id != groupItems(for: item.id).last?.id {
                                            Hairline()
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(KixouTheme.muted)
            TextField("Rechercher un réglage…", text: $query)
                .font(.kixou(size: 13))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .foregroundStyle(KixouTheme.text)
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(KixouTheme.muted)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 13)
        .frame(minHeight: 42)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(KixouTheme.cardRaised.opacity(0.85)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(KixouTheme.stroke, lineWidth: 1))
    }

    private func sectionChip(_ title: String, id: String) -> some View {
        let active = section == id
        return Button {
            KixouHaptics.tap()
            section = id
        } label: {
            Text(title)
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .lineLimit(1)
                .padding(.horizontal, 13)
                .frame(minHeight: 34)
                .background {
                    if active {
                        Capsule().fill(KixouTheme.accentGradient)
                    } else {
                        Capsule().fill(KixouTheme.cardRaised.opacity(0.85))
                    }
                }
                .overlay(Capsule().strokeBorder(active ? Color.white.opacity(0.22) : KixouTheme.stroke, lineWidth: 1))
                .foregroundStyle(active ? KixouTheme.onAccent : KixouTheme.secondary)
                .shadow(color: active ? KixouTheme.accent.opacity(0.28) : Color.clear, radius: 6, y: 3)
        }
        .buttonStyle(KixouPressStyle())
        .accessibilityAddTraits(active ? .isSelected : AccessibilityTraits())
    }

    private var filteredItems: [TweakItem] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return items.filter { item in
            if section != "all" && item.section != section { return false }
            if needle.isEmpty { return true }
            return item.title.localizedCaseInsensitiveContains(needle)
                || item.detail.localizedCaseInsensitiveContains(needle)
        }
    }

    private func groupItems(for sectionId: String) -> [TweakItem] {
        filteredItems.filter { $0.section == sectionId }
    }

    // MARK: - Lignes de tweak

    @ViewBuilder
    private func tweakRow(_ item: TweakItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            switch item.kind {
            case "toggle":
                toggleRow(item)
            case "choice":
                choiceRow(item)
            case "text":
                textRow(item)
            default:
                tweakHeader(item)
            }
            if item.modified == true {
                revertButton(item)
            }
        }
        .padding(.vertical, 4)
    }

    private func tweakHeader(_ item: TweakItem) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(item.title)
                    .font(.system(size: 15))
                    .foregroundStyle(KixouTheme.text)
                    .fixedSize(horizontal: false, vertical: true)
                tweakBadges(item)
            }
            Text(item.detail)
                .font(.system(size: 12))
                .foregroundStyle(KixouTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func tweakBadges(_ item: TweakItem) -> some View {
        if item.modified == true {
            TechBadge(text: "MODIFIÉ", tone: .cyan)
        }
        if item.needsExplorer == true {
            TechBadge(text: "EXPLORATEUR", tone: .neutral)
        }
        if item.requiresAdmin == true {
            TechBadge(text: "ADMIN", tone: .orange)
        }
    }

    private func toggleRow(_ item: TweakItem) -> some View {
        Toggle(isOn: Binding(
            get: { item.value?.boolValue ?? false },
            set: { newValue in
                KixouHaptics.tap()
                Task { await api.applyTweak(id: item.id, value: .bool(newValue)) }
            }
        )) {
            tweakHeader(item)
        }
        .tint(KixouTheme.accent)
        .disabled(api.tweaksBusy || !isAvailable)
    }

    private func optionSelected(_ item: TweakItem, _ option: TweakOption) -> Bool {
        item.value?.textValue == option.id
    }

    private func choiceRow(_ item: TweakItem) -> some View {
        VStack(alignment: .leading, spacing: KixouSpace.s) {
            tweakHeader(item)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(item.options ?? []) { option in
                        Button {
                            guard !api.tweaksBusy else { return }
                            KixouHaptics.tap()
                            Task { await api.applyTweak(id: item.id, value: .text(option.id)) }
                        } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(option.label)
                                    .font(.system(size: 12, weight: .semibold))
                                if let detail = option.detail, !detail.isEmpty {
                                    Text(detail)
                                        .font(.system(size: 9))
                                        .opacity(0.8)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(optionSelected(item, option) ? KixouTheme.accent : KixouTheme.cardRaised,
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(optionSelected(item, option) ? Color.clear : KixouTheme.stroke, lineWidth: 1))
                            .foregroundStyle(optionSelected(item, option) ? KixouTheme.onAccent : KixouTheme.secondary)
                        }
                        .buttonStyle(KixouPressStyle())
                        .disabled(api.tweaksBusy || !isAvailable)
                        .accessibilityAddTraits(optionSelected(item, option) ? .isSelected : AccessibilityTraits())
                    }
                }
                .padding(.vertical, 1)
            }
        }
    }

    private func textBinding(for item: TweakItem) -> Binding<String> {
        Binding(
            get: { drafts[item.id] ?? item.value?.textValue ?? "" },
            set: { drafts[item.id] = $0 }
        )
    }

    private func textRow(_ item: TweakItem) -> some View {
        VStack(alignment: .leading, spacing: KixouSpace.s) {
            tweakHeader(item)
            HStack(spacing: KixouSpace.s) {
                TextField(item.placeholder ?? "Texte", text: textBinding(for: item))
                    .font(.kixou(size: 13))
                    .textInputAutocapitalization(.sentences)
                    .autocorrectionDisabled()
                    .foregroundStyle(KixouTheme.text)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(KixouTheme.cardRaised))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(KixouTheme.stroke, lineWidth: 1))
                    .disabled(api.tweaksBusy || !isAvailable)
                MiniButton(title: "Enregistrer", icon: "checkmark", tone: .cyan) {
                    let text = drafts[item.id] ?? item.value?.textValue ?? ""
                    KixouHaptics.tap()
                    Task {
                        await api.applyTweak(id: item.id, value: .text(text))
                        drafts[item.id] = nil
                    }
                }
                .disabled(api.tweaksBusy || !isAvailable)
            }
        }
    }

    private func revertButton(_ item: TweakItem) -> some View {
        Button {
            KixouHaptics.tap()
            Task { await api.revertTweak(id: item.id) }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 10, weight: .medium))
                Text("Restaurer l'original")
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(KixouTheme.muted)
            .frame(minHeight: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(KixouPressStyle())
        .disabled(api.tweaksBusy || !isAvailable)
    }

    // MARK: - Outils

    private var toolsCard: some View {
        KixouCard(title: "Outils", icon: "square.stack.3d.up") {
            VStack(spacing: 0) {
                NavigationLink {
                    TweaksDisplayView()
                } label: {
                    KixouLinkRow(title: "Résolution d'écran",
                                 subtitle: displaySubtitle,
                                 icon: "rectangle.inset.filled",
                                 badge: api.tweaksDisplay?.isModified == true ? "MODIFIÉ" : nil,
                                 tone: .cyan)
                }
                .buttonStyle(KixouPressStyle())

                Hairline()

                NavigationLink {
                    TweaksServicesView()
                } label: {
                    KixouLinkRow(title: "Services (daemons)",
                                 subtitle: "34 services : arrêt ou démarrage immédiat",
                                 icon: "gearshape.2",
                                 badge: servicesBadge,
                                 tone: .green)
                }
                .buttonStyle(KixouPressStyle())

                Hairline()

                NavigationLink {
                    TweaksMaintenanceView()
                } label: {
                    KixouLinkRow(title: "Entretien & plantages",
                                 subtitle: cacheSubtitle,
                                 icon: "sparkles",
                                 badge: crashesBadge,
                                 tone: .orange)
                }
                .buttonStyle(KixouPressStyle())
            }
        }
    }

    private var displaySubtitle: String {
        guard let current = api.tweaksDisplay?.current else {
            return "Changer la résolution de l'écran du PC"
        }
        return "\(current.width) × \(current.height) · \(current.refresh ?? 0) Hz"
    }

    private var servicesBadge: String? {
        let services = api.tweaksServices
        guard !services.isEmpty else { return nil }
        let running = services.filter { $0.isRunning }.count
        return "\(running) / \(services.count)"
    }

    private var cacheSubtitle: String {
        guard let cache = api.tweaksCache else {
            return "Caches temporaires, rapports WER et plantages"
        }
        return "\(Fmt.bytes(cache.totalBytes)) de caches · \(api.tweaksCrashes.count) plantage(s)"
    }

    private var crashesBadge: String? {
        let count = api.tweaksCrashes.count
        return count > 0 ? "\(count)" : nil
    }
}
