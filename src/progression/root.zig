//! Exercise-local prescription and evaluation capabilities.

const primitives = @import("../primitives.zig");
const exercise_knowledge = @import("../exercise_knowledge.zig");

pub const double_progression = @import("../double_progression.zig");
pub const rpe_top_set_backoff = @import("../rpe_top_set_backoff.zig");

pub const policy = @import("policy.zig");
pub const extensions = @import("extensions.zig");
pub const evidence = @import("evidence.zig");
pub const capability = @import("../capability.zig");

pub const Method = union(enum) {
    policy: struct { config: policy.Config, state: ?policy.State = null },
    double_progression: DoubleProgression,
    rpe_top_set_backoff: RpeTopSetBackoff,

    pub const DoubleProgression = struct {
        config: double_progression.Config,
        state: ?double_progression.State = null,
    };
    pub const RpeTopSetBackoff = struct {
        config: rpe_top_set_backoff.Config,
        state: ?rpe_top_set_backoff.State = null,
    };

    pub fn validate(self: Method, max_exercises: usize) !void {
        var issues = @import("../diagnostics.zig").IssueWriter.init(&.{});
        switch (self) {
            .policy => |method| {
                policy.validateConfig(method.config) catch
                    return error.InvalidProgressionConfig;
                if (method.state) |state| {
                    policy.validateState(method.config, state) catch
                        return error.InvalidProgressionState;
                }
            },
            inline else => |method, tag| {
                const methodology = if (tag == .double_progression) double_progression else rpe_top_set_backoff;
                if (tag == .double_progression and
                    method.config.exerciseOverrides.len > max_exercises)
                    return error.TooManyOverrides;
                methodology.validateConfig(method.config, &issues) catch
                    return error.InvalidProgressionConfig;
                if (method.state) |state| {
                    if (state.data.exercises.len > max_exercises)
                        return error.TooManyStateExercises;
                    methodology.validateState(method.config, state, &issues) catch
                        return error.InvalidProgressionState;
                }
            },
        }
    }

    pub fn id(self: Method) []const u8 {
        return switch (self) {
            .policy => policy.methodology_id,
            .double_progression => double_progression.methodology_id,
            .rpe_top_set_backoff => rpe_top_set_backoff.methodology_id,
        };
    }

    pub fn compatibility(self: Method, exercise: @import("../training.zig").Exercise) exercise_knowledge.Compatibility {
        return switch (self) {
            .policy => |p| exercise_knowledge.policyCompatibility(exercise, p.config),
            else => exercise_knowledge.progressionCompatibility(exercise, self.requirement()),
        };
    }

    pub fn requirement(self: Method) exercise_knowledge.ProgressionRequirement {
        return switch (self) {
            .policy => |p| exercise_knowledge.policyRequirement(p.config),
            .double_progression, .rpe_top_set_backoff => .externally_loadable_repetitions,
        };
    }
};

pub const Lane = struct {
    state_id: primitives.Id,
    method: Method,

    /// Explicitly start fresh when replacing a movement or policy on this lane.
    pub fn reset(self: Lane, replacement: Method) Lane {
        var method = replacement;
        switch (method) {
            inline else => |*value| value.state = null,
        }
        return .{ .state_id = self.state_id, .method = method };
    }
};
