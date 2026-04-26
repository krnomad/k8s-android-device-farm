const state = {
  profiles: [],
  images: [],
  devices: [],
};

const els = {
  backendStatus: document.querySelector("#backend-status"),
  totalDevices: document.querySelector("#total-devices"),
  readyDevices: document.querySelector("#ready-devices"),
  activeProfile: document.querySelector("#active-profile"),
  lastUpdated: document.querySelector("#last-updated"),
  rows: document.querySelector("#device-rows"),
  empty: document.querySelector("#empty-state"),
  refresh: document.querySelector("#refresh-button"),
  openCreate: document.querySelector("#open-create-button"),
  form: document.querySelector("#create-form"),
  profile: document.querySelector("#profile-select"),
  image: document.querySelector("#image-select"),
  ttl: document.querySelector("#ttl-input"),
  owner: document.querySelector("#owner-input"),
  job: document.querySelector("#job-input"),
  runtimeValue: document.querySelector("#runtime-value"),
  imageValue: document.querySelector("#image-value"),
  resourceValue: document.querySelector("#resource-value"),
  toast: document.querySelector("#toast"),
};

async function api(path, options = {}) {
  const response = await fetch(path, {
    headers: {
      "Content-Type": "application/json",
      ...(options.headers || {}),
    },
    ...options,
  });
  const text = await response.text();
  const data = text ? JSON.parse(text) : null;
  if (!response.ok) {
    const message = data?.error?.message || `Request failed: ${response.status}`;
    throw new Error(message);
  }
  return data;
}

async function boot() {
  bindEvents();
  await refreshAll();
  window.setInterval(loadDevices, 5000);
}

function bindEvents() {
  els.refresh.addEventListener("click", () => loadDevices(true));
  els.openCreate.addEventListener("click", () => document.querySelector("#create").scrollIntoView({ behavior: "smooth" }));
  els.profile.addEventListener("change", onProfileChange);
  els.image.addEventListener("change", updateRuntimePanel);
  els.form.addEventListener("submit", createDevice);
}

async function refreshAll() {
  try {
    await api("/v1/healthz");
    els.backendStatus.textContent = "Online";
    await Promise.all([loadProfiles(), loadImages(), loadDevices()]);
  } catch (error) {
    els.backendStatus.textContent = "Unavailable";
    showToast(error.message);
  }
}

async function loadProfiles() {
  const data = await api("/v1/runtime-profiles");
  state.profiles = data.profiles || [];
  els.profile.innerHTML = state.profiles.map((profile) => {
    return `<option value="${escapeHtml(profile.name)}">${escapeHtml(profile.name)} · ${escapeHtml(profile.runtime)}</option>`;
  }).join("");
}

async function loadImages() {
  const data = await api("/v1/emulator-images");
  state.images = data.images || [];
  onProfileChange();
}

async function loadDevices(manual = false) {
  try {
    const data = await api("/v1/devices");
    state.devices = data.items || [];
    renderDevices();
    if (manual) showToast("Devices refreshed");
  } catch (error) {
    showToast(error.message);
  }
}

function onProfileChange() {
  const profile = selectedProfile();
  const runtime = profile?.runtime;
  const images = state.images.filter((image) => !runtime || image.runtime === runtime);
  els.image.innerHTML = images.map((image) => {
    return `<option value="${escapeHtml(image.image)}">${escapeHtml(image.name)} · ${escapeHtml(image.image)}</option>`;
  }).join("");
  updateRuntimePanel();
}

function updateRuntimePanel() {
  const profile = selectedProfile();
  const image = state.images.find((item) => item.image === els.image.value);
  els.activeProfile.textContent = profile?.name || "-";
  els.runtimeValue.textContent = profile ? `${profile.name} / ${profile.runtime}` : "-";
  els.imageValue.textContent = image ? image.image : "-";
  const resources = profile?.defaultResources;
  els.resourceValue.textContent = resources ? formatResources(resources) : "-";
}

