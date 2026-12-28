// SPDX-License-Identifier: GPL-3.0-only
// GestaltMoon — pastilles d'app (eliyaabouei-cloud, GNU GPL v3), écran natif
// Kixou Aurora : définir ou vider la pastille de chaque app, tout effacer.

import SwiftUI

struct BadgesView: View {
    @StateObject private var model = BadgeModel()
    @State private var query = ""
    @State private var editing: AppBadgeItem?
    @State private var draft = ""
    @State private var showRespring = false

    private var filtered: [AppBadgeItem] {
        guard !query.isEmpty else { return model.items }
        return model.items.filter {
            $0.displayName.localizedCaseInsensitiveContains(query)
                || $0.bundleID.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        List {
            Section {
                Text(T("La pastille est écrite dans la base FrontBoard (SBApplicationBadgeKey). Un respring applique le changement."))
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if model.busy {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(T("Lecture des pastilles…"))
                            .font(.subheadline)
                            .foregroundStyle(KixouTheme.secondary)
                    }
                }
                if model.suggestRespring {
                    Button {
                        model.suggestRespring = false
                        showRespring = true
                    } label: {
                        Label(GMText("Refresh SpringBoard"), systemImage: "arrow.clockwise")
                    }
                }
            }

            if model.items.isEmpty && !model.busy {
                Section {
                    EmptyStateRow(text: model.loaded
                                  ? T("Aucune app avec une pastille ou une entrée dans la base FrontBoard.")
                                  : T("Lecture impossible. Vérifiez l'accès worse_query puis relisez."))
                }
            } else {
                Section {
                    ForEach(filtered) { item in
                        Button {
                            draft = item.badge
                            editing = item
                        } label: {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.displayName)
                                        .font(.body)
                                        .foregroundStyle(KixouTheme.text)
                                        .lineLimit(1)
                                    Text(item.bundleID)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(KixouTheme.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 8)
                                TechBadge(text: item.badge.isEmpty ? T("AUCUNE") : item.badge,
                                          tone: item.badge.isEmpty ? .neutral : .red)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(model.busy)
                    }
                } header: {
                    Text("Applications · \(filtered.count)")
                } footer: {
                    Text(T("Touchez une app pour définir un nombre ou un texte, ou vider sa pastille."))
                }
            }

            Section {
                Button(role: .destructive) {
                    Task { await model.clearAll() }
                } label: {
                    Label(GMText("Clear All App Badges"), systemImage: "trash")
                }
                .disabled(model.busy || model.items.isEmpty)
                Button {
                    Task { await model.load(force: true) }
                } label: {
                    Label(GMText("Reload"), systemImage: "arrow.clockwise")
                }
                .disabled(model.busy)
            }
        }
        .searchable(text: $query, prompt: Text(T("Rechercher une app")))
        .navigationTitle(GMText("App Badges"))
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $showRespring) { NeoSpringView() }
        .kitAlert(GMText("App Badges"), message: $model.message)
        .task { await model.load() }
        .alert(T("Pastille de %@", String(describing: editing?.displayName ?? "")), isPresented: Binding(
            get: { editing != nil },
            set: { if !$0 { editing = nil } }
        )) {
            TextField(T("Nombre ou texte"), text: $draft)
            Button(T("Définir")) {
                if let item = editing {
                    let value = draft
                    Task { await model.setBadge(value, for: item.bundleID) }
                }
                editing = nil
            }
            Button(T("Vider"), role: .destructive) {
                if let item = editing {
                    Task { await model.setBadge("", for: item.bundleID) }
                }
                editing = nil
            }
            Button(T("Annuler"), role: .cancel) { editing = nil }
        } message: {
            Text(T("Entrez un nombre ou un texte court. « Vider » retire la pastille de cette app."))
        }
    }
}
