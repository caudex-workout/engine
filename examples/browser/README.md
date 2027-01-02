# Caudex workout app and developer playground

[Open Today](https://caudex-workout.github.io/engine/) or the
[developer playground](https://caudex-workout.github.io/engine/#developer) to test
unreleased changes from `main`. Include the engine version and full source
commit shown above the request editor when reporting a bug.

See the [capability audit and coverage matrix](coverage.md) for public
operations, roadmap coverage and exclusions. Build the packed playground
with `node tests/e2e/run.mjs local` and serve `zig-out/e2e/site` over HTTP
on localhost. Keep the same origin, including port, to reopen the journal.
The test runner itself uses a temporary port and fresh browser profiles.

## Training on this device

**Today** opens your active workout or shows your next planned session.
**Programs** shows your active program, built-in choices, saved programs and
a link to **Templates**. Use **Training →
Upcoming** to inspect future workouts, **Training → History** to repeat or
correct a workout, **Progress** for trends, and
**Exercises** to find a movement. Open **Settings → Developer playground**
for the separate laboratory, including requests, traces and comparisons.

On your first visit to **Today**, enter a name, pick pounds or kilograms and choose **Track
without a program**. No recommendation, starting estimate or schedule is
required. Open **Programs** to start following a program later. **Stop following**
or saving **No program** pauses scheduling. History and accepted targets remain available.

Alternatively, **Create athlete & start guided program** enrolls the named
athlete at session 1. Choosing a program only changes the setup preview.
Generating a workout does not consume a turn. **Accept & start** begins
recording and the completion decision determines advancement.

Use the **Settings** gear to add another athlete. With multiple journals,
choose a name in the page header to switch. Matching names show part of
their local ID. Switching saves the current set draft first and leaves
the workout with its owner. An active clock keeps running, so pause first
to exclude time away. Save other form edits before switching. **Delete
athlete** permanently removes that journal, including any active session
and recovery copies, after confirmation. Exported backups remain separate.

- Choose **Start empty workout** and search under **Add exercise**, or
  open a result in **Exercises** to start with it or add it during training.
- **Repeat last workout** and **History → Repeat workout** create new open
  sets with fresh IDs. Previous actuals become editable targets. Skipped sets
  retain their targets. No previous result counts as newly performed work.
- Enter reps, duration in hours, minutes and seconds or distance in meters. Add load, RPE or
  RIR as appropriate. Open **How to log a set** for effort examples. Tap a
  stepper once or hold to repeat. Use the exercise name to switch exercises.
- **Update this set’s target** changes only the selected open set for this
  workout. It leaves the original prescription, other sets and progression
  alone. **Record set** saves the actual effort and confirms what was logged.
- **Add set** starts an unplanned working set with editable numbers from the
  current set or the last logged result. Check effort and duration before
  recording. **Duplicate set** in **Edit exercise & sets** copies the plan
  and set type instead. That menu also offers reordering and substitution.
  Swapping remaining sets leaves logged work on the original exercise.
- Select a logged set to correct it. **Cancel edit** keeps the saved result.
  **Remove set** drops an open or skipped set immediately and asks before
  deleting a recorded result. Removing the last set leaves the exercise
  available for another set.
- Pause and resume from Today. Pause saves the current draft. Typing alone
  does not guarantee recovery after a closure. Recorded edits survive an offline reload.
  **Skip all remaining sets** closes outstanding sets before review.
  **Abandon workout** requires confirmation and discards the active workout.
  **Finish workout** saves a manual session to History.

### Exercises, templates and equipment

Search **Exercises** by name or alias and combine muscle, movement, modality
and equipment filters. **My equipment** requires one complete setup. When combined with the
equipment filter, that setup must include the chosen item. Exercises with
unknown gear remain available for manual logging.
Open a match for instructions where available, recent sets, preferences and
actions to start training, add to the current workout or build a template.
In a proposal or active workout, use **Add exercise** or **Swap exercise**.
Search narrows the list in the selected mode. **All exercises** includes
manual choices outside your setup. **My equipment** checks complete setups.
**Suggestions** and **Suggested alternatives** rank compatible matches using
your preferences and the workout. Use **Show more matches** to reach later
results or **Clear filters** to return to the full list.
Preferred exercises appear earlier. Exclusions prevent new selections and can
be reversed under **Show → Excluded**. A required program lift must be
available before that session can be generated.

Open **Inspect usual equipment** to see what a preset includes. In
**Settings → Equipment & load increments**, inspect Full gym or Home gym,
duplicate a collection, or start a **New collection** with just bodyweight.
Give it a unique name. Saving edits directly from a preset makes a new usual
copy. Explicit duplicates and new collections are saved without switching.
Choose a custom collection to rename it or change its contents. Each athlete
can keep 64 custom collections. Duplicate another local athlete’s collection
to reuse it independently. Each backup contains that athlete’s own copies.

Choose **Usual equipment** in preferences for regular training. Use the header
selector for one workout, for example at a hotel. The temporary choice survives
reloads and athlete switches. It ends when you save or abandon the workout,
or switch back to the usual collection. **Unavailable today** can remove one
more item for a guided session. Switching with a preview asks before clearing
it and any edits. Finish or abandon an active workout and resolve any pending
review before switching. Choose another usual and active collection before
deleting a custom one. History preserves the environment recorded at the time.

Enter optional minimum, maximum and increment values in the display unit.
Use total effective load for a barbell or machine and per-hand weight for
dumbbells. Steps start at the minimum, or zero if omitted. New suggestions
respect those limits. Leave fields blank to use program defaults. Manual
logging and explicitly edited targets remain unrestricted.
For eligible loaded lifts, **Suggest next load** uses the public double
progression method independently of scheduled program slots.

In **New custom exercise**, check everything needed together under
**Equipment setup 1**. For a lift that works with a different combination,
choose **Add alternative setup** and check the entire second combination.
The first complete setup in your inventory supplies the load increment.
Use separate exercises if changing implements changes how you measure load
or if you want independent progression histories.

Select all applicable **Modalities** for search. **Record performance** sets
the measurement dimensions. Load and reps enable double progression after
a suitable logged workout. Timed and distance work prioritizes those fields
in the set editor. Actuals remain editable. The progress view counts recorded
sets once regardless of their classifications. Choose one primary muscle
and any other muscles involved as secondary. Each working set normally gives
the primary one set of volume credit and each secondary half a set.

Names, aliases and instructions
remain editable. Once referenced, movement, equipment, modality and muscle are
locked. Archive to hide an exercise and restore it under **Show → Archived**.
Only unreferenced archived exercises can be permanently deleted. New workouts
save exercise names and muscle assignments with the journal. Backups include
the custom library, preferences, equipment, templates and workout records.

Open **Templates** from Programs, Today or Exercises to revise sets and targets. Each
start creates a fresh workout with the source template revision. Later template
edits leave previous workouts intact. Use **Manage template** to duplicate,
rename or delete a routine. **Add exercise** and **Swap exercise** use the
workout picker with the active equipment collection. Swapping keeps the old
targets for review. Edit one set or all sets and use the arrows to reorder
exercises. In **History**, open **Create template from workout** to
copy performed measurements as targets, retaining planned targets for skipped
sets. Starting a template directly never advances a scheduled program.

### Build your own program

A program pairs a workout order with rules for setting and adapting targets.
The order, including any planned rest days, is its rotation. You choose the
program once. Today and Upcoming use that choice until you switch or stop.

1. In **Programs → My programs → New program**, name the program and add
   saved templates in visit order. For example, add Push, Pull and Legs,
   or add a single Full body workout. Repeat a template to give it another
   independent place and progression lane. Use the arrows to reorder visits.
   Set **Rest days after workout** from zero to seven. These days repeat
   between rounds. On Today, **Finish rest day** consumes one without logging
   exercise or advancing a workout. Rest is manual, independent of dates.
2. Choose **Programming strategy**. Linear progression increases load after
   success. Double progression adds reps up to two above the starting target,
   then increases load and returns to the starting reps. Both add reps on
   compatible bodyweight work. Set an optional default time limit.
   Choose **Default targets**. New compatible exercises inherit it unless
   you select a different policy for a workout. Keep **Fixed** to preserve
   every set type and target, including varied
   loads, timers, distances and blank targets. Choose **Adaptive** on
   identical working sets with positive reps and an optional load. Caudex
   uses those values as starting targets and can propose adding a rep or
   increasing the weight. Set counts and exercise order stay required.
3. **Save program**, select **Follow program**, then on Today choose **Preview
   program workout**. Review estimated minutes, recovery and the actual
   targets before starting. Change equipment or allow more time when
   required work cannot fit. Adaptive loads use the matching equipment
   increment or 2.5 kg and are rounded to available loads. Fixed loads
   must fit your configured range and increments.
4. **Start program workout**, log the work and finish. Complete the visit
   with the proposed targets, keep the old targets while advancing, or
   count the session as extra work and repeat this visit. Return to
   **Today** for the next workout. Twelve rounds complete a run.
   Starting again begins a new run with fresh targets.

The editor supports 1–16 visits with 1–16 distinct exercises each and up to
32 sets per exercise, within the template's 256-set limit. Schedules follow
completion order without assigned dates. Equipment changes keep your place.

In **Exercises**, open a movement to see each saved program that uses it.
Choose Fixed, Adaptive or Inherit to change every compatible occurrence
in that program. A change to effective targets starts a new run after
confirmation. Older programs keep their per-workout choices as explicit
overrides. Timed, assisted and varied targets stay fixed.

Saving pins a copy of each template revision. Editing or deleting a source
leaves saved programs intact. **Edit program → Use latest revision** replaces
one copy and restores inheritance for compatible exercises. Renaming or editing rest days or time preserves the run.
Changing the sequence, pinned revisions, strategy or effective targets starts
a fresh run. Edit a duplicate to keep the original program and its progress. Deleting
a program ends future visits. Workouts already started can still be logged
and completed, and prior results stay in History.

### Optional programming

Choose a guided program for **Today** during setup or under
**Programs → Choose or change guided program**. The schedule
summary shows the current cycle
and exercise methods. **Past workouts** opens History, including visits
from earlier cycles and programs you have replaced. Restored backups
repopulate the athlete’s own programs and schedules.
Selecting a built-in or authored program pauses the guided schedule.
Use **Save guided program** in Programs to return to it. Switching between
guided programs resumes a compatible saved cycle, including its volume
window. A change of build length or effective method can require a new cycle.
Independent workouts and individual template starts leave your place intact.

**Program progression** sets the default for guided main lifts. Double
progression starts at 45 lb and needs no estimated maximum. RPE uses a
starting max for each lift until you accept an estimate. Adaptive chest
starts with a 135 lb example. Check the target before training. New upper /
lower and full body programs start with double progression. To enable an
RPE default, save a max for each inheriting lift in **Exercises**.

Open a main lift in **Exercises**, choose **Configure program**, then
select a method or **Inherit** and **Save progression**. The saved method
applies only to that athlete, program and lift. Changing a default leaves
explicit choices intact. Existing lift-specific choices stay explicit
when you upgrade. Changing the active method starts a new cycle after
confirmation. Accepted targets remain available by lift and method across
guided programs. A pending plan, workout or review blocks policy changes.
Choose kilograms to display and log loads in kg. Guided prescriptions use
pounds and evaluation converts a copy. Original measurements retain their
units.

- **Adaptive chest** combines bench and optional fly work. Review recovery
  and decide on volume changes at the next build session.
- **Upper / lower** alternates this with squats and Romanian deadlifts.
  Upper days can add rows and shoulder presses. Lower days can add calf
  raises and lunges.
- **Full body A / B** alternates squat, bench and row with Romanian deadlift,
  shoulder press and row. A short hinge or squat can complement the main lifts.
- Support work is optional and uses two sets. Low readiness and introductory
  training keep the base plan. Estimates include working sets, the configured
  rest between sets, setup, ramp-up and transitions. Changing today's time
  does not reset the guided cycle. The estimate covers the original proposal,
  before edits. It does not measure elapsed time.
- New cycles end with two sets per deload lift. Adaptive chest uses bench,
  upper/lower adds squat, and full body uses squat, bench and row.
  Existing schedules keep their original deload until replaced. Preferred days and weekly
  frequency guide scheduling without blocking a session. The program
  preview assumes each upcoming occurrence is completed.
- **Settings** lets you revise preferences between sessions. Changing a
  program definition starts a new cycle after confirmation. Each method
  keeps its accepted state. **Start empty workout** records extra work
  without consuming an occurrence or updating program loads.

Generate a plan and review the reasons and any changes since the last
prescription. Add or remove extras, swap a lift, restore the original or
use **Edit targets** to change individual sets. Choose **Save preview edits**
before leaving Today. **Accept & start** applies the changes once. **Change
constraints** discards the proposal. The original recommendation remains
available for evaluation.

For new lifts, the engine suggests targets independently of the scheduled
lift. In an active workout, **Apply suggested targets** is optional after
adding an exercise. Swapping replaces open targets and preserves recorded
work. The app explains when to enter targets yourself, for example when a
loaded exercise has no compatible history or time is short. Reps and timed
work can have starter targets. Enter distance manually. Assistance is shown
separately from added weight. A suggestion never counts as a recorded set.

History keeps the original prescription,
the finished tracking record and the engine's completed-workout projection.
Starting independently while previewing replaces the unaccepted preview.

#### Finishing a guided session

After **Finish & review**, check the current session, the next session or
cycle end, and any target changes. A session is a turn in the schedule.
The prescription gives you exercises, sets and targets for that turn.

- **Save workout** logs the work, completes this session and applies any
  proposed targets. If evaluation fails or produces no changes, your saved
  targets stay in place.
- **Save and keep targets** completes the same session while declining the
  proposed targets. It appears only when there are proposals.
- **Save as extra workout** logs the work and leaves this session next.
  Your saved targets stay in place. The extra work counts in training
  history and trends. It can influence volume, recovery estimates and
  recommendations. The next prescription may differ even for the same role.
- If you did no training, choose **Mark session as missed** on Today. Check
  the next session, then confirm or return. Confirmation records a miss for
  adherence and moves on without adding sets, workout volume or new targets.
  If you trained but forgot to log it, leave the session open. Backdating
  workouts is not available yet.

For comparable guided chest work, the engine uses the recorded bench
result when reviewing future chest volume. Under **Optional chest training
feedback**, report how much you felt your chest working or flag a disruptive
interruption. An interruption excludes that performance comparison while
keeping the sets. The next recovery check asks how you feel before training
again. These answers help guide set counts. They never replace measured reps
or weights.

The app supplies the most recent 32 completed sessions to fixed composition.
For load progression it excludes lifts already resolved by a program review
and their earlier results, so an accepted or declined decision is not applied
twice. It converts a copy of loads to pounds and keeps the original units in
History. If a method rejects mixed loads, the preview identifies affected
lifts and retains usable history for the others. Evaluation credits only
matching prescribed memberships. Added and swapped lifts stay in actual
history and can inform later recommendations. Manual work does not consume a program
occurrence. The adaptive chest program considers the most recent 32 eligible
exposures in the current cycle, including manual work credited by the engine.
Manual work has no prescribed volume. Programmed work retains its original
prescribed volume even when the athlete changes the workout.

### Built-in programs

Open **Programs → Built-in programs** with any local athlete. Compare
the installed programs, frequency, equipment, trade-offs and prerequisites.
Each kit shows its contents and whether anything is missing. A barbell includes
plates, either bench satisfies the generic bench requirement and a squat rack
satisfies the rack requirement. Each matching equipment increment takes
precedence over the program default.
Choose a kit and time limit, check the starting loads and increment in your
display unit,
then **Follow built-in program** or **Preview workout**. Library policies store kilograms to
the nearest gram. Switching display units preserves saved values.
Bodyweight work needs no weights. For rolling
recovery, optionally identify a region that feels ready. The engine uses
up to 32 recent matching workouts and that observation to choose a role.
The intermediate plan requires actual training in the selected catalog.

A visit is one workout turn. **Save program settings** changes preferences
without consuming one. To switch equipment kits, choose **Restart at visit 1** on
Programs. Return to the original kit to resume before logging the restart.
The new run starts with fresh targets. An unavailable kit or
insufficient time can block a preview without losing progress.

New programs start at visit 1. **Restart at visit 1** proposes a new run.
Logging a visit in that run replaces the previous position, even as extra
work. A preview or abandoned workout leaves the previous position intact.
After program completion the next run starts with fresh targets.

**Start program workout** selects the program and opens the set editor.
**Finish workout** logs your sets and opens review automatically. **Complete scheduled visit**
moves on and applies available targets for that role and slot. **Keep targets
& complete visit** moves on with previous targets. **Count as extra workout**
keeps the current visit and targets. Rolling recovery can select a different
role at the next preview. To skip an active program visit,
choose **Mark visit as missed** and confirm. This consumes one turn without
a workout, target increase or completion credit. Waiting never creates a miss.
History retains the prescription and decision. Correcting work rolls back
affected targets while retaining the accepted schedule position.

The adaptive hypertrophy program uses its authored set budget. The guided
chest plans provide the feedback and volume acceptance workflow.

Open **Progress → Plateau review** to check the active program. The engine compares the first prescribed
top or working set across up to 32 advanced occurrences. Keep recording
RPE or reps in reserve. Skips count against adherence. Manual work and
sessions saved without advancing remain in History outside this comparison.
The review uses set kind and recorded equipment as context and cannot
detect unrecorded technique changes. Ranked options are advisory.

In the developer laboratory, run **reviewPlateaus** or choose **adaptVolume
→ plateau_rows** to inspect qualifying sets. Import a personal backup to
load a derived review from the recorded-call picker without changing the
journal.

### Rest and timers

**Active** includes ordinary rest and time away from the page. **Pause**
freezes it until you resume. **Elapsed** continues until you finish. History
shows both totals. Older workouts without pause accounting show active time
as unavailable. Timers use device time, so keep the clock accurate.

For timed or distance work choose **Start set timer**, then **Stop set timer**.
Review or edit the result before recording. Pausing, starting rest or switching
exercises stops the effort for review. Starting again replaces that reading.
Use hours, minutes and fractional seconds for targets, results and corrections.
Minutes and seconds must each be below 60.

Use **Settings → Rest** to set a default from 1 to 1,800 seconds.
With **Auto rest → Default**, the recorded set’s prescription takes priority
over Settings (normally 1:30). **Custom** overrides both for this workout.
Enter 1 to 1,800 whole seconds using the duration fields and choose **Apply
rest**. The next rest and its source appear beside the countdown. Changing
the duration leaves a running rest alone. **Off** clears it and leaves
**Start rest** available.

Recording starts rest when another set remains, including across exercises.
A confirmation appears for three seconds after a successful save. When
you move automatically, it names the next exercise. Use the exercise
heading to change lifts or check how many sets remain. Corrections and manual
navigation do not start a countdown. Pause keeps the rest deadline. After
a reload or suspension the timer shows the remaining time or **Rest over**.
Three slow pulses mark completion unless reduced motion is requested.
The border returns to normal while the finished message stays readable.
Restarting rest or leaving the view clears the emphasis.

**Enable rest notifications** opts this workout into browser alerts. Permission,
a working service worker and local storage are required. The page must be
running to request an alert. Backgrounding, closing the app or locking the
device can delay or prevent it, even for an installed app. Returning 30 seconds
or more after expiry shows the result silently.

**Request screen wake lock** saves a preference for this workout. **Held**
means the browser granted the request. Your device can still lock. Pausing or
hiding the app releases the lock. Resuming or returning retries while enabled.
If denied or released, you can also clear and recheck the preference.

Tap **+** or **−** to change a measurement. Load uses the equipment increment
when available, otherwise 5 lb or 2.5 kg. Enter advances between fields.
**Last time** shows the matching effort and expands when several sets are
available. After the last set, choose **Add set**, **Add exercise** or finish
above the set list.

### History and progress

**Training** opens **History** and keeps the existing `#history` links.
Choose **Upcoming** or follow **Upcoming sessions** from Today to see up
to six guided turns. Preferred weekdays are reminders. Rest days do not
move a rolling program forward or create misses. Later turns assume you
complete each one. The view stops at the end of the current cycle.

Upcoming follows the active program. Built-in and authored programs show
up to four visits, with planned rest between workouts. Expand a visit to
inspect exercises, set counts, first-set targets and estimated minutes.
A readiness-based program shows one possibility until you check in.
Looking ahead never accepts targets. Switch programs in **Programs**.

History shows the newest sessions first. Filter by exercise or template name,
session type and inclusive local dates. Expand a session for its sets, targets,
original prescription and decisions. Notes leave results unchanged.

Use **Add previous session** for a workout you performed earlier. Enter its
finish time and UTC offset, then add exercises and sets in the order performed.
Elapsed, active, exercise and set durations are optional. Active time excludes
explicit pauses. Exercise time is separate from the sum of set durations.

Independent work leaves all schedules alone. Choose the current guided session
to consume one turn, or select a specific missed turn to correct it without
advancing again. The time must fit between surrounding guided turns. The
current turn cannot predate the program start day. Completing built-in and authored visits requires live training. **Mark session as missed** records no workout.

**Edit workout** changes exercises, order, sets and times while retaining the
original finish instant. Red **Delete workout** removes the performance from
History and Progress. Resolved program turns stay resolved without completion
credit. Later visits, original plans and current equipment settings stay in
place. Check the impact on targets before confirming any history change.
**Settings → Undo last history change** restores the entire previous journal,
including its program state, replacing any intervening edits. Another history
change or restore replaces this recovery copy. Export a backup for longer
retention. Diagnostic logs and existing backups can still contain deleted data.

Choose **Correct a set** to change measurements or outcome after finishing
any active workout and resolving pending reviews. Check the impact before
confirming. One journal save updates the result, tracked record and correction
log. The app discards any unstarted preview and rolls back loads accepted
from that session onward to their last earlier accepted values or starting
loads. It also rolls back affected adaptive volume in the current cycle.
Original decisions remain visible as superseded. Program position stays put.
Generate again on Today to use corrected evidence and review new proposals.
The app never accepts replacement decisions automatically.

**Progress** opens with weekly workout counts. Filter by program or
independent work and choose all history, four weeks or twelve weeks. The
exercise view starts with the most recently trained exercise. Scroll within
long plots to compare dated values. Each mark has a text reading. Compare the first completed non-warmup set with each
measurement across sessions, then open **All recorded sets** for context.
Assistance, load and timed work have separate scales. Eligible lifts show
engine estimates from up to 32 recent exercise sessions in the range.

Exercise volume counts completed non-warmup sets. For eligible loaded
work, compare the maximum load, new load highs, load × reps and best reps
at a repeated load within the last 12 selected exercise sessions. A new
high in this window may be below a lifetime record.

Compare raw completed sets, including warmups and extras, with the original
prescription. Compare elapsed workout time, including pauses, with the
original estimated minutes. A time limit is a budget. Markers show the
prescription or estimate when available. Choose a muscle to inspect credited
working sets by session, weekly credits and sessions training that muscle.
Muscle charts cover up to 12 workouts and omit incomplete weekly samples.
Weekly duration totals and averages use only timed workouts.

Frequency counts workouts by finish time. Adherence counts completed turns
out of resolved turns across programs. A confirmed miss or deleted advance
stays in the denominator. Independent and held workouts affect frequency
only. A backfilled turn can be resolved in a later week than the workout.
With all history selected the weekly charts show four weeks, ending at
the last selected activity if there is no recent work.
Plateau review uses the current program independently of these filters.

## Install, update and protect your journal

Use **Install app** in a supporting browser or **Share → Add to Home Screen**
in iPhone Safari. Open the installed app while online and wait for **Offline
ready**. Close every Caudex window after training to activate waiting updates.
The shell, catalog, fixtures and engine are cached as a verified release.

**Offline ready** describes the app cache only. The worker checks the bytes
of the installed release, including WebAssembly, and tries to repair missing
or damaged files when online. If offline access is unavailable, reconnect and
wait for verification before relying on a restart. A partial update leaves
the previous release in control. No connection is required for personal
training, programming, history or local backup once the release is cached.

### Resume a session

Record each set and wait for the updated count before closing or locking
the device. Typed fields that you have not submitted are temporary. Reopen
**Today** with the same athlete, browser profile and site address to resume
a committed workout or pending review. Check the last recorded set before
retrying after an interruption. If a save fails, the app reports the error
and attempts to reopen committed data. For quota errors, export what you
can, free space without clearing this site's data, then retry.

The personal journal commits an athlete's tracking snapshot, actual results,
original prescription and programming decisions together in IndexedDB.
Updates check both revision and write stamp. If another window changed the
athlete, reload to review its work before entering more data. There is no
automatic merge between windows or devices.

Journal schema 3 supports integrity checks and local recovery copies. Close
older tabs if an upgrade is blocked. Existing profiles (including old
playground samples) are checked with the installed engine before use.
Referenced workouts from the original split database are copied without
deleting the source. Interrupted conversions retry on next launch. A
damaged or incompatible record is isolated, leaving other athletes usable.
Save its private troubleshooting copy from Settings before replacing it.
This raw copy cannot be imported as a verified backup.

### Move or restore an athlete

1. In **Settings**, select the athlete and choose **Export backup**. Save
   the JSON outside the browser, preferably on another device. Repeat for
   each athlete and after important sessions. Keep older copies.
2. On the destination, open **Settings → Restore backup** and choose the
   file. The app checks the `caudex-training` envelope (exports use version 2, imports accept 1 and 2), SHA-256
   checksum, references, workout history and runtime compatibility before
   confirmation. The limit is 128 MiB per file. Files are unencrypted.
   Checksums detect accidental damage. Only load files you trust.
3. Check both journal summaries before confirming. A new ID adds a
   separate athlete without an undo copy. A matching ID replaces the whole
   journal, including a running workout or pending review. The restored
   athlete becomes selected. No records are merged. Cancel and export the
   affected athlete first if you need a permanent copy.
4. **Undo last restore** returns that athlete to the last committed state
   immediately before replacement, including active work. It replaces all
   subsequent edits to that athlete. Export them first. Undo returns to
   the previously selected athlete if still available. Other journals stay
   untouched. Check Today and History after either action.

One verified restore copy per athlete survives closing the app. A later
successful replacement supersedes it. History edits have their own undo
copy. Restoring or undoing a restore clears history undo for that athlete.
Undo is single-use. Deleting the athlete or clearing site data removes
recovery too. An isolated predecessor is retained as a raw troubleshooting
download only. A failed validation, stale write, storage quota failure or
transaction abort leaves committed data and recovery unchanged.

### Browser eviction protection

After loading a valid journal, Caudex checks the browser's protection
status and can ask once automatically. The browser decides whether to
grant it. Settings checks again when opened and offers **Ask browser for
eviction protection** when available and unconfirmed. Ordinary journal
saves still use IndexedDB if protection is unavailable or denied.

Protection reduces the risk of automatic eviction under storage pressure.
It cannot increase free space, guarantee retention or prevent deliberate
clearing. Private browsing and separate browser or installed-app profiles
can have different lifetimes and storage. Keep exported backups outside
the browser. There is no cloud copy. Clearing site data removes the cached
app and can also erase sandbox and legacy journals.

## Developer playground and sandbox journal

Open **Developer playground** in the footer for the original journal,
laboratory and guided examples. Sandbox profiles and tracking use separate
databases. Scenario imports and fixture runs stay in the sandbox. Choose
**Inspect a personal backup** to explicitly load an exported copy into the
lab inspector. This view lasts until the sandbox journal changes or you
reload the page. It never writes back to the personal journal.


Create a fresh athlete, select Mira for a short upper/lower rotation, or
select Sam for two seeded low-stimulus sessions. With Sam, leave readiness
and recovery as supplied, generate a session and accept the proposed change
to see four fly sets. Use 21 minutes instead of 45 to exercise the time cap at default rest.
The seed dates are relative to creation. A scenario file contains the profile
settings, name and seed choice. **Reset as fresh copy** and importing a
scenario always create a new ID, even when the names match. Neither action
imports real workout history or changes an existing journal.

- Choose a goal, equipment, estimated bench max and number of build sessions
  per role. Adaptive chest uses bench and optional fly work. Upper/lower
  alternates it with a squat and hinge session. Both definitions end with
  a scheduled deload. These are small test programs with illustrative
  starting loads. Check the prescription and edit actuals before recording.
- Set today's time, unavailable equipment and readiness. Simulated days add
  to this athlete's clock, including subsequent sessions. Leave at zero for
  real time. A fly swap excludes the first choice and reruns composition.
  An unavailable replacement leaves the original prescription intact.
- Accept a prescription, record each set, then finish and review. Advance
  with the proposed progression or retain existing state. Missed occurrences
  advance only after confirmation. At the next upper build session, report
  recovery and accept or reject volume changes before composing. The engine
  selects the work and evaluates performance. The host passes realized set
  counts into the progression methodologies and keeps separate exercise lanes.
- Inspect the training history for actuals, feedback and decisions. Starting
  another cycle keeps history and accepted progression, and starts a new
  program instance and volume window.

The IndexedDB adapter stores workout revisions, recommendations and
completions. A separate revision-checked IndexedDB journal stores profiles,
program cursors, decisions and the current workout ID. Local storage remembers
which athlete to open. Use one tab per athlete. The two databases do not
share a transaction. Browser data eviction or clearing site data can erase
this device's records. There is no account, server backup or synchronization.

## Programming laboratory

Select a public operation to load and run its example. Pin a baseline, edit
the JSON and run again to see up to 100 differences. Response and error
changes appear before input differences. The status distinguishes an unchanged
response from an unrun edit. Editing clears the result, trace and comparison
until the next run. The pinned baseline survives edits. For counterfactuals,
select `adaptVolume` and `compare`. Expand the athlete inspector to load a
recent call into the editor. Running a replay does not commit its result.
Importing a replay fixture or diagnostic uses the saved response as a baseline.

**Export diagnostics** uses the packed site build manifest, including the
source revision, package and WASM digests. Unchanged examples include the
request, response or error, policy versions and replay instructions. Edited,
imported and athlete runs default to a redacted report. Opt in to include
exact data, which may itself contain history. A separate checkbox attaches
the selected journal, including all entries and recent commands. Inspect
the file before sharing it. Replay fixtures require exact data and never
attach the separate journal. No export uploads files.

## Guided examples

The recommendation editor uses `@caudex-workout/engine`. It provides an
editable canonical request, switches between the double-progression and RPE
top-set/backoff methodology factories, and also composes a four-exercise
session using fixed and mixed-progression slots. It renders the recommendation,
structured explanation trace, duration estimate, and selected alternatives, and copies or downloads the current fixture. It
requires no application backend or runtime network service.

**Run recommendation** becomes available when WebAssembly is ready. If
startup fails, use **Reload playground** beneath the button to retry.

The editor runs once on load. **Run recommendation** recalculates the request
and shows a run number beneath the button, even when the result is unchanged.
The request recommendation appears first. The separate session demo below
uses its own catalog, slots, methods and duration estimates. It receives the
request date, resolved equipment, session time and exercise bounds, required
and excluded IDs and session preferences. Inspect `compositionInput` for
the exact projection. Edits clear both panels until Run. Copy and Download
always use the current editor.

Both methodology presets execute in the packaged runtime.
The session composer uses the same public `caudex.composeSession` operation as
other consumers: changing its temporary equipment or time constraints changes
the composed plan while leaving the intent snapshot untouched. Its output can
be passed to the existing recommendation/active-workout lifecycle after the
host accepts it.

The result panel also calls the public `caudex.findSubstitutes()` operation for
the composed primary exercise. Ranked swaps and their reason codes come from
the engine, while today's temporary equipment and exclusions change the viable
choices without embedding equivalence rules in the browser. Swapping records
a local `acceptedSwap` preview only. The original engine prescription and
state remain intact. Running again resets the preview.

The Muscle-volume state panel is another thin public-API consumer. It calls
`caudex.calculateVolume()` for an explicit interval and renders prescribed,
completed, credited, direct/indirect, target, remaining, status, and exposure
observations. Its next-work line calls `caudex.estimateVolume()` for a proposed
three-set bench press, so prospective credit uses the same policy as historical
accounting. The demo records are illustrative and can be replaced by a host's
canonical catalog, history, targets, and scope.

The program-planning lab below the recommendation workspace uses the package's
actual `programs` presets, `instantiateProgram`, `resolveNextSession`,
`proposeProgramAdvancement`, and `acceptCheckedProgramAdvancement` exports. It contrasts
an asynchronous upper/lower rotation, fixed weekdays supplied as explicit host
facts, and a structured accumulation/deload block. Restarting creates a fresh
versioned instance and state; previewing is pure; clicking **Accept completion**
is the separate host decision that advances the accepted state.

The default request also demonstrates the separation between a persistent
athlete profile and today's training context. The profile holds durable intent
such as hypertrophy, experience, usual duration, preferences, priorities, and
reusable home/gym equipment profiles. Today's context selects the gym, limits
the session to 35 minutes, removes the cable stack, and adds a temporary overhead
restriction. The resulting recommendation carries an inspectable resolved
context snapshot, so editing the profile for a later workout does not rewrite
the earlier request. See
[athlete profiles and training context](../../docs/athlete-profiles-and-training-context.md)
for the resolution rules and non-goals.

See [browser qualification](../../docs/development/browser-e2e.md) for local builds,
Playwright profiles and the production Pages artifact.

The repository test installs the packed npm artifact, bundles `app.js` with
Rollup and its official node-resolution plugin, and places `caudex.wasm` beside
the static output. Serve the resulting directory over HTTP; WebAssembly loading
generally does not work from a `file:` URL.

For an IndexedDB-backed active-workout flow, see
[`indexeddb-workout.js`](indexeddb-workout.js). It loads the optional
first-party catalog projection, starts a recommendation, persists tracking
revisions, reloads the active workout after a page-style restart, converts
completion for evaluation, and accepts proposed methodology state only through
an explicit compare-and-set call. The engine package remains database-free. The
adapter is an optional browser dependency.

The production bundle exposes this example at `./dist/indexeddb-workout.js`.
With a fresh browser profile, pass the editor request to
`startPersistedWorkout(request)` and save the returned workout ID. After a
reload, call `finishPersistedWorkout(request, id)` with the same request. The
example records the prescribed metrics for the first set before reload and
the remaining sets afterward. `runPersistedWorkout(request)` runs both steps.
The example uses one fixed profile and accepted recommendation ID. Clear
the example database before replaying a new scenario. Hosts can supply
`request.catalog` or omit it to use the first-party incline press projection
with both `free-exercise-db.equipment:dumbbell` and
`caudex.equipment:adjustable-bench` available in the training context.

## Adaptive chest volume

Select low or moderate chest stimulus, or omit feedback. Choose acceptance
or rejection and click **Compose next session**. Compare 45 minutes with
32 minutes to see a time-limited increase. The panel reads the local
`adaptive.json` fixture and calls the packaged `adaptVolume` operation.
Expand the result to compare the two workouts, feedback, proposed state,
accepted target, bench and fly prescriptions and projected credits.
