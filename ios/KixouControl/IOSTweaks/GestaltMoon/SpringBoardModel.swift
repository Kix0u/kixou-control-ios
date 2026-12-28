// SPDX-License-Identifier: GPL-3.0-only
// GestaltMoon — SpringBoardModel (eliyaabouei-cloud, GNU GPL v3).
// Lit, applique et restaure les interrupteurs de SBCatalog via PlistStore.
// Adapté à Kixou Tweaks iOS (journal TweakLogStore, libellés français).

import Foundation
import SwiftUI

@MainActor
final class SpringBoardModel: ObservableObject {
    /// État voulu par clé, initialisé depuis le disque.
    @Published var state: [String: Bool] = [:]
    /// Valeur de curseur voulue (unités du tweak) par clé.
    @Published var sliderValues: [String: Double] = [:]
    /// Valeurs tri-état explicites : "unset" / "true" / "false".
    @Published var explicitState: [String: String] = [:]
    /// Valeurs texte libres par clé.
    @Published var textValues: [String: String] = [:]
    @Published var busy = false
    @Published var alertMessage: String?
    @Published var loaded = false
    @Published var diagnostics = ""
    @Published var suggestRespring = false

    private var baseline: [String: Bool] = [:]
    private var baselineSliders: [String: Double] = [:]
    private var baselineExplicit: [String: String] = [:]
    private var baselineText: [String: String] = [:]

    var accessMethod: String { PlistStore.shared.accessMethod }

    func hasBackup(for domains: Set<PlistDomain>) -> Bool {
        domains.contains { PlistStore.shared.hasBackup($0) }
    }

    func isDirty(for domains: Set<PlistDomain>) -> Bool {
        SBCatalog.availableTweaks(for: domains).contains { tweak in
            if tweak.textField {
                return (textValues[tweak.key] ?? "") != (baselineText[tweak.key] ?? "")
            }
            if tweak.explicitTriState {
                return (explicitState[tweak.key] ?? "unset") != (baselineExplicit[tweak.key] ?? "unset")
            }
            if state[tweak.key] != baseline[tweak.key] { return true }
            if tweak.slider != nil, state[tweak.key] == true,
               sliderValues[tweak.key] != baselineSliders[tweak.key] { return true }
            return false
        }
    }

    func load(force: Bool = false) async {
        guard force || !loaded else { return }
        let store = PlistStore.shared
        let activeDomains = Array(Set(SBCatalog.availableTweaks.map(\.domain)))
        let (snapshot, sliders, texts, explicit): ([String: Bool], [String: Double], [String: String], [String: String]) = await Task.detached {
            var result: [String: Bool] = [:]
            var sliderResult: [String: Double] = [:]
            var textResult: [String: String] = [:]
            var explicitResult: [String: String] = [:]
            for domain in activeDomains {
                let dict = store.dictionary(for: domain)
                for tweak in SBCatalog.tweaks(for: domain) {
                    if tweak.textField {
                        if tweak.numericField, let n = dict[tweak.effectiveKey] as? NSNumber {
                            textResult[tweak.key] = n.stringValue
                        } else {
                            textResult[tweak.key] = dict[tweak.effectiveKey] as? String ?? ""
                        }
                        continue
                    }
                    if tweak.explicitTriState {
                        if let v = dict[tweak.effectiveKey] as? Bool { explicitResult[tweak.key] = v ? "true" : "false" }
                        else { explicitResult[tweak.key] = "unset" }
                        continue
                    }
                    if let spec = tweak.slider {
                        result[tweak.key] = dict[tweak.effectiveKey] != nil
                        if let raw = dict[tweak.effectiveKey] as? NSNumber {
                            sliderResult[tweak.key] = (raw.doubleValue / spec.secondsMultiplier)
                                .clamped(spec.minValue, spec.maxValue)
                        } else {
                            sliderResult[tweak.key] = spec.defaultValue
                        }
                    } else if tweak.onValue != nil {
                        result[tweak.key] = dict[tweak.effectiveKey] != nil
                    } else {
                        result[tweak.key] = (dict[tweak.effectiveKey] as? Bool) ?? false
                    }
                }
            }
            return (result, sliderResult, textResult, explicitResult)
        }.value
        state = snapshot
        baseline = snapshot
        explicitState = explicit
        baselineExplicit = explicit
        sliderValues = sliders
        baselineSliders = sliders
        textValues = texts
        baselineText = texts
        loaded = true
        TweakLogStore.shared.log(T("[gm-prefs] %@ interrupteurs lus dans les plists système", String(describing: snapshot.count)))
    }

