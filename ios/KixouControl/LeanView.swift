import SwiftUI
import UIKit

/// Lean 4 studio: the iPhone sends the snippet, the PC runs it with the local
/// Lean toolchain. Mirrors the dashboard tab (examples, symbols, stop, output).
struct LeanView: View {
    @EnvironmentObject var api: KixouAPI
    @AppStorage("kixou_lean_draft") private var code = ""

    @State private var didLoad = false
    @State private var showClearConfirm = false

    private var status: LeanStatus { api.leanStatus }

    var body: some View {
        List {
            Section {
                HStack {
                    examplesMenu
                    Spacer(minLength: 8)
                    Button(role: .destructive) {
                        if code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            api.showToast("L'éditeur est vide", tone: .warning)
                        } else {
                            showClearConfirm = true
                        }
                    } label: {
                        Label("Vider", systemImage: "trash")
                    }
                }

                symbolBar
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 0))

                TextEditor(text: $code)
                    .font(.system(.subheadline, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .frame(minHeight: 220)
                    .listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12))

                HStack(spacing: 8) {
                    runButton
                    if api.leanRunning || status.isBusy {
                        ActionButton(title: "Arrêter", icon: "stop.fill",
                                     tone: .orange, filled: false) {
                            KixouHaptics.tap()
                            Task { await api.stopLean() }
                        }
                    }
                }
            } header: {
                HStack {
                    Text("Éditeur Lean")
                    Spacer()
                    TechBadge(text: statusBadge, tone: statusTone)
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(statusHint)
                        .foregroundStyle(status.isAvailable && api.leanStatusError == nil
                            ? Color.secondary : KixouTheme.orange)
                    Text("Délai maximal : 20 s · un seul calcul à la fois sur le PC.")
                }
            }

            Section {
                resultContent
            } header: {
                HStack {
                    Text("Résultat")
                    Spacer()
                    TechBadge(text: resultBadge, tone: resultTone)
                }
            }
        }
        .navigationTitle("Lean 4")
        .navigationBarTitleDisplayMode(.large)
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await api.fetchLeanStatus() }
        .task {
            if !didLoad {
                didLoad = true
                if code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    code = LeanCatalog.examples[0].code
                }
                await api.fetchLeanStatus()
            }
        }
        .task(id: status.isBusy) {
            guard status.isBusy else { return }
            while !Task.isCancelled && api.leanStatus.isBusy {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                guard !Task.isCancelled else { return }
                await api.fetchLeanStatus()
            }
        }
        .confirmationDialog("Effacer l'éditeur ?",
                            isPresented: $showClearConfirm,
                            titleVisibility: .visible) {
            Button("Effacer", role: .destructive) {
                code = ""
                api.leanRunError = nil
                KixouHaptics.warning()
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Le code actuel sera remplacé par un éditeur vide.")
        }
    }

    // MARK: - Editor

    private var examplesMenu: some View {
        Menu {
            ForEach(LeanCatalog.examples) { example in
                Button(example.title) {
                    code = example.code
                    api.leanRunError = nil
                    KixouHaptics.tap()
                    api.showToast("Exemple chargé : \(example.title)", tone: .success)
                }
            }
        } label: {
            Label("Exemples", systemImage: "book")
        }
    }

    private var symbolBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(LeanCatalog.symbols) { symbol in
                    Button {
                        insert(symbol)
                    } label: {
                        Text(symbol.label)
                            .font(.system(.subheadline, design: .monospaced))
                            .frame(minWidth: 32, minHeight: 28)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel("Insérer \(symbol.label)")
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var runButton: some View {
        let available = status.isAvailable && !status.isBusy && !api.leanRunning && api.leanStatusError == nil
        return ActionButton(title: api.leanRunning ? "Exécution…" : "Exécuter",
                            icon: api.leanRunning ? nil : "play.fill",
                            tone: .cyan) {
            KixouHaptics.tap()
            Task { await api.runLean(code: code) }
        }
        .disabled(!available)
        .opacity(available ? 1 : 0.55)
    }

    private var statusBadge: String {
        if api.leanStatusError != nil { return "PC INJOIGNABLE" }
        if status.isAvailable {
            let version = (status.version ?? "").trimmingCharacters(in: .whitespaces)
            return version.isEmpty ? "LEAN 4" : "LEAN \(version)"
        }
        return "INDISPONIBLE"
    }

    private var statusTone: KixouTone {
        if api.leanStatusError != nil || !status.isAvailable { return .red }
        return status.isBusy ? .orange : .green
    }

    private var statusHint: String {
        if let error = api.leanStatusError {
            return "Impossible de joindre le PC : \(error)"
        }
        if status.isAvailable {
            if status.isBusy && !api.leanRunning {
                return "Un calcul Lean est déjà en cours sur le PC. Tu peux l'arrêter ou attendre la fin."
            }
            return "Lean \(status.version ?? "4") est prêt sur le PC. Le code s'exécute sur le PC ; l'iPhone n'envoie que le texte."
        }
        return status.installHint ?? "Lean 4 n'est pas détecté sur le PC."
    }

    private func insert(_ symbol: LeanSymbol) {
        code += symbol.insert
        KixouHaptics.tap()
    }

    // MARK: - Result

    @ViewBuilder
    private var resultContent: some View {
        if api.leanRunning {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Exécution de Main.lean…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            outputText("Exécution en cours…", color: KixouTheme.secondary)
        } else if let error = api.leanRunError {
            outputText(error, color: KixouTheme.red)
        } else if let result = api.leanResult {
            let meta = metaLine(result)
            if !meta.isEmpty {
                Text(meta)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
            let text = displayText(result)
            outputText(text, color: outputTone(result))
            if !text.isEmpty {
                Button {
                    UIPasteboard.general.string = text
                    api.showToast("Sortie copiée", tone: .info)
                } label: {
                    Label("Copier la sortie", systemImage: "doc.on.doc")
                }
            }
        } else {
            EmptyStateRow(text: "Ton code Lean s'affichera ici.")
        }
    }

    private var resultBadge: String {
        if api.leanRunning { return "EN COURS" }
        if api.leanRunError != nil { return "ERREUR" }
        guard let result = api.leanResult else { return "PRÊT" }
        switch result.effectiveStatus {
        case "ok": return "OK"
        case "timeout": return "DÉLAI"
        case "stopped": return "ARRÊTÉ"
        case "unavailable": return "INDISPONIBLE"
        case "busy": return "OCCUPÉ"
        default: return "ERREUR"
        }
    }

    private var resultTone: KixouTone {
        if api.leanRunning { return .orange }
        if api.leanRunError != nil { return .red }
        guard let result = api.leanResult else { return .neutral }
        switch result.effectiveStatus {
        case "ok":
            return (result.warningCount ?? 0) > 0 ? .orange : .green
        case "timeout", "unavailable":
            return .red
        case "stopped", "busy":
            return .orange
        default:
            return .red
        }
    }

    private func outputText(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(.footnote, design: .monospaced))
            .foregroundStyle(color)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func displayText(_ result: LeanRunResult) -> String {
        let output = (result.output ?? "").trimmingCharacters(in: .newlines)
        if !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return output }
        if result.effectiveStatus == "ok" { return "✓ Code vérifié, aucune sortie." }
        return result.message ?? result.error ?? "Aucune sortie."
    }

    private func outputTone(_ result: LeanRunResult) -> Color {
        switch result.effectiveStatus {
        case "ok":
            return (result.warningCount ?? 0) > 0 ? KixouTheme.orange : KixouTheme.text
        case "stopped", "busy":
            return KixouTheme.orange
        default:
            return KixouTheme.red
        }
    }

    private func metaLine(_ result: LeanRunResult) -> String {
        var parts: [String] = []
        if let version = result.version ?? status.version, !version.isEmpty {
            parts.append("Lean \(version)")
        }
        if let duration = result.durationMs {
            parts.append("\(Fmt.number(Double(duration) / 1000.0, digits: 2)) s")
        }
        if let warnings = result.warningCount, warnings > 0 {
            parts.append("\(warnings) avertissement\(warnings > 1 ? "s" : "")")
        }
        if let errors = result.errorCount, errors > 0 {
            parts.append("\(errors) erreur\(errors > 1 ? "s" : "")")
        }
        if result.mode == "run" {
            parts.append("main exécuté")
        } else if result.mode == "check" {
            parts.append("vérification")
        }
        return parts.joined(separator: " · ")
    }
}
