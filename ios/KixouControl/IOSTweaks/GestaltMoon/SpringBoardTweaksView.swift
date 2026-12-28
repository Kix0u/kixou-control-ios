// SPDX-License-Identifier: GPL-3.0-only
// GestaltMoon — écrans des préférences cachées (eliyaabouei-cloud, GNU GPL v3),
// adaptés à la DA Aurora et au hub Tweaks de KixouControl.

import SwiftUI

/// Un outil GestaltMoon de préférences cachées : domaine(s) et groupes lus
/// dans SBCatalog (SpringBoard, profils de diagnostic, mises à jour).
enum HiddenPrefsTool: String, CaseIterable, Identifiable {
    case system, camera, experimental, liquidGlass, softwareUpdates

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return GMText("System Tweaks")
        case .camera: return GMText("Camera")
        case .experimental: return GMText("Experimental")
        case .liquidGlass: return GMText("Liquid Glass")
        case .softwareUpdates: return GMText("Software Updates")
        }
    }

    var icon: String {
        switch self {
        case .system: return "switch.2"
        case .camera: return "camera.aperture"
        case .experimental: return "flask"
        case .liquidGlass: return "circle.hexagongrid.fill"
        case .softwareUpdates: return "arrow.triangle.2.circlepath.circle"
        }
    }

    var tone: KixouTone {
        switch self {
        case .system: return .purple
        case .camera: return .cyan
        case .experimental: return .orange
        case .liquidGlass: return .green
        case .softwareUpdates: return .yellow
        }
    }

    var detail: String {
        switch self {
        case .system: return T("Préférences cachées de SpringBoard et des domaines globaux (verrouillage, alimentation, barre d'état, Safari, accessibilité…).")
        case .camera: return T("Options cachées de l'app Appareil photo : histogramme, indicateurs, formats vidéo.")
        case .experimental: return T("Clés de profils de diagnostic Apple et options expérimentales iOS 27.3.")
        case .liquidGlass: return T("Interrupteurs Liquid Glass du système : dock, reflets, horloge, boutons et écran verrouillé.")
        case .softwareUpdates: return T("Clés de com.apple.softwareupdateservicesd : mises à jour automatiques, délais, MDM.")
        }
    }

    var domains: Set<PlistDomain> {
        switch self {
        case .system:
            return [.globalPreferences, .sharingd, .coreAnimation, .safari, .pasteboard,
                    .accessibility, .coreMotion, .appStore, .backboardd, .wifiUI,
                    .tapToRadar, .wifiApp, .chronod]
        case .camera:
            return [.camera]
        case .experimental:
            return [.globalPreferences, .mobileBluetoothDebug, .coreCaptureBT, .apsd,
                    .persistentConnection, .assistantLogging, .voiceTrigger,
                    .voiceServicesLogging, .commcenter, .ccPerformanceTrace,
                    .coreAudioCAReporting, .tailspin, .powerlogd, .locationd, .gpsd, .homed]
        case .liquidGlass:
            return [.globalPreferences]
        case .softwareUpdates:
            return [.softwareUpdateServices]
        }
    }

    /// nil = pas de filtre (tous les groupes des domaines).
    var onlyGroups: Set<String>? {
        switch self {
        case .system: return nil
        case .camera: return ["Camera"]
        case .experimental: return SBProfileCatalog.experimentalGroups
        case .liquidGlass: return ["Liquid Glass"]
        case .softwareUpdates: return Set(SUCatalog.groups)
        }
    }

    var hiddenGroups: Set<String> {
        switch self {
        case .system: return SBProfileCatalog.experimentalGroups.union(["Liquid Glass"])
        default: return []
        }
    }
}

// MARK: - Hub

