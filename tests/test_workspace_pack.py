"""Gap closing and Super+Shift+[ / ] plans in workspace_pack.lua, run in plain Lua.

A plan is a list of change_id steps. Hyprland refuses a step whose
target number is in use, and nothing reports it, so each plan here is
replayed against the numbers in use and must end with the window's
number free and every display's order kept.
"""

import shutil
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HYPR = ROOT / "home/hypr/.config/hypr"
LUA = shutil.which("lua")

RUN = """
package.path = arg[1] .. "/?.lua;" .. package.path
local M = require("workspace_pack")
local kind, here, dir = arg[2], tonumber(arg[3]), tonumber(arg[4])
local mine, busy = {}, {}
for n in arg[5]:gmatch("%d+") do mine[#mine + 1] = tonumber(n) end
for n in arg[6]:gmatch("%d+") do busy[tonumber(n)] = true end
local steps, target
if kind == "pack" then
    steps = M.plan_pack(busy)
elseif kind == "insert" then
    steps, target = M.plan_insert(here, mine, busy, dir)
else
    steps = M.plan_swap(here, mine, busy, dir)
end
if not steps then print("nil") return end
local out = {}
for _, s in ipairs(steps) do out[#out + 1] = s.from .. ">" .. s.to end
print(table.concat(out, " ") .. "|" .. tostring(target))
"""


def plan(kind, here, dir, mine, busy):
    """Run a planner; return (steps, target) or None."""
    line = subprocess.run(
        [LUA, "-", str(HYPR), kind, str(here), str(dir),
         ",".join(map(str, mine)), ",".join(map(str, busy))],
        input=RUN, capture_output=True, text=True, check=True,
    ).stdout.strip()
    if line == "nil":
        return None
    steps_text, target = line.split("|")
    steps = [tuple(map(int, s.split(">"))) for s in steps_text.split()]
    return steps, None if target == "nil" else int(target)


def replay(steps, displays):
    """Apply steps to {display: [numbers]}; fail on a taken target."""
    where = {n: d for d, ns in displays.items() for n in ns}
    for src, dst in steps:
        assert src in where, f"step {src}>{dst}: {src} does not exist"
        assert dst not in where, f"step {src}>{dst}: {dst} is in use"
        where[dst] = where.pop(src)
    return where


@unittest.skipUnless(LUA, "lua not installed")
class InsertTest(unittest.TestCase):
    def check(self, here, dir, displays, want_target, want_steps=None):
        laptop = displays["laptop"]
        busy = sorted(n for ns in displays.values() for n in ns)
        steps, target = plan("insert", here, dir, laptop, busy)
        self.assertEqual(target, want_target)
        if want_steps is not None:
            self.assertEqual(steps, want_steps)
        where = replay(steps, displays)
        self.assertNotIn(target, where, "the window's number is taken")
        for d, ns in displays.items():
            # Old numbers in old order map to new numbers in new order.
            moved = dict(steps and _follow(steps) or {})
            renamed = [moved.get(n, n) for n in sorted(ns)]
            self.assertEqual(renamed, sorted(renamed), f"{d} reordered")

    def test_after_with_next_free(self):
        self.check(2, 1, {"laptop": [1, 2]}, 3, [])

    def test_after_shifts_the_run(self):
        self.check(2, 1, {"laptop": [1, 2, 3]}, 3, [(3, 4)])

    def test_after_shifts_the_other_display_in_order(self):
        self.check(2, 1, {"laptop": [1, 2], "hdmi": [3, 4]}, 3,
                   [(4, 5), (3, 4)])

    def test_after_keeps_a_hole_past_the_run(self):
        self.check(1, 1, {"laptop": [1, 2, 5]}, 2, [(2, 3)])

    def test_before_with_previous_free(self):
        self.check(3, -1, {"laptop": [1, 3]}, 2, [])

    def test_before_the_first(self):
        self.check(1, -1, {"laptop": [1, 2]}, 1, [(2, 3), (1, 2)])

    def test_before_when_previous_is_another_display(self):
        self.check(3, -1, {"laptop": [1, 3], "hdmi": [2]}, 3, [(3, 4)])

    def test_shifts_down_rather_than_past_ten(self):
        self.check(9, 1, {"laptop": [8, 9, 10]}, 9, [(8, 7), (9, 8)])

    def test_after_the_tenth(self):
        self.check(10, 1, {"laptop": [9, 10]}, 10, [(9, 8), (10, 9)])

    def test_before_shifts_down_rather_than_past_ten(self):
        self.check(10, -1, {"laptop": [9, 10]}, 9, [(9, 8)])

    def test_no_limit_once_something_is_past_ten(self):
        self.check(12, -1, {"laptop": [12]}, 11, [])
        self.check(11, 1, {"laptop": [11]}, 12, [])

    def test_all_ten_in_use(self):
        every = list(range(1, 11))
        for here in every:
            for dir in (-1, 1):
                self.assertIsNone(plan("insert", here, dir, every, every))

    def test_not_on_this_display(self):
        self.assertIsNone(plan("insert", 4, 1, [1, 2], [1, 2, 4]))


