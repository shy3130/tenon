#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
"""GitHub Actions check for Tenon DCO (Signed-off-by) and PR-comment CLA signing."""

from __future__ import annotations

import base64
import datetime
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request

OWNER_LOGIN = "shy3130"
CLA_VERSION = "1.0"
CLA_FILE = "CLA.md"
LEDGER_BRANCH = "cla-signatures"
LEDGER_PATH = f"signatures/v{CLA_VERSION}.json"

DCO_STATUS_CONTEXT = "Tenon DCO (Signed-off-by)"
CLA_STATUS_CONTEXT = "Tenon CLA"
BOT_MARKER = "<!-- tenon-cla-bot -->"

SIGN_PHRASE_ZH = "我已阅读 Tenon CLA 1.0 并同意签署"
SIGN_PHRASE_EN = "I have read the Tenon CLA 1.0 and hereby sign the CLA"

IDENTITY_RE = re.compile(r"[^<>\r\n]+ <[^\s<>]+@[^\s<>]+>")


def utc_now() -> str:
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def cla_sha256(repo_root: Path | None = None) -> str:
    root = repo_root or Path.cwd()
    return hashlib.sha256((root / CLA_FILE).read_bytes()).hexdigest()


def parse_trailers(message: str) -> list[tuple[str, str]]:
    proc = subprocess.run(
        ["git", "interpret-trailers", "--parse"],
        input=message if message.endswith("\n") else message + "\n",
        text=True,
        encoding="utf-8",
        capture_output=True,
        check=True,
    )
    trailers: list[tuple[str, str]] = []
    for line in proc.stdout.splitlines():
        key, sep, value = line.partition(":")
        if sep:
            trailers.append((key.strip(), value.strip()))
    return trailers


def validate_commit_dco(author_name: str, author_email: str, message: str) -> list[str]:
    authors = {f"{author_name} <{author_email}>"}
    signers: set[str] = set()
    for key, value in parse_trailers(message):
        low = key.lower()
        if low == "co-authored-by":
            authors.add(value)
        elif low == "signed-off-by":
            signers.add(value)
    return [
        f"缺少匹配的 Signed-off-by: {identity}"
        for identity in sorted(authors)
        if not IDENTITY_RE.fullmatch(identity) or identity not in signers
    ]


def normalize_phrase(line: str) -> str:
    text = re.sub(r"[。.!！]+$", "", line.strip()).strip()
    return re.sub(r"\s+", " ", text)


def is_sign_comment(body: str) -> bool:
    zh = normalize_phrase(SIGN_PHRASE_ZH)
    en = normalize_phrase(SIGN_PHRASE_EN).lower()
    for raw in body.splitlines():
        line = raw.strip()
        if not line or line.startswith(">"):
            continue
        norm = normalize_phrase(line)
        if norm == zh or norm.lower() == en:
            return True
    return False


def is_recheck_comment(body: str) -> bool:
    for raw in body.splitlines():
        line = raw.strip().lower()
        if not line or line.startswith(">"):
            continue
        if line in {"recheck", "/cla-recheck"}:
            return True
    return False


def empty_ledger() -> dict:
    return {"schema": 1, "cla_version": CLA_VERSION, "signed_contributors": []}


def has_signed(ledger: dict, github_id: int) -> bool:
    return any(
        e.get("github_id") == github_id and e.get("cla_version") == CLA_VERSION
        for e in ledger.get("signed_contributors", [])
    )


def record_signature(ledger: dict, entry: dict) -> bool:
    if has_signed(ledger, entry["github_id"]):
        return False
    ledger.setdefault("signed_contributors", []).append(entry)
    return True


def evaluate_cla(commits: list[dict], ledger: dict, owner_login: str = OWNER_LOGIN) -> dict:
    contributors: dict[int, str] = {}
    unlinked: list[str] = []

    for item in commits:
        sha = item["sha"][:10]
        author_meta = (item.get("commit") or {}).get("author") or {}
        gh_author = item.get("author")
        if not gh_author or not gh_author.get("id"):
            unlinked.append(f"`{sha}` ({author_meta.get('name', 'unknown')})")
            continue
        if gh_author.get("type") == "Bot":
            continue
        contributors[int(gh_author["id"])] = gh_author["login"]

    statuses: list[dict] = []
    unsigned: list[str] = []
    for gid, login in sorted(contributors.items(), key=lambda pair: pair[1].lower()):
        if login.lower() == owner_login.lower():
            statuses.append({"login": login, "github_id": gid, "state": "owner"})
        elif has_signed(ledger, gid):
            statuses.append({"login": login, "github_id": gid, "state": "signed"})
        else:
            statuses.append({"login": login, "github_id": gid, "state": "unsigned"})
            unsigned.append(login)

    passed = not unlinked and not unsigned
    has_external = any(s["state"] != "owner" for s in statuses) or bool(unlinked)
    return {
        "passed": passed,
        "has_external": has_external,
        "statuses": statuses,
        "unsigned": unsigned,
        "unlinked": unlinked,
    }


