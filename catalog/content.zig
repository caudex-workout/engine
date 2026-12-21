//! Host-owned presentation references. Never part of Exercise or ExerciseKnowledge.
const std = @import("std");
const json = @import("caudex").canonical_json;

pub const max_resources = 256;
pub const Kind = enum { instructions, cues, video, image, muscle_diagram, education };

pub const Resource = struct {
    exerciseId: []const u8,
    resourceId: []const u8,
    version: []const u8,
    locale: []const u8,
    kind: Kind,
    source: []const u8,
    attribution: []const u8,
    license: []const u8,
};

pub const ValidationError = error{
    UnsupportedVersion,
    TooManyResources,
    InvalidReference,
    InvalidLocale,
    AmbiguousVersion,
    AmbiguousMapping,
};

pub const Manifest = struct {
    schemaVersion: u32,
    resources: []const Resource,

    pub fn validate(self: Manifest) ValidationError!void {
        if (self.schemaVersion != 1) return error.UnsupportedVersion;
        if (self.resources.len > max_resources) return error.TooManyResources;
        for (self.resources, 0..) |item, i| {
            try checkExerciseId(item.exerciseId);
            try checkText(item.resourceId, 128);
            try checkText(item.version, 128);
            try checkText(item.source, 512);
            try checkText(item.attribution, 512);
            try checkText(item.license, 512);
            try checkLocale(item.locale);
            for (self.resources[0..i]) |prior| {
                if (std.mem.eql(u8, item.resourceId, prior.resourceId) and
                    !std.mem.eql(u8, item.version, prior.version)) return error.AmbiguousVersion;
                if (matches(prior, item.exerciseId, item.kind, item.locale))
                    return error.AmbiguousMapping;
            }
        }
    }

    /// The result borrows its strings from this manifest.
    pub fn resolve(
        self: Manifest,
        exercise_id: []const u8,
        kind: Kind,
        locale: []const u8,
    ) ValidationError!?Resource {
        try checkExerciseId(exercise_id);
        try checkLocale(locale);
        try self.validate();
        var candidate = locale;
        while (true) {
            for (self.resources) |item| {
                if (matches(item, exercise_id, kind, candidate)) return item;
            }
            if (std.mem.lastIndexOfScalar(u8, candidate, '-')) |end| {
                candidate = candidate[0..end];
            } else if (std.ascii.eqlIgnoreCase(candidate, "und")) {
                return null;
            } else {
                candidate = "und";
            }
        }
    }

    pub fn encode(self: Manifest, out: []u8) (ValidationError || json.EncodeError)![]const u8 {
        try self.validate();
        return json.encode(self, out);
    }
};

fn matches(item: Resource, id: []const u8, kind: Kind, locale: []const u8) bool {
    return item.kind == kind and std.mem.eql(u8, id, item.exerciseId) and
        std.ascii.eqlIgnoreCase(locale, item.locale);
}

fn checkText(value: []const u8, limit: usize) ValidationError!void {
    if (value.len == 0 or value.len > limit or value[0] == ' ' or
        value[value.len - 1] == ' ' or !std.unicode.utf8ValidateSlice(value))
        return error.InvalidReference;
    for (value) |byte| {
        if (byte < 32 or byte == 127) return error.InvalidReference;
    }
}

fn checkLocale(locale: []const u8) ValidationError!void {
    if (locale.len > 35) return error.InvalidLocale;
    var parts = std.mem.splitScalar(u8, locale, '-');
    const language = parts.first();
    if (language.len < 2 or language.len > 8) return error.InvalidLocale;
    for (language) |byte| if (!std.ascii.isAlphabetic(byte)) return error.InvalidLocale;
    while (parts.next()) |part| {
        if (part.len == 0 or part.len > 8) return error.InvalidLocale;
        for (part) |byte| if (!std.ascii.isAlphanumeric(byte)) return error.InvalidLocale;
    }
}

/// Owns all strings independently of input. Caller must deinit the returned parsed value.
pub fn decode(
    allocator: std.mem.Allocator,
    input: []const u8,
) (json.DecodeError || ValidationError)!std.json.Parsed(Manifest) {
    // Check wire types explicitly. Zig's typed decoder also accepts numeric enum tags,
    // byte arrays for strings and quoted integers.
    const parsed = try json.decodeValue(std.json.Value, allocator, input, .{
        .max_input_bytes = 2 * 1024 * 1024,
        .max_nesting = 3,
        .max_string_bytes = 4096,
    });
    errdefer parsed.deinit();
    if (parsed.value != .object) return error.MalformedJson;
    const version = parsed.value.object.get("schemaVersion") orelse return error.MalformedJson;
    if (version != .integer) return error.MalformedJson;
    if (version.integer != 1) return error.UnsupportedVersion;
    const list = parsed.value.object.get("resources") orelse return error.MalformedJson;
    if (list != .array) return error.MalformedJson;
    if (list.array.items.len > max_resources) return error.TooManyResources;
    for (list.array.items) |entry| {
        if (entry != .object) return error.MalformedJson;
        for (entry.object.values()) |field| if (field != .string) return error.MalformedJson;
        const kind = entry.object.get("kind") orelse return error.MalformedJson;
        if (std.meta.stringToEnum(Kind, kind.string) == null) return error.MalformedJson;
    }
    const manifest = std.json.parseFromValueLeaky(
        Manifest,
        parsed.arena.allocator(),
        parsed.value,
        .{},
    ) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else error.MalformedJson;
    try manifest.validate();
    return .{ .arena = parsed.arena, .value = manifest };
}

fn checkExerciseId(value: []const u8) ValidationError!void {
    _ = @import("caudex").training.Id.parse(value) catch return error.InvalidReference;
}
