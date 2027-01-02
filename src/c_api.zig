const std = @import("std");
const caudex = @import("caudex");
const canonical = caudex.canonical;
const canonical_json = caudex.canonical_json;
const athlete_profile = caudex.athlete_profile;
const double_progression = caudex.double_progression;
const discovery = caudex.discovery;
const engine = caudex.engine;
const methodology = caudex.methodology;
const primitives = caudex.primitives;
const programming = caudex.programming;
const exercise_policy = caudex.progression.policy;
const program_planning = caudex.program_planning;
const session_composer = caudex.session_composer;
const exercise_selection = caudex.exercise_selection;
const planning_model = caudex.planning.problem;
const planning = caudex.planning;
const planning_build = caudex.planning.build;
const program_intent = caudex.programs.intent;
const program_compiler = caudex.programs.compiler;
const translateGoalSet = program_compiler.translateGoalSet;
const rpe_top_set_backoff = caudex.rpe_top_set_backoff;
const training = caudex.training;
const volume = caudex.volume;
const tracking = @import("caudex_tracking");
const tracking_protocol = @import("caudex_tracking_protocol");
const workflows = @import("caudex_workflows");
const portable = @import("caudex_portable");

pub const abi_version: u32 = 2;
// The C contract intentionally exposes a smaller result bound than the
// portable request envelope. Keep this separate from the input limit so a
// caller can never infer an unbounded output allocation from a valid request.
const max_result_bytes: usize = 1 * 1024 * 1024;
pub const max_execution_request_bytes: usize = portable.max_input_bytes + 1024;
const tracking_workspace_items: usize = 4096;

pub const Status = enum(c_int) {
    ok = 0,
    invalid_argument = 1,
    out_of_memory = 2,
    invalid_request = 3,
    unsupported_version = 4,
    unsupported_methodology = 5,
    output_limit_reached = 6,
    insufficient_output = 7,
    input_limit_reached = 8,
    internal_error = 255,
};

const OwnedBuffer = struct {
    data: ?[*]u8 = null,
    len: usize = 0,
    capacity: usize = 0,
};

const RuntimeAllocator = std.heap.DebugAllocator(.{});

pub const Runtime = struct {
    debug_allocator: RuntimeAllocator,

    fn allocator(self: *Runtime) std.mem.Allocator {
        return self.debug_allocator.allocator();
    }
};

// Export spelling is part of the host ABI.
// zwanzig-disable-next-line: identifier-style
pub export fn caudex_abi_version() callconv(.c) u32 {
    return abi_version;
}

// zwanzig-disable-next-line: identifier-style
pub export fn caudex_runtime_create(
    out_runtime: ?*?*Runtime,
) callconv(.c) Status {
    const destination = out_runtime orelse return .invalid_argument;
    const runtime = std.heap.page_allocator.create(Runtime) catch
        return .out_of_memory;
    runtime.* = .{ .debug_allocator = .init };
    destination.* = runtime;
    return .ok;
}

// zwanzig-disable-next-line: identifier-style
pub export fn caudex_runtime_destroy(runtime: ?*Runtime) callconv(.c) void {
    if (runtime) |value| {
        _ = value.debug_allocator.deinit();
        std.heap.page_allocator.destroy(value);
    }
}

// zwanzig-disable-next-line: identifier-style
pub export fn caudex_runtime_execute(
    runtime: ?*Runtime,
    request_data: ?[*]const u8,
    request_len: usize,
    output_data: ?[*]u8,
    output_capacity: usize,
    out_required: ?*usize,
) callconv(.c) Status {
    const active = runtime orelse return .invalid_argument;
    const required = out_required orelse return .invalid_argument;
    required.* = 0;
    if (request_data == null and request_len != 0) return .invalid_argument;
    if (output_data == null and output_capacity != 0) return .invalid_argument;
    if (request_len > max_execution_request_bytes) return .input_limit_reached;
    const input = if (request_len == 0)
        @as([]const u8, &.{})
    else
        request_data.?[0..request_len];

    var result: OwnedBuffer = .{};
    executeDispatch(active, input, &result) catch |err| return statusForError(err);
    defer if (result.data) |data| active.allocator().free(data[0..result.capacity]);
    required.* = result.len;
    if (output_capacity < result.len) return .insufficient_output;
    if (result.len != 0) @memcpy(output_data.?[0..result.len], result.data.?[0..result.len]);
    return .ok;
}

const ExecuteError = canonical_json.DecodeError || engine.RecommendError ||
    error{ InvalidRequest, PayloadTooLarge };

const ExecutionRequest = struct {
    schemaVersion: u32,
    operation: discovery.ExecutionOperation,
    diagnostics: bool = false,
    payload: std.json.Value,
};

fn executeDispatch(runtime: *Runtime, input: []const u8, out: *OwnedBuffer) ExecuteError!void {
    const document = try canonical_json.decodeValue(ExecutionRequest, runtime.allocator(), input, .{ .max_input_bytes = max_execution_request_bytes, .max_collection_items = 100_000 });
    defer document.deinit();
    if (document.value.schemaVersion != 1) return error.UnsupportedVersion;
    const payload = runtime.allocator().alloc(u8, portable.max_input_bytes) catch return error.OutOfMemory;
    defer runtime.allocator().free(payload);
    var writer: std.Io.Writer = .fixed(payload);
    std.json.Stringify.value(document.value.payload, .{}, &writer) catch return error.PayloadTooLarge;
    return switch (document.value.operation) {
        .resolveTrainingContext => executeContextResolution(runtime, writer.buffered(), out),
        .recommend => executeRecommendation(runtime, writer.buffered(), out, document.value.diagnostics),
        .evaluate => executeEvaluation(runtime, writer.buffered(), out, document.value.diagnostics),
        .recommendProgram => executeProgramRecommendation(runtime, writer.buffered(), out, document.value.diagnostics),
        .evaluateProgram => executeProgramEvaluation(runtime, writer.buffered(), out, document.value.diagnostics),
        .applyTrackingCommand => executeTrackingCommand(runtime, writer.buffered(), out),
        .applyTrackingBatch => executeTrackingBatch(runtime, writer.buffered(), out),
        .instantiateRecommendation => executeRecommendationInstantiation(runtime, writer.buffered(), out),
        .instantiateTemplate => executeTemplateInstantiation(runtime, writer.buffered(), out),
        .completeForEvaluation => executeCompletionConversion(runtime, writer.buffered(), out),
        .listMethodologies => executeListMethodologies(runtime, writer.buffered(), out),
        .describeMethodology => executeDescribeMethodology(runtime, writer.buffered(), out),
        .validateMethodologyConfig => executeMethodologyValidation(runtime, writer.buffered(), false, out),
        .validateMethodologyState => executeMethodologyValidation(runtime, writer.buffered(), true, out),
        .listCapabilities => executeListCapabilities(runtime, writer.buffered(), out),
        .exportPortable => executePortableExport(runtime, writer.buffered(), out),
        .validatePortableImport => executePortableImportValidation(runtime, writer.buffered(), out),
        .composeSession => executeComposeSession(runtime, writer.buffered(), out),
        .validateProgramDefinition => executeProgramDefinitionValidation(runtime, writer.buffered(), out),
        .instantiateProgram => executeProgramInstantiation(runtime, writer.buffered(), out),
        .prepareProgram => executeProgramPreparation(runtime, writer.buffered(), out),
        .resolvePlannedSession => executePlannedSessionResolution(runtime, writer.buffered(), out),
        .programVisit => executeProgramVisit(runtime, writer.buffered(), out),
        .validateProgramSnapshot => executeProgramSnapshotValidation(runtime, writer.buffered(), out),
        .acceptProgramAdvancement => executeProgramAcceptance(runtime, writer.buffered(), out),
        .proposeProgramAdvancement => executeProgramAdvancement(runtime, writer.buffered(), out),
        .rankExercises => executeExerciseSelection(runtime, writer.buffered(), out, false),
        .findSubstitutes => executeExerciseSelection(runtime, writer.buffered(), out, true),
        .calculateVolume => executeVolumeCalculation(runtime, writer.buffered(), out),
        .estimateVolume => executeVolumeEstimate(runtime, writer.buffered(), out),
        .reviewPreferences => {
            const preferences = caudex.programs.preferences;
            const request = try canonical_json.decodeValue(preferences.Request, runtime.allocator(), writer.buffered(), .{ .max_collection_items = 16_384 });
            defer request.deinit();
            if (request.value.version != 1) return error.UnsupportedVersion;
            const sources = try runtime.allocator().alloc(preferences.Source, preferences.max_events);
            defer runtime.allocator().free(sources);
            const review = preferences.review(request.value, sources) catch return error.InvalidRequest;
            return encodeOwned(runtime, review, out);
        },
        .adaptVolume => {
            const bytes = caudex.adaptive_workflow.run(runtime.allocator(), writer.buffered()) catch |err| return switch (err) {
                error.OutOfMemory => error.OutOfMemory,
                error.OutputLimitReached => error.OutputLimitReached,
                error.InvalidInput => error.InvalidRequest,
            };
            errdefer runtime.allocator().free(bytes);
            if (bytes.len > max_result_bytes) return error.OutputLimitReached;
            out.* = .{ .data = bytes.ptr, .len = bytes.len, .capacity = bytes.len };
        },
    };
}

fn executeVolumeCalculation(runtime: *Runtime, input: []const u8, out: *OwnedBuffer) ExecuteError!void {
    const request = try canonical_json.decodeValue(
        canonical.VolumeCalculateRequest,
        runtime.allocator(),
        input,
        .{ .max_collection_items = 100_000 },
    );
    defer request.deinit();
    if (request.value.schemaVersion != 1) return error.UnsupportedVersion;
    var arena = std.heap.ArenaAllocator.init(runtime.allocator());
    defer arena.deinit();
    const allocator = arena.allocator();
    const policy = try translateVolumePolicy(allocator, request.value.policy);
    const targets = try translateVolumeTargets(allocator, request.value.targets);
    const prescribed = try translatePrescribedWorkouts(allocator, request.value.prescribedWorkouts);
    var owned = volume.calculate(runtime.allocator(), .{
        .catalog = try translateCatalog(allocator, request.value.catalog),
        .history = try translateHistory(allocator, request.value.history),
        .prescribed_workouts = prescribed,
        .targets = targets,
        .policy = policy,
        .scope = try translateVolumeScope(request.value.scope),
    }) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => error.InvalidRequest,
    };
    defer owned.deinit();
    return encodeOwned(runtime, try canonicalVolumeState(allocator, owned.state), out);
}

fn executeVolumeEstimate(runtime: *Runtime, input: []const u8, out: *OwnedBuffer) ExecuteError!void {
    const request = try canonical_json.decodeValue(
        canonical.VolumeEstimateRequest,
        runtime.allocator(),
        input,
        .{ .max_collection_items = 100_000 },
    );
    defer request.deinit();
    if (request.value.schemaVersion != 1) return error.UnsupportedVersion;
    var arena = std.heap.ArenaAllocator.init(runtime.allocator());
    defer arena.deinit();
    const allocator = arena.allocator();
    const policy = try translateVolumePolicy(allocator, request.value.policy);
    const work = allocator.alloc(volume.ProposedWork, request.value.work.len) catch
        return error.OutOfMemory;
    for (request.value.work, work) |source, *target| target.* = .{
        .exercise_id = primitives.Id.parse(source.exerciseId) catch return error.InvalidRequest,
        .set_count = source.setCount,
        .kind = primitives.Id.parse(source.kind) catch return error.InvalidRequest,
    };
    var owned = volume.estimate(
        runtime.allocator(),
        try translateCatalog(allocator, request.value.catalog),
        work,
        policy,
    ) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => error.InvalidRequest,
    };
    defer owned.deinit();
    const impacts = allocator.alloc(canonical.VolumeImpact, owned.muscles.len) catch
        return error.OutOfMemory;
    for (owned.muscles, impacts) |source, *target| target.* = .{
        .muscleId = source.muscle_id.bytes,
        .rawSets = source.raw_sets,
        .credit = source.credit,
    };
    return encodeOwned(runtime, canonical.VolumeEstimateResult{
        .policyId = policy.id.bytes,
        .policyVersion = policy.version,
        .muscles = impacts,
    }, out);
}

fn executeExerciseSelection(runtime: *Runtime, input: []const u8, out: *OwnedBuffer, substitution: bool) ExecuteError!void {
    var arena = std.heap.ArenaAllocator.init(runtime.allocator());
    defer arena.deinit();
    const allocator = arena.allocator();
    if (substitution) {
        const request = try canonical_json.decodeValue(canonical.ExerciseSubstitutionRequest, allocator, input, .{ .max_collection_items = 100_000 });
        defer request.deinit();
        if (request.value.schemaVersion != 1) return error.UnsupportedVersion;
        const catalog = try translateCatalog(allocator, request.value.catalog);
        try validateSelectionLimits(catalog.exercises.len, request.value.alternativeLimit, request.value.rejectionLimit);
        const role = try translateSelectionRole(allocator, request.value.role);
        const context = try translateSelectionContext(allocator, request.value.context);
        const candidate_count = std.math.add(usize, request.value.alternativeLimit, 1) catch return error.OutputLimitReached;
        const candidates = try allocator.alloc(exercise_selection.Candidate, candidate_count);
        const rejected = try allocator.alloc(exercise_selection.Rejected, request.value.rejectionLimit);
        const result = exercise_selection.findSubstitutes(.{ .exercise = primitives.Id.parse(request.value.exerciseId) catch return error.InvalidRequest, .role = role, .catalog = catalog, .context = context, .alternative_limit = request.value.alternativeLimit, .rejection_limit = request.value.rejectionLimit }, candidates, rejected) catch |err| return switch (err) {
            error.InvalidPolicy => error.InvalidRequest,
            error.OutputTooSmall, error.LimitExceeded => error.OutputLimitReached,
        };
        return encodeOwned(runtime, try selectionResultToCanonical(allocator, result), out);
    }
    const request = try canonical_json.decodeValue(canonical.ExerciseSelectionRequest, allocator, input, .{ .max_collection_items = 100_000 });
    defer request.deinit();
    if (request.value.schemaVersion != 1) return error.UnsupportedVersion;
    const catalog = try translateCatalog(allocator, request.value.catalog);
    try validateSelectionLimits(catalog.exercises.len, request.value.alternativeLimit, request.value.rejectionLimit);
    const role = try translateSelectionRole(allocator, request.value.role);
    const context = try translateSelectionContext(allocator, request.value.context);
    const candidate_count = std.math.add(usize, request.value.alternativeLimit, 1) catch return error.OutputLimitReached;
    const candidates = try allocator.alloc(exercise_selection.Candidate, candidate_count);
    const rejected = try allocator.alloc(exercise_selection.Rejected, request.value.rejectionLimit);
    const result = exercise_selection.rankExercises(.{ .role = role, .catalog = catalog, .context = context, .alternative_limit = request.value.alternativeLimit, .rejection_limit = request.value.rejectionLimit }, candidates, rejected) catch |err| return switch (err) {
        error.InvalidPolicy => error.InvalidRequest,
        error.OutputTooSmall, error.LimitExceeded => error.OutputLimitReached,
    };
    return encodeOwned(runtime, try selectionResultToCanonical(allocator, result), out);
}

fn validateSelectionLimits(catalog_count: usize, alternative_limit: usize, rejection_limit: usize) ExecuteError!void {
    if (catalog_count > exercise_selection.max_catalog_exercises or
        alternative_limit > exercise_selection.max_alternatives or
        rejection_limit > exercise_selection.max_rejections) return error.OutputLimitReached;
}

fn translateSelectionRole(allocator: std.mem.Allocator, value: canonical.ExerciseSelectionRole) ExecuteError!exercise_selection.Role {
    return .{ .target_muscles = try translateIds(allocator, value.targetMuscles), .movement_patterns = try translateIds(allocator, value.movementPatterns), .exercise_families = try translateIds(allocator, value.exerciseFamilies), .fixed_exercise_id = if (value.fixedExerciseId) |id| primitives.Id.parse(id) catch return error.InvalidRequest else null, .progression_requirement = if (value.progressionRequirement) |r| @enumFromInt(@intFromEnum(r)) else null, .required_laterality = value.requiredLaterality, .required_structural_type = if (value.requiredStructuralType) |kind| @tagName(kind) else null };
}

fn translateSelectionContext(allocator: std.mem.Allocator, value: canonical.ExerciseSelectionContext) ExecuteError!exercise_selection.Context {
    return .{ .preference_review = value.preferenceReview, .available_equipment_ids = if (value.availableEquipmentIds) |ids| try translateIds(allocator, ids) else null, .excluded_restriction_ids = try translateIds(allocator, value.excludedRestrictionIds), .excluded_exercise_ids = try translateIds(allocator, value.excludedExerciseIds), .recent_exercise_ids = try translateIds(allocator, value.recentExerciseIds), .already_selected_exercise_ids = try translateIds(allocator, value.alreadySelectedExerciseIds), .already_selected_family_ids = try translateIds(allocator, value.alreadySelectedFamilyIds), .policy = .{ .preferred_exercises = try translateIds(allocator, value.policy.preferredExercises), .disliked_exercises = try translateIds(allocator, value.policy.dislikedExercises), .excluded_exercises = try translateIds(allocator, value.policy.excludedExercises), .continuity = @enumFromInt(@intFromEnum(value.policy.continuity)), .preferred_family_ids = try translateIds(allocator, value.policy.preferredFamilyIds), .dislike_penalty = value.policy.dislikePenalty, .preference_bonus = value.policy.preferenceBonus, .continuity_bonus = value.policy.continuityBonus, .novelty_bonus = value.policy.noveltyBonus, .overlap_penalty = value.policy.overlapPenalty } };
}

fn selectionResultToCanonical(allocator: std.mem.Allocator, value: exercise_selection.Result) ExecuteError!canonical.ExerciseSelectionResult {
    const alternatives = try allocator.alloc(canonical.ExerciseSelectionCandidate, value.alternatives.len);
    for (value.alternatives, alternatives) |source, *target| target.* = try selectionCandidateToCanonical(allocator, source);
    const rejected = try allocator.alloc(canonical.ExerciseSelectionRejected, value.rejected.len);
    for (value.rejected, rejected) |source, *target| target.* = .{ .exerciseId = source.exercise.id.bytes, .reason = @enumFromInt(@intFromEnum(source.reason)) };
    return .{ .selected = if (value.selected) |selected| try selectionCandidateToCanonical(allocator, selected.*) else null, .alternatives = alternatives, .rejected = rejected, .unsatisfiable = value.unsatisfiable, .conflict = if (value.conflict) |conflict| @enumFromInt(@intFromEnum(conflict)) else null, .progressionStateTransfer = @enumFromInt(@intFromEnum(value.progression_state_transfer)) };
}

fn selectionCandidateToCanonical(allocator: std.mem.Allocator, value: exercise_selection.Candidate) ExecuteError!canonical.ExerciseSelectionCandidate {
    const reasons = try allocator.alloc(@typeInfo(@TypeOf((canonical.ExerciseSelectionCandidate{ .exerciseId = "", .score = .{} }).reasons)).pointer.child, value.reasonSlice().len);
    for (value.reasonSlice(), reasons) |source, *target| target.* = @enumFromInt(@intFromEnum(source));
    const score = value.score;
    return .{ .exerciseId = value.exercise.id.bytes, .name = value.exercise.name, .score = .{ .targetMatch = score.target_match, .movementMatch = score.movement_match, .familyMatch = score.family_match, .preference = score.preference, .continuity = score.continuity, .novelty = score.novelty, .overlap = score.overlap, .equipmentConvenience = score.equipment_convenience, .substitutionSimilarity = score.substitution_similarity, .total = score.total() }, .reasons = reasons };
}

fn executeProgramDefinitionValidation(
    runtime: *Runtime,
    input: []const u8,
    out: *OwnedBuffer,
) ExecuteError!void {
    const request = try canonical_json.decodeValue(
        canonical.ProgramDefinitionValidationRequest,
        runtime.allocator(),
        input,
        .{ .max_collection_items = 100_000 },
    );
    defer request.deinit();
    if (request.value.schemaVersion != program_planning.schema_version) {
        return error.UnsupportedVersion;
    }
    var arena = std.heap.ArenaAllocator.init(runtime.allocator());
    defer arena.deinit();
    const allocator = arena.allocator();
    if (program_compiler.isAuthored(request.value.definition)) {
        const result = program_compiler.compile(allocator, request.value.definition) catch |err|
            return mapProgramCompilerError(err);
        const validation: canonical.ProgramDefinitionValidationResult = switch (result) {
            .invalid => |issue| .{ .valid = false, .issues = &.{issue} },
            .compiled => |compiled| .{
                .valid = true,
                .issues = &.{},
                .normalizedDefinition = compiled.document,
            },
        };
        return encodeOwned(runtime, validation, out);
    }
    const definition = try translateProgramDefinition(allocator, request.value.definition);
    const domain_issues = allocator.alloc(program_planning.Issue, 128) catch
        return error.OutOfMemory;
    const issues = program_planning.validateDefinition(definition, domain_issues) catch
        return error.OutputLimitReached;
    const wire_issues = try programPlanningIssuesToCanonical(allocator, issues);
    return encodeOwned(runtime, canonical.ProgramDefinitionValidationResult{
        .valid = wire_issues.len == 0,
        .issues = wire_issues,
    }, out);
}

fn executeProgramInstantiation(
    runtime: *Runtime,
    input: []const u8,
    out: *OwnedBuffer,
) ExecuteError!void {
    const request = try canonical_json.decodeValue(
        canonical.ProgramInstantiationRequest,
        runtime.allocator(),
        input,
        .{ .max_collection_items = 100_000 },
    );
    defer request.deinit();
    if (request.value.schemaVersion != program_planning.schema_version) {
        return error.UnsupportedVersion;
    }
    var arena = std.heap.ArenaAllocator.init(runtime.allocator());
    defer arena.deinit();
    const allocator = arena.allocator();
    if (program_compiler.isAuthored(request.value.definition)) {
        const saved = program_compiler.instantiate(allocator, request.value) catch |err|
            return mapProgramCompilerError(err);
        return encodeOwned(runtime, saved, out);
    }
    const definition = try translateProgramDefinition(allocator, request.value.definition);
    var issue_storage: [128]program_planning.Issue = undefined;
    const issues = program_planning.validateDefinition(definition, &issue_storage) catch
        return error.OutputLimitReached;
    if (issues.len != 0) return error.InvalidRequest;
    _ = primitives.Id.parse(request.value.instanceId) catch return error.InvalidRequest;
    _ = primitives.Id.parse(request.value.athleteId) catch return error.InvalidRequest;
    if (request.value.startedOn) |date| if (!program_planning.validDate(date)) return error.InvalidRequest;

    const reference = canonicalDefinitionReference(request.value.definition);
    const instance = canonical.ProgramInstanceDocument{
        .id = request.value.instanceId,
        .athleteId = request.value.athleteId,
        .definition = reference,
        .startedOn = request.value.startedOn,
        .lifecycle = request.value.lifecycle,
        .configuration = request.value.configuration,
    };
    return encodeOwned(runtime, canonical.ProgramInstantiationResult{
        .instance = instance,
        .state = programPlanningStateToCanonical(
            program_planning.initialState(try translateProgramInstance(instance)),
            reference,
            request.value.strategyState,
        ),
    }, out);
}

fn mapProgramCompilerError(err: anyerror) ExecuteError {
    return switch (err) {
        error.OutputLimitReached => error.OutputLimitReached,
        error.OutOfMemory => error.OutOfMemory,
        error.UnsupportedVersion => error.UnsupportedVersion,
        else => error.InvalidRequest,
    };
}

