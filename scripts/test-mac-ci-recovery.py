"""Replay GitHub Actions metadata without credentials, network access or a live rerun."""
import copy
import os
import runpy
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

module = runpy.run_path(str(Path(__file__).with_name("recover-mac-ci.py")))
recover = module["recover"]


class RecoveryTests(unittest.TestCase):
    def setUp(self):
        self.run = {
            "id": 42, "workflow_id": 12, "path": ".github/workflows/mac-ci.yml",
            "event": "pull_request", "status": "completed", "conclusion": "failure",
            "run_attempt": 1, "head_sha": "a" * 40, "head_branch": "feature/test",
            "head_repository": {"full_name": "contributor/project"}, "pull_requests": [],
        }
        self.job = {
            "id": 17, "name": "Public Swift tests and dual-architecture build",
            "status": "completed", "conclusion": "cancelled", "runner_id": 0,
            "runner_name": "", "labels": ["xcode-27"], "steps": [],
        }
        self.classify = {"name": "Classify changed files", "conclusion": "success"}
        self.pr = {"head": {"repo": self.run["head_repository"], "sha": self.run["head_sha"]}}
        self.notes = [{"annotation_level": "failure", "message":
                       "The job was not acquired by Runner of type hosted even after multiple attempts"}]
        self.data = {
            "actions/runs/42/attempts/1/jobs": {"jobs": [self.classify, self.job]},
            "check-runs/17/annotations": self.notes,
            "pulls?state=open&base=main&head=contributor%3Afeature%2Ftest": [self.pr],
            "actions/runs/42": self.run.copy(),
        }
        self.runs = [self.run]
        self.api = Mock(side_effect=self.request)

    def request(self, path, method="GET"):
        if method == "POST":
            return None
        if path.startswith("actions/workflows/12/runs?"):
            self.assertIn("head_sha=" + self.run["head_sha"], path)
            self.assertIn("event=" + self.run["event"], path)
            return {"workflow_runs": self.runs}
        return self.data[path]

    def check(self, expected=False):
        recover(self.run, self.api)
        writes = [call.args for call in self.api.call_args_list if len(call.args) == 2]
        self.assertEqual(writes, [("actions/jobs/17/rerun", "POST")] if expected else [])
        self.api.reset_mock()

    def test_fork_with_empty_pr_metadata_retries_the_upstream_job(self):
        self.check(True)

    def test_partial_second_attempt_and_cap(self):
        self.run["run_attempt"] = 2
        self.data["actions/runs/42"]["run_attempt"] = 2
        self.data["actions/runs/42/attempts/2/jobs"] = {"jobs": [self.job]}
        self.check(True)
        self.run["run_attempt"] = 3
        self.data["actions/runs/42"]["run_attempt"] = 3
        self.check()

    def test_other_failures_and_cancellations_do_not_retry(self):
        original = copy.deepcopy(self.job)
        for changes in [
            {"runner_id": 123}, {"runner_name": "hosted"}, {"steps": [{"conclusion": "failure"}]},
            {"conclusion": "failure"}, {"labels": ["ubuntu-latest"]}, {"name": "Other job"},
        ]:
            with self.subTest(changes=changes):
                self.job.update(changes)
                self.check()
                self.job.update(original)
        self.notes[0]["message"] = "The operation was canceled."
        self.check()
        self.notes.clear()
        self.check()

    def test_wrong_workflow_cancelled_run_or_failed_classification(self):
        self.run["path"] = ".github/workflows/mac-release-package.yml"
        self.check()
        self.run["path"] = ".github/workflows/mac-ci.yml"
        self.run["conclusion"] = "cancelled"
        self.check()
        self.run["conclusion"] = "failure"
        self.classify["conclusion"] = "failure"
        self.check()

    def test_stale_or_closed_pr_and_duplicate_delivery(self):
        self.pr["head"]["sha"] = "b" * 40
        self.check()
        self.pr["head"]["sha"] = self.run["head_sha"]
        self.runs.insert(0, dict(self.run, id=43))
        self.check()
        self.runs.pop(0)
        self.data["actions/runs/42"]["run_attempt"] = 2
        self.check()
        self.data["actions/runs/42"]["run_attempt"] = 1
        self.pr["head"]["repo"] = {"full_name": "other/project"}
        self.check()
        self.data["pulls?state=open&base=main&head=contributor%3Afeature%2Ftest"] = []
        self.check()

    def test_gh_only_posts_to_original_job(self):
        with patch.dict(os.environ, {"GITHUB_REPOSITORY": "owner/project"}), patch(
            "subprocess.check_output", return_value=b""
        ) as command:
            module["api"]("actions/jobs/17/rerun", "POST")
            command.assert_called_once_with(
                ["gh", "api", "--method", "POST", "repos/owner/project/actions/jobs/17/rerun"]
            )

    def test_api_error_cannot_trigger_recovery(self):
        del self.data["check-runs/17/annotations"]
        with self.assertRaises(KeyError):
            recover(self.run, self.api)
        self.assertTrue(all(len(call.args) == 1 for call in self.api.call_args_list))

    def test_push_requires_current_branch_tip(self):
        self.run.update(event="push", head_branch="main")
        self.data["branches/main"] = {"commit": {"sha": self.run["head_sha"]}}
        self.check(True)
        self.data["branches/main"]["commit"]["sha"] = "b" * 40
        self.check()


if __name__ == "__main__":
    unittest.main()
