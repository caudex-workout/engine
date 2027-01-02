//! Emit the finite wire type graph for generate-adaptation.mjs.
const std = @import("std");
const caudex = @import("caudex");
const workflow = caudex.adaptive_workflow;
const compiler = caudex.programs.compiler;
const print = std.debug.print;

pub fn main() void {
    emit(workflow.Request);
    emit(workflow.Response);
    emit(caudex.canonical.ProgramDefinitionValidationRequest);
    emit(caudex.canonical.ProgramDefinitionValidationResult);
    emit(caudex.canonical.ProgramInstantiationRequest);
    emit(compiler.Saved);
    emit(compiler.Prepare);
    emit(compiler.Prepared);
    emit(caudex.canonical.ProgramInstantiationResult);
    emit(caudex.canonical.ContextResolutionRequest);
    emit(caudex.canonical.ContextResolutionResult);
    emit(caudex.canonical.ProgramSnapshotRequest);
    emit(caudex.canonical.ProgramSnapshotResult);
    emit(caudex.canonical.ProgramResolutionRequest);
    emit(caudex.canonical.ProgramAdvancementRequest);
    emit(caudex.canonical.ProgramAcceptanceRequest);
    emit(caudex.programs.visit.Request);
    emit(caudex.programs.visit.Response);
}

fn emit(comptime T: type) void {
    const name = @typeName(T);
    print("{s}\t", .{name});
    if (T == caudex.planning.problem.RankerBinding) {
        const Ref = caudex.planning.problem.RankingRef;
        print("reference\t{s}\n", .{@typeName(Ref)});
        return emit(Ref);
    }
    if (T == std.json.Value) return print("json\n", .{});
    if (T == []const u8) return print("string\n", .{});
    switch (@typeInfo(T)) {
        inline .@"struct", .@"union" => |info| {
            print("{s}", .{if (@typeInfo(T) == .@"struct") "object" else "union"});
            inline for (info.fields) |field| {
                const optional = @typeInfo(T) == .@"struct" and field.default_value_ptr != null;
                print("\t{s}\t{s}\t{d}", .{ field.name, @typeName(field.type), @intFromBool(optional) });
            }
            print("\n", .{});
            inline for (info.fields) |field| emit(field.type);
        },
        .@"enum" => |info| {
            print("enum", .{});
            inline for (info.fields) |field| print("\t{s}", .{field.name});
            print("\n", .{});
        },
        inline .array, .pointer, .optional => |info| {
            const kind = switch (@typeInfo(T)) {
                .optional => "optional",
                .pointer => |pointer| if (pointer.size == .one) "reference" else "array",
                else => "array",
            };
            print("{s}\t{s}\t{d}\n", .{ kind, @typeName(info.child), if (@typeInfo(T) == .array) info.len else 0 });
            emit(info.child);
        },
        .int => print("integer\t{d}\t{d}\n", .{ @max(std.math.minInt(T), -9007199254740991), @min(std.math.maxInt(T), 9007199254740991) }),
        .bool => print("boolean\n", .{}),
        .void => print("void\n", .{}),
        else => @compileError(name),
    }
}