fn executeProgramPreparation(
    runtime: *Runtime,
    input: []const u8,
    out: *OwnedBuffer,
) ExecuteError!void {
    const request = try canonical_json.decodeValue(
        program_compiler.Prepare,
        runtime.allocator(),
        input,
        .{ .max_collection_items = 100_000 },
    );
    defer request.deinit();
    if (request.value.schemaVersion != 1) return error.UnsupportedVersion;
    var arena = std.heap.ArenaAllocator.init(runtime.allocator());
    defer arena.deinit();
    const prepared = program_compiler.prepare(arena.allocator(), request.value) catch |err|
        return mapProgramCompilerError(err);
    return encodeProgramResult(runtime, prepared, out);
}

fn encodeProgramResult(runtime: *Runtime, value: anytype, out: *OwnedBuffer) ExecuteError!void {
    // The adaptive wire contract includes explicit nulls for phase provenance
    // and other optional values, including fields with no decoding default.
    const bytes = try runtime.allocator().alloc(u8, max_result_bytes);
    errdefer runtime.allocator().free(bytes);
    var writer = std.Io.Writer.fixed(bytes);
    std.json.Stringify.value(value, .{}, &writer) catch return error.OutputLimitReached;
    out.* = .{ .data = bytes.ptr, .len = writer.buffered().len, .capacity = bytes.len };
}

fn executePlannedSessionResolution(
    runtime: *Runtime,
    input: []const u8,
    out: *OwnedBuffer,
) ExecuteError!void {
    const request = try canonical_json.decodeValue(
        canonical.ProgramResolutionRequest,
        runtime.allocator(),
        input,
        .{ .max_collection_items = 100_000 },
    );
    defer request.deinit();
    if (request.value.schemaVersion != program_planning.schema_version) {
        return error.UnsupportedVersion;
    }
    var arena = std.heap.ArenaAllocator.init(runtime.allocator());
    defer arena.deinit();
    const allocator = arena.allocator();
    try validateProgramSnapshotReferences(
        request.value.definition,
        request.value.instance,
        request.value.state,
    );
    const definition = try translateProgramDefinition(allocator, request.value.definition);
    const instance = try translateProgramInstance(request.value.instance);
    const state = try translateProgramPlanningState(definition, instance, request.value.state);
    const local_date: ?program_planning.LocalDate = if (request.value.localDate) |date| blk: {
        if (!program_planning.validDate(date.isoDate)) return error.InvalidRequest;
        break :blk .{
            .iso_date = date.isoDate,
            .weekday = @enumFromInt(@intFromEnum(date.weekday)),
        };
    } else null;
    const occurrence_storage = allocator.alloc(u8, 1024) catch return error.OutOfMemory;
    const planned = program_planning.resolvePlannedSession(
        occurrence_storage,
        definition,
        instance,
        state,
        local_date,
    ) catch return error.InvalidRequest;
    const block_index: usize = request.value.state.blockIndex;
    if (block_index >= request.value.definition.blocks.len) return error.InvalidRequest;
    const source_block = request.value.definition.blocks[block_index];
    const source_role = findCanonicalProgramRole(source_block, planned.role.id) orelse
        return error.InvalidRequest;
    const catalog = try translateCatalog(allocator, request.value.catalog);
    const exercises = allocator.alloc(
        canonical.ProgramExerciseSlot,
        planned.role.items.len,
    ) catch return error.OutOfMemory;
    for (planned.role.items, source_role.items, exercises) |item, source_item, *exercise| {
        const exercise_id = switch (item) {
            .fixed => |fixed| fixed.exercise_id,
            .slot => program_planning.resolveSlotBasic(item, catalog) orelse
                return error.InvalidRequest,
        };
        if (catalog.find(primitives.Id.parse(exercise_id) catch return error.InvalidRequest) == null) {
            return error.InvalidRequest;
        }
        exercise.* = .{
            .slotId = item.id(),
            .exerciseId = exercise_id,
            .progression = resolveCanonicalProgression(
                source_block,
                source_role,
                source_item,
            ) orelse return error.InvalidRequest,
        };
    }
    const training_context = try plannedTrainingContext(allocator, source_block, source_role);
    return encodeOwned(runtime, canonical.PlannedSessionIntentDocument{
        .instanceId = request.value.instance.id,
        .definition = request.value.instance.definition,
        .blockId = source_block.id,
        .roleId = source_role.id,
        .occurrenceId = planned.occurrence.id,
        .scheduledDate = planned.occurrence.scheduled_date,
        .scheduleStatus = @enumFromInt(@intFromEnum(planned.occurrence.status)),
        .planningStateRevision = request.value.state.revision,
        .program = .{
            .strategy = request.value.definition.strategy,
            .state = request.value.state.strategyState,
            .exercises = exercises,
            .trainingContext = training_context,
        },
    }, out);
}

fn executeComposeSession(runtime: *Runtime, input: []const u8, out: *OwnedBuffer) ExecuteError!void {
    const request = try canonical_json.decodeValue(canonical.CompositionRequest, runtime.allocator(), input, .{ .max_collection_items = 100_000 });
    defer request.deinit();
    if (request.value.schemaVersion != 1) return error.UnsupportedVersion;
    var arena = std.heap.ArenaAllocator.init(runtime.allocator());
    defer arena.deinit();
    const allocator = arena.allocator();
    const source = request.value;
    const registry = comptime planning_model.RankerRegistry.init(&.{}) catch unreachable;
    const ranker = if (source.ranker) |ref| registry.resolve(.{
        .id = .{ .bytes = ref.id },
        .version = ref.version,
        .config = ref.config,
    }) catch |err| return encodeOwned(runtime, canonical.CompositionResult{
        .invalid = .{ .code = @errorName(err) },
    }, out) else null;
    const intent = source.intent;
    const slots = allocator.alloc(program_intent.Slot, intent.slots.len) catch return error.OutOfMemory;
    for (intent.slots, slots) |input_slot, *slot| {
        const selection: planning_model.Selection = switch (input_slot.selection) {
            .fixed => |value| .{ .fixed = primitives.Id.parse(value.exerciseId) catch return error.InvalidRequest },
            .dynamic => |value| .{ .adaptive = .{
                .universe = if (value.exerciseIds.len != 0 or value.familyIds.len != 0) .{ .allowlist = .{
                    .exercise_ids = try translateIds(allocator, value.exerciseIds),
                    .family_ids = try translateIds(allocator, value.familyIds),
                } } else .catalog,
                .requirements = .{
                    .muscles = .{ .ids = try translateIds(allocator, value.muscleIds), .mode = .any },
                    .movement_patterns = .{ .ids = try translateIds(allocator, value.movementPatternIds), .mode = .any },
                    .equipment = .{ .ids = try translateIds(allocator, value.equipmentIds), .mode = .any },
                    .excluded_exercise_ids = try translateIds(allocator, value.excludedExerciseIds),
                },
            } },
        };
        const before = try translateIds(allocator, input_slot.beforeSlotIds);
        const after = try translateIds(allocator, input_slot.afterSlotIds);
        slot.* = .{
            .id = primitives.Id.parse(input_slot.id) catch return error.InvalidRequest,
            .presence = @enumFromInt(@intFromEnum(input_slot.presence)),
            .selection = selection,
            .progression = .{ .state_id = primitives.Id.parse(input_slot.progression.stateId) catch return error.InvalidRequest, .method = try translateProgression(allocator, input_slot.progression) },
            .ordering = .{ .priority_tier = input_slot.priorityTier, .before_slot_ids = before, .after_slot_ids = after },
        };
    }
    const catalog = try translateCatalog(allocator, source.catalog);
    const constraints = source.constraints;
    const planning_constraints = planning_model.SessionConstraints{
        .available_equipment_ids = try translateIds(allocator, constraints.availableEquipmentIds),
        .required_exercise_ids = try translateIds(allocator, constraints.requiredExerciseIds),
        .excluded_exercise_ids = try translateIds(allocator, constraints.excludedExerciseIds),
        .excluded_family_ids = try translateIds(allocator, constraints.excludedFamilyIds),
        .excluded_movement_pattern_ids = try translateIds(allocator, constraints.excludedMovementPatternIds),
        .excluded_restriction_tag_ids = try translateIds(allocator, constraints.excludedRestrictionTagIds),
        .excluded_equipment_ids = try translateIds(allocator, constraints.excludedEquipmentIds),
        .minimum_exercises = constraints.minimumExercises,
        .maximum_exercises = constraints.maximumExercises,
        .hard_maximum_minutes = if (constraints.availableMinutes) |available|
            if (constraints.hardMaximumMinutes) |hard| @min(available, hard) else available
        else
            constraints.hardMaximumMinutes,
        .unknown_duration_policy = @enumFromInt(@intFromEnum(constraints.unknownDurationPolicy)),
    };
    if (source.durationEstimates.len > planning.solver.max_duration_estimates) return error.InvalidRequest;
    var timed = false;
    const estimates = allocator.alloc(planning_model.DurationEstimate, source.durationEstimates.len) catch return error.OutOfMemory;
    for (source.durationEstimates, estimates) |input_estimate, *estimate| estimate.* = .{
        .slot_id = primitives.Id.parse(input_estimate.slotId) catch return error.InvalidRequest,
        .exercise_id = primitives.Id.parse(input_estimate.exerciseId) catch return error.InvalidRequest,
        .minutes = if (input_estimate.activity) |work| blk: {
            if (input_estimate.minutes != null) return error.InvalidRequest;
            timed = true;
            const timing = caudex.duration.WorkTiming{
                .active_seconds = work.activeSeconds,
                .rest_seconds = work.restSeconds,
                .setup_seconds = work.setupSeconds,
                .transition_seconds = work.transitionSeconds,
            };
            break :blk timing.minutes(work.sets) catch return error.InvalidRequest;
        } else input_estimate.minutes orelse return error.InvalidRequest,
    };
    const intent_domain = program_intent.PlannedSessionIntent{
        .definition_id = primitives.Id.parse(intent.definitionId) catch return error.InvalidRequest,
        .definition_version = intent.definitionVersion,
        .definition_fingerprint = intent.definitionFingerprint,
        .instance_id = primitives.Id.parse(intent.instanceId) catch return error.InvalidRequest,
        .occurrence_id = primitives.Id.parse(intent.occurrenceId) catch return error.InvalidRequest,
        .block_id = primitives.Id.parse(intent.blockId) catch return error.InvalidRequest,
        .role_id = primitives.Id.parse(intent.roleId) catch return error.InvalidRequest,
        .planning_state_revision = intent.planningStateRevision,
        .strategy = @enumFromInt(@intFromEnum(intent.strategy)),
        .slots = slots,
    };
    const preferences = allocator.alloc(planning_build.ExercisePreference, source.preferences.len) catch return error.OutOfMemory;
    for (source.preferences, preferences) |preference, *translated| translated.* = .{
        .target = switch (preference.targetKind) {
            .exercise => .{ .exercise = primitives.Id.parse(preference.targetId) catch return error.InvalidRequest },
            .exercise_family => .{ .family = primitives.Id.parse(preference.targetId) catch return error.InvalidRequest },
            else => return error.InvalidRequest,
        },
        .direction = if (preference.level == .deprioritized or preference.level == .excluded) .avoid else .prefer,
        .weight = switch (preference.level) {
            .required => 200,
            .preferred, .excluded => 100,
            .deprioritized => 25,
        },
    };
    const muscle_priorities = allocator.alloc(
        caudex.programs.hypertrophy.MusclePriority,
        source.musclePriorities.len,
    ) catch return error.OutOfMemory;
    for (source.musclePriorities, muscle_priorities) |priority, *translated| translated.* = .{
        .muscle_id = primitives.Id.parse(priority.muscleId) catch return error.InvalidRequest,
        .weight = programming.compositionPriorityWeight(@enumFromInt(@intFromEnum(priority.priority)), priority.weight),
    };
    const as_of = primitives.Timestamp.parse(source.asOf) catch return error.InvalidRequest;
    if ((source.volumeState == null) != (source.volumePolicy == null))
        return encodeOwned(runtime, canonical.CompositionResult{
            .invalid = .{ .code = "VolumeStateAndPolicyRequired" },
        }, out);
    const volume_context: ?planning_model.VolumeContext = if (source.volumeState) |state| .{
        .state = try translateVolumeState(allocator, state),
        .policy = try translateVolumePolicy(allocator, source.volumePolicy orelse return error.InvalidRequest),
    } else null;
    const objective_storage = allocator.alloc(planning_model.Objective, planning.solver.max_objectives) catch return error.OutOfMemory;
    const duration_storage = allocator.alloc(planning_model.DurationEstimate, planning.solver.max_duration_estimates) catch return error.OutOfMemory;
    var problem = planning_build.build(intent_domain, .{ .as_of = as_of, .catalog = catalog, .constraints = planning_constraints, .exercise_preferences = preferences, .muscle_priorities = muscle_priorities, .target_duration_minutes = constraints.targetDurationMinutes, .volume_context = volume_context }, null, .{ .objectives = objective_storage, .duration_estimates = duration_storage }) catch |err| {
        return encodeOwned(runtime, canonical.CompositionResult{
            .invalid = .{ .code = @errorName(err) },
        }, out);
    };
    problem.duration_estimates = estimates;
    const solve_options = planning.SolveOptions{
        .ranker = ranker,
        .candidate_limit_per_slot = source.candidateLimitPerSlot,
        .beam_width = source.beamWidth,
    };
    var workspace = planning.Workspace.init(allocator, problem, solve_options) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return encodeOwned(runtime, canonical.CompositionResult{
            .invalid = .{ .code = @errorName(err) },
        }, out);
    };
    defer workspace.deinit();
    const history = try translateHistory(allocator, source.history);
    var result = session_composer.compose(
        allocator,
        problem,
        solve_options,
        &workspace,
        history,
    ) catch return error.OutOfMemory;
    defer result.deinit();
    var input_fingerprint: [64]u8 = undefined;
    fingerprintBytes(
        "caudex:session-composition-request:v1\x00",
        input,
        &input_fingerprint,
    );
    switch (result) {
        .invalid => |failure| return encodeOwned(runtime, canonical.CompositionResult{ .invalid = .{ .code = failure.code } }, out),
        .unsatisfiable => |failure| {
            const violations = allocator.alloc(std.json.Value, failure.failure.violations.len) catch return error.OutOfMemory;
            for (failure.failure.violations, violations) |violation, *wire| wire.* = try valueToJson(allocator, violation);
            return encodeOwned(runtime, canonical.CompositionResult{ .unsatisfiable = .{ .problemFingerprint = failure.failure.problem_fingerprint, .violations = violations } }, out);
        },
        .search_exhausted => |failure| return encodeOwned(runtime, canonical.CompositionResult{ .searchExhausted = .{ .problemFingerprint = failure.failure.problem_fingerprint, .exploredStateCount = failure.failure.explored_state_count } }, out),
        .successful, .constrained => |*session| {
            const omitted = allocator.alloc([]const u8, session.plan.omitted_slots.len) catch return error.OutOfMemory;
            for (session.plan.omitted_slots, omitted) |item, *id| id.* = item.slot_id.bytes;
            const selection_metadata = allocator.alloc(
                canonical.CompositionSelectionMetadata,
                session.plan.slots.len,
            ) catch return error.OutOfMemory;
            for (session.plan.slots, selection_metadata) |item, *wire| {
                const alternatives = allocator.alloc(
                    canonical.CompositionAlternative,
                    item.alternatives.len,
                ) catch return error.OutOfMemory;
                for (item.alternatives, alternatives) |alternative, *alternative_wire| {
                    alternative_wire.* = .{
                        .exerciseId = alternative.exercise_id.bytes,
                        .localRank = alternative.local_rank,
                        .estimatedDurationMinutes = alternative.estimated_duration_minutes,
                        .score = compositionScore(alternative.score),
                        .rankedLowerBecause = @enumFromInt(@intFromEnum(
                            alternative.ranked_lower_because,
                        )),
                    };
                }
                wire.* = .{
                    .slotId = item.slot_id.bytes,
                    .exerciseId = item.exercise_id.bytes,
                    .position = item.position,
                    .selectionKind = switch (item.selection_source) {
                        .fixed => .fixed,
                        .optimized => .optimized,
                    },
                    .eligibleCandidateCount = switch (item.selection_source) {
                        .fixed => null,
                        .optimized => |source_value| source_value.eligible_candidate_count,
                    },
                    .localRank = switch (item.selection_source) {
                        .fixed => null,
                        .optimized => |source_value| source_value.local_rank,
                    },
                    .estimatedDurationMinutes = item.estimated_duration_minutes,
                    .score = compositionScore(item.score),
                    .alternatives = alternatives,
                };
            }
            const omitted_reasons = allocator.alloc(
                canonical.CompositionOmission,
                session.plan.omitted_slots.len,
            ) catch return error.OutOfMemory;
            for (session.plan.omitted_slots, omitted_reasons) |item, *wire| wire.* = .{
                .slotId = item.slot_id.bytes,
                .reason = @enumFromInt(@intFromEnum(item.reason)),
            };
            const decision_reasons = allocator.alloc(
                canonical.CompositionDecisionReason,
                session.plan.reasons.len,
            ) catch return error.OutOfMemory;
            for (session.plan.reasons, decision_reasons) |item, *wire| {
                wire.* = .{
                    .code = item.code.stableCode(),
                    .subjectKind = switch (item.subject) {
                        .session => .session,
                        .slot => .slot,
                        .exercise => .exercise,
                        .selection => .selection,
                    },
                    .slotId = switch (item.subject) {
                        .slot => |id| id.bytes,
                        .selection => |subject| subject.slot_id.bytes,
                        else => null,
                    },
                    .exerciseId = switch (item.subject) {
                        .exercise => |id| id.bytes,
                        .selection => |subject| subject.exercise_id.bytes,
                        else => null,
                    },
                    .contribution = compositionScore(item.contribution),
                };
            }
            const source_origin = session.plan.origin;
            const origin = canonical.CompositionIntentOrigin{
                .definitionId = source_origin.definition_id.bytes,
                .definitionVersion = source_origin.definition_version,
                .definitionFingerprint = source_origin.definition_fingerprint,
                .instanceId = source_origin.instance_id.bytes,
                .occurrenceId = source_origin.occurrence_id.bytes,
                .blockId = source_origin.block_id.bytes,
                .roleId = source_origin.role_id.bytes,
                .planningStateRevision = source_origin.planning_state_revision,
                .strategy = @enumFromInt(@intFromEnum(source_origin.strategy)),
            };
            const plan = canonical.CompositionPlan{
                .utilization = if (timed) session.plan.utilization(planning_constraints.hard_maximum_minutes) else null,
                .problemFingerprint = session.plan.problem_fingerprint,
                .exercises = session.prescription.recommendation.exercises,
                .omittedSlotIds = omitted,
                .estimatedDurationMinutes = session.plan.metrics.estimated_duration_minutes,
                .requiredSlotCount = session.plan.workload.required_slot_count,
                .targetSlotCount = session.plan.workload.target_slot_count,
                .optionalSlotCount = session.plan.workload.optional_slot_count,
                .composedSlotCount = session.plan.workload.composed_slot_count,
                .omittedOptionalSlotCount = session.plan.workload.omitted_optional_slot_count,
                .selectionMetadata = selection_metadata,
                .omittedReasons = omitted_reasons,
                .decisionReasons = decision_reasons,
                .intentOrigin = origin,
            };
            const result_bytes = std.json.Stringify.valueAlloc(
                allocator,
                .{
                    .plan = plan,
                    .recommendation = session.prescription.recommendation,
                    .explanations = session.prescription.explanations,
                },
                .{ .emit_null_optional_fields = false },
            ) catch return error.OutOfMemory;
            var result_fingerprint: [64]u8 = undefined;
            fingerprintBytes(
                "caudex:session-composition-result:v1\x00",
                result_bytes,
                &result_fingerprint,
            );
            const success = canonical.CompositionSuccess{
                .plan = plan,
                .recommendation = session.prescription.recommendation,
                .explanations = session.prescription.explanations,
                .metadata = .{
                    .engineVersion = engine.engine_version,
                    .ranker = source.ranker,
                    .composer = .{
                        .id = planning_model.planner_id,
                        .version = "1",
                        .configVersion = planning_model.schema_version,
                    },
                    .inputFingerprint = &input_fingerprint,
                    .resultFingerprint = &result_fingerprint,
                },
            };
            return encodeOwned(runtime, switch (result) {
                .successful => canonical.CompositionResult{ .successful = success },
                .constrained => canonical.CompositionResult{ .constrained = success },
                else => unreachable,
            }, out);
        },
    }
}

fn compositionScore(score: planning_model.ScoreVector) canonical.CompositionScore {
    return .{
        .program = score.program,
        .training = score.training,
        .preference = score.preference,
    };
}

fn executeProgramVisit(runtime: *Runtime, input: []const u8, out: *OwnedBuffer) ExecuteError!void {
    const visit = caudex.programs.visit;
    const request = try canonical_json.decodeValue(
        visit.Request,
        runtime.allocator(),
        input,
        .{ .max_collection_items = 100_000 },
    );
    defer request.deinit();
    if (request.value.schemaVersion != 1) return error.UnsupportedVersion;
    var arena = std.heap.ArenaAllocator.init(runtime.allocator());
    defer arena.deinit();
    const result = visit.execute(arena.allocator(), request.value) catch |err|
        return mapProgramCompilerError(err);
    return encodeProgramResult(runtime, result, out);
}

fn executeProgramSnapshotValidation(
    runtime: *Runtime,
    input: []const u8,
    out: *OwnedBuffer,
) ExecuteError!void {
    const request = try canonical_json.decodeValue(
        canonical.ProgramSnapshotRequest,
        runtime.allocator(),
        input,
        .{ .max_collection_items = 100_000 },
    );
    defer request.deinit();
    if (request.value.schemaVersion != 1) return error.UnsupportedVersion;
    var arena = std.heap.ArenaAllocator.init(runtime.allocator());
    defer arena.deinit();
    const value = request.value;
    try validateProgramSnapshotReferences(value.definition, value.instance, value.state);
    const definition = try translateProgramDefinition(arena.allocator(), value.definition);
    _ = try translateProgramPlanningState(definition, try translateProgramInstance(value.instance), value.state);
    return encodeOwned(runtime, canonical.ProgramSnapshotResult{ .valid = true }, out);
}

fn executeProgramAcceptance(
    runtime: *Runtime,
    input: []const u8,
    out: *OwnedBuffer,
) ExecuteError!void {
    const request = try canonical_json.decodeValue(
        canonical.ProgramAcceptanceRequest,
        runtime.allocator(),
        input,
        .{ .max_collection_items = 100_000 },
    );
    defer request.deinit();
    if (request.value.schemaVersion != 1) return error.UnsupportedVersion;
    var arena = std.heap.ArenaAllocator.init(runtime.allocator());
    defer arena.deinit();
    const allocator = arena.allocator();
    const expected = try programAdvancement(allocator, request.value.advancement);
    // Compare the typed projections, including the completion-only wire
    // counter, occurrence record and host's opaque strategy payload.
    const proposed = try std.json.Stringify.valueAlloc(allocator, request.value.proposal, .{});
    const verified = try std.json.Stringify.valueAlloc(allocator, expected, .{});
    if (!std.mem.eql(u8, proposed, verified)) return error.InvalidRequest;
    return encodeOwned(runtime, expected.nextState, out);
}

fn executeProgramAdvancement(
    runtime: *Runtime,
    input: []const u8,
    out: *OwnedBuffer,
) ExecuteError!void {
    const request = try canonical_json.decodeValue(
        canonical.ProgramAdvancementRequest,
        runtime.allocator(),
        input,
        .{ .max_collection_items = 100_000 },
    );
    defer request.deinit();
    var arena = std.heap.ArenaAllocator.init(runtime.allocator());
    defer arena.deinit();
    return encodeOwned(runtime, try programAdvancement(arena.allocator(), request.value), out);
}

