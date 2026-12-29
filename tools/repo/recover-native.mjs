import { pathToFileURL } from "node:url";

const acquisitionError = "The job was not acquired by Runner of type hosted even after multiple attempts";

async function currentHead(run, api) {
  if (run.event === "pull_request") {
    // Fork events may omit the associated PR. Resolve it without loading PR code.
    const head = encodeURIComponent(`${run.head_repository.owner.login}:${run.head_branch}`);
    const pulls = await api(`pulls?state=open&head=${head}&per_page=100`);
    return pulls.some(pr => pr.head.repo?.id === run.head_repository.id &&
      pr.head.sha === run.head_sha && pr.head.ref === run.head_branch &&
      (!run.pull_requests.length || run.pull_requests.some(p => p.number === pr.number)));
  }
  if (run.event !== "push" && run.event !== "workflow_dispatch") return false;
  const branch = await api(`branches/${encodeURIComponent(run.head_branch)}`);
  return branch.commit.sha === run.head_sha;
}

export async function recover(run, api) {
  if (run.path !== ".github/workflows/ci.yml" || run.conclusion !== "failure" ||
      ![1, 2, 3].includes(run.run_attempt) || !run.head_repository) return "Ineligible run";
  const path = `actions/runs/${run.id}`;
  const { jobs } = await api(`${path}/attempts/${run.run_attempt}/jobs?per_page=100`);
  const job = jobs.find(j => j.name === "Native compatibility (macos-latest)");
  if (!["cancelled", "failure"].includes(job?.conclusion) || job.runner_name !== "" || job.steps?.length !== 0)
    return "No unassigned macOS failure";
  const annotations = await api(`check-runs/${job.id}/annotations`);
  if (!annotations.some(a => a.annotation_level === "failure" && a.message === acquisitionError))
    return "No hosted runner acquisition error";
  if (run.run_attempt === 3) return "Retry limit reached. Required CI remains failed.";
  if (!await currentHead(run, api)) return "Revision is no longer current";
  const latest = await api(path);
  if (latest.run_attempt !== run.run_attempt || latest.status !== "completed" ||
      latest.conclusion !== "failure") return "Attempt already superseded";
  await api(`actions/jobs/${job.id}/rerun`, "POST");
  return `Requested macOS retry ${run.run_attempt} of 2 for run ${run.id}`;
}

export async function scan(api, now = Date.now()) {
  // Bound API work and avoid reviving historical failures when recovery is enabled.
  const since = new Date(now - 3 * 60 * 60 * 1000).toISOString();
  const { workflow_runs: runs } = await api(
    `actions/workflows/ci.yml/runs?status=failure&per_page=100&created=${encodeURIComponent(">=" + since)}`,
  );
  const errors = [];
  for (const run of runs) {
    try {
      console.log(`Run ${run.id}: ${await recover(run, api)}`);
    } catch (error) {
      errors.push(new Error(`Recovery failed for run ${run.id}`, { cause: error }));
    }
  }
  if (errors.length) throw new AggregateError(errors, "Some recovery checks failed");
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const { GITHUB_API_URL, GITHUB_REPOSITORY, GH_TOKEN } = process.env;
  await scan(async (path, method = "GET") => {
    const response = await fetch(`${GITHUB_API_URL}/repos/${GITHUB_REPOSITORY}/${path}`, {
      method, headers: { Authorization: `Bearer ${GH_TOKEN}` }, redirect: "error",
    });
    if (!response.ok) throw new Error(`GitHub API ${method} failed with HTTP ${response.status}`);
    if (method === "GET") return response.json();
  });
}
