"""notify.sh's toasts that cross machines, and the clicks that open them.

A session on wonlab, which has no desktop, sends its Claude Code toasts to
the laptop over ssh (hook mode's send_to_laptop): the laptop's forced
command for that key runs `notify.sh remote wonlab`, which shows the toast
and prints its id, and one watcher per pane on wonlab (watch-remote) closes
its toasts there once the pane is seen or gone. A Notification's post to
ome says whether the laptop showed it (`laptop`), so ome sends the wait to
the phone when it did not. ome's bridge
(sessbridge notify, ome#34) runs `notify.sh alert TITLE BODY URL` while the
owner is at the laptop, and takes the id it prints as proof the toast
showed: anything else sends the alert to his phone. A click runs focus mode
through the bar's hook (Notifs.qml) with the toast's hints. Every desktop
tool, ssh and tmux are stubs, so a run never reaches the live screen,
speaker, terminal or laptop.
"""

import fcntl
import json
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
# focus mode starts kitty or xdg-open detached (setsid -f), and hook mode
# sends to the laptop in the background.
DETACHED_WAIT_S = 3
# A watcher looks at its pane every 3 s.
WATCH_WAIT_S = 8
NODE = os.uname().nodename
PERMISSION = {
    "hook_event_name": "Notification",
    "notification_type": "permission_prompt",
    "message": "Claude needs your permission to use Bash",
}
FINISHED = {
    "hook_event_name": "Stop",
    "last_assistant_message": "Merged and deployed.",
}
DAEMON = ":1.42"
# How the stub tmux answers pane_state for %5 (window active, pane active,
# session attached).
SHOWN, HIDDEN = "%5 111", "%5 011"
# How it answers list-clients for %5's session: the client's terminal and
# flags.
FOCUSED = "xterm-kitty attached,focused,UTF-8"
UNFOCUSED = "xterm-kitty attached,UTF-8"


