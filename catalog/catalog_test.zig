const std = @import("std");
const catalog = @import("caudex_exercise_catalog");

test "embedded catalog loads, searches, and projects deterministically" {
    const parsed = try catalog.load(std.testing.allocator);
    defer parsed.deinit();
    try std.testing.expectEqual(@as(usize, 873), parsed.value.records.len);
    try std.testing.expect(!parsed.value.mediaIncluded);
    try std.testing.expectEqualStrings("1489c44273ece313784ef6322a9953bc695d368ef0415743ab988396cb195c8c", parsed.value.fingerprint);
    var results: [10]*const catalog.Record = undefined;
    const found = try catalog.search(parsed.value.records, .{ .text = "incline dumbbell curl", .max_results = results.len }, &results);
    try std.testing.expect(found.len != 0);
    var equipment: [1][]const u8 = undefined;
    var muscles: [16]@import("caudex").canonical.MuscleContribution = undefined;
    const projected = try catalog.project(found[0].*, .{ .equipment_ids = &equipment, .muscle_contributions = &muscles });
    try std.testing.expectEqualStrings(found[0].id, projected.id);
    try std.testing.expect(projected.muscleContributions.len != 0);
    for (parsed.value.records) |record| {
        const item = try catalog.project(record, .{ .equipment_ids = &equipment, .muscle_contributions = &muscles });
        for (item.muscleContributions, 0..) |contribution, i| {
            for (item.muscleContributions[0..i]) |prior|
                try std.testing.expect(!std.mem.eql(u8, contribution.muscleId, prior.muscleId));
        }
        if (std.mem.eql(u8, record.upstreamId, "All_Fours_Quad_Stretch")) {
            try std.testing.expectEqual(1, record.secondaryMuscles.len);
            try std.testing.expectEqual(1, item.muscleContributions.len);
            try std.testing.expectEqual(.primary, item.muscleContributions[0].role);
        }
    }
    const knowledge = catalog.projectKnowledge(found[0].*);
    try std.testing.expect(knowledge == null or knowledge.?.evidence.len != 0);
    var enriched_results: [10]*const catalog.Record = undefined;
    const enriched = try catalog.search(parsed.value.records, .{ .family_id = "horizontal-press", .tracking_metric = "load", .max_results = enriched_results.len }, &enriched_results);
    try std.testing.expect(enriched.len != 0);
}

test "host overrides replace by stable ID and reject duplicates" {
    const source: catalog.SourceProvenance = .{ .dataset = "host", .upstreamRepository = "host", .upstreamCommit = "1", .upstreamId = "custom", .license = "host" };
    const base = [_]catalog.Record{.{ .id = "a", .upstreamId = "a", .name = "A", .source = source }};
    const overrides = [_]catalog.Record{.{ .id = "a", .upstreamId = "custom", .name = "Replacement", .source = source }};
    var output: [2]catalog.Record = undefined;
    const merged = try catalog.merge(&base, &overrides, &output);
    try std.testing.expectEqual(@as(usize, 1), merged.len);
    try std.testing.expectEqualStrings("Replacement", merged[0].name);
    try std.testing.expectError(error.DuplicateOverrideId, catalog.merge(&base, &.{ overrides[0], overrides[0] }, &output));
}

test {
    _ = @import("invariance_test.zig");
}

const content = catalog.content;
const cue: content.Resource = .{
    .exerciseId = "free-exercise-db:Bodyweight_Squat",
    .resourceId = "squat-cue",
    .version = "1",
    .locale = "und",
    .kind = .cues,
    .source = "Caudex example",
    .attribution = "Caudex contributors",
    .license = "MIT",
};

test "localized content round trips independently of the catalog" {
    var localized = cue;
    localized.locale = "fr";
    localized.resourceId = "squat-fr";
    var custom = cue;
    custom.exerciseId = "host:tempo-squat";
    var translation = localized;
    translation.exerciseId = custom.exerciseId;
    const manifest: content.Manifest = .{
        .schemaVersion = 1,
        .resources = &.{ cue, localized, custom, translation },
    };
    var out: [2048]u8 = undefined;
    try std.testing.expectError(error.OutputLimitReached, manifest.encode(out[0..8]));
    const restored = try content.decode(std.testing.allocator, try manifest.encode(&out));
    defer restored.deinit();
    @memset(&out, 0);
    try std.testing.expectEqualDeep(manifest, restored.value);
    for ([_][]const u8{ cue.exerciseId, custom.exerciseId }) |id| {
        const french = (try restored.value.resolve(id, .cues, "FR-Latn-CA")) orelse return error.MissingCatalogResource;
        try std.testing.expectEqualStrings("squat-fr", french.resourceId);
        const fallback = (try restored.value.resolve(id, .cues, "de")) orelse return error.MissingCatalogResource;
        try std.testing.expectEqualStrings(cue.resourceId, fallback.resourceId);
        try std.testing.expect(try restored.value.resolve(id, .video, "fr") == null);
    }
}

