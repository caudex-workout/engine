//! Stateless, scoped exercise preference review. All identifiers borrow request storage.
const std = @import("std");
const Id = @import("../primitives.zig").Id;

pub const max_events = 256;
pub const Direction = enum { prefer, avoid };
pub const Accepted = struct {
    exerciseId: []const u8,
    locationId: []const u8,
    roleId: []const u8,
    expiresAtDay: u32,
    direction: Direction,
};
pub const Ranking = struct {
    asOfDay: u32,
    locationId: []const u8,
    roleId: []const u8,
    accepted: []const Accepted,
};
pub const Reason = enum { voluntary, forced, time_limit, restriction, unavailable_equipment, unknown };
pub const Opportunity = struct {
    opportunityId: []const u8,
    workoutId: []const u8,
    recommendationId: []const u8,
    revision: u32,
    day: u32,
    locationId: []const u8,
    roleId: []const u8,
    recommendedId: ?[]const u8 = null,
    actualId: ?[]const u8 = null,
    skipped: bool = false,
    recommendedPosition: ?u16 = null,
    actualPosition: ?u16 = null,
    prescriptionEdited: bool = false,
    reason: Reason = .unknown,
};
pub const Rejection = struct {
    exerciseId: []const u8,
    locationId: []const u8,
    roleId: []const u8,
    throughDay: u32,
};
pub const Request = struct {
    version: u32,
    asOfDay: u32,
    locationId: []const u8,
    roleId: []const u8,
    exerciseId: []const u8,
    opportunities: []const Opportunity,
    rejection: ?Rejection = null,
};
pub const Source = struct {
    opportunityId: []const u8,
    workoutId: []const u8,
    recommendationId: []const u8,
    revision: u32,
    day: u32,
    change: enum { swap, skip, addition, kept, missing },
    reordered: bool,
    prescriptionEdited: bool,
    reason: Reason,
    signal: enum { positive, negative, neutral, excluded, suppressed, expired },
};
pub const Review = struct {
    version: u32 = 1,
    positive: u16 = 0,
    negative: u16 = 0,
    confidencePercent: u8 = 0,
    sources: []const Source,
    proposal: ?Accepted = null,
    rejection: ?Rejection = null,
};

const eql = std.mem.eql;
const Error = error{ InvalidInput, ConflictingRevision, BufferTooSmall };

fn validateScope(value: anytype) Error!void {
    _ = Id.parse(value.locationId) catch return error.InvalidInput;
    _ = Id.parse(value.roleId) catch return error.InvalidInput;
}

fn matches(request: Request, value: anytype) bool {
    return eql(u8, request.locationId, value.locationId) and
        eql(u8, request.roleId, value.roleId);
}

fn validate(event: Opportunity, day: u32) Error!void {
    try validateScope(event);
    for ([_][]const u8{ event.opportunityId, event.workoutId, event.recommendationId }) |id|
        _ = Id.parse(id) catch return error.InvalidInput;
    if (event.recommendedId) |id| _ = Id.parse(id) catch return error.InvalidInput;
    if (event.actualId) |id| _ = Id.parse(id) catch return error.InvalidInput;
    if (event.day > day or (event.recommendedId == null and event.actualId == null) or
        (event.skipped and event.actualId != null) or
        (event.recommendedPosition != null) != (event.actualPosition != null) or
        ((event.prescriptionEdited or event.actualPosition != null) and
            (event.actualId == null or event.recommendedId == null))) return error.InvalidInput;
}

fn before(_: void, a: *const Opportunity, b: *const Opportunity) bool {
    return switch (std.mem.order(u8, a.opportunityId, b.opportunityId)) {
        .lt => true,
        .gt => false,
        .eq => a.revision > b.revision,
    };
}

fn sameRevision(a: Opportunity, b: Opportunity) bool {
    inline for (std.meta.fields(Opportunity)) |field| {
        const left = @field(a, field.name);
        const right = @field(b, field.name);
        switch (field.type) {
            []const u8 => if (!eql(u8, left, right)) return false,
            ?[]const u8 => if (!eql(u8, left orelse "", right orelse "")) return false,
            else => if (left != right) return false,
        }
    }
    return true;
}

