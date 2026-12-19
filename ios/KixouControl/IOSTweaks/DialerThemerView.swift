import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Dialer Themer: import a ZIP keypad theme, preview keys, resize and apply
/// to TelephonyUI-10 in the Phone app container. Adapted from Erosion (GPL-3.0).
struct DialerThemerView: View {
    @EnvironmentObject private var dialer: DialerThemeStore
    @EnvironmentObject private var locator: ContainerLocator
    @State private var showImporter = false
    @State private var showAppliedAlert = false
    @State private var pendingReset = false
    @State private var pendingClear = false

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 3)

    var body: some View {
        List {
            containerSection
            previewSection
            optionsSection
            applySection
            Section {
                Text("Les images sont écrites dans Library/Caches/TelephonyUI-10 du conteneur du Téléphone, pour les six variantes par touche (mask, white, hi, bold). Ouvre ensuite l'app Téléphone et change l'apparence pour que les touches apparaissent. Ne force pas la fermeture de l'app Téléphone.")
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .navigationTitle("Dialer Themer")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.item]) { result in
            if case .success(let url) = result {
                Task { await dialer.importTheme(from: url) }
            }
        }
        .kitAlert("Dialer Themer", message: $dialer.message)
        .alert("Thème appliqué", isPresented: $showAppliedAlert) {
            Button("Plus tard", role: .cancel) {}
            Button("Ouvrir Téléphone") { openPhone() }
        } message: {
            Text(KPTweaks.applyHint)
        }
        .alert("Réinitialiser le clavier ?", isPresented: $pendingReset) {
            Button("Annuler", role: .cancel) {}
            Button("Réinitialiser", role: .destructive) {
                Task { await dialer.resetKeypad(phoneContainerPath: locator.phoneContainerPath) }
            }
        } message: {
            Text("\(KPTweaks.resetWarning) Tous les fichiers de TelephonyUI-10 seront supprimés : iOS régénérera les touches d'origine.")
        }
        .alert("Vider la sélection ?", isPresented: $pendingClear) {
            Button("Annuler", role: .cancel) {}
            Button("Vider", role: .destructive) { dialer.clearStaged() }
        } message: {
            Text("Les images importées et les tailles personnalisées sont oubliées. Rien n'est écrit sur l'appareil.")
        }
        .task {
            if !locator.phoneContainerPath.isEmpty {
                await dialer.prepare(phoneContainerPath: locator.phoneContainerPath)
            }
        }
    }

    private func openPhone() {
        _ = KITOpenApplication("com.apple.mobilephone")
    }

    private var containerSection: some View {
        Section {
            KITInfoRow(label: "Hash", value: locator.mpHash.isEmpty ? "—" : locator.mpHash)
            KITInfoRow(label: "Regcode", value: dialer.regCode.isEmpty ? "—" : dialer.regCode)
            Button {
                Task {
                    await locator.refresh()
                    if !locator.phoneContainerPath.isEmpty {
                        await dialer.prepare(phoneContainerPath: locator.phoneContainerPath)
                    }
                }
            } label: {
                Label(locator.isFetching ? "Recherche…" : "Rechercher le conteneur", systemImage: "magnifyingglass")
            }
            .disabled(locator.isFetching || dialer.isBusy)
            Button {
                openPhone()
            } label: {
                Label("Ouvrir Téléphone", systemImage: "arrow.up.right.square")
            }
            if locator.isFetching {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Recherche…")
                        .font(.subheadline)
                        .foregroundStyle(KixouTheme.secondary)
                }
            }
        } header: {
            HStack(spacing: 6) {
                Text("Conteneur Téléphone")
                Spacer(minLength: 4)
                TechBadge(text: dialer.containerReady ? "PRÊT" : "INTROUVABLE",
                          tone: dialer.containerReady ? .green : .red)
            }
        }
    }

    private var previewSection: some View {
        Section {
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(dialer.items) { item in
                    VStack(spacing: 4) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color(.tertiarySystemFill))
                                .frame(height: 70)
                            if item.hasThemeImage, let image = UIImage(data: item.imgData) {
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxWidth: 62, maxHeight: 62)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            } else {
                                Text(item.kpID.label)
                                    .font(.title.weight(.semibold))
                                    .foregroundStyle(KixouTheme.secondary)
                            }
                        }
                        Text(item.kpID.label)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(item.hasThemeImage ? KixouTheme.green : KixouTheme.secondary)
                    }
                }
            }
        } header: {
            HStack(spacing: 6) {
                Text("Aperçu du clavier")
                Spacer(minLength: 4)
                TechBadge(text: dialer.hasTheme ? "\(dialer.themedCount) / 12" : "ORIGINE",
                          tone: dialer.hasTheme ? .green : .neutral)
            }
        }
    }

    private var optionsSection: some View {
        Section {
            Button {
                showImporter = true
            } label: {
                Label("Importer un thème ZIP", systemImage: "square.and.arrow.down")
            }
            .disabled(dialer.isBusy)
            Picker("Taille", selection: $dialer.chosenSize) {
                ForEach(KPSize.allCases) { size in
                    Text(size.label).tag(size)
                }
            }
            .onChange(of: dialer.chosenSize) { _, _ in dialer.updateSize() }
            if dialer.chosenSize == .custom {
                HStack(spacing: 10) {
                    TextField("Largeur (px)", text: Binding(
                        get: { String(dialer.customWidth) },
                        set: { dialer.customWidth = Int($0.filter(\.isNumber)) ?? 0 }
                    ))
                    .keyboardType(.numberPad)
                    TextField("Hauteur (px)", text: Binding(
                        get: { String(dialer.customHeight) },
                        set: { dialer.customHeight = Int($0.filter(\.isNumber)) ?? 0 }
                    ))
                    .keyboardType(.numberPad)
                }
                Button {
                    dialer.updateSize()
                } label: {
                    Label("Appliquer la taille", systemImage: "arrow.up.left.and.arrow.down.right")
                }
                .disabled(!dialer.hasTheme)
            }
        } header: {
            Text("Thème et taille")
        } footer: {
            Text("Les images sont redimensionnées depuis leur taille d'origine (50 à 2500 px), jamais à partir d'une image déjà redimensionnée.")
        }
    }

    private var applySection: some View {
        Section("Appliquer") {
            if !dialer.hasTheme {
                Text("Importe d'abord un thème ZIP contenant les images de touches (mask = clair, white = sombre). Les touches sans image importée gardent leur apparence actuelle.")
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("\(dialer.themedCount) touche\(dialer.themedCount > 1 ? "s" : "") prête\(dialer.themedCount > 1 ? "s" : "") à écrire dans TelephonyUI-10. Les autres touches ne sont pas modifiées.")
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
            }
            Button {
                KixouHaptics.tap()
                Task {
                    let ok = await dialer.apply(phoneContainerPath: locator.phoneContainerPath)
                    if ok { showAppliedAlert = true }
                }
            } label: {
                Label(dialer.isBusy ? "Traitement…" : "Appliquer sur le Téléphone", systemImage: "checkmark.circle.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(KixouTheme.green)
            .disabled(!dialer.hasTheme || !dialer.containerReady || dialer.isBusy)
            Button {
                pendingClear = true
            } label: {
                Label("Vider la sélection", systemImage: "xmark")
            }
            .disabled(!dialer.hasTheme || dialer.isBusy)
            Button(role: .destructive) {
                pendingReset = true
            } label: {
                Label("Réinitialiser le clavier", systemImage: "trash")
            }
            .disabled(!dialer.containerReady || dialer.isBusy)
            if !dialer.containerReady {
                KITNotice(text: "Recherche le conteneur du Téléphone avant d'appliquer ou de réinitialiser.", tone: .yellow, icon: "info.circle.fill")
            }
            if dialer.isBusy {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Traitement…")
                        .font(.subheadline)
                        .foregroundStyle(KixouTheme.secondary)
                }
            }
        }
    }
}
