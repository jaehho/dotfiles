-- Workspace numbering. When a workspace goes, the ones above it move down
-- to close the gap (tmux renumber-windows). Super+Shift+[ / ] gives the
-- focused window a workspace of its own right before (dir = -1) or after
-- (dir = 1) the one it is on, and focus follows it. A window alone on its
-- workspace (pinned ones ride along with whatever is on screen, so they
-- don't count) has that already: its workspace trades places with the
-- neighbour on its display instead.
--
-- Hyprland has neither, so this renumbers with
-- hl.dsp.workspace.change_id: the workspace keeps its windows, layout and
-- display, only its number moves. Numbers are global and nothing ties one
-- to a display (Hyprland's defaults), so the planners see every number in
-- use on any display. Every move here keeps each display's order.

local M = {}

local LAST_BOUND = 10
local DEBOUNCE_MS = 300

-- The run of numbers in use from start moves by one in direction by, the
-- far end first, so each target is free when change_id asks for it (it
-- refuses a number in use). nil when the run has no free number to move
-- into from 1 to last.
local function shift(start, by, busy, last)
    local free = start
    while busy[free] do
        free = free + by
    end
    if free < 1 or free > last then return nil end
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
-- LAST_BOUND are all in use. With a number past LAST_BOUND already in use
-- there is no upper limit to keep.
function M.plan_insert(here, mine, busy, dir)
    if not index_of(mine, here) then return nil end
    local last = LAST_BOUND
    for id in pairs(busy) do
        if id > LAST_BOUND then last = math.huge end
    end
    local beside = here + dir
    if beside >= 1 and beside <= last and not busy[beside] then
        return {}, beside
    end
    -- The window goes between the numbers above - 1 and above.
    local above = dir > 0 and here + 1 or here
    local up = shift(above, 1, busy, last)
    if up then return up, above end
    local down = shift(above - 1, -1, busy, last)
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

-- change_id steps that number everything in use 1, 2, 3, ... in the same
-- order. Lowest first, so each target is free by the time it is asked for.
function M.plan_pack(busy)
    local ids = {}
    for id in pairs(busy) do ids[#ids + 1] = id end
    table.sort(ids)
    local steps = {}
    for to, from in ipairs(ids) do
        if from ~= to then steps[#steps + 1] = { from = from, to = to } end
    end
    return steps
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

-- The numbers in use on any display, and those on the given one, ascending.
local function numbers_in_use(display)
    local busy, mine = {}, {}
    for _, w in ipairs(hl.get_workspaces() or {}) do
        local id = tonumber(w.id)
        if id and id > 0 and not w.special then
            busy[id] = true
            if display and monitor_name(w.monitor) == display then
                mine[#mine + 1] = id
            end
        end
    end
    table.sort(mine)
    return busy, mine
end

local function pack()
    renumber(M.plan_pack((numbers_in_use())))
end

-- Packs only when a workspace goes, never on reload, so a number picked on
-- purpose (Super+9 past a gap) holds until then. The delay lets a burst of
-- removals settle. A spent oneshot cannot be re-armed, hence the new timer.
local pending

function M.watch()
    hl.on("workspace.removed", function()
        if pending and pending:is_enabled() then
            pending:set_enabled(true)
        else
            pending = hl.timer(pack, { timeout = DEBOUNCE_MS, type = "oneshot" })
        end
    end)
end

function M.move_window_beside(dir)
    local win = hl.get_active_window()
    if not win or win.pinned then return end
    local ws = win.workspace
    local here = ws and tonumber(ws.id)
    local display = ws and monitor_name(ws.monitor)
    if not here or here < 1 or not display then return end

    local busy, mine = numbers_in_use(display)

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
