//! Validate canonical references before constructing a shared lifecycle schedule.
const std = @import("std");
const canonical = @import("../canonical.zig");
const definition = @import("definition.zig");
const primitives = @import("../primitives.zig");
const Id = primitives.Id;
const Error = error{ OutOfMemory, InvalidDefinition };

const Context = struct {
    arena: std.mem.Allocator,
    roles: []const definition.Role,
    path: []const u8,
    issue: *canonical.ValidationIssue,

    fn invalid(
        self: Context,
        code: []const u8,
        message: []const u8,
        comptime suffix: []const u8,
        args: anytype,
    ) Error {
        const path = std.fmt.allocPrint(self.arena, "{s}" ++ suffix, .{self.path} ++ args) catch
            return error.OutOfMemory;
        self.issue.* = .{ .code = code, .message = message, .path = path, .severity = .@"error" };
        return error.InvalidDefinition;
    }

    fn role(self: Context, bytes: []const u8, comptime suffix: []const u8, i: usize) Error!Id {
        for (self.roles) |item| if (std.mem.eql(u8, item.id.bytes, bytes)) return item.id;
        return self.invalid("program.schedule.role_unknown", "Reference a role in this block.", suffix, .{i});
    }

    fn sequence(self: Context, ids: []const []const u8, comptime suffix: []const u8) Error![]const Id {
        if (ids.len == 0 or ids.len > definition.max_schedule_entries)
            return self.invalid("program.schedule.entries_invalid", "Supply 1 to 366 role IDs.", suffix, .{});
        const result = try self.arena.alloc(Id, ids.len);
        for (ids, result, 0..) |bytes, *id, i| id.* = try self.role(bytes, suffix ++ "/{d}", i);
        return result;
    }

    fn frequency(
        self: Context,
        value: canonical.ProgramFrequencyTarget,
        comptime suffix: []const u8,
    ) Error!definition.FrequencyTarget {
        if (value.sessions == 0 or value.days == 0) {
            const field = if (value.sessions == 0) "sessions" else "days";
            return self.invalid("program.frequency.invalid", "Frequency must be positive.", suffix ++ "/{s}", .{field});
        }
        return .{ .sessions = value.sessions, .days = value.days };
    }

    fn fixed(self: Context, entries: []const canonical.ProgramWeekdayScheduleEntry) Error!definition.Schedule {
        const path = "/fixedWeekdays/entries";
        if (entries.len == 0 or entries.len > 7)
            return self.invalid("program.schedule.entries_invalid", "Supply 1 to 7 weekdays.", path, .{});
        const result = try self.arena.alloc(definition.WeekdayEntry, entries.len);
        for (entries, result, 0..) |entry, *item, i| {
            for (entries[0..i]) |prior| if (prior.weekday == entry.weekday)
                return self.invalid("program.schedule.weekday_duplicate", "Use each weekday once.", path ++ "/{d}/weekday", .{i});
            item.* = .{
                .weekday = @enumFromInt(@intFromEnum(entry.weekday)),
                .role_id = try self.role(entry.roleId, path ++ "/{d}/roleId", i),
            };
        }
        return .{ .fixed_weekdays = .{ .entries = result } };
    }

    fn dated(self: Context, entries: []const canonical.ProgramDatedScheduleEntry) Error!definition.Schedule {
        const path = "/explicitDates/entries";
        if (entries.len == 0 or entries.len > definition.max_schedule_entries)
            return self.invalid("program.schedule.entries_invalid", "Supply 1 to 366 dates.", path, .{});
        const result = try self.arena.alloc(definition.DatedEntry, entries.len);
        for (entries, result, 0..) |entry, *item, i| {
            if (!validDate(entry.localDate))
                return self.invalid("program.schedule.date_invalid", "Supply a valid YYYY-MM-DD date.", path ++ "/{d}/localDate", .{i});
            for (entries[0..i]) |prior| if (std.mem.eql(u8, entry.localDate, prior.localDate))
                return self.invalid("program.schedule.date_duplicate", "Use each date once.", path ++ "/{d}/localDate", .{i});
            item.* = .{
                .local_date = entry.localDate,
                .role_id = try self.role(entry.roleId, path ++ "/{d}/roleId", i),
            };
        }
        return .{ .explicit_dates = .{ .entries = result } };
    }
};

pub fn validDate(date: []const u8) bool {
    if (date.len != 10 or std.mem.startsWith(u8, date, "0000")) return false;
    var midnight = "0000-00-00T00:00:00Z".*;
    @memcpy(midnight[0..10], date);
    _ = primitives.Timestamp.parse(&midnight) catch return false;
    return true;
}