test "reject conflicting mappings and malformed references" {
    var entries = [_]content.Resource{ cue, cue };
    const manifest: content.Manifest = .{ .schemaVersion = 1, .resources = &entries };
    entries[1].locale = "UND";
    entries[1].resourceId = "other";
    try std.testing.expectError(error.AmbiguousMapping, manifest.validate());
    entries[1] = cue;
    entries[1].version = "2";
    entries[1].locale = "fr";
    try std.testing.expectError(error.AmbiguousVersion, manifest.validate());
    entries[1].locale = "fr_CA";
    try std.testing.expectError(error.InvalidLocale, manifest.validate());
    entries[1].license = "";
    try std.testing.expectError(error.InvalidReference, manifest.validate());
    for ([_][]const u8{
        \\{"schemaVersion":"1","resources":[]}
        ,
        \\{"schemaVersion":1,"resources":[],"extra":true}
        ,
        \\{"schemaVersion":1,"resources":[{"kind":2}]}
        ,
        \\{"schemaVersion":1,"resources":[],"resources":[]}
        ,
    }) |input| try std.testing.expectError(error.MalformedJson, content.decode(std.testing.allocator, input));
}

test "manifest bounds preserve canonical exercise IDs and reject excess resources" {
    var entries: [content.max_resources + 1]content.Resource = undefined;
    var ids: [entries.len][200]u8 = undefined;
    for (&entries, &ids, 0..) |*item, *id, i| {
        @memset(id, 'a');
        _ = try std.fmt.bufPrint(id, "{d}", .{i});
        item.* = cue;
        item.exerciseId = id;
        item.version = "v" ** 128;
        item.source = "é" ** 256;
        item.locale = "en-abcdefgh-abcdefgh-abcdefgh-abcde";
    }
    var manifest: content.Manifest = .{ .schemaVersion = 1, .resources = &entries };
    try std.testing.expectError(error.TooManyResources, manifest.validate());
    manifest.resources = entries[0..content.max_resources];
    try manifest.validate();
    manifest.resources = entries[0 .. content.max_resources - 1];
    try manifest.validate();
    entries[0].exerciseId = "a" ** 201;
    try std.testing.expectError(error.InvalidReference, manifest.validate());
    entries[0].exerciseId = "a" ** 199;
    entries[0].version = "v" ** 129;
    try std.testing.expectError(error.InvalidReference, manifest.validate());
    entries[0].version = "v" ** 127;
    entries[0].resourceId = "distinct";
    entries[0].source = "a" ** 513;
    try std.testing.expectError(error.InvalidReference, manifest.validate());
    entries[0].source = "a" ** 511;
    entries[0].locale = "en-abcdefgh-abcdefgh-abcdefgh-abcdef";
    try std.testing.expectError(error.InvalidLocale, manifest.validate());
    entries[0].locale = "en-abcdefgh-abcdefgh-abcdefgh-abcd";
    try manifest.validate();
}

test "wire kinds must be names even when a numeric string is a valid Zig enum tag" {
    const invalid =
        \\{"schemaVersion":1,"resources":[{"kind":"0","exerciseId":"row",
        \\"resourceId":"a","version":"1","locale":"en","source":"host",
        \\"license":"MIT","attribution":"Author"}]}
    ;
    try std.testing.expectError(error.MalformedJson, content.decode(std.testing.allocator, invalid));
}

test "inventory search requires one complete configuration and filters descriptive modalities" {
    const Id = @import("caudex").training.Id;
    const bar: Id = .{ .bytes = "bar" };
    const bench: Id = .{ .bytes = "bench" };
    const db: Id = .{ .bytes = "db" };
    const support: Id = .{ .bytes = "support" };
    const records = [_]catalog.Record{.{
        .id = "custom",
        .upstreamId = "custom",
        .name = "Custom press",
        .source = .{ .dataset = "host", .upstreamRepository = "host", .upstreamCommit = "1", .upstreamId = "custom", .license = "host" },
        .knowledge = .{
            .equipmentConfigurations = &.{ &.{ "bar", "bench" }, &.{ "db", "support" } },
            .modalities = &.{ "strength", "power" },
        },
    }};
    var result: [1]*const catalog.Record = undefined;
    var variant = records[0];
    variant.knowledge.?.progressionCapabilities = .{ .externalLoad = true, .duration = false };
    try std.testing.expect(catalog.supportsProgressionCapability(variant, "externalLoad"));
    for ([_][]const u8{ "duration", "distance", "ExternalLoad" }) |flag| {
        try std.testing.expect(!catalog.supportsProgressionCapability(variant, flag));
    }
    variant.knowledge = null;
    try std.testing.expect(!catalog.supportsProgressionCapability(variant, "externalLoad"));
    const unknown = try catalog.search(&.{variant}, .{
        .max_results = 1,
        .available_equipment_ids = &.{bar},
    }, &result);
    try std.testing.expectEqual(0, unknown.len);
    // The generic engine treats absent requirements as unconstrained.
    try std.testing.expect(@import("caudex").exercise_knowledge.requiredEquipmentSatisfied(
        .{ .id = .{ .bytes = variant.id } },
        &.{bar},
    ));

    try std.testing.expectEqual(0, (try catalog.search(&records, .{ .max_results = 0, .modality = "power" }, &.{})).len);
    var query: catalog.SearchQuery = .{ .max_results = 1, .modality = "power" };
    for ([_][]const Id{ &.{ bar, bench }, &.{ db, support }, &.{bar}, &.{ bar, support } }, 0..) |inventory, i| {
        query.available_equipment_ids = inventory;
        try std.testing.expectEqual(i < 2, (try catalog.search(&records, query, &result)).len == 1);
        query.equipment_id = "bench";
        try std.testing.expectEqual(i == 0, (try catalog.search(&records, query, &result)).len == 1);
        query.equipment_id = null;
    }
}
