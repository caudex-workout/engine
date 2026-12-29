//! Public, database-independent contracts for host-owned workout tracking.
//!
//! This package defines borrowed command, query, state, and result values plus
//! deterministic lifecycle calculations over explicit snapshots. It performs
//! no storage, I/O, allocation, clock reads, or hidden mutation.

const std = @import("std");
const caudex = @import("caudex");

pub const timer = @import("timer.zig");
pub const copy = @import("copy.zig");

test {
    _ = timer;
    _ = copy;
}

pub const contract_version: u32 = 7;

pub const Id = caudex.primitives.Id;
pub const Timestamp = caudex.primitives.Timestamp;
pub const Metric = caudex.training.Metric;
pub const Measurement = caudex.primitives.Measurement;
pub const Decimal = caudex.primitives.Decimal;
pub const canonical = caudex.canonical;

pub const metric_codes = struct {
    pub const repetitions = "repetitions";
    pub const load = "load";
    pub const rir = "rir";
    pub const rpe = "rpe";
    pub const distance = "distance";
    pub const duration = "duration";
};

/// Identifies host-owned workout data without defining an athlete repository.
pub const Scope = struct {
    host_scope_key: Id,
    athlete_id: ?Id = null,
};

/// A caller-supplied idempotency key and explicit time for one command.
pub const CommandMetadata = struct {
    command_id: Id,
    occurred_at: Timestamp,
};

pub const WorkoutStatus = enum {
    active,
    completed,
    cancelled,
    paused,
    abandoned,
};

pub const SetStatus = enum {
    open,
    completed,
    partial,
    failed,
    skipped,
};

pub const Extension = struct { namespace: []const u8, value: []const u8 };
pub const Annotations = struct {
    notes: ?[]const u8 = null,
    extensions: []const Extension = &.{},
};
pub const Side = enum { left, right, both };
pub const max_exercises_per_workout = 128;
pub const max_sets_per_exercise = 256;
pub const max_segments_per_set = 16;
pub const Segment = struct { actual_metrics: []const Metric };
/// Segments describe one effort. Only the parent actuals contribute to history.
pub const Effort = struct {
    side: ?Side = null,
    segments: []const Segment = &.{},
};
pub const GroupKind = enum { superset, circuit };
pub const Group = struct { id: Id, kind: GroupKind };

pub const TrackedSet = struct {
    group: ?Group = null,
    duplicated_from: ?Id = null,
    effort: ?Effort = null,
    id: Id,
    kind: Id,
    target_metrics: []const Metric = &.{},
    actual_metrics: []const Metric = &.{},
    status: SetStatus = .open,
    recorded_at: ?Timestamp = null,
};

pub const LoggedSet = TrackedSet;

pub const ExerciseMembership = struct {
    annotations: ?Annotations = null,
    substituted_from: ?Id = null,
    id: Id,
    exercise_id: Id,
    sets: []const LoggedSet = &.{},
};

pub const WorkoutOrigin = enum {
    manual,
    template,
    recommendation,
};

pub const PrescribedSet = struct {
    set_id: Id,
    kind: Id,
    target_metrics: []const Metric = &.{},
};

pub const PrescribedExercise = struct {
    membership_id: Id,
    exercise_id: Id,
    sets: []const PrescribedSet = &.{},
    notes: ?[]const u8 = null,
    tags: []const Id = &.{},
};

pub const RecommendationProvenance = struct {
    accepted_recommendation_id: Id,
    input_fingerprint: []const u8,
    result_fingerprint: []const u8,
    methodology_id: Id,
    methodology_version: []const u8,
    methodology_config_version: u32,
    methodology_state_revision: ?[]const u8 = null,
    methodology_state_fingerprint: ?[]const u8 = null,
    athlete_profile_id: ?[]const u8 = null,
    athlete_profile_revision: ?u64 = null,
    athlete_profile_fingerprint: ?[]const u8 = null,
    training_location_id: ?[]const u8 = null,
    effective_equipment_ids: []const []const u8 = &.{},
    available_minutes: ?u16 = null,
    hard_maximum_minutes: ?u16 = null,
    session_goal_id: ?[]const u8 = null,
    active_restriction_ids: []const []const u8 = &.{},
};

pub const TemplateProvenance = struct {
    template_id: Id,
    template_revision: u64,
};

pub const Provenance = union(enum) {
    recommendation: RecommendationProvenance,
    template: TemplateProvenance,
};

/// A semantic insertion point. Numeric persistence positions are private.
pub const ExerciseAnchor = union(enum) {
    beginning,
    end,
    before: Id,
    after: Id,
};

pub const SetAnchor = union(enum) {
    beginning,
    end,
    before: Id,
    after: Id,
};

pub const ExerciseAvailability = enum {
    active,
    archived,
};

/// Explicit catalog state supplied to deterministic exercise decisions.
pub const ExerciseCatalogEntry = struct {
    exercise_id: Id,
    availability: ExerciseAvailability,
};

/// Measured totals at the last lifecycle boundary. Ordinary rest is active time.
/// The checkpoint instant is started_at + elapsed_ms, at millisecond precision.
pub const WorkoutTiming = struct {
    elapsed_ms: u64,
    active_ms: u64,

    pub fn valid(self: WorkoutTiming, start: Timestamp, end: ?Timestamp) bool {
        if (self.active_ms > self.elapsed_ms or !validTimestamp(start)) return false;
        // Four-digit RFC 3339 years, including the largest possible offset.
        const latest: Timestamp = .{ .bytes = "9999-12-31T23:59:59.999-23:59" };
        if (end) |at| {
            if (!validTimestamp(at) or at.before(start)) return false;
            return self.elapsed_ms == span(start, at);
        }
        return self.elapsed_ms <= span(start, latest);
    }

    fn milliseconds(at: Timestamp) i64 {
        // Four-digit years keep both the product and any difference within i64.
        var result = at.unixSeconds() * 1000;
        if (at.bytes[19] == '.') {
            var place: i64 = 100;
            for (at.bytes[20..]) |digit| {
                if (place == 0 or !std.ascii.isDigit(digit)) break;
                result += (digit - '0') * place;
                place = @divTrunc(place, 10);
            }
        }
        return result;
    }

    fn span(start: Timestamp, at: Timestamp) u64 {
        return @intCast(milliseconds(at) - milliseconds(start));
    }

    fn advance(self: WorkoutTiming, start: Timestamp, at: Timestamp, paused: bool) ?WorkoutTiming {
        const elapsed = span(start, at);
        if (self.active_ms > self.elapsed_ms or elapsed < self.elapsed_ms) return null;
        // Nonnegative paused time is bounded by the new elapsed total.
        const inactive = self.elapsed_ms - self.active_ms;
        return .{ .elapsed_ms = elapsed, .active_ms = if (paused) self.active_ms else elapsed - inactive };
    }
};

/// Borrowed workout state returned by commands and queries.
pub const Workout = struct {
    annotations: ?Annotations = null,
    id: Id,
    scope: Scope,
    revision: u64,
    status: WorkoutStatus,
    started_at: Timestamp,
    completed_at: ?Timestamp = null,
    /// Absent when the pause history is unknown.
    timing: ?WorkoutTiming = null,
    exercises: []const ExerciseMembership = &.{},
    origin: WorkoutOrigin = .manual,
    provenance: ?Provenance = null,
    prescription: []const PrescribedExercise = &.{},
};

pub const StartWorkoutCommand = struct {
    metadata: CommandMetadata,
    scope: Scope,
    workout_id: Id,
    started_at: Timestamp,
};

pub const AddExerciseCommand = struct {
    metadata: CommandMetadata,
    scope: Scope,
    workout_id: Id,
    expected_revision: u64,
    membership_id: Id,
    exercise_id: Id,
    anchor: ExerciseAnchor,
};

pub const RemoveExerciseCommand = struct {
    metadata: CommandMetadata,
    scope: Scope,
    workout_id: Id,
    expected_revision: u64,
    membership_id: Id,
};

pub const ReorderExerciseCommand = struct {
    metadata: CommandMetadata,
    scope: Scope,
    workout_id: Id,
    expected_revision: u64,
    membership_id: Id,
    anchor: ExerciseAnchor,
};

pub const AddSetCommand = struct {
    group: ?Group = null,
    metadata: CommandMetadata,
    scope: Scope,
    workout_id: Id,
    expected_revision: u64,
    membership_id: Id,
    set_id: Id,
    kind: Id,
    target_metrics: []const Metric = &.{},
    anchor: SetAnchor,
};

pub const CompleteSetCommand = struct {
    effort: ?Effort = null,
    metadata: CommandMetadata,
    scope: Scope,
    workout_id: Id,
    expected_revision: u64,
    membership_id: Id,
    set_id: Id,
    actual_metrics: []const Metric,
    status: SetStatus = .completed,
    completed_at: Timestamp,
};

pub const SkipSetCommand = struct {
    metadata: CommandMetadata,
    scope: Scope,
    workout_id: Id,
    expected_revision: u64,
    membership_id: Id,
    set_id: Id,
    skipped_at: Timestamp,
};

pub const ReopenSetCommand = struct {
    metadata: CommandMetadata,
    scope: Scope,
    workout_id: Id,
    expected_revision: u64,
    membership_id: Id,
    set_id: Id,
};

pub const RemoveSetCommand = ReopenSetCommand;

pub const ReorderSetCommand = struct {
    metadata: CommandMetadata,
    scope: Scope,
    workout_id: Id,
    expected_revision: u64,
    membership_id: Id,
    set_id: Id,
    anchor: SetAnchor,
};

pub const LogSetCommand = CompleteSetCommand;

/// Completes an active workout even when it has no exercises or completed sets.
pub const CompleteWorkoutCommand = struct {
    metadata: CommandMetadata,
    scope: Scope,
    workout_id: Id,
    expected_revision: u64,
    completed_at: Timestamp,
};