/// The compiler has already bounded and validated the block's role IDs.
/// Output arrays and diagnostics live in the caller's arena.
pub fn translate(
    arena: std.mem.Allocator,
    input: canonical.ProgramSchedule,
    roles: []const definition.Role,
    path: []const u8,
    issue: *canonical.ValidationIssue,
) Error!definition.Schedule {
    const ctx = Context{ .arena = arena, .roles = roles, .path = path, .issue = issue };
    return switch (input) {
        .rotation => |s| .{ .rotation = .{
            .role_ids = try ctx.sequence(s.roleIds, "/rotation/roleIds"),
            .frequency = if (s.frequency) |f| try ctx.frequency(f, "/rotation/frequency") else null,
        } },
        .frequencyTargeted => |s| .{ .frequency_targeted = .{
            .role_ids = try ctx.sequence(s.roleIds, "/frequencyTargeted/roleIds"),
            .target = try ctx.frequency(s.target, "/frequencyTargeted/target"),
        } },
        .hybrid => |s| blk: {
            const suffix = "/hybrid/preferredWeekdays";
            if (s.preferredWeekdays.len > 7)
                return ctx.invalid("program.schedule.entries_invalid", "Supply at most 7 weekdays.", suffix, .{});
            const weekdays = try arena.alloc(definition.Weekday, s.preferredWeekdays.len);
            for (s.preferredWeekdays, weekdays, 0..) |weekday, *item, i| {
                for (s.preferredWeekdays[0..i]) |prior| if (prior == weekday)
                    return ctx.invalid("program.schedule.weekday_duplicate", "Use each weekday once.", suffix ++ "/{d}", .{i});
                item.* = @enumFromInt(@intFromEnum(weekday));
            }
            break :blk .{ .hybrid = .{
                .role_ids = try ctx.sequence(s.roleIds, "/hybrid/roleIds"),
                .target = try ctx.frequency(s.target, "/hybrid/target"),
                .preferred_weekdays = weekdays,
            } };
        },
        .fixedWeekdays => |s| try ctx.fixed(s.entries),
        .explicitDates => |s| try ctx.dated(s.entries),
    };
}

test "authored schedules lower to the shared lifecycle without reordering days or repeated roles" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const roles = [_]definition.Role{
        .{ .id = try Id.parse("upper"), .name = "Upper", .items = &.{} },
        .{ .id = try Id.parse("lower"), .name = "Lower", .items = &.{} },
    };
    const frequency = canonical.ProgramFrequencyTarget{ .sessions = 3, .days = 7 };
    const cases = [_]canonical.ProgramSchedule{
        .{ .rotation = .{ .roleIds = &.{ "upper", "lower", "upper" }, .frequency = frequency } },
        .{ .frequencyTargeted = .{ .roleIds = &.{ "upper", "lower" }, .target = frequency } },
        .{ .hybrid = .{ .roleIds = &.{"lower"}, .target = frequency, .preferredWeekdays = &.{ .friday, .monday } } },
        .{ .fixedWeekdays = .{ .entries = &.{
            .{ .weekday = .friday, .roleId = "lower" },
            .{ .weekday = .monday, .roleId = "upper" },
        } } },
        .{ .explicitDates = .{ .entries = &.{.{ .localDate = "2028-02-29", .roleId = "upper" }} } },
    };
    var issue: canonical.ValidationIssue = undefined;
    for (cases) |input| {
        const result = try translate(arena.allocator(), input, &roles, "/schedule", &issue);
        switch (input) {
            .rotation => try t.expectEqualStrings("upper", result.rotation.role_ids[2].bytes),
            .frequencyTargeted => try t.expectEqual(3, result.frequency_targeted.target.sessions),
            .hybrid => try t.expectEqual(.friday, result.hybrid.preferred_weekdays[0]),
            .fixedWeekdays => try t.expectEqualStrings("lower", result.fixed_weekdays.entries[0].role_id.bytes),
            .explicitDates => try t.expectEqualStrings("2028-02-29", result.explicit_dates.entries[0].local_date),
        }
    }
}

test "authored schedule errors identify the exact invalid field" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const roles = [_]definition.Role{.{ .id = try Id.parse("day"), .name = "Day", .items = &.{} }};
    const cases = [_]struct { canonical.ProgramSchedule, []const u8 }{
        .{ .{ .rotation = .{ .roleIds = &.{ "day", "absent" } } }, "/rotation/roleIds/1" },
        .{ .{ .frequencyTargeted = .{ .roleIds = &.{"day"}, .target = .{ .sessions = 1, .days = 0 } } }, "/frequencyTargeted/target/days" },
        .{ .{ .hybrid = .{
            .roleIds = &.{"day"},
            .target = .{ .sessions = 1, .days = 7 },
            .preferredWeekdays = &.{ .tuesday, .tuesday },
        } }, "/hybrid/preferredWeekdays/1" },
        .{ .{ .fixedWeekdays = .{ .entries = &.{
            .{ .weekday = .monday, .roleId = "day" },
            .{ .weekday = .monday, .roleId = "day" },
        } } }, "/fixedWeekdays/entries/1/weekday" },
        .{ .{ .explicitDates = .{ .entries = &.{.{ .localDate = "2027-02-29", .roleId = "day" }} } }, "/explicitDates/entries/0/localDate" },
    };
    var issue: canonical.ValidationIssue = undefined;
    const prefix = "/definition/blocks/1/schedule";
    for (cases) |case| {
        try t.expectError(error.InvalidDefinition, translate(arena.allocator(), case[0], &roles, prefix, &issue));
        try t.expect(std.mem.startsWith(u8, issue.path, prefix));
        try t.expectEqualStrings(case[1], issue.path[prefix.len..]);
    }
    const repeated = [_][]const u8{"day"} ** (definition.max_schedule_entries + 1);
    for ([_]usize{ definition.max_schedule_entries - 1, definition.max_schedule_entries }) |n| {
        const input = canonical.ProgramSchedule{ .rotation = .{ .roleIds = repeated[0..n] } };
        try t.expectEqual(n, definition.scheduleLength(try translate(arena.allocator(), input, &roles, prefix, &issue)));
    }
    const excess = canonical.ProgramSchedule{ .rotation = .{ .roleIds = &repeated } };
    try t.expectError(error.InvalidDefinition, translate(arena.allocator(), excess, &roles, prefix, &issue));
}
