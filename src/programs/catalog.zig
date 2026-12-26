//! Immutable v1 program descriptions and example exercise facts. A recipe names
//! movement families. The library binds them to one equipment profile per run.
const std = @import("std");
const training = @import("../training.zig");
const canonical = @import("../canonical.zig");
const Id = training.Id;

pub const Preset = enum {
    full_body_2,
    full_body_3,
    full_body_4,
    upper_lower,
    push_pull_legs,
    hypertrophy_specialization,
    adaptive_hypertrophy,
    rolling_recovered,
    novice_linear,
    intermediate_strength_hypertrophy,
    powerlifting,
};
pub const Equipment = enum { barbell, dumbbell, home_gym, machine, travel };
pub const Override = enum { equipment, accessory, minutes };
pub const Movement = enum {
    squat,
    bench,
    deadlift,
    press,
    row,
    lunge,
    curl,
    extension,
    calf,
    fly,
    lateral_raise,
    pulldown,
};
pub const Role = struct {
    id: []const u8,
    movements: []const Movement,
};

pub const Entry = struct {
    id: Preset,
    version: u32 = 1,
    name: []const u8,
    applicability: []const u8,
    trade_off: []const u8,
    equipment: []const Equipment = std.enums.values(Equipment),
    minimum_history: u16 = 0,
    default_equipment: Equipment = .barbell,
    default_minutes: u16,
    sessions_per_week: u8,
    rotation_length: u8,
    scheduled_deload_microcycle: ?u32 = null,
    primary_muscle: ?[]const u8 = null,
    primary_sets: u8,
    primary_reps: u16,
    accessory_sets: u8 = 2,
    accessory_reps: u16 = 12,
    overrides: []const Override = std.enums.values(Override),
};

