// SPDX-License-Identifier: GPL-3.0-only
//
//  SystemActionsView.swift
//  Actions système GestaltMoon, écran natif Kixou Aurora : neutraliser
//  ScreenTimeAgent et écrire les clés d'appairage NanoRegistry (watchOS).
//

import SwiftUI

struct SystemActionsView: View {
    @State private var busy = false
    @State private var message: String?
    @State private var screenTimeBackup = SystemActionsStore.hasAnyScreenTimeBackup()
    @State private var watchBackup = SystemActionsStore.hasBackup("com.apple.NanoRegistry.plist")

    var body: some View {
        List {
            Section {
                Button {
                    run(GMText("Screen Time Agent neutralized.")) {
                        try SystemActionsStore.neutralizeScreenTime()
                    } after: { screenTimeBackup = true }
                } label: {
                    Label(GMText("Neutralize Screen Time Agent"), systemImage: "hourglass.badge.xmark")
                }
                if screenTimeBackup {
                    Button(role: .destructive) {
                        run(GMText("Screen Time Agent restored.")) {
                            try SystemActionsStore.restoreScreenTime()
                        } after: { screenTimeBackup = false }
                    } label: {
                        Label(GMText("Restore Screen Time Agent"), systemImage: "arrow.uturn.backward")
                    }
                }
            } header: {
                Text(GMText("Screen Time"))
            } footer: {
                Text(GMText("Moves ScreenTimeAgent.plist aside to ScreenTimeAgent.plist.bak so Screen Time cannot load. A full power-off restart is required for it to take effect. Restore puts the original file back."))
            }

            Section {
                Button {
                    run(GMText("watchOS compatibility keys written.")) {
                        try SystemActionsStore.enableWatchCompatibility()
                    } after: { watchBackup = true }
                } label: {
                    Label(GMText("Enable watchOS Compatibility"), systemImage: "applewatch")
                }
                if watchBackup {
                    Button(role: .destructive) {
                        run(GMText("NanoRegistry restored.")) {
                            try SystemActionsStore.restoreWatchCompatibility()
                        } after: { watchBackup = false }
                    } label: {
                        Label(GMText("Restore NanoRegistry"), systemImage: "arrow.uturn.backward")
                    }
                }
            } header: {
                Text(GMText("watchOS Compatibility"))
            } footer: {
                Text(GMText("Writes the NanoRegistry pairing keys to com.apple.NanoRegistry.plist, creating the file if it is missing. A reboot is required."))
            }
        }
        .navigationTitle(GMText("System Actions"))
        .navigationBarTitleDisplayMode(.inline)
        .disabled(busy)
        .overlay {
            if busy {
                ProgressView()
                    .padding(20)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .kitAlert(GMText("System Actions"), message: $message, confirmTitle: GMText("OK"))
    }

    private func run(_ success: String, _ work: @escaping () throws -> Void, after: @escaping () -> Void) {
        busy = true
        Task.detached(priority: .userInitiated) {
            let result: String
            let ok: Bool
            do { try work(); result = success; ok = true }
            catch { result = error.localizedDescription; ok = false }
            await MainActor.run {
                busy = false
                message = result
                if ok {
                    KixouHaptics.success()
                    after()
                } else {
                    KixouHaptics.error()
                }
            }
        }
    }
}
