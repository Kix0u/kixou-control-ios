// SPDX-License-Identifier: GPL-3.0-only
//
//  CarPlayWallpaperView.swift
//  Fonds d'écran CarPlay GestaltMoon, écran natif Kixou Aurora : aperçu des
//  emplacements Sombre / Clair, photo choisie via PhotosPicker, application
//  immédiate (l'image est rendue à la taille exacte de l'emplacement) et
//  restauration de l'original sauvegardé. Textes via GMText.
//

import SwiftUI
import PhotosUI

struct CarPlayWallpaperView: View {
    @AppStorage("Kixou.carplay.channelOrder") private var channelOrderRaw = CPBitmapTemplate.ChannelOrder.bgra.rawValue
    @AppStorage("Kixou.carplay.seenGuide") private var seenGuide = false
    @State private var items: [CarPlayWallpaperItem] = []
    @State private var previews: [String: UIImage] = [:]
    @State private var loading = true
    @State private var busy = false
    @State private var busyTitle = ""
    @State private var loadError: String?
    @State private var pickingFor: CarPlayWallpaperItem?
    @State private var pickerItem: PhotosPickerItem?
    @State private var showPicker = false
    @State private var showGuide = false
    @State private var alertMessage: String?

    private var order: CPBitmapTemplate.ChannelOrder {
        CPBitmapTemplate.ChannelOrder(rawValue: channelOrderRaw) ?? .bgra
    }

    var body: some View {
        List {
            Section {
                Button {
                    showGuide = true
                } label: {
                    Label(GMText("Quick Start"), systemImage: "sparkles")
                }
            } footer: {
                Text(GMText("Pick a photo for a wallpaper slot, then Apply. Your image is rendered into the slot's exact size. Reconnect CarPlay to see it."))
            }

            if loading {
                Section {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(GMText("Loading…"))
                            .foregroundStyle(KixouTheme.secondary)
                    }
                }
            } else if let loadError {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: "car")
                            .font(.largeTitle)
                            .foregroundStyle(KixouTheme.secondary)
                        Text(loadError)
                            .font(.footnote)
                            .foregroundStyle(KixouTheme.secondary)
                            .multilineTextAlignment(.center)
                        Button(GMText("Try Again")) { Task { await load() } }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
            } else if items.isEmpty {
                Section {
                    Text(GMText("No CarPlay wallpaper cache was found yet. Connect to CarPlay once so it generates the wallpapers."))
                        .font(.footnote)
                        .foregroundStyle(KixouTheme.secondary)
                }
            } else {
                Section {
                    ForEach(items) { item in row(item) }
                } header: {
                    Text(GMText("Wallpaper slots"))
                } footer: {
                    Text(GMText("Dark and Light are the two CarPlay appearances. Each slot keeps a backup you can restore."))
                }
            }