async function createDevice(event) {
  event.preventDefault();
  const profile = selectedProfile();
  const payload = {
    profile: els.profile.value,
    image: els.image.value,
    ttlSeconds: Number(els.ttl.value || 3600),
    expose: { adb: true, webrtc: false },
    metadata: {
      owner: els.owner.value || "ui",
      jobId: els.job.value || "m6-ui",
    },
  };
  if (profile?.runtime) payload.runtime = profile.runtime;

  try {
    const device = await api("/v1/devices", {
      method: "POST",
      body: JSON.stringify(payload),
    });
    showToast(`Created ${device.id}`);
    await loadDevices();
  } catch (error) {
    showToast(error.message);
  }
}

function renderDevices() {
  els.totalDevices.textContent = String(state.devices.length);
  els.readyDevices.textContent = String(state.devices.filter((device) => device.phase === "Ready").length);
  els.lastUpdated.textContent = `Updated ${new Date().toLocaleTimeString()}`;
  els.empty.hidden = state.devices.length !== 0;

  els.rows.innerHTML = state.devices.map((device) => {
    const adb = device.adb?.connect || "Waiting for endpoint";
    const phaseClass = device.phase === "Ready" ? "ready" : "pending";
    return `
      <tr>
        <td>
          <div class="device-name">
            <strong>${escapeHtml(device.id)}</strong>
            <span class="muted">${escapeHtml(device.profile)}</span>
          </div>
        </td>
        <td><span class="pill ${phaseClass}">${escapeHtml(device.phase)}</span></td>
        <td>${escapeHtml(device.runtime)}</td>
        <td><span class="adb-command">${escapeHtml(device.image || "-")}</span></td>
        <td><span class="adb-command">${escapeHtml(adb)}</span></td>
        <td>${escapeHtml(formatDate(device.createdAt))}</td>
        <td>
          <div class="row-actions">
            <button class="secondary-button" type="button" data-action="copy" data-adb="${escapeAttr(adb)}">Copy</button>
            <button class="secondary-button" type="button" data-action="recreate" data-id="${escapeAttr(device.id)}">Recreate</button>
            <button class="danger-button" type="button" data-action="delete" data-id="${escapeAttr(device.id)}">Delete</button>
          </div>
        </td>
      </tr>
    `;
  }).join("");

  els.rows.querySelectorAll("button").forEach((button) => {
    button.addEventListener("click", onRowAction);
  });
}

async function onRowAction(event) {
  const button = event.currentTarget;
  const action = button.dataset.action;
  const id = button.dataset.id;
  try {
    if (action === "copy") {
      await navigator.clipboard.writeText(button.dataset.adb || "");
      showToast("ADB command copied");
      return;
    }
    if (action === "delete") {
      await api(`/v1/devices/${id}`, { method: "DELETE" });
      showToast(`Deleted ${id}`);
      await loadDevices();
      return;
    }
    if (action === "recreate") {
      await api(`/v1/devices/${id}/actions/recreate`, { method: "POST" });
      showToast(`Recreate requested for ${id}`);
      await loadDevices();
    }
  } catch (error) {
    showToast(error.message);
  }
}

function selectedProfile() {
  return state.profiles.find((profile) => profile.name === els.profile.value);
}

function formatResources(resources) {
  const requests = resources.requests || {};
  const limits = resources.limits || {};
  const cpu = requests.cpu || limits.cpu || "-";
  const memory = requests.memory || limits.memory || "-";
  return `cpu ${cpu}, memory ${memory}`;
}

function formatDate(value) {
  if (!value) return "-";
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return value;
  return date.toLocaleString();
}

function showToast(message) {
  els.toast.textContent = message;
  els.toast.classList.add("show");
  window.clearTimeout(showToast.timer);
  showToast.timer = window.setTimeout(() => els.toast.classList.remove("show"), 2600);
}

function escapeHtml(value) {
  return String(value ?? "")
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#039;");
}

function escapeAttr(value) {
  return escapeHtml(value);
}

boot();