@unittest.skipUnless(shutil.which("jq"), "notify.sh needs jq")
class NotifyStubs(unittest.TestCase):
    """A home and stub tools, each of which records its argv in
    `calls/<tool>`: notify-send prints `notify_id`, qs says whether Do
    Not Disturb is on (`dnd`), pactl lists a capture stream while `mic`,
    tabctl runs `tabctl` (by default it fails, as with Firefox closed),
    hyprctl runs `hyprctl` (by default it fails, as on wonlab), gdbus
    names the daemon as `daemon` says (`DAEMON`), and curl records each
    post's body in `calls/posts` (anything else fails). ssh records each
    call's argv and stdin in `calls/ssh-<n>` and prints `ssh_answer`;
    tmux answers pane_state from `tmux/pane` (missing: the pane is gone),
    a session's client flags from `tmux/clients`, and a pane's tty as
    /dev/null. The home has ome's hook token."""

    notify_id = "17"
    dnd = "false"
    mic = ""
    tabctl = "exit 1"
    ssh_answer = ""
    ssh_delay = 0
    ssh_exit = 0
    hyprctl = "exit 1"

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = Path(tmp.name)
        self.calls = self.tmp / "calls"
        self.calls.mkdir()
        (self.tmp / "tmux").mkdir()
        (self.tmp / "state").mkdir()
        token = self.tmp / "home" / ".config" / "ome" / "session-hook.token"
        token.parent.mkdir(parents=True)
        token.write_text("a token\n")
        self.daemon = self.tmp / "daemon"
        self.daemon.write_text(DAEMON)
        stub_bin = self.tmp / "bin"
        stub_bin.mkdir()
        answers = {
            "notify-send": (
                f"echo {self.notify_id}" if self.notify_id else "exit 1"
            ),
            "qs": f"echo {self.dnd}",
            "pactl": f"echo '{self.mic}'" if self.mic else "true",
            "hyprctl": self.hyprctl,
            "ffplay": "true",
            "kitty": "true",
            "xdg-open": "true",
            "tabctl": self.tabctl,
            "pgrep": 'echo "${SSH_PIDS:-}"',
        }
        for tool, answer in answers.items():
            self.write_stub(
                stub_bin / tool,
                f'printf "%s\\n" "$@" > "{self.calls}/{tool}"\n{answer}\n',
            )
        self.write_stub(
            stub_bin / "gdbus",
            f'printf "%s\\n" "$@" >> "{self.calls}/gdbus"\n'
            'case "$*" in *GetNameOwner*) '
            f'echo "(\'$(cat "{self.daemon}")\',)" ;; esac\n',
        )
        self.write_stub(
            stub_bin / "curl",
            '[ "$1" = -q ] || exit 1\n'
            'while [ $# -gt 1 ]; do\n'
            '  [ "$1" = --data-binary ] && '
            f'printf "%s\\n" "$2" >> "{self.calls}/posts"\n'
            "  shift\n"
            "done\n",
        )
        self.write_stub(
            stub_bin / "ssh",
            f'n=$(ls "{self.calls}" | grep -c "^ssh-.*argv$")\n'
            f'printf "%s\\n" "$@" > "{self.calls}/ssh-$n.argv"\n'
            f'cat > "{self.calls}/ssh-$n.in"\n'
            f"sleep {self.ssh_delay}\n"
            f"printf '%s' '{self.ssh_answer}'\n"
            f"exit {self.ssh_exit}\n",
        )
        tmux_state = self.tmp / "tmux"
        self.write_stub(
            stub_bin / "tmux",
            f'printf "%s\\n" "$*" >> "{self.calls}/tmux"\n'
            'case "$*" in\n'
            f'  *pane_tty*) echo /dev/null ;;\n'
            f'  *"#{{session_id}}"*) echo \\$3 ;;\n'
            f'  *"#{{session_name}}"*) echo ome ;;\n'
            f'  *window_active*) cat "{tmux_state}/pane" 2>/dev/null'
            " || exit 1 ;;\n"
            f'  *list-clients*) cat "{tmux_state}/clients" 2>/dev/null ;;\n'
            "esac\n",
        )
        self.socket = self.tmp / f"tmux-{os.getuid()}" / "default"
        self.env = {
            "PATH": f"{stub_bin}:{os.environ['PATH']}",
            "HOME": str(self.tmp / "home"),
            "XDG_STATE_HOME": str(self.tmp / "state"),
            "XDG_RUNTIME_DIR": str(self.tmp / "run"),
            "TMUX_TMPDIR": str(self.tmp),
            "TMUX": f"{self.socket},1234,0",
            "TMUX_PANE": "%5",
        }

    @staticmethod
    def write_stub(path, body):
        path.write_text(f"#!/bin/sh\n{body}")
        path.chmod(0o755)

    def set_pane(self, pane=None, clients=UNFOCUSED):
        """What the stub tmux says of %5 (None: it is gone) and of its
        session's clients."""
        state = self.tmp / "tmux"
        if pane is None:
            (state / "pane").unlink(missing_ok=True)
        else:
            (state / "pane").write_text(pane + "\n")
        (state / "clients").write_text(clients + "\n")

    def run_script(self, *args, stdin=None):
        return subprocess.run(
            ["bash", str(SCRIPT), *args],
            env=self.env,
            input=stdin,
            stdin=None if stdin is not None else subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=20,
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

    def sent(self, n=0, *, wait=DETACHED_WAIT_S):
        """ssh call `n`'s argv and what it sent on stdin, as JSON; None
        when there was none."""
        argv = self.called(f"ssh-{n}.argv", wait=wait)
        if argv is None:
            return None
        return argv, json.loads((self.calls / f"ssh-{n}.in").read_text())

    def posts(self, *, count=1, wait=DETACHED_WAIT_S):
        """The bodies posted to ome, once there are `count`."""
        record = self.calls / "posts"
        deadline = time.monotonic() + wait
        while time.monotonic() < deadline:
            if record.exists() and len(record.read_text().splitlines()) >= count:
                break
            time.sleep(0.05)
        if not record.exists():
            return []
        return [json.loads(line) for line in record.read_text().splitlines()]

    def log(self):
        path = self.tmp / "state" / "claude-notify.log"
        return path.read_text() if path.exists() else ""


class NotifyFromWonlab(NotifyStubs):
    """Hook mode on a host with no desktop, whose key to the laptop is
    there."""

    def setUp(self):
        super().setUp()
        key = self.tmp / "home" / ".ssh" / "claude_notify"
        key.parent.mkdir(parents=True)
        key.write_text("a key\n")
        self.set_pane(HIDDEN)
        self.addCleanup(self.stop_watchers)

    def stop_watchers(self):
        """End every pane watcher before the stubs go, as one left
        running would reach the real tmux and ssh: the pane goes, and
        each watcher lets go of its lock as it exits."""
        time.sleep(0.5)
        self.set_pane(None)
        deadline = time.monotonic() + WATCH_WAIT_S
        for run in (self.tmp / "run" / "claude-notify").glob("watch-*.run"):
            try:
                lock = run.open("a")
            except FileNotFoundError:
                continue
            with lock:
                while True:
                    try:
                        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                        break
                    except BlockingIOError:
                        if time.monotonic() > deadline:
                            raise AssertionError(f"{run} still runs") from None
                        time.sleep(0.1)

    def hook(self, event):
        return self.run_script(stdin=json.dumps(event))


class TestSendToLaptop(NotifyFromWonlab):
    def test_a_permission_prompt_goes_to_the_laptop(self):
        self.hook(PERMISSION)

        argv, toast = self.sent()
        self.assertEqual(
            argv,
            [
                "-T",
                "-o",
                "BatchMode=yes",
                "-o",
                "ConnectTimeout=5",
                "omnibook-notify",
                ".claude/hooks/notify.sh",
                "remote",
                NODE,
            ],
        )
        self.assertEqual(
            toast,
            {
                "title": "Permission needed",
                "body": "Claude needs your permission to use Bash",
                "urgency": "normal",
                "tmux": "%5",
            },
        )

    def test_a_finished_turn_carries_its_reply(self):
        self.hook(FINISHED)

        _, toast = self.sent()
        self.assertEqual(
            (toast["title"], toast["body"]),
            ("Claude finished", "Merged and deployed."),
        )

    def test_a_pane_of_another_tmux_server_gets_no_place(self):
        self.env["TMUX"] = f"{self.tmp}/scratch.sock,1234,0"

        self.hook(PERMISSION)

        self.assertEqual(self.sent()[1]["tmux"], "")

    def test_a_shown_pane_whose_kitty_lacks_focus_still_toasts(self):
        self.set_pane(SHOWN, UNFOCUSED)

        self.hook(FINISHED)

        self.assertIsNotNone(self.sent())

    def test_a_pane_he_is_looking_at_gets_no_toast(self):
        self.set_pane(SHOWN, FOCUSED)

        self.hook(FINISHED)

        self.assertIsNone(self.sent(wait=1))
        self.assertIn("reason=focused", self.log())

    def test_a_client_that_never_reports_focus_is_not_looking(self):
        self.set_pane(SHOWN, "xterm-256color attached,focused,UTF-8")

        self.hook(FINISHED)

        self.assertIsNotNone(self.sent())

    def test_a_turn_ending_in_another_window_he_is_looking_at_rings_it(self):
        self.set_pane(HIDDEN, FOCUSED)

        self.hook(FINISHED)

        self.assertIsNotNone(self.sent())
        self.assertIn("bell event=Stop pane=%5", self.log())


class TestWhatOmeHears(NotifyFromWonlab):
    def test_a_wait_the_laptop_did_not_show_says_nothing_of_it(self):
        self.hook(PERMISSION)

        [post] = self.posts()
        self.assertEqual(post["hook_event_name"], "Notification")
        self.assertNotIn("laptop", post)

    def test_a_wait_he_is_looking_at_says_seen(self):
        self.set_pane(SHOWN, FOCUSED)

        self.hook(PERMISSION)

        self.assertEqual(self.posts()[0]["laptop"], "seen")

    def test_a_finished_turn_posts_at_once(self):
        self.hook(FINISHED)

        [post] = self.posts()
        self.assertEqual(post["hook_event_name"], "Stop")
        self.assertNotIn("laptop", post)


class TestShownOnLaptop(NotifyFromWonlab):
    ssh_answer = "17"

    def test_a_wait_the_laptop_showed_says_shown(self):
        self.hook(PERMISSION)

        self.assertEqual(self.posts()[0]["laptop"], "shown")

    def test_the_toast_closes_once_its_pane_is_gone(self):
        self.hook(FINISHED)
        self.assertIsNotNone(self.sent())

        self.set_pane(None)

        _, closing = self.sent(1, wait=WATCH_WAIT_S)
        self.assertEqual(closing, {"close": [17]})
        self.assertIn("reason=pane-gone", self.log())

    def test_one_watcher_closes_a_panes_toasts_once_he_looks(self):
        self.hook(FINISHED)
        self.hook(PERMISSION)
        self.assertIsNotNone(self.sent(1))

        self.set_pane(SHOWN, FOCUSED)

        _, closing = self.sent(2, wait=WATCH_WAIT_S)
        self.assertEqual(closing, {"close": [17, 17]})
        self.assertIn("reason=focused", self.log())
        time.sleep(4)
        self.assertIsNone(self.sent(3, wait=0))


class TestSlowLaptop(NotifyFromWonlab):
    ssh_answer = "17"
    ssh_delay = 2

    def test_the_sessions_next_event_reaches_ome_after_its_wait(self):
        """Answered from the phone while the laptop was slow to answer:
        a wait that reached ome after its Stop would open again."""
        self.hook(PERMISSION)
        self.hook(FINISHED)

        posts = self.posts(count=2, wait=10)
        self.assertEqual(
            [(post["hook_event_name"], post.get("laptop")) for post in posts],
            [("Notification", "shown"), ("Stop", None)],
        )


class TestOnTheLaptop(NotifyStubs):
    """Hook mode on the laptop, with its compositor answering."""

    hyprctl = "echo []"

    def test_a_wait_shown_here_says_shown(self):
        self.set_pane(HIDDEN)

        self.run_script(stdin=json.dumps(PERMISSION))

        self.assertIn("--app-name=Claude Code", self.called("notify-send"))
        self.assertEqual(self.posts()[0]["laptop"], "shown")
        self.assertIsNone(self.sent(wait=0))


class TestNoCompositorNoKey(NotifyStubs):
    """Hook mode on the laptop while its compositor does not answer."""

    def test_the_toast_goes_through_the_terminal(self):
        osc = self.tmp / "home" / ".local" / "bin" / "notify"
        osc.parent.mkdir(parents=True)
        self.write_stub(osc, f'printf "%s\\n" "$@" > "{self.calls}/osc"\n')

        self.run_script(stdin=json.dumps(PERMISSION))

        self.assertEqual(
            self.called("osc", wait=DETACHED_WAIT_S),
            ["Permission needed", "Claude needs your permission to use Bash"],
        )
        self.assertNotIn("laptop", self.posts()[0])
        self.assertIsNone(self.sent(wait=0))


class TestRemote(NotifyStubs):
    def remote(self, **toast):
        sent = {"title": "Claude finished", "body": "Done.", "urgency": "normal"}
        return self.run_script(
            "remote", "wonlab", stdin=json.dumps(sent | toast)
        )

    def test_a_toast_from_wonlab_shows_as_claude_codes(self):
        done = self.remote(tmux="%5")

        self.assertEqual((done.returncode, done.stdout), (0, "17\n"))
        argv = self.called("notify-send")
        self.assertIn("--app-name=Claude Code", argv)
        self.assertIn("string:claude-host:wonlab", argv)
        self.assertIn("string:claude-host-tmux:%5", argv)
        self.assertFalse([a for a in argv if a.startswith("string:claude-tmux:")])
        self.assertEqual(argv[-3:], ["--", "Claude finished", "Done."])
        self.assertIsNotNone(self.called("ffplay", wait=DETACHED_WAIT_S))

    def test_markup_in_the_body_shows_as_text(self):
        self.remote(body="List<int> & <b>x</b>")

        self.assertEqual(
            self.called("notify-send")[-1],
            "List&lt;int&gt; &amp; &lt;b&gt;x&lt;/b&gt;",
        )

    def test_a_place_a_shell_would_split_is_dropped(self):
        self.remote(tmux="%5; rm -rf ~")

        argv = self.called("notify-send")
        self.assertFalse([a for a in argv if "tmux" in a])

    def test_an_unknown_urgency_is_normal(self):
        self.remote(urgency="--help")

        argv = self.called("notify-send")
        self.assertEqual(argv[argv.index("-u") + 1], "normal")

    def test_input_that_is_no_toast_shows_nothing(self):
        done = self.run_script("remote", "wonlab", stdin="not json")

        self.assertNotEqual(done.returncode, 0)
        self.assertIsNone(self.called("notify-send"))

    def close(self, *ids):
        return self.run_script(
            "remote", "wonlab", stdin=json.dumps({"close": list(ids)})
        )

    def closed(self):
        gdbus = self.called("gdbus") or []
        return [
            int(gdbus[i + 1])
            for i, arg in enumerate(gdbus)
            if arg == "org.freedesktop.Notifications.CloseNotification"
        ]

    def test_close_closes_a_toast_it_showed(self):
        self.remote()

        done = self.close(17)

        self.assertEqual(done.returncode, 0)
        self.assertEqual(self.closed(), [17])

    def test_close_leaves_a_notification_it_did_not_show(self):
        self.remote()

        self.close(18)

        self.assertEqual(self.closed(), [])

    def test_a_toast_closes_once(self):
        self.remote()
        self.close(17)

        self.close(17)

        self.assertEqual(self.closed(), [17])

    def test_close_after_the_daemon_restarted_closes_nothing(self):
        self.remote()
        self.daemon.write_text(":1.9")

        self.close(17)

        self.assertEqual(self.closed(), [])


class TestRemoteUnderDnd(NotifyStubs):
    dnd = "true"

    def test_do_not_disturb_keeps_it_silent(self):
        self.run_script(
            "remote",
            "wonlab",
            stdin=json.dumps({"title": "Claude finished", "body": "Done."}),
        )

        self.assertIsNotNone(self.called("notify-send"))
        self.assertIsNone(self.called("ffplay", wait=0.5))


class TestRemoteInACall(NotifyStubs):
    mic = "42\tzoom"

    def test_a_call_hides_the_reply_and_the_beep(self):
        self.run_script(
            "remote",
            "wonlab",
            stdin=json.dumps({"title": "Claude finished", "body": "secret"}),
        )

        self.assertEqual(
            self.called("notify-send")[-2:],
            ["Claude finished", "Open the session to read it."],
        )
        self.assertIsNone(self.called("ffplay", wait=0.5))


class TestAlert(NotifyStubs):
    def test_an_alert_shows_as_ome_and_prints_its_id(self):
        done = self.run_script("alert", "ome", "Done.", URL)

        self.assertEqual((done.returncode, done.stdout), (0, "17\n"))
        argv = self.called("notify-send")
        self.assertIn("--app-name=ome", argv)
        self.assertIn(f"string:ome-url:{URL}", argv)
        self.assertEqual(argv[-3:], ["--", "ome", "Done."])
        self.assertIsNotNone(self.called("ffplay", wait=DETACHED_WAIT_S))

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
    """A click on a toast, in focus mode; for one from wonlab, its ssh
    to wonlab runs show-pane there, which the stub answers as the
    session `ome` (`ssh_answer`)."""

    ssh_answer = "ome\n"
    hyprctl = 'case "$1" in clients) cat "$HYPR_CLIENTS" ;; esac'

    def kitty_with_ssh(self, title, *, host="wonlab"):
        """A kitty window here whose ssh to `host` its title names: a
        process with `host` in its argv, as a window of the compositor."""
        ssh = subprocess.Popen(
            ["python3", "-c", "import time; time.sleep(30)", host]
        )
        self.addCleanup(ssh.wait)
        self.addCleanup(ssh.kill)
        self.env["SSH_PIDS"] = str(ssh.pid)
        clients = self.tmp / "clients.json"
        clients.write_text(
            json.dumps(
                [{"address": "0xabc", "pid": ssh.pid, "title": title}]
            )
        )
        self.env["HYPR_CLIENTS"] = str(clients)

    def test_a_kitty_that_shows_its_session_comes_forward(self):
        self.kitty_with_ssh("ome:lab")

        self.run_script("focus", "", "", "%5", "wonlab")

        argv = self.called("ssh-0.argv")
        self.assertEqual(
            argv[-4:], ["wonlab", ".claude/hooks/notify.sh", "show-pane", "%5"]
        )
        self.assertIn('hl.dsp.focus({ window = "address:0xabc" })',
                      self.called("hyprctl"))
        time.sleep(0.5)
        self.assertIsNone(self.called("kitty"))

    def test_a_kitty_on_another_session_stays_and_a_new_one_attaches(self):
        self.kitty_with_ssh("lab:manager")

        self.run_script("focus", "", "", "%5", "wonlab")

        self.assertEqual(
            self.called("kitty", wait=DETACHED_WAIT_S),
            ["-e", "ssh", "-t", "wonlab", "tmux", "attach-session", "-t", "%5"],
        )

    def test_a_kitty_with_a_local_session_of_that_name_stays(self):
        self.kitty_with_ssh("ome:lab", host="raider")

        self.run_script("focus", "", "", "%5", "wonlab")

        self.assertIsNotNone(self.called("kitty", wait=DETACHED_WAIT_S))

    def test_a_toast_from_wonlab_attaches_to_its_panes_window(self):
        self.env["HYPR_CLIENTS"] = "/nonexistent"

        self.run_script("focus", "", "", "%5", "wonlab")

        self.assertEqual(
            self.called("kitty", wait=DETACHED_WAIT_S),
            ["-e", "ssh", "-t", "wonlab", "tmux", "attach-session", "-t", "%5"],
        )


class TestClickOnAGonePane(NotifyStubs):
    ssh_exit = 3

    def test_nothing_opens(self):
        self.run_script("focus", "", "", "%5", "wonlab")

        time.sleep(1)
        self.assertIsNone(self.called("kitty"))


class TestShowPane(NotifyStubs):
    """show-pane on wonlab, which a click on the laptop runs over ssh."""

    def test_the_pane_becomes_current_and_its_session_is_named(self):
        self.set_pane(HIDDEN)

        done = self.run_script("show-pane", "%5")

        self.assertEqual((done.returncode, done.stdout), (0, "ome\n"))
        tmux = (self.calls / "tmux").read_text()
        self.assertIn("select-window -t %5", tmux)
        self.assertIn("select-pane -t %5", tmux)

    def test_a_gone_pane_exits_3(self):
        done = self.run_script("show-pane", "%5")

        self.assertEqual(done.returncode, 3)

    def test_anything_but_a_pane_id_is_refused(self):
        done = self.run_script("show-pane", "ome:1")

        self.assertEqual(done.returncode, 2)


class TestClickElsewhere(NotifyStubs):
    def test_a_place_a_shell_would_split_opens_nothing(self):
        self.run_script("focus", "", "", "ome:a b; rm -rf ~", "wonlab")

        time.sleep(0.5)
        self.assertIsNone(self.called("kitty"))

    def test_a_host_that_reads_as_an_ssh_option_opens_nothing(self):
        self.run_script("focus", "", "", "%5", "-oProxyCommand=x")

        time.sleep(0.5)
        self.assertIsNone(self.called("kitty"))

    def test_an_alert_opens_its_page_of_ome(self):
        self.run_script("focus", "", "", "", "", URL)

        self.assertEqual(self.called("xdg-open", wait=DETACHED_WAIT_S), [URL])
        self.assertIsNone(self.called("kitty"))

    def test_a_url_that_is_not_https_opens_nothing(self):
        self.run_script("focus", "", "", "", "", "file:///etc/passwd")

        time.sleep(0.5)
        self.assertIsNone(self.called("xdg-open"))
        self.assertIsNone(self.called("tabctl"))


class TestClickWithFirefox(NotifyStubs):
    tabctl = "true"

    def test_an_alert_brings_the_open_ome_tab_forward(self):
        self.run_script("focus", "", "", "", "", URL)

        self.assertEqual(self.called("tabctl"), ["open", URL])
        time.sleep(0.5)
        self.assertIsNone(self.called("xdg-open"))


if __name__ == "__main__":
    unittest.main()
