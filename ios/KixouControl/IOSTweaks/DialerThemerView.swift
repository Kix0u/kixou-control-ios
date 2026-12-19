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
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                containerCard
                previewCard
                optionsCard
                applyCard
                Text("Les images sont écrites dans Library/Caches/TelephonyUI-10 du conteneur du Téléphone, pour les six variantes par touche (mask, white, hi, bold). Ouvre ensuite l'app Téléphone et change l'apparence pour que les touches apparaissent. Ne force pas la fermeture de l'app Téléphone.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(KixouTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, KixouSpace.page)
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .background(KixouBackground())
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

    private var containerCard: some View {
        KixouCard(title: "Conteneur Téléphone", icon: "phone",
                  badge: dialer.containerReady ? "PRÊT" : "INTROUVABLE",
                  badgeTone: dialer.containerReady ? .green : .red) {
            VStack(alignment: .leading, spacing: 10) {
                KITInfoRow(label: "Hash", value: locator.mpHash.isEmpty ? "—" : locator.mpHash)
                KITInfoRow(label: "Regcode", value: dialer.regCode.isEmpty ? "—" : dialer.regCode)
                HStack(spacing: 8) {
                    ActionButton(title: locator.isFetching ? "Recherche…" : "Rechercher le conteneur", icon: "magnifyingglass",
                                 tone: .cyan, compact: true) {
                        Task {
                            await locator.refresh()
                            if !locator.phoneContainerPath.isEmpty {
                                await dialer.prepare(phoneContainerPath: locator.phoneContainerPath)
                            }
                        }
                    }
                    .disabled(locator.isFetching || dialer.isBusy)
                    MiniButton(title: "Ouvrir Téléphone", icon: "arrow.up.right.square", tone: .green) { openPhone() }
                }
                if locator.isFetching { ProgressView().tint(KixouTheme.accent) }
            }
        }
    }

    private var previewCard: some View {
        KixouCard(title: "Aperçu du clavier", icon: "phone.dialpad",
                  badge: dialer.hasTheme ? "\(dialer.themedCount) / 12" : "ORIGINE",
                  badgeTone: dialer.hasTheme ? .green : .neutral) {
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(dialer.items) { item in
                    VStack(spacing: 6) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(KixouTheme.cardRaised.opacity(0.7))
                                .frame(height: 74)
                            if item.hasThemeImage, let image = UIImage(data: item.imgData) {
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxWidth: 66, maxHeight: 66)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            } else {
                                Text(item.kpID.label)
                                    .font(.system(size: 26, weight: .bold, design: .rounded))
                                    .foregroundStyle(KixouTheme.secondary)
                            }
                        }
                        Text(item.kpID.label)
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .foregroundStyle(item.hasThemeImage ? KixouTheme.green : KixouTheme.muted)
                    }
                }
            }
        }
    }

    private var optionsCard: some View {
        KixouCard(title: "Thème et taille", icon: "square.and.arrow.down") {
            VStack(alignment: .leading, spacing: 12) {
                ActionButton(title: "Importer un thème ZIP", icon: "square.and.arrow.down", tone: .purple, compact: true) {
                    showImporter = true
                }
                .disabled(dialer.isBusy)
                Text("TAILLE DES TOUCHES")
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(KixouTheme.muted)
                Picker("Taille", selection: $dialer.chosenSize) {
                    ForEach(KPSize.allCases) { size in
                        Text(size.label).tag(size)
                    }
                }
                .pickerStyle(.menu)
                .tint(KixouTheme.accent)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onChange(of: dialer.chosenSize) { _, _ in dialer.updateSize() }
                if dialer.chosenSize == .custom {
                    HStack(spacing: 10) {
                        KITTextField(placeholder: "Largeur (px)", text: Binding(
                            get: { String(dialer.customWidth) },
                            set: { dialer.customWidth = Int($0.filter(\.isNumber)) ?? 0 }
                        ))
                        KITTextField(placeholder: "Hauteur (px)", text: Binding(
                            get: { String(dialer.customHeight) },
                            set: { dialer.customHeight = Int($0.filter(\.isNumber)) ?? 0 }
                        ))
                    }
                    MiniButton(title: "Appliquer la taille", icon: "arrow.up.left.and.arrow.down.right", tone: .cyan) {
                        dialer.updateSize()
                    }
                    .disabled(!dialer.hasTheme)
                }
                Text("Les images sont redimensionnées depuis leur taille d'origine (50 à 2500 px), jamais à partir d'une image déjà redimensionnée.")
                    .font(.system(size: 11))
                    .foregroundStyle(KixouTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var applyCard: some View {
        KixouCard(title: "Appliquer", icon: "checkmark.seal") {
            VStack(alignment: .leading, spacing: 10) {
                if !dialer.hasTheme {
                    Text("Importe d'abord un thème ZIP contenant les images de touches (mask = clair, white = sombre). Les touches sans image importée gardent leur apparence actuelle.")
                        .font(.system(size: 12))
                        .foregroundStyle(KixouTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("\(dialer.themedCount) touche\(dialer.themedCount > 1 ? "s" : "") prête\(dialer.themedCount > 1 ? "s" : "") à écrire dans TelephonyUI-10. Les autres touches ne sont pas modifiées.")
                        .font(.system(size: 12))
                        .foregroundStyle(KixouTheme.secondary)
                }
                ActionButton(title: dialer.isBusy ? "Traitement…" : "Appliquer sur le Téléphone", icon: "checkmark.circle.fill",
                             tone: .green) {
                    KixouHaptics.tap()
                    Task {
                        let ok = await dialer.apply(phoneContainerPath: locator.phoneContainerPath)
                        if ok { showAppliedAlert = true }
                    }
                }
                .disabled(!dialer.hasTheme || !dialer.containerReady || dialer.isBusy)
                HStack(spacing: 8) {
                    MiniButton(title: "Vider la sélection", icon: "xmark", tone: .orange) {
                        pendingClear = true
                    }
                    .disabled(!dialer.hasTheme || dialer.isBusy)
                    MiniButton(title: "Réinitialiser le clavier", icon: "trash", tone: .red) {
                        pendingReset = true
                    }
                    .disabled(!dialer.containerReady || dialer.isBusy)
                }
                if !dialer.containerReady {
                    KITNotice(text: "Recherche le conteneur du Téléphone avant d'appliquer ou de réinitialiser.", tone: .yellow, icon: "info.circle.fill")
                }
                if dialer.isBusy { ProgressView().tint(KixouTheme.accent) }
            }
        }
    }
}
