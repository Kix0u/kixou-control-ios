/**
 * Kixou Control Center — Dashboard engine v3 (part 9/10)
 * Trackpad, alerts and PWA.
 *
 * Loaded as a classic script in order with the other dashboard.*.js files.
 * Top-level declarations are shared across those scripts.
 */
"use strict";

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

