"use strict";

const fields = [
  ["title", "Title", "text", true],
  ["product", "Product", "text", false],
  ["discount", "Discount", "text", false],
  ["confidence", "Confidence (0–1)", "number", false],
  ["latitude", "Latitude", "number", false],
  ["longitude", "Longitude", "number", false],
  ["valid_from", "Valid from", "date", false],
  ["valid_to", "Valid to", "date", false],
  ["description", "Description", "textarea", true],
  ["terms", "Terms", "textarea", true],
];

const state = { queue: [], currentId: null, dirty: false, sourceObjectUrl: null };
const byId = (id) => document.getElementById(id);

class AdminError extends Error {
  constructor(code, message) {
    super(message);
    this.name = "AdminError";
    this.code = code;
  }
}

async function request(path, options = {}) {
  let response;
  try {
    response = await fetch(path, {
      ...options,
      headers: {
        ...(options.body ? { "Content-Type": "application/json" } : {}),
        ...options.headers,
      },
    });
  } catch {
    throw new AdminError(
      "ADMIN-NET-001",
      "Cannot reach the review server. Check that it is running at this address."
    );
  }
  const contentType = response.headers.get("content-type") || "";
  let payload = null;
  if (contentType.includes("application/json")) {
    try {
      payload = await response.json();
    } catch {
      throw new AdminError("ADMIN-API-001", "The server returned invalid JSON.");
    }
  }
  if (!response.ok) {
    throw new AdminError(
      payload?.code || "ADMIN-UNKNOWN",
      payload?.error || `Request failed (${response.status})`
    );
  }
  return payload;
}

function showToast(message, code = null) {
  const toast = byId("toast");
  toast.replaceChildren();
  const text = document.createElement("span");
  text.textContent = code ? `[${code}] ${message} · Fix guide: ` : message;
  toast.append(text);
  if (code) {
    const guide = document.createElement("a");
    guide.href = "/ERROR_FIXES.md";
    guide.target = "_blank";
    guide.rel = "noopener noreferrer";
    guide.textContent = "ERROR_FIXES.md";
    guide.style.color = "#d6f1e7";
    guide.style.textDecoration = "underline";
    toast.append(guide);
  }
  toast.hidden = false;
  window.clearTimeout(showToast.timeout);
  showToast.timeout = window.setTimeout(() => { toast.hidden = true; }, 3500);
}

function showError(error) {
  showToast(
    error instanceof Error ? error.message : String(error),
    error instanceof AdminError ? error.code : "ADMIN-UNKNOWN"
  );
}

function candidateTitle(item) {
  return String(item.candidate?.title || "Untitled promotion").trim() || "Untitled promotion";
}

function renderQueue() {
  const list = byId("queue-list");
  list.replaceChildren();
  byId("queue-count").textContent = String(state.queue.length);
  byId("queue-empty").hidden = state.queue.length > 0;
  byId("queue-empty").textContent = state.queue.length ? "" : "No promotions waiting for review.";
  for (const item of state.queue) {
    const entry = document.createElement("li");
    const button = document.createElement("button");
    button.type = "button";
    button.className = `queue-item${item.id === state.currentId ? " selected" : ""}`;
    button.setAttribute("aria-current", item.id === state.currentId ? "true" : "false");
    const title = document.createElement("span");
    title.className = "queue-title";
    title.textContent = candidateTitle(item);
    const subtitle = document.createElement("span");
    subtitle.className = "queue-subtitle";
    subtitle.textContent = `${item.confidence == null ? "No score" : `${Math.round(item.confidence * 100)}% confidence`} · ${new Date(item.created_at).toLocaleDateString()}`;
    button.append(title, subtitle);
    if ((item.validation_errors || []).length) {
      const warning = document.createElement("span");
      warning.className = "queue-warning";
      warning.textContent = `${item.validation_errors.length} item${item.validation_errors.length === 1 ? "" : "s"} to check`;
      button.append(warning);
    }
    button.addEventListener("click", () => loadReview(item.id));
    entry.append(button);
    list.append(entry);
  }
}

