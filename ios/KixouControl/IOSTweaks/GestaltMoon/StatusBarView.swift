// SPDX-License-Identifier: GPL-3.0-only
//
//  StatusBarView.swift
//  Barre d'état GestaltMoon, écran natif Kixou Aurora : aperçu, préréglages,
//  opérateur (double SIM), horloge/batterie, barres, icônes masquées (iOS 27+),
//  restauration, réinitialisation et diagnostic. Les textes viennent de
//  GestaltMoonStrings via GMText.
//

import SwiftUI

struct StatusBarView: View {
    @StateObject private var model = StatusBarModel()
    @State private var showRespring = false

    var body: some View {
        List {
            introSection
            previewSection

            StatusPresetsSection(model: model)
            carrierSection
            clockBatterySection
            signalSection
            if model.usesArchive { hideIconsSection }

            restoreSection
            diagnosticsSection
        }
        .navigationTitle(GMText("Status Bar"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(GMText("Apply")) {
                    KixouHaptics.tap()
                    Task { await model.apply() }
                }
                .fontWeight(.semibold)
                .disabled(model.busy || !model.canApply)
            }
        }
        .fullScreenCover(isPresented: $showRespring) { NeoSpringView() }
        .alert(GMText("Status Bar"), isPresented: Binding(
            get: { model.alertMessage != nil },
            set: { if !$0 { model.alertMessage = nil } }
        )) {
            if model.offerRespring {
                Button(GMText("Refresh SpringBoard")) {
                    model.alertMessage = nil
                    showRespring = true
                }
                Button(GMText("Later"), role: .cancel) { model.alertMessage = nil }
            } else {
                Button(GMText("OK"), role: .cancel) { model.alertMessage = nil }
            }
        } message: {
            Text(model.alertMessage ?? "")
        }
    }

    // MARK: - En-tête

    private var introSection: some View {
        Section {
            Text(model.usesArchive
                 ? T("iOS 27 lit StatusBarOverrides.archive (archive binaire à la place de l'ancienne structure) : les réglages ci-dessus y sont encodés. Redémarrez sans respring après une restauration.")
                 : GMText("Writes /var/mobile/Library/SpringBoard/statusBarOverrides, which SpringBoard reads directly. Refresh SpringBoard after applying. The original is backed up before the first change."))
                .font(.footnote)
                .foregroundStyle(KixouTheme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if model.busy {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(model.busyTitle)
                        .font(.subheadline)
                        .foregroundStyle(KixouTheme.secondary)
                }
            }
        }
    }

    private var previewSection: some View {
        Section {
            StatusBarPreview(config: model.config)
                .frame(maxWidth: .infinity)
        } header: {
            Text(GMText("Preview"))
        }
    }

    // MARK: - Opérateur

