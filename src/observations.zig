//! One athlete's borrowed evidence snapshot, evaluated at a host-supplied instant.
const std = @import("std");
const p = @import("primitives.zig");
const profile = @import("athlete_profile.zig");
const canonical = @import("canonical.zig");
const recovery = @import("recovery.zig");
const grams = @import("capability.zig").grams;

pub const max_reports = 256;
pub const Confidence = @import("activity.zig").Confidence;
pub const Value = union(enum) {
    bodyweight: p.Measurement,
    body_fat: struct { basis_points: u16, method: p.Id },
    sleep_seconds: u32,
    readiness: canonical.ReadinessObservation,
};

pub const Report = struct {
    athlete_id: p.Id,
    id: p.Id,
    revision: u32 = 1,
    observed_at: p.Timestamp,
    applies_from: ?p.Timestamp = null,
    valid_for_seconds: u32,
    source: profile.ObservationProvenance,
    confidence: Confidence = .unknown,
    value: Value,

    pub fn fromCanonical(athlete: p.Id, row: canonical.ReadinessObservation, lifetime: u32) !Report {
        return .{
            .athlete_id = athlete,
            .id = try .parse(row.id),
            .observed_at = try .parse(row.observedAt),
            .source = switch (row.provenance) {
                inline else => |source| @field(profile.ObservationProvenance, @tagName(source)),
            },
            .valid_for_seconds = lifetime,
            .value = .{ .readiness = row },
        };
    }

    pub fn fromContext(athlete: p.Id, row: profile.ReadinessObservation, lifetime: u32) !Report {
        return fromCanonical(athlete, .{
            .id = row.id,
            .dimension = switch (row.dimension) {
                inline else => |dimension| @field(@FieldType(canonical.ReadinessObservation, "dimension"), @tagName(dimension)),
            },
            .subjectId = row.subject_id,
            .value = row.value,
            .scaleMaximum = row.scale_maximum,
            .observedAt = row.observed_at,
            .provenance = switch (row.provenance) {
                inline else => |source| @field(@FieldType(canonical.ReadinessObservation, "provenance"), @tagName(source)),
            },
        }, lifetime);
    }
};

pub const Reason = enum { future, pending, superseded, expired, outside_window, unsupported, duplicate, conflict, bodyweight, local, systemic };
pub const Decision = struct {
    report: *const Report,
    reason: Reason,
    selected: ?*const Report = null,
    confidence: Confidence,
    conflicting: bool = false,

    fn before(_: void, a: Decision, b: Decision) bool {
        const x = a.report;
        const y = b.report;
        if (x.confidence != y.confidence) return @intFromEnum(x.confidence) > @intFromEnum(y.confidence);
        if (x.observed_at.unixSeconds() != y.observed_at.unixSeconds()) return x.observed_at.unixSeconds() > y.observed_at.unixSeconds();
        if (x.source != y.source) return @intFromEnum(x.source) < @intFromEnum(y.source);
        if (x.id.eql(y.id)) return x.revision > y.revision;
        return std.mem.lessThan(u8, x.id.bytes, y.id.bytes);
    }
};

pub const Projection = struct {
    decisions: []const Decision,
    bodyweight_grams: ?u32,
    observations: []const recovery.Observation,

    /// Nominal mass only. Exercise-specific leverage is outside this calculation.
    pub fn totalGrams(self: Projection, adjustment: union(enum) { unloaded, added: p.Measurement, assistance: p.Measurement }) !?u32 {
        const mass = self.bodyweight_grams orelse return null;
        return switch (adjustment) {
            .unloaded => mass,
            .added => |load| mass + (grams(load) orelse return error.InvalidMass),
            .assistance => |load| std.math.sub(u32, mass, grams(load) orelse return error.InvalidMass) catch return error.InvalidMass,
        };
    }
};

fn sameSignal(a: Value, b: Value) bool {
    if (std.meta.activeTag(a) != std.meta.activeTag(b)) return false;
    if (a != .readiness) return true;
    const x = a.readiness;
    const y = b.readiness;
    return x.dimension == y.dimension and std.mem.eql(u8, x.subjectId orelse "", y.subjectId orelse "");
}

fn agree(a: Value, b: Value) bool {
    if (a == .bodyweight) return grams(a.bodyweight) == grams(b.bodyweight);
    const x = a.readiness;
    const y = b.readiness;
    return @as(u16, x.value) * y.scaleMaximum == @as(u16, y.value) * x.scaleMaximum;
}

