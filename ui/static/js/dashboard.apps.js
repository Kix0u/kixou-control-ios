/**
 * Kixou Control Center — Dashboard engine v3 (part 8b/10)
 * Application manager: per-process CPU, RAM, GPU and VRAM.
 *
 * Loaded as a classic script in order with the other dashboard.*.js files.
 * Top-level declarations are shared across those scripts.
 */
"use strict";

  // ---------------------------------------------------------------------------
  // Application manager
  // ---------------------------------------------------------------------------
  function setupAppsManager() {
    const search = $("input-app-search");
    if (search) {
      search.addEventListener("input", () => {
        state.appsQuery = search.value.trim().toLowerCase();
        renderAppsTable();
      });
    }

    const sort = $("select-app-sort");
    if (sort) {
      sort.addEventListener("change", () => {
        state.appsSort = sort.value;
        renderAppsTable();
      });
    }

    const only = $("switch-apps-only");
    if (only) {
      only.addEventListener("change", () => {
        state.appsOnly = only.checked;
        markFresh("apps", 0);
        loadAppsManager(true);
      });
    }

    const refresh = $("btn-apps-refresh");
    if (refresh) refresh.addEventListener("click", () => loadAppsManager(true));

    bindPress("btn-apps-shed", "/api/processes/shed-bloat", "Bloatware réduit", {});
    bindPress("btn-apps-restore", "/api/processes/restore-bloat", "Services restaurés", {});

    const body = $("apps-tbody");
    if (body) {
      body.addEventListener("click", async (event) => {
        const button = event.target.closest("[data-pid]");
        if (!button) return;
        const pid = Number(button.dataset.pid);
        const name = button.dataset.name || `PID ${pid}`;
        const accepted = await confirmAction(
          `Terminer ${name} ?`,
          "Cette action peut faire perdre des données non sauvegardées."
        );
        if (!accepted) return;
        try {
          await api("/api/processes/kill", { method: "POST", body: { pid } });
          showToast(`${name} terminé`, "warning");
          markFresh("apps", 0);
          await loadAppsManager(true);
        } catch (error) {
          showToast(error.message || "Impossible de terminer", "error");
        }
      });
    }
  }

  function updateAppsLoop() {
    clearInterval(state.appsTimer);
    state.appsTimer = 0;
    if (!isTab("tab-apps") || !visible()) return;
    state.appsTimer = setInterval(() => loadAppsManager(true), 4000);
  }

  async function loadAppsManager(force = false) {
    if (!visible() || !isTab("tab-apps")) return;
    if (!force && isFresh("apps", 2500)) {
      renderAppsTable();
      return;
    }
    const suffix = state.appsOnly ? "&apps_only=1" : "";
    try {
      const data = await api(`/api/processes?limit=250${suffix}`, { timeout: 12000 });
      state.appsData = data;
      markFresh("apps");
      renderAppsSummary(data && data.summary);
      renderAppsTable();
    } catch (_) {
      if (!state.appsData) {
        const tbody = $("apps-tbody");
        if (tbody) tbody.innerHTML = '<tr><td colspan="7" class="table-empty">Mesures indisponibles.</td></tr>';
      }
    }
  }

  function renderAppsSummary(summary) {
    if (!summary) return;
    const cpu = summary.cpu || {};
    const memory = summary.memory || {};
    const gpu = summary.gpu || {};
    txt("apps-cpu", `${num(Number(cpu.percent) || 0, 0)} %`);
    txt("apps-cpu-detail", `${cpu.physical_cores || "--"}C / ${cpu.threads || "--"}T · ${cpu.frequency_mhz || "--"} MHz`);
    txt("apps-ram", `${num(Number(memory.percent) || 0, 0)} %`);
    txt("apps-ram-detail", `${num((Number(memory.used_mb) || 0) / 1024, 1)} / ${num((Number(memory.total_mb) || 0) / 1024, 1)} Go`);
    txt("apps-gpu", `${num(Number(gpu.utilization_pct) || 0, 0)} %`);
    txt("apps-gpu-detail", gpu.model || "Carte graphique");
    txt("apps-vram", `${num(Number(gpu.vram_percent) || 0, 0)} %`);
    txt(
      "apps-vram-detail",
      `${num((Number(gpu.vram_used_mb) || 0) / 1024, 1)} / ${num((Number(gpu.vram_total_mb) || 0) / 1024, 1)} Go`
    );
  }

  function appWh(proc) {
    // Per-app watt-hours come from dashboard.insights.js (keyed by app name).
    const map = state.appEnergy;
    if (!map) return 0;
    const entry = map[String(proc.name || "").toLowerCase()];
    return entry ? Number(entry.wh) || 0 : 0;
  }

  function appLoad(proc) {
    const cpu = Number(proc.cpu_percent) || 0;
    const gpu = Number(proc.gpu_percent) || 0;
    switch (state.appsSort) {
      case "cpu": return cpu;
      case "memory": return Number(proc.memory_mb) || 0;
      case "gpu": return gpu;
      case "vram": return Number(proc.vram_mb) || 0;
      case "wh": return appWh(proc);
      case "name": return 0;
      default: return cpu + gpu * 2;
    }
  }

  function formatMb(value) {
    const mb = Number(value) || 0;
    if (mb >= 1024) return `${(mb / 1024).toFixed(1)} Go`;
    return `${Math.round(mb)} Mo`;
  }

  function renderAppsTable() {
    const tbody = $("apps-tbody");
    if (!tbody) return;
    const data = state.appsData;
    if (!data) return;

    let processes = Array.isArray(data.processes) ? data.processes.slice() : [];
    if (state.appsOnly) processes = processes.filter((proc) => proc.has_window);
    if (state.appsQuery) {
      processes = processes.filter((proc) =>
        `${proc.name || ""} ${proc.pid || ""}`.toLowerCase().includes(state.appsQuery)
      );
    }

    processes.sort((left, right) => {
      if (state.appsSort === "name") {
        return String(left.name || "").localeCompare(String(right.name || ""));
      }
      return appLoad(right) - appLoad(left);
    });

    const total = processes.length;
    const visibleRows = processes.slice(0, 150);
    setBadge("apps-count-badge", `${total} app${total === 1 ? "" : "s"}`, total ? "green" : "");

    if (!visibleRows.length) {
      tbody.innerHTML = '<tr><td colspan="7" class="table-empty">Aucune application pour ce filtre.</td></tr>';
      return;
    }

    tbody.innerHTML = visibleRows
      .map((proc) => {
        const windowTag = proc.has_window ? ' · <span class="app-window">fenêtre</span>' : "";
        const vram = Number(proc.vram_mb) > 0 ? formatMb(proc.vram_mb) : "—";
        const gpu = Number(proc.gpu_percent) > 0 ? `${num(proc.gpu_percent, 1)}%` : "—";
        const wh = appWh(proc);
        const whText = wh > 0 ? (wh < 0.01 ? "<0.01" : num(wh, 2)) : "—";
        return `<tr>
          <td>
            <div class="app-name" title="${esc(proc.name)}">${esc(proc.name)}</div>
            <div class="app-sub">PID ${proc.pid} · ${proc.threads || 0} thr${windowTag}</div>
          </td>
          <td class="font-mono text-orange">${num(proc.cpu_percent, 1)}%</td>
          <td class="font-mono">${formatMb(proc.memory_mb)}</td>
          <td class="font-mono">${gpu}</td>
          <td class="font-mono">${vram}</td>
          <td class="font-mono text-green">${whText}</td>
          <td><button type="button" class="mini-touch-btn danger" data-pid="${proc.pid}" data-name="${esc(proc.name)}">Fin</button></td>
        </tr>`;
      })
      .join("");
  }
