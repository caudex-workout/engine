// ADRs 0001, 0003 and 0006. Parse every file, including declarations the
// compiler's lazy analysis might not instantiate. No type or alias resolution.
const std = @import("std");
const Ast = std.zig.Ast;
const Allocator = std.mem.Allocator;
const eq = struct {
    fn matches(a: []const u8, b: []const u8) bool {
        return std.mem.eql(u8, a, b);
    }
}.matches;

fn oneOf(value: []const u8, names: []const []const u8) bool {
    for (names) |name| if (eq(value, name)) return true;
    return false;
}

const Rule = enum {
    dependency_direction,
    mutable_static,
    host_effect,
    implicit_allocator,
    floating_point,
    wrapping_arithmetic,
    unsafe_operation,
    foreign_export,
};

const Report = struct {
    print: bool = false,
    count: usize = 0,
    last: ?Rule = null,

    fn flag(self: *Report, tree: Ast, path: []const u8, token: Ast.TokenIndex, rule: Rule) void {
        self.count += 1;
        self.last = rule;
        if (self.print) {
            const loc = tree.tokenLocation(0, token);
            std.debug.print("{s}:{d}:{d}: caudex/{s} at {s}\n", .{
                path, loc.line + 1, loc.column + 1, @tagName(rule), tree.tokenSlice(token),
            });
        }
    }
};

fn allowedImport(arena: Allocator, path: []const u8, name: []const u8) !bool {
    if (eq(name, "std")) return true;
    const separator = std.mem.indexOfScalar(u8, path, '/') orelse return false;
    const layer = path[0..separator];
    const facade = oneOf(path, &.{ "src/c_api.zig", "src/wasm_api.zig" });
    if (std.mem.endsWith(u8, name, ".zig")) {
        if (std.fs.path.isAbsolutePosix(name) or std.mem.indexOfScalar(u8, name, '\\') != null) return false;
        const target = try std.fs.path.resolvePosix(arena, &.{ std.fs.path.dirnamePosix(path) orelse return false, name });
        if (facade) return eq(path, "src/wasm_api.zig") and eq(target, "src/c_api.zig");
        if (oneOf(target, &.{ "src/c_api.zig", "src/wasm_api.zig" })) return false;
        return std.mem.startsWith(u8, target, layer) and target.len > layer.len and target[layer.len] == '/';
    }
    if (facade) return oneOf(name, &.{
        "caudex", "caudex_tracking", "caudex_tracking_protocol", "caudex_workflows", "caudex_portable",
    });
    if (eq(layer, "src")) return false;
    if (eq(name, "caudex")) return true;
    if (eq(layer, "tracking")) return eq(path, "tracking/protocol.zig") and eq(name, "caudex_tracking");
    return oneOf(name, &.{ "caudex_tracking", "caudex_tracking_protocol" });
}

// Match direct std access, including whitespace and comments between tokens.
// In-memory std.Io.Writer and explicitly backed arenas are intentional.
fn stdAccess(tree: Ast, start: u32, path: []const u8) ?Rule {
    if (tree.tokenTag(start) != .period) return null;
    const module = tree.tokenSlice(start + 1);
    if (oneOf(module, &.{ "fs", "os", "posix", "net", "http", "process", "Random", "time", "Thread" })) return .host_effect;
    if (tree.tokenTag(start + 2) != .period) return null;
    const member = tree.tokenSlice(start + 3);
    if (eq(module, "Io") and oneOf(member, &.{ "Dir", "File", "net", "Clock", "Timestamp", "Threaded" })) return .host_effect;
    if (eq(module, "crypto") and eq(member, "random")) return .host_effect;
    if (eq(module, "heap")) {
        if (eq(member, "page_allocator") and eq(path, "src/c_api.zig")) return null;
        if (eq(member, "wasm_allocator") and eq(path, "src/wasm_api.zig")) return null;
        if (oneOf(member, &.{ "page_allocator", "wasm_allocator", "c_allocator", "smp_allocator", "raw_c_allocator" })) return .implicit_allocator;
    }
    return null;
}

