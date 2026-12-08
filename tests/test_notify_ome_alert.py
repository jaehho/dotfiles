"""notify.sh's alert mode shows ome's alerts, and its focus mode opens them.

ome's bridge (sessbridge notify, ome#34) runs `notify.sh alert TITLE BODY
URL [HOST TARGET]` while the owner is at the laptop, and takes the id it
prints as proof the toast showed: anything else sends the alert to his
phone. A click runs focus mode through the bar's hook (Notifs.qml) with the
toast's ome-tmux, ome-host and ome-url hints. Every desktop tool is a stub,
so a run on the laptop never reaches the live screen, speaker or terminal.
"""

import os
import shutil
import subprocess
import tempfile
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "home/claude/.claude/hooks/notify.sh"
URL = "https://ome.jaehho.com/#chat/12"
# focus mode starts kitty or xdg-open detached (setsid -f).
DETACHED_WAIT_S = 3


@unittest.skipUnless(shutil.which("jq"), "notify.sh needs jq")
class NotifyStubs(unittest.TestCase):
    """A home and stub desktop tools, each of which records its argv in
    `calls/<tool>`: notify-send prints `notify_id`, qs says whether Do
    Not Disturb is on (`dnd`), pactl lists a capture stream while `mic`,
    and tabctl runs `tabctl` (by default it fails, as with Firefox
    closed)."""

    notify_id = "17"
    dnd = "false"
    mic = ""
    tabctl = "exit 1"

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = Path(tmp.name)
        self.calls = self.tmp / "calls"
        self.calls.mkdir()
        stub_bin = self.tmp / "bin"
        stub_bin.mkdir()
        answers = {
            "notify-send": (
                f"echo {self.notify_id}" if self.notify_id else "exit 1"
            ),
            "qs": f"echo {self.dnd}",
            "pactl": f"echo '{self.mic}'" if self.mic else "true",
            "curl": "exit 1",
            "hyprctl": "exit 1",
            "ffplay": "true",
            "kitty": "true",
            "xdg-open": "true",
            "tabctl": self.tabctl,
        }
        for tool, answer in answers.items():
            stub = stub_bin / tool
            stub.write_text(
                "#!/bin/sh\n"
                f'printf "%s\\n" "$@" > "{self.calls}/{tool}"\n'
                f"{answer}\n"
            )
            stub.chmod(0o755)
        self.env = {
            "PATH": f"{stub_bin}:{os.environ['PATH']}",
            "HOME": str(self.tmp / "home"),
            "XDG_STATE_HOME": str(self.tmp / "state"),
            "XDG_RUNTIME_DIR": str(self.tmp / "run"),
        }

    def run_script(self, *args):
        return subprocess.run(
            ["bash", str(SCRIPT), *args],
            env=self.env,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=15,
            check=False,
        )

    def called(self, tool, *, wait=0.0):
        """The argv `tool` was run with, or None; waits up to `wait` s
        for a detached one."""
        record = self.calls / tool
        deadline = time.monotonic() + wait
        while not record.exists() and time.monotonic() < deadline:
            time.sleep(0.05)
        if not record.exists():
            return None
        time.sleep(0.05)
        return record.read_text().splitlines()


class TestAlert(NotifyStubs):
    def test_an_alert_shows_as_ome_and_prints_its_id(self):
        done = self.run_script("alert", "ome", "Done.", URL)

        self.assertEqual((done.returncode, done.stdout), (0, "17\n"))
        argv = self.called("notify-send")
        self.assertIn("--app-name=ome", argv)
        self.assertIn(f"string:ome-url:{URL}", argv)
        self.assertNotIn("string:ome-host:wonlab", argv)
        self.assertEqual(argv[-3:], ["--", "ome", "Done."])
        self.assertIsNotNone(self.called("ffplay", wait=DETACHED_WAIT_S))

    def test_a_sessions_alert_carries_its_tmux_place(self):
        self.run_script(
            "alert", "night waits", "Bash?", URL, "wonlab", "ome:ome-night"
        )

        argv = self.called("notify-send")
        self.assertIn("string:ome-host:wonlab", argv)
        self.assertIn("string:ome-tmux:ome:ome-night", argv)

    def test_a_body_that_looks_like_a_flag_stays_the_body(self):
        self.run_script("alert", "ome", "--help", URL)

        self.assertEqual(self.called("notify-send")[-2:], ["ome", "--help"])


class TestAlertUnderDnd(NotifyStubs):
    dnd = "true"

    def test_do_not_disturb_keeps_it_silent(self):
        done = self.run_script("alert", "ome", "Done.", URL)

        self.assertEqual(done.stdout, "17\n")
        self.assertIsNone(self.called("ffplay", wait=0.5))


class TestAlertInACall(NotifyStubs):
    mic = "42\tzoom"

    def test_a_call_hides_the_title_the_text_and_the_beep(self):
        self.run_script("alert", "Ann: salary", "my secret reply", URL)

        self.assertEqual(
            self.called("notify-send")[-2:], ["ome", "Open ome to read it."]
        )
        self.assertIsNone(self.called("ffplay", wait=0.5))


class TestAlertNotShown(NotifyStubs):
    notify_id = ""

    def test_no_toast_prints_no_id(self):
        done = self.run_script("alert", "ome", "Done.", URL)

        self.assertEqual((done.returncode, done.stdout), (1, ""))


class TestClick(NotifyStubs):
    def test_a_sessions_alert_attaches_to_its_tmux_window(self):
        self.run_script("focus", "", "", "=ome:5", "wonlab", URL)

        self.assertEqual(
            self.called("kitty", wait=DETACHED_WAIT_S),
            [
                "-e",
                "ssh",
                "-t",
                "wonlab",
                "tmux",
                "attach-session",
                "-t",
                "=ome:5",
            ],
        )
        self.assertIsNone(self.called("xdg-open"))

    def test_any_other_alert_opens_its_page_of_ome(self):
        self.run_script("focus", "", "", "", "", URL)

        self.assertEqual(self.called("xdg-open", wait=DETACHED_WAIT_S), [URL])
        self.assertIsNone(self.called("kitty"))

    def test_a_place_a_shell_would_split_opens_the_page_instead(self):
        self.run_script("focus", "", "", "ome:a b; rm -rf ~", "wonlab", URL)

        self.assertEqual(self.called("xdg-open", wait=DETACHED_WAIT_S), [URL])
        self.assertIsNone(self.called("kitty"))

    def test_a_host_that_reads_as_an_ssh_option_opens_the_page_instead(self):
        self.run_script("focus", "", "", "=a:1", "-oProxyCommand=x", URL)

        self.assertEqual(self.called("xdg-open", wait=DETACHED_WAIT_S), [URL])
        self.assertIsNone(self.called("kitty"))

    def test_a_url_that_is_not_https_opens_nothing(self):
        self.run_script("focus", "", "", "", "", "file:///etc/passwd")

        time.sleep(0.5)
        self.assertEqual(list(self.calls.iterdir()), [])


class TestClickWithFirefox(NotifyStubs):
    tabctl = "true"

    def test_an_alert_brings_the_open_ome_tab_forward(self):
        self.run_script("focus", "", "", "", "", URL)

        self.assertEqual(self.called("tabctl"), ["open", URL])
        time.sleep(0.5)
        self.assertIsNone(self.called("xdg-open"))


if __name__ == "__main__":
    unittest.main()
