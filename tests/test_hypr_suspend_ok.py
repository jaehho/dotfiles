"""hypr-suspend-ok defers idle suspend only for stay awake and a busy
Claude session with the lid open (issue #135)."""

import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "home/hypr/.local/bin/hypr-suspend-ok"

DEFER, ALLOW = 1, 0


class TestGate(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = Path(tmp.name)
        self.bin = self.tmp / "bin"
        self.bin.mkdir()
        self.sessions = self.tmp / "home/.claude/sessions"
        self.sessions.mkdir(parents=True)
        self.lid = self.tmp / "lid"
        self.lid.mkdir()
        # Only what the script calls, so the machine's own state is never read.
        for tool in ("jq", "cat", "awk"):
            found = shutil.which(tool)
            if found is None:
                self.skipTest(f"{tool} is not installed")
            (self.bin / tool).symlink_to(found)

    def fake_lid(self, state):
        lid = self.lid / "LID0"
        lid.mkdir()
        (lid / "state").write_text(f"state:      {state}\n")

    def fake_session(self, status):
        # This test's own PID stands in for a live Claude process.
        (self.sessions / f"{os.getpid()}.json").write_text(
            json.dumps({"pid": os.getpid(), "status": status})
        )

    def fake_inhibitors(self, *lines):
        path = self.bin / "systemd-inhibit"
        body = "".join(f"echo '{line}'\n" for line in lines)
        path.write_text(f"#!/bin/sh\n{body}")
        path.chmod(0o755)

    def gate(self):
        env = {
            "PATH": str(self.bin),
            "HOME": str(self.tmp / "home"),
            "LID_DIR": str(self.lid),
        }
        return subprocess.run(
            ["/bin/bash", str(SCRIPT)], env=env, timeout=30, check=False,
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        ).returncode

    def test_nothing_allows(self):
        self.fake_lid("open")
        self.assertEqual(self.gate(), ALLOW)

    def test_stay_awake_defers(self):
        # hypr-idle-toggle's inhibitor, as `systemd-inhibit --list` shows it.
        self.fake_inhibitors(
            "hypr-lid-inhibit 1000 jaeho 1234 sleep handle-lid-switch Stay awake block"
        )
        self.assertEqual(self.gate(), DEFER)

    def test_another_inhibitor_allows(self):
        self.fake_inhibitors(
            "NetworkManager 0 root 505 NetworkManager sleep NetworkManager needs to turn off networks delay"
        )
        self.assertEqual(self.gate(), ALLOW)

    def test_a_busy_session_with_the_lid_open_defers(self):
        self.fake_lid("open")
        self.fake_session("busy")
        self.assertEqual(self.gate(), DEFER)

    def test_a_busy_session_with_the_lid_closed_allows(self):
        self.fake_lid("closed")
        self.fake_session("busy")
        self.assertEqual(self.gate(), ALLOW)

    def test_a_session_at_its_prompt_allows(self):
        self.fake_lid("open")
        self.fake_session("idle")
        self.assertEqual(self.gate(), ALLOW)


if __name__ == "__main__":
    unittest.main()
