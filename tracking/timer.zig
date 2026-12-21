//! Host-owned timers. Supply nondecreasing milliseconds from the same timebase
//! across restoration. The host schedules ticks and retains each returned state.

const std = @import("std");

pub const Kind = enum { rest, countdown, stopwatch };
pub const Event = enum { tick, pause, @"resume" };
pub const Status = enum { running, paused, completed };
pub const Error = error{ InvalidDuration, InvalidState, BackwardsTime };

/// Persist all fields together. Only running time contributes to elapsed_ms.
pub const State = struct {
    kind: Kind,
    duration_ms: ?u64,
    elapsed_ms: u64,
    last_ms: u64,
    status: Status,

    /// Stopwatches have no deadline. Timed intervals stop at zero remaining.
    pub fn remainingMs(self: State) ?u64 {
        const duration = self.duration_ms orelse return null;
        return duration -| self.elapsed_ms;
    }

    fn validate(self: State) Error!void {
        // A timer cannot have accumulated more time than the entire timebase.
        if (self.elapsed_ms > self.last_ms) return error.InvalidState;
        switch (self.kind) {
            .rest, .countdown => {
                const duration = self.duration_ms orelse return error.InvalidDuration;
                if (duration == 0) return error.InvalidDuration;
                if (self.elapsed_ms > duration or
                    (self.elapsed_ms == duration) != (self.status == .completed))
                    return error.InvalidState;
            },
            .stopwatch => {
                if (self.duration_ms != null) return error.InvalidDuration;
                if (self.status == .completed) return error.InvalidState;
            },
        }
    }
};

pub const Result = struct {
    state: State,
    /// True only on the transition to completed. Replaying the same input
    /// produces the same result, so accept the state before notifying.
    completed_now: bool,
};

/// Rest and countdown require a positive duration. Pass null for a stopwatch.
pub fn start(kind: Kind, duration_ms: ?u64, now_ms: u64) Error!State {
    const state: State = .{
        .kind = kind,
        .duration_ms = duration_ms,
        .elapsed_ms = 0,
        .last_ms = now_ms,
        .status = .running,
    };
    try state.validate();
    return state;
}

/// Settle running time before handling the event. Expiration takes precedence
/// over pause. Repeated pause/resume requests leave the requested mode in place.
/// Completed timers remain completed. Every accepted event advances last_ms.
pub fn advance(state: State, event: Event, now_ms: u64) Error!Result {
    try state.validate();
    if (now_ms < state.last_ms) return error.BackwardsTime;

    var next = state;
    next.last_ms = now_ms;
    if (state.status == .running) {
        // elapsed_ms <= last_ms, so the sum is at most now_ms.
        next.elapsed_ms += now_ms - state.last_ms;
        if (state.duration_ms) |duration| {
            if (next.elapsed_ms >= duration) {
                next.elapsed_ms = duration;
                next.status = .completed;
                return .{ .state = next, .completed_now = true };
            }
        }
    }
    if (next.status != .completed) {
        switch (event) {
            .tick => {},
            .pause => next.status = .paused,
            .@"resume" => next.status = .running,
        }
    }
    return .{ .state = next, .completed_now = false };
}

test "paused rest survives serialization and completes once on a late tick" {
    const t = std.testing;
    const initial = try start(.rest, 1000, 100);
    const paused = (try advance(initial, .pause, 400)).state;
    const bytes = try std.json.Stringify.valueAlloc(t.allocator, paused, .{});
    defer t.allocator.free(bytes);
    const restored = try std.json.parseFromSlice(State, t.allocator, bytes, .{});
    defer restored.deinit();

    const waiting = try advance(restored.value, .pause, 2000);
    try t.expectEqual(Status.paused, waiting.state.status);
    try t.expectEqual(700, waiting.state.remainingMs().?);
    try t.expect(!waiting.completed_now);
    try t.expectError(error.BackwardsTime, advance(waiting.state, .@"resume", 1999));
    const resumed = (try advance(waiting.state, .@"resume", 2000)).state;
    const running = (try advance(resumed, .@"resume", 2699)).state;
    try t.expectEqual(1, running.remainingMs().?);
    const done = try advance(running, .tick, 3000);
    try t.expect(done.completed_now);
    try t.expectEqual(1000, done.state.elapsed_ms);
    try t.expectEqual(0, done.state.remainingMs().?);
    for ([_]Event{ .tick, .@"resume", .pause }) |event| {
        const repeated = try advance(done.state, event, 3000);
        try t.expect(!repeated.completed_now);
        try t.expectEqualDeep(done.state, repeated.state);
    }
}

test "countdown expires before a simultaneous pause and stopwatch excludes pauses" {
    const t = std.testing;
    const max = std.math.maxInt(u64);
    const countdown = try start(.countdown, 1, max - 1);
    try t.expect((try advance(countdown, .pause, max)).completed_now);
    const watch = try start(.stopwatch, null, 0);
    const paused = (try advance(watch, .pause, 10)).state;
    const resumed = (try advance(paused, .@"resume", 30)).state;
    const reading = try advance(resumed, .tick, max);
    try t.expectEqual(max - 20, reading.state.elapsed_ms);
    try t.expectEqual(null, reading.state.remainingMs());
    try t.expect(!reading.completed_now);
}

test "invalid durations and inconsistent restored timers fail before arithmetic" {
    const t = std.testing;
    try t.expectError(error.InvalidDuration, start(.rest, 0, 0));
    try t.expectError(error.InvalidDuration, start(.countdown, null, 0));
    try t.expectError(error.InvalidDuration, start(.stopwatch, 1, 0));
    var state = try start(.rest, 10, 10);
    state.elapsed_ms = 10;
    try t.expectError(error.InvalidState, advance(state, .tick, 10));
    state.elapsed_ms = 0;
    state.status = .completed;
    try t.expectError(error.InvalidState, advance(state, .@"resume", 10));
    var watch = try start(.stopwatch, null, 0);
    watch.elapsed_ms = 1;
    try t.expectError(error.InvalidState, advance(watch, .tick, std.math.maxInt(u64)));
}