    func apply(domains: Set<PlistDomain>) async {
        guard !busy else { return }
        busy = true
        alertMessage = nil
        let desired = state
        let base = baseline
        let desiredSliders = sliderValues
        let baseSliders = baselineSliders
        let desiredText = textValues
        let baseText = baselineText
        let desiredExplicit = explicitState
        let baseExplicit = baselineExplicit
        let store = PlistStore.shared
        let targetDomains = PlistDomain.allCases.filter { domains.contains($0) }
        let log: (String) -> Void = { TweakLogStore.shared.log("[gm-prefs] " + $0) }

        let result: Result<(reboot: Bool, globalOff: Bool, reverted: Bool), Error> = await Task.detached(priority: .userInitiated) {
            do {
                var touchedGlobal = false
                var globalOff = false
                var perDomain: [PlistDomain: [String: Any?]] = [:]
                func stage(_ value: Any?, forKey key: String, in domain: PlistDomain) {
                    perDomain[domain, default: [:]].updateValue(value, forKey: key)
                }
                for domain in targetDomains {
                    for tweak in SBCatalog.tweaks(for: domain) {
                        let targets = [domain] + tweak.mirrorDomains
                        if tweak.textField {
                            guard (desiredText[tweak.key] ?? "") != (baseText[tweak.key] ?? "") else { continue }
                            let v = (desiredText[tweak.key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                            let value: Any?
                            if v.isEmpty {
                                value = Optional<Any>.none
                            } else if tweak.numericField, let n = Int(v) {
                                value = NSNumber(value: n)
                            } else {
                                value = v
                            }
                            for d in targets { stage(value, forKey: tweak.effectiveKey, in: d) }
                            continue
                        }
                        if tweak.explicitTriState {
                            let want = desiredExplicit[tweak.key] ?? "unset"
                            guard want != (baseExplicit[tweak.key] ?? "unset") else { continue }
                            let value: Any?
                            switch want {
                            case "true": value = true
                            case "false": value = false
                            default: value = Optional<Any>.none
                            }
                            for d in targets { stage(value, forKey: tweak.effectiveKey, in: d) }
                            continue
                        }
                        let toggleChanged = desired[tweak.key] != base[tweak.key]
                        let sliderChanged = tweak.slider != nil && desired[tweak.key] == true
                            && desiredSliders[tweak.key] != baseSliders[tweak.key]
                        guard toggleChanged || sliderChanged else { continue }
                        if desired[tweak.key] == true {
                            let value: Any?
                            if let spec = tweak.slider {
                                let unit = (desiredSliders[tweak.key] ?? spec.defaultValue)
                                    .clamped(spec.minValue, spec.maxValue)
                                value = spec.isFloat
                                    ? (unit * spec.secondsMultiplier)
                                    : Int((unit * spec.secondsMultiplier).rounded())
                            } else {
                                value = tweak.onValue ?? true
                            }
                            for d in targets {
                                stage(value, forKey: tweak.effectiveKey, in: d)
                                for extra in tweak.companionKeys { stage(true, forKey: extra, in: d) }
                            }
                        } else {
                            // Pour un interrupteur booléen simple, écrit un false
                            // explicite au lieu de retirer la clé : cfprefsd remet
                            // sinon son ancienne valeur en cache.
                            let offValue: Any? = (tweak.slider == nil && tweak.onValue == nil)
                                ? false : Optional<Any>.none
                            for d in targets {
                                stage(offValue, forKey: tweak.effectiveKey, in: d)
                                for extra in tweak.companionKeys { stage(offValue, forKey: extra, in: d) }
                                if d == .globalPreferences { globalOff = true }
                            }
                        }
                    }
                }
                var reverted = false
                for domain in PlistDomain.allCases {
                    guard let changes = perDomain[domain], !changes.isEmpty else { continue }
                    if try store.write(domain, changes: changes, log: log) { reverted = true }
                    if domain == .globalPreferences { touchedGlobal = true }
                }
                return .success((touchedGlobal, globalOff, reverted))
            } catch {
                log("❌ \(error.localizedDescription)")
                return .failure(error)
            }
        }.value

        busy = false
        switch result {
        case .success(let flags):
            let requiresReboot = flags.reboot
            for tweak in SBCatalog.availableTweaks(for: domains) {
                if tweak.textField {
                    baselineText[tweak.key] = textValues[tweak.key] ?? ""
                    continue
                }
                if tweak.explicitTriState {
                    baselineExplicit[tweak.key] = explicitState[tweak.key] ?? "unset"
                    continue
                }
                baseline[tweak.key] = desired[tweak.key]
                if tweak.slider != nil { baselineSliders[tweak.key] = desiredSliders[tweak.key] }
            }
            suggestRespring = !requiresReboot
            if flags.reverted {
                suggestRespring = false
                alertMessage = GMText("iOS wrote the old values back right after saving — the system reverted the change. Force-restart your device now; if it keeps reverting, apply once more.")
            } else if requiresReboot && flags.globalOff {
                alertMessage = GMText("Turned options off and verified on disk. Force-restart your device now — don’t respring and don’t wait, or iOS may write the old values back.")
            } else if requiresReboot {
                alertMessage = GMText("Saved to GlobalPreferences and verified on disk. Wait 1–2 minutes for the change to settle, then force-restart your device (don’t respring) to apply it.")
            } else {
                alertMessage = GMText("Changes written. Refresh SpringBoard to apply them.")
            }
        case .failure(let error):
            suggestRespring = false
            alertMessage = GMText("Failed: ") + error.localizedDescription
        }
    }

    func restoreOriginal(domains: Set<PlistDomain>) async {
        guard !busy else { return }
        busy = true
        alertMessage = nil
        let store = PlistStore.shared
        let targetDomains = PlistDomain.allCases.filter { domains.contains($0) && store.hasBackup($0) }
        let log: (String) -> Void = { TweakLogStore.shared.log("[gm-prefs] " + $0) }
        let result: Result<Bool, Error> = await Task.detached(priority: .userInitiated) {
            do {
                var touchedGlobal = false
                for domain in targetDomains {
                    _ = try store.restore(domain, log: log)
                    if domain == .globalPreferences { touchedGlobal = true }
                }
                return .success(touchedGlobal)
            } catch {
                log("❌ \(error.localizedDescription)")
                return .failure(error)
            }
        }.value
        busy = false
        switch result {
        case .success(let requiresReboot):
            loaded = false
            await load(force: true)
            suggestRespring = !requiresReboot
            if requiresReboot {
                alertMessage = GMText("Original GlobalPreferences restored and verified on disk. Wait 1–2 minutes, then force-restart your device (don’t respring) to apply it.")
            } else {
                alertMessage = GMText("Original preferences restored. Refresh SpringBoard to apply.")
            }
        case .failure(let error):
            suggestRespring = false
            alertMessage = GMText("Failed: ") + error.localizedDescription
        }
    }

    func runDiagnostics() async {
        guard !busy else { return }
        busy = true
        diagnostics = await Task.detached { PlistStore.shared.diagnostics() }.value
        busy = false
    }
}

private extension Double {
    func clamped(_ lo: Double, _ hi: Double) -> Double { min(hi, max(lo, self)) }
}