def render_cla_comment(repo: str, result: dict, note: str | None = None) -> str:
    cla_url = f"https://github.com/{repo}/blob/main/{CLA_FILE}"
    lines = [BOT_MARKER, f"### Tenon 贡献者协议（CLA {CLA_VERSION}）确认", ""]

    if result["passed"]:
        lines.append("✅ **已完成 CLA 签署，感谢你的贡献！**")
    else:
        lines.append("⏳ **合并前需签署一次 CLA（允许合入代码及项目方后续更改协议/商用）。**")

    if note:
        lines.extend(["", f"> {note}"])

    if result["statuses"]:
        lines.extend(["", "| GitHub 账号 | 状态 |", "| --- | --- |"])
        labels = {
            "owner": "✅ 项目发起人（免签）",
            "signed": "✅ 已签署",
            "unsigned": "⏳ 待签署",
        }
        for s in result["statuses"]:
            lines.append(f"| @{s['login']} | {labels[s['state']]} |")

    if result["unlinked"]:
        lines.extend([
            "",
            "❌ **以下提交的邮箱未绑定到 GitHub 账号**，请绑定后再提交：" + "、".join(result["unlinked"]),
        ])

    if result["unsigned"]:
        lines.extend([
            "",
            f"请阅读 [Tenon CLA {CLA_VERSION}]({cla_url})。"
            "**你保留著作权，并同意项目方合并、使用你的贡献，以及在未来变更许可证或用于闭源商业版本。**",
            "",
            "同意后，请直接在本 PR 评论区回复以下任一句（不要带引用符号 `>`，只需签一次）：",
            "",
            "```text",
            SIGN_PHRASE_ZH,
            "```",
            "",
            "```text",
            SIGN_PHRASE_EN,
            "```",
            "",
            "<sub>提示：每条提交同时需要 `git commit -s` 添加 `Signed-off-by`；如有改动可回复 `recheck` 重新检查。</sub>",
        ])

    return "\n".join(lines) + "\n"


