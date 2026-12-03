/**
 * Kixou Control Center — Dashboard engine v3
 * -------------------------------------------------------------
 * Goals: instant first paint on reload, zero layout thrash,
 * one shared WebSocket, lazy tab data, resilient reconnection.
 *
 * Architecture:
 *  1. Last snapshot + chart history are persisted and repainted
 *     synchronously before the socket connects (stale-while-revalidate).
 *  2. WebSocket frames are coalesced through requestAnimationFrame;
 *     every DOM write is diffed so idle ticks cost almost nothing.
 *  3. Each tab only fetches its own data when opened (TTL cached).
 *  4. Every action is optimistic with rollback + toast on failure.
 */
(() => {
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
    processTimer: 0,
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

  // ---------------------------------------------------------------------------
  // Charts
  // ---------------------------------------------------------------------------
  function setupCharts() {
    const make = (id) => {
      const canvas = $(id);
      if (!canvas) return null;
      const ctx = canvas.getContext("2d", { alpha: true });
      return ctx ? { canvas, ctx, w: 0, h: 0 } : null;
    };
    charts.power = make("chart-power");
    charts.temps = make("chart-temps");
    charts.net = make("chart-net");
    charts.energy = make("chart-energy");

    if (typeof ResizeObserver !== "undefined") {
      const observer = new ResizeObserver(() => {
        resizeCharts(true);
        scheduleCharts();
      });
      ["chart-power", "chart-temps", "chart-net", "chart-energy"].forEach((id) => {
        const node = $(id);
        if (node) observer.observe(node.parentElement || node);
      });
    } else {
      window.addEventListener("resize", () => {
        resizeCharts(true);
        scheduleCharts();
      }, { passive: true });
    }
  }

  function resizeChart(chart) {
    if (!chart) return false;
    const rect = chart.canvas.getBoundingClientRect();
    const width = Math.round(rect.width);
    const height = Math.round(rect.height);
    if (!width || !height) return false;
    const dpr = Math.min(window.devicePixelRatio || 1, 2);
    const pixelWidth = Math.round(width * dpr);
    const pixelHeight = Math.round(height * dpr);
    if (chart.canvas.width !== pixelWidth || chart.canvas.height !== pixelHeight) {
      chart.canvas.width = pixelWidth;
      chart.canvas.height = pixelHeight;
    }
    chart.w = width;
    chart.h = height;
    chart.ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    return true;
  }

  function resizeCharts(force = false) {
    for (const key of ["power", "temps", "net", "energy"]) {
      const chart = charts[key];
      if (!chart) continue;
      if (force || !chart.w || !chart.h) resizeChart(chart);
    }
  }

  function scheduleCharts() {
    state.chartDirty = false;
    requestAnimationFrame(drawCharts);
  }

  function drawCharts() {
    if (!visible()) return;
    if (isTab("tab-energy")) {
      drawEnergyChart();
      return;
    }
    if (!isTab("tab-telemetry")) return;
    drawSeries(charts.power, state.history.power, [
      { key: "total", color: "#22d3ee", max: 180 },
      { key: "cpu", color: "#34d399", max: 180 },
      { key: "gpu", color: "#fbbf24", max: 180 },
    ]);
    drawSeries(charts.temps, state.history.temps, [
      { key: "ccd0", color: "#22d3ee", max: 100 },
      { key: "gpu", color: "#fbbf24", max: 100 },
      { key: "nvme", color: "#a78bfa", max: 100 },
    ]);
    drawSeries(charts.net, state.history.net, [
      { key: "rx", color: "#34d399", max: 50 },
      { key: "tx", color: "#22d3ee", max: 50 },
    ]);
  }

  function drawSeries(chart, history, seriesList) {
    if (!chart || !resizeChart(chart)) return;
    const { ctx, w, h } = chart;
    ctx.clearRect(0, 0, w, h);

    ctx.strokeStyle = "rgba(255,255,255,0.045)";
    ctx.lineWidth = 1;
    ctx.beginPath();
    for (let i = 1; i <= 3; i++) {
      const y = Math.round((h / 4) * i) + 0.5;
      ctx.moveTo(0, y);
      ctx.lineTo(w, y);
    }
    ctx.stroke();

    if (!history || history.length < 2) return;
    const step = w / (MAX_POINTS - 1);
    const startX = w - (history.length - 1) * step;

    for (const series of seriesList) {
      ctx.strokeStyle = series.color;
      ctx.lineWidth = 1.7;
      ctx.lineJoin = "round";
      ctx.lineCap = "round";
      ctx.beginPath();
      for (let i = 0; i < history.length; i++) {
        const value = history[i][series.key] || 0;
        const norm = clamp(value / series.max, 0, 1);
        const y = h - norm * (h - 10) - 5;
        const x = startX + i * step;
        if (i === 0) ctx.moveTo(x, y);
        else ctx.lineTo(x, y);
      }
      ctx.stroke();
    }
  }

  function drawEnergyChart() {
    const chart = charts.energy;
    if (!chart || !resizeChart(chart)) return;
    const { ctx, w, h } = chart;
    ctx.clearRect(0, 0, w, h);

    ctx.strokeStyle = "rgba(255,255,255,0.045)";
    ctx.lineWidth = 1;
    ctx.beginPath();
    for (let i = 1; i <= 3; i++) {
      const y = Math.round((h / 4) * i) + 0.5;
      ctx.moveTo(0, y);
      ctx.lineTo(w, y);
    }
    ctx.stroke();

    const series = state.energyData && Array.isArray(state.energyData.series) ? state.energyData.series : [];
    if (series.length < 2) {
      ctx.fillStyle = "rgba(148,163,184,0.65)";
      ctx.font = "11px -apple-system, system-ui, sans-serif";
      ctx.textAlign = "center";
      ctx.fillText("Historique en cours de constitution…", w / 2, h / 2);
      return;
    }

    let peak = 0;
    for (const point of series) peak = Math.max(peak, Number(point.avg_w) || 0);
    const ceiling = Math.max(60, peak * 1.15);
    const step = w / (series.length - 1);

    // Area fill under the average power curve.
    const gradient = ctx.createLinearGradient(0, 0, 0, h);
    gradient.addColorStop(0, "rgba(52,211,153,0.26)");
    gradient.addColorStop(1, "rgba(52,211,153,0.01)");
    ctx.beginPath();
    ctx.moveTo(0, h);
    for (let i = 0; i < series.length; i++) {
      const value = Number(series[i].avg_w) || 0;
      const x = i * step;
      const y = h - clamp(value / ceiling, 0, 1) * (h - 10) - 4;
      ctx.lineTo(x, y);
    }
    ctx.lineTo(w, h);
    ctx.closePath();
    ctx.fillStyle = gradient;
    ctx.fill();

    // Line.
    ctx.beginPath();
    for (let i = 0; i < series.length; i++) {
      const value = Number(series[i].avg_w) || 0;
      const x = i * step;
      const y = h - clamp(value / ceiling, 0, 1) * (h - 10) - 4;
      if (i === 0) ctx.moveTo(x, y);
      else ctx.lineTo(x, y);
    }
    ctx.strokeStyle = "#34d399";
    ctx.lineWidth = 1.8;
    ctx.lineJoin = "round";
    ctx.lineCap = "round";
    ctx.stroke();

    ctx.fillStyle = "rgba(148,163,184,0.7)";
    ctx.font = "9px -apple-system, system-ui, sans-serif";
    ctx.textAlign = "left";
    ctx.fillText(`${Math.round(ceiling)} W`, 6, 11);
    ctx.textAlign = "right";
    ctx.fillText(`${Math.round(peak)} W pic`, w - 6, 11);
  }

  // ---------------------------------------------------------------------------
  // Tabs & lazy loaders
  // ---------------------------------------------------------------------------
  const TAB_LOADERS = {
    "tab-night": () => loadNight(),
    "tab-hotspot": () => loadNetwork(),
    "tab-screen-apps": () => loadScreenApps(),
    "tab-dropzone": () => loadDropzone(),
    "tab-energy": () => loadEnergy(),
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
    updateProcessLoop();

    if (target === "tab-telemetry") {
      resizeCharts(true);
      scheduleCharts();
      if (!isFresh("watchdog", 20000)) loadWatchdog();
      if (!isFresh("limits", 15000)) loadLimits();
    } else if (target === "tab-night") {
      if (!isFresh("night", 20000)) loadNight();
      if (!isFresh("automation", 15000)) loadAutomation();
    } else if (target === "tab-hotspot") {
      if (!isFresh("network", 20000)) loadNetwork();
    } else if (target === "tab-screen-apps") {
      if (!isFresh("apps", 4000)) loadApps();
      if (!isFresh("monitors", 30000)) loadMonitors();
      refreshScreenFrame();
    } else if (target === "tab-dropzone") {
      if (!isFresh("dropzone", 8000)) loadDropzone();
    } else if (target === "tab-energy") {
      resizeCharts(true);
      scheduleCharts();
      if (!isFresh("energy", 20000)) loadEnergy();
    } else if (target === "tab-power-boot") {
      if (!isFresh("processes", 4000)) refreshProcesses();
      if (!isFresh("alerts", 20000)) loadAlerts();
      loadPwaStatus();
    }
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
    if (!isFresh("processes", 4000)) refreshProcesses();
    markFresh("system");
    updateProcessLoop();
  }

  // ---------------------------------------------------------------------------
  // Profiles
  // ---------------------------------------------------------------------------
  function setupProfiles() {
    const bind = (id, profile) => {
      const button = $(id);
      if (!button) return;
      button.addEventListener("click", () => applyProfile(profile, button));
    };
    bind("btn-profile-supreme", "SUPREME_ECO");
    bind("btn-profile-ultra", "ULTRA_ECO");
    bind("btn-profile-light", "LIGHT_ECO");
    bind("btn-profile-stock", "STOCK_GAMING");
  }

  function updateProfileButtons(profile) {
    const classes = {
      SUPREME_ECO: "btn-profile-supreme",
      ULTRA_ECO: "btn-profile-ultra",
      LIGHT_ECO: "btn-profile-light",
      STOCK_GAMING: "btn-profile-stock",
    };
    for (const [name, id] of Object.entries(classes)) {
      setClass($(id), "active", name === profile);
    }
  }

  async function applyProfile(profile, button) {
    const previous = state.profile;
    state.profile = profile;
    updateProfileButtons(profile);
    setClass(button, "is-success", true);
    setTimeout(() => setClass(button, "is-success", false), 550);
    try {
      await api("/api/power/profile", { method: "POST", body: { profile } });
      showToast(`Profil ${profile.replace("_", "-")} appliqué`, "success");
      if (profile === "SUPREME_ECO" || profile === "ULTRA_ECO" || profile === "LIGHT_ECO") {
        applyNightUi(state.snapshot ? Boolean(state.snapshot.night_mode) : false);
      }
    } catch (error) {
      state.profile = previous;
      updateProfileButtons(previous);
      showToast(error.message || "Échec du profil", "error");
    }
  }

  // ---------------------------------------------------------------------------
  // Generic optimistic controls
  // ---------------------------------------------------------------------------
  function bindToggle(id, path, key = "enabled", message = "Réglage mis à jour") {
    const input = $(id);
    if (!input) return;
    input.addEventListener("change", async () => {
      const desired = input.checked;
      try {
        await api(path, { method: "POST", body: { [key]: desired } });
        showToast(message, "success");
      } catch (error) {
        input.checked = !desired;
        showToast(error.message || "Échec du réglage", "error");
      }
    });
  }

  function bindPress(id, path, message, { method = "POST", body } = {}) {
    const button = $(id);
    if (!button) return;
    button.addEventListener("click", async () => {
      setClass(button, "is-success", true);
      try {
        await api(path, { method, body });
        if (message) showToast(message, "success");
      } catch (error) {
        showToast(error.message || "Action échouée", "error");
      } finally {
        setTimeout(() => setClass(button, "is-success", false), 450);
      }
    });
  }

  function setupDisplayControls() {
    bindPress("btn-screen-off", "/api/display/power", "Écrans éteints", { body: { state: "off" } });
    bindPress("btn-screen-on", "/api/display/power", "Écrans réveillés", { body: { state: "on" } });

    const brightness = $("slider-brightness");
    const brightnessLabel = $("val-brightness");
    if (brightness && brightnessLabel) {
      let timer = 0;
      brightness.addEventListener("input", () => {
        brightnessLabel.textContent = `${brightness.value} %`;
        clearTimeout(timer);
        timer = setTimeout(() => {
          fireAndForget("/api/display/brightness", { method: "POST", body: { level: Number(brightness.value) } });
        }, 120);
      });
    }
  }

  function setupPeripherals() {
    bindToggle("switch-hard-lock", "/api/display/hard-lock");
    bindToggle("switch-60hz", "/api/display/refresh-rate");
    bindToggle("switch-mouse-m1", "/api/peripherals/mouse-block");
    bindToggle("switch-mouse-m2", "/api/peripherals/mouse-cutoff");
    bindToggle("switch-keyboard-m1", "/api/peripherals/keyboard-block");
    bindToggle("switch-keyboard-m2", "/api/peripherals/keyboard-cutoff");
    bindToggle("switch-webcam", "/api/peripherals/webcam");
    bindToggle("switch-bluetooth", "/api/peripherals/bluetooth");
    bindToggle("switch-audio", "/api/peripherals/audio-mute");
    bindToggle("switch-secondary-nics", "/api/peripherals/secondary-nics");
    bindToggle("switch-rgb", "/api/peripherals/rgb-blackout");
    bindToggle("switch-power-button-lock", "/api/peripherals/power-button-lock");
    bindToggle("switch-chassis-led", "/api/peripherals/chassis-led");
  }

  function setupMedia() {
    const volume = $("slider-volume");
    const volumeLabel = $("val-volume");
    if (volume && volumeLabel) {
      let timer = 0;
      volume.addEventListener("input", () => {
        volumeLabel.textContent = `${volume.value} %`;
        clearTimeout(timer);
        timer = setTimeout(() => {
          fireAndForget("/api/media/volume", { method: "POST", body: { level: Number(volume.value) } });
        }, 120);
      });
    }

    const map = {
      "btn-media-prev": "prev",
      "btn-media-play": "play_pause",
      "btn-media-next": "next",
      "btn-media-mute": "mute",
    };
    for (const [id, action] of Object.entries(map)) {
      const button = $(id);
      if (!button) continue;
      button.addEventListener("click", () => {
        api("/api/media/key", { method: "POST", body: { action } })
          .then(() => showToast(`Média : ${action.replace("_", " ")}`, "success"))
          .catch(() => showToast("Commande média échouée", "error"));
      });
    }
  }

  // ---------------------------------------------------------------------------
  // Watchdog UI
  // ---------------------------------------------------------------------------
  function setupWatchdog() {
    const warn = $("slider-watchdog-warn");
    const crit = $("slider-watchdog-crit");
    const emerg = $("slider-watchdog-emerg");
    if (warn) warn.addEventListener("input", () => txt("val-watchdog-warn", `${warn.value} °C / ${Number(warn.value) + 2} °C`));
    if (crit) crit.addEventListener("input", () => txt("val-watchdog-crit", `${crit.value} °C / ${Number(crit.value) + 2} °C`));
    if (emerg) emerg.addEventListener("input", () => txt("val-watchdog-emerg", `${emerg.value} °C / ${Number(emerg.value) - 2} °C`));

    const save = $("btn-save-watchdog");
    if (save) {
      save.addEventListener("click", async () => {
        const cpuWarn = warn ? Number(warn.value) : 70;
        const cpuCrit = crit ? Number(crit.value) : 80;
        const cpuEmerg = emerg ? Number(emerg.value) : 90;
        const autoKill = $("switch-watchdog-autokill");
        setClass(save, "is-success", true);
        try {
          await api("/api/watchdog/config", {
            method: "POST",
            body: {
              warn_cpu_c: cpuWarn,
              warn_gpu_c: cpuWarn + 2,
              crit_cpu_c: cpuCrit,
              crit_gpu_c: cpuCrit + 2,
              shutdown_cpu_c: cpuEmerg,
              shutdown_gpu_c: cpuEmerg - 2,
              auto_kill_runaway: autoKill ? autoKill.checked : false,
            },
          });
          showToast("Seuils enregistrés", "success");
          markFresh("night");
        } catch (error) {
          showToast(error.message || "Échec de sauvegarde", "error");
        } finally {
          setTimeout(() => setClass(save, "is-success", false), 450);
        }
      });
    }

    const clear = $("btn-clear-watchdog-log");
    if (clear) {
      clear.addEventListener("click", async () => {
        try {
          await api("/api/watchdog/clear-log", { method: "POST" });
          const log = $("watchdog-events-log");
          if (log) log.innerHTML = '<div class="log-placeholder">Aucun incident thermique détecté.</div>';
          showToast("Log vidé", "success");
        } catch (_) {
          showToast("Impossible de vider le log", "error");
        }
      });
    }
  }

  // ---------------------------------------------------------------------------
  // Night mode
  // ---------------------------------------------------------------------------
  function setupNight() {
    const button = $("btn-toggle-night");
    if (button) {
      button.addEventListener("click", async () => {
        const currentlyActive = Boolean(state.snapshot && state.snapshot.night_mode);
        const next = !currentlyActive;
        applyNightUi(next);
        if (state.snapshot) state.snapshot.night_mode = next;
        try {
          await api("/api/night/toggle", { method: "POST", body: { enabled: next } });
          showToast(next ? "Mode nuit activé" : "Mode nuit désactivé", "success");
          markFresh("night");
        } catch (error) {
          applyNightUi(currentlyActive);
          if (state.snapshot) state.snapshot.night_mode = currentlyActive;
          showToast(error.message || "Échec du mode nuit", "error");
        }
      });
    }

    const save = $("btn-save-night-schedule");
    if (save) {
      save.addEventListener("click", async () => {
        const schedule = $("switch-night-schedule");
        const start = $("input-night-start");
        const end = $("input-night-end");
        const restore = $("select-night-restore");
        setClass(save, "is-success", true);
        try {
          await api("/api/night/schedule", {
            method: "POST",
            body: {
              schedule_enabled: schedule ? schedule.checked : false,
              start_time: start ? start.value : "23:30",
              end_time: end ? end.value : "07:00",
              restore_mode: restore ? restore.value : "STOCK_RESTORE",
            },
          });
          showToast("Horaire enregistré", "success");
          markFresh("night");
        } catch (error) {
          showToast(error.message || "Échec de l'horaire", "error");
        } finally {
          setTimeout(() => setClass(save, "is-success", false), 450);
        }
      });
    }
  }

  // ---------------------------------------------------------------------------
  // Network controls
  // ---------------------------------------------------------------------------
  function setupNetwork() {
    const lanOnly = $("switch-lan-only-mode");
    if (lanOnly) {
      lanOnly.addEventListener("change", async () => {
        const wantLanOnly = lanOnly.checked;
        const mode = wantLanOnly ? "LAN_ONLY" : "LAN_HOTSPOT";
        try {
          const response = await fetch("/api/network/mode", {
            method: "POST",
            headers: { "Content-Type": "application/json" },
            body: JSON.stringify({ mode, force: false }),
            cache: "no-store",
          });
          const data = await response.json().catch(() => ({}));
          if (response.ok) {
            showToast(wantLanOnly ? "Mode LAN uniquement activé" : "Mode LAN + Hotspot activé", "success");
            if (state.snapshot && state.snapshot.endpoints) state.snapshot.endpoints.network_mode = mode;
            return;
          }
          if (data && data.code === "CONNECTED_VIA_HOTSPOT") {
            lanOnly.checked = false;
            const accepted = await confirmAction(
              "Coupure Wi-Fi imminente",
              data.message || "Vous êtes connecté via le Hotspot. Basculez d'abord sur la Bbox."
            );
            if (accepted) {
              await api("/api/network/mode", { method: "POST", body: { mode: "LAN_ONLY", force: true } });
              showToast(`Wi-Fi PC coupé. Ouvrez ${endpointUrl(data.lan_ip)}`, "warning");
            }
            return;
          }
          throw new Error((data && (data.error || data.message)) || "Bascule réseau refusée");
        } catch (error) {
          lanOnly.checked = !wantLanOnly;
          showToast(error.message || "Erreur bascule réseau", "error");
        }
      });
    }

    const category = $("switch-network-category");
    if (category) {
      category.addEventListener("change", async () => {
        const target = category.checked ? "Private" : "Public";
        try {
          await api("/api/network/category", { method: "POST", body: { category: target } });
          setBadge("badge-network-category", target.toUpperCase(), target === "Private" ? "green" : "orange");
          showToast(`Catégorie Ethernet : ${target}`, "success");
        } catch (error) {
          category.checked = !category.checked;
          showToast(error.message || "Erreur catégorie réseau", "error");
        }
      });
    }

    bindPress("btn-rearm-wol", "/api/network/wol", "Wake-on-LAN réarmé");

    const bootProfile = $("select-boot-profile");
    if (bootProfile) {
      bootProfile.addEventListener("change", () => {
        api("/api/system/boot-profile", { method: "POST", body: { profile: bootProfile.value } })
          .then(() => showToast("Profil au démarrage enregistré", "success"))
          .catch(() => showToast("Échec du profil au démarrage", "error"));
      });
    }

    const wakeProfile = $("select-wake-profile");
    if (wakeProfile) {
      wakeProfile.addEventListener("change", () => {
        api("/api/system/wake-profile", { method: "POST", body: { profile: wakeProfile.value } })
          .then(() => showToast("Profil au réveil enregistré", "success"))
          .catch(() => showToast("Échec du profil au réveil", "error"));
      });
    }
    bindToggle("switch-hotspot-autostart", "/api/hotspot/auto-start", "enabled", "Watchdog hotspot mis à jour");

    const generate = $("btn-gen-bbox");
    const ssid = $("input-hotspot-ssid");
    if (generate && ssid) {
      generate.addEventListener("click", () => {
        const hex = Math.floor(Math.random() * 0xffffff).toString(16).toUpperCase().padStart(6, "0");
        ssid.value = `Bbox-${hex}`;
        showToast(`SSID généré : ${ssid.value}`, "success");
      });
    }

    const apply = $("btn-apply-hotspot");
    if (apply) {
      apply.addEventListener("click", async () => {
        const band = $("select-hotspot-band");
        setClass(apply, "is-success", true);
        try {
          await api("/api/hotspot/config", {
            method: "POST",
            body: { ssid: ssid ? ssid.value : "", band: band ? band.value : "5ghz" },
          });
          showToast("Configuration Wi-Fi appliquée", "success");
          markFresh("network", 0);
        } catch (error) {
          showToast(error.message || "Configuration Wi-Fi échouée", "error");
        } finally {
          setTimeout(() => setClass(apply, "is-success", false), 450);
        }
      });
    }

    const restart = $("btn-restart-hotspot");
    if (restart) {
      restart.addEventListener("click", async () => {
        const accepted = await confirmAction("Redémarrer le Hotspot ?", "Coupure de tethering d'environ 3 secondes.");
        if (!accepted) return;
        try {
          await api("/api/hotspot/restart", { method: "POST" });
          showToast("Hotspot redémarré", "success");
        } catch (error) {
          showToast(error.message || "Échec du redémarrage", "error");
        }
      });
    }

    const refreshWifi = $("btn-refresh-wifi");
    if (refreshWifi) {
      refreshWifi.addEventListener("click", async () => {
        refreshWifi.disabled = true;
        try {
          await api("/api/wifi/scan", { method: "POST" });
          const overview = await api("/api/wifi/security");
          renderWifiClients(overview);
          showToast("Table ARP scannée", "success");
        } catch (_) {
          showToast("Scan ARP échoué", "error");
        } finally {
          refreshWifi.disabled = false;
        }
      });
    }

    bindToggle("switch-strict-whitelist", "/api/wifi/strict-mode", "enabled", "Whitelist mise à jour");

    const wifiBody = $("wifi-clients-tbody");
    if (wifiBody) {
      wifiBody.addEventListener("click", async (event) => {
        const button = event.target.closest("[data-wifi-action]");
        if (!button) return;
        const action = button.dataset.wifiAction;
        const mac = button.dataset.mac;
        try {
          if (action === "trust") {
            await api("/api/wifi/trust", { method: "POST", body: { mac, name: button.dataset.name || "" } });
            showToast("Appareil approuvé", "success");
          } else {
            const accepted = await confirmAction(`Bloquer ${mac} ?`, "L'appareil sera expulsé et bloqué par le pare-feu Windows.");
            if (!accepted) return;
            await api("/api/wifi/block", { method: "POST", body: { mac, ip: "" } });
            showToast("Appareil bloqué", "warning");
          }
          renderWifiClients(await api("/api/wifi/security"));
        } catch (error) {
          showToast(error.message || "Action Wi-Fi échouée", "error");
        }
      });
    }

    const qos = $("select-qos-profile");
    if (qos) {
      qos.addEventListener("change", () => {
        api("/api/qos/throttle", { method: "POST", body: { preset: qos.value } })
          .then(() => showToast("QoS appliquée", "success"))
          .catch(() => showToast("Échec QoS", "error"));
      });
    }
    bindToggle("switch-pause-updates", "/api/qos/pause-updates", "enabled", "Windows Update mis à jour");
  }

  // ---------------------------------------------------------------------------
  // Screen stream
  // ---------------------------------------------------------------------------
  function setupScreen() {
    const fps = $("select-screen-fps");
    const quality = $("select-screen-quality");
    const refresh = $("btn-screen-refresh");
    const peek = $("btn-screen-peek");
    const fullscreen = $("btn-screen-fullscreen");
    const exitFullscreen = $("btn-screen-exit-fullscreen");
    const overlay = $("screen-touch-overlay");
    const image = $("screen-img");
    const sendText = $("btn-screen-send-text");
    const textInput = $("input-screen-text");

    if (fps) fps.addEventListener("change", () => { updateScreenLoop(); refreshScreenFrame(); });
    if (quality) quality.addEventListener("change", () => refreshScreenFrame());
    if (refresh) refresh.addEventListener("click", () => refreshScreenFrame(true));
    if (fullscreen) fullscreen.addEventListener("click", () => toggleScreenFullscreen());
    if (exitFullscreen) exitFullscreen.addEventListener("click", () => exitScreenFullscreen());
    document.addEventListener("fullscreenchange", syncScreenFullscreenUi);
    document.addEventListener("webkitfullscreenchange", syncScreenFullscreenUi);
    document.addEventListener("keydown", (event) => {
      if (event.key === "Escape") {
        const wrapper = $("screen-wrapper");
        if (wrapper && wrapper.classList.contains("screen-pseudo-fullscreen")) exitScreenFullscreen();
      }
    });
    if (peek) {
      peek.addEventListener("click", async () => {
        showToast("Réveil de l'écran (3 s)", "warning");
        try {
          await api("/api/screen/peek", { method: "POST", timeout: 15000 });
          setTimeout(() => refreshScreenFrame(true), 350);
        } catch (_) {
          showToast("Peek indisponible", "error");
        }
      });
    }

    if (overlay && image) {
      overlay.addEventListener("pointerdown", (event) => {
        event.preventDefault();
        const rect = imageContentRect(image);
        if (!rect.width || !rect.height) return;
        const x = clamp((event.clientX - rect.left) / rect.width, 0, 1);
        const y = clamp((event.clientY - rect.top) / rect.height, 0, 1);
        const now = Date.now();
        const isDouble = now - state.lastTap < 300;
        state.lastTap = now;
        fireAndForget("/api/screen/click", {
          method: "POST",
          // The API expects percentages (0–100), not a 0–1 fraction.
          body: { x_pct: x * 100, y_pct: y * 100, button: "left", double: isDouble, monitor_idx: currentMonitor() },
        });
      }, { passive: false });
    }

    document.querySelectorAll(".touch-chip[data-key]").forEach((chip) => {
      chip.addEventListener("click", () => {
        fireAndForget("/api/screen/key", { method: "POST", body: { key: chip.dataset.key } });
      });
    });

    if (sendText && textInput) {
      const send = async () => {
        const value = textInput.value.trim();
        if (!value) return;
        try {
          await api("/api/screen/text", { method: "POST", body: { text: value } });
          textInput.value = "";
          showToast("Texte envoyé au PC", "success");
        } catch (_) {
          showToast("Envoi texte échoué", "error");
        }
      };
      sendText.addEventListener("click", send);
      textInput.addEventListener("keydown", (event) => {
        if (event.key === "Enter") send();
      });
    }
  }

  function screenFullscreenElement() {
    return document.fullscreenElement || document.webkitFullscreenElement || null;
  }

  function setPseudoFullscreen(enabled) {
    const wrapper = $("screen-wrapper");
    if (!wrapper) return;
    wrapper.classList.toggle("screen-pseudo-fullscreen", enabled);
    document.body.classList.toggle("screen-fullscreen-active", enabled);
  }

  function syncScreenFullscreenUi() {
    const wrapper = $("screen-wrapper");
    const button = $("btn-screen-fullscreen");
    const active = Boolean(screenFullscreenElement())
      || Boolean(wrapper && wrapper.classList.contains("screen-pseudo-fullscreen"));
    if (button) button.textContent = active ? "Quitter" : "Plein écran";
    document.body.classList.toggle("screen-fullscreen-active", active);
  }

  async function exitScreenFullscreen() {
    if (document.exitFullscreen) {
      try { await document.exitFullscreen(); } catch (_) {}
    } else if (document.webkitExitFullscreen) {
      document.webkitExitFullscreen();
    }
    setPseudoFullscreen(false);
    syncScreenFullscreenUi();
  }

  async function toggleScreenFullscreen() {
    const wrapper = $("screen-wrapper");
    if (!wrapper) return;
    if (screenFullscreenElement() || wrapper.classList.contains("screen-pseudo-fullscreen")) {
      await exitScreenFullscreen();
      return;
    }
    const request = wrapper.requestFullscreen || wrapper.webkitRequestFullscreen;
    if (request) {
      try {
        await request.call(wrapper);
        syncScreenFullscreenUi();
        return;
      } catch (_) {
        // iPhone Safari refuses element fullscreen: fall back to a CSS overlay.
      }
    }
    setPseudoFullscreen(true);
    syncScreenFullscreenUi();
  }

  function imageContentRect(image) {
    const rect = image.getBoundingClientRect();
    const naturalWidth = image.naturalWidth || 16;
    const naturalHeight = image.naturalHeight || 9;
    const scale = Math.min(rect.width / naturalWidth, rect.height / naturalHeight);
    const width = naturalWidth * scale;
    const height = naturalHeight * scale;
    return {
      left: rect.left + (rect.width - width) / 2,
      top: rect.top + (rect.height - height) / 2,
      width,
      height,
    };
  }

  function updateScreenLoop() {
    clearInterval(state.screenTimer);
    state.screenTimer = 0;
    if (!isTab("tab-screen-apps") || !visible()) return;
    const fpsSelect = $("select-screen-fps");
    const rate = fpsSelect ? Number(fpsSelect.value) : 1;
    if (!rate || rate <= 0) return;
    state.screenTimer = setInterval(refreshScreenFrame, Math.round(1000 / rate));
  }

  function refreshScreenFrame(force = false) {
    if (!isTab("tab-screen-apps") || !visible()) return;
    if (state.screenBusy && !force) return;
    const image = $("screen-img");
    if (!image) return;
    const quality = ($("select-screen-quality") || {}).value || "medium";
    const url = `/api/screen/frame?monitor=${currentMonitor()}&quality=${encodeURIComponent(quality)}&t=${Date.now()}`;
    state.screenBusy = true;
    // Load straight into the visible <img>: the old code fetched the JPEG in
    // a hidden Image() and then set src, which captured every frame twice.
    image.onload = () => {
      state.screenBusy = false;
      state.screenErrorShown = false;
    };
    image.onerror = () => {
      state.screenBusy = false;
      if (!state.screenErrorShown) {
        state.screenErrorShown = true;
        showToast("Capture d'écran indisponible", "error");
      }
    };
    image.src = url;
  }

  // ---------------------------------------------------------------------------
  // Apps
  // ---------------------------------------------------------------------------
  async function loadApps() {
    try {
      const data = await api("/api/apps/list");
      renderApps(data && data.apps);
      markFresh("apps");
    } catch (_) {
      const container = $("apps-container");
      if (container) container.innerHTML = '<div class="table-empty">Lanceur indisponible.</div>';
    }
  }

  function renderApps(apps) {
    const container = $("apps-container");
    if (!container) return;
    const list = Array.isArray(apps) ? apps : [];
    if (!list.length) {
      container.innerHTML = '<div class="table-empty">Aucune application configurée.</div>';
      return;
    }
    container.innerHTML = list
      .map(
        (app) => `<div class="app-box">
          <div class="app-box-top">
            <span class="app-title">${esc(app.name || app.id)}</span>
            <span class="app-state-dot ${app.is_running ? "running" : ""}"></span>
          </div>
          <div class="app-meta">${app.is_running ? `${num(app.ram_mb || 0, 0)} MB` : "Arrêtée"}</div>
          <div class="app-btn-row">
            <button type="button" class="mini-touch-btn" data-app-action="launch" data-app-id="${esc(app.id)}">Launch</button>
            <button type="button" class="mini-touch-btn danger" data-app-action="kill" data-app-id="${esc(app.id)}">Kill</button>
          </div>
        </div>`
      )
      .join("");
  }

  function setupApps() {
    const container = $("apps-container");
    if (container) {
      container.addEventListener("click", async (event) => {
        const button = event.target.closest("[data-app-action]");
        if (!button) return;
        const id = button.dataset.appId;
        const action = button.dataset.appAction;
        try {
          await api(`/api/apps/${action}/${encodeURIComponent(id)}`, { method: "POST" });
          showToast(action === "launch" ? "Application lancée" : "Processus terminé", action === "launch" ? "success" : "warning");
          setTimeout(loadApps, 700);
        } catch (error) {
          showToast(error.message || "Action application échouée", "error");
        }
      });
    }

    const add = $("btn-add-custom-app");
    if (add) {
      add.addEventListener("click", async () => {
        const name = ($("input-custom-app-name") || {}).value || "";
        const path = ($("input-custom-app-path") || {}).value || "";
        if (!name.trim() || !path.trim()) {
          showToast("Nom et chemin requis", "warning");
          return;
        }
        try {
          await api("/api/apps/custom", { method: "POST", body: { name, launch_path: path } });
          showToast("Application enregistrée", "success");
          const nameInput = $("input-custom-app-name");
          const pathInput = $("input-custom-app-path");
          if (nameInput) nameInput.value = "";
          if (pathInput) pathInput.value = "";
          markFresh("apps", 0);
          loadApps();
        } catch (error) {
          showToast(error.message || "Ajout impossible", "error");
        }
      });
    }
  }

  // ---------------------------------------------------------------------------
  // Terminal
  // ---------------------------------------------------------------------------
  function setupTerminal() {
    const input = $("input-terminal-cmd");
    const run = $("btn-terminal-exec");
    const output = $("terminal-output");
    const clear = $("btn-terminal-clear");
    const cwd = $("terminal-cwd");

    const append = (text) => {
      if (!output) return;
      output.textContent += text;
      output.scrollTop = output.scrollHeight;
    };

    const execute = async (command) => {
      const value = String(command || "").trim();
      if (!value) return;
      append(`\n\n> ${value}\n[exécution…]`);
      if (input) input.value = "";
      try {
        const data = await api("/api/terminal/exec", { method: "POST", body: { command: value }, timeout: 60000 });
        append(`\n${(data && data.output) || "(aucune sortie)"}`);
        if (cwd && data && data.cwd) cwd.textContent = `${data.cwd}>`;
      } catch (error) {
        append(`\n[erreur] ${error.message}`);
      }
    };

    if (run && input) {
      run.addEventListener("click", () => execute(input.value));
      input.addEventListener("keydown", (event) => {
        if (event.key === "Enter") execute(input.value);
      });
    }
    if (clear && output) clear.addEventListener("click", () => { output.textContent = "Console prête."; });
    document.querySelectorAll(".term-chip").forEach((chip) => {
      chip.addEventListener("click", () => execute(chip.dataset.cmd));
    });
  }

  // ---------------------------------------------------------------------------
  // Dropzone & clipboard
  // ---------------------------------------------------------------------------
  function setupDropzone() {
    const area = $("dropzone-drop-area");
    const fileInput = $("dropzone-file-input");

    if (area && fileInput) {
      area.addEventListener("click", () => fileInput.click());
      area.addEventListener("dragover", (event) => {
        event.preventDefault();
        setClass(area, "drag-active", true);
      });
      area.addEventListener("dragleave", () => setClass(area, "drag-active", false));
      area.addEventListener("drop", (event) => {
        event.preventDefault();
        setClass(area, "drag-active", false);
        if (event.dataTransfer && event.dataTransfer.files.length) queueUploads(event.dataTransfer.files);
      });
      fileInput.addEventListener("change", () => {
        if (fileInput.files && fileInput.files.length) queueUploads(fileInput.files);
        fileInput.value = "";
      });
    }

    bindPress("btn-open-dropzone-folder", "/api/dropzone/open-folder", "Dossier ouvert sur le PC");

    const refresh = $("btn-refresh-files");
    if (refresh) {
      refresh.addEventListener("click", () => {
        markFresh("dropzone", 0);
        loadDropzone();
        showToast("Fichiers actualisés", "success");
      });
    }

    const files = $("dropzone-files-container");
    if (files) {
      files.addEventListener("click", async (event) => {
        const button = event.target.closest("[data-file-action]");
        if (!button) return;
        const filename = button.dataset.file;
        const action = button.dataset.fileAction;
        try {
          if (action === "download") {
            window.location.href = `/api/dropzone/download/${encodeURIComponent(filename)}`;
            return;
          }
          if (action === "open") {
            await api("/api/dropzone/open_file", { method: "POST", body: { filename } });
            showToast(`Ouvert sur le PC : ${filename}`, "success");
            return;
          }
          if (action === "delete") {
            const accepted = await confirmAction(`Supprimer ${filename} ?`, "Le fichier sera définitivement supprimé du PC.");
            if (!accepted) return;
            await api(`/api/dropzone/delete/${encodeURIComponent(filename)}`, { method: "POST" });
            showToast("Fichier supprimé", "success");
            markFresh("dropzone", 0);
            loadDropzone();
          }
        } catch (error) {
          showToast(error.message || "Action fichier échouée", "error");
        }
      });
    }

    const getClipboard = $("btn-get-clipboard");
    if (getClipboard) {
      getClipboard.addEventListener("click", async () => {
        try {
          const data = await api("/api/clipboard");
          const areaNode = $("text-pc-clipboard");
          if (areaNode) areaNode.value = (data && data.text) || "(presse-papiers vide)";
          showToast("Presse-papiers récupéré", "success");
        } catch (_) {
          showToast("Lecture presse-papiers échouée", "error");
        }
      });
    }

    const sendClipboard = $("btn-send-clipboard");
    if (sendClipboard) {
      sendClipboard.addEventListener("click", async () => {
        const areaNode = $("text-send-clipboard");
        const value = areaNode ? areaNode.value : "";
        if (!value.trim()) {
          showToast("Texte requis", "warning");
          return;
        }
        try {
          await api("/api/clipboard", { method: "POST", body: { text: value } });
          showToast("Copié dans Windows", "success");
          if (areaNode) areaNode.value = "";
        } catch (_) {
          showToast("Envoi presse-papiers échoué", "error");
        }
      });
    }
  }

  function applyDiskGuard(guard) {
    if (!guard) return;
    const label = $("storage-guard-text");
    const bar = $("storage-guard-bar");
    if (label && typeof guard.free_gb === "number") {
      label.textContent = `${guard.free_gb.toFixed(1)} GB libres / ${(guard.total_gb || 0).toFixed(1)} GB`;
    }
    if (bar && typeof guard.total_gb === "number" && guard.total_gb > 0) {
      const used = clamp(((guard.total_gb - guard.free_gb) / guard.total_gb) * 100, 0, 100);
      bar.style.width = `${used.toFixed(1)}%`;
      bar.style.background = guard.free_gb < 5 ? "var(--danger)" : "linear-gradient(90deg, var(--green), var(--cyan))";
    }
  }

  function renderDropzoneFiles(files) {
    const container = $("dropzone-files-container");
    if (!container) return;
    const list = Array.isArray(files) ? files : [];
    if (!list.length) {
      container.innerHTML = '<div class="table-empty">Aucun fichier stocké.</div>';
      return;
    }
    container.innerHTML = list
      .map((file) => {
        const name = file.filename || file.name || "";
        return `<div class="file-row">
          <div class="file-left">
            <div class="file-title" title="${esc(name)}">${esc(name)}</div>
            <div class="file-details">${num(file.size_mb || 0, 2)} MB · ${esc(file.modified || file.formatted_time || "")}</div>
          </div>
          <div class="file-btn-stack">
            <button type="button" class="mini-touch-btn" data-file-action="download" data-file="${esc(name)}">DL</button>
            <button type="button" class="mini-touch-btn" data-file-action="open" data-file="${esc(name)}">Open</button>
            <button type="button" class="mini-touch-btn danger" data-file-action="delete" data-file="${esc(name)}">Del</button>
          </div>
        </div>`;
      })
      .join("");
  }

  function queueUploads(fileList) {
    const queue = Array.from(fileList);
    const next = () => {
      const file = queue.shift();
      if (!file) return;
      uploadFile(file, next);
    };
    next();
  }

  function uploadFile(file, done) {
    const container = $("upload-progress-container");
    const nameLabel = $("upload-filename");
    const statsLabel = $("upload-stats");
    const bar = $("upload-progress-bar");
    if (container) container.hidden = false;
    if (nameLabel) nameLabel.textContent = file.name;

    const form = new FormData();
    form.append("file", file);

    const xhr = new XMLHttpRequest();
    const started = Date.now();
    state.uploads += 1;

    xhr.upload.onprogress = (event) => {
      if (!event.lengthComputable) return;
      const pct = Math.round((event.loaded / event.total) * 100);
      const seconds = Math.max(0.1, (Date.now() - started) / 1000);
      const speed = (event.loaded / 1048576 / seconds).toFixed(1);
      if (bar) bar.style.width = `${pct}%`;
      if (statsLabel) statsLabel.textContent = `${pct} % • ${speed} MB/s`;
    };

    const finish = () => {
      state.uploads = Math.max(0, state.uploads - 1);
      if (state.uploads === 0 && container) {
        setTimeout(() => { container.hidden = true; }, 1400);
      }
      done();
    };

    xhr.onload = () => {
      if (xhr.status >= 200 && xhr.status < 300) {
        showToast(`Envoyé : ${file.name}`, "success");
        markFresh("dropzone", 0);
        loadDropzone();
      } else {
        let message = `Échec upload (${xhr.status})`;
        try {
          const parsed = JSON.parse(xhr.responseText);
          if (parsed && parsed.error) message = parsed.error;
        } catch (_) {}
        showToast(message, "error");
      }
      finish();
    };
    xhr.onerror = () => {
      showToast("Upload réseau échoué", "error");
      finish();
    };

    xhr.open("POST", "/api/dropzone/upload");
    xhr.send(form);
  }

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

  async function loadEnergy() {
    try {
      const data = await api(`/api/energy/summary?days=${state.energyDays}`, { timeout: 20000 });
      state.energyData = data;
      renderEnergy(data);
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

  // ---------------------------------------------------------------------------
  // Trackpad & multi-monitor
  // ---------------------------------------------------------------------------
  function currentMonitor() {
    const select = $("select-monitor-target");
    const value = select ? Number(select.value) : 1;
    return Number.isFinite(value) && value > 0 ? value : 1;
  }

  async function loadMonitors() {
    const select = $("select-monitor-target");
    if (!select) return;
    try {
      const data = await api("/api/screen/monitors", { timeout: 10000 });
      const monitors = Array.isArray(data && data.monitors) ? data.monitors : [];
      const previous = select.value;
      select.innerHTML = "";
      monitors.forEach((monitor, index) => {
        if (index === 0) return; // index 0 is the combined virtual desktop
        const option = document.createElement("option");
        option.value = String(index);
        option.textContent = `Écran ${index} · ${monitor.width}×${monitor.height}`;
        select.appendChild(option);
      });
      if (!select.options.length) {
        const option = document.createElement("option");
        option.value = "1";
        option.textContent = "Écran 1";
        select.appendChild(option);
      }
      if (previous && select.querySelector(`option[value="${previous}"]`)) select.value = previous;
      markFresh("monitors");
    } catch (_) {}
  }

  function setupTrackpad() {
    const surface = $("trackpad-surface");
    const sensSlider = $("slider-trackpad-sens");

    if (sensSlider) {
      sensSlider.addEventListener("input", () => {
        state.trackpadSens = Number(sensSlider.value) || 1;
        txt("val-trackpad-sens", `${state.trackpadSens.toFixed(1)}×`);
      });
    }

    if (surface) {
      const pointers = new Map();
      let lastFlush = 0;
      let tapStart = 0;
      let tapMoved = 0;

      const flush = (force = false) => {
        const now = Date.now();
        if (!force && now - lastFlush < 55) return;
        lastFlush = now;
        const dx = state.trackpadMove.dx;
        const dy = state.trackpadMove.dy;
        if (Math.abs(dx) >= 1 || Math.abs(dy) >= 1) {
          state.trackpadMove = { dx: 0, dy: 0 };
          fireAndForget("/api/screen/move", {
            method: "POST",
            body: { dx: Math.round(dx), dy: Math.round(dy) },
            timeout: 8000,
          });
        }
        if (Math.abs(state.trackpadScroll) >= 0.4) {
          const amount = clamp(state.trackpadScroll, -12, 12);
          state.trackpadScroll = 0;
          fireAndForget("/api/screen/scroll", { method: "POST", body: { amount }, timeout: 8000 });
        }
      };

      surface.addEventListener("pointerdown", (event) => {
        if (event.pointerType === "mouse" && event.button === 2) return;
        try {
          surface.setPointerCapture(event.pointerId);
        } catch (_) {}
        pointers.set(event.pointerId, { x: event.clientX, y: event.clientY });
        if (pointers.size === 1) {
          tapStart = Date.now();
          tapMoved = 0;
        }
        setClass(surface, "dragging", true);
      });

      surface.addEventListener("pointermove", (event) => {
        const previous = pointers.get(event.pointerId);
        if (!previous) return;
        const dx = event.clientX - previous.x;
        const dy = event.clientY - previous.y;
        previous.x = event.clientX;
        previous.y = event.clientY;
        tapMoved += Math.abs(dx) + Math.abs(dy);

        if (pointers.size >= 2) {
          state.trackpadScroll += dy * 0.012;
        } else {
          state.trackpadMove.dx += dx * state.trackpadSens * 1.7;
          state.trackpadMove.dy += dy * state.trackpadSens * 1.7;
        }
        flush();
      });

      const end = (event) => {
        if (!pointers.has(event.pointerId)) return;
        pointers.delete(event.pointerId);
        if (pointers.size) return;
        setClass(surface, "dragging", false);
        flush(true);
        if (tapMoved < 8 && Date.now() - tapStart < 300) {
          fireAndForget("/api/screen/button", { method: "POST", body: { button: "left", action: "click" } });
        }
      };
      surface.addEventListener("pointerup", end);
      surface.addEventListener("pointercancel", end);
      surface.addEventListener("contextmenu", (event) => event.preventDefault());
    }

    const left = $("btn-trackpad-left");
    if (left) left.addEventListener("click", () => fireAndForget("/api/screen/button", { method: "POST", body: { button: "left", action: "click" } }));
    const right = $("btn-trackpad-right");
    if (right) right.addEventListener("click", () => fireAndForget("/api/screen/button", { method: "POST", body: { button: "right", action: "click" } }));
    const enter = $("btn-trackpad-enter");
    if (enter) enter.addEventListener("click", () => fireAndForget("/api/screen/key", { method: "POST", body: { key: "enter" } }));

    document.querySelectorAll(".display-chip").forEach((chip) => {
      chip.addEventListener("click", async () => {
        try {
          await api("/api/screen/display", { method: "POST", body: { mode: chip.dataset.mode }, timeout: 12000 });
          document.querySelectorAll(".display-chip").forEach((node) => {
            setClass(node, "active", node === chip);
          });
          showToast(`Affichage : ${chip.textContent.trim()}`, "success");
          setTimeout(() => refreshScreenFrame(true), 900);
        } catch (error) {
          showToast(error.message || "Changement d'affichage impossible", "error");
        }
      });
    });

    const select = $("select-monitor-target");
    if (select) {
      select.addEventListener("change", () => {
        refreshScreenFrame(true);
        loadMonitors();
      });
    }
  }

  // ---------------------------------------------------------------------------
  // Alerts (Telegram / Discord / ntfy / Web Push)
  // ---------------------------------------------------------------------------
  function applyAlerts(config) {
    if (!config) return;
    syncSwitch("switch-alerts", config.enabled);
    const events = config.events || {};
    syncSwitch("alert-ev-thermal", events.thermal);
    syncSwitch("alert-ev-intruder", events.intruder);
    syncSwitch("alert-ev-hotspot", events.hotspot);
    syncSwitch("alert-ev-client", events.client_join);
    syncSwitch("alert-ev-boot", events.boot);

    const fields = {
      "input-tg-token": config.telegram_token,
      "input-tg-chat": config.telegram_chat,
      "input-discord-hook": config.discord_webhook,
      "input-ntfy-topic": config.ntfy_topic,
      "input-ntfy-server": config.ntfy_server,
    };
    for (const [id, value] of Object.entries(fields)) {
      const input = $(id);
      if (input && document.activeElement !== input && value !== undefined) input.value = value;
    }
    const push = config.push || {};
    txt("chip-push-state", `Push : ${push.subscriptions || 0} appareil(s)`);
    setBadge("alerts-badge", config.enabled ? "ON" : "OFF", config.enabled ? "green" : "");
  }

  async function loadAlerts() {
    try {
      const config = await api("/api/alerts/config", { timeout: 10000 });
      applyAlerts(config);
      markFresh("alerts");
    } catch (_) {}
  }

  async function saveAlerts() {
    const button = $("btn-save-alerts");
    if (button) button.disabled = true;
    const body = {
      enabled: Boolean($("switch-alerts") && $("switch-alerts").checked),
      telegram_token: ($("input-tg-token") || {}).value || "",
      telegram_chat: ($("input-tg-chat") || {}).value || "",
      discord_webhook: ($("input-discord-hook") || {}).value || "",
      ntfy_topic: ($("input-ntfy-topic") || {}).value || "",
      ntfy_server: ($("input-ntfy-server") || {}).value || "",
      events: {
        thermal: Boolean($("alert-ev-thermal") && $("alert-ev-thermal").checked),
        intruder: Boolean($("alert-ev-intruder") && $("alert-ev-intruder").checked),
        hotspot: Boolean($("alert-ev-hotspot") && $("alert-ev-hotspot").checked),
        client_join: Boolean($("alert-ev-client") && $("alert-ev-client").checked),
        boot: Boolean($("alert-ev-boot") && $("alert-ev-boot").checked),
      },
    };
    try {
      const config = await api("/api/alerts/config", { method: "POST", body, timeout: 12000 });
      applyAlerts({ ...config, push: config.push || { subscriptions: 0 } });
      showToast("Alertes enregistrées", "success");
    } catch (error) {
      showToast(error.message || "Enregistrement impossible", "error");
    } finally {
      if (button) button.disabled = false;
    }
  }

  function setupAlerts() {
    const save = $("btn-save-alerts");
    if (save) save.addEventListener("click", saveAlerts);
    const test = $("btn-test-alerts");
    if (test) {
      test.addEventListener("click", async () => {
        test.disabled = true;
        try {
          const result = await api("/api/alerts/test", { method: "POST", timeout: 20000 });
          if (result && result.status === "ok") showToast("Alerte de test envoyée", "success");
          else showToast("Aucun canal configuré", "warning");
        } catch (error) {
          showToast(error.message || "Test impossible", "error");
        } finally {
          test.disabled = false;
        }
      });
    }
    const toggle = $("switch-alerts");
    if (toggle) {
      toggle.addEventListener("change", () => {
        setBadge("alerts-badge", toggle.checked ? "ON" : "OFF", toggle.checked ? "green" : "");
      });
    }
  }

  // ---------------------------------------------------------------------------
  // PWA / HTTPS / Web Push
  // ---------------------------------------------------------------------------
  function urlBase64ToUint8Array(base64String) {
    const padding = "=".repeat((4 - (base64String.length % 4)) % 4);
    const base64 = (base64String + padding).replace(/-/g, "+").replace(/_/g, "/");
    const raw = atob(base64);
    const output = new Uint8Array(raw.length);
    for (let i = 0; i < raw.length; i++) output[i] = raw.charCodeAt(i);
    return output;
  }

  async function loadPwaStatus() {
    const secure = location.protocol === "https:";
    const badge = $("pwa-badge");
    if (badge) {
      const label = secure ? "HTTPS" : "HTTP";
      setBadge("pwa-badge", label, secure ? "green" : "orange");
    }

    try {
      const status = await api("/api/https/status", { timeout: 10000 });
      const text = $("https-status-text");
      if (text) {
        if (status.enabled) {
          const expires = status.expires ? new Date(status.expires).toLocaleDateString("fr-FR") : "—";
          text.textContent = `Certificat prêt (expire le ${expires}) · ${status.https_port || status.port || 8443}` +
            (status.needs_regeneration ? " · régénération recommandée" : "");
        } else {
          text.textContent = "Aucun certificat. Génère-le puis installe kixou-ca.crt sur l'iPhone.";
        }
      }
      const download = $("btn-download-ca");
      if (download) download.hidden = !status.enabled;
    } catch (_) {}

    if ("serviceWorker" in navigator) {
      try {
        const registration = await navigator.serviceWorker.getRegistration();
        txt("chip-sw-state", registration ? "SW : actif" : "SW : inactif");
      } catch (_) {
        txt("chip-sw-state", "SW : indisponible");
      }
    } else {
      txt("chip-sw-state", "SW : non supporté");
    }
  }

  async function enablePush() {
    if (!window.isSecureContext) {
      showToast("Push impossible en HTTP : utilise l'URL HTTPS", "warning");
      return;
    }
    if (!("serviceWorker" in navigator) || !("PushManager" in window)) {
      showToast("Notifications push non supportées", "warning");
      return;
    }
    try {
      const permission = await Notification.requestPermission();
      if (permission !== "granted") {
        showToast("Notifications refusées", "warning");
        return;
      }
      const status = await api("/api/alerts/push/status", { timeout: 10000 });
      if (!status || !status.public_key) {
        showToast("Clé VAPID indisponible", "error");
        return;
      }
      const registration = await navigator.serviceWorker.ready;
      let subscription = await registration.pushManager.getSubscription();
      if (!subscription) {
        subscription = await registration.pushManager.subscribe({
          userVisibleOnly: true,
          applicationServerKey: urlBase64ToUint8Array(status.public_key),
        });
      }
      const result = await api("/api/alerts/push/subscribe", {
        method: "POST",
        body: { subscription: subscription.toJSON() },
        timeout: 12000,
      });
      txt("chip-push-state", `Push : ${(result && result.subscriptions) || 1} appareil(s)`);
      showToast("Notifications push activées", "success");
    } catch (error) {
      showToast(error.message || "Activation push impossible", "error");
    }
  }

  function setupPwa() {
    if ("serviceWorker" in navigator && window.isSecureContext) {
      navigator.serviceWorker.register("/sw.js", { scope: "/" }).catch(() => {});
    }

    const generate = $("btn-generate-https");
    if (generate) {
      generate.addEventListener("click", async () => {
        generate.disabled = true;
        try {
          await api("/api/https/generate", { method: "POST", timeout: 30000 });
          showToast("Certificat généré", "success");
          loadPwaStatus();
        } catch (error) {
          showToast(error.message || "Génération impossible", "error");
        } finally {
          generate.disabled = false;
        }
      });
    }

    const pushButton = $("btn-enable-push");
    if (pushButton) pushButton.addEventListener("click", enablePush);

    const installButton = $("btn-install-pwa");
    if (installButton) {
      installButton.addEventListener("click", async () => {
        if (!state.installPrompt) return;
        state.installPrompt.prompt();
        try {
          await state.installPrompt.userChoice;
        } catch (_) {}
        state.installPrompt = null;
        installButton.hidden = true;
      });
    }
    window.addEventListener("beforeinstallprompt", (event) => {
      event.preventDefault();
      state.installPrompt = event;
      if (installButton) installButton.hidden = false;
    });
  }

  // ---------------------------------------------------------------------------
  // Lifecycle
  // ---------------------------------------------------------------------------
  function onVisibilityChange() {
    sendVisibilityHint();
    if (visible()) {
      pollOnce();
      if (!state.ws || state.ws.readyState !== WebSocket.OPEN) connect();
      if (isTab("tab-telemetry")) {
        resizeCharts(true);
        state.chartDirty = true;
        scheduleCharts();
      } else if (isTab("tab-energy")) {
        resizeCharts(true);
        scheduleCharts();
      }
      const loader = TAB_LOADERS[state.activeTab];
      if (loader) loader();
      updateScreenLoop();
      updateProcessLoop();
      probeRoamingEndpoints();
    } else {
      clearInterval(state.screenTimer);
      state.screenTimer = 0;
      clearInterval(state.processTimer);
      state.processTimer = 0;
      persist(true);
    }
  }

  function setupLifecycle() {
    document.addEventListener("visibilitychange", onVisibilityChange);
    window.addEventListener("pageshow", (event) => {
      if (event.persisted) onVisibilityChange();
    });
    window.addEventListener("focus", () => {
      if (!state.wsReady) connect();
    });
    window.addEventListener("pagehide", () => persist(true));
    window.addEventListener("online", () => connect());
    window.addEventListener("offline", () => setConnection("offline"));
    startHeartbeat();
  }

  // ---------------------------------------------------------------------------
  // Touch ripple
  // ---------------------------------------------------------------------------
  function setupRipple() {
    document.addEventListener("pointerdown", (event) => {
      const target = event.target.closest("button, .touch-chip, .tab-item, .profile-btn");
      if (!target) return;
      const rect = target.getBoundingClientRect();
      const size = Math.max(rect.width, rect.height);
      const ripple = document.createElement("span");
      ripple.className = "touch-ripple";
      ripple.style.width = ripple.style.height = `${size}px`;
      ripple.style.left = `${event.clientX - rect.left - size / 2}px`;
      ripple.style.top = `${event.clientY - rect.top - size / 2}px`;
      target.appendChild(ripple);
      setTimeout(() => ripple.remove(), 440);
      try {
        if (navigator.vibrate) navigator.vibrate(8);
      } catch (_) {}
    }, { passive: true });
  }

  // ---------------------------------------------------------------------------
  // Pairing / access token
  // ---------------------------------------------------------------------------
  function showLock(message) {
    state.authLocked = true;
    clearTimeout(state.reconnectTimer);
    stopFallback();
    if (state.ws) {
      try {
        state.ws.close();
      } catch (_) {}
      state.ws = null;
    }
    state.wsReady = false;
    setConnection("offline");
    bootDone();
    const lock = $("lock-screen");
    if (lock) lock.hidden = false;
    const error = $("lock-error");
    if (error) error.textContent = message || "";
    const input = $("lock-token");
    if (input && !input.value && state.authToken) input.value = state.authToken;
    if (input) setTimeout(() => input.focus(), 120);
  }

  function hideLock() {
    state.authLocked = false;
    const lock = $("lock-screen");
    if (lock) lock.hidden = true;
    const error = $("lock-error");
    if (error) error.textContent = "";
  }

  async function checkAuth() {
    try {
      const response = await fetch("/api/auth/status", {
        cache: "no-store",
        credentials: "same-origin",
        headers: authHeaders(),
      });
      if (!response.ok) return true; // backend without auth: keep working
      const data = await response.json();
      return Boolean(data && data.paired);
    } catch (_) {
      return true; // offline: the offline banner handles it
    }
  }

  async function submitToken(event) {
    event.preventDefault();
    const input = $("lock-token");
    const error = $("lock-error");
    const button = $("lock-submit");
    const token = input ? input.value.trim() : "";
    if (!token) {
      if (error) error.textContent = "Saisis le jeton affiché sur le PC.";
      return;
    }
    if (button) {
      button.disabled = true;
      button.textContent = "Vérification…";
    }
    if (error) error.textContent = "";
    try {
      const response = await fetch("/api/auth/login", {
        method: "POST",
        cache: "no-store",
        credentials: "same-origin",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ token }),
      });
      if (!response.ok) {
        let message = "Jeton invalide.";
        try {
          const data = await response.json();
          if (data && data.error) message = data.error;
        } catch (_) {}
        if (error) error.textContent = message;
        return;
      }
      state.authToken = token;
      saveToken(token);
      hideLock();
      state.wsRetry = 0;
      loadWatchdog();
      connect();
      pollOnce();
    } catch (_) {
      if (error) error.textContent = "PC injoignable. Vérifie le Wi-Fi puis réessaie.";
    } finally {
      if (button) {
        button.disabled = false;
        button.textContent = "Déverrouiller";
      }
    }
  }

  function setupAuth() {
    const form = $("lock-form");
    if (form) form.addEventListener("submit", submitToken);
  }

  // ---------------------------------------------------------------------------
  // Boot
  // ---------------------------------------------------------------------------
  function cacheThreadCells() {
    for (let i = 0; i < 24; i++) {
      const tile = $(`thread-cell-${i}`);
      if (!tile) continue;
      threadCells[i] = {
        tile,
        usage: tile.querySelector(".thread-usage"),
        state: tile.querySelector(".thread-state"),
      };
    }
  }

  function init() {
    cacheThreadCells();
    setupCharts();
    setupRipple();
    setupTabs();
    setupModal();
    setupProfiles();
    setupDisplayControls();
    setupPeripherals();
    setupMedia();
    setupWatchdog();
    setupNight();
    setupNetwork();
    setupScreen();
    setupApps();
    setupTerminal();
    setupDropzone();
    setupProcesses();
    setupPower();
    setupDiagnostics();
    setupBackup();
    setupRoutePill();
    setupLimits();
    setupAutomation();
    setupEnergy();
    setupTrackpad();
    setupAlerts();
    setupPwa();
    setupLifecycle();

    // Pairing: a ?token=... link is stored once, then stripped from the URL.
    try {
      const params = new URLSearchParams(location.search);
      const urlToken = params.get("token");
      if (urlToken) {
        state.authToken = urlToken;
        saveToken(urlToken);
        params.delete("token");
        const query = params.toString();
        history.replaceState({}, "", location.pathname + (query ? `?${query}` : "") + location.hash);
      } else {
        state.authToken = loadToken();
      }
    } catch (_) {
      state.authToken = loadToken();
    }
    setupAuth();

    const restored = restore();
    if (restored) {
      renderSnapshot();
      if (isTab("tab-telemetry")) {
        resizeCharts(true);
        state.chartDirty = true;
        scheduleCharts();
      }
      setConnection("poll");
    }

    let savedTab = "tab-telemetry";
    try {
      savedTab = localStorage.getItem(TAB_KEY) || savedTab;
    } catch (_) {}
    if (savedTab !== "tab-telemetry" && $(savedTab)) activateTab(savedTab);

    checkAuth().then((paired) => {
      if (!paired) {
        showLock();
        return;
      }
      loadWatchdog();
      connect();
    });

    // First paint guarantee: if the socket is slow, hide the boot bar anyway.
    setTimeout(bootDone, 2600);
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", init, { once: true });
  } else {
    init();
  }
  const btnEmergencyShutdown = document.getElementById("btn-emergency-shutdown");
  if (btnEmergencyShutdown) {
    btnEmergencyShutdown.addEventListener("click", async () => {
      if (!confirm("ARRÊT D'URGENCE : Éteindre le PC instantanément ?")) return;
      try {
        await api("/api/system/emergency-shutdown", { method: "POST" });
      } catch (e) {}
    });
  }
})();
