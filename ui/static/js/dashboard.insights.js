/**
 * Kixou Control Center — Dashboard engine v4 (insights)
 * Wall-power source, smart plug, target power, per-app energy,
 * monthly report and hardware audit log.
 *
 * Loaded as a classic script in order with the other dashboard.*.js files,
 * before dashboard.boot.js. Top-level declarations are shared with the other
 * modules: never redefine `api`, `state`, `txt`…
 */
"use strict";

  // ---------------------------------------------------------------------------
  // Live wall-power source (meter vs estimate), driven by the telemetry frame
  // ---------------------------------------------------------------------------
  function applyPowerSource(snapshot) {
    const power = (snapshot && snapshot.power) || {};
    const measured = power.source === "meter";
    setBadge(
      "power-source-badge",
      measured ? "MESURÉ" : "ESTIMÉ",
      measured ? "green" : ""
    );
    const hint = $("power-source-hint");
    if (hint) {
      const value = measured ? Number(power.measured_watts) || 0 : Number(power.total_wall_watts) || 0;
      hint.textContent = measured
        ? `Prise locale · ${num(value, 1)} W mesurés`
        : "Calcul CPU + GPU + plateforme · ajoute une prise pour mesurer";
    }
    const meter = (snapshot && snapshot.power_meter) || {};
    setBadge(
      "meter-live-badge",
      meter.enabled ? (meter.state === "ok" ? "EN LIGNE" : "HORS LIGNE") : "DÉSACTIVÉE",
      meter.enabled ? (meter.state === "ok" ? "green" : "orange") : ""
    );
    if (meter.enabled) {
      txt("meter-live-watts", meter.watts === null || meter.watts === undefined ? "—" : num(meter.watts, 1));
      txt("meter-live-age", meter.age_seconds === null || meter.age_seconds === undefined ? "—" : `${Math.round(meter.age_seconds)} s`);
    }
    const target = (snapshot && snapshot.power_target) || {};
    if (target.enabled) {
      txt("val-target-current", target.current_w === undefined ? "—" : num(target.current_w, 0));
    }
  }

  // ---------------------------------------------------------------------------
  // Smart plug card
  // ---------------------------------------------------------------------------
  async function loadPowerMeter() {
    try {
      const data = await api("/api/power/meter", { timeout: 8000 });
      applyPowerMeter(data);
      markFresh("power-meter");
    } catch (_) {
      setBadge("meter-config-badge", "INDISPONIBLE", "danger");
    }
  }

  function applyPowerMeter(data) {
    if (!data) return;
    syncSwitch("switch-power-meter", data.enabled);
    const driver = $("select-meter-driver");
    if (driver && data.driver) driver.value = data.driver;
    const host = $("input-meter-host");
    if (host && document.activeElement !== host) host.value = data.host || "";
    const user = $("input-meter-user");
    if (user && document.activeElement !== user) user.value = data.username || "";
    const password = $("input-meter-password");
    if (password && document.activeElement !== password) {
      password.value = data.has_password ? "••••" : "";
    }
    const states = {
      disabled: ["DÉSACTIVÉE", ""],
      waiting: ["EN ATTENTE", "orange"],
      ok: ["EN LIGNE", "green"],
      offline: ["HORS LIGNE", "danger"],
    };
    const [label, tone] = states[data.state] || ["—", ""];
    setBadge("meter-config-badge", label, tone);
    const detail = $("meter-error-hint");
    if (detail) {
      detail.textContent = data.error
        ? `Erreur : ${data.error}`
        : data.state === "ok"
          ? `Dernière mesure il y a ${Math.round(Number(data.age_seconds) || 0)} s.`
          : "Adresse locale attendue : ex. 192.168.1.50 ou 192.168.1.50:80.";
      setClass(detail, "is-error", Boolean(data.error));
    }
  }

  async function savePowerMeter() {
    const button = $("btn-save-meter");
    if (button) button.disabled = true;
    const password = $("input-meter-password");
    const body = {
      enabled: Boolean($("switch-power-meter") && $("switch-power-meter").checked),
      driver: ($("select-meter-driver") && $("select-meter-driver").value) || "tasmota",
      host: ($("input-meter-host") && $("input-meter-host").value.trim()) || "",
      username: ($("input-meter-user") && $("input-meter-user").value.trim()) || "",
    };
    // A masked password means "keep the stored one".
    if (password && password.value && password.value.indexOf("••••") !== 0) {
      body.password = password.value;
    }
    try {
      applyPowerMeter(await api("/api/power/meter", { method: "POST", body, timeout: 10000 }));
      showToast("Prise enregistrée", "success");
      markFresh("power-meter", 0);
    } catch (error) {
      showToast(error.message || "Prise non enregistrée", "error");
    } finally {
      if (button) button.disabled = false;
    }
  }

  async function testPowerMeter() {
    const button = $("btn-test-meter");
    if (button) button.disabled = true;
    try {
      const result = await api("/api/power/meter/test", { method: "POST", timeout: 15000 });
      if (result && result.ok) {
        showToast(`Prise joignable : ${num(result.watts, 1)} W`, "success");
      } else {
        showToast((result && result.error) || "Prise injoignable", "error");
      }
    } catch (error) {
      showToast(error.message || "Test impossible", "error");
    } finally {
      if (button) button.disabled = false;
      markFresh("power-meter", 0);
      loadPowerMeter();
    }
  }

  // ---------------------------------------------------------------------------
  // Target wall power regulator
  // ---------------------------------------------------------------------------
  async function loadPowerTarget() {
    try {
      const data = await api("/api/power/target", { timeout: 8000 });
      applyPowerTarget(data);
      markFresh("power-target");
    } catch (_) {
      setBadge("target-status-badge", "INDISPONIBLE", "danger");
    }
  }

  function applyPowerTarget(data) {
    if (!data) return;
    syncSwitch("switch-power-target", data.enabled);
    const slider = $("slider-target-watts");
    if (slider && document.activeElement !== slider) slider.value = String(Math.round(Number(data.target_watts) || 45));
    txt("val-target-watts", `${Math.round(Number(data.target_watts) || 45)} W`);
    const hysteresis = $("slider-target-hysteresis");
    if (hysteresis && document.activeElement !== hysteresis) hysteresis.value = String(Math.round(Number(data.hysteresis_watts) || 5));
    txt("val-target-hysteresis", `± ${Math.round(Number(data.hysteresis_watts) || 5)} W`);
    txt("val-target-current", data.current_w === null || data.current_w === undefined ? "—" : num(data.current_w, 0));
    const reasons = {
      no_measurement: "En attente d'une mesure",
      thermal_clamp: "Suspendu : cloche thermique",
      night_mode: "Suspendu : mode nuit",
    };
    const labels = {
      STOCK_GAMING: "STOCK",
      LIGHT_ECO: "LIGHT-ECO",
      ULTRA_ECO: "ULTRA-ECO",
      SUPREME_ECO: "SUPRÊME",
    };
    setBadge(
      "target-status-badge",
      data.enabled ? (reasons[data.blocked_by] || "ACTIF") : "OFF",
      data.enabled ? (data.blocked_by ? "orange" : "green") : ""
    );
    const hint = $("target-hint");
    if (hint) {
      hint.textContent = data.enabled
        ? `${reasons[data.blocked_by] || "Régulation active"} · palier ${(Number(data.rung) || 0) + 1}/${(data.ladder || []).length || 4} · profil ${labels[data.profile] || data.profile}`
        : "Le régulateur descend les paliers jusqu'à passer sous la cible, puis remonte après 60 s de marge.";
    }
  }

  async function savePowerTarget() {
    const body = {
      enabled: Boolean($("switch-power-target") && $("switch-power-target").checked),
      target_watts: Number(($("slider-target-watts") && $("slider-target-watts").value) || 45),
      hysteresis_watts: Number(($("slider-target-hysteresis") && $("slider-target-hysteresis").value) || 5),
    };
    if (!Number.isFinite(body.target_watts) || body.target_watts < 10) {
      showToast("Cible invalide (10 W minimum)", "warning");
      return;
    }
    try {
      applyPowerTarget(await api("/api/power/target", { method: "POST", body, timeout: 10000 }));
      showToast(body.enabled ? "Régulateur activé" : "Régulateur arrêté", "success");
      markFresh("power-target", 0);
    } catch (error) {
      showToast(error.message || "Cible non enregistrée", "error");
    }
  }

  // ---------------------------------------------------------------------------
  // Per-application energy (Wh today)
  // ---------------------------------------------------------------------------
  async function loadAppEnergy() {
    try {
      const data = await api("/api/energy/apps?limit=40", { timeout: 12000 });
      applyAppEnergy(data);
      markFresh("app-energy");
      renderAppsTable();
    } catch (_) {
      setBadge("app-energy-badge", "INDISPONIBLE", "danger");
    }
  }

  function applyAppEnergy(data) {
    if (!data) return;
    const apps = Array.isArray(data.apps) ? data.apps : [];
    state.appEnergy = Object.create(null);
    apps.forEach((entry) => {
      const key = String(entry.name || "").toLowerCase();
      if (key) state.appEnergy[key] = entry;
    });
    state.appEnergyTotal = Number(data && data.total_wh) || 0;
    const hours = Number(data && data.window_hours) || 0;
    setBadge("app-energy-badge", `${num(state.appEnergyTotal, 2)} Wh`, apps.length ? "green" : "");
    txt(
      "app-energy-total",
      hours >= 0.05
        ? `${num(state.appEnergyTotal, 2)} Wh sur ${num(hours, 1)} h de mesures (${data.date || "aujourd'hui"})`
        : "Le compteur démarre au lancement du service."
    );
    const list = $("app-energy-list");
    if (!list) return;
    if (!apps.length) {
      list.innerHTML = '<div class="log-placeholder">Pas encore de mesure. Le compteur s\'incrémente toutes les 10 s.</div>';
      return;
    }
    list.innerHTML = apps
      .slice(0, 10)
      .map((entry, index) => {
        const share = Math.max(2, Math.min(100, Number(entry.share_pct) || 0));
        return `<div class="energy-app-row">
          <span class="energy-app-rank">${index + 1}</span>
          <div class="energy-app-meta">
            <span class="energy-app-name" title="${esc(entry.name)}">${esc(entry.name)}</span>
            <span class="energy-app-sub">${num(entry.cpu_w, 1)} W CPU · ${num(entry.gpu_w, 1)} W GPU</span>
          </div>
          <div class="energy-app-bar"><span style="width:${share.toFixed(0)}%"></span></div>
          <span class="energy-app-value">${num(entry.wh, 3)} Wh</span>
        </div>`;
      })
      .join("");
  }

  async function resetAppEnergy() {
    if (!(await confirmAction("Remettre le compteur par app à zéro ?", "Les Wh cumulés aujourd'hui seront effacés."))) return;
    try {
      await api("/api/energy/apps/reset", { method: "POST" });
      showToast("Compteur réinitialisé", "success");
      loadAppEnergy();
    } catch (error) {
      showToast(error.message || "Réinitialisation impossible", "error");
    }
  }

  // ---------------------------------------------------------------------------
  // Monthly report (KPIs + PNG sheet)
  // ---------------------------------------------------------------------------
  async function loadMonthReport() {
    try {
      const data = await api("/api/report/month?days=30", { timeout: 20000 });
      applyMonthReport(data);
      markFresh("report");
    } catch (_) {
      setBadge("report-badge", "INDISPONIBLE", "danger");
    }
  }

  function applyMonthReport(data) {
    if (!data) return;
    const days = Number(data.days) || 30;
    setBadge("report-badge", `${days} JOURS`, "green");
    txt("val-report-kwh", num(data.kwh, 2));
    txt("val-report-cost", `${num(data.cost_eur, 2)} €`);
    txt("val-report-co2", num(data.co2_kg, 2));
    txt("val-report-avg", num(data.avg_w, 0));
    txt("val-report-peak", num(data.peak_w, 0));
    txt("val-report-samples", `${data.samples || 0} échantillons · ${num(data.tariff_eur_kwh, 4)} €/kWh · ${num(data.co2_g_per_kwh, 0)} gCO₂/kWh`);
    const series = Array.isArray(data.series) ? data.series : [];
    const chart = $("report-series");
    if (chart) {
      if (!series.length) {
        chart.innerHTML = '<div class="log-placeholder">Pas encore d\'historique sur la période.</div>';
      } else {
        const points = series.slice(-21);
        const peak = Math.max.apply(null, points.map((item) => Number(item.kwh) || 0)) || 0.01;
        chart.innerHTML = points
          .map((item) => {
            const height = Math.max(3, Math.round((Number(item.kwh) / peak) * 100));
            return `<div class="report-bar" title="${esc(item.date)} · ${num(item.kwh, 2)} kWh">
              <span style="height:${height}%"></span>
              <em>${esc(String(item.date || "").slice(8, 10))}</em>
            </div>`;
          })
          .join("");
      }
    }
    const co2Input = $("input-energy-co2");
    if (co2Input && document.activeElement !== co2Input && data.co2_g_per_kwh !== undefined) {
      co2Input.value = String(Math.round(Number(data.co2_g_per_kwh) || 56));
    }
  }

  function downloadMonthReport() {
    const link = document.createElement("a");
    link.href = "/api/report/month.png?days=30";
    link.download = "kixou-rapport-mensuel.png";
    document.body.appendChild(link);
    link.click();
    link.remove();
    showToast("Fiche mensuelle générée", "success");
  }

  // ---------------------------------------------------------------------------
  // Hardware audit log
  // ---------------------------------------------------------------------------
  async function loadAudit() {
    try {
      const data = await api("/api/audit?limit=60", { timeout: 12000 });
      applyAudit(data);
      markFresh("audit");
    } catch (_) {
      setBadge("audit-count-badge", "INDISPONIBLE", "danger");
    }
  }

  function applyAudit(data) {
    const entries = (data && Array.isArray(data.entries)) ? data.entries : [];
    setBadge("audit-count-badge", `${entries.length}`, entries.length ? "green" : "");
    const list = $("audit-list");
    if (!list) return;
    if (!entries.length) {
      list.innerHTML = '<div class="log-placeholder">Aucun changement matériel enregistré.</div>';
      return;
    }
    const sources = {
      dashboard: "Dashboard",
      regulator: "Régulateur",
      automation: "Automatisation",
      watchdog: "Watchdog",
      boot: "Démarrage",
      engine: "Moteur",
      ios: "iPhone",
    };
    list.innerHTML = entries
      .map((entry) => {
        const when = Number(entry.ts) ? new Date(Number(entry.ts) * 1000) : null;
        const stamp = when
          ? `${String(when.getDate()).padStart(2, "0")}/${String(when.getMonth() + 1).padStart(2, "0")} ${String(when.getHours()).padStart(2, "0")}:${String(when.getMinutes()).padStart(2, "0")}`
          : "";
        const before = entry.before === null || entry.before === undefined ? "" : String(entry.before);
        const after = entry.after === null || entry.after === undefined ? "" : String(entry.after);
        const delta = before || after ? `<span class="audit-delta">${esc(before)} → ${esc(after)}</span>` : "";
        return `<div class="audit-row">
          <span class="audit-time">${esc(stamp)}</span>
          <span class="audit-source">${esc(sources[entry.source] || entry.source || "")}</span>
          <div class="audit-body">
            <span class="audit-action">${esc(entry.action || "")}</span>
            <span class="audit-detail">${esc(entry.detail || "")}</span>
            ${delta}
          </div>
        </div>`;
      })
      .join("");
  }

  async function clearAudit() {
    if (!(await confirmAction("Vider le journal d'audit ?", "L'historique des changements matériels sera perdu."))) return;
    try {
      await api("/api/audit/clear", { method: "POST" });
      showToast("Journal vidé", "success");
      loadAudit();
    } catch (error) {
      showToast(error.message || "Journal non vidé", "error");
    }
  }

  // ---------------------------------------------------------------------------
  // Tab hook, wiring and init
  // ---------------------------------------------------------------------------
  function refreshInsights(target) {
    if (!target) return;
    if (target === "tab-telemetry") {
      if (!isFresh("power-meter", 10000)) loadPowerMeter();
      if (!isFresh("power-target", 5000)) loadPowerTarget();
    } else if (target === "tab-apps") {
      if (!isFresh("app-energy", 15000)) loadAppEnergy();
    } else if (target === "tab-energy") {
      if (!isFresh("report", 30000)) loadMonthReport();
    } else if (target === "tab-power-boot") {
      if (!isFresh("audit", 15000)) loadAudit();
    }
  }

  function setupInsights() {
    const saveMeter = $("btn-save-meter");
    if (saveMeter) saveMeter.addEventListener("click", savePowerMeter);
    const testMeter = $("btn-test-meter");
    if (testMeter) testMeter.addEventListener("click", testPowerMeter);

    const targetSlider = $("slider-target-watts");
    if (targetSlider) {
      targetSlider.addEventListener("input", () => txt("val-target-watts", `${Math.round(Number(targetSlider.value))} W`));
      targetSlider.addEventListener("change", savePowerTarget);
    }
    const hysteresis = $("slider-target-hysteresis");
    if (hysteresis) {
      hysteresis.addEventListener("input", () => txt("val-target-hysteresis", `± ${Math.round(Number(hysteresis.value))} W`));
      hysteresis.addEventListener("change", savePowerTarget);
    }
    const targetSwitch = $("switch-power-target");
    if (targetSwitch) targetSwitch.addEventListener("change", savePowerTarget);

    const report = $("btn-download-report");
    if (report) report.addEventListener("click", downloadMonthReport);
    const clear = $("btn-clear-audit");
    if (clear) clear.addEventListener("click", clearAudit);

    // The scheduled-shutdown cancel button used to share the watchdog id, so a
    // duplicate id left it dead: it now owns a unique id and its own binding.
    const cancelTimer = $("btn-cancel-shutdown-timer");
    if (cancelTimer) {
      cancelTimer.addEventListener("click", async () => {
        try {
          await api("/api/system/shutdown/cancel", { method: "POST" });
          showToast("Arrêt annulé", "success");
        } catch (_) {
          showToast("Annulation impossible", "error");
        }
      });
    }
    const reset = $("btn-reset-app-energy");
    if (reset) reset.addEventListener("click", resetAppEnergy);

    // First paint: the active tab is restored from localStorage by the boot
    // script, which also calls refreshInsights through activateTab.
    if (state.activeTab) refreshInsights(state.activeTab);
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", setupInsights);
  } else {
    setupInsights();
  }
