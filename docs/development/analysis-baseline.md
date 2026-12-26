# Initial analysis review, 2026-12-26

Base revision `c54aaf2` plus the working changes. The local host was Apple
silicon macOS with Zig 0.16.0, Apple Clang 17 and Node 23.2.0. CI uses Node
24 and Linux x86-64 for independent analysis. The review covered entire
source sets, including tests, examples and handwritten build tooling.
Generated outputs and dependency caches do not represent additional source.
See [execution profiles and setup](analysis.md) for the gates.

## Follow-up remediation

The initial counts below describe the first audit. After remediation,
Zwanzig completed all 21 rules on 153 files with **zero findings** and no
walker truncation. A private, unreferenced terminal driver alias was removed.
The 108-statement trace scenario now delegates its checks to focused helpers.
The runner checks Zig syntax and formatting before analysis and rejects a
walker truncation warning or an unexpected frontend.

* Replaced flagged unwraps with checked branches, option captures, and
  explicit fixture failures. Typed requests validate borrowed timestamp bytes
  before comparing history. The infallible `Timestamp.unixSeconds` still
  requires a parsed value with unmodified backing bytes.
* Store writes allocate the result before commit. Failed writes and commits
  check whether SQLite still has an active transaction before rolling back.
  A failing-allocator test verifies retries start at revision one. Corrupt
  history, negative migration revisions, and oversized timeouts have explicit
  failure paths. Terminal restoration records its first cleanup error and
  still attempts the remaining stages.
* Exercise explanations now deduplicate reasons with a compile-time capacity
  check. Imports, private names and unused arguments were cleaned up.
  Fourteen line-specific Zwanzig exceptions retain eight exported ABI
  spellings, three generic parameters used by returned fields and three
  externally consumed declarations. Recheck these on analyzer upgrades.
* Both Semgrep 1.136 and 1.190 failed to parse TS type-star re-exports.
  The scan copies source to a temporary tree, replacing only the type
  qualifier on those re-exports with spaces. Line and byte offsets stay
  fixed and all 102 inputs parse without reported errors. An executable
  fixture checks findings on subsequent lines. TypeScript remains authoritative
  for the distinction between type and value exports.
* The sole zizmor self-repository suggestion has a line-specific exception.
  actionlint 1.7.12 rejects the suggested `$/` syntax. Keep checking the
  same-commit workflow path in repository validation and release tests.
