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
        List {
            if !gestalt.hasDocument {
                Section {
                    EmptyStateRow(text: "Aucun document chargé. Ouvre les préréglages pour lire l'appareil ou importer un plist.")
                }
            } else {
                Section {
                    Text("Modifie les champs typés du MobileGestalt de l'appareil ou d'un fichier local. Les champs d'identité (UDID, numéro de série, puce) sont protégés côté appareil.")
                        .font(.footnote)
                        .foregroundStyle(KixouTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        editing = FieldEditorTarget(key: nil, kind: .string, text: "", originalValue: nil)
                    } label: {
                        Label("Ajouter un champ", systemImage: "plus.circle")
                    }
                } header: {
                    Text("Champs CacheExtra (\(gestalt.working?.extra.count ?? 0) clés)")
                } footer: {
                    if gestalt.changeCount > 0 {
                        Text("\(gestalt.changeCount) modification(s) en attente. Applique depuis les préréglages ou l'écran Modifications.")
                    } else if allKeys.count > 400 {
                        Text("Affichage limité aux 400 premiers champs (\(allKeys.count) au total). Précise la recherche.")
                    }
                }
                if allKeys.isEmpty {
                    Section {
                        EmptyStateRow(text: "Aucun champ ne correspond à cette recherche.")
                    }
                } else {
                    Section {
                        ForEach(Array(allKeys.prefix(400)), id: \.self) { key in
                            fieldRow(key)
                        }
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "Rechercher une clé ou une valeur")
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

    @ViewBuilder
    private func fieldRow(_ key: String) -> some View {
        let value = gestalt.working?.extra[key]
        let kind = value.map { PlistValueKind.detect($0) } ?? .string
        let changed = gestalt.changeKeys.contains(key)
        HStack(alignment: .center, spacing: 8) {
            Button {
                editing = FieldEditorTarget(key: key, kind: kind,
                                            text: value.map { PlistValueKind.detect($0).text(for: $0) } ?? "",
                                            originalValue: value)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(key)
                            .font(.system(.subheadline, design: .monospaced))
                            .foregroundStyle(changed ? KixouTheme.accent : KixouTheme.text)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        TechBadge(text: kind.rawValue, tone: changed ? .orange : .neutral)
                    }
                    Text(value.map(preview) ?? "absent")
                        .font(.system(.footnote, design: .monospaced))
                        .foregroundStyle(KixouTheme.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button(role: .destructive) {
                pendingDelete = key
            } label: {
                Image(systemName: "trash")
                    .font(.footnote.weight(.semibold))
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Supprimer le champ \(key)")
        }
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
            Form {
                Section("Clé") {
                    TextField("Clé CacheExtra", text: $key)
                        .font(.system(.body, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section("Type") {
                    Picker("Type", selection: $kind) {
                        ForEach(PlistValueKind.allCases) { value in
                            Text(value.rawValue).tag(value)
                        }
                    }
                }
                Section {
                    TextEditor(text: $text)
                        .font(.system(.body, design: .monospaced))
                        .frame(minHeight: 160)
                } header: {
                    Text("Valeur")
                } footer: {
                    Text(kindHint)
                }
                if let errorText {
                    Section {
                        Label(errorText, systemImage: "xmark.octagon.fill")
                            .font(.footnote)
                            .foregroundStyle(KixouTheme.red)
                    }
                }
                Section {
                    Button {
                        save()
                    } label: {
                        Label("Enregistrer dans le document", systemImage: "checkmark.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(KixouTheme.green)
                } footer: {
                    if target.key != nil {
                        Text("Renommer la clé remplace l'ancienne clé dans CacheExtra. Une valeur inchangée garde son type et sa précision d'origine.")
                    }
                }
            }
            .navigationTitle(target.key == nil ? "Nouveau champ" : "Modifier le champ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Annuler") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Enregistrer") { save() }
                        .fontWeight(.semibold)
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
