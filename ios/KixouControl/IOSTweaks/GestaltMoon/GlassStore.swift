// SPDX-License-Identifier: GPL-3.0-only
// GestaltMoon — GlassStore.swift (eliyaabouei-cloud, GNU GPL v3).
// Pilote l'interrupteur Liquid Glass de X (Twitter). On = écrit la config
// d'override locale de l'app ; Off = l'efface. X doit être quittée avant et
// l'appareil redémarré après, sinon l'app réécrit sa copie en mémoire.
// Adapté à Kixou Tweaks iOS (accès worse_query).

import Foundation
import Combine

@MainActor
final class GlassStore: ObservableObject {
    enum Phase: Equatable { case idle, checking, ready, needsAccess }

    @Published var phase: Phase = .idle
    @Published var busy = false
    @Published var available = false
    @Published var enabled = false
    @Published var detail = ""
    @Published var name = "X"
    @Published var message: String?
    @Published var errorText: String?

    private var hasAccess: Bool { Hotd0g.hasBroadToken }

    func bootstrap() async {
        if busy { return }
        busy = true
        if phase != .ready { phase = .checking }
        errorText = nil; message = nil
        defer { busy = false }

        let result = await Task.detached { TwitterGlass.probe() }.value
        available = result.available
        enabled = result.enabled
        detail = result.detail
        name = result.displayName
        phase = hasAccess ? .ready : .needsAccess
    }

    func setEnabled(_ on: Bool) async {
        guard available, !busy else { enabled = !on; return }
        busy = true
        defer { busy = false }
        errorText = nil; message = nil
        enabled = on
        do {
            try await Task.detached { try TwitterGlass.setEnabled(on) }.value
            let r = await Task.detached { TwitterGlass.probe() }.value
            enabled = r.enabled
            detail = r.detail
            name = r.displayName
            message = on
                ? GMText("X turned on. Fully quit X, then force-restart your device.")
                : GMText("X turned off. Fully quit X, then force-restart your device.")
        } catch {
            enabled = !on
            errorText = (error as? TwitterGlassError)?.errorDescription
                ?? GMText("Couldn't apply the change. Make sure X is fully closed and try again.")
        }
    }
}