@unittest.skipUnless(LUA, "lua not installed")
class SwapTest(unittest.TestCase):
    def test_trades_with_the_neighbour_on_this_display(self):
        displays = {"laptop": [1, 2, 5], "hdmi": [3]}
        steps, _ = plan("swap", 2, 1, [1, 2, 5], [1, 2, 3, 5])
        where = replay(steps, displays)
        self.assertEqual(sorted(where), [1, 2, 3, 5])
        self.assertEqual(_follow(steps), {2: 5, 5: 2})

    def test_nothing_at_the_edge(self):
        self.assertEqual(plan("swap", 5, 1, [1, 2, 5], [1, 2, 5])[0], [])


@unittest.skipUnless(LUA, "lua not installed")
class PackTest(unittest.TestCase):
    def test_closes_gaps_keeping_each_display(self):
        displays = {"laptop": [2, 5, 11], "hdmi": [4, 9]}
        busy = [2, 4, 5, 9, 11]
        steps, _ = plan("pack", 0, 0, [], busy)
        where = replay(steps, displays)
        self.assertEqual(where, {1: "laptop", 2: "hdmi", 3: "laptop",
                                 4: "hdmi", 5: "laptop"})

    def test_switching_closes_gaps_but_holds_an_empty_one_on_screen(self):
        # Hyprland stubbed: windows per workspace, 7 shown on the second
        # display. The switch event arms the timer, which is run at once.
        script = '''
        package.path = arg[1] .. "/?.lua;" .. package.path
        local windows = { [1] = 1, [3] = 1, [7] = tonumber(arg[2]), [9] = 1 }
        local on, moves = {}, {}
        local function ws(id)
            local pinned = (id == 7 and arg[3] == "pinned") and 1 or 0
            return { id = id, windows = windows[id] + pinned, monitor = "a" }
        end
        hl = {
            on = function(name, fn) on[name] = fn end,
            timer = function(fn) fn() return { is_enabled = function() return false end } end,
            get_workspaces = function() return { ws(1), ws(3), ws(7), ws(9) } end,
            get_monitors = function() return { { active_workspace = ws(7) } } end,
            get_workspace_windows = function(id)
                local out = {}
                for i = 1, windows[id] do out[i] = { address = id .. "-" .. i } end
                if id == 7 and arg[3] == "pinned" then
                    out[#out + 1] = { address = "pip", pinned = true }
                end
                return out
            end,
            dispatch = function(m) if m then moves[#moves + 1] = m end end,
            dsp = { workspace = {
                change_id = function(a) return a.workspace .. ">" .. a.id end,
                rename = function() end } },
        }
        require("workspace_pack").watch()
        on["workspace.active"]()
        print(table.concat(moves, " "))
        '''
        for windows_on_7, pin, want in ((0, "", "3>2 9>8"),
                                        (0, "pinned", "3>2 9>8"),
                                        (1, "", "3>2 7>3 9>4")):
            out = subprocess.run(
                [LUA, "-", str(HYPR), str(windows_on_7), pin], input=script,
                capture_output=True, text=True, check=True).stdout.strip()
            self.assertEqual(out, want)

    def test_nothing_to_close(self):
        self.assertEqual(plan("pack", 0, 0, [], [1, 2, 3])[0], [])


def _follow(steps):
    """Where each original number ends up after all steps."""
    final = {}
    for src, dst in steps:
        origin = next((o for o, cur in final.items() if cur == src), src)
        final[origin] = dst
    return {o: n for o, n in final.items() if o != n}


if __name__ == "__main__":
    unittest.main()
