//! Pure bridges between programming results, templates, tracking, and evaluation.

const std = @import("std");
const caudex = @import("caudex");
const tracking = @import("caudex_tracking");
const tracking_protocol = @import("caudex_tracking_protocol");

pub const logger = @import("logger.zig");

pub const template_schema_version: u32 = 1;
pub const max_template_exercises: usize = 128;
pub const max_template_sets: usize = 256;
pub const max_tags: usize = 32;
pub const workflow_schema_version: u32 = 1;

pub const ScopeDocument = tracking_protocol.Scope;

pub const InstantiationIdsDocument = struct {
    workoutId: []const u8,
    membershipIds: []const []const u8,
    setIds: []const []const u8,
};

pub const RecommendationInstantiationDocument = struct {
    schemaVersion: u32,
    recommendationResult: caudex.canonical.RecommendationResult,
    catalog: []const caudex.canonical.Exercise,
    scope: ScopeDocument,
    ids: InstantiationIdsDocument,
    createdAt: []const u8,
    acceptedRecommendationId: []const u8,
    methodologyStateRevision: ?[]const u8 = null,
    methodologyStateFingerprint: ?[]const u8 = null,
};

pub const TemplateInstantiationDocument = struct {
    schemaVersion: u32,
    template: WorkoutTemplateDocument,
    catalog: []const caudex.canonical.Exercise,
    scope: ScopeDocument,
    ids: InstantiationIdsDocument,
    createdAt: []const u8,
};

pub const CompletionDocument = struct {
    schemaVersion: u32,
    workout: tracking_protocol.TrackedWorkout,
    catalog: []const caudex.canonical.Exercise,
};

pub const InstantiationDocumentResult = struct {
    schemaVersion: u32 = workflow_schema_version,
    outcome: union(enum) {
        accepted: tracking_protocol.TrackedWorkout,
        rejected: []const tracking_protocol.Issue,
    },
};

pub const CompletionDocumentResult = struct {
    schemaVersion: u32 = workflow_schema_version,
    outcome: union(enum) {
        accepted: caudex.canonical.CompletedWorkout,
        rejected: []const tracking_protocol.Issue,
    },
};

pub const CanonicalWorkflowError = caudex.canonical_json.DecodeError || error{InvalidWorkflowDocument};

pub fn decodeRecommendationInstantiationDocument(allocator: std.mem.Allocator, input: []const u8, limits: caudex.canonical_json.Limits) CanonicalWorkflowError!std.json.Parsed(RecommendationInstantiationDocument) {
    const parsed = try caudex.canonical_json.decodeValue(RecommendationInstantiationDocument, allocator, input, limits);
    errdefer parsed.deinit();
    if (parsed.value.schemaVersion != workflow_schema_version) return error.UnsupportedVersion;
    try validateInstantiationDocument(parsed.value.ids);
    return parsed;
}

pub fn decodeTemplateInstantiationDocument(allocator: std.mem.Allocator, input: []const u8, limits: caudex.canonical_json.Limits) CanonicalWorkflowError!std.json.Parsed(TemplateInstantiationDocument) {
    const parsed = try caudex.canonical_json.decodeValue(TemplateInstantiationDocument, allocator, input, limits);
    errdefer parsed.deinit();
    if (parsed.value.schemaVersion != workflow_schema_version or parsed.value.template.schemaVersion != template_schema_version)
        return error.UnsupportedVersion;
    try validateInstantiationDocument(parsed.value.ids);
    return parsed;
}

pub fn decodeCompletionDocument(allocator: std.mem.Allocator, input: []const u8, limits: caudex.canonical_json.Limits) CanonicalWorkflowError!std.json.Parsed(CompletionDocument) {
    const parsed = try caudex.canonical_json.decodeValue(CompletionDocument, allocator, input, limits);
    errdefer parsed.deinit();
    if (parsed.value.schemaVersion != workflow_schema_version) return error.UnsupportedVersion;
    if (parsed.value.catalog.len > tracking_protocol.max_catalog_entries)
        return error.InvalidWorkflowDocument;
    tracking_protocol.validateSnapshot(.{ .workouts = &.{parsed.value.workout} }) catch
        return error.InvalidWorkflowDocument;
    var remaining: usize = max_template_sets;
    for (parsed.value.workout.exercises) |exercise| {
        if (exercise.sets.len > remaining) return error.InvalidWorkflowDocument;
        remaining -= exercise.sets.len;
    }
    return parsed;
}

fn validateInstantiationDocument(ids: InstantiationIdsDocument) error{InvalidWorkflowDocument}!void {
    if (ids.membershipIds.len > max_template_exercises or ids.setIds.len > max_template_sets)
        return error.InvalidWorkflowDocument;
}

pub const TemplateSet = struct {
    kind: ?tracking.Id = null,
    target_metrics: []const tracking.Metric = &.{},
};

pub const TemplateExercise = struct {
    exercise_id: tracking.Id,
    sets: []const TemplateSet = &.{},
    notes: ?[]const u8 = null,
    tags: []const tracking.Id = &.{},
};

pub const WorkoutTemplate = struct {
    schema_version: u32 = template_schema_version,
    id: tracking.Id,
    display_name: []const u8,
    description: ?[]const u8 = null,
    exercises: []const TemplateExercise,
    notes: ?[]const u8 = null,
    tags: []const tracking.Id = &.{},
    revision: u64,
};

pub const TemplateSetDocument = caudex.canonical.TemplateSet;
pub const TemplateExerciseDocument = caudex.canonical.TemplateExercise;
pub const WorkoutTemplateDocument = caudex.canonical.WorkoutTemplate;

pub const TemplateDocumentStorage = struct {
    exercises: []TemplateExercise,
    sets: []TemplateSet,
    metrics: []tracking.Metric,
    tags: []tracking.Id,
};

pub const TemplateWireStorage = struct {
    exercises: []TemplateExerciseDocument,
    sets: []TemplateSetDocument,
    metrics: []caudex.canonical.Metric,
    amount_bytes: [][64]u8,
    tags: [][]const u8,
};

pub const TemplateDocumentError = caudex.canonical_json.DecodeError || error{
    InvalidTemplate,
    ExerciseBufferTooSmall,
    SetBufferTooSmall,
    MetricBufferTooSmall,
    TagBufferTooSmall,
};

pub fn decodeTemplateDocument(allocator: std.mem.Allocator, input: []const u8, limits: caudex.canonical_json.Limits) TemplateDocumentError!std.json.Parsed(WorkoutTemplateDocument) {
    const parsed = try caudex.canonical_json.decodeValue(WorkoutTemplateDocument, allocator, input, limits);
    errdefer parsed.deinit();
    if (parsed.value.schemaVersion != template_schema_version) return error.UnsupportedVersion;
    if (parsed.value.exercises.len > max_template_exercises or templateDocumentSetCount(parsed.value.exercises) == null)
        return error.InvalidTemplate;
    return parsed;
}

