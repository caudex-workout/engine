const std = @import("std");
const c_api = @import("c_api.zig");
const portable = @import("caudex_portable");

/// Largest caller-owned request or result buffer accepted in linear memory.
/// The additional bytes cover the execution envelope around a portable payload.
pub const max_allocation_bytes: usize = portable.max_input_bytes + 1024;

comptime {
    _ = c_api.caudex_abi_version;
    _ = c_api.caudex_runtime_create;
    _ = c_api.caudex_runtime_destroy;
    _ = c_api.caudex_runtime_execute;
}

/// Allocates host-visible linear memory. Zero is returned on failure.
// Export spelling is part of the host ABI.
// zwanzig-disable-next-line: identifier-style
pub export fn caudex_wasm_alloc(len: usize) usize {
    if (len == 0 or len > max_allocation_bytes) return 0;
    const bytes = std.heap.wasm_allocator.alloc(u8, len) catch return 0;
    return @intFromPtr(bytes.ptr);
}

/// Releases memory allocated by `caudex_wasm_alloc`.
// zwanzig-disable-next-line: identifier-style
pub export fn caudex_wasm_free(pointer: usize, len: usize) void {
    if (pointer == 0 or len == 0) return;
    const data: [*]u8 = @ptrFromInt(pointer);
    std.heap.wasm_allocator.free(data[0..len]);
}

/// Creates a runtime and returns its linear-memory address, or zero on failure.
// zwanzig-disable-next-line: identifier-style
pub export fn caudex_wasm_runtime_create() usize {
    var runtime: ?*c_api.Runtime = null;
    if (c_api.caudex_runtime_create(&runtime) != .ok) return 0;
    return @intFromPtr(runtime orelse return 0);
}

/// Destroys a runtime created by `caudex_wasm_runtime_create`.
// zwanzig-disable-next-line: identifier-style
pub export fn caudex_wasm_runtime_destroy(runtime: usize) void {
    if (runtime == 0) return;
    c_api.caudex_runtime_destroy(@ptrFromInt(runtime));
}
