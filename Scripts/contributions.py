#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
"""Tenon contribution checks. Install trusted copies outside the working tree."""

import argparse
import datetime
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys

OWNER = "shy3130 <shy3130@qq.com>"
CLA_VERSION = "1.0"
IDENTITY = re.compile(r"[^<>\r\n]+ <[^\s<>]+@[^\s<>]+>")


def git(*args, data=None):
    return subprocess.check_output(
        ["git", "--no-replace-objects", *args], input=data, text=True,
        encoding="utf-8"
    ).rstrip("\n")


def private_dir():
    return Path(git("rev-parse", "--git-common-dir")).resolve()


def install(maintainer):
    # A checked-out branch must not be able to replace the running hooks.
    if subprocess.run(["git", "config", "--get", "core.hooksPath"],
                      stdout=subprocess.DEVNULL).returncode != 1:
        raise ValueError("已设置 core.hooksPath，请手动整合现有钩子。")
    hooks = private_dir() / "hooks"
    hooks.mkdir(exist_ok=True)
    targets = [hooks / "commit-msg"]
    if maintainer:
        targets.append(hooks / "reference-transaction")
    source = Path(__file__).read_bytes()
    marker = b'"""Tenon contribution checks.'
    for path in targets:
        if path.is_symlink() or (path.exists() and marker not in path.read_bytes()[:250]):
            raise ValueError(f"已存在其他钩子，未覆盖 {path}")
    for path in targets:
        path.write_bytes(source)
        path.chmod(0o755)
        print(f"已安装 {path.name}")


def registry():
    return private_dir() / "tenon-cla.json"


def approvals():
    path = registry()
    return json.loads(path.read_text(encoding="utf-8")) if path.exists() else {}


def write_approvals(records):
    target = registry()
    tmp = target.with_suffix(".tmp")
    with tmp.open("x", encoding="utf-8") as f:
        os.fchmod(f.fileno(), 0o600)
        json.dump(records, f, indent=2, ensure_ascii=False)
        f.write("\n")
    tmp.replace(target)


def approve(identity, evidence):
    # Human review happens first. Retain only the receipt, never the signed form.
    if not IDENTITY.fullmatch(identity):
        raise ValueError("请填写与 Git 完全一致的 Name <email>。")
    root = Path(git("rev-parse", "--show-toplevel")).resolve()
    path = evidence.expanduser().resolve(strict=True)
    if root in path.parents or private_dir() in path.parents:
        raise ValueError("请将签署件放在仓库之外的私密位置。")
    if not path.is_file() or path.stat().st_size == 0:
        raise ValueError("签署件必须为非空文件。")
    records = approvals()
    records[identity] = dict(version=CLA_VERSION, mode="written",
                             reviewed=datetime.date.today().isoformat(),
                             sha256=hashlib.sha256(path.read_bytes()).hexdigest())
    write_approvals(records)
    print(f"已登记 Tenon CLA {CLA_VERSION}（书面签署）。请另行保管签署件及确认记录。")


def approve_esign(identity, comment_url):
    if not IDENTITY.fullmatch(identity):
        raise ValueError("请填写与 Git 完全一致的 Name <email>。")
    if not re.fullmatch(r"https://github\.com/[^/\s]+/[^/\s]+/pull/\d+#issuecomment-\d+", comment_url):
        raise ValueError("请提供完整的 GitHub PR 评论链接（https://github.com/<owner>/<repo>/pull/<n>#issuecomment-<id>）。")
    records = approvals()
    records[identity] = dict(version=CLA_VERSION, mode="pr-comment",
                             reviewed=datetime.date.today().isoformat(),
                             comment_url=comment_url)
    write_approvals(records)
    print(f"已登记 Tenon CLA {CLA_VERSION}（GitHub PR 电子签署）。")


def validate(author, message, records=None):
    # Git parses the final trailer block, not a matching string in prose or a diff.
    authors = {author}
    signers = set()
    for line in git("interpret-trailers", "--parse", data=message).splitlines():
        key, _, value = line.partition(":")
        if key.lower() == "co-authored-by":
            authors.add(value.strip())
        elif key.lower() == "signed-off-by":
            signers.add(value.strip())
    for identity in sorted(authors):
        if not IDENTITY.fullmatch(identity) or identity not in signers:
            raise ValueError(f"缺少匹配的 Signed-off-by: {identity}。请由作者本人执行 git commit -s。")
        if records is not None and identity != OWNER:
            if records.get(identity, {}).get("version") != CLA_VERSION:
                raise ValueError(f"{identity} 尚未登记 Tenon CLA {CLA_VERSION}，请先核验签署件。")


def check(revisions):
    records = approvals()
    commits = git("rev-list", "--reverse", "--end-of-options", revisions, "--").splitlines()
    for oid in commits:
        payload = git("show", "-s", "--no-show-signature", "--format=%an <%ae>%x00%B", oid)
        author, message = payload.split("\0", 1)
        try:
            validate(author, message + "\n", records)
        except ValueError as e:
            raise ValueError(f"{oid[:12]} {e}") from e
    return len(commits)


def main():
    hook = Path(__file__).name
    if hook == "commit-msg":
        author = git("var", "GIT_AUTHOR_IDENT").rsplit(" ", 2)[0]
        validate(author, Path(sys.argv[1]).read_text(encoding="utf-8"))
        return
    if hook == "reference-transaction":
        if sys.argv[1] == "prepared":
            for line in sys.stdin:
                old, new, ref = line.strip().split(" ", 2)
                if ref == "refs/heads/main" and new.strip("0"):
                    check(f"{old}..{new}" if old.strip("0") else new)
        return

    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    commands.add_parser("install").add_argument("--maintainer", action="store_true")
    review = commands.add_parser("approve", help="仅在人工核实书面签署件及签署人权限后登记")
    review.add_argument("identity")
    review.add_argument("evidence", type=Path)
    esign = commands.add_parser("approve-esign", help="登记已通过 GitHub PR 评论区电子签署的个人贡献者")
    esign.add_argument("identity")
    esign.add_argument("comment_url")
    commands.add_parser("check").add_argument("revisions", help="如 main..feature 或 HEAD")
    args = parser.parse_args()
    if args.action == "install":
        install(args.maintainer)
    elif args.action == "approve":
        approve(args.identity, args.evidence)
    elif args.action == "approve-esign":
        approve_esign(args.identity, args.comment_url)
    else:
        print(f"已核对 {check(args.revisions)} 条提交。")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, subprocess.CalledProcessError) as exc:
        sys.exit(f"Tenon: {exc}")
