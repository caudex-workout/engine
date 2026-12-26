const std = @import("std");
const caudex = @import("caudex");
const catalog = @import("caudex_exercise_catalog");
const workflow = caudex.adaptive_workflow;
const policy = caudex.progression.policy;
const id = caudex.training.Id.parse;

fn replay(arena: *std.heap.ArenaAllocator, record: catalog.Record) ![]const u8 {
    const t = std.testing;
    const projected = try catalog.project(record, .{
        .equipment_ids = &.{},
        .muscle_contributions = &.{},
    });
    const lift = try id(projected.id);
    const result = try workflow.execute(arena, .{ .version = 1, .operation = .{ .compose = .{
        .origin = .{
            .definition_id = try id("program"),
            .definition_version = 1,
            .definition_fingerprint = "fixture",
            .instance_id = try id("instance"),
            .occurrence_id = try id("today"),
            .block_id = try id("block"),
            .role_id = try id("full"),
            .planning_state_revision = 1,
        },
        .window = 1,
        .slots = &.{.{
            .id = try id("main"),
            .selection = .{ .adaptive = .{ .preferred = .{ .exercise_ids = &.{lift} } } },
            .progression = .{
                .state_id = try id("lane"),
                .method = .{ .policy = .{ .config = .{
                    .family = .load_increment,
                    .initialLoad = .{ .amount = "40", .unit = "kg" },
                    .loadIncrement = .{ .amount = "2", .unit = "kg" },
                } } },
            },
        }},
        .snapshot = .{
            .as_of = try .parse("2026-01-01T12:00:00Z"),
            .catalog = .{ .exercises = &.{
                .{ .id = lift, .name = projected.name, .knowledge = projected.knowledge },
                .{ .id = try id("alternative") },
            } },
        },
    } } });
    const slot = result.session.plan.slots[0];
    const config = slot.progression.method.policy.config;
    const measurement = caudex.load_math.parseMeasurement;
    const evaluation = try policy.evaluate(arena.allocator(), config, null, .{
        .exercise_id = slot.exercise_id,
        .sets = &.{.{
            .kind = try id("working"),
            .status = .completed,
            .actual_metrics = &.{
                .{ .code = try id("repetitions"), .value = try measurement(.{
                    .amount = "8",
                    .unit = "count",
                }) },
                .{ .code = try id("load"), .value = try measurement(.{
                    .amount = "40",
                    .unit = "kg",
                }) },
            },
        }},
    });
    try t.expectEqualStrings(record.id, slot.exercise_id.bytes);
    try t.expectEqual(2, slot.selection_source.optimized.eligible_candidate_count);
    try t.expectEqualStrings("alternative", slot.alternatives[0].exercise_id.bytes);
    try t.expectEqualStrings("42", evaluation.state.data.load.?.amount);
    // Include the problem fingerprint, ranked alternatives, prescription and proposed state.
    return std.json.Stringify.valueAlloc(arena.allocator(), .{
        .session = result.session,
        .evaluation = evaluation,
    }, .{});
}

test "changing video references and locale preserves ranking, progression and full replay" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const record = catalog.Record{
        .id = "host:row",
        .name = "Row",
        .upstreamId = "row",
        .source = .{
            .dataset = "host",
            .upstreamRepository = "host",
            .upstreamCommit = "1",
            .upstreamId = "row",
            .license = "MIT",
        },
    };
    const baseline = try replay(&arena, record);

    const locales = [_][]const u8{ "en", "en", "fr" };
    const videos = [_][]const u8{ "video-a", "video-b", "video-b" };
    for (locales, videos) |locale, video| {
        const manifest = catalog.content.Manifest{ .schemaVersion = 1, .resources = &.{.{
            .exerciseId = record.id,
            .resourceId = video,
            .version = "1",
            .locale = locale,
            .kind = .video,
            .source = "host",
            .license = "MIT",
            .attribution = "Example author",
        }} };
        const resolved = (try manifest.resolve(record.id, .video, locale)) orelse return error.MissingCatalogResource;
        try t.expectEqualStrings(video, resolved.resourceId);
        try t.expectEqualStrings(locale, resolved.locale);
        const restored = try replay(&arena, record);
        try t.expectEqualStrings(baseline, restored);

        var competing = resolved;
        competing.resourceId = "video-c";
        const ambiguous = catalog.content.Manifest{
            .schemaVersion = 1,
            .resources = &.{ resolved, competing },
        };
        try t.expectError(error.AmbiguousMapping, ambiguous.resolve(record.id, .video, locale));
        try t.expectEqualStrings(baseline, try replay(&arena, record));
    }
}
