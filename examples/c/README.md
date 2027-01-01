# C conformance example

This example uses the locally staged C bundle. The consumer bundle contains `caudex.h`, a static or shared library,
checksums, and build metadata.

`conformance.c` is a dependency-free C11 consumer of `caudex.h`. It:

1. Checks the C ABI version.
2. Creates an opaque runtime.
3. Loads a canonical request containing the double-progression methodology.
4. Executes the same request twice.
5. Confirms both results identify the resolved methodology.
6. Extracts and compares both result fingerprints.
7. Prints the stable fingerprint.
8. Frees both caller-owned result buffers, destroys the runtime, and frees the
   request.

Run it from the repository root:

```bash
zig build example-c
```

For an isolated consumer on Apple silicon macOS, start in the repository
root. The host-only build stages a matching bundle, including the request
fixture. Copy the bundle and C source together into a new directory.

```bash
zig build test-c-release
consumer=$(mktemp -d)
cp -R zig-out/c-release-host/aarch64-macos "$consumer/caudex"
cp examples/c/conformance.c "$consumer/"
(
  cd "$consumer" || exit 1
  cc -std=c11 -Icaudex/include conformance.c caudex/lib/libcaudex.a -lm -o conformance
  ./conformance caudex/fixtures/operations/recommendation-v1.json
)
```

On a supported Linux host, substitute `x86_64-linux-gnu` or
`aarch64-linux-gnu` for `aarch64-macos`. Keep `-lm` after the archive.
See [native releases](../../docs/release/c.md) for the full target matrix.

The static archive includes the compiler runtime needed by the public C
interface. For a shared build, link `libcaudex.dylib` with an rpath such as
`-Wl,-rpath,@loader_path/caudex/lib`; Linux uses the corresponding `.so` and
`LD_LIBRARY_PATH`/rpath convention. The target directory must match the host
platform and architecture.

`zig build test` also compiles and runs the example. Debug and test builds use
Zig's debug allocator inside the C runtime, so leaked engine-owned allocations
are reported with allocation diagnostics. The example's cleanup path releases
all resources after both success and failure.