fn classify(r: Report, now: i64, window: u32) !Reason {
    _ = try p.Id.parse(r.id.bytes);
    const observed = (try p.Timestamp.parse(r.observed_at.bytes)).unixSeconds();
    const start = (try p.Timestamp.parse((r.applies_from orelse r.observed_at).bytes)).unixSeconds();
    if (r.revision == 0 or r.valid_for_seconds == 0) return error.InvalidReport;
    switch (r.value) {
        .bodyweight => |m| if (grams(m) == null) return error.InvalidMass,
        .body_fat => |v| {
            _ = try p.Id.parse(v.method.bytes);
            if (v.basis_points > 10000) return error.InvalidReport;
        },
        .sleep_seconds => {},
        .readiness => |v| {
            if (v.subjectId) |id| _ = try p.Id.parse(id);
            if (!std.mem.eql(u8, v.id, r.id.bytes) or !std.mem.eql(u8, v.observedAt, r.observed_at.bytes) or
                !std.mem.eql(u8, @tagName(v.provenance), @tagName(r.source)) or v.scaleMaximum == 0 or v.value > v.scaleMaximum) return error.InvalidReport;
        },
    }
    if (observed > now) return .future;
    if (start > now) return .pending;
    if (now - start > r.valid_for_seconds) return .expired;
    if (r.value == .bodyweight) return .bodyweight;
    if (r.value != .readiness or r.value.readiness.dimension == .pain) return .unsupported;
    if (now - observed > window) return .outside_window;
    return if (r.value.readiness.subjectId == null) .systemic else .local;
}

/// Reproject for every as-of instant. Both output slices and report data are borrowed.
pub fn project(athlete: p.Id, as_of: p.Timestamp, policy: recovery.Policy, reports: []const Report, storage: []Decision, output: []recovery.Observation) !Projection {
    if (reports.len > max_reports) return error.TooManyReports;
    if (storage.len < reports.len) return error.OutputTooSmall;
    _ = try p.Id.parse(athlete.bytes);
    const now = (try p.Timestamp.parse(as_of.bytes)).unixSeconds();
    const rows = storage[0..reports.len];
    for (reports, rows) |*r, *row| {
        if (!athlete.eql(r.athlete_id)) return error.WrongAthlete;
        row.* = .{ .report = r, .reason = try classify(r.*, now, policy.evidence_window_seconds), .confidence = r.confidence };
    }
    std.mem.sort(Decision, rows, {}, Decision.before);
    // Resolve corrections before expiry so a stale predecessor cannot reappear.
    for (rows) |*row| {
        const r = row.report;
        for (reports) |*other| {
            if (r == other or !r.id.eql(other.id)) continue;
            if (r.revision == other.revision or !sameSignal(r.value, other.value)) return error.InvalidRevision;
            if (row.reason == .future or row.reason == .pending or other.revision <= r.revision or
                other.observed_at.unixSeconds() > now or (other.applies_from orelse other.observed_at).unixSeconds() > now) continue;
            if (row.selected == null or other.revision > row.selected.?.revision) {
                row.reason = .superseded;
                row.selected = other;
            }
        }
    }
    for (rows, 0..) |*row, i| {
        switch (row.reason) {
            .local, .systemic, .bodyweight => {},
            else => continue,
        }
        for (rows[0..i]) |*winner| {
            if (winner.reason != row.reason or !sameSignal(winner.report.value, row.report.value)) continue;
            row.selected = winner.report;
            row.reason = if (agree(winner.report.value, row.report.value)) .duplicate else .conflict;
            if (row.reason == .conflict) {
                winner.conflicting = true;
                winner.confidence = .low;
            }
            break;
        }
    }
    var mass: ?u32 = null;
    var count: usize = 0;
    for (rows) |row| {
        const r = row.report;
        if (row.reason == .bodyweight) mass = grams(r.value.bodyweight);
        if (row.reason != .local and row.reason != .systemic) continue;
        if (count == output.len) return error.OutputTooSmall;
        const v = r.value.readiness;
        const end = (r.applies_from orelse r.observed_at).unixSeconds() + r.valid_for_seconds;
        output[count] = .{
            .id = r.id,
            .subject = if (v.subjectId) |id| .{ .muscle = try .parse(id) } else .systemic,
            .kind = switch (v.dimension) {
                .overall => .subjective_readiness,
                .fatigue => .perceived_fatigue,
                .sleep_quality => .sleep_quality,
                .soreness => .soreness,
                .pain => unreachable,
            },
            .level = @enumFromInt((@as(u16, v.value) * 4 + v.scaleMaximum / 2) / v.scaleMaximum),
            .observed_at = r.observed_at,
            .valid_for_seconds = @intCast(@min(std.math.maxInt(u32), @max(1, end - r.observed_at.unixSeconds()))),
            .uncertain = row.confidence == .unknown or row.confidence == .low,
        };
        count += 1;
    }
    return .{ .decisions = rows, .bodyweight_grams = mass, .observations = output[0..count] };
}

test {
    _ = @import("observations_test.zig");
}