fn scan(arena: Allocator, path: []const u8, source: [:0]const u8, report: *Report) !void {
    const tree = try Ast.parse(arena, source, .zig);
    if (tree.errors.len != 0) {
        const err = tree.errors[0];
        const loc = tree.tokenLocation(0, err.token);
        if (report.print) std.debug.print("{s}:{d}:{d}: {s}\n", .{ path, loc.line + 1, loc.column + 1, @tagName(err.tag) });
        return error.InvalidZig;
    }
    for (0..tree.nodes.len) |index| {
        const node: Ast.Node.Index = @enumFromInt(index);
        var buffer: [2]Ast.Node.Index = undefined;
        if (tree.fullContainerDecl(&buffer, node)) |container| {
            for (container.ast.members) |member| {
                const decl = tree.fullVarDecl(member) orelse continue;
                const token = decl.ast.mut_token;
                if (tree.tokenTag(token) == .keyword_var) report.flag(tree, path, token, .mutable_static);
            }
        }
        const token = tree.nodeMainToken(node);
        switch (tree.nodeTag(node)) {
            .assign_mul_wrap, .assign_add_wrap, .assign_sub_wrap, .mul_wrap, .add_wrap, .sub_wrap, .negation_wrap => report.flag(tree, path, token, .wrapping_arithmetic),
            .number_literal => if (std.zig.parseNumberLiteral(tree.tokenSlice(token)) == .float) report.flag(tree, path, token, .floating_point),
            else => {},
        }
    }
    for (0..tree.tokens.len) |index| {
        const token: u32 = @intCast(index);
        const text = tree.tokenSlice(token);
        switch (tree.tokenTag(token)) {
            .keyword_export => if (!oneOf(path, &.{ "src/c_api.zig", "src/wasm_api.zig" })) report.flag(tree, path, token, .foreign_export),
            .keyword_asm, .keyword_extern => report.flag(tree, path, token, .unsafe_operation),
            .identifier => {
                if (oneOf(text, &.{ "f16", "f32", "f64", "f80", "f128", "comptime_float" })) report.flag(tree, path, token, .floating_point);
                if (eq(text, "std")) {
                    if (stdAccess(tree, token + 1, path)) |rule| report.flag(tree, path, token, rule);
                }
            },
            .builtin => {
                if (eq(text, "@import")) {
                    if (tree.tokenTag(token + 2) != .string_literal or tree.tokenTag(token + 3) != .r_paren) {
                        report.flag(tree, path, token, .dependency_direction);
                        continue;
                    }
                    const name = try std.zig.string_literal.parseAlloc(arena, tree.tokenSlice(token + 2));
                    if (!try allowedImport(arena, path, name)) report.flag(tree, path, token, .dependency_direction);
                    if (eq(name, "std")) {
                        if (stdAccess(tree, token + 4, path)) |rule| report.flag(tree, path, token, rule);
                    }
                }
                if (oneOf(text, &.{ "@cImport", "@extern", "@export", "@setRuntimeSafety" }) or
                    (!eq(path, "src/wasm_api.zig") and oneOf(text, &.{ "@ptrFromInt", "@intFromPtr" })))
                    report.flag(tree, path, token, .unsafe_operation);
                if (oneOf(text, &.{ "@floatFromInt", "@intFromFloat", "@floatCast" })) report.flag(tree, path, token, .floating_point);
            },
            else => {},
        }
    }
}

test "scan all deterministic layers and public Zig facades" {
    const gpa = std.testing.allocator;
    const io = std.testing.io;
    var report: Report = .{ .print = true };
    for ([_][]const u8{ "src", "tracking", "portable", "workflows" }) |layer| {
        var dir = try std.Io.Dir.cwd().openDir(io, layer, .{ .iterate = true });
        defer dir.close(io);
        var walker = try dir.walk(gpa);
        defer walker.deinit();
        var files: usize = 0;
        while (try walker.next(io)) |entry| {
            if (!std.mem.endsWith(u8, entry.basename, ".zig")) continue;
            if (entry.kind != .file) return error.UnexpectedZigEntry;
            var storage = std.heap.ArenaAllocator.init(gpa);
            defer storage.deinit();
            const arena = storage.allocator();
            const path = try std.fmt.allocPrint(arena, "{s}/{s}", .{ layer, entry.path });
            std.mem.replaceScalar(u8, path, std.fs.path.sep, '/');
            const source = try entry.dir.readFileAllocOptions(io, entry.basename, arena, .limited(16 * 1024 * 1024), .of(u8), 0);
            try scan(arena, path, source, &report);
            files += 1;
        }
        if (files == 0) return error.NoZigFiles;
    }
    if (report.count != 0) return error.ArchitectureViolation;
}

fn expect(path: []const u8, source: [:0]const u8, expected: ?Rule) !void {
    var storage = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer storage.deinit();
    var report: Report = .{};
    try scan(storage.allocator(), path, source, &report);
    try std.testing.expectEqual(expected, report.last);
    try std.testing.expectEqual(@as(usize, @intFromBool(expected != null)), report.count);
}

test "policy fixtures distinguish declarations, executable tokens and inert text" {
    const path = "src/planning/a.zig";
    try expect(path, "var count: u64 = 0;", .mutable_static);
    try expect(path, "const S = struct { threadlocal var x: u8 = 1; };", .mutable_static);
    try expect(path, "const x = @import(\"../../adapters/sqlite.zig\");", .dependency_direction);
    try expect(path, "const x = @import(\"../c_api.zig\");", .dependency_direction);
    try expect("tracking/root.zig", "const x = @import(\"caudex_workflows\");", .dependency_direction);
    try expect("portable/protocol.zig", "const x = @import(\"../src/root.zig\");", .dependency_direction);
    try expect(path, "const x = std . Io . Clock;", .host_effect);
    try expect(path, "const x = @import(\"std\").process;", .host_effect);
    try expect(path, "const x = std.heap.page_allocator;", .implicit_allocator);
    try expect(path, "const x = 0.5;", .floating_point);
    try expect(path, "const T = f64;", .floating_point);
    try expect(path, "fn bump() void { n +%= 1; }", .wrapping_arithmetic);
    try expect(path, "const x = @ptrFromInt(42);", .unsafe_operation);
    try expect(path, "export fn escape() void {}", .foreign_export);
    try expect(path,
        \\// std.fs and @import("sqlite") are inert here
        \\const note = "var x: f64";
        \\const inner = @import("../engine.zig");
        \\fn ok() void { var n: u32 = 0; n += 1; }
    , null);
    try expect("src/wasm_api.zig", "const x = @ptrFromInt(42);", null);
    try expect("src/c_api.zig", "const x = std.heap.page_allocator;", null);
    try expect("workflows/root.zig", "const t = @import(\"caudex_tracking\");", null);
    try std.testing.expectError(error.InvalidZig, expect(path, "const = ;", null));
}
