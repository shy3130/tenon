# SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
"""Exercise real Disk Arbitration approvals only on disposable, locally-created APFS images."""
import os
from pathlib import Path
import plistlib
from queue import Queue
import subprocess
import sys
import tempfile
import threading
import time
import uuid

DUTIL = "/usr/sbin/diskutil"
HDI = "/usr/bin/hdiutil"


def check(cmd):
    return subprocess.check_output(cmd, timeout=30)


def info(identifier):
    return plistlib.loads(check([DUTIL, "info", "-plist", identifier]))


class Image:
    def __init__(self, root):
        self.name = "AnchorLab-" + uuid.uuid4().hex[:10]
        self.path = str(Path(root) / (self.name + ".dmg"))
        self.uid = None
        check([HDI, "create", "-quiet", "-layout", "GPTSPUD", "-fs", "APFS",
               "-size", "128m", "-volname", self.name, self.path])

    def attach(self):
        result = plistlib.loads(check([HDI, "attach", "-plist", "-noautoopen", "-nobrowse", self.path]))
        mounts = [item["mount-point"] for item in result["system-entities"] if "mount-point" in item]
        if mounts != ["/Volumes/" + self.name]:
            raise RuntimeError("Unexpected image mount point")
        disk = info(mounts[0])
        if self.uid and self.uid != disk["VolumeUUID"]:
            raise RuntimeError("Image changed")
        self.uid = disk["VolumeUUID"]
        self.verified()

    def verified(self):
        disk = info(self.uid)
        images = plistlib.loads(check([HDI, "info", "-plist"]))["images"]
        owned = [i for i in images if Path(i["image-path"]).resolve() == Path(self.path).resolve()]
        if (disk.get("BusProtocol") != "Disk Image" or disk.get("VolumeName") != self.name
                or disk.get("VolumeUUID") != self.uid or len(owned) != 1
                or not any(item.get("dev-entry") == disk["DeviceNode"] for item in owned[0]["system-entities"])):
            raise RuntimeError("Refusing to operate on an unverified volume")
        return disk

    def operate(self, action, *args):
        self.verified()
        return subprocess.run([DUTIL, action, self.uid, *args], capture_output=True, timeout=30)

    def detached(self):
        return subprocess.run([DUTIL, "info", self.uid], capture_output=True, timeout=10).returncode != 0

    def cleanup(self):
        if self.uid and not self.detached():
            self.operate("eject").check_returncode()


def exercise(target, control):
    target.attach()
    control.attach()
    p = subprocess.Popen([sys.argv[1], target.uid], text=True, bufsize=1,
                         stdout=subprocess.PIPE, stdin=subprocess.PIPE)
    lines = Queue()
    threading.Thread(target=lambda: [lines.put(x.strip()) for x in p.stdout], daemon=True).start()

    def expect(prefix):
        deadline = time.monotonic() + 8
        while time.monotonic() < deadline:
            line = lines.get(timeout=max(0.01, deadline - time.monotonic()))
            print(line, flush=True)
            if line.startswith(prefix):
                return
        raise TimeoutError(prefix)

    def command(text, expected):
        p.stdin.write(text + "\n")
        p.stdin.flush()
        expect(expected)

    def inspect(mounted, paused, eligible):
        expected = f"INSPECT mounted={mounted} paused={paused} eligible={eligible}".lower()
        for _ in range(40):
            p.stdin.write("inspect\n")
            p.stdin.flush()
            while True:
                line = lines.get(timeout=4)
                if line.startswith("INSPECT "):
                    break
            if line.lower() == expected:
                return
            time.sleep(0.05)
        raise RuntimeError(f"Expected {expected}, got {line}")

    def blocked(action):
        result = target.operate(action)
        if result.returncode == 0 or not target.verified().get("MountPoint"):
            raise RuntimeError("Expected " + action + " to be denied")
        expect("BLOCK " + target.uid)

    try:
        expect("READY " + target.uid)
        inspect(True, False, True)
        blocked("unmount")
        blocked("unmountDisk")
        blocked("eject")
        control.operate("eject").check_returncode()
        assert control.detached()
        command("eject", "EJECT " + target.uid + " true")
        command("status", "STATUS mounted=false protected=true bypass=false")
        assert target.detached()
        target.attach()
        renamed = target.name + "-B"
        target.operate("renameVolume", renamed).check_returncode()
        target.name = renamed
        blocked("eject")
        command("pause", "PAUSED")
        target.operate("unmount").check_returncode()
        target.operate("mount").check_returncode()
        command("resume", "RESUMED")
        blocked("unmount")
        command("temporary", "TEMPORARY")
        inspect(True, True, False)
        target.operate("unmount").check_returncode()
        inspect(False, False, False)
        target.operate("mount").check_returncode()
        inspect(True, False, True)
        blocked("eject")
        print("PASS: temporary pause expires on unmount, Finder eligibility and veto restored")
        print("PASS: protected volume, second drive, safe eject, reconnect, rename, pause, resume")
    finally:
        p.stdin.close()
        p.wait(timeout=10)


def verify_bundle(root, source, target, control):
    """Use the built executable in a disposable bundle with isolated preferences."""
    import shutil
    bundle = Path(root) / "AnchorTest.app"
    appid = "local.shy.AnchorTest" + uuid.uuid4().hex
    source = Path(source).resolve(strict=True)
    original = plistlib.loads((source / "Contents/Info.plist").read_bytes())
    assert original["CFBundleIdentifier"] == "local.shy.DiskAnchor"
    check(["/usr/bin/codesign", "--verify", "--strict", str(source)])
    shutil.copytree(source, bundle)
    original["CFBundleIdentifier"] = appid
    original["CFBundleName"] = original["CFBundleDisplayName"] = "AnchorTest"
    (bundle / "Contents/Info.plist").write_bytes(plistlib.dumps(original))
    check(["/usr/bin/codesign", "--force", "--sign", "-", "--options", "runtime", str(bundle)])
    target.attach()
    control.attach()
    proc = subprocess.Popen([str(bundle / "Contents/MacOS" / original["CFBundleExecutable"]), "--protect", target.uid],
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    try:
        for _ in range(50):
            time.sleep(0.1)
            if proc.poll() is not None:
                raise RuntimeError(proc.stderr.read().decode()[:500])
            cfg = subprocess.run(["/usr/bin/defaults", "read", appid, "trackedVolumes"],
                                 capture_output=True)
            if cfg.returncode == 0:
                break
        else:
            raise RuntimeError("Test app did not start")
        for action in ["unmount", "eject"]:
            result = target.operate(action)
            output = result.stdout + result.stderr
            if (result.returncode == 0 or str(proc.pid).encode() not in output
                    or not target.verified().get("MountPoint")):
                raise RuntimeError("No denial from test app: " + repr(output))
            print("PASS: packaged app vetoed " + action + " on " + target.name)
        control.operate("eject").check_returncode()
        assert control.detached()
        print("PASS: control image ejected normally")
    finally:
        if proc.poll() is None:
            proc.terminate()
        proc.wait(timeout=8)
        subprocess.run(["/usr/bin/defaults", "delete", appid], capture_output=True)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="diskanchor-test-") as root:
        first = Image(root)
        second = Image(root)
        try:
            if sys.argv[1] == "--bundle":
                verify_bundle(root, sys.argv[2], first, second)
            else:
                exercise(first, second)
        finally:
            first.cleanup()
            second.cleanup()
