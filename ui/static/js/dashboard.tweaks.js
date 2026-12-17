/**
 * Kixou Control Center — Dashboard engine v3 (Tweaks du PC)
 * Catalogue réversible, barre des tâches, résolution, services, caches et plantages.
 *
 * Loaded as a classic script in order with the other dashboard.*.js files.
 * Top-level declarations are shared across those scripts.
 */
"use strict";

  const TWEAKS_DEFAULT_SECTIONS = [
    { id: "display", title: "Affichage" },
    { id: "taskbar", title: "Barre des tâches" },
    { id: "system", title: "Système" },
  ];

  const tweaksState = {
    ready: false,
    snapshot: null,
    display: null,
    services: null,
    cache: null,
    crashes: null,
    section: "all",
    serviceGroup: "all",
    query: "",
    pending: "",
  };

  function tweaksBytes(bytes) {
    const value = Math.max(0, Number(bytes) || 0);
    if (value < 1024) return `${Math.round(value)} o`;
    const units = ["Ko", "Mo", "Go", "To"];
    let size = value / 1024;
    let index = 0;
    while (size >= 1024 && index < units.length - 1) {
      size /= 1024;
      index += 1;
    }
    return `${size >= 10 ? Math.round(size) : size.toFixed(1)} ${units[index]}`;
  }

  // ---------------------------------------------------------------------------
  // Snapshot : catalogue et état de la sauvegarde
  // ---------------------------------------------------------------------------
  function applyTweaksSnapshot(snapshot) {
    if (!snapshot || typeof snapshot !== "object") return;
    tweaksState.snapshot = snapshot;
    const available = snapshot.available !== false;
    setBadge("tweaks-status-badge", available ? "PRÊT" : "INDISPONIBLE", available ? "green" : "danger");
    txt("tweaks-modified-count", String(snapshot.modified_count ?? 0));
    setBadge(
      "tweaks-backup-badge",
      `${snapshot.backup_count ?? 0} valeur(s) sauvegardée(s)`,
      snapshot.backup_count ? "cyan" : ""
    );
    txt(
      "tweaks-backup-hint",
      snapshot.backup_count
        ? "Les valeurs d'origine sont conservées avant la première modification. « Restaurer tout » remet le PC comme avant."
        : "Sauvegarde automatique avant la première modification. Rien à restaurer pour l'instant."
    );
    const explorerHint = $("tweaks-explorer-hint");
    if (explorerHint) {
      explorerHint.textContent =
        snapshot.needs_explorer_restart
          ? "Des réglages de la barre des tâches attendent un redémarrage de l'explorateur Windows."
          : "L'explorateur Windows n'a pas besoin d'être relancé pour l'instant.";
    }
    const explorerButton = $("btn-tweaks-explorer");
    if (explorerButton) {
      explorerButton.disabled = snapshot.explorer_restart_available === false || !available;
      setClass(explorerButton, "is-needed", Boolean(snapshot.needs_explorer_restart));
    }
    const restoreButton = $("btn-tweaks-restore");
    if (restoreButton) restoreButton.disabled = !snapshot.has_backup || !available;
    renderTweaksChips();
    renderTweaksList();
  }

  function renderTweaksChips() {
    const shelf = $("tweaks-section-chips");
    if (!shelf) return;
    const snapshot = tweaksState.snapshot || {};
    const sections = Array.isArray(snapshot.sections) && snapshot.sections.length
      ? snapshot.sections
      : TWEAKS_DEFAULT_SECTIONS;
    const html = [{ id: "all", title: "Tout" }, ...sections]
      .map((section) => {
        const active = tweaksState.section === section.id;
        return `<button type="button" class="touch-chip${active ? " active" : ""}" data-tweak-section="${esc(section.id)}">${esc(section.title)}</button>`;
      })
      .join("");
    shelf.innerHTML = html;
    const counter = $("tweaks-catalog-count");
    if (counter) {
      const total = Array.isArray(snapshot.tweaks) ? snapshot.tweaks.length : 0;
      counter.textContent = `${total} réglage(s)`;
    }
  }

  function tweaksVisibleList() {
    const snapshot = tweaksState.snapshot || {};
    const items = Array.isArray(snapshot.tweaks) ? snapshot.tweaks : [];
    const needle = tweaksState.query.trim().toLowerCase();
    return items.filter((item) => {
      if (tweaksState.section !== "all" && item.section !== tweaksState.section) return false;
      if (!needle) return true;
      return `${item.title || ""} ${item.detail || ""}`.toLowerCase().includes(needle);
    });
  }

  function tweakControlHtml(item) {
    if (item.kind === "toggle") {
      const checked = item.value === true ? " checked" : "";
      const disabled = tweaksState.snapshot?.available === false ? " disabled" : "";
      return `<label class="ios-toggle" aria-label="${esc(item.title)}">
        <input type="checkbox" data-tweak-toggle="${esc(item.id)}"${checked}${disabled}><span class="toggle-track"></span>
      </label>`;
    }
    if (item.kind === "choice") {
      const options = Array.isArray(item.options) ? item.options : [];
      return `<div class="tweak-options" role="group" aria-label="${esc(item.title)}">
        ${options
          .map((option) => {
            const active = item.value === option.id;
            return `<button type="button" class="touch-chip${active ? " active" : ""}" data-tweak-choice="${esc(item.id)}" data-tweak-value="${esc(option.id)}" title="${esc(option.detail || "")}">${esc(option.label)}</button>`;
          })
          .join("")}
      </div>`;
    }
    if (item.kind === "text") {
      const max = Number(item.max_length) || 200;
      const current = item.value == null ? "" : String(item.value);
      const disabled = tweaksState.snapshot?.available === false ? " disabled" : "";
      return `<div class="tweak-text-row">
        <input type="text" class="ios-input tweak-text-input" id="tweak-text-${esc(item.id)}" data-tweak-text="${esc(item.id)}" value="${esc(current)}" maxlength="${max}" placeholder="${esc(item.placeholder || "")}" autocomplete="off" spellcheck="false"${disabled}>
        <button type="button" class="action-btn primary btn-compact" data-tweak-text-save="${esc(item.id)}"${disabled}>Enregistrer</button>
      </div>`;
    }
    return "";
  }

  function tweakRowHtml(item) {
    const badges = [];
    if (item.modified) badges.push('<span class="tech-badge cyan">MODIFIÉ</span>');
    if (item.needs_explorer) badges.push('<span class="tech-badge">EXPLORATEUR</span>');
    if (item.requires_admin) badges.push('<span class="tech-badge orange">ADMIN</span>');
    const revert = item.modified
      ? `<div class="tweak-row-foot"><button type="button" class="mini-touch-btn" data-tweak-revert="${esc(item.id)}">Restaurer l'original</button></div>`
      : "";
    return `<div class="tweak-row${item.modified ? " is-modified" : ""}" data-tweak-row="${esc(item.id)}">
      <div class="tweak-row-head">
        <div class="tweak-meta">
          <div class="switch-title">${esc(item.title)} ${badges.join(" ")}</div>
          <div class="switch-desc">${esc(item.detail)}</div>
        </div>
        ${item.kind === "toggle" ? tweakControlHtml(item) : ""}
      </div>
      ${item.kind !== "toggle" ? tweakControlHtml(item) : ""}
      ${revert}
    </div>`;
  }

  function renderTweaksList() {
    const container = $("tweaks-list");
    if (!container) return;
    const snapshot = tweaksState.snapshot;
    if (!snapshot) {
      container.innerHTML = '<div class="log-placeholder">Chargement…</div>';
      return;
    }
    if (snapshot.available === false) {
      container.innerHTML = '<div class="log-placeholder">Registre Windows indisponible : ce PC n\'expose pas les tweaks.</div>';
      return;
    }
    const items = tweaksVisibleList();
    if (!items.length) {
      container.innerHTML = '<div class="log-placeholder">Aucun réglage pour cette recherche.</div>';
      return;
    }
    const sectionTitles = {};
    (Array.isArray(snapshot.sections) ? snapshot.sections : TWEAKS_DEFAULT_SECTIONS).forEach((section) => {
      sectionTitles[section.id] = section.title;
    });
    const order = (Array.isArray(snapshot.sections) ? snapshot.sections : TWEAKS_DEFAULT_SECTIONS).map(
      (section) => section.id
    );
    let html = "";
    order.forEach((sectionId) => {
      const group = items.filter((item) => item.section === sectionId);
      if (!group.length) return;
      html += `<div class="tweak-group-title">${esc(sectionTitles[sectionId] || sectionId)}</div>`;
      html += group.map(tweakRowHtml).join("");
    });
    container.innerHTML = html;
  }

  async function applyTweak(id, value) {
    if (!id || tweaksState.pending) return;
    tweaksState.pending = id;
    try {
      const snapshot = await api("/api/tweaks/apply", { method: "POST", body: { id, value } });
      applyTweaksSnapshot(snapshot);
      showToast("Réglage appliqué", "success");
    } catch (error) {
      showToast(error.message || "Réglage refusé", "error");
      applyTweaksSnapshot(tweaksState.snapshot);
    } finally {
      tweaksState.pending = "";
    }
  }

  async function revertTweak(id) {
    if (!id || tweaksState.pending) return;
    tweaksState.pending = id;
    try {
      const snapshot = await api("/api/tweaks/revert", { method: "POST", body: { id } });
      applyTweaksSnapshot(snapshot);
      showToast("Valeur d'origine restaurée", "success");
    } catch (error) {
      showToast(error.message || "Restauration refusée", "error");
    } finally {
      tweaksState.pending = "";
    }
  }

  async function restoreAllTweaks() {
    if (!tweaksState.snapshot?.has_backup) return;
    const ok = await confirmAction(
      "Restaurer tous les tweaks ?",
      "Toutes les valeurs de registre et la résolution d'origine enregistrées seront remises. Les réglages jamais modifiés ne bougent pas."
    );
    if (!ok) return;
    try {
      const snapshot = await api("/api/tweaks/restore", { method: "POST", body: {} });
      applyTweaksSnapshot(snapshot);
      const display = await api("/api/tweaks/display");
      tweaksLoadDisplay(display);
      showToast("PC remis dans son état d'origine", "success");
    } catch (error) {
      showToast(error.message || "Restauration impossible", "error");
    }
  }

  async function restartExplorer() {
    const ok = await confirmAction(
      "Relancer l'explorateur Windows ?",
      "La barre des tâches et le bureau vont disparaître un instant puis revenir. Les fenêtres ouvertes ne sont pas fermées."
    );
    if (!ok) return;
    try {
      const snapshot = await api("/api/tweaks/restart-explorer", { method: "POST", body: {} });
      applyTweaksSnapshot(snapshot);
      showToast("Explorateur relancé", "success");
    } catch (error) {
      showToast(error.message || "Explorateur non relancé", "error");
    }
  }

  async function loadTweaksSnapshot() {
    try {
      const snapshot = await api("/api/tweaks");
      applyTweaksSnapshot(snapshot);
      markFresh("tweaks");
    } catch (error) {
      const container = $("tweaks-list");
      if (container) container.innerHTML = `<div class="log-placeholder">Tweaks indisponibles : ${esc(error.message || "erreur")}</div>`;
      setBadge("tweaks-status-badge", "HORS LIGNE", "danger");
    }
  }

  // ---------------------------------------------------------------------------
  // Résolution d'écran
  // ---------------------------------------------------------------------------
  function tweaksLoadDisplay(data) {
    if (!data || typeof data !== "object") return;
    tweaksState.display = data;
    const current = data.current;
    const original = data.original;
    txt("tweaks-display-current", current ? `${current.width} × ${current.height} · ${current.refresh} Hz` : "Indisponible");
    txt("tweaks-display-original", original ? `${original.width} × ${original.height} · ${original.refresh} Hz` : "Aucune");
    setBadge(
      "tweaks-display-badge",
      data.available === false ? "INDISPONIBLE" : data.modified ? "MODIFIÉ" : "NORMAL",
      data.modified ? "cyan" : ""
    );
    const restoreButton = $("btn-tweaks-display-restore");
    if (restoreButton) restoreButton.disabled = !original || data.available === false;
    const applyButton = $("btn-tweaks-display-apply");
    if (applyButton) applyButton.disabled = data.available === false;
    const widthInput = $("input-tweaks-width");
    const heightInput = $("input-tweaks-height");
    if (current && widthInput && !widthInput.value) widthInput.value = current.width;
    if (current && heightInput && !heightInput.value) heightInput.value = current.height;
    const grid = $("tweaks-display-presets");
    if (!grid) return;
    const modes = Array.isArray(data.modes) ? data.modes : [];
    if (!modes.length) {
      grid.innerHTML = '<div class="log-placeholder">Aucun mode détecté.</div>';
      return;
    }
    grid.innerHTML = modes
      .map((mode) => {
        const active = current && mode.width === current.width && mode.height === current.height;
        return `<button type="button" class="touch-chip display-chip${active ? " active" : ""}" data-display-w="${mode.width}" data-display-h="${mode.height}" title="${mode.refresh} Hz">${mode.width}×${mode.height}</button>`;
      })
      .join("");
  }

  async function loadTweaksDisplay() {
    try {
      tweaksLoadDisplay(await api("/api/tweaks/display"));
    } catch (_) {
      txt("tweaks-display-current", "Indisponible");
    }
  }

  async function applyTweaksDisplay() {
    const width = Number($("input-tweaks-width")?.value);
    const height = Number($("input-tweaks-height")?.value);
    if (!Number.isFinite(width) || !Number.isFinite(height) || width < 640 || height < 480) {
      showToast("Résolution invalide (640×480 minimum)", "warning");
      return;
    }
    const ok = await confirmAction(
      "Changer la résolution de l'écran ?",
      `L'écran du PC passera en ${width} × ${height}. En cas d'affichage illisible, reviens sur cette page avec « Restaurer l'écran » ou redémarre le PC.`
    );
    if (!ok) return;
    try {
      const data = await api("/api/tweaks/display", { method: "POST", body: { width, height } });
      tweaksLoadDisplay(data);
      showToast(`Résolution ${width} × ${height} appliquée`, "success");
    } catch (error) {
      showToast(error.message || "Résolution refusée", "error");
    }
  }

  async function restoreTweaksDisplay() {
    const ok = await confirmAction(
      "Restaurer la résolution d'origine ?",
      "L'écran du PC reprend la résolution enregistrée avant le premier changement."
    );
    if (!ok) return;
    try {
      const data = await api("/api/tweaks/display/restore", { method: "POST", body: {} });
      tweaksLoadDisplay(data);
      showToast("Résolution d'origine restaurée", "success");
    } catch (error) {
      showToast(error.message || "Résolution non restaurée", "error");
    }
  }

  // ---------------------------------------------------------------------------
  // Services (daemons)
  // ---------------------------------------------------------------------------
  function applyTweaksServices(data) {
    if (!data || typeof data !== "object") return;
    tweaksState.services = data;
    const services = Array.isArray(data.services) ? data.services : [];
    const running = services.filter((service) => service.running).length;
    setBadge("tweaks-services-badge", `${running} / ${services.length} actifs`, running ? "green" : "");
    const shelf = $("tweaks-service-groups");
    if (shelf) {
      const groups = ["all", ...new Set(services.map((service) => service.group).filter(Boolean))];
      shelf.innerHTML = groups
        .map((group) => {
          const active = tweaksState.serviceGroup === group;
          const label = group === "all" ? "Tous" : group;
          return `<button type="button" class="touch-chip${active ? " active" : ""}" data-service-group="${esc(group)}">${esc(label)}</button>`;
        })
        .join("");
    }
    renderTweaksServices();
  }

  function renderTweaksServices() {
    const container = $("tweaks-services-list");
    if (!container) return;
    const data = tweaksState.services;
    if (!data) {
      container.innerHTML = '<div class="log-placeholder">Chargement…</div>';
      return;
    }
    if (data.available === false) {
      container.innerHTML = '<div class="log-placeholder">Services Windows indisponibles sur ce système.</div>';
      return;
    }
    const services = (Array.isArray(data.services) ? data.services : []).filter(
      (service) => tweaksState.serviceGroup === "all" || service.group === tweaksState.serviceGroup
    );
    if (!services.length) {
      container.innerHTML = '<div class="log-placeholder">Aucun service dans ce groupe.</div>';
      return;
    }
    container.innerHTML = services
      .map((service) => {
        const action = service.running ? "stop" : "start";
        const label = service.running ? "Arrêter" : "Démarrer";
        const badge = service.running ? '<span class="tech-badge green">ACTIF</span>' : '<span class="tech-badge">ARRÊTÉ</span>';
        return `<div class="tweak-service-row">
          <div class="tweak-meta">
            <div class="switch-title">${esc(service.title)} ${badge}</div>
            <div class="switch-desc">${esc(service.detail)} · <span class="font-mono">${esc(service.name)}</span></div>
          </div>
          <button type="button" class="mini-touch-btn${service.running ? " danger" : ""}" data-service-name="${esc(service.name)}" data-service-action="${action}">${label}</button>
        </div>`;
      })
      .join("");
  }

  async function loadTweaksServices() {
    try {
      applyTweaksServices(await api("/api/tweaks/services"));
    } catch (error) {
      const container = $("tweaks-services-list");
      if (container) container.innerHTML = `<div class="log-placeholder">Services indisponibles : ${esc(error.message || "erreur")}</div>`;
    }
  }

  async function controlTweaksService(button) {
    const name = button?.dataset.serviceName;
    const action = button?.dataset.serviceAction;
    if (!name || !action) return;
    button.disabled = true;
    try {
      const data = await api(`/api/tweaks/services/${encodeURIComponent(name)}`, {
        method: "POST",
        body: { action },
      });
      applyTweaksServices(data);
      showToast(action === "stop" ? "Service arrêté" : "Service démarré", "success");
    } catch (error) {
      showToast(error.message || "Action refusée", "error");
      const services = error.data && Array.isArray(error.data.services) ? error.data.services : null;
      if (services && tweaksState.services) {
        applyTweaksServices({ ...tweaksState.services, services });
      } else {
        button.disabled = false;
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Caches et plantages récents
  // ---------------------------------------------------------------------------
  function applyTweaksCache(data) {
    if (!data || typeof data !== "object") return;
    tweaksState.cache = data;
    const targets = Array.isArray(data.targets) ? data.targets : [];
    setBadge("tweaks-cache-badge", `${tweaksBytes(data.total_bytes)} · ${data.total_files ?? 0} fichiers`, "cyan");
    const container = $("tweaks-cache-list");
    if (!container) return;
    if (!targets.length) {
      container.innerHTML = '<div class="log-placeholder">Aucune cible de nettoyage.</div>';
      return;
    }
    container.innerHTML = targets
      .map((target) => {
        const available = target.available !== false;
        return `<div class="tweak-cache-row">
          <div class="tweak-meta">
            <div class="switch-title">${esc(target.title)}</div>
            <div class="switch-desc">${esc(target.detail)}${available ? "" : " · inaccessible"}</div>
          </div>
          <span class="font-mono tweak-cache-size">${tweaksBytes(target.bytes)}</span>
        </div>`;
      })
      .join("");
  }

  async function loadTweaksCache(force = false) {
    if (!force && isFresh("tweaks-cache", 60000) && tweaksState.cache) return;
    try {
      applyTweaksCache(await api("/api/tweaks/cache"));
      markFresh("tweaks-cache");
    } catch (error) {
      const container = $("tweaks-cache-list");
      if (container) container.innerHTML = `<div class="log-placeholder">Analyse impossible : ${esc(error.message || "erreur")}</div>`;
    }
  }

  async function cleanTweaksCache() {
    const ok = await confirmAction(
      "Nettoyer les caches ?",
      "Les fichiers temporaires, vidages de plantage et rapports d'erreurs seront supprimés. Les fichiers utilisés ou refusés par Windows sont ignorés."
    );
    if (!ok) return;
    try {
      const result = await api("/api/tweaks/cache/clean", { method: "POST", body: {} });
      applyTweaksCache(result);
      markFresh("tweaks-cache");
      showToast(
        `${tweaksBytes(result.freed_bytes)} libérés · ${result.deleted_files ?? 0} fichiers${result.skipped ? ` · ${result.skipped} ignorés` : ""}`,
        "success"
      );
      loadTweaksCrashes();
    } catch (error) {
      showToast(error.message || "Nettoyage impossible", "error");
    }
  }

  function applyTweaksCrashes(data) {
    if (!data || typeof data !== "object") return;
    tweaksState.crashes = data;
    const items = Array.isArray(data.items) ? data.items : [];
    setBadge("tweaks-crashes-badge", `${items.length}`, items.length ? "orange" : "");
    const container = $("tweaks-crashes-list");
    if (!container) return;
    if (!items.length) {
      container.innerHTML = `<div class="log-placeholder">${data.available === false ? "Archives WER indisponibles." : "Aucun plantage récent."}</div>`;
      return;
    }
    container.innerHTML = items
      .map(
        (item) => `<div class="audit-row">
          <span class="audit-time">${esc(item.time || "")}</span>
          <span class="audit-source">${esc(item.kind || "Crash")}</span>
          <div class="audit-body">
            <span class="audit-action">${esc(item.app || "Application inconnue")}</span>
          </div>
        </div>`
      )
      .join("");
  }

  async function loadTweaksCrashes() {
    try {
      applyTweaksCrashes(await api("/api/tweaks/crashes?limit=12"));
    } catch (error) {
      const container = $("tweaks-crashes-list");
      if (container) container.innerHTML = `<div class="log-placeholder">Plantages indisponibles : ${esc(error.message || "erreur")}</div>`;
    }
  }

  // ---------------------------------------------------------------------------
  // Tab hook, wiring and events
  // ---------------------------------------------------------------------------
  async function loadTweaksTab() {
    if (!tweaksState.ready) setupTweaks();
    const jobs = [];
    if (!isFresh("tweaks", 8000)) jobs.push(loadTweaksSnapshot());
    jobs.push(loadTweaksDisplay());
    if (!tweaksState.services) jobs.push(loadTweaksServices());
    jobs.push(loadTweaksCache());
    jobs.push(loadTweaksCrashes());
    await Promise.all(jobs);
  }

  function setupTweaks() {
    if (tweaksState.ready) return;
    if (!$("tab-tweaks")) return;
    tweaksState.ready = true;

    $("btn-tweaks-restore")?.addEventListener("click", restoreAllTweaks);
    $("btn-tweaks-explorer")?.addEventListener("click", restartExplorer);
    $("btn-tweaks-display-apply")?.addEventListener("click", applyTweaksDisplay);
    $("btn-tweaks-display-restore")?.addEventListener("click", restoreTweaksDisplay);
    $("btn-tweaks-cache-scan")?.addEventListener("click", () => loadTweaksCache(true));
    $("btn-tweaks-cache-clean")?.addEventListener("click", cleanTweaksCache);

    const search = $("input-tweaks-search");
    if (search) {
      search.addEventListener("input", () => {
        tweaksState.query = search.value || "";
        renderTweaksList();
      });
    }

    $("tweaks-section-chips")?.addEventListener("click", (event) => {
      const chip = event.target.closest("[data-tweak-section]");
      if (!chip) return;
      tweaksState.section = chip.dataset.tweakSection || "all";
      renderTweaksChips();
      renderTweaksList();
    });

    $("tweaks-display-presets")?.addEventListener("click", (event) => {
      const chip = event.target.closest("[data-display-w]");
      if (!chip) return;
      const widthInput = $("input-tweaks-width");
      const heightInput = $("input-tweaks-height");
      if (widthInput) widthInput.value = chip.dataset.displayW;
      if (heightInput) heightInput.value = chip.dataset.displayH;
      applyTweaksDisplay();
    });

    const list = $("tweaks-list");
    if (list) {
      list.addEventListener("change", (event) => {
        const input = event.target.closest("[data-tweak-toggle]");
        if (!input) return;
        applyTweak(input.dataset.tweakToggle, input.checked);
      });
      list.addEventListener("click", (event) => {
        const choice = event.target.closest("[data-tweak-choice]");
        if (choice) {
          applyTweak(choice.dataset.tweakChoice, choice.dataset.tweakValue);
          return;
        }
        const textSave = event.target.closest("[data-tweak-text-save]");
        if (textSave) {
          const id = textSave.dataset.tweakTextSave;
          const field = $(`tweak-text-${id}`);
          applyTweak(id, field ? field.value : "");
          return;
        }
        const revert = event.target.closest("[data-tweak-revert]");
        if (revert) revertTweak(revert.dataset.tweakRevert);
      });
      list.addEventListener("keydown", (event) => {
        if (event.key !== "Enter") return;
        const field = event.target.closest("[data-tweak-text]");
        if (!field) return;
        event.preventDefault();
        applyTweak(field.dataset.tweakText, field.value);
      });
    }

    $("tweaks-service-groups")?.addEventListener("click", (event) => {
      const chip = event.target.closest("[data-service-group]");
      if (!chip) return;
      tweaksState.serviceGroup = chip.dataset.serviceGroup || "all";
      applyTweaksServices(tweaksState.services || {});
    });
    $("tweaks-services-list")?.addEventListener("click", (event) => {
      const button = event.target.closest("[data-service-name]");
      if (button) controlTweaksService(button);
    });

    if (state.activeTab === "tab-tweaks") loadTweaksTab();
  }
