---
paths:
  - "home/hypr/**"
---

# Hyprland config

- Workspaces follow Hyprland's defaults (#104): no workspace rules, and Super+1–0 reach 1–10. Hyprland gives a new display the lowest free number and a returning one its old workspaces. Tying numbers to displays made it hand a new display 10 (#103). `workspace_pack.lua` is the only renumbering: switching workspace or losing one closes gaps in the numbers (an empty one on screen keeps its number), and Super+Shift+[ / ] inserts one.
- Monitors take Hyprland's defaults (the catch-all rule in `hyprland.lua`) or the `desc:`-keyed rules nwg-displays (F1) saves to `~/.config/hypr/monitors.lua` (generated, untracked); there is no layout daemon (#87). `screens.lua` only turns the laptop panel back on when no display is left showing.
- If a window takes focus, record socket2 while you repeat the action, before changing a rule: `socat -u UNIX-CONNECT:$XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/.socket2.sock - | while read -r l; do echo "$(date +%T.%3N) $l"; done`, then read the `activewindow`, `activespecial` and `urgent` lines. `no_initial_focus` covers only a window's first map; `misc:focus_on_activate` grants a later activation request unless the window's rule sets `focus_on_activate = false`.
- A rule's `match` value (class, title, namespace) is an RE2 full match (`RegexMatchEngine.cpp`, 0.57.2): `^bar-notification` matches no longer name, and nothing reports a rule that never applies. Spell each name whole or end the pattern with `.*`.
- After any write to `hyprland.lua`, run `luac -p` on it, then `hyprctl reload`, then `hyprctl configerrors`. Hyprland's file watcher can load the file half-written ("unfinished string near <eof>") and may not reload once the write finishes; an atomic rename is no fix, since it swaps the inode the watcher holds.