pub const CancelWorkoutCommand = struct {
    metadata: CommandMetadata,
    scope: Scope,
    workout_id: Id,
    expected_revision: u64,
    cancelled_at: Timestamp,
};

pub const EndWorkoutCommand = union(enum) {
    complete: CompleteWorkoutCommand,
    cancel: CancelWorkoutCommand,
};

pub const SessionCommand = struct {
    metadata: CommandMetadata,
    scope: Scope,
    workout_id: Id,
    expected_revision: u64,
};

pub const SwapExerciseCommand = struct {
    metadata: CommandMetadata,
    scope: Scope,
    workout_id: Id,
    expected_revision: u64,
    membership_id: Id,
    exercise_id: Id,
};

pub const DuplicateSetCommand = struct {
    metadata: CommandMetadata,
    scope: Scope,
    workout_id: Id,
    expected_revision: u64,
    membership_id: Id,
    set_id: Id,
    new_set_id: Id,
    anchor: SetAnchor,
};

pub const ReviseSetCommand = struct {
    metadata: CommandMetadata,
    scope: Scope,
    workout_id: Id,
    expected_revision: u64,
    membership_id: Id,
    set_id: Id,
    kind: Id,
    target_metrics: []const Metric = &.{},
    group: ?Group = null,
};

pub const AnnotateCommand = struct {
    metadata: CommandMetadata,
    scope: Scope,
    workout_id: Id,
    expected_revision: u64,
    membership_id: ?Id = null,
    annotations: Annotations,
};

pub const Command = union(enum) {
    pause_workout: SessionCommand,
    resume_workout: SessionCommand,
    abandon_workout: SessionCommand,
    swap_exercise: SwapExerciseCommand,
    duplicate_set: DuplicateSetCommand,
    revise_set: ReviseSetCommand,
    annotate: AnnotateCommand,
    start_workout: StartWorkoutCommand,
    add_exercise: AddExerciseCommand,
    remove_exercise: RemoveExerciseCommand,
    reorder_exercise: ReorderExerciseCommand,
    add_set: AddSetCommand,
    log_set: LogSetCommand,
    complete_set: CompleteSetCommand,
    skip_set: SkipSetCommand,
    reopen_set: ReopenSetCommand,
    remove_set: RemoveSetCommand,
    reorder_set: ReorderSetCommand,
    complete_workout: CompleteWorkoutCommand,
    cancel_workout: CancelWorkoutCommand,
};

pub const IssueCategory = enum {
    validation,
    not_found,
    conflict,
};

pub const IssueSeverity = enum {
    warning,
    @"error",
};

/// A stable machine-readable expected outcome. Runtime and adapter failures are
/// returned separately by the implementation executing the contract.
pub const Issue = struct {
    code: []const u8,
    category: IssueCategory,
    severity: IssueSeverity,
    path: ?[]const u8 = null,
    message: []const u8,
    related_ids: []const Id = &.{},
};

pub const ManagedExercise = struct {
    host_scope_key: Id,
    exercise: caudex.canonical.Exercise,
    revision: u64,
    availability: ExerciseAvailability,
    updated_at: Timestamp,
};

pub const CatalogSnapshot = struct {
    exercises: []const ManagedExercise = &.{},
};

pub const CreateExerciseCommand = struct {
    metadata: CommandMetadata,
    host_scope_key: Id,
    exercise: caudex.canonical.Exercise,
};

pub const EditExerciseCommand = struct {
    metadata: CommandMetadata,
    host_scope_key: Id,
    exercise: caudex.canonical.Exercise,
    expected_revision: u64,
};

pub const ChangeExerciseAvailabilityCommand = struct {
    metadata: CommandMetadata,
    host_scope_key: Id,
    exercise_id: Id,
    expected_revision: u64,
};

pub const CatalogCommand = union(enum) {
    create: CreateExerciseCommand,
    edit: EditExerciseCommand,
    archive: ChangeExerciseAvailabilityCommand,
    restore: ChangeExerciseAvailabilityCommand,
};

pub const AcceptedCatalogCommand = struct {
    command_id: Id,
    disposition: CommandDisposition,
    exercise: ManagedExercise,
};

pub const CatalogCommandResult = union(enum) {
    accepted: AcceptedCatalogCommand,
    rejected: RejectedCommand,
};

pub const ReadExerciseQuery = struct {
    host_scope_key: Id,
    exercise_id: Id,
};

pub const ReadExerciseResult = union(enum) {
    found: ManagedExercise,
    not_found: Issue,
};

pub const SearchExercisesQuery = struct {
    host_scope_key: Id,
    text: []const u8,
    max_results: u16,
    include_archived: bool = false,
};

pub const ListExercisesQuery = struct {
    host_scope_key: Id,
    max_results: u16,
    include_archived: bool = false,
};

pub const SearchExercisesResult = union(enum) {
    found: []const ManagedExercise,
    rejected: Issue,
};

pub const ListExercisesResult = SearchExercisesResult;

pub const issue_codes = struct {
    pub const workout_limit_exceeded = "tracking.workout_limit_exceeded";
    pub const invalid_annotations = "tracking.invalid_annotations";
    pub const invalid_identifier = "tracking.invalid_identifier";
    pub const invalid_timestamp = "tracking.invalid_timestamp";
    pub const invalid_timestamp_order = "tracking.invalid_timestamp_order";
    pub const workout_id_conflict = "tracking.workout_id_conflict";
    pub const workout_not_found = "tracking.workout_not_found";
    pub const revision_conflict = "tracking.revision_conflict";
    pub const command_payload_conflict = "tracking.command_payload_conflict";
    pub const short_workout_completed = "tracking.short_workout_completed";
    pub const workout_not_active = "tracking.workout_not_active";
    pub const exercise_not_found = "tracking.exercise_not_found";
    pub const exercise_archived = "tracking.exercise_archived";
    pub const membership_id_conflict = "tracking.membership_id_conflict";
    pub const membership_not_found = "tracking.membership_not_found";
    pub const invalid_exercise_anchor = "tracking.invalid_exercise_anchor";
    pub const set_id_conflict = "tracking.set_id_conflict";
    pub const set_not_found = "tracking.set_not_found";
    pub const invalid_set_anchor = "tracking.invalid_set_anchor";
    pub const invalid_set_transition = "tracking.invalid_set_transition";
    pub const invalid_metric = "tracking.invalid_metric";
    pub const catalog_exercise_exists = "catalog.exercise_exists";
    pub const catalog_exercise_not_found = "catalog.exercise_not_found";
    pub const catalog_revision_conflict = "catalog.revision_conflict";
    pub const catalog_invalid_exercise = "catalog.invalid_exercise";
    pub const catalog_invalid_transition = "catalog.invalid_transition";
    pub const catalog_invalid_query = "catalog.invalid_query";
    pub const history_invalid_query = "history.invalid_query";
    pub const history_not_completed = "history.workout_not_completed";
    pub const correction_invalid_transition = "history.correction_invalid_transition";
};

pub const CommandDisposition = enum {
    /// The command produced a new accepted state transition.
    applied,
    /// The command ID and payload matched a previously accepted command.
    replayed,
};

pub const AcceptedCommand = struct {
    command_id: Id,
    disposition: CommandDisposition,
    workout: Workout,
    issues: []const Issue = &.{},
};

pub const RejectedCommand = struct {
    command_id: Id,
    issues: []const Issue,
};

pub const CommandResult = union(enum) {
    accepted: AcceptedCommand,
    rejected: RejectedCommand,
};

pub const ReadWorkoutQuery = struct {
    scope: Scope,
    workout_id: Id,
};

pub const ReadWorkoutResult = union(enum) {
    found: Workout,
    not_found: Issue,
};

pub const ListActiveWorkoutsQuery = struct {
    scope: Scope,
    max_results: u16,
};

pub const HistoryCursor = struct {
    completed_at: Timestamp,
    workout_id: Id,
};

/// Bounded chronological completed-workout history. `after` is exclusive.
pub const HistoryQuery = struct {
    scope: Scope,
    from: ?Timestamp = null,
    through: ?Timestamp = null,
    exercise_id: ?Id = null,
    max_results: u16,
    after: ?HistoryCursor = null,
};

pub const HistoryPage = struct {
    workouts: []const Workout,
    next: ?HistoryCursor = null,
};

pub const LastPerformanceQuery = struct {
    scope: Scope,
    exercise_id: Id,
};

pub const LastPerformanceResult = union(enum) {
    found: Workout,
    not_found: Issue,
};

/// Audited, revision-checked replacement of a completed historical set.
pub const CorrectSetCommand = struct {
    metadata: CommandMetadata,
    scope: Scope,
    workout_id: Id,
    expected_revision: u64,
    membership_id: Id,
    set_id: Id,
    actual_metrics: []const Metric,
    status: SetStatus = .completed,
    completed_at: Timestamp,
};

pub const AcceptedCorrection = struct {
    command_id: Id,
    disposition: CommandDisposition,
    workout: Workout,
};

pub const CorrectionResult = union(enum) {
    accepted: AcceptedCorrection,
    rejected: RejectedCommand,
};

/// Makes zero, one, or multiple active workouts explicit so hosts never guess.
pub const ActiveWorkoutSelection = union(enum) {
    none,
    one: Workout,
    ambiguous: []const Workout,
};

pub const Query = union(enum) {
    read_workout: ReadWorkoutQuery,
    list_active_workouts: ListActiveWorkoutsQuery,
};

/// A host-persisted receipt supplied explicitly for deterministic retry checks.
pub const StartReceipt = struct {
    command: StartWorkoutCommand,
    accepted: AcceptedCommand,
};

/// Complete borrowed state visible to the minimal lifecycle calculations.
pub const LifecycleSnapshot = struct {
    workouts: []const Workout = &.{},
    start_receipts: []const StartReceipt = &.{},
    exercise_catalog: []const ExerciseCatalogEntry = &.{},
};