function makeField([name, label, type, wide], value) {
  const wrapper = document.createElement("div");
  wrapper.className = `field${wide ? " wide" : ""}`;
  const labelNode = document.createElement("label");
  labelNode.htmlFor = `field-${name}`;
  labelNode.textContent = label;
  let input;
  if (type === "textarea") {
    input = document.createElement("textarea");
  } else {
    input = document.createElement("input");
    input.type = type;
    if (name === "confidence") {
      input.min = "0";
      input.max = "1";
      input.step = "0.01";
    } else if (name === "latitude") {
      input.min = "-90";
      input.max = "90";
      input.step = "any";
    } else if (name === "longitude") {
      input.min = "-180";
      input.max = "180";
      input.step = "any";
    }
  }
  input.id = `field-${name}`;
  input.name = name;
  input.value = value == null ? "" : String(value);
  input.addEventListener("input", () => {
    state.dirty = true;
    byId("save-state").textContent = "Unsaved edits";
  });
  wrapper.append(labelNode, input);
  return wrapper;
}

function renderErrors(errors) {
  const box = byId("validation");
  box.replaceChildren();
  if (!errors?.length) {
    box.hidden = true;
    return;
  }
  box.hidden = false;
  const heading = document.createElement("strong");
  heading.textContent = "Review these extracted values:";
  const list = document.createElement("ul");
  for (const error of errors) {
    const entry = document.createElement("li");
    entry.textContent = String(error);
    list.append(entry);
  }
  box.append(heading, list);
}

function renderReports(reports) {
  const list = byId("reports-list");
  list.replaceChildren();
  byId("report-count").textContent = String(reports.length);
  byId("reports-empty").hidden = reports.length > 0;
  for (const report of reports) {
    const item = document.createElement("li");
    item.className = "report-card";
    const heading = document.createElement("div");
    heading.className = "report-heading";
    const reporter = document.createElement("strong");
    reporter.textContent = report.reporter;
    const date = document.createElement("time");
    date.dateTime = report.created_at;
    date.textContent = new Date(report.created_at).toLocaleString();
    heading.append(reporter, date);
    const text = document.createElement("p");
    text.textContent = report.report_text;
    item.append(heading, text);
    list.append(item);
  }
}

function renderSource(item) {
  const image = byId("source-image");
  const pdf = byId("source-pdf");
  const placeholder = byId("source-placeholder");
  const pdfPath = `/api/review/${encodeURIComponent(item.id)}/source.pdf`;
  const page = Number(item.candidate?.page_number);
  const pageHash = Number.isInteger(page) && page > 0 ? `#page=${page}` : "#page=1";
  const activeId = item.id;
  if (state.sourceObjectUrl) {
    URL.revokeObjectURL(state.sourceObjectUrl);
    state.sourceObjectUrl = null;
  }
  pdf.removeAttribute("src");
  image.hidden = true;
  pdf.hidden = true;
  placeholder.hidden = true;
  image.onload = () => {
    if (state.currentId !== activeId) return;
    image.hidden = false;
    pdf.hidden = true;
  };
  image.onerror = () => {
    if (state.currentId === activeId) loadPdfPreview();
  };
  image.src = `/api/review/${encodeURIComponent(item.id)}/image`;
  byId("open-source").href = pdfPath;

  async function loadPdfPreview() {
    image.hidden = true;
    try {
      let response;
      try {
        response = await fetch(pdfPath);
      } catch {
        throw new AdminError(
          "ADMIN-NET-001",
          "Cannot reach the review server while loading the flyer."
        );
      }
      if (!response.ok) {
        let payload = null;
        try {
          payload = await response.json();
        } catch {
          throw new AdminError(
            "ADMIN-API-001",
            "The server returned an invalid preview error response."
          );
        }
        throw new AdminError(
          payload?.code || "ADMIN-007",
          payload?.error || "Flyer PDF preview is unavailable."
        );
      }
      if (!response.headers.get("content-type")?.includes("application/pdf")) {
        throw new AdminError("ADMIN-API-001", "The preview response was not a PDF.");
      }
      const pdfBlob = await response.blob();
      if (state.currentId !== activeId) return;
      state.sourceObjectUrl = URL.createObjectURL(pdfBlob);
      pdf.src = `${state.sourceObjectUrl}${pageHash}`;
      pdf.hidden = false;
    } catch (error) {
      if (state.currentId !== activeId) return;
      pdf.hidden = true;
      placeholder.textContent = "Flyer preview unavailable.";
      placeholder.hidden = false;
      showError(error);
    }
  }
}

