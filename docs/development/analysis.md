# Static analysis and supply-chain checks

[Workflow](../../.github/workflows/security.yml) · [Rules and runners](../../tools/analysis/) · [Baseline review](analysis-baseline.md)

## Execution profiles

Run from the checkout root. The portable default is `zig build check-fast`.
It includes `zig test tools/analysis/zig.zig` on Zig 0.16.0, including rule
fixtures. The normal `check` and `check-release` targets inherit it. Independent
scanners stay outside those targets so offline development and downstream
package consumers require no scanner accounts or downloads.

| When | Checks and evidence |
| --- | --- |
| Local investigation | Run the relevant commands below. Use `zig build check` before handoff. |
| Every PR and main push | Existing CI plus native/workflow review, Semgrep, Zwanzig, OSV and full-history Gitleaks in separate jobs. Public repositories also run CodeQL with no build for Actions, JS/TS and C/C++. |
| Main | Upload Zwanzig, Semgrep, OSV and zizmor SARIF from same-run artifacts. CodeQL uploads directly, including PRs. Optional Sonar analysis runs only on trusted main. |
| Tuesday 05:23 UTC and manual review | Repeat scans against current advisories. Review Scorecard JSON, Grype SQLite CPE matches and both upstream SQLite analyzer logs. Manual dispatch from main includes uploads. |
| Release candidate and tag | Require a reviewed commit with passing PR checks. The release workflow runs `check-release`, checks the exact staged archives, reruns OSV and SQLite integrity, then inventories every archive with Syft before staging. Inventory is a separate Actions artifact. No extra files enter the published bundle. |

To reproduce individual jobs with installed tools, use a full clone and a
Bash shell. Local SARIF output goes under `zig-out` in this example.

```sh
mkdir -p zig-out/analysis
bash tools/analysis/native.sh
node tools/analysis/zwanzig.mjs zig-out/analysis/zwanzig.sarif
node tools/analysis/semgrep.mjs zig-out/analysis/semgrep.sarif
bash tools/analysis/dependencies.sh zig-out/analysis/osv.sarif
gitleaks git --redact --exit-code 3 --log-opts=--all
scorecard --local=. --show-details --format=json > zig-out/analysis/scorecard.json
node tools/analysis/inventory.mjs release/assets zig-out/analysis/inventory
```

Use a clean source tree for local Scorecard, which also walks ignored build
outputs. Gitleaks Git mode scans commits. Run `gitleaks dir --redact .` in
a clean source copy for pending files. Never publish raw secret evidence.
OSV, Grype database updates and some Scorecard checks require network access. For SQLite advisory review, run the Grype step in the scheduled job. Allow
several GiB for its local database. The last command needs
the verified release directory. It rejects an empty archive set, missing file
metadata or a SHA-256 mismatch.

For Ubuntu x86-64 CI, [linux.lock](../../tools/analysis/linux.lock) records
download URLs and SHA-256 digests. The installer verifies before extraction.
For local use obtain the corresponding upstream build for the host. Match the
**embedded Zig frontend** as well as Zwanzig's version. Install Clang,
Cppcheck and ShellCheck from the system package manager. Use Semgrep CE
1.136.0 on PATH or set `SEMGREP_IMAGE` to the digest in the workflow for
the network-isolated Linux container. The Zwanzig runner also needs Zig 0.16.0 for its syntax preflight.
No Semgrep account or registry rules
are needed. Recheck both rule fixtures and real targets when updating tools.
Dependabot covers action pins, the devcontainer base and the three npm
lockfile workspaces. Review the other binary hashes and container digest
against publisher releases manually, including Zig's devcontainer checksum.

## Coverage and gates

