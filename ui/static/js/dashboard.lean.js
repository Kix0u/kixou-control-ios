/**
 * Kixou Control Center — Dashboard engine v3 (Lean 4 studio)
 * Mobile code editor, examples, symbol bar, snippets and runner.
 *
 * Loaded as a classic script in order with the other dashboard.*.js files.
 * Top-level declarations are shared across those scripts.
 */
"use strict";

  const LEAN_DRAFT_KEY = "kixou.lean.draft.v1";
  const LEAN_SNIPPETS_KEY = "kixou.lean.snippets.v1";
  const LEAN_MAX_SNIPPETS = 40;

  const LEAN_EXAMPLES = [
    {
      id: "decouverte",
      title: "Découverte — #eval",
      code: [
        "-- Bienvenue dans Lean 4 !",
        '#eval "Bonjour depuis Lean !"',
        "#eval 2 + 2 * 10",
        '#eval IO.println "Salut depuis #eval !"',
        "",
      ].join("\n"),
    },
    {
      id: "fonctions",
      title: "Fonctions & listes",
      code: [
        "def factorielle : Nat → Nat",
        "  | 0 => 1",
        "  | n + 1 => (n + 1) * factorielle n",
        "",
        "#eval factorielle 5",
        "#eval factorielle 10",
        "#eval [1, 2, 3, 4].map (· * 2)",
        "",
      ].join("\n"),
    },
    {
      id: "preuves",
      title: "Preuves avec simp",
      code: [
        "theorem deux_plus_deux : 2 + 2 = 4 := by",
        "  rfl",
        "",
        "theorem somme_nulle (n : Nat) : n + 0 = n := by",
        "  simp",
        "",
        "#check deux_plus_deux",
        "#check somme_nulle",
        "",
      ].join("\n"),
    },
    {
      id: "induction",
      title: "Preuve par induction",
      code: [
        "theorem add_zero' (n : Nat) : n + 0 = n := by",
        "  induction n with",
        "  | zero => rfl",
        "  | succ n ih =>",
        "    rw [Nat.add_succ, ih]",
        "",
      ].join("\n"),
    },
    {
      id: "programme",
      title: "Programme avec main",
      code: [
        "def main : IO Unit := do",
        '  IO.println "Bonjour depuis Lean 4 !"',
        "  let x := 21",
        '  IO.println s!"x × 2 = {x * 2}"',
        "",
      ].join("\n"),
    },
    {
      id: "sorry",
      title: "Théorème à compléter (sorry)",
      code: [
        "-- Lean accepte ce théorème, mais signale le `sorry`.",
        "theorem a_prouver (n : Nat) : n + 0 = n := by",
        "  sorry",
        "",
      ].join("\n"),
    },
  ];

  const LEAN_SYMBOLS = [
    { label: "∀", insert: "∀ " },
    { label: "→", insert: " → " },
    { label: "↔", insert: " ↔ " },
    { label: "λ", insert: "λ " },
    { label: "≤", insert: " ≤ " },
    { label: "≠", insert: " ≠ " },
    { label: "∧", insert: " ∧ " },
    { label: "∨", insert: " ∨ " },
    { label: "⟨", insert: "⟨" },
    { label: "⟩", insert: "⟩" },
    { label: ":=", insert: " := " },
    { label: "=>", insert: " => " },
    { label: "by", insert: "by " },
    { label: "#eval", insert: "#eval " },
    { label: "#check", insert: "#check " },
    { label: "sorry", insert: "sorry" },
  ];

  const leanState = {
    ready: false,
    available: false,
    version: null,
    serverBusy: false,
    running: false,
    stopRequested: false,
    busyTimer: 0,
    draftTimer: 0,
    snippets: [],
    lastOutput: "",
  };

  // ---------------------------------------------------------------------------
  // Local storage helpers (phone-side draft and files)
  // ---------------------------------------------------------------------------
  function leanStorageGet(key, fallback) {
    try {
      const raw = localStorage.getItem(key);
      return raw === null ? fallback : raw;
    } catch (_) {
      return fallback;
    }
  }

  function leanStorageSet(key, value) {
    try {
      localStorage.setItem(key, typeof value === "string" ? value : JSON.stringify(value));
      return true;
    } catch (_) {
      return false;
    }
  }

  function loadLeanSnippets() {
    const raw = leanStorageGet(LEAN_SNIPPETS_KEY, "[]");
    try {
      const parsed = JSON.parse(raw);
      if (!Array.isArray(parsed)) return [];
      return parsed
        .filter(
          (item) =>
            item &&
            typeof item.id === "string" &&
            typeof item.name === "string" &&
            typeof item.code === "string"
        )
        .slice(0, LEAN_MAX_SNIPPETS);
    } catch (_) {
      return [];
    }
  }

  function persistLeanSnippets() {
    leanState.snippets = leanState.snippets.slice(0, LEAN_MAX_SNIPPETS);
    if (!leanStorageSet(LEAN_SNIPPETS_KEY, leanState.snippets)) {
      showToast("Stockage du téléphone indisponible", "error");
    }
  }

  // ---------------------------------------------------------------------------
  // Editor helpers
  // ---------------------------------------------------------------------------
  function updateLeanEditorChrome() {
    const editor = $("lean-editor");
    if (!editor) return;
    const code = editor.value;
    const lines = code.length ? code.split("\n").length : 1;
    const gutter = $("lean-gutter");
    if (gutter) {
      const numbers = [];
      for (let i = 1; i <= lines; i++) numbers.push(String(i));
      const next = numbers.join("\n");
      if (gutter.textContent !== next) gutter.textContent = next;
    }
    syncLeanGutterScroll();
    txt(
      "lean-editor-stats",
      `${lines} ligne${lines > 1 ? "s" : ""} · ${code.length} caractère${code.length > 1 ? "s" : ""}`
    );
  }

  function syncLeanGutterScroll() {
    const editor = $("lean-editor");
    const gutter = $("lean-gutter");
    if (editor && gutter) gutter.scrollTop = editor.scrollTop;
  }

  function insertLeanText(text) {
    const editor = $("lean-editor");
    if (!editor) return;
    const start =
      typeof editor.selectionStart === "number" ? editor.selectionStart : editor.value.length;
    const end = typeof editor.selectionEnd === "number" ? editor.selectionEnd : start;
    editor.value = editor.value.slice(0, start) + text + editor.value.slice(end);
    const cursor = start + text.length;
    editor.selectionStart = cursor;
    editor.selectionEnd = cursor;
    editor.dispatchEvent(new Event("input", { bubbles: true }));
    editor.focus();
  }

  function handleLeanEditorKeydown(event) {
    const editor = $("lean-editor");
    if (!editor) return;

    if ((event.metaKey || event.ctrlKey) && event.key === "Enter") {
      event.preventDefault();
      runLeanCode();
      return;
    }

    if (event.key === "Tab" && !event.shiftKey && !event.altKey && !event.ctrlKey && !event.metaKey) {
      event.preventDefault();
      insertLeanText("  ");
      return;
    }

    if (event.key === "Enter" && !event.shiftKey && !event.isComposing) {
      if (editor.selectionStart !== editor.selectionEnd) return;
      event.preventDefault();
      const before = editor.value.slice(0, editor.selectionStart);
      const currentLine = before.slice(before.lastIndexOf("\n") + 1);
      let indent = (currentLine.match(/^\s*/) || [""])[0];
      if (/(:= by|=>|do|by|\bwith|then|else)\s*$/.test(currentLine)) indent += "  ";
      insertLeanText(`\n${indent}`);
    }
  }

  function scheduleLeanDraftSave() {
    clearTimeout(leanState.draftTimer);
    leanState.draftTimer = setTimeout(saveLeanDraftNow, 250);
  }

  function saveLeanDraftNow() {
    clearTimeout(leanState.draftTimer);
    leanState.draftTimer = 0;
    const editor = $("lean-editor");
    if (editor) leanStorageSet(LEAN_DRAFT_KEY, editor.value);
  }

  // ---------------------------------------------------------------------------
  // Status / run controls
  // ---------------------------------------------------------------------------
  function clearLeanBusyPoll() {
    if (leanState.busyTimer) {
      clearInterval(leanState.busyTimer);
      leanState.busyTimer = 0;
    }
  }

  function updateLeanRunUi() {
    const run = $("btn-lean-run");
    const stop = $("btn-lean-stop");
    const clear = $("btn-lean-clear");
    const clearOutput = $("btn-lean-clear-output");
    const serverBusy = Boolean(leanState.serverBusy && !leanState.running);

    if (run) run.disabled = leanState.running || serverBusy || !leanState.available;
    if (clear) clear.disabled = leanState.running;
    if (clearOutput) clearOutput.disabled = leanState.running;
    if (stop) {
      stop.hidden = !(leanState.running || serverBusy);
      stop.disabled = leanState.running && leanState.stopRequested;
    }
    const runLabel = $("btn-lean-run-label");
    if (runLabel) runLabel.textContent = leanState.running ? "Exécution…" : "Exécuter";
  }

  function updateLeanStatusUi(data, errorText) {
    const hint = $("lean-status-hint");
    if (data && data.available) {
      leanState.available = true;
      leanState.version = data.version || leanState.version;
      leanState.serverBusy = Boolean(data.busy);
      const label = `LEAN ${data.version || ""}`.trim();
      setBadge("lean-status-badge", label, "green");
      if (hint) {
        hint.textContent =
          data.busy && !leanState.running
            ? "Un calcul Lean est déjà en cours sur le PC. Tu peux l'arrêter ou attendre la fin."
            : `Lean ${data.version || "4"} est prêt sur le PC. Le code s'exécute sur le PC ; ton téléphone n'envoie que le texte.`;
        hint.classList.remove("is-error");
      }
    } else {
      leanState.available = false;
      leanState.serverBusy = false;
      setBadge("lean-status-badge", "INDISPONIBLE", "danger");
      if (hint) {
        const base =
          (data && data.install_hint) || "Lean 4 n'est pas détecté sur le PC.";
        hint.textContent = errorText ? `${base} (${errorText})` : base;
        hint.classList.add("is-error");
      }
    }
    updateLeanRunUi();
  }

  async function loadLeanStatus() {
    if (state.authLocked) return;
    try {
      const data = await api("/api/lean/status", { timeout: 15000 });
      updateLeanStatusUi(data);
      if (data && data.available && data.busy && !leanState.running) startLeanBusyPoll();
    } catch (error) {
      if (error && error.status === 401) return;
      updateLeanStatusUi(null, (error && error.message) || "Serveur injoignable");
    }
  }

  function startLeanBusyPoll() {
    if (leanState.busyTimer) return;
    leanState.busyTimer = setInterval(async () => {
      if (state.authLocked) {
        clearLeanBusyPoll();
        return;
      }
      try {
        const data = await api("/api/lean/status", { timeout: 10000 });
        if (!data || !data.available || !data.busy) {
          clearLeanBusyPoll();
          if (isTab("tab-lean") && !leanState.running) {
            updateLeanStatusUi(data);
            if (data && data.available) showToast("Lean est de nouveau disponible", "success");
          }
        } else if (isTab("tab-lean") && !leanState.running) {
          leanState.serverBusy = true;
          updateLeanRunUi();
        }
      } catch (_) {
        /* network blip: the next tick retries */
      }
    }, 2000);
  }

  function loadLeanTab() {
    if (!leanState.ready) setupLean();
    if (!leanState.running) loadLeanStatus();
    updateLeanRunUi();
  }

  // ---------------------------------------------------------------------------
  // Output rendering
  // ---------------------------------------------------------------------------
  function setLeanOutput(text, kind) {
    const output = $("lean-output");
    if (!output) return;
    const normalized = String(text === undefined || text === null ? "" : text)
      .replace(/\r\n/g, "\n")
      .replace(/\r/g, "\n");
    const lines = normalized.split("\n");
    output.replaceChildren();
    let blockTone =
      kind === "error" ? "is-error-text" : kind === "running" ? "is-running" : "";
    let sawError = false;

    lines.forEach((line) => {
      const row = document.createElement("span");
      row.className = "lean-out-line";
      if (/^\S+:\d+:\d+:\s*error:/.test(line) || /^error:/.test(line)) {
        blockTone = "is-error-text";
        sawError = true;
      } else if (/^\S+:\d+:\d+:\s*warning:/.test(line) || /^warning:/.test(line)) {
        blockTone = "is-warning-text";
      } else if (/^\S+:\d+:\d+:\s*(info|information):/.test(line)) {
        blockTone = "";
      }
      if (blockTone) row.classList.add(blockTone);
      row.textContent = line.length ? line : "\u00a0";
      output.appendChild(row);
    });

    if (kind === "error" && !sawError) {
      output.querySelectorAll(".lean-out-line").forEach((row) => row.classList.add("is-error-text"));
    }
    output.scrollTop = 0;
  }

  function scrollToLeanResult() {
    if (!window.matchMedia || !window.matchMedia("(max-width: 899px)").matches) return;
    const card = document.querySelector(".lean-result-card");
    if (!card) return;
    const top = Math.max(0, window.scrollY + card.getBoundingClientRect().top - 84);
    window.scrollTo({ top, behavior: "smooth" });
  }

  function renderLeanResult(result) {
    if (!result || typeof result !== "object") {
      setBadge("lean-result-badge", "ERREUR", "danger");
      txt("lean-output-meta", "Réponse invalide");
      setLeanOutput("Réponse invalide du serveur.", "error");
      return;
    }

    const status = String(result.status || (result.ok ? "ok" : "error"));
    if (result.version) leanState.version = result.version;
    const warnings = Number(result.warning_count) || 0;
    const errors = Number(result.error_count) || 0;

    let badge = "OK";
    let tone = "green";
    if (status === "ok") {
      badge = "OK";
      tone = warnings > 0 ? "orange" : "green";
    } else if (status === "timeout") {
      badge = "DÉLAI";
      tone = "danger";
    } else if (status === "stopped") {
      badge = "ARRÊTÉ";
      tone = "orange";
    } else if (status === "unavailable") {
      badge = "INDISPONIBLE";
      tone = "danger";
    } else if (status === "busy") {
      badge = "OCCUPÉ";
      tone = "orange";
    } else {
      badge = "ERREUR";
      tone = "danger";
    }
    setBadge("lean-result-badge", badge, tone);

    const meta = [];
    if (result.version || leanState.version) meta.push(`Lean ${result.version || leanState.version}`);
    if (result.duration_ms !== undefined && result.duration_ms !== null) {
      meta.push(`${(Number(result.duration_ms) / 1000).toFixed(2).replace(".", ",")} s`);
    }
    if (warnings) meta.push(`${warnings} avertissement${warnings > 1 ? "s" : ""}`);
    if (errors) meta.push(`${errors} erreur${errors > 1 ? "s" : ""}`);
    if (result.mode === "run") meta.push("main exécuté");
    else if (result.mode === "check") meta.push("vérification");
    txt("lean-output-meta", meta.join(" · ") || "Résultat");

    let text = typeof result.output === "string" ? result.output : "";
    if (!text.trim()) {
      text = status === "ok" ? "✓ Code vérifié, aucune sortie." : result.message || "Aucune sortie.";
    }
    leanState.lastOutput = text;
    setLeanOutput(text, status === "ok" ? "ok" : "error");
    scrollToLeanResult();

    if (status === "ok") {
      if (warnings) showToast(result.message || "Code exécuté avec avertissement", "warning");
      else showToast("Code Lean exécuté", "success");
    } else if (status === "stopped") {
      showToast("Exécution arrêtée", "warning");
    } else {
      showToast(
        result.message || "Le code Lean contient une erreur",
        status === "timeout" ? "warning" : "error"
      );
    }
  }

  async function copyLeanOutput() {
    const text = leanState.lastOutput || "";
    if (!text.trim()) {
      showToast("Rien à copier", "warning");
      return;
    }
    try {
      if (navigator.clipboard && window.isSecureContext) {
        await navigator.clipboard.writeText(text);
      } else {
        const area = document.createElement("textarea");
        area.value = text;
        area.setAttribute("readonly", "");
        area.style.position = "fixed";
        area.style.opacity = "0";
        document.body.appendChild(area);
        area.select();
        const ok = document.execCommand("copy");
        area.remove();
        if (!ok) throw new Error("Copie refusée");
      }
      showToast("Sortie copiée", "success");
    } catch (_) {
      showToast("Copie impossible sur ce navigateur", "error");
    }
  }

  function clearLeanOutput() {
    leanState.lastOutput = "";
    setBadge("lean-result-badge", "PRÊT", "");
    txt("lean-output-meta", "Lean 4 · en attente");
    setLeanOutput("Ton code Lean s'affichera ici.", "idle");
  }

  // ---------------------------------------------------------------------------
  // Execute / stop
  // ---------------------------------------------------------------------------
  async function runLeanCode() {
    if (leanState.running) return;
    const editor = $("lean-editor");
    const code = editor ? editor.value : "";
    if (!code.trim()) {
      showToast("Écris du code Lean d'abord", "warning");
      return;
    }
    if (!leanState.available) {
      showToast("Lean n'est pas disponible sur le PC", "error");
      return;
    }

    saveLeanDraftNow();
    clearLeanBusyPoll();
    leanState.running = true;
    leanState.stopRequested = false;
    leanState.lastOutput = "";
    updateLeanRunUi();
    setBadge("lean-result-badge", "EN COURS", "orange");
    txt(
      "lean-output-meta",
      `Exécution de Main.lean${leanState.version ? ` · Lean ${leanState.version}` : ""}…`
    );
    setLeanOutput("Exécution en cours…", "running");

    try {
      const result = await api("/api/lean/run", {
        method: "POST",
        body: { code },
        timeout: 35000,
      });
      renderLeanResult(result);
    } catch (error) {
      if (error && error.status === 401) return;
      const detail =
        (error && error.data && (error.data.error || error.data.message)) ||
        (error && error.message) ||
        "Exécution impossible";
      const clientTimeout = /Délai dépassé/i.test(detail);
      renderLeanResult({
        ok: false,
        status: clientTimeout ? "timeout" : "error",
        message: detail,
        output: detail,
        version: leanState.version,
      });
      if (clientTimeout) fireAndForget("/api/lean/stop", { method: "POST" });
    } finally {
      leanState.running = false;
      leanState.stopRequested = false;
      leanState.serverBusy = false;
      updateLeanRunUi();
      if (!state.authLocked) loadLeanStatus();
    }
  }

  async function stopLeanRun() {
    const stop = $("btn-lean-stop");
    if (stop) stop.disabled = true;
    leanState.stopRequested = true;
    try {
      const data = await api("/api/lean/stop", { method: "POST", timeout: 10000 });
      if (!data || !data.stopped) {
        leanState.stopRequested = false;
        if (!leanState.running) await loadLeanStatus();
      } else if (!leanState.running) {
        setBadge("lean-result-badge", "ARRÊTÉ", "orange");
        txt("lean-output-meta", "Exécution arrêtée");
        setLeanOutput("Exécution arrêtée.", "ok");
        showToast("Exécution arrêtée", "warning");
        await loadLeanStatus();
      }
    } catch (error) {
      leanState.stopRequested = false;
      if (error && error.status !== 401) {
        showToast(error.message || "Arrêt impossible", "error");
      }
    } finally {
      if (stop) stop.disabled = false;
      updateLeanRunUi();
    }
  }

  // ---------------------------------------------------------------------------
  // Saved files (stored on the phone)
  // ---------------------------------------------------------------------------
  function formatLeanSnippetDate(value) {
    const date = new Date(Number(value) || Date.now());
    try {
      return date.toLocaleDateString("fr-FR", { day: "2-digit", month: "short" });
    } catch (_) {
      return date.toLocaleDateString();
    }
  }

  function renderLeanSnippets() {
    const list = $("lean-snippets-list");
    if (!list) return;
    const snippets = Array.isArray(leanState.snippets) ? leanState.snippets : [];
    const count = $("lean-snippets-count");
    if (count) count.textContent = String(snippets.length);
    list.replaceChildren();

    if (!snippets.length) {
      const empty = document.createElement("div");
      empty.className = "log-placeholder";
      empty.textContent = "Aucun fichier enregistré. Écris ton code puis donne-lui un nom.";
      list.appendChild(empty);
      return;
    }

    snippets.forEach((snippet) => {
      const row = document.createElement("div");
      row.className = "lean-snippet-row";

      const meta = document.createElement("div");
      meta.className = "lean-snippet-meta";
      const name = document.createElement("div");
      name.className = "lean-snippet-name";
      name.textContent = snippet.name;
      const sub = document.createElement("div");
      sub.className = "lean-snippet-sub";
      const lines = snippet.code ? snippet.code.split("\n").length : 1;
      sub.textContent = `${lines} ligne${lines > 1 ? "s" : ""} · ${formatLeanSnippetDate(snippet.updatedAt)}`;
      meta.append(name, sub);

      const actions = document.createElement("div");
      actions.className = "lean-snippet-actions";
      const open = document.createElement("button");
      open.type = "button";
      open.className = "mini-touch-btn";
      open.textContent = "Ouvrir";
      open.dataset.leanSnippetAction = "open";
      open.dataset.id = snippet.id;
      const remove = document.createElement("button");
      remove.type = "button";
      remove.className = "mini-touch-btn danger";
      remove.textContent = "Suppr.";
      remove.dataset.leanSnippetAction = "delete";
      remove.dataset.id = snippet.id;
      actions.append(open, remove);

      row.append(meta, actions);
      list.appendChild(row);
    });
  }

  function saveLeanSnippet() {
    const editor = $("lean-editor");
    const nameInput = $("input-lean-snippet-name");
    if (!editor || !nameInput) return;
    const name = nameInput.value.trim().replace(/\s+/g, " ").slice(0, 60);
    const code = editor.value;
    if (!name) {
      showToast("Donne un nom au fichier", "warning");
      nameInput.focus();
      return;
    }
    if (!code.trim()) {
      showToast("L'éditeur est vide", "warning");
      editor.focus();
      return;
    }

    const existing = leanState.snippets.find(
      (item) => item.name.toLowerCase() === name.toLowerCase()
    );
    const entry = {
      id: existing
        ? existing.id
        : `s${Date.now().toString(36)}${Math.random().toString(36).slice(2, 5)}`,
      name,
      code,
      updatedAt: Date.now(),
    };
    if (existing) {
      leanState.snippets = leanState.snippets.map((item) =>
        item.id === existing.id ? entry : item
      );
    } else {
      leanState.snippets.unshift(entry);
    }
    persistLeanSnippets();
    renderLeanSnippets();
    nameInput.value = "";
    showToast(existing ? "Fichier mis à jour" : "Fichier enregistré", "success");
  }

  async function handleLeanSnippetClick(event) {
    const button = event.target.closest("button[data-lean-snippet-action]");
    if (!button) return;
    const snippet = leanState.snippets.find((item) => item.id === button.dataset.id);
    if (!snippet) return;

    if (button.dataset.leanSnippetAction === "open") {
      const editor = $("lean-editor");
      if (!editor) return;
      editor.value = snippet.code;
      const nameInput = $("input-lean-snippet-name");
      if (nameInput) nameInput.value = snippet.name;
      editor.dispatchEvent(new Event("input", { bubbles: true }));
      saveLeanDraftNow();
      showToast(`Fichier chargé : ${snippet.name}`, "success");
      const editorCard = document.querySelector(".lean-editor-card");
      if (editorCard) {
        const top = Math.max(0, window.scrollY + editorCard.getBoundingClientRect().top - 84);
        window.scrollTo({ top, behavior: "smooth" });
      }
      return;
    }

    const accepted = await confirmAction(
      "Supprimer ce fichier ?",
      `« ${snippet.name} » sera retiré de ce téléphone.`
    );
    if (!accepted) return;
    leanState.snippets = leanState.snippets.filter((item) => item.id !== snippet.id);
    persistLeanSnippets();
    renderLeanSnippets();
    showToast("Fichier supprimé", "success");
  }

  // ---------------------------------------------------------------------------
  // Setup
  // ---------------------------------------------------------------------------
  function setupLean() {
    const editor = $("lean-editor");
    if (!editor || leanState.ready) return;
    leanState.ready = true;

    const exampleSelect = $("select-lean-example");
    if (exampleSelect) {
      LEAN_EXAMPLES.forEach((example) => {
        const option = document.createElement("option");
        option.value = example.id;
        option.textContent = example.title;
        exampleSelect.appendChild(option);
      });
      exampleSelect.addEventListener("change", () => {
        const choice = LEAN_EXAMPLES.find((item) => item.id === exampleSelect.value);
        exampleSelect.value = "";
        if (!choice) return;
        editor.value = choice.code;
        const nameInput = $("input-lean-snippet-name");
        if (nameInput) nameInput.value = "";
        editor.dispatchEvent(new Event("input", { bubbles: true }));
        saveLeanDraftNow();
        showToast(`Exemple chargé : ${choice.title}`, "success");
        editor.focus();
      });
    }

    const savedDraft = leanStorageGet(LEAN_DRAFT_KEY, "");
    editor.value =
      typeof savedDraft === "string" && savedDraft.trim() ? savedDraft : LEAN_EXAMPLES[0].code;
    updateLeanEditorChrome();

    const symbols = $("lean-symbols");
    if (symbols) {
      LEAN_SYMBOLS.forEach((symbol) => {
        const button = document.createElement("button");
        button.type = "button";
        button.className = "lean-symbol-btn";
        button.textContent = symbol.label;
        button.setAttribute("aria-label", `Insérer ${symbol.label}`);
        button.addEventListener("pointerdown", (event) => event.preventDefault());
        button.addEventListener("click", () => {
          insertLeanText(symbol.insert);
          saveLeanDraftNow();
        });
        symbols.appendChild(button);
      });
    }

    editor.addEventListener("input", () => {
      updateLeanEditorChrome();
      scheduleLeanDraftSave();
    });
    editor.addEventListener("scroll", syncLeanGutterScroll, { passive: true });
    editor.addEventListener("keydown", handleLeanEditorKeydown);

    const runButton = $("btn-lean-run");
    if (runButton) runButton.addEventListener("click", runLeanCode);
    const stopButton = $("btn-lean-stop");
    if (stopButton) stopButton.addEventListener("click", stopLeanRun);
    const clearButton = $("btn-lean-clear");
    if (clearButton) {
      clearButton.addEventListener("click", async () => {
        if (editor.value.trim()) {
          const accepted = await confirmAction(
            "Effacer l'éditeur ?",
            "Le code actuel sera remplacé par un éditeur vide."
          );
          if (!accepted) return;
        }
        editor.value = "";
        editor.dispatchEvent(new Event("input", { bubbles: true }));
        saveLeanDraftNow();
        showToast("Éditeur effacé", "success");
        editor.focus();
      });
    }
    const copyButton = $("btn-lean-copy");
    if (copyButton) copyButton.addEventListener("click", copyLeanOutput);
    const clearOutputButton = $("btn-lean-clear-output");
    if (clearOutputButton) clearOutputButton.addEventListener("click", clearLeanOutput);
    const saveButton = $("btn-lean-save");
    if (saveButton) saveButton.addEventListener("click", saveLeanSnippet);
    const nameInput = $("input-lean-snippet-name");
    if (nameInput) {
      nameInput.addEventListener("keydown", (event) => {
        if (event.key === "Enter") {
          event.preventDefault();
          saveLeanSnippet();
        }
      });
    }
    const snippetsList = $("lean-snippets-list");
    if (snippetsList) snippetsList.addEventListener("click", handleLeanSnippetClick);
    window.addEventListener("pagehide", saveLeanDraftNow);

    leanState.snippets = loadLeanSnippets();
    renderLeanSnippets();
    updateLeanRunUi();
  }
