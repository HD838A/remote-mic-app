#!/usr/bin/env python3
"""Resolve a merged PR's exact-tree full-product CI proof for a main commit."""
import json
import os
import re
import subprocess
import sys
from typing import Any

REPOSITORY = os.environ.get("GITHUB_REPOSITORY", "HD838A/remote-mic-app")
GH_BIN = os.environ.get("GH_BIN", "gh")
SOURCE_BRANCH = "main"
WORKFLOW_NAME = "macOS CI"
SHA = re.compile(r"^[0-9a-f]{40}$")
PROTECTED_CI_PATHS = {
    ".github/workflows/mac-ci.yml",
    ".github/workflows/mac-release-package.yml",
    ".github/workflows/mac-preview-publication.yml",
    "scripts/resolve-release-product-proof.py",
    "scripts/verify-release-ready-main-ci.sh",
    "scripts/test-macos-release-flow.sh",
    "scripts/test-release-proof-reuse.sh",
    "scripts/verify-release-control-plane-diff.sh",
}


def fail(message: str) -> None:
    print(f"release product proof: {message}", file=sys.stderr)
    raise SystemExit(1)


def gh_json(*args: str) -> Any:
    result = subprocess.run(
        [GH_BIN, *args],
        check=False,
        capture_output=True,
        text=True,
        env=os.environ.copy(),
    )
    if result.returncode != 0:
        detail = result.stderr.strip() or result.stdout.strip()
        fail(f"GitHub query failed ({' '.join(args)}): {detail}")
    try:
        return json.loads(result.stdout)
    except json.JSONDecodeError as error:
        fail(f"GitHub query returned invalid JSON ({' '.join(args)}): {error}")


def find_pull_request(commit: str) -> dict[str, Any]:
    pulls = gh_json(
        "api",
        f"repos/{REPOSITORY}/commits/{commit}/pulls",
    )
    if not isinstance(pulls, list):
        fail("pull request lookup returned a non-list response")

    candidates = []
    for pull in pulls:
        if not isinstance(pull, dict):
            continue
        base = pull.get("base") or {}
        head = pull.get("head") or {}
        head_repo = head.get("repo") or {}
        if (
            base.get("ref") == SOURCE_BRANCH
            and pull.get("merged_at")
            and pull.get("merge_commit_sha") == commit
            and head_repo.get("full_name") == REPOSITORY
            and isinstance(head.get("sha"), str)
            and SHA.fullmatch(head["sha"])
        ):
            candidates.append(pull)

    if len(candidates) != 1:
        fail(
            f"expected one merged same-repository PR into {SOURCE_BRANCH} "
            f"for {commit}; found {len(candidates)}"
        )
    pull = candidates[0]
    if changed_files(pull["number"]) & PROTECTED_CI_PATHS:
        fail(
            "pull request changes CI/proof control files; "
            "a full main CI run is required"
        )
    return pull


def changed_files(pull_number: int) -> set[str]:
    result = subprocess.run(
        [
            GH_BIN,
            "api",
            "--paginate",
            f"repos/{REPOSITORY}/pulls/{pull_number}/files?per_page=100",
            "--jq",
            ".[].filename",
        ],
        check=False,
        capture_output=True,
        text=True,
        env=os.environ.copy(),
    )
    if result.returncode != 0:
        detail = result.stderr.strip() or result.stdout.strip()
        fail(f"pull request file lookup failed: {detail}")
    return {line for line in result.stdout.splitlines() if line}


def commit_tree(commit: str) -> str:
    payload = gh_json("api", f"repos/{REPOSITORY}/git/commits/{commit}")
    tree = payload.get("tree") if isinstance(payload, dict) else None
    tree_sha = tree.get("sha") if isinstance(tree, dict) else None
    if not isinstance(tree_sha, str) or not SHA.fullmatch(tree_sha):
        fail(f"commit {commit} has no valid tree SHA")
    return tree_sha


def step_passed(job: dict[str, Any], name: str) -> bool:
    steps = job.get("steps") or []
    return any(
        isinstance(step, dict)
        and step.get("name") == name
        and step.get("conclusion") == "success"
        for step in steps
    )


