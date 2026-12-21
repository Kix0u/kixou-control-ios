import SwiftUI

// MARK: - Écran « Autre »

/// Annuaire volontairement court : deux entrées seulement, chacune vers une
/// sous-liste. Les onglets ne renvoient jamais vers un autre onglet et chaque
/// écran n'a qu'une seule entrée.
struct AutreView: View {
    var body: some View {
        List {
            Section {
                NavigationLink {
                    SideInstallerHomeView()
                } label: {
                    KixouLinkRow(title: "Control Center",
                                 subtitle: "Installer, signer et gérer des apps sur l'iPhone",
                                 icon: "square.and.arrow.down.on.square",
                                 tone: .cyan)
                }
                NavigationLink {
                    LiveContainerView()
                } label: {
                    KixouLinkRow(title: "LiveContainer",
                                 subtitle: "Lancer des apps iOS invitées sans les installer",
                                 icon: "shippingbox",
                                 tone: .purple)
                }
            } header: {
                Text("Modules")
            }

            Section {
                NavigationLink {
                    AutreToolsView()
                } label: {
                    KixouLinkRow(title: "Outils PC",
                                 subtitle: "Mode nuit, écran distant, réseau, fichiers, système, Lean et audit",
                                 icon: "wrench.and.screwdriver",
                                 tone: .cyan)
                }
            } header: {
                Text("PC")
            }

            Section {
                LabeledContent("Version",
                               value: "v" + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "4.4")
                                    + " (" + (Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") + ")")
            } header: {
                Text("Application")
            } footer: {
                Text("Kixou Control Center · pilotage local du PC et de l'iPhone depuis l'iPhone et l'iPad.")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Autre")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ConnectionStatusButton()
            }
        }
    }
}

// MARK: - Sous-liste des outils PC

/// Sous-table de « Autre » : les outils PC rangés en deux sections. La
/// connexion, les scènes, l'énergie et les processus restent dans leurs
/// onglets (Console, Puissance, Apps) et ne sont pas répétés ici.
struct AutreToolsView: View {
    var body: some View {
        List {
            Section("Pilotage") {
                NavigationLink {
                    NightView()
                } label: {
                    KixouLinkRow(title: "Mode nuit",
                                 subtitle: "Silence, écrans, périphériques et planification",
                                 icon: "moon.stars",
                                 tone: .cyan)
                }
                NavigationLink {
                    ScreenView()
                } label: {
                    KixouLinkRow(title: "Écran distant",
                                 subtitle: "Capture, trackpad, clavier et apps",
                                 icon: "display",
                                 tone: .green)
                }
                NavigationLink {
                    NetworkView()
                } label: {
                    KixouLinkRow(title: "Réseau",
                                 subtitle: "Hotspot, double réseau et diagnostic",
                                 icon: "wifi",
                                 tone: .cyan)
                }
                NavigationLink {
                    FilesView()
                } label: {
                    KixouLinkRow(title: "Fichiers",
                                 subtitle: "Dropzone, partage et presse-papiers",
                                 icon: "folder",
                                 tone: .cyan)
                }
            }

            Section("Système") {
                NavigationLink {
                    SystemView()
                } label: {
                    KixouLinkRow(title: "Système",
                                 subtitle: "Redémarrage, session, diagnostic, alertes, HTTPS et sauvegarde",
                                 icon: "gearshape",
                                 tone: .neutral)
                }
                NavigationLink {
                    LeanView()
                } label: {
                    KixouLinkRow(title: "Lean 4",
                                 subtitle: "Écrire et exécuter du code Lean sur le PC",
                                 icon: "chevron.left.forwardslash.chevron.right",
                                 tone: .cyan)
                }
                NavigationLink {
                    AuditView()
                } label: {
                    KixouLinkRow(title: "Journal d'audit",
                                 subtitle: "Qui a changé quel réglage, avant et après",
                                 icon: "list.bullet",
                                 tone: .neutral)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Outils PC")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ConnectionStatusButton()
            }
        }
    }
}