pub const entries = [_]Entry{
    .{
        .id = .full_body_2,
        .name = "Full body twice weekly",
        .applicability = "Two sessions with a leg movement, a press and a pull each day.",
        .trade_off = "Longer sessions spread the work across fewer visits.",
        .sessions_per_week = 2,
        .rotation_length = 2,
        .default_minutes = 60,
        .primary_sets = 4,
        .primary_reps = 8,
    },
    .{
        .id = .full_body_3,
        .name = "Full body three times weekly",
        .applicability = "Three visits alternating squat, hinge and press emphasis.",
        .trade_off = "Frequent practice leaves fewer days between exposures.",
        .sessions_per_week = 3,
        .rotation_length = 3,
        .default_minutes = 55,
        .primary_sets = 3,
        .primary_reps = 8,
    },
    .{
        .id = .full_body_4,
        .name = "Full body four times weekly",
        .applicability = "Four shorter visits with rotating upper and lower priorities.",
        .trade_off = "Smaller doses per visit require a more frequent schedule.",
        .sessions_per_week = 4,
        .rotation_length = 4,
        .default_minutes = 45,
        .primary_sets = 2,
        .primary_reps = 8,
    },
    .{
        .id = .upper_lower,
        .name = "Upper and lower",
        .applicability = "Four visits with two exposures per region.",
        .trade_off = "Each visit concentrates work on one region.",
        .sessions_per_week = 4,
        .rotation_length = 4,
        .default_minutes = 50,
        .primary_sets = 3,
        .primary_reps = 8,
    },
    .{
        .id = .push_pull_legs,
        .name = "Push, pull and legs",
        .applicability = "A three-session rotation organized by movement pattern.",
        .trade_off = "Each pattern gets one dedicated session per rotation.",
        .sessions_per_week = 3,
        .rotation_length = 3,
        .default_minutes = 50,
        .primary_sets = 4,
        .primary_reps = 8,
    },
    .{
        .id = .hypertrophy_specialization,
        .name = "Chest specialization",
        .applicability = "Two pressing exposures around a lower-body session, then a deload in rotation four.",
        .trade_off = "Extra chest work leaves fewer opportunities for other regions.",
        .sessions_per_week = 3,
        .rotation_length = 3,
        .default_minutes = 60,
        .primary_sets = 4,
        .primary_reps = 10,
        .accessory_sets = 3,
        .scheduled_deload_microcycle = 3,
        .primary_muscle = "chest",
    },
    .{
        .id = .adaptive_hypertrophy,
        .name = "Feedback-adaptive hypertrophy",
        .applicability = "Use feedback and accepted volume targets to adjust training.",
        .trade_off = "Adjustments depend on consistent exposure records and host acceptance.",
        .sessions_per_week = 3,
        .rotation_length = 3,
        .default_minutes = 55,
        .primary_sets = 4,
        .primary_reps = 10,
        .accessory_sets = 3,
    },
    .{
        .id = .rolling_recovered,
        .name = "Rolling recovered muscles",
        .applicability = "Flexible training dates with readiness-based muscle selection.",
        .trade_off = "Less predictable ordering can defer a fatigued region.",
        .sessions_per_week = 3,
        .rotation_length = 3,
        .default_minutes = 50,
        .primary_sets = 3,
        .primary_reps = 10,
    },
    .{
        .id = .novice_linear,
        .name = "Novice linear progression",
        .applicability = "Practice a small set of lifts on alternating full-body days.",
        .trade_off = "Frequent progression opportunities come with less exercise variety.",
        .sessions_per_week = 3,
        .rotation_length = 2,
        .default_minutes = 55,
        .primary_sets = 3,
        .primary_reps = 5,
        .accessory_reps = 10,
    },
    .{
        .id = .intermediate_strength_hypertrophy,
        .name = "Intermediate strength and hypertrophy",
        .applicability = "Lifters with a logged workout who want heavy practice and higher-rep assistance.",
        .trade_off = "Four weekly sessions split time between two objectives.",
        .sessions_per_week = 4,
        .rotation_length = 4,
        .default_minutes = 60,
        .minimum_history = 1,
        .primary_sets = 4,
        .primary_reps = 5,
        .accessory_sets = 3,
        .accessory_reps = 10,
    },
    .{
        .id = .powerlifting,
        .name = "Powerlifting practice",
        .applicability = "Barbell squat, bench press and deadlift practice with a rack and bench.",
        .trade_off = "Specificity limits equipment substitutions and accessory volume.",
        .sessions_per_week = 3,
        .rotation_length = 3,
        .default_minutes = 65,
        .equipment = &.{ .barbell, .home_gym },
        .primary_sets = 5,
        .primary_reps = 3,
        .accessory_reps = 8,
    },
};

pub fn lookup(id: Preset) Entry {
    return entries[@intFromEnum(id)];
}

const full = [_]Role{
    .{ .id = "squat-day", .movements = &.{ .squat, .bench, .row, .curl } },
    .{ .id = "hinge-day", .movements = &.{ .deadlift, .press, .pulldown, .calf } },
    .{ .id = "press-day", .movements = &.{ .bench, .lunge, .row, .extension } },
    .{ .id = "row-day", .movements = &.{ .row, .press, .squat, .lateral_raise } },
};
const split = [_]Role{
    .{ .id = "push", .movements = &.{ .bench, .press, .extension } },
    .{ .id = "pull", .movements = &.{ .row, .pulldown, .curl } },
    .{ .id = "legs", .movements = &.{ .squat, .deadlift, .calf } },
};

pub fn roles(id: Preset) []const Role {
    return switch (id) {
        .full_body_2, .novice_linear => full[0..2],
        .full_body_3 => full[0..3],
        .full_body_4 => &full,
        .push_pull_legs, .rolling_recovered, .adaptive_hypertrophy => &split,
        .upper_lower, .intermediate_strength_hypertrophy => &.{
            .{ .id = "upper-a", .movements = &.{ .bench, .row, .extension } },
            .{ .id = "lower-a", .movements = &.{ .squat, .lunge, .calf } },
            .{ .id = "upper-b", .movements = &.{ .press, .pulldown, .curl } },
            .{ .id = "lower-b", .movements = &.{ .deadlift, .squat, .lunge } },
        },
        .hypertrophy_specialization => &.{
            .{ .id = "bench-focus", .movements = &.{ .bench, .row, .fly } },
            split[2],
            .{ .id = "bench-volume", .movements = &.{ .bench, .pulldown, .extension } },
        },
        .powerlifting => &.{
            .{ .id = "squat", .movements = &.{ .squat, .bench, .lunge } },
            .{ .id = "bench", .movements = &.{ .bench, .row, .extension } },
            .{ .id = "deadlift", .movements = &.{ .deadlift, .squat, .curl } },
        },
    };
}