class GitHubAPI:
    def __init__(self, repo: str, token: str):
        self.repo = repo
        self.token = token
        self.api_base = os.environ.get("GITHUB_API_URL", "https://api.github.com").rstrip("/")

    def request(self, method: str, path: str, payload: dict | None = None, allow_404: bool = False):
        url = path if path.startswith("http") else f"{self.api_base}{path}"
        data = json.dumps(payload).encode("utf-8") if payload is not None else None
        headers = {
            "Accept": "application/vnd.github+json",
            "Authorization": f"Bearer {self.token}",
            "X-GitHub-Api-Version": "2022-11-28",
            "User-Agent": "tenon-cla-dco-bot",
        }
        if data is not None:
            headers["Content-Type"] = "application/json"
        req = urllib.request.Request(url, data=data, headers=headers, method=method)
        try:
            with urllib.request.urlopen(req, timeout=20) as resp:
                raw = resp.read().decode("utf-8")
                return json.loads(raw) if raw else None
        except urllib.error.HTTPError as exc:
            if allow_404 and exc.code == 404:
                return None
            detail = exc.read().decode("utf-8", errors="replace")
            raise RuntimeError(f"GitHub API {method} {path} failed ({exc.code}): {detail}") from exc

    def paginate(self, path: str) -> list[dict]:
        items: list[dict] = []
        page = 1
        while True:
            sep = "&" if "?" in path else "?"
            batch = self.request("GET", f"{path}{sep}per_page=100&page={page}")
            if not batch:
                break
            items.extend(batch)
            if len(batch) < 100:
                break
            page += 1
        return items

    def get_pr(self, pr_number: int) -> dict:
        return self.request("GET", f"/repos/{self.repo}/pulls/{pr_number}")

    def get_pr_commits(self, pr_number: int) -> list[dict]:
        return self.paginate(f"/repos/{self.repo}/pulls/{pr_number}/commits")

    def set_commit_status(self, sha: str, context: str, state: str, description: str) -> None:
        self.request(
            "POST",
            f"/repos/{self.repo}/statuses/{sha}",
            {"state": state, "context": context, "description": description[:140]},
        )

    def upsert_bot_comment(self, pr_number: int, body: str) -> None:
        for comment in self.paginate(f"/repos/{self.repo}/issues/{pr_number}/comments"):
            if BOT_MARKER in (comment.get("body") or ""):
                if comment.get("body") != body:
                    self.request("PATCH", f"/repos/{self.repo}/issues/comments/{comment['id']}", {"body": body})
                return
        self.request("POST", f"/repos/{self.repo}/issues/{pr_number}/comments", {"body": body})

    def load_ledger(self) -> tuple[dict, str | None, bool]:
        ref = self.request("GET", f"/repos/{self.repo}/git/ref/heads/{LEDGER_BRANCH}", allow_404=True)
        if ref is None:
            return empty_ledger(), None, False
        data = self.request(
            "GET",
            f"/repos/{self.repo}/contents/{LEDGER_PATH}?ref={urllib.parse.quote(LEDGER_BRANCH)}",
            allow_404=True,
        )
        if data is None:
            return empty_ledger(), None, True
        return json.loads(base64.b64decode(data["content"]).decode("utf-8")), data["sha"], True

    def save_ledger(self, ledger: dict, file_sha: str | None, branch_exists: bool, message: str) -> None:
        content_text = json.dumps(ledger, indent=2, ensure_ascii=False) + "\n"
        if not branch_exists:
            blob = self.request("POST", f"/repos/{self.repo}/git/blobs", {"content": content_text, "encoding": "utf-8"})
            tree = self.request(
                "POST",
                f"/repos/{self.repo}/git/trees",
                {"tree": [{"path": LEDGER_PATH, "mode": "100644", "type": "blob", "sha": blob["sha"]}]},
            )
            commit = self.request(
                "POST",
                f"/repos/{self.repo}/git/commits",
                {"message": message, "tree": tree["sha"], "parents": []},
            )
            self.request(
                "POST",
                f"/repos/{self.repo}/git/refs",
                {"ref": f"refs/heads/{LEDGER_BRANCH}", "sha": commit["sha"]},
            )
            return

        payload = {
            "message": message,
            "content": base64.b64encode(content_text.encode("utf-8")).decode("ascii"),
            "branch": LEDGER_BRANCH,
        }
        if file_sha:
            payload["sha"] = file_sha
        self.request("PUT", f"/repos/{self.repo}/contents/{LEDGER_PATH}", payload)


def run_dco_push(event: dict) -> int:
    before = event.get("before", "")
    after = event.get("after", "HEAD")
    rev_spec = after
    if before and before.strip("0"):
        if subprocess.run(["git", "cat-file", "-e", f"{before}^{{commit}}"], capture_output=True).returncode == 0:
            rev_spec = f"{before}..{after}"

    oids = subprocess.check_output(
        ["git", "rev-list", "--reverse", "--end-of-options", rev_spec, "--"],
        text=True,
        encoding="utf-8",
    ).splitlines() or [after]

    failures: list[str] = []
    for oid in oids:
        raw = subprocess.check_output(
            ["git", "show", "-s", "--no-show-signature", "--format=%an%x00%ae%x00%B", oid],
            text=True,
            encoding="utf-8",
        )
        name, email, message = raw.split("\0", 2)
        for err in validate_commit_dco(name, email, message):
            failures.append(f"{oid[:10]}: {err}")

    if failures:
        print("DCO (Signed-off-by) 检查未通过：", file=sys.stderr)
        for line in failures:
            print(f"  - {line}", file=sys.stderr)
        return 1
    print(f"DCO (Signed-off-by) 检查通过，共核对 {len(oids)} 条提交。")
    return 0