fn programAdvancement(
    allocator: std.mem.Allocator,
    request: canonical.ProgramAdvancementRequest,
) ExecuteError!canonical.ProgramStateProposalDocument {
    if (request.schemaVersion != program_planning.schema_version) return error.UnsupportedVersion;
    try validateProgramSnapshotReferences(
        request.definition,
        request.instance,
        request.state,
    );
    const instance = try translateProgramInstance(request.instance);
    if (instance.lifecycle != .active or
        request.intent.schemaVersion != program_planning.schema_version) return error.InvalidRequest;
    if (request.intent.planningStateRevision != request.state.revision or
        !std.mem.eql(u8, request.intent.instanceId, request.instance.id) or
        !canonicalDefinitionReferencesEqual(
            request.intent.definition,
            request.state.definition,
        )) return error.InvalidRequest;
    const definition = try translateProgramDefinition(allocator, request.definition);
    const state = try translateProgramPlanningState(definition, instance, request.state);
    if (request.state.blockIndex >= request.definition.blocks.len) {
        return error.InvalidRequest;
    }
    const block = definition.blocks[request.state.blockIndex];
    if (!std.mem.eql(u8, request.intent.blockId, block.id)) return error.InvalidRequest;
    const role = findProgramRole(block, request.intent.roleId) orelse
        return error.InvalidRequest;
    const planned = program_planning.PlannedSessionIntent{
        .definition = state.definition,
        .instance_id = request.instance.id,
        .block_id = block.id,
        .block_phase = block.phase,
        .occurrence = .{
            .id = request.intent.occurrenceId,
            .instance_id = request.instance.id,
            .block_id = block.id,
            .microcycle_index = state.microcycle_index,
            .role_id = role.id,
            .sequence_index = state.session_cursor,
            .scheduled_date = request.intent.scheduledDate,
            .status = @enumFromInt(@intFromEnum(request.intent.scheduleStatus)),
        },
        .role = role,
        .block_default_progression = block.default_progression,
        .program_muscle_priorities = block.muscle_priorities,
        .scheduling_provenance = .rotation_next,
    };
    const proposal = program_planning.proposeAdvancement(
        definition,
        state,
        planned,
        switch (request.status) {
            .completed => .completed,
            .skipped => .skipped,
        },
    ) catch return error.InvalidRequest;
    const next = switch (proposal.outcome) {
        .advance => |value| value,
        .require_host_policy, .no_change => return error.InvalidRequest,
    };
    var next_state = programPlanningStateToCanonical(
        next,
        request.state.definition,
        request.nextStrategyState orelse request.state.strategyState,
    );
    next_state.completedOccurrenceCount = if (request.status == .completed)
        std.math.add(u64, request.state.completedOccurrenceCount, 1) catch
            return error.InvalidRequest
    else
        request.state.completedOccurrenceCount;
    return .{
        .instanceId = request.instance.id,
        .definition = request.state.definition,
        .expectedRevision = request.state.revision,
        .nextState = next_state,
        .occurrence = .{
            .instanceId = request.instance.id,
            .definition = request.state.definition,
            .blockId = request.intent.blockId,
            .roleId = request.intent.roleId,
            .occurrenceId = request.intent.occurrenceId,
            .status = switch (request.status) {
                .completed => .completed,
                .skipped => .skipped,
            },
            .beforeRevision = request.state.revision,
            .afterRevision = next.revision,
        },
    };
}

fn translateProgramDefinition(
    allocator: std.mem.Allocator,
    source: canonical.ProgramDefinitionDocument,
) ExecuteError!program_planning.ProgramDefinition {
    // Legacy resolution and advancement cannot enforce declarative policies.
    if (program_compiler.isAuthored(source)) return error.InvalidRequest;
    if (source.schemaVersion != program_planning.schema_version) {
        return error.UnsupportedVersion;
    }
    _ = primitives.Id.parse(source.id) catch return error.InvalidRequest;
    if (source.displayName.len == 0 or source.configurationFingerprint.len == 0) {
        return error.InvalidRequest;
    }
    if (!std.mem.eql(u8, source.strategy.id, programming.fixed_session_id)) {
        return error.UnsupportedMethodology;
    }
    if (source.strategy.configVersion != programming.fixed_session_config_version) {
        return error.UnsupportedVersion;
    }
    _ = try resolvedVersion(source.strategy.versionRequirement);
    const blocks = allocator.alloc(program_planning.Block, source.blocks.len) catch
        return error.OutOfMemory;
    for (source.blocks, blocks) |block, *translated| {
        translated.* = .{
            .id = block.id,
            .name = block.displayName orelse block.id,
            .phase = @enumFromInt(@intFromEnum(block.phase)),
            .phase_semantic = block.phaseSemantic,
            .length = .{ .completed_microcycles = block.microcycleCount },
            .schedule = try translateProgramSchedule(allocator, block.schedule),
            .roles = try translateProgramRoles(allocator, block.sessionRoles),
            .muscle_priorities = try translateProgramMusclePriorities(
                allocator,
                block.musclePriorities,
            ),
            .default_progression = try translateOptionalProgression(
                allocator,
                block.defaultProgression,
            ),
            .next_block_id = block.nextBlockId,
        };
    }
    return .{
        .id = source.id,
        .version = try parseProgramDefinitionVersion(source.version),
        .display_name = source.displayName,
        .description = source.description,
        .strategy_id = source.strategy.id,
        .strategy_version = source.strategy.configVersion,
        .configuration_fingerprint = source.configurationFingerprint,
        .source = if (source.source) |value| value.id else null,
        .blocks = blocks,
    };
}

fn translateProgramSchedule(
    allocator: std.mem.Allocator,
    source: canonical.ProgramSchedule,
) ExecuteError!program_planning.Schedule {
    return switch (source) {
        .rotation => |value| .{ .rotation = .{
            .role_ids = value.roleIds,
            .frequency = if (value.frequency) |frequency| .{
                .sessions = frequency.sessions,
                .days = frequency.days,
            } else null,
        } },
        .frequencyTargeted => |value| .{ .frequency_targeted = .{
            .role_ids = value.roleIds,
            .target = .{ .sessions = value.target.sessions, .days = value.target.days },
        } },
        .hybrid => |value| blk: {
            const weekdays = allocator.alloc(
                program_planning.Weekday,
                value.preferredWeekdays.len,
            ) catch return error.OutOfMemory;
            for (value.preferredWeekdays, weekdays) |weekday, *translated| {
                translated.* = @enumFromInt(@intFromEnum(weekday));
            }
            break :blk .{ .hybrid = .{
                .role_ids = value.roleIds,
                .target = .{ .sessions = value.target.sessions, .days = value.target.days },
                .preferred_weekdays = weekdays,
            } };
        },
        .fixedWeekdays => |value| blk: {
            const entries = allocator.alloc(
                program_planning.WeekdayEntry,
                value.entries.len,
            ) catch return error.OutOfMemory;
            for (value.entries, entries) |entry, *translated| translated.* = .{
                .weekday = @enumFromInt(@intFromEnum(entry.weekday)),
                .role_id = entry.roleId,
            };
            break :blk .{ .fixed_weekdays = .{ .entries = entries } };
        },
        .explicitDates => |value| blk: {
            const entries = allocator.alloc(
                program_planning.DatedEntry,
                value.entries.len,
            ) catch return error.OutOfMemory;
            for (value.entries, entries) |entry, *translated| {
                if (!program_planning.validDate(entry.localDate)) return error.InvalidRequest;
                translated.* = .{ .local_date = entry.localDate, .role_id = entry.roleId };
            }
            break :blk .{ .explicit_dates = .{ .entries = entries } };
        },
    };
}

fn translateProgramRoles(
    allocator: std.mem.Allocator,
    source: []const canonical.ProgramSessionRoleDefinition,
) ExecuteError![]const program_planning.SessionRole {
    const roles = allocator.alloc(program_planning.SessionRole, source.len) catch
        return error.OutOfMemory;
    for (source, roles) |role, *translated| translated.* = .{
        .id = role.id,
        .name = role.displayName orelse role.id,
        .purpose = role.description,
        .muscle_priorities = try translateProgramMusclePriorities(
            allocator,
            role.musclePriorities,
        ),
        .items = try translateProgramItems(allocator, role.items),
        .default_progression = try translateOptionalProgression(
            allocator,
            role.defaultProgression,
        ),
        .expected_duration_minutes = role.expectedDurationMinutes,
    };
    return roles;
}

fn translateProgramItems(
    allocator: std.mem.Allocator,
    source: []const canonical.ProgramSessionItem,
) ExecuteError![]const program_planning.SessionItem {
    const items = allocator.alloc(program_planning.SessionItem, source.len) catch
        return error.OutOfMemory;
    for (source, items) |item, *translated| translated.* = switch (item) {
        .fixed => |value| .{ .fixed = .{
            .id = value.id,
            .exercise_id = value.exerciseId,
            .anchor = @enumFromInt(@intFromEnum(value.anchor)),
            .progression = try translateOptionalProgression(allocator, value.progression),
            .ordering = .{
                .priority_tier = value.ordering.priorityTier,
                .before_item_ids = value.ordering.beforeItemIds,
                .after_item_ids = value.ordering.afterItemIds,
            },
        } },
        .dynamic => |value| .{ .slot = .{
            .id = value.id,
            .requirements = .{
                .target_muscle_ids = value.requirements.targetMuscleIds,
                .movement_pattern_ids = value.requirements.movementPatternIds,
                .exercise_family_ids = value.requirements.exerciseFamilyIds,
                .required_exercise_ids = value.requirements.requiredExerciseIds,
                .excluded_exercise_ids = value.requirements.excludedExerciseIds,
                .required_equipment_ids = value.requirements.requiredEquipmentIds,
                .progression_requirement = if (value.requirements.progressionRequirement) |requirement|
                    @enumFromInt(@intFromEnum(requirement))
                else
                    null,
            },
            .pool = .{
                .exercise_ids = value.pool.exerciseIds,
                .exercise_family_ids = value.pool.exerciseFamilyIds,
            },
            .progression = try translateOptionalProgression(allocator, value.progression),
            .ordering = .{
                .priority_tier = value.ordering.priorityTier,
                .before_item_ids = value.ordering.beforeItemIds,
                .after_item_ids = value.ordering.afterItemIds,
            },
        } },
    };
    return items;
}

fn translateOptionalProgression(
    allocator: std.mem.Allocator,
    source: ?canonical.ProgressionAssignment,
) ExecuteError!?program_planning.ProgressionAssignment {
    const value = source orelse return null;
    _ = primitives.Id.parse(value.stateId) catch return error.InvalidRequest;
    return .{ .state_id = value.stateId, .method = try translateProgression(allocator, value) };
}

fn translateProgramMusclePriorities(
    allocator: std.mem.Allocator,
    source: []const canonical.MusclePriority,
) ExecuteError![]const program_planning.MusclePriority {
    const priorities = allocator.alloc(program_planning.MusclePriority, source.len) catch
        return error.OutOfMemory;
    for (source, priorities) |priority, *translated| translated.* = .{
        .muscle_id = priority.muscleId,
        .priority = @enumFromInt(@intFromEnum(priority.priority)),
        .weight = priority.weight,
    };
    return priorities;
}

fn translateProgramInstance(
    source: canonical.ProgramInstanceDocument,
) ExecuteError!program_planning.ProgramInstance {
    if (source.schemaVersion != program_planning.schema_version) {
        return error.UnsupportedVersion;
    }
    return .{
        .id = source.id,
        .athlete_id = source.athleteId,
        .definition = try translateProgramDefinitionReference(source.definition),
        .lifecycle = switch (source.lifecycle) {
            .planned => .created,
            .active => .active,
            .paused => .paused,
            .completed => .completed,
            .abandoned => .ended,
        },
        .started_on = source.startedOn,
    };
}

fn translateProgramPlanningState(
    definition: program_planning.ProgramDefinition,
    instance: program_planning.ProgramInstance,
    source: canonical.ProgramPlanningState,
) ExecuteError!program_planning.ProgramState {
    if (source.schemaVersion != program_planning.schema_version) return error.UnsupportedVersion;
    const expected = program_planning.restoreCursor(definition, instance, source.revision) catch
        return error.InvalidRequest;
    // Wire completion counts exclude skipped visits. Their exact value is
    // known only with disposition history, but cannot exceed consumed turns.
    if (source.completedOccurrenceCount > source.revision or
        source.blockIndex != expected.block_index or
        source.microcycleIndex != expected.microcycle_index or
        source.sessionCursor != expected.session_cursor or
        source.completed != expected.complete) return error.InvalidRequest;
    return expected;
}

fn programPlanningStateToCanonical(
    source: program_planning.ProgramState,
    definition: canonical.ProgramDefinitionReference,
    strategy_state: ?canonical.ProgramState,
) canonical.ProgramPlanningState {
    return .{
        .instanceId = source.instance_id,
        .definition = definition,
        .revision = source.revision,
        .blockIndex = source.block_index,
        .microcycleIndex = source.microcycle_index,
        .sessionCursor = source.session_cursor,
        .completedOccurrenceCount = source.completed_occurrences,
        .completed = source.complete,
        .strategyState = strategy_state,
    };
}

fn translateProgramDefinitionReference(
    source: canonical.ProgramDefinitionReference,
) ExecuteError!program_planning.DefinitionRef {
    return .{
        .id = source.id,
        .version = try parseProgramDefinitionVersion(source.version),
        .configuration_fingerprint = source.configurationFingerprint,
    };
}

fn canonicalDefinitionReference(
    definition: canonical.ProgramDefinitionDocument,
) canonical.ProgramDefinitionReference {
    return .{
        .id = definition.id,
        .version = definition.version,
        .configurationFingerprint = definition.configurationFingerprint,
    };
}

fn validateProgramSnapshotReferences(
    definition: canonical.ProgramDefinitionDocument,
    instance: canonical.ProgramInstanceDocument,
    state: canonical.ProgramPlanningState,
) ExecuteError!void {
    const reference = canonicalDefinitionReference(definition);
    if (!canonicalDefinitionReferencesEqual(reference, instance.definition) or
        !canonicalDefinitionReferencesEqual(reference, state.definition) or
        !std.mem.eql(u8, instance.id, state.instanceId)) return error.InvalidRequest;
}

fn canonicalDefinitionReferencesEqual(
    left: canonical.ProgramDefinitionReference,
    right: canonical.ProgramDefinitionReference,
) bool {
    return std.mem.eql(u8, left.id, right.id) and
        std.mem.eql(u8, left.version, right.version) and
        std.mem.eql(
            u8,
            left.configurationFingerprint,
            right.configurationFingerprint,
        );
}

fn parseProgramDefinitionVersion(value: []const u8) ExecuteError!u32 {
    const end = std.mem.indexOfScalar(u8, value, '.') orelse value.len;
    if (end == 0) return error.InvalidRequest;
    const version = std.fmt.parseInt(u32, value[0..end], 10) catch
        return error.InvalidRequest;
    if (version == 0) return error.InvalidRequest;
    return version;
}

fn programPlanningIssuesToCanonical(
    allocator: std.mem.Allocator,
    source: []const program_planning.Issue,
) ExecuteError![]const canonical.ValidationIssue {
    const issues = allocator.alloc(canonical.ValidationIssue, source.len) catch
        return error.OutOfMemory;
    for (source, issues) |issue, *translated| translated.* = .{
        .code = issue.code,
        .path = issue.path,
        .message = issue.message,
        .severity = .@"error",
    };
    return issues;
}

fn findCanonicalProgramRole(
    block: canonical.ProgramBlockDefinition,
    role_id: []const u8,
) ?canonical.ProgramSessionRoleDefinition {
    for (block.sessionRoles) |role| {
        if (std.mem.eql(u8, role.id, role_id)) return role;
    }
    return null;
}

fn findProgramRole(
    block: program_planning.Block,
    role_id: []const u8,
) ?program_planning.SessionRole {
    for (block.roles) |role| {
        if (std.mem.eql(u8, role.id, role_id)) return role;
    }
    return null;
}

fn resolveCanonicalProgression(
    block: canonical.ProgramBlockDefinition,
    role: canonical.ProgramSessionRoleDefinition,
    item: canonical.ProgramSessionItem,
) ?canonical.ProgressionAssignment {
    return switch (item) {
        inline else => |value| program_planning.progressionFallback(block.defaultProgression, role.defaultProgression, value.progression),
    };
}

fn plannedTrainingContext(
    allocator: std.mem.Allocator,
    block: canonical.ProgramBlockDefinition,
    role: canonical.ProgramSessionRoleDefinition,
) ExecuteError!canonical.ProgramTrainingContext {
    if (block.musclePriorities.len == 0) return role.trainingContext;
    const count = std.math.add(
        usize,
        block.musclePriorities.len,
        role.trainingContext.musclePriorities.len,
    ) catch return error.InvalidRequest;
    const priorities = allocator.alloc(canonical.MusclePriority, count) catch
        return error.OutOfMemory;
    @memcpy(priorities[0..block.musclePriorities.len], block.musclePriorities);
    @memcpy(
        priorities[block.musclePriorities.len..],
        role.trainingContext.musclePriorities,
    );
    var result = role.trainingContext;
    result.musclePriorities = priorities;
    return result;
}

fn executePortableExport(runtime: *Runtime, input: []const u8, out: *OwnedBuffer) ExecuteError!void {
    const document = portable.decodeDocument(runtime.allocator(), input) catch |err| return mapTrackingError(err);
    defer document.deinit();
    const issues = runtime.allocator().alloc(portable.Issue, portable.max_issues) catch return error.OutOfMemory;
    defer runtime.allocator().free(issues);
    return encodeOwned(runtime, portable.validateExport(document.value, issues) catch return error.InvalidRequest, out);
}

fn executePortableImportValidation(runtime: *Runtime, input: []const u8, out: *OwnedBuffer) ExecuteError!void {
    const request = portable.decodeImportRequest(runtime.allocator(), input) catch |err| return mapTrackingError(err);
    defer request.deinit();
    const issues = runtime.allocator().alloc(portable.Issue, portable.max_issues) catch return error.OutOfMemory;
    defer runtime.allocator().free(issues);
    return encodeOwned(runtime, portable.planImport(request.value, issues) catch return error.InvalidRequest, out);
}

const DiscoveryRequest = struct { schemaVersion: u32 };
const DescribeMethodologyRequest = struct { schemaVersion: u32, id: []const u8 };
const ValidationRequest = struct {
    schemaVersion: u32,
    methodologyId: []const u8,
    configurationSchemaVersion: u32,
    config: std.json.Value,
    state: ?canonical.MethodologyState = null,
};
const DescribeMethodologyResult = struct {
    schemaVersion: u32 = discovery.schema_version,
    methodology: discovery.MethodologyDescriptor,
};
const ValidationResult = struct {
    schemaVersion: u32 = discovery.schema_version,
    valid: bool,
    issues: []const canonical.ValidationIssue,
};

fn executeListMethodologies(runtime: *Runtime, input: []const u8, out: *OwnedBuffer) ExecuteError!void {
    const request = try canonical_json.decodeValue(DiscoveryRequest, runtime.allocator(), input, .{});
    defer request.deinit();
    if (request.value.schemaVersion != discovery.schema_version) return error.UnsupportedVersion;
    return encodeOwned(runtime, discovery.registry(), out);
}

fn executeListCapabilities(runtime: *Runtime, input: []const u8, out: *OwnedBuffer) ExecuteError!void {
    return executeListMethodologies(runtime, input, out);
}

fn executeDescribeMethodology(runtime: *Runtime, input: []const u8, out: *OwnedBuffer) ExecuteError!void {
    const request = try canonical_json.decodeValue(DescribeMethodologyRequest, runtime.allocator(), input, .{});
    defer request.deinit();
    if (request.value.schemaVersion != discovery.schema_version) return error.UnsupportedVersion;
    const descriptor = discovery.find(request.value.id) orelse return error.UnsupportedMethodology;
    return encodeOwned(runtime, DescribeMethodologyResult{ .methodology = descriptor.* }, out);
}

fn executeMethodologyValidation(runtime: *Runtime, input: []const u8, include_state: bool, out: *OwnedBuffer) ExecuteError!void {
    const request = try canonical_json.decodeValue(ValidationRequest, runtime.allocator(), input, .{});
    defer request.deinit();
    if (request.value.schemaVersion != discovery.schema_version) return error.UnsupportedVersion;
    const descriptor = discovery.find(request.value.methodologyId) orelse return error.UnsupportedMethodology;
    if (request.value.configurationSchemaVersion != descriptor.configurationSchemaVersion) return error.UnsupportedVersion;
    var arena = std.heap.ArenaAllocator.init(runtime.allocator());
    defer arena.deinit();
    const allocator = arena.allocator();
    const issue_storage = allocator.alloc(canonical.ValidationIssue, discovery.max_validation_issues) catch return error.OutOfMemory;
    const issues = if (std.mem.eql(u8, request.value.methodologyId, double_progression.methodology_id)) blk: {
        const config = std.json.parseFromValueLeaky(double_progression.Config, allocator, request.value.config, .{ .ignore_unknown_fields = false }) catch
            break :blk invalidDiscoveryValue(issue_storage, "methodology.config_invalid", "/config", "The double-progression configuration is malformed.");
        if (!include_state) break :blk discovery.validateConfig(.{ .doubleProgression = config }, issue_storage) catch return error.OutputLimitReached;
        const state = request.value.state orelse break :blk invalidDiscoveryValue(issue_storage, "methodology.state_invalid", "/state", "Methodology state is required.");
        const data = std.json.parseFromValueLeaky(double_progression.StateData, allocator, state.data, .{ .ignore_unknown_fields = false }) catch
            break :blk invalidDiscoveryValue(issue_storage, "methodology.state_invalid", "/state/data", "The double-progression state is malformed.");
        break :blk discovery.validateState(.{ .doubleProgression = .{ .config = config, .state = .{ .schemaVersion = state.schemaVersion, .data = data } } }, issue_storage) catch return error.OutputLimitReached;
    } else if (std.mem.eql(u8, request.value.methodologyId, rpe_top_set_backoff.methodology_id)) blk: {
        const config = std.json.parseFromValueLeaky(rpe_top_set_backoff.Config, allocator, request.value.config, .{ .ignore_unknown_fields = false }) catch
            break :blk invalidDiscoveryValue(issue_storage, "methodology.config_invalid", "/config", "The RPE top-set/backoff configuration is malformed.");
        if (!include_state) break :blk discovery.validateConfig(.{ .rpeTopSetBackoff = config }, issue_storage) catch return error.OutputLimitReached;
        const state = request.value.state orelse break :blk invalidDiscoveryValue(issue_storage, "methodology.state_invalid", "/state", "Methodology state is required.");
        const data = std.json.parseFromValueLeaky(rpe_top_set_backoff.StateData, allocator, state.data, .{ .ignore_unknown_fields = false }) catch
            break :blk invalidDiscoveryValue(issue_storage, "methodology.state_invalid", "/state/data", "The RPE top-set/backoff state is malformed.");
        break :blk discovery.validateState(.{ .rpeTopSetBackoff = .{ .config = config, .state = .{ .schemaVersion = state.schemaVersion, .data = data } } }, issue_storage) catch return error.OutputLimitReached;
    } else if (std.mem.eql(u8, request.value.methodologyId, exercise_policy.methodology_id)) blk: {
        const config = std.json.parseFromValueLeaky(exercise_policy.Config, allocator, request.value.config, .{}) catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            break :blk invalidDiscoveryValue(issue_storage, "methodology.config_invalid", "/config", "The exercise policy configuration is malformed.");
        };
        if (!include_state) break :blk discovery.validateConfig(.{ .policy = config }, issue_storage) catch return error.OutputLimitReached;
        const state = request.value.state orelse break :blk invalidDiscoveryValue(issue_storage, "methodology.state_invalid", "/state", "Exercise policy state is required.");
        const data = std.json.parseFromValueLeaky(exercise_policy.StateData, allocator, state.data, .{}) catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            break :blk invalidDiscoveryValue(issue_storage, "methodology.state_invalid", "/state/data", "The exercise policy state is malformed.");
        };
        break :blk discovery.validateState(.{ .policy = .{ .config = config, .state = .{ .schemaVersion = state.schemaVersion, .data = data } } }, issue_storage) catch return error.OutputLimitReached;
    } else return error.UnsupportedMethodology;
    return encodeOwned(runtime, ValidationResult{ .valid = issues.len == 0, .issues = issues }, out);
}