| Surface | Blocking signals | Additional evidence and limits |
| --- | --- | --- |
| Zig core, tracking, portable and workflows | Architecture tests and Zwanzig error findings | Zig AST and tokens plus Zwanzig's bounded control-flow analysis. No general alias, lifetime, overflow or termination proof. |
| Zig adapters, CLI/TUI, catalog, tests, generators and build | Compiler, conformance tests and Zwanzig errors | Host I/O is legitimate here. Inner-layer restrictions do not apply. |
| Public C header, C examples and test consumers | Clang Static Analyzer diagnostics, Cppcheck warning/performance/portability checks, ABI tests | CodeQL C/C++ source extraction. The actual ABI and WASM implementations are Zig. Native analyzers cannot follow calls through them. |
| Bundled SQLite | SHA-256 of both upstream files | Weekly Clang, Cppcheck and Grype reports, CodeQL. Verify [upstream advisories](https://www.sqlite.org/cves.html) against the shipped build flags and accepted database inputs. Integrity does not establish patch status. |
| TS facades, npm packages, browser JS, catalog and Node tooling | Semgrep rules and fixture assertions, compiler and existing package tests | CodeQL security-extended and optional Sonar maintainability review. No analysis of emitted WASM instructions or browser runtime state. |
| Shell scripts and workflow run blocks | ShellCheck, actionlint and medium/high zizmor findings | CodeQL Actions, pin validator and release contract tests. Offline zizmor cannot check remote tag state. |
| Dependencies, secrets and release bytes | OSV findings, Gitleaks matches, archive verification and inventory failures | Dependabot, Scorecard and release attestations. OSV scans npm lockfiles. Zig manifests, static native linkage and host-provided dependencies need separate review. |

The Zig checks implement ADRs 0001, 0002, 0003 and 0006 and the
[engineering standard](engineering-style.md). They examine container variables,
literal imports with normalized paths, export boundaries, direct host APIs,
implicit allocators, floating point, wrapping operators and selected unsafe
builtins. The C and WASM shims have narrow allocator exceptions and the WASM
shim converts addresses. The scan-only compatibility step preserves offsets for TS type-only star exports.
The Semgrep tests exercise dynamic code, shell
expansion, HTML writes, ambient input in conversion modules and lossy decimal
conversions. These rules recognize syntax. Renamed imports, indirect calls,
comptime generation, custom allocators and unbounded loops still need review.
Keep fuzzing, ABI tests, ownership review and product limits in place.

A failed scan blocks the corresponding job. Missing executables, parse failures,
incomplete file coverage, crashes and missing required reports must be
investigated before interpreting results. Zwanzig and Semgrep wrappers use
exit 3 for blocking findings and throw on execution failures. Zwanzig warnings
stay visible. Gitleaks uses exit 3 for matches. OSV uses 1 for vulnerabilities
and separate failure codes for scanner errors. Clang can exit zero with
warnings, so the native runner checks its diagnostic stream too. Review
warnings and Scorecard/Sonar trends without a numerical score gate.
For an actionable warning add a regression and fix it before merge. For an
exception record the exact rule, input, rationale and recheck trigger, then
exercise both positive and negative cases. Never baseline secrets by value.

## Maintainer setup

1. Keep this repository public and use standard GitHub-hosted runners. Allow
   the pinned actions in the workflow. Under Settings → Actions → General set
   default workflow permissions to read-only. Keep fork write tokens and
   secrets disabled. No PAT is required.
2. Under Settings → Advanced Security enable the dependency graph, Dependabot
   alerts and security updates, secret scanning with push protection and
   private vulnerability reporting. Use **advanced** CodeQL configuration
   from this repository. Disable default setup if already enabled. Do not
   activate paid products for a private fork.
3. After merging the workflow, dispatch **Workflow security review** on main.
   Confirm all four custom reports and the three CodeQL languages in Security
   → Code scanning. Review Scorecard for unavailable API checks. A green
   CodeQL job means queries executed, not that every alert is resolved.
4. Under Settings → Rules → Rulesets protect main, require PR review and
   retain the existing required checks. Require **Pinned workflow and
   permission review**, **Scan (semgrep)**, **Scan (zwanzig)**, **Scan (osv)**,
   **Scan (gitleaks)** and **CodeQL** for each matrix language. Require
   code scanning results for CodeQL with security severity high or higher
   and other alerts at error. Do not require jobs limited to main or schedules.
   Protect release tags and rehearse the exact approved commit using the
   Caudex release dispatch before tagging.
5. Optionally create a public organization on the free
   [SonarQube Cloud OSS plan](https://docs.sonarsource.com/sonarqube-cloud/administering-sonarcloud/managing-subscription/subscription-plans).
   Import this repository on sonarcloud.io, disable automatic analysis,
   select CI analysis and create a project analysis token. Set Actions secret
   `SONAR_TOKEN` and variables `SONAR_PROJECT_KEY` and `SONAR_ORGANIZATION`
   using the imported keys. Set the organization last to enable the job.
   Dispatch on main and verify the submitted analysis in Sonar. Leave the
   organization unset if ineligible. No trial or commercial license is needed.
