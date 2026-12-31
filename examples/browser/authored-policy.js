import { compileProgram } from "./authored.js";
import { canAdapt } from "./program-editor.js";

export function authoredPolicyEditor(parent, ui, exerciseId) {
  const { athlete, add, field, button, save, engine } = ui;
  for (const program of athlete.authoredPrograms ?? []) {
    const slots = [];
    for (const [index, role] of program.roles.entries()) {
      const i = role.template.exercises.findIndex(e => e.exerciseId === exerciseId);
      if (i >= 0) slots.push({ index, i, compatible: canAdapt(role.template.exercises[i], athlete) });
    }
    if (!slots.length) continue;
    const panel = add(parent, "article");
    add(panel, "h4", program.name + " · progression");
    const fallback = program.defaultMode ?? "fixed";
    const choices = new Set();
    for (const { index, i, compatible } of slots) {
      const role = program.roles[index];
      const inherited = role.inherited?.[i];
      const source = !compatible ? "requires fixed targets" : inherited ? "inherited" : "override";
      add(panel, "p", (index + 1) + ". " + role.template.displayName + " · " + role.modes[i] + " · " + source);
      if (compatible) choices.add(inherited ? "inherit" : role.modes[i]);
    }
    if (!choices.size) continue;
    if (athlete.entries.some(e => e.rotation?.selection.id === program.id && !e.rotation.decision)) {
      add(panel, "small", "Review the finished visit in Programs before editing targets.");
      continue;
    }
    if (!program.defaultMode && program.roles.some(role => role.template.exercises.some((exercise, i) =>
      role.modes[i] === "adaptive" && !canAdapt(exercise, athlete)))) {
      add(panel, "small", "Edit this program to review incompatible targets first.");
      continue;
    }
    if (athlete.workoutId || athlete.pending || athlete.preview) {
      add(panel, "small", "Finish your workout or close the preview before editing targets.");
      continue;
    }
    const mode = field(panel, program.name + " targets", choices.size === 1 ? [...choices][0] : "", {
      ...(choices.size > 1 && { "": "Different choices by workout" }),
      inherit: "Inherit · " + fallback, fixed: "Fixed", adaptive: "Adaptive",
    });
    add(panel, "small", "Applies to every compatible workout in this program. Changing effective targets starts a new run.");
    button(panel, "Save targets for " + program.name, () => {
      if (!mode.value || (choices.size === 1 && choices.has(mode.value))) return;
      const next = structuredClone(program);
      next.defaultMode = fallback;
      for (const role of next.roles) role.inherited ??= role.modes.map(() => false);
      let restart = false;
      for (const { index, i, compatible } of slots) {
        if (!compatible) continue;
        const role = next.roles[index];
        role.inherited[i] = mode.value === "inherit";
        const value = role.inherited[i] ? fallback : mode.value;
        if (role.modes[i] !== value) restart = true;
        role.modes[i] = value;
      }
      if (restart) {
        if (!confirm("Restart " + program.name + " at workout 1 with fresh targets? History and templates stay unchanged.")) return;
        next.id = crypto.randomUUID();
        delete next.definitionName;
        compileProgram(engine, next);
      }
      if (athlete.activeProgramId === program.id) athlete.activeProgramId = next.id;
      athlete.authoredPrograms = athlete.authoredPrograms.map(p => p === program ? next : p);
      return save();
    });
  }
}
