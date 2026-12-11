"""marimo-servers stops only an idle server it started, never one mid-run or across a
suspend, and opens a link on the server of the link's own checkout."""

import importlib.machinery
import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "home/laptop/.local/bin/marimo-servers"
loader = importlib.machinery.SourceFileLoader("marimo_servers", str(SCRIPT))
ms = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))
loader.exec_module(ms)

PORT = 2718
MINUTE = 60.0


def signals(*, run_active=False, unsaved=(), connections=0, tabs=(), visible=frozenset(), folder=True):
    return ms.Signals(
        host_api=True,
        host=ms.HostState(run_active, tuple(unsaved)),
        connections=connections,
        tabs=tuple(tabs),
        visible_titles=frozenset(visible),
        folder_exists=folder,
    )


def activity(*, busy=False, unsaved=(), open=False, read=False, folder=True, host_api=True):
    return ms.Activity(busy, tuple(unsaved) if unsaved is not None else None, open, read, folder, host_api)


def tab(*, port=PORT, active=False, last_accessed_ms=0, window_title="w"):
    return ms.Tab(f"http://127.0.0.1:{port}/?file=a.py", active, last_accessed_ms, window_title)


def server(root=None, only_file=None, *, by_agent=False, port=PORT):
    entry = ms.RegistryEntry(Path("/r.json"), 1, "127.0.0.1", port, "", "0.26.0")
    return ms.Server(entry, root, only_file, None, by_agent)


def first_stop(activities, minutes):
    """decide_stop once a minute for `minutes` from a fresh start, the activity of each
    minute from `activities` (a function of the minute); the minute and reason of the
    first stop, or None."""
    idle = ms.Idle(0.0, 0.0, None)
    for minute in range(1, minutes + 1):
        idle, reason = ms.decide_stop(idle, activities(minute), now=minute * MINUTE)
        if reason:
            return minute, reason
    return None


