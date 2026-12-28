const status = document.querySelector("#offline-status");
const workers = navigator.serviceWorker;
let registration;
let failed = false;
let ready = false;
let latestCheck = 0;

function showStatus() {
  const availability = ready ? (navigator.onLine ? "Offline ready" : "Offline · app cached")
    : failed ? "Offline access unavailable" : "Preparing offline access…";
  const update = registration?.waiting
    ? " · Update ready. After training, close all Caudex windows and reopen."
    : registration?.installing && registration.active ? " · Preparing update…" : "";
  status.textContent = availability + update;
}

function checkCache() {
  const check = ++latestCheck;
  const controller = workers.controller;
  if (!controller) return;
  const channel = new MessageChannel();
  const timeout = setTimeout(() => finish(false), 10000);
  function finish(complete) {
    clearTimeout(timeout);
    channel.port1.close();
    if (check !== latestCheck || controller !== workers.controller) return;
    ready = complete;
    failed = !ready;
    showStatus();
  }
  channel.port1.onmessage = event => finish(event.data);
  try {
    controller.postMessage("offline-status", [channel.port2]);
  } catch {
    finish(false);
  }
}

function observeInstall() {
  const worker = registration.installing;
  worker?.addEventListener("statechange", () => {
    if (worker.state === "redundant" && !registration.active) failed = true;
    showStatus();
  });
  showStatus();
}

async function connect() {
  if (!workers) throw new Error("Service workers unavailable");
  workers.addEventListener("controllerchange", checkCache);
  registration = await workers.register("./sw.js", { updateViaCache: "none" });
  registration.addEventListener("updatefound", observeInstall);
  observeInstall();
  checkCache();
  window.addEventListener("pageshow", event => {
    if (event.persisted) checkCache();
  });
  window.addEventListener("offline", () => {
    showStatus();
    checkCache();
  });
  window.addEventListener("online", () => {
    showStatus();
    checkCache();
    registration.update().catch(() => {});
  });
  document.addEventListener("visibilitychange", () => {
    if (!document.hidden) checkCache();
  });
}

connect().catch(() => {
  failed = true;
  showStatus();
});
