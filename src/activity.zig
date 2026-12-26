//! Host-normalized reports. Every projection borrows the complete revision snapshot.
const std = @import("std");
const p = @import("primitives.zig");
const Actual = @import("conditioning.zig").Actual;
const Availability = @import("programs/schedule.zig").Availability;
pub const Window = @import("analytics_window.zig").Window;
pub const max_reports = 256;

pub const Source = enum { manual, wearable, imported };
pub const Kind = enum { ride, run, swim, walk, sport, practice, other };
pub const Intensity = enum { easy, moderate, hard };
pub const Confidence = enum { unknown, low, moderate, high };

pub const Event = struct {
    activity_id: p.Id,
    workout_id: ?p.Id = null,
    kind: Kind,
    start: p.Timestamp,
    end: p.Timestamp,
    actual: Actual,
    intensity: ?Intensity = null,
    confidence: Confidence = .unknown,

    fn overlaps(self: Event, window: Window) bool {
        return self.start.unixSeconds() < window.end and window.start < self.end.unixSeconds();
    }
};

pub const Report = struct {
    version: u16 = 1,
    source: Source,
    source_id: p.Id,
    report_id: p.Id,
    revision: u32,
    /// Null is a tombstone for this source/report pair.
    event: ?Event,

    fn validate(self: Report) !void {
        if (self.version != 1 or self.revision == 0) return error.InvalidRevision;
        _ = try p.Id.parse(self.source_id.bytes);
        _ = try p.Id.parse(self.report_id.bytes);
        const event = self.event orelse return;
        _ = try p.Id.parse(event.activity_id.bytes);
        if (event.workout_id) |id| _ = try p.Id.parse(id.bytes);
        const start = try p.Timestamp.parse(event.start.bytes);
        const end = try p.Timestamp.parse(event.end.bytes);
        try event.actual.validate();
        if (end.unixSeconds() - start.unixSeconds() < event.actual.seconds)
            return error.InvalidSpan;
    }

    fn sameReport(a: Report, b: Report) bool {
        return a.source_id.eql(b.source_id) and a.report_id.eql(b.report_id);
    }
};

/// Per-event costs in readiness millionths, independent of duration.
pub const Costs = struct {
    easy: u32,
    moderate: u32,
    hard: u32,

    fn cost(self: Costs, intensity: Intensity) u32 {
        return switch (intensity) {
            inline else => |value| @field(self, @tagName(value)),
        };
    }
};

pub const Input = struct {
    reports: []const Report = &.{},
    conditioning: bool = false,
    scheduling: bool = false,
    systemic: ?Costs = null,
    minimum_confidence: Confidence = .unknown,
};

pub const Reason = enum {
    disabled,
    superseded,
    retracted,
    linked_workout,
    duplicate,
    ambiguous_overlap,
    below_confidence,
    outside_window,
    unknown_intensity,
    zero_cost,
    included,
};

pub const Decision = struct {
    report: *const Report,
    reason: Reason,
    related: ?*const Report = null,
    history: ?Actual = null,
    occupied: bool = false,
    demand: ?u32 = null,
    demand_reason: Reason = .disabled,

    fn before(_: void, a: Decision, b: Decision) bool {
        const x = a.report;
        const y = b.report;
        const xc = if (x.event) |e| e.confidence else Confidence.unknown;
        const yc = if (y.event) |e| e.confidence else Confidence.unknown;
        if (xc != yc) return @intFromEnum(xc) > @intFromEnum(yc);
        const order = std.mem.order(u8, x.source_id.bytes, y.source_id.bytes);
        if (order != .eq) return order == .lt;
        if (!x.report_id.eql(y.report_id))
            return std.mem.lessThan(u8, x.report_id.bytes, y.report_id.bytes);
        return x.revision > y.revision;
    }
};

pub const Projection = struct {
    decisions: []const Decision,

    pub fn availability(self: Projection, initial: Availability) Availability {
        if (initial != .available) return initial;
        for (self.decisions) |row| if (row.occupied) return .occupied;
        return initial;
    }
};