/// Liste des outils de préférences cachées GestaltMoon.
struct HiddenPrefsHomeView: View {
    var body: some View {
        List {
            Section {
                ForEach(HiddenPrefsTool.allCases) { tool in
                    NavigationLink(value: TweakRoute.hiddenTool(tool.rawValue)) {
                        KixouLinkRow(title: tool.title, subtitle: tool.detail, icon: tool.icon, tone: tool.tone)
                    }
                }
            } header: {
                Text(T("Préférences cachées"))
            } footer: {
                Text(T("Les réglages sont écrits directement dans les plists de préférences via worse_query. Les valeurs d'origine sont sauvegardées avant la première écriture."))
            }
        }
        .navigationTitle(T("Préférences cachées"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Écran d'un outil

/// Un groupe de préférences cachées : interrupteurs, curseurs, champs texte
/// et tri-état, avec Appliquer / Restaurer / Diagnostics.
struct SpringBoardTweaksView: View {
    let tool: HiddenPrefsTool
    @StateObject private var model = SpringBoardModel()
    @AppStorage(PlistStore.reassertDefaultsKey) private var reassertWrites = false
    @State private var showRespring = false
    @State private var showDiagnostics = false

    private var domains: Set<PlistDomain> { tool.domains }

    private var filteredTweaks: [SBTweak] {
        SBCatalog.availableTweaks(for: domains).filter { tweak in
            if let only = tool.onlyGroups, !only.contains(tweak.group) { return false }
            if tool.hiddenGroups.contains(tweak.group) { return false }
            return true
        }
    }

    private var groups: [String] {
        let active = Set(filteredTweaks.map(\.group))
        return SBCatalog.availableGroups(for: domains).filter { active.contains($0) }
    }

    private func tweaks(in group: String) -> [SBTweak] {
        filteredTweaks.filter { $0.group == group }
    }

    private var isDirty: Bool { model.isDirty(for: domains) }
    private var hasBackup: Bool { model.hasBackup(for: domains) }

    var body: some View {
        List {
            Section {
                Text(tool.detail)
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    KixouStatusDot(active: KITRuntime.isSupported())
                    Text(KITRuntime.isSupported()
                         ? T("Accès worse_query disponible.")
                         : T("worse_query est corrigé sur cette version d'iOS : les modifications système ne fonctionneront pas."))
                        .font(.footnote)
                        .foregroundStyle(KixouTheme.secondary)
                }
                if model.busy {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(T("Traitement…"))
                            .font(.subheadline)
                            .foregroundStyle(KixouTheme.secondary)
                    }
                }
                if model.suggestRespring {
                    Button {
                        model.suggestRespring = false
                        showRespring = true
                    } label: {
                        Label(GMText("Refresh SpringBoard"), systemImage: "arrow.clockwise")
                    }
                }
                if !KITRuntime.isSupported() {
                    KITNotice(text: T("Les écritures échoueront probablement sur cette version d'iOS."), tone: .red)
                }
            }

            if groups.isEmpty {
                Section {
                    EmptyStateRow(text: T("Aucun réglage disponible sur cette version d'iOS."))
                }
            } else {
                ForEach(groups, id: \.self) { group in
                    Section(GMText(group)) {
                        ForEach(tweaks(in: group)) { tweak in
                            SpringBoardTweakRow(tweak: tweak, model: model)
                        }
                    }
                }
            }

            Section {
                Toggle(isOn: $reassertWrites) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(GMText("Re-assert tweak changes"))
                            .font(.body)
                            .foregroundStyle(KixouTheme.text)
                        Text(T("Réécrit les clés plusieurs fois pour battre cfprefsd et prévient si le système remet les anciennes valeurs. Plus lent : à activer seulement si les changements ne tiennent pas."))
                            .font(.caption)
                            .foregroundStyle(KixouTheme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(KixouTheme.accent)
            } header: {
                Text(GMText("System Tweaks"))
            }

            Section {
                Button {
                    KixouHaptics.tap()
                    Task { await model.apply(domains: domains) }
                } label: {
                    Label(model.busy ? T("Application…") : GMText("Apply"), systemImage: "checkmark.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(KixouTheme.green)
                .disabled(model.busy || !model.loaded || !isDirty || !KITRuntime.isSupported())
                Button {
                    Task { await model.restoreOriginal(domains: domains) }
                } label: {
                    Label(GMText("Restore"), systemImage: "arrow.uturn.backward")
                }
                .disabled(model.busy || !hasBackup || !KITRuntime.isSupported())
                Button {
                    Task { await model.load(force: true) }
                } label: {
                    Label(GMText("Reload"), systemImage: "arrow.clockwise")
                }
                .disabled(model.busy)
                Button {
                    Task {
                        await model.runDiagnostics()
                        showDiagnostics = true
                    }
                } label: {
                    Label(GMText("Diagnostics"), systemImage: "stethoscope")
                }
                .disabled(model.busy)
            } header: {
                HStack(spacing: 6) {
                    Text(GMText("Apply"))
                    Spacer(minLength: 4)
                    if isDirty {
                        TechBadge(text: T("MODIFIÉ"), tone: .orange)
                    } else if model.loaded {
                        TechBadge(text: T("À JOUR"), tone: .green)
                    }
                }
            } footer: {
                Text(T("%@ · Les clés .GlobalPreferences demandent un redémarrage complet ; les autres domaines s'appliquent après un respring.", String(describing: model.accessMethod)))
            }
        }
        .navigationTitle(tool.title)
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $showRespring) { NeoSpringView() }
        .kitAlert(T("Préférences cachées"), message: $model.alertMessage)
        .sheet(isPresented: $showDiagnostics) {
            NavigationStack {
                ScrollView {
                    Text(model.diagnostics.isEmpty ? T("Aucune donnée.") : model.diagnostics)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(KixouTheme.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                        .textSelection(.enabled)
                }
                .navigationTitle(GMText("Diagnostics"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("OK") { showDiagnostics = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .task { await model.load() }
    }
}

// MARK: - Ligne d'un tweak

/// Un interrupteur, un curseur, un champ texte ou un tri-état de SBCatalog.
private struct SpringBoardTweakRow: View {
    let tweak: SBTweak
    @ObservedObject var model: SpringBoardModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let spec = tweak.slider {
                Toggle(isOn: toggleBinding) { tweakLabel }
                    .tint(KixouTheme.accent)
                if model.state[tweak.key] == true {
                    HStack(spacing: 10) {
                        Slider(value: sliderBinding, in: spec.minValue...spec.maxValue, step: spec.step)
                            .tint(KixouTheme.accent)
                        Text(sliderText(spec))
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(KixouTheme.secondary)
                            .frame(minWidth: 54, alignment: .trailing)
                    }
                }
            } else if tweak.textField {
                tweakLabel
                TextField(GMText(tweak.placeholderKey ?? "Value"), text: textBinding)
                    .font(.subheadline.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(tweak.numericField ? .numbersAndPunctuation : .default)
            } else if tweak.explicitTriState {
                tweakLabel
                Picker("", selection: explicitBinding) {
                    Text(T("Non défini")).tag("unset")
                    Text(T("Activé")).tag("true")
                    Text(GMText("Off")).tag("false")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            } else {
                Toggle(isOn: toggleBinding) { tweakLabel }
                    .tint(KixouTheme.accent)
            }
        }
        .padding(.vertical, 2)
    }

    private var tweakLabel: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(GMText(tweak.titleKey))
                    .font(.body)
                    .foregroundStyle(KixouTheme.text)
                    .fixedSize(horizontal: false, vertical: true)
                if tweak.internalOnly {
                    TechBadge(text: T("INTERNE"), tone: .orange)
                }
            }
            Text(GMText(tweak.detailKey))
                .font(.caption)
                .foregroundStyle(KixouTheme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(tweak.effectiveKey)
                .font(.caption2.monospaced())
                .foregroundStyle(KixouTheme.muted)
                .lineLimit(1)
        }
    }

    private var toggleBinding: Binding<Bool> {
        Binding(get: { model.state[tweak.key] ?? false },
                set: { model.state[tweak.key] = $0 })
    }

    private var sliderBinding: Binding<Double> {
        Binding(get: { model.sliderValues[tweak.key] ?? tweak.slider?.defaultValue ?? 0 },
                set: { model.sliderValues[tweak.key] = $0 })
    }

    private var textBinding: Binding<String> {
        Binding(get: { model.textValues[tweak.key] ?? "" },
                set: { model.textValues[tweak.key] = $0 })
    }

    private var explicitBinding: Binding<String> {
        Binding(get: { model.explicitState[tweak.key] ?? "unset" },
                set: { model.explicitState[tweak.key] = $0 })
    }

    private func sliderText(_ spec: SBSliderSpec) -> String {
        let value = model.sliderValues[tweak.key] ?? spec.defaultValue
        let number = spec.isFloat ? String(format: "%.1f", value) : String(Int(value.rounded()))
        let unit = spec.unitKey.isEmpty ? "" : " " + GMText(spec.unitKey)
        return number + unit
    }
}
