import { durationFields, formatDuration, stopEffort } from "./duration.js";

const duration = amount => ({ amount, unit: "s" });

export function notificationControl(parent, { athlete: { training }, add, button, save }) {
  if (!globalThis.Notification?.requestPermission || !navigator.serviceWorker?.getRegistration ||
      !globalThis.ServiceWorkerRegistration?.prototype.showNotification) {
    add(parent, "small", "Rest notifications unavailable in this browser.");
    return;
  }
  if (Notification.permission === "denied") {
    add(parent, "small", "Rest notifications blocked in browser settings.");
    return;
  }
  const enabled = training.restNotifications === true && Notification.permission === "granted";
  button(parent, enabled ? "Disable rest notifications" : "Enable rest notifications", async () => {
    let allowed = false;
    if (!enabled) {
      try {
        allowed = Notification.permission === "granted" || await Notification.requestPermission() === "granted";
      } catch {
        throw new Error("Rest notifications unavailable. The visual timer still works.");
      }
    }
    training.restNotifications = allowed;
    return save();
  }, "secondary");
  add(parent, "small", "This workout only. Background and lock-screen alerts may be delayed or missed.");
}

async function notify(panel, state, deadline) {
  if (state.restNotifications !== true || globalThis.Notification?.permission !== "granted") return;
  try {
    const registration = await navigator.serviceWorker.getRegistration();
    if (!panel.isConnected || state.restUntil !== deadline) return;
    await registration.showNotification("Rest over", { tag: "caudex-rest-" + state.restId });
  } catch {
    if (panel.isConnected) panel.querySelector("strong").textContent = "Rest over · notification unavailable";
  }
}

// Keep delivery local to this device, without writing a workout revision from a timer.
const recentAlertMs = 30_000;
let lastSignal;
function pulse(panel, deadline) {
  if (document.hidden || Date.now() - deadline >= recentAlertMs ||
      matchMedia("(prefers-reduced-motion: reduce)").matches) return;
  const settle = () => panel.classList.remove("rest-pulse");
  panel.addEventListener("animationend", settle, { once: true });
  panel.addEventListener("animationcancel", settle, { once: true });
  panel.addEventListener("refresh", settle, { once: true });
  panel.classList.add("rest-pulse");
}

function signal(panel, athlete) {
  const state = athlete.training;
  const token = state.restId ?? String(state.restUntil);
  const key = "caudex-rest-signal:" + athlete.id;
  if (lastSignal === token) return;
  lastSignal = token;
  try {
    if (localStorage.getItem(key) === token) return;
    localStorage.setItem(key, token);
  } catch {
    pulse(panel, state.restUntil);
    return; // Without a durable receipt a reload could repeat an OS alert.
  }
  pulse(panel, state.restUntil);
  // Never send a stale alert when reopening an old workout.
  if (Date.now() - state.restUntil < recentAlertMs) {
    void notify(panel, state, state.restUntil);
    if (!document.hidden) navigator.vibrate?.(150);
  }
}

export function timer(parent, ui, seconds, prescribed) {
  const { athlete, add, button, field, save, run } = ui;
  const state = athlete.training;
  const panel = add(parent, "div", null, "rest-clock");
  const display = add(panel, "strong");
  const custom = Number.isInteger(state.autoRest) && state.autoRest > 0 && state.autoRest <= 1800;
  const mode = custom ? "custom" : state.autoRest === 0 ? "0" : "";
  const choice = field(panel, "Auto rest", mode, { "": "Default", 0: "Off", custom: "Custom" });
  choice.parentElement.classList.add("rest-duration");
  const manual = custom ? state.autoRest : seconds || athlete.config.rest || 90;
  const automatic = custom ? manual : mode === "0" ? 0 : seconds;
  const source = custom ? "Custom" : prescribed ? "Prescribed" : "Settings";
  const hint = add(panel, "small", automatic ? "Next rest · " + source + " " + formatDuration(duration(automatic))
    : "Auto off · manual " + formatDuration(duration(manual)), "rest-source");
  const editor = add(parent, "div");
  add(editor, "small", "Apply 1 to 1,800 whole seconds for future rests. The current countdown stays unchanged.");
  editor.hidden = true;
  const fields = durationFields(editor, ui, duration(manual), "Custom rest");
  fields.seconds.step = "1";
  button(editor, "Apply rest", () => {
    const value = fields.read();
    const total = Number(value?.amount);
    if (!Number.isInteger(total) || total < 1 || total > 1800) {
      throw new Error("Custom rest needs 1 to 1,800 whole seconds.");
    }
    state.autoRest = total;
    return save();
  });
  button(editor, "Cancel", () => { editor.hidden = true; choice.value = mode; }, "secondary");
  const open = () => {
    editor.hidden = false;
    fields.minutes.focus();
  };
  if (custom) button(hint, "Edit rest", open, "secondary");
  choice.onchange = () => {
    if (choice.value === "custom") return open();
    return run(() => {
      if (choice.value === "") delete state.autoRest;
      else {
        state.autoRest = 0;
        delete state.restUntil;
      }
      return save();
    });
  };
  const start = button(panel, "Start rest", () => {
    stopEffort(state);
    state.restId = crypto.randomUUID();
    state.restUntil = Date.now() + manual * 1000;
    return save();
  }, "secondary");
  const adjust = delta => () => {
    if (state.restUntil > Date.now()) state.restUntil += delta * 1000;
    return save();
  };
  const running = [
    button(panel, "−15s", adjust(-15), "secondary"),
    button(panel, "+15s", adjust(15), "secondary"),
    button(panel, "Skip rest", () => { delete state.restUntil; return save(); }, "secondary"),
  ];
  watchRest(panel, display, athlete, manual, start, running);
  return automatic;
}

export function pausedRest(parent, { athlete, add }) {
  if (!athlete.training.restUntil) return;
  const panel = add(parent, "div", null, "rest-clock");
  watchRest(panel, add(panel, "strong"), athlete);
}

function watchRest(panel, display, athlete, manual, start, running = []) {
  const state = athlete.training;
  let tick;
  const update = () => {
    clearTimeout(tick);
    if (!panel.isConnected || (!state.restUntil && !start)) return;
    const left = Math.ceil(((state.restUntil ?? 0) - Date.now()) / 1000);
    if (start) start.hidden = left > 0;
    for (const control of running) control.hidden = left <= 0;
    if (state.restUntil && left <= 0) {
      if (!panel.classList.contains("rest-over")) {
        panel.classList.add("rest-over");
        display.role = "status";
        display.textContent = "Rest over";
        signal(panel, athlete);
      }
      return;
    }
    display.role = "timer";
    const message = "Rest · " + formatDuration(duration(left > 0 ? left : manual));
    if (display.textContent !== message) display.textContent = message;
    if (left > 0) {
      const delay = Math.min(document.hidden ? 60_000 : 500, state.restUntil - Date.now());
      tick = setTimeout(update, delay);
    }
  };
  panel.addEventListener("refresh", update);
  update();
}
