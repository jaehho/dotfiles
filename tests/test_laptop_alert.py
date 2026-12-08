"""laptop-alert posts the watchdog's alert to ome's /hooks/alert with
the session hook's token, which never shows on curl's command line."""

import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "home/laptop/.local/bin/laptop-alert"
TOKEN = "s3cret-hook-token"

# Records its arguments, the header file after each `-H @`, and stdin;
# exits with $CURL_STATUS.
FAKE_CURL = r"""#!/usr/bin/env bash
out="$CALLS"
printf '%s\n' "$@" > "$out/argv"
prev=""
for arg in "$@"; do
    if [[ "$prev" == "-H" && "$arg" == @* ]]; then
        cat "${arg#@}" >> "$out/headers"
        printf '\n' >> "$out/headers"
    fi
    prev="$arg"
done
cat > "$out/stdin"
exit "${CURL_STATUS:-0}"
"""


class LaptopAlert(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.home = self.tmp / "home"
        (self.home / ".config/ome").mkdir(parents=True)
        (self.home / ".config/ome/session-hook.token").write_text(TOKEN)
        self.calls = self.tmp / "calls"
        self.calls.mkdir()
        bin_dir = self.tmp / "bin"
        bin_dir.mkdir()
        curl = bin_dir / "curl"
        curl.write_text(FAKE_CURL)
        curl.chmod(0o755)
        self.env = {
            "HOME": str(self.home),
            "PATH": f"{bin_dir}:/usr/bin:/bin",
            "CALLS": str(self.calls),
        }

    def run_script(self, *args, **env):
        return subprocess.run(
            [str(SCRIPT), *args],
            env=self.env | env,
            capture_output=True,
            text=True,
            timeout=10,
        )

    def test_it_posts_the_alert_to_ome_with_the_token(self):
        result = self.run_script("Lid closed with stay-awake ON", "Locked.")

        self.assertEqual(result.returncode, 0, result.stderr)
        argv = (self.calls / "argv").read_text().splitlines()
        self.assertEqual(argv[0], "-q")
        self.assertIn("https://ome.jaehho.com/hooks/alert", argv)
        self.assertNotIn(TOKEN, " ".join(argv))
        self.assertIn(
            f"Authorization: Bearer {TOKEN}",
            (self.calls / "headers").read_text(),
        )
        self.assertEqual(
            json.loads((self.calls / "stdin").read_text()),
            {
                "source": "laptop-watchdog",
                "title": "Lid closed with stay-awake ON",
                "body": "Locked.",
            },
        )

    def test_a_refused_post_exits_nonzero_so_the_watchdog_tries_again(self):
        result = self.run_script("t", "b", CURL_STATUS="22")

        self.assertNotEqual(result.returncode, 0)

    def test_without_the_token_nothing_is_sent(self):
        os.remove(self.home / ".config/ome/session-hook.token")

        result = self.run_script("t", "b")

        self.assertEqual(result.returncode, 1)
        self.assertFalse((self.calls / "argv").exists())
        self.assertIn("not sent", result.stderr)


if __name__ == "__main__":
    unittest.main()
