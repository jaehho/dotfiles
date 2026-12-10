"""notify.sh's post to ome's /hooks/session keeps the fields ome reads.

ome reads host, session_id, hook_event_name, notification_type, title,
message, cwd, laptop, quiet and at_ms (`read_hook_event` in ome's src/ome/sessions.py), and
its "limited" state reads a StopFailure's error and message. ome runs on
another host and ignores a field it does not get, so a jq edit that
drops one fails nowhere. Stop's last_assistant_message is Claude's reply
and never goes to ome.
"""

import http.server
import json
import os
import queue
import shlex
import shutil
import subprocess
import tempfile
import threading
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "home/claude/.claude/hooks/notify.sh"
TOKEN = "test-session-hook-token"
SESSION = "6f1c2d3e-0000-4000-8000-00000000abcd"
CWD = "/home/jaeho/projects/lab"
OME_URL = "https://ome.jaehho.com/hooks/session"
LIMIT_TEXT = "You've hit your weekly limit · resets Dec 6, 4am (UTC)"
# post_to_ome runs in the background with curl's 2 s timeout.
POST_WAIT_S = 5


def hook_input(event, **fields):
    return {
        "session_id": SESSION,
        "transcript_path": f"/nonexistent/{SESSION}.jsonl",
        "cwd": CWD,
        "hook_event_name": event,
        **fields,
    }


class Listener(http.server.ThreadingHTTPServer):
    def __init__(self):
        super().__init__(("127.0.0.1", 0), PostHandler)
        self.posts = queue.Queue()


class PostHandler(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        body = self.rfile.read(int(self.headers["content-length"]))
        self.server.posts.put(
            (self.path, self.headers["authorization"], json.loads(body))
        )
        self.send_response(200)
        self.end_headers()

    def log_message(self, *args):
        pass


@unittest.skipUnless(
    shutil.which("jq") and shutil.which("curl"), "notify.sh needs jq and curl"
)
class TestOmePost(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = Path(tmp.name)
        home = self.tmp / "home"
        (home / ".config/ome").mkdir(parents=True)
        (home / ".config/ome/session-hook.token").write_text(TOKEN + "\n")
        # Stubs for the desktop tools notify.sh calls after the post, so a
        # run on the laptop never reaches the live compositor or terminal.
        stub_bin = self.tmp / "bin"
        stub_bin.mkdir()
        (home / ".local/bin").mkdir(parents=True)
        for stub in (stub_bin / "hyprctl", home / ".local/bin/notify"):
            stub.write_text("#!/bin/sh\nexit 1\n")
            stub.chmod(0o755)
        for name in ("run", "state"):
            (self.tmp / name).mkdir(mode=0o700)

        self.listener = Listener()
        thread = threading.Thread(target=self.listener.serve_forever, daemon=True)
        thread.start()
        self.addCleanup(self.listener.server_close)
        self.addCleanup(self.listener.shutdown)
        port = self.listener.server_address[1]
        # The stand-in curl records the URL of each POST and sends it to the
        # local listener instead, since notify.sh's URL has no override.
        self.urls = self.tmp / "urls"
        curl = shlex.quote(shutil.which("curl"))
        (stub_bin / "curl").write_text(
            f"""#!/bin/bash
[[ " $* " == *" POST "* ]] || exec {curl} "$@"
args=()
for a in "$@"; do
  if [[ $a == http*://* ]]; then
    printf '%s\\n' "$a" >>{shlex.quote(str(self.urls))}
    a=http://127.0.0.1:{port}/hooks/session
  fi
  args+=("$a")
done
exec {curl} "${{args[@]}}"
"""
        )
        (stub_bin / "curl").chmod(0o755)
        self.env = {
            "PATH": f"{stub_bin}:{os.environ['PATH']}",
            "HOME": str(home),
            "XDG_RUNTIME_DIR": str(self.tmp / "run"),
            "XDG_STATE_HOME": str(self.tmp / "state"),
            "DBUS_SESSION_BUS_ADDRESS": "unix:path=/nonexistent",
            # Anything but the local listener goes to a dead proxy, so a post
            # that misses the stand-in curl never reaches the real ome.
            "ALL_PROXY": "http://127.0.0.1:9",
            "NO_PROXY": "127.0.0.1",
        }

    def post_for(self, event):
        self.started_ms = time.time_ns() // 1_000_000
        subprocess.run(
            [str(SCRIPT)],
            input=json.dumps(event),
            text=True,
            env=self.env,
            check=True,
            timeout=30,
        )
        path, auth, body = self.listener.posts.get(timeout=POST_WAIT_S)
        self.assertEqual(self.urls.read_text().splitlines()[-1], OME_URL)
        self.assertEqual(path, "/hooks/session")
        self.assertEqual(auth, f"Bearer {TOKEN}")
        return body

    def test_stop_failure_carries_error_and_its_text(self):
        body = self.post_for(
            hook_input(
                "StopFailure", error="rate_limit", last_assistant_message=LIMIT_TEXT
            )
        )
        self.assertEqual(
            body,
            {
                "host": os.uname().nodename,
                "session_id": SESSION,
                "hook_event_name": "StopFailure",
                "notification_type": None,
                "title": None,
                "message": LIMIT_TEXT,
                "cwd": CWD,
                "error": "rate_limit",
                "quiet": False,
                "at_ms": body["at_ms"],
            },
        )

    def test_the_post_says_when_the_hook_started(self):
        # ome times a wait by this, not by when the post reached it (ome#43).
        body = self.post_for(hook_input("Stop", stop_hook_active=False))
        self.assertIsInstance(body["at_ms"], int)
        self.assertGreaterEqual(body["at_ms"], self.started_ms)
        self.assertLessEqual(body["at_ms"], time.time_ns() // 1_000_000)

    def test_stop_posts_no_reply_text(self):
        body = self.post_for(
            hook_input("Stop", stop_hook_active=False, last_assistant_message="reply")
        )
        self.assertEqual(body["hook_event_name"], "Stop")
        self.assertIsNone(body["message"])
        self.assertNotIn("error", body)
        self.assertNotIn("reply", json.dumps(body))

    def test_notification_passes_its_fields(self):
        body = self.post_for(
            hook_input(
                "Notification",
                notification_type="permission_prompt",
                title="Claude Code",
                message="Claude needs your permission to use Bash",
            )
        )
        self.assertEqual(body["notification_type"], "permission_prompt")
        self.assertEqual(body["title"], "Claude Code")
        self.assertEqual(body["message"], "Claude needs your permission to use Bash")

    def test_the_old_url_variable_moves_nothing(self):
        # OME_SESSION_HOOK_URL was the override; a project's settings env
        # reaches hooks, so it could send the token anywhere.
        self.env["OME_SESSION_HOOK_URL"] = "http://127.0.0.1:9/hooks/session"
        self.post_for(hook_input("Stop", stop_hook_active=False))


if __name__ == "__main__":
    unittest.main()