fn invalidDiscoveryValue(storage: []canonical.ValidationIssue, code: []const u8, path: []const u8, message: []const u8) []const canonical.ValidationIssue {
    std.debug.assert(storage.len != 0);
    storage[0] = .{
        .code = code,
        .path = path,
        .message = message,
        .severity = .@"error",
    };
    return storage[0..1];
}

fn parseInstantiationIds(allocator: std.mem.Allocator, value: workflows.InstantiationIdsDocument) error{ InvalidRequest, OutOfMemory }!workflows.InstantiationIds {
    const memberships = allocator.alloc(tracking.Id, value.membershipIds.len) catch return error.OutOfMemory;
    const sets = allocator.alloc(tracking.Id, value.setIds.len) catch return error.OutOfMemory;
    for (value.membershipIds, 0..) |id, index| memberships[index] = tracking.Id.parse(id) catch return error.InvalidRequest;
    for (value.setIds, 0..) |id, index| sets[index] = tracking.Id.parse(id) catch return error.InvalidRequest;
    return .{
        .workout_id = tracking.Id.parse(value.workoutId) catch return error.InvalidRequest,
        .membership_ids = memberships,
        .set_ids = sets,
    };
}

fn instantiationStorage(allocator: std.mem.Allocator) error{OutOfMemory}!workflows.InstantiationStorage {
    return .{
        .exercises = allocator.alloc(tracking.ExerciseMembership, workflows.max_template_exercises) catch return error.OutOfMemory,
        .sets = allocator.alloc(tracking.TrackedSet, workflows.max_template_sets) catch return error.OutOfMemory,
        .prescription_exercises = allocator.alloc(tracking.PrescribedExercise, workflows.max_template_exercises) catch return error.OutOfMemory,
        .prescription_sets = allocator.alloc(tracking.PrescribedSet, workflows.max_template_sets) catch return error.OutOfMemory,
        .metrics = allocator.alloc(tracking.Metric, tracking_workspace_items) catch return error.OutOfMemory,
    };
}

fn workflowIssuesToWire(allocator: std.mem.Allocator, values: []const tracking.Issue) error{OutOfMemory}![]const tracking_protocol.Issue {
    const output = allocator.alloc(tracking_protocol.Issue, values.len) catch return error.OutOfMemory;
    for (values, 0..) |issue, index| {
        const related = allocator.alloc([]const u8, issue.related_ids.len) catch return error.OutOfMemory;
        for (issue.related_ids, 0..) |id, related_index| related[related_index] = id.bytes;
        output[index] = .{
            .code = issue.code,
            .category = tracking_protocol.issueCategoryFromDomain(issue.category),
            .severity = tracking_protocol.issueSeverityFromDomain(issue.severity),
            .path = issue.path,
            .message = issue.message,
            .relatedIds = related,
        };
    }
    return output;
}

fn workflowWorkoutToWire(allocator: std.mem.Allocator, workout: tracking.Workout) error{ InvalidRequest, OutOfMemory }!tracking_protocol.TrackedWorkout {
    const wire = tracking_protocol.snapshotFromDomain(
        .{ .workouts = &.{workout} },
        (try wireResultStorage(allocator)).snapshot,
    ) catch return error.InvalidRequest;
    return wire.workouts[0];
}

fn executeRecommendationInstantiation(runtime: *Runtime, input: []const u8, out: *OwnedBuffer) ExecuteError!void {
    const document = workflows.decodeRecommendationInstantiationDocument(runtime.allocator(), input, .{}) catch |err| return mapTrackingError(err);
    defer document.deinit();
    var arena = std.heap.ArenaAllocator.init(runtime.allocator());
    defer arena.deinit();
    const allocator = arena.allocator();
    const value = document.value;
    const resolved_context = if (value.recommendationResult.recommendation) |recommendation| recommendation.resolvedTrainingContext else null;
    const result = workflows.instantiateRecommendation(value.recommendationResult, value.catalog, .{
        .scope = .{
            .host_scope_key = tracking.Id.parse(value.scope.hostScopeKey) catch return error.InvalidRequest,
            .athlete_id = if (value.scope.athleteId) |id| tracking.Id.parse(id) catch return error.InvalidRequest else null,
        },
        .ids = try parseInstantiationIds(allocator, value.ids),
        .created_at = tracking.Timestamp.parse(value.createdAt) catch return error.InvalidRequest,
        .accepted_recommendation_id = tracking.Id.parse(value.acceptedRecommendationId) catch return error.InvalidRequest,
        .methodology_state_revision = value.methodologyStateRevision,
        .methodology_state_fingerprint = value.methodologyStateFingerprint,
        .athlete_profile_id = if (resolved_context) |context| context.athleteProfileId else null,
        .athlete_profile_revision = if (resolved_context) |context| context.athleteProfileRevision else null,
        .athlete_profile_fingerprint = if (resolved_context) |context| context.athleteProfileFingerprint else null,
        .training_location_id = if (resolved_context) |context| context.locationId else null,
        .effective_equipment_ids = if (resolved_context) |context| context.availableEquipmentIds else &.{},
        .available_minutes = if (resolved_context) |context| context.availableMinutes else null,
        .hard_maximum_minutes = if (resolved_context) |context| context.hardMaximumMinutes else null,
        .session_goal_id = if (resolved_context) |context| if (context.goals.primary) |goal| goal.id else null else null,
        .active_restriction_ids = if (resolved_context) |context| try canonicalRestrictionIds(allocator, context.restrictions) else &.{},
    }, try instantiationStorage(allocator), allocator.alloc(tracking.Issue, 16) catch return error.OutOfMemory) catch return error.InvalidRequest;
    const wire: workflows.InstantiationDocumentResult = .{ .outcome = switch (result) {
        .accepted => |workout| .{ .accepted = try workflowWorkoutToWire(allocator, workout) },
        .rejected => |issues| .{ .rejected = try workflowIssuesToWire(allocator, issues) },
    } };
    try encodeOwned(runtime, wire, out);
}

fn canonicalRestrictionIds(allocator: std.mem.Allocator, restrictions: []const canonical.ResolvedRestriction) ExecuteError![]const []const u8 {
    const ids = allocator.alloc([]const u8, restrictions.len) catch return error.OutOfMemory;
    for (restrictions, ids) |restriction, *id| id.* = restriction.value.id;
    return ids;
}

fn executeTemplateInstantiation(runtime: *Runtime, input: []const u8, out: *OwnedBuffer) ExecuteError!void {
    const document = workflows.decodeTemplateInstantiationDocument(runtime.allocator(), input, .{}) catch |err| return mapTrackingError(err);
    defer document.deinit();
    var arena = std.heap.ArenaAllocator.init(runtime.allocator());
    defer arena.deinit();
    const allocator = arena.allocator();
    const value = document.value;
    const template = workflows.templateToDomain(value.template, .{
        .exercises = allocator.alloc(workflows.TemplateExercise, workflows.max_template_exercises) catch return error.OutOfMemory,
        .sets = allocator.alloc(workflows.TemplateSet, workflows.max_template_sets) catch return error.OutOfMemory,
        .metrics = allocator.alloc(tracking.Metric, tracking_workspace_items) catch return error.OutOfMemory,
        .tags = allocator.alloc(tracking.Id, tracking_workspace_items) catch return error.OutOfMemory,
    }) catch return error.InvalidRequest;
    const result = workflows.instantiateTemplate(template, value.catalog, .{
        .scope = .{
            .host_scope_key = tracking.Id.parse(value.scope.hostScopeKey) catch return error.InvalidRequest,
            .athlete_id = if (value.scope.athleteId) |id| tracking.Id.parse(id) catch return error.InvalidRequest else null,
        },
        .ids = try parseInstantiationIds(allocator, value.ids),
        .created_at = tracking.Timestamp.parse(value.createdAt) catch return error.InvalidRequest,
    }, try instantiationStorage(allocator), allocator.alloc(tracking.Issue, 16) catch return error.OutOfMemory) catch return error.InvalidRequest;
    const wire: workflows.InstantiationDocumentResult = .{ .outcome = switch (result) {
        .accepted => |workout| .{ .accepted = try workflowWorkoutToWire(allocator, workout) },
        .rejected => |issues| .{ .rejected = try workflowIssuesToWire(allocator, issues) },
    } };
    try encodeOwned(runtime, wire, out);
}

fn executeCompletionConversion(runtime: *Runtime, input: []const u8, out: *OwnedBuffer) ExecuteError!void {
    const document = workflows.decodeCompletionDocument(runtime.allocator(), input, .{}) catch |err| return mapTrackingError(err);
    defer document.deinit();
    var arena = std.heap.ArenaAllocator.init(runtime.allocator());
    defer arena.deinit();
    const allocator = arena.allocator();
    const snapshot = tracking_protocol.snapshotToDomain(.{ .workouts = &.{document.value.workout} }, try trackingSnapshotStorage(allocator)) catch return error.InvalidRequest;
    const result = workflows.completeForEvaluation(snapshot.workouts[0], document.value.catalog, .{
        .exercises = allocator.alloc(canonical.CompletedExercise, workflows.max_template_exercises) catch return error.OutOfMemory,
        .sets = allocator.alloc(canonical.CompletedSet, workflows.max_template_sets) catch return error.OutOfMemory,
        .metrics = allocator.alloc(canonical.Metric, tracking_workspace_items) catch return error.OutOfMemory,
        .amount_bytes = allocator.alloc([64]u8, tracking_workspace_items) catch return error.OutOfMemory,
        .tags = allocator.alloc([]const u8, tracking_workspace_items) catch return error.OutOfMemory,
    }, allocator.alloc(tracking.Issue, 16) catch return error.OutOfMemory) catch return error.InvalidRequest;
    const wire: workflows.CompletionDocumentResult = .{ .outcome = switch (result) {
        .accepted => |workout| .{ .accepted = workout },
        .rejected => |issues| .{ .rejected = try workflowIssuesToWire(allocator, issues) },
    } };
    try encodeOwned(runtime, wire, out);
}

fn trackingSnapshotStorage(allocator: std.mem.Allocator) error{OutOfMemory}!tracking_protocol.SnapshotConversionStorage {
    return .{
        .workouts = allocator.alloc(tracking.Workout, tracking_protocol.max_workouts) catch return error.OutOfMemory,
        .receipts = allocator.alloc(tracking.StartReceipt, tracking_protocol.max_workouts) catch return error.OutOfMemory,
        .exercises = allocator.alloc(tracking.ExerciseMembership, tracking_workspace_items) catch return error.OutOfMemory,
        .segments = allocator.alloc(tracking.Segment, tracking_workspace_items) catch return error.OutOfMemory,
        .sets = allocator.alloc(tracking.TrackedSet, tracking_workspace_items) catch return error.OutOfMemory,
        .metrics = allocator.alloc(tracking.Metric, tracking_workspace_items) catch return error.OutOfMemory,
        .prescription_exercises = allocator.alloc(tracking.PrescribedExercise, tracking_workspace_items) catch return error.OutOfMemory,
        .prescription_sets = allocator.alloc(tracking.PrescribedSet, tracking_workspace_items) catch return error.OutOfMemory,
        .tags = allocator.alloc(tracking.Id, tracking_workspace_items) catch return error.OutOfMemory,
        .catalog = allocator.alloc(tracking.ExerciseCatalogEntry, tracking_protocol.max_catalog_entries) catch return error.OutOfMemory,
    };
}

fn wireResultStorage(allocator: std.mem.Allocator) error{OutOfMemory}!tracking_protocol.BatchResultStorage {
    return .{
        .snapshot = .{
            .workouts = allocator.alloc(tracking_protocol.TrackedWorkout, tracking_protocol.max_workouts + tracking_protocol.max_commands_per_batch) catch return error.OutOfMemory,
            .receipts = allocator.alloc(tracking_protocol.StartReceipt, tracking_protocol.max_workouts + tracking_protocol.max_commands_per_batch) catch return error.OutOfMemory,
            .exercises = allocator.alloc(tracking_protocol.ExerciseMembership, tracking_workspace_items) catch return error.OutOfMemory,
            .segments = allocator.alloc(tracking_protocol.Segment, tracking_workspace_items) catch return error.OutOfMemory,
            .sets = allocator.alloc(tracking_protocol.TrackedSet, tracking_workspace_items) catch return error.OutOfMemory,
            .metrics = allocator.alloc(canonical.Metric, tracking_workspace_items) catch return error.OutOfMemory,
            .amountBytes = allocator.alloc([64]u8, tracking_workspace_items) catch return error.OutOfMemory,
            .prescription_exercises = allocator.alloc(tracking_protocol.PrescribedExercise, tracking_workspace_items) catch return error.OutOfMemory,
            .prescription_sets = allocator.alloc(tracking_protocol.PrescribedSet, tracking_workspace_items) catch return error.OutOfMemory,
            .tags = allocator.alloc([]const u8, tracking_workspace_items) catch return error.OutOfMemory,
            .catalog = allocator.alloc(tracking_protocol.ExerciseCatalogEntry, tracking_protocol.max_catalog_entries) catch return error.OutOfMemory,
        },
        .outcomes = allocator.alloc(tracking_protocol.CommandOutcome, tracking_protocol.max_commands_per_batch) catch return error.OutOfMemory,
        .accepted = allocator.alloc(tracking_protocol.AcceptedCommand, tracking_protocol.max_commands_per_batch) catch return error.OutOfMemory,
        .rejected = allocator.alloc(tracking_protocol.RejectedCommand, 1) catch return error.OutOfMemory,
        .issues = allocator.alloc(tracking_protocol.Issue, tracking_protocol.max_commands_per_batch) catch return error.OutOfMemory,
        .relatedIds = allocator.alloc([]const u8, tracking_workspace_items) catch return error.OutOfMemory,
    };
}

fn encodeOwned(runtime: *Runtime, value: anytype, out: *OwnedBuffer) ExecuteError!void {
    const bytes = runtime.allocator().alloc(u8, max_result_bytes) catch return error.OutOfMemory;
    errdefer runtime.allocator().free(bytes);
    const encoded = tracking_protocol.encode(value, bytes) catch return error.OutputLimitReached;
    out.* = .{ .data = bytes.ptr, .len = encoded.len, .capacity = bytes.len };
}

fn executeTrackingCommand(runtime: *Runtime, input: []const u8, out: *OwnedBuffer) ExecuteError!void {
    const document = tracking_protocol.decodeCommandRequest(runtime.allocator(), input, .{}) catch |err| return mapTrackingError(err);
    defer document.deinit();
    var arena = std.heap.ArenaAllocator.init(runtime.allocator());
    defer arena.deinit();
    const allocator = arena.allocator();
    const snapshot = tracking_protocol.snapshotToDomain(document.value.snapshot, try trackingSnapshotStorage(allocator)) catch return error.InvalidRequest;
    const metric_storage = allocator.alloc(tracking.Metric, tracking_workspace_items) catch return error.OutOfMemory;
    const segments = allocator.alloc(tracking.Segment, tracking.max_segments_per_set) catch return error.OutOfMemory;
    const command = tracking_protocol.commandToDomainWithSegments(document.value.command, metric_storage, segments) catch return error.InvalidRequest;
    const batch = tracking.applyAtomicBatch(snapshot, &.{command}, .{
        .workouts = allocator.alloc(tracking.Workout, tracking_protocol.max_workouts + 1) catch return error.OutOfMemory,
        .start_receipts = allocator.alloc(tracking.StartReceipt, tracking_protocol.max_workouts + 1) catch return error.OutOfMemory,
        .exercises = allocator.alloc(tracking.ExerciseMembership, tracking_workspace_items) catch return error.OutOfMemory,
        .sets = allocator.alloc(tracking.TrackedSet, tracking_workspace_items) catch return error.OutOfMemory,
        .issues = allocator.alloc(tracking.Issue, 1) catch return error.OutOfMemory,
        .outcomes = allocator.alloc(tracking.AcceptedCommand, 1) catch return error.OutOfMemory,
    }) catch return error.InvalidRequest;
    const result: tracking.CommandResult = switch (batch) {
        .accepted => |accepted| .{ .accepted = accepted.outcomes[0] },
        .rejected => |rejected| .{ .rejected = rejected },
    };
    const next_snapshot = switch (batch) {
        .accepted => |accepted| accepted.snapshot,
        .rejected => snapshot,
    };
    const wire = tracking_protocol.commandResultFromDomain(result, next_snapshot, try wireResultStorage(allocator)) catch return error.InvalidRequest;
    try encodeOwned(runtime, wire, out);
}

fn executeTrackingBatch(runtime: *Runtime, input: []const u8, out: *OwnedBuffer) ExecuteError!void {
    const document = tracking_protocol.decodeAtomicBatchRequest(runtime.allocator(), input, .{}) catch |err| return mapTrackingError(err);
    defer document.deinit();
    var arena = std.heap.ArenaAllocator.init(runtime.allocator());
    defer arena.deinit();
    const allocator = arena.allocator();
    const snapshot = tracking_protocol.snapshotToDomain(document.value.snapshot, try trackingSnapshotStorage(allocator)) catch return error.InvalidRequest;
    const commands = allocator.alloc(tracking.Command, document.value.commands.len) catch return error.OutOfMemory;
    const metrics = allocator.alloc(tracking.Metric, tracking_workspace_items) catch return error.OutOfMemory;
    const segments = allocator.alloc(tracking.Segment, tracking_workspace_items) catch return error.OutOfMemory;
    const converted = tracking_protocol.batchCommandsToDomainWithSegments(document.value.commands, commands, metrics, segments) catch return error.InvalidRequest;
    const result = tracking.applyAtomicBatch(snapshot, converted, .{
        .workouts = allocator.alloc(tracking.Workout, tracking_protocol.max_workouts + tracking_protocol.max_commands_per_batch) catch return error.OutOfMemory,
        .start_receipts = allocator.alloc(tracking.StartReceipt, tracking_protocol.max_workouts + tracking_protocol.max_commands_per_batch) catch return error.OutOfMemory,
        .exercises = allocator.alloc(tracking.ExerciseMembership, tracking_workspace_items) catch return error.OutOfMemory,
        .sets = allocator.alloc(tracking.TrackedSet, tracking_workspace_items) catch return error.OutOfMemory,
        .issues = allocator.alloc(tracking.Issue, tracking_protocol.max_commands_per_batch) catch return error.OutOfMemory,
        .outcomes = allocator.alloc(tracking.AcceptedCommand, tracking_protocol.max_commands_per_batch) catch return error.OutOfMemory,
    }) catch return error.InvalidRequest;
    const wire = tracking_protocol.batchResultFromDomain(result, snapshot, try wireResultStorage(allocator)) catch return error.InvalidRequest;
    try encodeOwned(runtime, wire, out);
}

fn mapTrackingError(err: anyerror) ExecuteError {
    return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.UnsupportedVersion => error.UnsupportedVersion,
        error.InputTooLarge => error.InputTooLarge,
        error.InvalidUtf8 => error.InvalidUtf8,
        error.MalformedJson => error.MalformedJson,
        error.NestingLimitExceeded => error.NestingLimitExceeded,
        error.CollectionLimitExceeded => error.CollectionLimitExceeded,
        error.ValueTooLarge => error.ValueTooLarge,
        error.InvalidDecimal => error.InvalidDecimal,
        else => error.InvalidRequest,
    };
}

fn statusForError(err: ExecuteError) Status {
    return switch (err) {
        error.OutOfMemory => .out_of_memory,
        error.UnsupportedVersion => .unsupported_version,
        error.UnsupportedMethodology => .unsupported_methodology,
        error.OutputLimitReached => .output_limit_reached,
        error.PayloadTooLarge => .input_limit_reached,
        error.CatalogLimitReached,
        error.InvalidRequest,
        error.InputTooLarge,
        error.InvalidUtf8,
        error.MalformedJson,
        error.NestingLimitExceeded,
        error.CollectionLimitExceeded,
        error.ValueTooLarge,
        error.InvalidDecimal,
        => .invalid_request,
    };
}

// These endpoints prescribe external loads and have no adaptive slot solver.
// Never accept a constraint that they cannot enforce.
fn validateLegacyGoals(
    profile: ?canonical.AthleteProfile,
    program: canonical.GoalSet,
    session: canonical.GoalSet,
) ExecuteError!void {
    const persistent = if (profile) |value| value.goals else canonical.GoalSet{};
    const equipment = session.equipmentMode orelse program.equipmentMode orelse persistent.equipmentMode;
    if (equipment != null and equipment.? != .unrestricted) return error.InvalidRequest;
    for ([_]canonical.GoalSet{ persistent, program, session }) |goals| {
        const items = goals.requirements orelse continue;
        if (items.len > athlete_profile.max_items) return error.InvalidRequest;
        for (items) |item| if (item.kind != .priority) return error.InvalidRequest;
    }
}

const Rejection = struct {
    code: []const u8,
    path: []const u8,
    message: []const u8,
    rule: ?[]const u8 = null,
    slot: ?canonical.ProgramExerciseSlot = null,
    provenance: ?canonical.ExerciseProgrammingProvenance = null,
    workout_id: ?[]const u8 = null,
    exercise_id: ?[]const u8 = null,
    severity: canonical.Severity = .@"error",
};

fn reject(runtime: *Runtime, out: *OwnedBuffer, source: anytype, failure: Rejection) ExecuteError!void {
    const T = @TypeOf(source);
    const program = T == canonical.ProgramRecommendationRequest or T == canonical.ProgramEvaluationRequest;
    const component = if (T == canonical.ProgramRecommendationRequest) source.program.strategy else if (T == canonical.ProgramEvaluationRequest)
        if (source.recommendation.programming) |p| p.strategy else canonical.ResolvedComponent{ .id = "unresolved", .version = "unresolved", .configVersion = 0 }
    else
        source.methodology;
    const ref: canonical.ResolvedComponent = .{ .id = component.id, .version = "unresolved", .configVersion = component.configVersion };
    const slot = failure.slot;
    const provenance = failure.provenance;
    const issue = .{
        .code = failure.code,
        .message = failure.message,
        .path = failure.path,
        .severity = failure.severity,
        .parameters = .{
            .rule = failure.rule orelse failure.code,
            .sourceId = if (slot) |s| s.progression.methodology.id else if (provenance) |p| p.progression.id else component.id,
            .slotId = if (slot) |s| s.slotId else if (provenance) |p| p.slotId else null,
            .stateId = if (slot) |s| s.progression.stateId else if (provenance) |p| p.stateId else null,
            .exerciseId = failure.exercise_id orelse if (slot) |s| s.exerciseId else null,
            .workoutId = failure.workout_id,
        },
    };

    return encodeOwned(runtime, .{
        .ok = false,
        .issues = .{issue},
        .metadata = .{
            .engineVersion = engine.engine_version,
            .schemaVersion = 1,
            .inputFingerprint = "unresolved",
            .resultFingerprint = "unresolved",
            .programStrategy = @as(?canonical.ResolvedComponent, if (program) ref else null),
            .methodology = @as(?canonical.ResolvedComponent, if (program) null else ref),
        },
    }, out);
}

