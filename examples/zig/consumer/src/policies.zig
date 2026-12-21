//! Two host-defined policies in one session, using only the public Zig module.
const std = @import("std");
const caudex = @import("caudex");
const extensions = caudex.progression.extensions;
const model = caudex.planning.problem;

// Add a bonus repetition on success. Keep the base evaluator's other decisions.
fn advance(input: extensions.Input) extensions.Output {
    const next = input.evaluated.state.data;
    const target = if (input.evaluated.outcome == .success)
        @min(input.config.base.maximum, next.target +| 1)
    else
        next.target;
    return .{ .target = target, .working_sets = next.workingSets };
}

fn preferRows(input: model.RankingInput) i32 {
    return if (std.mem.eql(u8, input.exercise.id.bytes, "inverted-row")) input.config else 0;
}

pub fn run(allocator: std.mem.Allocator) !void {
    const push = try model.Id.parse("push-up");
    const lane = try model.Id.parse("push-lane");
    const reference = extensions.Reference{
        .id = try .parse("host.bonus-rep"),
        .version = 1,
        .config = .{ .base = .{ .family = .rep_increment, .mode = .bodyweight } },
    };
    const methods = try extensions.Registry.init(&.{.{
        .id = reference.id,
        .version = 1,
        .advance = advance,
    }});
    const ranker_id = try model.Id.parse("host.prefer-rows");
    const rankers = try model.RankerRegistry.init(&.{.{
        .id = ranker_id,
        .version = 1,
        .rank = preferRows,
    }});
    const options = caudex.planning.SolveOptions{
        .ranker = try rankers.resolve(.{ .id = ranker_id, .version = 1, .config = 10 }),
    };
    const first = try methods.bind(lane, push, reference, null);
    const selected = try verifyPlan(allocator, first.lane, options, 8);

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const proposal = try first.evaluate(arena.allocator(), .{
        .exercise_id = push,
        .sets = &.{.{
            .kind = try .parse("working"),
            .status = .completed,
            .actual_metrics = &.{.{
                .code = try .parse("repetitions"),
                .value = .{ .value = .{ .mantissa = 8, .scale = 0 }, .unit = .count },
            }},
        }},
    });
    // The host accepts only the push proposal. Persist data and re-resolve
    // both implementations before replaying the next prescription.
    const Record = struct { push_state: extensions.Accepted, ranker: model.RankingRef };
    const bytes = try std.json.Stringify.valueAlloc(arena.allocator(), Record{
        .push_state = proposal,
        .ranker = selected,
    }, .{});
    const saved = try std.json.parseFromSliceLeaky(Record, arena.allocator(), bytes, .{});
    const accepted = saved.push_state;
    const second = try methods.bind(lane, push, accepted.reference, accepted);
    _ = try verifyPlan(allocator, second.lane, .{
        .ranker = try rankers.resolve(saved.ranker),
    }, 10);
}

fn verifyPlan(
    allocator: std.mem.Allocator,
    push_lane: caudex.progression.Lane,
    options: caudex.planning.SolveOptions,
    expected_push_reps: i64,
) !model.RankingRef {
    const push = try model.Id.parse("push-up");
    const chin = try model.Id.parse("chin-up");
    const row = try model.Id.parse("inverted-row");
    const problem = caudex.planning.PlanningProblem{
        .origin = .{
            .definition_id = try .parse("bodyweight"),
            .definition_version = 1,
            .definition_fingerprint = "bodyweight-v1",
            .instance_id = try .parse("home"),
            .occurrence_id = try .parse("upper-1"),
            .block_id = try .parse("base"),
            .role_id = try .parse("upper"),
            .planning_state_revision = 1,
            .strategy = .adaptive_hypertrophy,
        },
        .as_of = try .parse("2026-08-10T12:00:00Z"),
        .catalog = .{ .exercises = &.{ .{ .id = push }, .{ .id = chin }, .{ .id = row } } },
        .slots = &.{
            .{ .id = try .parse("push"), .selection = .{ .fixed = push }, .progression = push_lane },
            .{
                .id = try .parse("pull"),
                .selection = .{ .adaptive = .{
                    .universe = .{ .allowlist = .{ .exercise_ids = &.{ chin, row } } },
                } },
                .progression = .{
                    .state_id = try .parse("pull-lane"),
                    .method = .{ .policy = .{ .config = .{
                        .family = .rep_target,
                        .mode = .bodyweight,
                        .target = 6,
                    } } },
                },
            },
        },
    };
    var workspace = try caudex.planning.Workspace.init(allocator, problem, options);
    defer workspace.deinit();
    var result = try caudex.session_composer.compose(allocator, problem, options, &workspace, .{});
    defer result.deinit();
    if (result != .successful) return error.ExpectedCompleteSession;
    const exercises = result.successful.prescription.recommendation.exercises;
    if (exercises.len != 2) return error.UnexpectedExerciseCount;
    for (exercises) |exercise| {
        const is_push = std.mem.eql(u8, exercise.exerciseId, push.bytes);
        if (!is_push and !std.mem.eql(u8, exercise.exerciseId, row.bytes))
            return error.UnexpectedSelection;
        const target = try caudex.load_math.parseMeasurement(exercise.sets[0].targetMetrics[0].value);
        if (target.unit != .count or target.value.mantissa != (if (is_push) expected_push_reps else 6))
            return error.UnexpectedRepetitions;
    }
    return result.successful.plan.planner.ranker orelse error.MissingRanker;
}
