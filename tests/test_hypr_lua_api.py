"""Hyprland Lua calls that fail without moving anything.

`HLMonitor.set_workspace` takes a workspace object, a string or a
number (`LuaMonitor.cpp`, 0.57.2). A table only reports "expected a
workspace object or selector", so a monitor plugged in after login
stayed on workspace 10 (#103).
"""

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HYPR = ROOT / "home/hypr/.config/hypr"
TABLE_ARG = re.compile(r":set_workspace\s*\(\s*\{")


class SetWorkspaceTest(unittest.TestCase):
    def test_no_table_argument(self):
        found = []
        for path in sorted(HYPR.rglob("*.lua")):
            lines = path.read_text().splitlines()
            for n, line in enumerate(lines, 1):
                code = line.split("--", 1)[0]
                if TABLE_ARG.search(code):
                    found.append(f"{path.relative_to(ROOT)}:{n}")
        self.assertEqual(found, [], "set_workspace given a table")


if __name__ == "__main__":
    unittest.main()
