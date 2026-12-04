"""tmux-claude resumes a Claude pane with the launch flags a resume needs.

Every continuum save rewrites each Claude pane's command, and nothing shows
which flags it kept until a restore: a session that comes back without its
`--settings` or `--add-dir`, with its first prompt sent again, or with a
command that grows by one `--add-dir` per restore.
"""

import shlex
import unittest
from importlib.machinery import SourceFileLoader
from importlib.util import module_from_spec, spec_from_loader
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent.parent / "home/bin/.local/bin/tmux-claude"


def load_script():
    loader = SourceFileLoader("tmux_claude", str(SCRIPT))
    module = module_from_spec(spec_from_loader(loader.name, loader))
    loader.exec_module(module)
    return module


tc = load_script()

SESSION = {
    "sessionId": "0d6c3a52-8f1e-4c1b-9a57-2f0b8d1e6c4a",
    "cwd": "/home/me/projects/lab",
    "name": "surfaces",
    "nameSource": "user",
}


def kept_words(launch_args):
    return [w for flag in tc.select_resume_flags(launch_args) for w in flag.words()]


class TestSelectResumeFlags(unittest.TestCase):
    def test_the_prompt_is_never_repeated(self):
        launch = ["--name", "worker", "--model", "fable", "Fix the touchscreen"]
        self.assertEqual(kept_words(launch), [])
        launch = ["--dangerously-skip-permissions", "Fix the touchscreen"]
        self.assertEqual(kept_words(launch), ["--dangerously-skip-permissions"])
        launch = ["--settings", "s.json", "--", "--add-dir", "/after-the-end"]
        self.assertEqual(kept_words(launch), ["--settings", "s.json"])

    def test_flags_a_resume_drops_come_back_and_others_do_not(self):
        launch = [
            "--model", "opus",
            "--settings", "/home/me/s.json",
            "--add-dir", "/a", "/b",
            "--permission-mode", "auto",
            "--allowedTools", "Bash(git log:*)",
            "-r",
        ]  # fmt: skip
        self.assertEqual(
            kept_words(launch),
            ["--settings", "/home/me/s.json", "--add-dir", "/a", "/b",
             "--allowedTools", "Bash(git log:*)"],
        )  # fmt: skip

    def test_bypass_comes_back_in_either_spelling(self):
        for launch in (
            ["--permission-mode", "bypassPermissions"],
            ["--permission-mode=bypassPermissions"],
        ):
            self.assertEqual(kept_words(launch), launch)

    def test_a_value_is_the_next_word_whatever_it_looks_like(self):
        launch = ["--append-system-prompt", "--be-terse", "--bare"]
        self.assertEqual(kept_words(launch), launch)


class TestResumeCommand(unittest.TestCase):
    def test_restoring_twice_gives_the_same_command(self):
        launch = ["--add-dir", "/data", "--settings", "s.json", "Start"]
        moved_to = "/home/me/projects/lab.wt/notebook"
        first = tc.resume_command(SESSION, moved_to, tc.select_resume_flags(launch))
        resumed = shlex.split(first)[1:]
        second = tc.resume_command(SESSION, moved_to, tc.select_resume_flags(resumed))
        self.assertEqual(second, first)
        self.assertEqual(
            shlex.split(first),
            ["claude", "--add-dir", "/data", "--settings", "s.json",
             "--add-dir", moved_to, "--resume", SESSION["sessionId"],
             "--name", "surfaces"],
        )  # fmt: skip

    def test_only_typeable_words_pass(self):
        self.assertTrue(tc.can_type("/home/me/a folder/it's.json"))
        self.assertFalse(tc.can_type('{"env": {"P": "C:\\\\x"}}'))
        self.assertFalse(tc.can_type("line one\nline two"))


if __name__ == "__main__":
    unittest.main()
