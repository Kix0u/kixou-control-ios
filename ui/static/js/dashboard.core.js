/**
 * Kixou Control Center — Dashboard engine v3 (part 1/10)
 * Constants, state, helpers, API, persistence, WebSocket, rendering.
 *
 * Loaded as a classic script in order with the other dashboard.*.js files.
 * Top-level declarations are shared across those scripts.
 */
"use strict";

  // ---------------------------------------------------------------------------
  // Constants & state
  // ---------------------------------------------------------------------------
  const MAX_POINTS = 45;
  const STORE_KEY = "kixou.v3.state";
  const TAB_KEY = "kixou.v3.tab";
  const WS_INTERVAL = 1000;

  const state = {
    ws: null,
    wsReady: false,
    wsRetry: 0,
    reconnectTimer: 0,
    fallbackTimer: 0,
    heartbeatTimer: 0,
    lastMessageAt: 0,
    lastSnapshotTs: 0,
    snapshot: null,
    profile: "STOCK_GAMING",
    activeTab: "tab-telemetry",
    history: { power: [], temps: [], net: [] },
    chartDirty: true,
    rafId: 0,
    persistAt: 0,
    screenTimer: 0,
    screenBusy: false,
    screenErrorShown: false,
    appsTimer: 0,
    appsData: null,
    appsQuery: "",
    appsSort: "load",
    appsOnly: false,
    lastTap: 0,
    modalResolve: null,
    tabFresh: Object.create(null),
    uploads: 0,
    bootDone: false,
    roamingProbeAt: 0,
    energyDays: 1,
    energyData: null,
    trackpadSens: 1,
    trackpadMove: { dx: 0, dy: 0 },
    trackpadScroll: 0,
    trackpadFlush: 0,
    installPrompt: null,
    authToken: "",
    authLocked: false,
    appEnergy: null,
    appEnergyTotal: 0,
  };

  const charts = { power: null, temps: null, net: null, energy: null };
  const threadCells = [];

  const $ = (id) => document.getElementById(id);
  const txt = (id, value, fallback = "--") => {
    const node = typeof id === "string" ? $(id) : id;
    if (!node) return;
    const next = value === undefined || value === null || value === "" ? fallback : String(value);
    if (node.textContent !== next) node.textContent = next;
  };
  const num = (value, digits = 1) =>
    typeof value === "number" && Number.isFinite(value) ? value.toFixed(digits) : "--";
  const clamp = (value, min, max) => Math.min(Math.max(value, min), max);
  const esc = (value) =>
    String(value === undefined || value === null ? "" : value).replace(/[&<>"']/g, (m) => ({
      "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#039;",
    })[m]);

  const visible = () => document.visibilityState === "visible";
  const isTab = (id) => state.activeTab === id;
  const setBar = (id, percent) => {
    const node = $(id);
    if (!node) return;
    const value = clamp(Number(percent) || 0, 0, 100);
    const width = `${value.toFixed(0)}%`;
    if (node.style.width !== width) node.style.width = width;
  };

  // Build a dashboard URL that honours the port/scheme actually in use, instead
  // of the old hardcoded :8080 (breaks with --port 9090 or the HTTPS server).
  function endpointUrl(ip) {
    if (!ip) return "";
    const config = window.KIXOU_ENDPOINTS || {};
    const scheme = location.protocol === "https:" ? "https" : (config.scheme || "http");
    const port = location.port || config.port || (scheme === "https" ? "443" : "80");
    return `${scheme}://${ip}:${port}`;
  }

  // Tell the server to stop pushing frames while the page is backgrounded.
  function sendVisibilityHint() {
    if (!state.ws || state.ws.readyState !== WebSocket.OPEN) return;
    try {
      state.ws.send(JSON.stringify({ type: "visibility", visible: visible() }));
    } catch (_) {}
  }

  // Shared-token authentication (see core/auth.py). The cookie is the primary
  // credential; localStorage is a fallback for clients that block cookies.
  const TOKEN_KEY = "kixou.token";
  function loadToken() {
    try {
      return localStorage.getItem(TOKEN_KEY) || "";
    } catch (_) {
      return "";
    }
  }
  function saveToken(token) {
    try {
      if (token) localStorage.setItem(TOKEN_KEY, token);
      else localStorage.removeItem(TOKEN_KEY);
    } catch (_) {}
  }
  function authHeaders() {
    return state.authToken ? { "X-Kixou-Token": state.authToken } : {};
  }

  function setBadge(id, label, tone) {
    const node = $(id);
    if (!node) return;
    if (node.textContent !== label) node.textContent = label;
    const cls = `tech-badge ${tone || ""}`.trim();
    if (node.className !== cls) node.className = cls;
  }

  function setClass(node, name, enabled) {
    if (node && node.classList.contains(name) !== enabled) node.classList.toggle(name, enabled);
  }

  function syncSwitch(id, value) {
    const input = $(id);
    if (!input) return;
    const next = Boolean(value);
    if (input.checked !== next && document.activeElement !== input) input.checked = next;
  }

  // ---------------------------------------------------------------------------
  // Networking helpers
  // ---------------------------------------------------------------------------
  async function api(path, options = {}) {
    const { method = "GET", body, timeout = 25000, expect = "json" } = options;
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), timeout);
    try {
      const headers = {};
      if (body !== undefined) headers["Content-Type"] = "application/json";
      if (state.authToken) headers["X-Kixou-Token"] = state.authToken;
      const response = await fetch(path, {
        method,
        cache: "no-store",
        credentials: "same-origin",
        headers: Object.keys(headers).length ? headers : undefined,
        body: body === undefined ? undefined : JSON.stringify(body),
        signal: controller.signal,
      });
      if (response.status === 401) {
        showLock();
        throw Object.assign(new Error("Jeton d'accès requis"), { status: 401 });
      }
      const type = response.headers.get("content-type") || "";
      let data = null;
      if (expect === "json" && type.includes("application/json")) data = await response.json();
      else if (expect === "text") data = await response.text();
      else if (type.includes("application/json")) data = await response.json();
      if (!response.ok) {
        const message = (data && (data.error || data.message)) || `HTTP ${response.status}`;
        const error = new Error(message);
        error.data = data;
        error.status = response.status;
        throw error;
      }
      return data;
    } catch (error) {
      if (error.name === "AbortError") throw new Error("Délai dépassé");
      throw error;
    } finally {
      clearTimeout(timer);
    }
  }

  function fireAndForget(path, options) {
    return api(path, options).catch(() => {});
  }

  // ---------------------------------------------------------------------------
  // Toasts
  // ---------------------------------------------------------------------------
  function showToast(message, type = "success") {
    const shelf = $("toast-container");
    if (!shelf) return;
    while (shelf.children.length >= 3) shelf.firstElementChild.remove();

    const toast = document.createElement("div");
    toast.className = `ios-toast ${type}`;

    const label = document.createElement("span");
    label.textContent = String(message);

    const icon = document.createElement("span");
    icon.style.cssText =
      "width:7px;height:7px;border-radius:50%;flex:0 0 auto;display:block;" +
      (type === "error"
        ? "background:#fb7185;box-shadow:0 0 0 3px rgba(251,113,133,.16)"
        : type === "warning"
          ? "background:#fbbf24;box-shadow:0 0 0 3px rgba(251,191,36,.16)"
          : "background:#34d399;box-shadow:0 0 0 3px rgba(52,211,153,.16)");

    toast.append(icon, label);
    shelf.appendChild(toast);
    setTimeout(() => {
      toast.classList.add("leaving");
      setTimeout(() => toast.remove(), 200);
    }, 2400);
  }

  // ---------------------------------------------------------------------------
  // Persistence (instant reload)
  // ---------------------------------------------------------------------------
  function persist(force = false) {
    const now = Date.now();
    if (!force && now - state.persistAt < 15000) return;
    state.persistAt = now;
    try {
      const payload = {
        ts: now,
        snapshot: state.snapshot,
        history: {
          power: state.history.power.slice(-MAX_POINTS),
          temps: state.history.temps.slice(-MAX_POINTS),
          net: state.history.net.slice(-MAX_POINTS),
        },
      };
      localStorage.setItem(STORE_KEY, JSON.stringify(payload));
    } catch (_) {
      /* quota / private mode: ignore */
    }
  }

  function restore() {
    try {
      const raw = localStorage.getItem(STORE_KEY);
      if (!raw) return false;
      const saved = JSON.parse(raw);
      if (!saved || !saved.snapshot || typeof saved.snapshot !== "object") return false;
      state.snapshot = saved.snapshot;
      state.profile = saved.snapshot.profile || state.profile;
      if (saved.history) {
        for (const key of ["power", "temps", "net"]) {
          const series = saved.history[key];
          if (Array.isArray(series)) state.history[key] = series.slice(-MAX_POINTS);
        }
      }
      state.lastSnapshotTs = saved.snapshot.timestamp || 0;
      return true;
    } catch (_) {
      return false;
    }
  }

  // ---------------------------------------------------------------------------
  // WebSocket + HTTP fallback
  // ---------------------------------------------------------------------------
  function connect() {
    if (state.authLocked) return;
    clearTimeout(state.reconnectTimer);
    if (state.ws && (state.ws.readyState === WebSocket.OPEN || state.ws.readyState === WebSocket.CONNECTING)) return;

    const protocol = location.protocol === "https:" ? "wss:" : "ws:";
    const tokenQuery = state.authToken ? `?token=${encodeURIComponent(state.authToken)}` : "";
    let socket;
    try {
      socket = new WebSocket(`${protocol}//${location.host}/ws${tokenQuery}`);
    } catch (_) {
      scheduleReconnect();
      startFallback();
      return;
    }
    state.ws = socket;

    socket.onopen = () => {
      state.wsReady = true;
      state.wsRetry = 0;
      state.lastMessageAt = Date.now();
      setConnection("live");
      stopFallback();
      bootDone();
      sendVisibilityHint();
    };

    socket.onmessage = (event) => {
      let data;
      try {
        data = JSON.parse(event.data);
      } catch (_) {
        return;
      }
      if (data && data.type === "pong") return;
      state.lastMessageAt = Date.now();
      onSnapshot(data);
    };

    socket.onclose = (event) => {
      state.wsReady = false;
      setConnection("offline");
      if (event && event.code === 4401) {
        showLock("Session expirée. Saisis à nouveau le jeton.");
        return;
      }
      scheduleReconnect();
      startFallback();
      probeRoamingEndpoints();
    };

    socket.onerror = () => {
      try {
        socket.close();
      } catch (_) {}
    };
  }

  function scheduleReconnect() {
    clearTimeout(state.reconnectTimer);
    // Exponential backoff with jitter so several tabs never retry in lockstep.
    const base = Math.min(700 * Math.pow(1.7, state.wsRetry++), 7000);
    const delay = base * (0.85 + Math.random() * 0.3);
    state.reconnectTimer = setTimeout(connect, delay);
  }

  function startFallback() {
    if (state.fallbackTimer) return;
    pollOnce();
    state.fallbackTimer = setInterval(pollOnce, 2500);
  }

  function stopFallback() {
    if (state.fallbackTimer) {
      clearInterval(state.fallbackTimer);
      state.fallbackTimer = 0;
    }
  }

  async function pollOnce() {
    if (state.wsReady || state.authLocked) return;
    try {
      const response = await fetch("/api/telemetry", {
        cache: "no-store",
        credentials: "same-origin",
        headers: state.authToken ? { "X-Kixou-Token": state.authToken } : undefined,
      });
      if (response.status === 401) {
        showLock();
        return;
      }
      if (!response.ok) return;
      onSnapshot(await response.json());
      if (!state.wsReady) setConnection("poll");
    } catch (_) {}
  }

  function setConnection(kind) {
    const dot = $("connection-dot");
    const label = $("connection-text");
    const banner = $("offline-banner");
    if (dot) dot.className = `status-dot ${kind === "live" ? "online" : kind === "poll" ? "stale" : ""}`.trim();
    if (label) {
      label.textContent =
        kind === "live" ? "LIVE · 1 s" : kind === "poll" ? "POLL · 2,5 s" : "RECONNEXION";
    }
    if (banner) banner.hidden = kind !== "offline";
  }

  function onSnapshot(data) {
    if (!data || typeof data !== "object") return;
    state.snapshot = data;
    if (data.profile) state.profile = data.profile;
    // Insights module: MESURÉ / ESTIMÉ badge, plug and regulator live values.
    if (typeof applyPowerSource === "function") applyPowerSource(data);
    scheduleRender();
    persist();
    bootDone();
  }

  function bootDone() {
    if (state.bootDone) return;
    state.bootDone = true;
    const bar = $("boot-bar");
    if (bar) bar.classList.add("done");
  }

  function startHeartbeat() {
    clearInterval(state.heartbeatTimer);
    state.heartbeatTimer = setInterval(() => {
      if (!state.wsReady) return;
      if (Date.now() - state.lastMessageAt > 9000) {
        try {
          state.ws.close();
        } catch (_) {}
      }
    }, 4000);
  }

  // ---------------------------------------------------------------------------
  // Background rendering (rAF coalesced, diffed)
  // ---------------------------------------------------------------------------
  function scheduleRender() {
    if (state.rafId) return;
    state.rafId = requestAnimationFrame(() => {
      state.rafId = 0;
      renderSnapshot();
    });
  }

  function renderSnapshot() {
    const data = state.snapshot;
    if (!data) return;

    const p = data.power || {};
    const c = data.cpu || {};
    const g = data.gpu || {};
    const s = data.storage || {};
    const net = data.network || {};
    const mem = data.memory || {};
    const periph = data.peripherals || {};

    // KPI
    txt("val-total-power", num(p.total_wall_watts, 1));
    txt("val-wh-saved", num(p.lifetime_wh_saved ?? p.cumulative_wh_saved, 2), "0.00");
    txt("val-cpu-power", num(p.cpu_package_watts, 1));
    txt("val-vcore", num(c.vcore_volts, 2));
    txt("val-cpu-temp", c.package_temp_c !== undefined ? Math.round(c.package_temp_c) : "--");
    txt("val-gpu-power", num(p.gpu_board_watts, 1));
    txt("val-gpu-pstate", g.pstate || "P8");
    txt("val-gpu-temp", g.core_temp_c !== undefined ? Math.round(g.core_temp_c) : "--");
    txt("val-gpu-clocks", `${g.core_clock_mhz || 0}/${g.memory_clock_mhz || 0} MHz`);
    txt("val-parked-cores", c.parked_threads_count !== undefined ? c.parked_threads_count : 22);
    txt("val-hotspot-mbps", num(net.hotspot_total_mbps, 1), "0.0");
    txt("val-hotspot-clients", net.active_clients_count !== undefined ? net.active_clients_count : 1);

    // Memory & GPU parts
    const vramTotalGb = (Number(g.vram_total_mb) || 0) / 1024;
    const vramUsedGb = (Number(g.vram_used_mb) || 0) / 1024;
    const ramTotalGb = (Number(mem.total_mb) || 0) / 1024;
    const ramUsedGb = (Number(mem.used_mb) || 0) / 1024;
    txt("val-vram-text", vramTotalGb > 0 ? `${num(vramUsedGb, 1)} / ${num(vramTotalGb, 1)} Go` : "-- / -- Go");
    txt("val-ram-text", ramTotalGb > 0 ? `${num(ramUsedGb, 1)} / ${num(ramTotalGb, 1)} Go` : "-- / -- Go");
    setBar("bar-vram", g.vram_percent);
    setBar("bar-ram", mem.percent);
    txt("val-gpu-load", `${num(Number(g.utilization_pct) || 0, 0)} %`);
    txt("val-vram-percent", `${num(Number(g.vram_percent) || 0, 0)} %`);
    txt("val-gpu-memory-controller", `${num(Number(g.memory_controller_pct) || 0, 0)} %`);
    txt("val-gpu-bus", `${num(Number(g.bus_interface_pct) || 0, 0)} %`);
    txt("val-gpu-core-temp", g.core_temp_c ? `${num(g.core_temp_c, 0)} °C` : "—");
    txt("val-gpu-hotspot", g.hotspot_temp_c ? `${num(g.hotspot_temp_c, 0)} °C` : "—");
    txt("val-gpu-vram-temp", g.vram_temp_c ? `${num(g.vram_temp_c, 0)} °C` : "—");
    txt("val-gpu-core-clock", `${num(Number(g.core_clock_mhz) || 0, 0)} MHz`);
    txt("val-gpu-mem-clock", `${num(Number(g.memory_clock_mhz) || 0, 0)} MHz`);
    txt("val-gpu-board-power", `${num(Number(g.power_watts) || 0, 1)} / ${num(Number(g.power_limit_watts) || 0, 0)} W`);
    const fanRpm = Number(g.fan_rpm) || 0;
    txt("val-gpu-fan", `${num(Number(g.fan_speed_pct) || 0, 0)} %${fanRpm ? ` · ${Math.round(fanRpm)} tr/min` : ""}`);
    txt("val-gpu-pcie", g.pcie_gen && g.pcie_width ? `Gen${g.pcie_gen} × ${g.pcie_width}` : "—");
    txt("val-cpu-load", `${num(Number(c.total_usage_pct) || 0, 0)} % · ${c.active_threads_count || 0}/${c.threads ? c.threads.length : 0} thr`);
    txt("val-swap-text", `${num((Number(mem.swap_used_mb) || 0) / 1024, 1)} Go`);

    // Profile lock
    if (data.profile) {
      state.profile = data.profile;
      updateProfileButtons(data.profile);
    }

    // Chart history (one point per telemetry timestamp)
    appendHistory(data);

    // Thread matrix
    if (Array.isArray(c.threads) && threadCells.length) {
      for (const thread of c.threads) {
        const cell = threadCells[thread.thread_id];
        if (!cell) continue;
        const parked = Boolean(thread.is_parked);
        setClass(cell.tile, "parked", parked);
        setClass(cell.tile, "active", !parked);
        if (parked) {
          txt(cell.usage, "0%");
          txt(cell.state, "C6");
        } else {
          txt(cell.usage, `${Math.round(thread.usage_pct || 0)}%`);
          txt(cell.state, `${thread.frequency_hz || thread.frequency_mhz || 0}M`);
        }
      }
    }

    // Peripheral switches
    syncSwitch("switch-hard-lock", periph.hard_lock_screen);
    syncSwitch("switch-60hz", periph.refresh_rate_60hz);
    syncSwitch("switch-mouse-m1", periph.mouse_mode1_blocked);
    syncSwitch("switch-mouse-m2", periph.mouse_mode2_cut);
    syncSwitch("switch-keyboard-m1", periph.keyboard_mode1_blocked);
    syncSwitch("switch-keyboard-m2", periph.keyboard_mode2_cut);
    syncSwitch("switch-webcam", periph.webcam_disabled);
    syncSwitch("switch-bluetooth", periph.bluetooth_disabled);
    syncSwitch("switch-audio", periph.audio_muted);
    syncSwitch("switch-secondary-nics", data.secondary_nics_disabled);
    syncSwitch("switch-rgb", periph.rgb_blackout);
    syncSwitch("switch-power-button-lock", periph.power_button_locked);
    syncSwitch("switch-chassis-led", periph.chassis_led_off);

    setBadge("badge-power-button", periph.power_button_locked ? "LOCKED" : "ACTIVE", periph.power_button_locked ? "orange" : "green");
    setBadge("badge-chassis-led", periph.chassis_led_off ? "0 W OFF" : "ON", periph.chassis_led_off ? "orange" : "green");

    // Night mode
    const night = Boolean(data.night_mode);
    applyNightUi(night);

    // Background engines (cheap flags only)
    setBadge("alerts-badge", data.alerts_enabled ? "ON" : "OFF", data.alerts_enabled ? "green" : "");
    setBadge("automation-badge", data.automation_enabled ? "ON" : "OFF", data.automation_enabled ? "green" : "");

    // Watchdog
    const alert = data.watchdog_alert;
    const pill = $("watchdog-status-pill");
    const banner = $("watchdog-alert-banner");
    if (pill) {
      const alertLevel = alert && alert.level ? String(alert.level).toLowerCase() : "normal";
      const label = alertLevel === "critical" ? "CRITICAL" : alertLevel === "warning" ? "WARNING" : "PROTECTED";
      setBadge("watchdog-status-pill", label, alertLevel === "critical" ? "danger" : alertLevel === "warning" ? "orange" : "green");
    }
    if (banner) {
      if (alert && alert.message) {
        txt(banner, alert.message);
        banner.hidden = false;
        setClass(banner, "critical", String(alert.level || "").toLowerCase() === "critical");
      } else {
        banner.hidden = true;
      }
    }

    // QoS live split
    const qos = data.qos || {};
    txt("qos-hotspot-rate", `${num(qos.hotspot_mbps || 0, 1)} Mbps`);
    txt("qos-pc-rate", `${num(qos.pc_mbps || 0, 1)} Mbps`);
    const split = $("qos-split-bar");
    if (split) {
      const total = (qos.hotspot_mbps || 0) + (qos.pc_mbps || 0);
      const pct = total > 0.01 ? clamp(((qos.hotspot_mbps || 0) / total) * 100, 8, 92) : 50;
      const width = `${pct.toFixed(0)}%`;
      if (split.style.width !== width) split.style.width = width;
    }

    // Endpoints & network mode
    const endpoints = data.endpoints || {};
    if (endpoints.lan_ip) {
      txt("disp-lan-ip", endpointUrl(endpoints.lan_ip));
      if (window.KIXOU_ENDPOINTS) window.KIXOU_ENDPOINTS.lan_ip = endpoints.lan_ip;
    }
    if (endpoints.hotspot_ip) txt("disp-hotspot-ip", endpointUrl(endpoints.hotspot_ip));
    if (endpoints.ethernet_mac) txt("disp-ethernet-mac", endpoints.ethernet_mac);
    if (endpoints.network_category) {
      setBadge("badge-network-category", endpoints.network_category.toUpperCase(), endpoints.network_category === "Private" ? "green" : "orange");
      syncSwitch("switch-network-category", endpoints.network_category === "Private");
    }
    if (endpoints.network_mode) {
      const lanOnly = endpoints.network_mode === "LAN_ONLY";
      syncSwitch("switch-lan-only-mode", lanOnly);
      setBadge("badge-network-mode", lanOnly ? "LAN UNIQUEMENT" : "LAN + HOTSPOT", lanOnly ? "orange" : "cyan");
      txt("desc-network-mode", lanOnly ? "Hotspot PC coupé · accès via la Box Wi-Fi" : `Hotspot actif · accès LAN ${endpoints.lan_ip || ""}`);
      setClass($("opt-lan-hotspot"), "active", !lanOnly);
      setClass($("opt-lan-only"), "active", lanOnly);
    }

    // Charts
    if (state.chartDirty) scheduleCharts();
  }

  function applyNightUi(active) {
    const btn = $("btn-toggle-night");
    const label = $("text-night-toggle");
    if (btn) setClass(btn, "active", active);
    if (label) label.textContent = active ? "QUITTER LE MODE NUIT" : "ACTIVER LE MODE NUIT";
    setBadge("badge-night-mode", active ? "ACTIVE" : "READY", active ? "green" : "purple");
  }

  function appendHistory(data) {
    const ts = data.timestamp || 0;
    if (ts && ts === state.lastSnapshotTs) return;
    if (ts) state.lastSnapshotTs = ts;

    const p = data.power || {};
    const c = data.cpu || {};
    const g = data.gpu || {};
    const s = data.storage || {};
    const net = data.network || {};

    state.history.power.push({ total: p.total_wall_watts || 0, cpu: p.cpu_package_watts || 0, gpu: p.gpu_board_watts || 0 });
    state.history.temps.push({ ccd0: c.ccd0_temp_c || 0, gpu: g.core_temp_c || 0, nvme: s.nvme_temp_c || 0 });
    state.history.net.push({ rx: net.hotspot_rx_mbps || 0, tx: net.hotspot_tx_mbps || 0 });
    for (const key of ["power", "temps", "net"]) {
      if (state.history[key].length > MAX_POINTS) state.history[key].shift();
    }
    state.chartDirty = true;
  }

