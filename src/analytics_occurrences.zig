//! Adherence over accepted program transitions, independent of performed sets.
const std = @import("std");
const canonical = @import("canonical.zig");
const Id = @import("primitives.zig").Id;
const bounds = @import("analytics_window.zig");

pub const max_entries = @import("programs/schedule.zig").max_history;
pub const Entry = struct {
    record: canonical.ProgramOccurrenceRecord,
    /// Host-resolved scheduled instant, or acceptance instant for an undated rotation.
    attributed_at: i64,
    workout_id: ?[]const u8 = null,
};
pub const Row = *const Entry;
pub const Ratio = struct { numerator: u32, denominator: u32 };
pub const Result = struct {
    adherence: ?Ratio,
    total: u32,
    rows: []const Row,
};

pub const Error = error{ InvalidQuery, InvalidHistory, HistoryTooLong, OutputLimitReached };

fn validate(entry: Entry, previous: []const Entry) Error!void {
    const r = entry.record;
    if (r.schemaVersion != 1 or r.afterRevision <= r.beforeRevision or
        r.afterRevision - r.beforeRevision != 1) return error.InvalidHistory;
    switch (r.status) {
        .completed, .partial, .abandoned => {},
        .skipped => if (entry.workout_id != null) return error.InvalidHistory,
        .upcoming, .due, .overdue => return error.InvalidHistory,
    }
    for ([_][]const u8{
        r.instanceId,    r.occurrenceId,       r.roleId,                              r.blockId,
        r.definition.id, r.definition.version, r.definition.configurationFingerprint,
    }) |id| _ = Id.parse(id) catch return error.InvalidHistory;
    if (entry.workout_id) |id| _ = Id.parse(id) catch return error.InvalidHistory;
    if (previous.len == 0) return;
    const first = previous[0].record;
    if (!std.mem.eql(u8, first.instanceId, r.instanceId) or
        !std.mem.eql(u8, first.definition.id, r.definition.id) or
        !std.mem.eql(u8, first.definition.version, r.definition.version) or
        !std.mem.eql(u8, first.definition.configurationFingerprint, r.definition.configurationFingerprint))
        return error.InvalidHistory;
    for (previous) |prior| {
        if (prior.record.afterRevision == r.afterRevision or
            std.mem.eql(u8, prior.record.occurrenceId, r.occurrenceId)) return error.InvalidHistory;
        if (entry.workout_id) |id| {
            if (prior.workout_id != null and std.mem.eql(u8, prior.workout_id.?, id))
                return error.InvalidHistory;
        }
    }
}

fn earlier(_: void, a: Row, b: Row) bool {
    if (a.attributed_at != b.attributed_at) return a.attributed_at < b.attributed_at;
    return a.record.afterRevision < b.record.afterRevision;
}

/// Rows borrow entries and out. The ratio covers the whole filtered snapshot.
pub fn query(
    entries: []const Entry,
    window: bounds.Window,
    block_id: ?[]const u8,
    page: bounds.Page,
    out: []Row,
) Error!Result {
    if (!window.valid() or !page.valid()) return error.InvalidQuery;
    if (block_id) |id| _ = Id.parse(id) catch return error.InvalidQuery;
    if (entries.len > max_entries) return error.HistoryTooLong;
    var selected: [max_entries]Row = undefined;
    var total: u32 = 0;
    var completed: u32 = 0;
    for (entries, 0..) |*entry, index| {
        try validate(entry.*, entries[0..index]);
        if (!window.contains(entry.attributed_at)) continue;
        if (block_id) |id| {
            if (!std.mem.eql(u8, id, entry.record.blockId)) continue;
        }
        selected[total] = entry;
        total += 1;
        if (entry.record.status == .completed) completed += 1;
    }
    const start = @min(total, page.offset);
    const count = @min(total - start, page.limit);
    if (out.len < count) return error.OutputLimitReached;
    std.mem.sort(Row, selected[0..total], {}, earlier);
    @memcpy(out[0..count], selected[start..][0..count]);
    return .{
        .adherence = if (total == 0) null else .{ .numerator = completed, .denominator = total },
        .total = total,
        .rows = out[0..count],
    };
}

fn example(id: []const u8, revision: u64, at: i64, status: canonical.ProgramOccurrenceStatus) Entry {
    return .{
        .record = .{
            .instanceId = "instance",
            .definition = .{ .id = "rotation", .version = "1", .configurationFingerprint = "abc" },
            .blockId = "base",
            .roleId = "upper",
            .occurrenceId = id,
            .status = status,
            .beforeRevision = revision,
            .afterRevision = revision + 1,
        },
        .attributed_at = at,
    };
}

