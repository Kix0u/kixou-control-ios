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
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                editorCard
                resultCard
            }
            .padding(.horizontal, KixouTheme.gutter)
            .padding(.top, KixouSpace.xs)
            .padding(.bottom, KixouSpace.xxl)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(KixouBackground())
        .navigationTitle("Lean 4")
        .navigationBarTitleDisplayMode(.inline)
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

    private var editorCard: some View {
        KixouCard(title: "Éditeur Lean",
                  icon: "chevron.left.forwardslash.chevron.right",
                  badge: statusBadge,
                  badgeTone: statusTone) {
            HStack(spacing: KixouSpace.s) {
                examplesMenu
                Spacer(minLength: KixouSpace.xs)
                MiniButton(title: "Vider", icon: "trash", tone: .neutral) {
                    if code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        api.showToast("L'éditeur est vide", tone: .warning)
                    } else {
                        showClearConfirm = true
                    }
                }
            }

            symbolBar

            TextEditor(text: $code)
                .font(.system(size: 13, weight: .regular, design: .monospaced))
                .scrollContentBackground(.hidden)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .foregroundStyle(KixouTheme.text)
                .frame(height: 240)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(KixouTheme.cardRaised))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(KixouTheme.stroke, lineWidth: 1))

            VStack(alignment: .leading, spacing: KixouSpace.xs) {
                Text(statusHint)
                    .font(KixouType.note)
                    .foregroundStyle(status.isAvailable && api.leanStatusError == nil
                        ? KixouTheme.muted : KixouTheme.orange)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Délai maximal : 20 s · un seul calcul à la fois sur le PC.")
                    .font(KixouType.note)
                    .foregroundStyle(KixouTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: KixouSpace.s) {
                runButton
                if api.leanRunning || status.isBusy {
                    ActionButton(title: "Arrêter", icon: "stop.fill",
                                 tone: .orange, filled: false) {
                        KixouHaptics.tap()
                        Task { await api.stopLean() }
                    }
                }
            }
        }
    }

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
            HStack(spacing: 6) {
                Image(systemName: "book")
                    .font(.system(size: 12, weight: .medium))
                Text("Exemples")
                    .font(.system(size: 12, weight: .medium))
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(KixouTheme.text)
            .padding(.horizontal, 10)
            .frame(minHeight: 34)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(KixouTheme.cardRaised))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(KixouTheme.stroke, lineWidth: 1))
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
                            .font(.system(size: 13, weight: .medium, design: .monospaced))
                            .foregroundStyle(KixouTheme.text)
                            .padding(.horizontal, 10)
                            .frame(minWidth: 36, minHeight: 34)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(KixouTheme.cardRaised))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(KixouTheme.stroke, lineWidth: 1))
                    }
                    .buttonStyle(KixouPressStyle())
                    .accessibilityLabel("Insérer \(symbol.label)")
                }
            }
            .padding(.vertical, 1)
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

    private var resultCard: some View {
        KixouCard(title: "Résultat", icon: "terminal",
                  badge: resultBadge, badgeTone: resultTone) {
            if api.leanRunning {
                HStack(spacing: KixouSpace.s) {
                    ProgressView().controlSize(.small).tint(KixouTheme.accent)
                    Text("Exécution de Main.lean…")
                        .font(KixouType.note)
                        .foregroundStyle(KixouTheme.muted)
                }
                outputBox("Exécution en cours…", color: KixouTheme.muted)
            } else if let error = api.leanRunError {
                outputBox(error, color: KixouTheme.red)
            } else if let result = api.leanResult {
                let meta = metaLine(result)
                if !meta.isEmpty {
                    Text(meta)
                        .font(.system(size: 11, weight: .regular, design: .monospaced))
                        .foregroundStyle(KixouTheme.muted)
                }
                let text = displayText(result)
                outputBox(text, color: outputTone(result))
                if !text.isEmpty {
                    HStack(spacing: KixouSpace.s) {
                        MiniButton(title: "Copier", icon: "doc.on.doc", tone: .neutral) {
                            UIPasteboard.general.string = text
                            api.showToast("Sortie copiée", tone: .info)
                        }
                        Spacer(minLength: 0)
                    }
                }
            } else {
                EmptyStateRow(text: "Ton code Lean s'affichera ici.")
            }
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

    private func outputBox(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 12.5, weight: .regular, design: .monospaced))
            .foregroundStyle(color)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(KixouTheme.cardRaised))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(KixouTheme.stroke, lineWidth: 1))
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
