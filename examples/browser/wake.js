// The preference belongs to the workout. Only this visible document can own a sentinel.
let view, sentinel, pending, failure;

function show(message) {
  if (view) view.status.textContent = "Screen wake lock · " + message;
}

async function release(lock) {
  try { await lock?.release(); } catch { /* The browser may already have revoked it. */ }
}

export function releaseScreen() {
  pending = undefined;
  failure = undefined;
  const lock = sentinel;
  sentinel = undefined;
  show("Inactive");
  return release(lock);
}

async function syncScreen() {
  if (!view?.status.isConnected || !view.enabled || view.paused || document.hidden) {
    void releaseScreen();
    if (!navigator.wakeLock?.request) show("Unavailable in this browser");
    else if (!view?.enabled) show("Off");
    else show(view.paused ? "Paused" : "Inactive while hidden");
    return;
  }
  if (sentinel) return show("Held · your device can still lock");
  if (failure) return show(failure);
  show("Requesting…");
  if (pending) return;
  // The preference or visibility can change before request() settles.
  const request = pending = {};
  try {
    const lock = await navigator.wakeLock.request("screen");
    if (request !== pending) return release(lock);
    pending = undefined;
    sentinel = lock;
    const revoked = () => {
      if (sentinel !== lock) return;
      sentinel = undefined;
      failure = "Released by browser · retry on return";
      show(failure);
    };
    if (lock.released) return revoked();
    lock.addEventListener("release", revoked, { once: true });
    show("Held · your device can still lock");
  } catch (error) {
    if (request !== pending) return;
    pending = undefined;
    failure = error.name === "NotAllowedError" ? "Denied · retry on return" : "Request failed · retry on return";
    show(failure);
  }
}

export function screenControl(panel, { add, athlete, active, run, save }) {
  const label = add(panel, "label", "Request screen wake lock");
  const choice = add(label, "input");
  choice.type = "checkbox";
  choice.disabled = !navigator.wakeLock?.request;
  choice.checked = athlete.training.requestWakeLock === true;
  choice.onchange = () => run(async () => {
    athlete.training.requestWakeLock = choice.checked;
    if (!choice.checked) void releaseScreen();
    await save();
  });
  const status = add(panel, "small", null, "screen-lock");
  status.role = "status";
  view = { status, enabled: choice.checked && !choice.disabled, paused: active.workout.status === "paused" };
  void syncScreen();
}

if (typeof window !== "undefined") {
  window.addEventListener("pagehide", releaseScreen);
  window.addEventListener("hashchange", () => {
    view = undefined;
    void releaseScreen();
  });
  window.addEventListener("pageshow", syncScreen);
  document.addEventListener("visibilitychange", syncScreen);
}
