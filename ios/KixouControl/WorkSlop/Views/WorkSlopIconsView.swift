import SwiftUI
import PhotosUI

/// Custom icons: the user's own staged icons plus the iOS 18 icon pack
/// (Light, Dark, Tinted and the seven tinted colours), in the Kixou style.
struct WorkSlopIconsView: View {
    @EnvironmentObject private var iconStage: IconStage
    @State private var editingDraft: CustomIconEntry?

    private let variants: [IconVariant] = [
        .light, .dark, .tinted,
        .tintedGreen, .tintedYellow, .tintedBlue,
        .tintedWhite, .tintedGray, .tintedBrown, .tintedCream
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                yourIconsCard
                ForEach(variants, id: \.label) { variant in
                    variantCard(variant)
                }
                Text("Pack d'icônes iOS 18 par catwithabaloon (v2.0), identique à WorkSlop Desktop v15.")
                    .font(KixouType.note)
                    .foregroundStyle(KixouTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, KixouTheme.gutter)
            .padding(.top, KixouSpace.xs)
            .padding(.bottom, KixouSpace.xxl)
        }
        .scrollIndicators(.hidden)
        .background(KixouBackground())
        .navigationTitle("Icônes personnalisées")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editingDraft) { draft in
            WorkSlopIconEditorView(
                draft: draft,
                onSave: { updated in
                    iconStage.update(updated)
                    editingDraft = nil
                },
                onCancel: { editingDraft = nil }
            )
        }
    }

    // MARK: - Your icons

    private var yourIconsCard: some View {
        KixouCard(title: "Mes icônes",
                  icon: "app.dashed",
                  badge: "\(iconStage.entries.count)",
                  badgeTone: iconStage.entries.isEmpty ? .neutral : .cyan) {
            VStack(alignment: .leading, spacing: KixouSpace.m) {
                if iconStage.entries.isEmpty {
                    Text("Aucune icône personnalisée. Ajoute une icône (image + nom + bundle ID) ou choisis-en dans la galerie ci-dessous.")
                        .font(.system(size: 13))
                        .foregroundStyle(KixouTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(iconStage.entries) { entry in
                        HStack(spacing: KixouSpace.m) {
                            WorkSlopIconThumb(data: entry.imageData, size: 42)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.appName.isEmpty ? "App sans nom" : entry.appName)
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(KixouTheme.text)
                                    .lineLimit(1)
                                Text(entry.bundleID.isEmpty ? "Bundle ID non défini" : entry.bundleID)
                                    .font(KixouType.mono(10))
                                    .foregroundStyle(KixouTheme.muted)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            MiniButton(title: "Modifier", icon: "pencil", tone: .neutral) {
                                editingDraft = entry
                            }
                            Button {
                                if let i = iconStage.entries.firstIndex(where: { $0.id == entry.id }) {
                                    iconStage.remove(at: IndexSet(integer: i))
                                    KixouHaptics.warning()
                                }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 13))
                                    .foregroundStyle(KixouTheme.red)
                                    .frame(width: 30, height: 34)
                            }
                            .buttonStyle(KixouPressStyle())
                        }
                    }
                }

                ActionButton(title: "Ajouter une icône", icon: "plus", tone: .cyan, filled: false) {
                    KixouHaptics.tap()
                    let idx = iconStage.addBlank()
                    editingDraft = iconStage.entries[idx]
                }

                Text("Choisis une image, un nom d'app et son bundle ID (ex. com.apple.mobilesafari). Les icônes préparées sont écrites comme web clips par le même payload que les thèmes d'icônes du bureau.")
                    .font(KixouType.note)
                    .foregroundStyle(KixouTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Galleries

    private func icons(for variant: IconVariant) -> [IOS18Icon] {
        variant == .tinted ? IOS18IconCatalog.tintedIcons : IOS18IconCatalog.icons(for: variant)
    }

    private func variantCard(_ variant: IconVariant) -> some View {
        let list = icons(for: variant)
        return KixouCard(title: WorkSlopText.variantTitle(variant),
                         icon: "square.grid.3x3",
                         badge: "\(list.count)") {
            VStack(alignment: .leading, spacing: KixouSpace.m) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4),
                          spacing: 10) {
                    ForEach(list) { icon in
                        WorkSlopGalleryCell(icon: icon, variant: variant)
                    }
                }
                MiniButton(title: "Tout sélectionner", icon: "checkmark.circle", tone: .cyan) {
                    for icon in list {
                        guard let data = variantData(icon: icon, variant: variant) else { continue }
                        iconStage.stage(CustomIconEntry(bundleID: icon.bundleID,
                                                        appName: icon.name,
                                                        imageData: data))
                    }
                    KixouHaptics.success()
                }
            }
        }
    }

    private func variantData(icon: IOS18Icon, variant: IconVariant) -> Data? {
        switch variant {
        case .light: return IOS18IconCatalog.imageData(slug: icon.slug, dark: false)
        case .dark: return IOS18IconCatalog.imageData(slug: icon.slug, dark: true)
        case .tinted: return IOS18IconCatalog.tintedImageData(slug: icon.slug)
        default: return IOS18IconCatalog.variantImageData(variant, slug: icon.slug)
        }
    }
}