pub const DecisionError = error{
    IssueBufferTooSmall,
    ExerciseBufferTooSmall,
    SetBufferTooSmall,
    RevisionOverflow,
};
pub const QueryError = error{OutputBufferTooSmall};

pub const BatchWorkspace = struct {
    workouts: []Workout,
    start_receipts: []StartReceipt,
    exercises: []ExerciseMembership,
    sets: []TrackedSet,
    issues: []Issue,
    outcomes: []AcceptedCommand,
};

pub const AcceptedBatch = struct {
    snapshot: LifecycleSnapshot,
    applied_commands: u16,
    outcomes: []const AcceptedCommand,
};

pub const BatchResult = union(enum) {
    accepted: AcceptedBatch,
    rejected: RejectedCommand,
};

pub const BatchError = DecisionError || error{
    EmptyBatch,
    BatchLimitExceeded,
    WorkoutBufferTooSmall,
    ReceiptBufferTooSmall,
    OutcomeBufferTooSmall,
};

pub const max_batch_commands: usize = 128;

/// Applies a bounded sequence as one all-or-nothing state proposal.
///
/// Workspace may be modified on rejection, but the returned rejected result
/// never exposes it and the supplied snapshot is never mutated. Hosts persist
/// only an accepted snapshot.
pub fn applyAtomicBatch(
    snapshot: LifecycleSnapshot,
    commands: []const Command,
    workspace: BatchWorkspace,
) BatchError!BatchResult {
    if (commands.len == 0) return error.EmptyBatch;
    if (commands.len > max_batch_commands) return error.BatchLimitExceeded;
    if (workspace.workouts.len < snapshot.workouts.len + countStarts(commands))
        return error.WorkoutBufferTooSmall;
    if (workspace.start_receipts.len < snapshot.start_receipts.len + countStarts(commands))
        return error.ReceiptBufferTooSmall;
    if (workspace.issues.len < commands.len) return error.IssueBufferTooSmall;
    if (workspace.outcomes.len < commands.len) return error.OutcomeBufferTooSmall;

    @memcpy(workspace.workouts[0..snapshot.workouts.len], snapshot.workouts);
    @memcpy(workspace.start_receipts[0..snapshot.start_receipts.len], snapshot.start_receipts);
    var workout_len = snapshot.workouts.len;
    var receipt_len = snapshot.start_receipts.len;
    var exercise_offset: usize = 0;
    var set_offset: usize = 0;

    for (commands, 0..) |command, command_index| {
        const current: LifecycleSnapshot = .{
            .workouts = workspace.workouts[0..workout_len],
            .start_receipts = workspace.start_receipts[0..receipt_len],
            .exercise_catalog = snapshot.exercise_catalog,
        };
        const result = try applyCommand(
            current,
            command,
            workspace.exercises[exercise_offset..],
            workspace.sets[set_offset..],
            workspace.issues[command_index .. command_index + 1],
        );
        switch (result) {
            .rejected => |rejected| return .{ .rejected = rejected },
            .accepted => |accepted| {
                workspace.outcomes[command_index] = accepted;
                const existing = findWorkoutIndex(
                    workspace.workouts[0..workout_len],
                    accepted.workout.scope,
                    accepted.workout.id,
                );
                if (existing) |index| {
                    // A start receipt describes the original outcome, never a rollback.
                    if (accepted.disposition == .applied) workspace.workouts[index] = accepted.workout;
                } else {
                    workspace.workouts[workout_len] = accepted.workout;
                    workout_len += 1;
                }
                if (std.meta.activeTag(command) == .start_workout and accepted.disposition == .applied) {
                    workspace.start_receipts[receipt_len] = .{
                        .command = command.start_workout,
                        .accepted = accepted,
                    };
                    receipt_len += 1;
                }
                if (commandWritesExercises(command)) {
                    exercise_offset = try checkedAdvance(
                        exercise_offset,
                        accepted.workout.exercises.len,
                        workspace.exercises.len,
                        .exercise,
                    );
                }
                if (setCommandMembershipId(command)) |membership_id| {
                    for (accepted.workout.exercises) |membership| {
                        if (!membership.id.eql(membership_id)) continue;
                        set_offset = try checkedAdvance(
                            set_offset,
                            membership.sets.len,
                            workspace.sets.len,
                            .set,
                        );
                        break;
                    }
                }
            },
        }
    }
    return .{ .accepted = .{
        .snapshot = .{
            .workouts = workspace.workouts[0..workout_len],
            .start_receipts = workspace.start_receipts[0..receipt_len],
            .exercise_catalog = snapshot.exercise_catalog,
        },
        .applied_commands = @intCast(commands.len),
        .outcomes = workspace.outcomes[0..commands.len],
    } };
}

pub fn applyCommand(snapshot: LifecycleSnapshot, command: Command, exercises: []ExerciseMembership, sets: []TrackedSet, issues: []Issue) DecisionError!CommandResult {
    return switch (command) {
        .pause_workout, .resume_workout, .abandon_workout, .swap_exercise, .annotate => applySessionEdit(snapshot, command, exercises, issues),
        .duplicate_set => |value| applySetCommand(snapshot, .{ .duplicate = value }, exercises, sets, issues),
        .revise_set => |value| applySetCommand(snapshot, .{ .revise = value }, exercises, sets, issues),
        .start_workout => |value| startWorkout(snapshot, value, issues),
        .add_exercise => |value| addExercise(snapshot, value, exercises, issues),
        .remove_exercise => |value| removeExercise(snapshot, value, exercises, issues),
        .reorder_exercise => |value| reorderExercise(snapshot, value, exercises, issues),
        .add_set => |value| addSet(snapshot, value, exercises, sets, issues),
        .log_set => |value| logSet(snapshot, value, exercises, sets, issues),
        .complete_set => |value| completeSet(snapshot, value, exercises, sets, issues),
        .skip_set => |value| skipSet(snapshot, value, exercises, sets, issues),
        .reopen_set => |value| reopenSet(snapshot, value, exercises, sets, issues),
        .remove_set => |value| removeSet(snapshot, value, exercises, sets, issues),
        .reorder_set => |value| reorderSet(snapshot, value, exercises, sets, issues),
        .complete_workout => |value| endWorkout(snapshot, .{ .complete = value }, issues),
        .cancel_workout => |value| endWorkout(snapshot, .{ .cancel = value }, issues),
    };
}

fn countStarts(commands: []const Command) usize {
    var count: usize = 0;
    for (commands) |command| if (std.meta.activeTag(command) == .start_workout) {
        count += 1;
    };
    return count;
}

fn commandWritesExercises(command: Command) bool {
    return switch (command) {
        .annotate => |value| value.membership_id != null,
        .swap_exercise,
        .duplicate_set,
        .revise_set,
        .add_exercise,
        .remove_exercise,
        .reorder_exercise,
        .add_set,
        .log_set,
        .complete_set,
        .skip_set,
        .reopen_set,
        .remove_set,
        .reorder_set,
        => true,
        else => false,
    };
}

const BufferKind = enum { exercise, set };

fn checkedAdvance(current: usize, amount: usize, capacity: usize, kind: BufferKind) DecisionError!usize {
    const next = std.math.add(usize, current, amount) catch return bufferError(kind);
    if (next > capacity) return bufferError(kind);
    return next;
}

fn bufferError(kind: BufferKind) DecisionError {
    return switch (kind) {
        .exercise => error.ExerciseBufferTooSmall,
        .set => error.SetBufferTooSmall,
    };
}

fn findWorkoutIndex(workouts: []const Workout, scope: Scope, id: Id) ?usize {
    for (workouts, 0..) |workout, index| {
        if (workout.id.eql(id) and scopesEqual(workout.scope, scope)) return index;
    }
    return null;
}

fn setCommandMembershipId(command: Command) ?Id {
    return switch (command) {
        .duplicate_set => |value| value.membership_id,
        .revise_set => |value| value.membership_id,
        .add_set => |value| value.membership_id,
        .log_set => |value| value.membership_id,
        .complete_set => |value| value.membership_id,
        .skip_set => |value| value.membership_id,
        .reopen_set => |value| value.membership_id,
        .remove_set => |value| value.membership_id,
        .reorder_set => |value| value.membership_id,
        else => null,
    };
}

/// Proposes a new active workout or returns a structured rejection.
///
/// The function does not allocate, mutate the snapshot, persist a receipt, or
/// obtain IDs or timestamps. The host decides whether to accept and store the
/// returned value and receipt.
pub fn startWorkout(
    snapshot: LifecycleSnapshot,
    command: StartWorkoutCommand,
    issue_storage: []Issue,
) DecisionError!CommandResult {
    if (!validId(command.metadata.command_id) or
        !validId(command.scope.host_scope_key) or
        (command.scope.athlete_id != null and
            !validId(command.scope.athlete_id.?)) or
        !validId(command.workout_id))
    {
        return reject(
            command.metadata.command_id,
            issue_storage,
            .{
                .code = issue_codes.invalid_identifier,
                .category = .validation,
                .severity = .@"error",
                .message = "A tracking identifier is invalid.",
            },
        );
    }
    if (!validTimestamp(command.metadata.occurred_at) or
        !validTimestamp(command.started_at))
    {
        return reject(
            command.metadata.command_id,
            issue_storage,
            .{
                .code = issue_codes.invalid_timestamp,
                .category = .validation,
                .severity = .@"error",
                .message = "A command timestamp is not valid RFC 3339.",
            },
        );
    }

    for (snapshot.start_receipts) |receipt| {
        if (!receipt.command.metadata.command_id.eql(command.metadata.command_id))
            continue;
        const original = receipt.accepted;
        if (!startCommandsEqual(receipt.command, command) or
            !original.command_id.eql(command.metadata.command_id) or
            !original.workout.id.eql(command.workout_id) or
            !scopesEqual(original.workout.scope, command.scope) or
            !timestampsEqual(original.workout.started_at, command.started_at))
        {
            return reject(
                command.metadata.command_id,
                issue_storage,
                .{
                    .code = issue_codes.command_payload_conflict,
                    .category = .conflict,
                    .severity = .@"error",
                    .message = "The command ID was already used with another payload.",
                },
            );
        }
        var replayed = receipt.accepted;
        replayed.disposition = .replayed;
        return .{ .accepted = replayed };
    }

    for (snapshot.workouts) |workout| {
        if (workout.id.eql(command.workout_id)) {
            return reject(
                command.metadata.command_id,
                issue_storage,
                .{
                    .code = issue_codes.workout_id_conflict,
                    .category = .conflict,
                    .severity = .@"error",
                    .message = "The workout ID already exists.",
                },
            );
        }
    }

    return .{ .accepted = .{
        .command_id = command.metadata.command_id,
        .disposition = .applied,
        .workout = .{
            .id = command.workout_id,
            .scope = command.scope,
            .revision = 1,
            .status = .active,
            .started_at = command.started_at,
            .timing = .{ .elapsed_ms = 0, .active_ms = 0 },
        },
    } };
}

