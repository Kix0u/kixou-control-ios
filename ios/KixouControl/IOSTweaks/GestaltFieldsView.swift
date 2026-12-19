import SwiftUI

struct FieldEditorTarget: Identifiable {
    let id = UUID()
    let key: String?
    let kind: PlistValueKind
    let text: String
    let originalValue: Any?
}

/// MG Control: typed CacheExtra field editor (search, add, edit, rename, remove).
struct GestaltFieldsView: View {
    @EnvironmentObject private var gestalt: GestaltTweaksStore
    @State private var query = ""
    @State private var editing: FieldEditorTarget?
    @State private var pendingDelete: String?

    private var allKeys: [String] {
        let keys = (gestalt.working?.extra ?? [:]).keys.sorted()
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return keys }
        return keys.filter { key in
            if key.lowercased().contains(needle) { return true }
            if let value = gestalt.working?.extra[key] {
                return PlistValueKind.detect(value).text(for: value).lowercased().contains(needle)
            }
            return false
        }
    }

    private func preview(_ value: Any) -> String {
        let text = PlistValueKind.detect(value).text(for: value).replacingOccurrences(of: "\n", with: " ")
        return text.count > 140 ? String(text.prefix(140)) + "…" : text
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                if !gestalt.hasDocument {
                    KixouCard {
                        EmptyStateRow(text: "Aucun document chargé.\nOuvre les préréglages pour lire l'appareil ou importer un plist.")
                    }
                } else {
                    topCard
                    if allKeys.isEmpty {
                        KixouCard { EmptyStateRow(text: "Aucun champ ne correspond à cette recherche.") }
                    } else {
                        LazyVStack(spacing: 8) {
                            ForEach(Array(allKeys.prefix(400)), id: \.self) { key in
                                fieldRow(key)
                            }
                        }
                        if allKeys.count > 400 {
                            Text("Affichage limité aux 400 premiers champs (\(allKeys.count) au total). Précise la recherche.")
                                .font(.system(size: 11))
                                .foregroundStyle(KixouTheme.muted)
                        }
                    }
                }
            }
            .padding(.horizontal, KixouSpace.page)
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .background(KixouBackground())
        .navigationTitle("MG Control")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { target in
            FieldEditorSheet(target: target) { draft in
                try gestalt.stage(draft)
            }
        }
        .kitAlert("MobileGestalt", message: $gestalt.message)
        .alert("Supprimer ce champ ?", isPresented: Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        )) {
            Button("Annuler", role: .cancel) { pendingDelete = nil }
            Button("Supprimer", role: .destructive) {
                if let key = pendingDelete { gestalt.removeField(key) }
                pendingDelete = nil
            }
        } message: {
            Text(pendingDelete.map { "Le champ \($0) sera retiré de CacheExtra. La suppression est appliquée au document de travail et reste annulable avant écriture." } ?? "")
        }
    }

    private var topCard: some View {
        KixouCard(title: "Champs CacheExtra", icon: "square.and.pencil",
                  badge: "\(gestalt.working?.extra.count ?? 0) CLÉS", badgeTone: .purple) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Modifie les champs typés du MobileGestalt de l'appareil ou d'un fichier local. Les champs d'identité (UDID, numéro de série, puce) sont protégés côté appareil.")
                    .font(.system(size: 12))
                    .foregroundStyle(KixouTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                KITTextField(placeholder: "Rechercher une clé ou une valeur", text: $query)
                ActionButton(title: "Ajouter un champ", icon: "plus.circle.fill", tone: .cyan, compact: true) {
                    editing = FieldEditorTarget(key: nil, kind: .string, text: "", originalValue: nil)
                }
                if gestalt.changeCount > 0 {
                    Text("\(gestalt.changeCount) modification(s) en attente. Applique depuis les préréglages ou l'écran Modifications.")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(KixouTheme.accent)
                }
            }
        }
    }

    private func fieldRow(_ key: String) -> some View {
        let value = gestalt.working?.extra[key]
        let kind = value.map { PlistValueKind.detect($0) } ?? .string
        let changed = gestalt.changeKeys.contains(key)
        return HStack(alignment: .center, spacing: 8) {
            Button {
                editing = FieldEditorTarget(key: key, kind: kind,
                                            text: value.map { PlistValueKind.detect($0).text(for: $0) } ?? "",
                                            originalValue: value)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(key)
                            .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(changed ? KixouTheme.accent : KixouTheme.text)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        TechBadge(text: kind.rawValue, tone: changed ? .orange : .neutral)
                    }
                    Text(value.map(preview) ?? "absent")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(KixouTheme.muted)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(KixouPressStyle())
            MiniButton(title: "", icon: "trash", tone: .red) {
                pendingDelete = key
            }
            .accessibilityLabel("Supprimer le champ \(key)")
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(changed ? KixouTheme.accent.opacity(0.08) : KixouTheme.card.opacity(0.85))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(changed ? KixouTheme.accent.opacity(0.35) : KixouTheme.stroke, lineWidth: 1)
        )
    }
}

