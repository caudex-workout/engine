import assert from "node:assert/strict";
import test from "node:test";
import { recover, scan } from "../tools/repo/recover-native.mjs";

function scenario() {
  const run = {
    id: 42, path: ".github/workflows/ci.yml", conclusion: "failure", run_attempt: 1,
    head_repository: { id: 7, owner: { login: "owner" } }, head_branch: "main",
    head_sha: "abc", event: "push", pull_requests: [],
  };
  const job = {
    id: 99, name: "Native compatibility (macos-latest)", conclusion: "cancelled",
    steps: [], runner_name: "",
  };
  const annotation = {
    annotation_level: "failure",
    message: "The job was not acquired by Runner of type hosted even after multiple attempts",
  };
  const latest = { status: "completed", conclusion: "failure", run_attempt: 1 };
  const pulls = [{ number: 8, head: { repo: { id: 7 }, ref: "fix/ci", sha: "abc" } }];
  const writes = [];
  async function api(path, method) {
    if (method === "POST") return writes.push(path);
    switch (path) {
      case `actions/runs/42/attempts/${run.run_attempt}/jobs?per_page=100`: return { jobs: [job] };
      case "check-runs/99/annotations": return [annotation];
      case "branches/main": return { commit: { sha: "abc" } };
      case "pulls?state=open&head=owner%3Afix%2Fci&per_page=100": return pulls;
      case "actions/runs/42": return latest;
      default: assert.fail(path);
    }
  }
  return { run, job, annotation, latest, pulls, writes, api };
}

test("retry only the unassigned macOS job on attempts one and two", async () => {
  for (const attempt of [1, 2]) {
    const s = scenario();
    s.run.run_attempt = s.latest.run_attempt = attempt;
    if (attempt === 2) s.job.conclusion = "failure";
    await recover(s.run, s.api);
    assert.deepEqual(s.writes, ["actions/jobs/99/rerun"]);
  }
});

for (const [name, change] of Object.entries({
  "exhausted retries": s => s.run.run_attempt = s.latest.run_attempt = 3,
  "cancelled workflow": s => s.run.conclusion = "cancelled",
  "different workflow": s => s.run.path = ".github/workflows/other.yml",
  "Windows job": s => s.job.name = "Native compatibility (windows-latest)",
  "assigned runner": s => s.job.runner_name = "hosted",
  "build failure": s => s.job.steps.push({ conclusion: "failure" }),
  "ordinary cancellation": s => s.annotation.message = "Cancelled",
  "notice only": s => s.annotation.annotation_level = "notice",
  "newer push": s => s.run.head_sha = "old",
  "manual rerun": s => s.latest.run_attempt++,
  "rerun in progress": s => s.latest.status = "in_progress",
})) {
  test(`skip ${name}`, async () => {
    const s = scenario();
    change(s);
    await recover(s.run, s.api);
    assert.deepEqual(s.writes, []);
  });
}

test("require a current open PR even when fork association is missing", async () => {
  const s = scenario();
  Object.assign(s.run, { event: "pull_request", head_branch: "fix/ci" });
  await recover(s.run, s.api);
  assert.deepEqual(s.writes, ["actions/jobs/99/rerun"]);
  s.writes.length = 0;
  s.run.pull_requests = [{ number: 9 }];
  await recover(s.run, s.api);
  s.run.pull_requests = [{ number: 8 }];
  s.pulls[0].head.sha = "new";
  await recover(s.run, s.api);
  s.pulls.length = 0;
  await recover(s.run, s.api);
  assert.deepEqual(s.writes, []);
});

test("scan only recent Required CI failures and isolate API errors", async () => {
  const s = scenario();
  const now = Date.parse("2026-12-29T15:00:00Z");
  await assert.rejects(scan(async (path, method) => {
    if (path.startsWith("actions/workflows/")) {
      assert.equal(path, "actions/workflows/ci.yml/runs?status=failure&per_page=100&created=%3E%3D2026-12-29T12%3A00%3A00.000Z");
      return { workflow_runs: [{ ...s.run, id: 41 }, s.run] };
    }
    if (path.startsWith("actions/runs/41/")) throw new Error("API unavailable");
    return s.api(path, method);
  }, now), AggregateError);
  assert.deepEqual(s.writes, ["actions/jobs/99/rerun"]);
});