/// Proposes completion or cancellation of an active workout.
pub fn endWorkout(
    snapshot: LifecycleSnapshot,
    command: EndWorkoutCommand,
    issue_storage: []Issue,
) DecisionError!CommandResult {
    const metadata, const scope, const workout_id, const expected_revision, const ended_at = switch (command) {
        .complete => |value| .{ value.metadata, value.scope, value.workout_id, value.expected_revision, value.completed_at },
        .cancel => |value| .{ value.metadata, value.scope, value.workout_id, value.expected_revision, value.cancelled_at },
    };
    if (!validId(metadata.command_id) or !validId(scope.host_scope_key) or
        (scope.athlete_id != null and !validId(scope.athlete_id.?)) or
        !validId(workout_id))
        return reject(metadata.command_id, issue_storage, invalidIdIssue());
    if (!validTimestamp(metadata.occurred_at) or !validTimestamp(ended_at))
        return reject(metadata.command_id, issue_storage, .{
            .code = issue_codes.invalid_timestamp,
            .category = .validation,
            .severity = .@"error",
            .message = "A command timestamp is not valid RFC 3339.",
        });
    const workout = findWorkout(snapshot, scope, workout_id) orelse
        return reject(metadata.command_id, issue_storage, .{
            .code = issue_codes.workout_not_found,
            .category = .not_found,
            .severity = .@"error",
            .message = "No workout matched the requested scope and ID.",
        });
    if (workout.status != .active)
        return reject(metadata.command_id, issue_storage, .{
            .code = issue_codes.workout_not_active,
            .category = .conflict,
            .severity = .@"error",
            .message = "Only an active workout can be finished or cancelled.",
        });
    if (workout.revision != expected_revision)
        return reject(metadata.command_id, issue_storage, .{
            .code = issue_codes.revision_conflict,
            .category = .conflict,
            .severity = .@"error",
            .message = "The expected workout revision does not match.",
        });
    if (!validTimestamp(workout.started_at) or ended_at.before(workout.started_at))
        return reject(metadata.command_id, issue_storage, .{
            .code = issue_codes.invalid_timestamp_order,
            .category = .validation,
            .severity = .@"error",
            .message = "The workout end time precedes its start time.",
        });
    var timing = workout.timing;
    if (timing) |previous| {
        timing = previous.advance(workout.started_at, ended_at, false) orelse
            return reject(metadata.command_id, issue_storage, timingOrderIssue());
    }
    var issues: []const Issue = &.{};
    if (switch (command) {
        .complete => workoutIsShort(workout),
        .cancel => false,
    }) {
        if (issue_storage.len == 0) return error.IssueBufferTooSmall;
        issue_storage[0] = .{
            .code = issue_codes.short_workout_completed,
            .category = .validation,
            .severity = .warning,
            .message = "The workout completed with partial or no logged work.",
        };
        issues = issue_storage[0..1];
    }
    return .{ .accepted = .{
        .command_id = metadata.command_id,
        .disposition = .applied,
        .workout = .{
            .id = workout.id,
            .scope = workout.scope,
            .revision = std.math.add(u64, workout.revision, 1) catch return error.RevisionOverflow,
            .status = switch (command) {
                .complete => .completed,
                .cancel => .cancelled,
            },
            .started_at = workout.started_at,
            .completed_at = ended_at,
            .timing = timing,
            .exercises = workout.exercises,
            .annotations = workout.annotations,
            .origin = workout.origin,
            .provenance = workout.provenance,
            .prescription = workout.prescription,
        },
        .issues = issues,
    } };
}

fn workoutIsShort(workout: Workout) bool {
    if (workout.exercises.len == 0) return true;
    for (workout.exercises) |exercise| {
        if (exercise.sets.len == 0) return true;
        for (exercise.sets) |set| if (set.status == .open) return true;
    }
    return false;
}

/// Applies one exercise-catalog transition without allocation or persistence.
pub fn applyCatalogCommand(
    snapshot: CatalogSnapshot,
    command: CatalogCommand,
    issue_storage: []Issue,
) DecisionError!CatalogCommandResult {
    const metadata, const host_scope_key = switch (command) {
        inline else => |value| .{ value.metadata, value.host_scope_key },
    };
    if (!validId(metadata.command_id) or !validId(host_scope_key))
        return catalogReject(metadata.command_id, issue_storage, invalidIdIssue());
    if (!validTimestamp(metadata.occurred_at))
        return catalogReject(metadata.command_id, issue_storage, .{
            .code = issue_codes.invalid_timestamp,
            .category = .validation,
            .severity = .@"error",
            .message = "A catalog command timestamp is invalid.",
        });
    switch (command) {
        .create => |create| {
            if (!validCanonicalExercise(create.exercise))
                return catalogReject(metadata.command_id, issue_storage, invalidCatalogExerciseIssue());
            if (findManagedExercise(snapshot, host_scope_key, create.exercise.id) != null)
                return catalogReject(metadata.command_id, issue_storage, .{
                    .code = issue_codes.catalog_exercise_exists,
                    .category = .conflict,
                    .severity = .@"error",
                    .message = "The exercise ID already exists in this scope.",
                });
            return .{ .accepted = .{
                .command_id = metadata.command_id,
                .disposition = .applied,
                .exercise = .{ .host_scope_key = host_scope_key, .exercise = create.exercise, .revision = 1, .availability = .active, .updated_at = metadata.occurred_at },
            } };
        },
        .edit => |edit| return changeManagedExercise(snapshot, metadata, host_scope_key, edit.exercise.id, edit.expected_revision, .edit, edit.exercise, issue_storage),
        .archive => |change| return changeManagedExercise(snapshot, metadata, host_scope_key, change.exercise_id.bytes, change.expected_revision, .archive, null, issue_storage),
        .restore => |change| return changeManagedExercise(snapshot, metadata, host_scope_key, change.exercise_id.bytes, change.expected_revision, .restore, null, issue_storage),
    }
}

const CatalogChange = enum { edit, archive, restore };

fn changeManagedExercise(snapshot: CatalogSnapshot, metadata: CommandMetadata, scope: Id, exercise_id: []const u8, expected_revision: u64, change: CatalogChange, replacement: ?caudex.canonical.Exercise, issues: []Issue) DecisionError!CatalogCommandResult {
    if (Id.parse(exercise_id) catch null == null or (replacement != null and !validCanonicalExercise(replacement.?)))
        return catalogReject(metadata.command_id, issues, invalidCatalogExerciseIssue());
    const current = findManagedExercise(snapshot, scope, exercise_id) orelse
        return catalogReject(metadata.command_id, issues, .{ .code = issue_codes.catalog_exercise_not_found, .category = .not_found, .severity = .@"error", .message = "The exercise does not exist in this scope." });
    if (current.revision != expected_revision)
        return catalogReject(metadata.command_id, issues, .{ .code = issue_codes.catalog_revision_conflict, .category = .conflict, .severity = .@"error", .message = "The expected exercise revision does not match." });
    const availability: ExerciseAvailability = switch (change) {
        .edit => current.availability,
        .archive => if (current.availability == .active) .archived else return catalogReject(metadata.command_id, issues, catalogTransitionIssue()),
        .restore => if (current.availability == .archived) .active else return catalogReject(metadata.command_id, issues, catalogTransitionIssue()),
    };
    return .{ .accepted = .{
        .command_id = metadata.command_id,
        .disposition = .applied,
        .exercise = .{
            .host_scope_key = current.host_scope_key,
            .exercise = replacement orelse current.exercise,
            .revision = std.math.add(u64, current.revision, 1) catch return error.RevisionOverflow,
            .availability = availability,
            .updated_at = metadata.occurred_at,
        },
    } };
}

pub fn readManagedExercise(snapshot: CatalogSnapshot, query: ReadExerciseQuery) ReadExerciseResult {
    if (findManagedExercise(snapshot, query.host_scope_key, query.exercise_id.bytes)) |exercise| return .{ .found = exercise };
    return .{ .not_found = .{ .code = issue_codes.catalog_exercise_not_found, .category = .not_found, .severity = .@"error", .message = "The exercise does not exist in this scope." } };
}

fn findManagedExercise(snapshot: CatalogSnapshot, scope: Id, exercise_id: []const u8) ?ManagedExercise {
    for (snapshot.exercises) |exercise| if (exercise.host_scope_key.eql(scope) and std.mem.eql(u8, exercise.exercise.id, exercise_id)) return exercise;
    return null;
}

