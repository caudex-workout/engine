# Athlete capability audit and reconciliation

[Stabilization overview](README.md) · [Implementation](implementation.md) · [Roadmap](roadmap.md)

## Evidence and original findings

The reported deployment could generate workouts but offered no usable way to
add exercises manually. Its exact artifact was not captured. The comparison
below reconstructs the pre-change implementation from commit `9d0c403`.
Do not equate those two observations. To inspect the baseline independently,
run `git show 9d0c403:examples/browser/training.js` and the equivalent for
`athlete.js`, `views.js`, `store.js` and `volume-coach.js`.

- In that source, Today offered an empty *extra* workout inside a program.
  The active editor's `picker` and `addExercise` already submitted exercise
  and set commands. The separate Exercises page was read-only. Program setup,
  limited discovery and missing entry points prevented ordinary standalone use.
- The editor could log and correct active sets. It lacked a complete repeat,
  target-editing and deviation workflow. Finished manual entries retained a
  completion projection. Their evidence did not consistently reach future
  recommendation and volume decisions.
- The local journal, offline shell, backup and program review existed. A note
  in History did not change performed work. The public browser surface was
  narrower than native tracking, analysis and planning.
- First priority was independent tracking through the same engine history.
  Second was a usable catalog, templates and equipment. Those slices now exist.
  The remaining work starts with safe corrections and trustworthy derived data.

## Reading the matrix

**Engine** refers to Zig domain functionality. “Adapter” identifies a native
storage capability. **Public** refers to packaged TypeScript/WASM, including
named JS helpers and the separate catalog package. “None” means no equivalent
public browser operation. “Host” means no engine operation is needed.
**Use** judges the current athlete flow for the stated task. Lab-only counts as
absent. **Owner** identifies the next change or the layer maintaining a complete
flow. P = presentation, B = public binding, E = engine or shared protocol,
H = host application. Multiple letters denote dependencies, not a mandate to
implement every layer. Evidence and test paths are in the implementation notes.

### Workout construction and execution

| Capability | Engine | Public | Original source | Current athlete flow | Use | Owner |
| --- | --- | --- | --- | --- | --- | --- |
| Track without enrollment | Independent tracking | Tracking commands | Program required | Track without a program, enroll or stop later | Yes | H |
| Empty start | Start workout | applyTrackingCommand | Extra session inside program | Today, even with no plan | Yes | P |
| Repeat previous work | Compose commands | applyTrackingBatch | Absent | Last or selected History entry, actuals seed open targets | Yes for available lifts | H/P |
| Accept a generated workout | Instantiate recommendation | startProgramWorkout | Available | Original plan retained across edits | Yes | P |
| Add before or during training | Add exercise and set | Command and batch | Active picker only | Library start, append or inline search | Yes | P |
| Remove, move, substitute | Tracking transitions | Command and batch | Upward move, limited swap | Both directions, split remaining work after logging | Yes | P/H |
| Set count, order, type and targets | Add, remove, move, duplicate, revise | Tracking commands | Basic edits | Open targets, types, duplicate, reorder, remove | Yes | P |
| Record actuals and correct active sets | Complete or amend active work | Tracking commands | Loaded reps and effort | Load, reps, RPE, RIR, duration, distance, partial, failed, skipped | Yes for common sets | P |
| Complex sets, sides and segments | Rich tracking record | Tracking protocol data | No guided editor | No full editor | Partial | P/H |
| Compare prior work | LastPerformanceQuery via adapter | No indexed query | Limited journal lookup | Matching exercise and set kind, recent sessions | Yes locally | H |
| Pause, reload, rest, abandon | Tracking lifecycle | Active workflow | Present | Resume persisted workout, deadline timer, confirm abandon | Yes | H/P |
| Finish and review | Completion and evaluation | complete, evaluateProgram | Summary and program review | Tracked record plus completion, optional advancement | Yes | H/P |
| Correct completed measurements | validateCorrection and SQLite correctSet | None | Notes only | Notes only, original numbers remain | No | E/B/H/P |
| Recompute decisions after correction | Separate evaluations and projections | No end-to-end replay | Absent | No automatic replay | No | H, then E/B as needed |

### Exercises, templates and equipment

