---
paths:
  - "home/hypr/**"
---

# Hyprland config

- Workspaces are 1–9, never 10: Super+N reaches only 1–9. `MAX_WORKSPACES = 9` in `screens.lua` sets the range; whatever creates, moves to or renumbers a workspace stays inside it, and `workspace_pack.lua`'s `reclaim_strays` folds any id above 9 (Hyprland makes one for a new monitor) back into 1–9.
- Monitors take Hyprland's defaults (the catch-all rule in `hyprland.lua`) or the `desc:`-keyed rules nwg-displays (F1) saves to `~/.config/hypr/monitors.lua` (generated, untracked); there is no layout daemon (#87). `screens.lua` only splits workspaces 1–9 into one block per monitor, left to right as placed, and quick settings' Workspaces start here saves which display takes the first block, per setup, in `~/.config/hypr/screens_primary.lua` (generated, untracked). Scripts read the blocks back from `hyprctl workspacerules` and never recompute them.
- If a window takes focus, record socket2 before changing a rule: `socat -u UNIX-CONNECT:$XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/.socket2.sock - | while read -r l; do echo "$(date +%T.%3N) $l"; done` while repeating the action, then read the `activewindow`, `activespecial` and `urgent` lines. That is how the Playwright theft was found: `no_initial_focus` covers only the first map, and a new or selected tab asks for activation, which `misc:focus_on_activate` granted; the `playwright-browser` rule now sets `focus_on_activate = false`.
- A rule's `match` value (class, title, namespace) is an RE2 full match (`RegexMatchEngine.cpp`, 0.57.2): `^bar-notification` matches no longer name, and nothing reports a rule that never applies. Spell each name whole or end the pattern with `.*`.
- After any write to `hyprland.lua`, run `luac -p` on it, then `hyprctl reload`, then `hyprctl configerrors`. The file watcher can fire on the truncated file mid-write and load half of it ("unfinished string near <eof>"), and nothing guarantees a second reload once the write finishes (2026-11-23: one watcher reload in the log for many edits). An atomic rename is no fix: it swaps the inode the watcher holds.