def run_dco_pr(api: GitHubAPI, event: dict) -> int:
    pr = event["pull_request"]
    commits = api.get_pr_commits(int(pr["number"]))
    failures: list[str] = []
    for item in commits:
        commit_obj = item.get("commit", {})
        author = commit_obj.get("author") or {}
        for err in validate_commit_dco(author.get("name", ""), author.get("email", ""), commit_obj.get("message", "")):
            failures.append(f"{item['sha'][:10]}: {err}")

    head_sha = pr["head"]["sha"]
    if failures:
        api.set_commit_status(head_sha, DCO_STATUS_CONTEXT, "failure", f"有 {len(failures)} 处缺少匹配的 Signed-off-by")
        print("DCO (Signed-off-by) 检查未通过：", file=sys.stderr)
        for line in failures:
            print(f"  - {line}", file=sys.stderr)
        return 1

    api.set_commit_status(head_sha, DCO_STATUS_CONTEXT, "success", f"全部 {len(commits)} 条提交均包含 Signed-off-by")
    print(f"DCO (Signed-off-by) 检查通过，共核对 {len(commits)} 条提交。")
    return 0


def run_cla(api: GitHubAPI, event_name: str, event: dict) -> int:
    if event_name == "issue_comment":
        issue = event.get("issue", {})
        if issue.get("pull_request") is None or issue.get("state") != "open":
            return 0
        comment = event.get("comment", {})
        body = comment.get("body") or ""
        sign_match = is_sign_comment(body)
        if not (sign_match or is_recheck_comment(body)):
            return 0
        pr_number = int(issue["number"])
        pr = api.get_pr(pr_number)
    else:
        pr = event["pull_request"]
        if pr.get("state") != "open":
            return 0
        pr_number = int(pr["number"])
        comment = None
        sign_match = False

    commits = api.get_pr_commits(pr_number)
    ledger, file_sha, branch_exists = api.load_ledger()
    pre = evaluate_cla(commits, ledger)
    note: str | None = None

    if sign_match and comment is not None:
        signer = comment.get("user") or {}
        author_ids = {s["github_id"] for s in pre["statuses"] if s["state"] != "owner"}
        if signer.get("type") != "User":
            note = "机器人账号不能签署 CLA。"
        elif int(signer.get("id", -1)) not in author_ids:
            note = f"@{signer.get('login')} 不是本 PR 的外部提交作者，未写入签署记录。"
        else:
            entry = {
                "github_login": signer["login"],
                "github_id": int(signer["id"]),
                "cla_version": CLA_VERSION,
                "cla_sha256": cla_sha256(),
                "pr_number": pr_number,
                "comment_id": comment["id"],
                "comment_url": comment["html_url"],
                "signed_at": utc_now(),
            }
            if record_signature(ledger, entry):
                api.save_ledger(ledger, file_sha, branch_exists, f"Record Tenon CLA {CLA_VERSION} signature (PR #{pr_number})")
            note = f"已记录 @{signer['login']} 的 Tenon CLA {CLA_VERSION} 签署。"

    result = evaluate_cla(commits, ledger)
    head_sha = pr["head"]["sha"]
    if result["passed"]:
        api.set_commit_status(head_sha, CLA_STATUS_CONTEXT, "success", f"Tenon CLA {CLA_VERSION} 已签署")
    else:
        desc = "存在未绑定 GitHub 账号的提交邮箱" if result["unlinked"] else f"待签署 Tenon CLA {CLA_VERSION}"
        api.set_commit_status(head_sha, CLA_STATUS_CONTEXT, "failure", desc)

    if result["has_external"] or note is not None:
        api.upsert_bot_comment(pr_number, render_cla_comment(api.repo, result, note=note))

    if event_name == "pull_request_target" and not result["passed"]:
        print("CLA 尚未签署，详情已回复至 PR 评论区。", file=sys.stderr)
        return 1
    return 0


def main(argv: list[str] | None = None) -> int:
    args = argv if argv is not None else sys.argv[1:]
    if len(args) != 1 or args[0] not in {"dco", "cla"}:
        print("Usage: cla_dco.py <dco|cla>", file=sys.stderr)
        return 2

    event_name = os.environ["GITHUB_EVENT_NAME"]
    event = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text(encoding="utf-8"))
    if args[0] == "dco" and event_name == "push":
        return run_dco_push(event)

    api = GitHubAPI(os.environ["GITHUB_REPOSITORY"], os.environ["GITHUB_TOKEN"])
    return run_dco_pr(api, event) if args[0] == "dco" else run_cla(api, event_name, event)


if __name__ == "__main__":
    sys.exit(main())
