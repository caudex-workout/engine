const std = @import("std");
const caudex = @import("caudex");
const assets = @import("repository_test_assets");

test "public root exports are intentional" {
    const declarations = std.meta.declarations(caudex);

    try std.testing.expectEqual(@as(usize, 29), declarations.len);
    try std.testing.expectEqualStrings("canonical", declarations[0].name);
    try std.testing.expectEqualStrings("canonical_json", declarations[1].name);
    try std.testing.expectEqualStrings("athlete_profile", declarations[2].name);
    try std.testing.expectEqualStrings("diagnostics", declarations[3].name);
    try std.testing.expectEqualStrings("discovery", declarations[4].name);
    try std.testing.expectEqualStrings("double_progression", declarations[5].name);
    try std.testing.expectEqualStrings("duration", declarations[6].name);
    try std.testing.expectEqualStrings("engine", declarations[7].name);
    try std.testing.expectEqualStrings("exercise_knowledge", declarations[8].name);
    try std.testing.expectEqualStrings("exercise_selection", declarations[9].name);
    try std.testing.expectEqualStrings("filtering", declarations[10].name);
    try std.testing.expectEqualStrings("history", declarations[11].name);
    try std.testing.expectEqualStrings("load_math", declarations[12].name);
    try std.testing.expectEqualStrings("methodology", declarations[13].name);
    try std.testing.expectEqualStrings("ordering", declarations[14].name);
    try std.testing.expectEqualStrings("planning", declarations[15].name);
    try std.testing.expectEqualStrings("primitives", declarations[16].name);
    try std.testing.expectEqualStrings("programming", declarations[17].name);
    try std.testing.expectEqualStrings("program_planning", declarations[18].name);
    try std.testing.expectEqualStrings("recovery", declarations[19].name);
    try std.testing.expectEqualStrings("session_composer", declarations[20].name);
    try std.testing.expectEqualStrings("rpe_top_set_backoff", declarations[21].name);
    try std.testing.expectEqualStrings("training", declarations[22].name);
    try std.testing.expectEqualStrings("volume", declarations[23].name);
    try std.testing.expectEqualStrings("progression", declarations[24].name);
    try std.testing.expectEqualStrings("programs", declarations[25].name);
    try std.testing.expectEqualStrings("adaptation", declarations[26].name);
    try std.testing.expectEqualStrings("adaptive_workflow", declarations[27].name);
    try std.testing.expectEqualStrings("bounds", declarations[28].name);
}

test "core source has no forbidden effect or dependency imports" {
    const sources = .{
        assets.src_root,                 assets.src_athlete_profile,     assets.src_canonical,             assets.src_canonical_json,      assets.src_diagnostics,
        assets.src_discovery,            assets.src_double_progression,  assets.src_duration,              assets.src_engine,              assets.src_exercise_knowledge,
        assets.src_exercise_selection,   assets.src_filtering,           assets.src_history,               assets.src_load_math,           assets.src_methodology,
        assets.src_ordering,             assets.src_primitives,          assets.src_program_planning,      assets.src_session_composer,    assets.src_rpe_top_set_backoff,
        assets.src_training,             assets.src_adaptation,          assets.src_adaptive_workflow,     assets.src_recovery,            assets.src_planning_root,
        assets.src_planning_problem,     assets.src_planning_build,      assets.src_planning_solver,       assets.src_programs_root,       assets.src_programs_intent,
        assets.src_programs_hypertrophy, assets.src_programs_definition, assets.src_programs_lifecycle,    assets.src_programs_mesocycle,  assets.src_progression_root,
        assets.src_analytics,            assets.src_analytics_window,    assets.src_analytics_occurrences, assets.src_analytics_snapshots, assets.src_progression_policy,
        assets.src_capability,           assets.src_programs_schedule,   assets.src_plateaus,              assets.src_preferences,         assets.src_preference_ranking,
        assets.src_program_compiler,     assets.src_author_schedule,     assets.src_goal_translation,      assets.src_goals,               assets.src_adaptive_session,
        assets.src_equipment,            assets.src_scenarios,           assets.src_trace,                 assets.src_trace_volume,        assets.src_catalog,
        assets.src_library,              assets.src_bounds,              assets.src_evidence,
    };
    const forbidden = .{
        "std.fs",
        "std.net",
        "std.http",
        "std.process",
        "std.posix",
        "linkLibC",
        "linkSystemLibrary",
        "parseFloat",
        "f32",
        "f64",
        "sqlite",
        "@import(\"persistence",
        "adapters/persistence",
        "@caudex-workout/persistence",
        "zig-cats",
    };

    inline for (sources) |source| {
        inline for (forbidden) |needle| {
            try std.testing.expect(std.mem.indexOf(u8, source, needle) == null);
        }
    }
}

test "core npm package has no persistence adapter dependency" {
    const manifest = assets.manifest;
    try std.testing.expect(
        std.mem.indexOf(u8, manifest, "@caudex-workout/persistence") == null,
    );
    try std.testing.expect(
        std.mem.indexOf(u8, manifest, "indexeddb") == null,
    );
    try std.testing.expect(
        std.mem.indexOf(u8, manifest, "sqlite") == null,
    );
}