fn validCanonicalExercise(exercise: caudex.canonical.Exercise) bool {
    if (Id.parse(exercise.id) catch null == null) return false;
    if (exercise.name) |name| if (!validCatalogText(name)) return false;
    for (exercise.equipmentIds, 0..) |value, index| if (!validUniqueId(exercise.equipmentIds, value, index)) return false;
    for (exercise.movementTags, 0..) |value, index| if (!validUniqueId(exercise.movementTags, value, index)) return false;
    for (exercise.aliases, 0..) |value, index| {
        if (!validCatalogText(value)) return false;
        for (exercise.aliases[0..index]) |prior| if (std.mem.eql(u8, prior, value)) return false;
    }
    if (exercise.muscleContributions.len > caudex.training.max_muscles) return false;
    for (exercise.muscleContributions, 0..) |contribution, index| {
        if (Id.parse(contribution.muscleId) catch null == null) return false;
        for (exercise.muscleContributions[0..index]) |prior| if (std.mem.eql(u8, prior.muscleId, contribution.muscleId)) return false;
        if (contribution.weight) |weight| _ = Decimal.parse(weight) catch return false;
    }
    if (exercise.knowledge) |knowledge| {
        if (!caudex.training.validKnowledge(.{ .id = .{ .bytes = exercise.id }, .knowledge = knowledge })) return false;
        for (knowledge.movementPatterns, 0..) |value, index| if (!validUniqueId(knowledge.movementPatterns, value, index)) return false;
        for (knowledge.restrictionTags, 0..) |value, index| if (!validUniqueId(knowledge.restrictionTags, value, index)) return false;
    }
    return true;
}

fn validUniqueId(values: []const []const u8, value: []const u8, index: usize) bool {
    if (Id.parse(value) catch null == null) return false;
    for (values[0..index]) |prior| if (std.mem.eql(u8, prior, value)) return false;
    return true;
}

fn validCatalogText(value: []const u8) bool {
    return value.len > 0 and value.len <= 200 and std.unicode.utf8ValidateSlice(value);
}

fn catalogReject(command_id: Id, storage: []Issue, issue: Issue) DecisionError!CatalogCommandResult {
    if (storage.len == 0) return error.IssueBufferTooSmall;
    storage[0] = issue;
    return .{ .rejected = .{ .command_id = command_id, .issues = storage[0..1] } };
}

fn invalidCatalogExerciseIssue() Issue {
    return .{ .code = issue_codes.catalog_invalid_exercise, .category = .validation, .severity = .@"error", .message = "The exercise contains invalid or duplicate engine fields." };
}

fn catalogTransitionIssue() Issue {
    return .{ .code = issue_codes.catalog_invalid_transition, .category = .conflict, .severity = .@"error", .message = "The exercise is already in the requested availability state." };
}

/// Proposes adding one catalog exercise at a semantic anchor.
pub fn addExercise(
    snapshot: LifecycleSnapshot,
    command: AddExerciseCommand,
    exercise_storage: []ExerciseMembership,
    issue_storage: []Issue,
) DecisionError!CommandResult {
    const workout = switch (try validateWorkoutCommand(
        .active,
        snapshot,
        command.metadata,
        command.scope,
        command.workout_id,
        command.expected_revision,
        issue_storage,
    )) {
        .ready => |value| value,
        .rejected => |result| return result,
    };
    if (!validId(command.membership_id) or !validId(command.exercise_id) or
        !validAnchor(command.anchor))
    {
        return reject(command.metadata.command_id, issue_storage, .{
            .code = issue_codes.invalid_identifier,
            .category = .validation,
            .severity = .@"error",
            .message = "A tracking identifier is invalid.",
        });
    }
    for (workout.exercises) |membership| {
        if (membership.id.eql(command.membership_id)) {
            return reject(command.metadata.command_id, issue_storage, .{
                .code = issue_codes.membership_id_conflict,
                .category = .conflict,
                .severity = .@"error",
                .message = "The exercise membership ID already exists.",
            });
        }
    }
    const catalog_entry = findCatalogEntry(snapshot, command.exercise_id) orelse
        return reject(command.metadata.command_id, issue_storage, .{
            .code = issue_codes.exercise_not_found,
            .category = .not_found,
            .severity = .@"error",
            .message = "The exercise does not exist in the supplied catalog.",
        });
    if (catalog_entry.availability == .archived) {
        return reject(command.metadata.command_id, issue_storage, .{
            .code = issue_codes.exercise_archived,
            .category = .conflict,
            .severity = .@"error",
            .message = "The exercise is archived and cannot be added.",
        });
    }
    if (workout.exercises.len >= max_exercises_per_workout)
        return reject(command.metadata.command_id, issue_storage, workoutLimitIssue());
    const insertion = resolveAnchor(workout.exercises, command.anchor, null) orelse
        return reject(command.metadata.command_id, issue_storage, .{
            .code = issue_codes.invalid_exercise_anchor,
            .category = .not_found,
            .severity = .@"error",
            .message = "The exercise anchor does not match a membership.",
        });
    if (exercise_storage.len < workout.exercises.len + 1)
        return error.ExerciseBufferTooSmall;
    @memcpy(exercise_storage[0..insertion], workout.exercises[0..insertion]);
    exercise_storage[insertion] = .{
        .id = command.membership_id,
        .exercise_id = command.exercise_id,
    };
    @memcpy(
        exercise_storage[insertion + 1 .. workout.exercises.len + 1],
        workout.exercises[insertion..],
    );
    return acceptExerciseChange(
        command.metadata.command_id,
        workout,
        exercise_storage[0 .. workout.exercises.len + 1],
    );
}

/// Proposes removing one exercise membership while preserving relative order.
pub fn removeExercise(
    snapshot: LifecycleSnapshot,
    command: RemoveExerciseCommand,
    exercise_storage: []ExerciseMembership,
    issue_storage: []Issue,
) DecisionError!CommandResult {
    const workout = switch (try validateWorkoutCommand(
        .active,
        snapshot,
        command.metadata,
        command.scope,
        command.workout_id,
        command.expected_revision,
        issue_storage,
    )) {
        .ready => |value| value,
        .rejected => |result| return result,
    };
    if (!validId(command.membership_id)) {
        return reject(command.metadata.command_id, issue_storage, .{
            .code = issue_codes.invalid_identifier,
            .category = .validation,
            .severity = .@"error",
            .message = "A tracking identifier is invalid.",
        });
    }
    const removed = findMembership(workout.exercises, command.membership_id) orelse
        return reject(command.metadata.command_id, issue_storage, .{
            .code = issue_codes.membership_not_found,
            .category = .not_found,
            .severity = .@"error",
            .message = "The exercise membership does not exist.",
        });
    if (exercise_storage.len < workout.exercises.len - 1)
        return error.ExerciseBufferTooSmall;
    @memcpy(exercise_storage[0..removed], workout.exercises[0..removed]);
    @memcpy(
        exercise_storage[removed .. workout.exercises.len - 1],
        workout.exercises[removed + 1 ..],
    );
    return acceptExerciseChange(
        command.metadata.command_id,
        workout,
        exercise_storage[0 .. workout.exercises.len - 1],
    );
}

/// Proposes moving one membership to a semantic anchor.
pub fn reorderExercise(
    snapshot: LifecycleSnapshot,
    command: ReorderExerciseCommand,
    exercise_storage: []ExerciseMembership,
    issue_storage: []Issue,
) DecisionError!CommandResult {
    const workout = switch (try validateWorkoutCommand(
        .active,
        snapshot,
        command.metadata,
        command.scope,
        command.workout_id,
        command.expected_revision,
        issue_storage,
    )) {
        .ready => |value| value,
        .rejected => |result| return result,
    };
    if (!validId(command.membership_id) or !validAnchor(command.anchor)) {
        return reject(command.metadata.command_id, issue_storage, .{
            .code = issue_codes.invalid_identifier,
            .category = .validation,
            .severity = .@"error",
            .message = "A tracking identifier is invalid.",
        });
    }
    const moved = findMembership(workout.exercises, command.membership_id) orelse
        return reject(command.metadata.command_id, issue_storage, .{
            .code = issue_codes.membership_not_found,
            .category = .not_found,
            .severity = .@"error",
            .message = "The exercise membership does not exist.",
        });
    const destination = resolveAnchor(
        workout.exercises,
        command.anchor,
        command.membership_id,
    ) orelse
        return reject(command.metadata.command_id, issue_storage, .{
            .code = issue_codes.invalid_exercise_anchor,
            .category = .not_found,
            .severity = .@"error",
            .message = "The exercise anchor does not match another membership.",
        });
    if (exercise_storage.len < workout.exercises.len)
        return error.ExerciseBufferTooSmall;
    var written: usize = 0;
    for (workout.exercises, 0..) |membership, index| {
        if (index == moved) continue;
        exercise_storage[written] = membership;
        written += 1;
    }
    std.mem.copyBackwards(
        ExerciseMembership,
        exercise_storage[destination + 1 .. workout.exercises.len],
        exercise_storage[destination .. workout.exercises.len - 1],
    );
    exercise_storage[destination] = workout.exercises[moved];
    return acceptExerciseChange(
        command.metadata.command_id,
        workout,
        exercise_storage[0..workout.exercises.len],
    );
}

pub const SetCommand = union(enum) {
    duplicate: DuplicateSetCommand,
    revise: ReviseSetCommand,
    add: AddSetCommand,
    complete: CompleteSetCommand,
    skip: SkipSetCommand,
    reopen: ReopenSetCommand,
    remove: RemoveSetCommand,
    reorder: ReorderSetCommand,
};