// MARK: - Thumbnail

struct WorkSlopIconThumb: View {
    let data: Data?
    var size: CGFloat = 42

    var body: some View {
        if let data, let img = EntryImageCache.thumbnail(data) {
            Image(uiImage: img)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(KixouTheme.cardRaised)
                .frame(width: size, height: size)
                .overlay {
                    Image(systemName: "app")
                        .font(.system(size: max(12, size * 0.34)))
                        .foregroundStyle(KixouTheme.muted)
                }
        }
    }
}

// MARK: - Gallery cell

/// One icon of an iOS 18 gallery. Tap stages it; tap again unstages it.
struct WorkSlopGalleryCell: View {
    let icon: IOS18Icon
    let variant: IconVariant
    @EnvironmentObject private var iconStage: IconStage

    private var staged: Bool { iconStage.isStaged(bundleID: icon.bundleID) }

    private var image: UIImage? {
        switch variant {
        case .light: return IOS18IconCatalog.image(slug: icon.slug, dark: false)
        case .dark: return IOS18IconCatalog.image(slug: icon.slug, dark: true)
        case .tinted: return IOS18IconCatalog.tintedImage(slug: icon.slug)
        default: return IOS18IconCatalog.variantImage(variant, slug: icon.slug)
        }
    }

    private var data: Data? {
        switch variant {
        case .light: return IOS18IconCatalog.imageData(slug: icon.slug, dark: false)
        case .dark: return IOS18IconCatalog.imageData(slug: icon.slug, dark: true)
        case .tinted: return IOS18IconCatalog.tintedImageData(slug: icon.slug)
        default: return IOS18IconCatalog.variantImageData(variant, slug: icon.slug)
        }
    }