def full_product_run(run: dict[str, Any], head_sha: str, head_branch: str) -> bool:
    if (
        run.get("workflowName") != WORKFLOW_NAME
        or run.get("event") != "pull_request"
        or run.get("status") != "completed"
        or run.get("conclusion") != "success"
        or run.get("headSha") != head_sha
        or run.get("headBranch") != head_branch
    ):
        return False

    jobs = [job for job in (run.get("jobs") or []) if isinstance(job, dict)]
    by_name = {job.get("name"): job for job in jobs}

    classify = by_name.get("Classify changed files")
    if not classify or classify.get("conclusion") != "success":
        return False

    consolidated = by_name.get("Public Swift tests and dual-architecture build")
    if (
        consolidated
        and consolidated.get("status") == "completed"
        and consolidated.get("conclusion") == "success"
    ):
        if all(
            step_passed(consolidated, name)
            for name in (
                "Run Swift tests",
                "Run project self-test",
                "Run core first-voice journey gate",
                "Build release configuration (Apple Silicon)",
                "Build release configuration (Intel Ventura)",
            )
        ):
            summaries = [
                by_name.get(f"Swift tests and build ({lane})")
                for lane in ("Apple Silicon", "Intel Ventura")
            ]
            if all(
                summary
                and summary.get("status") == "completed"
                and summary.get("conclusion") == "success"
                and step_passed(summary, "Require every applicable macOS CI lane")
                for summary in summaries
            ):
                return True

    for lane in ("Apple Silicon", "Intel Ventura"):
        lane_job = by_name.get(f"Public Swift tests and build ({lane})")
        if lane_job is None:
            lane_job = by_name.get(f"Swift tests and build ({lane})")
        if not lane_job or lane_job.get("status") != "completed" or lane_job.get("conclusion") != "success":
            return False
        if not all(
            step_passed(lane_job, name)
            for name in (
                "Run Swift tests",
                "Run project self-test",
                "Build release configuration",
            )
        ):
            return False
    return True


def find_proof_run(head_sha: str, head_branch: str) -> dict[str, Any]:
    runs = gh_json(
        "run",
        "list",
        "--repo",
        REPOSITORY,
        "--workflow",
        "mac-ci.yml",
        "--commit",
        head_sha,
        "--status",
        "success",
        "--limit",
        "30",
        "--json",
        "databaseId,workflowName,headSha,headBranch,event,status,conclusion,url,updatedAt",
    )
    if not isinstance(runs, list):
        fail("CI run lookup returned a non-list response")

    candidates = [
        run
        for run in runs
        if isinstance(run, dict)
        and run.get("workflowName") == WORKFLOW_NAME
        and run.get("event") == "pull_request"
        and run.get("headSha") == head_sha
        and run.get("headBranch") == head_branch
        and run.get("status") == "completed"
        and run.get("conclusion") == "success"
    ]
    for candidate in candidates:
        run = gh_json(
            "run",
            "view",
            str(candidate["databaseId"]),
            "--repo",
            REPOSITORY,
            "--json",
            "databaseId,workflowName,event,status,conclusion,headBranch,headSha,jobs,url,updatedAt",
        )
        if isinstance(run, dict) and full_product_run(run, head_sha, head_branch):
            return run
    fail(f"no successful full-product pull_request CI run found for {head_sha}")


def main() -> None:
    if len(sys.argv) != 2:
        fail("usage: resolve-release-product-proof.py <main-commit>")
    commit = sys.argv[1]
    if not SHA.fullmatch(commit):
        fail("main commit must be a full 40-character SHA")

    pull = find_pull_request(commit)
    head = pull["head"]
    head_sha = head["sha"]
    head_branch = head.get("ref")
    if not isinstance(head_branch, str) or not head_branch:
        fail("pull request head branch is missing")

    source_tree = commit_tree(commit)
    head_tree = commit_tree(head_sha)
    if source_tree != head_tree:
        fail(
            f"merge commit tree {source_tree} differs from PR head tree {head_tree}; "
            "a fresh full-product proof is required"
        )

    run = find_proof_run(head_sha, head_branch)
    proof = {
        "schemaVersion": 1,
        "repository": REPOSITORY,
        "candidateCommit": commit,
        "sourceBranch": SOURCE_BRANCH,
        "pullRequest": pull.get("number"),
        "productProofCommit": head_sha,
        "productProofBranch": head_branch,
        "productCiRunId": run.get("databaseId"),
        "productCiRunUrl": run.get("url"),
        "productCiCompletedAt": run.get("updatedAt"),
        "sourceTreeSHA": source_tree,
        "proofKind": "pull-request-exact-tree",
    }
    print(json.dumps(proof, ensure_ascii=False, sort_keys=True))


if __name__ == "__main__":
    main()