function renderReview(item) {
  state.currentId = item.id;
  state.dirty = false;
  byId("welcome").hidden = true;
  byId("detail-content").hidden = false;
  byId("detail-title").textContent = candidateTitle(item);
  let safeSourceUrl = null;
  try {
    const parsedSource = new URL(String(item.source_url || ""));
    if (parsedSource.protocol === "https:" || parsedSource.protocol === "http:") {
      safeSourceUrl = parsedSource.href;
    }
  } catch {
    safeSourceUrl = null;
  }
  const sourceNode = safeSourceUrl
    ? Object.assign(document.createElement("a"), {
        href: safeSourceUrl,
        target: "_blank",
        rel: "noopener noreferrer",
        textContent: "Source flyer",
      })
    : document.createTextNode("Source flyer unavailable");
  byId("detail-meta").replaceChildren(
    sourceNode,
    document.createTextNode(` · Added ${new Date(item.created_at).toLocaleString()}`)
  );
  const confidence = byId("confidence-badge");
  confidence.textContent = item.confidence == null ? "No confidence score" : `${Math.round(item.confidence * 100)}% confidence`;
  confidence.classList.toggle("low", item.confidence == null || item.confidence < 0.75);
  renderErrors(item.validation_errors);
  const grid = byId("field-grid");
  grid.replaceChildren(...fields.map((field) => makeField(field, item.candidate?.[field[0]])));
  renderReports(item.reports || []);
  renderSource(item);
  byId("save-state").textContent = "";
  byId("approve").disabled = false;
  byId("reject").disabled = false;
  renderQueue();
}

async function loadFreshness() {
  const bar = byId("freshness-bar");
  if (!bar) return;
  try {
    const summary = await request("/api/freshness");
    const newest = summary.newest_promotion_at
      ? new Date(summary.newest_promotion_at).toLocaleString()
      : "None";
    const expPct = Math.round((Number(summary.expiring_48h_share) || 0) * 100);
    bar.textContent = `Active: ${summary.active_count} · Newest: ${newest} · Expiring <=48h: ${expPct}% · Pending: ${summary.pending_review_count}`;
  } catch {
    bar.textContent = "Freshness metrics unavailable";
  }
}

async function loadQueue(preferredId = state.currentId) {
  await loadFreshness();
  state.queue = await request("/api/review?status=pending");
  renderQueue();
  if (preferredId && state.queue.some((item) => item.id === preferredId)) {
    await loadReview(preferredId);
  } else if (state.queue.length) {
    await loadReview(state.queue[0].id);
  } else {
    state.currentId = null;
    byId("detail-content").hidden = true;
    byId("welcome").hidden = false;
  }
}

async function loadReview(id) {
  if (state.dirty && !window.confirm("Discard your unsaved edits?")) return;
  try {
    const item = await request(`/api/review/${encodeURIComponent(id)}`);
    renderReview(item);
  } catch (error) {
    showError(error);
  }
}

function formValues() {
  const values = {};
  for (const [name] of fields) {
    const raw = byId(`field-${name}`).value;
    values[name] = ["confidence", "latitude", "longitude"].includes(name)
      ? (raw === "" ? null : Number(raw))
      : raw;
  }
  return values;
}

async function saveEdits() {
  if (!state.currentId) return null;
  const updated = await request(`/api/review/${encodeURIComponent(state.currentId)}`, {
    method: "PUT",
    body: JSON.stringify({ fields: formValues() }),
  });
  state.dirty = false;
  renderReview(updated);
  return updated;
}

byId("promotion-form").addEventListener("submit", async (event) => {
  event.preventDefault();
  byId("save").disabled = true;
  try {
    const updated = await saveEdits();
    if (updated) showToast("Edits saved.");
  } catch (error) {
    showError(error);
  } finally {
    byId("save").disabled = false;
  }
});

byId("approve").addEventListener("click", async () => {
  if (!state.currentId) return;
  try {
    if (state.dirty) await saveEdits();
    await request(`/api/review/${encodeURIComponent(state.currentId)}/decision`, {
      method: "POST",
      body: JSON.stringify({ action: "approve" }),
    });
    showToast("Promotion approved.");
    await loadQueue(null);
  } catch (error) {
    showError(error);
  }
});

byId("reject").addEventListener("click", async () => {
  if (!state.currentId || !window.confirm("Reject this promotion?")) return;
  try {
    await request(`/api/review/${encodeURIComponent(state.currentId)}/decision`, {
      method: "POST",
      body: JSON.stringify({ action: "reject" }),
    });
    showToast("Promotion rejected.");
    await loadQueue(null);
  } catch (error) {
    showError(error);
  }
});

byId("refresh").addEventListener("click", async () => {
  try {
    await loadQueue();
  } catch (error) {
    showError(error);
  }
});

loadQueue().catch((error) => {
  byId("queue-empty").textContent = "Could not load queue.";
  showError(error);
});