fn contextRejection(allocator: std.mem.Allocator, issue: athlete_profile.Issue) ExecuteError!Rejection {
    const path = if (std.mem.startsWith(u8, issue.path, "/profile"))
        try std.mem.concat(allocator, u8, &.{ "/athleteProfile", issue.path["/profile".len..] })
    else if (std.mem.eql(u8, issue.code, "context.location_unknown")) "/trainingContext/locationId" else if (std.mem.eql(u8, issue.code, "context.equipment_delta_conflict")) "/trainingContext/equipment" else if (std.mem.startsWith(u8, issue.path, "/program")) "/program/trainingContext" else "/trainingContext";
    return .{ .code = issue.code, .path = path, .message = issue.message };
}

fn laneRejection(allocator: std.mem.Allocator, source: canonical.ProgramRecommendationRequest, index: usize, err: anyerror) ExecuteError!Rejection {
    const slot = source.program.exercises[index];
    const detail: struct { []const u8, []const u8, []const u8 } = switch (err) {
        error.DuplicateSlotId => .{ "program_strategy.duplicate_slot_id", "/slotId", "Exercise slot identities must be unique." },
        error.DuplicateStateId => .{ "progression.duplicate_state_id", "/progression/stateId", "Progression state identities must be unique." },
        error.UnsupportedMethodology => .{ "progression.unknown", "/progression/methodology/id", "The requested progression method is unavailable." },
        error.UnsupportedVersion => .{ "progression.unsupported_version", "/progression/methodology", "The requested progression version is unsupported." },
        error.IncompatibleProgression => .{ "exercise.rejected.incompatible_progression", "", "The exercise does not support this progression." },
        error.EquipmentUnavailable => .{ "exercise.rejected.equipment_unavailable", "", "Required equipment is unavailable." },
        error.ExerciseNotFound => .{ "session.required_exercise_unavailable", "/exerciseId", "The exercise is missing from the catalog." },
        error.ProgressionStateMismatch => .{ "progression.state_mismatch", "/progression/state", "State does not match the assigned progression." },
        error.InvalidProgressionState => .{ "progression.state_invalid", "/progression/state", "The assigned progression state is invalid." },
        else => .{ "progression.config_invalid", "/progression/methodology/config", "The assigned progression configuration is invalid." },
    };
    return .{ .slot = slot, .code = detail[0], .path = try std.fmt.allocPrint(allocator, "/program/exercises/{d}{s}", .{ index, detail[1] }), .message = detail[2], .rule = @errorName(err) };
}

fn recommendationRejection(allocator: std.mem.Allocator, source: anytype, failure: caudex.diagnostics.ProgrammingFailure, err: anyerror) ExecuteError!?Rejection {
    if (failure.issue) |issue| {
        if (@hasField(@TypeOf(source), "program")) {
            if (failure.slot_index) |i| {
                const state = std.mem.startsWith(u8, issue.path, "/methodologyState");
                const suffix = if (state) issue.path["/methodologyState".len..] else issue.path;
                const path = try std.fmt.allocPrint(allocator, "/program/exercises/{d}/progression{s}{s}", .{
                    i, if (state) "/state" else "", suffix,
                });
                return .{ .code = issue.code, .path = path, .message = issue.message, .severity = issue.severity, .slot = source.program.exercises[i] };
            }
        }
        return .{ .code = issue.code, .path = issue.path, .message = issue.message, .severity = issue.severity };
    }
    if (failure.training_issue) |issue| switch (issue) {
        .duplicate_exercise_id => |v| return .{ .code = issue.code(), .path = try std.fmt.allocPrint(allocator, "/catalog/{d}/id", .{v.duplicate_index}), .message = "Exercise IDs must be unique.", .exercise_id = source.catalog[v.duplicate_index].id },
        .invalid_exercise_knowledge => |v| return .{ .code = issue.code(), .path = try std.fmt.allocPrint(allocator, "/catalog/{d}/knowledge", .{v.exercise_index}), .message = "Invalid exercise knowledge.", .exercise_id = source.catalog[v.exercise_index].id },
        .missing_exercise_reference => |v| {
            if (@hasField(@TypeOf(source), "completedWorkout")) {
                const workout = source.completedWorkout;
                return .{
                    .code = issue.code(),
                    .path = try std.fmt.allocPrint(allocator, "/completedWorkout/exercises/{d}/exerciseId", .{v.exercise_index}),
                    .message = "Completed exercise is missing from the catalog.",
                    .workout_id = workout.id,
                    .exercise_id = workout.exercises[v.exercise_index].exerciseId,
                };
            }
            const workout = source.history.workouts[v.workout_index];
            return .{ .code = issue.code(), .path = try std.fmt.allocPrint(allocator, "/history/workouts/{d}/exercises/{d}/exerciseId", .{ v.workout_index, v.exercise_index }), .message = "Historical exercise is missing from the catalog.", .workout_id = workout.id, .exercise_id = workout.exercises[v.exercise_index].exerciseId };
        },
    };
    if (failure.evidence) |row| return .{
        .code = "history.incompatible",
        .path = try std.fmt.allocPrint(allocator, "/history/workouts/{d}/exercises/{d}", .{ row.workout_index, row.exercise_index }),
        .message = "This lift's recorded sets are incompatible with the progression method.",
        .rule = failure.rule,
        .workout_id = row.workout.id.bytes,
        .exercise_id = row.exercise.exercise_id.bytes,
        .slot = if (failure.slot_index) |i| if (@hasField(@TypeOf(source), "program")) source.program.exercises[i] else null else null,
    };
    if (@hasField(@TypeOf(source), "program")) {
        if (failure.slot_index) |i| return try laneRejection(allocator, source, i, err);
    }
    return null;
}

fn executeContextResolution(runtime: *Runtime, input: []const u8, out: *OwnedBuffer) ExecuteError!void {
    const document = try canonical_json.decodeValue(canonical.ContextResolutionRequest, runtime.allocator(), input, .{});
    defer document.deinit();
    const value = document.value;
    if (value.schemaVersion != 1) return error.UnsupportedVersion;
    var arena = std.heap.ArenaAllocator.init(runtime.allocator());
    defer arena.deinit();
    const allocator = arena.allocator();
    var issue: ?athlete_profile.Issue = null;
    var resolved = resolveContext(allocator, value.profile, value.program, value.session, value.request, &issue) catch |err| {
        const failure = issue orelse return err;
        return encodeOwned(runtime, canonical.ContextResolutionResult{
            .issues = &.{.{ .code = failure.code, .path = failure.path, .message = failure.message, .exerciseId = failure.exercise_id }},
        }, out);
    };
    defer resolved.deinit();
    return encodeOwned(runtime, canonical.ContextResolutionResult{
        .resolved = try resolvedToCanonical(allocator, resolved.value, .query),
        .issues = &.{},
    }, out);
}

fn resolveContext(
    allocator: std.mem.Allocator,
    profile: ?canonical.AthleteProfile,
    program: canonical.ProgramTrainingContext,
    session: anytype,
    request: canonical.ContextLayer,
    issue: *?athlete_profile.Issue,
) ExecuteError!athlete_profile.OwnedResolved {
    // Session constraints apply even without a persistent profile. Keep the
    // empty base internal so no synthetic identity enters the wire snapshot.
    return athlete_profile.resolveWithIssue(
        allocator,
        if (profile) |value| try translateAthleteProfile(allocator, value) else .{ .id = "anonymous" },
        try translateProgramContext(allocator, program),
        try translateTrainingContext(allocator, session),
        try translateTrainingContext(allocator, request),
        issue,
    ) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => error.InvalidRequest,
    };
}

fn executeRecommendation(runtime: *Runtime, input: []const u8, out: *OwnedBuffer, diagnose: bool) ExecuteError!void {
    const document = try canonical_json.decodeRecommendationRequest(
        runtime.allocator(),
        input,
        .{},
    );
    defer document.deinit();

    try validateLegacyGoals(document.value.athleteProfile, .{}, document.value.trainingContext.goals);
    var arena = std.heap.ArenaAllocator.init(runtime.allocator());
    defer arena.deinit();
    if (std.mem.eql(
        u8,
        document.value.methodology.id,
        rpe_top_set_backoff.methodology_id,
    )) {
        return executeRpeRecommendation(
            diagnose,
            runtime,
            arena.allocator(),
            document.value,
            out,
        );
    }
    var context_issue: ?athlete_profile.Issue = null;
    var resolved = resolveContext(arena.allocator(), document.value.athleteProfile, .{}, document.value.trainingContext, .{}, &context_issue) catch |err| {
        if (diagnose) if (context_issue) |issue| return reject(runtime, out, document.value, try contextRejection(arena.allocator(), issue));
        return err;
    };
    defer resolved.deinit();
    const request = try translateRequest(arena.allocator(), document.value, resolved.value);
    try validateSelectedCatalog(arena.allocator(), request.catalog, resolved.value);
    var engine_output: engine.Output = .{};
    var result = engine.recommendSession(request, &engine_output) catch |err| {
        if (diagnose and err == error.InvalidRequest) {
            if (try recommendationRejection(arena.allocator(), document.value, engine_output.failure, err)) |failure| return reject(runtime, out, document.value, failure);
        }
        return err;
    };
    if (document.value.athleteProfile != null) {
        if (result.recommendation) |*recommendation| {
            recommendation.resolvedTrainingContext = try resolvedToCanonical(arena.allocator(), resolved.value, .recommendation);
        }
    }
    var input_fingerprint: [64]u8 = undefined;
    var result_fingerprint: [64]u8 = undefined;
    fingerprintBytes("caudex:recommendation-request:v1\x00", input, &input_fingerprint);
    const result_projection = std.json.Stringify.valueAlloc(arena.allocator(), result.recommendation, .{ .emit_null_optional_fields = false }) catch return error.OutOfMemory;
    fingerprintBytes("caudex:recommendation-result:v1\x00", result_projection, &result_fingerprint);
    result.metadata.inputFingerprint = &input_fingerprint;
    result.metadata.resultFingerprint = &result_fingerprint;

    const bytes = runtime.allocator().alloc(u8, max_result_bytes) catch
        return error.OutOfMemory;
    errdefer runtime.allocator().free(bytes);
    const encoded = canonical_json.encode(result, bytes) catch
        return error.OutputLimitReached;
    out.* = .{
        .data = bytes.ptr,
        .len = encoded.len,
        .capacity = bytes.len,
    };
}

const RpeWireResult = struct {
    ok: bool = true,
    recommendation: canonical.SessionRecommendation,
    explanations: []const canonical.Explanation,
    warnings: []const canonical.ValidationIssue,
    issues: []const canonical.ValidationIssue = &.{},
    metadata: canonical.ResultMetadata,
};

fn executeRpeRecommendation(
    diagnose: bool,
    runtime: *Runtime,
    allocator: std.mem.Allocator,
    source: canonical.RecommendationRequest,
    out: *OwnedBuffer,
) ExecuteError!void {
    var context_issue: ?athlete_profile.Issue = null;
    var resolved = resolveContext(allocator, source.athleteProfile, .{}, source.trainingContext, .{}, &context_issue) catch |err| {
        if (diagnose) if (context_issue) |issue| return reject(runtime, out, source, try contextRejection(allocator, issue));
        return err;
    };
    defer resolved.deinit();
    if (source.methodology.configVersion != rpe_top_set_backoff.config_version) {
        return error.UnsupportedVersion;
    }
    _ = try resolvedVersion(source.methodology.versionRequirement);
    if (source.catalog.len != 1) return error.InvalidRequest;
    const config = std.json.parseFromValueLeaky(
        rpe_top_set_backoff.Config,
        allocator,
        source.methodology.config,
        .{ .ignore_unknown_fields = false },
    ) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else error.InvalidRequest;
    const state = try translateRpeState(allocator, source.methodologyState);
    const catalog = try translateCatalog(allocator, source.catalog);
    const history = try translateHistory(allocator, source.history);
    const exercise = catalog.exercises[0];
    var issues: [64]training.ValidationIssue = undefined;
    const validation = training.validate(catalog, history, &issues) catch return error.OutputLimitReached;
    if (validation.len != 0) {
        if (diagnose) if (try recommendationRejection(allocator, source, .{ .training_issue = validation[0] }, error.InvalidRequest)) |issue| return reject(runtime, out, source, issue);
        return error.InvalidRequest;
    }
    const as_of = primitives.Timestamp.parse(source.asOf) catch return error.InvalidRequest;
    for (history.workouts) |workout| {
        if (workout.completed_at.before(workout.started_at) or as_of.before(workout.completed_at)) return error.InvalidRequest;
    }
    try validateSelectedCatalog(allocator, catalog, resolved.value);
    const available = try translateIds(allocator, resolved.value.available_equipment_ids);
    if (!caudex.exercise_knowledge.requiredEquipmentSatisfied(exercise, available)) return error.InvalidRequest;
    const method = programming.Method{ .rpe_top_set_backoff = .{ .config = config, .state = state } };
    if (method.compatibility(exercise) == .incompatible) return error.InvalidRequest;
    var failure: caudex.diagnostics.ProgrammingFailure = .{};
    const top = rpe_top_set_backoff.recommendWithDiagnostics(
        config,
        state,
        history,
        exercise.id,
        &failure,
    ) catch |err| {
        if (diagnose) {
            if (try recommendationRejection(allocator, source, failure, err)) |issue| return reject(runtime, out, source, issue);
        }
        return error.InvalidRequest;
    };
    const backoff = rpe_top_set_backoff.recommendBackoffs(
        config,
        top,
    ) catch return error.InvalidRequest;

    const sets = try programming.assembleRpeSets(
        allocator,
        top,
        backoff,
        &.{ "explanation-1", "explanation-2" },
        &.{"explanation-3"},
    );
    const selection_refs = [_][]const u8{ "explanation-1", "explanation-2", "explanation-3" };
    const exercises = [_]canonical.ExerciseRecommendation{.{
        .exerciseId = exercise.id.bytes,
        .sets = sets,
        .explanationRefs = &selection_refs,
    }};
    const explanations = [_]canonical.Explanation{
        .{
            .id = "explanation-1",
            .code = "exercise.selected.available_equipment",
            .category = "selection",
            .summary = "Available equipment supported the exercise selection.",
            .subject = .{ .exerciseId = exercise.id.bytes },
            .severity = .info,
        },
        .{
            .id = "explanation-2",
            .code = top.explanation.code,
            .category = "load",
            .summary = top.explanation.summary,
            .subject = .{ .exerciseId = exercise.id.bytes },
            .ruleId = top.explanation.rule_id,
            .severity = .info,
        },
        .{
            .id = "explanation-3",
            .code = backoff.explanation.code,
            .category = "load",
            .summary = backoff.explanation.summary,
            .subject = .{ .exerciseId = exercise.id.bytes },
            .ruleId = backoff.explanation.rule_id,
            .severity = .info,
        },
    };
    const warnings: []const canonical.ValidationIssue = if (top.warning) |warning|
        try allocator.dupe(canonical.ValidationIssue, &.{warning})
    else
        &.{};
    const canonical_storage = try allocator.alloc(u8, max_result_bytes);
    const canonical_input = canonical_json.encode(source, canonical_storage) catch
        return error.OutputLimitReached;
    var input_fingerprint: [64]u8 = undefined;
    var result_fingerprint: [64]u8 = undefined;
    fingerprintBytes("caudex:recommendation-request:v1\x00", canonical_input, &input_fingerprint);
    var result_hash = std.crypto.hash.sha2.Sha256.init(.{});
    result_hash.update("caudex:recommendation-result:v1\x00");
    result_hash.update(&input_fingerprint);
    result_hash.update(exercise.id.bytes);
    result_hash.update(top.explanation.code);
    result_hash.update(backoff.explanation.code);
    finishHex(&result_hash, &result_fingerprint);
    const wire = RpeWireResult{
        .recommendation = .{ .exercises = &exercises, .resolvedTrainingContext = if (source.athleteProfile != null) try resolvedToCanonical(allocator, resolved.value, .recommendation) else null },
        .explanations = &explanations,
        .warnings = warnings,
        .metadata = .{
            .engineVersion = engine.engine_version,
            .schemaVersion = engine.schema_version,
            .methodology = .{
                .id = rpe_top_set_backoff.methodology_id,
                .version = "0.1.0",
                .configVersion = rpe_top_set_backoff.config_version,
            },
            .inputFingerprint = &input_fingerprint,
            .resultFingerprint = &result_fingerprint,
        },
    };
    const bytes = runtime.allocator().alloc(u8, max_result_bytes) catch
        return error.OutOfMemory;
    errdefer runtime.allocator().free(bytes);
    const encoded = canonical_json.encode(wire, bytes) catch
        return error.OutputLimitReached;
    out.* = .{ .data = bytes.ptr, .len = encoded.len, .capacity = bytes.len };
}

fn executeProgramRecommendation(runtime: *Runtime, input: []const u8, out: *OwnedBuffer, diagnose: bool) ExecuteError!void {
    const document = try canonical_json.decodeProgramRecommendationRequest(runtime.allocator(), input, .{});
    defer document.deinit();
    const source = document.value;
    try validateLegacyGoals(source.athleteProfile, source.program.trainingContext.goals, source.trainingContext.goals);
    if (!std.mem.eql(u8, source.program.strategy.id, programming.fixed_session_id)) {
        if (diagnose) return reject(runtime, out, source, .{ .code = "program_strategy.unknown", .path = "/program/strategy/id", .message = "The requested strategy is unavailable." });
        return error.UnsupportedMethodology;
    }
    if (source.program.strategy.configVersion != programming.fixed_session_config_version) {
        if (diagnose) return reject(runtime, out, source, .{ .code = "program_strategy.unsupported_version", .path = "/program/strategy", .message = "Unsupported strategy version." });
        return error.UnsupportedVersion;
    }
    if (source.program.strategy.config != .object or source.program.strategy.config.object.count() != 0) {
        if (diagnose) return reject(runtime, out, source, .{ .code = "program_strategy.config_invalid", .path = "/program/strategy/config", .message = "Invalid fixed-session configuration." });
        return error.InvalidRequest;
    }
    _ = resolvedVersion(source.program.strategy.versionRequirement) catch |err| {
        if (diagnose) return reject(runtime, out, source, .{ .code = "program_strategy.unsupported_version", .path = "/program/strategy", .message = "Unsupported strategy version." });
        return err;
    };
    if (source.program.exercises.len == 0 or source.program.exercises.len > programming.max_exercises) {
        if (diagnose) return reject(runtime, out, source, .{ .code = "program_strategy.config_invalid", .path = "/program/exercises", .message = "Invalid fixed-session configuration." });
        return error.InvalidRequest;
    }

    var arena = std.heap.ArenaAllocator.init(runtime.allocator());
    defer arena.deinit();
    const allocator = arena.allocator();
    var context_issue: ?athlete_profile.Issue = null;
    var resolved = resolveContext(allocator, source.athleteProfile, source.program.trainingContext, source.trainingContext, .{}, &context_issue) catch |err| {
        if (diagnose) if (context_issue) |issue| return reject(runtime, out, source, try contextRejection(allocator, issue));
        return err;
    };
    defer resolved.deinit();
    const slots = allocator.alloc(programming.ExerciseSlot, source.program.exercises.len) catch return error.OutOfMemory;
    for (source.program.exercises, slots, 0..) |slot, *translated, i| {
        if (diagnose) programming.validateLaneIdentity(slots[0..i], slot.slotId, slot.progression.stateId) catch |err| return reject(runtime, out, source, try laneRejection(allocator, source, i, err));
        var parsing_state = false;
        translated.* = .{
            .slot_id = primitives.Id.parse(slot.slotId) catch return error.InvalidRequest,
            .exercise_id = primitives.Id.parse(slot.exerciseId) catch return error.InvalidRequest,
            .state_id = primitives.Id.parse(slot.progression.stateId) catch return error.InvalidRequest,
            .progression = translateAssignment(allocator, slot.progression, &parsing_state) catch |err| {
                if (!diagnose or err == error.OutOfMemory) return err;
                return reject(runtime, out, source, try laneRejection(allocator, source, i, if (parsing_state) error.ProgressionStateMismatch else err));
            },
        };
    }
    const translated_catalog = try translateCatalog(allocator, source.catalog);
    try validateResolvedProgramContext(allocator, translated_catalog, slots, resolved.value);
    var failure: caudex.diagnostics.ProgrammingFailure = .{};
    var recommendation = programming.recommendFixedSessionWithDiagnostics(runtime.allocator(), .{
        .as_of = primitives.Timestamp.parse(source.asOf) catch return error.InvalidRequest,
        .catalog = translated_catalog,
        .history = try translateHistory(allocator, source.history),
        .available_equipment_ids = try translateIds(allocator, resolved.value.available_equipment_ids),
        .slots = slots,
        .program_state = if (source.program.state) |state| .{ .schema_version = state.schemaVersion, .data = state.data } else null,
    }, &failure) catch |err| {
        if (diagnose and mapProgrammingError(err) == error.InvalidRequest) {
            if (try recommendationRejection(allocator, source, failure, err)) |issue| return reject(runtime, out, source, issue);
        }
        return mapProgrammingError(err);
    };
    defer recommendation.deinit();
    if (source.athleteProfile != null) {
        const resolved_wire = try resolvedToCanonical(allocator, resolved.value, .recommendation);
        if (recommendation.recommendation.programming) |*programming_metadata| {
            programming_metadata.resolvedTrainingContext = resolved_wire;
        }
        recommendation.recommendation.resolvedTrainingContext = resolved_wire;
    }

    var input_fingerprint: [64]u8 = undefined;
    var result_fingerprint: [64]u8 = undefined;
    fingerprintBytes("caudex:program-recommendation-request:v1\x00", input, &input_fingerprint);
    const recommendation_bytes = std.json.Stringify.valueAlloc(allocator, recommendation.recommendation, .{ .emit_null_optional_fields = false }) catch return error.OutOfMemory;
    fingerprintBytes("caudex:program-recommendation-result:v1\x00", recommendation_bytes, &result_fingerprint);
    const result = canonical.ProgramRecommendationResult{
        .ok = true,
        .recommendation = recommendation.recommendation,
        .explanations = recommendation.explanations,
        .metadata = .{
            .engineVersion = engine.engine_version,
            .schemaVersion = 1,
            .programStrategy = .{ .id = programming.fixed_session_id, .version = programming.fixed_session_version, .configVersion = programming.fixed_session_config_version },
            .inputFingerprint = &input_fingerprint,
            .resultFingerprint = &result_fingerprint,
        },
    };
    try encodeOwned(runtime, result, out);
}

fn validateResolvedProgramContext(allocator: std.mem.Allocator, catalog: training.ExerciseCatalog, slots: []const programming.ExerciseSlot, context: athlete_profile.Resolved) ExecuteError!void {
    for (context.required_exercises) |required| {
        for (slots) |slot| if (std.mem.eql(u8, slot.exercise_id.bytes, required.exercise_id)) break else {} else return error.InvalidRequest;
    }
    const restrictions = try equipmentRestrictions(allocator, context);
    for (slots) |slot| {
        const exercise = catalog.find(slot.exercise_id) orelse return error.InvalidRequest;
        try programming.validateSelectedExercise(exercise, context, restrictions);
    }
}