struct FieldEditorSheet: View {
    let target: FieldEditorTarget
    let onSave: (FieldDraft) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var key: String
    @State private var kind: PlistValueKind
    @State private var text: String
    @State private var errorText: String?

    init(target: FieldEditorTarget, onSave: @escaping (FieldDraft) throws -> Void) {
        self.target = target
        self.onSave = onSave
        _key = State(initialValue: target.key ?? "")
        _kind = State(initialValue: target.kind)
        _text = State(initialValue: target.text)
    }

    private var kindHint: String {
        switch kind {
        case .string: return "Texte libre."
        case .integer: return "Nombre entier, par exemple 1 ou 42 (64 bits signé ou non signé)."
        case .real: return "Nombre décimal fini, par exemple 3.14."
        case .boolean: return "true / false (1 / 0 acceptés)."
        case .date: return "Date ISO 8601, par exemple 2026-11-09T12:00:00Z."
        case .data: return "Données encodées en Base64."
        case .array: return "Fragment XML plist d'un tableau : <array>…</array>."
        case .dictionary: return "Fragment XML plist d'un dictionnaire : <dict>…</dict>."
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("CLÉ")
                            .font(.system(size: 10.5, weight: .bold, design: .rounded))
                            .tracking(1.2)
                            .foregroundStyle(KixouTheme.muted)
                        KITTextField(placeholder: "Clé CacheExtra", text: $key)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("TYPE")
                            .font(.system(size: 10.5, weight: .bold, design: .rounded))
                            .tracking(1.2)
                            .foregroundStyle(KixouTheme.muted)
                        Picker("Type", selection: $kind) {
                            ForEach(PlistValueKind.allCases) { value in
                                Text(value.rawValue).tag(value)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(KixouTheme.accent)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("VALEUR")
                            .font(.system(size: 10.5, weight: .bold, design: .rounded))
                            .tracking(1.2)
                            .foregroundStyle(KixouTheme.muted)
                        TextEditor(text: $text)
                            .font(.system(size: 12.5, design: .monospaced))
                            .foregroundStyle(KixouTheme.text)
                            .scrollContentBackground(.hidden)
                            .padding(8)
                            .frame(minHeight: 180)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(KixouTheme.cardRaised.opacity(0.85))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(KixouTheme.stroke, lineWidth: 1)
                            )
                        Text(kindHint)
                            .font(.system(size: 11.5))
                            .foregroundStyle(KixouTheme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let errorText {
                        KITNotice(text: errorText, tone: .red, icon: "xmark.octagon.fill")
                    }
                    ActionButton(title: "Enregistrer dans le document", icon: "checkmark.circle.fill", tone: .green) {
                        save()
                    }
                    if target.key != nil {
                        Text("Renommer la clé remplace l'ancienne clé dans CacheExtra. Une valeur inchangée garde son type et sa précision d'origine.")
                            .font(.system(size: 11))
                            .foregroundStyle(KixouTheme.muted)
                    }
                }
                .padding(18)
            }
            .background(KixouBackground())
            .navigationTitle(target.key == nil ? "Nouveau champ" : "Modifier le champ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Annuler") { dismiss() }
                        .foregroundStyle(KixouTheme.secondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Enregistrer") { save() }
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(KixouTheme.accent)
                }
            }
        }
        .presentationDetents([.large])
    }

    private func save() {
        do {
            let draft = FieldDraft(originalKey: target.key, key: key, kind: kind, text: text, originalValue: target.originalValue)
            try onSave(draft)
            KixouHaptics.success()
            dismiss()
        } catch {
            errorText = error.localizedDescription
            KixouHaptics.error()
        }
    }
}
