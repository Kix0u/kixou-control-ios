import SwiftUI

/// One WorkSlop tweak group: the features of its catalog section as native
/// toggles, plus the PosterBoard files entry when relevant.
struct WorkSlopTweaksView: View {
    let group: WorkSlopGroup
    @EnvironmentObject private var selection: SelectionStore
    @EnvironmentObject private var status: StatusStore

    private var features: [Feature] {
        FeatureCatalog.features(in: group.catalogSection)
    }

    private var enabledCount: Int {
        features.filter { selection.isOn($0.id) }.count
    }

    var body: some View {
        List {
            Section {
                Text(group.blurb)
                    .font(.subheadline)
                    .foregroundStyle(KixouTheme.secondary)
                if !status.unlocked {
                    Label(WorkSlopText.lockedGate, systemImage: "lock.fill")
                        .font(.footnote)
                        .foregroundStyle(KixouTheme.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if features.isEmpty {
                Section {
                    EmptyStateRow(text: T("Aucun tweak dans cette catégorie."))
                } footer: {
                    Text(group.footer)
                }
            } else {
                Section {
                    ForEach(features) { feature in
                        WorkSlopFeatureRow(feature: feature)
                    }
                } header: {
                    Text("Options · \(enabledCount)/\(features.count)")
                } footer: {
                    Text(group.footer)
                }
            }

            if group.id == "posterboard" {
                Section(T("Fichiers")) {
                    NavigationLink {
                        WorkSlopPosterBoardView()
                    } label: {
                        Label(T("Fichiers PosterBoard"), systemImage: "rectangle.on.rectangle")
                    }
                }
            }
        }
        .navigationTitle(group.title)
        .navigationBarTitleDisplayMode(.large)
    }
}
