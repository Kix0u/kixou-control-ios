/**
 * Kixou Control Center — Dashboard engine v3 (part 10/10)
 * Lifecycle, ripple, pairing and boot.
 *
 * Loaded as a classic script in order with the other dashboard.*.js files.
 * Top-level declarations are shared across those scripts.
 */
"use strict";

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
      updateAppsLoop();
      probeRoamingEndpoints();
    } else {
      clearInterval(state.screenTimer);
      state.screenTimer = 0;
      clearInterval(state.appsTimer);
      state.appsTimer = 0;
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
    setupLean();
    setupTweaks();
    setupDropzone();
    setupAppsManager();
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