class DecideStop(unittest.TestCase):
    def test_nothing_open_stops_after_the_limit(self):
        minute, reason = first_stop(lambda m: activity(), 120)
        self.assertEqual(minute * MINUTE, ms.NOTHING_OPEN_LIMIT_S)
        self.assertIn("no run, connection or tab", reason)

    def test_a_run_keeps_it_however_long(self):
        self.assertIsNone(first_stop(lambda m: activity(busy=True), 48 * 60))

    def test_unsaved_changes_keep_it_however_long(self):
        self.assertIsNone(first_stop(lambda m: activity(unsaved=["a.py"]), 48 * 60))

    def test_a_failed_check_blocks_the_stop_without_resetting_idle_time(self):
        """While the run check fails nothing stops; once it answers, the idle time that
        passed meanwhile counts."""
        limit = int(ms.NOTHING_OPEN_LIMIT_S // MINUTE)
        failing_until = limit + 10
        stop = first_stop(lambda m: activity(busy=None if m <= failing_until else False), 3 * limit)
        self.assertEqual(stop[0], failing_until + 1)

    def test_a_failed_window_check_does_not_keep_a_server_with_nothing_open(self):
        failed_windows = signals()._replace(visible_titles=None)
        nothing = ms.assess_activity(failed_windows, port=PORT, since_ms=0)
        self.assertIsNotNone(first_stop(lambda m: nothing, 120))

    def test_without_a_host_api_it_is_never_stopped_for_being_idle(self):
        blind = activity(busy=None, unsaved=None, host_api=False)
        self.assertIsNone(first_stop(lambda m: blind, 48 * 60))

    def test_an_open_tab_nobody_looks_at_stops_after_the_unread_limit(self):
        minute, reason = first_stop(lambda m: activity(open=True), 24 * 60)
        self.assertEqual(minute * MINUTE, ms.UNREAD_LIMIT_S)
        self.assertIn("looked at", reason)

    def test_a_folder_gone_for_a_moment_does_not_stop_it(self):
        self.assertIsNone(first_stop(lambda m: activity(open=True, read=True, folder=m != 3), 10))

    def test_a_folder_gone_stops_it_but_not_mid_run(self):
        minute, reason = first_stop(lambda m: activity(open=True, read=True, folder=False), 10)
        self.assertEqual((minute, reason), (1 + ms.FOLDER_GONE_LIMIT_S // MINUTE, "its folder is gone"))
        self.assertIsNone(first_stop(lambda m: activity(busy=True, folder=False), 10))

    def test_a_suspend_does_not_count(self):
        """Idle time is monotonic, which stops in a suspend: a check right after a
        night's suspend sees one minute more, and Firefox's lastAccessed is compared with
        the previous check, not with the clock."""
        before = ms.decide_stop(ms.Idle(0.0, 0.0, None), activity(open=True), now=MINUTE)
        wall_before_ms = 1_000_000
        left_before_suspend = tab(last_accessed_ms=wall_before_ms - 5)
        after_suspend = ms.assess_activity(signals(tabs=[left_before_suspend]), port=PORT, since_ms=wall_before_ms)
        after = ms.decide_stop(before.idle, after_suspend, now=2 * MINUTE)
        self.assertEqual((before.stop_reason, after.stop_reason), (None, None))
        self.assertEqual(after.idle.last_read, 0.0)


class AssessActivity(unittest.TestCase):
    """Firefox reports the tab on show in every window as used now, so only its window
    being on a shown workspace says someone reads it."""

    def test_the_shown_tab_of_a_visible_window_is_read(self):
        shown = tab(active=True, last_accessed_ms=10**13, window_title="127.0.0.1:2718 — a.py")
        found = ms.assess_activity(signals(tabs=[shown], visible={shown.window_title}), port=PORT, since_ms=0)
        self.assertTrue(found.read)

    def test_the_shown_tab_on_a_hidden_workspace_is_not_read(self):
        shown = tab(active=True, last_accessed_ms=10**13, window_title="127.0.0.1:2718 — a.py")
        found = ms.assess_activity(signals(tabs=[shown], visible=set()), port=PORT, since_ms=0)
        self.assertEqual((found.open, found.read), (True, False))

    def test_a_background_tab_left_since_the_last_check_is_read(self):
        found = ms.assess_activity(signals(tabs=[tab(last_accessed_ms=500)]), port=PORT, since_ms=400)
        self.assertTrue(found.read)

    def test_tabs_of_another_port_do_not_count(self):
        other = tab(port=2719, active=True, last_accessed_ms=500)
        found = ms.assess_activity(signals(tabs=[other], visible={"w"}), port=PORT, since_ms=0)
        self.assertEqual((found.open, found.read), (False, False))

    def test_a_connection_keeps_it_open(self):
        found = ms.assess_activity(signals(connections=1), port=PORT, since_ms=0)
        self.assertEqual((found.open, found.read), (True, False))

    def test_an_unknown_window_check_leaves_read_unknown_only_for_a_shown_tab(self):
        shown = signals(tabs=[tab(active=True)])._replace(visible_titles=None)
        self.assertIsNone(ms.assess_activity(shown, port=PORT, since_ms=0).read)

    def test_unsaved_changes_come_from_the_document_etags(self):
        events = [("document", {"document": {"etag": "b", "saved_etag": "a"}}), ("run", {"run": {"state": {"status": "completed"}}})]
        self.assertEqual(ms.summarize_notebook(events), (False, True))


class PickServer(unittest.TestCase):
    def test_the_links_own_worktree(self):
        main, worktree = server("/p/lab/notebooks", port=2719), server("/p/lab.wt/x/notebooks", port=2718)
        match = ms.pick_server("/p/lab.wt/x/notebooks/a/b.py", "/p/lab.wt/x", [main, worktree])
        self.assertEqual((match.server.entry.port, match.file_key), (2718, "a/b.py"))

    def test_not_a_server_above_the_project(self):
        """A worktree nested in the main checkout gets its own server, not the main one's."""
        main = server("/p/lab")
        self.assertIsNone(ms.pick_server("/p/lab/.wt/x/notebooks/a.py", "/p/lab/.wt/x", [main]))

    def test_the_deepest_root(self):
        project, notebooks = server("/p/lab", port=1), server("/p/lab/notebooks", port=2)
        match = ms.pick_server("/p/lab/notebooks/a.py", "/p/lab", [project, notebooks])
        self.assertEqual((match.server.entry.port, match.file_key), (2, "a.py"))

    def test_not_an_agents_server(self):
        self.assertIsNone(ms.pick_server("/p/lab/notebooks/a.py", "/p/lab", [server("/p/lab", by_agent=True)]))

    def test_a_server_of_one_file(self):
        match = ms.pick_server("/p/lab/notebooks/a.py", "/p/lab", [server(only_file="/p/lab/notebooks/a.py")])
        self.assertEqual(match.file_key, "/p/lab/notebooks/a.py")


class FindServedOperand(unittest.TestCase):
    def test_writelog_with_flags(self):
        tokens = ["/v/bin/python", "/h/.local/bin/marimo-writelog", "edit", "--watch", "--no-token", "--headless", "/p/nb"]
        self.assertEqual(ms.find_served_operand(tokens), "/p/nb")

    def test_options_with_values_and_a_uv_run_wrapper(self):
        tokens = ["uv", "run", "marimo", "run", "--port", "42395", "--timeout", "5", "notebooks/a.py"]
        self.assertEqual(ms.find_served_operand(tokens), "notebooks/a.py")

    def test_no_operand(self):
        self.assertIsNone(ms.find_served_operand(["python", "-m", "marimo", "edit", "-p", "2718"]))


class ParseTarget(unittest.TestCase):
    def test_link_with_anchor_and_escapes(self):
        target = ms.parse_target("marimo:///tmp/a%20b/c.py#the-heading")
        self.assertEqual((target.path, target.fragment), ("/tmp/a b/c.py", "the-heading"))

    def test_link_with_a_host_is_refused(self):
        with self.assertRaises(SystemExit):
            ms.parse_target("marimo://example.com/tmp/c.py")


if __name__ == "__main__":
    unittest.main()
