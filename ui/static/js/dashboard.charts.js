/**
 * Kixou Control Center — Dashboard engine v3 (part 2/10)
 * Canvas charts.
 *
 * Loaded as a classic script in order with the other dashboard.*.js files.
 * Top-level declarations are shared across those scripts.
 */
"use strict";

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