test "misses change adherence without workouts and asynchronous gaps create no obligations" {
    const t = std.testing;
    var entries = [_]Entry{
        example("missed", 3, 90, .skipped),
        example("fulfilled", 1, 10, .completed),
        example("partial", 2, 90, .partial),
        example("other", 4, 90, .abandoned),
    };
    entries[1].workout_id = "workout";
    entries[3].record.blockId = "peak";
    const window = bounds.Window{ .start = 10, .end = 91 };
    var rows: [4]Row = undefined;
    const early = try query(&entries, .{ .start = 10, .end = 90 }, null, .{}, &rows);
    try t.expectEqual(Ratio{ .numerator = 1, .denominator = 1 }, early.adherence.?);
    const full = try query(&entries, window, "base", .{}, &rows);
    try t.expectEqual(Ratio{ .numerator = 1, .denominator = 3 }, full.adherence.?);
    try t.expectEqualStrings("fulfilled", full.rows[0].record.occurrenceId);
    try t.expectEqualStrings("partial", full.rows[1].record.occurrenceId);
    try t.expect(full.rows[2].workout_id == null);
    var one: [1]Row = undefined;
    for (full.rows, 0..) |row, i| {
        const page = try query(&entries, window, "base", .{ .offset = @intCast(i), .limit = 1 }, &one);
        try t.expectEqual(full.adherence, page.adherence);
        try t.expectEqual(row, page.rows[0]);
    }
    const empty = try query(&entries, .{ .start = 11, .end = 90 }, null, .{}, &rows);
    try t.expect(empty.adherence == null);
    const missed = try query(&entries, window, "peak", .{}, &rows);
    try t.expectEqual(Ratio{ .numerator = 0, .denominator = 1 }, missed.adherence.?);
    try t.expectError(error.OutputLimitReached, query(&entries, window, null, .{}, &one));
    entries[0].workout_id = "invented";
    try t.expectError(error.InvalidHistory, query(&entries, window, null, .{}, &rows));
    entries[0] = entries[1];
    try t.expectError(error.InvalidHistory, query(&entries, window, null, .{}, &rows));
}

test "occurrence history bounds and pagination beyond the last row" {
    const t = std.testing;
    var entries: [max_entries + 1]Entry = undefined;
    var names: [max_entries][10]u8 = undefined;
    for (&names, 0..) |*name, i| {
        entries[i] = example(try std.fmt.bufPrint(name, "{d}", .{i}), i, 100, .completed);
    }
    const window = bounds.Window{ .start = 100, .end = 101 };
    var rows: [256]Row = undefined;
    for (max_entries - 1..max_entries + 1) |n| {
        const page = try query(entries[0..n], window, null, .{ .offset = 256 }, &rows);
        try t.expectEqual(n - 256, page.rows.len);
        try t.expectEqual(n, page.total);
    }
    const past = try query(entries[0..max_entries], window, null, .{ .offset = std.math.maxInt(u32) }, &rows);
    try t.expectEqual(0, past.rows.len);
    try t.expectError(error.HistoryTooLong, query(&entries, window, null, .{}, &rows));
}

test "occurrence conflicts cannot be hidden by the window or block filter" {
    const t = std.testing;
    const window = bounds.Window{ .start = 10, .end = 20 };
    var rows: [2]Row = undefined;
    var entries = [_]Entry{
        example("a", 0, 10, .completed),
        example("b", 1, 30, .completed),
    };
    entries[0].workout_id = "one";
    entries[1].workout_id = "one";
    try t.expectError(error.InvalidHistory, query(&entries, window, null, .{}, &rows));
    entries[1] = example("a", 1, 30, .completed);
    try t.expectError(error.InvalidHistory, query(&entries, window, null, .{}, &rows));
    entries[1] = example("b", 0, 30, .completed);
    try t.expectError(error.InvalidHistory, query(&entries, window, null, .{}, &rows));
    entries[1] = example("b", 1, 30, .overdue);
    try t.expectError(error.InvalidHistory, query(&entries, window, null, .{}, &rows));
    entries[1] = example("b", 1, 30, .completed);
    entries[1].record.definition.version = "2";
    try t.expectError(error.InvalidHistory, query(&entries, window, "peak", .{}, &rows));
    try t.expectError(error.InvalidQuery, query(&.{}, window, null, .{ .limit = 0 }, &rows));
    try t.expectError(error.InvalidQuery, query(&.{}, window, null, .{ .limit = 257 }, &rows));
}
