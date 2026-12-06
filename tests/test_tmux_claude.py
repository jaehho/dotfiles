"""tmux-claude resumes a Claude pane with the launch flags a resume needs.

Every continuum save rewrites each Claude pane's command, and nothing shows
which flags it kept until a restore: a session that comes back without its
`--settings` or `--add-dir`, in a wider permission mode than it left, with
its first prompt sent again, with a command that grows by one `--add-dir` per
restore, or not at all because a file its flags name is gone.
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
LAUNCH_DIR = Path(SESSION["cwd"])


def words_of(flags):
    return [word for flag in flags for word in flag.words()]


def kept_words(launch_args):
    return words_of(tc.select_resume_flags(launch_args))


def replay(launch_args):
    """The flags a resume repeats when every file they name survives."""
    return tc.replay_flags(
        launch_args, launch_dir=LAUNCH_DIR, survives=lambda path: True
    ).flags


class TestSelectResumeFlags(unittest.TestCase):
    def test_the_prompt_is_never_repeated(self):
        launch = ["--name", "worker", "--model", "fable", "Fix the touchscreen"]
        self.assertEqual(kept_words(launch), [])
        launch = ["--dangerously-skip-permissions", "Fix the touchscreen"]
        self.assertEqual(kept_words(launch), ["--allow-dangerously-skip-permissions"])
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

    def test_bypass_comes_back_only_as_an_offer_in_any_spelling(self):
        for launch in (
            ["--dangerously-skip-permissions"],
            ["--permission-mode", "bypassPermissions", "Start"],
            ["--permission-mode=bypassPermissions"],
            ["--allow-dangerously-skip-permissions", "--dangerously-skip-permissions"],
        ):
            self.assertEqual(
                kept_words(launch), ["--allow-dangerously-skip-permissions"]
            )

    def test_a_value_is_the_next_word_whatever_it_looks_like(self):
        launch = ["--append-system-prompt", "--be-terse", "--bare"]
        self.assertEqual(kept_words(launch), launch)


class TestReplayFlags(unittest.TestCase):
    def test_one_flag_that_cannot_come_back_keeps_out_all(self):
        grants = ["--dangerously-skip-permissions", "--add-dir", "/data"]
        untypeable = ["--settings", '{"env": {"P": "C:\\\\x"}}']
        self.assertEqual(replay(grants + untypeable), [])
        gone = ["--settings", "/tmp/fleet/s.json"]
        lost = tc.replay_flags(
            grants + gone, launch_dir=LAUNCH_DIR, survives=lambda path: False
        )
        self.assertEqual(lost.flags, [])
        self.assertIn("/tmp/fleet/s.json", lost.blockers[0])

    def test_paths_name_the_same_files_from_any_folder(self):
        launch = [
            "--settings", "s.json",
            "--mcp-config", "m.json", '{"mcpServers": {}}',
            "--add-dir", "../shared",
            "--append-system-prompt-file=/home/me/prompt.md",
        ]  # fmt: skip
        self.assertEqual(
            words_of(replay(launch)),
            ["--settings", "/home/me/projects/lab/s.json",
             "--mcp-config", "/home/me/projects/lab/m.json", '{"mcpServers": {}}',
             "--add-dir", "/home/me/projects/lab/../shared",
             "--append-system-prompt-file=/home/me/prompt.md"],
        )  # fmt: skip

    def test_only_inline_json_needs_no_file(self):
        flags = tc.select_resume_flags(
            ["--settings", ' {"model": "x"} ', "--mcp-config", "[1]", "{bad"]
        )
        self.assertEqual([tc.startup_files(flag) for flag in flags], [[], ["{bad"]])

    def test_tmp_files_outside_scratch_do_not_survive_a_reboot(self):
        self.assertFalse(tc.survives_restore("/tmp", scratch=Path("/tmp/claude-0")))
        self.assertTrue(tc.survives_restore("/tmp", scratch=Path("/tmp")))
        self.assertTrue(tc.survives_restore(str(SCRIPT)))
        self.assertFalse(tc.survives_restore(str(SCRIPT) + ".gone"))

    def test_only_typeable_words_pass(self):
        self.assertTrue(tc.can_type("/home/me/a folder/it's.json"))
        self.assertFalse(tc.can_type('{"env": {"P": "C:\\\\x"}}'))
        self.assertFalse(tc.can_type("line one\nline two"))


class TestPermissionMode(unittest.TestCase):
    def test_the_mode_recorded_last_wins_and_manual_is_spelled_out(self):
        newest_first = [
            {"type": "assistant", "cwd": "/home/me"},
            {"type": "permission-mode", "permissionMode": "default"},
            {"type": "permission-mode", "permissionMode": "bypassPermissions"},
        ]
        self.assertEqual(tc.last_permission_mode(newest_first), "manual")
        self.assertIsNone(tc.last_permission_mode(newest_first[:1]))

    def test_lost_launch_flags_take_the_mode_down_to_manual(self):
        self.assertEqual(tc.resume_mode("bypassPermissions", flags_lost=True), "manual")
        self.assertEqual(tc.resume_mode(None, flags_lost=True), "manual")
        self.assertEqual(tc.resume_mode("plan", flags_lost=True), "plan")
        self.assertEqual(
            tc.resume_mode("bypassPermissions", flags_lost=False), "bypassPermissions"
        )
        self.assertIsNone(tc.resume_mode("someLaterMode", flags_lost=False))
        self.assertIsNone(tc.resume_mode(None, flags_lost=False))

    def test_the_resume_takes_the_recorded_mode_not_the_launch_flag(self):
        flags = tc.select_resume_flags(["--dangerously-skip-permissions"])
        command = shlex.split(tc.resume_command(SESSION, None, flags, "plan"))
        self.assertNotIn("--dangerously-skip-permissions", command)
        self.assertEqual(
            command[1:4],
            ["--allow-dangerously-skip-permissions", "--permission-mode", "plan"],
        )


class TestResumeCommand(unittest.TestCase):
    def test_restoring_twice_gives_the_same_command(self):
        plain = ["--add-dir", "/data", "--settings", "s.json"]
        launch = plain + ["--permission-mode", "bypassPermissions", "Start"]
        moved_to = "/home/me/projects/lab.wt/notebook"
        for launched in (plain, launch):
            for mode in ("manual", "bypassPermissions"):
                first = tc.resume_command(SESSION, moved_to, replay(launched), mode)
                resumed = shlex.split(first)[1:]
                second = tc.resume_command(SESSION, moved_to, replay(resumed), mode)
                self.assertEqual(second, first)
        self.assertEqual(
            shlex.split(tc.resume_command(SESSION, moved_to, replay(launch), "manual")),
            ["claude", "--add-dir", "/data",
             "--settings", "/home/me/projects/lab/s.json",
             "--allow-dangerously-skip-permissions", "--add-dir", moved_to,
             "--permission-mode", "manual", "--resume", SESSION["sessionId"],
             "--name", "surfaces"],
        )  # fmt: skip

    def test_a_background_session_resumes_bare(self):
        pane = tc.Pane("lab", "2", "1", "surfaces")
        no_such_pid = 1 << 30
        bare = {pane: f"claude --resume {SESSION['sessionId']}"}
        in_named_window = SESSION | {"pid": no_such_pid}
        self.assertEqual(tc.resume_commands({1: pane}, [in_named_window]), bare)
        in_own_pane = SESSION | {"pid": no_such_pid, "kind": "bg"}
        self.assertEqual(tc.resume_commands({no_such_pid: pane}, [in_own_pane]), bare)


if __name__ == "__main__":
    unittest.main()
