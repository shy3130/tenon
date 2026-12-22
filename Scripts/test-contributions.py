#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
"""End-to-end local Git tests. Only disposable repositories and synthetic data."""

import json
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest

SCRIPT = Path(__file__).resolve().with_name("contributions.py")
AUTHOR = "Example <user@example.org>"


class ContributionTests(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory(prefix="tenon-review-")
        self.addCleanup(tmp.cleanup)
        self.repo = Path(tmp.name) / "repo"
        self.repo.mkdir()
        self.receipt = self.repo.parent / "sample"
        self.receipt.write_text("synthetic test only", encoding="utf-8")
        self.env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
        self.env.update(GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1",
                        GIT_TERMINAL_PROMPT="0", LC_ALL="C")
        self.git("init", "-q", "-b", "main")
        self.git("config", "user.name", "Example")
        self.git("config", "user.email", "user@example.org")
        self.tool("install", "--maintainer")

    def invoke(self, *argv, fails=None):
        p = subprocess.run(argv, cwd=self.repo, env=self.env, capture_output=True,
                           encoding="utf-8", timeout=12)
        if fails:
            self.assertNotEqual(p.returncode, 0, p.stdout)
            self.assertIn(fails, p.stderr)
        else:
            self.assertEqual(p.returncode, 0, p.stderr)
        return p.stdout.strip()

    def git(self, *args, **options):
        return self.invoke("git", *args, **options)

    def tool(self, *args, **options):
        return self.invoke(sys.executable, SCRIPT, *args, **options)

    def commit(self, *args, **options):
        return self.git("commit", "--allow-empty", "-m", "Example change", *args, **options)

    def test_requires_both_then_allows_signed_commit(self):
        self.commit(fails="Signed-off-by")
        self.commit("-s", fails="CLA")
        self.tool("approve", AUTHOR, self.receipt)
        self.commit("-s")
        self.tool("check", "HEAD")
        record = json.loads((self.repo / ".git/tenon-cla.json").read_text())
        self.assertEqual(record[AUTHOR]["version"], "1.0")
        self.assertNotIn("synthetic", str(record))
        self.assertEqual(self.git("status", "--porcelain"), "")

    def test_wrong_identity_and_body_text(self):
        self.commit("-m", "Signed-off-by: Other <other@example.org>", fails="Signed-off-by")
        self.commit("-m", "Signed-off-by: " + AUTHOR, "-m", "Not a trailer.", fails="Signed-off-by")
        self.commit("-s", "-m", "Co-authored-by: Other <other@example.org>", fails="Signed-off-by")
        self.tool("approve", AUTHOR, self.receipt)
        self.commit("-m", "Co-authored-by: Other <other@example.org>\n"
                    "Signed-off-by: Other <other@example.org>", "-s", fails="CLA")

    def test_fast_forward_checks_every_new_commit(self):
        self.tool("approve", AUTHOR, self.receipt)
        self.commit("-s")
        original = self.git("rev-parse", "main")
        self.git("switch", "-c", "feature")
        self.commit("--no-verify")
        self.commit("-s")
        self.tool("check", "main..feature", fails="Signed-off-by")
        self.git("switch", "main")
        self.git("merge", "--ff-only", "feature", fails="Signed-off-by")
        self.assertEqual(self.git("rev-parse", "main"), original)

    def test_signoff_does_not_stand_in_for_review(self):
        self.git("switch", "-c", "feature")
        self.commit("-s")
        self.git("branch", "main", "feature", fails="CLA")
        self.tool("approve", AUTHOR, self.receipt)
        self.git("branch", "main", "feature")
        self.tool("check", "main")

    def test_private_storage_and_hook_conflict(self):
        private = self.repo / "private.txt"
        private.write_text("fixture")
        self.tool("approve", AUTHOR, private, fails="仓库之外")
        hook = self.repo / ".git/hooks/commit-msg"
        hook.write_text("existing hook")
        self.tool("install", fails="未覆盖")
        self.assertEqual(hook.read_text(), "existing hook")

    def test_approve_esign_flow(self):
        self.tool("approve-esign", AUTHOR, "https://example.com/not-github", fails="评论链接")
        url = "https://github.com/shy3130/tenon/pull/7#issuecomment-999"
        self.tool("approve-esign", AUTHOR, url)
        self.commit("-s")
        self.tool("check", "HEAD")
        record = json.loads((self.repo / ".git/tenon-cla.json").read_text())
        self.assertEqual(record[AUTHOR]["mode"], "pr-comment")
        self.assertEqual(record[AUTHOR]["comment_url"], url)


class GitHubClaDcoTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        import importlib.util
        root = Path(__file__).resolve().parents[1]
        spec = importlib.util.spec_from_file_location("cla_dco", root / ".github/scripts/cla_dco.py")
        cls.mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(cls.mod)

    def make_commit(self, sha, name, email, msg, login=None, uid=None):
        return {
            "sha": sha,
            "commit": {"author": {"name": name, "email": email}, "message": msg},
            "author": {"login": login, "id": uid, "type": "User"} if login else None,
        }

    def test_dco_validation(self):
        self.assertEqual(self.mod.validate_commit_dco("Alice", "a@example.org", "Fix\n\nSigned-off-by: Alice <a@example.org>"), [])
        self.assertTrue(self.mod.validate_commit_dco("Alice", "a@example.org", "Fix without signoff"))
        self.assertTrue(self.mod.validate_commit_dco("Alice", "a@example.org", "Signed-off-by: Alice <a@example.org>\n\nNot trailer"))

    def test_sign_phrase_matching(self):
        self.assertTrue(self.mod.is_sign_comment("我已阅读 Tenon CLA 1.0 并同意签署。"))
        self.assertTrue(self.mod.is_sign_comment("I have read the Tenon CLA 1.0 and hereby sign the CLA."))
        self.assertFalse(self.mod.is_sign_comment("> 我已阅读 Tenon CLA 1.0 并同意签署"))
        self.assertFalse(self.mod.is_sign_comment("LGTM"))

    def test_unlinked_commit_and_owner_exempt(self):
        unlinked = [self.make_commit("1111111111", "Ghost", "g@example.org", "Fix\n\nSigned-off-by: Ghost <g@example.org>")]
        self.assertFalse(self.mod.evaluate_cla(unlinked, self.mod.empty_ledger())["passed"])

        owner = [self.make_commit("2222222222", "shy3130", "shy3130@qq.com", "Fix\n\nSigned-off-by: shy3130 <shy3130@qq.com>", "shy3130", 1)]
        res = self.mod.evaluate_cla(owner, self.mod.empty_ledger())
        self.assertTrue(res["passed"])
        self.assertFalse(res["has_external"])

    def test_pr_comment_sign_end_to_end(self):
        class FakeAPI:
            def __init__(self):
                self.repo = "shy3130/tenon"
                self.ledger = GitHubClaDcoTests.mod.empty_ledger()
                self.statuses = []
                self.comments = []
                self.saved = 0
                self.pr = {"number": 12, "state": "open", "head": {"sha": "deadbeef"}}
                self.commits = [
                    {
                        "sha": "deadbeef0000",
                        "commit": {"author": {"name": "Alice", "email": "a@example.org"}, "message": "Fix\n\nSigned-off-by: Alice <a@example.org>"},
                        "author": {"login": "alice", "id": 202, "type": "User"},
                    }
                ]

            def get_pr(self, _n):
                return self.pr

            def get_pr_commits(self, _n):
                return self.commits

            def load_ledger(self):
                return self.ledger, ("sha1" if self.saved else None), (self.saved > 0)

            def save_ledger(self, ledger, _sha, _exists, _msg):
                self.ledger = ledger
                self.saved += 1

            def set_commit_status(self, sha, context, state, desc):
                self.statuses.append((sha, context, state, desc))

            def upsert_bot_comment(self, pr_num, body):
                self.comments.append((pr_num, body))

        api = FakeAPI()
        self.assertEqual(self.mod.run_cla(api, "pull_request_target", {"pull_request": api.pr}), 1)
        self.assertEqual(api.statuses[-1][2], "failure")

        # Non-author cannot sign on behalf of the PR author.
        self.mod.run_cla(api, "issue_comment", {
            "issue": {"number": 12, "state": "open", "pull_request": {}},
            "comment": {"id": 1, "html_url": "https://github.com/shy3130/tenon/pull/12#issuecomment-1", "body": self.mod.SIGN_PHRASE_ZH, "user": {"login": "mallory", "id": 999, "type": "User"}},
        })
        self.assertEqual(api.saved, 0)
        self.assertEqual(api.statuses[-1][2], "failure")

        # PR author signs once -> passes.
        self.assertEqual(self.mod.run_cla(api, "issue_comment", {
            "issue": {"number": 12, "state": "open", "pull_request": {}},
            "comment": {"id": 2, "html_url": "https://github.com/shy3130/tenon/pull/12#issuecomment-2", "body": self.mod.SIGN_PHRASE_ZH, "user": {"login": "alice", "id": 202, "type": "User"}},
        }), 0)
        self.assertEqual(api.saved, 1)
        self.assertEqual(api.statuses[-1][2], "success")


if __name__ == "__main__":
    unittest.main()