fn attribute(request: Request, event: Opportunity, cutoff: ?u32) ?Source {
    if (!matches(request, event)) return null;
    const planned = eql(u8, request.exerciseId, event.recommendedId orelse "");
    const performed = eql(u8, request.exerciseId, event.actualId orelse "");
    if (!planned and !performed) return null;
    const change: @FieldType(Source, "change") = if (event.skipped)
        .skip
    else if (event.actualId == null)
        .missing
    else if (event.recommendedId == null)
        .addition
    else if (planned and performed)
        .kept
    else
        .swap;
    var source = Source{
        .opportunityId = event.opportunityId,
        .recommendationId = event.recommendationId,
        .workoutId = event.workoutId,
        .revision = event.revision,
        .day = event.day,
        .reason = event.reason,
        .change = change,
        .reordered = event.actualPosition != event.recommendedPosition,
        .prescriptionEdited = event.prescriptionEdited,
        .signal = .neutral,
    };
    if (request.asOfDay - event.day >= 90) {
        source.signal = .expired;
    } else if (cutoff != null and event.day <= cutoff.?) {
        source.signal = .suppressed;
    } else if (event.reason != .voluntary or source.change == .missing) {
        source.signal = .excluded;
    } else if (source.change != .kept) {
        source.signal = if (performed) .positive else .negative;
    }
    return source;
}

/// Review one athlete and one exercise in one location and role. Resolve corrections
/// before filtering, so moving an opportunity out of scope removes its old vote.
pub fn review(request: Request, storage: []Source) Error!Review {
    if (request.version != 1 or request.opportunities.len > max_events) return error.InvalidInput;
    try validateScope(request);
    _ = Id.parse(request.exerciseId) catch return error.InvalidInput;
    var cutoff: ?u32 = null;
    if (request.rejection) |record| {
        try validateScope(record);
        _ = Id.parse(record.exerciseId) catch return error.InvalidInput;
        if (record.throughDay > request.asOfDay) return error.InvalidInput;
        if (matches(request, record) and eql(u8, request.exerciseId, record.exerciseId))
            cutoff = record.throughDay;
    }

    var events: [max_events]*const Opportunity = undefined;
    const ordered = events[0..request.opportunities.len];
    for (request.opportunities, ordered) |*event, *ptr| {
        try validate(event.*, request.asOfDay);
        ptr.* = event;
    }
    std.mem.sort(*const Opportunity, ordered, {}, before);
    var count: usize = 0;
    for (ordered, 0..) |event, i| {
        if (i > 0 and eql(u8, ordered[i - 1].opportunityId, event.opportunityId)) {
            const previous = ordered[i - 1];
            if (previous.revision == event.revision and !sameRevision(previous.*, event.*))
                return error.ConflictingRevision;
            continue;
        }
        const source = attribute(request, event.*, cutoff) orelse continue;
        if (count >= storage.len) return error.BufferTooSmall;
        storage[count] = source;
        count += 1;
    }
    return summarize(request, storage[0..count]);
}

fn summarize(request: Request, sources: []const Source) Review {
    var result = Review{ .sources = sources };
    var kept: u16 = 0;
    var positive_day: u32 = 0;
    var negative_day: u32 = 0;
    for (sources) |source| switch (source.signal) {
        .positive => {
            result.positive += 1;
            positive_day = @max(positive_day, source.day);
        },
        .negative => {
            result.negative += 1;
            negative_day = @max(negative_day, source.day);
        },
        .neutral => kept += 1,
        else => {},
    };
    const prefer = result.positive > result.negative;
    const support = @max(result.positive, result.negative);
    if (support == 0) return result;
    // Following a prescription can contradict avoidance, but cannot establish a like.
    const total = result.positive + result.negative + (if (prefer) @as(u16, 0) else kept);
    result.confidencePercent = @intCast(100 * support / total);
    if (support < 3 or result.confidencePercent < 75) return result;
    const latest = if (prefer) positive_day else negative_day;
    const expiry = latest +| 90;
    if (expiry <= request.asOfDay) return result;
    result.proposal = .{
        .exerciseId = request.exerciseId,
        .locationId = request.locationId,
        .roleId = request.roleId,
        .direction = if (prefer) .prefer else .avoid,
        .expiresAtDay = expiry,
    };
    result.rejection = .{
        .exerciseId = request.exerciseId,
        .locationId = request.locationId,
        .roleId = request.roleId,
        .throughDay = request.asOfDay,
    };
    return result;
}
