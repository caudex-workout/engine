//! Run from the repository root with
//! zig run --dep caudex -Mroot=examples/zig/adaptive.zig -Mcaudex=src/root.zig
const std = @import("std");
const caudex = @import("caudex");
const workflow = caudex.adaptive_workflow;

pub fn main(init: std.process.Init) !void {
    var arena = std.heap.ArenaAllocator.init(init.gpa);
    defer arena.deinit();
    const allocator = arena.allocator();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(init.io, "examples/browser/adaptive.json", allocator, .limited(workflow.max_bytes));
    const sample = try std.json.parseFromSliceLeaky(struct {
        evaluate: caudex.adaptation.Inputs,
        compose: workflow.ComposeRequest,
        workouts: []const caudex.training.CompletedWorkout,
        prescribed: []const caudex.volume.PrescribedWorkout,
    }, allocator, bytes, .{});
    var history = sample.compose.snapshot;
    history.history.workouts = sample.workouts;
    history.prescribed = sample.prescribed;
    const refs = try allocator.alloc(workflow.ExposureRef, sample.evaluate.exposures.len);
    for (refs, sample.evaluate.exposures) |*ref, event| {
        ref.* = .{
            .sequence = event.sequence,
            .window = event.window,
            .workout_id = event.workout_id,
            .performance = event.performance,
            .attribution = event.attribution,
            .feedback = event.feedback,
        };
    }
    const prepared = try workflow.execute(&arena, .{ .version = 1, .operation = .{ .prepare = .{
        .snapshot = history,
        .instance_id = sample.evaluate.instance_id,
        .window = sample.evaluate.window,
        .muscle_id = sample.evaluate.target.muscle_id,
        .exposures = refs,
    } } });
    const inputs = prepared.prepared;
    const proposal = try caudex.adaptation.evaluate(inputs);
    std.debug.print("{s} from {d} comparable exposures ({s})\n", .{ @tagName(proposal.decision), proposal.evidence.comparable, @tagName(proposal.reason) });
    for ([_]caudex.adaptation.Action{ .reject, .accept }) |action| {
        const state = try caudex.adaptation.resolve(inputs, proposal, .{ .action = action });
        var next = sample.compose;
        next.accepted = &.{state};
        next.prior_history = history.history;
        const result = try workflow.execute(&arena, .{ .version = 1, .operation = .{ .compose = next } });
        if (result != .session) {
            std.debug.print("{f}\n", .{std.json.fmt(result, .{})});
            return error.NoSession;
        }
        const work = result.session.realization orelse return error.MissingImpact;
        std.debug.print("{s}: {d} accessory sets, {d} credited millionths, {s}\n", .{ @tagName(action), work.actual_sets, work.achieved_credit, @tagName(work.binding) });
        if (work.actual_sets != @as(u8, if (action == .accept) 4 else 3)) return error.UnexpectedWork;
    }
}