/// Resolve revisions and identity before windowing. Storage is overwritten on replay.
pub fn project(input: Input, window: Window, storage: []Decision) !Projection {
    if (input.reports.len > max_reports) return error.TooManyReports;
    if (!window.valid()) return error.InvalidWindow;
    if (storage.len < input.reports.len) return error.OutputTooSmall;
    if (input.systemic) |costs| {
        if (costs.easy > costs.moderate or costs.moderate > costs.hard or
            costs.hard > @import("recovery.zig").readiness_units) return error.InvalidCosts;
    }
    const rows = storage[0..input.reports.len];
    for (input.reports, rows) |*report, *row| {
        try report.validate();
        row.* = .{ .report = report, .reason = .disabled };
    }
    std.mem.sort(Decision, rows, {}, Decision.before);
    for (rows) |*row| {
        const report = row.report;
        for (rows) |other| {
            if (other.report == report or !report.sameReport(other.report.*)) continue;
            if (other.report.revision == report.revision) return error.DuplicateRevision;
            if (other.report.revision > report.revision) row.reason = .superseded;
        }
        if (row.reason == .superseded) continue;
        row.reason = if (report.event == null) .retracted else .included;
    }
    for (rows, 0..) |*row, i| {
        if (row.reason != .included) continue;
        const event = row.report.event orelse continue;
        if (try linked(rows, event)) |owner| {
            row.reason = .linked_workout;
            row.related = owner;
            continue;
        }
        for (rows[0..i]) |prior| {
            if (prior.reason == .superseded or prior.reason == .retracted) continue;
            const prior_event = prior.report.event orelse continue;
            if (event.activity_id.eql(prior_event.activity_id)) {
                row.reason = .duplicate;
                row.related = prior.report;
                break;
            }
        } else {
            resolveOverlap(row, rows[0..i], rows);
        }
    }
    for (rows) |*row| {
        if (row.reason == .included) {
            applyPolicy(row, input, window);
            if (row.reason == .included and row.history == null and !row.occupied and
                row.demand == null)
            {
                row.reason = if (input.systemic != null) row.demand_reason else .outside_window;
            }
        }
        if (row.reason != .included) row.demand_reason = row.reason;
    }
    return .{ .decisions = rows };
}

fn linked(rows: []const Decision, event: Event) !?*const Report {
    var owner: ?*const Report = null;
    for (rows) |row| {
        if (row.reason == .superseded or row.reason == .retracted) continue;
        const other = row.report.event orelse continue;
        const workout = other.workout_id orelse continue;
        if (!event.activity_id.eql(other.activity_id)) continue;
        if (owner) |first| {
            if (!workout.eql(first.event.?.workout_id.?)) return error.ConflictingLinks;
        } else owner = row.report;
    }
    return owner;
}

fn resolveOverlap(row: *Decision, earlier: []const Decision, all: []const Decision) void {
    const event = row.report.event orelse return;
    const span = Window{ .start = event.start.unixSeconds(), .end = event.end.unixSeconds() };
    // Explicit links take priority even when their source sorts later.
    for (all) |candidate| {
        if (candidate.reason == .superseded or candidate.reason == .retracted) continue;
        const other = candidate.report.event orelse continue;
        if (other.workout_id != null and other.overlaps(span)) {
            row.reason = .ambiguous_overlap;
            row.related = candidate.report;
            return;
        }
    }
    for (earlier) |candidate| {
        const other = candidate.report.event orelse continue;
        if (candidate.reason == .included and other.overlaps(span)) {
            row.reason = .ambiguous_overlap;
            row.related = candidate.report;
            return;
        }
    }
}

fn applyPolicy(row: *Decision, input: Input, window: Window) void {
    const event = row.report.event orelse return;
    if (!input.conditioning and !input.scheduling and input.systemic == null) {
        row.reason = .disabled;
        return;
    }
    if (@intFromEnum(event.confidence) < @intFromEnum(input.minimum_confidence)) {
        row.reason = .below_confidence;
        return;
    }
    row.occupied = input.scheduling and event.overlaps(window);
    if (!window.contains(event.end.unixSeconds())) {
        row.demand_reason = .outside_window;
        if (!row.occupied) row.reason = .outside_window;
        return;
    }
    if (input.conditioning) row.history = event.actual;
    if (input.systemic) |costs| {
        const intensity = event.intensity orelse {
            row.demand_reason = .unknown_intensity;
            return;
        };
        const cost = costs.cost(intensity);
        row.demand_reason = if (cost == 0) .zero_cost else .included;
        if (cost != 0) row.demand = cost;
    }
}

test {
    _ = @import("activity_test.zig");
}