* Bundled SQLite was updated to the official
  [3.55.0 amalgamation](https://sqlite.org/2026/sqlite-amalgamation-3550000.zip).
  The publisher's SHA3-256 matched. Source hashes and release provenance
  moved together. API armor, defensive mode and untrusted schema defaults
  are covered by an in-memory integration test. See the
  [SQLite diagnostic review](#sqlite-diagnostic-review) for outstanding
  upstream diagnostics.

## Initial findings and disposition

| Evidence | Classification and action |
| --- | --- |
| Zwanzig reported catch-all defaults in both CLI config operations | Confirmed potential data loss. A failed read, including a file larger than 4096 bytes, could lead to replacing existing preferences. Only FileNotFound now selects defaults. The CLI regression checks both failures and compares the original bytes. |
| Cppcheck found a nullable buffer passed to fread in the C conformance client | Confirmed portability defect. A zero-size allocation can return null. Allocate at least one byte and reject all allocation failures, preserving the logical input length. Both first-party C units now pass Cppcheck 2.23.0 and Clang analysis. |
| ShellCheck 0.12.0 found ineffective assertions | A standalone negated grep bypassed errexit. A pipe size check did not prove quiet output. Test the string directly and check a regular capture file. Removed an unused capture field. Remaining line-local annotations explain literal templates/completion strings and status consumed by sourcing tests. All scripts, including the extensionless doctor, passed. |
| zizmor 1.33.1 flagged three manual-input interpolations and five release cache risks | Confirmed unsafe workflow construction, with dispatch access required. Move fuzz and mutation inputs into quoted environment variables. Move validated version/tag outputs out of script text too. Disable shared Zig and npm caches on release paths. No compromise observed. actionlint 1.7.12 and the medium/high gate pass. One low syntax suggestion remains for the same-commit reusable workflow required by CI contract tests. |
| Semgrep CE 1.136.0 found two constant Function constructors | Hardening. Neither accepted user code. Native dynamic imports preserve Node-only filesystem loading without string compilation. All five positive rule fixtures matched, safe controls stayed clean, and all 102 JS/TS inputs were scanned with zero findings. |
| Gitleaks 8.30.1 flagged four matches across 208 commits | False positives. The three SQLite API aliases and FTS5 row-id constant are allowed only by exact identifier in the exact amalgamation path. Redacted history and a clean working source copy passed. Never add real credentials to the allowlist. |
| OSV-Scanner 2.8.1 found no advisories in the three npm locks | 64 engine, 4 IndexedDB and 3 browser-test entries as reported, including links and possible overlap. No equivalent claim for the Zig dependency graph, SQLite or system packages. Both vendored file hashes matched. |
| Scorecard 5.7.0 local checks | A clean tree eliminated cache-only binary reports. Addressed mutable devcontainer image and pip installation by pinning OCI digests. Verify the Zig tarball before extraction. Linked private reporting. Scorecard does not recognize the repository's custom bounded fuzz harness. Remote branch and review policy remain unverified. |

## Zig review

[Zwanzig](https://github.com/forketyfork/zwanzig/releases/tag/v0.18.0)
reported frontend 0.16.0. Its 21-rule run initially reported 295 findings
on 153 files. The one stack escape was a false positive at the comptime
discovery descriptor initializer. Giving enum names explicit static storage
also makes a future runtime call safe. The first remediation pass on 154 files including
the checker had zero errors and 294 visible warnings before the follow-up above.

* 209 forced unwraps require path and invariant review. Test assertions,
  proven branch conditions and potentially unsafe production paths share
  one diagnostic. The count is not a list of confirmed panics.
* 18 empty catches and six swallowed-error warnings remain. Examples include
  best-effort terminal restoration, rollback during another failure,
  bounded reason collection, and checked arithmetic mapped to a domain
  error. The two config failures above were fixed. Review rollback and
  cleanup failure handling when changing those paths.
* 31 duplicate imports, 12 reportedly unused declarations, 11 naming issues
  and seven unused parameters are maintainability leads. External Zig
  consumers are invisible to a repository-only reachability analysis.

The scan warned that a 108-statement block exceeded a 64-statement walker
limit. Widening, indirect calls and limited cross-file knowledge constrain
path coverage. A malformed-source probe also returned an empty successful
Zwanzig report. Keep Zig formatting, compilation and the independent parser
checks mandatory. The architecture test inspected 90 Zig files in the four
inner trees. Neither tool proves absence of UB, leaks, integer overflow,
host effects through aliases, or cross-target ABI defects. Warnings have
been grouped and sampled, not individually proven safe.

[ZLint 0.11.0](https://github.com/DonIsaac/zlint/releases/tag/v0.11.0)
reported 45 syntax errors on the original file set, including valid Zig
array repetition in `catalog/catalog_test.zig`. Its undefined-value,
error-handling and style warnings overlap other review signals. Reconsider
after a compatible parser passes this corpus. Do not suppress parse errors.

## SQLite diagnostic review

The 3.55.0 source is kept verbatim. With the bundled flags, Apple Clang 17
reported 37 diagnostics and Cppcheck 2.23 reported 36. All remain visible
in upstream review. Do not interpret the raw counts as confirmed defects.
Line numbers here refer to the pinned `vendor/sqlite/sqlite3.c`.

| Finding | Review result |
| --- | --- |
| Cppcheck null VFS at 28147 | The indicated in-memory call supplies a spill threshold of -1. Only a zero threshold takes the indicated VFS open branch at 112123. |
| Reallocation at 28738 | The local cursor can be null on failure. The original allocation is still available through pPrior. Ownership remains with the caller on failure. |
| Local addresses at 152332 and 154124 | The parser restores the outer parse object during reset. The deferred row loader borrows data for the enclosing SELECT code generation. Neither report alone demonstrates use after return. |
| Indexes at 134841, 141826–7 and 157133 | The shift loop requires more than one source and stops at zero. The scalar foreign-key fallback is for one column. The coroutine search starts at zero and skips the excluded index. |
| Clang schema tail at 151768 | The reported schema-lock path calls sqlite3ErrorWithMsg before returning. The caller checks the database error before reading the tail. The trace assumes success after taking that error path. |
| Prepare out-parameter | API armor checks null ppStmt before assignment. The four Cppcheck findings at 152484 and 152635 in the default build no longer appear with the shipped flags. |
| Remaining diagnostics | Clang reports potential nulls, uninitialized values and dead stores in B-tree, conversion, planner and journal logic. Cppcheck also reports assertions, redundant conditions, casts and pointer arithmetic. No local patch or broad suppression was applied. Reachability across arbitrary host databases and alternate platform builds remains unresolved. |

## Supply-chain follow-up

Syft 1.58.0 inventoried seven earlier local candidates (macOS ARM64 C and
CLI, four Zig archives and npm). Grype 0.124.0 completed after recovering
disk space. It found no matches in those seven inventories. Only the npm
engine was identified as a package. This does not establish the security
of the linked native code or qualify a newly rebuilt release.

A separate Grype lookup using the SQLite 3.55.0 CPE and the 2026-12-23
database produced 13 records covering eight distinct advisories.

* CVE-2026-152923 and CVE-2026-154739 through CVE-2026-154742 apply to
  FTS5. The five CVE entries and their Bitnami aliases describe a feature
  absent from the bundled library. The SQLite integration test checks
  `sqlite3_compileoption_used("ENABLE_FTS5")` is false. Reassess when
  changing build flags or using an external SQLite library.
* The remaining three Bitnami records concern CVE-2024-0232,
  CVE-2025-29088 and CVE-2025-6965. The [SQLite security
  table](https://sqlite.org/cves.html) lists fixes in 3.43.2, 3.49.1
  and 3.50.2 respectively. All predate the current amalgamation.

The scheduled job retains all matches and prints advisory IDs. Compare
new reports against build options and upstream fixes before release. No
advisory IDs are silently filtered.

## Outstanding verification

* The Linux installer checks publish-time SHA-256 digests before extraction. Local Semgrep ran natively. Docker pulled the pinned image but
  stalled before starting even a version probe. Linux CI execution is still
  unverified. Local SARIF from zizmor, Semgrep, Zwanzig and OSV validated
  against the SARIF 2.1 schema. GitHub ingestion, CodeQL databases, hosted
  Scorecard, Dependabot alerts and Sonar results require hosted verification.
  No external service or branch settings were changed.