/// Applies one explicit set lifecycle transition without allocation or mutation.
pub fn applySetCommand(
    snapshot: LifecycleSnapshot,
    command: SetCommand,
    exercise_storage: []ExerciseMembership,
    set_storage: []TrackedSet,
    issue_storage: []Issue,
) DecisionError!CommandResult {
    const common = setCommandCommon(command);
    const workout = switch (try validateWorkoutCommand(
        .active,
        snapshot,
        common.metadata,
        common.scope,
        common.workout_id,
        common.expected_revision,
        issue_storage,
    )) {
        .ready => |value| value,
        .rejected => |result| return result,
    };
    if (!validId(common.membership_id) or !validId(common.set_id)) {
        return reject(common.metadata.command_id, issue_storage, invalidIdIssue());
    }
    const membership_index =
        findMembership(workout.exercises, common.membership_id) orelse
        return reject(common.metadata.command_id, issue_storage, .{
            .code = issue_codes.membership_not_found,
            .category = .not_found,
            .severity = .@"error",
            .message = "The exercise membership does not exist.",
        });
    const membership = workout.exercises[membership_index];
    const existing_index = findSet(membership.sets, common.set_id);
    const next_len = switch (command) {
        .add, .duplicate => std.math.add(usize, membership.sets.len, 1) catch return error.SetBufferTooSmall,
        .remove => if (existing_index == null)
            membership.sets.len
        else
            membership.sets.len - 1,
        else => membership.sets.len,
    };
    if (exercise_storage.len < workout.exercises.len)
        return error.ExerciseBufferTooSmall;
    if (next_len > max_sets_per_exercise)
        return reject(common.metadata.command_id, issue_storage, workoutLimitIssue());
    if (set_storage.len < next_len) return error.SetBufferTooSmall;

    switch (command) {
        .revise => |edit| {
            const index = existing_index orelse return reject(common.metadata.command_id, issue_storage, setNotFoundIssue());
            if (membership.sets[index].status != .open)
                return reject(common.metadata.command_id, issue_storage, transitionIssue());
            if (!validId(edit.kind) or !validMetrics(edit.target_metrics) or !validGroup(edit.group))
                return reject(common.metadata.command_id, issue_storage, invalidTargetIssue());
            @memcpy(set_storage[0..next_len], membership.sets);
            set_storage[index].kind = edit.kind;
            set_storage[index].target_metrics = edit.target_metrics;
            set_storage[index].group = edit.group;
        },
        .add, .duplicate => {
            const add: AddSetCommand = switch (command) {
                .add => |value| value,
                .duplicate => |value| blk: {
                    const source = membership.sets[existing_index orelse return reject(common.metadata.command_id, issue_storage, setNotFoundIssue())];
                    if (!validId(value.new_set_id)) return reject(common.metadata.command_id, issue_storage, invalidIdIssue());
                    break :blk .{
                        .metadata = value.metadata,
                        .scope = value.scope,
                        .workout_id = value.workout_id,
                        .expected_revision = value.expected_revision,
                        .membership_id = value.membership_id,
                        .set_id = value.new_set_id,
                        .anchor = value.anchor,
                        .kind = source.kind,
                        .target_metrics = source.target_metrics,
                        .group = source.group,
                    };
                },
                else => unreachable,
            };
            if (!validId(add.kind) or !validMetrics(add.target_metrics) or !validGroup(add.group))
                return reject(common.metadata.command_id, issue_storage, invalidTargetIssue());
            if (setIdInUse(workout, add.set_id))
                return reject(common.metadata.command_id, issue_storage, .{
                    .code = issue_codes.set_id_conflict,
                    .category = .conflict,
                    .severity = .@"error",
                    .message = "The set ID is already in use in this workout.",
                });
            const insertion = resolveSetAnchor(membership.sets, add.anchor, null) orelse
                return reject(common.metadata.command_id, issue_storage, .{
                    .code = issue_codes.invalid_set_anchor,
                    .category = .not_found,
                    .severity = .@"error",
                    .message = "The set anchor does not match a set.",
                });
            @memcpy(set_storage[0..insertion], membership.sets[0..insertion]);
            set_storage[insertion] = .{
                .id = add.set_id,
                .kind = add.kind,
                .target_metrics = add.target_metrics,
                .group = add.group,
                .duplicated_from = if (command == .duplicate) common.set_id else null,
            };
            @memcpy(
                set_storage[insertion + 1 .. next_len],
                membership.sets[insertion..],
            );
        },
        .complete => |complete| {
            const index = existing_index orelse
                return reject(common.metadata.command_id, issue_storage, setNotFoundIssue());
            if (membership.sets[index].status != .open or
                (complete.status != .completed and complete.status != .partial and
                    complete.status != .failed))
            {
                return reject(common.metadata.command_id, issue_storage, transitionIssue());
            }
            const effort_valid = if (complete.effort) |effort|
                validEffort(effort) and (effort.segments.len == 0 or complete.actual_metrics.len != 0)
            else
                true;
            if (!validTimestamp(complete.completed_at) or !effort_valid or
                !validMetrics(complete.actual_metrics))
                return reject(common.metadata.command_id, issue_storage, .{
                    .code = issue_codes.invalid_metric,
                    .category = .validation,
                    .severity = .@"error",
                    .message = "A completion timestamp or actual metric is invalid.",
                });
            @memcpy(set_storage[0..membership.sets.len], membership.sets);
            set_storage[index].effort = complete.effort;
            set_storage[index].actual_metrics = complete.actual_metrics;
            set_storage[index].status = complete.status;
            set_storage[index].recorded_at = complete.completed_at;
        },
        .skip => |skip| {
            const index = existing_index orelse
                return reject(common.metadata.command_id, issue_storage, setNotFoundIssue());
            if (membership.sets[index].status != .open)
                return reject(common.metadata.command_id, issue_storage, transitionIssue());
            if (!validTimestamp(skip.skipped_at))
                return reject(common.metadata.command_id, issue_storage, .{
                    .code = issue_codes.invalid_timestamp,
                    .category = .validation,
                    .severity = .@"error",
                    .message = "The skipped-at timestamp is invalid.",
                });
            @memcpy(set_storage[0..membership.sets.len], membership.sets);
            set_storage[index].status = .skipped;
            set_storage[index].recorded_at = skip.skipped_at;
        },
        .reopen => {
            const index = existing_index orelse
                return reject(common.metadata.command_id, issue_storage, setNotFoundIssue());
            if (membership.sets[index].status == .open)
                return reject(common.metadata.command_id, issue_storage, transitionIssue());
            @memcpy(set_storage[0..membership.sets.len], membership.sets);
            set_storage[index].status = .open;
            set_storage[index].recorded_at = null;
            set_storage[index].effort = null;
            set_storage[index].actual_metrics = &.{};
        },
        .remove => {
            const index = existing_index orelse
                return reject(common.metadata.command_id, issue_storage, setNotFoundIssue());
            @memcpy(set_storage[0..index], membership.sets[0..index]);
            @memcpy(set_storage[index .. membership.sets.len - 1], membership.sets[index + 1 ..]);
        },
        .reorder => |reorder| {
            const index = existing_index orelse
                return reject(common.metadata.command_id, issue_storage, setNotFoundIssue());
            const destination = resolveSetAnchor(
                membership.sets,
                reorder.anchor,
                reorder.set_id,
            ) orelse return reject(
                common.metadata.command_id,
                issue_storage,
                .{
                    .code = issue_codes.invalid_set_anchor,
                    .category = .not_found,
                    .severity = .@"error",
                    .message = "The set anchor does not match another set.",
                },
            );
            var written: usize = 0;
            for (membership.sets, 0..) |set, set_index| {
                if (set_index == index) continue;
                set_storage[written] = set;
                written += 1;
            }
            std.mem.copyBackwards(
                TrackedSet,
                set_storage[destination + 1 .. membership.sets.len],
                set_storage[destination .. membership.sets.len - 1],
            );
            set_storage[destination] = membership.sets[index];
        },
    }
    @memcpy(exercise_storage[0..workout.exercises.len], workout.exercises);
    exercise_storage[membership_index].sets = set_storage[0..next_len];
    return acceptExerciseChange(
        common.metadata.command_id,
        workout,
        exercise_storage[0..workout.exercises.len],
    );
}

pub fn addSet(snapshot: LifecycleSnapshot, command: AddSetCommand, exercises: []ExerciseMembership, sets: []TrackedSet, issues: []Issue) DecisionError!CommandResult {
    return applySetCommand(snapshot, .{ .add = command }, exercises, sets, issues);
}
pub fn completeSet(snapshot: LifecycleSnapshot, command: CompleteSetCommand, exercises: []ExerciseMembership, sets: []TrackedSet, issues: []Issue) DecisionError!CommandResult {
    return applySetCommand(snapshot, .{ .complete = command }, exercises, sets, issues);
}
pub fn logSet(snapshot: LifecycleSnapshot, command: LogSetCommand, exercises: []ExerciseMembership, sets: []TrackedSet, issues: []Issue) DecisionError!CommandResult {
    return completeSet(snapshot, command, exercises, sets, issues);
}
pub fn skipSet(snapshot: LifecycleSnapshot, command: SkipSetCommand, exercises: []ExerciseMembership, sets: []TrackedSet, issues: []Issue) DecisionError!CommandResult {
    return applySetCommand(snapshot, .{ .skip = command }, exercises, sets, issues);
}
pub fn reopenSet(snapshot: LifecycleSnapshot, command: ReopenSetCommand, exercises: []ExerciseMembership, sets: []TrackedSet, issues: []Issue) DecisionError!CommandResult {
    return applySetCommand(snapshot, .{ .reopen = command }, exercises, sets, issues);
}
pub fn removeSet(snapshot: LifecycleSnapshot, command: RemoveSetCommand, exercises: []ExerciseMembership, sets: []TrackedSet, issues: []Issue) DecisionError!CommandResult {
    return applySetCommand(snapshot, .{ .remove = command }, exercises, sets, issues);
}
pub fn reorderSet(snapshot: LifecycleSnapshot, command: ReorderSetCommand, exercises: []ExerciseMembership, sets: []TrackedSet, issues: []Issue) DecisionError!CommandResult {
    return applySetCommand(snapshot, .{ .reorder = command }, exercises, sets, issues);
}