pub fn encodeTemplateDocument(value: WorkoutTemplateDocument, output: []u8) caudex.canonical_json.EncodeError![]const u8 {
    return caudex.canonical_json.encode(value, output);
}

pub fn templateToDomain(value: WorkoutTemplateDocument, storage: TemplateDocumentStorage) TemplateDocumentError!WorkoutTemplate {
    if (value.schemaVersion != template_schema_version or value.exercises.len > max_template_exercises or storage.exercises.len < value.exercises.len)
        return error.InvalidTemplate;
    const total_sets = templateDocumentSetCount(value.exercises) orelse return error.InvalidTemplate;
    if (storage.sets.len < total_sets) return error.SetBufferTooSmall;
    var set_offset: usize = 0;
    var metric_offset: usize = 0;
    var tag_offset: usize = 0;
    for (value.exercises, 0..) |exercise, index| {
        const set_start = set_offset;
        for (exercise.sets) |set| {
            storage.sets[set_offset] = .{
                .kind = if (set.kind) |kind| tracking.Id.parse(kind) catch return error.InvalidTemplate else null,
                .target_metrics = convertMetrics(set.targetMetrics, storage.metrics, &metric_offset) catch return error.InvalidTemplate,
            };
            set_offset += 1;
        }
        const tag_end = std.math.add(usize, tag_offset, exercise.tags.len) catch return error.TagBufferTooSmall;
        if (tag_end > storage.tags.len) return error.TagBufferTooSmall;
        for (exercise.tags, tag_offset..) |tag, tag_index| storage.tags[tag_index] = tracking.Id.parse(tag) catch return error.InvalidTemplate;
        storage.exercises[index] = .{
            .exercise_id = tracking.Id.parse(exercise.exerciseId) catch return error.InvalidTemplate,
            .sets = storage.sets[set_start..set_offset],
            .notes = exercise.notes,
            .tags = storage.tags[tag_offset..tag_end],
        };
        tag_offset = tag_end;
    }
    const template_tag_end = std.math.add(usize, tag_offset, value.tags.len) catch return error.TagBufferTooSmall;
    if (template_tag_end > storage.tags.len) return error.TagBufferTooSmall;
    for (value.tags, tag_offset..) |tag, tag_index| storage.tags[tag_index] = tracking.Id.parse(tag) catch return error.InvalidTemplate;
    return .{
        .id = tracking.Id.parse(value.id) catch return error.InvalidTemplate,
        .display_name = value.displayName,
        .description = value.description,
        .exercises = storage.exercises[0..value.exercises.len],
        .notes = value.notes,
        .tags = storage.tags[tag_offset..template_tag_end],
        .revision = value.revision,
    };
}

pub fn templateFromDomain(value: WorkoutTemplate, storage: TemplateWireStorage) TemplateDocumentError!WorkoutTemplateDocument {
    if (storage.exercises.len < value.exercises.len) return error.ExerciseBufferTooSmall;
    var set_offset: usize = 0;
    var metric_offset: usize = 0;
    var tag_offset: usize = 0;
    for (value.exercises, 0..) |exercise, index| {
        const set_end = std.math.add(usize, set_offset, exercise.sets.len) catch return error.SetBufferTooSmall;
        if (set_end > storage.sets.len) return error.SetBufferTooSmall;
        for (exercise.sets, set_offset..) |set, set_index| {
            storage.sets[set_index] = .{
                .kind = if (set.kind) |kind| kind.bytes else null,
                .targetMetrics = try formatTemplateMetrics(set.target_metrics, storage, &metric_offset),
            };
        }
        const tag_end = std.math.add(usize, tag_offset, exercise.tags.len) catch return error.TagBufferTooSmall;
        if (tag_end > storage.tags.len) return error.TagBufferTooSmall;
        for (exercise.tags, tag_offset..) |tag, tag_index| storage.tags[tag_index] = tag.bytes;
        storage.exercises[index] = .{
            .exerciseId = exercise.exercise_id.bytes,
            .sets = storage.sets[set_offset..set_end],
            .notes = exercise.notes,
            .tags = storage.tags[tag_offset..tag_end],
        };
        set_offset = set_end;
        tag_offset = tag_end;
    }
    const template_tag_end = std.math.add(usize, tag_offset, value.tags.len) catch return error.TagBufferTooSmall;
    if (template_tag_end > storage.tags.len) return error.TagBufferTooSmall;
    for (value.tags, tag_offset..) |tag, tag_index| storage.tags[tag_index] = tag.bytes;
    return .{
        .schemaVersion = template_schema_version,
        .id = value.id.bytes,
        .displayName = value.display_name,
        .description = value.description,
        .exercises = storage.exercises[0..value.exercises.len],
        .notes = value.notes,
        .tags = storage.tags[tag_offset..template_tag_end],
        .revision = value.revision,
    };
}

fn formatTemplateMetrics(values: []const tracking.Metric, storage: TemplateWireStorage, offset: *usize) TemplateDocumentError![]const caudex.canonical.Metric {
    const end = std.math.add(usize, offset.*, values.len) catch return error.MetricBufferTooSmall;
    if (end > storage.metrics.len or end > storage.amount_bytes.len) return error.MetricBufferTooSmall;
    const start = offset.*;
    for (values, start..) |metric, index| {
        const amount = metric.value.value.format(&storage.amount_bytes[index]) catch return error.MetricBufferTooSmall;
        storage.metrics[index] = .{ .code = metric.code.bytes, .value = .{ .amount = amount, .unit = metric.value.unit.code() } };
    }
    offset.* = end;
    return storage.metrics[start..end];
}

fn templateDocumentSetCount(exercises: []const TemplateExerciseDocument) ?usize {
    var count: usize = 0;
    for (exercises) |exercise| {
        count = std.math.add(usize, count, exercise.sets.len) catch return null;
        if (count > max_template_sets or exercise.tags.len > max_tags) return null;
    }
    return count;
}

pub const InstantiationIds = struct {
    workout_id: tracking.Id,
    membership_ids: []const tracking.Id,
    set_ids: []const tracking.Id,
};

