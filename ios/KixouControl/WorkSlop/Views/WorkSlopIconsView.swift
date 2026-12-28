import SwiftUI
import PhotosUI

/// Custom icons: the user's own staged icons plus the iOS 18 icon pack
/// (Light, Dark, Tinted and the seven tinted colours).
struct WorkSlopIconsView: View {
    @EnvironmentObject private var iconStage: IconStage
    @State private var editingDraft: CustomIconEntry?

    private let variants: [IconVariant] = IconVariant.allCases

    var body: some View {
        List {
            yourIconsSection

            ForEach(variants, id: \.label) { variant in
                variantSection(variant)
            }

            Section {
                Text(T("Pack d'icônes iOS 18 par catwithabaloon (v2.0), identique à WorkSlop Desktop v15."))
                    .font(.caption)
                    .foregroundStyle(KixouTheme.secondary)
            }
        }
        .navigationTitle(T("Icônes personnalisées"))
        .navigationBarTitleDisplayMode(.large)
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

    private var yourIconsSection: some View {
        Section {
            if iconStage.entries.isEmpty {
                Text(T("Aucune icône personnalisée. Ajoutez une icône (image + nom + bundle ID) ou choisissez-en dans la galerie ci-dessous."))
                    .font(.subheadline)
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(iconStage.entries) { entry in
                    HStack(spacing: 12) {
                        WorkSlopIconThumb(data: entry.imageData, size: 42)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.appName.isEmpty ? T("App sans nom") : entry.appName)
                                .font(.body)
                                .foregroundStyle(KixouTheme.text)
                                .lineLimit(1)
                            Text(entry.bundleID.isEmpty ? T("Bundle ID non défini") : entry.bundleID)
                                .font(.caption.monospaced())
                                .foregroundStyle(KixouTheme.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Button {
                            editingDraft = entry
                        } label: {
                            Image(systemName: "pencil")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(T("Modifier %@", String(describing: entry.appName)))
                        Button(role: .destructive) {
                            if let i = iconStage.entries.firstIndex(where: { $0.id == entry.id }) {
                                iconStage.remove(at: IndexSet(integer: i))
                                KixouHaptics.warning()
                            }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(T("Supprimer %@", String(describing: entry.appName)))
                    }
                }
            }

            Button {
                KixouHaptics.tap()
                let idx = iconStage.addBlank()
                editingDraft = iconStage.entries[idx]
            } label: {
                Label(T("Ajouter une icône"), systemImage: "plus")
            }
        } header: {
            Text(T("Mes icônes · %@", String(describing: iconStage.entries.count)))
        } footer: {
            Text(T("Choisissez une image, un nom d'app et son bundle ID (ex. com.apple.mobilesafari). Les icônes préparées sont écrites comme web clips par le même payload que les thèmes d'icônes du bureau."))
        }
    }

    // MARK: - Galleries

    private func icons(for variant: IconVariant) -> [IOS18Icon] {
        variant == .tinted ? IOS18IconCatalog.tintedIcons : IOS18IconCatalog.icons(for: variant)
    }

    private func variantSection(_ variant: IconVariant) -> some View {
        let list = icons(for: variant)
        return Section {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4),
                      spacing: 10) {
                ForEach(list) { icon in
                    WorkSlopGalleryCell(icon: icon, variant: variant)
                }
            }
            .padding(.vertical, 4)

            Button {
                for icon in list {
                    guard let data = variantData(icon: icon, variant: variant) else { continue }
                    iconStage.stage(CustomIconEntry(bundleID: icon.bundleID,
                                                    appName: icon.name,
                                                    imageData: data))
                }
                KixouHaptics.success()
            } label: {
                Label(T("Tout sélectionner"), systemImage: "checkmark.circle")
            }
        } header: {
            Text("\(WorkSlopText.variantTitle(variant)) · \(list.count)")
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
                .fill(Color(.tertiarySystemFill))
                .frame(width: size, height: size)
                .overlay {
                    Image(systemName: "app")
                        .font(.system(size: max(12, size * 0.34)))
                        .foregroundStyle(KixouTheme.secondary)
                }
        }
    }
}

// MARK: - Gallery cell

/// One icon of an iOS 18 gallery. A tap (re)stages the app icon with the
/// variant shown here: all galleries share the same bundle IDs, so tapping
/// another variant of a staged app replaces it instead of removing it.
/// Removal lives in « Mes icônes » (trash button).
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
            guard let data else { return }
            iconStage.stage(CustomIconEntry(bundleID: icon.bundleID,
                                            appName: icon.name,
                                            imageData: data))
            KixouHaptics.tap()
        } label: {
            VStack(spacing: 4) {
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
                            .fill(Color(.tertiarySystemFill))
                            .frame(width: 46, height: 46)
                            .overlay {
                                Image(systemName: "app")
                                    .font(.system(size: 16))
                                    .foregroundStyle(KixouTheme.secondary)
                            }
                    }
                    Image(systemName: staged ? "checkmark.circle.fill" : "plus.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(staged ? KixouTheme.green : KixouTheme.accent)
                        .background(Color(.systemBackground), in: Circle())
                        .offset(x: 5, y: 5)
                }
                Text(icon.name)
                    .font(.caption2)
                    .foregroundStyle(staged ? KixouTheme.text : KixouTheme.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(staged ? Color(.tertiarySystemFill) : Color.clear,
                        in: RoundedRectangle(cornerRadius: KixouTheme.controlRadius, style: .continuous))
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
            Form {
                Section("Application") {
                    TextField(T("Nom de l'app"), text: $draft.appName)
                        .textInputAutocapitalization(.words)
                    TextField(String("Bundle ID"), text: $draft.bundleID)
                        .font(.body.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Section {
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
                        Label(draft.imageData == nil ? T("Importer une image") : T("Changer l'image"),
                              systemImage: "photo.on.rectangle")
                    }
                } header: {
                    Text(T("Image de l'icône"))
                } footer: {
                    Text(T("Un bundle ID est obligatoire pour préparer cette icône. Le nom peut rester vide (libellé masqué, comme sur le bureau)."))
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(T("Icône"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(T("Annuler")) { onCancel() }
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
