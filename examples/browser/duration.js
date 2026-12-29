import { seconds as measurement } from "@caudex-workout/engine";

// Split the canonical decimal without rounding fractional seconds through a float.
function parts({ amount, unit }) {
  const [whole, fraction = ""] = String(amount).split(".");
  const scale = 10n ** BigInt(fraction.length);
  const ticks = BigInt(whole + fraction) * (unit === "min" ? 60n : 1n);
  const total = ticks / scale;
  const digits = String(ticks % scale).padStart(fraction.length, "0").replace(/0+$/, "");
  return [String(total / 3600n), String(total / 60n % 60n), String(total % 60n) + (digits ? "." + digits : "")];
}

export function formatDuration(value) {
  const [hours, minutes, seconds] = parts(value);
  return (hours === "0" ? minutes : hours + ":" + minutes.padStart(2, "0")) +
    ":" + (seconds.split(".")[0].length === 1 ? "0" : "") + seconds;
}

export function durationFields(parent, { add, field }, value, label = "Duration") {
  const group = add(parent, "div", null, "duration-fields");
  group.role = "group";
  group.setAttribute("aria-label", label);
  add(group, "small", label);
  function component(name, decimal = false) {
    const input = field(group, name, "");
    input.setAttribute("aria-label", label + " " + name.toLowerCase());
    input.type = "number";
    input.inputMode = decimal ? "decimal" : "numeric";
    input.min = "0";
    input.step = decimal ? "any" : "1";
    input.onfocus = () => input.select();
    return input;
  }
  const hours = component("Hours");
  const minutes = component("Minutes");
  minutes.max = "59";
  const seconds = component("Seconds", true);
  const inputs = [hours, minutes, seconds];
  function write(duration) {
    const values = duration ? parts(duration) : [];
    inputs.forEach((input, i) => { input.value = values[i] === "0" && i < 2 ? "" : values[i] ?? ""; });
  }
  write(value);
  function read() {
    if (inputs.some(input => input.value.length > 38 || !input.checkValidity()) ||
        !/^\d{0,19}$/.test(hours.value) || !/^\d*$/.test(minutes.value) ||
        !/^\d*(?:\.\d+)?$/.test(seconds.value) || Number(seconds.value.split(".")[0]) >= 60) {
      throw new Error(label + " needs whole hours and minutes, with minutes and seconds below 60.");
    }
    if (!inputs.some(input => input.value)) return;
    const [whole, fraction] = seconds.value.split(".");
    const total = BigInt(hours.value) * 3600n + BigInt(minutes.value) * 60n + BigInt(whole);
    if (!total && !/[1-9]/.test(fraction ?? "")) throw new Error(label + " must be positive or left blank.");
    return measurement(String(total) + (fraction ? "." + fraction : ""));
  }
  return { group, hours, minutes, seconds, read, write };
}

// Stop at the action boundary, even if the editor is about to be unmounted.
export function stopEffort(state) {
  const draft = state.draft;
  if (draft?.effortStartedAt == null) return;
  const elapsed = Date.now() - draft.effortStartedAt;
  delete draft.effortStartedAt;
  if (!Number.isSafeInteger(elapsed) || elapsed <= 0) {
    draft.values[7] = draft.values[8] = draft.values[5] = "";
    delete draft.durationSource;
    draft.clockError = true;
    return;
  }
  [draft.values[7], draft.values[8], draft.values[5]] = parts(measurement(elapsed / 1000));
  draft.durationSource = "measured";
}

export function effortTimer(parent, ui, duration, saveDraft) {
  const { athlete: { training: state }, add, button, row, save } = ui;
  const panel = row(parent);
  const draft = state.draft;
  if (draft?.effortStartedAt != null) {
    for (const input of [duration.hours, duration.minutes, duration.seconds]) input.disabled = true;
    const output = add(panel, "strong", null, "effort-clock");
    output.role = "timer";
    let timeout;
    const tick = () => {
      clearTimeout(timeout);
      if (!output.isConnected || draft.effortStartedAt == null) return;
      const ms = Date.now() - draft.effortStartedAt;
      output.textContent = ms < 0 ? "Check device time" : "Set · " + formatDuration(measurement(Math.floor(ms / 1000)));
      if (!document.hidden) timeout = setTimeout(tick, 500);
    };
    output.addEventListener("refresh", tick);
    tick();
    button(panel, "Stop set timer", () => { stopEffort(state); return save(); }, "secondary");
  } else {
    if (draft?.clockError) add(panel, "small", "Could not measure this set. Enter the duration or restart the timer.");
    button(panel, "Start set timer", () => {
      saveDraft();
      delete state.restUntil;
      delete state.draft.clockError;
      state.draft.effortStartedAt = Date.now();
      return save();
    }, "secondary");
  }
}
