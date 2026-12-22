# SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
"""Exercise zsh + the signed checker. PATH contains only test doubles. No system disk command runs."""
import errno
import json
import os
from pathlib import Path
import pty
import re
import select
import signal
import subprocess
import sys
import tempfile
import time


def exercise(root, bundle):
    fake = root / "mock"
    fake.mkdir()
    touched = root / "calls"
    checker = bundle / "Contents/Helpers/tenon-check"
    hook = bundle / "Contents/Resources/tenon.zsh"
    assert checker.is_file() and hook.is_file()
    for name in ["diskutil", "dd", "asr", "newfs_apfs", "newfs_hfs", "newfs_exfat", "newfs_msdos", "gpt"]:
        script = fake / name
        script.write_text('#!/bin/sh\nprintf "%s\\0" "$@" >> "$CALLS"\n')
        script.chmod(0o700)
    env = dict(PATH=str(fake), HOME=str(root), CFFIXED_USER_HOME=str(root),
               ZDOTDIR=str(root), CALLS=str(touched), TENON_HOOK=str(hook), LC_ALL="en_US.UTF-8")
    # Confirm that the app support directory used by Foundation is isolated.
    where = subprocess.check_output(["/usr/bin/swift", "-e", "import Foundation; print(URL.applicationSupportDirectory.path)"],
                                    env=dict(os.environ, CFFIXED_USER_HOME=str(root)), text=True)
    support = Path(where.strip()).resolve()
    assert root in support.parents, "Foundation home is not isolated"
    journal = support / "Tenon/events.json"
    # macOS still reads the account's app preferences through cfprefsd.
    language = subprocess.check_output([str(checker), "--print-language"], env=env, text=True).strip()
    assert language in ("en", "zh-Hans")
    preamble = 'source "$TENON_HOOK"; [[ "$PATH" == "$HOME/mock" ]] || exit 11; '
    check = subprocess.run(["/bin/zsh", "-fic", preamble + 'whence -w diskutil dd; diskutil list'], env=env,
                           stdin=subprocess.DEVNULL, text=True, capture_output=True)
    assert check.returncode == 0 and "diskutil: function" in check.stdout and "dd: function" in check.stdout, check
    assert touched.read_bytes() == b"list\0"
    touched.unlink()
    assert subprocess.run(["/bin/zsh", "-fc", preamble + '(( ! $+functions[diskutil] ))'], env=env).returncode == 0
    assert subprocess.run(["/bin/zsh", "-fic", 'function diskutil { return 42 }; ' + preamble + 'diskutil list'],
                          env=env).returncode == 42
    assert subprocess.run(["/bin/zsh", "-fic", 'alias dd=false; ' + preamble + '(( ! $+functions[dd] ))'],
                          env=env).returncode == 0
    print("PASS: read-only, non-interactive, existing function and alias")

    def run(command, allow=False, expected=None):
        pid, master = pty.fork()
        if pid == 0:
            os.execve("/bin/zsh", ["/bin/zsh", "-fic", preamble + command], env)
        try:
            output = b""
            sent = False
            limit = time.monotonic() + 8
            while time.monotonic() < limit:
                if not select.select([master], [], [], 0.2)[0]:
                    continue
                try:
                    part = os.read(master, 4096)
                except OSError as error:
                    if error.errno == errno.EIO:
                        break
                    raise
                if not part:
                    break
                output += part
                pattern = r"输入 ([0-9]{4}) 继续" if language == "zh-Hans" else r"Type ([0-9]{4}) to continue"
                challenge = re.search(pattern.encode(), output)
                if challenge and not sent:
                    os.write(master, (challenge[1] if allow else b"") + b"\n")
                    sent = True
            else:
                os.kill(pid, signal.SIGKILL)
                raise TimeoutError("checker stalled")
        finally:
            os.close(master)
            _, status = os.waitpid(pid, 0)
        assert sent and (status == 0) == allow and touched.exists() == allow, output.decode(errors="replace")
        if allow:
            assert touched.read_bytes() == expected
            touched.unlink()
        return output

    run('diskutil eraseDisk APFS "never-log-this" GPT disk98765')
    run('diskutil apfs deleteVolume disk98765s1')
    run('dd if=never-log-this of=/dev/rdisk98765')
    run('newfs_apfs /dev/rdisk98765')
    run('gpt destroy disk98765')
    run('asr restore --source never-log-this --target "/Volumes/Term Lab"')
    run('diskutil eraseVolume APFS "Test Drive $(true)" disk98765s1', allow=True,
        expected=b"eraseVolume\0APFS\0Test Drive \0disk98765s1\0")
    denied = subprocess.run(["/bin/zsh", "-fic", preamble + 'diskutil eraseVolume APFS Temp disk98765s2'],
                            start_new_session=True, env=env, capture_output=True, stdin=subprocess.DEVNULL, timeout=5)
    assert denied.returncode and not touched.exists(), denied
    entries = json.loads(journal.read_bytes())
    assert len(entries) == 8 and "never-log-this" not in journal.read_text()
    assert [e["outcome"] for e in entries[:2]] == ["已取消", "已放行"]
    assert all(e["source"] == "终端" for e in entries)
    assert entries[2]["target"] == "Term Lab"
    print("PASS:", language, "six default denials, typed confirmation, no tty denial, redaction and target logging")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="tenon-zsh-") as tmp:
        exercise(Path(tmp).resolve(), Path(sys.argv[1]).resolve(strict=True))
