//! Native, exercise-local progression rules. Keep executable code outside the
//! serializable lane and carry the exact rule alongside its accepted state.
const std = @import("std");
const policy = @import("policy.zig");
const training = @import("../training.zig");
const Id = training.Id;
const Lane = @import("root.zig").Lane;

pub const max_methods = 64;
pub const Config = struct { base: policy.Config, parameter: i32 = 0 };
pub const Reference = struct { id: Id, version: u32, config: Config };
pub const Accepted = struct {
    schema_version: u32 = 1,
    state_id: Id,
    reference: Reference,
    state: policy.State,
};
pub const Input = struct {
    config: Config,
    previous: ?policy.State,
    evaluated: policy.Evaluation,
};
pub const Output = struct { target: u16, working_sets: u8 };
pub const Implementation = struct {
    id: Id,
    version: u32,
    advance: *const fn (Input) Output,
    validate: ?*const fn (Config) bool = null,
};

/// The implementation table and all referenced bytes are borrowed and immutable.
pub const Registry = struct {
    methods: []const Implementation,

    pub fn init(methods: []const Implementation) !Registry {
        if (methods.len > max_methods) return error.LimitExceeded;
        for (methods, 0..) |method, i| {
            _ = Id.parse(method.id.bytes) catch return error.InvalidIdentity;
            if (method.version == 0) return error.InvalidIdentity;
            if (std.mem.startsWith(u8, method.id.bytes, "caudex.")) return error.DuplicateIdentity;
            for (methods[0..i]) |prior| {
                if (method.id.eql(prior.id) and method.version == prior.version)
                    return error.DuplicateIdentity;
            }
        }
        return .{ .methods = methods };
    }

    pub fn bind(self: Registry, state_id: Id, exercise_id: Id, reference: Reference, accepted: ?Accepted) !Binding {
        _ = Id.parse(state_id.bytes) catch return error.InvalidIdentity;
        _ = Id.parse(exercise_id.bytes) catch return error.InvalidIdentity;
        _ = Id.parse(reference.id.bytes) catch return error.InvalidIdentity;
        if (reference.version == 0) return error.InvalidIdentity;
        if (self.methods.len > max_methods) return error.LimitExceeded;
        var known = false;
        const method = for (self.methods) |item| {
            if (!item.id.eql(reference.id)) continue;
            known = true;
            if (item.version == reference.version) break item;
        } else return if (known) error.UnavailableVersion else error.UnknownMethod;
        const config = reference.config;
        try validateBase(config.base);
        if (method.validate) |validate| if (!validate(config)) return error.InvalidConfiguration;
        if (accepted) |old| {
            if (old.schema_version != 1 or !old.state_id.eql(state_id) or
                !old.reference.id.eql(reference.id) or old.reference.version != reference.version or
                old.reference.config.parameter != config.parameter or
                !std.mem.eql(u8, old.state.data.exerciseId, exercise_id.bytes))
                return error.IncompatibleState;
            validateBase(old.reference.config.base) catch return error.IncompatibleState;
            if (!std.meta.eql(old.reference.config.base, config.base)) return error.IncompatibleState;
            policy.validateState(config.base, old.state) catch return error.IncompatibleState;
        }
        return .{
            .lane = .{ .state_id = state_id, .method = .{ .policy = .{
                .config = config.base,
                .state = if (accepted) |old| old.state else null,
            } } },
            .exercise_id = exercise_id,
            .reference = reference,
            .implementation = method,
        };
    }
};

// The v1 transition owns only repetitions or set count. No load, equipment,
// technique, or movement changes can be smuggled into the proposal.
fn validateBase(base: policy.Config) !void {
    if (base.mode != .bodyweight or base.technique != null or
        (base.family != .rep_increment and base.family != .set_increment))
        return error.InvalidConfiguration;
    policy.validateConfig(base) catch return error.InvalidConfiguration;
}

