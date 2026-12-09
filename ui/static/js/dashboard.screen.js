/**
 * Kixou Control Center — Dashboard engine v3 (part 6/10)
 * Screen stream, apps and terminal.
 *
 * Loaded as a classic script in order with the other dashboard.*.js files.
 * Top-level declarations are shared across those scripts.
 */
"use strict";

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