pub fn muscle(movement: Movement) []const u8 {
    return switch (movement) {
        .squat, .lunge => "quads",
        .bench, .fly => "chest",
        .deadlift => "hamstrings",
        .press, .lateral_raise => "shoulders",
        .row, .pulldown => "back",
        .curl => "biceps",
        .extension => "triceps",
        .calf => "calves",
    };
}

fn fixedId(comptime bytes: []const u8) Id {
    return comptime Id.parse(bytes) catch unreachable;
}

const barbell_kit = [_]Id{ fixedId("barbell"), fixedId("plates"), fixedId("rack"), fixedId("bench") };
const home_kit = barbell_kit ++ [_]Id{fixedId("dumbbell")};

pub fn equipmentIds(equipment: Equipment) []const Id {
    return switch (equipment) {
        .barbell => &barbell_kit,
        .home_gym => &home_kit,
        .machine => comptime &.{fixedId("machine")},
        .dumbbell => comptime &.{fixedId("dumbbell")},
        .travel => &.{},
    };
}

// Each row uses the same movement order. The home kit preserves the three
// competition lifts and uses dumbbells for its other exercises.
const ExerciseIds = [std.enums.values(Movement).len][]const u8;
const barbell: ExerciseIds = .{
    "back-squat",   "bench-press",             "deadlift",           "overhead-press",      "barbell-row",         "barbell-lunge",
    "barbell-curl", "lying-triceps-extension", "barbell-calf-raise", "plate-squeeze-press", "plate-lateral-raise", "barbell-pullover",
};
const dumbbell: ExerciseIds = .{
    "goblet-squat",        "dumbbell-floor-press", "dumbbell-romanian-deadlift", "dumbbell-press",
    "dumbbell-row",        "dumbbell-lunge",       "dumbbell-curl",              "dumbbell-triceps-extension",
    "dumbbell-calf-raise", "dumbbell-floor-fly",   "dumbbell-lateral-raise",     "dumbbell-pullover",
};
const machine: ExerciseIds = .{
    "leg-press",          "machine-chest-press", "machine-romanian-deadlift", "machine-shoulder-press",
    "machine-row",        "single-leg-press",    "machine-curl",              "triceps-pushdown",
    "machine-calf-raise", "pec-deck",            "machine-lateral-raise",     "lat-pulldown",
};
const travel: ExerciseIds = .{
    "air-squat",     "push-up",            "hamstring-walkout",            "pike-push-up",          "prone-row",
    "reverse-lunge", "self-resisted-curl", "bodyweight-triceps-extension", "single-leg-calf-raise", "wide-push-up",
    "prone-y-raise", "prone-pulldown",
};

fn equipmentFor(equipment: Equipment, movement: Movement) Equipment {
    if (equipment != .home_gym) return equipment;
    return switch (movement) {
        .squat, .bench, .deadlift => .barbell,
        else => .dumbbell,
    };
}

pub fn exerciseId(equipment: Equipment, movement: Movement) []const u8 {
    const index = @intFromEnum(movement);
    return switch (equipmentFor(equipment, movement)) {
        .barbell => barbell[index],
        .dumbbell => dumbbell[index],
        .machine => machine[index],
        .travel => travel[index],
        .home_gym => unreachable,
    };
}

fn requiredEquipment(equipment: Equipment, movement: Movement) []const Id {
    const kit = equipmentFor(equipment, movement);
    if (kit != .barbell) return equipmentIds(kit);
    return switch (movement) {
        .bench, .extension, .pulldown => &barbell_kit,
        .squat, .press, .lunge, .calf => barbell_kit[0..3],
        .deadlift, .row, .curl => barbell_kit[0..2],
        .fly, .lateral_raise => barbell_kit[1..2],
    };
}