pub const Binding = struct {
    lane: Lane,
    exercise_id: Id,
    reference: Reference,
    implementation: Implementation,

    /// Returns a proposal. State bytes borrow the evaluation arena and reference.
    pub fn evaluate(self: Binding, arena: std.mem.Allocator, exercise: training.CompletedExercise) !Accepted {
        if (!self.exercise_id.eql(exercise.exercise_id)) return error.IncompatibleState;
        if (exercise.sets.len > policy.max_sets) return error.LimitExceeded;
        const config = self.reference.config;
        const previous = self.lane.method.policy.state;
        const evaluated = try policy.evaluate(arena, config.base, previous, exercise);
        var state = evaluated.state;
        const working_sets = if (previous) |p| p.data.workingSets else config.base.workingSets;
        // Preserve evidence holds and temporary reductions imposed by the host.
        if (policy.setCount(config.base, previous) < working_sets) {
            state.data.target = if (previous) |p| p.data.target else config.base.target;
            state.data.workingSets = working_sets;
        } else if (evaluated.outcome == .success or evaluated.outcome == .failure) {
            const output = self.implementation.advance(.{
                .config = config,
                .previous = previous,
                .evaluated = evaluated,
            });
            state.data.target = output.target;
            state.data.workingSets = output.working_sets;
            policy.validateState(config.base, state) catch return error.InvalidPolicyOutput;
        }
        return .{ .state_id = self.lane.state_id, .reference = self.reference, .state = state };
    }
};

fn testRule(input: Input) Output {
    return .{ .target = @intCast(input.config.parameter), .working_sets = 1 };
}

test "native proposals replay by exact identity and reject incompatible state and output" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lane = try Id.parse("push");
    const exercise = training.CompletedExercise{
        .exercise_id = try .parse("pushup"),
        .sets = &.{.{ .kind = try .parse("working"), .status = .completed, .actual_metrics = &.{.{
            .code = try .parse("repetitions"),
            .value = .{ .value = .{ .mantissa = 8, .scale = 0 }, .unit = .count },
        }} }},
    };
    const method = Implementation{ .id = try .parse("host.wave"), .version = 1, .advance = testRule };
    try t.expectError(error.DuplicateIdentity, Registry.init(&.{ method, method }));
    const registry = try Registry.init(&.{method});
    var ref = Reference{ .id = method.id, .version = 1, .config = .{
        .base = .{ .family = .rep_increment, .mode = .bodyweight },
        .parameter = 11,
    } };
    const bound = try registry.bind(lane, exercise.exercise_id, ref, null);
    const proposal = try bound.evaluate(a, exercise);
    const bytes = try std.json.Stringify.valueAlloc(a, proposal, .{});
    var restored = try std.json.parseFromSliceLeaky(Accepted, a, bytes, .{});
    const replay = try registry.bind(lane, exercise.exercise_id, restored.reference, restored);
    try t.expectEqual(11, replay.lane.method.policy.state.?.data.target);
    const empty = try Registry.init(&.{});
    try t.expectError(error.UnknownMethod, empty.bind(lane, exercise.exercise_id, restored.reference, restored));
    restored.state.schemaVersion += 1;
    try t.expectError(error.IncompatibleState, registry.bind(lane, exercise.exercise_id, ref, restored));
    ref.version += 1;
    try t.expectError(error.UnavailableVersion, registry.bind(lane, exercise.exercise_id, ref, null));
    ref.version = 1;
    ref.config.parameter = 0;
    try t.expectError(error.IncompatibleState, registry.bind(lane, exercise.exercise_id, ref, proposal));
    const invalid = try registry.bind(lane, exercise.exercise_id, ref, null);
    try t.expectError(error.InvalidPolicyOutput, invalid.evaluate(a, exercise));
    var partial = exercise;
    partial.sets = &.{};
    try t.expectEqual(8, (try invalid.evaluate(a, partial)).state.data.target);
    ref.config.base.workingSets = 2;
    ref.config.base.setBudget = 1;
    const reduced = try registry.bind(lane, exercise.exercise_id, ref, null);
    const held = try reduced.evaluate(a, exercise);
    try t.expectEqual(8, held.state.data.target);
    try t.expectEqual(2, held.state.data.workingSets);
}

test "bounded registry supports distinct exact versions" {
    var methods: [max_methods + 1]Implementation = undefined;
    for (&methods, 1..) |*item, version| {
        item.* = .{ .id = try .parse("host.rule"), .version = @intCast(version), .advance = testRule };
    }
    _ = try Registry.init(methods[0 .. max_methods - 1]);
    _ = try Registry.init(methods[0..max_methods]);
    try std.testing.expectError(error.LimitExceeded, Registry.init(&methods));
}