    var body: some View {
        Button {
            if staged {
                if let i = iconStage.entries.firstIndex(where: { $0.bundleID == icon.bundleID }) {
                    iconStage.remove(at: IndexSet(integer: i))
                    KixouHaptics.tap()
                }
            } else if let data {
                iconStage.stage(CustomIconEntry(bundleID: icon.bundleID,
                                                appName: icon.name,
                                                imageData: data))
                KixouHaptics.tap()
            }
        } label: {
            VStack(spacing: 5) {
                ZStack(alignment: .bottomTrailing) {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .frame(width: 46, height: 46)
                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    } else {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(KixouTheme.cardRaised)
                            .frame(width: 46, height: 46)
                            .overlay {
                                Image(systemName: "app")
                                    .font(.system(size: 16))
                                    .foregroundStyle(KixouTheme.muted)
                            }
                    }
                    Image(systemName: staged ? "checkmark.circle.fill" : "plus.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(staged ? KixouTheme.green : KixouTheme.accent)
                        .background(Circle().fill(KixouTheme.background).frame(width: 12, height: 12))
                        .offset(x: 5, y: 5)
                }
                Text(icon.name)
                    .font(.system(size: 9.5))
                    .foregroundStyle(staged ? KixouTheme.text : KixouTheme.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(staged ? KixouTheme.cardRaised : Color.clear,
                        in: RoundedRectangle(cornerRadius: KixouTheme.controlRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: KixouTheme.controlRadius, style: .continuous)
                    .strokeBorder(staged ? KixouTheme.strokeStrong : Color.clear, lineWidth: 1)
            }
        }
        .buttonStyle(KixouPressStyle())
    }
}

// MARK: - Icon editor

/// Per-icon editor: works on a private draft captured when the sheet
/// opens, then writes it back explicitly on OK.
struct WorkSlopIconEditorView: View {
    @State private var draft: CustomIconEntry
    var onSave: (CustomIconEntry) -> Void
    var onCancel: () -> Void
    @State private var picked: PhotosPickerItem?

    init(draft: CustomIconEntry,
         onSave: @escaping (CustomIconEntry) -> Void,
         onCancel: @escaping () -> Void) {
        _draft = State(initialValue: draft)
        self.onSave = onSave
        self.onCancel = onCancel
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: KixouSpace.section) {
                    KixouCard(title: "Application", icon: "app.badge") {
                        VStack(alignment: .leading, spacing: KixouSpace.m) {
                            WorkSlopField(title: "Nom de l'app",
                                          text: $draft.appName,
                                          placeholder: "Safari")
                            WorkSlopField(title: "Bundle ID",
                                          text: $draft.bundleID,
                                          placeholder: "com.apple.mobilesafari",
                                          mono: true)
                        }
                    }
                    KixouCard(title: "Image de l'icône", icon: "photo") {
                        VStack(alignment: .leading, spacing: KixouSpace.m) {
                            if let data = draft.imageData, let img = EntryImageCache.full(data) {
                                HStack {
                                    Spacer()
                                    Image(uiImage: img)
                                        .resizable()
                                        .scaledToFit()
                                        .frame(width: 96, height: 96)
                                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                                    Spacer()
                                }
                            }
                            PhotosPicker(selection: $picked, matching: .images) {
                                HStack(spacing: 6) {
                                    Image(systemName: "photo.on.rectangle")
                                        .font(.system(size: 13, weight: .medium))
                                    Text(draft.imageData == nil ? "Importer une image" : "Changer l'image")
                                        .font(.system(size: 14, weight: .medium))
                                }
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(RoundedRectangle(cornerRadius: KixouTheme.controlRadius, style: .continuous)
                                    .fill(KixouTheme.cardRaised))
                                .overlay {
                                    RoundedRectangle(cornerRadius: KixouTheme.controlRadius, style: .continuous)
                                        .strokeBorder(KixouTheme.stroke, lineWidth: 1)
                                }
                                .foregroundStyle(KixouTheme.text)
                            }
                            Text("Un bundle ID est obligatoire pour préparer cette icône. Le nom peut rester vide (libellé masqué, comme sur le bureau).")
                                .font(KixouType.note)
                                .foregroundStyle(KixouTheme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.horizontal, KixouTheme.gutter)
                .padding(.top, KixouSpace.xs)
                .padding(.bottom, KixouSpace.xxl)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(KixouBackground())
            .navigationTitle("Icône")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { onCancel() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { onSave(draft) }
                        .fontWeight(.semibold)
                }
            }
            .onChange(of: picked) { _, item in
                Task {
                    if let raw = try? await item?.loadTransferable(type: Data.self),
                       let image = UIImage(data: raw),
                       let png = image.pngData() {
                        draft.imageData = png
                    }
                }
            }
        }
    }
}