/// The returned arrays live in the supplied arena. Strings borrow static data.
pub fn example(arena: std.mem.Allocator, equipment: Equipment) !training.ExerciseCatalog {
    const movements = std.enums.values(Movement);
    const exercises = try arena.alloc(training.Exercise, movements.len);
    for (movements, exercises) |movement, *exercise| {
        const ids = requiredEquipment(equipment, movement);
        const requirements = try arena.alloc(canonical.EquipmentRequirement, ids.len);
        for (requirements, ids) |*requirement, id| requirement.* = .{ .equipmentId = id.bytes };
        const contributions = try arena.alloc(training.MuscleContribution, 1);
        contributions[0] = .{ .muscle_id = try .parse(muscle(movement)), .role = .primary };
        const family = try arena.alloc(Id, 1);
        family[0] = try .parse(@tagName(movement));
        exercise.* = .{
            .id = try .parse(exerciseId(equipment, movement)),
            .equipment_ids = ids,
            .family_ids = family,
            .muscle_contributions = contributions,
            .knowledge = .{
                .familyId = @tagName(movement),
                .equipmentRequirements = requirements,
                .loadingMode = switch (equipment) {
                    .travel => .bodyweight,
                    .machine => .machine_load,
                    else => .external_load,
                },
                .progressionCapabilities = .{
                    .externalLoad = equipment != .travel,
                    .repetitions = true,
                    .effortTarget = true,
                    .percentageOneRepMax = equipment != .travel,
                },
            },
        };
    }
    return .{ .exercises = exercises };
}

/// A completed pre-program exposure for the intermediate example.
pub fn exampleHistory(arena: std.mem.Allocator, equipment: Equipment) !training.HistorySnapshot {
    const workouts = try arena.alloc(training.CompletedWorkout, 1);
    const exercises = try arena.alloc(training.CompletedExercise, 1);
    exercises[0] = .{
        .exercise_id = try .parse(exerciseId(equipment, .squat)),
        .sets = comptime &.{.{
            .id = fixedId("example-set"),
            .kind = fixedId("working"),
            .status = .completed,
            .actual_metrics = &.{.{
                .code = fixedId("repetitions"),
                .value = .{ .value = .{ .mantissa = 8, .scale = 0 }, .unit = .count },
            }},
        }},
    };
    workouts[0] = .{
        .id = fixedId("example-prior"),
        .started_at = try .parse("2026-01-01T12:00:00Z"),
        .completed_at = try .parse("2026-01-01T12:30:00Z"),
        .exercises = exercises,
    };
    return .{ .workouts = workouts };
}

test "all recipes reference unique movements with runnable examples for each declared kit" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    try t.expectEqual(std.enums.values(Preset).len, entries.len);
    for (std.enums.values(Preset)) |preset| {
        const entry = lookup(preset);
        try t.expectEqual(preset, entry.id);
        try t.expectEqual(entry.rotation_length, roles(preset).len);
        for (roles(preset)) |role| {
            try t.expect(role.movements.len >= 3);
            for (role.movements, 0..) |movement, i|
                try t.expect(std.mem.indexOfScalar(Movement, role.movements[0..i], movement) == null);
        }
    }
    for (std.enums.values(Equipment)) |kit| {
        const catalog = try example(arena.allocator(), kit);
        const history = try exampleHistory(arena.allocator(), kit);
        var issues: [1]training.ValidationIssue = undefined;
        try t.expectEqual(0, (try training.validate(catalog, history, &issues)).len);
        for (std.enums.values(Movement)) |movement| {
            const exercise = catalog.find(try .parse(exerciseId(kit, movement))) orelse return error.TestExpectedNonNull;
            try t.expect(@import("../exercise_knowledge.zig").requiredEquipmentSatisfied(exercise.*, equipmentIds(kit)));
        }
    }
}