/// Reads one workout from an explicit host snapshot.
pub fn readWorkout(
    snapshot: LifecycleSnapshot,
    query: ReadWorkoutQuery,
) ReadWorkoutResult {
    for (snapshot.workouts) |workout| {
        if (workout.id.eql(query.workout_id) and
            scopesEqual(workout.scope, query.scope))
        {
            return .{ .found = workout };
        }
    }
    return .{ .not_found = .{
        .code = issue_codes.workout_not_found,
        .category = .not_found,
        .severity = .@"error",
        .message = "No workout matched the requested scope and ID.",
    } };
}

/// Validates a historical correction against the supplied completed workout.
/// Storage applies the replacement and returns a freshly loaded workout.
pub fn validateCorrection(workout: Workout, command: CorrectSetCommand, issues: []Issue) DecisionError!CorrectionResult {
    if (!validId(command.metadata.command_id) or !validId(command.scope.host_scope_key) or
        (command.scope.athlete_id != null and !validId(command.scope.athlete_id.?)) or
        !validId(command.workout_id) or !validId(command.membership_id) or !validId(command.set_id))
        return correctionReject(command.metadata.command_id, issues, invalidIdIssue());
    if (!validTimestamp(command.metadata.occurred_at) or !validTimestamp(command.completed_at) or !validMetrics(command.actual_metrics))
        return correctionReject(command.metadata.command_id, issues, .{ .code = issue_codes.invalid_metric, .category = .validation, .severity = .@"error", .message = "A correction timestamp or metric is invalid." });
    if (!scopesEqual(workout.scope, command.scope) or !workout.id.eql(command.workout_id))
        return correctionReject(command.metadata.command_id, issues, .{ .code = issue_codes.workout_not_found, .category = .not_found, .severity = .@"error", .message = "No workout matched the correction." });
    if (workout.status != .completed)
        return correctionReject(command.metadata.command_id, issues, .{ .code = issue_codes.history_not_completed, .category = .conflict, .severity = .@"error", .message = "Only completed workouts can be corrected." });
    if (workout.revision != command.expected_revision)
        return correctionReject(command.metadata.command_id, issues, .{ .code = issue_codes.revision_conflict, .category = .conflict, .severity = .@"error", .message = "The expected workout revision does not match." });
    const membership = findMembership(workout.exercises, command.membership_id) orelse
        return correctionReject(command.metadata.command_id, issues, setNotFoundIssue());
    const set = findSet(workout.exercises[membership].sets, command.set_id) orelse
        return correctionReject(command.metadata.command_id, issues, setNotFoundIssue());
    if (workout.exercises[membership].sets[set].status == .open or (command.status != .completed and command.status != .partial and command.status != .failed))
        return correctionReject(command.metadata.command_id, issues, .{ .code = issue_codes.correction_invalid_transition, .category = .validation, .severity = .@"error", .message = "A correction must record a completed, partial, or failed set." });
    var updated = workout;
    updated.revision = std.math.add(u64, workout.revision, 1) catch return error.RevisionOverflow;
    return .{ .accepted = .{
        .command_id = command.metadata.command_id,
        .disposition = .applied,
        .workout = updated,
    } };
}

fn correctionReject(command_id: Id, issues: []Issue, issue: Issue) DecisionError!CorrectionResult {
    if (issues.len == 0) return error.IssueBufferTooSmall;
    issues[0] = issue;
    return .{ .rejected = .{ .command_id = command_id, .issues = issues[0..1] } };
}

/// Selects active workouts without guessing when multiple matches exist.
///
/// Up to `query.max_results` ambiguous values are written to `output`. The
/// function still detects ambiguity when the configured result bound is zero.
pub fn selectActiveWorkouts(
    snapshot: LifecycleSnapshot,
    query: ListActiveWorkoutsQuery,
    output: []Workout,
) QueryError!ActiveWorkoutSelection {
    var matching: usize = 0;
    var first: ?Workout = null;
    var written: usize = 0;
    for (snapshot.workouts) |workout| {
        if ((workout.status != .active and workout.status != .paused) or !scopesEqual(workout.scope, query.scope))
            continue;
        matching += 1;
        if (first == null) first = workout;
        if (written < query.max_results) {
            if (written >= output.len) return error.OutputBufferTooSmall;
            output[written] = workout;
            written += 1;
        }
    }
    const single = first orelse return .none;
    if (matching == 1) return .{ .one = single };
    return .{ .ambiguous = output[0..written] };
}

fn reject(
    command_id: Id,
    storage: []Issue,
    issue: Issue,
) DecisionError!CommandResult {
    if (storage.len == 0) return error.IssueBufferTooSmall;
    storage[0] = issue;
    return .{ .rejected = .{
        .command_id = command_id,
        .issues = storage[0..1],
    } };
}

fn timingOrderIssue() Issue {
    return .{
        .code = issue_codes.invalid_timestamp_order,
        .category = .validation,
        .severity = .@"error",
        .message = "Workout timing is inconsistent with the previous lifecycle boundary.",
    };
}

fn applySessionEdit(snapshot: LifecycleSnapshot, command: Command, storage: []ExerciseMembership, issues: []Issue) DecisionError!CommandResult {
    const common: SessionCommand = switch (command) {
        inline .pause_workout, .resume_workout, .abandon_workout, .annotate, .swap_exercise => |v| .{
            .metadata = v.metadata,
            .workout_id = v.workout_id,
            .scope = v.scope,
            .expected_revision = v.expected_revision,
        },
        else => unreachable,
    };
    const id = common.metadata.command_id;
    const allowed: EditableStatus = switch (command) {
        .resume_workout => .paused,
        .abandon_workout => .active_or_paused,
        else => .active,
    };
    var workout = switch (try validateWorkoutCommand(
        allowed,
        snapshot,
        common.metadata,
        common.scope,
        common.workout_id,
        common.expected_revision,
        issues,
    )) {
        .ready => |value| value,
        .rejected => |result| return result,
    };
    if (!validTimestamp(workout.started_at) or common.metadata.occurred_at.before(workout.started_at))
        return reject(id, issues, .{ .code = issue_codes.invalid_timestamp_order, .category = .validation, .severity = .@"error", .message = "The command precedes the workout start." });
    if (command == .pause_workout or command == .resume_workout or command == .abandon_workout) {
        if (workout.timing) |previous| {
            workout.timing = previous.advance(
                workout.started_at,
                common.metadata.occurred_at,
                workout.status == .paused,
            ) orelse return reject(id, issues, timingOrderIssue());
        }
    }
    switch (command) {
        .pause_workout => workout.status = .paused,
        .resume_workout => workout.status = .active,
        .abandon_workout => {
            workout.status = .abandoned;
            workout.completed_at = common.metadata.occurred_at;
        },
        .annotate, .swap_exercise => {
            if (command == .annotate and !validAnnotations(command.annotate.annotations))
                return reject(id, issues, .{ .code = issue_codes.invalid_annotations, .category = .validation, .severity = .@"error", .message = "Invalid notes or namespaced extensions." });
            const member_id = if (command == .annotate) command.annotate.membership_id else command.swap_exercise.membership_id;
            if (member_id) |membership_id| {
                if (!validId(membership_id)) return reject(id, issues, invalidIdIssue());
                const index = findMembership(workout.exercises, membership_id) orelse return reject(id, issues, .{ .code = issue_codes.membership_not_found, .category = .not_found, .severity = .@"error", .message = "The exercise membership does not exist." });
                if (storage.len < workout.exercises.len) return error.ExerciseBufferTooSmall;
                @memcpy(storage[0..workout.exercises.len], workout.exercises);
                const member = &storage[index];
                if (command == .swap_exercise) {
                    const replacement = command.swap_exercise.exercise_id;
                    if (!validId(replacement)) return reject(id, issues, invalidIdIssue());
                    const entry = findCatalogEntry(snapshot, replacement) orelse return reject(id, issues, .{ .code = issue_codes.exercise_not_found, .category = .not_found, .severity = .@"error", .message = "The replacement exercise does not exist." });
                    if (entry.availability != .active) return reject(id, issues, .{ .code = issue_codes.exercise_archived, .category = .conflict, .severity = .@"error", .message = "The replacement exercise is archived." });
                    for (member.sets) |set| if (set.status != .open) return reject(id, issues, transitionIssue());
                    member.substituted_from = member.substituted_from orelse member.exercise_id;
                    member.exercise_id = replacement;
                } else member.annotations = command.annotate.annotations;
                workout.exercises = storage[0..workout.exercises.len];
            } else workout.annotations = command.annotate.annotations;
        },
        else => unreachable,
    }
    workout.revision = std.math.add(u64, workout.revision, 1) catch return error.RevisionOverflow;
    return .{ .accepted = .{ .command_id = id, .disposition = .applied, .workout = workout } };
}

const EditableStatus = enum { active, paused, active_or_paused };
const WorkoutValidation = union(enum) { ready: Workout, rejected: CommandResult };

