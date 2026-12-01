-- Super+Shift+[ / ]: the focused window gets a workspace of its own right
-- before (dir = -1) or after (dir = 1) the one it is on, and focus follows
-- it. A window alone on its workspace (pinned ones ride along with whatever
-- is on screen, so they don't count) has that already: its workspace trades
-- places with the neighbour on its display instead.
--
-- Hyprland has no insert, so this renumbers with
-- hl.dsp.workspace.change_id: the workspace keeps its windows, layout and
-- display, only its number moves. Numbers are global and nothing ties one
-- to a display (Hyprland's defaults), so the planners see every number in
-- use on any display. A shift moves a run of consecutive numbers by one,
-- which keeps every display's order: up, or down when going up would pass
-- the last number hyprland.lua binds a key to.

local M = {}

local LAST_BOUND = 10

-- The run of numbers in use from start moves by one in direction by, the
-- far end first, so each target is free when change_id asks for it (it
-- refuses a number in use). nil when the run has no free number to move
-- into from 1 to LAST_BOUND.
local function shift(start, by, busy)
    local free = start
    while busy[free] do
        free = free + by
    end
    if free < 1 or free > LAST_BOUND then return nil end
    local steps = {}
    for id = free - by, start, -by do
        steps[#steps + 1] = { from = id, to = id + by }
    end
    return steps
end

local function index_of(list, value)
    for i, v in ipairs(list) do
        if v == value then return i end
    end
end

-- Pure planners. here: the window's workspace number. mine: the numbers
-- of the workspaces on its display, ascending, here among them. busy:
-- { [n] = true } for every numbered workspace on any display. Both return
-- change_id steps ({from=, to=}, in order).

-- Returns steps and the number left free for the window: the one next to
-- here on the dir side when it is free, else one made by shifting up, else
-- by shifting down (a shifted workspace takes its windows along; the window
-- then moves back out). nil when here is not in mine, or when 1 to
-- LAST_BOUND are all in use.
function M.plan_insert(here, mine, busy, dir)
    if not index_of(mine, here) then return nil end
    local beside = here + dir
    if beside >= 1 and beside <= LAST_BOUND and not busy[beside] then
        return {}, beside
    end
    -- The window goes between the numbers above - 1 and above.
    local above = dir > 0 and here + 1 or here
    local up = shift(above, 1, busy)
    if up then return up, above end
    local down = shift(above - 1, -1, busy)
    if down then return down, above - 1 end
end

-- The lone window's case: here and its neighbour on this display trade
-- numbers through a free one above them all. No steps at the edge.
function M.plan_swap(here, mine, busy, dir)
    local i = index_of(mine, here)
    local other = i and mine[i + dir]
    if not other then return {} end
    local temp = 1
    for id in pairs(busy) do
        if id >= temp then temp = id + 1 end
    end
    return {
        { from = here, to = temp },
        { from = other, to = here },
        { from = temp, to = other },
    }
end

local function renumber(steps)
    for _, mv in ipairs(steps) do
        hl.dispatch(hl.dsp.workspace.change_id({ workspace = mv.from, id = mv.to }))
        -- Hyprland gives a renumbered workspace its new number as its name
        -- without emitting renameworkspace, and a workspace renamed once
        -- keeps its old name on the next change_id (CHLWorkspace::changeID
        -- skips m_name once m_wasRenamed). A same-name rename fixes both
        -- and tells the bar.
        hl.dispatch(hl.dsp.workspace.rename({ workspace = mv.to, name = tostring(mv.to) }))
    end
end

local function monitor_name(mon)
    return type(mon) == "string" and mon or (mon and mon.name)
end

function M.move_window_beside(dir)
    local win = hl.get_active_window()
    if not win or win.pinned then return end
    local ws = win.workspace
    local here = ws and tonumber(ws.id)
    local display = ws and monitor_name(ws.monitor)
    if not here or here < 1 or not display then return end

    local mine, busy = {}, {}
    for _, w in ipairs(hl.get_workspaces() or {}) do
        local id = tonumber(w.id)
        if id and id > 0 and not w.special then
            busy[id] = true
            if monitor_name(w.monitor) == display then
                mine[#mine + 1] = id
            end
        end
    end
    table.sort(mine)

    local lone = true
    for _, w in ipairs(hl.get_workspace_windows(here) or {}) do
        if w.address ~= win.address and not w.pinned then
            lone = false
            break
        end
    end
    if lone then
        renumber(M.plan_swap(here, mine, busy, dir))
        return
    end

    local steps, target = M.plan_insert(here, mine, busy, dir)
    if not steps then return end
    renumber(steps)
    -- By address: if its workspace shifted, the window went with it.
    hl.dispatch(hl.dsp.window.move({ workspace = target, window = "address:" .. win.address }))
end

return M