// Both single-methodology operations prescribe every catalog exercise.
fn validateSelectedCatalog(allocator: std.mem.Allocator, catalog: training.ExerciseCatalog, context: athlete_profile.Resolved) ExecuteError!void {
    for (context.required_exercises) |required| {
        const id = primitives.Id.parse(required.exercise_id) catch return error.InvalidRequest;
        if (catalog.find(id) == null) return error.InvalidRequest;
    }
    const restrictions = try equipmentRestrictions(allocator, context);
    for (catalog.exercises) |*exercise| try programming.validateSelectedExercise(exercise, context, restrictions);
}

fn equipmentRestrictions(allocator: std.mem.Allocator, context: athlete_profile.Resolved) ExecuteError!caudex.exercise_knowledge.SetupFilter {
    var excluded: std.ArrayList(primitives.Id) = .empty;
    for (context.restrictions) |restriction| {
        if (restriction.value.target_kind != .equipment) continue;
        try excluded.append(allocator, primitives.Id.parse(restriction.value.target_id) catch return error.InvalidRequest);
    }
    if (excluded.items.len == 0) return .{};
    return .{ .available = try translateIds(allocator, context.available_equipment_ids), .excluded = excluded.items };
}

fn executeProgramEvaluation(runtime: *Runtime, input: []const u8, out: *OwnedBuffer, diagnose: bool) ExecuteError!void {
    const document = try canonical_json.decodeProgramEvaluationRequest(runtime.allocator(), input, .{});
    defer document.deinit();
    var arena = std.heap.ArenaAllocator.init(runtime.allocator());
    defer arena.deinit();
    const allocator = arena.allocator();
    const completed = training.CompletedWorkout{
        .id = primitives.Id.parse(document.value.completedWorkout.id) catch return error.InvalidRequest,
        .started_at = primitives.Timestamp.parse(document.value.completedWorkout.startedAt) catch return error.InvalidRequest,
        .completed_at = primitives.Timestamp.parse(document.value.completedWorkout.completedAt) catch return error.InvalidRequest,
        .exercises = try translateCompletedExercises(allocator, document.value.completedWorkout.exercises),
    };
    const as_of = primitives.Timestamp.parse(document.value.asOf) catch return error.InvalidRequest;
    if (completed.completed_at.before(completed.started_at) or as_of.before(completed.completed_at)) return error.InvalidRequest;
    const catalog = try translateCatalog(allocator, document.value.catalog);
    const completed_snapshot = [_]training.CompletedWorkout{completed};
    var validation_storage: [64]training.ValidationIssue = undefined;
    const validation_issues = training.validate(catalog, .{ .workouts = &completed_snapshot }, &validation_storage) catch return error.OutputLimitReached;
    if (validation_issues.len != 0) {
        if (diagnose) if (try recommendationRejection(allocator, document.value, .{ .training_issue = validation_issues[0] }, error.InvalidRequest)) |issue| return reject(runtime, out, document.value, issue);
        return error.InvalidRequest;
    }
    var failure: programming.EvaluationFailure = .{};
    const prescription = document.value.recommendation;
    var evaluated = programming.evaluateFixedSessionWithDiagnostics(runtime.allocator(), prescription, completed, &failure) catch |err| {
        if (!diagnose or err == error.OutOfMemory or err == error.OutputLimitReached) return mapProgrammingError(err);
        const path = switch (err) {
            error.UnsupportedProgressionVersion,
            error.RecommendationProvenanceMismatch,
            error.ProgressionStateMismatch,
            error.InvalidProgressionConfig,
            => if (failure.prescription_index) |i|
                try std.fmt.allocPrint(allocator, "/recommendation/exercises/{d}/programming", .{i})
            else
                "/recommendation/programming",
            else => if (failure.completed_index) |i|
                try std.fmt.allocPrint(allocator, "/completedWorkout/exercises/{d}", .{i})
            else
                "/completedWorkout",
        };
        return reject(runtime, out, document.value, .{
            .code = "evaluation.rejected",
            .path = path,
            .workout_id = completed.id.bytes,
            .exercise_id = if (failure.completed_index) |i| completed.exercises[i].exercise_id.bytes else null,
            .provenance = if (failure.prescription_index) |i| prescription.exercises[i].programming else null,
            .rule = @errorName(err),
            .message = "The recorded workout could not be evaluated against this prescription.",
        });
    };
    defer evaluated.deinit();
    const exercise_results = evaluated.evaluation.exercises;
    const proposals = allocator.alloc(canonical.ProgressionStateProposal, evaluated.evaluation.state_proposals.len) catch return error.OutOfMemory;
    for (evaluated.evaluation.state_proposals, proposals) |proposal, *wire| {
        const state = switch (proposal.state) {
            inline else => |value| canonical.MethodologyState{ .schemaVersion = value.schemaVersion, .data = try valueToJson(allocator, value.data) },
        };
        wire.* = .{
            .stateId = proposal.state_id.bytes,
            .progression = .{ .id = proposal.method_id, .version = proposal.method_version, .configVersion = 1 },
            .state = state,
        };
    }
    const strategy = document.value.recommendation.programming orelse return error.InvalidRequest;
    var input_fingerprint: [64]u8 = undefined;
    var result_fingerprint: [64]u8 = undefined;
    fingerprintBytes("caudex:program-evaluation-request:v1\x00", input, &input_fingerprint);
    const proposal_bytes = std.json.Stringify.valueAlloc(allocator, proposals, .{ .emit_null_optional_fields = false }) catch return error.OutOfMemory;
    fingerprintBytes("caudex:program-evaluation-result:v1\x00", proposal_bytes, &result_fingerprint);
    const result = canonical.ProgramEvaluationResult{
        .ok = true,
        .evaluation = .{ .outcome = "evaluated", .exercises = exercise_results },
        .nextProgramState = if (evaluated.evaluation.next_program_state) |state| .{ .schemaVersion = state.schema_version, .data = state.data } else null,
        .progressionStateProposals = proposals,
        .explanations = evaluated.evaluation.explanations,
        .metadata = .{
            .engineVersion = engine.engine_version,
            .schemaVersion = 1,
            .programStrategy = strategy.strategy,
            .inputFingerprint = &input_fingerprint,
            .resultFingerprint = &result_fingerprint,
        },
    };
    try encodeOwned(runtime, result, out);
}

fn translateProgression(allocator: std.mem.Allocator, source: canonical.ProgressionAssignment) ExecuteError!programming.Method {
    var parsing_state = false;
    return translateAssignment(allocator, source, &parsing_state);
}

fn translateAssignment(allocator: std.mem.Allocator, source: canonical.ProgressionAssignment, parsing_state: *bool) ExecuteError!programming.Method {
    if (source.methodology.configVersion != 1) return error.UnsupportedVersion;
    _ = try resolvedVersion(source.methodology.versionRequirement);
    if (std.mem.eql(u8, source.methodology.id, double_progression.methodology_id)) {
        const config = std.json.parseFromValueLeaky(double_progression.Config, allocator, source.methodology.config, .{ .ignore_unknown_fields = false }) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else error.InvalidRequest;
        parsing_state.* = true;
        return .{ .double_progression = .{ .config = config, .state = try translateState(allocator, source.state, config) } };
    }
    if (std.mem.eql(u8, source.methodology.id, rpe_top_set_backoff.methodology_id)) {
        const config = std.json.parseFromValueLeaky(rpe_top_set_backoff.Config, allocator, source.methodology.config, .{ .ignore_unknown_fields = false }) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else error.InvalidRequest;
        parsing_state.* = true;
        return .{ .rpe_top_set_backoff = .{ .config = config, .state = try translateRpeState(allocator, source.state) } };
    }
    if (std.mem.eql(u8, source.methodology.id, exercise_policy.methodology_id)) {
        const config = std.json.parseFromValueLeaky(exercise_policy.Config, allocator, source.methodology.config, .{}) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else error.InvalidRequest;
        parsing_state.* = true;
        const state: ?exercise_policy.State = if (source.state) |input| blk: {
            if (input.schemaVersion != exercise_policy.state_schema_version) return error.UnsupportedVersion;
            const data = std.json.parseFromValueLeaky(exercise_policy.StateData, allocator, input.data, .{}) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else error.InvalidRequest;
            break :blk .{ .schemaVersion = input.schemaVersion, .data = data };
        } else null;
        return .{ .policy = .{ .config = config, .state = state } };
    }
    return error.UnsupportedMethodology;
}

fn mapProgrammingError(err: programming.Error) ExecuteError {
    return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.OutputLimitReached => error.OutputLimitReached,
        error.UnsupportedProgressionVersion => error.UnsupportedVersion,
        else => error.InvalidRequest,
    };
}

fn valueToJson(allocator: std.mem.Allocator, value: anytype) ExecuteError!std.json.Value {
    const bytes = std.json.Stringify.valueAlloc(allocator, value, .{ .emit_null_optional_fields = false }) catch return error.OutOfMemory;
    return std.json.parseFromSliceLeaky(std.json.Value, allocator, bytes, .{}) catch return error.InvalidRequest;
}

fn translateRpeState(
    allocator: std.mem.Allocator,
    source: ?canonical.MethodologyState,
) ExecuteError!?rpe_top_set_backoff.State {
    const state = source orelse return null;
    if (state.schemaVersion != rpe_top_set_backoff.state_schema_version) {
        return error.UnsupportedVersion;
    }
    const data = std.json.parseFromValueLeaky(
        rpe_top_set_backoff.StateData,
        allocator,
        state.data,
        .{ .ignore_unknown_fields = false },
    ) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else error.InvalidRequest;
    return .{ .schemaVersion = state.schemaVersion, .data = data };
}

const EvaluationWireResult = struct {
    ok: bool = true,
    evaluation: canonical.PerformanceEvaluation,
    nextMethodologyState: double_progression.State,
    explanations: []const canonical.Explanation,
    warnings: []const canonical.ValidationIssue,
    issues: []const canonical.ValidationIssue = &.{},
    metadata: canonical.ResultMetadata,
};

fn executeEvaluation(runtime: *Runtime, input: []const u8, out: *OwnedBuffer, diagnose: bool) ExecuteError!void {
    const document = try canonical_json.decodeEvaluationRequest(
        runtime.allocator(),
        input,
        .{},
    );
    defer document.deinit();

    var arena = std.heap.ArenaAllocator.init(runtime.allocator());
    defer arena.deinit();
    const request = try translateEvaluationRequest(
        arena.allocator(),
        document.value,
    );
    var engine_output: engine.EvaluationOutput = .{};
    const evaluation = engine.evaluatePerformance(request, &engine_output) catch |err| {
        if (diagnose and err == error.InvalidRequest) {
            const failure = engine_output.failure;
            if (try recommendationRejection(arena.allocator(), document.value, failure, err)) |issue| return reject(runtime, out, document.value, issue);
            return reject(runtime, out, document.value, .{
                .code = "evaluation.rejected",
                .path = "/completedWorkout",
                .workout_id = document.value.completedWorkout.id,
                .rule = failure.rule orelse @errorName(err),
                .message = "The recorded workout could not be evaluated.",
            });
        }
        return err;
    };

    const exercise_count = evaluation.exercises.len;
    const exercises = arena.allocator().alloc(
        canonical.ExerciseEvaluation,
        exercise_count,
    ) catch return error.OutOfMemory;
    const explanations = arena.allocator().alloc(
        canonical.Explanation,
        exercise_count,
    ) catch return error.OutOfMemory;
    const warning_storage = arena.allocator().alloc(
        canonical.ValidationIssue,
        exercise_count,
    ) catch return error.OutOfMemory;
    const reference_storage = arena.allocator().alloc(
        [1][]const u8,
        exercise_count,
    ) catch return error.OutOfMemory;
    var warning_len: usize = 0;
    for (evaluation.exercises, 0..) |item, index| {
        const explanation_id = std.fmt.allocPrint(
            arena.allocator(),
            "explanation-{d}",
            .{index + 1},
        ) catch return error.OutOfMemory;
        reference_storage[index] = .{explanation_id};
        exercises[index] = .{
            .exerciseId = item.exercise_id,
            .outcome = item.outcome,
            .explanationRefs = &reference_storage[index],
        };
        explanations[index] = .{
            .id = explanation_id,
            .code = item.explanation.code,
            .category = "progression",
            .summary = item.explanation.summary,
            .subject = .{ .exerciseId = item.exercise_id },
            .evidence = &.{.{ .path = "/completedWorkout" }},
            .ruleId = item.explanation.rule_id,
            .severity = .info,
        };
        if (item.warning) |warning| {
            warning_storage[warning_len] = warning;
            warning_len += 1;
        }
    }

    var input_fingerprint: [64]u8 = undefined;
    var result_fingerprint: [64]u8 = undefined;
    const canonical_input_storage = arena.allocator().alloc(
        u8,
        max_result_bytes,
    ) catch return error.OutOfMemory;
    const canonical_input = canonical_json.encode(
        document.value,
        canonical_input_storage,
    ) catch return error.OutputLimitReached;
    fingerprintBytes(
        "caudex:evaluation-request:v1\x00",
        canonical_input,
        &input_fingerprint,
    );
    var result_hash = std.crypto.hash.sha2.Sha256.init(.{});
    result_hash.update("caudex:evaluation-result:v1\x00");
    result_hash.update(&input_fingerprint);
    result_hash.update(evaluation.outcome);
    for (evaluation.exercises) |item| {
        result_hash.update(item.exercise_id);
        result_hash.update(item.outcome);
        result_hash.update(item.explanation.code);
    }
    finishHex(&result_hash, &result_fingerprint);

    const wire = EvaluationWireResult{
        .evaluation = .{
            .outcome = evaluation.outcome,
            .exercises = exercises,
        },
        .nextMethodologyState = evaluation.next_state,
        .explanations = explanations,
        .warnings = warning_storage[0..warning_len],
        .metadata = .{
            .engineVersion = engine.engine_version,
            .schemaVersion = engine.schema_version,
            .methodology = .{
                .id = request.methodology_id.bytes,
                .version = "0.1.0",
                .configVersion = double_progression.config_version,
            },
            .inputFingerprint = &input_fingerprint,
            .resultFingerprint = &result_fingerprint,
        },
    };
    const bytes = runtime.allocator().alloc(u8, max_result_bytes) catch
        return error.OutOfMemory;
    errdefer runtime.allocator().free(bytes);
    const encoded = canonical_json.encode(wire, bytes) catch
        return error.OutputLimitReached;
    out.* = .{
        .data = bytes.ptr,
        .len = encoded.len,
        .capacity = bytes.len,
    };
}

fn translateEvaluationRequest(
    allocator: std.mem.Allocator,
    request: canonical.EvaluationRequest,
) ExecuteError!engine.EvaluationRequest {
    if (!std.mem.eql(
        u8,
        request.methodology.id,
        double_progression.methodology_id,
    )) {
        return error.UnsupportedMethodology;
    }
    if (request.methodology.configVersion != double_progression.config_version) {
        return error.UnsupportedVersion;
    }
    const config = std.json.parseFromValueLeaky(
        double_progression.Config,
        allocator,
        request.methodology.config,
        .{ .ignore_unknown_fields = false },
    ) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else error.InvalidRequest;
    const completed_workout = allocator.create(training.CompletedWorkout) catch
        return error.OutOfMemory;
    completed_workout.* = .{
        .id = primitives.Id.parse(request.completedWorkout.id) catch
            return error.InvalidRequest,
        .started_at = primitives.Timestamp.parse(
            request.completedWorkout.startedAt,
        ) catch return error.InvalidRequest,
        .completed_at = primitives.Timestamp.parse(
            request.completedWorkout.completedAt,
        ) catch return error.InvalidRequest,
        .exercises = try translateCompletedExercises(
            allocator,
            request.completedWorkout.exercises,
        ),
    };
    return .{
        .as_of = primitives.Timestamp.parse(request.asOf) catch
            return error.InvalidRequest,
        .methodology_id = primitives.Id.parse(request.methodology.id) catch
            return error.InvalidRequest,
        .methodology_version = try resolvedVersion(
            request.methodology.versionRequirement,
        ),
        .config = config,
        .methodology_state = try translateState(
            allocator,
            request.methodologyState,
            config,
        ),
        .catalog = try translateCatalog(allocator, request.catalog),
        .completed_workout = completed_workout,
    };
}

fn fingerprintBytes(
    domain: []const u8,
    bytes: []const u8,
    out: *[64]u8,
) void {
    var hash = std.crypto.hash.sha2.Sha256.init(.{});
    hash.update(domain);
    hash.update(bytes);
    finishHex(&hash, out);
}

fn finishHex(hash: *std.crypto.hash.sha2.Sha256, out: *[64]u8) void {
    var digest: [32]u8 = undefined;
    hash.final(&digest);
    const alphabet = "0123456789abcdef";
    for (digest, 0..) |byte, index| {
        out[index * 2] = alphabet[byte >> 4];
        out[index * 2 + 1] = alphabet[byte & 0x0f];
    }
}

fn translateRequest(
    allocator: std.mem.Allocator,
    request: canonical.RecommendationRequest,
    context: athlete_profile.Resolved,
) ExecuteError!engine.RecommendationRequest {
    if (!std.mem.eql(
        u8,
        request.methodology.id,
        double_progression.methodology_id,
    )) {
        return error.UnsupportedMethodology;
    }
    if (request.methodology.configVersion != double_progression.config_version) {
        return error.UnsupportedVersion;
    }
    const config = std.json.parseFromValueLeaky(
        double_progression.Config,
        allocator,
        request.methodology.config,
        .{ .ignore_unknown_fields = false },
    ) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else error.InvalidRequest;
    const catalog = try translateCatalog(allocator, request.catalog);
    const history = try translateHistory(allocator, request.history);
    const equipment = try translateIds(allocator, context.available_equipment_ids);
    const excluded_exercises = try translateResolvedExercises(allocator, context.excluded_exercises);
    const excluded_movements = try translateResolvedRestrictions(allocator, context.restrictions, .movement_pattern);
    const excluded_restriction_tags = try translateResolvedRestrictions(allocator, context.restrictions, .restriction_tag);
    const required_exercises = try translateResolvedExercises(allocator, context.required_exercises);
    return .{
        .as_of = primitives.Timestamp.parse(request.asOf) catch
            return error.InvalidRequest,
        .methodology_id = primitives.Id.parse(request.methodology.id) catch
            return error.InvalidRequest,
        .methodology_version = try resolvedVersion(
            request.methodology.versionRequirement,
        ),
        .config = config,
        .methodology_state = try translateState(
            allocator,
            request.methodologyState,
            config,
        ),
        .catalog = catalog,
        .history = history,
        .available_equipment_ids = equipment,
        .excluded_exercise_ids = excluded_exercises,
        .excluded_movement_pattern_ids = excluded_movements,
        .excluded_restriction_tag_ids = excluded_restriction_tags,
        .required_exercise_ids = required_exercises,
        .max_working_sets = request.trainingContext.maxSets,
    };
}

fn translateResolvedExercises(allocator: std.mem.Allocator, values: []const athlete_profile.SourcedExercise) ExecuteError![]const primitives.Id {
    const result = allocator.alloc(primitives.Id, values.len) catch return error.OutOfMemory;
    for (values, result) |value, *target| target.* = primitives.Id.parse(value.exercise_id) catch return error.InvalidRequest;
    return result;
}

fn translateResolvedRestrictions(allocator: std.mem.Allocator, values: []const athlete_profile.SourcedRestriction, kind: athlete_profile.RestrictionTargetKind) ExecuteError![]const primitives.Id {
    const result = allocator.alloc(primitives.Id, values.len) catch return error.OutOfMemory;
    var count: usize = 0;
    for (values) |value| if (value.value.target_kind == kind) {
        result[count] = primitives.Id.parse(value.value.target_id) catch return error.InvalidRequest;
        count += 1;
    };
    return result[0..count];
}

fn translateAthleteProfile(allocator: std.mem.Allocator, value: canonical.AthleteProfile) ExecuteError!athlete_profile.AthleteProfile {
    const preferences = allocator.alloc(athlete_profile.Preference, value.exercisePreferences.len) catch return error.OutOfMemory;
    for (value.exercisePreferences, preferences) |source, *target| target.* = .{
        .target_kind = @enumFromInt(@intFromEnum(source.targetKind)),
        .target_id = source.targetId,
        .level = @enumFromInt(@intFromEnum(source.level)),
    };
    const priorities = allocator.alloc(athlete_profile.MusclePriority, value.musclePriorities.len) catch return error.OutOfMemory;
    for (value.musclePriorities, priorities) |source, *target| target.* = .{
        .muscle_id = source.muscleId,
        .priority = @enumFromInt(@intFromEnum(source.priority)),
        .weight = source.weight,
    };
    const restrictions = try translateRestrictions(allocator, value.restrictions);
    const locations = allocator.alloc(athlete_profile.TrainingLocation, value.locations.len) catch return error.OutOfMemory;
    for (value.locations, locations) |source, *target| {
        const equipment = allocator.alloc(athlete_profile.EquipmentItem, source.equipment.len) catch return error.OutOfMemory;
        for (source.equipment, equipment) |item, *translated| translated.* = .{
            .equipment_id = item.equipmentId,
            .minimum_load_increment = if (item.minimumLoadIncrement) |measurement| .{ .amount = measurement.amount, .unit = measurement.unit } else null,
        };
        target.* = .{ .id = source.id, .name = source.name, .equipment = equipment, .metadata = source.metadata };
    }
    const capabilities = allocator.alloc(athlete_profile.CapabilityObservation, value.capabilityObservations.len) catch return error.OutOfMemory;
    for (value.capabilityObservations, capabilities) |source, *target| target.* = .{
        .id = source.id,
        .kind = @enumFromInt(@intFromEnum(source.kind)),
        .exercise_id = source.exerciseId,
        .value = if (source.value) |measurement| .{ .amount = measurement.amount, .unit = measurement.unit } else null,
        .observed_at = source.observedAt,
        .provenance = @enumFromInt(@intFromEnum(source.provenance)),
        .custom_kind_id = source.customKindId,
    };
    const familiarity = allocator.alloc(athlete_profile.ExerciseFamiliarity, value.experience.exercises.len) catch return error.OutOfMemory;
    for (value.experience.exercises, familiarity) |source, *target| target.* = .{ .exercise_id = source.exerciseId, .familiarity = @enumFromInt(@intFromEnum(source.familiarity)) };
    const days = allocator.alloc(athlete_profile.Weekday, value.schedule.preferredDays.len) catch return error.OutOfMemory;
    for (value.schedule.preferredDays, days) |source, *target| target.* = @enumFromInt(@intFromEnum(source));
    return .{
        .schema_version = value.schemaVersion,
        .id = value.id,
        .revision = value.revision,
        .display_name = value.displayName,
        .goals = try translateGoalSet(allocator, value.goals),
        .experience = .{
            .resistance_training = if (value.experience.resistanceTraining) |category| @enumFromInt(@intFromEnum(category)) else null,
            .consistent_months = value.experience.consistentMonths,
            .technical_lift_familiarity = if (value.experience.technicalLiftFamiliarity) |item| @enumFromInt(@intFromEnum(item)) else null,
            .exercise = familiarity,
        },
        .schedule = .{
            .preferred_sessions_per_week = value.schedule.preferredSessionsPerWeek,
            .minimum_sessions_per_week = value.schedule.minimumSessionsPerWeek,
            .maximum_sessions_per_week = value.schedule.maximumSessionsPerWeek,
            .preferred_days = days,
            .cadence = @enumFromInt(@intFromEnum(value.schedule.cadence)),
            .prefer_rest_between_sessions = value.schedule.preferRestBetweenSessions,
        },
        .duration = .{
            .preferred_minutes = value.duration.preferredMinutes,
            .acceptable_minimum_minutes = value.duration.acceptableMinimumMinutes,
            .acceptable_maximum_minutes = value.duration.acceptableMaximumMinutes,
            .hard_maximum_minutes = value.duration.hardMaximumMinutes,
        },
        .units = .{
            .load = if (value.units.load) |item| @enumFromInt(@intFromEnum(item)) else null,
            .bodyweight = if (value.units.bodyweight) |item| @enumFromInt(@intFromEnum(item)) else null,
            .distance = if (value.units.distance) |item| @enumFromInt(@intFromEnum(item)) else null,
        },
        .exercise_preferences = preferences,
        .muscle_priorities = priorities,
        .restrictions = restrictions,
        .locations = locations,
        .capability_observations = capabilities,
        .metadata = value.metadata,
    };
}

