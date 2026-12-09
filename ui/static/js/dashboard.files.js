/**
 * Kixou Control Center — Dashboard engine v3 (part 7/10)
 * Dropzone and clipboard.
 *
 * Loaded as a classic script in order with the other dashboard.*.js files.
 * Top-level declarations are shared across those scripts.
 */
"use strict";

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

