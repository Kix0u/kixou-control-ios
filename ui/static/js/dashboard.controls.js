/**
 * Kixou Control Center — Dashboard engine v3 (part 4/10)
 * Profiles, optimistic controls, watchdog, night mode.
 *
 * Loaded as a classic script in order with the other dashboard.*.js files.
 * Top-level declarations are shared across those scripts.
 */
"use strict";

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

    const cancelShutdown = $("btn-cancel-shutdown");
    if (cancelShutdown) {
      cancelShutdown.addEventListener("click", async () => {
        try {
          await api("/api/watchdog/cancel-shutdown", { method: "POST" });
          showToast("Arrêt d'urgence annulé", "success");
          markFresh("watchdog", 0);
        } catch (error) {
          showToast(error.message || "Annulation impossible", "error");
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
        const skipActive = $("switch-night-skip-active");
        const days = Array.from(document.querySelectorAll(".night-day:checked")).map((box) => Number(box.value));
        if (!days.length) {
          showToast("Choisis au moins un jour", "warning");
          return;
        }
        setClass(save, "is-success", true);
        try {
          await api("/api/night/schedule", {
            method: "POST",
            body: {
              schedule_enabled: schedule ? schedule.checked : false,
              start_time: start ? start.value : "23:30",
              end_time: end ? end.value : "07:00",
              restore_mode: restore ? restore.value : "STOCK_RESTORE",
              days,
              skip_when_active: skipActive ? skipActive.checked : false,
              active_grace_minutes: 10,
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