fn translateRestrictions(allocator: std.mem.Allocator, values: []const canonical.Restriction) ExecuteError![]const athlete_profile.Restriction {
    const translated = allocator.alloc(athlete_profile.Restriction, values.len) catch return error.OutOfMemory;
    for (values, translated) |source, *target| target.* = .{ .id = source.id, .target_kind = @enumFromInt(@intFromEnum(source.targetKind)), .target_id = source.targetId };
    return translated;
}

fn translatePreferences(allocator: std.mem.Allocator, values: []const canonical.Preference) ExecuteError![]const athlete_profile.Preference {
    const translated = allocator.alloc(athlete_profile.Preference, values.len) catch return error.OutOfMemory;
    for (values, translated) |source, *target| target.* = .{ .target_kind = @enumFromInt(@intFromEnum(source.targetKind)), .target_id = source.targetId, .level = @enumFromInt(@intFromEnum(source.level)) };
    return translated;
}

fn translateProgramContext(allocator: std.mem.Allocator, value: canonical.ProgramTrainingContext) ExecuteError!athlete_profile.ProgramContext {
    const priorities = allocator.alloc(athlete_profile.MusclePriority, value.musclePriorities.len) catch return error.OutOfMemory;
    for (value.musclePriorities, priorities) |source, *target| target.* = .{ .muscle_id = source.muscleId, .priority = @enumFromInt(@intFromEnum(source.priority)), .weight = source.weight };
    return .{
        .goals = try translateGoalSet(allocator, value.goals),
        .exercise_preferences = try translatePreferences(allocator, value.exercisePreferences),
        .muscle_priorities = priorities,
        .restrictions = try translateRestrictions(allocator, value.restrictions),
        .required_exercise_ids = value.requiredExerciseIds,
        .excluded_exercise_ids = value.excludedExerciseIds,
    };
}

fn translateTrainingContext(allocator: std.mem.Allocator, value: anytype) ExecuteError!athlete_profile.Context {
    const readiness = allocator.alloc(athlete_profile.ReadinessObservation, value.readiness.len) catch return error.OutOfMemory;
    for (value.readiness, readiness) |source, *target| target.* = .{
        .id = source.id,
        .dimension = @enumFromInt(@intFromEnum(source.dimension)),
        .subject_id = source.subjectId,
        .value = source.value,
        .scale_maximum = source.scaleMaximum,
        .observed_at = source.observedAt,
        .provenance = @enumFromInt(@intFromEnum(source.provenance)),
    };
    return .{
        .location_id = value.locationId,
        .equipment = .{ .override = value.equipment.override, .additions = value.equipment.additions, .removals = value.equipment.removals },
        .available_minutes = if (value.availableMinutes) |minutes| std.math.cast(u16, minutes) orelse return error.InvalidRequest else null,
        .hard_maximum_minutes = if (value.hardMaximumMinutes) |minutes| std.math.cast(u16, minutes) orelse return error.InvalidRequest else null,
        .goals = try translateGoalSet(allocator, value.goals),
        .preferences = try translatePreferences(allocator, value.preferences),
        .restrictions = try translateRestrictions(allocator, value.restrictions),
        .required_exercise_ids = value.requiredExerciseIds,
        .excluded_exercise_ids = value.excludedExerciseIds,
        .clear_readiness = if (@TypeOf(value) == canonical.ContextLayer) value.clearReadiness else false,
        .readiness = readiness,
    };
}

fn resolvedToCanonical(allocator: std.mem.Allocator, value: athlete_profile.Resolved, route: enum { query, recommendation }) ExecuteError!canonical.ResolvedTrainingContext {
    const equipment = try allocator.dupe([]const u8, value.available_equipment_ids);
    const preferences = allocator.alloc(canonical.ResolvedPreference, value.preferences.len) catch return error.OutOfMemory;
    for (value.preferences, preferences) |source, *target| target.* = .{ .value = .{ .targetKind = @enumFromInt(@intFromEnum(source.value.target_kind)), .targetId = source.value.target_id, .level = @enumFromInt(@intFromEnum(source.value.level)) }, .source = @enumFromInt(@intFromEnum(source.source)) };
    const restrictions = allocator.alloc(canonical.ResolvedRestriction, value.restrictions.len) catch return error.OutOfMemory;
    for (value.restrictions, restrictions) |source, *target| target.* = .{ .value = .{ .id = source.value.id, .targetKind = @enumFromInt(@intFromEnum(source.value.target_kind)), .targetId = source.value.target_id }, .source = @enumFromInt(@intFromEnum(source.source)) };
    const priorities = allocator.alloc(canonical.ResolvedMusclePriority, value.muscle_priorities.len) catch return error.OutOfMemory;
    for (value.muscle_priorities, priorities) |source, *target| target.* = .{ .value = .{ .muscleId = source.value.muscle_id, .priority = @enumFromInt(@intFromEnum(source.value.priority)), .weight = source.value.weight }, .source = @enumFromInt(@intFromEnum(source.source)) };
    const required = allocator.alloc(canonical.ResolvedExerciseConstraint, value.required_exercises.len) catch return error.OutOfMemory;
    for (value.required_exercises, required) |source, *target| target.* = .{ .exerciseId = source.exercise_id, .source = @enumFromInt(@intFromEnum(source.source)) };
    const excluded = allocator.alloc(canonical.ResolvedExerciseConstraint, value.excluded_exercises.len) catch return error.OutOfMemory;
    for (value.excluded_exercises, excluded) |source, *target| target.* = .{ .exerciseId = source.exercise_id, .source = @enumFromInt(@intFromEnum(source.source)) };
    const requirements = try allocator.alloc(canonical.GoalRequirement, value.goals.requirements.len);
    for (value.goals.requirements, requirements) |item, *target| target.* = .{
        .slotId = item.slot_id,
        .kind = @enumFromInt(@intFromEnum(item.kind)),
        .minimumSets = item.minimum_sets,
        .maximumSets = item.maximum_sets,
        .exerciseId = item.exercise_id,
        .weight = item.weight,
    };
    const sources = try allocator.alloc(canonical.ResolvedSource, value.goal_sources.requirements.len);
    for (value.goal_sources.requirements, sources) |source, *target| target.* = @enumFromInt(@intFromEnum(source));
    const secondary = allocator.alloc(canonical.Goal, value.goals.secondary.len) catch return error.OutOfMemory;
    for (value.goals.secondary, secondary) |goal, *target| target.* = goalToCanonical(goal);
    const familiarity = allocator.alloc(@typeInfo(@TypeOf((canonical.Experience{}).exercises)).pointer.child, value.experience.exercise.len) catch return error.OutOfMemory;
    for (value.experience.exercise, familiarity) |source, *target| target.* = .{ .exerciseId = source.exercise_id, .familiarity = @enumFromInt(@intFromEnum(source.familiarity)) };
    const days = allocator.alloc(@typeInfo(@TypeOf((canonical.SchedulePreference{}).preferredDays)).pointer.child, value.schedule.preferred_days.len) catch return error.OutOfMemory;
    for (value.schedule.preferred_days, days) |source, *target| target.* = @enumFromInt(@intFromEnum(source));
    const readiness = allocator.alloc(canonical.ReadinessObservation, value.readiness.len) catch return error.OutOfMemory;
    for (value.readiness, readiness) |source, *target| target.* = .{ .id = source.id, .dimension = @enumFromInt(@intFromEnum(source.dimension)), .subjectId = source.subject_id, .value = source.value, .scaleMaximum = source.scale_maximum, .observedAt = source.observed_at, .provenance = @enumFromInt(@intFromEnum(source.provenance)) };
    const capabilities = allocator.alloc(canonical.CapabilityObservation, value.capability_observations.len) catch return error.OutOfMemory;
    for (value.capability_observations, capabilities) |source, *target| target.* = .{ .id = source.id, .kind = @enumFromInt(@intFromEnum(source.kind)), .exerciseId = source.exercise_id, .value = if (source.value) |measurement| .{ .amount = measurement.amount, .unit = measurement.unit } else null, .observedAt = source.observed_at, .provenance = @enumFromInt(@intFromEnum(source.provenance)), .customKindId = source.custom_kind_id };
    return .{
        .athleteProfileId = value.athlete_profile_id,
        .athleteProfileRevision = value.athlete_profile_revision,
        .athleteProfileFingerprint = value.athlete_profile_fingerprint,
        .goals = .{
            .primary = if (value.goals.primary) |goal| goalToCanonical(goal) else null,
            .secondary = secondary,
            .bodyCompositionObjective = value.goals.body_composition_objective,
            .equipmentMode = if (value.goals.equipment_mode) |mode| @enumFromInt(@intFromEnum(mode)) else null,
            .targetMinutes = value.goals.target_minutes,
            .requirements = if (requirements.len > 0) requirements else null,
        },
        // Preserve v1 serialized recommendations and their fingerprints for legacy goal sets.
        .readinessSource = if (route == .query) @enumFromInt(@intFromEnum(value.readiness_source)) else null,
        .goalSources = if (route == .query or requirements.len > 0 or value.goals.equipment_mode != null or value.goals.target_minutes != null) .{
            .primary = @enumFromInt(@intFromEnum(value.goal_sources.primary)),
            .secondary = @enumFromInt(@intFromEnum(value.goal_sources.secondary)),
            .bodyCompositionObjective = @enumFromInt(@intFromEnum(value.goal_sources.body_composition_objective)),
            .equipmentMode = @enumFromInt(@intFromEnum(value.goal_sources.equipment_mode)),
            .targetMinutes = @enumFromInt(@intFromEnum(value.goal_sources.target_minutes)),
            .requirements = sources,
        } else null,
        .experience = .{ .resistanceTraining = if (value.experience.resistance_training) |item| @enumFromInt(@intFromEnum(item)) else null, .consistentMonths = value.experience.consistent_months, .technicalLiftFamiliarity = if (value.experience.technical_lift_familiarity) |item| @enumFromInt(@intFromEnum(item)) else null, .exercises = familiarity },
        .schedule = .{ .preferredSessionsPerWeek = value.schedule.preferred_sessions_per_week, .minimumSessionsPerWeek = value.schedule.minimum_sessions_per_week, .maximumSessionsPerWeek = value.schedule.maximum_sessions_per_week, .preferredDays = days, .cadence = @enumFromInt(@intFromEnum(value.schedule.cadence)), .preferRestBetweenSessions = value.schedule.prefer_rest_between_sessions },
        .preferredDuration = .{ .preferredMinutes = value.preferred_duration.preferred_minutes, .acceptableMinimumMinutes = value.preferred_duration.acceptable_minimum_minutes, .acceptableMaximumMinutes = value.preferred_duration.acceptable_maximum_minutes, .hardMaximumMinutes = value.preferred_duration.hard_maximum_minutes },
        .availableMinutes = value.available_minutes,
        .hardMaximumMinutes = value.hard_maximum_minutes,
        .units = .{ .load = if (value.units.load) |item| @enumFromInt(@intFromEnum(item)) else null, .bodyweight = if (value.units.bodyweight) |item| @enumFromInt(@intFromEnum(item)) else null, .distance = if (value.units.distance) |item| @enumFromInt(@intFromEnum(item)) else null },
        .locationId = value.location_id,
        .availableEquipmentIds = equipment,
        .preferences = preferences,
        .restrictions = restrictions,
        .musclePriorities = priorities,
        .requiredExercises = required,
        .excludedExercises = excluded,
        .readiness = readiness,
        .capabilityObservations = capabilities,
    };
}

fn goalToCanonical(value: athlete_profile.Goal) canonical.Goal {
    return .{ .id = value.family.id(), .weight = value.weight };
}

fn resolvedVersion(requirement: ?[]const u8) ExecuteError!methodology.Version {
    if (requirement) |value| {
        if (!std.mem.eql(u8, value, "^0.1.0") and
            !std.mem.eql(u8, value, "0.1.0"))
        {
            return error.UnsupportedVersion;
        }
    }
    return .{ .major = 0, .minor = 1, .patch = 0 };
}

fn translateCatalog(
    allocator: std.mem.Allocator,
    source: []const canonical.Exercise,
) ExecuteError!training.ExerciseCatalog {
    const exercises = allocator.alloc(training.Exercise, source.len) catch
        return error.OutOfMemory;
    for (source, exercises) |input, *output| {
        output.* = .{
            .id = primitives.Id.parse(input.id) catch return error.InvalidRequest,
            .name = input.name,
            .equipment_ids = try translateIds(allocator, input.equipmentIds),
            .movement_tags = try translateIds(allocator, input.movementTags),
            .unilateral = input.unilateral,
            .aliases = input.aliases,
            .muscle_contributions = try translateMuscles(allocator, input.muscleContributions),
            .knowledge = input.knowledge,
        };
    }
    return .{ .exercises = exercises };
}

fn translateVolumePolicy(
    allocator: std.mem.Allocator,
    source: canonical.VolumePolicy,
) ExecuteError!volume.CreditPolicy {
    return .{
        .id = primitives.Id.parse(source.id) catch return error.InvalidRequest,
        .version = source.version,
        .mode = @enumFromInt(@intFromEnum(source.mode)),
        .primary_credit = source.primaryCredit,
        .secondary_credit = source.secondaryCredit,
        .stabilizer_credit = source.stabilizerCredit,
        .custom_credit = source.customCredit,
        .count_partial = source.countPartial,
        .count_failed = source.countFailed,
        .qualifying_set_kinds = try translateIds(allocator, source.qualifyingSetKinds),
        .maximum_credit_per_muscle_per_set = source.maximumCreditPerMusclePerSet,
    };
}

fn translateVolumeTargets(
    allocator: std.mem.Allocator,
    source: []const canonical.VolumeTarget,
) ExecuteError![]const volume.Target {
    const targets = allocator.alloc(volume.Target, source.len) catch return error.OutOfMemory;
    for (source, targets) |input, *output| output.* = .{
        .muscle_id = primitives.Id.parse(input.muscleId) catch return error.InvalidRequest,
        .minimum = input.minimum,
        .preferred_minimum = input.preferredMinimum,
        .preferred_maximum = input.preferredMaximum,
        .hard_cap = input.hardCap,
        .desired_exposures = input.desiredExposures,
        .priority_weight = input.priorityWeight,
        .source = .{
            .kind = @enumFromInt(@intFromEnum(input.source.kind)),
            .id = primitives.Id.parse(input.source.id) catch return error.InvalidRequest,
            .version = input.source.version,
        },
    };
    return targets;
}

fn translatePrescribedWorkouts(
    allocator: std.mem.Allocator,
    source: []const canonical.VolumePrescribedWorkout,
) ExecuteError![]const volume.PrescribedWorkout {
    const workouts = allocator.alloc(volume.PrescribedWorkout, source.len) catch
        return error.OutOfMemory;
    for (source, workouts) |input, *output| {
        const exercises = allocator.alloc(volume.PrescribedExercise, input.exercises.len) catch
            return error.OutOfMemory;
        for (input.exercises, exercises) |input_exercise, *output_exercise| {
            const sets = allocator.alloc(volume.PrescribedSet, input_exercise.sets.len) catch
                return error.OutOfMemory;
            for (input_exercise.sets, sets) |input_set, *output_set| output_set.* = .{
                .id = if (input_set.id) |id|
                    primitives.Id.parse(id) catch return error.InvalidRequest
                else
                    null,
                .kind = primitives.Id.parse(input_set.kind) catch return error.InvalidRequest,
            };
            output_exercise.* = .{
                .exercise_id = primitives.Id.parse(input_exercise.exerciseId) catch
                    return error.InvalidRequest,
                .sets = sets,
            };
        }
        output.* = .{
            .id = primitives.Id.parse(input.id) catch return error.InvalidRequest,
            .scheduled_at = primitives.Timestamp.parse(input.scheduledAt) catch
                return error.InvalidRequest,
            .exercises = exercises,
        };
    }
    return workouts;
}

fn translateVolumeScope(source: canonical.VolumeScope) ExecuteError!volume.Scope {
    return switch (source) {
        .allHistory => .all_history,
        .interval => |interval| .{ .interval = .{
            .from = primitives.Timestamp.parse(interval.from) catch return error.InvalidRequest,
            .through = primitives.Timestamp.parse(interval.through) catch return error.InvalidRequest,
        } },
        .programWindow => |window| .{ .program_window = .{
            .instance_id = primitives.Id.parse(window.instanceId) catch return error.InvalidRequest,
            .block_id = primitives.Id.parse(window.blockId) catch return error.InvalidRequest,
            .microcycle_index = window.microcycleIndex,
        } },
    };
}

fn canonicalVolumeScope(source: volume.Scope) canonical.VolumeScope {
    return switch (source) {
        .all_history => .{ .allHistory = .{} },
        .interval => |interval| .{ .interval = .{
            .from = interval.from.bytes,
            .through = interval.through.bytes,
        } },
        .program_window => |window| .{ .programWindow = .{
            .instanceId = window.instance_id.bytes,
            .blockId = window.block_id.bytes,
            .microcycleIndex = window.microcycle_index,
        } },
    };
}

fn canonicalVolumeTarget(source: volume.Target) canonical.VolumeTarget {
    return .{
        .muscleId = source.muscle_id.bytes,
        .minimum = source.minimum,
        .preferredMinimum = source.preferred_minimum,
        .preferredMaximum = source.preferred_maximum,
        .hardCap = source.hard_cap,
        .desiredExposures = source.desired_exposures,
        .priorityWeight = source.priority_weight,
        .source = .{
            .kind = @enumFromInt(@intFromEnum(source.source.kind)),
            .id = source.source.id.bytes,
            .version = source.source.version,
        },
    };
}

fn canonicalVolumeState(
    allocator: std.mem.Allocator,
    source: volume.State,
) ExecuteError!canonical.VolumeState {
    const muscles = allocator.alloc(canonical.VolumeObservation, source.muscles.len) catch
        return error.OutOfMemory;
    for (source.muscles, muscles) |input, *output| output.* = .{
        .muscleId = input.muscle_id.bytes,
        .prescribedRawSets = input.prescribed_raw_sets,
        .completedRawSets = input.completed_raw_sets,
        .directRawSets = input.direct_raw_sets,
        .indirectRawSets = input.indirect_raw_sets,
        .prescribedCredit = input.prescribed_credit,
        .completedCredit = input.completed_credit,
        .prescribedExposureCount = input.prescribed_exposure_count,
        .exposureCount = input.exposure_count,
        .remainingExposures = input.remaining_exposures,
        .lastExposure = if (input.last_exposure) |timestamp| timestamp.bytes else null,
        .target = if (input.target) |target| canonicalVolumeTarget(target) else null,
        .remaining = .{
            .required = input.remaining.required,
            .preferred = input.remaining.preferred,
            .maximumAdditional = input.remaining.maximum_additional,
        },
        .excessAbovePreferred = input.excess_above_preferred,
        .status = @enumFromInt(@intFromEnum(input.status)),
    };
    const contributions = allocator.alloc(
        canonical.VolumeContribution,
        source.contributions.len,
    ) catch return error.OutOfMemory;
    for (source.contributions, contributions) |input, *output| output.* = .{
        .phase = @enumFromInt(@intFromEnum(input.phase)),
        .muscleId = input.muscle_id.bytes,
        .workoutId = input.workout_id.bytes,
        .exerciseId = input.exercise_id.bytes,
        .setId = if (input.set_id) |id| id.bytes else null,
        .role = @enumFromInt(@intFromEnum(input.role)),
        .credit = input.credit,
    };
    return .{
        .policyId = source.policy_id.bytes,
        .policyVersion = source.policy_version,
        .scope = canonicalVolumeScope(source.scope),
        .muscles = muscles,
        .contributions = contributions,
    };
}

fn translateVolumeState(
    allocator: std.mem.Allocator,
    source: canonical.VolumeState,
) ExecuteError!volume.State {
    const muscles = allocator.alloc(volume.Observation, source.muscles.len) catch
        return error.OutOfMemory;
    for (source.muscles, muscles) |input, *output| {
        const target: ?volume.Target = if (input.target) |value| .{
            .muscle_id = primitives.Id.parse(value.muscleId) catch return error.InvalidRequest,
            .minimum = value.minimum,
            .preferred_minimum = value.preferredMinimum,
            .preferred_maximum = value.preferredMaximum,
            .hard_cap = value.hardCap,
            .desired_exposures = value.desiredExposures,
            .priority_weight = value.priorityWeight,
            .source = .{
                .kind = @enumFromInt(@intFromEnum(value.source.kind)),
                .id = primitives.Id.parse(value.source.id) catch return error.InvalidRequest,
                .version = value.source.version,
            },
        } else null;
        output.* = .{
            .muscle_id = primitives.Id.parse(input.muscleId) catch return error.InvalidRequest,
            .prescribed_raw_sets = input.prescribedRawSets,
            .completed_raw_sets = input.completedRawSets,
            .direct_raw_sets = input.directRawSets,
            .indirect_raw_sets = input.indirectRawSets,
            .prescribed_credit = input.prescribedCredit,
            .completed_credit = input.completedCredit,
            .prescribed_exposure_count = input.prescribedExposureCount,
            .exposure_count = input.exposureCount,
            .remaining_exposures = input.remainingExposures,
            .last_exposure = if (input.lastExposure) |timestamp|
                primitives.Timestamp.parse(timestamp) catch return error.InvalidRequest
            else
                null,
            .target = target,
            .remaining = .{
                .required = input.remaining.required,
                .preferred = input.remaining.preferred,
                .maximum_additional = input.remaining.maximumAdditional,
            },
            .excess_above_preferred = input.excessAbovePreferred,
            .status = @enumFromInt(@intFromEnum(input.status)),
        };
    }
    return .{
        .policy_id = primitives.Id.parse(source.policyId) catch return error.InvalidRequest,
        .policy_version = source.policyVersion,
        .scope = try translateVolumeScope(source.scope),
        .muscles = muscles,
        .contributions = &.{},
    };
}

fn translateMuscles(
    allocator: std.mem.Allocator,
    source: []const canonical.MuscleContribution,
) ExecuteError![]const training.MuscleContribution {
    const values = allocator.alloc(training.MuscleContribution, source.len) catch return error.OutOfMemory;
    for (source, values) |input, *output| output.* = .{
        .muscle_id = primitives.Id.parse(input.muscleId) catch return error.InvalidRequest,
        .role = switch (input.role) {
            .primary => .primary,
            .secondary => .secondary,
            .stabilizer => .stabilizer,
            .custom => .custom,
        },
        .weight = if (input.weight) |weight| primitives.Decimal.parse(weight) catch return error.InvalidRequest else null,
    };
    return values;
}

fn translateIds(
    allocator: std.mem.Allocator,
    source: []const []const u8,
) ExecuteError![]const primitives.Id {
    const ids = allocator.alloc(primitives.Id, source.len) catch
        return error.OutOfMemory;
    for (source, ids) |input, *output| {
        output.* = primitives.Id.parse(input) catch return error.InvalidRequest;
    }
    return ids;
}