            Section {
                Picker(GMText("Channel order"), selection: $channelOrderRaw) {
                    ForEach(CPBitmapTemplate.ChannelOrder.allCases) { option in
                        Text(option.label).tag(option.rawValue)
                    }
                }
                .pickerStyle(.segmented)
            } header: {
                Text(GMText("Settings"))
            } footer: {
                Text(GMText("If the applied wallpaper's colors look swapped (red/blue), switch the channel order and apply again."))
            }
        }
        .navigationTitle(GMText("CarPlay Wallpaper"))
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if busy {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(busyTitle)
                        .font(.subheadline)
                }
                .padding(18)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .task {
            await load()
            if !seenGuide { showGuide = true }
        }
        .photosPicker(isPresented: $showPicker, selection: $pickerItem, matching: .images)
        .onChange(of: pickerItem) { _, newItem in
            guard let newItem, let target = pickingFor else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    await apply(data, to: target)
                }
                pickerItem = nil
                pickingFor = nil
            }
        }
        .sheet(isPresented: $showGuide) { guideSheet }
        .kitAlert(GMText("CarPlay Wallpaper"), message: $alertMessage, confirmTitle: GMText("OK"))
    }

    @ViewBuilder
    private func row(_ item: CarPlayWallpaperItem) -> some View {
        HStack(spacing: 12) {
            Group {
                if let img = previews[item.fileName] {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "photo")
                        .foregroundStyle(KixouTheme.secondary)
                }
            }
            .frame(width: 54, height: 36)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.appearance == .dark ? GMText("Dark") : (item.appearance == .light ? GMText("Light") : item.fileName))
                Text(verbatim: item.fileName)
                    .font(.caption2.monospaced())
                    .foregroundStyle(KixouTheme.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            if CarPlayWallpaperStore.hasBackup(item.fileName) {
                Button {
                    Task { await restore(item) }
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                }
                .buttonStyle(.borderless)
                .tint(KixouTheme.orange)
                .disabled(busy)
                .accessibilityLabel(GMText("Restore"))
            }
            Button(GMText("Pick")) {
                pickingFor = item
                showPicker = true
            }
            .buttonStyle(.bordered)
            .disabled(busy)
        }
    }

    private var guideSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    guideStep("car.fill", GMText("Connect to CarPlay once"),
                              GMText("Plug into your car (or wireless CarPlay) so iOS generates the wallpaper cache. Then come back here."))
                    guideStep("photo.on.rectangle", GMText("Pick your images"),
                              GMText("Tap Pick next to the Dark and/or Light slot and choose a photo. It's cropped to fill the slot's exact size."))
                    guideStep("checkmark.seal", GMText("Apply"),
                              GMText("Your photo overwrites that wallpaper's cache file. The original is backed up so you can restore it any time."))
                    guideStep("arrow.clockwise", GMText("Reconnect CarPlay"),
                              GMText("Disconnect and reconnect CarPlay (or restart the head unit) to see the new wallpaper."))
                }
                .padding(20)
            }
            .navigationTitle(GMText("Quick Start"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(GMText("Done")) {
                        seenGuide = true
                        showGuide = false
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func guideStep(_ icon: String, _ title: String, _ body: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(KixouTheme.accent)
                .frame(width: 34, height: 34)
                .background(KixouTheme.accent.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(body)
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    private func load() async {
        loading = true
        loadError = nil
        let result: Result<[CarPlayWallpaperItem], Error> = await Task.detached(priority: .userInitiated) {
            do { return .success(try CarPlayWallpaperStore.list(log: carPlayLog)) }
            catch { return .failure(error) }
        }.value
        loading = false
        switch result {
        case .success(let list):
            items = list
            for item in list {
                let img = await Task.detached(priority: .utility) { CarPlayWallpaperStore.preview(of: item) }.value
                if let img { previews[item.fileName] = img }
            }
        case .failure(let error):
            items = []
            loadError = error.localizedDescription
        }
    }

    private func apply(_ data: Data, to item: CarPlayWallpaperItem) async {
        guard !busy else { return }
        busy = true
        busyTitle = GMText("Applying…")
        let ord = order
        let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
            do {
                try CarPlayWallpaperStore.apply(imageData: data, to: item, order: ord, log: carPlayLog)
                return .success(())
            } catch { return .failure(error) }
        }.value
        busy = false
        switch result {
        case .success:
            if let img = await Task.detached(priority: .utility, operation: { CarPlayWallpaperStore.preview(of: item) }).value {
                previews[item.fileName] = img
            }
            KixouHaptics.success()
            alertMessage = GMText("Applied. Reconnect CarPlay to see the new wallpaper.")
        case .failure(let error):
            KixouHaptics.error()
            alertMessage = GMText("Failed: ") + error.localizedDescription
        }
    }

    private func restore(_ item: CarPlayWallpaperItem) async {
        guard !busy else { return }
        busy = true
        busyTitle = GMText("Restoring…")
        let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
            do { try CarPlayWallpaperStore.restore(item, log: carPlayLog); return .success(()) }
            catch { return .failure(error) }
        }.value
        busy = false
        if case .failure(let error) = result {
            KixouHaptics.error()
            alertMessage = GMText("Failed: ") + error.localizedDescription
            return
        }
        if let img = await Task.detached(priority: .utility, operation: { CarPlayWallpaperStore.preview(of: item) }).value {
            previews[item.fileName] = img
        }
        KixouHaptics.success()
        alertMessage = GMText("Restored. Reconnect CarPlay to see the original.")
    }
}

/// Journal des opérations CarPlay (thread principal pour TweakLogStore).
private func carPlayLog(_ message: String) {
    DispatchQueue.main.async { TweakLogStore.shared.log("[gm-carplay] " + message) }
}
