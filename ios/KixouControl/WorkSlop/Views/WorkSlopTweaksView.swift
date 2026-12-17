import SwiftUI

/// One WorkSlop tweak group: the features of its catalog section as
/// console toggles, plus the PosterBoard files entry when relevant.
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
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                KixouCard(title: group.title,
                          icon: group.icon,
                          badge: "\(enabledCount)/\(features.count)",
                          badgeTone: enabledCount > 0 ? .cyan : .neutral) {
                    VStack(alignment: .leading, spacing: KixouSpace.s) {
                        Text(group.blurb)
                            .font(.system(size: 13))
                            .foregroundStyle(KixouTheme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if !status.unlocked {
                            Text("Verrouillé : importe le fichier d'appairage et démarre le tunnel VPN (LocalDevVPN) pour activer les interrupteurs.")
                                .font(KixouType.note)
                                .foregroundStyle(KixouTheme.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                if features.isEmpty {
                    KixouCard(title: "Options", icon: "slider.horizontal.3") {
                        EmptyStateRow(text: "Aucun tweak dans cette catégorie.")
                    }
                } else {
                    KixouCard(title: "Options", icon: "slider.horizontal.3") {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(features.enumerated()), id: \.element.id) { index, feature in
                                if index > 0 { WorkSlopDivider() }
                                WorkSlopFeatureRow(feature: feature)
                            }
                        }
                    }
                }

                if group.id == "posterboard" {
                    KixouCard(title: "Fichiers", icon: "folder") {
                        NavigationLink {
                            WorkSlopPosterBoardView()
                        } label: {
                            KixouLinkRow(title: "Fichiers PosterBoard",
                                         subtitle: "Importer des .tendies et des modèles .batter",
                                         icon: "rectangle.on.rectangle")
                        }
                        .buttonStyle(KixouPressStyle())
                    }
                }

                Text(group.footer)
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
        .navigationTitle(group.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
