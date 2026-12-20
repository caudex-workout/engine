const std = @import("std");
const p = @import("preferences.zig");
const expect = std.testing.expect;

fn swap(id: []const u8) p.Opportunity {
    return .{
        .opportunityId = id,
        .workoutId = id,
        .recommendationId = "session",
        .revision = 1,
        .day = 20,
        .locationId = "gym",
        .roleId = "push",
        .recommendedId = "bench",
        .actualId = "press",
        .reason = .voluntary,
    };
}

fn query(events: []const p.Opportunity) p.Request {
    return .{
        .version = 1,
        .asOfDay = 21,
        .exerciseId = "press",
        .locationId = "gym",
        .roleId = "push",
        .opportunities = events,
    };
}

test "review scopes swaps, suppresses rejected evidence and requires fresh choices" {
    var events = [_]p.Opportunity{ swap("c"), swap("b"), swap("a"), swap("d") };
    events[3].locationId = "home";
    var storage: [4]p.Source = undefined;
    var request = query(&events);
    const result = try p.review(request, &storage);
    try expect(result.sources.len == 3 and result.positive == 3);
    try std.testing.expectEqualStrings("a", result.sources[0].opportunityId);
    try expect(result.proposal.?.direction == .prefer and result.proposal.?.expiresAtDay == 110);
    request.rejection = result.rejection;
    const replay = try p.review(request, &storage);
    try expect(replay.proposal == null and replay.sources[0].signal == .suppressed);
    request.asOfDay = 22;
    for (events[0..3], 0..) |*event, i| {
        event.* = swap(([_][]const u8{ "e", "f", "g" })[i]);
        event.day = 22;
    }
    try expect((try p.review(request, &storage)).proposal != null);
    request.asOfDay = 112;
    try expect((try p.review(request, &storage)).sources[0].signal == .expired);
}

test "latest correction wins in either order and contradiction weakens confidence" {
    var events = [_]p.Opportunity{ swap("a"), swap("b"), swap("c"), swap("c"), swap("d"), swap("e") };
    var storage: [6]p.Source = undefined;
    try expect((try p.review(query(events[0..4]), &storage)).positive == 3);
    for (events[4..]) |*event| {
        event.recommendedId = "press";
        event.actualId = "bench";
    }
    const mixed = try p.review(query(events[0..5]), &storage);
    try expect(mixed.confidencePercent == 75 and mixed.proposal != null);
    const split = try p.review(query(&events), &storage);
    try expect(split.confidencePercent == 60 and split.proposal == null);
    events[3].reason = .unavailable_equipment;
    try std.testing.expectError(error.ConflictingRevision, p.review(query(&events), &storage));
    events[3].revision = 2;
    for (0..2) |_| {
        const corrected = try p.review(query(events[0..4]), &storage);
        try expect(corrected.positive == 2 and corrected.proposal == null);
        try expect(corrected.sources[2].revision == 2);
        std.mem.swap(p.Opportunity, &events[2], &events[3]);
    }
}

test "forced choices, missing logs and prescription changes cannot create a dislike" {
    var events = [_]p.Opportunity{ swap("a"), swap("b"), swap("c") };
    var storage: [3]p.Source = undefined;
    var request = query(&events);
    request.exerciseId = "bench";
    inline for (.{ .unavailable_equipment, .forced, .time_limit, .restriction, .unknown }) |reason| {
        for (&events) |*event| event.reason = reason;
        try expect((try p.review(request, &storage)).negative == 0);
    }
    for (&events) |*event| {
        event.reason = .voluntary;
        event.actualId = null;
    }
    try expect((try p.review(request, &storage)).negative == 0);
    for (&events) |*event| event.skipped = true;
    try expect((try p.review(request, &storage)).proposal.?.direction == .avoid);
    for (&events) |*event| {
        event.skipped = false;
        event.actualId = "bench";
        event.recommendedPosition = 1;
        event.actualPosition = 2;
        event.prescriptionEdited = true;
    }
    const kept = try p.review(request, &storage);
    try expect(kept.proposal == null and kept.sources[0].reordered and kept.sources[0].prescriptionEdited);
    for (&events) |*event| {
        event.* = swap(event.opportunityId);
        event.recommendedId = null;
    }
    try expect((try p.review(query(&events), &storage)).proposal.?.direction == .prefer);
}

test "review bounds and invalid records" {
    var events = [_]p.Opportunity{swap("a")} ** (p.max_events + 1);
    var storage: [1]p.Source = undefined;
    for ([_]usize{ p.max_events - 1, p.max_events }) |len|
        try expect((try p.review(query(events[0..len]), &storage)).positive == 1);
    try std.testing.expectError(error.InvalidInput, p.review(query(&events), &storage));
    try std.testing.expectError(error.BufferTooSmall, p.review(query(events[0..1]), &.{}));
    events[0].skipped = true;
    try std.testing.expectError(error.InvalidInput, p.review(query(events[0..1]), &storage));
}

test "ranking rejects duplicate active decisions and bounds host records" {
    const ranking = @import("preference_ranking.zig");
    const item = p.Accepted{
        .exerciseId = "press",
        .locationId = "gym",
        .roleId = "push",
        .direction = .avoid,
        .expiresAtDay = 42,
    };
    const items = [_]p.Accepted{item} ** (ranking.max_accepted + 1);
    var context = p.Ranking{
        .asOfDay = 42,
        .locationId = "gym",
        .roleId = "push",
        .accepted = &items,
    };
    try std.testing.expectError(error.LimitExceeded, ranking.validate(context));
    context.accepted = items[0..ranking.max_accepted];
    try ranking.validate(context);
    context.accepted = items[0 .. ranking.max_accepted - 1];
    try ranking.validate(context);
    context.asOfDay = 41;
    try std.testing.expectError(error.InvalidPolicy, ranking.validate(context));
}

test "keeping the recommended exercise counters avoidance and correction can change scope" {
    var events = [_]p.Opportunity{ swap("a"), swap("b"), swap("c"), swap("d"), swap("e") };
    for (events[3..]) |*event| event.actualId = "bench";
    var request = query(&events);
    request.exerciseId = "bench";
    var storage: [5]p.Source = undefined;
    const result = try p.review(request, &storage);
    try expect(result.confidencePercent == 60 and result.proposal == null);
    events[4] = events[0];
    events[4].roleId = "pull";
    events[4].revision += 1;
    const corrected = try p.review(request, &storage);
    try expect(corrected.negative == 2 and corrected.sources.len == 3);
}
