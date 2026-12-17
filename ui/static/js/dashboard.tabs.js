/**
 * Kixou Control Center — Dashboard engine v3 (part 3/10)
 * Tabs and lazy tab loaders.
 *
 * Loaded as a classic script in order with the other dashboard.*.js files.
 * Top-level declarations are shared across those scripts.
 */
"use strict";

  // ---------------------------------------------------------------------------
  // Tabs & lazy loaders
  // ---------------------------------------------------------------------------
  const TAB_LOADERS = {
    "tab-apps": () => loadAppsManager(),
    "tab-night": () => loadNight(),
    "tab-hotspot": () => loadNetwork(),
    "tab-screen-apps": () => loadScreenApps(),
    "tab-lean": () => loadLeanTab(),
    "tab-dropzone": () => loadDropzone(),
    "tab-energy": () => loadEnergy(),
    "tab-tweaks": () => loadTweaksTab(),
    "tab-power-boot": () => loadSystemTab(),
  };

  function isFresh(key, ttl = 15000) {
    return state.tabFresh[key] && Date.now() - state.tabFresh[key] < ttl;
  }

  function markFresh(key) {
    state.tabFresh[key] = Date.now();
  }

  function activateTab(target) {
    if (!target || !$(target)) return;
    state.activeTab = target;
    document.querySelectorAll(".bottom-tab-bar .tab-item").forEach((item) => {
      setClass(item, "active", item.dataset.target === target);
    });
    document.querySelectorAll(".tab-pane").forEach((pane) => {
      setClass(pane, "active", pane.id === target);
    });
    const scroller = $("app-main-scroller");
    if (scroller) scroller.scrollTop = 0;
    try {
      localStorage.setItem(TAB_KEY, target);
    } catch (_) {}

    updateScreenLoop();
    updateAppsLoop();

    if (target === "tab-telemetry") {
      resizeCharts(true);
      scheduleCharts();
      if (!isFresh("watchdog", 20000)) loadWatchdog();
      if (!isFresh("limits", 15000)) loadLimits();
    } else if (target === "tab-apps") {
      if (!isFresh("apps", 2500)) loadAppsManager();
    } else if (target === "tab-night") {
      if (!isFresh("night", 20000)) loadNight();
      if (!isFresh("automation", 15000)) loadAutomation();
    } else if (target === "tab-hotspot") {
      if (!isFresh("network", 20000)) loadNetwork();
    } else if (target === "tab-screen-apps") {
      if (!isFresh("apps", 4000)) loadApps();
      if (!isFresh("monitors", 30000)) loadMonitors();
      refreshScreenFrame();
    } else if (target === "tab-lean") {
      loadLeanTab();
    } else if (target === "tab-dropzone") {
      if (!isFresh("dropzone", 8000)) loadDropzone();
    } else if (target === "tab-energy") {
      resizeCharts(true);
      scheduleCharts();
      if (!isFresh("energy", 20000)) loadEnergy();
    } else if (target === "tab-tweaks") {
      loadTweaksTab();
    } else if (target === "tab-power-boot") {
      if (!isFresh("alerts", 20000)) loadAlerts();
      loadPwaStatus();
    }

    // Insights module (meter, target power, per-app Wh, report, audit).
    if (typeof refreshInsights === "function") refreshInsights(target);
  }

  function setupTabs() {
    document.querySelectorAll(".bottom-tab-bar .tab-item").forEach((item) => {
      item.addEventListener("click", () => activateTab(item.dataset.target));
    });
  }

  // ---------------------------------------------------------------------------
  // Data loaders (tab scoped)
  // ---------------------------------------------------------------------------
  async function loadNight() {
    try {
      const night = await api("/api/night/status");
      applyNightStatus(night);
      markFresh("night");
    } catch (_) {
      showToast("Statut nuit indisponible", "error");
    }
    loadWatchdog();
  }

  async function loadWatchdog() {
    try {
      const watchdog = await api("/api/watchdog/status");
      applyWatchdogStatus(watchdog);
      markFresh("watchdog");
    } catch (_) {
      /* the watchdog card simply keeps its previous values */
    }
  }

  function applyNightStatus(data) {
    if (!data) return;
    const cfg = data.config && typeof data.config === "object" ? data.config : data;
    applyNightUi(Boolean(data.is_night_mode_active !== undefined ? data.is_night_mode_active : data.is_night_mode));
    syncSwitch("switch-night-schedule", cfg.schedule_enabled);
    const start = $("input-night-start");
    const end = $("input-night-end");
    const restore = $("select-night-restore");
    if (start && cfg.start_time) start.value = cfg.start_time;
    if (end && cfg.end_time) end.value = cfg.end_time;
    if (restore && cfg.restore_mode) restore.value = cfg.restore_mode;
    const activeDays = new Set(Array.isArray(cfg.days) ? cfg.days.map(Number) : [0, 1, 2, 3, 4, 5, 6]);
    document.querySelectorAll(".night-day").forEach((box) => {
      box.checked = activeDays.has(Number(box.value));
    });
    syncSwitch("switch-night-skip-active", cfg.skip_when_active);
  }

  function applyWatchdogStatus(data) {
    if (!data) return;
    const cfg = data.config || {};
    const warn = $("slider-watchdog-warn");
    const crit = $("slider-watchdog-crit");
    const emerg = $("slider-watchdog-emerg");
    if (warn && cfg.warn_cpu_c) {
      warn.value = Math.round(cfg.warn_cpu_c);
      txt("val-watchdog-warn", `${Math.round(cfg.warn_cpu_c)} °C / ${Math.round(cfg.warn_gpu_c || cfg.warn_cpu_c + 2)} °C`);
    }
    if (crit && cfg.crit_cpu_c) {
      crit.value = Math.round(cfg.crit_cpu_c);
      txt("val-watchdog-crit", `${Math.round(cfg.crit_cpu_c)} °C / ${Math.round(cfg.crit_gpu_c || cfg.crit_cpu_c + 2)} °C`);
    }
    if (emerg && cfg.shutdown_cpu_c) {
      emerg.value = Math.round(cfg.shutdown_cpu_c);
      txt("val-watchdog-emerg", `${Math.round(cfg.shutdown_cpu_c)} °C / ${Math.round(cfg.shutdown_gpu_c || cfg.shutdown_cpu_c - 2)} °C`);
    }
    syncSwitch("switch-watchdog-autokill", cfg.auto_kill_runaway);

    const log = $("watchdog-events-log");
    if (log) {
      const events = Array.isArray(data.recent_events) ? data.recent_events : [];
      if (!events.length) {
        log.innerHTML = '<div class="log-placeholder">Aucun incident thermique détecté.</div>';
      } else {
        log.innerHTML = events
          .slice(0, 12)
          .map((event) => `<div class="log-entry"><span class="log-time">${esc(event.timestamp || event.time || "")}</span>${esc(event.message || event.type || "")}</div>`)
          .join("");
      }
    }
  }

  async function loadNetwork() {
    try {
      const [boot, wifi, qos, wake, bootProfile] = await Promise.all([
        api("/api/bootstrap"),
        api("/api/wifi/security"),
        api("/api/qos/status"),
        api("/api/system/wake-profile").catch(() => null),
        api("/api/system/boot-profile").catch(() => null),
      ]);
      if (boot && boot.hotspot) {
        const ssid = $("input-hotspot-ssid");
        if (ssid && boot.hotspot.ssid) ssid.value = boot.hotspot.ssid;
        const band = $("select-hotspot-band");
        if (band && boot.hotspot.band_code !== undefined) {
          band.value = Number(boot.hotspot.band_code) === 1 ? "2.4ghz" : "5ghz";
        }
      }
      const wakeSelect = $("select-wake-profile");
      if (wakeSelect && wake && wake.profile) wakeSelect.value = wake.profile;
      const bootSelect = $("select-boot-profile");
      if (bootSelect && bootProfile && bootProfile.profile) bootSelect.value = bootProfile.profile;
      renderWifiClients(wifi);
      applyQosStatus(qos);
      markFresh("network");
    } catch (_) {
      showToast("Informations réseau indisponibles", "error");
    }
  }

  function applyQosStatus(data) {
    if (!data) return;
    const profile = data.active_profile || data.cap_preset;
    const select = $("select-qos-profile");
    if (select && profile) select.value = profile;
    syncSwitch("switch-pause-updates", data.updates_paused !== undefined ? data.updates_paused : data.wu_paused);
  }

  function renderWifiClients(data) {
    const tbody = $("wifi-clients-tbody");
    if (!tbody) return;
    const clients = (data && (data.active_clients || data.clients)) || [];
    syncSwitch("switch-strict-whitelist", data && data.strict_whitelist_mode);

    if (!clients.length) {
      tbody.innerHTML = '<tr><td colspan="4" class="table-empty">Aucun appareil détecté sur le Hotspot.</td></tr>';
      return;
    }

    tbody.innerHTML = clients
      .map((client) => {
        const status = String(client.status || "UNKNOWN").toLowerCase();
        const tone = status === "trusted" ? "green" : status === "blocked" ? "danger" : "orange";
        return `<tr>
          <td>
            <div style="font-weight:650;color:#fff">${esc(client.name || "Client")}</div>
            <div style="font-size:9.5px;color:${client.is_apple ? "var(--green)" : "var(--muted)"}">${esc(client.vendor || "Inconnu")}</div>
          </td>
          <td>
            <div class="font-mono" style="font-size:10.5px">${esc(client.ip || "")}</div>
            <div class="font-mono" style="font-size:9.5px;color:var(--muted)">${esc(client.mac || "")}</div>
          </td>
          <td><span class="tech-badge ${tone}">${esc(status.toUpperCase())}</span></td>
          <td>
            <div style="display:flex;gap:4px">
              ${status !== "trusted" ? `<button type="button" class="mini-touch-btn" data-wifi-action="trust" data-mac="${esc(client.mac)}" data-name="${esc(client.name || "")}">Trust</button>` : ""}
              ${status !== "blocked" ? `<button type="button" class="mini-touch-btn danger" data-wifi-action="block" data-mac="${esc(client.mac)}">Block</button>` : ""}
            </div>
          </td>
        </tr>`;
      })
      .join("");
  }

  async function loadScreenApps() {
    refreshScreenFrame();
    if (!isFresh("apps", 4000)) await loadApps();
    markFresh("screen");
  }

  async function loadDropzone() {
    try {
      const data = await api("/api/dropzone/list");
      applyDiskGuard(data && data.guard);
      renderDropzoneFiles(data && data.files);
      markFresh("dropzone");
    } catch (_) {
      showToast("Dropzone indisponible", "error");
    }
  }

  function loadSystemTab() {
    markFresh("system");
  }

