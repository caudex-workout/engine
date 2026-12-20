//! Shared scope and expiry checks for host-accepted soft preferences.
const std = @import("std");
const Id = @import("../primitives.zig").Id;
const preferences = @import("preferences.zig");

pub const max_accepted = 64;

pub fn active(review: preferences.Ranking, item: preferences.Accepted) bool {
    return review.asOfDay < item.expiresAtDay and
        std.mem.eql(u8, review.locationId, item.locationId) and
        std.mem.eql(u8, review.roleId, item.roleId);
}

pub fn validate(review: preferences.Ranking) error{ LimitExceeded, InvalidPolicy }!void {
    if (review.accepted.len > max_accepted) return error.LimitExceeded;
    _ = Id.parse(review.locationId) catch return error.InvalidPolicy;
    _ = Id.parse(review.roleId) catch return error.InvalidPolicy;
    for (review.accepted, 0..) |item, i| {
        _ = Id.parse(item.exerciseId) catch return error.InvalidPolicy;
        _ = Id.parse(item.locationId) catch return error.InvalidPolicy;
        _ = Id.parse(item.roleId) catch return error.InvalidPolicy;
        if (!active(review, item)) continue;
        // Duplicate entries must never stack or depend on input order.
        for (review.accepted[0..i]) |prior| {
            if (active(review, prior) and std.mem.eql(u8, prior.exerciseId, item.exerciseId))
                return error.InvalidPolicy;
        }
    }
}

test "accepted preference validation bounds work and rejects ambiguous direction" {
    const item = preferences.Accepted{
        .exerciseId = "row",
        .locationId = "gym",
        .roleId = "upper",
        .expiresAtDay = 10,
        .direction = .prefer,
    };
    var entries = [_]preferences.Accepted{item} ** (max_accepted + 1);
    var review = preferences.Ranking{
        .asOfDay = 10,
        .locationId = "gym",
        .roleId = "upper",
        .accepted = &entries,
    };
    try std.testing.expectError(error.LimitExceeded, validate(review));
    review.accepted = entries[0..max_accepted];
    try validate(review);
    review.asOfDay = 9;
    entries[0].direction = .avoid;
    try std.testing.expectError(error.InvalidPolicy, validate(review));
    review.accepted = entries[0..1];
    try validate(review);
    entries[0].exerciseId = "";
    try std.testing.expectError(error.InvalidPolicy, validate(review));
}
