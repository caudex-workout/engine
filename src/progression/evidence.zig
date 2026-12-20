//! Outlying actuals remain in history, but are not an automatic progression signal.
const std = @import("std");
const Decimal = @import("../primitives.zig").Decimal;
const canonical = @import("../canonical.zig");

pub const code = "progression.suspect_actual";
pub const summary = "Unusual completed performance was retained but excluded from progression.";

pub fn warning() canonical.ValidationIssue {
    return .{
        .code = code,
        .path = "/history",
        .message = summary,
        .severity = .warning,
        .suggestion = "Review the recorded load, unit and repetitions before progressing.",
    };
}

pub const Limits = struct {
    maximum_repetitions: u16 = 100,
    maximum_load_percent: u16 = 200,

    /// Compare loads in the same unit. A missing anchor leaves only the rep check.
    pub fn suspect(self: Limits, repetitions: u16, load: ?Decimal, baseline: ?Decimal) bool {
        if (repetitions > self.maximum_repetitions) return true;
        const actual = load orelse return false;
        const reference = baseline orelse return false;
        if (actual.scale > Decimal.max_scale or reference.scale > Decimal.max_scale or
            actual.mantissa < 0 or reference.mantissa < 0) return true;
        // 63 mantissa bits + 60 decimal scaling bits + 16 percentage bits.
        var left: u160 = @intCast(actual.mantissa);
        var right: u160 = @intCast(reference.mantissa);
        for (0..reference.scale) |_| left *= 10;
        for (0..actual.scale) |_| right *= 10;
        return left * 100 > right * self.maximum_load_percent;
    }
};

test "actual evidence limits compare exact decimal loads and repetitions inclusively" {
    const limits = Limits{ .maximum_repetitions = 15, .maximum_load_percent = 125 };
    const baseline = try Decimal.parse("80.00");
    try std.testing.expect(!limits.suspect(15, try .parse("100"), baseline));
    try std.testing.expect(limits.suspect(15, try .parse("100.001"), baseline));
    try std.testing.expect(limits.suspect(16, null, null));
}