fn validateWorkoutCommand(
    allowed: EditableStatus,
    snapshot: LifecycleSnapshot,
    metadata: CommandMetadata,
    scope: Scope,
    workout_id: Id,
    expected_revision: u64,
    issue_storage: []Issue,
) DecisionError!WorkoutValidation {
    if (!validId(metadata.command_id) or !validId(scope.host_scope_key) or
        (scope.athlete_id != null and !validId(scope.athlete_id.?)) or
        !validId(workout_id))
    {
        return .{ .rejected = try reject(metadata.command_id, issue_storage, .{
            .code = issue_codes.invalid_identifier,
            .category = .validation,
            .severity = .@"error",
            .message = "A tracking identifier is invalid.",
        }) };
    }
    if (!validTimestamp(metadata.occurred_at)) {
        return .{ .rejected = try reject(metadata.command_id, issue_storage, .{
            .code = issue_codes.invalid_timestamp,
            .category = .validation,
            .severity = .@"error",
            .message = "A command timestamp is not valid RFC 3339.",
        }) };
    }
    const workout = findWorkout(snapshot, scope, workout_id) orelse
        return .{ .rejected = try reject(metadata.command_id, issue_storage, .{
            .code = issue_codes.workout_not_found,
            .category = .not_found,
            .severity = .@"error",
            .message = "No workout matched the requested scope and ID.",
        }) };
    const editable = switch (allowed) {
        .active => workout.status == .active,
        .paused => workout.status == .paused,
        .active_or_paused => workout.status == .active or workout.status == .paused,
    };
    if (!editable) {
        return .{ .rejected = try reject(metadata.command_id, issue_storage, .{
            .code = issue_codes.workout_not_active,
            .category = .conflict,
            .severity = .@"error",
            .message = "The workout status does not allow this command.",
        }) };
    }
    if (workout.revision != expected_revision) {
        return .{ .rejected = try reject(metadata.command_id, issue_storage, .{
            .code = issue_codes.revision_conflict,
            .category = .conflict,
            .severity = .@"error",
            .message = "The expected workout revision does not match.",
        }) };
    }
    return .{ .ready = workout };
}

fn acceptExerciseChange(
    command_id: Id,
    workout: Workout,
    exercises: []const ExerciseMembership,
) DecisionError!CommandResult {
    var updated = workout;
    updated.revision = std.math.add(u64, workout.revision, 1) catch return error.RevisionOverflow;
    updated.exercises = exercises;
    return .{ .accepted = .{
        .command_id = command_id,
        .disposition = .applied,
        .workout = updated,
    } };
}

fn findWorkout(
    snapshot: LifecycleSnapshot,
    scope: Scope,
    workout_id: Id,
) ?Workout {
    for (snapshot.workouts) |workout| {
        if (workout.id.eql(workout_id) and scopesEqual(workout.scope, scope))
            return workout;
    }
    return null;
}

fn findCatalogEntry(
    snapshot: LifecycleSnapshot,
    exercise_id: Id,
) ?ExerciseCatalogEntry {
    for (snapshot.exercise_catalog) |entry| {
        if (entry.exercise_id.eql(exercise_id)) return entry;
    }
    return null;
}

fn findMembership(exercises: []const ExerciseMembership, id: Id) ?usize {
    for (exercises, 0..) |membership, index| {
        if (membership.id.eql(id)) return index;
    }
    return null;
}

const SetCommandCommon = struct {
    metadata: CommandMetadata,
    scope: Scope,
    workout_id: Id,
    expected_revision: u64,
    membership_id: Id,
    set_id: Id,
};

fn setCommandCommon(command: SetCommand) SetCommandCommon {
    return switch (command) {
        inline else => |value| .{
            .metadata = value.metadata,
            .scope = value.scope,
            .workout_id = value.workout_id,
            .expected_revision = value.expected_revision,
            .membership_id = value.membership_id,
            .set_id = value.set_id,
        },
    };
}

fn setIdInUse(workout: Workout, id: Id) bool {
    for (workout.exercises) |member| if (findSet(member.sets, id) != null) return true;
    for (workout.prescription) |member| {
        for (member.sets) |set| if (set.set_id.eql(id)) return true;
    }
    return false;
}

fn findSet(sets: []const TrackedSet, id: Id) ?usize {
    for (sets, 0..) |set, index| {
        if (set.id.eql(id)) return index;
    }
    return null;
}

fn resolveSetAnchor(
    sets: []const TrackedSet,
    anchor: SetAnchor,
    excluded: ?Id,
) ?usize {
    const remaining = sets.len - @intFromBool(excluded != null);
    return switch (anchor) {
        .beginning => 0,
        .end => remaining,
        .before => |id| resolveSetRelative(sets, id, excluded, 0),
        .after => |id| resolveSetRelative(sets, id, excluded, 1),
    };
}

fn resolveSetRelative(
    sets: []const TrackedSet,
    anchor_id: Id,
    excluded: ?Id,
    offset: usize,
) ?usize {
    if (excluded != null and anchor_id.eql(excluded.?)) return null;
    var position: usize = 0;
    for (sets) |set| {
        if (excluded != null and set.id.eql(excluded.?)) continue;
        if (set.id.eql(anchor_id)) return position + offset;
        position += 1;
    }
    return null;
}

fn validGroup(group: ?Group) bool {
    return group == null or validId(group.?.id);
}

fn workoutLimitIssue() Issue {
    return .{
        .code = issue_codes.workout_limit_exceeded,
        .category = .validation,
        .severity = .@"error",
        .message = "The edit would exceed the workout membership or set limit.",
    };
}

fn invalidTargetIssue() Issue {
    return .{ .code = issue_codes.invalid_metric, .category = .validation, .severity = .@"error", .message = "Invalid set kind, group or target metrics." };
}

pub fn validEffort(effort: Effort) bool {
    if (effort.segments.len > max_segments_per_set) return false;
    for (effort.segments) |segment| {
        if (segment.actual_metrics.len == 0 or !validMetrics(segment.actual_metrics)) return false;
    }
    return true;
}

pub fn validAnnotations(value: Annotations) bool {
    if (value.notes) |notes| if (notes.len > 4096 or !std.unicode.utf8ValidateSlice(notes)) return false;
    if (value.extensions.len > 16) return false;
    for (value.extensions, 0..) |entry, i| {
        const key = entry.namespace;
        if (key.len < 3 or key.len > 128 or key[0] == '.' or key[key.len - 1] == '.' or
            std.mem.indexOfScalar(u8, key, '.') == null or std.mem.indexOf(u8, key, "..") != null or
            entry.value.len > 1024 or !std.unicode.utf8ValidateSlice(entry.value)) return false;
        for (key) |c| if (!std.ascii.isAlphanumeric(c) and c != '.' and c != '-' and c != '_') return false;
        for (value.extensions[0..i]) |prior| if (std.mem.eql(u8, prior.namespace, key)) return false;
    }
    return true;
}

pub fn validMetrics(metrics: []const Metric) bool {
    if (metrics.len > 32) return false;
    for (metrics) |metric| {
        if (!validId(metric.code) or metric.value.value.scale > Decimal.max_scale)
            return false;
        const dimension = metric.value.unit.dimension();
        if (std.mem.eql(u8, metric.code.bytes, metric_codes.repetitions) and
            dimension != .count) return false;
        if (std.mem.eql(u8, metric.code.bytes, metric_codes.load) and
            dimension != .mass) return false;
        if (std.mem.eql(u8, metric.code.bytes, metric_codes.rir) and
            dimension != .rir) return false;
        if (std.mem.eql(u8, metric.code.bytes, metric_codes.rpe) and
            dimension != .rpe) return false;
        if (std.mem.eql(u8, metric.code.bytes, metric_codes.distance) and
            dimension != .distance) return false;
        if (std.mem.eql(u8, metric.code.bytes, metric_codes.duration) and
            dimension != .duration) return false;
    }
    return true;
}

fn invalidIdIssue() Issue {
    return .{
        .code = issue_codes.invalid_identifier,
        .category = .validation,
        .severity = .@"error",
        .message = "A tracking identifier is invalid.",
    };
}

fn setNotFoundIssue() Issue {
    return .{
        .code = issue_codes.set_not_found,
        .category = .not_found,
        .severity = .@"error",
        .message = "The set does not exist in this exercise.",
    };
}

fn transitionIssue() Issue {
    return .{
        .code = issue_codes.invalid_set_transition,
        .category = .conflict,
        .severity = .@"error",
        .message = "The set cannot make the requested lifecycle transition.",
    };
}

fn resolveAnchor(
    exercises: []const ExerciseMembership,
    anchor: ExerciseAnchor,
    excluded: ?Id,
) ?usize {
    const remaining = exercises.len - @intFromBool(excluded != null);
    return switch (anchor) {
        .beginning => 0,
        .end => remaining,
        .before => |anchor_id| blk: {
            if (excluded != null and anchor_id.eql(excluded.?)) break :blk null;
            var position: usize = 0;
            for (exercises) |membership| {
                if (excluded != null and membership.id.eql(excluded.?)) continue;
                if (membership.id.eql(anchor_id)) break :blk position;
                position += 1;
            }
            break :blk null;
        },
        .after => |anchor_id| blk: {
            if (excluded != null and anchor_id.eql(excluded.?)) break :blk null;
            var position: usize = 0;
            for (exercises) |membership| {
                if (excluded != null and membership.id.eql(excluded.?)) continue;
                if (membership.id.eql(anchor_id)) break :blk position + 1;
                position += 1;
            }
            break :blk null;
        },
    };
}

fn validId(id: Id) bool {
    _ = Id.parse(id.bytes) catch return false;
    return true;
}

fn validTimestamp(timestamp: Timestamp) bool {
    _ = Timestamp.parse(timestamp.bytes) catch return false;
    return true;
}

fn validAnchor(anchor: ExerciseAnchor) bool {
    return switch (anchor) {
        .beginning, .end => true,
        .before, .after => |id| validId(id),
    };
}

fn startCommandsEqual(
    left: StartWorkoutCommand,
    right: StartWorkoutCommand,
) bool {
    return left.metadata.command_id.eql(right.metadata.command_id) and
        timestampsEqual(left.metadata.occurred_at, right.metadata.occurred_at) and
        scopesEqual(left.scope, right.scope) and
        left.workout_id.eql(right.workout_id) and
        timestampsEqual(left.started_at, right.started_at);
}

pub fn scopesEqual(left: Scope, right: Scope) bool {
    if (!left.host_scope_key.eql(right.host_scope_key))
        return false;
    if (left.athlete_id == null or right.athlete_id == null)
        return left.athlete_id == null and right.athlete_id == null;
    return left.athlete_id.?.eql(right.athlete_id.?);
}

fn timestampsEqual(left: Timestamp, right: Timestamp) bool {
    return std.mem.eql(u8, left.bytes, right.bytes);
}
