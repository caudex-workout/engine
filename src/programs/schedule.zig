//! A host offers one local training date at a time. The original date stays
//! attached to the occurrence even if the host moves it more than once.
const std = @import("std");
const primitives = @import("../primitives.zig");
const canonical = @import("../canonical.zig");
const composer = @import("../session_composer.zig");
const definition = @import("definition.zig");
const lifecycle = @import("lifecycle.zig");
const intent = @import("intent.zig");

pub const max_history = definition.max_schedule_entries;
pub const HistoryEntry = struct {
    record: canonical.ProgramOccurrenceRecord,
    /// Date actually occupied, absent for an accepted skip.
    performed_on: ?[]const u8,
    workout_id: ?primitives.Id = null,
};

pub const Availability = enum { available, blackout, illness, absent, occupied };
pub const Request = struct {
    original_date: []const u8,
    offered_date: []const u8,
    availability: Availability = .available,
    /// Accepted records for this instance, oldest revision first.
    history: []const HistoryEntry = &.{},
};

pub const Error = lifecycle.ResolveError || error{
    InvalidDate,
    InvalidHistory,
    HistoryTooLong,
    AlreadyConsumed,
    DateUnavailable,
    StaleEvidence,
};

pub const Continuation = struct {
    planned: lifecycle.ResolvedSession,
    original_date: []const u8,
    offered_date: []const u8,
    day_offset: i32,
    availability: Availability,

    /// The composer retains required work and reports omitted optional slots
    /// or structured infeasibility. The caller owns and deinitializes the result.
    pub fn compose(
        self: Continuation,
        allocator: std.mem.Allocator,
        request: composer.ContinuationRequest,
    ) (Error || composer.Error)!composer.VolumeAwareResult {
        if (self.availability != .available) return error.DateUnavailable;
        const instant = primitives.Timestamp.parse(request.context.as_of.bytes) catch
            return error.InvalidDate;
        if (!std.mem.eql(u8, instant.bytes[0..10], self.offered_date)) return error.InvalidDate;
        if (request.evidence) |evidence| {
            const scope = evidence.current_volume.scope;
            if (scope == .program_window and
                scope.program_window.microcycle_index != self.planned.occurrence.microcycle_index)
                return error.StaleEvidence;
        }
        return composer.composeContinuation(allocator, self.planned.intent, request);
    }

    /// A shortened workout can be accepted as fulfilled or left partial.
    /// An extra workout only consumes this position when explicitly designated
    /// a substitute. Neither choice manufactures completed sets.
    pub fn propose(
        self: Continuation,
        program: definition.ProgramDefinition,
        state: lifecycle.ProgramState,
        choice: Choice,
    ) Error!lifecycle.ProgramStateProposal {
        if (choice != .skip and choice != .defer_session and choice != .extra and
            self.availability != .available) return error.DateUnavailable;
        const completion: lifecycle.Completion = switch (choice) {
            .fulfilled => .completed,
            .substitute => .substituted_completed,
            .partial => .partial,
            .skip => .skipped,
            .extra, .defer_session => .unrelated,
        };
        var proposal = try lifecycle.proposeAdvancement(program, state, self.planned, completion);
        proposal.explanation_code = switch (choice) {
            .defer_session => "program.schedule.deferred",
            .extra => "program.schedule.extra_preserves_position",
            .substitute => "program.schedule.extra_replaces_session",
            else => proposal.explanation_code,
        };
        return proposal;
    }
};

pub const Accepted = struct {
    state: lifecycle.ProgramState,
    entry: HistoryEntry,
};

/// Recompute the transition against the latest accepted snapshot. Persist both
/// outputs together using the expected revision. The record borrows the
/// continuation, definition and the decimal version written to version_storage.
pub fn accept(
    version_storage: *[10]u8,
    program: definition.ProgramDefinition,
    current: lifecycle.ProgramState,
    continuation: Continuation,
    choice: Choice,
    history: []const HistoryEntry,
) Error!?Accepted {
    const proposal = try continuation.propose(program, current, choice);
    const next = lifecycle.acceptAdvancement(current, proposal) orelse return null;
    const occurrence = continuation.planned.occurrence;
    const workout_id: ?primitives.Id = switch (choice) {
        .fulfilled, .substitute => |id| id,
        .skip => null,
        else => return null,
    };
    const occupied = try checkHistory(current, occurrence.id, history, try day(continuation.offered_date), workout_id);
    if (occupied and choice != .skip) return error.DateUnavailable;
    const version = std.fmt.bufPrint(version_storage, "{d}", .{current.definition.version}) catch unreachable;
    return .{
        .state = next,
        .entry = .{
            .workout_id = workout_id,
            .performed_on = if (choice == .skip) null else continuation.offered_date,
            .record = .{
                .instanceId = current.instance_id.bytes,
                .definition = .{
                    .id = current.definition.id.bytes,
                    .version = version,
                    .configurationFingerprint = current.definition.fingerprint,
                },
                .blockId = occurrence.block_id.bytes,
                .roleId = occurrence.role_id.bytes,
                .occurrenceId = occurrence.id.bytes,
                .status = if (choice == .skip) .skipped else .completed,
                .beforeRevision = current.revision,
                .afterRevision = next.revision,
            },
        },
    };
}

