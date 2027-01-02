//! Read-only restore and disposition-bound advancement for authored and recipe runs.
//! Results borrow the request and the caller's arena.
const std = @import("std");
const compiler = @import("compiler.zig");
const library = @import("library.zig");
const lifecycle = @import("lifecycle.zig");
const definition = @import("definition.zig");
const training = @import("../training.zig");
const session = @import("../adaptive_session.zig");
const recovery = @import("../recovery.zig");
const policy = @import("../progression/policy.zig");
const canonical = @import("../canonical.zig");

pub const Source = union(enum) {
    authored: compiler.Saved,
    recipe: library.Snapshot,
    selection: library.VisitSelection,
};

pub const Lane = struct {
    stateId: []const u8,
    state: policy.State,
    initialLoad: ?canonical.Measurement = null,
    loadIncrement: ?canonical.Measurement = null,
};

pub const Request = struct {
    schemaVersion: u32 = 1,
    source: Source,
    action: enum { validate, propose, accept },
    disposition: ?enum { completed, skipped } = null,
    lanes: []const Lane = &.{},
    proposal: ?lifecycle.ProgramStateProposal = null,
    localDate: ?canonical.ProgramLocalDate = null,
    as_of: ?training.Timestamp = null,
    observations: []const recovery.Observation = &.{},
};

pub const Response = struct {
    state: lifecycle.ProgramState,
    occurrence: ?lifecycle.Occurrence = null,
    proposal: ?lifecycle.ProgramStateProposal = null,
    future_observations_required: bool,
};

fn restore(arena: std.mem.Allocator, input: Request) !library.VisitRun {
    if (input.source == .authored) {
        if (input.as_of != null or input.observations.len != 0) return error.InvalidRequest;
        const source = input.source.authored;
        const compiled = try compiler.validateSaved(arena, source);
        return .{ .program = compiled.program, .instance = source.instance, .state = source.state };
    }
    if (input.localDate != null) return error.InvalidRequest;
    return library.visitRun(arena, switch (input.source) {
        .authored => unreachable,
        .recipe => |snapshot| .{ .recipe = snapshot },
        .selection => |selection| .{ .selection = selection },
    }, input.as_of, input.observations);
}

pub fn execute(arena: std.mem.Allocator, input: Request) !Response {
    if (input.schemaVersion != 1) return error.UnsupportedVersion;
    if ((input.action == .accept) != (input.proposal != null) or
        (input.action == .validate) != (input.disposition == null)) return error.InvalidRequest;
    if (input.action == .validate and
        (input.as_of != null or input.localDate != null or input.observations.len != 0))
        return error.InvalidRequest;
    if (input.lanes.len > definition.max_items_per_role or
        (input.lanes.len != 0 and input.disposition != .completed)) return error.InvalidRequest;
    const run = try restore(arena, input);
    var result = Response{ .state = run.state, .future_observations_required = run.rolling and !run.state.complete };
    if (input.action == .validate) return result;
    const planned = try lifecycle.resolvePlannedSession(
        try arena.alloc(u8, lifecycle.max_occurrence_id_bytes),
        try arena.alloc(@import("intent.zig").Slot, definition.max_items_per_role),
        run.program,
        run.instance,
        run.state,
        try compiler.localDate(input.localDate),
    );
    try validateLanes(input.lanes, planned.intent.slots);
    const disposition: lifecycle.Completion = switch (input.disposition.?) {
        .skipped => .skipped,
        .completed => .completed,
    };
    const expected = try lifecycle.proposeAdvancement(run.program, run.state, planned, disposition);
    result.proposal = expected;
    result.occurrence = planned.occurrence;
    result.occurrence.?.status = if (disposition == .skipped) .skipped else .completed;
    if (input.proposal) |proposal| {
        try session.validate(proposal);
        if (!matches(expected, proposal)) return error.StateMismatch;
        result.state = expected.outcome.advance;
    }
    return result;
}

fn validateLanes(lanes: []const Lane, slots: []const @import("intent.zig").Slot) !void {
    try session.validate(lanes);
    for (lanes, 0..) |lane, i| {
        const id = try training.Id.parse(lane.stateId);
        for (lanes[0..i]) |prior| {
            if (std.mem.eql(u8, prior.stateId, lane.stateId)) return error.StateMismatch;
        }
        const slot = for (slots) |candidate| {
            if (candidate.progression.state_id.eql(id)) break candidate;
        } else return error.StateMismatch;
        const exercise = try training.Id.parse(lane.state.data.exerciseId);
        switch (slot.selection) {
            .fixed => |fixed| if (!fixed.eql(exercise)) return error.StateMismatch,
            .adaptive => |selection| {
                // Without a catalog only explicit exercise membership is verifiable.
                if (selection.universe != .allowlist) return error.StateMismatch;
                for (selection.universe.allowlist.exercise_ids) |allowed| {
                    if (allowed.eql(exercise)) break;
                } else return error.StateMismatch;
                for (selection.requirements.excluded_exercise_ids) |excluded| {
                    if (excluded.eql(exercise)) return error.StateMismatch;
                }
            },
        }
        if (slot.progression.method != .policy) return error.StateMismatch;
        var config = slot.progression.method.policy.config;
        if (lane.initialLoad) |initial| config.initialLoad = initial;
        if (lane.loadIncrement) |increment| config.loadIncrement = increment;
        try policy.validateState(config, lane.state);
    }
}

fn matches(expected: lifecycle.ProgramStateProposal, supplied: lifecycle.ProgramStateProposal) bool {
    if (supplied.outcome != .advance or expected.expected_revision != supplied.expected_revision or
        !expected.occurrence_id.eql(supplied.occurrence_id) or
        !std.mem.eql(u8, expected.explanation_code, supplied.explanation_code) or
        !std.meta.eql(expected.from_phase, supplied.from_phase) or
        !std.meta.eql(expected.to_phase, supplied.to_phase)) return false;
    // Compare borrowed identifiers by content, then compare all value fields.
    const next = expected.outcome.advance;
    var candidate = supplied.outcome.advance;
    if (!next.instance_id.eql(candidate.instance_id) or
        !definition.referencesEqual(next.definition, candidate.definition)) return false;
    candidate.instance_id = next.instance_id;
    candidate.definition = next.definition;
    return std.meta.eql(next, candidate);
}
