// SPDX-License-Identifier: GPL-3.0-only
//
//  CleanerView.swift
//  Nettoyeur GestaltMoon, écran natif Kixou Aurora : caches par app (par type
//  de conteneur) et dossier Logs système. Textes via GMText/T.
//

import SwiftUI

struct CleanerView: View {
    @StateObject private var model = CleanerModel()

    var body: some View {
        List {
            Section {
                NavigationLink {
                    AppCachesView(model: model)
                } label: {
                    KixouLinkRow(title: GMText("App Caches"),
                                 subtitle: GMText("Free cached data per app"),
                                 icon: "internaldrive", tone: .cyan)
                }
            }

            Section {
                KITInfoRow(label: GMText("Logs"), value: model.logsSizeText)
                Button {
                    model.scanLogs()
                } label: {
                    Label(GMText("Scan Logs"), systemImage: "arrow.clockwise")
                }
                .disabled(model.busy)
                Button(role: .destructive) {
                    model.cleanLogs()
                } label: {
                    Label(GMText("Clean Logs"), systemImage: "trash")
                }
                .disabled(model.busy)
            } header: {
                Text(GMText("Logs"))
            } footer: {
                Text(GMText("Clears /var/mobile/Library/Logs (crash, diagnostic and system logs). Safe to remove."))
            }
        }
        .navigationTitle(GMText("Cleaner"))
        .navigationBarTitleDisplayMode(.inline)
        .overlay { CleanerBusyOverlay(model: model) }
        .task { if model.logsSize < 0 { model.scanLogs() } }
        .kitAlert(GMText("Cleaner"), message: $model.message, confirmTitle: GMText("OK"))
    }
}

/// Voile de progression partagé par l'écran principal et la liste des caches.
private struct CleanerBusyOverlay: View {
    @ObservedObject var model: CleanerModel

    var body: some View {
        if model.busy {
            Group {
                if model.hasProgress {
                    VStack(spacing: 10) {
                        ProgressView(value: model.progress)
                            .progressViewStyle(.linear)
                            .frame(width: 200)
                        Text(model.busyText)
                            .font(.footnote.monospacedDigit())
                    }
                } else {
                    ProgressView(model.busyText)
                }
            }
            .padding(20)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

private struct AppCachesView: View {
    @ObservedObject var model: CleanerModel

    var body: some View {
        List {
            if model.caches.isEmpty && !model.busy {
                Section {
                    Text(GMText("No app caches found. Tap Scan."))
                        .font(.footnote)
                        .foregroundStyle(KixouTheme.secondary)
                }
            }
            if !model.caches.isEmpty {
                Section {
                    Button(role: .destructive) {
                        model.cleanAllCaches()
                    } label: {
                        Label(String(format: GMText("Clean all (%@)"), formatCleanerBytes(model.totalCacheBytes)),
                              systemImage: "trash")
                    }
                    .disabled(model.busy)
                }
                ForEach(CacheKind.allCases, id: \.self) { kind in
                    let kindItems = model.caches.filter { $0.kind == kind }
                    if !kindItems.isEmpty {
                        Section {
                            ForEach(kindItems) { item in
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.displayName)
                                            .font(.body)
                                            .foregroundStyle(KixouTheme.text)
                                            .lineLimit(1)
                                        Text(verbatim: item.bundleID)
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(KixouTheme.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 8)
                                    Text(formatCleanerBytes(item.bytes))
                                        .font(.subheadline.monospacedDigit())
                                        .foregroundStyle(KixouTheme.secondary)
                                    Button {
                                        KixouHaptics.tap()
                                        model.cleanCache(item)
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                    .buttonStyle(.borderless)
                                    .tint(KixouTheme.red)
                                    .disabled(model.busy)
                                }
                            }
                        } header: {
                            Text("\(kind.title) · \(kindItems.count)")
                        }
                    }
                }
            }
        }
        .navigationTitle(GMText("App Caches"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(GMText("Scan")) { model.scanCaches() }
                    .disabled(model.busy)
            }
        }
        .overlay { CleanerBusyOverlay(model: model) }
        .task { if model.caches.isEmpty { model.scanCaches() } }
    }
}

private func formatCleanerBytes(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

@MainActor
final class CleanerModel: ObservableObject {
    @Published var caches: [AppCacheItem] = []
    @Published var logsSize: Int64 = -1
    @Published var busy = false
    @Published var busyText = ""
    @Published var progress: Double = 0
    @Published var hasProgress = false
    @Published var message: String?

    var totalCacheBytes: Int64 { caches.reduce(0) { $0 + $1.bytes } }
    var logsSizeText: String {
        logsSize < 0 ? "—" : formatCleanerBytes(logsSize)
    }

    func scanCaches() {
        guard !busy else { return }
        busy = true
        busyText = GMText("Scanning…")
        progress = 0
        hasProgress = true
        Task {
            let items = await Task.detached(priority: .userInitiated) { [weak self] in
                CleanerStore.scanAppCaches(progress: { done, total in
                    guard total > 0 else { return }
                    let step = max(1, total / 100)
                    guard done == total || done % step == 0 else { return }
                    let frac = Double(done) / Double(total)
                    Task { @MainActor in
                        self?.progress = frac
                        self?.busyText = String(format: GMText("Scanning… %d of %d"), done, total)
                    }
                })
            }.value
            caches = items
            busy = false
            hasProgress = false
        }
    }

    func cleanCache(_ item: AppCacheItem) {
        guard !busy else { return }
        busy = true
        busyText = GMText("Cleaning…")
        Task {
            let freed = await Task.detached(priority: .userInitiated) { CleanerStore.cleanAppCache(item) }.value
            caches.removeAll { $0.id == item.id }
            busy = false
            KixouHaptics.success()
            message = String(format: GMText("Freed %@."), formatCleanerBytes(freed))
        }
    }

    func cleanAllCaches() {
        guard !busy else { return }
        let items = caches
        busy = true
        busyText = GMText("Cleaning…")
        Task {
            let freed = await Task.detached(priority: .userInitiated) {
                items.reduce(Int64(0)) { $0 + CleanerStore.cleanAppCache($1) }
            }.value
            caches = []
            busy = false
            KixouHaptics.success()
            message = String(format: GMText("Freed %@."), formatCleanerBytes(freed))
        }
    }

    func scanLogs() {
        guard !busy else { return }
        busy = true
        busyText = GMText("Scanning…")
        Task {
            let size = await Task.detached(priority: .userInitiated) { CleanerStore.logsSize() }.value
            logsSize = size
            busy = false
        }
    }

    func cleanLogs() {
        guard !busy else { return }
        busy = true
        busyText = GMText("Cleaning…")
        Task {
            let freed = await Task.detached(priority: .userInitiated) { CleanerStore.cleanLogs() }.value
            logsSize = 0
            busy = false
            KixouHaptics.success()
            message = String(format: GMText("Freed %@."), formatCleanerBytes(freed))
        }
    }
}