| Capability | Engine | Public | Original source | Current athlete flow | Use | Owner |
| --- | --- | --- | --- | --- | --- | --- |
| Name and alias search | Catalog inputs | Catalog records, search, project | First 40 library results | Indexed aliases, abbreviations, paged browsing | Yes | P/H |
| Muscle, pattern, modality and gear | Metadata where known | Catalog projections | No combined filters | Intersect filters including My equipment | Partial for sparse metadata | H/P |
| Exercise details and prior results | Knowledge and history | Catalog relationships, host history | Instructions and related names | Details plus five recent matching sessions | Yes | P/H |
| Create and edit custom exercises | Managed catalog via adapter | Accepts host projections, no managed CRUD | Absent | Stable local IDs, aliases, instructions and classification | Partial for multi-equipment lifts | H |
| Archive, restore, delete | Native availability model | Host catalog input | Absent | Referenced custom lifts protected, unused archived lifts deletable | Yes | H |
| Preserve past definitions | Explicit catalog inputs | Explicit projections | Some extras saved | New entries snapshot definitions, old entries may lack them | Partial for legacy | H |
| Preferences and exclusions | Profile and selection policies | rankExercises, findSubstitutes, profile | Fly-specific settings | Preferred, excluded, reversible, program conflicts surfaced | Yes for explicit choices | H/P |
| Learn preferences | Evidence review | reviewPreferences | Lab | Lab only | No | H/P |
| Choose equipment and increments | Profiles, constraints, rounding | Profile and method config | Presets, temporary removal | One inventory, load steps, equipment-ranked options | Yes for one setup | H/P |
| Multiple locations and temporary constraints | Locations and context | Profile/context helpers | Presets | One usual location, limited daily overrides | Partial | H/P |
| Build, edit and start templates | Template instantiation | workflows.startTemplate | No athlete workflow | Named, revisioned copies with editable counts and common targets | Yes for simple sessions | H/P |
| Heterogeneous template sets and reuse | Template documents | instantiateTemplate | Absent | Uniform working sets per exercise, no save-from-history editor | Partial | H/P |

### Programming, analysis and local data

| Capability | Engine | Public | Original source | Current athlete flow | Use | Owner |
| --- | --- | --- | --- | --- | --- | --- |
| Goals, units, schedule, experience | Athlete profile and context | Profile helpers | Program settings | Optional enrollment, display units and settings | Yes for presets | H/P |
| Rolling programs and decision review | Structural planning, lanes | resolveNextSession, advancement helpers | Three authored programs | Retained, independent sessions do not consume turns | Yes for presets | H |
| Manual evidence in load progression | History-based methods | recommendProgram | Incomplete | Bounded actual history, resolved-lane filtering and fallback warning | Partial by method | H |
| Custom lift progression | Double progression | recommendProgram | Absent | Eligible loaded work can start suggested sets | Partial, no arbitrary scheduled slots | H/P |
| Adaptive volume and recovery | Volume and adaptation | calculateVolume, adaptVolume | Authored chest flow | Eligible manual and substituted chest work included | Partial, chest only | H/P |
| Program authoring and scenario comparison | Compiler and planning | Compiler, adaptVolume operations | Demo or lab | Still outside guided flow | No | H/P |
| Session history, counts and strength trends | Metrics and volume | Completion, calculateVolume | Basic charts | Saved names, primary muscle counts and loaded trends | Partial, limited timed trends | H/P |
| Authoritative analytics, adherence, plateaus | Native queries and reviews | No direct equivalents | Absent | Simple charts only | No | B/P |
| Body observations and external activity | Native projections | No direct equivalents | Absent | Absent | No | B/H/P |
| Offline persistence and concurrent edits | Deterministic revisions | Host persistence interface | IndexedDB and cached shell | Atomic local athlete record, stale-write protection | Yes within one origin | H |
| Backup, restore and deletion | Host | Host | Local backup | Expanded validation for new fields, replace after consent | Yes for journal recovery | H |
| Portable exchange and merge | Portable documents | exportPortable, validatePortableImport | Lab | No athlete import, reconciliation or merge | No | H/P, B if unsupported data |
| Accounts, sync and remote backup | Host | Host | Absent | Deliberately outside scope | Deferred | H |

A missing guided control does not by itself establish a binding deficiency.
In particular, catalog management and IndexedDB queries can remain host-owned.
Conversely, chart arithmetic and a successful JSON demo do not establish parity
with a native analytics or historical correction contract.