    private var carrierSection: some View {
        Section {
            Toggle(isOn: $model.config.carrierOn) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(GMText("Carrier name"))
                    Text(GMText("Carrier text"))
                        .font(.caption)
                        .foregroundStyle(KixouTheme.secondary)
                }
            }
            if model.config.carrierOn {
                TextField(GMText("Carrier text"), text: $model.config.carrier)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            Toggle(isOn: $model.config.secondaryCarrierOn) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(GMText("Second SIM name"))
                    Text(GMText("Carrier text"))
                        .font(.caption)
                        .foregroundStyle(KixouTheme.secondary)
                }
            }
            if model.config.secondaryCarrierOn {
                TextField(GMText("Carrier text"), text: $model.config.secondaryCarrier)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            if model.usesArchive {
                Picker(GMText("Network type"), selection: $model.config.cellularType) {
                    ForEach(Self.networkTypes, id: \.tag) { option in
                        Text(option.title).tag(option.tag)
                    }
                }
            }
        } header: {
            Text(GMText("Carrier"))
        } footer: {
            Text(GMText("Override the cellular name shown in the status bar. The second SIM only appears on a dual-SIM device."))
        }
        .disabled(model.busy)
    }

    private static let networkTypes: [(title: String, tag: Int)] = [
        (title: "5G", tag: 10), (title: "5GA", tag: 15), (title: "5G+", tag: 11),
        (title: "5G UW", tag: 12), (title: "5G UC", tag: 13), (title: "5GE", tag: 7),
        (title: "4G", tag: 5), (title: "LTE", tag: 6), (title: "LTE-A", tag: 8),
        (title: "LTE+", tag: 9), (title: "3G", tag: 4), (title: "EDGE", tag: 3),
        (title: "GPRS", tag: 2), (title: "1x", tag: 1),
        (title: GMText("Satellite"), tag: 14), (title: GMText("None"), tag: 0),
    ]

    // MARK: - Horloge et batterie

    private var clockBatterySection: some View {
        Section {
            Toggle(GMText("Clock text"), isOn: $model.config.timeOn)
            if model.config.timeOn {
                TextField(GMText("Clock text"), text: $model.config.time)
                    .autocorrectionDisabled()
            }
            Toggle(GMText("Battery percentage"), isOn: $model.config.batteryOn)
            if model.config.batteryOn {
                Stepper(value: $model.config.battery, in: 0...100) {
                    KITInfoRow(label: GMText("Shown value"), value: "\(model.config.battery)%")
                }
            }
        } header: {
            Text(T("Horloge et batterie"))
        }
        .disabled(model.busy)
    }

    // MARK: - Puissance du signal

    private var signalSection: some View {
        Section {
            Toggle(GMText("Cellular bars"), isOn: $model.config.gsmOn)
            if model.config.gsmOn {
                Stepper(value: $model.config.gsmBars, in: 0...4) {
                    KITInfoRow(label: GMText("Bars"), value: "\(model.config.gsmBars)")
                }
            }
            Toggle(GMText("Second SIM bars"), isOn: $model.config.secondaryGsmOn)
            if model.config.secondaryGsmOn {
                Stepper(value: $model.config.secondaryGsmBars, in: 0...4) {
                    KITInfoRow(label: GMText("Bars"), value: "\(model.config.secondaryGsmBars)")
                }
            }
            Toggle(GMText("Wi-Fi bars"), isOn: $model.config.wifiOn)
            if model.config.wifiOn {
                Stepper(value: $model.config.wifiBars, in: 0...3) {
                    KITInfoRow(label: GMText("Bars"), value: "\(model.config.wifiBars)")
                }
            }
        } header: {
            Text(T("Puissance du signal"))
        }
        .disabled(model.busy)
    }

    private var hideIconsSection: some View {
        Section {
            Toggle(GMText("Hide VPN"), isOn: $model.config.hideVPN)
            Toggle(GMText("Hide Location"), isOn: $model.config.hideLocation)
            Toggle(GMText("Hide Rotation Lock"), isOn: $model.config.hideRotationLock)
            Toggle(GMText("Hide Alarm"), isOn: $model.config.hideAlarm)
            Toggle(GMText("Hide Silent Bell"), isOn: $model.config.hideRingerSilence)
            Toggle(GMText("Hide Focus"), isOn: $model.config.hideQuietMode)
            Toggle(GMText("Hide Bluetooth"), isOn: $model.config.hideBluetooth)
        } header: {
            Text(GMText("Hide Icons"))
        }
        .disabled(model.busy)
    }

    // MARK: - Restauration

    private var restoreSection: some View {
        Section {
            Button {
                KixouHaptics.tap()
                Task { await model.restoreOriginal() }
            } label: {
                Label(GMText("Restore original status bar"), systemImage: "arrow.uturn.backward")
            }
            .disabled(model.busy)
            Button(role: .destructive) {
                Task { await model.resetArchive() }
            } label: {
                Label(GMText("Reset status bar"), systemImage: "trash")
            }
            .disabled(model.busy)
        } footer: {
            Text(GMText("Reset fully deletes the status bar override file so iOS falls back to the real status bar."))
        }
    }

    // MARK: - Diagnostic

    private var diagnosticsSection: some View {
        Section {
            Button {
                Task { await model.runDiagnostics() }
            } label: {
                Label(GMText("Run diagnostics"), systemImage: "stethoscope")
            }
            .disabled(model.busy)
            if !model.diagnostics.isEmpty {
                Text(verbatim: model.diagnostics)
                    .font(.caption.monospaced())
                    .foregroundStyle(KixouTheme.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !model.log.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(model.log.enumerated()), id: \.offset) { _, line in
                        Text(verbatim: line)
                            .font(.caption2.monospaced())
                            .foregroundStyle(KixouTheme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        } header: {
            Text(GMText("Diagnostics"))
        }
    }
}

// MARK: - Préréglages

/// Les préréglages modifient le même brouillon que les interrupteurs ;
/// l'application reste explicite (bouton Apply).
private struct StatusPresetsSection: View {
    @ObservedObject var model: StatusBarModel
    @State private var naming = false
    @State private var name = ""
    @State private var failure: String?

    private var active: [(String, WritableKeyPath<StatusBarConfig, Bool>)] {
        StatusBarConfig.items.filter { model.config[keyPath: $0.1] }
    }

    var body: some View {
        Section {
            Menu {
                ForEach(model.presets) { preset in
                    Button(preset.name) { model.config = preset.config }
                }
                Button(GMText("Save current preset")) {
                    name = ""
                    naming = true
                }
                if !model.presets.isEmpty {
                    Menu(GMText("Delete")) {
                        ForEach(model.presets) { preset in
                            Button(preset.name, role: .destructive) {
                                save(model.presets.filter { $0.id != preset.id })
                            }
                        }
                    }
                }
            } label: {
                Label(GMText("Status bar presets"), systemImage: "square.stack")
            }
            .disabled(model.presetError != nil)
            if let error = model.presetError ?? failure {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.red)
            }
            if !active.isEmpty {
                Menu {
                    ForEach(active, id: \.0) { key, flag in
                        Button(GMText(key)) { model.config[keyPath: flag] = false }
                    }
                } label: {
                    Label(GMText("Reset one item"), systemImage: "arrow.uturn.backward")
                }
            }
        } footer: {
            Text(GMText("Select a preset or reset an item, then tap Apply."))
        }
        .disabled(model.busy)
        .alert(GMText("Save current preset"), isPresented: $naming) {
            TextField(GMText("Preset name"), text: $name)
            Button(GMText("Save")) {
                let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
                save(model.presets + [StatusPreset(name: title, config: model.config)])
            }
            .disabled(invalidName)
            Button(GMText("Cancel"), role: .cancel) {}
        } message: {
            Text(GMText("Use a unique name of up to 48 characters."))
        }
    }

    private var invalidName: Bool {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty || title.count > 48 || model.presets.contains { $0.id == title.lowercased() }
    }

    private func save(_ presets: [StatusPreset]) {
        do {
            try model.replacePresets(presets)
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }
}

// MARK: - Aperçu

private struct StatusBarPreview: View {
    let config: StatusBarConfig

    var body: some View {
        HStack(spacing: 8) {
            Text(config.timeOn && !config.time.isEmpty ? config.time : "9:41")
                .fontWeight(.semibold)
                .monospacedDigit()
                .lineLimit(1)
            Spacer(minLength: 4)
            if config.carrierOn || config.secondaryCarrierOn {
                VStack(alignment: .trailing, spacing: 2) {
                    if config.carrierOn && !config.carrier.isEmpty {
                        Text(config.carrier).lineLimit(1)
                    }
                    if config.secondaryCarrierOn && !config.secondaryCarrier.isEmpty {
                        Text(config.secondaryCarrier).lineLimit(1)
                    }
                }
                .layoutPriority(-1)
            }
            signalBars(config.gsmOn ? config.gsmBars : 4, label: GMText("Cellular bars"))
            if config.secondaryGsmOn {
                signalBars(config.secondaryGsmBars, label: GMText("Second SIM bars"))
            }
            let wifiCount = config.wifiOn ? config.wifiBars : 3
            Image(systemName: wifiCount == 0 ? "wifi.slash" : "wifi",
                  variableValue: Double(wifiCount) / 3)
                .accessibilityLabel(Text(GMText("Wi-Fi bars")))
                .accessibilityValue(Text("\(wifiCount)"))
                .opacity(wifiCount == 0 ? 0.45 : 1)
            if config.batteryOn {
                Text(Double(config.battery) / 100, format: .percent)
                    .monospacedDigit()
            }
            Image(systemName: batterySymbol)
                .accessibilityLabel(Text(GMText("Battery percentage")))
        }
        .font(.subheadline)
        .padding(16)
        .frame(minHeight: 58)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func signalBars(_ filled: Int, label: String) -> some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<4, id: \.self) { index in
                Capsule()
                    .fill(Color.primary.opacity(index < filled ? 1 : 0.22))
                    .frame(width: 3, height: CGFloat(4 + index * 3))
            }
        }
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text("\(filled)"))
    }

    private var batterySymbol: String {
        guard config.batteryOn else { return "battery.100percent" }
        let level = min(100, max(0, ((config.battery + 12) / 25) * 25))
        return "battery.\(level)percent"
    }
}
