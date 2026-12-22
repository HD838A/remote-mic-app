"""Retry only a macOS CI job that GitHub could not assign to a hosted runner."""
import json
import os
import subprocess
from pathlib import Path
from urllib.parse import quote, urlencode

PUBLIC_JOB = "Public Swift tests and dual-architecture build"
NO_RUNNER = "The job was not acquired by Runner of type hosted even after multiple attempts"


def api(path, method="GET"):
    endpoint = f"repos/{os.environ['GITHUB_REPOSITORY']}/{path}"
    raw = subprocess.check_output(["gh", "api", "--method", method, endpoint])
    if method == "GET":
        return json.loads(raw)


def recover(run, request):
    run_id = run["id"]
    attempt = run["run_attempt"]
    if (run["path"] != ".github/workflows/mac-ci.yml" or run["status"] != "completed"
            or run["conclusion"] != "failure" or attempt >= 3):
        return "ineligible_run"

    base = f"actions/runs/{run_id}"
    jobs = request(f"{base}/attempts/{attempt}/jobs")["jobs"]
    candidates = [job for job in jobs if job["name"] == PUBLIC_JOB]
    if len(candidates) != 1:
        return "missing_or_ambiguous_job"
    job = candidates[0]
    if (job["status"] != "completed" or job["conclusion"] != "cancelled"
            or job["labels"] != ["xcode-27"] or job["runner_id"] or job["runner_name"] or job["steps"]):
        return "not_a_queue_cancellation"

    # A job-only rerun can reuse the successful classifier from the first attempt.
    classifiers = [j for j in jobs if j["name"] == "Classify changed files"]
    if not classifiers and attempt == 2:
        first = request(f"{base}/attempts/1/jobs")["jobs"]
        classifiers = [j for j in first if j["name"] == "Classify changed files"]
    if len(classifiers) != 1 or classifiers[0]["conclusion"] != "success":
        return "classification_not_verified"

    job_id = job["id"]
    notes = request(f"check-runs/{job_id}/annotations")
    if not any(note["annotation_level"] == "failure" and note["message"] == NO_RUNNER for note in notes):
        return "no_hosted_runner_annotation"

    branch, sha, event = run["head_branch"], run["head_sha"], run["event"]
    if not run.get("head_repository") or not branch:
        return "missing_source"
    source = run["head_repository"]["full_name"]
    if event == "pull_request":
        # The workflow_run payload can contain an empty pull_requests array for forks.
        owner = source.split("/")[0]
        query = urlencode({"state": "open", "base": "main", "head": f"{owner}:{branch}"})
        pulls = request(f"pulls?{query}")
        if not any(p["head"]["sha"] == sha and (p["head"]["repo"] or {}).get("full_name") == source
                   for p in pulls):
            return "closed_or_superseded_pr"
    elif event == "push" and (branch == "main" or branch.startswith("hotfix/")):
        if request(f"branches/{quote(branch, safe='')}")["commit"]["sha"] != sha:
            return "superseded_push"
    else:
        return "unsupported_trigger"

    query = urlencode({"head_sha": sha, "event": event, "per_page": 100})
    runs = request(f"actions/workflows/{run['workflow_id']}/runs?{query}")["workflow_runs"]
    if any(r["id"] > run_id and r["head_branch"] == branch
           and (r.get("head_repository") or {}).get("full_name") == source for r in runs):
        return "newer_run"

    # Recheck immediately before writing, including for duplicate workflow_run deliveries.
    current = request(base)
    if (current["run_attempt"] != attempt or current["status"] != "completed"
            or current["conclusion"] != "failure" or current["head_sha"] != sha):
        return "run_changed"
    request(f"actions/jobs/{job_id}/rerun", "POST")
    return f"rerun_requested job={job_id} next_attempt={attempt + 1}"


if __name__ == "__main__":
    payload = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text())
    run = payload["workflow_run"]
    print(f"mac-ci run={run['id']} attempt={run['run_attempt']}", flush=True)
    print("result=" + recover(run, api))
