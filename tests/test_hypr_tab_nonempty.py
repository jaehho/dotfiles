"""hypr-tab-nonempty (Super+Tab, Super+Shift+Tab) steps through the
focused display's workspaces that have windows.

A fake `hyprctl` answers the three queries from a layout and records the
dispatch, so no compositor is needed.
"""

import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "home/hypr/.local/bin/hypr-tab-nonempty"

FAKE_HYPRCTL = """#!/usr/bin/env bash
case "$1" in
  monitors|workspaces|clients) cat "$LAYOUT/$1.json" ;;
  dispatch) echo "$2" > "$LAYOUT/dispatch" ;;
esac
"""


class TestTab(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = Path(tmp.name)
        hyprctl = self.tmp / "hyprctl"
        hyprctl.write_text(FAKE_HYPRCTL)
        hyprctl.chmod(0o755)

    def tab(self, direction, on, windows, displays):
        """Where the script goes from workspace `on` (on the focused
        display, the first in `displays`), or None if it stays.
        displays: {name: [workspace ids]}; windows: ids with a window."""
        focused = next(iter(displays))
        monitors = [{"name": name, "focused": name == focused, "activeWorkspace": {"id": on if name == focused else ids[0]}} for name, ids in displays.items()]
        workspaces = [{"id": i, "monitor": name} for name, ids in displays.items() for i in ids]
        clients = [{"workspace": {"id": i}} for i in windows]
        for name, value in (("monitors", monitors), ("workspaces", workspaces), ("clients", clients)):
            (self.tmp / f"{name}.json").write_text(json.dumps(value))
        env = {**os.environ, "PATH": f"{self.tmp}:{os.environ['PATH']}", "LAYOUT": str(self.tmp)}
        dispatch = self.tmp / "dispatch"
        dispatch.unlink(missing_ok=True)
        subprocess.run([SCRIPT, direction], env=env, check=True)
        if not dispatch.exists():
            return None
        return int(dispatch.read_text().split("workspace = ")[1].split()[0])

    def test_steps_among_occupied(self):
        displays = {"eDP-1": [1, 2, 3, 4]}
        self.assertEqual(self.tab("next", 3, [1, 2, 3, 4], displays), 4)
        self.assertEqual(self.tab("prev", 3, [1, 2, 3, 4], displays), 2)
        self.assertEqual(self.tab("next", 4, [1, 2, 3, 4], displays), 1)

    def test_skips_empty_and_other_display(self):
        displays = {"eDP-1": [1, 2, 3], "HDMI-A-2": [4]}
        self.assertEqual(self.tab("next", 1, [1, 3, 4], displays), 3)

    def test_leaves_an_empty_workspace_by_number(self):
        displays = {"eDP-1": [1, 2, 3, 4, 5, 7], "HDMI-A-2": [6]}
        self.assertEqual(self.tab("prev", 7, [1, 2, 3, 4, 5, 6], displays), 5)
        self.assertEqual(self.tab("next", 7, [1, 2, 3, 4, 5, 6], displays), 1)

    def test_leaves_an_empty_workspace_for_the_only_occupied_one(self):
        displays = {"HDMI-A-2": [5, 6], "eDP-1": [1, 2]}
        self.assertEqual(self.tab("prev", 6, [1, 2, 5], displays), 5)
        self.assertEqual(self.tab("next", 6, [1, 2, 5], displays), 5)

    def test_stays_on_the_only_occupied_one(self):
        # binds:workspace_back_and_forth would turn a focus of the
        # workspace on screen into a jump to the last one.
        displays = {"HDMI-A-2": [5], "eDP-1": [1, 2]}
        self.assertIsNone(self.tab("next", 5, [1, 2, 5], displays))
        self.assertIsNone(self.tab("prev", 5, [1, 2, 5], displays))


if __name__ == "__main__":
    unittest.main()
