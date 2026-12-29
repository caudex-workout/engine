# Testing and checks

The build graph is the source of truth. Do not duplicate its subsystem list in
scripts or workflows. See [static analysis and supply-chain checks](analysis.md)
for the independent security jobs, baseline and repository settings.

| Command | Purpose |
| --- | --- |
| `zig build check-fast` | Formatting, Git hygiene, Zig architecture rules, repository metadata/schema checks, and core tests. |
| `zig build check` | Canonical pull-request/pre-merge suite, including adapters, methodologies, schemas/fixtures, C/WASM/npm consumers, CLI, catalog, and executable docs. |
| `zig build check-release` | Canonical suite plus release metadata and release-workflow validation. Cross-target packaging and publication remain release-only. |
| `zig build fuzz-smoke` | Fixed-seed bounded smoke cases for all six parsing and public-boundary fuzz drivers. |
| `zig build mutation-smoke` | Small representative mutation subset; included by `check-release`. |
| `zig build fuzz-json` (and sibling targets) | Manual bounded fuzz session with a reproducible seed and input artifact. |
| `zig build mutation-test` | Full [curated mutation suite](mutation-testing.md) and JSON report. |
| `zig build clean` | Remove `.zig-cache` and `zig-out`. |
| `zig build clean-all` | Also remove generated package `dist/` directories. |
| `./tools/dev/doctor --strict` | Require the declared CI tool versions where applicable. |

Run focused leaf steps while developing (`test-core`, `test-workflows`,
`test-persistence-sqlite`, `test-c-api`, `test-typescript`, `test-npm-clean`,
`test-zig-package`, or `test-caudex-cli`). New guardrails belong in `build.zig`
and should have a failing test or fixture where practical.

The test suite covers direct Zig use, the clean Zig consumer, C header and
linkage smoke tests, WASM and TypeScript loaders, npm examples, browser-facing
fixtures, SQLite adapters, CLI output/exit codes, and documentation
quickstarts. The release check also validates the tag-derived release metadata
and asset-manifest contract.

See [`fuzzing.md`](fuzzing.md) and [`mutation-testing.md`](mutation-testing.md)
for boundary invariants, resource limits, reproducer commands, mutation
classification, and extension guidance.

Run the [Playwright browser profiles](browser-e2e.md) alongside the Zig checks for packaged browser verification.

## macOS runner recovery

Every ten minutes the default-branch recovery workflow queries up to 100
failed Required CI runs created in the past three hours. GitHub may delay
scheduled runs. The workflow checks each macOS job for GitHub's hosted runner acquisition error. GitHub can
mark that job cancelled. Recovery requires an empty runner name, no steps,
and the specific failure annotation. It checks the current branch or open PR
head and the latest run attempt before requesting a job rerun.

Attempts one and two can trigger a retry. Manual reruns count toward the same
limit. After a third acquisition failure, Required CI stays red. Inspect the
job annotations and the recovery workflow log before retrying manually.
Pages deployment depends on Windows native compatibility and runs independently
of macOS. Retrying the macOS job cannot redeploy the site. Run `node --test tests/recover_native_test.mjs` locally
to check the policy without making GitHub API requests.