pub const RecommendationInstantiation = struct {
    scope: tracking.Scope,
    ids: InstantiationIds,
    created_at: tracking.Timestamp,
    accepted_recommendation_id: tracking.Id,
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

pub const TemplateInstantiation = struct {
    scope: tracking.Scope,
    ids: InstantiationIds,
    created_at: tracking.Timestamp,
};

pub const InstantiationStorage = struct {
    exercises: []tracking.ExerciseMembership,
    sets: []tracking.TrackedSet,
    prescription_exercises: []tracking.PrescribedExercise,
    prescription_sets: []tracking.PrescribedSet,
    metrics: []tracking.Metric,
};

pub const WorkflowError = error{
    ExerciseBufferTooSmall,
    SetBufferTooSmall,
    MetricBufferTooSmall,
    IssueBufferTooSmall,
};

pub const InstantiationResult = union(enum) {
    accepted: tracking.Workout,
    rejected: []const tracking.Issue,
};

pub const issue_codes = struct {
    pub const invalid_recommendation = "workflow.invalid_recommendation";
    pub const invalid_evaluation = "workflow.invalid_evaluation";
    pub const invalid_template = "workflow.invalid_template";
    pub const invalid_identifier = "workflow.invalid_identifier";
    pub const catalog_reference_missing = "workflow.catalog_reference_missing";
    pub const duplicate_identifier = "workflow.duplicate_identifier";
    pub const invalid_metric = "workflow.invalid_metric";
    pub const completion_limit_exceeded = "workflow.completion_limit_exceeded";
    pub const workout_not_completed = "workflow.workout_not_completed";
    pub const actual_value_required = "workflow.actual_value_required";
    pub const provenance_inconsistent = "workflow.provenance_inconsistent";
};

pub const CompletionStorage = struct {
    exercises: []caudex.canonical.CompletedExercise,
    sets: []caudex.canonical.CompletedSet,
    metrics: []caudex.canonical.Metric,
    amount_bytes: [][64]u8,
    tags: [][]const u8,
};

pub const CompletionResult = union(enum) {
    accepted: caudex.canonical.CompletedWorkout,
    rejected: []const tracking.Issue,
};

pub const CompletionError = error{
    ExerciseBufferTooSmall,
    SetBufferTooSmall,
    MetricBufferTooSmall,
    TagBufferTooSmall,
    IssueBufferTooSmall,
};

pub const ModificationKind = enum {
    exercise_added,
    exercise_removed,
    exercise_reordered,
    set_added,
    set_removed,
    set_reordered,
    exercise_swapped,
    set_revised,
};

pub const Modification = struct {
    kind: ModificationKind,
    membership_id: tracking.Id,
    set_id: ?tracking.Id = null,
    prescribed_index: ?u16 = null,
    current_index: ?u16 = null,
};

fn matchesPrescription(set: tracking.TrackedSet, prescribed: tracking.PrescribedSet) bool {
    if (!set.kind.eql(prescribed.kind) or set.group != null or
        set.target_metrics.len != prescribed.target_metrics.len) return false;
    for (set.target_metrics, prescribed.target_metrics) |current, original| {
        if (!current.code.eql(original.code) or !std.meta.eql(current.value, original.value))
            return false;
    }
    return true;
}

pub fn collectModifications(workout: tracking.Workout, output: []Modification) error{OutputBufferTooSmall}![]const Modification {
    var written: usize = 0;
    for (workout.prescription, 0..) |prescribed, prescribed_index| {
        const current_index = findMembershipIndex(workout.exercises, prescribed.membership_id);
        if (current_index == null) {
            try appendModification(output, &written, .{ .kind = .exercise_removed, .membership_id = prescribed.membership_id, .prescribed_index = @intCast(prescribed_index) });
            continue;
        }
        if (current_index.? != prescribed_index)
            try appendModification(output, &written, .{ .kind = .exercise_reordered, .membership_id = prescribed.membership_id, .prescribed_index = @intCast(prescribed_index), .current_index = @intCast(current_index.?) });
        const current = workout.exercises[current_index.?];
        if (!current.exercise_id.eql(prescribed.exercise_id))
            try appendModification(output, &written, .{
                .kind = .exercise_swapped,
                .membership_id = current.id,
                .prescribed_index = @intCast(prescribed_index),
                .current_index = @intCast(current_index.?),
            });
        for (prescribed.sets, 0..) |prescribed_set, prescribed_set_index| {
            const current_set_index = findSetIndex(current.sets, prescribed_set.set_id);
            if (current_set_index == null) {
                try appendModification(output, &written, .{ .kind = .set_removed, .membership_id = prescribed.membership_id, .set_id = prescribed_set.set_id, .prescribed_index = @intCast(prescribed_set_index) });
            } else if (current_set_index.? != prescribed_set_index) {
                try appendModification(output, &written, .{ .kind = .set_reordered, .membership_id = prescribed.membership_id, .set_id = prescribed_set.set_id, .prescribed_index = @intCast(prescribed_set_index), .current_index = @intCast(current_set_index.?) });
            }
            if (current_set_index) |index| {
                if (!matchesPrescription(current.sets[index], prescribed_set))
                    try appendModification(output, &written, .{
                        .kind = .set_revised,
                        .membership_id = current.id,
                        .set_id = prescribed_set.set_id,
                        .prescribed_index = @intCast(prescribed_set_index),
                        .current_index = @intCast(index),
                    });
            }
        }
        for (current.sets, 0..) |set, current_set_index| {
            if (findPrescribedSetIndex(prescribed.sets, set.id) == null)
                try appendModification(output, &written, .{ .kind = .set_added, .membership_id = current.id, .set_id = set.id, .current_index = @intCast(current_set_index) });
        }
    }
    for (workout.exercises, 0..) |exercise, current_index| {
        if (findPrescriptionIndex(workout.prescription, exercise.id) == null)
            try appendModification(output, &written, .{ .kind = .exercise_added, .membership_id = exercise.id, .current_index = @intCast(current_index) });
    }
    return output[0..written];
}

pub const StateWriteProposal = struct {
    methodology_id: tracking.Id,
    methodology_version: []const u8,
    expected_revision: ?[]const u8,
    next_state: caudex.canonical.MethodologyState,
    accepted_at: tracking.Timestamp,
    evaluation_fingerprint: []const u8,
};

pub const StateAcceptanceResult = union(enum) {
    accepted: StateWriteProposal,
    rejected: []const tracking.Issue,
};

pub fn proposeStateAcceptance(evaluation: caudex.canonical.EvaluationResult, expected_revision: ?[]const u8, accepted_at: tracking.Timestamp, issues: []tracking.Issue) WorkflowError!StateAcceptanceResult {
    if (!evaluation.ok or evaluation.nextMethodologyState == null) {
        if (issues.len == 0) return error.IssueBufferTooSmall;
        issues[0] = .{ .code = issue_codes.invalid_evaluation, .category = .validation, .severity = .@"error", .message = "The evaluation has no methodology-state proposal to accept." };
        return .{ .rejected = issues[0..1] };
    }
    const methodology_id = tracking.Id.parse(evaluation.metadata.methodology.id) catch {
        if (issues.len == 0) return error.IssueBufferTooSmall;
        issues[0] = .{ .code = issue_codes.invalid_identifier, .category = .validation, .severity = .@"error", .message = "The evaluation methodology ID is invalid." };
        return .{ .rejected = issues[0..1] };
    };
    return .{ .accepted = .{
        .methodology_id = methodology_id,
        .methodology_version = evaluation.metadata.methodology.version,
        .expected_revision = expected_revision,
        .next_state = evaluation.nextMethodologyState.?,
        .accepted_at = accepted_at,
        .evaluation_fingerprint = evaluation.metadata.resultFingerprint,
    } };
}

fn appendModification(output: []Modification, written: *usize, value: Modification) error{OutputBufferTooSmall}!void {
    if (written.* >= output.len) return error.OutputBufferTooSmall;
    output[written.*] = value;
    written.* += 1;
}

fn findMembershipIndex(values: []const tracking.ExerciseMembership, id: tracking.Id) ?usize {
    for (values, 0..) |value, index| if (value.id.eql(id)) return index;
    return null;
}

fn findSetIndex(values: []const tracking.TrackedSet, id: tracking.Id) ?usize {
    for (values, 0..) |value, index| if (value.id.eql(id)) return index;
    return null;
}

fn findPrescriptionIndex(values: []const tracking.PrescribedExercise, id: tracking.Id) ?usize {
    for (values, 0..) |value, index| if (value.membership_id.eql(id)) return index;
    return null;
}

fn findPrescribedSetIndex(values: []const tracking.PrescribedSet, id: tracking.Id) ?usize {
    for (values, 0..) |value, index| if (value.set_id.eql(id)) return index;
    return null;
}

fn validateCompletion(workout: tracking.Workout, catalog_len: usize) ?tracking.Issue {
    if (workout.status != .completed or workout.completed_at == null)
        return completionIssue(issue_codes.workout_not_completed, "Only a completed tracked workout can be exported.");
    if (!provenanceConsistent(workout))
        return completionIssue(issue_codes.provenance_inconsistent, "Workout origin and provenance are inconsistent.");
    const over_limit = completionIssue(issue_codes.completion_limit_exceeded, "The workout or catalog exceeds the workflow limits.");
    if (catalog_len > tracking_protocol.max_catalog_entries or
        workout.exercises.len > max_template_exercises or
        workout.prescription.len > max_template_exercises) return over_limit;
    for (workout.prescription) |prescribed| {
        if (prescribed.tags.len > max_tags) return over_limit;
    }
    for (workout.exercises, 0..) |exercise, exercise_index| {
        if (exercise.sets.len > tracking_protocol.max_sets_per_exercise) return over_limit;
        for (workout.exercises[0..exercise_index]) |prior| {
            if (prior.id.eql(exercise.id))
                return completionIssue(issue_codes.duplicate_identifier, "Exercise membership IDs must be unique.");
        }
        for (exercise.sets, 0..) |set, set_index| {
            if (!tracking.validMetrics(set.target_metrics) or !tracking.validMetrics(set.actual_metrics) or
                (set.effort != null and !tracking.validEffort(set.effort.?)))
                return completionIssue(issue_codes.invalid_metric, "A set has an invalid target or actual metric.");
            if (setIdSeenBefore(workout.exercises, exercise_index, set_index, set.id))
                return completionIssue(issue_codes.duplicate_identifier, "Set IDs must be unique within a workout.");
            if (set.status == .open or
                (set.status != .skipped and set.actual_metrics.len == 0))
                return completionIssue(issue_codes.actual_value_required, "Every executed set requires actual performance values.");
        }
    }
    return null;
}

fn completionIssue(code: []const u8, message: []const u8) tracking.Issue {
    return .{ .code = code, .category = .validation, .severity = .@"error", .message = message };
}

fn exerciseNotes(
    exercise: tracking.ExerciseMembership,
    prescribed: ?tracking.PrescribedExercise,
) ?[]const u8 {
    if (exercise.annotations) |annotations| {
        if (annotations.notes) |notes| return notes;
    }
    return if (prescribed) |value| value.notes else null;
}

pub const HistoryResult = union(enum) {
    accepted: caudex.training.CompletedWorkout,
    rejected: []const tracking.Issue,
};

/// Projects each stable set once. Metrics, IDs and notes borrow from workout.
/// Hosts replace prior revisions of the same workout in their history snapshot.
pub fn completeForHistory(
    workout: tracking.Workout,
    catalog: caudex.training.ExerciseCatalog,
    exercises: []caudex.training.CompletedExercise,
    sets: []caudex.training.CompletedSet,
    issues: []tracking.Issue,
) CompletionError!HistoryResult {
    if (validateCompletion(workout, catalog.exercises.len)) |issue|
        return .{ .rejected = try completionReject(issues, issue) };
    if (exercises.len < workout.exercises.len) return error.ExerciseBufferTooSmall;
    var offset: usize = 0;
    for (workout.exercises, 0..) |exercise, index| {
        if (catalog.find(exercise.exercise_id) == null)
            return .{ .rejected = try completionReject(issues, missingExercise()) };
        if (exercise.sets.len > sets.len - offset) return error.SetBufferTooSmall;
        const start = offset;
        for (exercise.sets) |set| {
            sets[offset] = .{
                .id = set.id,
                .kind = set.kind,
                .actual_metrics = set.actual_metrics,
                .target_metrics = set.target_metrics,
                .completed_at = set.recorded_at,
                .status = switch (set.status) {
                    .completed => .completed,
                    .partial => .partial,
                    .failed => .failed,
                    .skipped => .skipped,
                    .open => unreachable,
                },
            };
            offset += 1;
        }
        const prescribed = findPrescription(workout.prescription, exercise.id);
        exercises[index] = .{
            .exercise_id = exercise.exercise_id,
            .sets = sets[start..offset],
            .tags = if (prescribed) |value| value.tags else &.{},
            .notes = exerciseNotes(exercise, prescribed),
        };
    }
    return .{ .accepted = .{
        .id = workout.id,
        .started_at = workout.started_at,
        .completed_at = workout.completed_at.?,
        .exercises = exercises[0..workout.exercises.len],
    } };
}

fn missingExercise() tracking.Issue {
    return completionIssue(issue_codes.catalog_reference_missing, "A tracked exercise is absent from the supplied catalog.");
}

pub fn completeForEvaluation(workout: tracking.Workout, catalog: []const caudex.canonical.Exercise, storage: CompletionStorage, issues: []tracking.Issue) CompletionError!CompletionResult {
    if (validateCompletion(workout, catalog.len)) |issue|
        return .{ .rejected = try completionReject(issues, issue) };
    if (storage.exercises.len < workout.exercises.len) return error.ExerciseBufferTooSmall;
    var set_offset: usize = 0;
    var metric_offset: usize = 0;
    var tag_offset: usize = 0;
    for (workout.exercises, 0..) |exercise, exercise_index| {
        if (!catalogContains(catalog, exercise.exercise_id.bytes))
            return .{ .rejected = try completionReject(issues, missingExercise()) };
        const set_end = std.math.add(usize, set_offset, exercise.sets.len) catch return error.SetBufferTooSmall;
        if (set_end > storage.sets.len) return error.SetBufferTooSmall;
        for (exercise.sets, set_offset..) |set, output_index| {
            const actual = try formatMetrics(set.actual_metrics, storage, &metric_offset);
            const targets = try formatMetrics(set.target_metrics, storage, &metric_offset);
            storage.sets[output_index] = .{
                .id = set.id.bytes,
                .kind = set.kind.bytes,
                .actualMetrics = actual,
                .targetMetrics = targets,
                .completedAt = if (set.recorded_at) |at| at.bytes else null,
                .status = switch (set.status) {
                    .completed => .completed,
                    .partial => .partial,
                    .failed => .failed,
                    .skipped => .skipped,
                    .open => unreachable,
                },
            };
        }
        const prescribed = findPrescription(workout.prescription, exercise.id);
        const tags = if (prescribed) |value| blk: {
            const tag_end = std.math.add(usize, tag_offset, value.tags.len) catch return error.TagBufferTooSmall;
            if (tag_end > storage.tags.len) return error.TagBufferTooSmall;
            for (value.tags, tag_offset..) |tag, index| storage.tags[index] = tag.bytes;
            const result = storage.tags[tag_offset..tag_end];
            tag_offset = tag_end;
            break :blk result;
        } else &.{};
        storage.exercises[exercise_index] = .{
            .exerciseId = exercise.exercise_id.bytes,
            .sets = storage.sets[set_offset..set_end],
            .tags = tags,
            .notes = exerciseNotes(exercise, prescribed),
        };
        set_offset = set_end;
    }
    return .{ .accepted = .{
        .id = workout.id.bytes,
        .startedAt = workout.started_at.bytes,
        .completedAt = workout.completed_at.?.bytes,
        .exercises = storage.exercises[0..workout.exercises.len],
    } };
}

fn formatMetrics(values: []const tracking.Metric, storage: CompletionStorage, offset: *usize) CompletionError![]const caudex.canonical.Metric {
    const end = std.math.add(usize, offset.*, values.len) catch return error.MetricBufferTooSmall;
    if (end > storage.metrics.len or end > storage.amount_bytes.len) return error.MetricBufferTooSmall;
    const start = offset.*;
    for (values, start..) |metric, index| {
        const amount = metric.value.value.format(&storage.amount_bytes[index]) catch return error.MetricBufferTooSmall;
        storage.metrics[index] = .{ .code = metric.code.bytes, .value = .{ .amount = amount, .unit = metric.value.unit.code() } };
    }
    offset.* = end;
    return storage.metrics[start..end];
}

fn provenanceConsistent(workout: tracking.Workout) bool {
    return switch (workout.origin) {
        .manual => workout.provenance == null and workout.prescription.len == 0,
        .template => workout.provenance != null and std.meta.activeTag(workout.provenance.?) == .template and workout.prescription.len > 0,
        .recommendation => blk: {
            if (workout.provenance == null or std.meta.activeTag(workout.provenance.?) != .recommendation or workout.prescription.len == 0)
                break :blk false;
            const value = workout.provenance.?.recommendation;
            break :blk value.input_fingerprint.len > 0 and value.result_fingerprint.len > 0 and value.methodology_version.len > 0;
        },
    };
}

fn setIdSeenBefore(exercises: []const tracking.ExerciseMembership, exercise_index: usize, set_index: usize, id: tracking.Id) bool {
    for (exercises[0..exercise_index]) |exercise| {
        for (exercise.sets) |set| if (set.id.eql(id)) return true;
    }
    for (exercises[exercise_index].sets[0..set_index]) |set| if (set.id.eql(id)) return true;
    return false;
}

fn findPrescription(values: []const tracking.PrescribedExercise, membership_id: tracking.Id) ?tracking.PrescribedExercise {
    for (values) |value| if (value.membership_id.eql(membership_id)) return value;
    return null;
}

fn completionReject(storage: []tracking.Issue, issue: tracking.Issue) CompletionError![]const tracking.Issue {
    if (storage.len == 0) return error.IssueBufferTooSmall;
    storage[0] = issue;
    return storage[0..1];
}

pub const ExecutionReference = struct {
    membership_id: tracking.Id,
    set_id: tracking.Id,
};

/// IDs follow the expanded prescription in membership order. The first
/// plan.steps.len references map execution order back to those stable IDs.
/// The plan must borrow the accepted recommendation's exercise slice.
pub fn instantiateExecution(
    result: caudex.canonical.RecommendationResult,
    plan: caudex.session_composer.execution.Plan,
    catalog: []const caudex.canonical.Exercise,
    input: RecommendationInstantiation,
    storage: InstantiationStorage,
    references: []ExecutionReference,
    issues: []tracking.Issue,
) WorkflowError!InstantiationResult {
    const source = result.recommendation orelse
        return reject(issues, issue_codes.invalid_recommendation, "Execution requires an accepted recommendation.");
    if (!result.ok or plan.conflict != null or source.exercises.ptr != plan.source.exercises.ptr or
        source.exercises.len != plan.source.exercises.len or catalog.len > tracking_protocol.max_catalog_entries)
        return reject(issues, issue_codes.invalid_recommendation, "Execution must be feasible and belong to the accepted recommendation.");

    const exercises = plan.recommendation.exercises;
    const count = recommendationSetCount(exercises) orelse
        return reject(issues, issue_codes.invalid_recommendation, "Execution exceeds workflow limits.");
    if (count == 0 or count != plan.steps.len)
        return reject(issues, issue_codes.invalid_recommendation, "Execution must cover every prescribed set.");
    if (references.len < count) return error.SetBufferTooSmall;

    var starts: [max_template_exercises]usize = undefined;
    var next = [_]usize{0} ** max_template_exercises;
    var offset: usize = 0;
    var metric_count: usize = 0;
    for (exercises, 0..) |exercise, i| {
        starts[i] = offset;
        offset += exercise.sets.len;
        for (exercise.sets) |set| {
            if (set.targetMetrics.len > tracking_protocol.max_metrics_per_set)
                return reject(issues, issue_codes.invalid_metric, "Execution exceeds the target metric bound.");
            for (set.targetMetrics) |metric| {
                if (metric.value.amount.len > 64 or metric.value.unit.len > 16)
                    return reject(issues, issue_codes.invalid_metric, "Invalid execution measurement.");
            }
            metric_count += set.targetMetrics.len;
        }
    }
    if (storage.metrics.len < metric_count) return error.MetricBufferTooSmall;
    var expanded = result;
    expanded.recommendation = plan.recommendation;
    const instantiated = try instantiateRecommendation(expanded, catalog, input, storage, issues);
    if (instantiated == .rejected) return instantiated;

    for (plan.steps, references[0..count]) |step, *reference| {
        const i = step.exercise_index;
        if (i >= exercises.len or step.set_index >= exercises[i].sets.len or step.set_index != next[i])
            return reject(issues, issue_codes.invalid_recommendation, "Invalid execution membership or local set order.");
        next[i] += 1;
        const set = &storage.sets[starts[i] + step.set_index];
        if (!tracking.validMetrics(set.target_metrics))
            return reject(issues, issue_codes.invalid_metric, "Invalid execution target metrics.");
        if (step.group) |group| {
            set.group = .{
                .id = tracking.Id.parse(group.id.bytes) catch
                    return reject(issues, issue_codes.invalid_identifier, "Invalid execution group ID."),
                .kind = switch (group.kind) {
                    .superset, .antagonist_pair => .superset,
                    .circuit, .giant_set => .circuit,
                },
            };
        }
        reference.* = .{ .membership_id = storage.exercises[i].id, .set_id = set.id };
    }
    return instantiated;
}

pub fn instantiateRecommendation(result: caudex.canonical.RecommendationResult, catalog: []const caudex.canonical.Exercise, input: RecommendationInstantiation, storage: InstantiationStorage, issues: []tracking.Issue) WorkflowError!InstantiationResult {
    const recommendation = if (result.ok) result.recommendation else null;
    if (recommendation == null) return reject(issues, issue_codes.invalid_recommendation, "The recommendation result has no accepted recommendation.");
    if (result.metadata.inputFingerprint.len == 0 or result.metadata.resultFingerprint.len == 0 or
        tracking.Timestamp.parse(input.created_at.bytes) catch null == null or
        tracking.Id.parse(input.accepted_recommendation_id.bytes) catch null == null)
        return reject(issues, issue_codes.invalid_recommendation, "Recommendation provenance or host-supplied time is invalid.");
    if (!validInstantiationIds(input.ids, recommendation.?.exercises))
        return reject(issues, issue_codes.invalid_identifier, "Instantiation IDs are missing, invalid, or duplicated.");
    const set_count = recommendationSetCount(recommendation.?.exercises) orelse
        return reject(issues, issue_codes.invalid_recommendation, "The recommendation exceeds supported set bounds.");
    if (storage.exercises.len < recommendation.?.exercises.len or storage.prescription_exercises.len < recommendation.?.exercises.len)
        return error.ExerciseBufferTooSmall;
    if (storage.sets.len < set_count or storage.prescription_sets.len < set_count)
        return error.SetBufferTooSmall;

    var set_offset: usize = 0;
    var metric_offset: usize = 0;
    for (recommendation.?.exercises, 0..) |exercise, exercise_index| {
        if (!catalogContains(catalog, exercise.exerciseId))
            return reject(issues, issue_codes.catalog_reference_missing, "A prescribed exercise is absent from the supplied catalog.");
        const set_start = set_offset;
        for (exercise.sets) |set| {
            const metrics = convertMetrics(set.targetMetrics, storage.metrics, &metric_offset) catch
                return reject(issues, issue_codes.invalid_metric, "A prescribed target metric is invalid.");
            const set_id = input.ids.set_ids[set_offset];
            const kind = tracking.Id.parse(set.kind) catch
                return reject(issues, issue_codes.invalid_identifier, "A prescribed set kind is invalid.");
            storage.sets[set_offset] = .{ .id = set_id, .kind = kind, .target_metrics = metrics };
            storage.prescription_sets[set_offset] = .{ .set_id = set_id, .kind = kind, .target_metrics = metrics };
            set_offset += 1;
        }
        const membership_id = input.ids.membership_ids[exercise_index];
        const exercise_id = tracking.Id.parse(exercise.exerciseId) catch
            return reject(issues, issue_codes.invalid_identifier, "A prescribed exercise ID is invalid.");
        storage.exercises[exercise_index] = .{
            .id = membership_id,
            .exercise_id = exercise_id,
            .sets = storage.sets[set_start..set_offset],
        };
        storage.prescription_exercises[exercise_index] = .{
            .membership_id = membership_id,
            .exercise_id = exercise_id,
            .sets = storage.prescription_sets[set_start..set_offset],
        };
    }
    return .{ .accepted = .{
        .id = input.ids.workout_id,
        .scope = input.scope,
        .revision = 1,
        .status = .active,
        .started_at = input.created_at,
        .timing = .{ .elapsed_ms = 0, .active_ms = 0 },
        .exercises = storage.exercises[0..recommendation.?.exercises.len],
        .origin = .recommendation,
        .provenance = .{ .recommendation = .{
            .accepted_recommendation_id = input.accepted_recommendation_id,
            .input_fingerprint = result.metadata.inputFingerprint,
            .result_fingerprint = result.metadata.resultFingerprint,
            .methodology_id = tracking.Id.parse(result.metadata.methodology.id) catch
                return reject(issues, issue_codes.invalid_identifier, "The methodology ID is invalid."),
            .methodology_version = result.metadata.methodology.version,
            .methodology_config_version = result.metadata.methodology.configVersion,
            .methodology_state_revision = input.methodology_state_revision,
            .methodology_state_fingerprint = input.methodology_state_fingerprint,
            .athlete_profile_id = input.athlete_profile_id,
            .athlete_profile_revision = input.athlete_profile_revision,
            .athlete_profile_fingerprint = input.athlete_profile_fingerprint,
            .training_location_id = input.training_location_id,
            .effective_equipment_ids = input.effective_equipment_ids,
            .available_minutes = input.available_minutes,
            .hard_maximum_minutes = input.hard_maximum_minutes,
            .session_goal_id = input.session_goal_id,
            .active_restriction_ids = input.active_restriction_ids,
        } },
        .prescription = storage.prescription_exercises[0..recommendation.?.exercises.len],
    } };
}

pub fn instantiateTemplate(template: WorkoutTemplate, catalog: []const caudex.canonical.Exercise, input: TemplateInstantiation, storage: InstantiationStorage, issues: []tracking.Issue) WorkflowError!InstantiationResult {
    if (!validTemplate(template) or tracking.Timestamp.parse(input.created_at.bytes) catch null == null)
        return reject(issues, issue_codes.invalid_template, "The template version or bounds are invalid.");
    const set_count = templateSetCount(template.exercises) orelse
        return reject(issues, issue_codes.invalid_template, "The template exceeds supported set bounds.");
    if (input.ids.membership_ids.len != template.exercises.len or input.ids.set_ids.len != set_count or !uniqueIds(input.ids.membership_ids) or !uniqueIds(input.ids.set_ids))
        return reject(issues, issue_codes.invalid_identifier, "Instantiation IDs are missing, invalid, or duplicated.");
    if (storage.exercises.len < template.exercises.len or storage.prescription_exercises.len < template.exercises.len)
        return error.ExerciseBufferTooSmall;
    if (storage.sets.len < set_count or storage.prescription_sets.len < set_count)
        return error.SetBufferTooSmall;
    var set_offset: usize = 0;
    for (template.exercises, 0..) |exercise, exercise_index| {
        if (!catalogContains(catalog, exercise.exercise_id.bytes))
            return reject(issues, issue_codes.catalog_reference_missing, "A template exercise is absent from the supplied catalog.");
        const set_start = set_offset;
        for (exercise.sets) |set| {
            const kind = set.kind orelse tracking.Id{ .bytes = "working" };
            const set_id = input.ids.set_ids[set_offset];
            storage.sets[set_offset] = .{ .id = set_id, .kind = kind, .target_metrics = set.target_metrics };
            storage.prescription_sets[set_offset] = .{ .set_id = set_id, .kind = kind, .target_metrics = set.target_metrics };
            set_offset += 1;
        }
        storage.exercises[exercise_index] = .{ .id = input.ids.membership_ids[exercise_index], .exercise_id = exercise.exercise_id, .sets = storage.sets[set_start..set_offset] };
        storage.prescription_exercises[exercise_index] = .{ .membership_id = input.ids.membership_ids[exercise_index], .exercise_id = exercise.exercise_id, .sets = storage.prescription_sets[set_start..set_offset], .notes = exercise.notes, .tags = exercise.tags };
    }
    return .{ .accepted = .{
        .id = input.ids.workout_id,
        .scope = input.scope,
        .revision = 1,
        .status = .active,
        .started_at = input.created_at,
        .timing = .{ .elapsed_ms = 0, .active_ms = 0 },
        .exercises = storage.exercises[0..template.exercises.len],
        .origin = .template,
        .provenance = .{ .template = .{ .template_id = template.id, .template_revision = template.revision } },
        .prescription = storage.prescription_exercises[0..template.exercises.len],
    } };
}

fn validTemplate(template: WorkoutTemplate) bool {
    if (template.schema_version != template_schema_version or template.exercises.len > max_template_exercises or
        template.display_name.len == 0 or template.display_name.len > 200 or template.tags.len > max_tags or
        tracking.Id.parse(template.id.bytes) catch null == null)
        return false;
    for (template.tags) |tag| if (tracking.Id.parse(tag.bytes) catch null == null) return false;
    for (template.exercises) |exercise| {
        if (tracking.Id.parse(exercise.exercise_id.bytes) catch null == null or exercise.tags.len > max_tags) return false;
        for (exercise.tags) |tag| if (tracking.Id.parse(tag.bytes) catch null == null) return false;
        for (exercise.sets) |set| {
            if (set.kind) |kind| if (tracking.Id.parse(kind.bytes) catch null == null) return false;
            for (set.target_metrics) |metric| {
                if (tracking.Id.parse(metric.code.bytes) catch null == null or metric.value.value.scale > tracking.Decimal.max_scale)
                    return false;
            }
        }
    }
    return templateSetCount(template.exercises) != null;
}

fn convertMetrics(values: []const caudex.canonical.Metric, storage: []tracking.Metric, offset: *usize) error{InvalidMetric}![]const tracking.Metric {
    const end = std.math.add(usize, offset.*, values.len) catch return error.InvalidMetric;
    if (end > storage.len) return error.InvalidMetric;
    const start = offset.*;
    for (values, start..) |metric, index| {
        storage[index] = .{
            .code = tracking.Id.parse(metric.code) catch return error.InvalidMetric,
            .value = .{
                .value = tracking.Decimal.parse(metric.value.amount) catch return error.InvalidMetric,
                .unit = caudex.primitives.Unit.parse(metric.value.unit) catch return error.InvalidMetric,
            },
        };
    }
    offset.* = end;
    return storage[start..end];
}

fn validInstantiationIds(ids: InstantiationIds, exercises: []const caudex.canonical.ExerciseRecommendation) bool {
    const set_count = recommendationSetCount(exercises) orelse return false;
    return tracking.Id.parse(ids.workout_id.bytes) catch null != null and
        ids.membership_ids.len == exercises.len and ids.set_ids.len == set_count and
        uniqueIds(ids.membership_ids) and uniqueIds(ids.set_ids);
}

fn uniqueIds(ids: []const tracking.Id) bool {
    for (ids, 0..) |id, index| {
        if (tracking.Id.parse(id.bytes) catch null == null) return false;
        for (ids[0..index]) |prior| if (prior.eql(id)) return false;
    }
    return true;
}

fn catalogContains(catalog: []const caudex.canonical.Exercise, id: []const u8) bool {
    for (catalog) |exercise| if (std.mem.eql(u8, exercise.id, id)) return true;
    return false;
}

fn recommendationSetCount(exercises: []const caudex.canonical.ExerciseRecommendation) ?usize {
    var count: usize = 0;
    if (exercises.len > max_template_exercises) return null;
    for (exercises) |exercise| {
        count = std.math.add(usize, count, exercise.sets.len) catch return null;
        if (count > max_template_sets) return null;
    }
    return count;
}

fn templateSetCount(exercises: []const TemplateExercise) ?usize {
    var count: usize = 0;
    for (exercises) |exercise| {
        if (exercise.tags.len > max_tags) return null;
        count = std.math.add(usize, count, exercise.sets.len) catch return null;
        if (count > max_template_sets) return null;
    }
    return count;
}

fn reject(storage: []tracking.Issue, code: []const u8, message: []const u8) WorkflowError!InstantiationResult {
    if (storage.len == 0) return error.IssueBufferTooSmall;
    storage[0] = .{ .code = code, .category = .validation, .severity = .@"error", .message = message };
    return .{ .rejected = storage[0..1] };
}

const conditioning = caudex.session_composer.conditioning;

// The tracking protocol has no watt or bpm unit. Encode whole counts under
// unit-qualified metric codes so existing portable readers can retain them.
const ConditioningMetric = enum {
    duration,
    distance,
    pace_seconds_per_km,
    power_watts,
    zone_min_bpm,
    zone_max_bpm,
    heart_rate_bpm,

    fn unit(self: ConditioningMetric) caudex.primitives.Unit {
        return switch (self) {
            .duration, .pace_seconds_per_km => .s,
            .distance => .m,
            .power_watts, .zone_min_bpm, .zone_max_bpm, .heart_rate_bpm => .count,
        };
    }

    fn encode(self: ConditioningMetric, amount: u32) tracking.Metric {
        return .{
            .code = .{ .bytes = @tagName(self) },
            .value = .{ .value = .{ .mantissa = amount, .scale = 0 }, .unit = self.unit() },
        };
    }
};

fn conditioningTargets(target: conditioning.Target, storage: *[6]tracking.Metric) ![]const tracking.Metric {
    try target.validate();
    var count: usize = 1;
    storage[0] = ConditioningMetric.duration.encode(target.seconds);
    if (target.meters) |meters| {
        storage[count] = ConditioningMetric.distance.encode(meters);
        count += 1;
    }
    if (target.seconds_per_km) |pace| {
        storage[count] = ConditioningMetric.pace_seconds_per_km.encode(pace);
        count += 1;
    }
    if (target.watts) |watts| {
        storage[count] = ConditioningMetric.power_watts.encode(watts);
        count += 1;
    }
    if (target.zone) |zone| {
        storage[count] = ConditioningMetric.zone_min_bpm.encode(zone.min_bpm);
        storage[count + 1] = ConditioningMetric.zone_max_bpm.encode(zone.max_bpm);
        count += 2;
    }
    return storage[0..count];
}

/// One template set per expanded phase. The result borrows both caller buffers.
/// Reserve up to six metrics per phase and retain the assigned set IDs for replay.
pub fn conditioningTemplateSets(
    phases: []const conditioning.Phase,
    sets: []TemplateSet,
    metrics: []tracking.Metric,
) ![]const TemplateSet {
    if (phases.len == 0 or phases.len > conditioning.max_phases) return error.InvalidConditioning;
    if (sets.len < phases.len) return error.SetBufferTooSmall;
    var offset: usize = 0;
    for (phases, sets[0..phases.len]) |phase, *set| {
        var buffer: [6]tracking.Metric = undefined;
        const goals = try conditioningTargets(phase.target, &buffer);
        if (metrics.len - offset < goals.len) return error.MetricBufferTooSmall;
        const targets = metrics[offset..][0..goals.len];
        @memcpy(targets, goals);
        set.* = .{ .kind = phase.kind.id(), .target_metrics = targets };
        offset += goals.len;
    }
    return sets[0..phases.len];
}

/// Borrow up to four caller-owned metrics for CompleteSetCommand.actual_metrics.
pub fn conditioningActualMetrics(
    actual: conditioning.Actual,
    metrics: []tracking.Metric,
) ![]const tracking.Metric {
    try actual.validate();
    var count: usize = 0;
    for ([_]?tracking.Metric{
        ConditioningMetric.duration.encode(actual.seconds),
        if (actual.meters) |m| ConditioningMetric.distance.encode(m) else null,
        if (actual.watts) |w| ConditioningMetric.power_watts.encode(w) else null,
        if (actual.bpm) |bpm| ConditioningMetric.heart_rate_bpm.encode(bpm) else null,
    }) |entry| {
        const metric = entry orelse continue;
        if (count == metrics.len) return error.MetricBufferTooSmall;
        metrics[count] = metric;
        count += 1;
    }
    return metrics[0..count];
}

fn decodeConditioningActual(metrics: []const tracking.Metric) !conditioning.Actual {
    if (metrics.len > 4 or !tracking.validMetrics(metrics)) return error.InvalidConditioning;
    var seen = std.EnumSet(ConditioningMetric).initEmpty();
    var actual = conditioning.Actual{ .seconds = 0 };
    for (metrics) |metric| {
        const code = std.meta.stringToEnum(ConditioningMetric, metric.code.bytes) orelse
            return error.InvalidConditioning;
        if (seen.contains(code) or metric.value.unit != code.unit() or metric.value.value.scale != 0)
            return error.InvalidConditioning;
        seen.insert(code);
        const amount = std.math.cast(u32, metric.value.value.mantissa) orelse
            return error.InvalidConditioning;
        switch (code) {
            .duration => actual.seconds = amount,
            .distance => actual.meters = amount,
            .power_watts => actual.watts = amount,
            .heart_rate_bpm => actual.bpm = std.math.cast(u16, amount) orelse
                return error.InvalidConditioning,
            else => return error.InvalidConditioning,
        }
    }
    if (!seen.contains(.duration)) return error.InvalidConditioning;
    try actual.validate();
    return actual;
}

/// Recover actuals against the accepted phase order. Reject edited targets or
/// rearranged IDs instead of attributing an effort to a different interval.
pub fn conditioningLogs(
    phases: []const conditioning.Phase,
    set_ids: []const tracking.Id,
    sets: []const tracking.TrackedSet,
    output: []conditioning.Log,
) ![]const conditioning.Log {
    if (phases.len == 0 or phases.len > conditioning.max_phases or phases.len != sets.len or
        phases.len != set_ids.len or !uniqueIds(set_ids)) return error.InvalidConditioning;
    if (output.len < sets.len) return error.OutputBufferTooSmall;
    for (phases, set_ids, sets, output[0..sets.len]) |phase, id, set, *log| {
        var buffer: [6]tracking.Metric = undefined;
        if (!set.id.eql(id) or !matchesPrescription(set, .{
            .set_id = id,
            .kind = phase.kind.id(),
            .target_metrics = try conditioningTargets(phase.target, &buffer),
        })) return error.InvalidConditioning;
        log.* = switch (set.status) {
            .completed, .partial => .{
                .status = if (set.status == .partial) .partial else .completed,
                .actual = try decodeConditioningActual(set.actual_metrics),
            },
            .open, .skipped => if (set.actual_metrics.len == 0)
                .{ .status = if (set.status == .open) .open else .skipped }
            else
                return error.InvalidConditioning,
            .failed => .{
                .status = .failed,
                .actual = if (set.actual_metrics.len == 0) null else try decodeConditioningActual(set.actual_metrics),
            },
        };
    }
    return output[0..sets.len];
}
