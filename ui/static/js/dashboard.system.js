/**
 * Kixou Control Center — Dashboard engine v3 (part 8/10)
 * Processes, power, diagnostics, limits, automation, energy, backup.
 *
 * Loaded as a classic script in order with the other dashboard.*.js files.
 * Top-level declarations are shared across those scripts.
 */
"use strict";

  // ---------------------------------------------------------------------------
  // Process manager
  // ---------------------------------------------------------------------------
  function setupProcesses() {
    bindPress("btn-shed-bloat", "/api/processes/shed-bloat", "Bloatware shed", {});
    bindPress("btn-restore-bloat", "/api/processes/restore-bloat", "Services restaurés", {});

    const body = $("process-tbody");
    if (body) {
      body.addEventListener("click", async (event) => {
        const button = event.target.closest("[data-pid]");
        if (!button) return;
        const pid = Number(button.dataset.pid);
        const accepted = await confirmAction(`Terminer le processus ${pid} ?`, "Cette action peut faire perdre des données non sauvegardées.");
        if (!accepted) return;
        try {
          await api("/api/processes/kill", { method: "POST", body: { pid } });
          showToast(`Processus ${pid} terminé`, "warning");
          markFresh("processes", 0);
          refreshProcesses();
        } catch (error) {
          showToast(error.message || "Impossible de terminer", "error");
        }
      });
    }
  }

  function updateProcessLoop() {
    clearInterval(state.processTimer);
    state.processTimer = 0;
    if (!isTab("tab-power-boot") || !visible()) return;
    state.processTimer = setInterval(refreshProcesses, 5000);
  }

  async function refreshProcesses() {
    if (!visible()) return;
    const tbody = $("process-tbody");
    if (!tbody) return;
    if (!isTab("tab-power-boot")) return;
    try {
      const data = await api("/api/processes");
      const processes = (data && data.processes) || [];
      markFresh("processes");
      if (!processes.length) {
        tbody.innerHTML = '<tr><td colspan="4" class="table-empty">Aucun processus lourd détecté.</td></tr>';
        return;
      }
      tbody.innerHTML = processes
        .map(
          (proc) => `<tr>
            <td style="font-weight:650;color:#fff">${esc(proc.name)}</td>
            <td class="font-mono text-orange">${num(proc.cpu_percent || 0, 1)}%</td>
            <td class="font-mono">${num(proc.memory_mb || 0, 0)} MB</td>
            <td><button type="button" class="mini-touch-btn danger" data-pid="${proc.pid}">Kill</button></td>
          </tr>`
        )
        .join("");
    } catch (_) {
      /* keep previous table on transient errors */
    }
  }

  // ---------------------------------------------------------------------------
  // Power orchestrator
  // ---------------------------------------------------------------------------
  function setupPower() {
    const reboot = async (mode, title, description) => {
      const accepted = await confirmAction(title, description);
      if (!accepted) return;
      try {
        await api("/api/system/reboot", { method: "POST", body: { mode } });
        showToast("Redémarrage lancé", "warning");
      } catch (error) {
        showToast(error.message || "Redémarrage impossible", "error");
      }
    };

    const eco = $("btn-reboot-eco");
    if (eco) eco.addEventListener("click", () => reboot("HEADLESS_ECO_HOTSPOT", "Redémarrer en ULTRA-ECO ?", "Le service redémarrera headless avec le hotspot actif."));

    const stockHotspot = $("btn-reboot-stock-hs");
    if (stockHotspot) stockHotspot.addEventListener("click", () => reboot("STOCK_HOTSPOT", "Redémarrer en STOCK + Hotspot ?", "Puissance complète avec dashboard distant prêt au boot."));

    const stock = $("btn-reboot-stock");
    if (stock) stock.addEventListener("click", () => reboot("STOCK_RESTORE", "Redémarrer maintenant ?", "Chaque démarrage repart en profil STOCK ; le service d'arrière-plan redémarre seul."));

    const shutdown = $("btn-shutdown-now");
    if (shutdown) {
      shutdown.addEventListener("click", async () => {
        const accepted = await confirmAction("Éteindre le PC ?", "Le serveur distant et le hotspot s'arrêteront.");
        if (!accepted) return;
        try {
          await api("/api/system/shutdown", { method: "POST", body: { timer_seconds: 5 } });
          showToast("Arrêt dans 5 s", "error");
        } catch (error) {
          showToast(error.message || "Arrêt impossible", "error");
        }
      });
    }

    const simple = {
      "btn-sleep": ["/api/system/sleep", "Mise en veille…", "Mettre en veille ?", "Le hotspot sera suspendu jusqu'au réveil physique."],
      "btn-hibernate": ["/api/system/hibernate", "Hibernation…", "Hiberner ?", "La mémoire sera sauvegardée sur le NVMe."],
      "btn-lock": ["/api/system/lock", "Session verrouillée", null, null],
    };
    for (const [id, [path, message, title, description]] of Object.entries(simple)) {
      const button = $(id);
      if (!button) continue;
      button.addEventListener("click", async () => {
        if (title) {
          const accepted = await confirmAction(title, description);
          if (!accepted) return;
        }
        try {
          await api(path, { method: "POST" });
          showToast(message, "success");
        } catch (error) {
          showToast(error.message || "Action impossible", "error");
        }
      });
    }

    document.querySelectorAll(".timer-btn").forEach((button) => {
      button.addEventListener("click", async () => {
        const seconds = Number(button.dataset.seconds || 0);
        try {
          await api("/api/system/shutdown", { method: "POST", body: { timer_seconds: seconds } });
          showToast(`Arrêt dans ${Math.round(seconds / 60)} min`, "warning");
        } catch (error) {
          showToast(error.message || "Planification impossible", "error");
        }
      });
    });

    const cancel = $("btn-cancel-shutdown");
    if (cancel) {
      cancel.addEventListener("click", async () => {
        try {
          await api("/api/system/shutdown/cancel", { method: "POST" });
          showToast("Arrêt annulé", "success");
        } catch (_) {
          showToast("Annulation impossible", "error");
        }
      });
    }
  }

  // ---------------------------------------------------------------------------
  // Diagnostics
  // ---------------------------------------------------------------------------
  function setupDiagnostics() {
    const button = $("btn-run-diagnostics");
    const output = $("diagnostics-output");
    if (!button) return;

    button.addEventListener("click", async () => {
      button.disabled = true;
      const original = button.textContent;
      button.textContent = "Diagnostics en cours…";
      showToast("Diagnostics en cours…", "warning");
      try {
        const data = await api("/api/diagnostics/run", { timeout: 60000 });
        if (output) output.hidden = false;
        const suites = (data && data.suites) || {};
        renderSuite("cpu", suites.cpu_power);
        renderSuite("gpu", suites.gpu_nvml);
        renderSuite("periph", suites.peripherals);
        renderSuite("boot", suites.boot_orchestrator);
        renderSuite("net", suites.network_hotspot);
        const verdict = (data && data.verdict) || "PASSED";
        setBadge("diag-conn-status", verdict, verdict === "PASSED" ? "green" : verdict === "WARNING" ? "orange" : "danger");
        showToast(`Diagnostics : ${verdict}`, verdict === "PASSED" ? "success" : verdict === "WARNING" ? "warning" : "error");
      } catch (error) {
        showToast(error.message || "Diagnostics échoués", "error");
      } finally {
        button.disabled = false;
        button.textContent = original;
      }
    });
  }

  function renderSuite(prefix, suite) {
    if (!suite) return;
    const pill = $(`pill-${prefix}`);
    const details = $(`details-${prefix}`);
    if (pill) {
      const status = suite.status || "INFO";
      pill.textContent = status;
      pill.className = `tech-badge ${status === "PASSED" || status === "OK" ? "green" : status === "WARNING" ? "orange" : "danger"}`;
    }
    if (details && Array.isArray(suite.details)) {
      details.innerHTML = suite.details
        .map((item) => {
          const color = item.status === "OK" ? "var(--green)" : item.status === "WARNING" ? "var(--orange)" : "var(--danger)";
          return `<div class="kv-row"><span class="kv-key">${esc(item.name)}</span><span class="kv-val" style="color:${color}">${esc(item.value)}</span></div>`;
        })
        .join("");
    }
  }

  // ---------------------------------------------------------------------------
  // Confirmation modal
  // ---------------------------------------------------------------------------
  function confirmAction(title, description) {
    const modal = $("confirmation-modal");
    if (!modal) return Promise.resolve(window.confirm(`${title}\n\n${description || ""}`));
    txt("modal-title", title);
    txt("modal-desc", description || "");
    modal.classList.add("active");
    modal.setAttribute("aria-hidden", "false");
    return new Promise((resolve) => {
      state.modalResolve = resolve;
    });
  }

  function closeModal(result) {
    const modal = $("confirmation-modal");
    if (modal) {
      modal.classList.remove("active");
      modal.setAttribute("aria-hidden", "true");
    }
    const resolve = state.modalResolve;
    state.modalResolve = null;
    if (resolve) resolve(result);
  }

  function setupModal() {
    const modal = $("confirmation-modal");
    if (!modal) return;
    $("modal-btn-cancel")?.addEventListener("click", () => closeModal(false));
    $("modal-btn-confirm")?.addEventListener("click", () => closeModal(true));
    modal.addEventListener("click", (event) => {
      if (event.target === modal) closeModal(false);
    });
    document.addEventListener("keydown", (event) => {
      if (event.key === "Escape" && modal.classList.contains("active")) closeModal(false);
    });
  }

  // ---------------------------------------------------------------------------
  // Network route pill & roaming
  // ---------------------------------------------------------------------------
  function setupRoutePill() {
    const pill = $("network-route-pill");
    const label = $("network-route-text");
    if (!pill || !label) return;
    const config = window.KIXOU_ENDPOINTS || {};
    const host = location.hostname;
    if (host === "192.168.137.1") {
      pill.className = "network-route-pill hotspot";
      label.textContent = "HOTSPOT DIRECT";
    } else if (host.toLowerCase().includes("kixou.local")) {
      pill.className = "network-route-pill mdns";
      label.textContent = "UNIVERSEL · KIXOU.LOCAL";
    } else {
      pill.className = "network-route-pill lan";
      label.textContent = `LAN · ${config.lan_ip || host}`;
    }
  }

  async function probeRoamingEndpoints() {
    const now = Date.now();
    if (now - state.roamingProbeAt < 30000) return;
    state.roamingProbeAt = now;

    const config = window.KIXOU_ENDPOINTS || {};
    const origin = location.origin;
    const candidates = [
      { name: "LAN Box", url: config.lan_url },
      { name: "Hotspot", url: config.hotspot_url },
      { name: "kixou.local", url: config.mdns_url },
    ].filter((entry) => entry.url && entry.url !== origin);

    for (const candidate of candidates) {
      try {
        const controller = new AbortController();
        const timer = setTimeout(() => controller.abort(), 1200);
        const response = await fetch(`${candidate.url}/api/health`, { signal: controller.signal, mode: "cors", cache: "no-store" });
        clearTimeout(timer);
        if (response.ok) {
          showToast(`Réseau détecté via ${candidate.name}`, "success");
          setTimeout(() => { location.href = candidate.url; }, 1200);
          return;
        }
      } catch (_) {}
    }
  }

  // ---------------------------------------------------------------------------
  // Fine-grained hardware limits
  // ---------------------------------------------------------------------------
  function applyLimits(data) {
    if (!data) return;
    const gpu = data.gpu || {};
    const cpu = data.cpu || {};
    const gpuSlider = $("slider-gpu-limit");
    if (gpuSlider) {
      const minimum = Math.round(Number(gpu.min_watts) || 50);
      const maximum = Math.round(Number(gpu.max_watts) || 200);
      if (Number(gpuSlider.min) !== minimum) gpuSlider.min = minimum;
      if (Number(gpuSlider.max) !== maximum) gpuSlider.max = Math.max(minimum + 5, maximum);
      const current = Number(gpu.current_watts) || Number(gpu.configured_watts) || minimum;
      if (document.activeElement !== gpuSlider) gpuSlider.value = Math.round(current);
      gpuSlider.disabled = !gpu.active;
      txt("val-gpu-limit", `${Math.round(Number(gpuSlider.value) || current)} W`);
    }
    const cpuSlider = $("slider-cpu-limit");
    if (cpuSlider) {
      const percent = Number(cpu.max_percent);
      if (document.activeElement !== cpuSlider) cpuSlider.value = Number.isFinite(percent) ? percent : 100;
      cpuSlider.disabled = false;
      txt("val-cpu-limit", `${Math.round(Number(cpuSlider.value))} %`);
    }
    syncSwitch("switch-cpu-boost", cpu.boost_enabled !== false);
    const custom = Boolean(gpu.configured_watts || cpu.configured_percent);
    setBadge("limits-active-badge", custom ? "CUSTOM" : "AUTO", custom ? "orange" : "green");
  }

  async function loadLimits() {
    try {
      const data = await api("/api/limits", { timeout: 12000 });
      applyLimits(data);
      markFresh("limits");
    } catch (_) {
      setBadge("limits-active-badge", "N/A", "orange");
    }
  }

  async function applyLimitsFromUi() {
    const gpuSlider = $("slider-gpu-limit");
    const cpuSlider = $("slider-cpu-limit");
    const boost = $("switch-cpu-boost");
    const button = $("btn-apply-limits");
    if (button) button.disabled = true;
    try {
      const jobs = [];
      if (gpuSlider && !gpuSlider.disabled) {
        jobs.push(api("/api/limits/gpu", { method: "POST", body: { watts: Number(gpuSlider.value) }, timeout: 20000 }));
      }
      const body = {};
      if (cpuSlider) body.max_percent = Number(cpuSlider.value);
      if (boost) body.boost = Boolean(boost.checked);
      if (Object.keys(body).length) {
        jobs.push(api("/api/limits/cpu", { method: "POST", body, timeout: 20000 }));
      }
      await Promise.all(jobs);
      showToast("Limites matérielles appliquées", "success");
      await loadLimits();
    } catch (error) {
      showToast(error.message || "Application impossible", "error");
    } finally {
      if (button) button.disabled = false;
    }
  }

  async function resetLimits() {
    try {
      const result = await api("/api/limits/reset", { method: "POST", timeout: 20000 });
      showToast(result && result.applied ? "Limites réinitialisées" : "Réinitialisation partielle", "success");
      await loadLimits();
    } catch (error) {
      showToast(error.message || "Réinitialisation impossible", "error");
    }
  }

  function setupLimits() {
    const gpu = $("slider-gpu-limit");
    const cpu = $("slider-cpu-limit");
    if (gpu) gpu.addEventListener("input", () => txt("val-gpu-limit", `${Math.round(Number(gpu.value))} W`));
    if (cpu) cpu.addEventListener("input", () => txt("val-cpu-limit", `${Math.round(Number(cpu.value))} %`));
    const apply = $("btn-apply-limits");
    if (apply) apply.addEventListener("click", applyLimitsFromUi);
    const reset = $("btn-reset-limits");
    if (reset) reset.addEventListener("click", resetLimits);
  }

  // ---------------------------------------------------------------------------
  // Automation rules
  // ---------------------------------------------------------------------------
  function applyRules(rules) {
    if (!rules) return;
    syncSwitch("switch-automation", rules.enabled);
    const idle = rules.idle || {};
    const empty = rules.empty_hotspot || {};
    syncSwitch("switch-rule-idle", idle.enabled);
    syncSwitch("switch-rule-empty", empty.enabled);
    syncSwitch("switch-rule-return", rules.return_wake !== false);

    const idleSlider = $("slider-idle-minutes");
    if (idleSlider && idle.minutes) idleSlider.value = Number(idle.minutes);
    const emptySlider = $("slider-empty-minutes");
    if (emptySlider && empty.minutes) emptySlider.value = Number(empty.minutes);
    txt("val-idle-slider", `${Math.round(Number(idleSlider ? idleSlider.value : idle.minutes || 15))} min`);
    txt("val-idle-minutes", Math.round(Number(idleSlider ? idleSlider.value : idle.minutes || 15)));
    txt("val-empty-slider", `${Math.round(Number(emptySlider ? emptySlider.value : empty.minutes || 30))} min`);
    txt("val-empty-minutes", Math.round(Number(emptySlider ? emptySlider.value : empty.minutes || 30)));
  }

  async function loadAutomation() {
    try {
      const rules = await api("/api/automation/rules", { timeout: 8000 });
      applyRules(rules);
      markFresh("automation");
    } catch (_) {}
  }

  async function saveAutomation() {
    const button = $("btn-save-automation");
    if (button) button.disabled = true;
    const idleSlider = $("slider-idle-minutes");
    const emptySlider = $("slider-empty-minutes");
    const body = {
      enabled: Boolean($("switch-automation") && $("switch-automation").checked),
      return_wake: Boolean($("switch-rule-return") && $("switch-rule-return").checked),
      idle: {
        enabled: Boolean($("switch-rule-idle") && $("switch-rule-idle").checked),
        minutes: Number(idleSlider ? idleSlider.value : 15),
      },
      empty_hotspot: {
        enabled: Boolean($("switch-rule-empty") && $("switch-rule-empty").checked),
        minutes: Number(emptySlider ? emptySlider.value : 30),
        screen_off: true,
      },
    };
    try {
      const rules = await api("/api/automation/rules", { method: "POST", body, timeout: 10000 });
      applyRules(rules);
      showToast("Règles enregistrées", "success");
    } catch (error) {
      showToast(error.message || "Enregistrement impossible", "error");
    } finally {
      if (button) button.disabled = false;
    }
  }

  function setupAutomation() {
    const idle = $("slider-idle-minutes");
    const empty = $("slider-empty-minutes");
    if (idle) {
      idle.addEventListener("input", () => {
        txt("val-idle-slider", `${Math.round(Number(idle.value))} min`);
        txt("val-idle-minutes", Math.round(Number(idle.value)));
      });
    }
    if (empty) {
      empty.addEventListener("input", () => {
        txt("val-empty-slider", `${Math.round(Number(empty.value))} min`);
        txt("val-empty-minutes", Math.round(Number(empty.value)));
      });
    }
    const save = $("btn-save-automation");
    if (save) save.addEventListener("click", saveAutomation);

    const toggle = $("switch-automation");
    if (toggle) {
      toggle.addEventListener("change", () => {
        setBadge("automation-badge", toggle.checked ? "ON" : "OFF", toggle.checked ? "green" : "");
      });
    }
  }

  // ---------------------------------------------------------------------------
  // Energy history
  // ---------------------------------------------------------------------------
  function renderEnergy(data) {
    if (!data) return;
    const today = data.today || {};
    const week = data.week || {};
    const windowData = data.window || {};
    txt("val-energy-today", num(today.kwh || 0, 2), "0.00");
    txt("val-energy-today-cost", `${num(today.cost_eur || 0, 2)} €`, "0.00 €");
    txt("val-energy-week", num(week.kwh || 0, 2), "0.00");
    txt("val-energy-week-cost", `${num(week.cost_eur || 0, 2)} €`, "0.00 €");
    txt("val-energy-avg", Math.round(windowData.avg_w || 0));
    txt("val-energy-peak", `Pic ${Math.round(windowData.peak_w || 0)} W`);
    txt("val-energy-window", num(windowData.kwh || 0, 2), "0.00");
    txt("val-energy-window-cost", `${num(windowData.cost_eur || 0, 2)} €`, "0.00 €");
    setBadge("energy-samples-badge", `${windowData.samples || 0} pt`, "green");
    const tariff = $("input-energy-tariff");
    const cfg = data.config || {};
    if (tariff && document.activeElement !== tariff && cfg.tariff_eur_kwh) {
      tariff.value = cfg.tariff_eur_kwh;
    }
  }

  function renderEnergyImpact(data) {
    const list = $("energy-impact-list");
    const badge = $("energy-impact-badge");
    if (!list) return;
    const labels = {
      SUPREME_ECO: "SUPREME-ECO",
      ULTRA_ECO: "ULTRA-ECO",
      LIGHT_ECO: "LIGHT-ECO",
      STOCK_GAMING: "STOCK",
    };
    const items = data && Array.isArray(data.profiles) ? data.profiles : [];
    if (!items.length) {
      list.innerHTML = '<div class="log-placeholder">Pas encore assez de mesures.</div>';
      if (badge) setBadge("energy-impact-badge", "—", "");
      return;
    }
    list.innerHTML = items.map((item) => {
      const name = labels[item.profile] || "AUTRE";
      const saved = Number(item.saved_vs_stock_w || 0);
      const savedText = saved > 0 ? `-${Math.round(saved)} W` : "référence";
      return `<div class="impact-row"><span class="impact-name">${name}</span>` +
        `<span class="impact-value">${Math.round(item.avg_w)} W · ${item.samples} pt</span>` +
        `<span class="impact-saved">${savedText}</span></div>`;
    }).join("");
    if (badge) setBadge("energy-impact-badge", `${items.length} profils`, "green");
  }

  async function loadEnergy() {
    try {
      const [data, impact] = await Promise.all([
        api(`/api/energy/summary?days=${state.energyDays}`, { timeout: 20000 }),
        api(`/api/energy/impact?days=${state.energyDays}`, { timeout: 20000 }),
      ]);
      state.energyData = data;
      renderEnergy(data);
      renderEnergyImpact(impact);
      markFresh("energy");
      scheduleCharts();
    } catch (_) {
      showToast("Historique énergie indisponible", "error");
    }
  }

  // ---------------------------------------------------------------------------
  // Full configuration backup / restore
  // ---------------------------------------------------------------------------
  function setupBackup() {
    const exportButton = $("btn-backup-export");
    const importButton = $("btn-backup-import");
    const fileInput = $("input-backup-import");
    const hint = $("backup-hint");

    if (exportButton) {
      exportButton.addEventListener("click", async () => {
        exportButton.disabled = true;
        try {
          const bundle = await api("/api/config/export", { timeout: 30000 });
          const blob = new Blob([JSON.stringify(bundle, null, 2)], { type: "application/json" });
          const url = URL.createObjectURL(blob);
          const link = document.createElement("a");
          const stamp = new Date().toISOString().slice(0, 16).replace(/[-:T]/g, "").slice(0, 12);
          link.href = url;
          link.download = `kixou-backup-${stamp}.json`;
          document.body.appendChild(link);
          link.click();
          link.remove();
          setTimeout(() => URL.revokeObjectURL(url), 1000);
          const count = bundle && bundle.files ? Object.keys(bundle.files).length : 0;
          showToast(`Sauvegarde téléchargée (${count} fichiers)`, "success");
          if (hint) {
            hint.textContent = bundle && bundle.secrets_included
              ? "Jetons d'alerte inclus : conserve ce fichier en lieu sûr."
              : "Sauvegarde sans jetons, prête à être archivée.";
          }
        } catch (error) {
          showToast(error.message || "Export impossible", "error");
        } finally {
          exportButton.disabled = false;
        }
      });
    }

    if (importButton && fileInput) {
      importButton.addEventListener("click", () => fileInput.click());
      fileInput.addEventListener("change", async () => {
        const file = fileInput.files && fileInput.files[0];
        fileInput.value = "";
        if (!file) return;
        if (file.size > 12 * 1024 * 1024) {
          showToast("Fichier trop volumineux", "error");
          return;
        }
        let bundle;
        try {
          bundle = JSON.parse(await file.text());
        } catch (_) {
          showToast("JSON invalide", "error");
          return;
        }
        importButton.disabled = true;
        try {
          const preview = await api("/api/config/import/preview", {
            method: "POST",
            body: bundle,
            timeout: 30000,
          });
          const changed = (preview.files || []).filter((entry) => entry.changes);
          const names = changed.map((entry) => entry.filename).slice(0, 8).join(", ");
          const extra = changed.length > 8 ? `, +${changed.length - 8}` : "";
          const description = changed.length
            ? `${changed.length} fichier(s) seront remplacés : ${names}${extra}.`
            : "Aucune différence détectée avec la configuration actuelle.";
          if (!(await confirmAction("Restaurer cette sauvegarde ?", description))) return;
          const result = await api("/api/config/import", {
            method: "POST",
            body: bundle,
            timeout: 30000,
          });
          const warnings = (result.warnings || []).length;
          showToast(`Restauration terminée (${(result.written || []).length} fichiers)`, "success");
          if (hint) {
            hint.textContent = warnings
              ? `${warnings} fichier(s) ignoré(s). Redémarre le service pour appliquer les réglages.`
              : "Restauration terminée. Redémarre le service pour appliquer les réglages.";
          }
          state.tabFresh = Object.create(null);
          activateTab(state.activeTab);
        } catch (error) {
          showToast(error.message || "Restauration impossible", "error");
        } finally {
          importButton.disabled = false;
        }
      });
    }
  }

  function setupEnergy() {
    document.querySelectorAll(".energy-range").forEach((button) => {
      button.addEventListener("click", () => {
        state.energyDays = Number(button.dataset.days) === 7 ? 7 : 1;
        document.querySelectorAll(".energy-range").forEach((node) => {
          setClass(node, "active", node === button);
        });
        loadEnergy();
      });
    });
    const save = $("btn-save-tariff");
    const tariff = $("input-energy-tariff");
    if (save && tariff) {
      save.addEventListener("click", async () => {
        const value = Number(tariff.value);
        if (!Number.isFinite(value) || value < 0 || value > 5) {
          showToast("Tarif invalide", "warning");
          return;
        }
        try {
          await api("/api/energy/config", { method: "POST", body: { tariff_eur_kwh: value } });
          showToast("Tarif enregistré", "success");
          markFresh("energy", 0);
          loadEnergy();
        } catch (error) {
          showToast(error.message || "Tarif non enregistré", "error");
        }
      });
    }
    const exportButton = $("btn-export-energy");
    if (exportButton) {
      exportButton.addEventListener("click", () => {
        const link = document.createElement("a");
        link.href = `/api/energy/export.csv?days=${state.energyDays === 7 ? 7 : 7}`;
        link.download = "kixou-energy.csv";
        document.body.appendChild(link);
        link.click();
        link.remove();
      });
    }
  }