fn translateHistory(
    allocator: std.mem.Allocator,
    source: canonical.HistorySnapshot,
) ExecuteError!training.HistorySnapshot {
    const workouts = allocator.alloc(training.CompletedWorkout, source.workouts.len) catch
        return error.OutOfMemory;
    for (source.workouts, workouts) |input, *output| {
        output.* = .{
            .id = primitives.Id.parse(input.id) catch return error.InvalidRequest,
            .started_at = primitives.Timestamp.parse(input.startedAt) catch
                return error.InvalidRequest,
            .completed_at = primitives.Timestamp.parse(input.completedAt) catch
                return error.InvalidRequest,
            .exercises = try translateCompletedExercises(allocator, input.exercises),
        };
    }
    return .{ .workouts = workouts };
}

fn translateCompletedExercises(
    allocator: std.mem.Allocator,
    source: []const canonical.CompletedExercise,
) ExecuteError![]const training.CompletedExercise {
    const exercises = allocator.alloc(training.CompletedExercise, source.len) catch
        return error.OutOfMemory;
    for (source, exercises) |input, *output| {
        output.* = .{
            .exercise_id = primitives.Id.parse(input.exerciseId) catch
                return error.InvalidRequest,
            .sets = try translateSets(allocator, input.sets),
            .tags = try translateIds(allocator, input.tags),
            .notes = input.notes,
        };
    }
    return exercises;
}

fn translateSets(
    allocator: std.mem.Allocator,
    source: []const canonical.CompletedSet,
) ExecuteError![]const training.CompletedSet {
    const sets = allocator.alloc(training.CompletedSet, source.len) catch
        return error.OutOfMemory;
    for (source, sets) |input, *output| {
        output.* = .{
            .id = if (input.id) |id|
                primitives.Id.parse(id) catch return error.InvalidRequest
            else
                null,
            .kind = primitives.Id.parse(input.kind) catch
                return error.InvalidRequest,
            .actual_metrics = try translateMetrics(allocator, input.actualMetrics),
            .target_metrics = try translateMetrics(allocator, input.targetMetrics),
            .completed_at = if (input.completedAt) |timestamp|
                primitives.Timestamp.parse(timestamp) catch return error.InvalidRequest
            else
                null,
            .status = @enumFromInt(@intFromEnum(input.status)),
        };
    }
    return sets;
}

fn translateMetrics(
    allocator: std.mem.Allocator,
    source: []const canonical.Metric,
) ExecuteError![]const training.Metric {
    const metrics = allocator.alloc(training.Metric, source.len) catch
        return error.OutOfMemory;
    for (source, metrics) |input, *output| {
        output.* = .{
            .code = primitives.Id.parse(input.code) catch
                return error.InvalidRequest,
            .value = .{
                .value = primitives.Decimal.parse(input.value.amount) catch
                    return error.InvalidRequest,
                .unit = primitives.Unit.parse(input.value.unit) catch
                    return error.InvalidRequest,
            },
        };
    }
    return metrics;
}

fn translateState(
    allocator: std.mem.Allocator,
    source: ?canonical.MethodologyState,
    config: double_progression.Config,
) ExecuteError!?double_progression.State {
    const state = source orelse return null;
    if (state.schemaVersion != double_progression.state_schema_version) {
        return error.UnsupportedVersion;
    }
    const data = switch (state.data) {
        .object => |object| object,
        else => return error.InvalidRequest,
    };
    const exercise_value = data.get("exercises") orelse return error.InvalidRequest;
    if (exercise_value == .array) {
        const exercises = std.json.parseFromValueLeaky(
            []const double_progression.ExerciseState,
            allocator,
            exercise_value,
            .{},
        ) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else error.InvalidRequest;
        return .{
            .schemaVersion = state.schemaVersion,
            .data = .{ .exercises = exercises },
        };
    }
    const keyed = switch (exercise_value) {
        .object => |object| object,
        else => return error.InvalidRequest,
    };
    const exercises = allocator.alloc(
        double_progression.ExerciseState,
        keyed.count(),
    ) catch return error.OutOfMemory;
    var iterator = keyed.iterator();
    var index: usize = 0;
    while (iterator.next()) |entry| : (index += 1) {
        const value = switch (entry.value_ptr.*) {
            .object => |object| object,
            else => return error.InvalidRequest,
        };
        const load_value = value.get("load") orelse return error.InvalidRequest;
        const load = std.json.parseFromValueLeaky(
            canonical.Measurement,
            allocator,
            load_value,
            .{},
        ) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else error.InvalidRequest;
        exercises[index] = .{
            .exerciseId = entry.key_ptr.*,
            .load = load,
            .targetRepetitions = config.repRange.min,
        };
    }
    return .{
        .schemaVersion = state.schemaVersion,
        .data = .{ .exercises = exercises },
    };
}

test "C runtime reports required size and writes caller-owned output" {
    var runtime: ?*Runtime = null;
    try std.testing.expectEqual(Status.ok, caudex_runtime_create(&runtime));
    defer caudex_runtime_destroy(runtime);
    const input = @embedFile("../fixtures/operations/recommendation-v1.json");
    var required: usize = 0;
    try std.testing.expectEqual(
        Status.insufficient_output,
        caudex_runtime_execute(runtime, input.ptr, input.len, null, 0, &required),
    );
    try std.testing.expect(required != 0);
    const output = try std.testing.allocator.alloc(u8, required);
    defer std.testing.allocator.free(output);
    var exact_required: usize = 0;
    try std.testing.expectEqual(
        Status.ok,
        caudex_runtime_execute(runtime, input.ptr, input.len, output.ptr, output.len, &exact_required),
    );
    try std.testing.expectEqual(required, exact_required);
    const parsed = try canonical_json.decodeRecommendationResult(
        std.testing.allocator,
        output,
        .{},
    );
    defer parsed.deinit();
    try std.testing.expect(parsed.value.ok);
}

test "versioned dispatcher accepts recommendation envelope" {
    var runtime: Runtime = .{ .debug_allocator = .init };
    defer _ = runtime.debug_allocator.deinit();
    var output: OwnedBuffer = .{};
    defer if (output.data) |data| runtime.allocator().free(data[0..output.capacity]);
    try executeDispatch(
        &runtime,
        @embedFile("../fixtures/operations/recommendation-v1.json"),
        &output,
    );
    try std.testing.expect(output.len != 0);
}

test "versioned dispatcher ranks exercises through the public wire operation" {
    var runtime = Runtime{ .debug_allocator = .init };
    defer _ = runtime.debug_allocator.deinit();
    var output: OwnedBuffer = .{};
    executeDispatch(&runtime,
        \\{"schemaVersion":1,"operation":"rankExercises","payload":{"schemaVersion":1,"role":{"movementPatterns":["horizontal-push"]},"catalog":[{"id":"bench","movementTags":["horizontal-push"]},{"id":"row","movementTags":["horizontal-pull"]}]}}
    , &output) catch |err| return err;
    defer if (output.data) |data| runtime.allocator().free(data[0..output.capacity]);
    try std.testing.expect(std.mem.indexOf(u8, output.data.?[0..output.len], "bench") != null);
}

test "versioned dispatcher returns independent progression state for substitutes" {
    var runtime = Runtime{ .debug_allocator = .init };
    defer _ = runtime.debug_allocator.deinit();
    var output: OwnedBuffer = .{};
    executeDispatch(&runtime,
        \\{"schemaVersion":1,"operation":"findSubstitutes","payload":{"schemaVersion":1,"exerciseId":"bench","role":{"movementPatterns":["horizontal-push"]},"catalog":[{"id":"bench","movementTags":["horizontal-push"]},{"id":"press","movementTags":["horizontal-push"]}]}}
    , &output) catch |err| return err;
    defer if (output.data) |data| runtime.allocator().free(data[0..output.capacity]);
    try std.testing.expect(std.mem.indexOf(u8, output.data.?[0..output.len], "independent") != null);
}

test "versioned dispatcher applies canonical tracking command and batch" {
    var runtime: Runtime = .{ .debug_allocator = .init };
    defer _ = runtime.debug_allocator.deinit();

    var command_output: OwnedBuffer = .{};
    defer if (command_output.data) |data| runtime.allocator().free(data[0..command_output.capacity]);
    try executeDispatch(&runtime, @embedFile("../fixtures/operations/tracking-command-v1.json"), &command_output);
    const command_result = try tracking_protocol.decodeCommandResult(
        std.testing.allocator,
        command_output.data.?[0..command_output.len],
        .{},
    );
    defer command_result.deinit();
    try std.testing.expectEqual(@as(u64, 1), command_result.value.outcome.accepted.workout.revision);

    var batch_output: OwnedBuffer = .{};
    defer if (batch_output.data) |data| runtime.allocator().free(data[0..batch_output.capacity]);
    try executeDispatch(&runtime, @embedFile("../fixtures/operations/tracking-batch-v1.json"), &batch_output);
    const batch_result = try tracking_protocol.decodeAtomicBatchResult(
        std.testing.allocator,
        batch_output.data.?[0..batch_output.len],
        .{},
    );
    defer batch_result.deinit();
    try std.testing.expect(batch_result.value.applied);
    try std.testing.expectEqual(@as(u64, 2), batch_result.value.snapshot.workouts[0].revision);
    try std.testing.expectEqualStrings("squat", batch_result.value.snapshot.exerciseCatalog[0].exerciseId);
}

test "versioned dispatcher exports and validates portable documents" {
    var runtime: Runtime = .{ .debug_allocator = .init };
    defer _ = runtime.debug_allocator.deinit();

    var export_output: OwnedBuffer = .{};
    defer if (export_output.data) |data| runtime.allocator().free(data[0..export_output.capacity]);
    try executeDispatch(&runtime, @embedFile("../fixtures/operations/portable-export-v1.json"), &export_output);
    const exported = try canonical_json.decodeValue(
        portable.ExportResult,
        std.testing.allocator,
        export_output.data.?[0..export_output.len],
        .{ .max_input_bytes = portable.max_input_bytes },
    );
    defer exported.deinit();
    try std.testing.expectEqualStrings(
        "185.00",
        exported.value.outcome.accepted.completedWorkouts[0].workout.exercises[0].sets[0].actualMetrics[0].value.amount,
    );

    var import_output: OwnedBuffer = .{};
    defer if (import_output.data) |data| runtime.allocator().free(data[0..import_output.capacity]);
    try executeDispatch(&runtime, @embedFile("../fixtures/operations/portable-import-v1.json"), &import_output);
    const planned = try canonical_json.decodeValue(
        portable.ImportPlan,
        std.testing.allocator,
        import_output.data.?[0..import_output.len],
        .{},
    );
    defer planned.deinit();
    try std.testing.expect(planned.value.valid);
    try std.testing.expect(planned.value.dryRun);
    try std.testing.expectEqual(@as(usize, 1), planned.value.counts.completedWorkouts);
}

test "versioned dispatcher instantiates a canonical template" {
    var runtime: Runtime = .{ .debug_allocator = .init };
    defer _ = runtime.debug_allocator.deinit();
    var output: OwnedBuffer = .{};
    defer if (output.data) |data| runtime.allocator().free(data[0..output.capacity]);
    try executeDispatch(&runtime, @embedFile("../fixtures/operations/template-instantiation-v1.json"), &output);
    const parsed = try canonical_json.decodeValue(
        workflows.InstantiationDocumentResult,
        std.testing.allocator,
        output.data.?[0..output.len],
        .{},
    );
    defer parsed.deinit();
    try std.testing.expectEqual(tracking_protocol.WorkoutOrigin.template, parsed.value.outcome.accepted.origin);
    try std.testing.expectEqual(@as(u64, 7), parsed.value.outcome.accepted.provenance.?.template.templateRevision);
}

test "versioned dispatcher discovers and validates methodologies" {
    var runtime: Runtime = .{ .debug_allocator = .init };
    defer _ = runtime.debug_allocator.deinit();
    var list_output: OwnedBuffer = .{};
    defer if (list_output.data) |data| runtime.allocator().free(data[0..list_output.capacity]);
    try executeDispatch(&runtime, @embedFile("../fixtures/operations/discovery-list-v1.json"), &list_output);
    const listed = try canonical_json.decodeValue(
        discovery.RegistryDescriptor,
        std.testing.allocator,
        list_output.data.?[0..list_output.len],
        .{},
    );
    defer listed.deinit();
    try std.testing.expectEqual(@as(usize, 2), listed.value.methodologies.len);
    try std.testing.expectEqualStrings(double_progression.methodology_id, listed.value.methodologies[0].id);

    var validation_output: OwnedBuffer = .{};
    defer if (validation_output.data) |data| runtime.allocator().free(data[0..validation_output.capacity]);
    try executeDispatch(&runtime, @embedFile("../fixtures/operations/discovery-validate-invalid-v1.json"), &validation_output);
    const validation = try canonical_json.decodeValue(
        ValidationResult,
        std.testing.allocator,
        validation_output.data.?[0..validation_output.len],
        .{},
    );
    defer validation.deinit();
    try std.testing.expect(!validation.value.valid);
    try std.testing.expectEqualStrings("methodology.config_invalid", validation.value.issues[0].code);
}

test "versioned dispatcher plans programs without accepting proposals" {
    var runtime: Runtime = .{ .debug_allocator = .init };
    defer _ = runtime.debug_allocator.deinit();

    const definition =
        \\{"schemaVersion":1,"id":"program","version":"1","displayName":"Program","strategy":{"id":"caudex.fixed-session","configVersion":1,"config":{}},"configurationFingerprint":"fixture-v1","blocks":[{"id":"block","microcycleCount":1,"schedule":{"rotation":{"roleIds":["day"]}},"sessionRoles":[{"id":"day","items":[]}]}]}
    ;
    const validate_request = try std.fmt.allocPrint(std.testing.allocator,
        \\{{"schemaVersion":1,"operation":"validateProgramDefinition","payload":{{"schemaVersion":1,"definition":{s}}}}}
    , .{definition});
    defer std.testing.allocator.free(validate_request);
    var validation_output: OwnedBuffer = .{};
    defer if (validation_output.data) |data| runtime.allocator().free(
        data[0..validation_output.capacity],
    );
    try executeDispatch(&runtime, validate_request, &validation_output);
    const validation = try canonical_json.decodeValue(
        canonical.ProgramDefinitionValidationResult,
        std.testing.allocator,
        validation_output.data.?[0..validation_output.len],
        .{},
    );
    defer validation.deinit();
    try std.testing.expect(validation.value.valid);

    const instantiate_request = try std.fmt.allocPrint(std.testing.allocator,
        \\{{"schemaVersion":1,"operation":"instantiateProgram","payload":{{"schemaVersion":1,"definition":{s},"instanceId":"run","athleteId":"athlete","lifecycle":"active","configuration":{{}}}}}}
    , .{definition});
    defer std.testing.allocator.free(instantiate_request);
    var instantiate_output: OwnedBuffer = .{};
    defer if (instantiate_output.data) |data| runtime.allocator().free(
        data[0..instantiate_output.capacity],
    );
    try executeDispatch(&runtime, instantiate_request, &instantiate_output);
    const instantiated = try canonical_json.decodeValue(
        canonical.ProgramInstantiationResult,
        std.testing.allocator,
        instantiate_output.data.?[0..instantiate_output.len],
        .{},
    );
    defer instantiated.deinit();
    try std.testing.expectEqual(@as(u64, 0), instantiated.value.state.revision);

    const instance =
        \\{"schemaVersion":1,"id":"run","athleteId":"athlete","definition":{"id":"program","version":"1","configurationFingerprint":"fixture-v1"},"lifecycle":"active","configuration":{}}
    ;
    const state =
        \\{"schemaVersion":1,"instanceId":"run","definition":{"id":"program","version":"1","configurationFingerprint":"fixture-v1"},"revision":0,"blockIndex":0,"microcycleIndex":0,"sessionCursor":0,"completedOccurrenceCount":0,"completed":false}
    ;
    const resolve_request = try std.fmt.allocPrint(std.testing.allocator,
        \\{{"schemaVersion":1,"operation":"resolvePlannedSession","payload":{{"schemaVersion":1,"definition":{s},"instance":{s},"state":{s},"catalog":[]}}}}
    , .{ definition, instance, state });
    defer std.testing.allocator.free(resolve_request);
    var resolve_output: OwnedBuffer = .{};
    defer if (resolve_output.data) |data| runtime.allocator().free(
        data[0..resolve_output.capacity],
    );
    try executeDispatch(&runtime, resolve_request, &resolve_output);
    const intent = try canonical_json.decodeValue(
        canonical.PlannedSessionIntentDocument,
        std.testing.allocator,
        resolve_output.data.?[0..resolve_output.len],
        .{},
    );
    defer intent.deinit();
    try std.testing.expectEqualStrings("day", intent.value.roleId);

    const intent_json =
        \\{"schemaVersion":1,"instanceId":"run","definition":{"id":"program","version":"1","configurationFingerprint":"fixture-v1"},"blockId":"block","roleId":"day","occurrenceId":"run:block:0:0:day:unscheduled","planningStateRevision":0,"program":{"strategy":{"id":"caudex.fixed-session","configVersion":1,"config":{}},"exercises":[]}}
    ;
    const advance_request = try std.fmt.allocPrint(std.testing.allocator,
        \\{{"schemaVersion":1,"operation":"proposeProgramAdvancement","payload":{{"schemaVersion":1,"definition":{s},"instance":{s},"state":{s},"intent":{s},"status":"completed"}}}}
    , .{ definition, instance, state, intent_json });
    defer std.testing.allocator.free(advance_request);
    var advance_output: OwnedBuffer = .{};
    defer if (advance_output.data) |data| runtime.allocator().free(
        data[0..advance_output.capacity],
    );
    try executeDispatch(&runtime, advance_request, &advance_output);
    const proposal = try canonical_json.decodeValue(
        canonical.ProgramStateProposalDocument,
        std.testing.allocator,
        advance_output.data.?[0..advance_output.len],
        .{},
    );
    defer proposal.deinit();
    try std.testing.expectEqual(@as(u64, 0), proposal.value.expectedRevision);
    try std.testing.expectEqual(@as(u64, 1), proposal.value.nextState.revision);
}

test "C ABI rejects invalid arguments without exposing errors" {
    var required: usize = 99;
    try std.testing.expectEqual(
        Status.invalid_argument,
        caudex_runtime_execute(null, null, 0, null, 0, &required),
    );
    try std.testing.expectEqual(Status.invalid_argument, caudex_runtime_create(null));
    try std.testing.expectEqual(@as(u32, 2), caudex_abi_version());
}

test "C ABI leaves insufficient caller output untouched" {
    var runtime: ?*Runtime = null;
    try std.testing.expectEqual(Status.ok, caudex_runtime_create(&runtime));
    defer caudex_runtime_destroy(runtime);
    const input = @embedFile("../fixtures/operations/recommendation-v1.json");
    var required: usize = 0;
    try std.testing.expectEqual(Status.insufficient_output, caudex_runtime_execute(runtime, input.ptr, input.len, null, 0, &required));
    const short = try std.testing.allocator.alloc(u8, required - 1);
    defer std.testing.allocator.free(short);
    @memset(short, 0xaa);
    try std.testing.expectEqual(Status.insufficient_output, caudex_runtime_execute(runtime, input.ptr, input.len, short.ptr, short.len, &required));
    for (short) |byte| try std.testing.expectEqual(@as(u8, 0xaa), byte);
}

test "C ABI validates pointer length and UTF-8 combinations" {
    var runtime: ?*Runtime = null;
    try std.testing.expectEqual(Status.ok, caudex_runtime_create(&runtime));
    defer caudex_runtime_destroy(runtime);
    var required: usize = 0;
    try std.testing.expectEqual(Status.invalid_argument, caudex_runtime_execute(runtime, null, 1, null, 0, &required));
    try std.testing.expectEqual(Status.invalid_argument, caudex_runtime_execute(runtime, null, 0, null, 1, &required));
    try std.testing.expectEqual(Status.invalid_argument, caudex_runtime_execute(runtime, null, 0, null, 0, null));
    const invalid_utf8 = [_]u8{0xff};
    try std.testing.expectEqual(Status.invalid_request, caudex_runtime_execute(runtime, &invalid_utf8, invalid_utf8.len, null, 0, &required));
}

test "C ABI supports independent runtimes" {
    var first: ?*Runtime = null;
    var second: ?*Runtime = null;
    try std.testing.expectEqual(Status.ok, caudex_runtime_create(&first));
    defer caudex_runtime_destroy(first);
    try std.testing.expectEqual(Status.ok, caudex_runtime_create(&second));
    defer caudex_runtime_destroy(second);
    try std.testing.expect(first != second);
    const input = @embedFile("../fixtures/operations/recommendation-v1.json");
    var first_required: usize = 0;
    var second_required: usize = 0;
    try std.testing.expectEqual(Status.insufficient_output, caudex_runtime_execute(first, input.ptr, input.len, null, 0, &first_required));
    try std.testing.expectEqual(Status.insufficient_output, caudex_runtime_execute(second, input.ptr, input.len, null, 0, &second_required));
    try std.testing.expectEqual(first_required, second_required);
}

test "declarative program validation localizes invalid schedules and pins normalized input" {
    const t = std.testing;
    var runtime: Runtime = .{ .debug_allocator = .init };
    defer _ = runtime.debug_allocator.deinit();
    const request_prefix =
        \\{"schemaVersion":1,"operation":"validateProgramDefinition","payload":{"definition":{
        \\  "id":"program","version":"1","displayName":"Program","configurationFingerprint":"auto",
        \\  "strategy":{"id":"caudex.declarative","configVersion":1,"config":{}},
        \\  "authoring":{"catalogId":"exercise-catalog","catalogVersion":1,
        \\    "defaultPolicy":{"config":{"family":"rep_increment","mode":"bodyweight"}}},
        \\  "blocks":[{"id":"block","microcycleCount":1,
        \\    "sessionRoles":[{"id":"day","items":[{"fixed":{"id":"main","exerciseId":"pushup"}}]}],
        \\    "schedule":{"rotation":{"roleIds":[
    ;
    const suffix = "]}}}]}}}";
    for ([_][]const u8{ "\"missing\"", "\"day\"" }, 0..) |role, i| {
        const request = try std.mem.concat(t.allocator, u8, &.{ request_prefix, role, suffix });
        defer t.allocator.free(request);
        var out: OwnedBuffer = .{};
        defer if (out.data) |data| runtime.allocator().free(data[0..out.capacity]);
        try executeDispatch(&runtime, request, &out);
        const parsed = try canonical_json.decodeValue(
            canonical.ProgramDefinitionValidationResult,
            t.allocator,
            out.data.?[0..out.len],
            .{},
        );
        defer parsed.deinit();
        const result = parsed.value;
        if (i == 0) {
            try t.expect(!result.valid);
            try t.expectEqualStrings("/definition/blocks/0/schedule/rotation/roleIds/0", result.issues[0].path);
            try t.expect(result.normalizedDefinition == null);
        } else {
            try t.expect(result.valid);
            const document = result.normalizedDefinition orelse return error.TestExpectedNonNull;
            try t.expect(!std.mem.eql(u8, "auto", document.configurationFingerprint));
            try t.expectError(error.InvalidRequest, translateProgramDefinition(t.allocator, document));
        }
    }
}

test "adaptive operation schema covers the nested request union exactly" {
    const schema = try std.json.parseFromSlice(
        std.json.Value,
        std.testing.allocator,
        @embedFile("../schemas/adaptation/v1/adaptation.schema.json"),
        .{},
    );
    defer schema.deinit();
    const definitions = schema.value.object.get("$defs").?.object;
    const tags = definitions.get("AdaptiveRequestOperation").?.object.get("properties").?.object;
    const fields = std.meta.fields(@FieldType(caudex.adaptive_workflow.Request, "operation"));
    try std.testing.expectEqual(fields.len, tags.count());
    inline for (fields) |field| try std.testing.expect(tags.contains(field.name));
}
