import Foundation

// MARK: - API models

/// GET /api/lean/status
struct LeanStatus: Decodable {
    var available: Bool?
    var version: String?
    var busy: Bool?
    var timeoutSec: Int?
    var maxTimeoutSec: Int?
    var maxCodeChars: Int?
    var installHint: String?

    var isAvailable: Bool { available == true }
    var isBusy: Bool { busy == true }
}

/// One message from `lean --json`.
struct LeanDiagnostic: Decodable, Identifiable {
    var severity: String?
    var line: Int?
    var column: Int?
    var message: String?
    var kind: String?

    var id: String {
        "\(severity ?? "")-\(line ?? 0)-\(column ?? 0)-\(message ?? "")"
    }
}

/// Result returned by POST /api/lean/run. Every status shares this schema.
struct LeanRunResult: Decodable {
    var ok: Bool?
    var status: String?
    var message: String?
    var error: String?
    var returncode: Int?
    var durationMs: Int?
    var stdout: String?
    var stderr: String?
    var output: String?
    var diagnostics: [LeanDiagnostic]?
    var warningCount: Int?
    var errorCount: Int?
    var truncated: Bool?
    var timedOut: Bool?
    var mode: String?
    var version: String?

    var effectiveStatus: String { status ?? (ok == true ? "ok" : "error") }
}

/// Result returned by POST /api/lean/stop.
struct LeanStopResult: Decodable {
    var ok: Bool?
    var stopped: Bool?
}

// MARK: - Editor catalog

struct LeanExample: Identifiable {
    let id: String
    let title: String
    let code: String
}

struct LeanSymbol: Identifiable {
    let label: String
    let insert: String

    var id: String { label }
}

enum LeanCatalog {
    static var examples: [LeanExample] { [
        LeanExample(
            id: "decouverte",
            title: T("Découverte — #eval"),
            code: [
                T("-- Bienvenue dans Lean 4 !"),
                "#eval \"Bonjour depuis Lean !\"",
                "#eval 2 + 2 * 10",
                "#eval IO.println \"Salut depuis #eval !\"",
                ""
            ].joined(separator: "\n")
        ),
        LeanExample(
            id: "fonctions",
            title: T("Fonctions & listes"),
            code: [
                "def factorielle : Nat → Nat",
                "  | 0 => 1",
                "  | n + 1 => (n + 1) * factorielle n",
                "",
                "#eval factorielle 5",
                "#eval factorielle 10",
                "#eval [1, 2, 3, 4].map (· * 2)",
                ""
            ].joined(separator: "\n")
        ),
        LeanExample(
            id: "preuves",
            title: T("Preuves avec simp"),
            code: [
                "theorem deux_plus_deux : 2 + 2 = 4 := by",
                "  rfl",
                "",
                "theorem somme_nulle (n : Nat) : n + 0 = n := by",
                "  simp",
                "",
                "#check deux_plus_deux",
                "#check somme_nulle",
                ""
            ].joined(separator: "\n")
        ),
        LeanExample(
            id: "induction",
            title: T("Preuve par induction"),
            code: [
                "theorem add_zero' (n : Nat) : n + 0 = n := by",
                "  induction n with",
                "  | zero => rfl",
                "  | succ n ih =>",
                "    rw [Nat.add_succ, ih]",
                ""
            ].joined(separator: "\n")
        ),
        LeanExample(
            id: "programme",
            title: T("Programme avec main"),
            code: [
                "def main : IO Unit := do",
                "  IO.println \"Bonjour depuis Lean 4 !\"",
                "  let x := 21",
                "  IO.println s!\"x × 2 = {x * 2}\"",
                ""
            ].joined(separator: "\n")
        ),
        LeanExample(
            id: "sorry",
            title: T("Théorème à compléter (sorry)"),
            code: [
                T("-- Lean accepte ce théorème, mais signale le `sorry`."),
                "theorem a_prouver (n : Nat) : n + 0 = n := by",
                "  sorry",
                ""
            ].joined(separator: "\n")
        )
    ] }

    static let symbols: [LeanSymbol] = [
        LeanSymbol(label: "∀", insert: "∀ "),
        LeanSymbol(label: "→", insert: " → "),
        LeanSymbol(label: "↔", insert: " ↔ "),
        LeanSymbol(label: "λ", insert: "λ "),
        LeanSymbol(label: "≤", insert: " ≤ "),
        LeanSymbol(label: "≠", insert: " ≠ "),
        LeanSymbol(label: "∧", insert: " ∧ "),
        LeanSymbol(label: "∨", insert: " ∨ "),
        LeanSymbol(label: "⟨", insert: "⟨"),
        LeanSymbol(label: "⟩", insert: "⟩"),
        LeanSymbol(label: ":=", insert: " := "),
        LeanSymbol(label: "=>", insert: " => "),
        LeanSymbol(label: "by", insert: "by "),
        LeanSymbol(label: "#eval", insert: "#eval "),
        LeanSymbol(label: "#check", insert: "#check "),
        LeanSymbol(label: "sorry", insert: "sorry")
    ]
}
