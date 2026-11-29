-- Screens: keep one display showing a picture.
--
-- Hyprland places monitors itself (the catch-all rule in hyprland.lua, or
-- the rules nwg-displays saves to monitors.lua) and their workspaces too: a
-- new display gets the lowest free number, and one that comes back during
-- the session gets back the workspaces it had (0.57's monitor lifecycle
-- policy). Turning screens off and mirroring are nwg-displays' (F1). This
-- module covers the one gap: with the laptop panel turned off there,
-- unplugging the last external leaves nothing showing, so the panel comes
-- back on until the next reload.

local LAPTOP_PATTERN = "eDP-"
local DEBOUNCE_MS    = 500

local function is_laptop(m)
    return m.name:sub(1, #LAPTOP_PATTERN) == LAPTOP_PATTERN
end

-- Outputs showing their own picture, or with `all` every connected one
-- (turned off and mirroring too). With none left Hyprland invents one called
-- FALLBACK; that is not a screen, so it is left out.
local function monitors(all)
    local list = all and hl.get_monitors({ all = true }) or hl.get_monitors()
    local out = {}
    for _, m in ipairs(list or {}) do
        if m.name ~= "FALLBACK" then out[#out + 1] = m end
    end
    return out
end

-- The rule selector for an override. nwg-displays (use-desc) keys a
-- monitor's rule as "desc:<description>"; hl.monitor merges into a rule
-- with the same selector, so the override changes only the fields it sets
-- and lasts until the next config reload. A headless output (the tablet)
-- has no real description: its name.
local function selector(m)
    if m.backend == "drm" and (m.description or "") ~= "" then
        return "desc:" .. m.description
    end
    return m.name
end

local function override(m, fields)
    fields.output = selector(m)
    hl.monitor(fields)
end

-- Nothing visible: the laptop was turned off (in nwg-displays) and the
-- last external just left. Turn the laptop (or any output) back on.
local function apply()
    if #monitors() > 0 then return end
    local all = monitors(true)
    local target
    for _, m in ipairs(all) do
        if is_laptop(m) then target = m end
    end
    target = target or all[1]
    if target then override(target, { disabled = false, mirror = "" }) end
end

-- Trailing-edge debounce: hotplug fires several events in a burst.
-- opts.type is mandatory ("repeat" or "oneshot") and hl.timer returns nil
-- without it. Creating it armed also gives the initial check, since the
-- config is parsed before monitors can be queried; that covers startup and
-- every reload (no event fires on a reload).
local function new_timer()
    return hl.timer(apply, { timeout = DEBOUNCE_MS, type = "oneshot" })
end
local pending = new_timer()

-- While armed, set_enabled(true) restarts the countdown, which is the
-- debounce. A oneshot that has fired is spent (is_enabled() is nil and
-- set_enabled revives nothing), so that case needs a new timer.
local function schedule()
    if pending:is_enabled() then
        pending:set_enabled(true)
    else
        pending = new_timer()
    end
end

hl.on("monitor.added", schedule)
hl.on("monitor.removed", schedule)

-- An output arriving or leaving by a path that fires no event (the headless
-- tablet): clear a turned-off state its rule may still carry, so a new one
-- under the same name comes up on, and check again.
local function forget(name)
    hl.monitor({ output = name, disabled = false })
    schedule()
end

return {
    apply = apply,
    forget = forget,
}