pub const Choice = union(enum) {
    fulfilled: primitives.Id,
    substitute: primitives.Id,
    partial,
    skip,
    defer_session,
    extra,
};

fn day(date: []const u8) Error!i32 {
    if (date.len != 10) return error.InvalidDate;
    var bytes = "0000-00-00T00:00:00Z".*;
    @memcpy(bytes[0..10], date);
    const midnight = primitives.Timestamp.parse(&bytes) catch return error.InvalidDate;
    return @intCast(@divExact(midnight.unixSeconds(), 86400));
}

/// Borrows both storage buffers, definition, instance and date strings.
pub fn resolve(
    occurrence_storage: []u8,
    slots: []intent.Slot,
    program: definition.ProgramDefinition,
    instance: lifecycle.ProgramInstance,
    state: lifecycle.ProgramState,
    request: Request,
) Error!Continuation {
    if (request.history.len > max_history) return error.HistoryTooLong;
    const original = try day(request.original_date);
    const offered = try day(request.offered_date);
    const planned = try lifecycle.resolvePlannedSession(occurrence_storage, slots, program, instance, state, .{
        .iso_date = request.original_date,
        .weekday = @enumFromInt(@mod(original + 3, 7)),
    });
    if (planned.occurrence.scheduled_date) |scheduled| {
        if (!std.mem.eql(u8, scheduled, request.original_date)) return error.InvalidDate;
    }
    const occupied = try checkHistory(state, planned.occurrence.id, request.history, offered, null);
    return .{
        .planned = planned,
        .original_date = request.original_date,
        .offered_date = request.offered_date,
        .day_offset = offered - original,
        .availability = if (occupied and request.availability == .available) .occupied else request.availability,
    };
}

fn checkHistory(
    state: lifecycle.ProgramState,
    occurrence_id: primitives.Id,
    history: []const HistoryEntry,
    offered: i32,
    workout_id: ?primitives.Id,
) Error!bool {
    if (history.len > max_history) return error.HistoryTooLong;
    if (workout_id) |id| _ = primitives.Id.parse(id.bytes) catch return error.InvalidHistory;
    var version_storage: [10]u8 = undefined;
    const version = std.fmt.bufPrint(&version_storage, "{d}", .{state.definition.version}) catch unreachable;
    var previous: u64 = 0;
    var occupied = false;
    for (history, 0..) |entry, index| {
        const r = entry.record;
        if (r.schemaVersion != 1 or !std.mem.eql(u8, r.instanceId, state.instance_id.bytes) or
            !std.mem.eql(u8, r.definition.id, state.definition.id.bytes) or
            !std.mem.eql(u8, r.definition.version, version) or
            !std.mem.eql(u8, r.definition.configurationFingerprint, state.definition.fingerprint) or
            r.beforeRevision < previous or r.afterRevision > state.revision or
            r.afterRevision <= r.beforeRevision or r.afterRevision - r.beforeRevision != 1)
            return error.InvalidHistory;
        previous = r.afterRevision;
        const id = primitives.Id.parse(r.occurrenceId) catch return error.InvalidHistory;
        _ = primitives.Id.parse(r.blockId) catch return error.InvalidHistory;
        _ = primitives.Id.parse(r.roleId) catch return error.InvalidHistory;
        if (entry.workout_id) |workout| {
            _ = primitives.Id.parse(workout.bytes) catch return error.InvalidHistory;
            if (workout_id != null and workout.eql(workout_id.?)) return error.AlreadyConsumed;
        }
        if (id.eql(occurrence_id)) return error.AlreadyConsumed;
        for (history[0..index]) |prior| {
            if (entry.workout_id) |workout| {
                if (prior.workout_id != null and workout.eql(prior.workout_id.?)) return error.InvalidHistory;
            }
            if (std.mem.eql(u8, prior.record.occurrenceId, r.occurrenceId)) return error.InvalidHistory;
        }
        switch (r.status) {
            .skipped => if (entry.performed_on != null or entry.workout_id != null) return error.InvalidHistory,
            .completed, .partial, .abandoned => {
                const performed = try day(entry.performed_on orelse return error.InvalidHistory);
                if (performed == offered) occupied = true;
            },
            else => return error.InvalidHistory,
        }
    }
    return occupied;
}
