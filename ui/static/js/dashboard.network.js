/**
 * Kixou Control Center — Dashboard engine v3 (part 5/10)
 * Network controls.
 *
 * Loaded as a classic script in order with the other dashboard.*.js files.
 * Top-level declarations are shared across those scripts.
 */
"use strict";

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

